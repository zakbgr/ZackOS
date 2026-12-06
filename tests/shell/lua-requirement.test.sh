#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# The Hyprland module tests need a real Lua 5.4. The suite must FAIL clearly without one, and
# must never install anything. Uses fake interpreters in a temporary PATH only.
set -u
HERE="$(cd -- "${BASH_SOURCE[0]%/*}" && pwd)"
# shellcheck source=tests/shell/harness.sh
source "${HERE}/harness.sh"
ROOT="$(cd -- "${HERE}/../.." && pwd)"
CHECK="${ROOT}/tests/check-lua.sh"
BASH_BIN="$(command -v bash)" # absolute: the tests below run with a restricted PATH

make_tmp
mkdir -p "${T_TMP}/empty" "${T_TMP}/lua54" "${T_TMP}/lua51" "${T_TMP}/named54"
printf '#!/bin/sh\necho "Lua 5.4.8  Copyright (C) 1994-2025 Lua.org, PUC-Rio"\n' >"${T_TMP}/lua54/lua"
printf '#!/bin/sh\necho "Lua 5.1.5  Copyright (C) 1994-2012 Lua.org, PUC-Rio"\n' >"${T_TMP}/lua51/lua"
printf '#!/bin/sh\necho "Lua 5.4.6  Copyright (C) 1994-2023 Lua.org, PUC-Rio"\n' >"${T_TMP}/named54/lua5.4"
chmod +x "${T_TMP}"/lua54/lua "${T_TMP}"/lua51/lua "${T_TMP}"/named54/lua5.4

# no Lua at all: clear failure with instructions
err="$(PATH="${T_TMP}/empty" "${BASH_BIN}" "${CHECK}" 2>&1 >/dev/null)"
rc=$?
assert_eq "1" "${rc}" "missing Lua fails the check"
assert_contains "${err}" "Lua 5.4 is required" "failure says what is missing"
assert_contains "${err}" "sudo dnf install lua" "failure gives the Fedora command"
assert_contains "${err}" "never installs anything" "the check does not install"

# negative control: a wrong version is not accepted
assert_rc 1 "Lua 5.1 is rejected" env PATH="${T_TMP}/lua51" "${BASH_BIN}" "${CHECK}"

# positive controls
assert_rc 0 "a 5.4 'lua' is accepted" env PATH="${T_TMP}/lua54" "${BASH_BIN}" "${CHECK}"
assert_rc 0 "lua5.4 is accepted" env PATH="${T_TMP}/named54" "${BASH_BIN}" "${CHECK}"

# the full suite runs the check, before the Python tests that need Lua
run_lines="$(grep -n 'check-lua.sh\|python3 -I -m unittest' "${ROOT}/tests/run.sh")"
assert_contains "${run_lines}" "check-lua.sh" "tests/run.sh runs the Lua check"
assert_eq "check-lua.sh" "$(grep -o 'check-lua.sh\|unittest' <<<"${run_lines}" | head -n 1)" "Lua check runs before the Python tests"
assert_contains "$(cat "${ROOT}/tests/run.sh")" 'bash tests/check-lua.sh || failed=1' "a failed check marks the suite as failed"

# CI keeps using a real Lua 5.4
assert_contains "$(cat "${ROOT}/.github/workflows/ci.yml")" "lua5.4" "CI installs lua5.4"

t_finish
