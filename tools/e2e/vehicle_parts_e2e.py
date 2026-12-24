#!/usr/bin/env python3
"""Client e2e: vehicle parts with a client joined.

    --level xp5   (default) XP5_001: KLR650 dirt bike + AH1Z stub wing (lift) + AIM-9 mesh
    --level mp001 MP_001: armored Humvee + the BMP2's mesh on its roof + an LAV25 mesh (base game only, no
                  wing: MP_001 loads no WingComponentData to copy). Used while DLC maps do not load.

    vehicle_parts_e2e.py live    [--outdir DIR]       parts added while the client watches
    vehicle_parts_e2e.py latejoin                     the client joined AFTER the parts were set
    vehicle_parts_e2e.py soak    [--minutes 8]        drive / edit / select / duplicate / delete cycles

Needs: server booted with `tools/e2e/server/dev_boot.sh mapeditor --map "XP5_001 ConquestLarge0 1" --editor`
and a client joined with -dwebui (`dev client play --instance mapeditor`). Parts are edited over RCON
(mapeditor.vehicle edit), the way the WebUI's Add part will send VehiclePartManager:Edit; the client
side is what is measured: it applies the chassis swap, acknowledges, and builds its own part entities.

live: spawn a bike in front of the deployed player -> focus + screenshot (stock) -> add the parts
      -> the client's copy of the respawned bike lists ClientWingComponent/ClientMeshComponent?
      -> focus + screenshot (parts) -> bot drives it with the client watching -> clear -> alive?
latejoin: expects the layer to be set and a bike placed BEFORE this client joined; checks the
      client's bike entities and that the client stays alive.
Exit 0 pass, 1 a check failed, 2 setup, 4 the client or server died.
"""
import argparse
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "server"))
from mapeditor_e2e import cdp_eval, enter_game, wait_for_editor   # noqa: E402
from me_rcon import Harness                                       # noqa: E402
import client_component_e2e as CC                                 # noqa: E402

DEV = os.environ.get("VU_DEVENV", "/var/home/powos/Projects/vu-devenv/dev")
INSTANCE = os.environ.get("VU_INSTANCE", "/home/powos/Games/VeniceUnleashed/mapeditor")
# Screenshot command printing a PNG on stdout (the docker client: "podman exec vu-gpu_client-gs_1 vu-gpu shot").
# Unset: `dev client shot` (the native desktop client).
SHOT_CMD = os.environ.get("SHOT_CMD")
BIKE = "Vehicles/XP5/KLR650/KLR650"
AH1Z = "643135EA-6CA7-11DF-B6FA-F715AA601362"
WING = "A24406C4-A716-4D95-BBC1-C8B9661A4384"
AIM9 = "12F42D33-8EB1-4F66-8CCE-7DE56B95E777"


HUMVEE = "Vehicles/HumveeArmored/HumveeArmored"
BMP2 = "AAE95906-AFD4-11DD-84FB-9FA71F68ED5E"
BMP2_MESH = "42A314B6-D51F-43B6-ABB5-66B0E767FA96"
LAV25 = "D124CDD4-FE2A-11DF-BB74-FD1A26B74EE5"


def mp001_ops(**_):
    roof = {"key": "bmp2mesh", "label": "BMP2 mesh", "source": {"partitionGuid": BMP2, "instanceGuid": BMP2_MESH},
            "transform": {"trans": {"x": 0.0, "y": 2.2, "z": 0.0}}}
    return [{"op": "clear"}, {"op": "add", "part": roof}]


LEVELS = {
    # vehicle, parts, spawn spot, deploy spot, part entity types the client must build, objects() filter
    "xp5": dict(vehicle=BIKE, ops=None, spot=(560.0, 121.0, -205.0), player=(556.0, 121.0, -212.0),
                need=("MeshComponent", "WingComponent"), extra=2, match="KLR650", stock_need=None),
    "mp001": dict(vehicle=HUMVEE, ops=mp001_ops, spot=(60.0, 120.0, 60.0), player=(52.0, 120.0, 52.0),
                  need=("MeshComponent",), extra=1, match="HumveeArmored", stock_need=None),
}
L = dict(LEVELS["xp5"])


