#!/usr/bin/env python3
"""Server-realm: Apply to Blueprint of a STRUCTURAL add (a runtime-added component), the blueprint
LAYER it lands on, and whether it survives a project save + load.

    python3 server_component_apply.py --instance ... --port 47201 [--type CompareBoolEntityData] [--second BoolEntityData] [--no-reload]

On one spawned static (LoadingPallet):
    spawn A -> add T -> add SECOND -> Apply to Blueprint (A's two adds move onto the blueprint layer:
    instance overrides empty, blueprintOverrides carries both, entity count unchanged) -> spawn sibling B
    (stock blueprint, no overrides of its own: must come up WITH the layer's components) -> value edit on
    B (its clone is rebuilt; the layer must survive the replay) -> delete B -> save the project -> LOAD it
    (round restart; A is respawned from the save with no instance overrides and must come back carrying
    the layer; the layer itself comes back from the save's project_blueprint_layer rows) -> spawn C ->
    Revert blueprint overrides (both ops dropped from the layer; A and C rebuilt stock) -> spawn D (stock)
    -> delete all, engine live-entity leak check, 0 custom objects.
Every step checks the server unit. Needs ME_CONFIG.DEV_RCON_HARNESS on the staged copy. The shared
blueprint container is never written by this path (docs/VERIFICATION.md): the layer is materialised per
instance through the clone path, so what this measures is that path.
"""
import argparse
import json
import os
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report, chain, fresh_guid, op_add  # noqa: E402

STATIC_BP = os.environ.get("ME_STATIC_BP", "Objects/LoadingPallet_01/LoadingPallet_01")
ORIGIN = (140.0, 120.0, -140.0)


def entity_type_of(data_type):
    return data_type[:-4] if data_type.endswith("Data") else data_type


def live_ours(h, entity_type):
    try:
        r = h.raw("mapeditor.probe", "entities", entity_type)
        if not r or r[0] != "OK":
            return []
        return [e for e in json.loads(r[1]).get("entities", []) if (e.get("dataGuid") or "").upper().startswith("ED170122-5E55")]
    except Exception:
        return []


