#!/usr/bin/env python3
"""Server-realm: delete a placed editor-authored asset whose members are child references (one arm per run).

    python3 server_asset_delete.py --instance ... --port 47202 [--rounds 3] [--knob ASSET_ANCHOR=partition ...]
                                   [--control]   # the same cycle on a STOCK SpatialPrefab instead

Measured 2026-12-11: an asset with two stock RODs (LoadingPallet, OilBarrel) spawns both children,
and DELETING the instance killed the server 2 of 2 (exit 0, +seh execute fault eip=0), while a stock
SpatialPrefab with children (OfficeDesk_01_prefab) survived the same spawn + delete 2 of 2.

Each --knob NAME=VALUE is set with `mapeditor.probe knob` before the first round, so one arm = one boot.
Per round: (create the asset once) -> place -> children live -> delete -> settle -> alive?
Exit 0 alive through every round, 1 a non-fatal step failed, 4 the server died (the step is named).
"""
import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report  # noqa: E402

PALLET = "Objects/LoadingPallet_01/LoadingPallet_01"
BARREL = "Objects/OilBarrel_01/OilBarrel_01"
STOCK_PREFAB = "Objects/OfficeDesk_01/OfficeDesk_01_prefab"
ORIGIN = (160.0, 120.0, -140.0)


def ref(h, name):
    bp = h.blueprint(name)
    return {"instanceGuid": bp["instanceGuid"], "partitionGuid": bp["partitionGuid"], "name": name}


def knob_value(v):
    if v in ("true", "false"):
        return v
    return v


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47202)
    ap.add_argument("--rounds", type=int, default=3)
    ap.add_argument("--knob", action="append", default=[], help="NAME=VALUE, set before round 1")
    ap.add_argument("--control", action="store_true", help="stock SpatialPrefab instead of an asset")
    ap.add_argument("--control-bp", default=STOCK_PREFAB, help="the stock blueprint --control spawns")
    ap.add_argument("--members", default="pallet,barrel", help="comma list of pallet|barrel")
    ap.add_argument("--count", default="", help="comma list of entity types whose live count must return "
                    "to its pre-place value after each delete (a leak check: 'left to its owner' must mean freed)")
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    for k in args.knob:
        name, _, value = k.partition("=")
        r = h.raw("mapeditor.probe", "knob", name, knob_value(value))
        rep.step("knob %s=%s" % (name, value), r and r[0] == "OK", " ".join(r or [])[:120])
    h.errors(clear=True)

    asset = None
    if not args.control:
        asset = "delbisect_%d" % (int(time.time()) % 100000)
        refs = {"pallet": ref(h, PALLET), "barrel": ref(h, BARREL)}
        members = []
        for i, m in enumerate(args.members.split(",")):
            members.append({"key": "%s%d" % (m, i), "type": "ReferenceObjectData", "blueprint": refs[m],
                            "transform": {"trans": {"x": 0.0, "y": 0.0, "z": 2.0 * i}}})
        made = h.asset_create(asset, members, [])
        rep.step("create %s (%d members)" % (asset, len(members)), made is not None, str(made)[:100])
    stock = None if asset else h.blueprint(args.control_bp)

    counted = [t for t in args.count.split(",") if t]

    def counts():
        return {t: h.entity_count(t) for t in counted}

    for r in range(1, args.rounds + 1):
        before = counts()
        pos = (ORIGIN[0] + 4.0 * r, ORIGIN[1], ORIGIN[2])
        if asset:
            guid = h.asset_place(asset, pos)
        else:
            guid = h.spawn(stock, pos)
        present = h.wait_object(guid, True)
        obj = h.object(guid) if present else {}
        n = obj.get("children") if isinstance(obj, dict) else None
        rep.step("r%d place" % r, present, "children=%s entities=%s" % (n, obj.get("entities") if isinstance(obj, dict) else None))
        if not h.check(rep, "r%d alive after place" % r):
            return 4
        placed = counts()
        h.delete(guid)
        gone = h.wait_object(guid, False)
        rep.step("r%d delete" % r, gone)
        if not h.check(rep, "r%d alive after delete" % r, seconds=4.0):
            return 4
        if counted:
            after = counts()
            rep.step("r%d freed (live count back to pre-place)" % r, after == before,
                     " ".join("%s %s->%s->%s" % (t, before[t], placed[t], after[t]) for t in counted))
    if asset:
        try:
            h.asset("delete", asset)
        except Exception as e:  # an asset with a dangling instance refuses; not the measurement
            rep.step("delete asset", False, str(e)[:120])
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
