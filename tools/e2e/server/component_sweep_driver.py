#!/usr/bin/env python3
"""Widen the component allowlist by measurement: run server_component_sweep.py ONE TYPE AT A TIME on a
dev instance with COMPONENT_ADD_UNRESTRICTED, cold-booting after every death, and write one JSON line
per type (survived / died at step / refused by the engine).

    python3 component_sweep_driver.py --instance ~/Games/VeniceUnleashed/mapeditor2 --port 47202 \
        --boot "/path/to/restage-and-boot.sh" --out /tmp/sweep.jsonl [--rounds 3] [--types A,B,...]

The boot command must restage + boot the instance and return when RCON answers. The knob is set over
RCON before each type (`mapeditor.probe knob COMPONENT_ADD_UNRESTRICTED true`), so the staged config
is unchanged. A type the engine refuses to BUILD (the add is rejected, nothing dies) is recorded as
refused, not as safe. A survivor still needs its own look before it goes into the lists of tools/graph_types.py:
this proves the add/edit/remove/revert/delete cycle does not kill the server realm, nothing about
the client realm.
"""
import argparse
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from me_rcon import Harness  # noqa: E402

CANDIDATES = [
    # logic
    "AndEntityData", "OrEntityData", "Or4EntityData", "NotEntityData", "BoolHubEntityData", "BoolToEventEntityData",
    "CompareEntityData", "CompareIntEntityData", "CompareFloatEntityData", "EventAndGateEntityData",
    "EventIfSwitchEntityData", "EventMemoryEntityData", "EventSwitchEntityData", "EventSyncEntityData",
    "FloatEntityData", "FloatHubEntityData", "IntEntityData", "IntHubEntityData", "MathOpEntityData",
    "RandomDelayEntityData", "RandomEventEntityData", "RandomFloatEntityData", "RandomMultiEventEntityData",
    "SelectEventEntityData", "CountDownEntityData", "StopWatchEntityData", "PropertyGateEntityData",
    "PropertyCastEntityData", "TeamFilterEntityData", "PlayerFilterEntityData", "Vec3EntityData",
    "Vec3MathOpEntityData", "VecSplitterEntityData", "TransformEntityData", "TransformSplitterEntityData",
    "TransformHubEntityData", "EulerTransformEntityData", "IntegratorOrDifferentiatorEntityData",
    "SyncedBoolEntityData", "TimerEntityData",
    # spatial, no asset reference required to construct
    "LocatorEntityData", "LensFlareEntityData", "MapMarkerEntityData", "TestPointEntityData",
]


def alive(unit):
    return subprocess.run(["systemctl", "--user", "is-active", "-q", unit]).returncode == 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47202)
    ap.add_argument("--boot", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--rounds", type=int, default=3)
    ap.add_argument("--types", default=",".join(CANDIDATES))
    args = ap.parse_args()
    unit = "vu-%s-server" % os.path.basename(args.instance.rstrip("/"))
    done = set()
    if os.path.exists(args.out):
        for line in open(args.out):
            try:
                done.add(json.loads(line)["type"])
            except ValueError:
                pass

    for t in [x for x in args.types.split(",") if x and x not in done]:
        if not alive(unit):
            subprocess.run(args.boot, shell=True, check=False, timeout=900)
        h = Harness.from_instance(args.instance, args.port)
        exists = h.raw("mapeditor.probe", "ctor", t)
        if not exists or exists[0] != "OK":
            row = {"type": t, "result": "no-ctor", "detail": " ".join(exists or [])[:200]}
        else:
            h.call("mapeditor.probe", "knob", "COMPONENT_ADD_UNRESTRICTED", "true")
            h.errors(clear=True)
            started = time.time()
            r = subprocess.run([sys.executable, os.path.join(HERE, "server_component_sweep.py"), "--instance", args.instance,
                                "--port", str(args.port), "--types", t, "--rounds", str(args.rounds)],
                               capture_output=True, text=True, timeout=1800)
            lines = r.stdout.splitlines()
            fails = [l for l in lines if l.strip().startswith("FAIL")]
            dead = not alive(unit)
            refused = any("refus" in l.lower() or "could not construct" in l.lower() for l in fails)
            if dead:
                result = "died"
            elif fails and refused:
                result = "refused"
            elif fails:
                result = "failed"
            else:
                result = "survived"
            row = {"type": t, "result": result, "rounds": args.rounds, "seconds": round(time.time() - started),
                   "firstFail": fails[0].strip()[:200] if fails else None, "summary": lines[-1] if lines else ""}
        with open(args.out, "a") as f:
            f.write(json.dumps(row) + "\n")
        print(json.dumps(row), flush=True)


if __name__ == "__main__":
    main()
