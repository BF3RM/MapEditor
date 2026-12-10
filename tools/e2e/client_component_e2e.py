#!/usr/bin/env python3
"""Client realm: add and remove COMPONENTS on a live object from the WebUI, with both realms checked.

The server realm has its own version of this (tools/e2e/server/server_component.py, RCON only, no
client). This one drives the same structural overrides through the path the inspector uses --
window.vext.SendCommand(SetEBXFieldCommand) with an op node on `components` -- in a joined client,
so the CLIENT realm rebuilds the object too (its clone, its entities, the light types that only the
client builds), and the WebUI receives the result:

    spawn a static -> add BoolEntityData (built on both realms) -> add SpotLightEntityData and
    PointLightEntityData (realm Client: only this client builds them) -> duplicate through the
    editor's own Duplicate() (both adds carried) -> remove the spot light -> revert the bool add
    (op revert) -> remove a STOCK component and revert that -> delete everything
    [--vehicle: a BMP2 -- the add must be REFUSED (a networked blueprint cannot build a runtime
     component), then Duplicate and delete with both realms alive]

After every step: the server unit is active (RCON errors read), the client still answers CDP with
window.editor present, and the WebUI object carries the expected override keys. Entity counts and
types are reported from both realms (server: mapeditor.object; client: the WebUI's gameEntitiesData,
which the client ext sends).

Needs ME_CONFIG.DEV_RCON_HARNESS + DEV_AUTO_ENTER_EDITOR on the staged copy, VU_INSTANCE set to the
staged instance dir (for admin.password), the client joined with -dwebui.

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
from me_rcon import Harness, Report, op_add, op_remove, op_revert             # noqa: E402
from server_component_revert import stock_component_guid                     # noqa: E402

STATIC_BP = os.environ.get("ME_STATIC_BP", "Objects/LoadingPallet_01/LoadingPallet_01")
VEHICLE_BP = os.environ.get("ME_VEHICLE_BP", "Vehicles/BMP2/BMP2")
ADDR = "localhost:8884"


def client_obj(guid):
    """The WebUI's view of one object: override keys, entity types (client ext transfer data)."""
    r = cdp_eval(ADDR, """(function(){try{var e=window.editor; if(!e) return JSON.stringify({dead:true});
      var o=null; if(%s){var v=e.gameObjects.values();
        for(var i=0;i<v.length;i++){if(v[i]&&v[i].guid.toString().toUpperCase()===%s){o=v[i];break;}}}
      if(!o) return JSON.stringify({found:false});
      var ged=o.gameEntitiesData||[], t=[];
      for(var i=0;i<ged.length;i++) t.push(String(ged[i].typeName));
      t.sort();
      return JSON.stringify({found:true, overrides:Object.keys(o.overrides||{}), entities:ged.length, types:t,
        prefab:o.prefab||null});
    }catch(x){return JSON.stringify({err:String(x)});}})()""" % (json.dumps(guid), json.dumps(guid.upper())), timeout=20)
    return r if isinstance(r, dict) else {}


def wait_client(guid, pred, timeout=15.0):
    deadline = time.time() + timeout
    o = {}
    while time.time() < deadline:
        o = client_obj(guid)
        if pred(o):
            return o, True
        time.sleep(0.75)
    return o, False


def client_alive():
    r = cdp_eval(ADDR, "(function(){return JSON.stringify({ok: !!(window.editor && window.editor.gameObjects)});})()",
                 timeout=15)
    return isinstance(r, dict) and r.get("ok") is True


def send_edit(guid, chain):
    return cdp_eval(ADDR, """(function(){window.vext.SendCommand({type:'SetEBXFieldCommand', sender:'',
      gameObjectTransferData:{guid:%s, overrides:[%s]}}); return JSON.stringify({sent:1});})()"""
                    % (json.dumps(guid), json.dumps(chain)))


def delete(guid):
    return cdp_eval(ADDR, """(function(){window.vext.SendCommand({type:'DeleteGameObjectCommand', sender:'',
      gameObjectTransferData:{guid:%s}}); return JSON.stringify({sent:1});})()""" % json.dumps(guid))


