import json
from pathlib import Path
import unittest

from destruction import MOUNTS, commands, shared_resources


class SharedDestructionTest(unittest.TestCase):
    def test_only_shared_havok_is_split(self):
        names = ['level/a', 'level/b', 'level/c']
        section = ('Resources:\n- garage (HavokDestructionPhysicsData)\n'
                   '- decal (Texture)\n')
        report = section + '- shed (HavokDestructionPhysicsData)\n' + section
        report += 'This bundle contains no resources.\n'
        groups = shared_resources(names, report)
        self.assertEqual(groups, {'level/a': ['garage'], 'level/b': ['garage']})
        files, lua = commands(groups)
        output = [line for lines in files.values() for line in lines]
        self.assertEqual(output.count('remove_resource garage'), 2)
        self.assertEqual(output.count('add_existing_resource garage 1'), 1)
        self.assertEqual(lua.count('/physics_0'), 2)
        self.assertFalse(any('remove_partition' in line for line in output))
        self.assertNotIn('level/c', lua)

    def test_prepared_content_is_a_provider_only(self):
        files, lua = commands({'level/a': ['garage'], 'prepared': ['garage']}, ['prepared'])
        self.assertIn("['prepared'] = { physics", lua)
        self.assertNotIn('clone_bundle win32/prepared 1', sum(files.values(), []))

    def test_expansion_levels_get_their_own_files(self):
        base = {f'levels/mp_{i:03}': ['garage'] for i in range(38)}
        expansions = {f'levels/xp_{i:03}': ['garage'] for i in range(19)}
        files, _ = commands({**base, **expansions})
        self.assertLessEqual(max(sum('win32/levels/xp_' in line for line in lines) for lines in files.values()), 1)

    def test_mod_json_lists_every_file(self):
        mod = json.loads((Path(__file__).parents[2] / 'mod.json').read_text())
        self.assertEqual([s for s in mod['Superbundles'] if 'destruction' in s], [f'Win32/{m}' for m in MOUNTS])

    def test_missing_result_is_an_error(self):
        with self.assertRaises(ValueError):
            shared_resources(['a', 'b'], 'Resources:\n')


if __name__ == '__main__':
    unittest.main()
