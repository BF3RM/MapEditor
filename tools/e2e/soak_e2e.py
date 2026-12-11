#!/usr/bin/env python3
"""Soak: the editor traffic that preceded the unexplained server deaths of 2026-12-10, looped until a
realm dies or the time is up, with a timestamped line per action so a death can be lined up with the
server log (and a WINEDEBUG=+seh trace).

Per cycle (each arm can be switched off to bisect):
  inspect  select N random objects in the WebUI (each fires the inspector's partition requests)
  vehdup   spawn a BMP2, edit gravity, select it, editor Duplicate(), delete both
  comp     spawn a pallet, add BoolEntityData, revert the add, delete
  prefab   place a saved 2-pallet + BMP2 prefab (one pallet edited), delete its members

Usage: VU_INSTANCE=<inst> soak_e2e.py [--minutes 25] [--arms inspect,vehdup,comp,prefab]
Exit 0 = survived the whole time, 1 = a realm died (the last ACTION line names what ran), 2 = setup.
"""
import argparse
import json
import os
import random
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "server"))
from mapeditor_e2e import cdp_eval, enter_game, fresh_guid, wait_for_editor   # noqa: E402
from spawn_spaced import spawn_at                                              # noqa: E402
from me_rcon import Harness, chain, op_add, op_revert, transform_at            # noqa: E402
import client_component_e2e as CC                                              # noqa: E402

VEH = "Vehicles/BMP2/BMP2"
PAL = "Objects/LoadingPallet_01/LoadingPallet_01"
T0 = time.time()


def log(msg):
    print("[%7.1fs %s] %s" % (time.time() - T0, time.strftime("%H:%M:%S"), msg), flush=True)


def alive(h):
    return h.server_alive(), CC.client_alive()


def select_random(n):
    return cdp_eval(CC.ADDR, """(function(){var e=window.editor,v=e.gameObjects.values(),out=[];
      for(var k=0;k<%d;k++){var o=v[Math.floor(Math.random()*v.length)]; if(!o) continue;
        e.editorCore.select(o.guid,false,false,false); out.push(String(o.name).slice(-30));}
      return JSON.stringify({sel:out});})()""" % n, timeout=30)


