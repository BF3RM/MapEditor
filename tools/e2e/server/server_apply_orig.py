#!/usr/bin/env python3
"""The EXACT first apply sequence that killed the server once (2026-12-09 03:41, round 1 of 2):
top-level exitAllowed + nested gravity edits -> Apply (exitAllowed refused, kept per instance) ->
spawn after apply -> edit -> duplicate with both overrides -> edit duplicate -> delete all ->
spawn D -> UndoApply(D) (fails: applier gone) -> Revert(D) -> delete D; repeat.

Kept verbatim as a reproduction attempt; server_apply.py is the maintained scenario.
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
    ap.add_argument("--rounds", type=int, default=3)
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    n = 0

    def alive(tag):
        return h.check(rep, tag, 2.0)

    bp = h.blueprint(VEHICLE_BP)
    for r in range(args.rounds):
        a = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + r * 20, ORIGIN[1], ORIGIN[2]), guid=a)
        if not rep.step("round %d spawn A" % r, h.wait_object(a) is not None):
            return rep.summary()
        h.edit(a, chain("exitAllowed", "Boolean", False, True))
        h.edit(a, chain(GRAVITY, "Float32", -2.5, 1.0))
        time.sleep(3)
        if not alive("round %d alive after edits" % r):
            return rep.summary()
        h.apply(a)
        time.sleep(3)
        if not alive("round %d alive after apply" % r):
            return rep.summary()
        b = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + r * 20, ORIGIN[1], ORIGIN[2] + 15), guid=b)
        rep.step("round %d spawn B after apply" % r, h.wait_object(b) is not None)
        if not alive("round %d alive after spawn-after-apply" % r):
            return rep.summary()
        h.edit(a, chain(GRAVITY, "Float32", -4.0, -2.5))
        time.sleep(2)
        oa = h.object(a)
        c = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + r * 20, ORIGIN[1], ORIGIN[2] + 30), guid=c, overrides=oa.get("overrideFields") or {})
        oc = h.wait_object(c)
        rep.step("round %d duplicate modified A -> C" % r, oc is not None, "overrides=%s" % (oc and oc["overrides"]))
        if not alive("round %d alive after duplicate" % r):
            return rep.summary()
        h.edit(c, chain(GRAVITY, "Float32", 3.0, -4.0))
        time.sleep(2)
        if not alive("round %d alive after editing the duplicate" % r):
            return rep.summary()
        h.delete(a); h.wait_object(a, present=False)
        if not alive("round %d alive after deleting A" % r):
            return rep.summary()
        h.delete(b); h.delete(c)
        h.wait_object(b, present=False); h.wait_object(c, present=False)
        if not alive("round %d alive after deleting B and C" % r):
            return rep.summary()
        d = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + r * 20, ORIGIN[1], ORIGIN[2] + 45), guid=d)
        rep.step("round %d spawn D" % r, h.wait_object(d) is not None)
        h.cmd({"type": "UndoApplyBlueprintOverridesCommand", "sender": "harness", "gameObjectTransferData": {"guid": d}})
        time.sleep(2)
        if not alive("round %d alive after undo-apply" % r):
            return rep.summary()
        h.cmd({"type": "RevertBlueprintOverridesCommand", "sender": "harness", "gameObjectTransferData": {"guid": d}})
        time.sleep(2)
        if not alive("round %d alive after revert" % r):
            return rep.summary()
        h.delete(d); h.wait_object(d, present=False)
        if not alive("round %d alive after deleting D" % r):
            return rep.summary()
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
