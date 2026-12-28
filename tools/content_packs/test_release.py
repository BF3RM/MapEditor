"""The release package, put together like .github/workflows/release.yml does it, refuses overlapping sources."""
import fnmatch
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
TABLE = 'ext/Shared/BundleManager/DestructionPhysics.lua'
LUA = os.environ.get('LUA', 'lua5.4')


def packaged():
    """The committed files the workflow uploads, without what VUMM leaves out."""
    workflow = (ROOT / '.github/workflows/release.yml').read_text()
    paths = re.search(r'name: lua-build\n.*?path: \|\n((?: {12}\S+\n)+)', workflow, re.S)[1].split()
    ignored = (ROOT / '.vummignore').read_text().split()
    tracked = subprocess.check_output(['git', 'ls-files'], cwd=ROOT, text=True).splitlines()
    return [f for f in tracked if any(f == p or f.startswith(p + '/') for p in paths)
            and not any(f.startswith(i) or fnmatch.fnmatch(f, i) for i in ignored)]


class ReleaseTest(unittest.TestCase):
    def check(self, mode):
        with tempfile.TemporaryDirectory() as folder:
            for name in packaged():
                dest = Path(folder) / name
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(ROOT / name, dest)
            shutil.move(Path(folder) / 'ext/Shared/Config.release.lua', Path(folder) / 'ext/Shared/Config.lua')
            if mode == 'missing':
                (Path(folder) / TABLE).unlink()
            run = subprocess.run([LUA, ROOT / 'tools/content_packs/release_overlap_test.lua', mode], cwd=folder, text=True, capture_output=True)
            self.assertEqual(run.returncode, 0, run.stdout + run.stderr)

    def test_package_contains_the_table_and_nothing_generated(self):
        files = packaged()
        self.assertIn(TABLE, files)
        self.assertNotIn('ext/Shared/DestructionContent.lua', files)

    def test_overlapping_sources_are_refused(self):
        self.check('complete')

    def test_missing_table_refuses_every_mount(self):
        self.check('missing')


if __name__ == '__main__':
    unittest.main()
