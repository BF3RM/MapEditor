#!/usr/bin/env python3
"""Client realm: editor prefabs end to end, driven through the WebUI's own messages.

The server realm has tools/e2e/server/server_prefab.py (PrefabManager over RCON, no client). This
one sends what the Prefabs window sends -- window.vext.SendMessage({type:'SavePrefabMessage'|
'PlacePrefabMessage'|'UpdatePrefabMessage'|'RevertPrefabMessage'|'DeletePrefabMessage', ...}),
forwarded by the client ext (MessageActions) as NetEvents -- in a joined client, so every placed
member is built on the CLIENT realm too and arrives in the WebUI with its prefab tag:

    spawn 2 statics + 1 BMP2 in a formation, edit one -> Save selection as prefab (the WebUI gets
    SetPrefabs) -> Place elsewhere (members in the WebUI, tagged, at their offsets) -> move a member
    and Update (v2) -> Place again (reflects v2) -> Revert the first placement -> Delete the prefab
    -> delete every object.

After every step: server unit active (RCON errors read) and client answering CDP with window.editor.
Server truth (definitions, instances) is read over RCON; the client view from window.editor.

Needs ME_CONFIG.DEV_RCON_HARNESS + DEV_AUTO_ENTER_EDITOR on the staged copy, VU_INSTANCE set.
Exit 0 = every step passed, 1 = a step failed or a realm died, 2 = setup failed.
"""
import argparse
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "server"))
from mapeditor_e2e import cdp_eval, enter_game, fresh_guid, wait_for_editor   # noqa: E402
from spawn_spaced import spawn_at                                              # noqa: E402
from me_rcon import Harness, Report, chain, transform_at                       # noqa: E402
from client_component_e2e import Run, client_obj, wait_client, delete, send_edit   # noqa: E402
import client_component_e2e as CC                                              # noqa: E402

STATIC_BP = os.environ.get("ME_STATIC_BP", "Objects/LoadingPallet_01/LoadingPallet_01")
VEHICLE_BP = os.environ.get("ME_VEHICLE_BP", "Vehicles/BMP2/BMP2")
ADDR = "localhost:8884"
OFFSETS = [0.0, 5.0, 10.0]     # spawn_at offsets along x: pivot, second static, vehicle


def msg(m):
    return cdp_eval(ADDR, "(function(){window.vext.SendMessage(%s); return JSON.stringify({sent:1});})()" % json.dumps(m))


def hook_prefabs():
    return cdp_eval(ADDR, """(function(){var v=window.vext;
      if(!v.__prefabHooked){var orig=v.SetPrefabs.bind(v);
        v.SetPrefabs=function(p){window.__prefabs=p; window.__prefabsAt=Date.now(); return orig(p);};
        v.__prefabHooked=true;}
      window.__prefabs=null; return JSON.stringify({ok:1});})()""")


def client_prefabs():
    r = cdp_eval(ADDR, """(function(){var p=window.__prefabs; if(p&&!Array.isArray(p)) p=Object.values(p);
      return JSON.stringify({list:p||null});})()""")
    return (r or {}).get("list") if isinstance(r, dict) else None


def cam():
    r = cdp_eval(ADDR, """(function(){var e=window.editor,t=(e.freeCam&&e.freeCam.transform&&e.freeCam.transform.trans)?
      e.freeCam.transform.trans:{x:0,y:80,z:0}; return JSON.stringify({x:t.x,y:t.y,z:t.z});})()""")
    return (r["x"], r["y"], r["z"]) if isinstance(r, dict) and "x" in r else (0.0, 80.0, 0.0)


