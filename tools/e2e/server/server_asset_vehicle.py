#!/usr/bin/env python3
"""Server-realm: an editor-authored asset refuses a vehicle spawner (docs/workspace/prefabs.md, Vehicles).

    python3 server_asset_vehicle.py --instance ... --port 47202 [--vehicle Vehicles/BMP2/BMP2]
"""
import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47202)
    ap.add_argument("--vehicle", default="Vehicles/BMP2/BMP2")
    args = ap.parse_args()
    h = Harness.from_instance(args.instance, args.port)
    rep = Report()

    try:
        h.asset_create("SAV_" + time.strftime("%H%M%S"), [{"key": "SPAWNER", "typeName": "VehicleSpawnReferenceObjectData",
                                                           "blueprint": h.blueprint(args.vehicle)}])
        refusal = "not refused"
    except RuntimeError as error:
        refusal = str(error)

    rep.step("a spawner member is refused", "cannot have a spawner" in refusal, refusal)
    h.check(rep, "alive after the refusal", 2)

    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
