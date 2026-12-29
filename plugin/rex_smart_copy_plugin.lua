-- Rex Smart Copy plugin wrapper for Rex terminal (macOS).
-- Bridges Rex's official Lua API (Lua 5.1 in rex 1.0.1) to the pure-Lua core
-- in `lua/rex_smart_copy/`.
--
-- Privacy & safety guarantees:
--   - 100% local transformation; zero network access.
--   - Zero clipboard content logging, printing, or file persistence.
--   - Uses full paths (/usr/bin/pbpaste, /usr/bin/pbcopy) with explicit UTF-8
--     env because Rex Server runs without LANG/LC_CTYPE set.
--   - Never writes back to the clipboard when text is unchanged, invalid UTF-8,
--     or when any error occurs.
--   - Leaves native `cmd+c` (pane.copy) and `shift+cmd+c` (pane.copy_mode.enter)
--     untouched and binds NO key unless `opts.key` is explicitly supplied.
--
-- Empirical Rex 1.0.1 note on `rex.client.perform`:
--   In rex 1.0.1 (API rev 31), `rex.client.perform` is `nil` in `rex do`,
--   `init.lua` load, and `rex.action` handlers (only `rex.client.queue` exists
--   directly on `rex.client`). If `auto_copy_selection = true` is explicitly
--   opted in, this plugin calls `rex.call("client.perform", ...)` guarded by
--   `pcall` when `ctx.client_id` is available. It stays `false` by default
--   because `pane.copy` with no active selection was not verified to leave the
--   existing clipboard intact.

local M = {}

local UTF8_ENV = {
  LANG = "en_US.UTF-8",
  LC_CTYPE = "UTF-8",
}

local DEFAULT_OPTS = {
  key = nil,
  action_name = "smart_copy",
  title = "Smart Copy (Unwrap TUI)",
  description = "Unwrap soft-wrapped TUI prose on the clipboard while preserving code, lists, tables, and intentional breaks.",
  category = "Clipboard",
  keywords = "copy unwrap smart tui markdown wrap",
  timeout = 5,
  preserve_on_error = true,
  bind = true,
  auto_copy_selection = false,
  log = false,
  lua_root = nil,
}

local function detect_lua_root()
  if type(debug) == "table" and type(debug.getinfo) == "function" then
    local info = debug.getinfo(1, "S")
    if info and type(info.source) == "string" and info.source:sub(1, 1) == "@" then
      local script_path = info.source:sub(2)
      local plugin_dir = script_path:match("^(.*)/[^/]+$")
      if plugin_dir then
        local repo_dir = plugin_dir:match("^(.*)/[^/]+$") or "."
        return repo_dir .. "/lua"
      end
    end
  end
  return nil
end

local function prepend_package_path(lua_root)
  local root = lua_root:gsub("/+$", "")
  local patterns = {
    root .. "/?.lua",
    root .. "/?/init.lua",
  }
  local current = package.path or ""
  for i = #patterns, 1, -1 do
    local p = patterns[i]
    local found = false
    for entry in current:gmatch("[^;]+") do
      if entry == p then
        found = true
        break
      end
    end
    if not found then
      if current == "" then
        current = p
      else
        current = p .. ";" .. current
      end
    end
  end
  package.path = current
end

local function merge_opts(opts)
  local merged = {}
  for k, v in pairs(DEFAULT_OPTS) do
    merged[k] = v
  end
  if type(opts) == "table" then
    for k, v in pairs(opts) do
      merged[k] = v
    end
  end
  if type(merged.lua_root) ~= "string" or merged.lua_root == "" then
    merged.lua_root = detect_lua_root()
  end
  if type(merged.timeout) ~= "number" or merged.timeout <= 0 then
    merged.timeout = DEFAULT_OPTS.timeout
  end
  return merged
end

