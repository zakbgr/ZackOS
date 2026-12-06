# SPDX-License-Identifier: GPL-3.0-or-later
"""Phase 5 M2: behavior of the managed Hyprland Lua files, run under a real Lua 5.4 interpreter.

A strict fake `hl` table stands in for Hyprland. It implements only the API names verified in M0
against hyprland-0.57.2 (hl.bind, hl.dsp.exec_cmd, hl.dsp.exit, hl.dsp.reload_config); touching
anything else raises, so inventing an API name makes these tests fail. No GPU or session needed.
These tests prove what ZackOS calls and in what order, NOT how real Hyprland behaves (M3).
Lua 5.4 is required: without it the tests FAIL (tests/lua_support.py), they never skip.
Run: python3 -m unittest discover -s tests -v
"""

import re
import shutil
import tempfile
import unittest
from pathlib import Path

import lua_support

ROOT = Path(__file__).resolve().parent.parent
HYPR = ROOT / "modules" / "hypr" / "files" / ".config" / "hypr"
MANAGED = [HYPR / "hyprland.lua", HYPR / "zackos" / "init.lua", HYPR / "zackos" / "safe.lua", HYPR / "zackos" / "theme.lua"]

HARNESS = r'''
local real_print = print
local OUT, LOG = {}, {}
local function emit(s) OUT[#OUT + 1] = s end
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
if PRINT_RAISES then
  print = function() error("print exploded") end
else
  print = function(...)
    local t = {}
    for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end
    LOG[#LOG + 1] = table.concat(t, " ")
  end
end
package.path = CONFIG_DIR .. "/?.lua"
for n = 1, EVALS do
  -- A Hyprland reload re-evaluates hyprland.lua. CLEAR_BETWEEN simulates Hyprland dropping the
  -- old bindings first; without it the old ones stay (to show each evaluation adds exactly three).
  if n > 1 and CLEAR_BETWEEN then ZTEST_BINDS = {} end
  if n > 1 and BETWEEN then BETWEEN(n) end
  LOG = {}
  ZTEST_BINDS_AT_THEME_LOAD = nil
  local before = #ZTEST_BINDS
  local ok, err = pcall(dofile, CONFIG_DIR .. "/hyprland.lua")
  local p = "E" .. n .. " "
  emit(p .. "entry_ok=" .. tostring(ok))
  if not ok then emit(p .. "entry_err=" .. tostring(err)) end
  emit(p .. "added=" .. (#ZTEST_BINDS - before))
  emit(p .. "total=" .. #ZTEST_BINDS)
  for i = before + 1, #ZTEST_BINDS do emit(p .. "bind " .. ZTEST_BINDS[i]) end
  emit(p .. "theme_load_saw_binds=" .. tostring(ZTEST_BINDS_AT_THEME_LOAD))
  emit(p .. "startup_error=" .. tostring(ZACKOS_STARTUP_ERROR))
  local init = package.loaded["zackos.init"]
  if init then
    local names = {}
    for k in pairs(init.errors or {}) do names[#names + 1] = k end
    table.sort(names)
    emit(p .. "errors=" .. table.concat(names, ","))
    emit(p .. "theme_loaded=" .. tostring(init.theme ~= nil))
  else
    emit(p .. "init_loaded=false")
  end
  emit(p .. "log_lines=" .. #LOG)
  for _, l in ipairs(LOG) do emit(p .. "log " .. l) end
end
for _, l in ipairs(OUT) do real_print(l) end
'''


def run_evals(config_dir: Path, evals=1, clear_between=True, between="", print_raises=False) -> list:
    """Evaluate config_dir/hyprland.lua `evals` times in ONE Lua state under a strict fake `hl`.

    `between` is Lua code (a function body using `n`) run before evaluations 2..evals. Returns one
    dict per evaluation.
    """
    source = (
        "CONFIG_DIR = %r\nEVALS = %d\nCLEAR_BETWEEN = %s\nPRINT_RAISES = %s\n"
        % (str(config_dir), evals, str(clear_between).lower(), str(print_raises).lower())
        + "BETWEEN = function(n)\n%s\nend\n" % between
        + HARNESS
    )
    text = lua_support.run_lua(source, cwd=config_dir)
    reports: list = [{"binds": [], "log": []} for _ in range(evals)]
    for line in text.splitlines():
        m = re.match(r"E(\d+) (.*)$", line)
        if not m:
            continue
        r, rest = reports[int(m.group(1)) - 1], m.group(2)
        if rest.startswith("bind "):
            r["binds"].append(rest[5:])
        elif rest.startswith("log ") and not rest.startswith("log_lines="):
            r["log"].append(rest[4:])
        elif "=" in rest:
            k, v = rest.split("=", 1)
            r[k] = v
    return reports


