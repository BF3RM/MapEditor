#!/usr/bin/env python3
"""Does a light ADDED AT RUNTIME actually light anything in the client? Screenshot before/after.

    spawn a pallet, frame it with the editor's Focus (the freecam glides to it), screenshot ->
    add a PointLightEntityData (saturated colour, big radius/intensity) as a runtime component ->
    screenshot -> revert the add -> screenshot

The verdict is numeric over the centre of the frame (where Focus puts the pallet): the mean of the
light's colour channel minus the mean of the other two, before vs with the light vs after revert.
Screenshots go through vu-devenv's `dev client shot` (spectacle, ACTIVE window), so the client must
have focus -- look at the saved PNGs before believing the numbers (title bar = the game).

Usage: light_shot_e2e.py [--type PointLightEntityData|SpotLightEntityData] [--outdir DIR]
Exit 0 = the lit frame differs in the light's colour by more than --min-delta, 1 = it does not, 2 = setup.
"""
import argparse
import json
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "server"))
from mapeditor_e2e import cdp_eval, enter_game, fresh_guid, wait_for_editor   # noqa: E402
from spawn_spaced import spawn_at                                              # noqa: E402
from me_rcon import op_add, op_revert                                          # noqa: E402
import client_component_e2e as CC                                              # noqa: E402

DEV = os.environ.get("VU_DEVENV", "/var/home/powos/Projects/vu-devenv/dev")


def shot(path):
    r = subprocess.run([DEV, "client", "shot", "--out", path], capture_output=True, text=True, timeout=60)
    return r.returncode == 0 and os.path.exists(path), (r.stdout + r.stderr).strip()[-300:]


def colour_bias(path, channel):
    """Mean(channel) - mean(other two) over the central 30% of the frame."""
    from PIL import Image
    im = Image.open(path).convert("RGB")
    w, h = im.size
    box = im.crop((int(w * 0.35), int(h * 0.35), int(w * 0.65), int(h * 0.65)))
    px = list(box.getdata())
    n = float(len(px))
    sums = [sum(p[i] for p in px) / n for i in range(3)]
    others = [sums[i] for i in range(3) if i != channel]
    return round(sums[channel] - sum(others) / 2.0, 2), [round(x, 1) for x in sums]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--type", default="PointLightEntityData")
    ap.add_argument("--outdir", default="/tmp/me-light")
    ap.add_argument("--min-delta", type=float, default=6.0)
    ap.add_argument("--player", default="*", help="joined player to deploy first (* = the first one, '' = do not)")
    ap.add_argument("--deploy-at", type=float, nargs=3, default=[0.0, 85.0, 0.0])
    args = ap.parse_args()
    os.makedirs(args.outdir, exist_ok=True)
    if not enter_game(CC.ADDR) or not wait_for_editor(CC.ADDR):
        print("SETUP: editor not reachable"); return 2

    # A world to look at: without a live soldier the client sits on BF3's native deploy screen (no
    # freecam, the world not drawn) and every capture is a picture of that screen. The server gives
    # the joined player a soldier (mapeditor.probe deploy); the editor's pending enter then takes.
    if args.player:
        from me_rcon import Harness
        h = Harness.from_instance(os.environ.get("VU_INSTANCE", "/home/powos/Games/VeniceUnleashed/mapeditor"),
                                  int(os.environ.get("VU_RCON_PORT", "47201")))
        print("deploy:", h.call("mapeditor.probe", "deploy", args.player, *[str(v) for v in args.deploy_at]), flush=True)
        time.sleep(10)
        ok_shot, out = shot(os.path.join(args.outdir, "0-after-deploy.png"))
        print("after-deploy shot:", ok_shot, flush=True)

    a = fresh_guid(0)
    spawn_at(CC.ADDR, "Objects/LoadingPallet_01/LoadingPallet_01", a, 0.0)
    o, ok = CC.wait_client(a, lambda x: x.get("found") and x.get("entities", 0) > 0, 30)
    if not ok:
        print("SETUP: pallet did not spawn"); return 2
    cdp_eval(CC.ADDR, """(function(){var e=window.editor,v=e.gameObjects.values();
      for(var i=0;i<v.length;i++){if(v[i]&&v[i].guid.toString().toUpperCase()===%s){e.Focus(v[i].guid);break;}}
      return JSON.stringify({ok:1});})()""" % json.dumps(a.upper()))
    time.sleep(4)

    shots = {}
    ok0, out0 = shot(os.path.join(args.outdir, "1-before.png"))
    shots["before"] = ok0
    k = fresh_guid(1)
    fields = {"color": {"type": "Vec3", "value": {"x": 1.0, "y": 0.0, "z": 0.0}},
              "radius": {"type": "Float32", "value": 12.0},
              "intensity": {"type": "Float32", "value": 40.0}}
    CC.send_edit(a, op_add("components", args.type, k, fields))
    o, added = CC.wait_client(a, lambda x: CC.has_key(x, "#add:" + k), 15)
    time.sleep(4)
    print("light added: %s; client entity types %s" % (added, o.get("types")), flush=True)
    ok1, out1 = shot(os.path.join(args.outdir, "2-lit.png"))
    CC.send_edit(a, op_revert(op_add("components", args.type, k, {})))
    time.sleep(5)
    ok2, out2 = shot(os.path.join(args.outdir, "3-reverted.png"))
    CC.delete(a)
    if not (ok0 and ok1 and ok2):
        print("SETUP: screenshots failed: %s | %s | %s" % (out0, out1, out2)); return 2

    b0, m0 = colour_bias(os.path.join(args.outdir, "1-before.png"), 0)
    b1, m1 = colour_bias(os.path.join(args.outdir, "2-lit.png"), 0)
    b2, m2 = colour_bias(os.path.join(args.outdir, "3-reverted.png"), 0)
    print("red bias (centre 30%%): before %s %s | lit %s %s | reverted %s %s" % (b0, m0, b1, m1, b2, m2))
    alive = CC.client_alive()
    print("client alive at the end: %s" % alive)
    if alive and b1 - b0 > args.min_delta and b1 - b2 > args.min_delta:
        print("PASS: the runtime %s lit the scene (red bias +%.1f, gone after revert)" % (args.type, b1 - b0))
        return 0
    print("FAIL: no visible light (delta %.1f / %.1f) -- check the PNGs in %s" % (b1 - b0, b1 - b2, args.outdir))
    return 1


if __name__ == "__main__":
    sys.exit(main())
