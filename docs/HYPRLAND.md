# Hyprland module (Phase 5, M2: skeleton only)

**M2 is a skeleton.** It adds the module structure, a recovery-first safety layer and tests. It is not a desktop: there is no window management, monitor, input, autostart, idle/lock, bar, launcher, notification or wallpaper behavior yet (later milestones). Hyprland itself is not installed by ZackOS: its packages are still candidates, COPR operations stay locked (ADR 0005), and nothing here touches `packages/fedora44.tsv`.

Configuration format: Lua only (ADR 0007).

## Layout

```
modules/hypr/
  module.conf                       name=hypr (no packages= line: no package is installed)
  files/.config/hypr/
    hyprland.lua                    entry file, installed only if you have none
    zackos/
      init.lua                      loader: load() registers the safety layer first, then optional parts, all through pcall
      safe.lua                      recovery keybinds (register() has no side effects until called)
      theme.lua                     GENERATED from design/palette.toml, never edit by hand
```

`theme.lua` is owned by `scripts/render-theme.py` (`design/targets.toml`). Change colors in `design/palette.toml` and run `python3 scripts/render-theme.py`; `--check` and CI fail if the committed file is stale. In M2 the theme is only loaded and exposed (`require("zackos.init").theme`); it is not applied to Hyprland yet. Whether Hyprland accepts the `rgb(rrggbb)` color strings in every option is verified before that happens.

## Safety layer

`safe.lua` registers three bindings, each in its own `pcall`:

| Keys | Action |
|---|---|
| `SUPER + Return` | open `kitty` |
| `SUPER + SHIFT + E` | exit Hyprland (back to the login screen) |
| `SUPER + SHIFT + R` | reload the configuration (falls back to `hyprctl reload` if registering the dispatcher raises) |

`init.lua` registers the safety layer before any optional component. A missing or broken optional component (the theme, and later others) is recorded in `require("zackos.init").errors`, printed, and cannot stop the configuration or remove those bindings.

### The terminal binding needs Kitty

