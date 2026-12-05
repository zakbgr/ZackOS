# SPDX-License-Identifier: GPL-3.0-or-later
"""Unit tests for scripts/render-theme.py. Run: python3 -m unittest discover -s tests -v"""

import copy
import importlib.util
import json
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
_spec = importlib.util.spec_from_file_location("render_theme", ROOT / "scripts" / "render-theme.py")
rt = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(rt)


def good_palette() -> dict:
    return copy.deepcopy(rt.load_toml(rt.PALETTE_PATH))


class PaletteValidation(unittest.TestCase):
    def test_committed_palette_is_valid(self):
        self.assertEqual(rt.validate_palette(good_palette()), [])

    def test_approved_colors_match_brief(self):
        c = good_palette()["colors"]
        self.assertEqual(c["background"], "#090E12")
        self.assertEqual(c["background_alt"], "#111B22")
        self.assertEqual(c["accent"], "#00D9FF")
        self.assertEqual(c["green"], "#00E676")
        self.assertEqual(c["text"], "#D8E5E9")
        self.assertEqual(c["muted"], "#81949C")
        self.assertEqual(c["border"], "#20323B")

    def test_missing_required_key(self):
        p = good_palette()
        del p["colors"]["accent"]
        self.assertTrue(any("accent" in e for e in rt.validate_palette(p)))

    def test_invalid_hex(self):
        p = good_palette()
        p["colors"]["text"] = "D8E5E9"
        self.assertTrue(any("not a #RRGGBB" in e for e in rt.validate_palette(p)))

    def test_ansi_length(self):
        p = good_palette()
        p["ansi"]["normal"] = p["ansi"]["normal"][:7]
        self.assertTrue(any("list of 8" in e for e in rt.validate_palette(p)))

    def test_low_contrast_is_rejected(self):
        p = good_palette()
        p["colors"]["text"] = "#0A0F13"
        self.assertTrue(any("contrast text on background" in e for e in rt.validate_palette(p)))


class Filters(unittest.TestCase):
    def test_contrast_black_white(self):
        self.assertAlmostEqual(rt.contrast("#000000", "#FFFFFF"), 21.0, places=1)

    def test_filters(self):
        v = "#00D9FF"
        self.assertEqual(rt.FILTERS["hex"]("#00d9ff", None), v)
        self.assertEqual(rt.FILTERS["nohash"](v, None), "00D9FF")
        self.assertEqual(rt.FILTERS["rgb"](v, None), "0, 217, 255")
        self.assertEqual(rt.FILTERS["rgbsc"](v, None), "0;217;255")
        self.assertEqual(rt.FILTERS["hexa"](v, 1.0), "#00D9FFFF")
        self.assertEqual(rt.FILTERS["hexa"](v, 0.0), "#00D9FF00")
        self.assertEqual(rt.FILTERS["hypr"](v, None), "rgb(00d9ff)")
        self.assertEqual(rt.FILTERS["hypr"](v, 1.0), "rgba(00d9ffff)")
        self.assertEqual(rt.FILTERS["css_rgba"](v, 0.5), "rgba(0, 217, 255, 0.5)")

    def test_alpha_out_of_range(self):
        with self.assertRaises(rt.ThemeError):
            rt.FILTERS["hexa"]("#00D9FF", 1.5)

    def test_alpha_filter_requires_argument(self):
        with self.assertRaises(rt.ThemeError):
            rt.FILTERS["hexa"]("#00D9FF", None)