def parts_ops(lift=400.0, aoa=10.0):
    if L["ops"] is not None:
        return L["ops"](lift=lift, aoa=aoa)
    wing = {"key": "wing", "label": "AH1Z stub wing", "source": {"partitionGuid": AH1Z, "instanceGuid": WING},
            "transform": {"trans": {"x": 0.0, "y": 0.8, "z": 0.0}},
            "edits": [{"field": "config", "value": {"field": "lift", "type": "Float32", "value": lift}},
                      {"field": "config", "value": {"field": "baseAngleOfAttack", "type": "Float32", "value": aoa}}]}
    mesh = {"key": "aim9", "label": "AIM-9", "source": {"partitionGuid": AH1Z, "instanceGuid": AIM9},
            "transform": {"trans": {"x": 0.35, "y": 0.6, "z": 0.0}}}
    return [{"op": "clear"}, {"op": "add", "part": wing}, {"op": "add", "part": mesh}]


class Run:
    def __init__(self):
        self.h = Harness.from_instance(INSTANCE, 47201)
        self.fails = []

    def step(self, name, ok, detail=""):
        print("  %s %-52s %s" % ("PASS" if ok else "FAIL", name, str(detail)[:200]), flush=True)
        if not ok:
            self.fails.append(name)
        return ok

    def alive(self, tag):
        srv = self.h.server_alive()
        cli = CC.client_alive()
        self.step(tag + ": server alive", srv)
        self.step(tag + ": client alive", cli)
        return srv and cli

    def shot(self, path):
        if SHOT_CMD:
            with open(path, "wb") as f:
                r = subprocess.run(SHOT_CMD.split(), stdout=f, stderr=subprocess.PIPE, timeout=60)
            return r.returncode == 0 and os.path.getsize(path) > 0, r.stderr.decode(errors="replace").strip()[-200:]
        r = subprocess.run([DEV, "client", "shot", "--out", path], capture_output=True, text=True, timeout=60)
        return r.returncode == 0 and os.path.exists(path), (r.stdout + r.stderr).strip()[-200:]

    def focus(self, guid):
        cdp_eval(CC.ADDR, """(function(){var e=window.editor,v=e.gameObjects.values();
          for(var i=0;i<v.length;i++){if(v[i]&&v[i].guid.toString().toUpperCase()===%s){e.Focus(v[i].guid);break;}}
          return JSON.stringify({ok:1});})()""" % json.dumps(guid.upper()))
        time.sleep(4)

    def edit(self, ops):
        r = self.h.raw("mapeditor.vehicle", "edit", L["vehicle"], json.dumps(ops))
        return r and r[0] == "OK", " ".join(r or [])[:200]

    def spawn_bike(self, at=None):
        g = self.h.spawn(self.h.blueprint(L["vehicle"]), at or L["spot"])
        self.h.wait_object(g)
        return g

    def client_types(self, guid, need=(), timeout=20):
        o, ok = CC.wait_client(guid, lambda x: x.get("found") and all(any(n in t for t in x.get("types", [])) for n in need),
                               timeout)
        return o, ok

    def server_parts(self, guid):
        """Server-side part entities of a placed vehicle (entities built from a part container)."""
        e = self.h.call("mapeditor.vehicle", "entities", guid) or {}
        return len(e.get("fromParts") or []), e.get("total")

    def client_parts(self, guid, want, timeout=25):
        """Wait until the client's copy has `want` more part-type entities than stock; the stock count of the
        need types is taken from a stock spawn earlier (self.stock_need)."""
        def count(x):
            return sum(1 for t in x.get("types", []) if any(n in t for n in L["need"]))
        o, ok = CC.wait_client(guid, lambda x: x.get("found") and count(x) >= (self.stock_need or 0) + want, timeout)
        return o, ok, count(o) if o else None


