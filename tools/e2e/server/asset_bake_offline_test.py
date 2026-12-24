#!/usr/bin/env python3
"""Offline: does an editor-authored asset survive export_save.py and LevelLoaderGen's override pass?

    python3 tools/e2e/server/asset_bake_offline_test.py [--generator ~/Projects/LevelLoaderGen]

Builds a throwaway mod.db shaped exactly as the ext writes it -- one placed instance of asset
Outer (object blueprintCtrRef = Outer's version guid), Outer nesting asset Inner, both stored by
AssetManager:SaveIntoProject as blueprint-wide project_ebx rows in PartitionSerializer's JSON shape
-- then runs tools/export_save.py on it and LevelLoaderGen's build_override_partitions +
process_save_file on the export, and checks:
  * both assets come out as custom partitions (uuid5 of their editor partition guid);
  * the placed instance's ReferenceObjectData is repointed at Outer's baked partition and Outer is in
    the BlueprintRegistry;
  * Outer's member ROD that nests Inner points at Inner's BAKED partition guid (the rewrite in
    export_save; without it the reference names a partition no bundle contains);
  * internal references (blueprint -> members) resolve inside the partition (no dangling).
What it does not cover: Rime compiling the partitions, and the engine loading them (bake_run.sh,
bake_verify_e2e.py).
"""
import argparse
import json
import os
import sqlite3
import subprocess
import sys
import tempfile
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
NS = uuid.UUID("6f9619ff-8b86-d011-b42d-00c04fc964ff")
ZERO = "00000000-0000-0000-0000-000000000000"
PALLET = ("0C963808-0289-11DE-ABC3-810B95555A08", "0C963809-0289-11DE-ABC3-810B95555A08")

INNER_PART, INNER_BP, INNER_ROD = "1A1A1A1A-0000-5000-8000-000000000001", "1A1A1A1A-0000-5000-8000-0000000000B1", "1A1A1A1A-0000-5000-8000-0000000000C1"
OUTER_PART, OUTER_BP, OUTER_ROD = "2B2B2B2B-0000-5000-8000-000000000002", "2B2B2B2B-0000-5000-8000-0000000000B2", "2B2B2B2B-0000-5000-8000-0000000000C2"
OBJECT_GUID = "ED170121-0000-0000-0000-00000000AA01"


def ref(inst, part):
    return {"$type": "DataContainer", "$ref": True, "$value": {"$instanceGuid": inst, "$partitionGuid": part}}


def lt(x=0.0):
    v = lambda a, b, c: {"$type": "Vec3", "$value": {"x": {"$type": "Single", "$value": a}, "y": {"$type": "Single", "$value": b}, "z": {"$type": "Single", "$value": c}}}
    return {"$type": "LinearTransform", "$value": {"right": v(1, 0, 0), "up": v(0, 1, 0), "forward": v(0, 0, 1), "trans": v(x, 0, 0)}}


def prefab(part, bp, rod, name, member_ref):
    """What PartitionSerializer:SerializeCloneSubtree emits for an asset (members internal = zero guid)."""
    return {
        "$guid": part, "$name": "MapEditorAssets/" + name, "$primaryInstance": bp,
        "$instances": [
            {"$guid": bp, "$type": "SpatialPrefabBlueprint", "$baseClass": "PrefabBlueprint", "$fields": {
                "Name": {"$type": "CString", "$value": "MapEditor/Assets/" + name},
                "Objects": {"$type": "GameObjectData", "$array": True, "$value": [{"$instanceGuid": rod, "$partitionGuid": ZERO}]},
                "NeedNetworkId": {"$type": "Boolean", "$value": False}}},
            {"$guid": rod, "$type": "ReferenceObjectData", "$baseClass": "GameObjectData", "$fields": {
                "Blueprint": member_ref, "BlueprintTransform": lt(2.0),
                "IndexInBlueprint": {"$type": "UInt16", "$value": 1}}},
        ],
    }


