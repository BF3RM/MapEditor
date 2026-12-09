#!/usr/bin/env python3
"""Server-realm: the full add / edit / second add / remove / revert / re-add / delete cycle for EACH
candidate component type, N rounds, with the engine's own live-entity list as the leak check.

    python3 server_component_sweep.py --instance ... --port 47201 --types CompareBoolEntityData,SpotLightEntityData --rounds 3
    python3 server_component_sweep.py ... --with-apply       # also Apply to Blueprint with a structural add, then Revert

Per type and round, on one spawned static (LoadingPallet):
    add T -> value edit (delete + rebuild from the clone) -> add a second component (BoolEntityData;
    the "structural edit on a built clone" re-clone path) -> remove the second -> structural REVERT
    of the first add (fresh clone, 0 overrides) -> add T again -> delete the object
Every step checks the server unit, and after the delete the engine is asked (mapeditor.probe
entities <TEntity>) whether any entity built from this round's containers is still alive: the
teardown that frees them must be the PARENT entity's, not ours (docs/VERIFICATION.md).

The first death ends the run (the server is gone); the summary names the type and step. A driver
that wants every type measured re-boots and passes the remaining types. Needs ME_CONFIG.DEV_RCON_HARNESS
and (for non-allowlisted types) COMPONENT_ADD_UNRESTRICTED on the staged copy.
"""
import argparse
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report, chain, fresh_guid, op_add, op_remove, op_revert  # noqa: E402

STATIC_BP = os.environ.get("ME_STATIC_BP", "Objects/LoadingPallet_01/LoadingPallet_01")
ORIGIN = (120.0, 120.0, -120.0)
SECOND_TYPE = "BoolEntityData"
DEFAULT_TYPES = ",".join([
    "BoolEntityData", "CompareBoolEntityData", "EventSplitterEntityData", "DelayEntityData",
    "TimerEntityData", "EventGateEntityData", "SpotLightEntityData", "PointLightEntityData",
])


def entity_type_of(data_type):
    return data_type[:-4] if data_type.endswith("Data") else data_type


