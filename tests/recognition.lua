-- Standalone differential experiment: lua tests/recognition.lua [root] [naive|detail|check]
-- Pass the unmodified tree as root to exercise exactly the same inputs against it.
local root = arg[1] or "."
package.path = root .. "/lua/?.lua;" .. package.path
local smart = require("rex_smart_copy.unwrap").smart_copy
local c = require("rex_smart_copy.classify")
local u = require("rex_smart_copy.utf8")
if arg[2] == "naive" then
  -- Control only: waive the assignment score whenever a line contains CJK.
  local original = c.code_score
  c.code_score = function(s)
    if s:match("^%s*[%a_][%w_%.%[%]]*%s*[%+%-%*/]?=%s*[^=]") and u.has_cjk(s) then return 0 end
    return original(s)
  end
end

-- Locate every break by its byte offset in the whitespace-free payload. This
-- detects a lost hard break even when a missed join leaves the line count equal.
local function breaks(s)
  local r, n = {}, 0
  for line in s:gmatch("([^\n]*)\n") do
    n = n + #line:gsub("%s", "")
    r[n] = (r[n] or 0) + 1
  end
  return r
end

local results, order = {}, {}
local function probe(name, cols, raw, expected)
  expected = expected or raw
  local opts = { cols = cols or nil }
  local actual = smart(raw, opts)
  local repeat_ok = smart(actual, opts) == actual
  if not results[name] then
    results[name] = { 0, 0, 0, 0, 0, 0, 0, 0 }
    order[#order + 1] = name
  end
  local row = results[name]
  local source, want, got = breaks(raw), breaks(expected), breaks(actual)
  assert(raw:gsub("%s", "") == expected:gsub("%s", ""), "invalid expectation: " .. name)
  assert(actual:gsub("%s", "") == expected:gsub("%s", ""), "payload changed: " .. name)
  local miss, over = 0, 0
  for pos, count in pairs(source) do
    local w, g = want[pos] or 0, got[pos] or 0
    row[3], row[5] = row[3] + count - w, row[5] + w
    miss, over = miss + math.max(0, g - w), over + math.max(0, w - g)
  end
  row[1], row[2] = row[1] + 1, row[2] + (actual == expected and 1 or 0)
  row[4], row[6] = row[4] + miss, row[6] + over
  if miss + over == 0 and actual ~= expected then row[7] = row[7] + 1 end
  if not repeat_ok then row[8] = row[8] + 1 end
  if arg[2] == "detail" and (actual ~= expected or not repeat_ok) then
    local function show(s) return (s:gsub("\n", "↵")) end
    print(name, opts.cols or "nil", show(raw), show(expected), show(actual), repeat_ok)
  end
end

local a = "14 种易与 URL 重叠的 Unix 目录后缀（含 /lib/utils.lua、/dev/guide、/src/utils.lua、/docs/guide 等）：贴边折行（正文"
local b = "cols=44/nil、列表 cols=46/nil）全部恢复为完整 URL；短 URL（https://example.com）下全部保持两行。"
local tail = "\n• 9 种严格本地前缀（含 /Users/test/file.txt、~/、./、../、/System/ 等）：所有宽度下均保持与 URL 分行。\n• 路径到路径对照组均保持分行。"
for _, cols in ipairs({ 131, 124, false }) do
  probe("paste", cols, a .. "\n      " .. b, a .. " " .. b)
  for _, style in ipairs({ { "hanging", 4, 6 }, { "aligned", 5, 5 } }) do
    local pad = string.rep(" ", style[2])
    local raw = pad .. "• " .. a .. "\n" .. string.rep(" ", style[3]) .. b .. tail:gsub("\n", "\n" .. pad)
    probe(style[1], cols, raw, "• " .. a .. " " .. b .. tail)
  end
end

local lead = "使用下面这些示例来比较不同设置下的结果，请将正文设为"
local layouts = { { "", "" }, { "", "      " }, { "• ", "  " }, { "10) ", "    " }, { "- [x] ", "      " } }
for _, key in ipairs({ "width=80", "timeout=30", "cfg.wrap.width=100", "_ratio=-0.25", "mode=fast",
    "max_jobs = 3", "window=44/nil", "v2.delay_ms=1500ms", "cache.enabled=true" }) do
  for _, layout in ipairs(layouts) do
    for _, cols in ipairs({ 56, 64, false }) do
      local left = layout[1] .. lead
      local right = key .. " 时检查是否生效。"
      probe("plain", cols, left .. "\n" .. layout[2] .. right, left .. " " .. right)
      left, right = left .. "（示例", key .. "、列表自动）后重试。"
      probe("paired", cols, left .. "\n" .. layout[2] .. right, left .. " " .. right)
    end
  end
  local right = key .. "，随后重试。"
  probe("punctuation", 58, lead .. "\n" .. right, lead .. " " .. right)
end

for _, indent in ipairs({ "", " ", "  ", "\t", "      ", "        " }) do
  for _, cols in ipairs({ 44, 80, 131, false }) do
    for _, left in ipairs({ "检查是否生效（正文", "（正文", "• 请比较（图（甲）中的正文" }) do
      local right = "view.mode=auto、列表为手动）即可。"
      probe("selection", cols, left .. "\n" .. indent .. right, left .. " " .. right)
    end
  end
end

for _, cols in ipairs({ 44, 80, false }) do
  for _, part in ipairs({
    { "• 这一批任务（正文", "宽度不变，列表自动）全部通过。", "" },
    { "• 这一批任务（正文", "width 80、列表自动）全部通过。", " " },
    { "• 这一批任务（", "mode=auto、列表自动）全部通过。", "" },
    { "1. 这一批任务【显示", "cfg.level=2、列表自动】生效。", " " },
    { "- 这一批任务(正文", "limit=50、列表自动)全部通过。", " " },
    { "- 这一批任务（正文", "cols=44、列表 cols=46）全部通过。", " " },
  }) do
    local after = "\n下一段独立说明。\n- 新建任务。"
    probe("list-edges", cols, part[1] .. "\n" .. part[2] .. after, part[1] .. part[3] .. part[2] .. after)
  end
  probe("list-edges", cols, "- 选项：\n  具体设置（正文\n  size=2 时启用）立刻生效。",
    "- 选项：\n  具体设置（正文 size=2 时启用）立刻生效。")
  probe("list-edges", cols, "- 外层\n  - 指定（示例\n  color=blue、主色不变）再确认。\n- 结束。",
    "- 外层\n  - 指定（示例 color=blue、主色不变）再确认。\n- 结束。")
end

-- Every cut in one ASCII parameter. The oracle is the unsplit source, not
-- a rule about which side of the break is classified as a code line.
local param = "render.wrap_ms=30/nil"
for _, bullet in ipairs({ "", "• " }) do
  local left, right = bullet .. "请留意下一项中的设置是否会影响换行（正文 ", "、列表自动）均能正常显示。"
  for cut = 0, #param do
    local before = (left .. param:sub(1, cut)):gsub(" $", "")
    local after = param:sub(cut + 1) .. right
    local raw = before .. "\n" .. (bullet == "" and "" or "  ") .. after
    for _, cols in ipairs({ 40 + (bullet == "" and 0 or 2) + (cut == 0 and 0 or 1 + cut), false }) do
      probe("cuts", cols, raw, left .. param .. right)
    end
  end
end

-- Independent toy typesetter for this fixed alphabet: each Han character or
-- fullwidth punctuation takes two cells; keep each ASCII word intact. This is
-- not Pi. Its only output is line breaks, never the expected answer.
local function wrap(s, width, marker, hang)
  local line, used, i, out = marker, #marker, 1, {}
  while i <= #s do
    local space = s:sub(i, i) == " " and " " or ""
    i = i + #space
    local word = s:sub(i):match("^[%w_.=/]+")
    local atom, w = word or s:sub(i, i + 2), word and #word or 2
    if used + #space + w > width then
      out[#out + 1] = line
      line, used, space = hang, #hang, ""
    end
    line, used, i = line .. space .. atom, used + #space + w, i + #atom
  end
  out[#out + 1] = line
  return table.concat(out, "\n")
end

for _, text in ipairs({
  "为了测试折行逻辑是否正确，请依次设置编辑器的参数 wrap.width=80 并比较结果，然后将重试次数改为 max_retry=3 再测试一次。",
  "我们用两组终端设置来测试粘贴结果（正文 view.width=60、列表 view.width=64）并比较两者的内容是否完全一致。",
}) do
  for _, marker in ipairs({ "", "1. " }) do
    for width = 40, 92 do
      local raw = wrap(text, width, marker, string.rep(" ", #marker))
      for _, cols in ipairs({ width, false }) do
        probe("sweep", cols, raw, marker .. text)
      end
    end
  end
end

local path_lead = "你可以先把输出目录临时设置成"
local path_text = "target=/var/tmp/export，然后再运行一次验证命令。"
for _, cols in ipairs({ 42, 44, false }) do
  local raw = path_lead .. "\n target=/var/tmp/export，然后再运行一次验\n 证命令。"
  probe("path-value", cols, raw, path_lead .. " " .. path_text)
end
for _, cols in ipairs({ 50, 56, 64, 72, false }) do
  for _, layout in ipairs({ { "", "" }, { "", " " }, { "- ", "  " } }) do
    local start = layout[1] .. path_lead
    probe("path-value", cols, start .. "\n" .. layout[2] .. path_text, start .. " " .. path_text)
    local right = "output.dir=/opt/cache/v2、临时文件留在本地。"
    probe("path-value", cols, start .. "\n" .. layout[2] .. right, start .. " " .. right)
  end
end

-- Intentionally put a real comment/string containing the matching Chinese
-- parenthesis after a long lead, so a loose "has CJK" or "find ）" test fails.
local open = "请留意下一项中的设置是否会影响换行（正文"
for _, cols in ipairs({ 42, 80, false }) do
  for _, layout in ipairs({ { "", "" }, { "", "      " }, { "- ", "  " }, { "• ", "" } }) do
    for _, s in ipairs({ 'cols=44', 'PATH=/usr/bin', 'cfg.name="中文说明）"', "title = '中文）'",
        'name=[[中文说明）]]', 'name = f"中文内容）"', 'text = format("中文）")', 'cfg.n += 1',
        'x=3 -- 这是注释）', 'x=3 # 这是注释）', 'x=1; print("输出）")', 'x=4 // 中文注释）',
        'x=3--中文注释）', 'x=4//中文注释）', 'x=4) # 中文注释）', 'x=5#中文注释）',
        'x=3--TODO 中文注释）', 'x=4//TODO 中文注释）', 'x=4--TODO、中文注释）',
        'msg=abc中文名称', 'name=中文字符串', 'title=1.."带括号（文字）"', 'val=中文变量（备注）',
        'x=4 /* 中文注释） */', 'user.id = obj["中文）"]', 'config.value = 3 + foo("中文）")' }) do
      probe("assign-code", cols, layout[1] .. open .. "\n" .. layout[2] .. s)
    end
    for _, s in ipairs({ 'LANG=C echo "中文）"', 'A=1 B=2 run --title 中文）', 'git commit -m "中文）"',
        'curl -H "中文）" https://example.org', 'python3 app.py --title 中文）', 'export X="中文）"',
        'target=/var/tmp/export', 'output.dir=/opt/cache/v2', 'target=/var/tmp/export # 中文）',
        'PATH=/usr/bin echo "中文）"', 'target=/var/tmp/export 中文命令）', 'PATH=/usr/bin、中文文件）',
        'target=/var/tmp/export sh -c "echo 中文）"', 'target=/tmp/data && echo "中文）"',
        '$ echo "中文）"', '% cat ./示例', 'echo "宽度）"', 'local title = "中文）"' }) do
      probe("command", cols, layout[1] .. open .. "\n" .. layout[2] .. s)
    end
  end
  for _, raw in ipairs({
    'cols=44\nrows=20', 'PATH=/usr/bin\nLANG=zh_CN.UTF-8', 'label = "一（"\nname="二）"',
    'def foo():\n    title = "中文文字（"\n    return title', 'settings:\n  width: 80\n  name: 中文',
    '```lua\n' .. open .. '\n  mode=fast、标题自动）继续。\n```', '~~~\n' .. open .. '\n  mode=fast、标题自动）继续。',
    '| 表头 | 显示（正文 |\n| 模式 | mode=fast） |', 'local msg = "中文（正文"\n  mode=fast、列表不变）说明。',
    open .. '\n\nmode=fast、列表不变）说明。', open .. '\n---\nmode=fast、列表不变）说明。',
    '- 仅显示列表：\n  width=80 时使用默认值。', '- 标题\n独立段落从这里开始。',
    '- ' .. lead .. '\nmode=fast 表示一个独立段落。', '- ' .. open .. '）\nmode=fast（默认）时保持原样。',
    '# ' .. open .. '\nmode=fast、列表不变）说明。', '- ' .. open .. '\n独立说明（内部配对）。',
    '- ' .. open .. '\nwidth=80、列表（默认）保持原样。', '- ' .. open .. '\nwidth=80、列表不变】后独立说明。',
    '- ' .. open .. '\n  -- 中文说明）', '- ' .. open .. '\ngit diff -- "中文）"',
    '- ' .. open .. '\nmode=fast（默认）后独立说明。', '- ' .. open .. '\n• mode=fast、列表不变）说明。',
    '- ' .. open .. '\n  - mode=fast、列表不变）说明。', '- 顶层\n    - ' .. open .. '\nmode=fast、列表不变）说明。',
    lead .. '。\nwidth=80 时生效。', lead .. '：\n  width=80 时生效。', '说明\n  mode=fast 时有效。',
    '字段=独立条目\n另一段文字', '小结\n  name="真正的中文字符串"',
  }) do
    probe("boundaries", cols, raw)
  end
end

-- Stress set, reported separately from the development checks. This renderer
-- moves a *whole* space-delimited word, including the Chinese suffix. Choose
-- the narrowest and widest two-line fits, plus the no-width observation.
local acceptance = #order
local function cells(s)
  local _, han = s:gsub("[\224-\239][\128-\191][\128-\191]", "")
  return #s - han -- all non-ASCII chars in this set are three bytes, two cells
end
for _, left in ipairs({ "请检查这些配置项有没有作用，正文", "后续步骤只需打开以下配置项，将超时时间设成",
    "我们需要检查一段技术说明，此时正文", "使用多个宽度测试是否能保留格式，窄屏和宽屏均设置",
    "将该文件的默认参数设置成", "在本次测试中使用的命令行选项设置为" }) do
  for _, right in ipairs({ "x=4、列表 y=5，在有列宽和无列宽时保持一致。", "width=80，随后将目标参数的默认值存储到文件中。",
      "timeout=30 并等待服务生效。", "config.render.scrolling=true 以检查内容。", "limit=10、超时限制 timeout=15，最后逐项检查设置。",
      "panel.padding=1、外边距为两格，结果正常。", "cfg.cache.enabled=on 时执行下一步。" }) do
    local low = math.max(cells(left), cells(right))
    local high = cells(left) + cells(right:match("^%S+"))
    if low <= high then
      for _, cols in ipairs(low < high and { low, high, false } or { low, false }) do
        probe("word-wrap", cols, left .. "\n" .. right, left .. " " .. right)
      end
    end
  end
end

local sentence = "接下来我们比较不同终端中的粘贴结果，正文参数设为"
local last = "sample=4 时仍需观察。"
local complete = sentence .. " " .. last
probe("mixed", cells(complete), complete .. "\n下一句接着写。", complete .. "下一句接着写。")
for _, cols in ipairs({ 54, false }) do
  for _, pad in ipairs({ "", "  " }) do
    for _, after in ipairs({ "\n下一段完全独立。", "\nkey=other", "\n  key=other", "\n• 下一项独立。",
        '\nname="标题"\ncols=50\nrows=60\nfont=auto' }) do
      probe("mixed", cols, sentence .. "\n" .. pad .. last .. after, sentence .. " " .. last .. after)
    end
  end
end

-- Deliberately underdetermined snippets: record alternatives separately; no
-- scoring against the acceptance set. Also try exactly the same bytes with two
-- different user intentions, and a word which could be a partial identifier.
for _, pair in ipairs({
    { "• " .. lead, "timeout=30 时生效。" }, { "正文", "width=80 时有效。" },
    { "只看到选区的末尾", "timeout=30" }, { "右侧说明被截掉（正文", "timeout=30" },
    { "请按照这组示例设置标题", 'name="中文" 时有效。' }, { "Set the default to", "time=20 for slow devices." },
}) do
  probe("ambiguous-join", 80, pair[1] .. "\n" .. pair[2], pair[1] .. " " .. pair[2])
end
local example = "timeout=30 时生效。"
probe("ambiguous-join", 54, lead .. "\n" .. example, lead .. " " .. example)
probe("ambiguous-keep", 54, lead .. "\n" .. example)
probe("ambiguous-join", 56, lead .. " test\n" .. example, lead .. " test " .. example)

local failed = 0
print("group\tcases\texact\tsoft\tmissed\thard\tfalse\tspace-only\tnon-idempotent")
for i, name in ipairs(order) do
  if i == acceptance + 1 then print("-- stress and ambiguous interpretations (report only) --") end
  local row = results[name]
  print(name .. "\t" .. table.concat(row, "\t"))
  if i <= acceptance then failed = failed + row[1] - row[2] + row[8] end
end
if arg[2] == "check" and failed > 0 then os.exit(1) end
