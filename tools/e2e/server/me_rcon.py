#!/usr/bin/env python3
"""Drive MapEditor's server-side harness (ext/Server/DevHarness.lua) over RCON.

No client needed: the server executes queued editor commands with nobody connected, so spawn /
edit / delete / vehicle sequences can be run against a cold-booted dedicated server from a shell
and the realm's survival read off its systemd unit. Needs ME_CONFIG.DEV_RCON_HARNESS = true on the
staged copy.

    h = Harness.from_instance('/home/powos/Games/VeniceUnleashed/mapeditor', port=47201)
    bp = h.blueprint('Vehicles/BMP2/BMP2')
    guid = h.spawn(bp, (0, 120, 0))
    h.wait_object(guid)
    h.edit(guid, chain('components.1.vehicleConfig.gravityModifier', 'Float32', -2.0))
    h.delete(guid)
    assert h.server_alive()

The RCON client is PowOS' stdlib-only vu-rcon.py (VU_RCON_PY to override its path).
"""
import json
import os
import re
import subprocess
import sys
import time
import uuid

VU_RCON_PY = os.environ.get("VU_RCON_PY", "/var/lib/powos/src/lib/mods/vu-rcon.py")
sys.path.insert(0, os.path.dirname(VU_RCON_PY))
import importlib.util  # noqa: E402

_spec = importlib.util.spec_from_file_location("vu_rcon", VU_RCON_PY)
vu_rcon = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(vu_rcon)

ROOT_PARENT = {"guid": "00000000-0000-0000-0000-000000000000", "typeName": "custom_root",
               "primaryInstanceGuid": "00000000-0000-0000-0000-000000000000",
               "partitionGuid": "00000000-0000-0000-0000-000000000000"}

_RUN_TAG = "%08X" % (int(time.time()) & 0xFFFFFFFF)


def fresh_guid(index=0):
    """Unique per run: spawning a guid that already exists is silently refused."""
    return "ED170122-5E55-0000-0000-%s%04X" % (_RUN_TAG, index & 0xFFFF)


def transform_at(x, y, z):
    return {"left": {"x": 1, "y": 0, "z": 0}, "up": {"x": 0, "y": 1, "z": 0},
            "forward": {"x": 0, "y": 0, "z": 1}, "trans": {"x": x, "y": y, "z": z}}


def chain(path, type_name, value, old_value=None):
    """Build the WebUI's nested override chain for a dotted path under `object`.

    'components.1.vehicleConfig.gravityModifier' -> {field:'object', type:'GameObjectData',
    value:{field:'components', ...}} with the printable leaf carrying type/value/oldValue.
    Array elements are addressed 1-based by name, as the WebUI sends them."""
    parts = path.split(".")
    leaf = {"field": parts[-1], "type": type_name, "value": value}
    if old_value is not None:
        leaf["oldValue"] = old_value
    node = leaf
    for p in reversed(parts[:-1]):
        node = {"field": p, "value": node}   # intermediate nodes carry no type, as the WebUI sends them
    return {"field": "object", "type": "GameObjectData", "value": node}


def op_add(array_path, type_name, key, fields=None):
    """Structural override: append a new `type_name` container to the array at `array_path`
    (dotted, under `object`), under guid `key`, with initial leaf values
    fields={name: {'type': 'Float32', 'value': 5}}. Recorded as '<path>.<array>#add:<key>'."""
    parts = array_path.split(".")
    node = {"field": parts[-1], "op": "add", "typeName": type_name, "key": key, "fields": fields or {}}
    for p in reversed(parts[:-1]):
        node = {"field": p, "value": node}
    return {"field": "object", "type": "GameObjectData", "value": node}


