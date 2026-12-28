"""The build of the pack's projects is made once and reused by other checkouts (project_content.py)."""
import os
from pathlib import Path
import tempfile
import unittest
from unittest import mock

import sys
sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import project_content


class CacheTest(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.work = Path(work.name)
        patch = mock.patch.dict(os.environ, XDG_CACHE_HOME=str(self.work / 'cache'))
        patch.start()
        self.addCleanup(patch.stop)
        self.builds = 0

    def prepare(self, checkout, key):
        def build(saves, output, *args, **kwargs):
            self.builds += 1
            return ['level'], []

        def install(target, output, registry, key, keys, results):
            for file in project_content.product(target)[:2]:
                file.write_text('content of ' + key)
            project_content.product(target)[2].write_text('-- ' + key + '\nreturn {}\n')

        with mock.patch.object(project_content, 'sources', return_value=[]), \
                mock.patch.object(project_content.build_refs, 'rime_command', return_value=['rime']), \
                mock.patch.object(project_content.build_refs, 'stamp', return_value=key), \
                mock.patch.object(project_content.level, 'content_rime', return_value=None), \
                mock.patch.object(project_content.content_mod, 'build', build), \
                mock.patch.object(project_content.content_mod, 'registry', return_value={}), \
                mock.patch.object(project_content, 'install', install):
            project_content.prepare(self.work / checkout, 'game')
        return [file.read_text() for file in project_content.product(self.work / checkout)]

    def test_second_checkout_reuses_the_build(self):
        first = self.prepare('one', 'a')
        self.assertEqual(self.prepare('two', 'a'), first)
        self.assertEqual(self.builds, 1)

    def test_other_key_builds_again(self):
        self.prepare('one', 'a')
        self.assertEqual(self.prepare('one', 'b')[0], 'content of b')
        self.assertEqual(self.builds, 2)

    def test_incomplete_build_is_not_used(self):
        self.prepare('one', 'a')
        next((self.work / 'cache').rglob('*.toc')).unlink()
        self.prepare('two', 'a')
        self.assertEqual(self.builds, 2)

    def test_old_builds_are_removed(self):
        for i, key in enumerate('abcde'):
            self.prepare('one', key)
            os.utime(project_content.cache_dir() / 'project-content' / key, (i, i))
        self.assertEqual(sorted(p.name for p in (project_content.cache_dir() / 'project-content').iterdir()), ['c', 'd', 'e'])


if __name__ == '__main__':
    unittest.main()