def duplicate(guid):
    """The editor's own Duplicate (Copy+Paste of the selection), as the menu/hotkey runs it."""
    return cdp_eval(ADDR, """(function(){try{var e=window.editor,o=null,v=e.gameObjects.values();
      for(var i=0;i<v.length;i++){if(v[i]&&v[i].guid.toString().toUpperCase()===%s.toUpperCase()){o=v[i];break;}}
      if(!o) return JSON.stringify({err:'not found'});
      var before=e.gameObjects.keys ? e.gameObjects.keys().map(String) : [];
      window.__dupBefore=before;
      e.DeselectAll(); o.onSelect();
      // SelectionGroup has no selectGameObject: the old call was a no-op, nothing was selected and
      // Duplicate() copied an empty selection -- the run "survived" a duplicate that never happened.
      e.selectionGroup.select(o, false, false, false);
      if(e.selectionGroup.selectedGameObjects.length!==1) return JSON.stringify({err:'selection did not take'});
      window.vext.SendEvent('SetSelection', [o.guid.toString()]);
      e.Duplicate(); return JSON.stringify({sent:true});
    }catch(x){return JSON.stringify({err:String(x)});}})()""" % json.dumps(guid))


def new_guids_since_dup(name=None):
    """Objects that appeared since duplicate(): the copy, NOT the child objects a vehicle copy brings
    along (those arrive as new guids too; deleting them one by one is not what a user does)."""
    r = cdp_eval(ADDR, """(function(){var e=window.editor,b=window.__dupBefore||[],out=[],NAME=%s;
      var v=e.gameObjects.values();
      for(var i=0;i<v.length;i++){var o=v[i]; if(!o) continue; var g=o.guid.toString();
        if(b.indexOf(g)!==-1) continue;
        if(NAME!==null && String(o.name)!==NAME) continue;
        if(o.parentData && o.parentData.guid && String(o.parentData.guid)!=='00000000-0000-0000-0000-000000000000') continue;
        out.push(g);}
      return JSON.stringify({g:out});})()""" % json.dumps(name))
    return r.get("g", []) if isinstance(r, dict) else []


def inspector_component_arrays(guid, wait=8.0):
    """Select `guid` and report every rendered ArrayProperty on a `components` array in the inspector:
    whether it treats the object as NETWORKED (offers no add/remove) and whether an Add button exists."""
    cdp_eval(ADDR, """(function(){var e=window.editor,v=e.gameObjects.values();
      for(var i=0;i<v.length;i++){if(v[i]&&v[i].guid.toString().toUpperCase()===%s){
        e.editorCore.select(v[i].guid,false,false,false);break;}}
      return JSON.stringify({s:1});})()""" % json.dumps(guid.upper()))
    time.sleep(wait)
    r = cdp_eval(ADDR, """(function(){var out=[];
      function walk(vm,d){ if(!vm||d>60) return;
        if(vm.$options&&vm.$options.name==='ArrayProperty'&&vm.isComponentArray){
          out.push({networked:!!vm.networked, addBtn:!!(vm.$el&&vm.$el.querySelector&&vm.$el.querySelector('.comp-add-btn'))});}
        (vm.$children||[]).forEach(function(c){walk(c,d+1);}); }
      var roots=document.querySelectorAll('*'); var seen=0;
      for(var i=0;i<roots.length&&seen<1;i++){ if(roots[i].__vue__ && !roots[i].parentElement.__vue__){ walk(roots[i].__vue__.$root,0); seen++; } }
      return JSON.stringify({arrays:out});})()""", timeout=30)
    return (r or {}).get("arrays", []) if isinstance(r, dict) else []


def has_key(o, needle):
    return any(needle.upper() in k.upper() for k in (o.get("overrides") or []))


class Run:
    def __init__(self, h, rep):
        self.h, self.rep = h, rep

    def both(self, tag, seconds=3.0):
        """Server unit + RCON errors (Harness.check), then the client: CDP + window.editor."""
        s = self.h.check(self.rep, tag + " [server]", seconds)
        c = client_alive()
        self.rep.step(tag + " [client]", c, "" if c else "CLIENT GONE (CDP refused or no editor)")
        return s and c

    def server_obj(self, guid):
        try:
            return self.h.object(guid)
        except Exception as e:
            return {"err": str(e)}


