-- SPDX-License-Identifier: GPL-3.0-or-later
-- ZackOS entry file for Hyprland 0.57+ (Lua configuration only, ADR 0007).
--
-- ZackOS never replaces an existing ~/.config/hypr/hyprland.lua. If you already have one, YOU
-- must add the block below to it; nothing loads ZackOS until you do (docs/HYPRLAND.md).
-- The block keeps your configuration loading even if the ZackOS part is missing or broken, and
-- leaves the reason in the global ZACKOS_STARTUP_ERROR (nil when everything loaded).
do
  local ok, err = pcall(function() require("zackos.init").load() end)
  pcall(function()
    ZACKOS_STARTUP_ERROR = (not ok) and tostring(err) or nil
    if not ok then print("ZackOS: startup failed: " .. tostring(err)) end
  end)
end
