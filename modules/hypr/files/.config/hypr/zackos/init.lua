-- SPDX-License-Identifier: GPL-3.0-or-later
-- ZackOS namespace loader. Loaded from hyprland.lua with require("zackos.init").
--
-- Order matters: the safety layer loads first, then optional components. Every component is
-- loaded through pcall, so a missing or broken optional file cannot stop the configuration:
-- the recovery keybinds are already registered by then. Failures are collected in
-- M.errors (component name -> message) instead of being raised.
--
-- M2 is a skeleton: there is deliberately no window management, monitor, input, autostart,
-- idle or desktop-utility behavior here yet.

local M = { errors = {} }

local function load_component(name)
  local ok, result = pcall(require, "zackos." .. name)
  if ok then
    return result
  end
  M.errors[name] = tostring(result)
  return nil
end

M.safe = load_component("safe")

-- Optional components (never required for recovery).
M.theme = load_component("theme")

return M
