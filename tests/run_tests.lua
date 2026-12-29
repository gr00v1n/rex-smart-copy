-- Modular automated test runner for Rex Smart Copy pure-Lua core.
-- Compatible with Lua 5.1, LuaJIT, 5.3, 5.4, and 5.5.
-- Run with:
--   luajit tests/run_tests.lua
--   lua tests/run_tests.lua
--   rex do tests/run_tests.lua

local script_path = arg and arg[0] or "tests/run_tests.lua"
local script_dir = script_path:match("^(.*)/[^/]+$") or "."
local root_dir = script_dir:match("^(.*)/[^/]+$") or "."
package.path = root_dir .. "/lua/?.lua;" .. root_dir .. "/lua/?/init.lua;" .. package.path

local mods = {
  utf8 = require("rex_smart_copy.utf8"),
  token = require("rex_smart_copy.token"),
  inline = require("rex_smart_copy.inline"),
  classify = require("rex_smart_copy.classify"),
  layout = require("rex_smart_copy.layout"),
  boundary = require("rex_smart_copy.boundary"),
  unwrap = require("rex_smart_copy.unwrap"),
}
mods.smart = function(input, opts)
  return mods.unwrap.smart_copy(input, opts)
end

local passed, failed, skipped, failures = 0, 0, 0, {}

local function visible(s)
  return (s:gsub("\r", "\\r"):gsub("\n", "\\n\n"):gsub(" ", "·"))
end

local function test(name, fn)
  local ok, err = pcall(fn)
  if ok then
    passed = passed + 1
  else
    failed = failed + 1
    failures[#failures + 1] = { name = name, err = tostring(err) }
    io.stderr:write("FAIL: " .. name .. "\n  " .. tostring(err) .. "\n")
  end
end

local function skip(name, reason)
  skipped = skipped + 1
  io.stderr:write("SKIP: " .. name .. " (" .. tostring(reason) .. ")\n")
end

local function eq(actual, expected, msg)
  if actual ~= expected then
    error(string.format("%s\nexpected:\n%s\nactual:\n%s", msg or "mismatch", visible(tostring(expected)), visible(tostring(actual))), 2)
  end
end

local TEST_MODULES = {
  "test_utf8.lua",
  "test_token.lua",
  "test_inline.lua",
  "test_code.lua",
  "test_layout.lua",
  "test_boundary.lua",
  "test_invariants.lua",
}

for _, fname in ipairs(TEST_MODULES) do
  local run_mod = dofile(script_dir .. "/" .. fname)
  run_mod(test, eq, mods.smart, mods, root_dir, skip)
end

local run_fixture_tests = dofile(script_dir .. "/test_fixtures.lua")
run_fixture_tests(root_dir, test, eq, mods.smart)

local runtime = _G.jit and _G.jit.version or _VERSION
if skipped > 0 then
  print(string.format("[%s] %d passed, %d failed, %d skipped", runtime, passed, failed, skipped))
else
  print(string.format("[%s] %d passed, %d failed", runtime, passed, failed))
end
if failed > 0 then
  os.exit(1)
end
