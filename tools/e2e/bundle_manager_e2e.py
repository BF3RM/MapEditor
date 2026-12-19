#!/usr/bin/env python3
"""Bundle Manager end to end, through the WebUI's own messages (no screenshots).

1. the catalog arrives (generated from the game files) and the server reports its state;
2. Apply a manifest (packs and/or extra bundles); the level reloads with it;
3. after the reload the server's applied manifest is the one asked for, this client loaded the same
   (clientApplied), and the server saw every reporting client match.

Usage: python3 bundle_manager_e2e.py [--addr localhost:8884] [--pack RealityMod]
           [--mount levels/sp_tank/sp_tank=levels/sp_tank/sp_tank,levels/sp_tank/desertfort]
       --clear applies an empty manifest (back to the level's own content).
Exit 0 = applied and matched on both realms, 1 = mismatch or timeout, 2 = could not set up.
"""
import argparse
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mapeditor_e2e import cdp_eval, wait_for_editor  # noqa: E402

CAPTURE_JS = r"""(function(){try{
 var m = window.vext && window.vext.messages; if(!m) return JSON.stringify({err:'no vext'});
 window.__bm = window.__bm || {status:null, statusN:0, catalog:null};
 if(!m.__bmWrapped){
  var s = m.BundleStatus, c = m.BundleCatalog;
  m.BundleStatus = function(p){ window.__bm.status = p; window.__bm.statusN++; return s && s(p); };
  m.BundleCatalog = function(p){ window.__bm.catalog = p; return c && c(p); };
  m.__bmWrapped = true;
 }
 window.vext.SendMessage({type:'RequestBundleCatalogMessage'});
 window.vext.SendMessage({type:'RequestBundleStatusMessage'});
 return JSON.stringify({ok:true});
}catch(x){return JSON.stringify({err:String(x)});}})()"""

READ_JS = r"""(function(){try{
 var b = window.__bm || {}; var cat = b.catalog || {};
 return JSON.stringify({n: b.statusN || 0, status: b.status, superBundles: Object.keys(cat).length});
}catch(x){return JSON.stringify({err:String(x)});}})()"""


def encode(m):
    m = m or {}
    packs = m.get("packs") if isinstance(m.get("packs"), list) else []
    mounts = m.get("mounts") if isinstance(m.get("mounts"), list) else []
    return "packs=" + ",".join(packs) + ";mounts=" + "|".join(
        x["superBundle"] + ":" + ",".join(x.get("bundles") if isinstance(x.get("bundles"), list) else []) for x in mounts)


def read_status(addr, after_n=0, timeout=60):
    deadline = time.time() + timeout
    while time.time() < deadline:
        r = cdp_eval(addr, READ_JS)
        if isinstance(r, dict) and r.get("status") is not None and r.get("n", 0) > after_n:
            return r
        time.sleep(2)
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--addr", default="localhost:8884")
    ap.add_argument("--pack", action="append", default=[])
    ap.add_argument("--mount", action="append", default=[], help="superbundle=bundle,bundle")
    ap.add_argument("--clear", action="store_true")
    a = ap.parse_args()

    want = {"packs": a.pack, "mounts": []}
    for spec in a.mount:
        sb, _, bundles = spec.partition("=")
        want["mounts"].append({"superBundle": sb.lower(), "bundles": [b.lower() for b in bundles.split(",") if b]})
    if not a.clear and not want["packs"] and not want["mounts"]:
        want["mounts"].append({"superBundle": "levels/sp_tank/sp_tank",
                               "bundles": ["levels/sp_tank/sp_tank", "levels/sp_tank/desertfort"]})

    if not (wait_for_editor(a.addr, timeout=300) or {}).get("ready"):
        print("STEP editor never came up: this script waits for an open editor and does not open it. Boot with ME_DEV_FLAGS=\"DEV_RCON_HARNESS DEV_AUTO_ENTER_EDITOR\", or deploy and press F1 first"); return 2

    cdp_eval(a.addr, CAPTURE_JS)
    before = read_status(a.addr)
    if not before:
        print("STEP no BundleStatus from the server"); return 2
    print("STEP catalog: %d superbundles" % before["superBundles"])
    print("STEP before: server applied %s" % encode(before["status"].get("applied")))
    if before["superBundles"] < 40:
        print("FAIL the catalog is missing or short"); return 1

    if encode(before["status"].get("applied")) == encode(want):
        print("STEP already applied; nothing to reload")
    else:
        apply_js = "(function(){window.vext.SendMessage({type:'ApplyBundlesMessage', manifest:%s});return JSON.stringify({ok:true});})()" % json.dumps(want)
        print("STEP apply %s" % encode(want), cdp_eval(a.addr, apply_js))
        time.sleep(20)  # the level goes down; the editor page comes back after the reload
        if not (wait_for_editor(a.addr, timeout=600) or {}).get("ready"):
            print("FAIL the editor did not come back after the reload"); return 1

    # Each status poll re-requests; the client's report reaches the server a moment after Level:Loaded.
    deadline = time.time() + 180
    last = None
    while time.time() < deadline:
        cdp_eval(a.addr, CAPTURE_JS)
        r = read_status(a.addr, timeout=20)
        if r:
            st = r["status"]
            last = st
            server = encode(st.get("applied"))
            client = encode(st.get("clientApplied"))
            clients = st.get("clients") if isinstance(st.get("clients"), list) else []
            if server == encode(want) and client == server and clients and all(c.get("matches") for c in clients):
                print("STEP server applied %s" % server)
                print("STEP this client applied %s" % client)
                print("STEP clients: %s" % ", ".join("%s=%s" % (c["name"], c["matches"]) for c in clients))
                print("PASS")
                return 0
        time.sleep(5)

    print("FAIL last status: %s" % json.dumps(last)[:1500])
    return 1


if __name__ == "__main__":
    sys.exit(main())