-- Pure Lua 5.1 UTF-8 validity check (RFC 3629) using arithmetic only.
-- Rejects NUL bytes, truncated sequences, overlong encodings, surrogates, and
-- code points above U+10FFFF so binary pasteboard data is never rewritten.
local function is_valid_utf8(s)
  local len = #s
  local i = 1
  while i <= len do
    local b1 = s:byte(i)
    if b1 == 0 then
      return false
    elseif b1 < 0x80 then
      i = i + 1
    elseif b1 >= 0xC2 and b1 <= 0xDF then
      if i + 1 > len then return false end
      local b2 = s:byte(i + 1)
      if b2 < 0x80 or b2 > 0xBF then return false end
      i = i + 2
    elseif b1 >= 0xE0 and b1 <= 0xEF then
      if i + 2 > len then return false end
      local b2, b3 = s:byte(i + 1, i + 2)
      if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF then return false end
      if b1 == 0xE0 and b2 < 0xA0 then return false end -- overlong
      if b1 == 0xED and b2 > 0x9F then return false end -- UTF-16 surrogates
      i = i + 3
    elseif b1 >= 0xF0 and b1 <= 0xF4 then
      if i + 3 > len then return false end
      local b2, b3, b4 = s:byte(i + 1, i + 3)
      if b2 < 0x80 or b2 > 0xBF or b3 < 0x80 or b3 > 0xBF or b4 < 0x80 or b4 > 0xBF then
        return false
      end
      if b1 == 0xF0 and b2 < 0x90 then return false end -- overlong
      if b1 == 0xF4 and b2 > 0x8F then return false end -- > U+10FFFF
      i = i + 4
    else
      return false
    end
  end
  return true
end

local function count_lines(s)
  if s == "" then
    return 0
  end
  local n = 1
  local pos = 1
  local len = #s
  while true do
    local nl = s:find("\n", pos, true)
    if not nl then
      break
    end
    if nl < len then
      n = n + 1
    end
    pos = nl + 1
  end
  return n
end

local function is_callable(v)
  local t = type(v)
  if t == "function" then
    return true
  end
  if t == "table" or t == "userdata" then
    local mt = getmetatable(v)
    return type(mt) == "table" and type(mt.__call) == "function"
  end
  return false
end

local function log_meta(cfg, meta)
  if not cfg.log then
    return
  end
  if type(rex) ~= "table" or not is_callable(rex.log) then
    return
  end
  local msg = string.format(
    "rex_smart_copy: changed=%s raw_bytes=%d out_bytes=%d raw_lines=%d out_lines=%d cols=%s",
    tostring(meta.changed),
    meta.raw_bytes or 0,
    meta.out_bytes or 0,
    meta.raw_lines or 0,
    meta.out_lines or 0,
    tostring(meta.cols)
  )
  if meta.skipped then
    msg = msg .. " skipped=" .. tostring(meta.skipped)
  end
  pcall(rex.log, "info", msg)
end

local function fail_safely(cfg, code_msg, opts)
  local write_attempted = (opts == true) or (type(opts) == "table" and opts.write_attempted == true)
  local clipboard_unknown = (type(opts) == "table" and opts.clipboard_unknown == true)
  local suffix
  if write_attempted then
    suffix = " (clipboard state unknown; write was attempted)"
  elseif clipboard_unknown then
    suffix = " (aborted; clipboard state unknown)"
  elseif cfg.preserve_on_error then
    suffix = " (clipboard preserved)"
  else
    suffix = ""
  end
  if cfg.log and type(rex) == "table" and is_callable(rex.log) then
    pcall(rex.log, "warn", "rex_smart_copy: " .. code_msg .. suffix)
  end
  error("rex_smart_copy: " .. code_msg .. suffix, 0)
end

local function get_terminal_cols(ctx)
  if type(ctx) ~= "table" or not ctx.block_id then
    return nil
  end
  if type(rex) ~= "table" or type(rex.block) ~= "table" or not is_callable(rex.block.call) then
    return nil
  end
  local ok, sz = pcall(rex.block.call, "com.superlogical.terminal", "size", {})
  if ok and type(sz) == "table" and type(sz.columns) == "number" and sz.columns > 0 then
    return sz.columns
  end
  return nil
