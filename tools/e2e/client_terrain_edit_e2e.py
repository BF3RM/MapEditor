#!/usr/bin/env python3
"""A raw terrain edit on an already-joined CLIENT, then: is the client still alive minutes later?

The client's TerrainEditing:ApplyHeightEdit is what killed freshly joined clients on levels with a
content pack (other levels' bundles mounted). This drives it through the WebUI's own TerrainProbe
message (one edit, measured, reverted in the same frame), as the brush and a late join's layer do,
and then watches the client for --watch seconds.

On a level that loads another level's terrain (a content pack), MapEditor refuses every engine terrain
edit (TerrainEdits.lua, FOREIGN TERRAINS): --expect-refused checks that the edit was refused and the
client lived.

Usage: python3 client_terrain_edit_e2e.py [--addr localhost:8884] [--watch 240] [--edits 1] [--expect-refused]
Exit 0 = as expected and the client lived, 1 = not as expected or the client died, 2 = setup.
"""
import argparse
import json
import math
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mapeditor_e2e import cdp_eval, wait_for_editor  # noqa: E402

# the WebUI keeps the last TerrainProbeResult in window.__terrainProbe
HOOK_JS = r"""(function(){try{
 if(!window.vext) return JSON.stringify({err:'no vext'});
 window.__terrainProbe = null;
 window.vext.SendEvent('TerrainProbe', %s);
 return JSON.stringify({ok:true});
}catch(x){return JSON.stringify({err:String(x)});}})()"""


def probe(addr, req, timeout=30):
    r = cdp_eval(addr, HOOK_JS % json.dumps(req))
    if not isinstance(r, dict) or r.get("err"):
        return None
    deadline = time.time() + timeout
    while time.time() < deadline:
        r = cdp_eval(addr, "JSON.stringify(window.__terrainProbe)")
        if isinstance(r, dict) and r.get("tag") == req.get("tag"):
            return r
        time.sleep(0.5)
    return None


# vu-devenv's client wrapper writes vu.exe's exit code, its last log lines and any minidump to the run's evidence
DEATH_HINT = "how it ended: game-exit.txt in the client's vu-devenv evidence folder"


def alive(addr):
    try:
        r = cdp_eval(addr, "JSON.stringify({ok:!!window.vext})", timeout=10)
        return isinstance(r, dict) and r.get("ok")
    except Exception:
        return False


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--addr", default="localhost:8884")
    ap.add_argument("--watch", type=int, default=240)
    ap.add_argument("--edits", type=int, default=1)
    ap.add_argument("--expect-refused", action="store_true")
    a = ap.parse_args()

    if not (wait_for_editor(a.addr, timeout=300) or {}).get("ready"):
        print("STEP editor never came up: this script waits for an open editor and does not open it. Boot with ME_DEV_FLAGS=\"DEV_RCON_HARNESS DEV_AUTO_ENTER_EDITOR\", or deploy and press F1 first"); return 2

    pts = [[r * 40 * math.cos(2 * math.pi * k / max(1, r * 6)), r * 40 * math.sin(2 * math.pi * k / max(1, r * 6))]
           for r in range(0, 12) for k in range(max(1, r * 6))]
    r = probe(a.addr, {"points": pts, "tag": "find"})
    if not r:
        print("STEP no TerrainProbeResult from the client"); return 2
    spots = [h for h in r.get("heights", []) if h.get("kind") == "terrain"]
    if not spots:
        print("STEP no terrain under %d probe points" % len(pts)); return 2

    took = refused = 0
    for i in range(a.edits):
        s = spots[i % len(spots)]
        t = probe(a.addr, {"points": [], "tag": "edit%d" % i, "test": [s["x"], s["z"], 12, 3]})
        if t is None:
            # no TerrainProbeResult: say which -- a client that died inside the edit, or one that is up and silent
            state = "is up but sent no result" if alive(a.addr) else "died during the edit"
            print("FAIL edit %d at %.0f,%.0f: the client %s (%s)" % (i, s["x"], s["z"], state, DEATH_HINT), flush=True)
            return 1
        test = t.get("test") or {}
        print("EDIT %d at %.0f,%.0f: %s" % (i, s["x"], s["z"], json.dumps(test)), flush=True)
        if test.get("refused"):
            refused += 1
        elif test.get("after") is not None and test.get("before") is not None and test["after"] - test["before"] > 0.3:
            took += 1

    start = time.time()
    while time.time() - start < a.watch:
        time.sleep(10)
        if not alive(a.addr):
            print("FAIL client died %.0f s after the last edit (%s)" % (time.time() - start, DEATH_HINT)); return 1
    ok = (refused == a.edits) if a.expect_refused else (took == a.edits)
    print("%s client alive %d s after %d edit(s): %d took, %d refused" % ("PASS" if ok else "FAIL", a.watch, a.edits, took, refused))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
