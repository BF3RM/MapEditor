#!/usr/bin/env python3
"""Live Y of every object whose name contains a substring, read on the SERVER from the entity.

The client cannot answer this: it holds no handle on a networked vehicle, and the replicated box
only refreshes while the native viewport draws. The gravity scripts used to ask the server through
a client->server NetEvent (ProbePositions, removed in 7df13798 with the rest of the probe
scaffolding); they now ask the RCON dev harness directly (`mapeditor.probe positions <needle>`,
ext/Server/DevHarness.lua), which needs ME_CONFIG.DEV_RCON_HARNESS on the staged copy.

VU_INSTANCE (the staged instance dir, for admin.password) and VU_RCON_PORT (default 47201) pick
the server. Returns {last-6-of-guid: y}; {} when the server cannot be asked.
"""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "server"))

_H = None


def server_positions(needle="BMP2"):
    global _H
    try:
        if _H is None:
            from me_rcon import Harness
            _H = Harness.from_instance(os.environ.get("VU_INSTANCE", "/home/powos/Games/VeniceUnleashed/mapeditor"),
                                       int(os.environ.get("VU_RCON_PORT", "47201")))
        r = _H.call("mapeditor.probe", "positions", needle)
    except Exception as e:   # a dead server is the caller's verdict to make, not ours
        print("   [positions] server probe failed: %s" % str(e)[:160], flush=True)
        _H = None
        return {}
    return r if isinstance(r, dict) else {}
