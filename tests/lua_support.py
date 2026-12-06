# SPDX-License-Identifier: GPL-3.0-or-later
"""Find the real Lua 5.4 interpreter the Lua tests need. Never skips silently.

Hyprland 0.57 embeds Lua 5.4, so the tests run the managed Lua files under a real Lua 5.4
(lua5.4, or `lua` when it is 5.4). LuaJIT and other versions are rejected: they would test a
different language. If none is found the tests FAIL with install instructions; they do not skip.
"""

import shutil
import subprocess

CANDIDATES = ("lua5.4", "lua")

MESSAGE = (
    "A real Lua 5.4 interpreter is required by the Hyprland and theme tests, and none was found "
    "(looked for lua5.4, then lua reporting 'Lua 5.4'). Fedora: sudo dnf install lua "
    "(installs /usr/bin/lua). Debian/Ubuntu: sudo apt-get install lua5.4. "
    "These tests never skip silently."
)


def find_lua():
    """Return the path of a Lua 5.4 interpreter, or None."""
    for name in CANDIDATES:
        path = shutil.which(name)
        if not path:
            continue
        try:
            proc = subprocess.run([path, "-v"], text=True, capture_output=True, timeout=10)
        except (OSError, subprocess.SubprocessError):
            continue
        if "Lua 5.4" in (proc.stdout + proc.stderr):
            return path
    return None


def require_lua():
    """Return the interpreter path or raise AssertionError (a test failure, not a skip)."""
    path = find_lua()
    if path is None:
        raise AssertionError(MESSAGE)
    return path


def run_lua(source, cwd=None):
    """Run Lua source on stdin; return stdout. Raise AssertionError on a Lua error."""
    proc = subprocess.run([require_lua(), "-"], input=source, text=True, capture_output=True, cwd=cwd)
    if proc.returncode != 0:
        raise AssertionError(proc.stderr.strip())
    return proc.stdout