class Rendering(unittest.TestCase):
    def test_lookup_list_index_and_errors(self):
        p = good_palette()
        self.assertEqual(rt.lookup(p, "ansi.normal.5"), "#00D9FF")
        with self.assertRaises(rt.ThemeError):
            rt.lookup(p, "colors.nope")
        with self.assertRaises(rt.ThemeError):
            rt.lookup(p, "ansi.normal.99")

    def test_render_value_defaults(self):
        p = good_palette()
        self.assertEqual(rt.render_value(p, "colors.accent", None, None), "#00D9FF")
        self.assertEqual(rt.render_value(p, "effects.blur", None, None), "true")
        self.assertEqual(rt.render_value(p, "geometry.radius", None, None), "8")

    def test_alpha_argument_can_be_palette_key(self):
        p = good_palette()
        out = rt.render_value(p, "colors.background", "css_rgba", "effects.bar_opacity")
        self.assertEqual(out, "rgba(9, 14, 18, 0.92)")

    def test_filter_on_non_color_fails(self):
        with self.assertRaises(rt.ThemeError):
            rt.render_value(good_palette(), "geometry.radius", "hex", None)

    def test_unknown_filter_fails(self):
        with self.assertRaises(rt.ThemeError):
            rt.render_value(good_palette(), "colors.accent", "nope", None)

    def test_header_comment_styles(self):
        hash_header = rt.build_header("x.tmpl", "#", "")
        self.assertTrue(all(line.startswith("# ") for line in hash_header.splitlines()))
        css_header = rt.build_header("x.tmpl", "/*", "*/")
        self.assertTrue(all(line.startswith("/* ") and line.endswith(" */") for line in css_header.splitlines()))
        self.assertIn("SPDX-License-Identifier: GPL-3.0-or-later", hash_header)

    def test_rendering_is_deterministic(self):
        self.assertEqual(rt.render_all(), rt.render_all())

    def test_no_unresolved_tags_and_trailing_newline(self):
        for path, content in rt.render_all().items():
            with self.subTest(path=path.name):
                self.assertNotIn("{{", content)
                self.assertNotIn("@@HEADER@@", content)
                self.assertTrue(content.endswith("\n"))
                self.assertIn("GENERATED FILE", content)


class RepositorySync(unittest.TestCase):
    """The key guarantee: committed generated files equal a fresh render."""

    def test_generated_files_are_up_to_date(self):
        for path, content in rt.render_all().items():
            with self.subTest(path=str(path.relative_to(ROOT))):
                self.assertTrue(path.exists(), "generated file is missing")
                self.assertEqual(path.read_text(encoding="utf-8"), content)

    def test_every_template_has_a_target(self):
        targets = rt.load_toml(rt.TARGETS_PATH)["target"]
        used = {t["template"] for t in targets}
        present = {p.name for p in rt.TEMPLATE_DIR.glob("*.tmpl")}
        self.assertEqual(used, present)

    def test_main_check_mode_passes(self):
        self.assertEqual(rt.main(["--check"]), 0)


if __name__ == "__main__":
    unittest.main()


class FastfetchConfig(unittest.TestCase):
    """The Fastfetch identity: structure checks that need no Fastfetch binary.
    (The real binary is exercised by the Fedora 44 terminal job.)"""

    TEMPLATE = ROOT / "design" / "templates" / "fastfetch.jsonc.tmpl"
    OUTPUT = ROOT / "modules" / "fastfetch" / "files" / ".config" / "fastfetch" / "config.jsonc"

    def load(self):
        text = "\n".join(l for l in self.OUTPUT.read_text().splitlines() if not l.lstrip().startswith("//"))
        return json.loads(text)

    def test_template_has_no_raw_colors(self):
        self.assertIsNone(re.search(r"#[0-9A-Fa-f]{6}\b", self.TEMPLATE.read_text()), "use {{ colors.x }}")

    def test_config_is_valid_jsonc(self):
        self.assertIsInstance(self.load(), dict)

    def test_only_known_top_level_keys(self):
        self.assertLessEqual(set(self.load()), {"$schema", "logo", "display", "modules"})

    def test_logo_is_ascii_with_both_palette_colors(self):
        logo = self.load()["logo"]
        self.assertEqual(logo["type"], "data")
        self.assertTrue(logo["source"].isascii(), "no Nerd Font or other non-ASCII glyphs in the logo")
        self.assertIn("$1", logo["source"])
        self.assertIn("$2", logo["source"])
        self.assertEqual(set(logo["color"]), {"1", "2"})
        self.assertNotIn("\\", logo["source"].replace("\n", ""))

    def test_fedora_stays_identified_as_the_os(self):
        mods = self.load()["modules"]
        self.assertIn("os", mods)
        self.assertIn("Matrix Edition", json.dumps(mods))
        self.assertNotIn("ZackOS Linux", self.OUTPUT.read_text())

    def test_useful_system_info_is_kept(self):
        mods = [m if isinstance(m, str) else m["type"] for m in self.load()["modules"]]
        for needed in ("kernel", "uptime", "packages", "shell", "terminal", "de", "wm", "cpu", "gpu", "memory", "disk"):
            self.assertIn(needed, mods)


