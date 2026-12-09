#!/usr/bin/env python3
"""Server-realm: the structural REVERT the WebUI sends for undo / Overrides-panel revert of a
component add or remove (the op node re-sent with `revert: true`).

    spawn a static -> add a BoolEntityData (entities +1, '#add:' recorded) -> REVERT the add
    (override gone, entities back to the base count, object alive) -> add again -> remove a stock
    component ('#remove:' recorded) -> REVERT the remove (override gone; the add stays) -> revert
    the add too (object vanilla again: 0 overrides, base entity count) -> delete

Every step checks the server unit. Each revert is a TEARDOWN of an object carrying an entity
built from a runtime container, which is the operation that killed the realm for non-allowlisted
types (docs/VERIFICATION.md), so this is the scenario that says whether a revert is safe for the
allowlisted BoolEntityData. Needs ME_CONFIG.DEV_RCON_HARNESS on the staged copy.
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report, fresh_guid, op_add, op_remove, op_revert  # noqa: E402

STATIC_BP = os.environ.get("ME_STATIC_BP", "Objects/LoadingPallet_01/LoadingPallet_01")
ORIGIN = (60.0, 120.0, -60.0)
ADD_TYPE = os.environ.get("ME_ADD_TYPE", "BoolEntityData")


def overrides_of(o):
    return [p.lstrip(".") for p in (o.get("overrides") or [])]


def wait_override_gone(h, guid, path, timeout=10):
    import time
    deadline = time.time() + timeout
    want = path.lstrip(".")
    o = {}
    while time.time() < deadline:
        o = h.object(guid)
        if o.get("found") and want not in overrides_of(o):
            return o
        time.sleep(0.5)
    return None


def stock_component_guid(h, guid):
    """instanceGuid of a stock component on the object's blueprint root, from the serialized clone
    (or the original partition when there is no clone yet): the first element of object.components."""
    import json
    raw = h.serialize(guid)
    try:
        part = json.loads(raw) if isinstance(raw, str) else raw
    except Exception:
        return None
    def ref_guid(c):
        # A serialized reference is {"$partitionGuid", "$instanceGuid"} (possibly under "$value").
        if not isinstance(c, dict):
            return None
        for k in ("$instanceGuid", "instanceGuid"):
            if c.get(k):
                return c[k]
        return ref_guid(c.get("$value"))

    for inst in part.get("$instances", []):
        fields = inst.get("$fields") or {}
        comps = fields.get("components") or fields.get("Components")
        if not isinstance(comps, dict):
            continue
        for c in comps.get("$value") or []:
            g = ref_guid(c)
            if g:
                return g
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--rounds", type=int, default=1)
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    bp = h.blueprint(STATIC_BP)
    start = h.status()
    n = 0

    for r in range(args.rounds):
        a = fresh_guid(n); n += 1
        h.spawn(bp, (ORIGIN[0] + r * 10, ORIGIN[1], ORIGIN[2]), guid=a)
        o = h.wait_object(a)
        if not rep.step("round %d spawn" % r, o is not None and o["entities"] > 0, "entities=%s" % (o and o["entities"])):
            return rep.summary()
        base = o["entities"]

        # 1. add, then revert the add
        key = fresh_guid(n); n += 1
        add_chain = op_add("components", ADD_TYPE, key, {"defaultValue": {"type": "Boolean", "value": True}})
        h.edit(a, add_chain)
        try:
            o = h.wait_override(a, "object.components#add:" + key, timeout=10)
            rep.step("round %d add recorded" % r, True, "entities=%s" % o.get("entities"))
        except TimeoutError as e:
            rep.step("round %d add recorded" % r, False, str(e)[:140])
            return rep.summary()
        if not h.check(rep, "round %d alive after add" % r, 3.0):
            return rep.summary()
        o = h.object(a)
        rep.step("round %d entities grew" % r, o["entities"] > base, "%s -> %s" % (base, o["entities"]))

        h.edit(a, op_revert(add_chain))
        o = wait_override_gone(h, a, "object.components#add:" + key)
        rep.step("round %d revert add: override gone" % r, o is not None, "overrides=%s" % (o and overrides_of(o)))
        if not h.check(rep, "round %d alive after revert add (teardown of a runtime entity)" % r, 4.0):
            return rep.summary()
        o = h.object(a)
        rep.step("round %d entities back to base" % r, o.get("found") and o["entities"] == base,
                 "%s (base %s) types=%s" % (o.get("entities"), base, o.get("entityTypes")))

        # 2. add again, remove a stock component, revert the remove, then the add
        key2 = fresh_guid(n); n += 1
        add2 = op_add("components", ADD_TYPE, key2, {})
        h.edit(a, add2)
        try:
            h.wait_override(a, "object.components#add:" + key2, timeout=10)
            rep.step("round %d second add recorded" % r, True)
        except TimeoutError as e:
            rep.step("round %d second add recorded" % r, False, str(e)[:140])
            return rep.summary()
        if not h.check(rep, "round %d alive after second add" % r, 3.0):
            return rep.summary()

        stock = stock_component_guid(h, a)
        if not rep.step("round %d found a stock component to remove" % r, stock is not None, str(stock)):
            return rep.summary()
        rm = op_remove("components", stock)
        h.edit(a, rm)
        try:
            o = h.wait_override(a, "object.components#remove:" + stock, timeout=10)
            rep.step("round %d remove recorded" % r, True, "overrides=%s" % overrides_of(o))
        except TimeoutError as e:
            rep.step("round %d remove recorded" % r, False, str(e)[:140])
        if not h.check(rep, "round %d alive after remove" % r, 3.0):
            return rep.summary()

        h.edit(a, op_revert(rm))
        o = wait_override_gone(h, a, "object.components#remove:" + stock)
        rep.step("round %d revert remove: override gone, add kept" % r,
                 o is not None and ("object.components#add:" + key2) in overrides_of(o),
                 "overrides=%s" % (o and overrides_of(o)))
        if not h.check(rep, "round %d alive after revert remove" % r, 4.0):
            return rep.summary()

        h.edit(a, op_revert(add2))
        o = wait_override_gone(h, a, "object.components#add:" + key2)
        rep.step("round %d revert last add: vanilla again" % r, o is not None and len(overrides_of(o)) == 0,
                 "overrides=%s entities=%s" % (o and overrides_of(o), o and o.get("entities")))
        if not h.check(rep, "round %d alive after reverting everything" % r, 4.0):
            return rep.summary()
        o = h.object(a)
        rep.step("round %d entities back to base after full revert" % r, o.get("found") and o["entities"] == base,
                 "%s (base %s)" % (o.get("entities"), base))

        h.delete(a)
        h.wait_object(a, present=False)
        if not h.check(rep, "round %d alive after delete" % r, 3.0):
            return rep.summary()

    end = h.status()
    rep.step("no leaked custom objects", end.get("custom", 0) <= start.get("custom", 0),
             "%s -> %s" % (start.get("custom"), end.get("custom")))
    rep.step("no leaked clones", end.get("clones", 0) <= start.get("clones", 0),
             "%s -> %s" % (start.get("clones"), end.get("clones")))
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