def move(guid, pos):
    return cdp_eval(ADDR, """(function(){window.vext.SendCommand({type:'SetTransformCommand', sender:'',
      gameObjectTransferData:{guid:%s, transform:%s}}); return JSON.stringify({s:1});})()"""
                    % (json.dumps(guid), json.dumps(transform_at(*pos))))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--addr", default="localhost:8884")
    ap.add_argument("--port", type=int, default=int(os.environ.get("VU_RCON_PORT", "47201")))
    ap.add_argument("--no-vehicle", action="store_true")
    args = ap.parse_args()
    global ADDR
    ADDR = CC.ADDR = args.addr

    inst = os.environ.get("VU_INSTANCE")
    if not inst:
        print("SETUP: VU_INSTANCE (staged instance dir) is required"); return 2
    if not enter_game(ADDR) or not wait_for_editor(ADDR):
        print("SETUP: could not reach the editor"); return 2
    h = Harness.from_instance(inst, args.port)
    h.errors(clear=True)
    rep = Report()
    run = Run(h, rep)
    start = h.status()
    name = "e2e_client_prefab_%d" % int(time.time())
    hook_prefabs()

    # --- 1. formation --------------------------------------------------------------------------
    members, n = [], 0
    for i, dx in enumerate(OFFSETS):
        bp = VEHICLE_BP if (i == 2 and not args.no_vehicle) else STATIC_BP
        g = fresh_guid(0x300 + n); n += 1
        spawn_at(ADDR, bp, g, dx)
        members.append(g)
    ok = all(wait_client(g, lambda x: x.get("found") and x.get("entities", 0) > 0, 30)[1] for g in members)
    if not rep.step("formation spawned (client sees all)", ok, "%d objects" % len(members)):
        return rep.summary()
    send_edit(members[1], chain("excludeFromNearbyObjectDestruction", "Boolean", True, False))
    o, ok = wait_client(members[1], lambda x: bool(x.get("overrides")))
    rep.step("member edit recorded in the WebUI", ok, "keys=%s" % o.get("overrides"))
    if not run.both("alive after formation + edit"):
        return rep.summary()

    # --- 2. save as prefab (the Prefabs window's Save) -----------------------------------------
    msg({"type": "SavePrefabMessage", "name": name, "guids": members})
    deadline, mine = time.time() + 15, []
    while time.time() < deadline:
        mine = [p for p in (client_prefabs() or []) if p.get("name") == name]
        if mine:
            break
        time.sleep(1)
    rep.step("WebUI received SetPrefabs with the new prefab", bool(mine) and mine[0].get("members") == len(members),
             "%s" % (mine[0] if mine else None))
    listed = [p for p in h.prefab_list() if p["name"] == name]
    rep.step("server lists it (v1, %d members)" % len(members),
             len(listed) == 1 and listed[0].get("version") == 1 and listed[0]["members"] == len(members), "%s" % listed)
    if not run.both("alive after save"):
        return rep.summary()
    o, ok = wait_client(members[0], lambda x: x.get("prefab") is not None, 10)
    rep.step("source member carries the prefab tag in the WebUI", ok, "%s" % o.get("prefab"))

    # --- 3. place elsewhere -------------------------------------------------------------------
    c = cam()
    P = (c[0] + 40.0, c[1] + 3.0, c[2])
    before = {i["instanceId"] for i in h.prefab_instances(name)}
    msg({"type": "PlacePrefabMessage", "name": name, "transform": transform_at(*P)})
    time.sleep(4)
    insts = {i["instanceId"]: i for i in h.prefab_instances(name)}
    new = [k for k in insts if k not in before]
    inst1 = new[0] if new else None
    guids1 = [m["guid"] for m in insts[inst1]["members"]] if inst1 else []
    if not run.both("alive after place", 4.0):
        return rep.summary()
    seen = [wait_client(g, lambda x: x.get("found") and x.get("prefab") is not None, 20)[0] for g in guids1]
    rep.step("placed members in the WebUI with prefab tags",
             len(guids1) == len(members) and all(s.get("found") and (s.get("prefab") or {}).get("instanceId") == inst1 for s in seen),
             "instance=%s members=%d" % (inst1, len(guids1)))
    if len(guids1) > 1:
        so = h.object(guids1[1])
        rep.step("placed member carries the edited override (server)", bool(so.get("overrides")), "%s" % so.get("overrides"))
        rep.step("placed member carries the override (WebUI)", bool(seen[1].get("overrides")), "%s" % seen[1].get("overrides"))

    # --- 4. move a member, Update (v2) --------------------------------------------------------
    if len(guids1) > 1:
        move(guids1[1], (P[0] + 5.0, P[1] + 3.0, P[2]))
        time.sleep(2)
        msg({"type": "UpdatePrefabMessage", "instanceId": inst1})
        time.sleep(3)
        listed = [p for p in h.prefab_list() if p["name"] == name]
        rep.step("Update wrote version 2", bool(listed) and listed[0].get("version") == 2, "%s" % listed)
        if not run.both("alive after update"):
            return rep.summary()

    # --- 5. place again: v2 -------------------------------------------------------------------
    Q = (c[0] + 80.0, c[1] + 3.0, c[2])
    before = set(insts.keys())
    msg({"type": "PlacePrefabMessage", "name": name, "transform": transform_at(*Q)})
    time.sleep(4)
    insts = {i["instanceId"]: i for i in h.prefab_instances(name)}
    new = [k for k in insts if k not in before]
    guids2 = [m["guid"] for m in insts[new[0]]["members"]] if new else []
    if not run.both("alive after second place", 4.0):
        return rep.summary()
    if len(guids2) > 1:
        so = h.object(guids2[1])
        t = so.get("transform", {}).get("trans", {})
        rep.step("second placement uses v2 (member 2 is 3 m up)", abs(t.get("y", 0) - (Q[1] + 3.0)) < 0.1, "y=%s want %s" % (t.get("y"), Q[1] + 3.0))
        rep.step("second placement visible in the WebUI", all(wait_client(g, lambda x: x.get("found"), 15)[1] for g in guids2))
    else:
        rep.step("second placement spawned", False, "no new instance")

    # --- 6. revert the first placement --------------------------------------------------------
    if inst1:
        move(guids1[1], (P[0] + 5.0, P[1] + 20.0, P[2]))
        time.sleep(2)
        msg({"type": "RevertPrefabMessage", "instanceId": inst1})
        time.sleep(5)
        if not run.both("alive after revert", 4.0):
            return rep.summary()
        insts = {i["instanceId"]: i for i in h.prefab_instances(name)}
        newm = [m["guid"] for m in insts.get(inst1, {}).get("members", [])]
        rep.step("revert: same instance id, fresh members", len(newm) == len(members) and not (set(newm) & set(guids1)),
                 "%d members" % len(newm))
        gone = [g for g in guids1 if client_obj(g).get("found")]
        rep.step("revert: old members gone from the WebUI", not gone, "left=%s" % gone)
        rep.step("revert: new members in the WebUI", all(wait_client(g, lambda x: x.get("found"), 15)[1] for g in newm))
        guids1 = newm

    # --- 7. delete prefab + all objects -------------------------------------------------------
    all_guids = members + [m["guid"] for i in h.prefab_instances(name) for m in i["members"]] + guids2
    msg({"type": "DeletePrefabMessage", "name": name})
    time.sleep(3)
    rep.step("prefab deleted (server)", not any(p["name"] == name for p in h.prefab_list()))
    rep.step("prefab deleted (WebUI list)", not any(p.get("name") == name for p in (client_prefabs() or [])))
    for g in dict.fromkeys(all_guids):
        delete(g)
    for g in all_guids:
        wait_client(g, lambda x: not x.get("found"), 15)
    if not run.both("alive after delete", 5.0):
        return rep.summary()
    left = [g for g in all_guids if client_obj(g).get("found")]
    rep.step("every object gone from the WebUI", not left, "left=%s" % left)
    time.sleep(2)
    end = h.status()
    rep.step("no leaked custom objects (server)", end["custom"] == start["custom"], "%d -> %d" % (start["custom"], end["custom"]))
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