class KittyTheme(unittest.TestCase):
    OUTPUT = ROOT / "modules" / "kitty" / "files" / ".config" / "kitty" / "zackos-theme.conf"

    def entries(self):
        for line in self.OUTPUT.read_text().splitlines():
            if line.strip() and not line.startswith("#"):
                yield line.split(None, 1)

    def test_every_line_is_key_value(self):
        for parts in self.entries():
            self.assertEqual(len(parts), 2, parts)

    def test_color_options_are_valid_hex(self):
        for key, value in self.entries():
            if key.endswith(("color", "foreground", "background")) or re.fullmatch(r"color\d+", key):
                self.assertRegex(value, r"^#[0-9A-F]{6}$", key)

    def test_mark_text_is_always_the_dark_background(self):
        bg = good_palette()["colors"]["background"]
        values = dict(self.entries())
        for n in (1, 2, 3):
            self.assertEqual(values[f"mark{n}_foreground"], bg)


def _lua_runner():
    """Return a callable(source) -> None that raises on Lua errors, or None if no Lua exists."""
    import shutil
    import subprocess

    for exe in ("lua5.4", "lua", "luajit"):
        path = shutil.which(exe)
        if path:
            def run(source, path=path):
                proc = subprocess.run([path, "-"], input=source, text=True, capture_output=True)
                if proc.returncode != 0:
                    raise AssertionError(proc.stderr.strip())
                return proc.stdout
            return run
    try:
        import lupa  # type: ignore

        def run(source):
            return lupa.LuaRuntime().execute(source)
        return run
    except ImportError:
        return None


