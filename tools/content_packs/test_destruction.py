from pathlib import Path
import tempfile
import unittest

from destruction import MOUNT, commands, selected, shared_resources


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

    def test_expansion_levels_are_copied_only_on_request(self):
        groups = {'levels/mp_001/mp_001': ['garage'], 'levels/xp5_001/xp5_001': ['garage'], 'levels/xp5_003/xp5_003': ['garage']}
        files, lua = commands(groups)
        self.assertEqual(list(files), [MOUNT])
        self.assertFalse(any('levels/xp' in line for line in files[MOUNT]))
        self.assertIn("['levels/xp5_003/xp5_003'] = { missing = 'xp5_003', physics", lua)
        files, lua = commands(groups, (), ['xp5_003'])
        self.assertEqual(list(files), [MOUNT, MOUNT + '_xp5_003'])
        self.assertIn('clone_bundle win32/levels/xp5_003/xp5_003 1', files[MOUNT + '_xp5_003'])
        self.assertIn("missing = 'xp5_001'", lua)
        self.assertNotIn("missing = 'xp5_003'", lua)

    def test_built_copies_are_kept_until_dropped(self):
        with tempfile.TemporaryDirectory() as folder:
            files = Path(folder) / 'sb/Win32/mapeditor'
            files.mkdir(parents=True)
            for name in ('destruction_refs.sb', 'destruction_refs_7.sb', 'destruction_refs_xp5_003.sb'):
                (files / name).touch()
            self.assertEqual(selected(Path(folder), []), ['xp5_003'])
            self.assertEqual(selected(Path(folder), ['xp1_001', 'xp5_003']), ['xp1_001', 'xp5_003'])
            self.assertEqual(selected(Path(folder), ['none']), [])

    def test_missing_result_is_an_error(self):
        with self.assertRaises(ValueError):
            shared_resources(['a', 'b'], 'Resources:\n')


if __name__ == '__main__':
    unittest.main()