def ensure_editor(run, deploy=True):
    if not enter_game(CC.ADDR) or not wait_for_editor(CC.ADDR):
        print("SETUP: editor not reachable")
        return False
    if deploy:
        name = real_player(run.h)
        if name is None:
            print("SETUP: no joined (non-bot) player")
            return False
        print("deploy:", run.h.call("mapeditor.probe", "deploy", name, *[str(v) for v in L["player"]]), flush=True)
        time.sleep(10)
    return True


def real_player(h):
    log = os.path.join(INSTANCE, "logs", "server.log")
    name = None
    with open(log, errors="replace") as f:
        for line in f:
            if "has established a connection" in line and "Player '" in line:
                name = line.split("Player '", 1)[1].split("'", 1)[0]
    return name


def live(run, outdir):
    if not ensure_editor(run):
        return 2
    run.edit([{"op": "clear"}])
    g = run.spawn_bike()
    o, ok = run.client_types(g, ("VehicleEntity",))
    run.stock_need = sum(1 for t in o.get("types", []) if any(n in t for n in L["need"]))
    run.step("stock vehicle on the client", ok, "%s entities, %d of %s" % (o.get("entities"), run.stock_need, L["need"]))
    stock_n = o.get("entities", 0)
    run.focus(g)
    print("shot stock:", run.shot(os.path.join(outdir, "1-stock.png")), flush=True)

    ok, why = run.edit(parts_ops())
    run.step("parts edit accepted (server applied, clients acked)", ok, why)
    time.sleep(6)
    if not run.alive("after the chassis swap with a client joined"):
        return 4
    sp, st = run.server_parts(g)
    run.step("server's respawned vehicle has the part entities", sp >= L["extra"], "%d part entities of %s" % (sp, st))
    o, ok, n = run.client_parts(g, L["extra"])
    run.step("client's respawned vehicle carries the part entities", ok,
             "entities %s -> %s; %s %d -> %s" % (stock_n, o.get("entities"), L["need"], run.stock_need, n))
    run.focus(g)
    print("shot parts:", run.shot(os.path.join(outdir, "2-parts.png")), flush=True)

    d = run.h.call("mapeditor.vehicle", "drive", g, 1.0, 8, 0)
    run.step("bot drives the vehicle with parts, client watching", d.get("driving") is True)
    time.sleep(4)
    print("shot driving:", run.shot(os.path.join(outdir, "3-driving.png")), flush=True)
    time.sleep(6)
    t = run.h.call("mapeditor.vehicle", "track")["samples"]
    run.step("drive sampled", len(t) > 10, "max height above start %.2f m" % max([(s.get("dy") or 0) for s in t] or [0]))
    if not run.alive("after the drive"):
        return 4

    ok, why = run.edit([{"op": "clear"}])
    run.step("parts cleared", ok, why)
    time.sleep(6)
    o, ok, n = run.client_parts(g, 0)
    run.step("client's vehicle back to stock", ok and n == run.stock_need, "entities %s, %s %s" % (o.get("entities"), L["need"], n))
    run.h.delete(g)
    time.sleep(4)
    if not run.alive("after clear + delete"):
        return 4
    return 1 if run.fails else 0


def latejoin(run):
    """The layer is set and a vehicle placed BEFORE this client joined (run `live --keep` first)."""
    if run.stock_need is None:
        print("SETUP: --stock-need N (the stock count `live` printed)")
        return 2
    if not ensure_editor(run, deploy=False):
        return 2
    time.sleep(10)
    placed = [o for o in run.h.objects(L["match"]) if o.get("origin") != 1]
    if not placed:
        print("SETUP: no placed %s (place one with parts set before joining)" % L["match"])
        return 2
    lay = run.h.call("mapeditor.vehicle", "layer")
    run.step("server layer has the parts", bool(lay), str(lay)[:120])
    g = placed[0]["guid"]
    sp, st = run.server_parts(g)
    run.step("server's vehicle has the part entities", sp >= L["extra"], "%d part entities of %s" % (sp, st))
    o, ok, n = run.client_parts(g, L["extra"], 40)
    run.step("late-joined client's vehicle carries the part entities", ok,
             "entities %s; %s %s (stock %d)" % (o.get("entities"), L["need"], n, run.stock_need))
    run.focus(g)
    print("shot latejoin:", run.shot(os.path.join(run.outdir, "4-latejoin.png")), flush=True)
    time.sleep(20)
    if not run.alive("late join +30 s"):
        return 4
    return 1 if run.fails else 0


