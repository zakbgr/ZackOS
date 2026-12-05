# SPDX-License-Identifier: GPL-3.0-or-later
"""Phase 5 M2: behavior of the managed Hyprland Lua files, run under a plain Lua interpreter.

A strict fake `hl` table stands in for Hyprland. It implements only the API names verified in M0
against hyprland-0.57.2 (hl.bind, hl.dsp.exec_cmd, hl.dsp.exit, hl.dsp.reload_config); touching
anything else raises, so inventing an API name makes these tests fail. No GPU or session needed.
Run: python3 -m unittest discover -s tests -v
"""

import re
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
HYPR = ROOT / "modules" / "hypr" / "files" / ".config" / "hypr"
MANAGED = [HYPR / "hyprland.lua", HYPR / "zackos" / "init.lua", HYPR / "zackos" / "safe.lua", HYPR / "zackos" / "theme.lua"]

HARNESS = r'''
local out = {}
local function emit(s) out[#out + 1] = s end
ZTEST_BINDS = {}
local function strict(name, t)
  return setmetatable(t, { __index = function(_, k) error("unverified Hyprland API: " .. name .. "." .. tostring(k), 2) end })
end
hl = strict("hl", {
  bind = function(keys, action) ZTEST_BINDS[#ZTEST_BINDS + 1] = keys .. " => " .. tostring(action) end,
  dsp = strict("hl.dsp", {
    exec_cmd = function(c) return "exec_cmd(" .. c .. ")" end,
    exit = function() return "exit()" end,
    reload_config = function() return "reload_config()" end,
  }),
})
package.path = CONFIG_DIR .. "/?.lua"
local ok, err = pcall(dofile, CONFIG_DIR .. "/hyprland.lua")
emit("entry_ok=" .. tostring(ok))
if not ok then emit("entry_err=" .. tostring(err)) end
emit("bind_count=" .. #ZTEST_BINDS)
for _, b in ipairs(ZTEST_BINDS) do emit("bind " .. b) end
emit("theme_load_saw_binds=" .. tostring(ZTEST_BINDS_AT_THEME_LOAD))
local init = package.loaded["zackos.init"]
if init then
  local names = {}
  for k in pairs(init.errors) do names[#names + 1] = k end
  table.sort(names)
  emit("errors=" .. table.concat(names, ","))
  emit("theme_loaded=" .. tostring(init.theme ~= nil))
else
  emit("init_loaded=false")
end
for _, l in ipairs(out) do print(l) end
'''


def lua_runner():
    for exe in ("lua5.4", "lua", "luajit"):
        path = shutil.which(exe)
        if path:
            return ("cli", path)
    try:
        import lupa  # type: ignore  # noqa: F401
        return ("lupa", None)
    except ImportError:
        return None


RUNNER = lua_runner()


def run_config(config_dir: Path) -> dict:
    """Load config_dir/hyprland.lua under the strict fake `hl`; return the harness report."""
    source = "CONFIG_DIR = %r\n" % str(config_dir) + HARNESS
    if RUNNER[0] == "cli":
        proc = subprocess.run([RUNNER[1], "-"], input=source, text=True, capture_output=True, cwd=config_dir)
        if proc.returncode != 0:
            raise AssertionError(proc.stderr)
        text = proc.stdout
    else:
        import lupa  # type: ignore

        lua = lupa.LuaRuntime()
        lines: list[str] = []
        lua.globals().print = lambda *a: lines.append(" ".join(str(x) for x in a))
        lua.execute(source)
        text = "\n".join(lines)
    report: dict = {"binds": []}
    for line in text.splitlines():
        if line.startswith("bind "):
            report["binds"].append(line[5:])
        elif "=" in line:
            k, v = line.split("=", 1)
            report[k] = v
    return report


def make_config(tmp: Path, *, skip=(), override=None) -> Path:
    """Copy the managed files into a fake ~/.config/hypr; skip or override files by name."""
    cfg = tmp / "hypr"
    (cfg / "zackos").mkdir(parents=True)
    for src in MANAGED:
        rel = src.relative_to(HYPR)
        if rel.as_posix() in skip:
            continue
        shutil.copy2(src, cfg / rel)
    for rel, text in (override or {}).items():
        (cfg / rel).write_text(text, encoding="utf-8")
    return cfg


