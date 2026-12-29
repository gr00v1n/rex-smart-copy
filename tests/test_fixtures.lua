-- Automated regression tests against real Pi (1.12.0) and Antigravity CLI (1.6.4)
-- fixtures in fixtures/.
-- Pure Lua 5.1 / LuaJIT / 5.3 / 5.4 / 5.5 compatible.

return function(root_dir, test, eq, smart)
  local function read_fixture(name)
    local path = root_dir .. "/fixtures/" .. name
    local f, err = io.open(path, "rb")
    if not f then
      error("unable to open fixture " .. path .. ": " .. tostring(err))
    end
    local data = f:read("*a")
    f:close()
    return data
  end

  local fixture_pairs = {
    { "pi_tui_w64_raw.txt", "pi_tui_w64_expected.txt", 64 },
    { "pi_tui_w64_raw_trimmed.txt", "pi_tui_w64_expected.txt", 64 },
    { "pi_tui_w108_raw.txt", "pi_tui_w108_expected.txt", 108 },
    { "pi_tui_w108_raw_trimmed.txt", "pi_tui_w108_expected.txt", 108 },
    { "pi_tui_w64_midline_selection.txt", "pi_tui_w64_midline_expected.txt", 64 },
    { "pi_tui_cjk_heading_hr_w64_raw.txt", "pi_tui_cjk_heading_hr_w64_expected.txt", 64 },
    { "pi_tui_cjk_heading_hr_w108_raw.txt", "pi_tui_cjk_heading_hr_w108_expected.txt", 108 },
    { "pi_tui_pad2_w60_raw.txt", "pi_tui_pad2_w60_expected.txt", 60 },
    { "agy_tui_editor_w108_raw.txt", "agy_tui_editor_w108_expected.txt", 108 },
  }

  for _, pair in ipairs(fixture_pairs) do
    local raw_name, exp_name, cols = pair[1], pair[2], pair[3]
    test("fixture: " .. raw_name .. " (cols=" .. cols .. ")", function()
      eq(smart(read_fixture(raw_name), { cols = cols }), read_fixture(exp_name))
    end)
    test("fixture: " .. raw_name .. " (cols=nil)", function()
      eq(smart(read_fixture(raw_name)), read_fixture(exp_name))
    end)
  end

  -- agy callout box: uniform 1-space outer margin may be stripped, while every
  -- line break and heavy-bar `┃ ` gutter must stay preserved conservatively.
  local callout_expected = table.concat({
    "┃ Introducing Gemini Helium",
    "┃ The next evolution of Gemini models for efficient, fast",
    "┃ tasks.",
    "┃ esc to dismiss",
  }, "\n") .. "\n"

  test("fixture: agy_tui_callout_w64_raw.txt preserved conservatively (cols=64)", function()
    eq(smart(read_fixture("agy_tui_callout_w64_raw.txt"), { cols = 64 }), callout_expected)
  end)

  test("fixture: agy_tui_callout_w64_raw.txt preserved conservatively (cols=nil)", function()
    eq(smart(read_fixture("agy_tui_callout_w64_raw.txt")), callout_expected)
  end)

  -- SC-07: Standalone selection of Pi lines 34-36 (`│ ` blockquote) must match
  -- whole-file behavior (strip uniform 1-space outer margin, preserve `│ ` and newlines).
  test("fixture: SC-07 standalone Pi w64 blockquote matches whole-file behavior", function()
    local raw_all = read_fixture("pi_tui_w64_raw_trimmed.txt")
    local raw_lines = {}
    for l in (raw_all .. "\n"):gmatch("([^\n]*)\n") do
      raw_lines[#raw_lines + 1] = l
    end
    local bq_slice = table.concat({ raw_lines[34], raw_lines[35], raw_lines[36] }, "\n")
    local bq_expected = table.concat({
      "│ Blockquote line that is long enough to wrap onto a second",
      "│ line inside the terminal so we can verify quote border",
      "│ gutters.",
    }, "\n")
    eq(smart(bq_slice, { cols = 64 }), bq_expected)
    eq(smart(bq_slice), bq_expected)
    -- Confirm exact slice appears verbatim in whole-file smart_copy output.
    local full_out = smart(raw_all, { cols = 64 })
    eq(full_out:find(bq_expected, 1, true) ~= nil, true)
  end)

  -- Confirm idempotency on the full complex Pi fixtures.
  test("fixture: idempotency on pi_tui_w64 and pi_tui_w108", function()
    local w64 = smart(read_fixture("pi_tui_w64_raw.txt"), { cols = 64 })
    eq(smart(w64, { cols = 64 }), w64)
    local w108 = smart(read_fixture("pi_tui_w108_raw.txt"), { cols = 108 })
    eq(smart(w108, { cols = 108 }), w108)
  end)
end