`SUPER + Return` runs `kitty`. Kitty must be installed (it comes from Fedora's own repositories; the `kitty` module configures it but does not install it). If it is missing, the binding does nothing. There is no fallback terminal: adding one needs a verified choice, and M2 deliberately adds no packages. Keep a text console (`Ctrl + Alt + F3`) in mind as the other way out.

## What is verified, and what is not

M0 inspected the real `hyprland-0.57.2-2.fc44` package in a disposable Fedora 44 container (workflow run 47320249650). It never ran a Hyprland session, so key presses were never tested.

| Level | What it covers |
|---|---|
| **Verified in M0: names exist** | `hl.bind`, `hl.dsp.exec_cmd`, `hl.dsp.exit`, `hl.dsp.reload_config`, `hl.unbind` and `hl.notification.create` appear in the runtime API dump of the package. `hl.unbind` and `hl.notification` are not used. |
| **Parsing only (M0)** | `Hyprland --verify-config` accepted a configuration that binds `SUPER + Return` to `exec_cmd`, `SUPER + SHIFT + E` to `hl.dsp.exit()` and `SUPER + SHIFT + R` to `exec_cmd("hyprctl reload")`, and that `require`s `zackos.*` files next to the config. It also showed that a `print()` call reaches Hyprland's log (`[hlPrint] [Lua]`) during evaluation. |
| **Not verified** | What pressing any of the keys does. The call semantics of `hl.dsp.reload_config()` (only its existence is known; it has not been verified to take no arguments or to behave as a reload). Whether `hyprctl reload` works. Whether Hyprland starts a fresh Lua state on reload. Where `print()` output lands in a real session. |

Everything the Lua tests prove is about ZackOS's own files under a fake `hl`: which names are called, in what order, and that failures are contained. **They do not prove how real Hyprland behaves.** That is the work of M3 (a Fedora 44 container running `Hyprland --verify-config` on the managed files, and, where possible, a reload check).

## Reload (re-evaluating the configuration)

How Hyprland 0.57.2 handles a reload has not been verified. In particular it is not known whether `hyprland.lua` runs in a new Lua state or the same one, nor whether old bindings are dropped first. ZackOS does not depend on either answer:

- `hyprland.lua` calls `require("zackos.init").load()` on **every** evaluation, so the safety bindings are registered again each time, and `load()` clears the ZackOS components from `package.loaded` first so edited files are re-read.
- This follows how ordinary Lua configs work (top-level `hl.bind` calls run on each evaluation). If Hyprland kept old bindings across evaluations, every normal config would duplicate its bindings on reload, so dropping them is Hyprland's job; this is reasoning, not verification.
- Tests evaluate the entry file several times in one Lua state and check that each evaluation registers exactly three bindings and never one twice. Whether real Hyprland also ends up with exactly three live bindings after a reload is **not verified**; M3 should check it.

## Startup errors are visible, not silent

If `zackos.init` is missing, broken or lacks `load`, the entry block does not abort your configuration. It leaves the reason in the global **`ZACKOS_STARTUP_ERROR`** (nil when everything loaded) and prints a `ZackOS: startup failed: …` line. Component failures (for example the theme) go to `require("zackos.init").errors` and are printed as `ZackOS: component '…' failed: …`. Every reporting step is wrapped in `pcall`, so reporting cannot itself stop startup. `print()` reached Hyprland's log in M0 (parsing run); its location in a real session is not verified.

## Configuration ownership

- ZackOS owns `~/.config/hypr/zackos/` (as symlinks into the repository), nothing else.
- Your `~/.config/hypr/hyprland.lua` is never overwritten, replaced or edited. The module links its entry file only if no file, directory or symlink exists there. Otherwise it reports a conflict, skips that file and leaves yours as it is. Other files are still linked.
- The same rule applies to every file: a differing `zackos/theme.lua` of yours is a conflict too, and a symlinked `~/.config/hypr` directory is refused.
- Rollback removes only links ZackOS proved it created and the directories it created.

### Connecting your own hyprland.lua (you must edit it)

If you already have an entry file, ZackOS will not touch it, and **nothing loads ZackOS until you add this block to it yourself**. The `zackos/` files that were installed stay inert until then.

```lua
do
  local ok, err = pcall(function() require("zackos.init").load() end)
  pcall(function()
    ZACKOS_STARTUP_ERROR = (not ok) and tostring(err) or nil
    if not ok then print("ZackOS: startup failed: " .. tostring(err)) end
  end)
end
```

The `pcall` calls keep your configuration loading even if the ZackOS part is missing or broken.

### Module search path and symlinks

The block assumes Hyprland finds `zackos/init.lua` next to your `hyprland.lua`. M0 showed this works when Hyprland is pointed at a real directory with `--verify-config -c <dir>/hyprland.lua` (modules resolved while the working directory was elsewhere). It did **not** test the layout this module actually installs: a symlinked `hyprland.lua` and symlinked files under `~/.config/hypr/zackos/`, at the default `~/.config/hypr` location. Whether that real installed symlink layout resolves is not verified and needs M3. If it does not, the failure is reported through `ZACKOS_STARTUP_ERROR` rather than silently.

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

A broken Hyprland configuration cannot affect a GNOME login: the two sessions are chosen at the login screen and share no configuration. This is a design inference; a real failed start on the ThinkPad is still to be checked on the device.

## What is deliberately not implemented yet

Window management and layouts, monitors, input and ThinkPad keys, autostart, idle and lock, Waybar and Rofi, notifications, wallpaper, screenshots, UWSM, Hyprland session registration, a fallback terminal, applying the theme to Hyprland, and every package or COPR change.

## Tests

- `tests/shell/hypr-module.test.sh`: manifest, layout, generated-theme ownership, install, conflicts, symlinks, rollback, idempotency, negative controls.
- `tests/test_hypr_module.py`: the managed Lua under real Lua 5.4 with a strict fake `hl` that rejects any API name not seen in the M0 dump; several evaluations in one Lua state; broken or missing optional parts; missing and broken `zackos.init`; safe-before-optional order; forbidden operations (`os.execute`, `io.popen`, network); the wording of the evidence claims in this document and in `safe.lua`.
- `tests/shell/lua-requirement.test.sh` and `tests/check-lua.sh`: the suite **fails** (it does not skip) when no Lua 5.4 is installed.

No GPU or graphical session is needed. **Lua 5.4 is required to run the full suite locally.** On Fedora: `sudo dnf install lua` (provides `/usr/bin/lua`). ZackOS never installs it for you; CI installs `lua5.4`.
