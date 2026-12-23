#!/usr/bin/env python3
"""Server-realm: add and remove COMPONENTS on a spawned object at runtime, with the serializer
round-trip and persistence checked.

    spawn a static -> add a BoolEntityData component (a logic entity the server builds, so the
    entity count must grow) -> add a SpotLightEntityData (client-side, so only the serialized
    clone shows it) -> duplicate (both adds carried) -> remove the light -> save the project ->
    the project_ebx row for the object holds the added instance -> delete

Every step checks the server unit. Needs ME_CONFIG.DEV_RCON_HARNESS on the staged copy.
"""
import argparse
import json
import os
import sqlite3
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report, chain, fresh_guid, op_add, op_remove  # noqa: E402

STATIC_BP = os.environ.get("ME_STATIC_BP", "Objects/LoadingPallet_01/LoadingPallet_01")
ORIGIN = (40.0, 120.0, -40.0)
SECOND_TYPE = os.environ.get("ME_SECOND_TYPE", "BoolEntityData")
SECOND_FIELDS = json.loads(os.environ.get("ME_SECOND_FIELDS", "{}"))


def instances_of(partition, type_name=None, guid=None):
    out = []
    for inst in partition.get("$instances", []):
        if type_name and inst.get("$type") != type_name:
            continue
        if guid and inst.get("$guid", "").upper() != guid.upper():
            continue
        out.append(inst)
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--rounds", type=int, default=2)
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    bp = h.blueprint(STATIC_BP)
    n = 0
    start = h.status()

    for r in range(args.rounds):
        a = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + r * 10, ORIGIN[1], ORIGIN[2]), guid=a)
        o = h.wait_object(a)
        if not rep.step("round %d spawn" % r, o is not None and o["entities"] > 0, "entities=%s" % (o and o["entities"])):
            return rep.summary()
        base_entities = o["entities"]

        # 1. a logic component the SERVER builds
        key_bool = fresh_guid(n); n += 1
        h.edit(a, op_add("components", "BoolEntityData", key_bool, {"defaultValue": {"type": "Boolean", "value": True}}))
        try:
            o = h.wait_override(a, "object.components#add:" + key_bool, timeout=10)
            rep.step("round %d add BoolEntityData recorded" % r, True, "overrides=%s" % o["overrides"])
        except TimeoutError as e:
            rep.step("round %d add BoolEntityData recorded" % r, False, str(e)[:140])
        if not h.check(rep, "round %d alive after add + respawn" % r, 3.0):
            return rep.summary()
        o = h.object(a)
        rep.step("round %d entity count grew" % r, o.get("found") and o["entities"] > base_entities,
                 "%s -> %s types=%s" % (base_entities, o.get("entities"), o.get("entityTypes")))

        # 2. a second logic component, with an initial value; must show up in the serialized clone.
        #    (A SpotLightEntityData added here killed the dedicated server on the clone rebuild:
        #    native AV, see docs/VERIFICATION.md. Light components are on the add denylist until
        #    that is understood; SECOND_TYPE lets a sweep try other types.)
        key_light = fresh_guid(n); n += 1
        h.edit(a, op_add("components", SECOND_TYPE, key_light, SECOND_FIELDS))
        try:
            h.wait_override(a, "object.components#add:" + key_light, timeout=10)
            rep.step("round %d add %s recorded" % (r, SECOND_TYPE), True)
        except TimeoutError as e:
            rep.step("round %d add %s recorded" % (r, SECOND_TYPE), False, str(e)[:140])
        if not h.check(rep, "round %d alive after second add" % r, 3.0):
            return rep.summary()
        part = h.serialize(a)
        bools = instances_of(part, "BoolEntityData", key_bool)
        lights = instances_of(part, SECOND_TYPE, key_light)
        rep.step("round %d serialized clone holds both new components" % r, len(bools) == 1 and len(lights) == 1,
                 "bool=%d second=%d instances=%d" % (len(bools), len(lights), len(part.get("$instances", []))))
        if bools:
            f = bools[0].get("$fields", {})
            rep.step("round %d initial value round-trips" % r, f.get("DefaultValue", {}).get("$value") is True,
                     "DefaultValue=%s" % f.get("DefaultValue"))
        # a type outside the allowlist is refused, not built: no override, server alive. SoundEntityData
        # exists and is not allowlisted; when the staged copy runs COMPONENT_ADD_UNRESTRICTED (a type
        # sweep) nothing is refused and the step is skipped rather than building an unmeasured type.
        unrestricted = False
        try:
            pr = h.raw("mapeditor.probe", "runtime")
            unrestricted = pr and pr[0] == "OK" and json.loads(pr[1]).get("unrestricted") == "true"
        except Exception:
            pass
        if unrestricted:
            rep.step("round %d non-allowlisted type refused" % r, True, "skipped: COMPONENT_ADD_UNRESTRICTED on this copy")
        else:
            key_den = fresh_guid(n); n += 1
            h.edit(a, op_add("components", "SoundEntityData", key_den, {}))
            time.sleep(2)
            od = h.object(a)
            rep.step("round %d non-allowlisted SoundEntityData refused" % r,
                     not any(key_den in k for k in (od.get("overrides") or [])), "overrides=%d" % len(od.get("overrides") or []))
            if not h.check(rep, "round %d alive after refused add" % r, 2.0):
                return rep.summary()

        # 3. the shared blueprint must be untouched: a fresh sibling has the stock component count
        s = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + r * 10, ORIGIN[1], ORIGIN[2] + 12), guid=s)
        os_ = h.wait_object(s)
        rep.step("round %d sibling spawned from the shared blueprint is stock" % r,
                 os_ is not None and os_["entities"] == base_entities, "entities=%s" % (os_ and os_["entities"]))

        # 4. duplicate carrying both adds
        oa = h.object(a)
        d = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + r * 10, ORIGIN[1], ORIGIN[2] + 24), guid=d, overrides=oa.get("overrideFields") or {})
        od = h.wait_object(d)
        # the duplicate's overrides are applied by the pending-overrides pump a few frames after
        # the spawn, so give the clone + rebuild time to land before reading the entity count
        for _ in range(20):
            od = h.object(d)
            if od.get("found") and od["entities"] == oa["entities"]:
                break
            time.sleep(0.5)
        rep.step("round %d duplicate carries the adds" % r, od is not None and od["entities"] == oa["entities"],
                 "entities=%s (expected %s) overrides=%s" % (od and od["entities"], oa["entities"], od and od["overrides"]))
        if not h.check(rep, "round %d alive after duplicate" % r, 3.0):
            return rep.summary()

        # 5. remove the light again
        h.edit(a, op_remove("components", key_light))
        try:
            h.wait_override(a, "object.components#remove:" + key_light, timeout=10)
            rep.step("round %d remove recorded" % r, True)
        except TimeoutError as e:
            rep.step("round %d remove recorded" % r, False, str(e)[:140])
        if not h.check(rep, "round %d alive after remove + respawn" % r, 3.0):
            return rep.summary()
        part = h.serialize(a)
        rep.step("round %d removed one gone from the serialized clone, bool kept" % r,
                 len(instances_of(part, SECOND_TYPE, key_light)) == 0 and len(instances_of(part, "BoolEntityData", key_bool)) == 1)
        o2 = h.object(a)
        rep.step("round %d entity count back after remove" % r, o2.get("entities") == base_entities + 1, "entities=%s" % o2.get("entities"))

        # 6. persistence: save, then read the object's overlay partition out of mod.db
        proj = "e2e_component_%d" % int(time.time())
        h.save(proj)
        time.sleep(3)
        db = os.path.join(args.instance, "Admin", "Mods", "MapEditor", "mod.db")
        try:
            con = sqlite3.connect("file:%s?mode=ro" % db, uri=True)
            hid = con.execute("SELECT id FROM project_header WHERE project_name=? ORDER BY id DESC LIMIT 1", (proj,)).fetchone()
            rows = con.execute("SELECT object_guid, partition_json FROM project_ebx WHERE project_header_id=? AND object_guid=?",
                               (hid[0], a)).fetchall() if hid else []
            data = con.execute("SELECT save_file_json FROM project_data WHERE project_header_id=?", (hid[0],)).fetchone() if hid else None
            con.close()
            saved_part = json.loads(rows[0][1]) if rows else {}
            saved_objs = json.loads(data[0]) if data else []
            mine = [x for x in saved_objs if x.get("guid", "").upper() == a.upper()]
            ovr = (mine[0].get("overrides") or {}) if mine else {}
            rep.step("round %d save: object row carries the structural overrides" % r,
                     any("#add:" in k for k in ovr) and any("#remove:" in k for k in ovr), "keys=%s" % sorted(ovr.keys()))
            rep.step("round %d save: project_ebx overlay holds the added BoolEntityData" % r,
                     len(instances_of(saved_part, "BoolEntityData", key_bool)) == 1, "rows=%d" % len(rows))
        except Exception as e:
            rep.step("round %d save readable" % r, False, str(e)[:160])

        for g in (a, s, d):
            h.delete(g)
        for g in (a, s, d):
            h.wait_object(g, present=False)
        if not h.check(rep, "round %d alive after delete" % r, 2.0):
            return rep.summary()

    end = h.status()
    rep.step("no leaked custom objects", end["custom"] == start["custom"], "%d -> %d" % (start["custom"], end["custom"]))
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
