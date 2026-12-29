-- Unit tests for token extraction, URLs, paths, flags, SC-11, SC-15, and SC-17.

return function(test, eq, smart, mods)
  local classify = mods.classify

  test("hyphen: compound word wrapped across hyphen keeps hyphen without space", function()
    local raw = "This plugin provides reliable multi-\nline unwrapping for terminals."
    eq(smart(raw, { cols = 40 }), "This plugin provides reliable multi-line unwrapping for terminals.")
  end)

  test("hyphen: spaced dash keeps spaces", function()
    local raw = "First clause is long enough to wrap -\nsecond clause continues right here."
    eq(smart(raw, { cols = 38 }), "First clause is long enough to wrap - second clause continues right here.")
  end)

  test("url: wrapped mid-path with slash", function()
    local raw = "https://www.superlogical.com/rex/docs/reference/\nlua"
    eq(smart(raw, { cols = 50 }), "https://www.superlogical.com/rex/docs/reference/lua")
  end)

  test("url: wrapped mid-segment with query string", function()
    local raw = "https://example.com/very/long/path/to/some/reso\nurce?foo=bar&baz=qux"
    eq(smart(raw, { cols = 50 }), "https://example.com/very/long/path/to/some/resource?foo=bar&baz=qux")
  end)

  test("url: wrapped mid-host right after dot", function()
    local raw = "https://docs.example.\ncom/guide/start"
    eq(smart(raw), "https://docs.example.com/guide/start")
  end)

  test("url: complete URL followed by plain English word keeps space", function()
    local raw = "Visit https://example.com/docs/getting-started\nfor more information about setup."
    eq(smart(raw, { cols = 48 }), "Visit https://example.com/docs/getting-started for more information about setup.")
  end)

  test("url: separate URLs on consecutive lines are NOT merged", function()
    local raw = "https://example.com/a.html\nhttps://example.com/b.html"
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("url: wrapped mid-path inside a prose sentence joins without space", function()
    local raw = table.concat({
      "Please check https://example.com/docs/very/long/pa",
      "th/to/file.html for more details about usage.",
    }, "\n")
    eq(
      smart(raw, { cols = 50 }),
      "Please check https://example.com/docs/very/long/path/to/file.html for more details about usage."
    )
  end)

  test("path: wrapped absolute macOS file path rejoins with no space", function()
    local raw = "Open /Users/alice/projects/rex/plugin/lua/rex_smart_c\nopy/unwrap.lua to inspect it."
    eq(smart(raw, { cols = 55 }), "Open /Users/alice/projects/rex/plugin/lua/rex_smart_copy/unwrap.lua to inspect it.")
  end)

  test("path: wrapped home and relative paths", function()
    eq(smart("~/.config/rex/plugins/smart_co\npy/init.lua", { cols = 32 }), "~/.config/rex/plugins/smart_copy/init.lua")
    eq(smart("./lua/rex_smart_copy/\nunwrap.lua"), "./lua/rex_smart_copy/unwrap.lua")
    eq(smart("a/b/c/d/\ne/f.lua"), "a/b/c/d/e/f.lua")
  end)

  test("path: separate absolute paths on consecutive lines are NOT merged", function()
    local raw = table.concat({
      "/Users/alice/foo.lua",
      "/Users/alice/bar.lua",
      "/Users/alice/baz.lua",
    }, "\n")
    eq(smart(raw, { cols = 80 }), raw)
  end)

  test("path: complete path followed by plain word at wrap edge keeps space", function()
    local raw = "Open /Users/alice/projects/rex/plugin/lua/unwrap\nwhen editing the plugin."
    eq(smart(raw, { cols = 48 }), "Open /Users/alice/projects/rex/plugin/lua/unwrap when editing the plugin.")
  end)

  test("token: long unbroken CLI flag wrapped at hyphen or width", function()
    eq(smart("--enable-experimental-smart-\ncopy-mode"), "--enable-experimental-smart-copy-mode")
    eq(
      smart("a-very-long-unbroken-token-without-any-s\npaces-in-it-123456", { cols = 40 }),
      "a-very-long-unbroken-token-without-any-spaces-in-it-123456"
    )
  end)

  test("regression: ambiguous shell words in prose do not break URL rejoining", function()
    eq(classify.code_score("lua for documentation."), 0)
    eq(classify.code_score("python is installed."), 0)
    eq(classify.code_score("node modules live here."), 0)
    eq(classify.code_score("source code lives here."), 0)
    eq(classify.code_score("cat slept peacefully."), 0)
    eq(classify.code_score("lua tests/run_tests.lua"), 4)
    eq(classify.code_score("python app.py --port 8080"), 4)
    eq(classify.code_score("node server.js"), 4)
    eq(classify.code_score("source ~/.zshrc"), 4)
    eq(classify.code_score("cat /etc/hosts"), 4)
    eq(classify.code_score('echo "hello world"'), 4)
    eq(
      smart("See https://www.superlogical.com/rex/docs/reference/\nlua for documentation.", { cols = 80 }),
      "See https://www.superlogical.com/rex/docs/reference/lua for documentation."
    )
  end)

  test("regression SC-11: short URL followed by local absolute path stays separate", function()
    local bare = "https://example.com\n/Users/test/file.txt"
    eq(smart(bare, { cols = 80 }), bare)
    eq(smart(bare), bare)

    local list_pair = "- https://example.com\n  /Users/test/file.txt"
    eq(smart(list_pair, { cols = 80 }), list_pair)
    eq(smart(list_pair), list_pair)

    local short_sub = "https://example.com\n/sub/path"
    eq(smart(short_sub, { cols = 80 }), short_sub)

    eq(smart("https://www.superlogical.com/rex/docs\n/reference/lua", { cols = 40 }), "https://www.superlogical.com/rex/docs/reference/lua")
    eq(smart("https://example.com\n/docs", { cols = 22 }), "https://example.com/docs")

    local base_url = "https://github.com/example/project/blob/main"
    for _, seg in ipairs({ "/lib/utils.lua", "/dev/guide", "/src/utils.lua", "/docs/guide" }) do
      eq(smart(base_url .. "\n" .. seg, { cols = 44 }), base_url .. seg)
      eq(smart(base_url .. "\n" .. seg), base_url .. seg)
      eq(smart("- " .. base_url .. "\n  " .. seg, { cols = 46 }), "- " .. base_url .. seg)
      eq(smart("- " .. base_url .. "\n  " .. seg), "- " .. base_url .. seg)
    end
    for _, seg in ipairs({ "/lib/utils.lua", "/dev/guide" }) do
      local short_url = "https://example.com\n" .. seg
      eq(smart(short_url, { cols = 80 }), short_url)
      eq(smart(short_url), short_url)
    end
    local strict_mac = base_url .. "\n/Users/test/file.txt"
    eq(smart(strict_mac, { cols = 44 }), strict_mac)
    eq(smart(strict_mac, { cols = 80 }), strict_mac)
  end)

  test("sc-15: preserve sentence-end numbers before independent counts, keep decimals/versions", function()
    local count_cases = {
      "You are on Node 22.\n2 packages need updates.",
      "Build 23.\n12 errors remain.",
      "Build 23.\n12 Errors remain.",
      "Build 23.\n12 ERRORS.",
      "Node 22.\n2 个包需要更新。",
      "Node 22.\n2个包需要更新。",
      "Exit code 0.\n2 warnings.",
      "Step 3.\n14",
      "The ratio is 0.\n5 seconds.",
    }
    local widths = { 42, 80, 131, 147, 220, false }
    for _, raw in ipairs(count_cases) do
      local hang = "- " .. raw:gsub("\n", "\n  ")
      local flush = "• " .. raw
      for _, w in ipairs(widths) do
        local opts = w and { cols = w } or {}
        eq(smart(raw, opts), raw, "prose w=" .. tostring(w) .. " " .. raw)
        eq(smart(hang, opts), hang, "hang w=" .. tostring(w) .. " " .. raw)
        eq(smart(flush, opts), flush, "flush w=" .. tostring(w) .. " " .. raw)
      end
    end

    -- Genuine decimals, multi-dot versions, and operator/delimiter expressions still join.
    eq(smart("数值约为 3.\n14", { cols = 40 }), "数值约为 3.14")
    eq(smart("数值约为 3.\n14，误差很小。", { cols = 80 }), "数值约为 3.14，误差很小。")
    eq(smart("版本 v1.\n2 已发布", { cols = 40 }), "版本 v1.2 已发布")
    eq(smart("min(62, floor(width * 0.\n55))", { cols = 40 }), "min(62, floor(width * 0.55))")
    eq(smart("The value is (0.\n55", { cols = 80 }), "The value is (0.55")
    eq(smart("The value is =3.\n14", { cols = 80 }), "The value is =3.14")
    eq(smart("Upgrade to 1.2.\n3 beta.", { cols = 40 }), "Upgrade to 1.2.3 beta.")
    eq(smart("Loopback 127.0.0.\n1", { cols = 80 }), "Loopback 127.0.0.1")
    eq(smart("• 版本 v1.\n2 已发布", { cols = 40 }), "• 版本 v1.2 已发布")
    eq(smart("- 版本 v1.\n  2 已发布", { cols = 40 }), "- 版本 v1.2 已发布")
  end)

  test("sc-17: linear O(L) suffix/trim scans handle long strings cleanly", function()
    local n = 8192
    local a_str = string.rep("a", n)
    local d_str = string.rep("1", n)
    eq(smart(a_str .. "\nnext", { cols = 80 }), a_str .. "next")
    eq(smart(a_str .. ".\nnext", { cols = 80 }), a_str .. ". next")
    eq(smart(d_str .. ".\nnext", { cols = 80 }), d_str .. ". next")
    eq(smart(a_str .. "-.\nnext", { cols = 80 }), a_str .. "-. next")
    eq(smart(a_str .. "，\nnext", { cols = 80 }), a_str .. "，next")
    eq(smart(a_str .. "!\nnext", { cols = 80 }), a_str .. "! next")
    eq(smart("lua " .. a_str .. "\nnext", { cols = 80 }), "lua " .. a_str .. " next")
    eq(smart("lua " .. a_str .. ".lua\nnext", { cols = 80 }), "lua " .. a_str .. ".lua\nnext")
    eq(smart("lua " .. a_str .. "/x\nnext", { cols = 80 }), "lua " .. a_str .. "/x\nnext")
    eq(smart("• 调试时可以查看 console.\nlog(x) 的输出", { cols = 80 }), "• 调试时可以查看 console.log(x) 的输出")
    eq(smart("调试时可以查看（例如 console.\nlog(x)）输出", { cols = 80 }), "调试时可以查看（例如 console.log(x)）输出")
    eq(classify.trim_ws(" \t  hi there  \t\r"), "hi there")
    eq(classify.trim_trailing_ws("hi  \t\r"), "hi")
  end)

  test("sc-21: complete ASCII URL/path followed by CJK keeps space; genuine CJK URLs join", function()
    -- Exact SC-21 repros across prose, unordered, ordered, and multi-bullet layouts.
    eq(
      smart(" 请访问 https://example.com/guide/intro\n 了解本次发布的全部说明。", { cols = 42 }),
      "请访问 https://example.com/guide/intro 了解本次发布的全部说明。"
    )
    eq(
      smart("需要更多信息时请先打开我们的在线文档 https://example.com\n然后按照说明操作。", { cols = 60 }),
      "需要更多信息时请先打开我们的在线文档 https://example.com 然后按照说明操作。"
    )
    eq(
      smart("- 请访问 https://example.com/guide/intro\n  了解本次发布的全部说明。", { cols = 42 }),
      "- 请访问 https://example.com/guide/intro 了解本次发布的全部说明。"
    )
    eq(
      smart("1. 请访问 https://example.com/guide/intro\n   了解本次发布的全部说明。", { cols = 42 }),
      "1. 请访问 https://example.com/guide/intro 了解本次发布的全部说明。"
    )
    eq(
      smart("• 请访问 https://example.com/guide/intro\n了解本次发布的全部说明。\n• 第二条。", { cols = 42 }),
      "• 请访问 https://example.com/guide/intro 了解本次发布的全部说明。\n• 第二条。"
    )
    -- Extensionless path followed by CJK prose gets a space.
    eq(
      smart("请先查看安装目录下面的 /usr/local/bin\n了解详情以及后续配置步骤。", { cols = 42 }),
      "请先查看安装目录下面的 /usr/local/bin 了解详情以及后续配置步骤。"
    )
    -- CJK punctuation after complete URL still attaches with "".
    eq(
      smart("请直接打开官方文档站点 https://example.com\n，请查看说明。", { cols = 44 }),
      "请直接打开官方文档站点 https://example.com，请查看说明。"
    )
    -- Genuine wrapped Chinese URLs & ASCII URL segments keep "".
    eq(smart("https://zh.wikipedia.org/wiki/\n中文百科", { cols = 42 }), "https://zh.wikipedia.org/wiki/中文百科")
    eq(smart("https://example.com/search?q=\n智能复制", { cols = 42 }), "https://example.com/search?q=智能复制")
    eq(smart("https://zh.wikipedia.org/wiki/智能\n复制", { cols = 42 }), "https://zh.wikipedia.org/wiki/智能复制")
    eq(smart("https://github.com/example/project/blob/main\n/lib/utils.lua", { cols = 44 }), "https://github.com/example/project/blob/main/lib/utils.lua")
    eq(smart("https://github.com/example/project/blob/main\n/dev/guide", { cols = 44 }), "https://github.com/example/project/blob/main/dev/guide")
    eq(smart("https://example.com/very/long/path/to/some/reso\nurce?foo=bar&baz=qux", { cols = 50 }), "https://example.com/very/long/path/to/some/resource?foo=bar&baz=qux")
  end)
end
