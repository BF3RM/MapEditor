#!/usr/bin/env python3
"""Import a project file (tools/export_save.py's format) into a MapEditor mod.db: the file -> editor half
of the round trip, with nothing to paste.

    import_save.py MP_001_MyProject.json                     # into ../mod.db
    import_save.py MP_001_MyProject.json --db <Server>/Admin/Mods/MapEditor/mod.db [--name NewName]

What it writes is what the editor itself stores for a project, so the project is in the editor's
list of File > Open Project (reopen the window) and loads like one saved in game:

    header            project_header      name, map, gamemode, requiredBundles, timestamp, save version
    data              project_data        the object list (the editor re-creates overrides from it on load)
    terrainEdits      project_terrain_edits
    blueprintLayer    project_blueprint_layer  the Apply to Blueprint chains of a save older than 0.2.0
    assets            project_assets       editor-authored asset recipes
    ebx               project_ebx          the baked clone partitions (the editor rewrites them on its next save)
    dependencies      project_dependencies placeable objects from other levels (the export's "load" plans are not stored)
    shaders           project_shaders      pixel shader replacements, restored when the project loads
    gameplayEdits     project_edits        gameplay field edits and duplicates (module gameplay)
    levelConnections  project_edits        level connection edits per owner (module connections)
    blueprintRecords  project_edits        shared records of blueprints, Apply to Blueprint (module blueprint)
    vehicleParts      project_edits        vehicle part entries (module parts)

A file older than save version 0.2.0 keeps its version, and the editor converts it when it reads the project.

The in-game import (File > Import Project, paste) keeps only the shader replacements this server made itself. This
tool reads a file the server's operator chose and stores them all. A project of the same name is replaced,
as a save over it in game would (refused without --replace). Safe with the server running: SQLite locks the file for the one transaction this is, and the editor reads projects from the
database on demand.
"""
import argparse
import json
import os
import sqlite3
import sys
import time

DEFAULT_DB = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'mod.db')
SAVE_VERSION = '0.2.0'   # ext/Server/ProjectManager.lua SAVE_VERSION; older files are upgraded by the editor on load
# project_terrain_edits columns added after the table's first release (TerrainEditManager EXTRA_COLUMNS)
TERRAIN_EXTRA_COLUMNS = {'layer': 'INTEGER', 'material': 'INTEGER', 'source': 'TEXT'}

SCHEMA = [
    # the editor's own CREATE statements (DataBaseManager, TerrainEditManager, AssetManager,
    # VehiclePartManager), so a fresh database works too
    '''CREATE TABLE IF NOT EXISTS project_header (id INTEGER PRIMARY KEY AUTOINCREMENT, project_name TEXT,
       map_name TEXT, gamemode_name TEXT, required_bundles TEXT, timestamp INTEGER, save_version TEXT)''',
    'CREATE UNIQUE INDEX IF NOT EXISTS idx_project_name ON project_header(project_name)',
    '''CREATE TABLE IF NOT EXISTS project_data (id INTEGER PRIMARY KEY AUTOINCREMENT,
       project_header_id INTEGER REFERENCES project_header(id) ON DELETE CASCADE, save_file_json TEXT)''',
    '''CREATE TABLE IF NOT EXISTS project_ebx (id INTEGER PRIMARY KEY AUTOINCREMENT,
       project_header_id INTEGER REFERENCES project_header(id) ON DELETE CASCADE, object_guid TEXT,
       partition_name TEXT, partition_json TEXT)''',
    '''CREATE TABLE IF NOT EXISTS project_blueprint_layer (id INTEGER PRIMARY KEY AUTOINCREMENT,
       project_header_id INTEGER REFERENCES project_header(id) ON DELETE CASCADE, blueprint_guid TEXT,
       blueprint_name TEXT, layer_json TEXT)''',
    '''CREATE TABLE IF NOT EXISTS project_terrain_edits (id INTEGER PRIMARY KEY AUTOINCREMENT, header_id INTEGER,
       stroke_index INTEGER, stroke_id TEXT, op TEXT, author TEXT, dabs TEXT, layer INTEGER, material INTEGER,
       source TEXT)''',
    '''CREATE TABLE IF NOT EXISTS project_assets (id INTEGER PRIMARY KEY AUTOINCREMENT, project_header_id INTEGER,
       name TEXT, recipe_json TEXT)''',
    '''CREATE TABLE IF NOT EXISTS project_vehicle_parts (id INTEGER PRIMARY KEY AUTOINCREMENT, header_id INTEGER,
       blueprint_guid TEXT, blueprint_name TEXT, data TEXT)''',
    '''CREATE TABLE IF NOT EXISTS project_dependencies (id INTEGER PRIMARY KEY AUTOINCREMENT,
       project_header_id INTEGER REFERENCES project_header(id) ON DELETE CASCADE, partition_guid TEXT, name TEXT,
       type TEXT, source TEXT, bundles_json TEXT, revision TEXT)''',
    'CREATE TABLE IF NOT EXISTS project_shaders (project_header_id INTEGER PRIMARY KEY, shaders_json TEXT NOT NULL)',
    '''CREATE TABLE IF NOT EXISTS project_edits (id INTEGER PRIMARY KEY AUTOINCREMENT, header_id INTEGER, module TEXT,
       ordinal INTEGER, data TEXT)''',
    '''CREATE TABLE IF NOT EXISTS project_gameplay_edits (id INTEGER PRIMARY KEY AUTOINCREMENT, header_id INTEGER,
       ordinal INTEGER, data TEXT)''',
    '''CREATE TABLE IF NOT EXISTS project_level_connections (id INTEGER PRIMARY KEY AUTOINCREMENT, header_id INTEGER,
       ordinal INTEGER, data TEXT)''',
]

