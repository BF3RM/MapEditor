#!/usr/bin/env python3
"""Server-realm spawn sweep: spawn every loaded blueprint (filterable), one at a time, delete it,
and record per blueprint whether it spawned, how many entities it produced, which errors it
logged, and whether the server survived. Resumable: results go to a JSONL file and blueprints
already recorded are skipped, so a run that kills the server can be continued after a reboot.

    python3 server_spawn_sweep.py --instance ~/Games/VeniceUnleashed/mapeditor --port 47201 \
        --filter Objects/ --types ObjectBlueprint,PrefabBlueprint --limit 200 --out sweep.jsonl
"""
import argparse
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, fresh_guid  # noqa: E402

ORIGIN = (-80.0, 130.0, -80.0)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--filter", default="")
    ap.add_argument("--types", default="ObjectBlueprint,PrefabBlueprint,VehicleBlueprint,EffectBlueprint,SpatialPrefabBlueprint")
    ap.add_argument("--limit", type=int, default=0)
    ap.add_argument("--out", default="/tmp/me/spawn_sweep.jsonl")
    args = ap.parse_args()

    done = set()
    if os.path.exists(args.out):
        for line in open(args.out):
            try:
                done.add(json.loads(line)["name"])
            except Exception:
                pass

    h = Harness.from_instance(args.instance, args.port)
    types = set(t for t in args.types.split(",") if t)
    bps = [b for b in h.call("mapeditor.blueprints", *([args.filter] if args.filter else []))
           if b["typeName"] in types and b["name"] not in done]
    bps.sort(key=lambda b: b["name"])
    if args.limit:
        bps = bps[:args.limit]
    print("%d blueprints to sweep (%d already recorded)" % (len(bps), len(done)), flush=True)

    out = open(args.out, "a")
    counts = {"ok": 0, "nospawn": 0, "died": 0, "errors": 0}
    n = 0
    h.errors(clear=True)
    for i, bp in enumerate(bps):
        guid = fresh_guid(n); n += 1
        rec = {"name": bp["name"], "type": bp["typeName"], "guid": guid}
        t0 = time.time()
        try:
            h.spawn(bp, (ORIGIN[0] + (i % 10) * 6, ORIGIN[1], ORIGIN[2] + (i // 10 % 10) * 6), guid=guid)
            o = h.wait_object(guid, timeout=12)
        except TimeoutError:
            o = None
        except Exception as e:
            o = None
            rec["exception"] = str(e)[:200]
        alive = h.server_alive()
        if not alive:
            rec["result"] = "died"
            counts["died"] += 1
            out.write(json.dumps(rec) + "\n"); out.flush()
            print("DIED on %s" % bp["name"], flush=True)
            return 1
        if o is None:
            rec["result"] = "nospawn"
            counts["nospawn"] += 1
        else:
            rec["result"] = "ok"
            rec["entities"] = o["entities"]
            rec["children"] = o["children"]
            counts["ok"] += 1
            try:
                h.delete(guid)
                h.wait_object(guid, present=False, timeout=12)
            except Exception as e:
                rec["delete_error"] = str(e)[:120]
        if not h.server_alive():
            rec["result"] = "died-on-delete"
            counts["died"] += 1
            out.write(json.dumps(rec) + "\n"); out.flush()
            print("DIED deleting %s" % bp["name"], flush=True)
            return 1
        errs = h.errors(clear=True).get("recent") or []
        if errs:
            rec["errors"] = [e[:160] for e in errs[-4:]]
            counts["errors"] += 1
        rec["ms"] = int((time.time() - t0) * 1000)
        out.write(json.dumps(rec) + "\n"); out.flush()
        print("%4d/%d %-9s %-60s ent=%s %s" % (i + 1, len(bps), rec["result"], bp["name"][:60], rec.get("entities", "-"),
                                               ("ERR " + rec["errors"][-1][:70]) if rec.get("errors") else ""), flush=True)
    print("done:", counts)
    return 0


if __name__ == "__main__":
    sys.exit(main())
