"""Regression test for a forked prefab child in a production mode alias."""
import json
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2]))
import content_mod
import level


class ProbeSavesTest(unittest.TestCase):
    def test_probe_matches_generator_after_fork(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            source = root / 'project.json'
            source.write_text(json.dumps({'header': {'mapName': 'Map', 'gameModeName': 'Base'},
                                          'data': [{'blueprintCtrRef': {'instanceGuid': 'ABC'}}]}))
            modes = root / 'modes.json'
            modes.write_text('{"Map/Base":["Map/Alias"]}')
            snapshot = root / 'probe'
            args = ['level.py', 'build', str(source), '--probe-saves', str(snapshot),
                    '--gamemode-map', str(modes), '--game', 'game', '--rime', 'rime', '-o', str(root / 'mod')]
            result = [({'save': source.name}, {'forked': {'abc': 'def'}})]

            def run(cmd, cwd):
                if Path(cmd[1]).name == 'generate.py':
                    actual = Path(cwd) / 'in/map_saves' / source.name
                    self.assertEqual(actual.read_bytes(), (snapshot / source.name).read_bytes())
                    (Path(cwd) / 'mods/rm-levelloader').mkdir(parents=True)

            with patch.object(sys, 'argv', args), patch.object(level, 'generator', return_value='llg'), \
                    patch.object(level, 'generator_rime', return_value='rime'), patch.object(level, 'run', run), \
                    patch.object(content_mod, 'build', return_value=([], result)), \
                    patch.object(content_mod, 'summary', return_value=[]):
                level.main()

            def guid(path):
                return json.loads(path.read_text())['data'][0]['blueprintCtrRef']['instanceGuid']

            self.assertEqual(guid(source), 'ABC')
            self.assertEqual(guid(snapshot / source.name), 'DEF')


if __name__ == '__main__':
    unittest.main()
