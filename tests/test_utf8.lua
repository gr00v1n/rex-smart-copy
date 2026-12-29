-- Unit tests for pure-Lua UTF-8 decoder, display width, canonical sets, and trimmers.

return function(test, eq, _, mods)
  local utf8 = mods.utf8
  local smart = mods.smart

  test("utf8: ASCII width and decode", function()
    eq(utf8.display_width("hello"), 5)
    eq(utf8.display_width(""), 0)
    local cp, nxt, ok = utf8.decode_at("A", 1)
    eq(cp, 65)
    eq(nxt, 2)
    eq(ok, true)
  end)

  test("utf8: CJK and fullwidth display width", function()
    eq(utf8.display_width("热气从锅"), 8)
    eq(utf8.display_width("你好，世界！"), 12)
    eq(utf8.display_width("abc中文def"), 10)
    eq(utf8.display_width("ＡＢＣ"), 6)
    eq(utf8.display_width("日本語テスト"), 12)
    eq(utf8.display_width("안녕하세요"), 10)
  end)

  test("utf8: box-drawing chars are width 1", function()
    eq(utf8.display_width("┌──┐"), 4)
    eq(utf8.display_width("│hi│"), 4)
  end)

  test("utf8: combining marks are width 0", function()
    eq(utf8.display_width("e\204\129"), 1)
  end)

  test("utf8: invalid byte sequence does not crash or loop", function()
    local w = utf8.display_width("a\255b")
    eq(w, 3)
    local cp, nxt, ok = utf8.decode_at("\255", 1)
    eq(cp, nil)
    eq(nxt, 2)
    eq(ok, false)
  end)

  test("utf8: strip_leading_cols handles spaces and tabs", function()
    eq(utf8.strip_leading_cols("    hello", 2), "  hello")
    eq(utf8.strip_leading_cols("    hello", 4), "hello")
    eq(utf8.strip_leading_cols("\thello", 2), "  hello")
    eq(utf8.strip_leading_cols("\thello", 4), "hello")
  end)

  test("utf8: nil and empty inputs", function()
    eq(smart(nil), "")
    eq(smart(""), "")
  end)

  test("utf8: 4-byte emoji width and decode", function()
    eq(utf8.display_width("🚀ok"), 4)
    local cp, nxt, ok = utf8.decode_at("🚀", 1)
    eq(cp, 0x1F680)
    eq(nxt, 5)
    eq(ok, true)
  end)

  test("utf8: last_char O(1) matches 1/2/3/4-byte and invalid UTF-8 (SC-01)", function()
    local ch, cp
    ch, cp = utf8.last_char("abc"); eq(ch, "c"); eq(cp, 99)
    ch, cp = utf8.last_char("café"); eq(ch, "é"); eq(cp, 0x00E9)
    ch, cp = utf8.last_char("热气从锅"); eq(ch, "锅"); eq(cp, 0x9505)
    ch, cp = utf8.last_char("hi🚀"); eq(ch, "🚀"); eq(cp, 0x1F680)
    ch, cp = utf8.last_char("a\255"); eq(ch, "\255"); eq(cp, nil)
    ch, cp = utf8.last_char(""); eq(ch, nil); eq(cp, nil)
  end)

  test("utf8: canonical ideograph helpers and O(L) trimmers", function()
    eq(utf8.has_ideograph("，。"), false)
    eq(utf8.has_ideograph("你好"), true)
    eq(utf8.count_ideographs("a中b文，c"), 2)
    eq(utf8.is_cjk_kinsoku_start(0xFF0C), true)
    eq(utf8.is_cjk_kinsoku_start(0x4E2D), false)
    eq(utf8.trim_ws(" \t  hi there  \t\r"), "hi there")
    eq(utf8.trim_trailing_ws("hi  \t\r"), "hi")
    eq(utf8.trim_trailing_spaces("hi\t  "), "hi\t")
  end)
end