def select(guid):
    return cdp_eval(CC.ADDR, """(function(){var e=window.editor,v=e.gameObjects.values();
      for(var i=0;i<v.length;i++){if(v[i]&&v[i].guid.toString().toUpperCase()===%s){
        e.editorCore.select(v[i].guid,false,false,false);return JSON.stringify({ok:1});}}
      return JSON.stringify({ok:0});})()""" % json.dumps(guid.upper()))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--minutes", type=float, default=25)
    ap.add_argument("--arms", default="inspect,vehdup,comp,prefab")
    ap.add_argument("--port", type=int, default=47201)
    args = ap.parse_args()
    arms = args.arms.split(",")
    inst = os.environ.get("VU_INSTANCE")
    if not inst or not enter_game(CC.ADDR) or not wait_for_editor(CC.ADDR):
        print("SETUP: editor not reachable / VU_INSTANCE unset"); return 2
    h = Harness.from_instance(inst, args.port)
    n = 0
    prefab = None
    if "prefab" in arms:
        c = (0.0, 90.0, 60.0)
        mem = []
        for i, bp in enumerate([PAL, PAL, VEH]):
            g = fresh_guid(0x700 + i); mem.append(g)
            h.spawn(h.blueprint(bp), (c[0] + 5 * i, c[1], c[2]), guid=g)
        for g in mem:
            h.wait_object(g)
        h.edit(mem[1], chain("excludeFromNearbyObjectDestruction", "Boolean", True, False))
        time.sleep(2)
        prefab = "soak_%d" % int(time.time())
        h.prefab_save(prefab, mem)
        log("prefab %s saved from %d members" % (prefab, len(mem)))

    deadline = time.time() + args.minutes * 60
    cycle = 0
    while time.time() < deadline:
        cycle += 1
        for arm in arms:
            if arm == "inspect":
                log("ACTION inspect: %s" % select_random(4).get("sel"))
                time.sleep(2)
            elif arm == "vehdup":
                a = fresh_guid(n); n += 1
                spawn_at(CC.ADDR, VEH, a, 15.0)
                CC.wait_client(a, lambda x: x.get("found"), 20)
                log("ACTION vehdup: spawned %s" % a[-6:])
                CC.send_edit(a, chain("components.1.vehicleConfig.gravityModifier", "Float32", -2.0, 1.0))
                time.sleep(2)
                select(a)
                d = CC.duplicate(a)
                log("ACTION vehdup: duplicate %s" % (d.get("sent") if isinstance(d, dict) else d))
                time.sleep(4)
                dups = [g for g in CC.new_guids_since_dup(VEH) if g.upper() != a.upper()]
                for g in [a] + dups:
                    CC.delete(g)
                log("ACTION vehdup: deleted %d" % (1 + len(dups)))
                time.sleep(3)
            elif arm.startswith("v:"):
                # Bisect arm: v:<short>:<flags>. short = bmp2|lav25|pallet; flags (+-joined) from
                #   edit  gravity (vehicles) / excludeFromNearbyObjectDestruction (pallet) per-instance edit
                #   sel   select it in the editor (inspector + outline traffic)
                #   dup   the editor's Duplicate() (needs sel; Copy+Paste of the selection)
                #   cmd   a duplicate as a bare SpawnGameObjectCommand with the source's transfer data
                _, short, flags = arm.split(":")
                flags = set(flags.split("+")) if flags else set()
                bp = {"bmp2": VEH, "lav25": "Vehicles/LAV25/LAV25", "pallet": PAL}[short]
                a = fresh_guid(n); n += 1
                spawn_at(CC.ADDR, bp, a, 15.0)
                CC.wait_client(a, lambda x: x.get("found"), 20)
                log("ACTION %s: spawned %s" % (arm, a[-6:]))
                time.sleep(2)
                if "edit" in flags:
                    if short == "pallet":
                        CC.send_edit(a, chain("excludeFromNearbyObjectDestruction", "Boolean", True, False))
                    else:
                        CC.send_edit(a, chain("components.1.vehicleConfig.gravityModifier", "Float32", -2.0, 1.0))
                    time.sleep(2)
                if "sel" in flags:
                    select(a)
                    time.sleep(2)
                dups = []
                if "dup" in flags:
                    CC.duplicate(a)
                    time.sleep(4)
                    dups = [g for g in CC.new_guids_since_dup(bp) if g.upper() != a.upper()]
                if "cmd" in flags or "cmdoff" in flags:
                    off = 12 if "cmdoff" in flags else 0     # cmdoff: the copy 12 m away, not on top
                    d = fresh_guid(n); n += 1
                    cdp_eval(CC.ADDR, """(function(){var e=window.editor,v=e.gameObjects.values(),o=null;
                      for(var i=0;i<v.length;i++){if(v[i]&&v[i].guid.toString().toUpperCase()===%s){o=v[i];break;}}
                      if(!o) return JSON.stringify({err:1});
                      var t=JSON.parse(JSON.stringify(o.getGameObjectTransferData())); t.guid=%s; t.transform.trans.z+=%d;
                      window.vext.SendCommand({type:'SpawnGameObjectCommand', sender:'', gameObjectTransferData:t});
                      return JSON.stringify({ok:1});})()""" % (json.dumps(a.upper()), json.dumps(d), off))
                    time.sleep(4)
                    dups.append(d)
                log("ACTION %s: copies %d" % (arm, len(dups)))
                for g in [a] + dups:
                    CC.delete(g)
                time.sleep(3)
            elif arm == "comp":
                a = fresh_guid(n); n += 1
                spawn_at(CC.ADDR, PAL, a, -10.0)
                CC.wait_client(a, lambda x: x.get("found"), 20)
                k = fresh_guid(n); n += 1
                CC.send_edit(a, op_add("components", "BoolEntityData", k, {}))
                log("ACTION comp: add on %s" % a[-6:])
                time.sleep(3)
                CC.send_edit(a, op_revert(op_add("components", "BoolEntityData", k, {})))
                log("ACTION comp: revert")
                time.sleep(3)
                CC.delete(a)
                time.sleep(2)
            elif arm == "prefab" and prefab:
                before = {i["instanceId"] for i in h.prefab_instances(prefab)}
                c = (random.uniform(-40, 40), 92.0, random.uniform(20, 100))
                CC.cdp_eval(CC.ADDR, "(function(){window.vext.SendMessage(%s);return JSON.stringify({s:1});})()"
                            % json.dumps({"type": "PlacePrefabMessage", "name": prefab, "transform": transform_at(*c)}))
                log("ACTION prefab: place")
                time.sleep(5)
                insts = h.prefab_instances(prefab)
                new = [i for i in insts if i["instanceId"] not in before]
                for i in new:
                    for m in i["members"]:
                        CC.delete(m["guid"])
                log("ACTION prefab: deleted %d instance(s)" % len(new))
                time.sleep(3)
            s, c = alive(h)
            if not s or not c:
                log("DIED after arm %s in cycle %d: server=%s client=%s" % (arm, cycle, s, c))
                return 1
        try:
            st = h.status()
            log("cycle %d ok: objects=%s custom=%s clones=%s" % (cycle, st.get("objects"), st.get("custom"), st.get("clones")))
        except Exception as e:
            log("cycle %d status failed: %s" % (cycle, e))
    log("SURVIVED %.1f min, %d cycles" % (args.minutes, cycle))
    return 0


if __name__ == "__main__":
    sys.exit(main())
