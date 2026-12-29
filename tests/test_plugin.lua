-- Automated unit tests for plugin/rex_smart_copy_plugin.lua.
-- Pure Lua 5.1 compatible; runs under LuaJIT, Lua 5.5, and Rex embedded Lua 5.1:
--   luajit tests/test_plugin.lua
--   lua tests/test_plugin.lua
--   rex do tests/test_plugin.lua

local function detect_repo_root()
  if type(debug) == "table" and type(debug.getinfo) == "function" then
    local info = debug.getinfo(1, "S")
    if info and type(info.source) == "string" and info.source:sub(1, 1) == "@" then
      local script_path = info.source:sub(2)
      local tests_dir = script_path:match("^(.*)/[^/]+$")
      if tests_dir then
        local repo_dir = tests_dir:match("^(.*)/[^/]+$")
        if repo_dir then
          return repo_dir
        end
      end
    end
  end
  return "."
end

local REPO_ROOT = detect_repo_root()
local LUA_ROOT = REPO_ROOT .. "/lua"
local PLUGIN_PATH = REPO_ROOT .. "/plugin/rex_smart_copy_plugin.lua"

package.path = LUA_ROOT .. "/?.lua;" .. LUA_ROOT .. "/?/init.lua;" .. (package.path or "")

local passed = 0
local failed = 0

local function assert_eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", msg or "assert_eq", tostring(expected), tostring(actual)), 2)
  end
end

local function assert_true(cond, msg)
  if not cond then
    error(msg or "expected true", 2)
  end
end

local function assert_contains(haystack, needle, msg)
  if type(haystack) ~= "string" or not haystack:find(needle, 1, true) then
    error(string.format("%s: expected %q to contain %q", msg or "assert_contains", tostring(haystack), tostring(needle)), 2)
  end
end

local function assert_not_contains(haystack, needle, msg)
  if type(haystack) == "string" and haystack:find(needle, 1, true) then
    error(string.format("%s: expected %q NOT to contain %q", msg or "assert_not_contains", haystack, needle), 2)
  end
end

local function table_contains_secret(val, secrets, seen)
  local t = type(val)
  if t == "string" then
    for _, s in ipairs(secrets) do
      if s ~= "" and val:find(s, 1, true) then
        return true, s
      end
    end
    return false
  elseif t == "table" then
    seen = seen or {}
    if seen[val] then
      return false
    end
    seen[val] = true
    for k, v in pairs(val) do
      local hk, sk = table_contains_secret(k, secrets, seen)
      if hk then return true, sk end
      local hv, sv = table_contains_secret(v, secrets, seen)
      if hv then return true, sv end
    end
  end
  return false
end

