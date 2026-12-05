#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Phase 5 M2: the real modules/hypr skeleton against a fake $HOME. No Hyprland, no packages,
# no graphical session. Lua behavior is tested in tests/test_hypr_module.py.
set -u
HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=tests/shell/harness.sh
source "${HERE}/harness.sh"
# shellcheck source=lib/modules.sh
source "${HERE}/../../lib/modules.sh"
ROOT="$(cd -- "${HERE}/../.." && pwd)"

make_tmp
export NO_COLOR=1 ZACKOS_TEST_EUID=1000 ZACKOS_STATE_DIR="${T_TMP}/state" ZACKOS_APPLY=1
unset ZACKOS_MODULES_DIR
MOD="$(mod_dir)/hypr"

# tree <dir>: stable listing of paths, link targets and content hashes (to compare states)
tree() {
    (cd -- "$1" && find . \( -type f -o -type l -o -type d \) -print | LC_ALL=C sort | while IFS= read -r p; do
        if [[ -L "${p}" ]]; then
            printf 'L %s -> %s\n' "${p}" "$(readlink -- "${p}")"
        elif [[ -f "${p}" ]]; then
            printf 'F %s %s\n' "${p}" "$(sha256sum <"${p}" | cut -c1-16)"
        else
            printf 'D %s\n' "${p}"
        fi
    done)
}
fresh_home() {
    HOME="${T_TMP}/home-$1"
    export HOME
    mkdir -p "${HOME}"
}

# ---- manifest and layout
assert_rc 0 "hypr module validates" mod_validate hypr
assert_eq "hypr" "$(mod_conf_get hypr name)" "module.conf name equals the directory"
assert_eq "" "$(mod_conf_get hypr packages)" "module installs no packages (no packages= value)"
assert_eq ".config/hypr/hyprland.lua
.config/hypr/zackos/init.lua
.config/hypr/zackos/safe.lua
.config/hypr/zackos/theme.lua" "$(mod_files hypr)" "exact managed file list"
assert_eq "" "$(find "${MOD}" -type l)" "no symlinks inside the module"

# negative control: a broken manifest really fails validation
mkdir -p "${T_TMP}/badmods/hypr/files/x"
printf 'name=other\n' >"${T_TMP}/badmods/hypr/module.conf"
printf 'x\n' >"${T_TMP}/badmods/hypr/files/x/f"
assert_rc 1 "negative control: name mismatch is rejected" env ZACKOS_MODULES_DIR="${T_TMP}/badmods" bash -c "source '${ROOT}/lib/modules.sh'; mod_validate hypr"

# ---- generated theme stays owned by the generator
theme="${MOD}/files/.config/hypr/zackos/theme.lua"
assert_contains "$(head -n 1 "${theme}")" "GENERATED FILE. DO NOT EDIT." "theme.lua carries the generated header"
assert_rc 0 "generator reports everything up to date" python3 -I "${ROOT}/scripts/render-theme.py" --check
assert_contains "$(cat "${ROOT}/design/targets.toml")" 'output        = "modules/hypr/files/.config/hypr/zackos/theme.lua"' "generator target owns theme.lua"
assert_eq "0" "$(find "${MOD}" -name '*.tmpl' | wc -l)" "no template inside the module"

# ---- scope: nothing outside ~/.config/hypr, nothing from later milestones
assert_eq "0" "$(mod_files hypr | grep -c -v '^\.config/hypr/')" "every managed path is under .config/hypr"
assert_eq "0" "$(mod_files hypr | grep -c -E 'waybar|rofi|\.zshrc|\.zprofile|/etc/|wayland-sessions|autostart|monitors|input')" "no out-of-scope files"

# ---- dry run changes nothing
fresh_home dry
before="$(tree "${HOME}")"
ZACKOS_APPLY=0 ZACKOS_DRY_RUN=1 mod_install hypr >/dev/null 2>&1
assert_eq "$?" "0" "dry-run install succeeds"
assert_eq "${before}" "$(tree "${HOME}")" "dry run leaves HOME untouched"
assert_no_path "${T_TMP}/state/backups" "dry run records no backup session"

# ---- clean install: symlinks into the repository, then exact rollback
fresh_home clean
before="$(tree "${HOME}")"
mod_install hypr >/dev/null 2>&1
assert_eq "0" "$?" "clean install"
for rel in hyprland.lua zackos/init.lua zackos/safe.lua zackos/theme.lua; do
    assert_link "${HOME}/.config/hypr/${rel}" "${MOD}/files/.config/hypr/${rel}"
done
assert_rc 0 "linked entry file is readable" test -r "${HOME}/.config/hypr/hyprland.lua"
mod_install hypr >"${T_TMP}/again.log" 2>&1
assert_eq "0" "$?" "reinstall succeeds"
assert_contains "$(cat "${T_TMP}/again.log")" "nothing to do" "reinstall is idempotent"
after_twice="$(tree "${HOME}")"
mod_install hypr >/dev/null 2>&1
assert_eq "${after_twice}" "$(tree "${HOME}")" "third install changes nothing"
mod_rollback latest >/dev/null 2>&1
assert_eq "${before}" "$(tree "${HOME}")" "rollback restores the empty HOME exactly"
assert_no_path "${HOME}/.config/hypr" "rollback removes the directories it created"
mod_rollback latest >/dev/null 2>&1
assert_eq "0" "$?" "rolling back twice is harmless"

