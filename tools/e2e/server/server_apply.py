#!/usr/bin/env python3
"""Server-realm: the sequence that used to kill realms -- edit, Apply to Blueprint, spawn AFTER
the apply, duplicate the modified instance, delete the vehicle, undo the apply, revert.

Same shape as tools/e2e/stress_e2e.py but driven over RCON with no client, so it can be run on
every change in ~1 minute. Names the first step that killed the server.

    python3 server_apply.py --instance ~/Games/VeniceUnleashed/mapeditor --port 47201
"""
import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report, chain, fresh_guid  # noqa: E402

VEHICLE_BP = os.environ.get("ME_VEHICLE_BP", "Vehicles/BMP2/BMP2")
GRAVITY = "components.1.vehicleConfig.gravityModifier"
ORIGIN = (60.0, 120.0, 60.0)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--rounds", type=int, default=2)
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    n = 0

    def alive(tag):
        return h.check(rep, tag, 2.0)

    start = h.status()
    bp = h.blueprint(VEHICLE_BP)

    for r in range(args.rounds):
        a = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + r * 20, ORIGIN[1], ORIGIN[2]), guid=a)
        o = h.wait_object(a)
        if not rep.step("round %d spawn A" % r, o is not None and o["entities"] > 0):
            return rep.summary()

        # 1. a nested field. (A TOP-LEVEL field of the blueprint's root object, e.g. exitAllowed,
        #    is edited per instance fine but Apply refuses it by design: "refusing to replace the
        #    blueprint root object"; it stays an instance override.)
        h.edit(a, chain(GRAVITY, "Float32", -2.5, 1.0))
        try:
            o = h.wait_override(a, "object." + GRAVITY, timeout=10)
            rep.step("round %d edits recorded" % r, True, "overrides=%s" % o["overrides"])
        except TimeoutError as e:
            rep.step("round %d edits recorded" % r, False, str(e)[:140])
        if not alive("round %d alive after edits" % r):
            return rep.summary()

        # 2. apply to blueprint: instance overrides become the blueprint layer
        h.apply(a)
        time.sleep(3)
        o = h.object(a)
        bl = o.get("blueprintOverrides") or {}
        rep.step("round %d apply moved overrides to blueprint layer" % r,
                 not o.get("overrides") and len(bl) >= 1, "instance=%s blueprint=%s" % (o.get("overrides"), sorted(bl.keys()) if isinstance(bl, dict) else bl))
        if not alive("round %d alive after apply" % r):
            return rep.summary()

        # 3. spawn AFTER the apply (the historical server-killer)
        b = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + r * 20, ORIGIN[1], ORIGIN[2] + 15), guid=b)
        ob = h.wait_object(b)
        rep.step("round %d spawn B after apply" % r, ob is not None and ob["entities"] > 0, "entities=%s" % (ob and ob["entities"]))
        if not alive("round %d alive after spawn-after-apply" % r):
            return rep.summary()

        # 4. edit again, duplicate the modified instance (overrides copied), edit the copy
        h.edit(a, chain(GRAVITY, "Float32", -4.0, -2.5))
        time.sleep(2)
        oa = h.object(a)
        c = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + r * 20, ORIGIN[1], ORIGIN[2] + 30), guid=c, overrides=oa.get("overrideFields") or {})
        oc = h.wait_object(c)
        rep.step("round %d duplicate modified A -> C" % r, oc is not None and oc["entities"] > 0, "overrides=%s" % (oc and oc["overrides"]))
        if not alive("round %d alive after duplicate" % r):
            return rep.summary()
        h.edit(c, chain(GRAVITY, "Float32", 3.0, -4.0))
        time.sleep(2)
        if not alive("round %d alive after editing the duplicate" % r):
            return rep.summary()

        # 5. delete the edited vehicle, then the others
        h.delete(a)
        ga = h.wait_object(a, present=False)
        rep.step("round %d delete edited A" % r, ga is not None)
        if not alive("round %d alive after deleting A" % r):
            return rep.summary()
        h.delete(b); h.delete(c)
        h.wait_object(b, present=False); h.wait_object(c, present=False)
        if not alive("round %d alive after deleting B and C" % r):
            return rep.summary()

        # 6. spawn once more from the applied blueprint, then undo the apply and revert
        d = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + r * 20, ORIGIN[1], ORIGIN[2] + 45), guid=d)
        od = h.wait_object(d)
        rep.step("round %d spawn D from applied blueprint" % r, od is not None and od["entities"] > 0)
        h.cmd({"type": "RevertBlueprintOverridesCommand", "sender": "harness", "gameObjectTransferData": {"guid": d}})
        time.sleep(2)
        od = h.object(d)
        rep.step("round %d blueprint layer empty after revert" % r, not (od.get("blueprintOverrides") or {}), "blueprint=%s" % od.get("blueprintOverrides"))
        if not alive("round %d alive after revert" % r):
            return rep.summary()
        h.delete(d)
        h.wait_object(d, present=False)
        if not alive("round %d alive after deleting D" % r):
            return rep.summary()

    end = h.status()
    rep.step("no leaked custom objects", end["custom"] == start["custom"], "%d -> %d" % (start["custom"], end["custom"]))
    rep.step("no leaked clones", end["clones"] == start["clones"], "%d -> %d" % (start["clones"], end["clones"]))
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
