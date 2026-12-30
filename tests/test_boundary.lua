-- Unit tests for prose boundaries (Chinese, English, mixed), live pastes,
-- generalization matrix, SC-01/SC-06, and dev-only diagnostics API.

return function(test, eq, smart, mods)
  local unwrap = mods.unwrap
  local classify = mods.classify
  local boundary = mods.boundary

  test("chinese: user exact mid-line selection example (no cols)", function()
    local raw = "热气从锅\n  沿升起，混着豆浆和油条的气味。新的\n  一天已经开始。"
    eq(smart(raw), "热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始。")
  end)

  test("chinese: user exact mid-line selection example (cols=80)", function()
    local raw = "热气从锅\n  沿升起，混着豆浆和油条的气味。新的\n  一天已经开始。"
    eq(smart(raw, { cols = 80 }), "热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始。")
  end)

  test("chinese: uniform 2-space margin wrapped at 40 cols", function()
    local raw = table.concat({
      "  这是一个用于测试终端软换行的中文长段落",
      "  当用户在浏览器或者编辑器里粘贴时希望它",
      "  能自动恢复成一段完整而且通顺的文字。",
    }, "\n")
    eq(smart(raw, { cols = 42 }), "这是一个用于测试终端软换行的中文长段落当用户在浏览器或者编辑器里粘贴时希望它能自动恢复成一段完整而且通顺的文字。")
  end)

  test("chinese: uniform 4-space margin wrapped at 60 cols", function()
    local raw = table.concat({
      "    清晨的阳光洒在窗台上，远处的城市逐渐苏醒过来。街道上的",
      "    行人和车辆慢慢多了起来，咖啡店门口也飘出熟悉的香味。",
    }, "\n")
    eq(smart(raw, { cols = 62 }), "清晨的阳光洒在窗台上，远处的城市逐渐苏醒过来。街道上的行人和车辆慢慢多了起来，咖啡店门口也飘出熟悉的香味。")
  end)

  test("chinese: wrap right after fullwidth period at width edge", function()
    local raw = table.concat({
      "这是一个非常长的中文句子，它刚好在行尾处结束句号。",
      "紧接着的第二句话应该和第一句合并到同一个自然段里。",
    }, "\n")
    eq(smart(raw, { cols = 50 }), "这是一个非常长的中文句子，它刚好在行尾处结束句号。紧接着的第二句话应该和第一句合并到同一个自然段里。")
  end)

  test("chinese: preserve intentional short lines / poetry (no cols)", function()
    local raw = table.concat({
      "床前明月光",
      "疑是地上霜",
      "举头望明月",
      "低头思故乡",
    }, "\n")
    eq(smart(raw), raw)
  end)

  test("chinese: preserve intentional short lines with sentence end", function()
    local raw = table.concat({
      "这是第一行内容。",
      "这是第二行内容。",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("chinese: preserve colon label with indented short lines", function()
    local raw = table.concat({
      "说明：",
      "  内容一",
      "  内容二",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("chinese: smart quotes adjacent to CJK join with empty string", function()
    local raw = table.concat({
      "他说“",
      "  今天天气真好，我们去公园散步吧！”",
    }, "\n")
    eq(smart(raw), "他说“今天天气真好，我们去公园散步吧！”")
  end)

  test("english: standard 80-col wrapped paragraph", function()
    local raw = table.concat({
      "This is a long English paragraph copied from a terminal window that wraps",
      "prose lines strictly around eighty columns so that every wrapped break",
      "should be joined back together with single spaces cleanly.",
    }, "\n")
    eq(
      smart(raw, { cols = 80 }),
      "This is a long English paragraph copied from a terminal window that wraps prose lines strictly around eighty columns so that every wrapped break should be joined back together with single spaces cleanly."
    )
  end)

  test("english: narrow 54-col window wrapping", function()
    local raw = table.concat({
      "Narrow terminal panes wrap sentences aggressively",
      "when the user puts an editor and an agent side by",
      "side on a laptop screen.",
    }, "\n")
    eq(
      smart(raw, { cols = 54 }),
      "Narrow terminal panes wrap sentences aggressively when the user puts an editor and an agent side by side on a laptop screen."
    )
  end)

  test("english: wide 120-col window with inner 76-col prose cap", function()
    local raw = table.concat({
      "Even when the terminal window is stretched to one hundred twenty columns,",
      "many terminal user interfaces cap prose width around seventy-six columns",
      "so that paragraphs remain comfortable to read on wide monitors.",
    }, "\n")
    eq(
      smart(raw, { cols = 120 }),
      "Even when the terminal window is stretched to one hundred twenty columns, many terminal user interfaces cap prose width around seventy-six columns so that paragraphs remain comfortable to read on wide monitors."
    )
  end)

  test("english: wide 120-col window wrapping at full width", function()
    local raw = table.concat({
      "When the terminal renders prose across the full width of a one hundred twenty column window without any inner cap,",
      "lines wrap only after reaching the right margin of the pane itself.",
    }, "\n")
    eq(
      smart(raw, { cols = 120 }),
      "When the terminal renders prose across the full width of a one hundred twenty column window without any inner cap, lines wrap only after reaching the right margin of the pane itself."
    )
  end)

  test("english: preserve intentional short lines", function()
    local raw = table.concat({
      "First short line here.",
      "Second short line here.",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("english: preserve intentional paragraph break on short line without blank line", function()
    local raw = table.concat({
      "This paragraph ends early.",
      "And this next paragraph starts on a new line even without a blank line between them.",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("english: ambiguous two 63-col sentences without cols preserved conservatively", function()
    local raw = table.concat({
      "The quick brown fox jumps over the lazy dog near the riverbank.",
      "Then it walked back home quietly through the tall green grass.",
    }, "\n")
    eq(smart(raw), raw)
  end)

  test("english: mid-line selection start with 2-space continuation", function()
    local raw = table.concat({
      "rising from the",
      "  pot, mixing with the aroma of soy milk and crispy dough sticks. A new",
      "  day has already begun.",
    }, "\n")
    eq(
      smart(raw, { cols = 80 }),
      "rising from the pot, mixing with the aroma of soy milk and crispy dough sticks. A new day has already begun."
    )
  end)

  test("mixed: Chinese and English preserves natural spacing without gluing", function()
    local raw = table.concat({
      "这个工具使用",
      "  Python 编写，并且可以在 Rex",
      "  终端中通过 Lua 插件直接调用。",
    }, "\n")
    eq(smart(raw, { cols = 80 }), "这个工具使用 Python 编写，并且可以在 Rex 终端中通过 Lua 插件直接调用。")
  end)

  test("mixed: CJK punctuation before and after English has no extra space", function()
    local raw = table.concat({
      "请检查配置文件（",
      "  config.lua）中的设置，例如：",
      "  timeout 参数。",
    }, "\n")
    eq(smart(raw), "请检查配置文件（config.lua）中的设置，例如：timeout 参数。")
  end)

  test("regression SC-01: 40-line and 100-line CJK paragraph exactness and multi-line URL", function()
    local line = "热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始，街角的小"
    for _, n in ipairs({ 5, 10, 20, 40, 100 }) do
      eq(smart((line .. "\n"):rep(n), { cols = 64 }), line:rep(n) .. "\n")
    end
    local url_raw = table.concat({
      "https://www.superlogical.com/rex/docs/reference/very/",
      "deeply/nested/path/segments/for/testing/multi/line/",
      "unwrap/behavior?alpha=1&beta=2#section",
    }, "\n")
    eq(
      smart(url_raw, { cols = 54 }),
      "https://www.superlogical.com/rex/docs/reference/very/deeply/nested/path/segments/for/testing/multi/line/unwrap/behavior?alpha=1&beta=2#section"
    )
  end)

  test("regression SC-06: short Chinese indented lines and short list items preserved", function()
    local short_prose = "第一段\n  第二段"
    eq(smart(short_prose, { cols = 80 }), short_prose)
    eq(smart(short_prose), short_prose)
    local short_list = "- 第一条\n  这是说明\n- 第二条"
    eq(smart(short_list, { cols = 80 }), short_list)
    eq(smart(short_list), short_list)
    local short_colon_list = "- 标题：\n  第一项\n  第二项"
    eq(smart(short_colon_list, { cols = 80 }), short_colon_list)
    eq(smart(short_colon_list), short_colon_list)
    local user_raw = "热气从锅\n  沿升起，混着豆浆和油条的气味。新的\n  一天已经开始。"
    local user_exp = "热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始。"
    eq(smart(user_raw, { cols = 80 }), user_exp)
    eq(smart(user_raw), user_exp)
  end)

  test("regression agy live paste 1 & 2: flush-aligned list continuations and mid-line outer margin", function()
    local p1_raw = table.concat({
      "1. 快捷键执行与列表层级保护正常：Cmd+Option+C 已无报错正常执行，而且父级 • 和下面两条缩进的子级 •",
      "  都被正确识别为独立列表项，没有被误合并成一行（第 1 行因为鼠标从 • 起选是 0 前导空格，下面两条保留了嵌套缩进）。",
      "  2. 提醒一个小细节（你可以再测一下“真正折行”的段落）：从你的截图看，当前窗口很宽（约 147",
      "  列），选中的这三条本身在屏幕上每一条都刚好占一行、没有发生跨行折断——所以这里主要验证了“不报错 + 不误合嵌套列表”。",
    }, "\n")
    local p1_exp = table.concat({
      "1. 快捷键执行与列表层级保护正常：Cmd+Option+C 已无报错正常执行，而且父级 • 和下面两条缩进的子级 • 都被正确识别为独立列表项，没有被误合并成一行（第 1 行因为鼠标从 • 起选是 0 前导空格，下面两条保留了嵌套缩进）。",
      "2. 提醒一个小细节（你可以再测一下“真正折行”的段落）：从你的截图看，当前窗口很宽（约 147 列），选中的这三条本身在屏幕上每一条都刚好占一行、没有发生跨行折断——所以这里主要验证了“不报错 + 不误合嵌套列表”。",
    }, "\n")
    eq(smart(p1_raw, { cols = 147 }), p1_exp)
    eq(smart(p1_raw), p1_exp)
    eq(smart("  " .. p1_raw, { cols = 147 }), p1_exp)

    local p2_raw = table.concat({
      "• lua/rex_smart_copy/classify.lua：",
      '      • 新增纯 Lua 5.1 的 inspect_inline_head(rest)，统一提取行首内联赋参（支持 :port、44/nil、~/...、/path、[1,2]、短 ASCII 引号标量）、平衡函数/方法调用（print(value)、require("foo")、console.',
      "      log(x)）与反引号片段，严格限制分隔空白不超过单个空格（杜绝两列表格误合 CE-8），排除注释/shell 操作符/环境变量命令；",
      "      • 将 rex 移入 AMBIG_SHELL_CMDS（带 REX_SUBCMDS 校验，解决 rex 配置... 误判代码 CE-11）；修复中文行尾 (A) / (https://...)",
      "      被误加 +3 代码分的问题（CE-2 / CE-12）。",
      "  • lua/rex_smart_copy/unwrap.lua：",
      "      • 缓存每行 code_score，并实现忽略引号/注释的块级前向定界符栈 analyze_chunk_delimiters（覆盖（）、()、【】、「」、『』、《》，兼容 1) 序号不误清栈 CE-7，支持 3+ 行跨行括号 CE-14/CE-14b）；",
      "      • 共享 inline_wrap_separator 至正文、代码密度投票（仅豁免关联端点）与列表续行（含同级对齐列表 CE-13/CE-",
      "      14b），传递段落散文语境（CE-4/CE-5），保护宽屏内部独立多行括号块（CE-9b）；",
      "      • 安全词内切点恢复（常见英文词保护 + 显式列宽 aw >= width - 1，根治 forlayout.width=80 吞空格 CE-1/CE-",
      "      1b）与双折行单元宽度模型（兼顾 Pi 东亚折行与纯空白分词长串，消除 CE-18 误合并）。",
      "  • 测试与文档：新增 tests/recognition.lua（保留 suite 全部 1,547 项开发断言不变），在 tests/run_tests.lua 补齐 SC-",
      "  12、print(value) 与 CE-1..CE-18 回归，并同步更新 README.md（ISSUES.md 与 docs/recognition.* 保持原样未改）。",
    }, "\n")
    local p2_exp = table.concat({
      "• lua/rex_smart_copy/classify.lua：",
      '    • 新增纯 Lua 5.1 的 inspect_inline_head(rest)，统一提取行首内联赋参（支持 :port、44/nil、~/...、/path、[1,2]、短 ASCII 引号标量）、平衡函数/方法调用（print(value)、require("foo")、console.log(x)）与反引号片段，严格限制分隔空白不超过单个空格（杜绝两列表格误合 CE-8），排除注释/shell 操作符/环境变量命令；',
      "    • 将 rex 移入 AMBIG_SHELL_CMDS（带 REX_SUBCMDS 校验，解决 rex 配置... 误判代码 CE-11）；修复中文行尾 (A) / (https://...) 被误加 +3 代码分的问题（CE-2 / CE-12）。",
      "• lua/rex_smart_copy/unwrap.lua：",
      "    • 缓存每行 code_score，并实现忽略引号/注释的块级前向定界符栈 analyze_chunk_delimiters（覆盖（）、()、【】、「」、『』、《》，兼容 1) 序号不误清栈 CE-7，支持 3+ 行跨行括号 CE-14/CE-14b）；",
      "    • 共享 inline_wrap_separator 至正文、代码密度投票（仅豁免关联端点）与列表续行（含同级对齐列表 CE-13/CE-14b），传递段落散文语境（CE-4/CE-5），保护宽屏内部独立多行括号块（CE-9b）；",
      "    • 安全词内切点恢复（常见英文词保护 + 显式列宽 aw >= width - 1，根治 forlayout.width=80 吞空格 CE-1/CE-1b）与双折行单元宽度模型（兼顾 Pi 东亚折行与纯空白分词长串，消除 CE-18 误合并）。",
      "• 测试与文档：新增 tests/recognition.lua（保留 suite 全部 1,547 项开发断言不变），在 tests/run_tests.lua 补齐 SC-12、print(value) 与 CE-1..CE-18 回归，并同步更新 README.md（ISSUES.md 与 docs/recognition.* 保持原样未改）。",
    }, "\n")
    eq(smart(p2_raw, { cols = 147 }), p2_exp)
    eq(smart(p2_raw), p2_exp)
    eq(smart("  " .. p2_raw, { cols = 147 }), p2_exp)
    local nested_only = "• 父级标题：\n  • 子项一\n  • 子项二"
    eq(smart(nested_only, { cols = 80 }), nested_only)
  end)

  test("regression live pastes: mixed CJK/ASCII prose, dot-ext + CJK punct, multi-paragraph outer margin", function()
    local pa_raw = "如果你觉得这点左缩进不影响粘贴使用，现在这套就已经很稳了；如果你希望多段正文从首字起选时也自动对齐去掉这 1～2 格 TUI\n  左外边距（同时保护缩进代码块），说一声我可以顺手补上。"
    local pa_exp = "如果你觉得这点左缩进不影响粘贴使用，现在这套就已经很稳了；如果你希望多段正文从首字起选时也自动对齐去掉这 1～2 格 TUI 左外边距（同时保护缩进代码块），说一声我可以顺手补上。"
    eq(smart(pa_raw, { cols = 147 }), pa_exp)
    eq(smart(pa_raw), pa_exp)

    local pb_raw = table.concat({
      "这段 Pi 复制在换行合并与结构还原上非常干净（零漏合、零误合）：",
      "",
      "  • 长段落与长列表全部正确合并：开跑时踩了个坑…、时间预估…、跑完会通知我… 三段跨行中文，以及三条长 • 列表项都完整拼成了单行，没有残留硬换行或行中缩进。",
      "  • 结构与特殊 token 零破坏：段落之间的空行、当前进度（05:44Z） 小标题、全部 • 列表边界，以及 /tmp/s4-list.json、/tmp/s4-state.",
      "  json、0/4、1 / 4、1/63、0/1、100%、18–22 小时 的空格和符号全部原样保留。",
      "",
      "  唯一一处外观小细节：",
      "  因为鼠标是从第 1 行 四 字开始框选的（首行 0 空格），而第 2 段起保留了 TUI 自带的 2 格外边距（  这门的结构…、开跑时…，列表对应缩进为 4 格）——上一轮的“首行 0 空格外边距归一化”只针对首行是列表项的场景，尚未对“跨空行多段正文统一带 1～2 格 TUI 左外边距”做剥离（如果鼠标从首行最左空白处起选则会全部对齐）。",
      "",
      "  如果你觉得这点左缩进不影响粘贴使用，现在这套就已经很稳了；如果你希望多段正文从首字起选时也自动对齐去掉这 1～2 格 TUI",
      "  左外边距（同时保护缩进代码块），说一声我可以顺手补上。",
    }, "\n")
    local pb_exp = table.concat({
      "这段 Pi 复制在换行合并与结构还原上非常干净（零漏合、零误合）：",
      "",
      "• 长段落与长列表全部正确合并：开跑时踩了个坑…、时间预估…、跑完会通知我… 三段跨行中文，以及三条长 • 列表项都完整拼成了单行，没有残留硬换行或行中缩进。",
      "• 结构与特殊 token 零破坏：段落之间的空行、当前进度（05:44Z） 小标题、全部 • 列表边界，以及 /tmp/s4-list.json、/tmp/s4-state.json、0/4、1 / 4、1/63、0/1、100%、18–22 小时 的空格和符号全部原样保留。",
      "",
      "唯一一处外观小细节：",
      "因为鼠标是从第 1 行 四 字开始框选的（首行 0 空格），而第 2 段起保留了 TUI 自带的 2 格外边距（  这门的结构…、开跑时…，列表对应缩进为 4 格）——上一轮的“首行 0 空格外边距归一化”只针对首行是列表项的场景，尚未对“跨空行多段正文统一带 1～2 格 TUI 左外边距”做剥离（如果鼠标从首行最左空白处起选则会全部对齐）。",
      "",
      "如果你觉得这点左缩进不影响粘贴使用，现在这套就已经很稳了；如果你希望多段正文从首字起选时也自动对齐去掉这 1～2 格 TUI 左外边距（同时保护缩进代码块），说一声我可以顺手补上。",
    }, "\n")
    eq(smart(pb_raw, { cols = 147 }), pb_exp)
    eq(smart(pb_raw), pb_exp)

    local pi_multi = table.concat({
      "四段已经跑起来了，整体进展比较顺利。",
      "",
      "  这门的结构和模块拆分很清晰，后续可以继续按计划推进。",
      "",
      "    • 一节记录了核心验证项与边界条件。",
      "    • 二节记录了回滚方式与风险控制。",
    }, "\n")
    local pi_multi_exp = table.concat({
      "四段已经跑起来了，整体进展比较顺利。",
      "",
      "这门的结构和模块拆分很清晰，后续可以继续按计划推进。",
      "",
      "  • 一节记录了核心验证项与边界条件。",
      "  • 二节记录了回滚方式与风险控制。",
    }, "\n")
    eq(smart(pi_multi, { cols = 147 }), pi_multi_exp)
    eq(smart(pi_multi), pi_multi_exp)

    eq(
      smart("• 请查看官方文档 (https://example.com)，里面已经说明了中文\n  折行规则。", { cols = 64 }),
      "• 请查看官方文档 (https://example.com)，里面已经说明了中文折行规则。"
    )
    local code_after_blank = "Example:\n\n  local x = 1\n  print(x)"
    eq(smart(code_after_blank, { cols = 80 }), code_after_blank)
    local yaml_after_blank = "配置：\n\n  width: 80\n  height: 24"
    eq(smart(yaml_after_blank, { cols = 80 }), yaml_after_blank)
    local short_two = "第一段\n  第二段"
    eq(smart(short_two, { cols = 80 }), short_two)
  end)

  test("generalization matrix: Paste C, fenced-in-margin, last/single bullets, CJK-adjacent tokens, meta-prose", function()
    local pc_raw = table.concat({
      "已全部修复并重载至 live Rex（generation: 11），经独立复验通过。真实 macOS 剪贴板未被触碰。",
      "",
      "  本次修复内容",
      "  • 中英混排散文边界（lua/rex_smart_copy/unwrap.lua）：放宽 Case A（0 → cont_indent）与宽屏视口内续行判断以支持中英交界（如 TUI 与 左外边距），同时保留 SC-06 最小宽度与非代码/非",
      "  key= 赋值（不影响 SC-06 和 CE-18）。",
      "  • 路径/URL 点扩展名后接中文标点（lua/rex_smart_copy/unwrap.lua）：支持 /tmp/s4-state.",
      "  json、这类断行，同时避免将 (https://...) 误判为未闭合 URL。",
      "  • 多段正文 TUI 左外边距归一化（lua/rex_smart_copy/classify.lua）：对首行 0 空格、后续跨空行段落统一带 1～4 格左外边距的选区自动对齐去掉",
      "  左外边距（空行后的缩进代码块、YAML 与双行短句均保持原样）。",
      "",
      "  独立复验结果",
      "  • 真实 Paste A / Paste B 与多段 Pi 样本在 cols=147 和 cols=nil 下均逐字一致且幂等。",
      "  • 核心测试 116 passed, 0 failed、插件测试 14 passed, 0 failed；recognition.lua 开发集 1,547/1,547 精确通过，shortcuts.json",
      "  SHA-256 未变，README.md 已同步更新。",
    }, "\n")
    local pc_exp = table.concat({
      "已全部修复并重载至 live Rex（generation: 11），经独立复验通过。真实 macOS 剪贴板未被触碰。",
      "",
      "本次修复内容",
      "• 中英混排散文边界（lua/rex_smart_copy/unwrap.lua）：放宽 Case A（0 → cont_indent）与宽屏视口内续行判断以支持中英交界（如 TUI 与 左外边距），同时保留 SC-06 最小宽度与非代码/非 key= 赋值（不影响 SC-06 和 CE-18）。",
      "• 路径/URL 点扩展名后接中文标点（lua/rex_smart_copy/unwrap.lua）：支持 /tmp/s4-state.json、这类断行，同时避免将 (https://...) 误判为未闭合 URL。",
      "• 多段正文 TUI 左外边距归一化（lua/rex_smart_copy/classify.lua）：对首行 0 空格、后续跨空行段落统一带 1～4 格左外边距的选区自动对齐去掉左外边距（空行后的缩进代码块、YAML 与双行短句均保持原样）。",
      "",
      "独立复验结果",
      "• 真实 Paste A / Paste B 与多段 Pi 样本在 cols=147 和 cols=nil 下均逐字一致且幂等。",
      "• 核心测试 116 passed, 0 failed、插件测试 14 passed, 0 failed；recognition.lua 开发集 1,547/1,547 精确通过，shortcuts.json SHA-256 未变，README.md 已同步更新。",
    }, "\n")
    eq(smart(pc_raw, { cols = 147 }), pc_exp)
    eq(smart(pc_raw, { cols = 220 }), pc_exp)
    eq(smart(pc_raw), pc_exp)

    local fence_margin_raw = table.concat({
      "下面是修复后的核心说明，第一行从首字开始框选，没有前导空格。",
      "",
      "  • 第一条说明项介绍了新的边界识别策略，并且保持外边距对齐。",
      "  • 第二条说明项展示了代码块内部的相对缩进不会丢失。",
      "",
      "  ```lua",
      "  local function greet(name)",
      "    return 'hi ' .. name",
      "  end",
      "  ```",
    }, "\n")
    local fence_margin_exp = table.concat({
      "下面是修复后的核心说明，第一行从首字开始框选，没有前导空格。",
      "",
      "• 第一条说明项介绍了新的边界识别策略，并且保持外边距对齐。",
      "• 第二条说明项展示了代码块内部的相对缩进不会丢失。",
      "",
      "```lua",
      "local function greet(name)",
      "  return 'hi ' .. name",
      "end",
      "```",
    }, "\n")
    eq(smart(fence_margin_raw, { cols = 147 }), fence_margin_exp)
    eq(smart(fence_margin_raw), fence_margin_exp)

    local last_bullet_3 = table.concat({
      "• 第一条短说明。",
      "• 第二条是比较长的末尾列表项，用来验证多行 flush-aligned 续行在没有后续项目时依然能够",
      "完整合并到同一个列表项中，并且当第二行继续写满内部容器宽度后也不会在第三行位置被",
      "意外截断。",
    }, "\n")
    local last_bullet_3_exp = table.concat({
      "• 第一条短说明。",
      "• 第二条是比较长的末尾列表项，用来验证多行 flush-aligned 续行在没有后续项目时依然能够完整合并到同一个列表项中，并且当第二行继续写满内部容器宽度后也不会在第三行位置被意外截断。",
    }, "\n")
    eq(smart(last_bullet_3, { cols = 147 }), last_bullet_3_exp)
    eq(smart(last_bullet_3, { cols = 220 }), last_bullet_3_exp)
    local last_bullet_3_hang = table.concat({
      "• 第一条短说明。",
      "• 第二条是比较长的末尾列表项，用来验证多行 flush-aligned 续行在没有后续项目时依然能够",
      "  完整合并到同一个列表项中，并且当第二行继续写满内部容器宽度后也不会在第三行位置被",
      "  意外截断。",
    }, "\n")
    eq(smart(last_bullet_3_hang, { cols = 147 }), last_bullet_3_exp)
    eq(smart(last_bullet_3_hang, { cols = 220 }), last_bullet_3_exp)

    local single_wide = "• 这是一条足够宽的单独列表项，在宽屏或超宽屏终端中因为容器限制在大约八十列位置自然折断并\n继续在下一行写完说明。"
    local single_wide_exp = "• 这是一条足够宽的单独列表项，在宽屏或超宽屏终端中因为容器限制在大约八十列位置自然折断并继续在下一行写完说明。"
    eq(smart(single_wide, { cols = 147 }), single_wide_exp)
    eq(smart(single_wide, { cols = 220 }), single_wide_exp)

    eq(smart("1. 第一条\n  2. 第二条", { cols = 80 }), "1. 第一条\n2. 第二条")
    eq(smart("• 第一条\n  • 第二条\n  • 第三条", { cols = 80 }), "• 第一条\n• 第二条\n• 第三条")
    eq(smart("• 父级标题：\n  • 子项一\n  • 子项二", { cols = 80 }), "• 父级标题：\n  • 子项一\n  • 子项二")

    eq(smart("修改了unwrap.\nlua，并重载", { cols = 80 }), "修改了unwrap.lua，并重载")
    eq(smart("访问https://example.com/docs/\nguide，查看", { cols = 80 }), "访问https://example.com/docs/guide，查看")
    eq(smart("参数--max-\nretries，默认", { cols = 80 }), "参数--max-retries，默认")

    eq(classify.code_score("key= 赋值（不影响 SC-06 和 CE-18）。"), 0)
    eq(classify.code_score("cols= 列宽参数"), 0)
    eq(classify.code_score("name=中文字符串"), 3)
    eq(classify.code_score('name = "中文"'), 3)
    eq(smart("Example:\n\n  local x = 1\n  print(x)", { cols = 80 }), "Example:\n\n  local x = 1\n  print(x)")

    eq(
      smart("• 所有检查均已通过，包括 /Users/alice/Library/Application Support/com.superlogical.rex/Shortcuts/shortcuts.json\nSHA-256 未变，README.md 已同步更新。", { cols = 147 }),
      "• 所有检查均已通过，包括 /Users/alice/Library/Application Support/com.superlogical.rex/Shortcuts/shortcuts.json SHA-256 未变，README.md 已同步更新。"
    )
    eq(
      smart("• 所有检查均已通过，并且已经更新了本地插件目录里面的核心文件 lua/rex_smart_copy/unwrap.lua\n以及对应的测试文件。", { cols = 147 }),
      "• 所有检查均已通过，并且已经更新了本地插件目录里面的核心文件 lua/rex_smart_copy/unwrap.lua 以及对应的测试文件。"
    )
    eq(
      smart("• 完整的参考资料与详细配置说明请直接查看官方文档页面 https://www.superlogical.com/rex/docs/reference/lua\n即可快速了解全部参数。", { cols = 147 }),
      "• 完整的参考资料与详细配置说明请直接查看官方文档页面 https://www.superlogical.com/rex/docs/reference/lua 即可快速了解全部参数。"
    )
    local sep_urls = "• 完整的参考资料与详细配置说明请直接查看官方文档页面 https://www.superlogical.com/rex/docs/reference/lua\nhttps://www.superlogical.com/rex/docs/reference/events"
    eq(smart(sep_urls, { cols = 147 }), sep_urls)
    local sep_paths = "• 所有检查均已通过，并且已经更新了本地插件目录里面的核心文件 /Users/alice/projects/rex/plugin/lua/rex_smart_copy/unwrap.lua\n/Users/alice/projects/rex/plugin/lua/rex_smart_copy/classify.lua"
    eq(smart(sep_paths, { cols = 147 }), sep_paths)
    local url_then_path = "• 完整的参考资料与详细配置说明请直接查看官方文档页面 https://www.superlogical.com/rex/docs/reference/lua\n/Users/alice/projects/rex/plugin/lua/rex_smart_copy/unwrap.lua"
    eq(smart(url_then_path, { cols = 147 }), url_then_path)

    eq(smart("min(62, floor(width * 0.\n55))", { cols = 40 }), "min(62, floor(width * 0.55))")
    eq(smart("数值约为 3.\n14", { cols = 40 }), "数值约为 3.14")
    eq(smart("版本 v1.\n2 已发布", { cols = 40 }), "版本 v1.2 已发布")
    eq(smart("参见 foo...\n，然后继续执行。", { cols = 40 }), "参见 foo...，然后继续执行。")
    eq(smart("参见 v1.0.\n）结束说明。", { cols = 40 }), "参见 v1.0.）结束说明。")
    eq(smart("- 阈值设为 min(62, floor(width * 0.\n  55)) 即可。", { cols = 40 }), "- 阈值设为 min(62, floor(width * 0.55)) 即可。")
    eq(smart("- 参考 foo...\n  ，然后继续执行。", { cols = 40 }), "- 参考 foo...，然后继续执行。")
    eq(smart("• 阈值设为 min(62, floor(width * 0.\n55)) 即可。", { cols = 40 }), "• 阈值设为 min(62, floor(width * 0.55)) 即可。")
    eq(smart("• 所有检查均已通过，包括 .../shortcuts.json SHA-256...\n、lua/rex_smart_copy/unwrap.lua 等文件。", { cols = 60 }), "• 所有检查均已通过，包括 .../shortcuts.json SHA-256...、lua/rex_smart_copy/unwrap.lua 等文件。")
    eq(smart("1. foo\n2. bar", { cols = 80 }), "1. foo\n2. bar")
    eq(smart("End of sentence.\nNext sentence.", { cols = 80 }), "End of sentence.\nNext sentence.")
  end)

  test("diagnostics: unwrap.diagnose and format_diagnostics report structured decisions", function()
    -- SC-12 inline assignment in prose -> JOIN_SPACE + INLINE_ASSIGNMENT_IN_PROSE
    local sc12 = "14 种易与 URL 重叠的 Unix 目录后缀（含 /lib/utils.lua、/dev/guide、/src/utils.lua、/docs/guide 等）：贴边折行（正文\n      cols=44/nil、列表 cols=46/nil）全部恢复为完整 URL；短 URL（https://example.com）下全部保持两行。"
    local r12 = unwrap.diagnose(sc12, { cols = 124 })
    eq(r12.output, smart(sc12, { cols = 124 }))
    eq(#r12.boundaries, 1)
    eq(r12.boundaries[1].decision, "JOIN_SPACE")
    eq(r12.boundaries[1].reason, "INLINE_ASSIGNMENT_IN_PROSE")

    -- Consecutive assignments -> KEEP + CONSECUTIVE_ASSIGNMENTS
    local r_assign = unwrap.diagnose("cols=44\nrows=20", { cols = 42 })
    eq(r_assign.output, "cols=44\nrows=20")
    eq(#r_assign.boundaries, 1)
    eq(r_assign.boundaries[1].decision, "KEEP")
    eq(r_assign.boundaries[1].reason, "CONSECUTIVE_ASSIGNMENTS")

    -- SC-15 count vs decimal
    local r_node = unwrap.diagnose("You are on Node 22.\n2 packages need updates.", { cols = 80 })
    eq(r_node.boundaries[1].decision, "KEEP")
    local r_dec = unwrap.diagnose("数值约为 3.\n14", { cols = 40 })
    eq(r_dec.boundaries[1].decision, "JOIN_EMPTY")
    eq(r_dec.boundaries[1].reason, "TOKEN_DECIMAL_OR_VERSION")

    -- SC-16 mid-command CLI wrap
    local r_cli = unwrap.diagnose(" 在安装最新版本之前，建议运行 python -m\n pip install -U pip 更新当前使用的工具。", { cols = 42 })
    eq(#r_cli.boundaries, 1)
    eq(r_cli.boundaries[1].decision, "JOIN_SPACE")
    eq(r_cli.boundaries[1].reason, "INLINE_CLI_CONTINUATION")

    -- Format diagnostics string contract
    local formatted = unwrap.format_diagnostics(r12)
    eq(formatted:find("Boundary 1 %-> 2 | Decision: JOIN_SPACE | Reason: INLINE_ASSIGNMENT_IN_PROSE | Evidence: ") ~= nil, true)

    -- Zero diagnostic state when diag == nil
    boundary.record_boundary(nil, 1, 2, "KEEP", "", "TEST", {})
    eq(type(smart("热气从锅\n  沿升起，混着豆浆和油条的气味。新的\n  一天已经开始。")), "string")
    eq(_G.diag, nil)
    eq(_G.rex_smart_copy_diag, nil)
  end)

  test("sc-18: second-pass sentence-end idempotency in lists and prose", function()
    local sc18 = "• 下面是一段进一步解释本次配置修改的说明（正文\n  cols=44/nil）才生效。\n  接下来的说明。"
    local exp18 = "• 下面是一段进一步解释本次配置修改的说明（正文 cols=44/nil）才生效。\n  接下来的说明。"
    for _, w in ipairs({ 42, 48, 56, 64, 80, 131, 147, false }) do
      local opts = w and { cols = w } or {}
      local once = smart(sc18, opts)
      eq(once, exp18, "sc18 first pass w=" .. tostring(w))
      eq(smart(once, opts), once, "sc18 idempotent w=" .. tostring(w))
    end

    -- Systematic 3-line prose/list sentence-end idempotency matrix.
    local heads = {
      "下面是一段进一步解释本次配置修改的说明（正文",
      "• 下面是一段进一步解释本次配置修改的说明（正文",
      "- 下面是一段进一步解释本次配置修改的说明（正文",
    }
    local mids = {
      "  cols=44/nil）才生效。",
      "  timeout=30）已完成。",
    }
    local tails = {
      "  接下来的说明。",
      "  独立短句。",
      "  Next short line.",
    }
    for _, h in ipairs(heads) do
      for _, m in ipairs(mids) do
        for _, t in ipairs(tails) do
          local raw = h .. "\n" .. m .. "\n" .. t
          for _, w in ipairs({ 42, 48, 64, 80, false }) do
            local opts = w and { cols = w } or {}
            local o1 = smart(raw, opts)
            eq(smart(o1, opts), o1, "sc18 matrix w=" .. tostring(w))
          end
        end
      end
    end

    -- Genuine edge-touching sentence-end wraps still join (aw <= cols; aw=50, bw=50 at cols=nil).
    local p64 = "The quick brown fox jumps over the lazy dog near the riverbank." -- 63 cols
    eq(smart(p64 .. "\nNext sentence here.", { cols = 64 }), p64 .. " Next sentence here.")
    local l64 = "- The quick brown fox jumps over the lazy dog near riverbank." -- 61 cols
    eq(smart(l64 .. "\n  Next sentence.", { cols = 64 }), l64 .. " Next sentence.")
    local e50a = "This exact fifty-character sentence ends with dot." -- 50 cols
    local e50b_lo = "and this second exact fifty-char sentence follows." -- 50 cols
    local e50b_hi = "And this second exact fifty-char sentence follows." -- 50 cols
    eq(smart(e50a .. "\n" .. e50b_lo), e50a .. " " .. e50b_lo)
    eq(smart(e50a .. "\n" .. e50b_hi, { cols = 50 }), e50a .. " " .. e50b_hi)
    eq(smart("- " .. e50a .. "\n  " .. e50b_hi), "- " .. e50a .. " " .. e50b_hi)
    local e70a = "This exact seventy-character English sentence finishes right at a dot."
    local e70b = "And this second exact seventy-character English sentence starts right."
    eq(smart(e70a .. "\n" .. e70b), e70a .. " " .. e70b)

    -- SC-18 regression: `explicit_cols` + `wrap_from_observed` tautology guard (e.g. cols=131).
    local sc18_131 = "- First sentence is a wrapped line that reaches the right edge neatly.\n"
      .. "  Second sentence continues inside the same bullet item.\n"
      .. "  Third sentence finishes."
    local sc18_premerged = "- First sentence is a wrapped line that reaches the right edge neatly. Second sentence continues inside the same bullet item.\n"
      .. "  Third sentence finishes."
    for _, w in ipairs({ 42, 48, 56, 64, 80, 131, 147, 220, false }) do
      local opts = w and { cols = w } or {}
      local p1 = smart(sc18_131, opts)
      eq(smart(p1, opts), p1, "sc18_131 idempotent w=" .. tostring(w))
      if w == 131 or w == 147 or w == 220 or w == false then
        eq(smart(sc18_premerged, opts), sc18_premerged, "sc18_premerged stays split w=" .. tostring(w))
      end
    end
    -- Genuine edge-touching wrap at cols=70 (aw=70) still joins.
    eq(smart(e70a .. "\nNext sentence.", { cols = 70 }), e70a .. " Next sentence.")

    -- SC-18 remaining non-sentence-end 3-line cases (URL bullet & prose).
    local url_bullet = "• 需要更多信息时请先打开我们的在线文档\n  https://example.com\n  然后按照说明操作。"
    local prose_3 = "这是一个分行显示的技术方案，关于如何使用程序来测试\n  这里是关于终端复制的一段示例内容\n  接下来的说明。"
    for _, w in ipairs({ 42, 48, 56, 60, 64, 80, 131, 147, 220, false }) do
      local opts = w and { cols = w } or {}
      local u1 = smart(url_bullet, opts)
      eq(smart(u1, opts), u1, "sc18 url_bullet idem w=" .. tostring(w))
      eq(u1, url_bullet, "sc18 url_bullet kept w=" .. tostring(w))
      local p1 = smart(prose_3, opts)
      eq(smart(p1, opts), p1, "sc18 prose_3 idem w=" .. tostring(w))
      eq(p1, prose_3, "sc18 prose_3 kept w=" .. tostring(w))
    end
    -- User's exact Chinese example still merges cleanly.
    eq(
      smart("热气从锅\n  沿升起，混着豆浆和油条的气味。新的\n  一天已经开始。"),
      "热气从锅沿升起，混着豆浆和油条的气味。新的一天已经开始。"
    )
    -- Non-sentence-end 3-line sweep checking idempotency & SC-19 diagnose invariants.
    local heads = {
      "这是一个分行显示的技术方案，关于如何使用程序来测试",
      "• 需要更多信息时请先打开我们的在线文档",
      "- 需要更多信息时请先打开我们的在线文档",
    }
    local mids = {
      "  这里是关于终端复制的一段示例内容",
      "  https://example.com",
    }
    local tails = {
      "  接下来的说明。",
      "  然后按照说明操作。",
    }
    for _, h in ipairs(heads) do
      for _, m in ipairs(mids) do
        for _, t in ipairs(tails) do
          local raw = h .. "\n" .. m .. "\n" .. t
          for _, w in ipairs({ 42, 64, 80, 147, false }) do
            local opts = w and { cols = w } or {}
            local r1 = unwrap.diagnose(raw, opts)
            eq(smart(r1.output, opts), r1.output, "sc18 non-sent sweep idem w=" .. tostring(w))
            eq(#r1.boundaries, math.max(0, r1.lines_in - 1), "sc18 sweep diag count")
            local joins = 0
            for idx, b in ipairs(r1.boundaries) do
              eq(b.from_line, idx)
              eq(b.to_line, idx + 1)
              if b.decision ~= "KEEP" then joins = joins + 1 end
            end
            eq(joins, r1.lines_in - r1.lines_out)
          end
        end
      end
    end
  end)

  test("sc-22: precomputed wrap stats handle all-short misses, edge hits, and linear scaling", function()
    local layout = mods.layout
    local short_entries = {
      { raw = "- 选项说明", width = 10, trim_inner = "- 选项说明" },
      { raw = "  尚未完成的任务", width = 16, trim_inner = "尚未完成的任务" },
      { raw = "  尚未完成的任务", width = 16, trim_inner = "尚未完成的任务" },
    }
    local s_short = layout.build_wrap_stats(short_entries, 40, 4)
    eq(layout.query_independent_wrap(s_short, 1), false)
    eq(layout.query_independent_wrap(s_short, 2), false)

    local hit_entries = {
      { raw = "- First sentence ending cleanly.", width = 32, trim_inner = "- First sentence ending cleanly." },
      { raw = "  middle line still going on without dot", width = 40, trim_inner = "middle line still going on without dot" },
      { raw = "  tail.", width = 7, trim_inner = "tail." },
    }
    local s_hit = layout.build_wrap_stats(hit_entries, 40, 4)
    eq(layout.query_independent_wrap(s_hit, 1), true)  -- line 2 is non-sent >= 36
    eq(layout.query_independent_wrap(s_hit, 2), false) -- only line 1 remains (ends with dot)

    -- Relative linear scaling on many short continuation lines (no hard ms cutoff).
    local function time_fn(fn)
      local t0 = os.clock()
      fn()
      return os.clock() - t0
    end
    local r160 = "- 选项说明\n" .. ("  尚未完成的任务\n"):rep(160)
    local r640 = "- 选项说明\n" .. ("  尚未完成的任务\n"):rep(640)
    local t1 = time_fn(function() eq(smart(r160, { cols = 147 }), r160) end)
    local t4 = time_fn(function() eq(smart(r640, { cols = 147 }), r640) end)
    local ratio = t4 / math.max(t1, 0.001)
    eq(ratio < 10, true, string.format("SC-22 4x short list items scaled %.2fx (expected near-linear)", ratio))
  end)

  test("sc-19: diagnose records every normalized boundary 1..lines_in-1 consistently", function()
    local function assert_diag_invariants(label, raw, opts)
      local rep = unwrap.diagnose(raw, opts)
      eq(rep.output, smart(raw, opts), label .. " output mismatch")
      eq(#rep.boundaries, math.max(0, rep.lines_in - 1), label .. " boundary count mismatch")
      local joins = 0
      for idx, b in ipairs(rep.boundaries) do
        eq(b.from_line, idx, label .. " from_line")
        eq(b.to_line, idx + 1, label .. " to_line")
        if b.decision ~= "KEEP" then joins = joins + 1 end
      end
      eq(joins, rep.lines_in - rep.lines_out, label .. " join_count != lines_in - lines_out")
      return rep
    end

    local r1 = assert_diag_invariants("sc19_colon_subprose", "- 选项：\n  这里是关于终端复制的一段示例内容\n  接下来的说明。", nil)
    eq(r1.boundaries[1].decision, "KEEP")
    eq(r1.boundaries[1].reason, "COLON_LIST_HEADER")
    eq(r1.boundaries[2].decision, "JOIN_EMPTY")
    eq(r1.boundaries[2].reason, "CONT_INDENT_PROSE")

    local r2 = assert_diag_invariants("sc19_colon_assigns", "- 示例：\n  x=5\n  y=4\n  z=999", { cols = 80 })
    eq(r2.boundaries[1].decision, "KEEP")
    eq(r2.boundaries[1].reason, "COLON_LIST_HEADER")
    eq(r2.boundaries[2].decision, "KEEP")
    eq(r2.boundaries[2].reason, "CONSECUTIVE_ASSIGNMENTS")
    eq(r2.boundaries[3].decision, "KEEP")
    eq(r2.boundaries[3].reason, "CONSECUTIVE_ASSIGNMENTS")

    assert_diag_invariants("sc19_bq_multi", "> First long quoted line that wraps neatly\n> onto line two here.\n>\n> Second short line.", { cols = 48 })
    assert_diag_invariants("sc19_mixed_doc", "# Heading\n---\n| a | b |\n| - | - |\n| 1 | 2 |\n```lua\nlocal x = 1  \n```\n- item:\n  sub 1\n  sub 2", { cols = 80 })
  end)

  test("mid-line partial phrase selection wraps and wide CJK+ASCII proper-noun continuations", function()
    local function check_diag_and_idem(label, raw, opts, expected)
      local rep = unwrap.diagnose(raw, opts)
      eq(rep.output, expected, label)
      eq(smart(rep.output, opts), rep.output, label .. " idempotent")
      eq(#rep.boundaries, math.max(0, rep.lines_in - 1), label .. " diag count")
      local joins = 0
      for idx, b in ipairs(rep.boundaries) do
        eq(b.from_line, idx, label .. " from_line")
        eq(b.to_line, idx + 1, label .. " to_line")
        if b.decision ~= "KEEP" then joins = joins + 1 end
      end
      eq(joins, rep.lines_in - rep.lines_out, label .. " join_count")
      return rep
    end

    for _, sp in ipairs({ " ", "  ", "    " }) do
      for _, w in ipairs({ 131, 108, 80, false }) do
        local opts = w and { cols = w } or {}
        local rep = check_diag_and_idem("ibm_plex_sp" .. #sp .. "_w" .. tostring(w), "IBM Plex Sans\n" .. sp .. "SC", opts, "IBM Plex Sans SC")
        eq(rep.boundaries[1].reason, "CONT_INDENT_PROSE")
      end
    end

    local positives = {
      { "Maple Mono NF\n  CN", "Maple Mono NF CN" },
      { "Sarasa Gothic\n  SC", "Sarasa Gothic SC" },
      { "Visual Studio\n  Code", "Visual Studio Code" },
      { "smart copy\n  plugin", "smart copy plugin" },
      { "Rex Smart Copy\n  v0.1.0", "Rex Smart Copy v0.1.0" },
      { "换回原来的 Sarasa Gothic\n  SC", "换回原来的 Sarasa Gothic SC" },
      { "或 IBM Plex\n  Sans SC", "或 IBM Plex Sans SC" },
      { "IBM Plex Sans\n  SC（你本机也装了全字重）", "IBM Plex Sans SC（你本机也装了全字重）" },
      { "IBM Plex Sans SC\n  （你本机也装了全字重）", "IBM Plex Sans SC（你本机也装了全字重）" },
      { "界面换回原来的\n  Sarasa Gothic SC", "界面换回原来的 Sarasa Gothic SC" },
      { "Sarasa Gothic SC\n  更纱黑体", "Sarasa Gothic SC 更纱黑体" },
      { "Sarasa\n  Gothic SC", "Sarasa Gothic SC" },
      { "Antigravity\n  CLI", "Antigravity CLI" },
      { "`IBM Plex Sans\n  SC`", "`IBM Plex Sans SC`" },
      { "\"IBM Plex Sans\n  SC\"", "\"IBM Plex Sans SC\"" },
      { "(IBM Plex Sans\n  SC)", "(IBM Plex Sans SC)" },
      { "（IBM Plex Sans\n  SC）", "（IBM Plex Sans SC）" },
    }
    for _, tc in ipairs(positives) do
      for _, w in ipairs({ 131, 108, 80, false }) do
        local opts = w and { cols = w } or {}
        check_diag_and_idem("pos_" .. tc[2] .. "_w" .. tostring(w), tc[1], opts, tc[2])
      end
    end

    local wide_raw = "  只把代码块改成 Maple Mono NF CN，正文和界面换回原来的 Sarasa Gothic SC（更纱黑体）或 IBM Plex Sans\n  SC（你本机也装了全字重）；"
    local wide_want = "只把代码块改成 Maple Mono NF CN，正文和界面换回原来的 Sarasa Gothic SC（更纱黑体）或 IBM Plex Sans SC（你本机也装了全字重）；"
    local wide_rep = check_diag_and_idem("wide_cjk_proper_131", wide_raw, { cols = 131 }, wide_want)
    eq(wide_rep.boundaries[1].reason, "WIDE_VIEWPORT_PROSE")

    local negatives = {
      "第一段\n  第二段",
      "权限\n  只读",
      "总结标题\n  这里是正文说明",
      "Note\n  Check your settings.",
      "Note\n  请检查配置",
      "Warning\n  This deletes files.",
      "Overview\n  This module unwraps text.",
      "Intro\n  This module unwraps text.",
      "Step 1\n  Run the build",
      "Step 1\n  打开终端",
      "else\n  fallback",
      "do\n  something",
      "Options:\n  verbose",
      "server:\n  host: localhost",
      "说明\n  mode=fast 时有效。",
      "小结\n  name=\"真正的中文字符串\"",
      "Name    Type\n  foo   string",
    }
    for _, raw in ipairs(negatives) do
      for _, w in ipairs({ 131, 108, 80, false }) do
        local opts = w and { cols = w } or {}
        check_diag_and_idem("neg_" .. raw:gsub("\n", "\\n") .. "_w" .. tostring(w), raw, opts, raw)
      end
    end

    local tri_cases = {
      "IBM Plex Sans\n  SC（更纱黑体）\n  第三行补充说明",
      "第一行内容比较短\n  第二行还是比较短的\n  第三行继续",
      "换回原来的\n  Sarasa Gothic SC\n  （你本机也装了）",
      "Sarasa Gothic SC\n  更纱黑体方案\n  第三行说明",
    }
    for _, raw in ipairs(tri_cases) do
      for _, w in ipairs({ 40, 80, 131, false }) do
        local opts = w and { cols = w } or {}
        local rep = unwrap.diagnose(raw, opts)
        eq(smart(rep.output, opts), rep.output, "tri idempotent w=" .. tostring(w))
        eq(#rep.boundaries, math.max(0, rep.lines_in - 1), "tri diag count")
      end
    end
  end)
end
