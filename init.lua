-- Rex Smart Copy plugin entry point (`require("plugins.smart-copy")`).
-- Works from a plain clone at ~/.config/rex/plugins/smart-copy and via rexpkg.
--
-- Usage in ~/.config/rex/init.lua:
--   require("plugins.smart-copy").setup()                       -- Command Palette only (no key bound)
--   require("plugins.smart-copy").setup{ key = "alt+cmd+c" }    -- Bind Cmd+Option+C (recommended on macOS)

local source = ""
if type(debug) == "table" and type(debug.getinfo) == "function" then
  local info = debug.getinfo(1, "S")
  if info and type(info.source) == "string" then
    source = info.source
  end
end

local here = source:gsub("^@", ""):match("^(.*)/[^/]+$") or "."
local plugin = dofile(here .. "/plugin/rex_smart_copy_plugin.lua")

local M = {}

function M.setup(opts)
  local cfg = {}
  if type(opts) == "table" then
    for k, v in pairs(opts) do
      cfg[k] = v
    end
  end
  if type(cfg.lua_root) ~= "string" or cfg.lua_root == "" then
    cfg.lua_root = here .. "/lua"
  end
  return plugin.setup(cfg)
end

setmetatable(M, { __index = plugin })

return M
