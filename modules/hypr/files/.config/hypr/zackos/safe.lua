-- SPDX-License-Identifier: GPL-3.0-or-later
-- ZackOS safety layer: the minimum you need to recover a session. It is loaded before every
-- optional component and uses only API names verified against hyprland-0.57.2 (M0):
-- hl.bind, hl.dsp.exec_cmd, hl.dsp.exit, hl.dsp.reload_config.
--
--   SUPER + Return           open a terminal (kitty, from Fedora)
--   SUPER + SHIFT + E        exit Hyprland (back to the login screen, where GNOME is listed)
--   SUPER + SHIFT + R        reload the configuration
--
-- Each binding is registered on its own inside pcall, so a problem with one of them never
-- costs you the others.

local M = {}

M.keys = {
  terminal = "SUPER + Return",
  exit = "SUPER + SHIFT + E",
  reload = "SUPER + SHIFT + R",
}

local function try(fn)
  local ok = pcall(fn)
  return ok
end

M.registered = {
  terminal = try(function() hl.bind(M.keys.terminal, hl.dsp.exec_cmd("kitty")) end),
  exit = try(function() hl.bind(M.keys.exit, hl.dsp.exit()) end),
  reload = try(function() hl.bind(M.keys.reload, hl.dsp.reload_config()) end),
}

if not M.registered.reload then
  -- Fallback seen working in M0 (`hyprctl reload`, shipped with the package).
  M.registered.reload = try(function() hl.bind(M.keys.reload, hl.dsp.exec_cmd("hyprctl reload")) end)
end

return M