# (table, header-id column) of every per-project table, cleared before a replace
PROJECT_TABLES = [('project_data', 'project_header_id'), ('project_ebx', 'project_header_id'),
                  ('project_blueprint_layer', 'project_header_id'), ('project_terrain_edits', 'header_id'),
                  ('project_assets', 'project_header_id'), ('project_vehicle_parts', 'header_id'),
                  ('project_dependencies', 'project_header_id'), ('project_shaders', 'project_header_id'),
                  ('project_gameplay_edits', 'header_id'), ('project_level_connections', 'header_id'),
                  ('project_edits', 'header_id')]

# project_edits.module -> export key (ext/Server/GameplayProject.lua).
RECORD_EXPORT_KEYS = {'gameplay': 'gameplayEdits', 'connections': 'levelConnections',
                      'blueprint': 'blueprintRecords', 'parts': 'vehicleParts'}


def compact(value):
    return json.dumps(value, separators=(',', ':'))


def check(save):
    if isinstance(save.get('data'), dict):
        # the editor's Lua writes an empty object list as {}, and old saves keyed objects by guid
        save['data'] = list(save['data'].values())
    header, data = save.get('header'), save.get('data')
    if not isinstance(header, dict) or not isinstance(data, list):
        sys.exit('error: not a project file: it needs a "header" object and a "data" list')
    missing = [k for k in ('projectName', 'mapName', 'gameModeName', 'requiredBundles') if header.get(k) is None]
    if missing:
        sys.exit('error: the header has no ' + ', '.join(missing))
    for i, stroke in enumerate(save.get('terrainEdits') or []):
        if not isinstance(stroke, dict) or not isinstance(stroke.get('dabs'), str):
            sys.exit('error: terrain stroke %d has no dabs' % i)
    for i, entry in enumerate(save.get('shaders') or []):
        # ShaderEditServer.isEntry: the editor skips anything else on load
        if not isinstance(entry, dict) or not entry.get('surfaceKey') or not entry.get('data'):
            sys.exit('error: edited surface %d has no surfaceKey or data' % i)


