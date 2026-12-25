import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from prepare_editor import declare

ROOT = Path(__file__).resolve().parents[2]


class ModJsonTest(unittest.TestCase):
    def test_committed_superbundles_are_committed_files(self):
        # A release ships the checkout, so a listed file that is only built locally is an error on every server.
        listed = json.loads(subprocess.check_output(['git', 'show', 'HEAD:mod.json'], cwd=ROOT))['Superbundles']
        tracked = subprocess.check_output(['git', 'ls-files', 'sb'], cwd=ROOT, text=True).splitlines()
        for name in listed:
            for ext in ('.sb', '.toc'):
                self.assertIn(f'sb/{name}{ext}', tracked)

    def test_declare_replaces_only_generated_names(self):
        with tempfile.TemporaryDirectory() as folder:
            root, output = Path(folder) / 'mod', Path(folder) / 'out'
            root.mkdir(), output.mkdir()
            shutil.copy(ROOT / 'mod.json', root)
            def names(path):
                return json.loads((path / 'mod.json').read_text())['Superbundles']
            shells = ['Win32/mapeditor/shells']
            declare(root, ['mapeditor/old_refs', 'mapeditor/destruction_refs_xp5_003'])
            self.assertEqual(names(root)[1:], ['Win32/mapeditor/old_refs', 'Win32/mapeditor/destruction_refs_xp5_003'])
            declare(root, ['mapeditor/mapeditor_slice'], output)
            self.assertEqual(names(output), shells + ['Win32/mapeditor/mapeditor_slice'])
            self.assertEqual(len(names(root)), 3)


if __name__ == '__main__':
    unittest.main()
