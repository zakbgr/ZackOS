-- SPDX-License-Identifier: GPL-3.0-or-later
-- ZackOS namespace loader. hyprland.lua calls require("zackos.init").load() on every
-- evaluation of the configuration.
--
-- Order matters: the safety layer registers first, then optional components load. Every
-- step runs through pcall, so a missing or broken optional file cannot stop the configuration
-- or remove the recovery keybinds. Failures are kept in M.errors (component -> message) and
-- printed with print(); print() output reached Hyprland's log in M0 (hlPrint) and every use is
-- wrapped in pcall, so reporting can never raise.
--
-- load() clears the ZackOS components from package.loaded before requiring them. Whether
-- Hyprland starts a fresh Lua state on reload is not verified (M3); this works either way.
--
-- M2 is a skeleton: there is deliberately no window management, monitor, input, autostart,
-- idle or desktop-utility behavior here yet.

local M = { errors = {} }

local function report(name, err)
  pcall(function() print("ZackOS: component '" .. name .. "' failed: " .. tostring(err)) end)
end

local function fail(name, err)
  M.errors[name] = tostring(err)
  report(name, err)
end

local function load_component(name)
  package.loaded["zackos." .. name] = nil
  local ok, result = pcall(require, "zackos." .. name)
  if ok then
    return result
  end
  fail(name, result)
  return nil
end

function M.load()
  M.errors = {}

  M.safe = load_component("safe")
  if M.safe ~= nil then
    local ok, registered = pcall(M.safe.register)
    if not ok then
      fail("safe", registered)
    else
      for key, done in pairs(registered) do
        if not done then
          fail("safe." .. key, "binding not registered")
        end
      end
    end
  end

  -- Optional components (never required for recovery).
  M.theme = load_component("theme")
end

return M