class HyprlandLuaTheme(unittest.TestCase):
    OUTPUT = ROOT / "modules" / "hypr" / "files" / ".config" / "hypr" / "zackos" / "theme.lua"
    OLD_OUTPUT = ROOT / "modules" / "hypr" / "files" / ".config" / "hypr" / "zackos-theme.conf"

    def test_target_points_at_the_lua_template_and_output(self):
        targets = {t["output"]: t for t in rt.load_toml(rt.TARGETS_PATH)["target"]}
        key = "modules/hypr/files/.config/hypr/zackos/theme.lua"
        self.assertEqual(targets[key]["template"], "hyprland.lua.tmpl")
        self.assertEqual(targets[key]["comment_open"], "--")

    def test_hyprlang_template_and_output_are_gone(self):
        self.assertFalse((rt.TEMPLATE_DIR / "hyprland.conf.tmpl").exists())
        self.assertFalse(self.OLD_OUTPUT.exists())
        retired = [r["output"] for r in rt.load_toml(rt.TARGETS_PATH).get("retired", [])]
        self.assertIn("modules/hypr/files/.config/hypr/zackos-theme.conf", retired)

    def test_generation_is_deterministic(self):
        first = {p: c for p, c in rt.render_all().items() if p == self.OUTPUT.resolve()}
        second = {p: c for p, c in rt.render_all().items() if p == self.OUTPUT.resolve()}
        self.assertEqual(first, second)
        self.assertEqual(self.OUTPUT.read_text(encoding="utf-8"), first[self.OUTPUT.resolve()])

    def test_generated_header_and_no_hyprlang_syntax(self):
        text = self.OUTPUT.read_text(encoding="utf-8")
        self.assertTrue(text.startswith("-- GENERATED FILE. DO NOT EDIT."))
        self.assertNotRegex(text, r"(?m)^\s*\$\w+\s*=")  # hyprlang variables
        self.assertNotRegex(text, r"(?m)^\s*source\s*=")  # hyprlang include
        self.assertNotIn("hl.", text)  # data only: no API calls

    def test_lua_syntax_and_palette_consistency(self):
        run = _lua_runner()
        if run is None:
            self.skipTest("no Lua interpreter (lua5.4, lua, luajit or lupa) available")
        palette = rt.load_toml(rt.PALETTE_PATH)
        source = self.OUTPUT.read_text(encoding="utf-8")
        probe = (
            "local chunk, err = load([==[" + source + "]==], 'theme.lua')\n"
            "assert(chunk, err)\n"
            "local t = chunk()\n"
            "assert(type(t) == 'table')\n"
            "local keys = {}\n"
            "for k in pairs(t.colors) do keys[#keys + 1] = k end\n"
            "table.sort(keys)\n"
            "for _, k in ipairs(keys) do print('color', k, t.colors[k]) end\n"
            "for _, k in ipairs({'rounding','border_size','gaps_in','gaps_out'}) do\n"
            "  assert(math.type(t.geometry[k]) == 'integer', k) print('geometry', k, t.geometry[k]) end\n"
            "for _, k in ipairs({'opacity_active','opacity_inactive','animation_fast_ms','animation_normal_ms'}) do\n"
            "  assert(type(t.effects[k]) == 'number', k) print('effects', k, t.effects[k]) end\n"
        )
        import shutil
        import subprocess

        exe = next((shutil.which(e) for e in ("lua5.4", "lua", "luajit") if shutil.which(e)), None)
        if exe:
            proc = subprocess.run([exe, "-"], input=probe, text=True, capture_output=True)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            lines = [ln.split("\t") for ln in proc.stdout.strip().splitlines()]
        else:
            import lupa  # type: ignore

            lua = lupa.LuaRuntime()
            lines = []
            lua.globals().print = lambda *a: lines.append([str(x) for x in a])
            lua.execute(probe)
        colors = {ln[1]: ln[2] for ln in lines if ln[0] == "color"}
        expected = {k: rt.FILTERS["hypr"](v, None) for k, v in palette["colors"].items()}
        expected.update({k: rt.FILTERS["hypr"](v, None) for k, v in palette["semantic"].items()})
        self.assertEqual(colors, expected)
        for color in colors.values():
            self.assertRegex(color, r"^rgb\([0-9a-f]{6}\)$")
        geometry = {ln[1]: ln[2] for ln in lines if ln[0] == "geometry"}
        self.assertEqual(geometry["rounding"], str(palette["geometry"]["radius"]))
        self.assertEqual(geometry["gaps_out"], str(palette["geometry"]["gap_outer"]))

    def test_lua_syntax_error_would_be_detected(self):
        run = _lua_runner()
        if run is None:
            self.skipTest("no Lua interpreter available")
        with self.assertRaises(Exception):
            run("local t = {")


class RetiredOutputs(unittest.TestCase):
    def test_hand_written_file_is_never_removed(self):
        import tempfile

        with tempfile.TemporaryDirectory() as tmp:
            fake = Path(tmp)
            (fake / "design").mkdir()
            (fake / "design" / "targets.toml").write_text(
                '[[retired]]\noutput = "old.conf"\nreason = "test"\n'
            )
            (fake / "old.conf").write_text("my own hand-written config\n")
            saved = (rt.ROOT, rt.TARGETS_PATH)
            rt.ROOT, rt.TARGETS_PATH = fake.resolve(), fake.resolve() / "design" / "targets.toml"
            try:
                with self.assertRaises(rt.ThemeError):
                    rt.retired_outputs()
            finally:
                rt.ROOT, rt.TARGETS_PATH = saved
            self.assertTrue((fake / "old.conf").exists())

    def test_generated_retired_file_is_reported_and_removed_by_the_generator(self):
        import tempfile

        with tempfile.TemporaryDirectory() as tmp:
            fake = Path(tmp).resolve()
            (fake / "design").mkdir()
            (fake / "design" / "targets.toml").write_text(
                '[[retired]]\noutput = "old.conf"\nreason = "test"\n'
            )
            (fake / "old.conf").write_text("# GENERATED FILE. DO NOT EDIT.\nx\n")
            saved = (rt.ROOT, rt.TARGETS_PATH)
            rt.ROOT, rt.TARGETS_PATH = fake, fake / "design" / "targets.toml"
            try:
                self.assertEqual(rt.retired_outputs(), [fake / "old.conf"])
            finally:
                rt.ROOT, rt.TARGETS_PATH = saved