def live(h, entity_type):
    """Engine-side live entities of a type: {instanceId: dataGuid}. Empty when the type has none (or
    the iterator does not know it)."""
    try:
        r = h.raw("mapeditor.probe", "entities", entity_type)
        if not r or r[0] != "OK":
            return {}
        return {str(e.get("instanceId")): (e.get("dataGuid") or "").upper() for e in json.loads(r[1]).get("entities", [])}
    except Exception:
        return {}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--types", default=DEFAULT_TYPES)
    ap.add_argument("--rounds", type=int, default=1)
    ap.add_argument("--with-apply", action="store_true", help="also Apply to Blueprint with a structural add, then revert the blueprint")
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

    verdict = {}
    for t in [x for x in args.types.split(",") if x]:
        etype = entity_type_of(t)
        verdict[t] = "pending"
        for r in range(1, args.rounds + 1):
            tag = "%s r%d" % (t, r)
            before = live(h, etype)
            a = guid()
            h.spawn(bp, (ORIGIN[0] + n[0] * 4, ORIGIN[1], ORIGIN[2]), guid=a)
            o = h.wait_object(a)
            if o is None:
                return dead(tag + " spawn")
            base = o["entities"]

            key1 = add(a, t, tag + " add")
            if not h.check(rep, tag + " add -> alive", 2.5):
                return dead(tag + " add")
            if key1 is None:
                verdict[t] = "refused (unknown type or not buildable)"
                h.delete(a)
                h.check(rep, tag + " delete (refused add) -> alive", 2.0)
                break
            o = h.object(a)
            built = o["entities"] - base
            rep.step(tag + " add state", True, "entities %d -> %d types=%s" % (base, o["entities"], o.get("entityTypes")))

            h.edit(a, chain("excludeFromNearbyObjectDestruction", "Boolean", True, False))
            time.sleep(1.0)
            if not h.check(rep, tag + " value edit -> alive", 2.5):
                return dead(tag + " value edit")

            key2 = add(a, SECOND_TYPE, tag + " second add")
            if not h.check(rep, tag + " second add -> alive", 2.5):
                return dead(tag + " second add")

            if key2 is not None:
                h.edit(a, op_remove("components", key2))
                time.sleep(1.0)
                if not h.check(rep, tag + " remove second -> alive", 2.5):
                    return dead(tag + " remove second")

            h.edit(a, op_revert(op_add("components", t, key1, {})))
            time.sleep(1.0)
            if not h.check(rep, tag + " revert add -> alive", 2.5):
                return dead(tag + " revert add")
            o = h.object(a)
            still = [p for p in (o.get("overrides") or []) if key1 in p]
            rep.step(tag + " revert state", not still, "entities=%s overrides=%d (%s)" % (
                o.get("entities"), len(o.get("overrides") or []), "add gone" if not still else "add still recorded"))

            key3 = add(a, t, tag + " re-add")
            if not h.check(rep, tag + " re-add -> alive", 2.5):
                return dead(tag + " re-add")

            if args.with_apply and key3 is not None:
                # Apply moves the add onto the blueprint LAYER (not into the shared container):
                # the applier loses the instance override, a stock sibling spawned afterwards
                # comes up with the component, Revert blueprint overrides takes it off again.
                want = ".object.components#add:" + key3
                h.apply(a)
                time.sleep(1.5)
                if not h.check(rep, tag + " apply -> alive", 3.0):
                    return dead(tag + " apply")
                oa = h.object(a)
                lay = sorted((oa.get("blueprintOverrides") or {}).keys()) if isinstance(oa.get("blueprintOverrides"), dict) else []
                rep.step(tag + " apply -> layer", want in lay and want not in (oa.get("overrides") or []),
                         "instance=%s layer=%s entities=%s" % (oa.get("overrides"), lay, oa.get("entities")))
                b = guid()
                h.spawn(bp, (ORIGIN[0] + n[0] * 4, ORIGIN[1] + 5, ORIGIN[2]), guid=b)
                ob = h.wait_object(b)
                if ob is None:
                    return dead(tag + " spawn after apply")
                deadline = time.time() + 15
                while time.time() < deadline and (ob.get("entities") != base + built or not ob.get("hasClone")):
                    time.sleep(0.5)
                    ob = h.object(b)
                rep.step(tag + " sibling carries the layer", ob.get("entities") == base + built and (ob.get("overrides") or []) == [],
                         "entities=%s (want %d) overrides=%s" % (ob.get("entities"), base + built, ob.get("overrides")))
                h.delete(b)
                if not h.check(rep, tag + " delete sibling -> alive", 2.5):
                    return dead(tag + " delete sibling")
                h.cmd({"type": "RevertBlueprintOverridesCommand", "sender": "harness",
                       "gameObjectTransferData": {"guid": a, "blueprintCtrRef": {
                           "typeName": bp["typeName"], "name": bp["name"],
                           "partitionGuid": bp["partitionGuid"], "instanceGuid": bp["instanceGuid"]}}})
                time.sleep(2.0)
                if not h.check(rep, tag + " revert blueprint -> alive", 3.0):
                    return dead(tag + " revert blueprint")
                oa = h.object(a)
                deadline = time.time() + 15
                while time.time() < deadline and oa.get("entities") != base:
                    time.sleep(0.5)
                    oa = h.object(a)
                rep.step(tag + " revert blueprint -> stock", oa.get("entities") == base and not (isinstance(oa.get("blueprintOverrides"), dict) and oa["blueprintOverrides"]),
                         "entities=%s (want %d) layer=%s" % (oa.get("entities"), base, oa.get("blueprintOverrides")))

            h.delete(a)
            h.wait_object(a, present=False)
            if not h.check(rep, tag + " delete -> alive", 2.5):
                return dead(tag + " delete")
            after = live(h, etype)
            ours = [k for k, g in after.items() if g.startswith("ED170122-5E55")]
            rep.step(tag + " no leaked %s" % etype, not ours,
                     "live %d -> %d, ours alive: %d (built per add: %d)" % (len(before), len(after), len(ours), built))
            verdict[t] = "ok (%d round%s, builds %d entit%s on the server)" % (r, "" if r == 1 else "s", built, "y" if built == 1 else "ies")

    st = h.status()
    # Only this run's objects: an Apply earlier on the same boot converts the level's own instances of
    # the blueprint into tracked custom objects (stock after Revert), which are not leaks of this run.
    ours = [o for o in h.objects() if o.get("guid", "").startswith("ED170122-5E55")]
    rep.step("no leaked custom objects of this run", not ours, "ours=%d (all custom=%s clones=%s)" % (len(ours), st.get("custom"), st.get("clones")))
    print("verdict:")
    for t, v in verdict.items():
        print("  %-28s %s" % (t, v))
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