def make_db(path):
    con = sqlite3.connect(path)
    con.executescript("""
        CREATE TABLE project_header (id INTEGER PRIMARY KEY AUTOINCREMENT, project_name TEXT, map_name TEXT,
            gamemode_name TEXT, required_bundles TEXT, timestamp INTEGER, save_version TEXT);
        CREATE TABLE project_data (id INTEGER PRIMARY KEY AUTOINCREMENT, project_header_id INTEGER, save_file_json TEXT);
        CREATE TABLE project_ebx (id INTEGER PRIMARY KEY AUTOINCREMENT, project_header_id INTEGER, object_guid TEXT,
            partition_name TEXT, partition_json TEXT);
    """)
    con.execute("INSERT INTO project_header VALUES (1, 'ASSETBAKE', 'MP_001', 'ConquestLarge0', '{}', 0, '0.1.0')")
    obj = {"guid": OBJECT_GUID, "name": "MapEditor/Assets/Outer", "origin": 2, "variation": 0,
           "blueprintCtrRef": {"typeName": "SpatialPrefabBlueprint", "name": "MapEditor/Assets/Outer",
                               "partitionGuid": OUTER_PART, "instanceGuid": OUTER_BP},
           "parentData": {"guid": ZERO, "typeName": "custom_root"},
           "transform": {"left": {"x": 1, "y": 0, "z": 0}, "up": {"x": 0, "y": 1, "z": 0},
                         "forward": {"x": 0, "y": 0, "z": 1}, "trans": {"x": 10, "y": 70, "z": 10}}}
    con.execute("INSERT INTO project_data (project_header_id, save_file_json) VALUES (1, ?)", (json.dumps([obj]),))
    inner = prefab(INNER_PART, INNER_BP, INNER_ROD, "Inner", ref(PALLET[1], PALLET[0]))
    outer = prefab(OUTER_PART, OUTER_BP, OUTER_ROD, "Outer", ref(INNER_BP, INNER_PART))
    for name, part in (("Inner", inner), ("Outer", outer)):
        con.execute("INSERT INTO project_ebx (project_header_id, object_guid, partition_name, partition_json) VALUES (1, '', ?, ?)",
                    ("MapEditorAssets/" + name, json.dumps(part)))
    con.commit()
    con.close()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--generator", default=os.path.expanduser("~/Projects/LevelLoaderGen"))
    args = ap.parse_args()
    failed = 0

    def step(name, ok, detail=""):
        nonlocal failed
        failed += 0 if ok else 1
        print("  %s %s %s" % ("PASS" if ok else "FAIL", name, detail))

    with tempfile.TemporaryDirectory() as tmp:
        db, out = os.path.join(tmp, "mod.db"), os.path.join(tmp, "save.json")
        make_db(db)
        r = subprocess.run([sys.executable, os.path.join(REPO, "tools", "export_save.py"), "--db", db, "--id", "1", "--out", out],
                           capture_output=True, text=True)
        step("export_save runs", r.returncode == 0, r.stderr[-300:])
        save = json.load(open(out))
        outer = [e for e in save["ebx"] if e["name"] == "MapEditorAssets/Outer"][0]["partition"]
        nested = outer["$instances"][1]["$fields"]["Blueprint"]["$value"]["$partitionGuid"]
        want_inner = str(uuid.uuid5(NS, "blueprint:" + INNER_PART))
        step("nested asset reference rewritten to Inner's baked guid", nested == want_inner, nested)

        if not os.path.isdir(args.generator):
            print("  SKIP generator checks (no %s)" % args.generator)
            return 1 if failed else 0
        sys.path.insert(0, args.generator)
        cwd = os.getcwd()
        os.chdir(args.generator)   # ebx_json reads its templates relative to the generator
        try:
            import ebx_json  # noqa: E402
            overrides, bp_wide = ebx_json.build_override_partitions(save, "MP_001")
            step("both assets are blueprint-wide partitions", OUTER_BP.lower() in bp_wide and INNER_BP.lower() in bp_wide,
                 sorted(bp_wide))
            o_guid, _, o_part = bp_wide[OUTER_BP.lower()]
            step("Outer baked under uuid5(blueprint:<editor partition>)", o_guid == str(uuid.uuid5(NS, "blueprint:" + OUTER_PART)))
            rod = o_part["Instances"][OUTER_ROD.lower()]
            step("Outer's member ROD -> Inner's baked partition", rod["Blueprint"]["PartitionGuid"] == want_inner and
                 rod["Blueprint"]["InstanceGuid"].upper() == INNER_BP, rod["Blueprint"])
            bp = o_part["Instances"][OUTER_BP.lower()]
            step("internal member reference resolves in-partition", bp["Objects"][0]["PartitionGuid"] == o_guid and
                 not ebx_json.ebx_to_rime.dangling_references(o_part), bp["Objects"])
            i_part = bp_wide[INNER_BP.lower()][2]
            i_rod = i_part["Instances"][INNER_ROD.lower()]
            step("Inner's stock reference stays external (LoadingPallet)", i_rod["Blueprint"]["PartitionGuid"].upper() == PALLET[0])
            ebx, _ = ebx_json.process_save_file(save, "Test", {}, overrides, bp_wide)
            rods = [i for i in ebx["Instances"].values() if i.get("$type") == "ReferenceObjectData"
                    and isinstance(i.get("Blueprint"), dict) and i["Blueprint"].get("InstanceGuid", "").upper() == OUTER_BP]
            step("placed instance's ROD repointed at Outer's baked partition", len(rods) == 1 and rods[0]["Blueprint"]["PartitionGuid"] == o_guid,
                 rods[0]["Blueprint"] if rods else None)
            swd = ebx["Instances"][ebx["PrimaryInstanceGuid"]]
            rc = ebx["Instances"][swd["RegistryContainer"]["InstanceGuid"]]
            step("Outer registered in the BlueprintRegistry", any(e["PartitionGuid"] == o_guid for e in rc["BlueprintRegistry"]))
        finally:
            os.chdir(cwd)

    print("%d failed" % failed)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