def run_config(config_dir: Path, **kw) -> dict:
    """Single evaluation (the common case)."""
    return run_evals(config_dir, evals=1, **kw)[0]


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
    (cfg / "zackos" / "init.good").write_text((HYPR / "zackos" / "init.lua").read_text(encoding="utf-8"), encoding="utf-8")
    (cfg / "zackos" / "theme.good").write_text((HYPR / "zackos" / "theme.lua").read_text(encoding="utf-8"), encoding="utf-8")
    return cfg


def lua_copy(src: str, dst: str) -> str:
    """Lua code (for `between`) copying file src to dst, both relative to the zackos directory."""
    return (
        'local f = assert(io.open(CONFIG_DIR .. "/zackos/%s", "rb")); local d = f:read("a"); f:close()\n'
        'local g = assert(io.open(CONFIG_DIR .. "/zackos/%s", "wb")); g:write(d); g:close()' % (src, dst)
    )


def lua_write(dst: str, text: str) -> str:
    return 'local g = assert(io.open(CONFIG_DIR .. "/zackos/%s", "wb")); g:write(%r); g:close()' % (dst, text)


class LuaIsRequired(unittest.TestCase):
    """The Lua suite must fail, never skip, when Lua 5.4 is missing."""

    def test_a_lua_54_interpreter_is_available(self):
        self.assertTrue(lua_support.require_lua())

    def test_missing_lua_is_a_clear_failure_not_a_skip(self):
        import os

        with tempfile.TemporaryDirectory() as empty:
            saved = os.environ["PATH"]
            os.environ["PATH"] = empty
            try:
                with self.assertRaises(AssertionError) as ctx:
                    lua_support.require_lua()
            finally:
                os.environ["PATH"] = saved
        self.assertIn("Lua 5.4", str(ctx.exception))
        self.assertIn("sudo dnf install lua", str(ctx.exception))

    def test_a_wrong_lua_version_is_rejected(self):
        import os

        with tempfile.TemporaryDirectory() as fake:
            exe = Path(fake) / "lua"
            exe.write_text('#!/bin/sh\necho "Lua 5.1.5  Copyright (C) 1994-2012"\n')
            exe.chmod(0o755)
            saved = os.environ["PATH"]
            os.environ["PATH"] = fake
            try:
                self.assertIsNone(lua_support.find_lua())
            finally:
                os.environ["PATH"] = saved


