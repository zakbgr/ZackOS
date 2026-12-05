# Hyprland module (Phase 5, M2: skeleton only)

**M2 is a skeleton.** It adds the module structure, a recovery-first safety layer and tests. It is not a desktop: there is no window management, monitor, input, autostart, idle/lock, bar, launcher, notification or wallpaper behavior yet (later milestones). Hyprland itself is not installed by ZackOS: its packages are still candidates, COPR operations stay locked (ADR 0005), and nothing here touches `packages/fedora44.tsv`.

Configuration format: Lua only (ADR 0007). Verified API names for Hyprland 0.57.2 come from the M0 evidence (`m0/`).

## Layout

```
modules/hypr/
  module.conf                       name=hypr (no packages= line: no package is installed)
  files/.config/hypr/
    hyprland.lua                    entry file, installed only if you have none
    zackos/
      init.lua                      loader: safety layer first, then optional parts through pcall
      safe.lua                      recovery keybinds (below)
      theme.lua                     GENERATED from design/palette.toml, never edit by hand
```

`theme.lua` is owned by `scripts/render-theme.py` (`design/targets.toml`). Change colors in `design/palette.toml` and run `python3 scripts/render-theme.py`; `--check` and CI fail if the committed file is stale. In M2 the theme is only loaded and exposed (`require("zackos.init").theme`); it is not applied to Hyprland yet. Whether Hyprland accepts the `rgb(rrggbb)` color strings in every option is verified before that happens.

## Safety layer

`safe.lua` registers three bindings, each in its own `pcall`, and uses only `hl.bind`, `hl.dsp.exec_cmd`, `hl.dsp.exit` and `hl.dsp.reload_config`:

| Keys | Action |
|---|---|
| `SUPER + Return` | open `kitty` |
| `SUPER + SHIFT + E` | exit Hyprland (back to the login screen) |
| `SUPER + SHIFT + R` | reload the configuration (falls back to `hyprctl reload` if the dispatcher is unavailable) |

`init.lua` loads `safe` before any optional component. A missing or broken optional component (the theme, and later others) is recorded in `require("zackos.init").errors` and cannot stop the configuration or remove those bindings.

## Configuration ownership

- ZackOS owns `~/.config/hypr/zackos/` (as symlinks into the repository), nothing else.
- Your `~/.config/hypr/hyprland.lua` is never overwritten, replaced or edited. The module links its entry file only if no file, directory or symlink exists there. Otherwise it reports a conflict, skips that file and leaves yours as it is. Other files are still linked.
- The same rule applies to every file: a differing `zackos/theme.lua` of yours is a conflict too, and a symlinked `~/.config/hypr` directory is refused.
- Rollback removes only links ZackOS proved it created and the directories it created.

### Connecting your own hyprland.lua

If you already have an entry file, add this line to it:

```lua
pcall(require, "zackos.init")
```

`pcall` keeps your configuration loading even if the ZackOS part is missing or broken. (Use `zackos.init`: it resolves to `zackos/init.lua` the same way as `zackos.safe` did in the M0 verification.)

## Install and roll back

```bash
bin/zackos install hypr            # dry run (default): shows what would be linked
bin/zackos install hypr --apply    # link the files into $HOME
bin/zackos status                  # deployed modules and their state
bin/zackos rollback --apply        # remove exactly what that install created
```

`hypr` is deliberately not in the default module list, so a plain `zackos plan` or `install` does not include it.

## Recover to GNOME

M2 does not install Hyprland or a Hyprland session, and does not change your login session or GNOME. Your login screen still starts GNOME as before. Once a later milestone makes a Hyprland session available, GNOME stays one choice away:

1. In Hyprland press `SUPER + SHIFT + E` to exit, then pick GNOME from the gear menu at the login screen.
2. If you cannot reach a terminal there, switch to a text console (`Ctrl + Alt + F3`), log in and run `bin/zackos rollback --apply`, or move `~/.config/hypr` aside.

A broken Hyprland configuration cannot affect a GNOME login: the two sessions are chosen at the login screen and share no configuration. (M0 verified the packaging by inspection and that `Hyprland --verify-config` reports errors headless; a real failed start on the ThinkPad is still to be checked on the device.)

## What is deliberately not implemented yet

Window management and layouts, monitors, input and ThinkPad keys, autostart, idle and lock, Waybar and Rofi, notifications, wallpaper, screenshots, UWSM, Hyprland session registration, applying the theme to Hyprland, and every package or COPR change.

## Tests

`tests/shell/hypr-module.test.sh` (manifest, layout, generated-theme ownership, install, conflicts, symlinks, rollback, idempotency, negative controls) and `tests/test_hypr_module.py` (the managed Lua run under a plain Lua interpreter with a strict fake `hl` that rejects any API name not verified in M0; broken or missing optional parts; safe-before-optional order; forbidden operations such as `os.execute`, `io.popen` and network access; negative controls). No GPU or graphical session is needed. Hyprland itself loads this configuration for real in a later milestone (`Hyprland --verify-config` in a Fedora 44 container).
