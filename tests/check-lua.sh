#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
#
# The Hyprland module (and the generated Lua theme) are tested under a real Lua 5.4. Exit 1 with
# instructions when none is installed, so the suite cannot report success while skipping them.
# Only builtins are used so it works with a minimal PATH. Never installs anything.
set -u
for candidate in lua5.4 lua; do
    if command -v "${candidate}" >/dev/null 2>&1; then
        version="$("${candidate}" -v 2>&1)"
        if [[ "${version}" == *"Lua 5.4"* ]]; then
            echo "Lua 5.4 found: ${candidate} (${version%% Copyright*})"
            exit 0
        fi
    fi
done
{
    echo "error: Lua 5.4 is required to test the Hyprland module and the generated Lua theme."
    echo "       Fedora: sudo dnf install lua      Debian/Ubuntu: sudo apt-get install lua5.4"
    echo "       (this script only checks; it never installs anything)"
} >&2
exit 1
