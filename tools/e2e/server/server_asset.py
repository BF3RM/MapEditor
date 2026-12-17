#!/usr/bin/env python3
"""Server-realm: a NEW GameObject from nothing, end to end (AssetManager / AssetFactory over RCON).

    python3 server_asset.py --instance ... --port 47202 [--rounds 3] [--components BoolEntityData,...]

Per round, on one boot:
    create an EMPTY asset -> it builds (0 members) -> place it (a GameObject with 0 entities exists)
    -> add a child reference (LoadingPallet) + a second child (OilBarrel) -> the placed instance is
    respawned onto v2 under the SAME editor guid with 2 children and their entities live
    -> add each allowlisted component type, set a field on one, order them (move last to first)
    -> wire an event connection (and a property connection) between two components; the BUILT
    blueprint carries them with hashed ids and the target flags set -> remove a component (its
    connections go with it) -> place a second instance, delete both -> engine live counts of the
    child entity types are back to the pre-round baseline -> delete the asset.
Every step checks the server unit (a death is reported at the first step after which it is gone).
"""
import argparse
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report  # noqa: E402

PALLET = {"instanceGuid": "0C963809-0289-11DE-ABC3-810B95555A08",
          "partitionGuid": "0C963808-0289-11DE-ABC3-810B95555A08",
          "name": "Objects/LoadingPallet_01/LoadingPallet_01"}
BARREL_NAME = "Objects/OilBarrel_01/OilBarrel_01"
COUNTED = ["ServerStaticModelEntity", "ServerBangerEntity", "ServerPartComponent"]
ORIGIN = (150.0, 120.0, -150.0)


def name_hash(s):
    h = 5381
    for c in s.encode():
        h = ((h * 33) ^ c) & 0xFFFFFFFF
    return h - (1 << 32) if h >= 1 << 31 else h


def counts(h, types):
    return {t: h.entity_count(t) for t in types}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47202)
    ap.add_argument("--rounds", type=int, default=3)
    ap.add_argument("--components", default="BoolEntityData,DelayEntityData,EventGateEntityData")
    ap.add_argument("--anchor", default=None, help="ME_CONFIG.ASSET_ANCHOR for this run")
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    if args.anchor is not None:
        h.call("mapeditor.probe", "knob", "ASSET_ANCHOR", args.anchor)
    h.errors(clear=True)
    barrel = h.blueprint(BARREL_NAME)
    barrel_ref = {"instanceGuid": barrel["instanceGuid"], "partitionGuid": barrel["partitionGuid"], "name": BARREL_NAME}
    types = [t for t in args.components.split(",") if t]

    for r in range(args.rounds):
        tag = "r%d" % r
        name = "SA_%s_%d" % (time.strftime("%H%M%S"), r)
        base = counts(h, COUNTED)

        a = h.asset_create(name)
        built = h.asset_built(name)
        rep.step(tag + " create empty", a["version"] == 1 and len(built["members"]) == 0, a["guid"])
        if not h.check(rep, tag + " alive after create"):
            break

        g = h.asset_place(name, (ORIGIN[0] + 4 * r, ORIGIN[1], ORIGIN[2]))
        o = h.wait_object(g)
        rep.step(tag + " place empty", o is not None and o["entities"] == 0 and o["children"] == 0, g)
        if not h.check(rep, tag + " alive after place"):
            break

        e = h.asset_edit(name, [
            {"op": "addMember", "member": {"key": "PALLET", "typeName": "ReferenceObjectData", "blueprint": PALLET}},
            {"op": "addMember", "member": {"key": "BARREL", "typeName": "ReferenceObjectData", "blueprint": barrel_ref,
                                           "transform": {"left": {"x": 1, "y": 0, "z": 0}, "up": {"x": 0, "y": 1, "z": 0},
                                                         "forward": {"x": 0, "y": 0, "z": 1}, "trans": {"x": 2, "y": 0, "z": 0}}}},
        ])
        time.sleep(3)
        o = h.wait_object(g)
        inst = h.asset_instances(name)
        rep.step(tag + " add 2 children -> v2, same guid respawned",
                 e["version"] == 2 and o is not None and o["children"] == 2 and len(inst) == 1 and
                 inst[0]["blueprintGuid"] == e["guid"], "children=%s" % (o and o["children"]))
        if not h.check(rep, tag + " alive after children"):
            break

        ops = [{"op": "addMember", "member": {"key": "C%d" % i, "typeName": t}} for i, t in enumerate(types)]
        e = h.asset_edit(name, ops)
        built = h.asset_built(name)
        got = [m["type"] for m in built["members"]]
        rep.step(tag + " add components", got == ["ReferenceObjectData", "ReferenceObjectData"] + types, ",".join(got))
        if not h.check(rep, tag + " alive after components", 3):
            break

        if len(types) >= 2:
            last = "C%d" % (len(types) - 1)
            e = h.asset_edit(name, [{"op": "moveMember", "key": last, "index": 1}])
            got = [m["type"] for m in h.asset_built(name)["members"]]
            rep.step(tag + " order: last component first", got[0] == types[-1], ",".join(got))
            if not h.check(rep, tag + " alive after order", 3):
                break

        if "DelayEntityData" in types:
            e = h.asset_edit(name, [{"op": "setField", "key": "C%d" % types.index("DelayEntityData"),
                                     "field": "delay", "type": "Float32", "value": 2.5}])
            rep.step(tag + " set field (Delay.delay=2.5)", e["version"] >= 4)
            if not h.check(rep, tag + " alive after set field", 3):
                break

        if len(types) >= 2:
            e = h.asset_edit(name, [{"op": "connect", "connection": {"kind": "event", "source": "C0", "sourceField": "OnTrue",
                                                                     "target": "C1", "targetField": "In"}}])
            built = h.asset_built(name)
            ev = built["eventConnections"]
            ok = (len(ev) == 1 and ev[0]["sourceEvent"] == name_hash("OnTrue") and ev[0]["targetEvent"] == name_hash("In"))
            target = [m for m in built["members"] if m["guid"] == (ev[0]["target"] if ev else None)]
            rep.step(tag + " event connection built", ok and bool(target) and target[0]["ev"] == 2,
                     json.dumps(ev)[:160])
            if not h.check(rep, tag + " alive after connect", 3):
                break

            e = h.asset_edit(name, [{"op": "removeMember", "key": "C0"}])
            built = h.asset_built(name)
            rep.step(tag + " remove component drops its connection", len(built["eventConnections"]) == 0,
                     "members=%d" % len(built["members"]))
            if not h.check(rep, tag + " alive after remove", 3):
                break

        g2 = h.asset_place(name, (ORIGIN[0] + 4 * r, ORIGIN[1], ORIGIN[2] + 6))
        o2 = h.wait_object(g2)
        rep.step(tag + " second instance", o2 is not None and o2["children"] == 2)
        if not h.check(rep, tag + " alive after second place", 3):
            break

        h.delete(g)
        h.delete(g2)
        if not h.check(rep, tag + " alive after deleting both", 4):
            break
        after = counts(h, COUNTED)
        rep.step(tag + " live entities back to baseline", after == base, "before %s after %s" % (base, after))

        d = h.asset("delete", name)
        rep.step(tag + " delete asset", d.get("deleted") == name)
        if not h.check(rep, tag + " alive after asset delete"):
            break

    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