def layer_paths(o):
    """blueprintOverrides as the harness reports it: a path->chain map, or [] when empty."""
    bo = o.get("blueprintOverrides")
    if isinstance(bo, dict):
        return sorted(bo.keys())
    return []


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--type", default="CompareBoolEntityData")
    ap.add_argument("--second", default="BoolEntityData")
    ap.add_argument("--no-reload", action="store_true", help="skip the save + load cycle")
    ap.add_argument("--cold", action="store_true", help="reboot the server (dev server boot) between the save and the load")
    ap.add_argument("--project", default=None, help="project name for the save (default: layer-<run tag>)")
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    bp = h.blueprint(STATIC_BP)
    n = [0]

    def guid():
        n[0] += 1
        return fresh_guid(n[0])

    def dead(tag):
        print("DIED: %s" % tag)
        return rep.summary()

    def add(obj, t, tag):
        key = guid()
        h.edit(obj, op_add("components", t, key, {}))
        try:
            h.wait_override(obj, "object.components#add:" + key, timeout=10)
            rep.step(tag + " recorded", True)
        except TimeoutError:
            errs = []
            try:
                errs = h.errors(clear=True).get("recent") or []
            except Exception:
                pass
            rep.step(tag + " recorded", False, " | ".join(e[-110:] for e in errs[-2:]))
            return None
        return key

    def spawn(tag, dy=0.0):
        g = guid()
        h.spawn(bp, (ORIGIN[0] + n[0] * 4, ORIGIN[1] + dy, ORIGIN[2]), guid=g)
        o = h.wait_object(g)
        if o is None:
            return None, None
        rep.step(tag, True, "entities=%s overrides=%s layer=%s hasClone=%s" % (
            o.get("entities"), o.get("overrides"), len(layer_paths(o)), o.get("hasClone")))
        return g, o

    etypes = sorted(set([entity_type_of(args.type), entity_type_of(args.second)]))
    types = [args.type, args.second]

    # --- A: two adds, then Apply ---------------------------------------------------------------
    a, o = spawn("spawn A")
    if a is None:
        return dead("spawn A")
    base = o["entities"]

    keys = []
    for t in types:
        k = add(a, t, "A add %s" % t)
        if not h.check(rep, "A add %s -> alive" % t, 2.5):
            return dead("add " + t)
        if k is None:
            print("type %s refused; cannot measure the apply" % t)
            h.delete(a)
            return rep.summary()
        keys.append(k)
    o = h.object(a)
    built = o["entities"] - base
    rep.step("A add state", built >= 1, "entities %d -> %d (%d built per the two adds)" % (base, o["entities"], built))
    expect_paths = sorted(".object.components#add:" + k for k in keys)

    h.apply(a)
    time.sleep(1.5)
    if not h.check(rep, "apply -> alive", 3.0):
        return dead("apply")
    o = h.object(a)
    inst = [p for p in (o.get("overrides") or [])]
    lay = layer_paths(o)
    rep.step("apply moved the adds onto the layer", inst == [] and lay == expect_paths,
             "instance=%s layer=%s" % (inst, lay))
    rep.step("A keeps its components after apply", o["entities"] == base + built,
             "entities=%s (base %d + %d)" % (o["entities"], base, built))
    try:
        lr = h.call("mapeditor.layer")
        structural = (lr.get("layers") or {}).get(bp["instanceGuid"].upper(), {}).get("structural") or \
                     (lr.get("layers") or {}).get(bp["instanceGuid"], {}).get("structural") or []
        rep.step("server layer holds the ops", sorted(structural) == expect_paths,
                 "structural=%s appliedBlueprints=%s" % (structural, lr.get("appliedBlueprints")))
    except Exception as e:
        rep.step("server layer holds the ops", False, str(e))

    # --- B: a stock spawn must come up with the layer ---------------------------------------------
    b, ob = spawn("spawn B (sibling after apply)", dy=5.0)
    if b is None:
        return dead("spawn B")
    # the layer is applied on a pumped SetOverrides -> clone -> reinstantiate; give it a moment
    deadline = time.time() + 15
    while time.time() < deadline and (ob.get("entities") != base + built or not ob.get("hasClone")):
        time.sleep(0.5)
        ob = h.object(b)
    rep.step("B carries the layer", ob.get("entities") == base + built and (ob.get("overrides") or []) == [] and layer_paths(ob) == expect_paths,
             "entities=%s (want %d) overrides=%s layer=%s hasClone=%s" % (ob.get("entities"), base + built, ob.get("overrides"), layer_paths(ob), ob.get("hasClone")))

    h.edit(b, chain("excludeFromNearbyObjectDestruction", "Boolean", True, False))
    time.sleep(1.5)
    if not h.check(rep, "B value edit -> alive", 2.5):
        return dead("B value edit")
    ob = h.object(b)
    rep.step("B value edit keeps the layer", ob.get("entities") == base + built and len(ob.get("overrides") or []) == 1,
             "entities=%s overrides=%s" % (ob.get("entities"), ob.get("overrides")))

    h.delete(b)
    h.wait_object(b, present=False)
    if not h.check(rep, "delete B -> alive", 2.5):
        return dead("delete B")

    # --- save + load ------------------------------------------------------------------------------
    if not args.no_reload:
        name = args.project or ("layer-%s" % fresh_guid(0)[-8:])
        h.save(name)
        time.sleep(2.0)
        if not h.check(rep, "save -> alive", 2.0):
            return dead("save")
        heads = h.projects()
        found = [p for p in heads if p.get("projectName") == name]
        rep.step("project saved", bool(found), "projects=%d" % len(heads))

        if args.cold:
            # The strongest form: a cold boot wipes every byte of editor state before the load.
            dev = os.path.join(os.environ.get("DEVENV_ROOT", os.path.expanduser("~/Projects/vu-devenv")), "dev")
            inst = os.path.basename(args.instance.rstrip("/"))
            print("cold reload: %s server boot %s" % (dev, inst))
            rc = subprocess.run([dev, "server", "boot", inst, "--survive", "10"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
            print(rc.stdout[-600:])
            rep.step("cold reload: server rebooted", rc.returncode == 0, "rc=%d" % rc.returncode)
            if rc.returncode != 0:
                return rep.summary()
            h.connect()
        h.call("mapeditor.load", name)
        # the level reloads (a cold server has no running round, so the ext falls back from
        # restartRound to a map-list reload): A disappears with the level, then comes back from the save
        try:
            h.wait_object(a, present=False, timeout=90)
            rep.step("load: level torn down", True)
        except TimeoutError as e:
            rep.step("load: level torn down", False, str(e)[:120])
        oa = None
        try:
            oa = h.wait_object(a, present=True, timeout=240)
        except TimeoutError as e:
            rep.step("load: A respawned from the save", False, str(e)[:120])
        if oa is None:
            if not h.server_alive():
                return dead("load")
        else:
            deadline = time.time() + 20
            while time.time() < deadline and (oa.get("entities") != base + built or not oa.get("hasClone")):
                time.sleep(0.5)
                oa = h.object(a)
            rep.step("load: A respawned from the save", True, "entities=%s overrides=%s layer=%s hasClone=%s" % (
                oa.get("entities"), oa.get("overrides"), layer_paths(oa), oa.get("hasClone")))
            rep.step("load: layer restored and applied to A", oa.get("entities") == base + built and layer_paths(oa) == expect_paths and (oa.get("overrides") or []) == [],
                     "entities=%s (want %d) layer=%s" % (oa.get("entities"), base + built, layer_paths(oa)))
        if not h.check(rep, "load -> alive", 3.0):
            return dead("load")
        h.errors(clear=True)

    # --- C: spawned after the reload also carries it ---------------------------------------------
    c, oc = spawn("spawn C", dy=10.0)
    if c is None:
        return dead("spawn C")
    deadline = time.time() + 15
    while time.time() < deadline and (oc.get("entities") != base + built or not oc.get("hasClone")):
        time.sleep(0.5)
        oc = h.object(c)
    rep.step("C carries the layer", oc.get("entities") == base + built and (oc.get("overrides") or []) == [],
             "entities=%s (want %d) overrides=%s" % (oc.get("entities"), base + built, oc.get("overrides")))

    # --- revert the layer -----------------------------------------------------------------------------
    h.cmd({"type": "RevertBlueprintOverridesCommand", "sender": "harness",
           "gameObjectTransferData": {"guid": a, "blueprintCtrRef": {
               "typeName": bp["typeName"], "name": bp["name"],
               "partitionGuid": bp["partitionGuid"], "instanceGuid": bp["instanceGuid"]}}})
    time.sleep(2.0)
    if not h.check(rep, "revert blueprint -> alive", 3.0):
        return dead("revert blueprint")
    oa, oc = h.object(a), h.object(c)
    deadline = time.time() + 15
    while time.time() < deadline and (oa.get("entities") != base or oc.get("entities") != base):
        time.sleep(0.5)
        oa, oc = h.object(a), h.object(c)
    rep.step("revert: A and C back to stock", oa.get("entities") == base and oc.get("entities") == base and layer_paths(oa) == [],
             "A entities=%s C entities=%s layer=%s" % (oa.get("entities"), oc.get("entities"), layer_paths(oa)))
    d, od = spawn("spawn D (after revert)", dy=15.0)
    if d is None:
        return dead("spawn D")
    time.sleep(1.5)
    od = h.object(d)
    rep.step("D is stock", od.get("entities") == base and (od.get("overrides") or []) == [],
             "entities=%s (want %d)" % (od.get("entities"), base))

    # --- teardown + leak check ------------------------------------------------------------------------
    for g in (a, c, d):
        h.delete(g)
        h.wait_object(g, present=False)
    if not h.check(rep, "delete all -> alive", 3.0):
        return dead("delete all")
    for et in etypes:
        ours = live_ours(h, et)
        rep.step("no leaked %s" % et, not ours, "ours alive: %d" % len(ours))
    # Apply rebuilds EVERY instance of the blueprint, the level's own (vanilla) LoadingPallets
    # included: they become tracked custom objects with a per-instance clone (the same conversion a
    # per-instance edit of a vanilla object does), and Revert leaves them tracked, stock. Those are
    # not leaks of this run; count only objects this run spawned.
    ours = [o for o in h.objects() if o.get("guid", "").startswith("ED170122-5E55")]
    converted = [o for o in h.objects() if not o.get("guid", "").startswith("ED170122-5E55")]
    rep.step("no leaked custom objects of this run", not ours, "ours=%d; vanilla instances converted by apply: %d (entities %s)" % (
        len(ours), len(converted), sorted(set(o.get("entities") for o in converted))))
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
