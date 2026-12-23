#!/usr/bin/env python3
"""Server-realm repro: is a TOP-LEVEL vehicle field (on the blueprint's root VehicleEntityData)
safe to edit per instance and to carry into a duplicate, repeatedly?

The first apply scenario died with a native AV (read 0xFF990010, vu.com+0x1F2497) on the second
round of: edit exitAllowed + gravity -> apply (exitAllowed refused, kept per instance) -> spawn ->
edit -> spawn a duplicate carrying both overrides. The same sequence without exitAllowed survived
three rounds. This isolates the top-level field.

    python3 server_topfield.py --instance ~/Games/VeniceUnleashed/mapeditor --port 47201 --field exitAllowed --rounds 6
"""
import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report, chain, fresh_guid  # noqa: E402

VEHICLE_BP = os.environ.get("ME_VEHICLE_BP", "Vehicles/BMP2/BMP2")
ORIGIN = (-60.0, 120.0, 60.0)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--field", default="exitAllowed")
    ap.add_argument("--type", default="Boolean")
    ap.add_argument("--value", default="false")
    ap.add_argument("--old", default="true")
    ap.add_argument("--rounds", type=int, default=6)
    ap.add_argument("--with-apply", action="store_true", help="also press Apply between the edit and the duplicate")
    args = ap.parse_args()

    def conv(v):
        if args.type == "Boolean":
            return v.lower() == "true"
        return float(v)

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    bp = h.blueprint(VEHICLE_BP)
    n = 0
    for r in range(args.rounds):
        a = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] - r * 20, ORIGIN[1], ORIGIN[2]), guid=a)
        if not rep.step("round %d spawn A" % r, h.wait_object(a) is not None):
            return rep.summary()
        h.edit(a, chain(args.field, args.type, conv(args.value), conv(args.old)))
        try:
            h.wait_override(a, "object." + args.field, timeout=10)
            rep.step("round %d edit %s recorded" % (r, args.field), True)
        except TimeoutError as e:
            rep.step("round %d edit %s recorded" % (r, args.field), False, str(e)[:120])
        if not h.check(rep, "round %d alive after edit" % r):
            return rep.summary()
        if args.with_apply:
            h.apply(a)
            time.sleep(2)
            if not h.check(rep, "round %d alive after apply" % r):
                return rep.summary()
        oa = h.object(a)
        c = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] - r * 20, ORIGIN[1], ORIGIN[2] + 15), guid=c, overrides=oa.get("overrideFields") or {})
        oc = h.wait_object(c)
        rep.step("round %d duplicate with override" % r, oc is not None and oc["entities"] > 0, "overrides=%s" % (oc and oc["overrides"]))
        if not h.check(rep, "round %d alive after duplicate" % r):
            return rep.summary()
        h.delete(a); h.delete(c)
        h.wait_object(a, present=False); h.wait_object(c, present=False)
        if not h.check(rep, "round %d alive after delete" % r):
            return rep.summary()
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
