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

    # The blueprint LAYER (component add/remove Applied to Blueprint), one row per blueprint. The
    # editor restores it on load; the bake does not need it, because every instance of a layered
    # blueprint gets its own overlay row above (the layer is materialised per instance) -- it is
    # carried so a bake input is self-describing and a generator can one day emit it once per
    # blueprint instead. Absent on saves older than the table.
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
    # on databases older than the table.
    terrain = []
    try:
        rows = con.execute(
            "SELECT stroke_id, op, author, dabs FROM project_terrain_edits "
            "WHERE header_id=? ORDER BY stroke_index ASC", (pid,)
        ).fetchall()
        for stroke_id, op, author, dabs in rows:
            terrain.append({"id": stroke_id, "op": op, "author": author, "dabs": dabs})
    except sqlite3.OperationalError:
        pass

    # The rest of what makes up a project in the editor, so a file imported back with
    # tools/import_save.py is the same project (the in-game Import carries header, data and terrain
    # only). Raw rows, read back by the editor: editor-authored asset recipes (AssetManager) and
    # vehicle parts (VehiclePartManager). LevelLoaderGen ignores both; it bakes the ebx section.
    assets = optional_rows(con, "SELECT name, recipe_json FROM project_assets WHERE project_header_id=? ORDER BY id",
                           pid, lambda n, r: {"name": n, "recipe": json.loads(r) if r else None})
    vehicle_parts = optional_rows(con, "SELECT blueprint_guid, blueprint_name, data FROM project_vehicle_parts "
                                  "WHERE header_id=? ORDER BY id", pid,
                                  lambda g, n, d: {"blueprintGuid": g, "name": n, "data": json.loads(d) if d else None})

    header = {
        "projectName": name,
        "timeStamp": timestamp,
        "mapName": map_name,
        # Capital M: LevelLoaderGen reads header['gameModeName'].
        "gameModeName": gamemode,
        "requiredBundles": bundles,
        "saveVersion": save_version,
    }
    # The Bundle Manager's content for this project (packs + mounts): a build loads it with the level.
    manifest = optional_rows(con, "SELECT manifest_json FROM project_bundle_manifest WHERE project_header_id=?",
                             pid, lambda m: json.loads(m) if m else None)
    if manifest and manifest[0]:
        header["bundleManifest"] = manifest[0]
    save = {"header": header, "data": objects, "ebx": ebx, "blueprintLayer": blueprint_layer}
    if terrain:
        save["terrainEdits"] = terrain
    if assets:
        save["assets"] = assets
    if vehicle_parts:
        save["vehicleParts"] = vehicle_parts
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
