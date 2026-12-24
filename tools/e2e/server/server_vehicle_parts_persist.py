#!/usr/bin/env python3
"""Server-realm: vehicle parts survive a project save/load and a full level reload (XP5_001).

    python3 server_vehicle_parts_persist.py --instance ... --port 47201

1. parts (AH1Z wing + AIM-9 mesh) on the KLR650 -> save the project
2. clear the parts (layer empty, stock chassis back)
3. load the project (the WebUI's Load: round restart) -> the layer is back, the chassis carries the
   2 parts, a newly spawned bike builds ServerWingComponent + ServerMeshComponent
4. full level reload (mapList.runNextRound on a one-map list: every partition loads again) -> same checks
Exit 0 pass, 1 a check failed, 4 the server died.
"""
import argparse
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report  # noqa: E402
from server_vehicle_lift import BIKE, START, parts  # noqa: E402


MAP = {"name": "XP5_001"}
NOPARTS = {"on": False}


def a_no_parts():
    return NOPARTS["on"]


def wait_ready(h, rep, tag, timeout=150):
    """After a reload: RCON back, harness answering, level XP5_001 loaded."""
    deadline = time.time() + timeout
    last = None
    while time.time() < deadline:
        time.sleep(3)
        if not h.server_alive():
            rep.step(tag + ": server alive", False, "SERVER DIED")
            return False
        try:
            last = h.status()
            if last.get("map") == MAP["name"] and (a_no_parts() or h.blueprint(BIKE)):
                time.sleep(5)
                return rep.step(tag + ": level back", True, "objects %s" % last.get("objects"))
        except Exception as e:  # reconnecting / level loading
            last = str(e)[:100]
    return rep.step(tag + ": level back", False, str(last)[:120])


def check_parts(h, rep, tag):
    d = h.call("mapeditor.vehicle", "describe", BIKE)
    n = sum(1 for c in d["components"] if c.startswith("WingComponentData") or c.startswith("MeshComponentData"))
    rep.step(tag + ": chassis carries the 2 parts", n == 2, "%d" % n)
    g = h.spawn(h.blueprint(BIKE), (START[0] + 8, START[1], START[2]))
    h.wait_object(g)
    time.sleep(4)
    e = h.call("mapeditor.vehicle", "entities", g)
    types = sorted(p.split(":")[0] for p in e.get("fromParts") or [])
    rep.step(tag + ": a new bike builds the part entities", types == ["ServerMeshComponent", "ServerWingComponent"],
             ",".join(types))
    h.delete(g)
    h.wait_object(g, False)
    return h.check(rep, tag + ": alive after spawn + delete", 3)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--reload-only", action="store_true", help="skip the project save/load, only the level reload")
    ap.add_argument("--no-parts", action="store_true", help="control: save/load a project with NO parts")
    ap.add_argument("--knob", action="append", default=[], help="NAME=VALUE (mapeditor.probe knob) before anything")
    a = ap.parse_args()
    h = Harness.from_instance(a.instance, a.port)
    rep = Report()
    MAP["name"] = h.status().get("map")
    NOPARTS["on"] = a.no_parts
    for k in a.knob:
        n, _, v = k.partition("=")
        r = h.raw("mapeditor.probe", "knob", n, v)
        rep.step("knob %s=%s" % (n, v), r and r[0] == "OK", " ".join(r or [])[:100])

    ops = [{"op": "clear"}] + ([] if a.no_parts else [{"op": "add", "part": p} for p in parts(400.0, 10.0)])
    r = h.raw("mapeditor.vehicle", "edit", BIKE, json.dumps(ops))
    rep.step("parts set", r and r[0] == "OK", " ".join(r or [])[:120])
    if not a.reload_only:
        name = "vparts_%s" % time.strftime("%H%M%S")
        rep.step("project saved", h.save(name) is not None, name)

        r = h.raw("mapeditor.vehicle", "edit", BIKE, json.dumps([{"op": "clear"}]))
        if not a.no_parts:
            d = h.call("mapeditor.vehicle", "describe", BIKE)
            rep.step("cleared: stock chassis back", not any(c.startswith("WingComponentData") for c in d["components"]))

        h.raw("mapeditor.load", name)
        time.sleep(10)
        if not wait_ready(h, rep, "project load"):
            return 4
        if a.no_parts:
            return rep.summary()
        lay = h.call("mapeditor.vehicle", "layer")
        rep.step("project load: layer restored", any((e.get("parts") or []) for e in (lay or {}).values()), str(lay)[:100])
        if not check_parts(h, rep, "project load"):
            return 4

    h.raw("mapList.runNextRound")
    time.sleep(10)
    if not wait_ready(h, rep, "level reload"):
        return 4
    if not check_parts(h, rep, "level reload"):
        return 4
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