# ---- the user's own hyprland.lua is never touched
fresh_home userentry
mkdir -p "${HOME}/.config/hypr"
printf -- '-- my own config\n' >"${HOME}/.config/hypr/hyprland.lua"
sum="$(sha256sum <"${HOME}/.config/hypr/hyprland.lua")"
plan="$(mod_plan hypr)"
assert_contains "${plan}" "$(printf 'hypr\t.config/hypr/hyprland.lua\tconflict\tskip')" "plan marks the user entry file as a conflict"
mod_install hypr >"${T_TMP}/conflict.log" 2>&1
assert_eq "0" "$?" "install with a user entry file succeeds"
assert_contains "$(cat "${T_TMP}/conflict.log")" "conflict  hypr: ~/.config/hypr/hyprland.lua" "conflict is reported"
assert_eq "${sum}" "$(sha256sum <"${HOME}/.config/hypr/hyprland.lua")" "user hyprland.lua content unchanged"
assert_rc 1 "user hyprland.lua is still a regular file, not a link" test -L "${HOME}/.config/hypr/hyprland.lua"
assert_link "${HOME}/.config/hypr/zackos/safe.lua" "${MOD}/files/.config/hypr/zackos/safe.lua"
assert_link "${HOME}/.config/hypr/zackos/init.lua" "${MOD}/files/.config/hypr/zackos/init.lua"
mod_rollback latest >/dev/null 2>&1
assert_eq "-- my own config" "$(cat "${HOME}/.config/hypr/hyprland.lua")" "rollback leaves the user entry file in place"
assert_no_path "${HOME}/.config/hypr/zackos" "rollback removes only our namespace"

# a user symlink for hyprland.lua (dotfiles manager) is also a conflict, never replaced
fresh_home usersymlink
mkdir -p "${HOME}/.config/hypr" "${HOME}/dotfiles"
printf -- '-- dotfiles config\n' >"${HOME}/dotfiles/hyprland.lua"
ln -s "${HOME}/dotfiles/hyprland.lua" "${HOME}/.config/hypr/hyprland.lua"
mod_install hypr >/dev/null 2>&1
assert_eq "${HOME}/dotfiles/hyprland.lua" "$(readlink "${HOME}/.config/hypr/hyprland.lua")" "user symlink target unchanged"
mod_rollback latest >/dev/null 2>&1

# a user's own zackos/theme.lua is never replaced either
fresh_home usertheme
mkdir -p "${HOME}/.config/hypr/zackos"
printf -- 'return {}\n' >"${HOME}/.config/hypr/zackos/theme.lua"
mod_install hypr >/dev/null 2>&1
assert_eq "return {}" "$(cat "${HOME}/.config/hypr/zackos/theme.lua")" "user theme.lua untouched"
assert_link "${HOME}/.config/hypr/hyprland.lua" "${MOD}/files/.config/hypr/hyprland.lua"
mod_rollback latest >/dev/null 2>&1
assert_eq "return {}" "$(cat "${HOME}/.config/hypr/zackos/theme.lua")" "rollback keeps the user theme.lua"

# a symlinked ~/.config/hypr directory is refused (nothing written through it)
fresh_home symdir
mkdir -p "${HOME}/elsewhere" "${HOME}/.config"
ln -s "${HOME}/elsewhere" "${HOME}/.config/hypr"
mod_install hypr >/dev/null 2>&1
assert_eq "0" "$(find "${HOME}/elsewhere" -mindepth 1 | wc -l)" "nothing written through a symlinked ~/.config/hypr"

# ---- other deployed modules are unaffected by hypr rollback
fresh_home others
mod_install kitty hypr >/dev/null 2>&1
mod_rollback latest >/dev/null 2>&1
assert_eq "0" "$(find "${HOME}" -mindepth 1 | wc -l)" "kitty and hypr installed together roll back together"

# ---- the CLI keeps hypr out of the defaults and out of package selection
fresh_home cli
mkdir -p "${T_TMP}/root/etc"
printf 'ID=fedora\nVERSION_ID="44"\n' >"${T_TMP}/root/etc/os-release"
out="$(ZACKOS_ROOT="${T_TMP}/root" bash "${ROOT}/bin/zackos" plan 2>&1)"
assert_eq "0" "$(grep -c -i 'hypr' <<<"${out}")" "default plan does not include hypr"
out="$(env -u ZACKOS_APPLY ZACKOS_ROOT="${T_TMP}/root" ZACKOS_STATE_DIR="${T_TMP}/state-cli" bash "${ROOT}/bin/zackos" install hypr 2>&1)"
assert_contains "${out}" "link" "explicit install of hypr is planned"
assert_no_path "${HOME}/.config/hypr" "CLI install without --apply is a dry run"

t_finish
