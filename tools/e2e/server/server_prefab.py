#!/usr/bin/env python3
"""Server-realm: the editor prefab system end to end (PrefabManager over the RCON harness).

    spawn 2 statics + 1 vehicle in a formation, edit one -> save the selection as a prefab ->
    list/get it -> place an instance elsewhere (members keep their offsets, overrides, tags) ->
    move a member and Update (new version, new local transform) -> place again (reflects v2) ->
    Revert the first placement (fresh members at the definition) -> save the project (members carry
    the prefab tag) -> delete the prefab -> delete everything. Server checked after every step.
"""
import argparse
import json
import os
import sqlite3
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report, chain, fresh_guid  # noqa: E402

STATIC_BP = os.environ.get("ME_STATIC_BP", "Objects/LoadingPallet_01/LoadingPallet_01")
VEHICLE_BP = os.environ.get("ME_VEHICLE_BP", "Vehicles/BMP2/BMP2")
ORIGIN = (-40.0, 120.0, 100.0)
OFFSETS = [(0.0, 0.0, 0.0), (5.0, 0.0, 0.0), (0.0, 0.0, 9.0)]   # pivot, second static, vehicle


def pos_of(o):
    t = o["transform"]["trans"]
    return (t["x"], t["y"], t["z"])


def close(a, b, eps=0.05):
    return all(abs(x - y) < eps for x, y in zip(a, b))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--no-vehicle", action="store_true")
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    start = h.status()
    static_bp = h.blueprint(STATIC_BP)
    veh_bp = None if args.no_vehicle else h.blueprint(VEHICLE_BP)
    name = "e2e_prefab_%d" % int(time.time())
    n = 0

    # --- 1. a formation ----------------------------------------------------------------------
    members = []
    for i, off in enumerate(OFFSETS):
        bp = veh_bp if (i == 2 and veh_bp) else static_bp
        g = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + off[0], ORIGIN[1] + off[1], ORIGIN[2] + off[2]), guid=g)
        members.append(g)
    for g in members:
        if h.wait_object(g) is None:
            rep.step("formation spawned", False, g)
            return rep.summary()
    rep.step("formation spawned", True, "%d objects" % len(members))
    h.edit(members[1], chain("excludeFromNearbyObjectDestruction", "Boolean", True, False))
    h.wait_override(members[1], "object.excludeFromNearbyObjectDestruction")
    if not h.check(rep, "alive after formation + edit"):
        return rep.summary()

    # --- 2. save as prefab -------------------------------------------------------------------
    saved = h.prefab_save(name, members)
    rep.step("prefab saved", saved.get("version") == 1, "%s" % saved)
    inst0 = saved.get("instanceId")
    listed = [p for p in h.prefab_list() if p["name"] == name]
    rep.step("prefab listed", len(listed) == 1 and listed[0]["members"] == len(members), "%s" % listed)
    got = h.prefab_get(name)
    mem = got.get("data", {}).get("members", [])
    rep.step("definition: pivot local transform is identity, offsets relative",
             len(mem) == len(members) and close(tuple(mem[0]["localTransform"]["trans"].values()), (0, 0, 0))
             and close((mem[1]["localTransform"]["trans"]["x"], mem[1]["localTransform"]["trans"]["y"], mem[1]["localTransform"]["trans"]["z"]), OFFSETS[1]),
             "m1 local=%s" % (mem[1]["localTransform"]["trans"] if len(mem) > 1 else None))
    rep.step("definition carries the member override", bool(mem and mem[1].get("overrides")), "%s" % (mem[1].get("overrides") if len(mem) > 1 else None))
    src = h.object(members[0])
    rep.step("source objects tagged as instance", (src.get("found") and inst0 is not None), "instance=%s" % inst0)

    # --- 3. place elsewhere ------------------------------------------------------------------
    P = (ORIGIN[0] + 60, ORIGIN[1], ORIGIN[2])
    placed = h.prefab_place(name, P)
    inst1, guids1 = placed["instanceId"], placed["guids"]
    objs1 = [h.wait_object(g) for g in guids1]
    if not h.check(rep, "alive after place"):
        return rep.summary()
    rep.step("placed instance spawned every member", all(o is not None and o["entities"] > 0 for o in objs1), "%d" % len(objs1))
    rep.step("placed members keep their offsets",
             all(close(pos_of(o), (P[0] + off[0], P[1] + off[1], P[2] + off[2])) for o, off in zip(objs1, OFFSETS)),
             " ".join("%s" % (pos_of(o),) for o in objs1))
    rep.step("placed member carries the override", bool(objs1[1].get("overrides")), "%s" % objs1[1].get("overrides"))
    insts = {i["instanceId"]: i for i in h.prefab_instances(name)}
    rep.step("instances tracked by tag", inst1 in insts and len(insts[inst1]["members"]) == len(members)
             and all(m.get("version") == 1 for m in insts[inst1]["members"]), "%s" % sorted(insts.keys()))

    # --- 4. move a member, update the prefab -------------------------------------------------
    moved_to = (P[0] + 5, P[1] + 3, P[2] + 0)          # member 2 goes up by 3
    h.move(guids1[1], moved_to)
    time.sleep(1)
    upd = h.prefab_update(inst1)
    rep.step("update wrote version 2", upd.get("version") == 2, "%s" % upd)
    got2 = h.prefab_get(name)
    m2 = got2.get("data", {}).get("members", [])
    rep.step("v2 definition has the moved member's new local", len(m2) > 1 and close(
        (m2[1]["localTransform"]["trans"]["x"], m2[1]["localTransform"]["trans"]["y"], m2[1]["localTransform"]["trans"]["z"]), (5.0, 3.0, 0.0)),
        "%s" % (m2[1]["localTransform"]["trans"] if len(m2) > 1 else None))

    # --- 5. place again: reflects v2 --------------------------------------------------------
    Q = (ORIGIN[0] + 120, ORIGIN[1], ORIGIN[2])
    placed2 = h.prefab_place(name, Q)
    guids2 = placed2["guids"]
    objs2 = [h.wait_object(g) for g in guids2]
    if not h.check(rep, "alive after second place"):
        return rep.summary()
    rep.step("second placement uses v2", all(o is not None for o in objs2) and len(objs2) > 1 and close(pos_of(objs2[1]), (Q[0] + 5, Q[1] + 3, Q[2])),
             "%s" % ((pos_of(objs2[1]) if len(objs2) > 1 and objs2[1] else None),))

    # --- 6. revert the first placement to the definition -------------------------------------
    h.move(guids1[1], (P[0] + 5, P[1] + 20, P[2]))    # drift it away first
    time.sleep(1)
    rev = h.prefab_revert(inst1)
    time.sleep(3)
    for g in guids1:
        h.wait_object(g, present=False, timeout=15)
    if not h.check(rep, "alive after revert"):
        return rep.summary()
    insts = {i["instanceId"]: i for i in h.prefab_instances(name)}
    newm = insts.get(inst1, {}).get("members", [])
    rep.step("revert re-placed the instance under the same id with fresh objects",
             len(newm) == len(members) and all(m["guid"] not in guids1 for m in newm), "%d members" % len(newm))
    if len(newm) > 1:
        o = h.object(newm[1]["guid"])
        rep.step("reverted member is back at the definition", close(pos_of(o), (P[0] + 5, P[1] + 3, P[2])), "%s" % (pos_of(o),))

    # --- 7. project save carries the tag -----------------------------------------------------
    proj = "e2e_prefab_proj_%d" % int(time.time())
    h.save(proj)
    time.sleep(3)
    try:
        db = os.path.join(args.instance, "Admin", "Mods", "MapEditor", "mod.db")
        con = sqlite3.connect("file:%s?mode=ro" % db, uri=True)
        hid = con.execute("SELECT id FROM project_header WHERE project_name=? ORDER BY id DESC LIMIT 1", (proj,)).fetchone()
        data = con.execute("SELECT save_file_json FROM project_data WHERE project_header_id=?", (hid[0],)).fetchone()
        con.close()
        objs = json.loads(data[0])
        tagged = [o for o in objs if isinstance(o.get("prefab"), dict) and o["prefab"].get("name") == name]
        rep.step("project save carries prefab tags", len(tagged) >= 2 * len(members), "%d tagged of %d" % (len(tagged), len(objs)))
    except Exception as e:
        rep.step("project save readable", False, str(e)[:160])

    # --- 8. clean up -------------------------------------------------------------------------
    h.prefab_delete(name)
    rep.step("prefab deleted", not any(p["name"] == name for p in h.prefab_list()))
    for lst in (h.objects(),):
        for o in lst:
            if o["origin"] in (2, 3) and o["children"] >= 0:
                pass
    all_guids = members + [m["guid"] for i in h.prefab_instances(name) for m in i["members"]] + guids2
    for g in all_guids:
        h.delete(g)
    for g in all_guids:
        h.wait_object(g, present=False, timeout=15)
    if not h.check(rep, "alive after delete"):
        return rep.summary()
    end = h.status()
    rep.step("no leaked custom objects", end["custom"] == start["custom"], "%d -> %d" % (start["custom"], end["custom"]))
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