class HyprlandSkeletonBehavior(unittest.TestCase):
    def setUp(self):
        lua_support.require_lua()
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
        self.assertEqual(r["startup_error"], "nil")
        self.assertEqual(r["log_lines"], "0")

    def test_nothing_but_the_three_safety_binds_exists_yet(self):
        # M2 is a skeleton: any extra binding means scope crept in.
        self.assertEqual(len(run_config(make_config(self.tmp))["binds"]), 3)

    # ---- I1: several evaluations in the same Lua state (a reload re-runs hyprland.lua)
    def test_two_evaluations_register_all_three_binds_each_time(self):
        a, b = run_evals(make_config(self.tmp), evals=2, clear_between=True)
        for r in (a, b):
            self.assertEqual(r["entry_ok"], "true")
            self.assertEqual(r["binds"], self.SAFE_BINDS)
            self.assertEqual(r["total"], "3", "after each evaluation exactly three binds are live")

    def test_each_evaluation_adds_exactly_three_binds_never_duplicates(self):
        # Hyprland is expected to drop old bindings on reload (not verified; M3). If it did not,
        # ZackOS must still add exactly three per evaluation and never register one twice within it.
        runs = run_evals(make_config(self.tmp), evals=3, clear_between=False)
        for r in runs:
            self.assertEqual(r["added"], "3")
            self.assertEqual(len(set(r["binds"])), 3)
            self.assertEqual(r["binds"], self.SAFE_BINDS)

    def test_a_cached_module_does_not_skip_registration_on_reevaluation(self):
        # Negative control for the old design: a loader that relies on `require` side effects
        # registers once per Lua state, so the second evaluation (after the binds were cleared)
        # would have no recovery keys at all.
        old = 'return { load = function() require("zackos.safe") end }\n'
        old_safe = (
            'hl.bind("SUPER + Return", hl.dsp.exec_cmd("kitty"))\n'
            'hl.bind("SUPER + SHIFT + E", hl.dsp.exit())\n'
            'hl.bind("SUPER + SHIFT + R", hl.dsp.reload_config())\nreturn {}\n'
        )
        cfg = make_config(self.tmp, override={"zackos/init.lua": old, "zackos/safe.lua": old_safe})
        a, b = run_evals(cfg, evals=2, clear_between=True)
        self.assertEqual(a["binds"], self.SAFE_BINDS)
        self.assertEqual(b["binds"], [], "the old caching design loses the binds on re-evaluation")

    def test_safety_binds_survive_an_optional_component_failing_between_evaluations(self):
        cfg = make_config(self.tmp)
        between = lua_write("theme.lua", "return {") + "\nif n == 3 then " + lua_copy("theme.good", "theme.lua") + " end"
        a, b, c = run_evals(cfg, evals=3, clear_between=True, between=between)
        self.assertEqual((a["errors"], a["theme_loaded"]), ("", "true"))
        self.assertEqual(b["binds"], self.SAFE_BINDS)
        self.assertEqual(b["errors"], "theme")
        self.assertEqual(b["theme_loaded"], "false")
        self.assertEqual(c["binds"], self.SAFE_BINDS)
        self.assertEqual(c["errors"], "", "errors are reset and the repaired theme is picked up")
        self.assertEqual(c["theme_loaded"], "true")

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

    def test_component_failures_are_reported_through_print(self):
        r = run_config(make_config(self.tmp, override={"zackos/theme.lua": 'error("boom")'}))
        self.assertEqual(len(r["log"]), 1)
        self.assertIn("ZackOS: component 'theme' failed", r["log"][0])

    def test_reporting_can_never_break_startup(self):
        r = run_config(make_config(self.tmp, override={"zackos/theme.lua": 'error("boom")'}), print_raises=True)
        self.assertEqual(r["entry_ok"], "true")
        self.assertEqual(r["binds"], self.SAFE_BINDS)
        self.assertEqual(r["errors"], "theme")

    def test_safety_binds_exist_before_any_optional_component_loads(self):
        probe = 'ZTEST_BINDS_AT_THEME_LOAD = #ZTEST_BINDS\nreturn {}\n'
        r = run_config(make_config(self.tmp, override={"zackos/theme.lua": probe}))
        self.assertEqual(r["theme_load_saw_binds"], "3")

    def test_negative_control_wrong_order_is_detected(self):
        init = (HYPR / "zackos" / "init.lua").read_text(encoding="utf-8")
        swapped = init.replace('  M.theme = load_component("theme")\n', "", 1).replace(
            '  M.safe = load_component("safe")', '  M.theme = load_component("theme")\n  M.safe = load_component("safe")', 1
        )
        self.assertNotEqual(swapped, init)
        self.assertLess(swapped.index('load_component("theme")'), swapped.index('load_component("safe")'))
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

    def test_a_safety_layer_whose_register_raises_is_contained(self):
        bad = 'return { register = function() error("register exploded") end }\n'
        r = run_config(make_config(self.tmp, override={"zackos/safe.lua": bad}))
        self.assertEqual(r["entry_ok"], "true")
        self.assertEqual(r["errors"], "safe")
        self.assertEqual(r["theme_loaded"], "true", "optional components still load")

    # ---- I3: failures of zackos.init itself are visible, never silent, never fatal
    def assert_startup_failure_is_visible(self, cfg, **kw):
        r = run_config(cfg, **kw)
        self.assertEqual(r["entry_ok"], "true", "the entry file must never abort the configuration")
        self.assertNotEqual(r["startup_error"], "nil", "the failure must be inspectable in ZACKOS_STARTUP_ERROR")
        self.assertEqual(r["binds"], [])
        return r

    def test_missing_init_is_reported(self):
        cfg = make_config(self.tmp, skip=("zackos/init.lua",))
        r = self.assert_startup_failure_is_visible(cfg)
        self.assertIn("zackos.init", r["startup_error"])
        self.assertTrue(any("ZackOS: startup failed" in line for line in r["log"]))

    def test_missing_namespace_is_reported(self):
        cfg = make_config(self.tmp)
        shutil.rmtree(cfg / "zackos")
        r = self.assert_startup_failure_is_visible(cfg)
        self.assertIn("zackos.init", r["startup_error"])

    def test_init_with_a_syntax_error_is_reported(self):
        r = self.assert_startup_failure_is_visible(make_config(self.tmp, override={"zackos/init.lua": "return {"}))
        self.assertTrue(any("ZackOS: startup failed" in line for line in r["log"]))

    def test_init_with_a_runtime_error_is_reported(self):
        r = self.assert_startup_failure_is_visible(make_config(self.tmp, override={"zackos/init.lua": 'error("init exploded")'}))
        self.assertIn("init exploded", r["startup_error"])

    def test_init_without_a_load_function_is_reported(self):
        self.assert_startup_failure_is_visible(make_config(self.tmp, override={"zackos/init.lua": "return {}"}))

    def test_startup_failure_reporting_cannot_break_startup(self):
        self.assert_startup_failure_is_visible(
            make_config(self.tmp, override={"zackos/init.lua": 'error("init exploded")'}), print_raises=True
        )

    def test_startup_error_is_cleared_after_a_successful_evaluation(self):
        cfg = make_config(self.tmp, override={"zackos/init.lua": "return {"})
        a, b = run_evals(cfg, evals=2, clear_between=True, between=lua_copy("init.good", "init.lua"))
        self.assertNotEqual(a["startup_error"], "nil")
        self.assertEqual(a["binds"], [])
        self.assertEqual(b["startup_error"], "nil")
        self.assertEqual(b["binds"], self.SAFE_BINDS)

    def test_reload_falls_back_to_hyprctl_when_the_dispatcher_is_unavailable(self):
        source = (
            "CONFIG_DIR = %r\nEVALS = 1\nCLEAR_BETWEEN = true\nPRINT_RAISES = false\nBETWEEN = function() end\n"
            % str(make_config(self.tmp))
            + HARNESS.replace('    reload_config = function() return "reload_config()" end,\n', "")
        )
        text = lua_support.run_lua(source)
        self.assertIn("E1 bind SUPER + SHIFT + R => exec_cmd(hyprctl reload)", text)
        self.assertNotIn("reload_config()", text, "the primary binding must be absent when it is unavailable")
        self.assertIn("E1 added=3", text)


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

    def test_entry_file_loads_zackos_only_through_pcall_and_reports_failure(self):
        code = re.sub(r"(?m)--.*$", "", (HYPR / "hyprland.lua").read_text(encoding="utf-8"))
        self.assertIn('pcall(function() require("zackos.init").load() end)', code)
        self.assertIn("ZACKOS_STARTUP_ERROR", code)
        self.assertNotRegex(code, r"(?<!function\(\) )require\(", "require must only appear inside pcall")
        self.assertEqual(len(re.findall(r"\brequire\b", code)), 1)

    def test_loader_order_is_safe_before_theme(self):
        text = (HYPR / "zackos" / "init.lua").read_text(encoding="utf-8")
        self.assertLess(text.index('load_component("safe")'), text.index('load_component("theme")'))

    def test_safe_layer_has_no_side_effects_when_required(self):
        code = re.sub(r"(?m)--.*$", "", (HYPR / "zackos" / "safe.lua").read_text(encoding="utf-8"))
        # hl.* may only appear inside register(), never at the top level of the file.
        before_register = code[: code.index("function M.register()")]
        self.assertNotIn("hl.", before_register)


