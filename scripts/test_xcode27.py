"""scripts/xcode27.sh: every iOS build/test/ship script runs on Xcode 27.1+."""
import os
import shutil
import subprocess
import tempfile
import unittest

SCRIPT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "xcode27.sh")


class Xcode27Tests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()

    def tearDown(self):
        shutil.rmtree(self.dir)

    def fake_xcode(self, name, version):
        app = os.path.join(self.dir, name)
        tool_dir = os.path.join(app, "Contents/Developer/usr/bin")
        os.makedirs(tool_dir)
        tool = os.path.join(tool_dir, "xcodebuild")
        with open(tool, "w") as f:
            f.write(f"#!/bin/sh\necho 'Xcode {version}'\necho 'Build version 1'\n")
        os.chmod(tool, 0o755)
        return app

    def pick(self, search, **env):
        full = {"PATH": "/usr/bin:/bin", "CREASE_XCODE_SEARCH": search, **env}
        return subprocess.run(["bash", "-c", f'source "{SCRIPT}" && echo "$DEVELOPER_DIR"'],
                              env=full, capture_output=True, text=True)

    def test_picks_the_first_xcode_27_1_or_newer(self):
        old = self.fake_xcode("Xcode.app", "26.6")
        new = self.fake_xcode("Xcode-27.1.app", "27.1")
        r = self.pick(f"{old} {new}")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.strip(), f"{new}/Contents/Developer")

    def test_refuses_when_only_older_xcodes_exist(self):
        r = self.pick(" ".join([self.fake_xcode("Xcode.app", "26.6"), self.fake_xcode("Xcode-27.0.app", "27.0")]))
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("Xcode 27.1 (or newer) is not installed", r.stderr)

    def test_a_named_xcode_must_be_new_enough(self):
        old = self.fake_xcode("Xcode.app", "26.6")
        r = self.pick("", CREASE_XCODE=old)
        self.assertNotEqual(r.returncode, 0)
        new = self.fake_xcode("Xcode-28.app", "28.0")
        r = self.pick("", CREASE_XCODE=new)
        self.assertEqual(r.stdout.strip(), f"{new}/Contents/Developer")

    def test_every_build_script_sources_it(self):
        here = os.path.dirname(SCRIPT)
        for name in ["testflight.sh", "ios-gates.sh", "ios-test.sh", "marketing-shots.sh"]:
            with open(os.path.join(here, name)) as f:
                self.assertIn('source "$ROOT/scripts/xcode27.sh"', f.read(), name)


if __name__ == "__main__":
    unittest.main()
