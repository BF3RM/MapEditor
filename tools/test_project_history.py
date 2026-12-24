"""Exercise history migration and exact-revision access on an existing server DB."""
import json
import sqlite3
import unittest

from import_save import import_save


class HistoryTest(unittest.TestCase):
    def test_append_and_restore(self):
        db = sqlite3.connect(':memory:')
        self.addCleanup(db.close)
        save = dict(header=dict(mapName='MP_001', gameModeName='ConquestLarge0',
                                timeStamp=123, requiredBundles={}), data=[dict(guid='a')])
        save.update(terrainEdits=[dict(dabs='[]')], assets=[dict(name='asset', recipe={})],
                    ebx=[dict(objectGuid='a', partition={})], vehicleParts=[dict(data={})],
                    blueprintLayer=[dict(overrides={})])
        save['header']['bundleManifest'] = dict(packs=['pack'])
        original = import_save(db, save, 'Example', False)
        db.execute('CREATE UNIQUE INDEX idx_project_name ON project_header(project_name)')
        save = dict(header=dict(save['header'], bundleManifest={}), data=[dict(guid='b')])
        changed = import_save(db, save, 'Example', True)
        save['data'][0]['guid'] = 'a'
        restored = import_save(db, save, 'Example', True)
        rows = db.execute('SELECT h.id, d.save_file_json FROM project_header h JOIN project_data d '
                          'ON d.project_header_id=h.id WHERE h.project_name=? ORDER BY h.id DESC', ('Example',))
        for table, key in [('project_terrain_edits', 'header_id'), ('project_vehicle_parts', 'header_id'),
                           ('project_assets', 'project_header_id'), ('project_ebx', 'project_header_id'),
                           ('project_blueprint_layer', 'project_header_id'), ('project_bundle_manifest', 'project_header_id')]:
            self.assertEqual(db.execute(f'SELECT {key} FROM {table}').fetchall(), [(original,)])
        self.assertGreater(restored, changed)
        self.assertGreater(changed, original)
        self.assertEqual([(i, json.loads(data)[0]['guid']) for i, data in rows],
                         [(restored, 'a'), (changed, 'b'), (original, 'a')])


if __name__ == '__main__':
    unittest.main()
