#!/usr/bin/env python3
"""Export a MapEditor project from mod.db into the JSON file LevelLoaderGen bakes.

MapEditor stores a project across three tables — `project_header` (name, map, gamemode,
requiredBundles), `project_data` (the object list as JSON) and `project_ebx` (the cloned blueprint
of every instance carrying EBX overrides). LevelLoaderGen wants ONE self-contained file in its
`in/map_saves/` folder, shaped `{"header": {...}, "data": [...], "ebx": [...]}`.

The `ebx` section is what makes per-instance overrides bakeable: an override means "this instance
uses a modified blueprint", and that blueprint only exists at runtime, so it travels with the save
or it is lost. LevelLoaderGen reads it (build_override_partitions) and repoints just that
instance's ReferenceObjectData. Saves without the section bake exactly as before.

Field names matter and are not all the same as the column names — the generator reads
`header.mapName` and `header.gameModeName` (capital M), and iterates `data` as a LIST.

Usage:
    export_save.py --list
    export_save.py --project PH394 --out ./in/map_saves/MP_001_PH394.json
    export_save.py --id 15 --out -            # '-' writes to stdout
"""
import argparse
import json
import uuid
import os
import sqlite3
import sys

from import_save import RECORD_EXPORT_KEYS, TERRAIN_EXTRA_COLUMNS

DEFAULT_DB = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'mod.db')


# LevelLoaderGen ebx_json.OVERRIDE_PARTITION_NS: the generator names a blueprint-wide partition
# uuid5(this, 'blueprint:' + its $guid). Duplicated here (not imported) so this script runs without
# the generator checked out; a change there must be mirrored.
OVERRIDE_PARTITION_NS = uuid.UUID('6f9619ff-8b86-d011-b42d-00c04fc964ff')


def connect(db_path):
    if not os.path.exists(db_path):
        sys.exit(f"error: no database at {db_path}")
    # Read-only: the server may well have this file open, and an exporter has no business
    # writing to it.
    return sqlite3.connect(f"file:{db_path}?mode=ro", uri=True)


def list_projects(con):
    rows = con.execute(
        "SELECT id, project_name, map_name, gamemode_name, save_version, timestamp "
        "FROM project_header ORDER BY id DESC"
    ).fetchall()
    if not rows:
        print("no saved projects")
        return
    print(f"{'id':>4}  {'project':<28} {'map':<12} {'gamemode':<16} {'ver':<8} objects")
    for pid, name, map_name, gm, ver, _ts in rows:
        n = con.execute(
            "SELECT COUNT(*) FROM project_data WHERE project_header_id=?", (pid,)
        ).fetchone()[0]
        print(f"{pid:>4}  {str(name):<28} {str(map_name):<12} {str(gm):<16} {str(ver):<8} {n} blob(s)")


