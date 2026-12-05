-- GENERATED FILE. DO NOT EDIT.
-- Source: design/palette.toml (template: design/templates/hyprland.lua.tmpl)
-- Regenerate: python3 scripts/render-theme.py
-- SPDX-License-Identifier: GPL-3.0-or-later
-- Data only: this module returns a table and never calls the `hl` API, so it can be loaded
-- (and unit-tested) by any Lua 5.4 interpreter. Hyprland 0.57+ reads Lua configuration only.
-- Use from hyprland.lua with:  local theme = require("zackos.theme")
-- Colors are strings in the notation Hyprland accepts, e.g. theme.colors.accent = "rgb(rrggbb)".

return {
  colors = {
    background     = "rgb(090e12)",
    background_alt = "rgb(111b22)",
    accent         = "rgb(00d9ff)",
    green          = "rgb(00e676)",
    text           = "rgb(d8e5e9)",
    muted          = "rgb(81949c)",
    border         = "rgb(20323b)",
    warning        = "rgb(ffb300)",
    error          = "rgb(ff5252)",
  },
  geometry = {
    rounding    = 8,
    border_size = 2,
    gaps_in     = 4,
    gaps_out    = 8,
  },
  effects = {
    opacity_active   = 0.97,
    opacity_inactive = 0.9,
    animation_fast_ms   = 120,
    animation_normal_ms = 220,
  },
}
