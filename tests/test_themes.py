"""Run themes.py against a small home folder: python3 -m unittest discover tests"""
import json
import os
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "themes.py")
LISTER = """#!/bin/bash
{ ls "$HOME/.config/omarchy/themes"; ls "$OMARCHY_PATH/themes"; } | sort -u
"""


class Index(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = os.path.join(self.tmp.name, "home")
        self.omarchy = os.path.join(self.tmp.name, "omarchy")
        self.user = os.path.join(self.home, ".config/omarchy")
        self.write(os.path.join(self.omarchy, "bin/omarchy-theme-list"), LISTER)
        os.chmod(os.path.join(self.omarchy, "bin/omarchy-theme-list"), 0o755)
        os.makedirs(os.path.join(self.user, "themes"))
        self.colors(self.stock("plain"), "#101010", "#f0f0f0")
        self.image(self.stock("plain/backgrounds/2-b.png"))
        self.image(self.stock("plain/backgrounds/1-a.png"))

    def tearDown(self):
        self.tmp.cleanup()

    def stock(self, path):
        return os.path.join(self.omarchy, "themes", path)

    def mine(self, path):
        return os.path.join(self.user, path)

    def write(self, path, text):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)

    def colors(self, folder, bg, fg, extra=""):
        self.write(os.path.join(folder, "colors.toml"), f'background = "{bg}"\nforeground = "{fg}"\n{extra}')

    def image(self, path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        subprocess.run(["magick", "-size", "64x36", "xc:#336699", path], check=True)

    def backgrounds(self):
        env = {**os.environ, "HOME": self.home, "XDG_CACHE_HOME": os.path.join(self.home, ".cache")}
        done = subprocess.run([SCRIPT, self.omarchy, "--backgrounds"], env=env, capture_output=True, text=True, check=True)
        return [json.loads(line) for line in done.stdout.splitlines()]

    def index(self):
        env = {**os.environ, "HOME": self.home, "XDG_CACHE_HOME": os.path.join(self.home, ".cache")}
        done = subprocess.run([SCRIPT, self.omarchy], env=env, capture_output=True, text=True, check=True)
        with open(os.path.join(self.home, ".cache/omarchy/slant/index.json")) as f:
            return {t["name"]: t for t in json.load(f)["themes"]}, done.stdout

    def test_first_background_and_copies(self):
        themes, out = self.index()
        plain = themes["plain"]
        self.assertTrue(plain["background"].endswith("/1-a.png"))
        self.assertTrue(plain["shot"].endswith("/2-b.png"))
        for kind in ("hero", "strip", "preview"):
            self.assertTrue(plain["ready"][kind])
            self.assertTrue(os.path.exists(plain[kind]))
        self.assertIn("changed", out)
        self.assertEqual(self.index()[1], "", "a second run finds no change")

    def test_user_files_come_first(self):
        self.image(self.mine("backgrounds/plain/z-own.png"))
        self.colors(self.mine("themes/plain"), "#ffffff", "#000000")
        plain = self.index()[0]["plain"]
        self.assertTrue(plain["background"].endswith("/z-own.png"))
        self.assertEqual(plain["bg"], "#ffffff")

    def test_a_new_background_updates_the_index_and_removes_old_copies(self):
        old = self.index()[0]["plain"]
        os.utime(old["hero"], (0, 0))
        self.image(self.stock("plain/backgrounds/0-new.png"))
        new, out = self.index()
        self.assertIn("changed", out)
        self.assertTrue(new["plain"]["background"].endswith("/0-new.png"))
        self.assertFalse(os.path.exists(old["hero"]))

    def test_backgrounds_of_the_current_theme(self):
        state = os.path.join(self.home, ".local/state/omarchy/current")
        shutil.copytree(self.stock("plain"), os.path.join(state, "theme"))
        self.write(os.path.join(state, "theme.name"), "plain\n")
        self.image(self.mine("backgrounds/plain/0-own.png"))
        os.symlink(os.path.join(state, "theme/backgrounds/2-b.png"), os.path.join(state, "background"))
        first, last = self.backgrounds()
        self.assertEqual([i["name"] for i in last["items"]], ["1-a.png", "2-b.png", "0-own.png"])
        self.assertEqual((last["theme"], last["current"], last["palette"]["bg"]), ("plain", "2-b.png", "#101010"))
        self.assertFalse(any(any(i["ready"].values()) for i in first["items"]))
        self.assertTrue(all(all(i["ready"].values()) for i in last["items"]))
        self.assertTrue(last["items"][0]["path"].startswith(state))
        self.assertEqual(last["items"][0]["realPath"], os.path.realpath(last["items"][0]["path"]))
        self.assertFalse(last["items"][0]["hasIntro"])

        # A matching video under intros/ marks hasIntro so callers keep the intro flow.
        self.write(os.path.join(state, "theme/backgrounds/intros/1-a.mp4"), "fake")
        with_intro = self.backgrounds()[-1]["items"]
        self.assertTrue(with_intro[0]["hasIntro"])
        self.assertFalse(with_intro[1]["hasIntro"])

        # A new switch to the theme writes new files. The small copies stay.
        os.utime(last["items"][0]["path"], (1, 1))
        self.assertEqual(len(self.backgrounds()), 1)
        # They also outlive a run for the themes.
        self.index()
        self.assertEqual(len(self.backgrounds()), 1)

    def test_no_current_theme_gives_no_backgrounds(self):
        self.assertEqual([d["items"] for d in self.backgrounds()], [[]])

    def test_broken_themes_still_show(self):
        self.write(self.mine("themes/broken/colors.toml"), "background = [")
        self.write(self.mine("themes/evil/colors.toml"), 'background = "url(x)"\naccent = "<img src=x>"\n')
        self.write(self.mine("themes/old/alacritty.toml"),
                   '[colors.primary]\nbackground = "0x112233"\nforeground = "#ddeeff"\n[colors.normal]\nblue = "#3366ff"\n')
        self.write(self.mine("themes/broken/backgrounds/1.jpg"), "not an image")
        themes, _ = self.index()
        for name in ("broken", "evil"):
            for key in ("bg", "fg", "bright", "accent", "ink", "muted", "raised"):
                self.assertRegex(themes[name][key], r"^#[0-9a-f]{6}$")
        self.assertEqual((themes["old"]["bg"], themes["old"]["accent"]), ("#112233", "#3366ff"))
        self.assertFalse(themes["broken"]["ready"]["hero"])

    def test_quiet_text_stays_readable(self):
        self.colors(self.mine("themes/faint"), "#101010", "#e0e0e0", 'muted = "#202020"\n')
        self.assertNotEqual(self.index()[0]["faint"]["muted"], "#202020")


if __name__ == "__main__":
    unittest.main()