class EvidenceAndDocumentationWording(unittest.TestCase):
    """Claims about verification must stay honest (review findings I2, I4, I6)."""

    SAFE = (HYPR / "zackos" / "safe.lua").read_text(encoding="utf-8")
    DOC = (ROOT / "docs" / "HYPRLAND.md").read_text(encoding="utf-8")
    ENTRY = (HYPR / "hyprland.lua").read_text(encoding="utf-8")

    def test_no_claim_that_the_reload_fallback_was_seen_working(self):
        for name, text in (("safe.lua", self.SAFE), ("HYPRLAND.md", self.DOC)):
            with self.subTest(file=name):
                self.assertNotRegex(text, r"(?i)seen working|verified working|known to work")
        self.assertIn("PARSES", self.SAFE)

    def test_reload_call_semantics_are_not_claimed_verified(self):
        self.assertRegex(self.SAFE, r"NOT verified:.*\n.*reload_config\(\)")
        self.assertIn("not been verified", self.DOC)

    def test_documentation_separates_verified_names_parsing_and_runtime(self):
        for marker in ("Verified in M0", "Parsing only", "Not verified"):
            with self.subTest(marker=marker):
                self.assertIn(marker, self.DOC)

    def test_module_resolution_claim_about_symlinks_is_corrected(self):
        self.assertNotRegex(self.DOC, r"resolves .* the same way as `zackos.safe`")
        self.assertIn("symlink", self.DOC)
        self.assertRegex(self.DOC, r"(?s)symlink.{0,400}M3")

    def test_kitty_dependency_is_documented(self):
        self.assertRegex(self.DOC, r"(?is)kitty.{0,200}(installed|must be installed)")
        self.assertIn("no fallback terminal", self.DOC.lower())
        self.assertIn("kitty", self.SAFE)

    def test_user_must_edit_their_own_entry_file_and_startup_errors_are_documented(self):
        self.assertIn("ZACKOS_STARTUP_ERROR", self.DOC)
        self.assertRegex(self.DOC, r"(?i)nothing loads ZackOS until you")
        self.assertIn("ZACKOS_STARTUP_ERROR", self.ENTRY)

    def test_reload_behavior_limitation_is_documented(self):
        self.assertRegex(self.DOC, r"(?is)reload.{0,600}M3")

    def test_lua_requirement_is_documented(self):
        self.assertIn("sudo dnf install lua", self.DOC)


if __name__ == "__main__":
    unittest.main()