@unittest.skipIf(RUNNER is None, "no Lua interpreter (lua5.4, lua, luajit or lupa) available")
class HyprlandSkeletonBehavior(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)

    SAFE_BINDS = [
        "SUPER + Return => exec_cmd(kitty)",
        "SUPER + SHIFT + E => exit()",
        "SUPER + SHIFT + R => reload_config()",
    ]

    def test_normal_load_registers_the_recovery_binds_and_the_theme(self):
        r = run_config(make_config(self.tmp))
        self.assertEqual(r["entry_ok"], "true")
        self.assertEqual(r["binds"], self.SAFE_BINDS)
        self.assertEqual(r["errors"], "")
        self.assertEqual(r["theme_loaded"], "true")

    def test_nothing_but_the_three_safety_binds_exists_yet(self):
        # M2 is a skeleton: any extra binding means scope crept in.
        self.assertEqual(len(run_config(make_config(self.tmp))["binds"]), 3)

    def test_missing_theme_does_not_affect_the_safety_binds(self):
        r = run_config(make_config(self.tmp, skip=("zackos/theme.lua",)))
        self.assertEqual(r["entry_ok"], "true")
        self.assertEqual(r["binds"], self.SAFE_BINDS)
        self.assertEqual(r["errors"], "theme")
        self.assertEqual(r["theme_loaded"], "false")

    def test_theme_with_a_syntax_error_does_not_affect_the_safety_binds(self):
        r = run_config(make_config(self.tmp, override={"zackos/theme.lua": "return {"}))
        self.assertEqual(r["entry_ok"], "true")
        self.assertEqual(r["binds"], self.SAFE_BINDS)
        self.assertEqual(r["errors"], "theme")

    def test_theme_with_a_runtime_error_does_not_affect_the_safety_binds(self):
        r = run_config(make_config(self.tmp, override={"zackos/theme.lua": 'error("boom")'}))
        self.assertEqual(r["entry_ok"], "true")
        self.assertEqual(r["binds"], self.SAFE_BINDS)
        self.assertEqual(r["errors"], "theme")

    def test_theme_that_calls_an_unverified_api_is_contained(self):
        r = run_config(make_config(self.tmp, override={"zackos/theme.lua": "hl.not_a_real_api()"}))
        self.assertEqual(r["binds"], self.SAFE_BINDS)
        self.assertEqual(r["errors"], "theme")

    def test_safety_binds_exist_before_any_optional_component_loads(self):
        probe = 'ZTEST_BINDS_AT_THEME_LOAD = #ZTEST_BINDS\nreturn {}\n'
        r = run_config(make_config(self.tmp, override={"zackos/theme.lua": probe}))
        self.assertEqual(r["theme_load_saw_binds"], "3")

    def test_negative_control_wrong_order_is_detected(self):
        init = (HYPR / "zackos" / "init.lua").read_text(encoding="utf-8")
        swapped = init.replace('M.safe = load_component("safe")', "").replace('M.theme = load_component("theme")', 'M.theme = load_component("theme")\nM.safe = load_component("safe")')
        self.assertNotEqual(swapped, init)
        probe = 'ZTEST_BINDS_AT_THEME_LOAD = #ZTEST_BINDS\nreturn {}\n'
        r = run_config(make_config(self.tmp, override={"zackos/init.lua": swapped, "zackos/theme.lua": probe}))
        self.assertEqual(r["theme_load_saw_binds"], "0", "the order check must be able to fail")

    def test_negative_control_missing_safety_layer_is_detected(self):
        r = run_config(make_config(self.tmp, skip=("zackos/safe.lua",)))
        self.assertEqual(r["entry_ok"], "true", "a missing component must not abort the config")
        self.assertEqual(r["binds"], [], "without safe.lua there are no recovery binds")
        self.assertEqual(r["errors"], "safe")

    def test_negative_control_unverified_api_in_the_safety_layer_fails_loudly(self):
        bad = 'hl.bind("SUPER + Return", hl.dsp.not_a_real_dispatcher())\nreturn {}\n'
        r = run_config(make_config(self.tmp, override={"zackos/safe.lua": bad}))
        self.assertEqual(r["binds"], [])
        self.assertEqual(r["errors"], "safe")

    def test_a_broken_init_never_aborts_the_entry_file(self):
        r = run_config(make_config(self.tmp, override={"zackos/init.lua": 'error("init exploded")'}))
        self.assertEqual(r["entry_ok"], "true")

    def test_missing_namespace_never_aborts_the_entry_file(self):
        cfg = make_config(self.tmp)
        shutil.rmtree(cfg / "zackos")
        r = run_config(cfg)
        self.assertEqual(r["entry_ok"], "true")
        self.assertEqual(r["binds"], [])

    def test_reload_falls_back_to_hyprctl_when_the_dispatcher_is_unavailable(self):
        harness_variant = HARNESS.replace('    reload_config = function() return "reload_config()" end,\n', "")
        source = "CONFIG_DIR = %r\n" % str(make_config(self.tmp)) + harness_variant
        if RUNNER[0] == "cli":
            proc = subprocess.run([RUNNER[1], "-"], input=source, text=True, capture_output=True)
            text = proc.stdout
        else:
            import lupa  # type: ignore

            lines: list[str] = []
            lua = lupa.LuaRuntime()
            lua.globals().print = lambda *a: lines.append(" ".join(str(x) for x in a))
            lua.execute(source)
            text = "\n".join(lines)
        self.assertIn("bind SUPER + SHIFT + R => exec_cmd(hyprctl reload)", text)