def op_remove(array_path, element_guid):
    """Structural override: remove the element whose instanceGuid is `element_guid` from the array
    at `array_path`. Recorded as '<path>.<array>#remove:<guid>'."""
    parts = array_path.split(".")
    node = {"field": parts[-1], "op": "remove", "guid": element_guid}
    for p in reversed(parts[:-1]):
        node = {"field": p, "value": node}
    return {"field": "object", "type": "GameObjectData", "value": node}


def op_revert(chain):
    """The structural REVERT of an op_add/op_remove chain: the same chain with `revert: true` on its
    op node. The ext drops the recorded '#add:'/'#remove:' override and re-clones from the shared
    blueprint, replaying what remains (GameObject:SetOverrides). This is what the WebUI's undo and
    the Overrides panel send for an array op (modules/StructuralOverrides.ts invertStructuralChain)."""
    import copy
    out = copy.deepcopy(chain)
    node = out
    while isinstance(node, dict):
        if node.get("op") in ("add", "remove"):
            if node.get("revert"):
                del node["revert"]
            else:
                node["revert"] = True
            return out
        node = node.get("value")
    raise ValueError("op_revert: chain has no structural node")


class Harness:
    def __init__(self, host, port, password, instance=None, unit=None):
        self.host, self.port, self.password = host, int(port), password
        self.instance = instance
        self.unit = unit or ("vu-%s-server" % os.path.basename(instance.rstrip("/")) if instance else None)
        self.rcon = None
        self.connect()

    @classmethod
    def from_instance(cls, instance, port, host="127.0.0.1"):
        startup = os.path.join(instance, "Admin", "Startup.txt")
        pw = None
        with open(startup) as f:
            for line in f:
                m = re.match(r'^admin\.password\s+"(.*)"', line.strip())
                if m:
                    pw = m.group(1)
        if pw is None:
            raise SystemExit("no admin.password in %s" % startup)
        return cls(host, port, pw, instance=instance)

    def connect(self):
        if self.rcon is not None:
            self.rcon.close()
        self.rcon = vu_rcon.Rcon(self.host, self.port, self.password, timeout=20).login()

    # --- raw ---------------------------------------------------------------------------------
    def raw(self, *words):
        try:
            return self.rcon.command(*words)
        except (OSError, IOError):
            self.connect()
            return self.rcon.command(*words)

    def call(self, name, *args):
        """mapeditor.* command -> parsed JSON (raises on an error word)."""
        r = self.raw(name, *[str(a) for a in args])
        if not r or r[0] != "OK":
            raise RuntimeError("%s %s -> %r" % (name, args, r))
        if len(r) == 1:
            return None
        try:
            return json.loads(r[1])
        except ValueError:
            return r[1:]

    # --- liveness ----------------------------------------------------------------------------
    def server_alive(self):
        # A server in a container (vu-devenv docker/gpu-client): its container is the unit, plus a ping, since
        # a wedged server keeps the container running.
        box = os.environ.get("VU_SERVER_CONTAINER")
        if box:
            r = subprocess.run(["podman", "inspect", "-f", "{{.State.Running}}", box], capture_output=True, text=True)
            if r.stdout.strip() != "true":
                return False
            try:
                return self.raw("mapeditor.ping")[:2] == ["OK", "pong"]
            except Exception:
                return False
        if self.unit:
            return subprocess.run(["systemctl", "--user", "is-active", "-q", self.unit]).returncode == 0
        try:
            return self.raw("mapeditor.ping")[:2] == ["OK", "pong"]
        except Exception:
            return False

    # --- harness commands --------------------------------------------------------------------
    def ping(self):
        return self.raw("mapeditor.ping")

    def status(self):
        return self.call("mapeditor.status")

    def errors(self, clear=False):
        return self.call("mapeditor.errors", *(["clear"] if clear else []))

    def objects(self, substring=None):
        return self.call("mapeditor.objects", *([substring] if substring else []))

    def object(self, guid):
        return self.call("mapeditor.object", guid)

    def blueprint(self, name):
        bp = self.call("mapeditor.blueprint", name)
        if not bp.get("found"):
            raise RuntimeError("blueprint not loaded on this level: %s" % name)
        return bp

    def cmd(self, command):
        return self.call("mapeditor.cmd", json.dumps(command))

    def cmds(self, commands):
        return self.call("mapeditor.cmds", json.dumps(commands))

    def save(self, name):
        return self.call("mapeditor.save", name)

    def projects(self):
        return self.call("mapeditor.projects")

    # --- editor prefabs (PrefabManager via mapeditor.prefab) -----------------------------------
    def prefab_save(self, name, guids):
        return self.call("mapeditor.prefab", "save", name, json.dumps(list(guids)))

    def prefab_list(self):
        return self.call("mapeditor.prefab", "list")

    def prefab_get(self, name):
        return self.call("mapeditor.prefab", "get", name)

    def prefab_place(self, name, pos):
        return self.call("mapeditor.prefab", "place", name, json.dumps(transform_at(*pos)))

    def prefab_update(self, instance_id):
        return self.call("mapeditor.prefab", "update", instance_id)

    def prefab_revert(self, instance_id):
        return self.call("mapeditor.prefab", "revert", instance_id)

    def prefab_delete(self, name):
        return self.call("mapeditor.prefab", "delete", name)

    def prefab_instances(self, name):
        return self.call("mapeditor.prefab", "instances", name)

    # --- editor-authored assets (AssetManager via mapeditor.asset) ------------------------------
    def asset(self, verb, *args):
        return self.call("mapeditor.asset", verb, *[a if isinstance(a, str) else json.dumps(a) for a in args])

    def asset_create(self, name, members=None, connections=None):
        args = [name]
        if members is not None or connections is not None:
            args += [members or [], connections or []]
        return self.asset("create", *args)

    def asset_edit(self, name, ops):
        return self.asset("edit", name, ops)

    def asset_place(self, name, pos, guid=None):
        args = [name, transform_at(*pos)] + ([guid] if guid else [])
        return self.asset("place", *args)["guid"]

    def asset_instances(self, name):
        return self.asset("instances", name)

    def asset_get(self, name):
        return self.asset("get", name)

    def asset_built(self, name):
        return self.asset("built", name)

    def entity_count(self, entity_type):
        return self.call("mapeditor.probe", "entities", entity_type)["count"]

    def serialize(self, guid):
        out, offset = "", 1
        while True:
            r = self.raw("mapeditor.serialize", guid, str(offset))
            if not r or r[0] != "OK":
                raise RuntimeError("serialize %s -> %r" % (guid, r))
            total, nxt, piece = int(r[1]), int(r[2]), r[3]
            out += piece
            if nxt == 0:
                break
            offset = nxt
        assert len(out) == total, (len(out), total)
        return json.loads(out)

    # --- editor verbs (the same JSON the WebUI sends) -----------------------------------------
    def spawn_command(self, bp, guid, pos, variation=0, overrides=None, parent=None):
        gotd = {"guid": guid, "name": bp["name"],
                "blueprintCtrRef": {"typeName": bp["typeName"], "name": bp["name"],
                                    "partitionGuid": bp["partitionGuid"], "instanceGuid": bp["instanceGuid"]},
                "parentData": parent or ROOT_PARENT, "transform": transform_at(*pos),
                "variation": variation, "isDeleted": False, "isEnabled": True}
        if overrides is not None:
            gotd["overrides"] = overrides
        return {"type": "SpawnGameObjectCommand", "sender": "harness", "gameObjectTransferData": gotd}

    def spawn(self, bp, pos, guid=None, variation=0, overrides=None):
        guid = guid or fresh_guid(int(time.time() * 1000) & 0xFFFF)
        self.cmd(self.spawn_command(bp, guid, pos, variation, overrides))
        return guid

    def delete(self, guid):
        return self.cmd({"type": "DeleteGameObjectCommand", "sender": "harness",
                         "gameObjectTransferData": {"guid": guid}})

    def edit(self, guid, *chains):
        return self.cmd({"type": "SetEBXFieldCommand", "sender": "harness",
                         "gameObjectTransferData": {"guid": guid, "overrides": list(chains)}})

    def apply(self, guid):
        return self.cmd({"type": "ApplyBlueprintOverridesCommand", "sender": "harness",
                         "gameObjectTransferData": {"guid": guid, "overrides": []}})

    def move(self, guid, pos):
        return self.cmd({"type": "SetTransformCommand", "sender": "harness",
                         "gameObjectTransferData": {"guid": guid, "transform": transform_at(*pos)}})

    def enable(self, guid, on=True):
        return self.cmd({"type": "EnableGameObjectCommand" if on else "DisableGameObjectCommand",
                         "sender": "harness", "gameObjectTransferData": {"guid": guid}})

    def set_variation(self, guid, variation):
        return self.cmd({"type": "SetVariationCommand", "sender": "harness",
                         "gameObjectTransferData": {"guid": guid, "variation": variation}})

    # --- waiting -----------------------------------------------------------------------------
    def wait_object(self, guid, present=True, timeout=20):
        """Wait until the object exists (present=True) or is gone/deleted (present=False)."""
        deadline = time.time() + timeout
        last = None
        while time.time() < deadline:
            try:
                o = self.object(guid)
            except Exception as e:
                last = e
                if not self.server_alive():
                    return None
                time.sleep(1)
                continue
            found = bool(o.get("found")) and not o.get("isDeleted")
            if found == present:
                return o
            last = o
            time.sleep(0.5)
        raise TimeoutError("object %s present=%s not reached: %r" % (guid, present, last))

    def wait_override(self, guid, path, timeout=20):
        """Wait until an override is recorded under `path` ('object.a.b'); the ext stores the key
        with a leading dot ('.object.a.b', EBXManager:SetField builds it from '' + '.' + field)."""
        deadline = time.time() + timeout
        want = path.lstrip(".")
        o = {}
        while time.time() < deadline:
            o = self.object(guid)
            have = [p.lstrip(".") for p in (o.get("overrides") or [])]
            if o.get("found") and want in have:
                return o
            time.sleep(0.5)
        raise TimeoutError("override %s on %s never recorded (%r)" % (path, guid, o.get("overrides")))

    def settle(self, seconds=2.0):
        time.sleep(seconds)
        return self.server_alive()

    def check(self, rep, tag, seconds=2.0):
        """Settle, then one Report step: alive (with any new error lines) or SERVER DIED."""
        ok = self.settle(seconds)
        new = []
        if ok:
            try:
                new = self.errors(clear=True).get("recent") or []
            except Exception as e:
                ok = self.server_alive()
                new = ["harness: %s" % e] if ok else []
        detail = "SERVER DIED" if not ok else (("errors: " + " | ".join(e[:100] for e in new[-3:])) if new else "")
        return rep.step(tag, ok, detail)


class Report:
    """PASS/FAIL lines plus an exit code; names the first step that killed the realm."""

    def __init__(self):
        self.steps = []

    def step(self, name, ok, detail=""):
        self.steps.append((name, ok, detail))
        print("  %s %-44s %s" % ("PASS" if ok else "FAIL", name, detail), flush=True)
        return ok

    def summary(self):
        failed = [s for s in self.steps if not s[1]]
        print("%d steps, %d failed" % (len(self.steps), len(failed)))
        return 1 if failed else 0


if __name__ == "__main__":
    # One command by hand:  me_rcon.py <instance dir> <rcon port> <word> [word ...]  -> the raw reply words.
    if len(sys.argv) < 4:
        raise SystemExit("usage: me_rcon.py <instance dir> <rcon port> <command> [args ...]")
    print(json.dumps(Harness.from_instance(sys.argv[1], int(sys.argv[2])).raw(*sys.argv[3:])))
