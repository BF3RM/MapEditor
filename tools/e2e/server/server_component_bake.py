#!/usr/bin/env python3
"""Server-realm: does a blueprint LAYER (a component add Applied to Blueprint) reach the BAKE, and does
Revert give the level its own objects back?

    python3 server_component_bake.py --instance ... --port 47201 [--type CompareBoolEntityData] [--second BoolEntityData]

The bake path for a project is host-side: tools/export_save.py reads mod.db into the JSON file
LevelLoaderGen consumes, and LevelLoaderGen's ebx_json.build_override_partitions turns the save's
per-instance overlay rows (project_ebx) into the override partitions the superbundle is built from.
The layer itself is persisted in project_blueprint_layer, which only the editor reads back on load;
so what has to hold is that EVERY instance of a layered blueprint -- the applier (its overrides are
empty after Apply) and the level's own instances (never had any) -- gets an overlay row carrying the
added member. Before this scenario's fix, SaveClonedBlueprints wrote a row only for instances with
overrides of their own, and the baked level would have dropped every Applied component.

On one spawned static (LoadingPallet):
    spawn A -> add T -> add SECOND -> Apply (layer carries both; the level's own LoadingPallets are
    rebuilt as tracked custom objects: `probe replaced` lists the vanilla objects they replaced) ->
    `probe joinlayer` (what a client joining now would be sent) -> save -> export_save.py on the
    instance's mod.db -> the export carries an ebx row for A AND for each replaced vanilla instance,
    each naming both component types; blueprintLayer section carries the two paths -> LevelLoaderGen's
    build_override_partitions (when ~/Projects/LevelLoaderGen is present) resolves A's row into an
    override partition that still names both types -> Revert blueprint overrides -> A back to stock,
    the replaced vanilla objects are the level's own again (origin Vanilla, undeleted, no clone;
    `probe replaced` empty; custom/clone counts back to the pre-run baseline) -> delete A -> leak check.
Every step checks the server unit. Needs ME_CONFIG.DEV_RCON_HARNESS on the staged copy.
Not measured here: building the superbundle (Rime) and loading the generated mod in a realm
(tools/bake_run.sh stage 2 and bake_verify_e2e.py stage 3, which needs a client).
"""
import argparse
import json
import os
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from me_rcon import Harness, Report, fresh_guid, op_add  # noqa: E402

STATIC_BP = os.environ.get("ME_STATIC_BP", "Objects/LoadingPallet_01/LoadingPallet_01")
ORIGIN = (160.0, 120.0, -160.0)
RUN_PREFIX = "ED170122-5E55"


def entity_type_of(data_type):
    return data_type[:-4] if data_type.endswith("Data") else data_type


def live_ours(h, entity_type):
    try:
        r = h.raw("mapeditor.probe", "entities", entity_type)
        if not r or r[0] != "OK":
            return []
        return [e for e in json.loads(r[1]).get("entities", []) if (e.get("dataGuid") or "").upper().startswith(RUN_PREFIX)]
    except Exception:
        return []


def layer_paths(o):
    bo = o.get("blueprintOverrides")
    return sorted(bo.keys()) if isinstance(bo, dict) else []


def probe(h, *words):
    r = h.raw("mapeditor.probe", *words)
    if not r or r[0] != "OK":
        raise RuntimeError("probe %s: %s" % (" ".join(words), r))
    return json.loads(r[1])


