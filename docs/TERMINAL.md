# Terminal experience (Phase 4)

Kitty, the Zsh prompt and Fastfetch share the palette in `design/palette.toml`. Everything here is opt-in and user-level. ZackOS does not change your login shell, does not edit your `.zshrc`, and does not overwrite an existing Kitty or Fastfetch configuration.

There is **no real screenshot yet**: nothing in this phase has been run on the ThinkPad or in a graphical terminal. The previews below are text sketches, not captures.

## Zsh prompt

Enable it yourself, once, by adding this line to your own `~/.zshrc`:

```zsh
source ~/.config/zackos/zsh/zackos.zsh
```

(`bin/zackos install zsh --apply` links the files there. It never creates or edits `.zshrc`, and never runs `chsh`.)

What it looks like, as text:

```
~/projects/zackos main ❯                     clean repository, last command succeeded
~/projects/zackos main +1 !2 ?1 ↑1 ❯         1 staged, 2 modified, 1 untracked, 1 commit ahead
~/projects/zackos [127] ❯                    last command failed with status 127
~/…/src/prompt c2 =1 ❯                       merge conflict (branch drawn in the error color)
~/src @3739e55 ❯                             detached HEAD shows a short commit id
```

| Part | Meaning |
|---|---|
| directory (cyan) | `%~`, shortened to first/…/last two components from 4 components up |
| branch | green clean, amber with changes, red with conflicts |
| `+n` staged · `!n` modified · `=n` conflicts · `?n` untracked | counts from one `git status --porcelain=v2 --branch` call |
| `↑n` `↓n` | commits ahead of / behind the upstream branch |
| symbol | green `❯` after success; red `[status] ❯` after failure (the code is printed, so failure is not shown by color alone); `#` for root |

Behavior and limits:

- Outside a Git repository no process is started (the repository is found in pure zsh). Inside one, `git --no-optional-locks status` runs before each prompt; in a very large repository this is synchronous and can be slow. Use `ZACKOS_PROMPT_GIT=branch` (branch only, read from `.git/HEAD`, no status) or `off`.
- Without `git` installed the branch is still shown, without counts.
- Terminals narrower than 50 columns drop the Git segment.
- Every escape is wrapped in `%{ %}`, so line editing and wrapping measure the width correctly.
- Branch names are reduced to a safe character set and shortened to 24 characters, so a hostile repository cannot inject code, even if you enabled `PROMPT_SUBST`.
- Non-UTF-8 locales get ASCII symbols (`>`, `^`, `v`, `...`).
- `ZACKOS_PROMPT=0` before sourcing keeps your own prompt. Without the palette variables the prompt is not touched.
- Shell history is not changed by the prompt. `zackos.zsh` still carries the Phase 3 history lines unchanged; this phase adds no history policy.

## Fastfetch

`config.jsonc` is generated from `design/templates/fastfetch.jsonc.tmpl`. It shows a ZackOS logo (a cyan Z with green digital-rain digits, plain ASCII, no Nerd Font) and a "ZackOS: Matrix Edition" line. The `os` module still reports the real operating system, Fedora Linux: ZackOS is an environment on Fedora, not a distribution. Host, kernel, uptime, packages, shell, terminal, DE/WM, CPU, GPU, memory, disk, battery and a color strip follow.

## Kitty

`zackos-theme.conf` (generated from `kitty.conf.tmpl`) sets colors, cursor, selection, tab bar, curly URL underline, the three mark highlight colors and the visual-bell color. The base `kitty.conf` is installed only when you have none; an installed `kitty.conf` is never replaced, so existing users get the theme by adding `include zackos-theme.conf` themselves.

## ANSI black caveat

ANSI color 0 (`#111B22`) has a contrast of only 1.11:1 against the terminal background. It equals `background_alt`; the decision is to leave it, so `design/palette.toml` is unchanged. Consequence: programs that print text in ANSI black (some `ls`/`git` themes, `dim` output) are nearly invisible. ZackOS itself never uses color 0 as a foreground. All other ANSI colors measure at least 5.8:1.

## How it is verified

| Evidence | Where | Result |
|---|---|---|
| Generated files up to date, structure of the Fastfetch and Kitty output | `bash tests/run.sh` (30 Python tests) | pass |
| Prompt: non-repo, clean, dirty, ahead/behind, detached, conflict, hostile branch name, worktree, narrow terminal, no git, ASCII fallback, escapes only inside `%{ %}`, history/options untouched, idempotent sourcing | `tests/shell/zsh-prompt.test.sh` (39 assertions, real zsh 5.9 and git), as root and non-root | pass |
| Real Fastfetch 2.68.1, Kitty 0.47.1, Zsh 5.9, Git 2.56.1 on Fedora 44 | `tests/terminal/fedora44.sh`, job "terminal experience" in `.github/workflows/fedora44.yml` | pass, with controls (broken JSON and an unknown logo key are rejected; a bogus Kitty option is flagged) |

Not verified: rendering in a real Kitty window (fonts, glyph widths, opacity), the prompt in an interactive session on the ThinkPad, and Fastfetch output on real hardware. One control is unproven: Fastfetch ignores unknown properties inside a `custom` module, so acceptance there proves syntax only.