def load_project(con, pid):
    row = con.execute(
        "SELECT id, project_name, map_name, gamemode_name, required_bundles, timestamp, save_version "
        "FROM project_header WHERE id=?", (pid,)
    ).fetchone()
    if row is None:
        sys.exit(f"error: no project with id {pid}")

    _id, name, map_name, gamemode, required_bundles, timestamp, save_version = row

    blobs = con.execute(
        "SELECT save_file_json FROM project_data WHERE project_header_id=? ORDER BY id", (pid,)
    ).fetchall()

    # A project's objects may be split across several rows; the generator wants one flat list.
    objects = []
    for (blob,) in blobs:
        parsed = json.loads(blob)
        if isinstance(parsed, list):
            objects.extend(parsed)
        elif isinstance(parsed, dict):
            # Older/alternate shape: a guid-keyed map. Values are the objects.
            objects.extend(parsed.values())
        else:
            sys.exit(f"error: unexpected save_file_json shape: {type(parsed).__name__}")

    try:
        bundles = json.loads(required_bundles) if required_bundles else {}
    except (TypeError, ValueError):
        bundles = {}

    # Cloned blueprints for instances with EBX overrides. Absent on projects saved before
    # project_ebx existed, and on projects with no overrides — both bake fine without it.
    ebx = []
    try:
        rows = con.execute(
            "SELECT object_guid, partition_name, partition_json FROM project_ebx "
            "WHERE project_header_id=? ORDER BY id", (pid,)
        ).fetchall()
        for object_guid, partition_name, partition_json in rows:
            ebx.append({
                "objectGuid": object_guid,
                "name": partition_name,
                "partition": json.loads(partition_json),
            })
    except sqlite3.OperationalError:
        pass

    # Editor-authored assets (ext/Server/AssetManager.lua) are stored as blueprint-wide rows (empty
    # object guid) named MapEditorAssets/<name>: LevelLoaderGen emits each under
    # uuid5(OVERRIDE_PARTITION_NS, 'blueprint:' + $guid) and repoints every object naming its
    # $primaryInstance. An asset NESTED in another one is referenced by its editor partition guid,
    # which that remap would leave dangling (and strip_dangling_references would drop the child), so
    # rewrite those references to the guid the generator will give the nested asset.
    asset_partitions = {e["partition"].get("$guid"): e for e in ebx
                        if not e["objectGuid"] and str(e["name"]).startswith("MapEditorAssets/")}
    if asset_partitions:
        remap = {str(g).lower(): str(uuid.uuid5(OVERRIDE_PARTITION_NS, "blueprint:" + str(g)))
                 for g in asset_partitions if g}

        def rewrite(node):
            if isinstance(node, dict):
                pg = node.get("$partitionGuid")
                if isinstance(pg, str) and pg.lower() in remap and "$instanceGuid" in node:
                    node["$partitionGuid"] = remap[pg.lower()]
                for v in node.values():
                    rewrite(v)
            elif isinstance(node, list):
                for v in node:
                    rewrite(v)

        for e in asset_partitions.values():
            rewrite(e["partition"].get("$instances"))

    # The blueprint layer of a save older than 0.2.0 (override chains Applied to Blueprint), one row per blueprint.
    # The editor converts it to shared records on import. Newer saves keep those in project_edits.
    blueprint_layer = []
    try:
        rows = con.execute(
            "SELECT blueprint_guid, blueprint_name, layer_json FROM project_blueprint_layer "
            "WHERE project_header_id=? ORDER BY id", (pid,)
        ).fetchall()
        for bp_guid, bp_name, layer_json in rows:
            blueprint_layer.append({
                "blueprintGuid": bp_guid,
                "name": bp_name,
                "overrides": json.loads(layer_json),
            })
    except sqlite3.OperationalError:
        pass

    # Terrain strokes (ext/Server/TerrainEditManager.lua, table project_terrain_edits), exported under
    # the same key as the in-game export so LevelLoaderGen bakes them. Absent when there are none, and
    # on databases older than the table. Databases older than paint, material and heightmap strokes
    # have no layer, material or source column.
    terrain = []
    try:
        present = {row[1] for row in con.execute("PRAGMA table_info(project_terrain_edits)")}
        extra = [c for c in TERRAIN_EXTRA_COLUMNS if c in present]
        rows = con.execute(
            "SELECT " + ", ".join(["stroke_id", "op", "author", "dabs"] + extra) + " FROM project_terrain_edits "
            "WHERE header_id=? ORDER BY stroke_index ASC", (pid,)
        ).fetchall()
        for stroke_id, op, author, dabs, *values in rows:
            stroke = {"id": stroke_id, "op": op, "author": author, "dabs": dabs}
            stroke.update((c, v) for c, v in zip(extra, values) if v is not None)
            terrain.append(stroke)
    except sqlite3.OperationalError:
        pass

    # The rest of what makes up a project in the editor, so a file imported back with
    # tools/import_save.py is the same project (the in-game Import carries header, data and terrain
    # only). Raw rows, read back by the editor: editor-authored asset recipes (AssetManager). LevelLoaderGen ignores
    # them.
    assets = optional_rows(con, "SELECT name, recipe_json FROM project_assets WHERE project_header_id=? ORDER BY id",
                           pid, lambda n, r: {"name": n, "recipe": json.loads(r) if r else None})
    # Placeable objects from other levels (ProjectDependencies), in the export's shape. The editor adds each record's
    # resolved load plan to its own export; a database has none.
    dependencies = optional_rows(con, "SELECT partition_guid, name, type, source, bundles_json, revision "
                                 "FROM project_dependencies WHERE project_header_id=? ORDER BY id", pid,
                                 lambda g, n, t, s, b, r: {"id": g, "name": n, "type": t, "source": s,
                                                           "bundles": json.loads(b) if b else [], "revision": r})
    # The records of the editor modules (ext/Server/GameplayProject.lua, table project_edits), in apply order, under
    # their export keys. Saves older than 0.2.0 have them in the old tables (project_gameplay_edits,
    # project_level_connections, project_vehicle_parts).
    records = {}
    for module, data in optional_rows(con, "SELECT module, data FROM project_edits WHERE header_id=? "
                                      "ORDER BY module, ordinal", pid, lambda m, d: (m, json.loads(d))):
        records.setdefault(RECORD_EXPORT_KEYS[module], []).append(data)
    records.setdefault("gameplayEdits", optional_rows(
        con, "SELECT data FROM project_gameplay_edits WHERE header_id=? ORDER BY ordinal", pid, json.loads))
    records.setdefault("levelConnections", optional_rows(
        con, "SELECT data FROM project_level_connections WHERE header_id=? ORDER BY ordinal", pid, json.loads))
    records.setdefault("vehicleParts", optional_rows(
        con, "SELECT blueprint_guid, blueprint_name, data FROM project_vehicle_parts WHERE header_id=? ORDER BY id", pid,
        lambda g, n, d: {"blueprintGuid": g, "name": n, "data": json.loads(d) if d else None}))
    # Edited surfaces (ShaderEditServer:Snapshot()): one row holding the whole array.
    shader_rows = optional_rows(con, "SELECT shaders_json FROM project_shaders WHERE project_header_id=?", pid, json.loads)
    shaders = shader_rows[0] if shader_rows else []

    header = {
        "projectName": name,
        "timeStamp": timestamp,
        "mapName": map_name,
        # Capital M: LevelLoaderGen reads header['gameModeName'].
        "gameModeName": gamemode,
        "requiredBundles": bundles,
        "saveVersion": save_version,
    }
    save = {"header": header, "data": objects, "ebx": ebx}
    if blueprint_layer:
        save["blueprintLayer"] = blueprint_layer
    if terrain:
        save["terrainEdits"] = terrain
    if assets:
        save["assets"] = assets
    save.update((key, rows) for key, rows in records.items() if rows)
    if dependencies:
        save["dependencies"] = dependencies
    if shaders:
        save["shaders"] = shaders
    return save