def component_arm(run, bp, label, origin_dx, n0, with_lights=True, with_dup=True, networked=False):
    rep, h = run.rep, run.h
    n = n0
    made = []
    a = fresh_guid(n); n += 1
    spawn_at(ADDR, bp, a, origin_dx)
    made.append(a)
    o, ok = wait_client(a, lambda x: x.get("found") and x.get("entities", 0) > 0, 30)
    so = run.server_obj(a)
    if not rep.step("%s spawn (client sees it)" % label, ok,
                    "client entities=%s server entities=%s" % (o.get("entities"), so.get("entities"))):
        return n, made, False
    base_c, base_s = o.get("entities"), so.get("entities")
    if not run.both("%s alive after spawn" % label):
        return n, made, False
    if not networked:
        arrays = inspector_component_arrays(a)
        rep.step("%s inspector offers Add component on a static" % label,
                 bool(arrays) and any(not x.get("networked") for x in arrays), "component arrays rendered=%s" % arrays)

    # 1. BoolEntityData: realm ClientAndServer by default -> both realms build it
    k_bool = fresh_guid(n); n += 1
    send_edit(a, op_add("components", "BoolEntityData", k_bool, {"defaultValue": {"type": "Boolean", "value": True}}))
    if networked:
        # A vehicle cannot build a runtime component; the ext refuses the op (GameObject:SetOverrides)
        # rather than recording one that duplicates into a dead server. The refusal is the contract.
        time.sleep(4)
        so = run.server_obj(a)
        rep.step("%s add BoolEntityData REFUSED on a networked blueprint (server records nothing)" % label,
                 not any("#add:" + k_bool in k for k in (so.get("overrides") or [])), "server overrides=%s" % so.get("overrides"))
        if not run.both("%s alive after the refused add" % label):
            return n, made, False
        arrays = inspector_component_arrays(a)
        rep.step("%s inspector offers no Add/Remove component on the vehicle" % label,
                 bool(arrays) and all(x.get("networked") and not x.get("addBtn") for x in arrays),
                 "component arrays rendered=%s" % arrays)
        if with_dup:
            duplicate(a)
            time.sleep(6)
            dups = [g for g in new_guids_since_dup(bp) if g.upper() != a.upper()]
            made.extend(dups)
            rep.step("%s duplicate after the refused add exists" % label, bool(dups), "dup=%s" % dups)
            if not run.both("%s alive after duplicate" % label, 6.0):
                return n, made, False
        for g in made:
            delete(g)
        for g in made:
            wait_client(g, lambda x: not x.get("found"), 15)
        if not run.both("%s alive after delete" % label, 6.0):
            return n, made, False
        return n, made, True
    o, ok = wait_client(a, lambda x: has_key(x, "#add:" + k_bool))
    rep.step("%s add BoolEntityData: WebUI carries the override" % label, ok, "keys=%s" % o.get("overrides"))
    if not run.both("%s alive after add Bool" % label):
        return n, made, False
    so = run.server_obj(a)
    o = client_obj(a)
    rep.step("%s add Bool: server entity count grew" % label, (so.get("entities") or 0) > (base_s or 0),
             "server %s -> %s" % (base_s, so.get("entities")))
    print("     client entities %s -> %s types=%s" % (base_c, o.get("entities"), o.get("types")), flush=True)

    k_spot = k_point = None
    if with_lights:
        # 2. lights: realm Client by default (COMPONENT_ADD_DEFAULT_REALM) -> ONLY the client builds them
        k_spot = fresh_guid(n); n += 1
        send_edit(a, op_add("components", "SpotLightEntityData", k_spot,
                            {"radius": {"type": "Float32", "value": 12.0}, "intensity": {"type": "Float32", "value": 5.0}}))
        o, ok = wait_client(a, lambda x: has_key(x, "#add:" + k_spot))
        rep.step("%s add SpotLightEntityData: WebUI carries the override" % label, ok, "keys=%d" % len(o.get("overrides") or []))
        if not run.both("%s alive after add SpotLight (client-realm build)" % label, 4.0):
            return n, made, False
        k_point = fresh_guid(n); n += 1
        send_edit(a, op_add("components", "PointLightEntityData", k_point, {"radius": {"type": "Float32", "value": 8.0}}))
        o, ok = wait_client(a, lambda x: has_key(x, "#add:" + k_point))
        rep.step("%s add PointLightEntityData: WebUI carries the override" % label, ok, "keys=%d" % len(o.get("overrides") or []))
        if not run.both("%s alive after add PointLight" % label, 4.0):
            return n, made, False
        o = client_obj(a)
        so = run.server_obj(a)
        print("     after lights: client entities=%s types=%s | server entities=%s types=%s"
              % (o.get("entities"), o.get("types"), so.get("entities"), so.get("entityTypes")), flush=True)
        try:
            part = h.serialize(a)
            types = [i.get("$type") for i in part.get("$instances", [])]
            rep.step("%s server clone holds all three adds" % label,
                     "BoolEntityData" in types and "SpotLightEntityData" in types and "PointLightEntityData" in types,
                     "instances=%d" % len(types))
        except Exception as e:
            rep.step("%s server clone readable" % label, False, str(e)[:140])

    # 3. duplicate through the editor's own Duplicate()
    if with_dup:
        duplicate(a)
        time.sleep(5)
        dups = [g for g in new_guids_since_dup(bp) if g.upper() != a.upper()]
        made.extend(dups)
        d = dups[0] if dups else None
        od = client_obj(d) if d else {}
        rep.step("%s duplicate exists with the adds carried" % label,
                 bool(d) and has_key(od, "#add:" + k_bool) and (not with_lights or has_key(od, "#add:" + k_spot)),
                 "dup=%s keys=%s" % (d, od.get("overrides")))
        if not run.both("%s alive after duplicate" % label, 4.0):
            return n, made, False

    # 4. remove the spot light again (its own #add -> structural remove of an added element)
    if with_lights:
        send_edit(a, op_revert(op_add("components", "SpotLightEntityData", k_spot, {})))
        o, ok = wait_client(a, lambda x: not has_key(x, "#add:" + k_spot))
        rep.step("%s revert SpotLight add: override gone in WebUI" % label, ok, "keys=%s" % o.get("overrides"))
        if not run.both("%s alive after reverting a client-built light" % label, 4.0):
            return n, made, False

    # 5. revert the bool add
    send_edit(a, op_revert(op_add("components", "BoolEntityData", k_bool, {})))
    o, ok = wait_client(a, lambda x: not has_key(x, "#add:" + k_bool))
    rep.step("%s revert Bool add: override gone in WebUI" % label, ok, "keys=%s" % o.get("overrides"))
    if not run.both("%s alive after revert Bool" % label, 4.0):
        return n, made, False

    # 6. remove a STOCK component (the first element of the blueprint's components) and revert it
    stock = stock_component_guid(h, a)
    if stock:
        send_edit(a, op_remove("components", stock))
        o, ok = wait_client(a, lambda x: has_key(x, "#remove:" + stock))
        rep.step("%s remove stock component: WebUI carries #remove" % label, ok, "guid=%s" % stock)
        if not run.both("%s alive after removing a stock component" % label, 4.0):
            return n, made, False
        send_edit(a, op_revert(op_remove("components", stock)))
        o, ok = wait_client(a, lambda x: not has_key(x, "#remove:" + stock))
        rep.step("%s revert stock remove: override gone" % label, ok, "keys=%s" % o.get("overrides"))
        if not run.both("%s alive after reverting the stock remove" % label, 4.0):
            return n, made, False
    else:
        rep.step("%s remove stock component" % label, True, "skipped: no stock component guid found in the serialized root")

    # 7. delete everything this arm made
    for g in made:
        delete(g)
    for g in made:
        wait_client(g, lambda x: not x.get("found"), 15)
    if not run.both("%s alive after delete" % label, 5.0):
        return n, made, False
    gone = [g for g in made if client_obj(g).get("found")]
    rep.step("%s deleted objects gone from the WebUI" % label, not gone, "left=%s" % gone)
    return n, made, True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--addr", default="localhost:8884")
    ap.add_argument("--port", type=int, default=int(os.environ.get("VU_RCON_PORT", "47201")))
    ap.add_argument("--rounds", type=int, default=1)
    ap.add_argument("--vehicle", action="store_true", help="also run the add/revert/delete arm on a BMP2")
    args = ap.parse_args()
    global ADDR
    ADDR = args.addr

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
    n = 0
    for r in range(args.rounds):
        n, _, ok = component_arm(run, STATIC_BP, "r%d static" % r, 6.0 * r, n)
        if not ok:
            return rep.summary()
        if args.vehicle:
            n, _, ok = component_arm(run, VEHICLE_BP, "r%d vehicle" % r, 12.0 + 6.0 * r, n, with_lights=False, networked=True)
            if not ok:
                return rep.summary()
    time.sleep(3)
    end = h.status()
    rep.step("no leaked custom objects (server)", end["custom"] == start["custom"], "%d -> %d" % (start["custom"], end["custom"]))
    if not run.both("alive at the end", 5.0):
        return rep.summary()
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