def place_with_parts(run):
    """Set the parts and place one vehicle, then leave them for a client that joins later."""
    ok, why = run.edit(parts_ops())
    run.step("parts set", ok, why)
    g = run.spawn_bike()
    sp, st = run.server_parts(g)
    run.step("placed vehicle has the part entities (server)", sp >= L["extra"], "%d of %s" % (sp, st))
    return 1 if run.fails else 0


def soak(run, minutes, outdir):
    if not ensure_editor(run):
        return 2
    end = time.time() + minutes * 60
    cycle = 0
    spot = L["spot"]
    while time.time() < end:
        cycle += 1
        tag = "c%d" % cycle
        withparts = cycle % 2 == 0   # cycle 1 is stock: it measures the stock count when none was given
        ok, why = run.edit(parts_ops(lift=400.0 if cycle % 4 != 2 else 18.0) if withparts else [{"op": "clear"}])
        run.step(tag + " edit (%s)" % ("parts" if withparts else "clear"), ok, why)
        g = run.spawn_bike((spot[0] + (cycle % 3) * 6.0, spot[1], spot[2]))
        o, ok, n = run.client_parts(g, L["extra"] if withparts else 0)
        if not withparts:
            if run.stock_need is None or cycle == 1 and n is not None:
                run.stock_need = n if run.stock_need is None else run.stock_need
            ok = ok and n == run.stock_need
        run.step(tag + " client has the vehicle%s" % (" + parts" if withparts else " (stock)"), ok,
                 "entities %s, %s %s" % (o.get("entities"), L["need"], n))
        cdp_eval(CC.ADDR, """(function(){var e=window.editor,v=e.gameObjects.values();
          for(var i=0;i<v.length;i++){if(v[i]&&v[i].guid.toString().toUpperCase()===%s){e.Select(v[i].guid,false,false);break;}}
          return JSON.stringify({ok:1});})()""" % json.dumps(g.upper()))
        run.h.call("mapeditor.vehicle", "drive", g, 1.0, 6, 0)
        time.sleep(7.5)
        CC.duplicate(g)
        time.sleep(4)
        for o2 in run.h.objects(L["match"]):
            if o2.get("origin") != 1:
                run.h.delete(o2["guid"])
        time.sleep(4)
        if not run.alive(tag):
            return 4
        print("  cycle %d done, %.1f min left" % (cycle, (end - time.time()) / 60), flush=True)
    run.step("soak cycles", cycle > 0, "%d cycles in %.0f min" % (cycle, minutes))
    return 1 if run.fails else 0


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("mode", choices=["live", "place", "latejoin", "soak"])
    ap.add_argument("--level", choices=sorted(LEVELS), default="xp5")
    ap.add_argument("--stock-need", type=int, default=None,
                    help="stock count of the level's part types on the client (live prints it); latejoin/soak need it")
    ap.add_argument("--outdir", default="/var/home/powos/Games/VeniceUnleashed/debug/vehicle-parts-shots")
    ap.add_argument("--minutes", type=float, default=8.0)
    a = ap.parse_args()
    os.makedirs(a.outdir, exist_ok=True)
    L.clear()
    L.update(LEVELS[a.level])
    run = Run()
    run.outdir = a.outdir
    run.stock_need = a.stock_need if a.stock_need is not None else L["stock_need"]
    if a.mode == "live":
        rc = live(run, a.outdir)
    elif a.mode == "place":
        rc = place_with_parts(run)
    elif a.mode == "latejoin":
        rc = latejoin(run)
    else:
        rc = soak(run, a.minutes, a.outdir)
    print("%s: %d failed check(s), exit %d" % (a.mode, len(run.fails), rc))
    return rc


if __name__ == "__main__":
    sys.exit(main())
