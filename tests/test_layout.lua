-- Unit tests for lists, blockquotes, tables, gutters, trees, normalization, SC-07/08/10/13.

return function(test, eq, smart, _)
  test("list: unordered list unwraps continuations and never merges items", function()
    local raw = table.concat({
      "- First item that is long enough to wrap across",
      "  a second line inside the terminal pane.",
      "- Second item stays on its own line.",
      "* Star item also unwraps its wrapped",
      "  continuation cleanly.",
      "+ Plus item stays separate.",
    }, "\n")
    local expected = table.concat({
      "- First item that is long enough to wrap across a second line inside the terminal pane.",
      "- Second item stays on its own line.",
      "* Star item also unwraps its wrapped continuation cleanly.",
      "+ Plus item stays separate.",
    }, "\n")
    eq(smart(raw, { cols = 52 }), expected)
  end)

  test("list: Unicode bullet and task checkboxes", function()
    local raw = table.concat({
      "• Bullet item with a long description that wraps",
      "  onto the continuation line cleanly.",
      "- [ ] Unchecked task item wrapped onto",
      "      another line here.",
      "- [x] Checked task item stays separate.",
    }, "\n")
    local expected = table.concat({
      "• Bullet item with a long description that wraps onto the continuation line cleanly.",
      "- [ ] Unchecked task item wrapped onto another line here.",
      "- [x] Checked task item stays separate.",
    }, "\n")
    eq(smart(raw, { cols = 50 }), expected)
  end)

  test("list: ordered lists with dot and paren markers", function()
    local raw = table.concat({
      "1. First ordered item wraps cleanly across",
      "   multiple terminal columns here.",
      "2. Second ordered item stays separate.",
      "10) Double digit item with paren marker wraps",
      "    onto the next line with hanging indent.",
    }, "\n")
    local expected = table.concat({
      "1. First ordered item wraps cleanly across multiple terminal columns here.",
      "2. Second ordered item stays separate.",
      "10) Double digit item with paren marker wraps onto the next line with hanging indent.",
    }, "\n")
    eq(smart(raw, { cols = 48 }), expected)
  end)

  test("list: nested sub-lists and wrapped continuations preserved", function()
    local raw = table.concat({
      "- Top level item that wraps neatly across",
      "  the first boundary here.",
      "  - Nested child item that also wraps",
      "    onto a deeper hanging line.",
      "  - Second nested child.",
      "- Second top level item.",
    }, "\n")
    local expected = table.concat({
      "- Top level item that wraps neatly across the first boundary here.",
      "  - Nested child item that also wraps onto a deeper hanging line.",
      "  - Second nested child.",
      "- Second top level item.",
    }, "\n")
    eq(smart(raw, { cols = 44 }), expected)
  end)

  test("list: Chinese list item unwraps without spaces", function()
    local raw = table.concat({
      "- 第一条中文列表项因为窗口宽度不足而",
      "  自动换行到了下一行。",
      "- 第二条中文列表项。",
    }, "\n")
    local expected = table.concat({
      "- 第一条中文列表项因为窗口宽度不足而自动换行到了下一行。",
      "- 第二条中文列表项。",
    }, "\n")
    eq(smart(raw, { cols = 40 }), expected)
  end)

  test("list: prose immediately followed by list and dedented prose after list", function()
    local raw = table.concat({
      "Key points to remember:",
      "- Point one",
      "- Point two",
      "This closing paragraph returns to column zero and wraps",
      "cleanly onto the second line right here.",
    }, "\n")
    local expected = table.concat({
      "Key points to remember:",
      "- Point one",
      "- Point two",
      "This closing paragraph returns to column zero and wraps cleanly onto the second line right here.",
    }, "\n")
    eq(smart(raw, { cols = 58 }), expected)
  end)

  test("list: indented code after list item ending in colon is NOT merged", function()
    local raw = table.concat({
      "- Example:",
      "    const x = 1;",
      "    return x;",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("list: colon item followed by YAML entries preserved verbatim", function()
    local raw = table.concat({
      "- Config:",
      "    host: localhost",
      "    port: 8080",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("regression: short lowercase continuation lines under list/prompt stay separate", function()
    local list_raw = table.concat({
      "- alpha",
      "  beta",
      "  gamma",
    }, "\n")
    eq(smart(list_raw, { cols = 80 }), list_raw)
    local prompt_raw = table.concat({
      "> hi",
      "  there",
    }, "\n")
    eq(smart(prompt_raw, { cols = 80 }), prompt_raw)
  end)

  test("structure: multi-paragraph blank lines preserved", function()
    local raw = table.concat({
      "First paragraph starts here and wraps cleanly",
      "onto a second line.",
      "",
      "Second paragraph also wraps neatly across",
      "two lines inside the window.",
    }, "\n")
    local expected = table.concat({
      "First paragraph starts here and wraps cleanly onto a second line.",
      "",
      "Second paragraph also wraps neatly across two lines inside the window.",
    }, "\n")
    eq(smart(raw, { cols = 48 }), expected)
  end)

  test("structure: headings and horizontal rules preserved", function()
    local raw = table.concat({
      "# Main Heading",
      "This paragraph sits right below the heading and wraps",
      "onto a second line cleanly.",
      "---",
      "## Subheading",
      "───",
      "Another short line.",
    }, "\n")
    local expected = table.concat({
      "# Main Heading",
      "This paragraph sits right below the heading and wraps onto a second line cleanly.",
      "---",
      "## Subheading",
      "───",
      "Another short line.",
    }, "\n")
    eq(smart(raw, { cols = 56 }), expected)
  end)

  test("structure: blockquote unwraps long continuation and preserves short breaks", function()
    local raw = table.concat({
      "> This is a long quoted sentence that wraps onto",
      "> the next line inside the blockquote.",
      ">",
      "> Short quote line.",
      "> Another short line.",
    }, "\n")
    local expected = table.concat({
      "> This is a long quoted sentence that wraps onto the next line inside the blockquote.",
      ">",
      "> Short quote line.",
      "> Another short line.",
    }, "\n")
    eq(smart(raw, { cols = 52 }), expected)
  end)

  test("structure: nested blockquote preserves prefix and unwraps continuation", function()
    local raw = table.concat({
      "> > This is a deeply nested blockquote line that",
      "> > wraps cleanly onto a second line here.",
    }, "\n")
    eq(smart(raw, { cols = 52 }), "> > This is a deeply nested blockquote line that wraps cleanly onto a second line here.")
  end)

  test("table: Markdown table rows never merge", function()
    local raw = table.concat({
      "| Name | Width | Notes |",
      "| :--- | :---: | ----: |",
      "| foo  | 80    | alpha |",
      "| bar  | 120   | beta  |",
    }, "\n")
    eq(smart(raw, { cols = 30 }), raw)
  end)

  test("table: box-drawing table rows never merge and borders stay intact", function()
    local raw = table.concat({
      "┌──────┬───────┐",
      "│ Name │ Value │",
      "├──────┼───────┤",
      "│ foo  │ 123   │",
      "└──────┴───────┘",
    }, "\n")
    eq(smart(raw, { cols = 20 }), raw)
  end)

  test("gutter: uniform `│ ` blockquote preserved conservatively (SC-07)", function()
    local raw = table.concat({
      "│ This prose sits inside a uniform vertical bar",
      "│ gutter that should stay intact conservatively",
      "│ whether selected alone or inside a document.",
    }, "\n")
    eq(smart(raw, { cols = 52 }), raw)
  end)

  test("gutter: uniform non-blockquote sidebar `▎ ` stripped and prose unwrapped", function()
    local raw = table.concat({
      "▎ This prose sits inside a uniform TUI sidebar",
      "▎ gutter that should be stripped before joining",
      "▎ the wrapped lines cleanly.",
    }, "\n")
    eq(
      smart(raw, { cols = 52 }),
      "This prose sits inside a uniform TUI sidebar gutter that should be stripped before joining the wrapped lines cleanly."
    )
  end)

  test("tree: directory tree output preserved", function()
    local raw = table.concat({
      "lua/",
      "├── rex_smart_copy/",
      "│   ├── utf8.lua",
      "│   ├── classify.lua",
      "│   └── unwrap.lua",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("normalization: CRLF converted to LF and trailing spaces trimmed", function()
    local raw = "This line has trailing padding spaces   \r\nand wraps onto the next line cleanly.   \r\n"
    eq(smart(raw, { cols = 42 }), "This line has trailing padding spaces and wraps onto the next line cleanly.\n")
  end)

  test("normalization: single line with no trailing newline stays without newline", function()
    eq(smart("Hello world   "), "Hello world")
  end)

  test("normalization: trim_trailing=false option respected", function()
    eq(smart("Hello   ", { trim_trailing = false }), "Hello   ")
  end)

  test("normalization: idempotency on already-unwrapped text", function()
    local once = smart("热气从锅\n  沿升起，混着豆浆和油条的气味。新的\n  一天已经开始。")
    eq(smart(once), once)
  end)

  test("integration: mixed headings, prose, list, table, code, and Chinese", function()
    local raw = table.concat({
      "  # Summary",
      "",
      "  This module unwraps terminal-wrapped lines cleanly",
      "  across narrow and wide panes without touching code.",
      "",
      "  - Supports Chinese:",
      "    这是一个足够长的中文说明段落，当终端窗口宽度达到五十四列",
      "    时会在行尾自动折行到下一行继续显示。",
      "  - Preserves URLs like https://example.com/a/b/",
      "    c/d.html cleanly.",
      "",
      "  | Case  | Result |",
      "  | ----- | ------ |",
      "  | CJK   | pass   |",
      "  | Table | pass   |",
      "",
      "  ```lua",
      "  local x = 1",
      "  local y = 2",
      "  ```",
    }, "\n")
    local expected = table.concat({
      "# Summary",
      "",
      "This module unwraps terminal-wrapped lines cleanly across narrow and wide panes without touching code.",
      "",
      "- Supports Chinese:",
      "  这是一个足够长的中文说明段落，当终端窗口宽度达到五十四列时会在行尾自动折行到下一行继续显示。",
      "- Preserves URLs like https://example.com/a/b/c/d.html cleanly.",
      "",
      "| Case  | Result |",
      "| ----- | ------ |",
      "| CJK   | pass   |",
      "| Table | pass   |",
      "",
      "```lua",
      "local x = 1",
      "local y = 2",
      "```",
    }, "\n")
    eq(smart(raw, { cols = 54 }), expected)
  end)

  test("regression SC-07: mixed prose and `│ ` blockquote unwraps prose only", function()
    local raw = table.concat({
      "This prose paragraph is long enough to wrap cleanly",
      "across two lines above a quoted section.",
      "",
      "│ Blockquote line one that is long enough to wrap",
      "│ onto a second line inside the terminal gutter.",
    }, "\n")
    local exp = table.concat({
      "This prose paragraph is long enough to wrap cleanly across two lines above a quoted section.",
      "",
      "│ Blockquote line one that is long enough to wrap",
      "│ onto a second line inside the terminal gutter.",
    }, "\n")
    eq(smart(raw, { cols = 54 }), exp)
  end)

  test("regression SC-08: sidebar gutter `▎ ` / `▏ ` + fenced code terminates and preserves trailing ws", function()
    eq(smart("▎ ```text\n▎ A  \n▎ B\t\n▎ \n▎ ```", { cols = 80 }), "```text\nA  \nB\t\n\n```")
    eq(smart("▏ ~~~text\n▏ A  \n▏ B\t\n▏ ~~~", { cols = 80 }), "~~~text\nA  \nB\t\n~~~")
    eq(smart("▎ ```lua\n▎ local x = 1  \n▎ local y = 2\t", { cols = 80 }), "```lua\nlocal x = 1  \nlocal y = 2\t")
    eq(
      smart("▏ This prose sits inside a thin left sidebar\n▏ gutter and wraps cleanly onto line two.", { cols = 48 }),
      "This prose sits inside a thin left sidebar gutter and wraps cleanly onto line two."
    )
    local control_pipe = "│ ```text\n│ A  \n│ B\t\n│ ```"
    eq(smart(control_pipe, { cols = 80 }), control_pipe)
    local control_heavy = "┃ ```text\n┃ A  \n┃ B\t\n┃ ```"
    eq(smart(control_heavy, { cols = 80 }), control_heavy)
  end)

  test("regression SC-10: trailing longer line under colon list does not merge short CJK items", function()
    local two_short = "- 权限：\n  只读\n  可写"
    eq(smart(two_short, { cols = 80 }), two_short)
    eq(smart(two_short), two_short)
    local mixed_len = "- 权限：\n  只读\n  可写\n  仅允许项目管理员修改此设置"
    eq(smart(mixed_len, { cols = 80 }), mixed_len)
    eq(smart(mixed_len), mixed_len)
    local wrapped_sub = "- 权限：\n  这是一段足够长的中文说明文字，因为终端宽度限制而在行尾位置被\n  自动折行到下一行继续显示。"
    local wrapped_exp = "- 权限：\n  这是一段足够长的中文说明文字，因为终端宽度限制而在行尾位置被自动折行到下一行继续显示。"
    eq(smart(wrapped_sub, { cols = 66 }), wrapped_exp)
    eq(smart(wrapped_sub), wrapped_exp)
  end)

  test("sc-13: preserve YAML lists, 3-level Pi trees, and restarted ordered sub-lists", function()
    local yaml = "- jobs:\n  - steps:\n    - run: build"
    eq(smart(yaml, { cols = 147 }), yaml)
    eq(smart(smart(yaml, { cols = 147 }), { cols = 147 }), yaml)
    local yaml_deep = "- item\n  - env: prod\n    - run: x"
    eq(smart(yaml_deep, { cols = 147 }), yaml_deep)

    local tree_024 = "- 服务：\n  - API：\n    - 读"
    eq(smart(tree_024, { cols = 147 }), tree_024)
    eq(smart(smart(tree_024, { cols = 147 }), { cols = 147 }), tree_024)
    local tree_048 = "- 服务：\n    - API：\n        - 读"
    eq(smart(tree_048, { cols = 147 }), tree_048)
    eq(smart(smart(tree_048, { cols = 147 }), { cols = 147 }), tree_048)
    local tree_059 = "- 服务：\n     - API：\n         - 读"
    eq(smart(tree_059, { cols = 147 }), tree_059)
    eq(smart(smart(tree_059, { cols = 147 }), { cols = 147 }), tree_059)
    local tree_159 = " - 服务：\n     - API：\n         - 读"
    local once = smart(tree_159, { cols = 147 })
    eq(once, tree_048)
    eq(smart(once, { cols = 147 }), tree_048)
    local multi_024 = "- 服务：\n  - API：\n    - 读\n  - DB：\n    - 写"
    eq(smart(multi_024, { cols = 147 }), multi_024)
    local multi_048 = "- 服务：\n    - API：\n        - 读\n    - DB：\n        - 写"
    eq(smart(multi_048, { cols = 147 }), multi_048)

    local ord_colon = "1. Ch1:\n  1. Sec1\n  2. Sec2"
    eq(smart(ord_colon, { cols = 147 }), ord_colon)
    local ord_nocolon = "1. Ch1\n  1. Sec1\n  2. Sec2"
    eq(smart(ord_nocolon, { cols = 147 }), ord_nocolon)
    local ord_deeper = "1. Ch1\n  2. Ch2\n    - sub"
    eq(smart(ord_deeper, { cols = 147 }), ord_deeper)

    eq(smart("1. Ch1\n  2. Ch2", { cols = 147 }), "1. Ch1\n2. Ch2")
    eq(smart("• A.\n  • B\n    • Sub\n  • C", { cols = 147 }), "• A.\n• B\n  • Sub\n• C")
  end)
end