class ManagedLuaStaticChecks(unittest.TestCase):
    FORBIDDEN = (
        r"\bos\.execute\b", r"\bio\.popen\b", r"\bio\.open\b", r"\bos\.remove\b", r"\bos\.rename\b",
        r"\bos\.exit\b", r"\bos\.getenv\b", r"\bpackage\.loadlib\b", r"\bdofile\b", r"\bloadfile\b",
        r"\bloadstring\b", r"(?<![\w.])load\s*\(", r"\bdebug\.", r"\bsetfenv\b",
        r"https?://", r"\bsocket\b", r"\bcurl\b", r"\bwget\b", r"\bnc\b", r"\bssh\b",
    )
    ALLOWED_EXEC = {"kitty", "hyprctl reload"}

    @classmethod
    def violations(cls, text: str) -> list[str]:
        code = re.sub(r"(?m)--.*$", "", text)  # comments may mention things; code may not
        found = [p for p in cls.FORBIDDEN if re.search(p, code)]
        found += [f"exec_cmd({c})" for c in re.findall(r'exec_cmd\(\s*"([^"]*)"', code) if c not in cls.ALLOWED_EXEC]
        found += ["exec_raw"] if "exec_raw" in code else []
        found += ["dynamic exec_cmd"] if re.search(r"exec_cmd\(\s*[^\"\s)]", code) else []
        return found

    def test_managed_files_use_no_forbidden_operations(self):
        for path in MANAGED:
            with self.subTest(file=path.name):
                self.assertEqual(self.violations(path.read_text(encoding="utf-8")), [])

    def test_negative_controls_the_scanner_detects_violations(self):
        for bad in (
            'os.execute("rm -rf /")', 'io.popen("id")', 'local f = io.open("/etc/passwd")',
            'require("socket")', 'x = "https://example.org"', 'hl.dsp.exec_cmd("curl x")',
            'hl.dsp.exec_cmd(cmd)', 'hl.dsp.exec_raw("x")', 'load("return 1")', 'os.getenv("HOME")',
        ):
            with self.subTest(bad=bad):
                self.assertTrue(self.violations(bad), bad)

    def test_only_verified_api_names_are_used(self):
        verified = {"hl.bind", "hl.dsp.exec_cmd", "hl.dsp.exit", "hl.dsp.reload_config"}
        for path in MANAGED:
            used = set(re.findall(r"\bhl(?:\.\w+)+", re.sub(r"(?m)--.*$", "", path.read_text(encoding="utf-8"))))
            with self.subTest(file=path.name):
                self.assertLessEqual(used, verified)

    def test_entry_file_only_requires_the_zackos_namespace_through_pcall(self):
        code = re.sub(r"(?m)--.*$", "", (HYPR / "hyprland.lua").read_text(encoding="utf-8")).strip()
        self.assertEqual(code, 'pcall(require, "zackos.init")')

    def test_loader_order_is_safe_before_theme(self):
        text = (HYPR / "zackos" / "init.lua").read_text(encoding="utf-8")
        self.assertLess(text.index('load_component("safe")'), text.index('load_component("theme")'))
        self.assertNotRegex(re.sub(r"(?m)--.*$", "", text), r"(?<!p)call\(require|[^p]require\(\"zackos")


if __name__ == "__main__":
    unittest.main()