def find_export_tool(instance):
    candidates = [
        os.path.join(instance, "Admin", "Mods", "MapEditor", "tools", "export_save.py"),
        os.path.expanduser("~/Games/VeniceUnleashed/instance/Admin/Mods/MapEditor/tools/export_save.py"),
    ]
    for c in candidates:
        if os.path.exists(c):
            return c
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--instance", required=True)
    ap.add_argument("--port", type=int, default=47201)
    ap.add_argument("--type", default="CompareBoolEntityData")
    ap.add_argument("--second", default="BoolEntityData")
    ap.add_argument("--project", default=None, help="project name for the save (default: bake-<run tag>)")
    ap.add_argument("--levelloadergen", default=os.path.expanduser("~/Projects/LevelLoaderGen"))
    ap.add_argument("--out", default=None, help="where to write the exported JSON (default: a temp dir)")
    args = ap.parse_args()

    h = Harness.from_instance(args.instance, args.port)
    rep = Report()
    bp = h.blueprint(STATIC_BP)
    n = [0]
    types = [args.type, args.second]
    etypes = sorted(set(entity_type_of(t) for t in types))

    def guid():
        n[0] += 1
        return fresh_guid(n[0])

    def dead(tag):
        print("DIED: %s" % tag)
        return rep.summary()

    def add(obj, t, tag):
        key = guid()
        h.edit(obj, op_add("components", t, key, {}))
        try:
            h.wait_override(obj, "object.components#add:" + key, timeout=10)
            rep.step(tag + " recorded", True)
        except TimeoutError:
            rep.step(tag + " recorded", False)
            return None
        return key

    # --- baseline ------------------------------------------------------------------------------------
    st0 = h.status()
    vanilla0 = [o for o in h.objects("LoadingPallet") if not o.get("guid", "").startswith(RUN_PREFIX)]
    # per-object entity counts as the editor tracked them at level load: what a restored vanilla object
    # must report again (the level's objects are not all tracked with the same count; compare per guid)
    ent0 = {o["guid"].upper(): o.get("entities") for o in vanilla0}
    rep.step("baseline", True, "custom=%s clones=%s replacedVanilla=%s level LoadingPallets=%d (origins %s)" % (
        st0.get("custom"), st0.get("clones"), st0.get("replacedVanilla"), len(vanilla0), sorted(set(o.get("origin") for o in vanilla0))))

    # --- A: two adds, Apply ---------------------------------------------------------------------------
    a = guid()
    h.spawn(bp, (ORIGIN[0] + n[0] * 4, ORIGIN[1], ORIGIN[2]), guid=a)
    o = h.wait_object(a)
    if o is None:
        return dead("spawn A")
    base = o["entities"]
    rep.step("spawn A", True, "entities=%d" % base)

    keys = []
    for t in types:
        k = add(a, t, "A add %s" % t)
        if not h.check(rep, "A add %s -> alive" % t, 2.5):
            return dead("add " + t)
        if k is None:
            print("type %s refused; cannot measure" % t)
            h.delete(a)
            return rep.summary()
        keys.append(k)
    o = h.object(a)
    built = o["entities"] - base
    expect_paths = sorted(".object.components#add:" + k for k in keys)

    h.apply(a)
    time.sleep(1.5)
    if not h.check(rep, "apply -> alive", 3.0):
        return dead("apply")
    o = h.object(a)
    rep.step("apply moved the adds onto the layer", (o.get("overrides") or []) == [] and layer_paths(o) == expect_paths,
             "instance=%s layer=%s entities=%s" % (o.get("overrides"), layer_paths(o), o.get("entities")))

    # the level's own instances are rebuilt with the layer; give the debounced respawns a moment
    deadline = time.time() + 20
    replaced = []
    while time.time() < deadline:
        replaced = probe(h, "replaced").get("replaced") or []
        if replaced and all(not r.get("currentIsVanilla") for r in replaced):
            break
        time.sleep(0.5)
    rep.step("apply converted the level's instances", len(replaced) > 0 and all(not r.get("currentIsVanilla") for r in replaced),
             "replaced=%d (%s)" % (len(replaced), ", ".join(r.get("name", "?") for r in replaced)))
    replaced_guids = [r["guid"].upper() for r in replaced]
    deadline = time.time() + 20
    while time.time() < deadline:
        conv = [h.object(g) for g in replaced_guids]
        if all(c and c.get("entities") == base + built and c.get("hasClone") for c in conv):
            break
        time.sleep(0.5)
    conv = [h.object(g) for g in replaced_guids]
    rep.step("converted instances carry the layer", bool(conv) and all(c and c.get("entities") == base + built and (c.get("overrides") or []) == [] for c in conv),
             "entities=%s (want %d) overrides=%s" % ([c and c.get("entities") for c in conv], base + built, [c and c.get("overrides") for c in conv]))

    # --- item 2: what a late joiner would be sent -------------------------------------------------------
    jl = probe(h, "joinlayer")
    entries = jl.get("entries") or []
    rep.step("join path would send the layer", len(entries) == 1 and entries[0].get("guid", "").upper() == bp["instanceGuid"].upper()
             and sorted(entries[0].get("paths") or []) == expect_paths,
             "blueprints=%s entries=%s players=%s" % (jl.get("blueprints"), entries, jl.get("players")))

    # --- save + export (the bake's input) -------------------------------------------------------------
    name = args.project or ("bake-%s" % fresh_guid(0)[-8:])
    h.save(name)
    time.sleep(2.5)
    if not h.check(rep, "save -> alive", 2.0):
        return dead("save")
    heads = h.projects()
    rep.step("project saved", any(p.get("projectName") == name for p in heads), "projects=%d" % len(heads))

    tool = find_export_tool(args.instance)
    db = os.path.join(args.instance, "Admin", "Mods", "MapEditor", "mod.db")
    out_dir = args.out or tempfile.mkdtemp(prefix="me-bake-")
    out = os.path.join(out_dir, "MP_001_%s.json" % name)
    export = None
    if tool is None or not os.path.exists(db):
        rep.step("export_save.py ran", False, "tool=%s db=%s" % (tool, db))
    else:
        rc = subprocess.run([sys.executable, "-I", tool, "--db", db, "--project", name, "--out", out],
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        rep.step("export_save.py ran", rc.returncode == 0, rc.stdout.strip()[-200:])
        if rc.returncode == 0:
            with open(out) as f:
                export = json.load(f)

    if export is not None:
        ebx = export.get("ebx") or []
        by_guid = {str(e.get("objectGuid") or "").upper(): e for e in ebx}
        row_a = by_guid.get(a.upper())
        text_a = json.dumps(row_a.get("partition")) if row_a else ""
        rep.step("export: ebx row for A (overrides empty, layer only)", row_a is not None and all(t in text_a for t in types),
                 "rows=%d A=%s names=%s" % (len(ebx), row_a is not None, [t for t in types if t in text_a]))
        missing = [g for g in replaced_guids if g not in by_guid]
        rows_conv = [by_guid[g] for g in replaced_guids if g in by_guid]
        rep.step("export: ebx row for each converted level instance", replaced_guids and not missing and
                 all(all(t in json.dumps(r.get("partition")) for t in types) for r in rows_conv),
                 "converted=%d rows=%d missing=%d" % (len(replaced_guids), len(rows_conv), len(missing)))
        layer = export.get("blueprintLayer") or []
        rep.step("export: blueprintLayer section", len(layer) == 1 and layer[0].get("blueprintGuid", "").upper() == bp["instanceGuid"].upper()
                 and sorted((layer[0].get("overrides") or {}).keys()) == expect_paths,
                 "entries=%d paths=%s" % (len(layer), [sorted((e.get('overrides') or {}).keys()) for e in layer]))
        data_guids = {str(d.get("guid") or "").upper() for d in (export.get("data") or [])}
        rep.step("export: A and the converted instances are saved objects", a.upper() in data_guids and all(g in data_guids for g in replaced_guids),
                 "objects=%d" % len(data_guids))

        # LevelLoaderGen's own conversion of the overlay rows -- the step the superbundle is built from.
        gen = args.levelloadergen
        if os.path.exists(os.path.join(gen, "ebx_json.py")):
            try:
                sys.path.insert(0, gen)
                import ebx_json  # noqa: E402
                overrides, bp_wide = ebx_json.build_override_partitions(export, export["header"]["mapName"])
                conv_a = overrides.get(a.lower())
                text = json.dumps(conv_a[2]) if conv_a else ""
                rep.step("LevelLoaderGen: override partition for A names both components",
                         conv_a is not None and all(t in text for t in types),
                         "overrides=%d blueprintWide=%d name=%s" % (len(overrides), len(bp_wide), conv_a[1] if conv_a else None))
                rep.step("LevelLoaderGen: override partition for each converted instance",
                         replaced_guids and all(g.lower() in overrides for g in replaced_guids),
                         "have=%d of %d" % (sum(1 for g in replaced_guids if g.lower() in overrides), len(replaced_guids)))
            except Exception as e:  # the generator is a separate project; a failure here is its own finding
                rep.step("LevelLoaderGen: build_override_partitions", False, "%s: %s" % (type(e).__name__, str(e)[:160]))
        else:
            print("LevelLoaderGen not found at %s; skipping the generator step" % gen)
        print("export: %s" % out)

    # --- item 3: Revert gives the level its objects back ----------------------------------------------
    h.cmd({"type": "RevertBlueprintOverridesCommand", "sender": "harness",
           "gameObjectTransferData": {"guid": a, "blueprintCtrRef": {
               "typeName": bp["typeName"], "name": bp["name"],
               "partitionGuid": bp["partitionGuid"], "instanceGuid": bp["instanceGuid"]}}})
    time.sleep(2.0)
    if not h.check(rep, "revert blueprint -> alive", 3.0):
        return dead("revert blueprint")
    oa = h.object(a)
    deadline = time.time() + 15
    while time.time() < deadline and oa.get("entities") != base:
        time.sleep(0.5)
        oa = h.object(a)
    rep.step("revert: A back to stock", oa.get("entities") == base and layer_paths(oa) == [],
             "entities=%s layer=%s" % (oa.get("entities"), layer_paths(oa)))
    rep_after = probe(h, "replaced").get("replaced") or []
    rep.step("revert: no replaced vanilla left", not rep_after, "replaced=%d" % len(rep_after))
    back = [h.object(g) for g in replaced_guids]
    # GameObjectOriginType.Vanilla is 1 on the wire
    rep.step("revert: the level's instances are vanilla again",
             bool(back) and all(b and b.get("origin") in (1, "Vanilla") and not b.get("isDeleted") and b.get("isEnabled")
                                and not b.get("hasClone") and (b.get("overrides") or []) == []
                                and b.get("entities") == ent0.get(g.upper()) for g, b in zip(replaced_guids, back)),
             "origins=%s deleted=%s clones=%s entities=%s (at baseline %s)" % (
                 [b and b.get("origin") for b in back], [b and b.get("isDeleted") for b in back],
                 [b and b.get("hasClone") for b in back], [b and b.get("entities") for b in back],
                 [ent0.get(g.upper()) for g in replaced_guids]))
    if not h.check(rep, "revert settled -> alive", 2.0):
        return dead("revert settled")

    # --- teardown + leak check ------------------------------------------------------------------------
    h.delete(a)
    h.wait_object(a, present=False)
    if not h.check(rep, "delete A -> alive", 3.0):
        return dead("delete A")
    for et in etypes:
        ours = live_ours(h, et)
        rep.step("no leaked %s" % et, not ours, "ours alive: %d" % len(ours))
    st1 = h.status()
    ours = [o for o in h.objects() if o.get("guid", "").startswith(RUN_PREFIX)]
    rep.step("no leaked custom objects of this run", not ours, "ours=%d" % len(ours))
    rep.step("custom objects and clones back to the baseline",
             st1.get("custom") == st0.get("custom") and st1.get("clones") == st0.get("clones") and st1.get("replacedVanilla") == 0,
             "custom %s -> %s, clones %s -> %s, replacedVanilla=%s" % (st0.get("custom"), st1.get("custom"), st0.get("clones"), st1.get("clones"), st1.get("replacedVanilla")))
    return rep.summary()


if __name__ == "__main__":
    sys.exit(main())
