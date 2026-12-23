#!/usr/bin/env python3
"""Server-realm: edit -> delete -> FULL GC -> edit again, on the same blueprint, in a loop.

The client-realm soak (tools/e2e/soak_e2e.py) killed the server with a 0x8d3a0000-byte allocation;
gdb on the server put it inside DataContainerExt:DeepCopy reading an array field
(DataContainerExt.lua:223) for GameObject:SetOverrides, i.e. while cloning the edited path of a
blueprint that an earlier, since-deleted object had also cloned. Hypothesis: the dropped clone was
freed by the Lua GC and left something the shared blueprint (or the next clone) still points at.
The client only made the GC run more often (serializing partitions allocates a lot). This forces the
collection with `mapeditor.probe gc`, so the question is answered without a client.

    --blueprint  default Vehicles/BMP2/BMP2 (the soak's), also try a static
    --rounds     default 8
    --no-gc      control: the same loop without the forced collection
"""
import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report, chain, fresh_guid  # noqa: E402

FIELDS = {
    "Vehicles/BMP2/BMP2": ("components.1.vehicleConfig.gravityModifier", "Float32", -2.0, 1.0),
    "Objects/LoadingPallet_01/LoadingPallet_01": ("excludeFromNearbyObjectDestruction", "Boolean", True, False),
}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--blueprint", default="Vehicles/BMP2/BMP2")
    ap.add_argument("--rounds", type=int, default=8)
    ap.add_argument("--no-gc", action="store_true")
    ap.add_argument("--watch", action="store_true", help="read the stock blueprint's arrays after every step")
    ap.add_argument("--no-edit", action="store_true", help="control: spawn + delete only, no field edit")
    ap.add_argument("--serialize", action="store_true",
                    help="serialize the edited object (its clone) after each edit, as the inspector does")
    ap.add_argument("--serialize-stock", action="store_true",
                    help="each round, BEFORE the edit: serialize the stock blueprint partition (what the "
                         "inspector requests), then a full GC")
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    bp = h.blueprint(args.blueprint)
    path, typ, val, old = FIELDS[args.blueprint]
    n = 0
    last = [None]

    def watch(tag):
        if not args.watch:
            return
        try:
            cur = h.call("mapeditor.probe", "bparrays", args.blueprint)
        except Exception as e:
            print("    WATCH %s: %s" % (tag, str(e)[:100]), flush=True)
            return
        if cur != last[0]:
            print("    WATCH %s CHANGED: %s" % (tag, cur), flush=True)
            last[0] = cur

    watch("start")
    for r in range(args.rounds):
        g = fresh_guid(n); n += 1
        h.spawn(bp, (20.0 + 10 * (r % 5), 120.0, 40.0), guid=g)
        if h.wait_object(g) is None:
            rep.step("r%d spawn" % r, False); return rep.summary()
        watch("r%d spawn" % r)
        if args.serialize_stock:
            st = fresh_guid(1000 + r)
            h.spawn(bp, (20.0 + 10 * (r % 5), 120.0, 60.0), guid=st)
            h.wait_object(st)
            try:
                part = h.serialize(st)
                rep.step("r%d stock partition serialized" % r, True, "instances=%d" % len(part.get("$instances", [])))
                h.call("mapeditor.probe", "gc")
            except Exception as e:
                rep.step("r%d stock partition serialized" % r, False, str(e)[:120])
            if not h.check(rep, "r%d alive after stock serialize + GC" % r, 2.0):
                return rep.summary()
            h.delete(st)
        if not args.no_edit:
            h.edit(g, chain(path, typ, val - 0.1 * r if typ == "Float32" else val, old))
            try:
                h.wait_override(g, "object." + path, timeout=10)
            except TimeoutError as e:
                rep.step("r%d edit recorded" % r, False, str(e)[:120])
            if not h.check(rep, "r%d alive after edit (clone)" % r, 2.0):
                return rep.summary()
            watch("r%d edit" % r)
        if args.serialize:
            try:
                part = h.serialize(g)
                rep.step("r%d serialized the clone" % r, True, "instances=%d" % len(part.get("$instances", [])))
            except Exception as e:
                rep.step("r%d serialized the clone" % r, False, str(e)[:120])
            if not h.check(rep, "r%d alive after serialize" % r, 2.0):
                return rep.summary()
        h.delete(g)
        h.wait_object(g, present=False)
        if not h.check(rep, "r%d alive after delete" % r, 2.0):
            return rep.summary()
        watch("r%d delete" % r)
        if not args.no_gc:
            try:
                gc = h.call("mapeditor.probe", "gc")
                rep.step("r%d full GC" % r, True, "%s KB -> %s KB" % (gc.get("beforeKb"), gc.get("afterKb")))
            except Exception as e:
                rep.step("r%d full GC" % r, False, str(e)[:120])
            if not h.check(rep, "r%d alive after GC" % r, 2.0):
                return rep.summary()
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
