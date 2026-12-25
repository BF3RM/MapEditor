#!/usr/bin/env python3
"""Server-realm: the editor's disable paths against STOCK entities that die on Disable/Stop.

    python3 server_disable_guard.py --instance ... --port 47201 [--type CompareBoolEntity] [--control-type BoolEntity] [--kill-control]

FireEvent("Disable") or ("Stop") on a CompareBoolEntity (or a CompareFloatEntity) kills the dedicated
server, stock gamemode entity or not (docs/VERIFICATION.md). The editor fires both on every disable path
(GameObject:Disable, MarkAsDeleted, the Disable/Enable refresh), at entities it did not build, so
EditorEntity:IsEventDenied skips them: ME_CONFIG.EVENT_DENIED_ENTITY_TYPES by type, and -- the denylist
being open-ended -- every LOGIC (non-spatial) entity whose type is not on EVENT_SAFE_LOGIC_ENTITY_TYPES
(EVENT_SKIP_UNMEASURED_LOGIC). DEV_EVENT_TRACE is switched on first, so a death names the type and event
it followed in the server log. This measures the guard on the live server:

    1. mapeditor.probe owners <type>: which editor GameObjects own the live entities of that type.
    2. For every live entity of the type: mapeditor.probe gedisable (EditorEntity:Disable + :Enable through
       the owner's wrapper, or a wrapper built around the entity) -> server alive, denied = true.
    3. The same on the control type (BoolEntity, which survives the events) -> alive, denied = false:
       the guard changes nothing for types not on the list.
    4. For every OWNING GameObject: DisableGameObjectCommand + EnableGameObjectCommand, and for a vanilla
       owner DeleteGameObjectCommand + UndeleteGameObjectCommand (MarkAsDeleted fires Disable at every
       entity of the object) -> alive.
    5. --kill-control (LAST, ends the server): mapeditor.probe fire <type> <id> Disable, the raw event the
       guard withholds; expected to kill the server. Reported as PASS when it does (the control holds) and
       as FAIL when the server survives it (then the guard is guarding against nothing).
"""
import argparse
import json
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report  # noqa: E402


def probe(h, *words):
    r = h.raw("mapeditor.probe", *[str(w) for w in words])
    if not r or r[0] != "OK":
        raise RuntimeError("probe %s -> %r" % (words, r))
    return json.loads(r[1])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--type", default="CompareBoolEntity", help="live entity type the guard denies")
    ap.add_argument("--control-type", default="BoolEntity", help="a type that survives the events")
    ap.add_argument("--kill-control", action="store_true", help="finish with the raw FireEvent(Disable) that kills the server")
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()

    def dead(tag):
        print("DIED: %s (see the last EVENT-TRACE line in the server log for the type and event)" % tag)
        return rep.summary()

    probe(h, "knob", "DEV_EVENT_TRACE", "true")
    owners = probe(h, "owners", args.type)
    ents = owners.get("entities") or []
    rep.step("live %s found" % args.type, len(ents) > 0, "count=%d owned=%d wrapped=%d" % (
        len(ents), sum(1 for e in ents if e.get("owner")), sum(1 for e in ents if e.get("wrapped"))))
    if not ents:
        return rep.summary()

    # 2. the guarded path on every live entity of the denied type
    for e in ents:
        r = probe(h, "gedisable", args.type, e["instanceId"])
        if not h.check(rep, "gedisable %s %s (%s) -> alive" % (args.type, e["instanceId"], r.get("wrapper")), 1.5):
            return dead("gedisable %s" % e["instanceId"])
        rep.step("  guard denied the events", r.get("denied") is True and r.get("handleAlive") is True, json.dumps(r))

    # 3. the control type still gets the events
    ctrl = probe(h, "entities", args.control_type).get("entities") or []
    rep.step("live %s found (control)" % args.control_type, len(ctrl) > 0, "count=%d" % len(ctrl))
    for e in ctrl[:3]:
        r = probe(h, "gedisable", args.control_type, e["instanceId"])
        if not h.check(rep, "gedisable %s %s -> alive" % (args.control_type, e["instanceId"]), 1.5):
            return dead("gedisable control %s" % e["instanceId"])
        rep.step("  control not denied", r.get("denied") is False, json.dumps(r))

    # 4. the editor commands on the owning objects
    seen = set()
    for e in ents:
        g = e.get("owner")
        if not g or g in seen:
            continue
        seen.add(g)
        o = h.object(g)
        tag = "%s (%s, origin %s, %s entities)" % (e.get("ownerName"), g[-6:], e.get("ownerOrigin"), o.get("entities"))
        h.enable(g, False)
        time.sleep(1.0)
        h.enable(g, True)
        if not h.check(rep, "Disable+Enable owner " + tag, 2.5):
            return dead("disable owner " + g)
        if e.get("ownerOrigin") in (1, 4):   # Vanilla / NoHavok: delete = MarkAsDeleted (Disable at every entity)
            h.cmd({"type": "DeleteGameObjectCommand", "sender": "harness", "gameObjectTransferData": {"guid": g}})
            time.sleep(1.0)
            # origin is required: CommandActions:UndeleteGameObject runs SanitizeEnum on it (the WebUI sends it)
            h.cmd({"type": "UndeleteGameObjectCommand", "sender": "harness",
                   "gameObjectTransferData": {"guid": g, "origin": e.get("ownerOrigin")}})
            if not h.check(rep, "Delete+Undelete owner " + tag, 2.5):
                return dead("delete owner " + g)
    if not seen:
        rep.step("no owning GameObject for the live %s (commands not exercised; gedisable covered the path)" % args.type, True)

    # live count unchanged: nothing was destroyed by the walk above
    after = probe(h, "entities", args.type).get("entities") or []
    rep.step("live %s count unchanged" % args.type, len(after) == len(ents), "%d -> %d" % (len(ents), len(after)))

    # 5. the raw event: the control that ends the server
    if args.kill_control:
        e = ents[0]
        print("kill-control: mapeditor.probe fire %s %s Disable (expected to kill the server)" % (args.type, e["instanceId"]))
        try:
            h.raw("mapeditor.probe", "fire", args.type, str(e["instanceId"]), "Disable")
        except Exception as ex:
            print("  (rcon: %s)" % ex)
        time.sleep(4.0)
        alive = h.server_alive()
        rep.step("kill-control: raw FireEvent(Disable) on a stock %s kills the server" % args.type, not alive,
                 "server %s" % ("ALIVE (the guard guards against nothing?)" if alive else "died, as measured before"))
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
