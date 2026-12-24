#!/usr/bin/env python3
"""Server-realm probe for runtime component adding: run a SEQUENCE of steps against spawned
statics, checking the server after each, and name the step that killed it.

Steps (comma separated, --sequence):
    add:<TypeName>   add a component of that type to the current object
    remove:last      remove the component added last
    value            a value edit on the current object (forces delete + rebuild, no layout change)
    new              spawn a new object and make it current (the next steps apply to it)
    delete           delete the current object

    python3 server_component_probe.py --instance ... --port 47201 --sequence add:BoolEntityData,value
    python3 server_component_probe.py --instance ... --sequence add:BoolEntityData,new,add:BoolEntityData
"""
import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report, chain, fresh_guid, op_add, op_remove  # noqa: E402

STATIC_BP = os.environ.get("ME_STATIC_BP", "Objects/LoadingPallet_01/LoadingPallet_01")
ORIGIN = (80.0, 120.0, -80.0)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--sequence", default="add:BoolEntityData,add:BoolEntityData")
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    bp = h.blueprint(STATIC_BP)
    n = [0]

    def guid():
        n[0] += 1
        return fresh_guid(n[0])

    objs = []

    def spawn():
        g = guid()
        h.spawn(bp, (ORIGIN[0] + len(objs) * 6, ORIGIN[1], ORIGIN[2]), guid=g)
        o = h.wait_object(g)
        objs.append(g)
        return g, o

    cur, o = spawn()
    if not rep.step("spawn", o is not None, "entities=%s" % (o and o["entities"])):
        return rep.summary()
    last_key = None
    for i, step in enumerate(args.sequence.split(",")):
        tag = "step %d %s" % (i, step)
        if step.startswith("add:"):
            t = step[4:]
            last_key = guid()
            h.edit(cur, op_add("components", t, last_key, {}))
            try:
                h.wait_override(cur, "object.components#add:" + last_key, timeout=10)
                rep.step(tag + " recorded", True)
            except TimeoutError as e:
                rep.step(tag + " recorded", False, str(e)[:120])
        elif step == "remove:last":
            h.edit(cur, op_remove("components", last_key))
            time.sleep(1)
        elif step == "value":
            h.edit(cur, chain("excludeFromNearbyObjectDestruction", "Boolean", True, False))
            time.sleep(1)
        elif step == "new":
            cur, o = spawn()
            rep.step(tag, o is not None)
        elif step == "delete":
            h.delete(cur)
            h.wait_object(cur, present=False)
        if not h.check(rep, tag + " -> alive", 3.0):
            return rep.summary()
        if step != "delete":
            o = h.object(cur)
            rep.step(tag + " state", o.get("found") is True, "entities=%s types=%s overrides=%d clone=%s" % (
                o.get("entities"), o.get("entityTypes"), len(o.get("overrides") or []), o.get("hasClone")))
    for g in objs:
        try:
            h.delete(g)
        except Exception:
            pass
    h.check(rep, "alive at end")
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
