-- SPDX-License-Identifier: GPL-3.0-or-later
-- ZackOS entry file for Hyprland 0.57+ (Lua configuration only, ADR 0007).
--
-- ZackOS never replaces an existing ~/.config/hypr/hyprland.lua. If you already have one, add
-- the next line to it to use ZackOS (docs/HYPRLAND.md):
--
--     pcall(require, "zackos.init")
--
-- pcall keeps your configuration loading even if the ZackOS part is missing or broken.
pcall(require, "zackos.init")