end

local function try_auto_copy_selection(ctx, cfg)
  if not cfg.auto_copy_selection then
    return false
  end
  if type(ctx) ~= "table" or type(ctx.client_id) ~= "string" or ctx.client_id == "" then
    fail_safely(cfg, "auto_copy_selection failed: missing client_id", { write_attempted = false })
  end
  if type(rex) ~= "table" or not is_callable(rex.call) then
    fail_safely(cfg, "auto_copy_selection failed: rex.call unavailable", { write_attempted = false })
  end
  local payload = {
    client_id = ctx.client_id,
    action = "pane.copy",
    origin = "api",
    timeout_ms = math.floor(cfg.timeout * 1000),
  }
  if ctx.block_id then
    payload.block_id = ctx.block_id
  end
  if ctx.session_id then
    payload.session_id = ctx.session_id
  end
  -- Once client.perform is dispatched (SC-09), a timeout does not notify or
  -- cancel client execution, so any post-dispatch failure leaves clipboard
  -- state unknown and must never claim `(clipboard preserved)`.
  local ok, res, err = pcall(rex.call, "client.perform", payload)
  if not ok then
    fail_safely(cfg, "auto_copy_selection failed: client.perform threw", { clipboard_unknown = true })
  end
  if res == nil then
    local reason = err ~= nil and "rpc_error" or "nil_result"
    fail_safely(cfg, "auto_copy_selection failed: " .. reason, { clipboard_unknown = true })
  end
  if type(res) == "table" and (res.ok == false or res.timed_out or res.error ~= nil) then
    local reason = res.timed_out and "timed_out" or "rejected"
    fail_safely(cfg, "auto_copy_selection failed: " .. reason, { clipboard_unknown = true })
  end
  return true
end

local function read_clipboard(cfg, label)
  local r_in, err_in = rex.exec({ "/usr/bin/pbpaste" }, {
    env = UTF8_ENV,
    timeout = cfg.timeout,
  })
  if not r_in then
    fail_safely(
      cfg,
      label .. " spawn failed: " .. tostring(err_in ~= nil and "exec_error" or "unknown"),
      { write_attempted = false }
    )
  end
  if r_in.timed_out then
    fail_safely(cfg, label .. " timed out", { write_attempted = false })
  end
  if not r_in.ok then
    fail_safely(cfg, label .. " exited with code=" .. tostring(r_in.code), { write_attempted = false })
  end
  return r_in.stdout or ""
end