def optional_rows(con, query, pid, shape):
    """Rows of a table that older databases do not have (then: none)."""
    try:
        return [shape(*row) for row in con.execute(query, (pid,)).fetchall()]
    except sqlite3.OperationalError:
        return []


def resolve_id(con, args):
    if args.id is not None:
        return args.id
    row = con.execute(
        "SELECT id FROM project_header WHERE project_name=? ORDER BY id DESC LIMIT 1",
        (args.project,)
    ).fetchone()
    if row is None:
        sys.exit(f"error: no project named {args.project!r} (try --list)")
    return row[0]


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--db", default=DEFAULT_DB, help="path to mod.db")
    ap.add_argument("--list", action="store_true", help="list saved projects and exit")
    ap.add_argument("--project", help="project name (newest match wins)")
    ap.add_argument("--id", type=int, help="project_header id")
    ap.add_argument("--out", help="output file, or '-' for stdout")
    args = ap.parse_args()

    con = connect(os.path.abspath(args.db))

    if args.list:
        list_projects(con)
        return

    if args.project is None and args.id is None:
        sys.exit("error: give --project NAME or --id N (or --list)")

    payload = load_project(con, resolve_id(con, args))
    con.close()

    text = json.dumps(payload, indent=1)

    if args.out is None or args.out == '-':
        print(text)
    else:
        os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
        with open(args.out, 'w', newline='\n') as f:
            f.write(text + '\n')
        h = payload["header"]
        print(f"wrote {args.out}: {len(payload['data'])} object(s), "
              f"{len(payload['ebx'])} overridden blueprint(s), "
              f"map={h['mapName']} gamemode={h['gameModeName']} "
              f"bundles={len(h['requiredBundles'])}")


if __name__ == "__main__":
    main()
