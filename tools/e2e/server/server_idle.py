#!/usr/bin/env python3
"""Control: do nothing for --seconds and report whether the server is still alive (exit 0) or not (4).

    python3 server_idle.py --instance ... --port 47202 --seconds 180
"""
import argparse
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47202)
    ap.add_argument("--seconds", type=int, default=180)
    a = ap.parse_args()
    h = Harness.from_instance(a.instance, a.port)
    t0 = time.time()
    while time.time() - t0 < a.seconds:
        if not h.server_alive():
            print("  FAIL idle: SERVER DIED after %ds" % (time.time() - t0))
            return 4
        time.sleep(5)
    print("  PASS idle %ds: alive" % a.seconds)
    return 0


if __name__ == "__main__":
    sys.exit(main())