def import_save(con, save, name, replace):
    header = save['header']
    for statement in SCHEMA:
        con.execute(statement)
    present = {row[1] for row in con.execute('PRAGMA table_info(project_terrain_edits)')}
    for column, kind in TERRAIN_EXTRA_COLUMNS.items():
        if column not in present:
            con.execute('ALTER TABLE project_terrain_edits ADD COLUMN %s %s' % (column, kind))

    old = con.execute('SELECT id FROM project_header WHERE project_name=?', (name,)).fetchone()
    if old is not None:
        if not replace:
            sys.exit('error: a project named %r exists (--replace overwrites it, --name imports under another)' % name)
        for table, column in PROJECT_TABLES:
            con.execute('DELETE FROM %s WHERE %s=?' % (table, column), (old[0],))
        con.execute('DELETE FROM project_header WHERE id=?', (old[0],))

    cur = con.execute(
        'INSERT INTO project_header (project_name, map_name, gamemode_name, required_bundles, timestamp, save_version) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        (name, header['mapName'], header['gameModeName'], compact(header['requiredBundles']),
         int(header.get('timeStamp') or time.time() * 1000), str(header.get('saveVersion') or SAVE_VERSION)))
    hid = cur.lastrowid

    con.execute('INSERT INTO project_data (project_header_id, save_file_json) VALUES (?, ?)', (hid, compact(save['data'])))
    for e in save.get('ebx') or []:
        con.execute('INSERT INTO project_ebx (project_header_id, object_guid, partition_name, partition_json) '
                    'VALUES (?, ?, ?, ?)', (hid, e.get('objectGuid') or '', e.get('name'), compact(e.get('partition'))))
    for layer in save.get('blueprintLayer') or []:
        con.execute('INSERT INTO project_blueprint_layer (project_header_id, blueprint_guid, blueprint_name, layer_json) '
                    'VALUES (?, ?, ?, ?)', (hid, layer.get('blueprintGuid'), layer.get('name'), compact(layer.get('overrides'))))
    for i, stroke in enumerate(save.get('terrainEdits') or [], 1):
        con.execute('INSERT INTO project_terrain_edits (header_id, stroke_index, stroke_id, op, author, dabs, layer, '
                    'material, source) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
                    (hid, i, str(stroke.get('id', i)), str(stroke.get('op') or 'raise'), str(stroke.get('author') or ''),
                     stroke['dabs'], stroke.get('layer'), stroke.get('material'), stroke.get('source')))
    for asset in save.get('assets') or []:
        con.execute('INSERT INTO project_assets (project_header_id, name, recipe_json) VALUES (?, ?, ?)',
                    (hid, asset.get('name'), compact(asset.get('recipe'))))
    for dep in save.get('dependencies') or []:
        con.execute('INSERT INTO project_dependencies (project_header_id, partition_guid, name, type, source, bundles_json, '
                    'revision) VALUES (?, ?, ?, ?, ?, ?, ?)',
                    (hid, str(dep.get('id')), str(dep.get('name') or ''), str(dep.get('type') or ''),
                     str(dep.get('source')), compact(dep.get('bundles') or []), str(dep.get('revision') or '')))
    shaders = save.get('shaders') or []
    if shaders:
        con.execute('INSERT INTO project_shaders (project_header_id, shaders_json) VALUES (?, ?)', (hid, compact(shaders)))
    for module, key in RECORD_EXPORT_KEYS.items():
        for i, record in enumerate(save.get(key) or [], 1):
            con.execute('INSERT INTO project_edits (header_id, module, ordinal, data) VALUES (?, ?, ?, ?)',
                        (hid, module, i, compact(record)))
    return hid


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('file', help="a project file ('-' reads stdin)")
    ap.add_argument('--db', default=DEFAULT_DB, help='path to mod.db (created if missing)')
    ap.add_argument('--name', help="import under this project name (default: the file's)")
    ap.add_argument('--replace', action='store_true', help='overwrite a project of the same name')
    args = ap.parse_args()

    with (sys.stdin if args.file == '-' else open(args.file, encoding='utf-8')) as f:
        save = json.load(f)
    check(save)
    name = args.name or save['header']['projectName']

    con = sqlite3.connect(os.path.abspath(args.db), timeout=30)
    try:
        with con:   # one transaction: all of the project or none of it
            hid = import_save(con, save, name, args.replace)
    finally:
        con.close()
    h = save['header']
    print('imported %r as project %d: %d object(s), %d terrain stroke(s), %d override partition(s), map=%s gamemode=%s'
          % (name, hid, len(save['data']), len(save.get('terrainEdits') or []), len(save.get('ebx') or []),
             h['mapName'], h['gameModeName']))


if __name__ == '__main__':
    main()
