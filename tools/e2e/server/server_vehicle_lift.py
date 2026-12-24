#!/usr/bin/env python3
"""Server-realm: does a wing added to a dirt bike make it fly? (vehicle parts, XP5_001)

    python3 server_vehicle_lift.py --instance ... --port 47201 [--lifts 18,400,4000] [--seconds 9]

Needs a level with the KLR650 and the AH1Z loaded (XP5_001 ConquestLarge0: dev_boot.sh --map).
A server-side bot (mapeditor.vehicle drive) holds full throttle on a fresh bike spawned on the same
spot each run, and the bike's height is sampled 4x a second. Runs, in order, in one boot:

    stock                       no parts (baseline)
    wing lift=L for each L      the AH1Z stub wing (WingComponentData + a copy of its WingPhysicsData
                                with lift L) and an AIM-9 mesh, added to the KLR650 chassis
    stock again                 parts cleared: the control that the runway itself is repeatable

Each run reports top speed and the height above the stock run at matched distance along the runway
(dz bins), so "lift" is a height difference at the same place, not a height that terrain explains.
Exit 0 every run completed with the server alive, 4 the server died.
"""
import argparse
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report  # noqa: E402

BIKE = "Vehicles/XP5/KLR650/KLR650"
AH1Z_PARTITION = "643135EA-6CA7-11DF-B6FA-F715AA601362"
AH1Z_STUB_WING = "A24406C4-A716-4D95-BBC1-C8B9661A4384"     # WingPhysicsData lift 18, drag 10
AH1Z_AIM9_MESH = "12F42D33-8EB1-4F66-8CCE-7DE56B95E777"     # MeshComponentData, aim-9 dummy
START = (560.0, 125.0, -205.0)                               # open ground, +z is clear for ~65 m


def parts(lift, aoa=None):
    wing = {"key": "wing", "label": "AH1Z stub wing", "source": {"partitionGuid": AH1Z_PARTITION, "instanceGuid": AH1Z_STUB_WING},
            "transform": {"trans": {"x": 0.0, "y": 0.8, "z": 0.0}}}
    if lift is not None:
        wing["edits"] = [{"field": "config", "value": {"field": "lift", "type": "Float32", "value": float(lift)}}]
    if aoa is not None:
        # The stub wing's lift coefficient is 0 between -0.75 and +0.75 deg angle of attack, and a bike
        # on level ground sits at ~0 deg: without an incidence angle the wing's lift is lift * 0.
        wing.setdefault("edits", []).append(
            {"field": "config", "value": {"field": "baseAngleOfAttack", "type": "Float32", "value": float(aoa)}})
    mesh = {"key": "aim9", "label": "AIM-9 on the rack", "source": {"partitionGuid": AH1Z_PARTITION, "instanceGuid": AH1Z_AIM9_MESH},
            "transform": {"trans": {"x": 0.35, "y": 0.6, "z": 0.0}}}
    return [wing, mesh]


def run(h, rep, tag, seconds):
    bp = h.blueprint(BIKE)
    g = h.spawn(bp, START)
    h.wait_object(g)
    time.sleep(4)
    ents = h.call("mapeditor.vehicle", "entities", g)
    h.call("mapeditor.vehicle", "drive", g, 1.0, seconds, 0)
    time.sleep(seconds + 1.5)
    samples = h.call("mapeditor.vehicle", "track")["samples"]
    h.delete(g)
    h.wait_object(g, False)
    alive = h.check(rep, "%s alive after drive + delete" % tag, 3)
    return {"tag": tag, "guid": g, "entities": ents.get("total"), "fromParts": ents.get("fromParts"),
            "samples": samples, "alive": alive}


def profile(samples, z0):
    """height by 5 m bin of distance travelled along +z from the start."""
    out = {}
    for s in samples:
        b = int((s["z"] - z0) // 5)
        if b >= 0:
            out.setdefault(b, []).append(s["y"])
    return {b: sum(v) / len(v) for b, v in out.items()}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--lifts", default="18,400,4000")
    ap.add_argument("--seconds", type=float, default=9)
    ap.add_argument("--aoa", type=float, default=None, help="WingPhysicsData.baseAngleOfAttack for the wing (deg)")
    ap.add_argument("--json", default="")
    a = ap.parse_args()
    h = Harness.from_instance(a.instance, a.port)
    rep = Report()
    h.errors(clear=True)
    runs = []

    plan = [("stock", None)] + [("wing_lift%s%s" % (l, "" if a.aoa is None else "_aoa%g" % a.aoa), float(l)) for l in a.lifts.split(",") if l] + [("stock_again", None)]
    for tag, lift in plan:
        if lift is None:
            r = h.raw("mapeditor.vehicle", "edit", BIKE, json.dumps([{"op": "clear"}]))
            rep.step("%s: parts cleared" % tag, r and r[0] == "OK", " ".join(r or [])[:140])
        else:
            ops = [{"op": "clear"}] + [{"op": "add", "part": p} for p in parts(lift, a.aoa)]
            r = h.raw("mapeditor.vehicle", "edit", BIKE, json.dumps(ops))
            rep.step("%s: wing + mesh added" % tag, r and r[0] == "OK", " ".join(r or [])[:160])
            d = h.call("mapeditor.vehicle", "describe", BIKE)
            n = sum(1 for c in d["components"] if c.startswith("WingComponentData") or c.startswith("MeshComponentData"))
            rep.step("%s: chassis carries exactly the 2 parts (no stacking)" % tag, n == 2, "%d" % n)
        if not h.check(rep, "%s alive after edit" % tag, 4):
            return 4
        res = run(h, rep, tag, a.seconds)
        runs.append(res)
        if lift is not None:
            types = [p.split(":")[0] for p in res["fromParts"] or []]
            rep.step("%s: live entities built from the parts" % tag, len(types) >= 2, ",".join(types))
        if not res["alive"]:
            return 4

    base = profile(runs[0]["samples"], START[2])
    print("\n%-16s %8s %8s  height above the stock run per 5 m of runway" % ("run", "topspeed", "maxclimb"))
    for r in runs:
        p = profile(r["samples"], START[2])
        diffs = ["%+.2f" % (p[b] - base[b]) for b in sorted(p) if b in base][:13]
        print("%-16s %8.1f %8.2f  %s" % (r["tag"], max(s["speed"] for s in r["samples"]),
                                        max(s["climb"] for s in r["samples"]), " ".join(diffs)))
    if a.json:
        with open(a.json, "w") as f:
            json.dump(runs, f)
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
