#!/usr/bin/env python3
"""Server-realm stress: spawn / move / edit / duplicate / delete, statics and vehicles, repeatedly.

Runs through the real command path (CommandActions via ServerTransactionManager) on a dedicated
server with no client, via the RCON harness. After every step the server unit is checked, so the
first step that kills the realm is named rather than "it crashed".

    python3 server_stress.py --instance ~/Games/VeniceUnleashed/mapeditor --port 47201 --rounds 5

Exit 0 = every step passed and the server is alive at the end, 1 = a step failed, 2 = setup.
"""
import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report, chain, fresh_guid  # noqa: E402

STATIC_BP = os.environ.get("ME_STATIC_BP", "Objects/LoadingPallet_01/LoadingPallet_01")
VEHICLE_BP = os.environ.get("ME_VEHICLE_BP", "Vehicles/BMP2/BMP2")
ORIGIN = (0.0, 120.0, 0.0)   # high above MP_001's centre: nothing to collide with, nothing to hit


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--rounds", type=int, default=5)
    ap.add_argument("--no-vehicles", action="store_true")
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    n = 0

    def alive(tag):
        ok = h.settle(1.5)
        errs = h.errors(clear=True)
        new = errs.get("recent") or []
        detail = "" if not new else ("errors: " + " | ".join(e[:90] for e in new[-3:]))
        return rep.step(tag, ok, detail if ok else "SERVER DIED")

    st = h.status()
    print("start:", st, flush=True)
    static_bp = h.blueprint(STATIC_BP)
    print("static:", static_bp, flush=True)

    # ---- statics -----------------------------------------------------------------------------
    for r in range(args.rounds):
        a = fresh_guid(n); n += 1
        h.spawn(static_bp, (ORIGIN[0] + r * 4, ORIGIN[1], ORIGIN[2]), guid=a)
        o = h.wait_object(a)
        if not rep.step("static %d spawn" % r, o is not None and o["entities"] > 0, "entities=%s" % (o and o["entities"])):
            return rep.summary()

        h.move(a, (ORIGIN[0] + r * 4, ORIGIN[1] + 2, ORIGIN[2] + 3))
        time.sleep(0.5)
        o = h.object(a)
        rep.step("static %d move" % r, abs(o["transform"]["trans"]["y"] - (ORIGIN[1] + 2)) < 0.01, "y=%s" % o["transform"]["trans"]["y"])

        # an EBX edit on the per-instance clone, then the clone respawn it schedules
        h.edit(a, chain("excludeFromNearbyObjectDestruction", "Boolean", True, False))
        try:
            o = h.wait_override(a, "object.excludeFromNearbyObjectDestruction", timeout=10)
            rep.step("static %d edit recorded" % r, True, "overrides=%s clone=%s" % (o["overrides"], o["hasClone"]))
        except TimeoutError as e:
            rep.step("static %d edit recorded" % r, False, str(e)[:120])
        if not alive("static %d alive after edit+respawn" % r):
            return rep.summary()
        o = h.object(a)
        rep.step("static %d entities after respawn" % r, o.get("found") and o["entities"] > 0, "entities=%s" % o.get("entities"))

        # duplicate = spawn the same blueprint with the same overrides under a new guid
        b = fresh_guid(n); n += 1
        h.spawn(static_bp, (ORIGIN[0] + r * 4, ORIGIN[1], ORIGIN[2] + 6), guid=b, overrides=o.get("overrideFields") or {})
        ob = h.wait_object(b)
        rep.step("static %d duplicate" % r, ob is not None and ob["entities"] > 0, "entities=%s overrides=%s" % (ob and ob["entities"], ob and ob["overrides"]))
        if not alive("static %d alive after duplicate" % r):
            return rep.summary()

        h.delete(a); h.delete(b)
        ga = h.wait_object(a, present=False); gb = h.wait_object(b, present=False)
        rep.step("static %d delete both" % r, ga is not None and gb is not None)
        if not alive("static %d alive after delete" % r):
            return rep.summary()

    # ---- vehicles ----------------------------------------------------------------------------
    if not args.no_vehicles:
        veh_bp = h.blueprint(VEHICLE_BP)
        print("vehicle:", veh_bp, flush=True)
        for r in range(args.rounds):
            v = fresh_guid(n); n += 1
            h.spawn(veh_bp, (ORIGIN[0] + 30 + r * 8, ORIGIN[1], ORIGIN[2]), guid=v)
            o = h.wait_object(v)
            if not rep.step("vehicle %d spawn" % r, o is not None and o["entities"] > 0, "entities=%s types=%s" % (o and o["entities"], o and o.get("entityTypes", [])[:3])):
                return rep.summary()
            if not alive("vehicle %d alive after spawn" % r):
                return rep.summary()

            h.edit(v, chain("components.1.vehicleConfig.gravityModifier", "Float32", 2.0 + r, 1.0))
            try:
                o = h.wait_override(v, "object.components.1.vehicleConfig.gravityModifier", timeout=10)
                rep.step("vehicle %d edit recorded" % r, True, "clone=%s" % o["hasClone"])
            except TimeoutError as e:
                rep.step("vehicle %d edit recorded" % r, False, str(e)[:120])
            if not alive("vehicle %d alive after edit" % r):
                return rep.summary()

            # a second vehicle from the same blueprint while the first carries an edit
            w = fresh_guid(n); n += 1
            h.spawn(veh_bp, (ORIGIN[0] + 30 + r * 8, ORIGIN[1], ORIGIN[2] + 12), guid=w)
            ow = h.wait_object(w)
            rep.step("vehicle %d second spawn" % r, ow is not None and ow["entities"] > 0, "entities=%s" % (ow and ow["entities"]))
            if not alive("vehicle %d alive after second spawn" % r):
                return rep.summary()

            h.delete(v); h.delete(w)
            gv = h.wait_object(v, present=False); gw = h.wait_object(w, present=False)
            rep.step("vehicle %d despawn both" % r, gv is not None and gw is not None)
            if not alive("vehicle %d alive after despawn" % r):
                return rep.summary()

    end = h.status()
    print("end:", end, flush=True)
    rep.step("no leaked custom objects", end["custom"] == st["custom"], "custom %d -> %d" % (st["custom"], end["custom"]))
    rep.step("no leaked clones", end["clones"] == st["clones"], "clones %d -> %d" % (st["clones"], end["clones"]))
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