local function run_smart_copy(cfg, unwrap, ctx, args)
  if type(rex) ~= "table" or not is_callable(rex.exec) then
    local exec_type = type(rex) == "table" and type(rex.exec) or "no_rex"
    fail_safely(cfg, "rex.exec unavailable (type=" .. exec_type .. ")", { write_attempted = false })
  end

  if type(args) == "table" and args.probe == true then
    local r_probe, err_probe = rex.exec({ "/usr/bin/true" }, {
      env = UTF8_ENV,
      timeout = cfg.timeout,
    })
    return {
      probe = true,
      exec_ok = (r_probe ~= nil and r_probe.ok == true) or false,
      exec_type = type(rex.exec),
      exec_err = (r_probe == nil and err_probe ~= nil) and "exec_error" or nil,
      cols = get_terminal_cols(ctx),
    }
  end

  try_auto_copy_selection(ctx, cfg)

  local raw = read_clipboard(cfg, "pbpaste")
  if raw == "" then
    local meta = {
      changed = false,
      raw_bytes = 0,
      out_bytes = 0,
      raw_lines = 0,
      out_lines = 0,
      cols = nil,
    }
    log_meta(cfg, meta)
    return meta
  end

  if not is_valid_utf8(raw) then
    local meta = {
      changed = false,
      skipped = "non_utf8",
      raw_bytes = #raw,
      out_bytes = #raw,
      raw_lines = count_lines(raw),
      out_lines = count_lines(raw),
      cols = nil,
    }
    log_meta(cfg, meta)
    return meta
  end

  local cols = get_terminal_cols(ctx)
  local ok_tx, cleaned = pcall(unwrap.smart_copy, raw, { cols = cols })
  if not ok_tx or type(cleaned) ~= "string" then
    fail_safely(cfg, "transform failed", { write_attempted = false })
  end

  local changed = (cleaned ~= raw)
  if changed then
    -- Best-effort pre-write recheck (SC-02): skip pbcopy if the clipboard
    -- changed while transforming. Not strictly atomic and cannot detect
    -- same-text rich-format replacements.
    local current = read_clipboard(cfg, "pbpaste recheck")
    if current ~= raw then
      local meta = {
        changed = false,
        skipped = "clipboard_changed",
        raw_bytes = #raw,
        out_bytes = #cleaned,
        raw_lines = count_lines(raw),
        out_lines = count_lines(cleaned),
        cols = cols,
      }
      log_meta(cfg, meta)
      return meta
    end

    local r_out, err_out = rex.exec({ "/usr/bin/pbcopy" }, {
      stdin = cleaned,
      env = UTF8_ENV,
      timeout = cfg.timeout,
    })
    if not r_out then
      fail_safely(
        cfg,
        "pbcopy spawn failed: " .. tostring(err_out ~= nil and "exec_error" or "unknown"),
        { write_attempted = false }
      )
    end
    if r_out.timed_out then
      fail_safely(cfg, "pbcopy timed out", { write_attempted = true })
    end
    if not r_out.ok then
      fail_safely(cfg, "pbcopy exited with code=" .. tostring(r_out.code), { write_attempted = true })
    end
  end

  local meta = {
    changed = changed,
    raw_bytes = #raw,
    out_bytes = #cleaned,
    raw_lines = count_lines(raw),
    out_lines = count_lines(cleaned),
    cols = cols,
  }
  log_meta(cfg, meta)
  return meta
end

function M.setup(opts)
  local cfg = merge_opts(opts)
  if type(cfg.lua_root) == "string" and cfg.lua_root ~= "" then
    prepend_package_path(cfg.lua_root)
  end
  local ok_req, unwrap = pcall(require, "rex_smart_copy.unwrap")
  if not ok_req or type(unwrap) ~= "table" then
    error("rex_smart_copy_plugin: failed to load rex_smart_copy.unwrap (pass opts.lua_root or add lua/ to package.path)", 0)
  end

  M.config = cfg
  M.run = function(ctx, args)
    return run_smart_copy(cfg, unwrap, ctx, args)
  end

  if type(rex) ~= "table" or not is_callable(rex.action) then
    error("rex_smart_copy_plugin: must be loaded inside Rex runtime (rex.action missing)", 0)
  end

  rex.action({
    name = cfg.action_name,
    title = cfg.title,
    description = cfg.description,
    category = cfg.category,
    keywords = cfg.keywords,
    args = {
      type = "object",
      properties = {
        probe = {
          type = "boolean",
          description = "Run a read-only rex.exec probe without touching the clipboard.",
        },
      },
      additionalProperties = false,
    },
    run = M.run,
  })

  local bound = false
  if cfg.bind and type(cfg.key) == "string" and cfg.key ~= "" then
    if is_callable(rex.bind) then
      rex.bind(cfg.key, cfg.action_name)
      bound = true
    end
  end

  return {
    action_name = cfg.action_name,
    key = bound and cfg.key or nil,
    bound = bound,
    lua_root = cfg.lua_root,
    auto_copy_selection = cfg.auto_copy_selection,
    log = cfg.log,
  }
end

return M
