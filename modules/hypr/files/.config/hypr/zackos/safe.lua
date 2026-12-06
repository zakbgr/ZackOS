-- SPDX-License-Identifier: GPL-3.0-or-later
-- ZackOS safety layer: the minimum you need to recover a session. It is loaded before every
-- optional component. This file has no side effects when it is required; init.lua calls
-- register() on every evaluation of the configuration (see docs/HYPRLAND.md, "Reload").
--
--   SUPER + Return           open a terminal: kitty (must be installed; see docs/HYPRLAND.md)
--   SUPER + SHIFT + E        exit Hyprland (back to the login screen, where GNOME is listed)
--   SUPER + SHIFT + R        reload the configuration
--
-- Evidence, kept honest (details in docs/HYPRLAND.md):
--   * Names present in the hyprland-0.57.2 runtime API dump (M0): hl.bind,
--     hl.dsp.exec_cmd, hl.dsp.exit, hl.dsp.reload_config.
--   * `Hyprland --verify-config` accepted a config binding SUPER + Return to exec_cmd and
--     SUPER + SHIFT + E to hl.dsp.exit() (M0 "zackos_sketch": parsing only).
--   * NOT verified: what any key press actually does, the call semantics of
--     hl.dsp.reload_config(), and whether `hyprctl reload` works. Real behavior is M3.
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

-- register(): bind the three recovery keys. Returns a table name -> boolean (registered).
function M.register()
  local registered = {
    terminal = try(function() hl.bind(M.keys.terminal, hl.dsp.exec_cmd("kitty")) end),
    exit = try(function() hl.bind(M.keys.exit, hl.dsp.exit()) end),
    reload = try(function() hl.bind(M.keys.reload, hl.dsp.reload_config()) end),
  }
  if not registered.reload then
    -- Fallback if registering the dispatcher raised. M0 only showed that a binding to
    -- exec_cmd("hyprctl reload") PARSES; that the command works when pressed is unverified.
    registered.reload = try(function() hl.bind(M.keys.reload, hl.dsp.exec_cmd("hyprctl reload")) end)
  end
  M.registered = registered
  return registered
end

return M
