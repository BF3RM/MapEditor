#!/usr/bin/env python3
"""RealityMod levels end to end, through the WebUI's own messages (no screenshots).

1. "Import RealityMod levels" (File menu): every RealityMod level save is downloaded and added as a
   project that chooses the RealityMod content pack;
2. load one of them (default XP1_004, Wake Island);
3. after the level load: the level is that project's, the server and this client both loaded the
   RealityMod pack (Bundle Manager status), and the editor holds the project's objects.

Usage: python3 realitymod_levels_e2e.py [--addr localhost:8884] [--level XP1_004]
Exit 0 = loaded with the pack on both realms, 1 = failed, 2 = could not set up.
"""
import argparse
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from mapeditor_e2e import cdp_eval, wait_for_editor  # noqa: E402
from bundle_manager_e2e import CAPTURE_JS, encode, read_status  # noqa: E402

HOOK_JS = r"""(function(){try{
 var v = window.vext; window.__rm = window.__rm || {headers:null, progress:[], finished:null};
 if(!v.__rmWrapped){
  var p = v.RealityModImportProgress, f = v.ProjectImportFinished, h = v.SetProjectHeaders;
  v.RealityModImportProgress = function(m){ window.__rm.progress.push(String(m)); return p && p.call(v, m); };
  v.ProjectImportFinished = function(m){ window.__rm.finished = String(m); return f && f.call(v, m); };
  v.SetProjectHeaders = function(x){ window.__rm.headers = x; return h && h.call(v, x); };
  v.__rmWrapped = true;
 }
 return JSON.stringify({ok:true});
}catch(x){return JSON.stringify({err:String(x)});}})()"""

READ_JS = r"""(function(){var r=window.__rm||{};return JSON.stringify({finished:r.finished,
 progress:(r.progress||[]).slice(-1)[0], headers:r.headers,
 objects:(window.editor&&window.editor.gameObjects&&window.editor.gameObjects.size)?window.editor.gameObjects.size():-1});})()"""


def send(addr, msg):
    return cdp_eval(addr, "(function(){window.vext.SendMessage(%s);return JSON.stringify({ok:true});})()" % json.dumps(msg))


def headers_list(h):
    if isinstance(h, dict):
        return list(h.values())
    return h if isinstance(h, list) else []


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--addr", default="localhost:8884")
    ap.add_argument("--level", default="XP1_004")
    a = ap.parse_args()

    if not (wait_for_editor(a.addr, timeout=300) or {}).get("ready"):
        print("STEP editor never came up: this script waits for an open editor and does not open it. Boot with ME_DEV_FLAGS=\"DEV_RCON_HARNESS DEV_AUTO_ENTER_EDITOR\", or deploy and press F1 first"); return 2
    cdp_eval(a.addr, HOOK_JS)

    print("STEP import RealityMod levels", send(a.addr, {"type": "RequestImportRealityModLevelsMessage"}))
    deadline = time.time() + 900
    r = {}
    while time.time() < deadline:
        r = cdp_eval(a.addr, READ_JS) or {}
        if r.get("finished"):
            break
        time.sleep(5)
    print("STEP import: %s" % (r.get("finished") or "no answer; last progress: %s" % r.get("progress")))

    send(a.addr, {"type": "GetProjectsMessage"})
    project = None
    for _ in range(30):
        time.sleep(2)
        r = cdp_eval(a.addr, READ_JS) or {}
        for h in headers_list(r.get("headers")):
            if a.level.lower() in str(h.get("mapName", "")).lower() and str(h.get("projectName", "")).startswith("RealityMod"):
                project = h
        if project:
            break
    if not project:
        print("FAIL no imported RealityMod project for %s" % a.level); return 1
    print("STEP project %s (id %s, map %s %s) manifest %s" % (project.get("projectName"), project.get("id"),
          project.get("mapName"), project.get("gameModeName"), encode(project.get("bundleManifest"))))
    if "RealityMod" not in encode(project.get("bundleManifest")):
        print("FAIL the imported project does not choose the RealityMod pack"); return 1

    print("STEP load", send(a.addr, {"type": "RequestLoadProjectMessage", "projectId": project["id"]}))
    time.sleep(25)
    if not (wait_for_editor(a.addr, timeout=900) or {}).get("ready"):
        print("FAIL the editor did not come back after the level load"); return 1

    deadline = time.time() + 240
    last = None
    while time.time() < deadline:
        cdp_eval(a.addr, CAPTURE_JS)
        s = read_status(a.addr, timeout=20)
        if s:
            st = last = s["status"]
            level_ok = a.level.lower() in str(st.get("level", "")).lower()
            server, client = encode(st.get("applied")), encode(st.get("clientApplied"))
            clients = st.get("clients") if isinstance(st.get("clients"), list) else []
            if level_ok and "packs=RealityMod" in server and client == server and clients and all(c.get("matches") for c in clients):
                objs = (cdp_eval(a.addr, READ_JS) or {}).get("objects")
                print("STEP level %s %s, project %s" % (st.get("level"), st.get("gameMode"), (st.get("project") or {}).get("name")))
                print("STEP server applied %s; this client applied %s" % (server, client))
                print("STEP clients: %s" % ", ".join("%s=%s" % (c["name"], c["matches"]) for c in clients))
                print("STEP editor objects: %s" % objs)
                print("PASS")
                return 0
        time.sleep(5)

    print("FAIL last status: %s" % json.dumps(last)[:1500])
    return 1


if __name__ == "__main__":
    sys.exit(main())
