#!/usr/bin/env python3
"""Server-realm: vehicles in an editor-authored asset, and an event connection that DOES something.

    python3 server_asset_vehicle.py --instance ... --port 47202 [--rounds 2] [--vehicle Vehicles/BMP2/BMP2]

A vehicle cannot be spawned networked from anything built at runtime (docs/bake-pipeline.md §11), so
an asset carries a vehicle the way a level does: a VehicleSpawnReferenceObjectData member whose
blueprint is the vehicle. The spawner entity spawns the vehicle through the engine's own path.
Per round:
    asset = [spawner(BMP2, initialAutoSpawn=true)] -> place -> the engine's live vehicle count rises
    asset v2 = [spawner(initialAutoSpawn=false), DelayEntityData(delay 1)] + event Delay.Out ->
    spawner.Spawn -> respawned instance spawns NO vehicle by itself -> fire In on the live
    DelayEntity (mapeditor.probe fire) -> a vehicle appears ~1 s later: the authored wiring ran
    -> delete the instance -> server alive.
The vehicle entity type is read off the first spawn (whatever type the count rose in).
"""
import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report  # noqa: E402

VEHICLE_TYPES = ["ServerVehicleEntity", "ServerSoldierEntity"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47202)
    ap.add_argument("--rounds", type=int, default=2)
    ap.add_argument("--vehicle", default="Vehicles/BMP2/BMP2")
    args = ap.parse_args()
    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    v = h.blueprint(args.vehicle)
    vref = {"instanceGuid": v["instanceGuid"], "partitionGuid": v["partitionGuid"], "name": args.vehicle, "typeName": v["typeName"]}
    h.errors(clear=True)

    for r in range(args.rounds):
        tag = "r%d" % r
        name = "SAV_%s_%d" % (time.strftime("%H%M%S"), r)
        before = h.entity_count("ServerVehicleEntity")
        h.asset_create(name, [{"key": "SPAWNER", "typeName": "VehicleSpawnReferenceObjectData", "blueprint": vref,
                               "fields": {"initialAutoSpawn": {"type": "Boolean", "value": True}}}])
        built = h.asset_built(name)
        rep.step(tag + " spawner member built", built["members"][0]["type"] == "VehicleSpawnReferenceObjectData" and
                 built["members"][0].get("blueprint") == args.vehicle, str(built["members"])[:160])
        g = h.asset_place(name, (100.0 + 12 * r, 120.0, -100.0))
        h.wait_object(g)
        time.sleep(6)
        after = h.entity_count("ServerVehicleEntity")
        rep.step(tag + " the spawner spawned the vehicle", after == before + 1, "%d -> %d" % (before, after))
        if not h.check(rep, tag + " alive after auto spawn", 2):
            break

        e = h.asset_edit(name, [
            {"op": "setField", "key": "SPAWNER", "field": "initialAutoSpawn", "type": "Boolean", "value": False},
            {"op": "addMember", "member": {"key": "DELAY", "typeName": "DelayEntityData",
                                           "fields": {"delay": {"type": "Float32", "value": 1.0}}}},
            {"op": "connect", "connection": {"kind": "event", "source": "DELAY", "sourceField": "Out",
                                             "target": "SPAWNER", "targetField": "Spawn"}},
        ])
        time.sleep(6)
        base = h.entity_count("ServerVehicleEntity")
        delays = h.call("mapeditor.probe", "entities", "DelayEntity")["entities"]
        ours = [d for d in delays if (d.get("dataGuid") or "").upper() in {m["guid"].upper() for m in h.asset_built(name)["members"]}]
        rep.step(tag + " v2 built: a live DelayEntity from the asset", len(ours) >= 1, "%d of %d" % (len(ours), len(delays)))
        if ours:
            h.call("mapeditor.probe", "fire", "DelayEntity", ours[0]["instanceId"], "In")
            time.sleep(4)
            fired = h.entity_count("ServerVehicleEntity")
            rep.step(tag + " event wiring ran: Delay.Out -> Spawn spawned a vehicle", fired == base + 1,
                     "%d -> %d" % (base, fired))
        if not h.check(rep, tag + " alive after fire", 2):
            break

        h.delete(g)
        if not h.check(rep, tag + " alive after delete", 4):
            break

    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
