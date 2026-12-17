#!/usr/bin/env python3
"""Run server-realm arms one cold boot each on an isolated instance; one JSON line per arm.

    python3 bisect_runner.py --instance mapeditor2 --out results.jsonl \
        --arm 'name=pallets :: server_asset_delete.py --rounds 3 --members pallet,pallet' \
        --arm 'name=barrel  :: server_asset_delete.py --rounds 2 --members barrel'

Each arm: dev_boot.sh <instance> (restage + boot; a boot that fails is recorded, not retried), then
the scenario with --instance/--port filled in. Verdict = scenario exit code (0 alive, 4 server died)
plus whether the unit is still active afterwards. The server is left running after the last arm.
"""
import argparse
import json
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
PORTS = {"mapeditor": 47201, "mapeditor2": 47202}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--arm", action="append", required=True)
    ap.add_argument("--boot-args", default="")
    a = ap.parse_args()
    inst_dir = os.path.expanduser("~/Games/VeniceUnleashed/" + a.instance)
    port = PORTS.get(a.instance, 47203)
    unit = "vu-%s-server" % a.instance
    for arm in a.arm:
        head, _, cmd = arm.partition("::")
        name = head.strip().split("=", 1)[-1]
        t0 = time.time()
        boot = subprocess.run([os.path.join(HERE, "dev_boot.sh"), a.instance] + a.boot_args.split(),
                              capture_output=True, text=True)
        rec = {"arm": name, "cmd": cmd.strip(), "boot_exit": boot.returncode,
               "started": time.strftime("%F %T", time.localtime(t0))}
        if boot.returncode != 0:
            rec["boot_tail"] = boot.stdout[-400:]
        else:
            words = cmd.split()
            run = subprocess.run([sys.executable, os.path.join(HERE, words[0]), "--instance", inst_dir,
                                  "--port", str(port)] + words[1:], capture_output=True, text=True, timeout=1800)
            rec["exit"] = run.returncode
            rec["tail"] = [l for l in run.stdout.splitlines() if l.strip()][-6:]
            time.sleep(3)
            rec["alive_after"] = subprocess.run(["systemctl", "--user", "is-active", "-q", unit]).returncode == 0
        rec["seconds"] = round(time.time() - t0)
        print(json.dumps(rec), flush=True)
        with open(a.out, "a") as f:
            f.write(json.dumps(rec) + "\n")


if __name__ == "__main__":
    main()
