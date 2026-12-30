-- 5 invariants across full corpus + distributable golden baseline + strict
-- non-self-comparing local frozen pre-refactor snapshot cross-check (SC-20):
--   1a. Distributable golden baseline (`tests/golden_baseline.lua`)
--   1b. Local frozen pre-refactor snapshot (`backups/pre-refactor-baseline/lua`)
--   2.  Idempotency across full corpus
--   3.  Content Integrity (non-whitespace payload preservation, accounting for `▎`/`▏`)
--   4.  Structural Integrity & SC-19 `diagnose` completeness across full SC_CORPUS
--   5.  Performance Stability (relative linear scaling trend, no brittle hard ms cutoff)

local function read_file(path)
  local f = io.open(path, "rb")
  if not f then return nil end
  local data = f:read("*a")
  f:close()
  return data
end

local function digest(s)
  local h1, h2, nl = 0, 0, 0
  for i = 1, #s do
    local b = string.byte(s, i)
    h1 = (h1 * 131 + b) % 1000000007
    h2 = (h2 * 257 + b) % 1000000009
    if b == 10 then nl = nl + 1 end
  end
  local line_count = (#s == 0) and 0 or (nl + 1)
  return string.format("%08x:%08x:%d:%d", h1, h2, #s, line_count)
end

-- Strict non-self-comparing frozen baseline loader (SC-20):
-- NEVER appends current `package.path`; verifies loaded function source path.
local function load_frozen_baseline_smart(root_dir, current_smart)
  local base_lua = root_dir .. "/backups/pre-refactor-baseline/lua"
  local probe = io.open(base_lua .. "/rex_smart_copy/unwrap.lua", "rb")
  if not probe then
    return nil
  end
  probe:close()

  local saved_path = package.path
  local saved_loaded = {}
  for k, v in pairs(package.loaded) do
    if type(k) == "string" and k:sub(1, 15) == "rex_smart_copy." then
      saved_loaded[k] = v
      package.loaded[k] = nil
    end
  end
  package.path = base_lua .. "/?.lua"
  local ok, mod = pcall(require, "rex_smart_copy.unwrap")
  local new_keys = {}
  for k in pairs(package.loaded) do
    if type(k) == "string" and k:sub(1, 15) == "rex_smart_copy." then
      new_keys[#new_keys + 1] = k
    end
  end
  for _, k in ipairs(new_keys) do package.loaded[k] = nil end
  for k, v in pairs(saved_loaded) do package.loaded[k] = v end
  package.path = saved_path
  if not ok then
    error("failed to load frozen baseline: " .. tostring(mod))
  end
  local src = debug.getinfo(mod.smart_copy, "S").source or ""
  if not src:find("backups/pre-refactor-baseline/", 1, true) then
    error("frozen baseline resolved to unexpected source: " .. src)
  end
  if mod.smart_copy == current_smart then
    error("frozen baseline resolved to current smart_copy implementation")
  end
  return mod.smart_copy
end

local function collect_recognition_cases(root_dir, smart_fn)
  local cases = {}
  local orig_unwrap = package.loaded["rex_smart_copy.unwrap"]
  local orig_arg = _G.arg
  local orig_print = _G.print
  local wrapper = {}
  for k, v in pairs(orig_unwrap) do wrapper[k] = v end
  wrapper.smart_copy = function(raw, opts)
    cases[#cases + 1] = { raw = raw, cols = opts and opts.cols or false, label = "recognition#" .. (#cases + 1) }
    return smart_fn(raw, opts)
  end
  package.loaded["rex_smart_copy.unwrap"] = wrapper
  _G.arg = { root_dir, "check" }
  _G.print = function() end
  local ok, err = pcall(function()
    local fn, lerr = loadfile(root_dir .. "/tests/recognition.lua")
    if not fn then error(lerr) end
    fn()
  end)
  package.loaded["rex_smart_copy.unwrap"] = orig_unwrap
  _G.arg = orig_arg
  _G.print = orig_print
  if not ok then
    error("failed to collect recognition cases: " .. tostring(err))
  end
  return cases
end

local function strip_uniform_sidebar_ws(raw)
  local lines = {}
  local normalized = raw:gsub("\r\n", "\n"):gsub("\r", "\n")
  for line in (normalized .. "\n"):gmatch("([^\n]*)\n") do
    if line:match("[^ \t]") then lines[#lines + 1] = line end
  end
  if #lines < 2 then return raw end
  for _, gc in ipairs({ "▎", "▏" }) do
    local ok = true
    for _, line in ipairs(lines) do
      local tl = line:match("^[ \t]*(.*)$") or ""
      if tl:sub(1, #gc) ~= gc then ok = false; break end
      local after = tl:sub(#gc + 1)
      if after:find("│", 1, true) or after:find("┃", 1, true) then ok = false; break end
      if after ~= "" and after:sub(1, 1) ~= " " and after:sub(1, 1) ~= "\t" then ok = false; break end
    end
    if ok then
      local stripped = {}
      for line in (normalized .. "\n"):gmatch("([^\n]*)\n") do
        local tl = line:match("^[ \t]*(.*)$") or ""
        if tl:sub(1, #gc) == gc then
          stripped[#stripped + 1] = tl:sub(#gc + 1)
        else
          stripped[#stripped + 1] = line
        end
      end
      return table.concat(stripped, "\n")
    end
  end
  return raw
end

local function payload(s)
  return (s:gsub("%s+", ""))
end

local RAW_FIXTURES = {
  "agy_tui_callout_w64_raw.txt",
  "agy_tui_editor_w108_raw.txt",
  "pi_tui_cjk_heading_hr_w108_raw.txt",
  "pi_tui_cjk_heading_hr_w64_raw.txt",
  "pi_tui_pad2_w60_raw.txt",
  "pi_tui_w108_raw.txt",
  "pi_tui_w108_raw_trimmed.txt",
  "pi_tui_w64_midline_selection.txt",
  "pi_tui_w64_raw.txt",
  "pi_tui_w64_raw_trimmed.txt",
}

local WIDTHS = { 40, 42, 54, 64, 80, 108, 131, 147, 220, false }

local SC_CORPUS = {
  { "sc01_cjk", ("热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始，街角的小\n"):rep(10) },
  { "sc05_fence", "```text\nA  \nB\t\n\n   \n```" },
  { "sc05_bq_fence", "> ```text\n> A  \n> B\t\n> ```" },
  { "sc06_short_cjk", "第一段\n  第二段" },
  { "sc06_short_list", "- 第一条\n  这是说明\n- 第二条" },
  { "sc07_pipe_gutter", "│ Blockquote line one that is long enough to wrap\n│ onto a second line inside the terminal gutter." },
  { "sc08_sidebar_fence", "▎ ```text\n▎ A  \n▎ B\t\n▎ \n▎ ```" },
  { "sc08_thin_tilde", "▏ ~~~text\n▏ A  \n▏ B\t\n▏ ~~~" },
  { "sc10_colon_perm", "- 权限：\n  只读\n  可写\n  仅允许项目管理员修改此设置" },
  { "sc11_short_url", "https://example.com\n/Users/test/file.txt" },
  { "sc11_wrap_url", "https://github.com/example/project/blob/main\n/lib/utils.lua" },
  { "sc12_sel", "14 种易与 URL 重叠的 Unix 目录后缀（含 /lib/utils.lua、/dev/guide、/src/utils.lua、/docs/guide 等）：贴边折行（正文\n      cols=44/nil、列表 cols=46/nil）全部恢复为完整 URL；短 URL（https://example.com）下全部保持两行。" },
  { "sc13_yaml", "- jobs:\n  - steps:\n    - run: build" },
  { "sc13_tree024", "- 服务：\n  - API：\n    - 读" },
  { "sc13_tree048", "- 服务：\n    - API：\n        - 读" },
  { "sc13_tree159", " - 服务：\n     - API：\n         - 读" },
  { "sc13_ord_restart", "1. Ch1:\n  1. Sec1\n  2. Sec2" },
  { "sc14_py_cjk", "total = 当月订单金额 + 上月结转金额 + 其他渠道收入 + 补贴收入 + 手续费用\nnet = 总收入 - 退款金额" },
  { "sc14_cjk_call", "订单.创建(参数)\n总金额 = 单价 * 数量" },
  { "sc14_pwd", "这里是一段独立的操作说明，请在下一行执行对应的代码\n  pwd" },
  { "sc14_meta", "• 这是一条足够长的列表项说明，用于测试行尾达到宽度阈值时的参数写法例如\nkey= 赋值（不影响测试）。" },
  { "sc15_node", "You are on Node 22.\n2 packages need updates." },
  { "sc15_build", "Build 23.\n12 errors remain." },
  { "sc15_build_cap", "Build 23.\n12 Errors remain." },
  { "sc15_node_zh", "Node 22.\n2 个包需要更新。" },
  { "sc15_dec", "数值约为 3.\n14" },
  { "sc15_ver", "版本 v1.\n2 已发布" },
  { "sc16_pip_m", " 在安装最新版本之前，建议运行 python -m\n pip install -U pip 更新当前使用的工具。" },
  { "sc16_pip_u", "• 在安装最新版本之前，建议运行 python -m pip install -U\npip 更新当前使用的工具。" },
  { "sc16_standalone", "pip install -U pip" },
  { "sc17_plain", string.rep("a", 512) .. "\nnext" },
  { "sc17_dot", string.rep("a", 512) .. ".\nnext" },
  { "sc18_bullet", "• 下面是一段进一步解释本次配置修改的说明（正文\n  cols=44/nil）才生效。\n  接下来的说明。" },
  { "sc18_url_bullet", "• 需要更多信息时请先打开我们的在线文档\n  https://example.com\n  然后按照说明操作。" },
  { "sc18_prose3", "这是一个分行显示的技术方案，关于如何使用程序来测试\n  这里是关于终端复制的一段示例内容\n  接下来的说明。" },
  { "sc19_colon_sub", "- 选项：\n  这里是关于终端复制的一段示例内容\n  接下来的说明。" },
  { "sc19_colon_assign", "- 示例：\n  x=5\n  y=4\n  z=999" },
  { "sc21_pi42", " 请访问 https://example.com/guide/intro\n 了解本次发布的全部说明。" },
  { "sc21_pi60", "需要更多信息时请先打开我们的在线文档 https://example.com\n然后按照说明操作。" },
  { "sc21_zh_url", "https://zh.wikipedia.org/wiki/\n中文百科" },
  { "sc22_short_list", "- 选项说明\n" .. ("  尚未完成的任务\n"):rep(20) },
  { "atx_h1_prose", "# 这是一个非常长的中文一级标题用来验证超过六十五列后不会与紧跟其后的正文错误合并到同一行\n紧接着的正文段落第一行也足够长并且没有空行隔开，用来确认标题与正文之间保持换行。" },
  { "atx_prose_h2", "这段正文在接近终端宽度边缘的地方换行并且末尾暂时没有句号\n## 下一节标题" },
  { "atx_hash42", "See issue\n#42 for details." },
  { "atx_margin", "第一段正文内容足够清晰，从首字开始框选没有前导空格。\n\n  # 总结标题\n  第二段正文紧跟在标题下面并且保持统一的左外边距。" },
  { "atx_py_def2", "def foo():\n  # comment 1\n  # comment 2\n  return 1" },
  { "atx_yaml_c", "server:\n  # port setting\n  port: 8080\n  host: localhost" },
  { "md_table", "| Name | Width |\n| :--- | :---: |\n| foo  | 80    |" },
  { "box_table", "┌──┬──┐\n│a │b │\n└──┴──┘" },
  { "mixed_hr", "# Title\n---\nBody line one that is quite long and wraps\nonto line two cleanly.\n~~~lua\nlocal a = 1  \n~~~" },
  { "midline_phrase_sc", "IBM Plex Sans\n  SC" },
  { "wide_cjk_proper_sc", "  只把代码块改成 Maple Mono NF CN，正文和界面换回原来的 Sarasa Gothic SC（更纱黑体）或 IBM Plex Sans\n  SC（你本机也装了全字重）；" },
}

-- Documented intentional fix deltas vs frozen pre-refactor snapshot (SC-15 / SC-18 / SC-21 / cols>=96 wide guard / midline phrase wrap).
local INTENTIONAL_DELTAS = {
  sc15_build_cap = "Build 23.\n12 Errors remain.",
  sc15_node_zh = "Node 22.\n2 个包需要更新。",
  midline_phrase_sc = "IBM Plex Sans SC",
  wide_cjk_proper_sc = "只把代码块改成 Maple Mono NF CN，正文和界面换回原来的 Sarasa Gothic SC（更纱黑体）或 IBM Plex Sans SC（你本机也装了全字重）；",
}
local INTENTIONAL_SC_EXACT_DELTAS = {
  ["sc14_meta@40"] = "• 这是一条足够长的列表项说明，用于测试行尾达到宽度阈值时的参数写法例如\nkey= 赋值（不影响测试）。",
  ["sc14_meta@42"] = "• 这是一条足够长的列表项说明，用于测试行尾达到宽度阈值时的参数写法例如\nkey= 赋值（不影响测试）。",
  ["sc14_meta@54"] = "• 这是一条足够长的列表项说明，用于测试行尾达到宽度阈值时的参数写法例如\nkey= 赋值（不影响测试）。",
  ["sc14_meta@64"] = "• 这是一条足够长的列表项说明，用于测试行尾达到宽度阈值时的参数写法例如\nkey= 赋值（不影响测试）。",
  ["sc19_colon_sub@54"] = "- 选项：\n  这里是关于终端复制的一段示例内容\n  接下来的说明。",
  ["sc21_pi42@40"] = "请访问 https://example.com/guide/intro 了解本次发布的全部说明。",
  ["sc21_pi42@42"] = "请访问 https://example.com/guide/intro 了解本次发布的全部说明。",
  ["sc21_pi42@54"] = "请访问 https://example.com/guide/intro\n了解本次发布的全部说明。",
  ["sc21_pi42@64"] = "请访问 https://example.com/guide/intro\n了解本次发布的全部说明。",
  ["sc21_pi60@40"] = "需要更多信息时请先打开我们的在线文档 https://example.com 然后按照说明操作。",
  ["sc21_pi60@42"] = "需要更多信息时请先打开我们的在线文档 https://example.com 然后按照说明操作。",
  ["sc21_pi60@54"] = "需要更多信息时请先打开我们的在线文档 https://example.com 然后按照说明操作。",
  ["sc21_pi60@64"] = "需要更多信息时请先打开我们的在线文档 https://example.com 然后按照说明操作。",
  ["sc21_pi60@80"] = "需要更多信息时请先打开我们的在线文档 https://example.com\n然后按照说明操作。",
  ["sc21_pi60@false"] = "需要更多信息时请先打开我们的在线文档 https://example.com 然后按照说明操作。",
  ["mixed_hr@54"] = "# Title\n---\nBody line one that is quite long and wraps\nonto line two cleanly.\n~~~lua\nlocal a = 1  \n~~~",
  ["mixed_hr@64"] = "# Title\n---\nBody line one that is quite long and wraps\nonto line two cleanly.\n~~~lua\nlocal a = 1  \n~~~",
}
local INTENTIONAL_FIXTURE_DELTAS = {
  ["pi_tui_pad2_w60_raw.txt@80"] = "热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始，\n街角的小店已经坐满了早起的上班族。\n",
}

return function(test, eq, smart, mods, root_dir, skip)
  local unwrap = mods.unwrap
  local golden = dofile(root_dir .. "/tests/golden_baseline.lua")
  local baseline_smart = load_frozen_baseline_smart(root_dir, smart)
  local rec_cases = collect_recognition_cases(root_dir, smart)

  local fixture_cases, sc_cases = {}, {}
  for _, fname in ipairs(RAW_FIXTURES) do
    local raw = read_file(root_dir .. "/fixtures/" .. fname)
    if raw then
      for _, w in ipairs(WIDTHS) do
        fixture_cases[#fixture_cases + 1] = { raw = raw, cols = w, label = fname .. "@" .. tostring(w) }
      end
    end
  end
  for _, item in ipairs(SC_CORPUS) do
    for _, w in ipairs(WIDTHS) do
      sc_cases[#sc_cases + 1] = { name = item[1], raw = item[2], cols = w, label = item[1] .. "@" .. tostring(w) }
    end
  end

  test("invariant 1a: distributable golden baseline digests and SC exact outputs", function()
    eq(#rec_cases, #golden.rec, "recognition case count drift")
    for i, tc in ipairs(rec_cases) do
      local opts = tc.cols and { cols = tc.cols } or {}
      eq(digest(smart(tc.raw, opts)), golden.rec[i], "golden rec mismatch: " .. tc.label)
    end
    for _, tc in ipairs(fixture_cases) do
      local opts = tc.cols and { cols = tc.cols } or {}
      eq(digest(smart(tc.raw, opts)), golden.fixtures[tc.label], "golden fixture mismatch: " .. tc.label)
    end
    for _, tc in ipairs(sc_cases) do
      local opts = tc.cols and { cols = tc.cols } or {}
      local out = smart(tc.raw, opts)
      local g = golden.sc[tc.label]
      eq(g ~= nil, true, "missing golden sc entry: " .. tc.label)
      eq(out, g.exact, "golden sc exact mismatch: " .. tc.label)
      eq(digest(out), g.digest, "golden sc digest mismatch: " .. tc.label)
    end
  end)

  if baseline_smart then
    test("invariant 1b: local frozen pre-refactor snapshot cross-check", function()
      for _, tc in ipairs(rec_cases) do
        local opts = tc.cols and { cols = tc.cols } or {}
        eq(smart(tc.raw, opts), baseline_smart(tc.raw, opts), "frozen rec mismatch: " .. tc.label)
      end
      for _, tc in ipairs(fixture_cases) do
        local opts = tc.cols and { cols = tc.cols } or {}
        local got = smart(tc.raw, opts)
        local expected_delta = INTENTIONAL_FIXTURE_DELTAS[tc.label]
        if expected_delta ~= nil then
          eq(got, expected_delta, "intentional fixture delta mismatch: " .. tc.label)
        else
          eq(got, baseline_smart(tc.raw, opts), "frozen fixture mismatch: " .. tc.label)
        end
      end
      for _, tc in ipairs(sc_cases) do
        local opts = tc.cols and { cols = tc.cols } or {}
        local got = smart(tc.raw, opts)
        local expected_delta = INTENTIONAL_DELTAS[tc.name] or INTENTIONAL_SC_EXACT_DELTAS[tc.label]
        if expected_delta ~= nil then
          eq(got, expected_delta, "intentional delta mismatch: " .. tc.label)
        elseif tc.name == "sc18_url_bullet" or tc.name == "sc18_prose3" then
          -- Intentional SC-18 non-sentence-end improvements over pre-refactor snapshot.
          eq(got, tc.raw, "intentional SC-18 delta mismatch: " .. tc.label)
        else
          eq(got, baseline_smart(tc.raw, opts), "unexpected frozen sc mismatch: " .. tc.label)
        end
      end
    end)
  elseif os.getenv and os.getenv("REX_SMART_COPY_REQUIRE_FROZEN") == "1" then
    test("invariant 1b: local frozen pre-refactor snapshot cross-check", function()
      error("REX_SMART_COPY_REQUIRE_FROZEN=1 but backups/pre-refactor-baseline is absent")
    end)
  else
    skip("invariant 1b: local frozen pre-refactor snapshot cross-check", "backups/pre-refactor-baseline absent")
  end

  test("invariant 2: idempotency across full corpus", function()
    for _, tc in ipairs(rec_cases) do
      local opts = tc.cols and { cols = tc.cols } or {}
      local once = smart(tc.raw, opts)
      eq(smart(once, opts), once, "non-idempotent: " .. tc.label)
    end
    for _, tc in ipairs(fixture_cases) do
      local opts = tc.cols and { cols = tc.cols } or {}
      local once = smart(tc.raw, opts)
      eq(smart(once, opts), once, "non-idempotent: " .. tc.label)
    end
    for _, tc in ipairs(sc_cases) do
      local opts = tc.cols and { cols = tc.cols } or {}
      local once = smart(tc.raw, opts)
      eq(smart(once, opts), once, "non-idempotent: " .. tc.label)
    end
  end)

  test("invariant 3: content integrity (non-whitespace payload preserved)", function()
    for _, tc in ipairs(rec_cases) do
      local opts = tc.cols and { cols = tc.cols } or {}
      eq(payload(smart(tc.raw, opts)), payload(strip_uniform_sidebar_ws(tc.raw)), "payload changed: " .. tc.label)
    end
    for _, tc in ipairs(fixture_cases) do
      local opts = tc.cols and { cols = tc.cols } or {}
      eq(payload(smart(tc.raw, opts)), payload(strip_uniform_sidebar_ws(tc.raw)), "payload changed: " .. tc.label)
    end
    for _, tc in ipairs(sc_cases) do
      local opts = tc.cols and { cols = tc.cols } or {}
      eq(payload(smart(tc.raw, opts)), payload(strip_uniform_sidebar_ws(tc.raw)), "payload changed: " .. tc.label)
    end
  end)

  test("invariant 4: structural integrity & SC-19 diagnose completeness across SC_CORPUS", function()
    local struct_cases = {
      "```lua\nlocal a = 1  \n  local b = 2\t\n\n```",
      "~~~text\nline 1  \nline 2\t\n~~~",
      "| A | B |\n| - | - |\n| 1 | 2 |",
      "┌───┬───┐\n│ A │ B │\n├───┼───┤\n│ 1 │ 2 │\n└───┴───┘",
      "# H1\n## H2\n---\n───",
      "- jobs:\n  - steps:\n    - run: build",
      "- 服务：\n    - API：\n        - 读",
      "1. Ch1:\n  1. Sec1\n  2. Sec2",
      "def foo():\n    # c1\n    # c2\n    return 1",
    }
    for i, raw in ipairs(struct_cases) do
      for _, w in ipairs({ 40, 80, 147, false }) do
        local opts = w and { cols = w } or {}
        eq(smart(raw, opts), raw, "structural drift case=" .. i .. " w=" .. tostring(w))
      end
    end

    -- Verify strict SC-19 diagnose invariants across the full SC_CORPUS.
    for _, item in ipairs(SC_CORPUS) do
      for _, w in ipairs({ 42, 80, 147, false }) do
        local opts = w and { cols = w } or {}
        local label = item[1] .. "@" .. tostring(w)
        local rep = unwrap.diagnose(item[2], opts)
        eq(rep.output, smart(item[2], opts), "diagnose output mismatch: " .. label)
        eq(#rep.boundaries, math.max(0, rep.lines_in - 1), "diagnose boundary count mismatch: " .. label)
        local joins = 0
        for idx, b in ipairs(rep.boundaries) do
          eq(b.from_line, idx, "diagnose from_line: " .. label)
          eq(b.to_line, idx + 1, "diagnose to_line: " .. label)
          if b.decision ~= "KEEP" then joins = joins + 1 end
        end
        eq(joins, rep.lines_in - rep.lines_out, "diagnose join_count mismatch: " .. label)
      end
    end
  end)

  test("invariant 5: relative linear performance stability (CJK & SC-17 long ASCII)", function()
    local function time_fn(fn)
      local t0 = os.clock()
      fn()
      return os.clock() - t0
    end
    local cjk_line = "热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始，街角的小\n"
    local raw10, raw40 = cjk_line:rep(10), cjk_line:rep(40)
    local t10 = time_fn(function() for _ = 1, 3 do smart(raw10, { cols = 64 }) end end)
    local t40 = time_fn(function() for _ = 1, 3 do smart(raw40, { cols = 64 }) end end)
    local ratio_cjk = t40 / math.max(t10, 0.001)
    eq(ratio_cjk < 12, true, string.format("CJK 4x line count scaled %.2fx (expected near-linear)", ratio_cjk))

    local s2048 = string.rep("a", 2048) .. ".\nnext"
    local s8192 = string.rep("a", 8192) .. ".\nnext"
    local ta = time_fn(function() for _ = 1, 3 do smart(s2048, { cols = 80 }) end end)
    local tb = time_fn(function() for _ = 1, 3 do smart(s8192, { cols = 80 }) end end)
    local ratio_ascii = tb / math.max(ta, 0.001)
    eq(ratio_ascii < 12, true, string.format("ASCII 4x len scaled %.2fx (expected near-linear)", ratio_ascii))
  end)
end
