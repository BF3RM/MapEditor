#!/usr/bin/env python3
"""Server-realm: duplicate an EDITED (unapplied) vehicle -- the client e2e duplicate_crash_e2e.py
killed the dedicated server this way on 2026-12-10 ("Your game has run out of memory", exit 8)
once its Duplicate actually ran. server_stress.py duplicates edited STATICS only, never a vehicle.

    --arm plain : spawn BMP2 -> edit gravity -> duplicate (spawn with the source's overrides)
    --arm layer : apply gravity to the blueprint first (a layer exists), then the same
    --arm spawn : like plain, but the "duplicate" is a plain spawn of the blueprint with NO
                  overrides (is it the overrides on the new spawn, or any spawn after an edit?)

Each arm is one boot's worth: a death ends it. Needs DEV_RCON_HARNESS on the staged copy.
"""
import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report, chain, fresh_guid  # noqa: E402

VEHICLE_BP = os.environ.get("ME_VEHICLE_BP", "Vehicles/BMP2/BMP2")
ORIGIN = (60.0, 120.0, 60.0)
GRAVITY = "components.1.vehicleConfig.gravityModifier"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--arm", choices=["plain", "layer", "spawn"], default="plain")
    ap.add_argument("--rounds", type=int, default=2)
    ap.add_argument("--same-spot", action="store_true",
                    help="put the duplicate at the SOURCE's transform, as the WebUI's Duplicate does")
    ap.add_argument("--no-edit", action="store_true", help="skip the gravity edit on the source")
    ap.add_argument("--serialize-stock", action="store_true",
                    help="before the duplicate, serialize the blueprint's STOCK partition (what the WebUI "
                         "inspector requests when the source is selected, as the editor's Duplicate does)")
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    bp = h.blueprint(VEHICLE_BP)
    n = 0
    start = h.status()

    if args.arm == "layer":
        p = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] - 20, ORIGIN[1], ORIGIN[2]), guid=p)
        h.wait_object(p)
        h.edit(p, chain(GRAVITY, "Float32", -4.0, 1.0))
        h.wait_override(p, "object." + GRAVITY)
        h.apply(p)
        time.sleep(3)
        if not h.check(rep, "alive after apply (layer exists)", 3.0):
            return rep.summary()

    made = [p] if args.arm == "layer" else []
    for r in range(args.rounds):
        a = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + r * 10, ORIGIN[1], ORIGIN[2]), guid=a)
        made.append(a)
        o = h.wait_object(a)
        if not rep.step("r%d spawn" % r, o is not None and o["entities"] > 0, "entities=%s" % (o and o["entities"])):
            return rep.summary()
        if not args.no_edit:
            h.edit(a, chain(GRAVITY, "Float32", -4.0 - r, 1.0))
            o = h.wait_override(a, "object." + GRAVITY, timeout=10)
            if not h.check(rep, "r%d alive after edit (clone=%s)" % (r, o.get("hasClone")), 4.0):
                return rep.summary()
        if args.serialize_stock:
            st = fresh_guid(n); n += 1
            made.append(st)
            h.spawn(bp, (ORIGIN[0] + r * 10, ORIGIN[1], ORIGIN[2] - 12), guid=st)
            h.wait_object(st)
            # serialize and duplicate back to back: the client sends the inspector's partition
            # request in the same second as the paste
            ov0 = None if args.arm == "spawn" else (h.object(a).get("overrideFields") or {})
            part = h.serialize(st)    # no clone -> PartitionSerializer:SerializePartition(stock)
            d = fresh_guid(n); n += 1
            made.append(d)
            h.spawn(bp, (ORIGIN[0] + r * 10, ORIGIN[1], ORIGIN[2] + (0 if args.same_spot else 12)), guid=d, overrides=ov0)
            rep.step("r%d stock partition serialized" % r, bool(part.get("$instances")),
                     "instances=%d" % len(part.get("$instances", [])))
            if not h.check(rep, "r%d alive after serialize + duplicate back to back" % r, 6.0):
                return rep.summary()
            continue
        d = fresh_guid(n); n += 1
        made.append(d)
        ov = None if args.arm == "spawn" else (h.object(a).get("overrideFields") or {})
        dz = 0 if args.same_spot else 12
        h.spawn(bp, (ORIGIN[0] + r * 10, ORIGIN[1], ORIGIN[2] + dz), guid=d, overrides=ov)
        if not h.check(rep, "r%d alive after duplicate (overrides=%s)" % (r, sorted((ov or {}).keys())), 6.0):
            return rep.summary()
        od = h.wait_object(d)
        rep.step("r%d duplicate exists" % r, od is not None, "overrides=%s" % (od and od.get("overrides")))

    for g in made:
        h.delete(g)
    for g in made:
        h.wait_object(g, present=False)
    if not h.check(rep, "alive after delete", 4.0):
        return rep.summary()
    end = h.status()
    rep.step("no leaked custom objects", end["custom"] == start["custom"],
             "%d -> %d" % (start["custom"], end["custom"]))
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
