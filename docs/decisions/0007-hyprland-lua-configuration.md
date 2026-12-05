# ADR 0007: Hyprland is configured in Lua only

- Status: proposed (M1 of Phase 5, awaiting the project owner's review)
- Date: 2026-12-05
- Related: ADR 0001 (COPR source), ADR 0003 (committed generated files), ADR 0005 (COPR isolation)

## Context

The Phase 2 theme fragment was written in hyprlang (`$variable = rgb(...)`, loaded with `source =`). M0 verified the real `hyprland-0.57.2-2.fc44` package from the `lionheartp/Hyprland` COPR in a disposable Fedora 44 container (workflow run 47320249650, scripts in `m0/`):

- The package ships a Lua configuration example (`/usr/share/hypr/hyprland.lua`) and Lua type stubs (`/usr/share/hypr/stubs/hl.meta.lua`), not a hyprlang one.
- `Hyprland --verify-config -c <file>` runs headless and returned rc=0 for a valid Lua file and rc=1, with file and line, for syntax errors, unknown config keys, bad values, runtime errors and a failing `require`.
- A `require` of a missing module aborts the whole configuration unless it is wrapped in `pcall`, which returned rc=0.
- The old generated fragment could not be loaded by this version at all.

## Decision

1. The ZackOS Hyprland configuration is Lua only (`hyprland.lua`). No hyprlang fallback is written or generated.
2. The theme is a generated Lua module, `modules/hypr/files/.config/hypr/zackos/theme.lua`, produced from `design/palette.toml` by `scripts/render-theme.py` through `design/templates/hyprland.lua.tmpl`. It is loaded with `require("zackos.theme")`.
3. The theme module is data only. It returns a table (`colors`, `geometry`, `effects`) and never calls the `hl` API, so any Lua 5.4 interpreter can load and test it. Colors use the `rgb(rrggbb)` notation produced by the existing `hypr` filter.
4. Hand-written Hyprland Lua (keybinds, input, appearance) arrives in M2 and calls the theme; the generated file is never edited by hand.
5. Optional parts of the configuration will be loaded with `pcall(require, ...)` so a broken optional file cannot abort the session configuration. The theme itself is required, not optional, and is checked by tests and `--verify-config`.
6. The obsolete `zackos-theme.conf` and `hyprland.conf.tmpl` are removed. The generator removes the old output (`[[retired]]` in `design/targets.toml`) so no one deletes a generated file by hand.

## Consequences

- Tests (M1): deterministic generation, header and no hyprlang syntax, Lua syntax and values loaded by a real interpreter and compared with the palette, and the retired-file safeguards.
- Not decided here and not done in M1: the Hyprland module, the package set, session files, the COPR policy (ADR 0005 stays locked), and `Hyprland --verify-config` against the generated theme. The latter needs the COPR package and will run in a Fedora 44 CI container in M2.
- Whether Hyprland accepts the `rgb(rrggbb)` strings in every option that takes a color is verified in M2. The shipped example uses `rgba(...)` strings; if `rgb(...)` is rejected anywhere, the generator filter changes, not the palette.
- Lua configuration is Hyprland 0.55 and later. Pinning the tested version stays in `packages/fedora44.tsv` (ADR 0001).
