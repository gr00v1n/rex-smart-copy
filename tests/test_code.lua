-- Unit tests for fenced/un-fenced code detection, SC-05, SC-14, ATX headings, and # comments.

return function(test, eq, smart, mods)
  local classify = mods.classify

  test("code: fenced backtick block preserved verbatim with relative indent", function()
    local raw = table.concat({
      "```python",
      "def greet(name):",
      "    msg = f'hello, {name}'",
      "    return msg",
      "```",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("code: fenced tilde block preserved verbatim", function()
    local raw = table.concat({
      "~~~sh",
      "git status",
      "git diff --stat",
      "~~~",
    }, "\n")
    eq(smart(raw, { cols = 40 }), raw)
  end)

  test("code: unclosed fenced code block preserves remaining lines", function()
    local raw = table.concat({
      "```lua",
      "local a = 1",
      "local b = 2",
      "return a + b",
    }, "\n")
    eq(smart(raw, { cols = 40 }), raw)
  end)

  test("code: un-fenced Python preserved", function()
    local raw = table.concat({
      "def compute(items):",
      "    total = 0",
      "    for item in items:",
      "        total += item",
      "    return total",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("code: un-fenced JavaScript preserved", function()
    local raw = table.concat({
      "const fetchData = async (url) => {",
      "  const res = await fetch(url);",
      "  return res.json();",
      "};",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("code: un-fenced Lua preserved", function()
    local raw = table.concat({
      "local function add(a, b)",
      "  local sum = a + b",
      "  return sum",
      "end",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("code: un-fenced shell commands preserved", function()
    local raw = table.concat({
      "git status",
      "npm run build",
      "python3 scripts/check.py --verbose",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("code: un-fenced JSON preserved", function()
    local raw = table.concat({
      "{",
      '  "name": "rex-smart-copy",',
      '  "enabled": true,',
      '  "max_width": 80',
      "}",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("code: un-fenced YAML preserved", function()
    local raw = table.concat({
      "server:",
      "  host: localhost",
      "  port: 8080",
      "  debug: false",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("code: prose immediately before un-fenced code still unwraps cleanly", function()
    local raw = table.concat({
      "This explanatory sentence wraps across two lines",
      "right before a short Lua snippet:",
      "local unwrap = require('rex_smart_copy.unwrap')",
      "local out = unwrap.smart_copy(text, { cols = 80 })",
    }, "\n")
    local expected = table.concat({
      "This explanatory sentence wraps across two lines right before a short Lua snippet:",
      "local unwrap = require('rex_smart_copy.unwrap')",
      "local out = unwrap.smart_copy(text, { cols = 80 })",
    }, "\n")
    eq(smart(raw, { cols = 52 }), expected)
  end)

  test("code: English prose starting with From/With/Make/Return is NOT misclassified as code", function()
    local raw = table.concat({
      "From this perspective the design stays simple and",
      "Make sure every test case verifies real wrapping.",
    }, "\n")
    eq(classify.code_score("From this perspective the design stays simple and"), 0)
    eq(classify.code_score("Make sure every test case verifies real wrapping."), 0)
    eq(classify.code_score("Return to the main screen whenever you finish."), 0)
    eq(classify.code_score("With this approach the module stays portable."), 0)
    eq(smart(raw, { cols = 52 }), "From this perspective the design stays simple and Make sure every test case verifies real wrapping.")
  end)

  test("code: bare 4-space indented Python keeps relative indentation", function()
    local raw = table.concat({
      "    def foo(x):",
      "        if x > 0:",
      "            return x",
      "        return 0",
    }, "\n")
    local expected = table.concat({
      "def foo(x):",
      "    if x > 0:",
      "        return x",
      "    return 0",
    }, "\n")
    eq(smart(raw, { cols = 80 }), expected)
  end)

  test("regression: zsh percent prompt lines stay separate", function()
    eq(classify.code_score("% ls -la"), 4)
    local raw = table.concat({
      "% some_command --flag-one --flag-two --flag-three",
      "% another_command --arg-one --arg-two --arg-three",
    }, "\n")
    eq(smart(raw, { cols = 52 }), raw)
  end)

  test("regression: YAML list of mappings preserves newlines", function()
    local raw = table.concat({
      "items:",
      "  - name: foo",
      "    value: bar",
      "  - name: baz",
      "    value: qux",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("regression SC-05: fenced code preserves trailing spaces, tabs, and blank lines", function()
    local bt = "```text\nA  \nB\t\n\n   \n```"
    eq(smart(bt, { cols = 80 }), bt)
    local ti = "~~~text\nA  \nB\t\n  \n~~~"
    eq(smart(ti, { cols = 80 }), ti)
    local uc = "```python\nx = 1  \ny = 2\t\n  "
    eq(smart(uc, { cols = 80 }), uc)
    local margined = "  ```text  \n  A  \n  B\t\n    \n\n  ```  "
    eq(smart(margined, { cols = 80 }), "```text\nA  \nB\t\n  \n\n```")
    local mixed = table.concat({
      "This prose line has trailing spaces   ",
      "and wraps cleanly onto the next line.   ",
      "",
      "```text   ",
      "keep_two  ",
      "keep_tab\t",
      "```   ",
    }, "\n")
    local mixed_exp = table.concat({
      "This prose line has trailing spaces and wraps cleanly onto the next line.",
      "",
      "```text",
      "keep_two  ",
      "keep_tab\t",
      "```",
    }, "\n")
    eq(smart(mixed, { cols = 40 }), mixed_exp)
  end)

  test("regression SC-05: fenced code inside blockquote preserves trailing whitespace", function()
    local raw = "> ```text\n> A  \n> B\t\n> ```"
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("sc-14: protect CJK-RHS/LHS code, CJK calls, and standalone pwd/whoami", function()
    local py_cjk = "total = 当月订单金额 + 上月结转金额 + 其他渠道收入 + 补贴收入 + 手续费用\nnet = 总收入 - 退款金额"
    eq(smart(py_cjk, { cols = 80 }), py_cjk)
    eq(smart(py_cjk), py_cjk)
    eq(smart(py_cjk, { cols = 147 }), py_cjk)

    local cjk_code = "订单.创建(参数)\n总金额 = 单价 * 数量"
    eq(smart(cjk_code, { cols = 80 }), cjk_code)
    eq(smart(cjk_code, { cols = 147 }), cjk_code)

    eq(classify.is_meta_prose_eq("key= 赋值（不影响 SC-06 和 CE-18）。"), true)
    eq(classify.code_score("key= 赋值（不影响 SC-06 和 CE-18）。"), 0)
    eq(classify.code_score("cols= 列宽参数"), 0)
    eq(classify.code_score("key= 赋值（a-b）"), 0)
    eq(classify.code_score("key= 赋值 - 说明"), 3)
    eq(classify.code_score("key= 赋值(参见函数)"), 3)
    eq(classify.code_score("key= 调用 obj.bar"), 3)
    eq(classify.code_score("key= 参数1 + 参数2"), 3)
    eq(classify.code_score("total = 当月订单金额 + 上月结转金额"), 3)
    eq(classify.code_score("net = 总收入 - 退款金额"), 3)
    eq(classify.code_score("status = 已完成"), 3)
    eq(classify.code_score("name=中文字符串"), 3)
    eq(classify.code_score('name = "中文"'), 3)
    eq(classify.code_score("总收入 = 当月订单金额 + 补贴收入"), 3)
    eq(classify.code_score("净额 = 总收入 - 退款金额"), 3)
    eq(classify.code_score("订单.计算(金额, 税率)"), 3)
    eq(classify.code_score("计算总额(订单, 税率)"), 3)
    eq(classify.code_score('打印("你好，世界")'), 3)
    eq(classify.code_score("方案(A)"), 0)
    eq(classify.code_score("pwd"), 4)
    eq(classify.code_score("whoami"), 4)

    local wide_cjk_assign = "下面是一段比较长的前置中文说明文字，用来确保宽屏模式下行宽度已经超过了内嵌视口阈值\n净额 = 总收入 - 退款金额"
    eq(smart(wide_cjk_assign, { cols = 147 }), wide_cjk_assign)
    local aligned_cjk_assign = "• 下面是一段比较长的前置中文说明文字，用来确保对齐列表模式下行宽度已经超过了内嵌视口阈值\n净额 = 总收入 - 退款金额"
    eq(smart(aligned_cjk_assign, { cols = 147 }), aligned_cjk_assign)
    local hanging_cjk_assign = "• 下面是一段比较长的前置中文说明文字，用来确保悬挂列表模式下行宽度已经超过了内嵌视口阈值\n  净额 = 总收入 - 退款金额"
    eq(smart(hanging_cjk_assign, { cols = 147 }), hanging_cjk_assign)

    eq(
      smart("• 这是一条足够长的列表项说明，用于测试行尾达到宽度阈值时的参数写法例如\nkey= 赋值（不影响测试）。", { cols = 80 }),
      "• 这是一条足够长的列表项说明，用于测试行尾达到宽度阈值时的参数写法例如 key= 赋值（不影响测试）。"
    )

    local pwd_prose = "这里是一段独立的操作说明，请在下一行执行对应的代码\n  pwd"
    eq(smart(pwd_prose, { cols = 147 }), pwd_prose)
    local whoami_prose = "这里是一段独立的操作说明，请在下一行执行对应的代码\n  whoami"
    eq(smart(whoami_prose, { cols = 147 }), whoami_prose)
    eq(
      smart("We can print the current working directory using pwd when debugging a failing\nscript inside the terminal.", { cols = 80 }),
      "We can print the current working directory using pwd when debugging a failing script inside the terminal."
    )
  end)

  test("headings & hash comments: CommonMark ATX headings and indented # code blocks", function()
    for _, h in ipairs({
      "# Title", "## Subheading", "### Level 3", "#### Level 4",
      "##### Level 5", "###### Level 6", "#", "##  ",
      " # Space 1", "  # Space 2", "   # Space 3", "#\tTab heading",
    }) do
      eq(classify.is_heading(h), true, "expected heading: " .. h)
    end
    for _, nh in ipairs({
      "####### Seven hashes", "    # Four spaces", "\t# Leading tab",
      "#include <stdio.h>", "#define FOO 1", "#!/usr/bin/env bash",
      "#42", "#hashtag",
    }) do
      eq(classify.is_heading(nh), false, "expected non-heading: " .. nh)
    end

    eq(classify.code_score("# step 1"), 4)
    eq(classify.code_score("## section comment"), 4)
    eq(classify.code_score("#"), 4)
    eq(classify.code_score("###"), 4)
    eq(classify.code_score("#include <stdio.h>"), 5)
    eq(classify.code_score("#define FOO 1"), 5)
    eq(classify.code_score("#!/bin/sh"), 5)
    eq(classify.code_score("#42"), 0)
    eq(classify.code_score("#hashtag"), 0)

    local long_cjk_h = "# 这是一个非常长的中文一级标题用来验证超过六十五列后不会与紧跟其后的正文错误合并到同一行"
    local long_cjk_mix = long_cjk_h .. "\n紧接着的正文段落第一行也足够长并且没有空行隔开，用来确认标题与正文之间保持换行。"
    eq(smart(long_cjk_mix, { cols = 80 }), long_cjk_mix)
    local long_en_h = "## This is a very long English second-level heading exceeding sixty-five columns cleanly"
    local long_en_mix = long_en_h .. "\nAnd the paragraph immediately following has no blank line between them at all."
    eq(smart(long_en_mix, { cols = 80 }), long_en_mix)

    local prose_above_h1 = "This paragraph reaches right near the edge of the terminal width without ending\n# Next Section Title"
    eq(smart(prose_above_h1, { cols = 80 }), prose_above_h1)
    local prose_above_h2 = "这段正文在接近终端宽度边缘的地方换行并且末尾暂时没有句号\n## 下一节标题"
    eq(smart(prose_above_h2, { cols = 80 }), prose_above_h2)

    eq(smart("See issue\n#42 for details.", { cols = 12 }), "See issue #42 for details.")
    eq(smart("Track this long topic mention under tag\n#hashtag across wrapped terminal lines.", { cols = 42 }), "Track this long topic mention under tag #hashtag across wrapped terminal lines.")

    local margin_heading = "第一段正文内容足够清晰，从首字开始框选没有前导空格。\n\n  # 总结标题\n  第二段正文紧跟在标题下面并且保持统一的左外边距。"
    local margin_heading_exp = "第一段正文内容足够清晰，从首字开始框选没有前导空格。\n\n# 总结标题\n第二段正文紧跟在标题下面并且保持统一的左外边距。"
    eq(smart(margin_heading, { cols = 80 }), margin_heading_exp)

    local comment_block_2 = "说明：\n\n  # step 1\n  # step 2\n  total = 100"
    eq(smart(comment_block_2, { cols = 80 }), comment_block_2)
    local py_def_2 = "def foo():\n  # comment 1\n  # comment 2\n  return 1"
    eq(smart(py_def_2, { cols = 80 }), py_def_2)
    local py_def_4 = "def foo():\n    # comment 1\n    # comment 2\n    return 1"
    eq(smart(py_def_4, { cols = 80 }), py_def_4)
    local yaml_comment_2 = "server:\n  # port setting\n  port: 8080\n  host: localhost"
    eq(smart(yaml_comment_2, { cols = 80 }), yaml_comment_2)
    local yaml_comment_4 = "server:\n    # port setting\n    port: 8080\n    host: localhost"
    eq(smart(yaml_comment_4, { cols = 80 }), yaml_comment_4)
  end)
end