local function assert_no_secrets(val, secrets, label)
  local found, which = table_contains_secret(val, secrets)
  if found then
    error(string.format("%s leaked clipboard payload (%d bytes)", label, #which), 2)
  end
end

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
  else
    failed = failed + 1
    print("FAIL: " .. name)
    print("  " .. tostring(err))
  end
end

-- Helper: run a plugin test with isolated fake `rex` globals and callable-table `rex.exec`.
local function with_mock_rex(opts, fn)
  local orig_rex = _G.rex
  local orig_path = package.path
  local orig_unwrap = package.loaded["rex_smart_copy.unwrap"]

  local state = {
    clipboard = opts.clipboard or "",
    pbpaste_calls = 0,
    pbcopy_calls = 0,
    true_calls = 0,
    exec_calls = {},
    rex_calls = {},
    logs = {},
    actions = {},
    binds = {},
  }

  local exec_impl = function(_, argv, exec_opts)
    local cmd = argv and argv[1] or ""
    state.exec_calls[#state.exec_calls + 1] = {
      cmd = cmd,
      env = exec_opts and exec_opts.env or nil,
      timeout = exec_opts and exec_opts.timeout or nil,
      stdin = exec_opts and exec_opts.stdin or nil,
    }
    if opts.on_exec then
      local custom, handled = opts.on_exec(state, argv, exec_opts)
      if handled then
        return custom
      end
    end
    if cmd == "/usr/bin/true" then
      state.true_calls = state.true_calls + 1
      return { ok = true, code = 0, stdout = "", stderr = "", timed_out = false }
    elseif cmd == "/usr/bin/pbpaste" then
      state.pbpaste_calls = state.pbpaste_calls + 1
      if opts.on_pbpaste then
        return opts.on_pbpaste(state, state.pbpaste_calls)
      end
      return { ok = true, code = 0, stdout = state.clipboard, stderr = "", timed_out = false }
    elseif cmd == "/usr/bin/pbcopy" then
      state.pbcopy_calls = state.pbcopy_calls + 1
      if opts.on_pbcopy then
        return opts.on_pbcopy(state, exec_opts and exec_opts.stdin or "", state.pbcopy_calls)
      end
      state.clipboard = exec_opts and exec_opts.stdin or ""
      return { ok = true, code = 0, stdout = "", stderr = "", timed_out = false }
    end
    return { ok = false, code = 127, stdout = "", stderr = "", timed_out = false }
  end

  local mock_rex = {
    action = function(t)
      state.actions[#state.actions + 1] = t
    end,
    bind = function(k, a)
      state.binds[#state.binds + 1] = { key = k, action = a }
    end,
    exec = opts.override_exec ~= nil and opts.override_exec or setmetatable({ start = function() end }, { __call = exec_impl }),
    block = {
      call = function(creator, method, args)
        if opts.on_block_call then
          return opts.on_block_call(state, creator, method, args)
        end
        return { columns = 80, rows = 24 }
      end,
    },
    log = function(level, msg)
      state.logs[#state.logs + 1] = { level = level, msg = msg }
    end,
    call = function(method, payload)
      state.rex_calls[#state.rex_calls + 1] = { method = method, payload = payload }
      if opts.on_rex_call then
        return opts.on_rex_call(state, method, payload)
      end
      return { performed_by = "client:mock" }
    end,
  }
  if opts.no_rex_call then
    mock_rex.call = nil
  end
  if opts.override_call ~= nil then
    mock_rex.call = opts.override_call
  end
  if opts.no_rex_exec then
    mock_rex.exec = nil
  end
  if opts.override_log ~= nil then
    mock_rex.log = opts.override_log
  end
  if opts.override_unwrap ~= nil then
    package.loaded["rex_smart_copy.unwrap"] = opts.override_unwrap
  end

  _G.rex = mock_rex

  local plugin = dofile(PLUGIN_PATH)
  local setup_opts = {
    bind = false,
    lua_root = LUA_ROOT,
  }
  if opts.setup_opts then
    for k, v in pairs(opts.setup_opts) do
      setup_opts[k] = v
    end
  end

  local ok, err = pcall(function()
    local info = plugin.setup(setup_opts)
    fn(plugin, state, info)
  end)

  _G.rex = orig_rex
  package.path = orig_path
  package.loaded["rex_smart_copy.unwrap"] = orig_unwrap

  if not ok then
    error(err, 2)
  end
end

local SECRET_A = "热气从锅\n  沿升起，混着豆浆和油条的气味。新的\n  一天已经开始。"
local EXPECTED_A = "热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始。"
local SECRET_B = "新复制的绝密内容_MARKER_XYZ_987"
local SECRETS_AB = { SECRET_A, EXPECTED_A, SECRET_B, "热气从锅", "豆浆", "MARKER_XYZ_987" }

test("normal transform reads twice (read + recheck), writes once with UTF8_ENV", function()
  with_mock_rex({
    clipboard = SECRET_A,
    setup_opts = { log = true },
  }, function(plugin, state)
    local meta = plugin.run({ block_id = "block:1" }, {})
    assert_eq(meta.changed, true, "changed")
    assert_eq(meta.cols, 80, "cols")
    assert_eq(meta.raw_bytes, #SECRET_A, "raw_bytes")
    assert_eq(meta.out_bytes, #EXPECTED_A, "out_bytes")
    assert_eq(meta.raw_lines, 3, "raw_lines")
    assert_eq(meta.out_lines, 1, "out_lines")
    assert_eq(state.pbpaste_calls, 2, "pbpaste read + pre-write recheck")
    assert_eq(state.pbcopy_calls, 1, "single pbcopy write")
    assert_eq(state.clipboard, EXPECTED_A, "clipboard updated")
    for _, call in ipairs(state.exec_calls) do
      assert_eq(call.env and call.env.LANG, "en_US.UTF-8", "LANG")
      assert_eq(call.env and call.env.LC_CTYPE, "UTF-8", "LC_CTYPE")
    end
    assert_no_secrets(meta, SECRETS_AB, "meta")
    assert_no_secrets(state.logs, SECRETS_AB, "logs")
  end)
end)

test("normal transform preserves trailing newline fidelity", function()
  local raw = SECRET_A .. "\n"
  local exp = EXPECTED_A .. "\n"
  with_mock_rex({ clipboard = raw }, function(plugin, state)
    local meta = plugin.run({ block_id = "block:1" }, {})
    assert_eq(meta.changed, true, "changed")
    assert_eq(state.clipboard, exp, "trailing newline preserved")
    assert_eq(state.pbpaste_calls, 2, "pbpaste twice")
    assert_eq(state.pbcopy_calls, 1, "pbcopy once")
  end)
end)

test("SC-02: clipboard changing A->B during transform skips pbcopy and keeps B", function()
  with_mock_rex({
    clipboard = SECRET_A,
    setup_opts = { log = true },
    on_block_call = function(state)
      state.clipboard = SECRET_B
      return { columns = 80, rows = 24 }
    end,
  }, function(plugin, state)
    local meta = plugin.run({ block_id = "block:1" }, {})
    assert_eq(meta.changed, false, "changed must be false")
    assert_eq(meta.skipped, "clipboard_changed", "skipped reason")
    assert_eq(state.pbpaste_calls, 2, "read + recheck")
    assert_eq(state.pbcopy_calls, 0, "must NOT write over B")
    assert_eq(state.clipboard, SECRET_B, "B untouched")
    assert_eq(#state.logs, 1, "metadata log written")
    assert_contains(state.logs[1].msg, "skipped=clipboard_changed", "log includes skipped reason")
    assert_no_secrets(meta, SECRETS_AB, "meta")
    assert_no_secrets(state.logs, SECRETS_AB, "logs")
  end)
end)

test("SC-02: recheck pbpaste spawn failure / timeout / nonzero abort without pbcopy", function()
  local cases = {
    { name = "spawn", ret = nil, err = "boom " .. SECRET_B },
    { name = "timeout", ret = { ok = false, code = -1, stdout = "", stderr = SECRET_B, timed_out = true } },
    { name = "nonzero", ret = { ok = false, code = 2, stdout = "", stderr = SECRET_B, timed_out = false } },
  }
  for _, tc in ipairs(cases) do
    with_mock_rex({
      clipboard = SECRET_A,
      setup_opts = { log = true },
      on_pbpaste = function(state, n)
        if n == 2 then
          state.clipboard = SECRET_B
          return tc.ret, tc.err
        end
        return { ok = true, code = 0, stdout = state.clipboard, stderr = "", timed_out = false }
      end,
    }, function(plugin, state)
      local ok, err = pcall(plugin.run, { block_id = "block:1" }, {})
      assert_eq(ok, false, tc.name .. " must fail")
      assert_contains(err, "pbpaste recheck", tc.name .. " mentions recheck")
      assert_contains(err, "(clipboard preserved)", tc.name .. " preserved before write")
      assert_eq(state.pbcopy_calls, 0, tc.name .. " must NOT call pbcopy")
      assert_eq(state.clipboard, SECRET_B, tc.name .. " B untouched")
      assert_no_secrets(err, SECRETS_AB, tc.name .. " err")
      assert_no_secrets(state.logs, SECRETS_AB, tc.name .. " logs")
    end)
  end
end)

test("SC-03: auto_copy_selection=true pre-dispatch failures report clipboard preserved", function()
  local cases = {
    { name = "missing_ctx", ctx = nil, opts = {} },
    { name = "missing_client_id", ctx = { block_id = "b1" }, opts = {} },
    { name = "empty_client_id", ctx = { client_id = "", block_id = "b1" }, opts = {} },
    { name = "missing_rex_call", ctx = { client_id = "c1", block_id = "b1" }, opts = { no_rex_call = true } },
    { name = "non_callable_rex_call", ctx = { client_id = "c1", block_id = "b1" }, opts = { override_call = {} } },
  }
  for _, tc in ipairs(cases) do
    local mock_opts = {
      clipboard = SECRET_A,
      setup_opts = { auto_copy_selection = true, log = true },
    }
    for k, v in pairs(tc.opts) do
      mock_opts[k] = v
    end
    with_mock_rex(mock_opts, function(plugin, state)
      local ok, err = pcall(plugin.run, tc.ctx, {})
      assert_eq(ok, false, tc.name .. " must fail")
      assert_contains(err, "auto_copy_selection failed", tc.name .. " error prefix")
      assert_contains(err, "(clipboard preserved)", tc.name .. " pre-dispatch preserved")
      assert_eq(state.pbpaste_calls, 0, tc.name .. " must NOT call pbpaste")
      assert_eq(state.pbcopy_calls, 0, tc.name .. " must NOT call pbcopy")
      assert_eq(state.clipboard, SECRET_A, tc.name .. " stale clipboard untouched")
      assert_no_secrets(err, SECRETS_AB, tc.name .. " err")
      assert_no_secrets(state.logs, SECRETS_AB, tc.name .. " logs")
    end)
  end
end)

test("SC-09: auto_copy_selection=true post-dispatch failures report unknown clipboard state", function()
  local cases = {
    {
      name = "throwing_rex_call",
      expected_clip = SECRET_A,
      opts = {
        on_rex_call = function()
          error("refused " .. SECRET_A)
        end,
      },
    },
    {
      name = "nil_result",
      expected_clip = SECRET_A,
      opts = {
        on_rex_call = function()
          return nil
        end,
      },
    },
    {
      name = "nil_with_timeout_err_mutated",
      expected_clip = SECRET_B,
      opts = {
        on_rex_call = function(state)
          -- Simulate client completing pane.copy even though client.perform timed out.
          state.clipboard = SECRET_B
          return nil, "timeout"
        end,
      },
    },
    {
      name = "rpc_error",
      expected_clip = SECRET_A,
      opts = {
        on_rex_call = function()
          return nil, "refused " .. SECRET_A
        end,
      },
    },
    {
      name = "ok_false",
      expected_clip = SECRET_A,
      opts = {
        on_rex_call = function()
          return { ok = false }
        end,
      },
    },
    {
      name = "timed_out",
      expected_clip = SECRET_B,
      opts = {
        on_rex_call = function(state)
          state.clipboard = SECRET_B
          return { timed_out = true }
        end,
      },
    },
    {
      name = "error_field",
      expected_clip = SECRET_A,
      opts = {
        on_rex_call = function()
          return { error = "denied " .. SECRET_A }
        end,
      },
    },
  }
  for _, tc in ipairs(cases) do
    local mock_opts = {
      clipboard = SECRET_A,
      setup_opts = { auto_copy_selection = true, log = true },
    }
    for k, v in pairs(tc.opts) do
      mock_opts[k] = v
    end
    with_mock_rex(mock_opts, function(plugin, state)
      local ok, err = pcall(plugin.run, { client_id = "c1", block_id = "b1" }, {})
      assert_eq(ok, false, tc.name .. " must fail")
      assert_contains(err, "auto_copy_selection failed", tc.name .. " error prefix")
      assert_contains(err, "clipboard state unknown", tc.name .. " post-dispatch unknown state")
      assert_not_contains(err, "clipboard preserved", tc.name .. " must NOT claim preserved")
      assert_eq(state.pbpaste_calls, 0, tc.name .. " must NOT call pbpaste")
      assert_eq(state.pbcopy_calls, 0, tc.name .. " must NOT call pbcopy")
      assert_eq(state.clipboard, tc.expected_clip, tc.name .. " no rollback write")
      assert_no_secrets(err, SECRETS_AB, tc.name .. " err")
      assert_no_secrets(state.logs, SECRETS_AB, tc.name .. " logs")
    end)
  end
end)

test("SC-03: auto_copy_selection=true succeeds when client.perform returns performed_by", function()
  with_mock_rex({
    clipboard = SECRET_A,
    setup_opts = { auto_copy_selection = true },
    on_rex_call = function(_, method, payload)
      assert_eq(method, "client.perform", "method")
      assert_eq(payload.action, "pane.copy", "action")
      assert_eq(payload.client_id, "client:1", "client_id")
      return { performed_by = "client:1" }
    end,
  }, function(plugin, state)
    local meta = plugin.run({ client_id = "client:1", block_id = "block:1" }, {})
    assert_eq(meta.changed, true, "changed")
    assert_eq(#state.rex_calls, 1, "rex.call invoked once")
    assert_eq(state.pbpaste_calls, 2, "pbpaste twice")
    assert_eq(state.pbcopy_calls, 1, "pbcopy once")
  end)
end)

test("SC-03: auto_copy_selection defaults to false and skips rex.call", function()
  with_mock_rex({
    clipboard = SECRET_A,
    no_rex_call = true,
  }, function(plugin, state, info)
    assert_eq(info.auto_copy_selection, false, "default false")
    local meta = plugin.run({ block_id = "block:1" }, {})
    assert_eq(meta.changed, true, "changed")
    assert_eq(#state.rex_calls, 0, "never calls rex.call")
  end)
end)

test("SC-04: pbcopy timeout/nonzero after write reports unknown state and never rolls back", function()
  local cases = {
    {
      name = "timeout_after_write",
      ret = { ok = false, code = -1, stdout = "", stderr = SECRET_A, timed_out = true },
      needle = "pbcopy timed out",
    },
    {
      name = "nonzero_after_write",
      ret = { ok = false, code = 1, stdout = "", stderr = SECRET_A, timed_out = false },
      needle = "pbcopy exited with code=1",
    },
  }
  for _, tc in ipairs(cases) do
    with_mock_rex({
      clipboard = SECRET_A,
      setup_opts = { preserve_on_error = true, log = true },
      on_pbcopy = function(state, stdin_val)
        state.clipboard = stdin_val
        return tc.ret
      end,
    }, function(plugin, state)
      local ok, err = pcall(plugin.run, { block_id = "block:1" }, {})
      assert_eq(ok, false, tc.name .. " must fail")
      assert_contains(err, tc.needle, tc.name .. " reason")
      assert_contains(err, "clipboard state unknown; write was attempted", tc.name .. " honest message")
      assert_not_contains(err, "clipboard preserved", tc.name .. " must NOT claim preserved")
      assert_eq(state.pbcopy_calls, 1, tc.name .. " must NOT attempt rollback pbcopy")
      assert_no_secrets(err, SECRETS_AB, tc.name .. " err")
      assert_no_secrets(state.logs, SECRETS_AB, tc.name .. " logs")
    end)
  end
end)

test("SC-04: pbcopy spawn failure (r_out == nil) reports clipboard preserved", function()
  with_mock_rex({
    clipboard = SECRET_A,
    setup_opts = { preserve_on_error = true, log = true },
    on_pbcopy = function()
      return nil, "spawn failed " .. SECRET_A
    end,
  }, function(plugin, state)
    local ok, err = pcall(plugin.run, { block_id = "block:1" }, {})
    assert_eq(ok, false, "must fail")
    assert_contains(err, "pbcopy spawn failed", "reason")
    assert_contains(err, "(clipboard preserved)", "spawn never started")
    assert_eq(state.pbcopy_calls, 1, "single attempt")
    assert_eq(state.clipboard, SECRET_A, "clipboard untouched")
    assert_no_secrets(err, SECRETS_AB, "err")
    assert_no_secrets(state.logs, SECRETS_AB, "logs")
  end)
end)

test("unchanged, empty, NUL, and invalid UTF-8 inputs never invoke pbcopy", function()
  local cases = {
    { name = "unchanged", clip = "already clean single line", changed = false, skipped = nil },
    { name = "empty", clip = "", changed = false, skipped = nil },
    { name = "nul_byte", clip = "abc\0def", changed = false, skipped = "non_utf8" },
    { name = "invalid_utf8", clip = "\255\254bad", changed = false, skipped = "non_utf8" },
    { name = "overlong_utf8", clip = "\192\175", changed = false, skipped = "non_utf8" },
    { name = "surrogate_utf8", clip = "\237\160\128", changed = false, skipped = "non_utf8" },
    { name = "above_max_utf8", clip = "\244\144\128\128", changed = false, skipped = "non_utf8" },
  }
  for _, tc in ipairs(cases) do
    with_mock_rex({
      clipboard = tc.clip,
      setup_opts = { log = true },
    }, function(plugin, state)
      local meta = plugin.run({ block_id = "block:1" }, {})
      assert_eq(meta.changed, tc.changed, tc.name .. " changed")
      assert_eq(meta.skipped, tc.skipped, tc.name .. " skipped")
      assert_eq(state.pbpaste_calls, 1, tc.name .. " single pbpaste only")
      assert_eq(state.pbcopy_calls, 0, tc.name .. " zero pbcopy")
      assert_eq(state.clipboard, tc.clip, tc.name .. " clipboard intact")
    end)
  end
end)

test("initial pbpaste failure/timeout/nonzero and transform error never invoke pbcopy", function()
  local read_cases = {
    { name = "spawn", ret = nil, err = "secret " .. SECRET_A },
    { name = "timeout", ret = { ok = false, code = -1, stdout = SECRET_A, stderr = "", timed_out = true } },
    { name = "nonzero", ret = { ok = false, code = 1, stdout = SECRET_A, stderr = "", timed_out = false } },
  }
  for _, tc in ipairs(read_cases) do
    with_mock_rex({
      clipboard = SECRET_A,
      on_pbpaste = function()
        return tc.ret, tc.err
      end,
    }, function(plugin, state)
      local ok, err = pcall(plugin.run, {}, {})
      assert_eq(ok, false, tc.name .. " must fail")
      assert_contains(err, "(clipboard preserved)", tc.name .. " preserved")
      assert_eq(state.pbcopy_calls, 0, tc.name .. " zero pbcopy")
      assert_no_secrets(err, SECRETS_AB, tc.name .. " err")
    end)
  end

  with_mock_rex({
    clipboard = SECRET_A,
    override_unwrap = {
      smart_copy = function(raw)
        error("boom " .. raw)
      end,
    },
  }, function(plugin, state)
    local ok, err = pcall(plugin.run, { block_id = "block:1" }, {})
    assert_eq(ok, false, "transform error must fail")
    assert_contains(err, "transform failed", "sanitized message")
    assert_contains(err, "(clipboard preserved)", "preserved")
    assert_eq(state.pbcopy_calls, 0, "zero pbcopy")
    assert_no_secrets(err, SECRETS_AB, "err")
  end)
end)

test("probe=true calls only /usr/bin/true with zero clipboard access", function()
  with_mock_rex({ clipboard = SECRET_A }, function(plugin, state)
    local meta = plugin.run({ block_id = "block:1" }, { probe = true })
    assert_eq(meta.probe, true, "probe")
    assert_eq(meta.exec_ok, true, "exec_ok")
    assert_eq(meta.exec_type, "table", "callable table exec")
    assert_eq(meta.cols, 80, "cols")
    assert_eq(state.true_calls, 1, "one /usr/bin/true")
    assert_eq(state.pbpaste_calls, 0, "zero pbpaste")
    assert_eq(state.pbcopy_calls, 0, "zero pbcopy")
  end)
end)

test("is_callable rejects non-callable table, nil, and locked metatable cleanly", function()
  local locked = setmetatable({}, { __metatable = "locked", __call = function() end })
  local cases = {
    { name = "plain_table", exec = { start = function() end }, expected_type = "table" },
    { name = "nil_exec", exec = false, no_exec = true, expected_type = "nil" },
    { name = "locked_mt", exec = locked, expected_type = "table" },
  }
  for _, tc in ipairs(cases) do
    with_mock_rex({
      clipboard = SECRET_A,
      override_exec = tc.no_exec and nil or tc.exec,
      no_rex_exec = tc.no_exec or false,
      override_log = locked,
    }, function(plugin, state)
      local ok, err = pcall(plugin.run, {}, {})
      assert_eq(ok, false, tc.name .. " must fail")
      assert_contains(err, "type=" .. tc.expected_type, tc.name .. " reports type")
      assert_contains(err, "(clipboard preserved)", tc.name .. " preserved")
      assert_eq(state.pbcopy_calls, 0, tc.name .. " zero pbcopy")
    end)
  end
end)

test("setup() defaults to key=nil and binds no key unless requested", function()
  local orig_rex = _G.rex
  local orig_path = package.path
  local orig_preload = package.preload["plugins.smart-copy"]
  local orig_loaded = package.loaded["plugins.smart-copy"]
  local orig_unwrap = package.loaded["rex_smart_copy.unwrap"]

  local binds = {}
  local actions = {}
  _G.rex = {
    action = function(t) actions[#actions + 1] = t end,
    bind = function(k, a) binds[#binds + 1] = { key = k, action = a } end,
    exec = setmetatable({ start = function() end }, {
      __call = function(_, argv)
        if argv and argv[1] == "/usr/bin/true" then
          return { ok = true, code = 0, stdout = "", stderr = "", timed_out = false }
        end
        return { ok = true, code = 0, stdout = "", stderr = "", timed_out = false }
      end,
    }),
    block = { call = function() return { columns = 80, rows = 24 } end },
  }

  local ok, err = pcall(function()
    local plugin = dofile(PLUGIN_PATH)
    local info_default = plugin.setup()
    assert_eq(info_default.action_name, "smart_copy", "default action_name")
    assert_eq(info_default.bound, false, "default bound must be false")
    assert_eq(info_default.key, nil, "default key must be nil")
    assert_eq(#binds, 0, "default setup() must NOT bind any key")
    assert_eq(#actions, 1, "action registered")

    local info_bound = plugin.setup({ key = "alt+cmd+c" })
    assert_eq(info_bound.bound, true, "explicit key bound")
    assert_eq(info_bound.key, "alt+cmd+c", "explicit key returned")
    assert_eq(#binds, 1, "one bind call")
    assert_eq(binds[1].key, "alt+cmd+c", "bound key matches")
    assert_eq(binds[1].action, "smart_copy", "bound action matches")

    -- Test root init.lua via require("plugins.smart-copy") with no args and with key.
    binds = {}
    actions = {}
    package.loaded["plugins.smart-copy"] = nil
    package.preload["plugins.smart-copy"] = assert(loadfile(REPO_ROOT .. "/init.lua"))
    local entry = require("plugins.smart-copy")

    local entry_default = entry.setup()
    assert_eq(entry_default.bound, false, "init.lua setup() binds no key")
    assert_eq(entry_default.key, nil, "init.lua setup() key is nil")
    assert_eq(#binds, 0, "init.lua setup() 0 rex.bind calls")
    assert_eq(#actions, 1, "init.lua setup() registers action")
    local probe_meta = entry.run({}, { probe = true })
    assert_eq(probe_meta.probe, true, "entry.run accessible via metatable")
    assert_eq(probe_meta.exec_ok, true, "entry.run probe ok")

    local entry_key = entry.setup({ key = "alt+cmd+c" })
    assert_eq(entry_key.bound, true, "init.lua setup{key=...} binds key")
    assert_eq(entry_key.key, "alt+cmd+c", "init.lua setup{key=...} key matches")
    assert_eq(#binds, 1, "init.lua setup{key=...} 1 rex.bind call")
    assert_eq(binds[1].key, "alt+cmd+c", "init.lua bound key matches")
  end)

  _G.rex = orig_rex
  package.path = orig_path
  package.preload["plugins.smart-copy"] = orig_preload
  package.loaded["plugins.smart-copy"] = orig_loaded
  package.loaded["rex_smart_copy.unwrap"] = orig_unwrap

  if not ok then
    error(err, 2)
  end
end)

local runtime = (type(jit) == "table" and jit.version) or _VERSION
print(string.format("[%s] plugin tests: %d passed, %d failed", runtime, passed, failed))
if failed > 0 then
  if type(os) == "table" and type(os.exit) == "function" then
    os.exit(1)
  else
    error(string.format("plugin tests failed: %d", failed), 0)
  end
end
