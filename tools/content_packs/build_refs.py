#!/usr/bin/env python3
"""Build a content pack's references-only, terrain-free copies of the other levels' bundles it loads.

A content pack (ext/Shared/ContentPacks/<Pack>) loads bundles of OTHER levels for their objects (RealityMod's
XP1_004 loads MP_013's and MP_012's main bundles for their vehicles and buildings). A level's main bundle also
carries that level's terrain, so the running level streams extra terrains, and VU's terrain editing is unusable:
a cancelled terrain load leaves a placeholder that the next edit walks into, killing the client
(ext/Shared/Modules/TerrainEdits.lua).

This tool clones every such bundle with Rime, takes its terrains out (remove_terrain), and writes the clones as
REFERENCES ONLY (Rime build_sb ... refsonly): each entry is the sha1 of the game's own data, so the result
holds no game bytes and resolves from the player's own install. The clones go into one superbundle the mod
ships (sb/Win32/mapeditor/<pack>_refs), and <Pack>/Refs.lua tells ContentPacks which clone stands for
which bundle. A bundle that carries no terrain keeps loading from its own level.

    tools/content_packs/build_refs.py --rime <RimeREPL.dll> --game "<Battlefield 3 folder>" [--pack RealityMod]

Needs Rime with refsonly and remove_terrain (ModdersLink/Rime feature/cas-refs-only). Run it again after
sync_realitymod.sh changes the pack, then add the superbundle to mod.json once (Refs.lua prints its name).
"""
import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, HERE)
from check_configs import tables  # noqa: E402

LEVEL_BUNDLE = re.compile(r"""['"](levels/[a-z0-9_]+/[a-z0-9_]+)['"]""", re.I)


def pack_bundles(pack_dir):
    """Every bundle of a level that the pack's configs load (the `bundles` tables only: superBundles,
    registries and terrainAssetName name other things)."""
    found = set()
    for dirpath, _, files in os.walk(pack_dir):
        for f in files:
            if not f.endswith(".lua") or f in ("Refs.lua", "Saves.lua"):
                continue
            src = open(os.path.join(dirpath, f), encoding="utf-8").read()
            for name, body in tables(src):
                if name == "bundles":
                    found.update(m.group(1).lower() for m in LEVEL_BUNDLE.finditer(body))
    return sorted(found)


def rime(args, commands, log_path):
    with open(log_path, "w") as log:
        cmd = [args.dotnet, args.rime] if args.rime.endswith(".dll") else [args.rime]
        r = subprocess.run(cmd + [commands], stdout=log, stderr=subprocess.STDOUT)
    out = open(log_path, encoding="utf-8", errors="replace").read()
    return r.returncode, out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--rime", required=True, help="RimeREPL.dll (run with --dotnet) or a native RimeREPL")
    ap.add_argument("--game", required=True, help="Battlefield 3 install folder")
    ap.add_argument("--pack", default="RealityMod")
    ap.add_argument("--dotnet", default=os.environ.get("DOTNET", "dotnet"))
    a = ap.parse_args()

    pack_dir = os.path.join(ROOT, "ext", "Shared", "ContentPacks", a.pack)
    tag = a.pack.lower() + "_refs"
    sb_name, mount = "Win32/mapeditor/" + tag, "mapeditor/" + tag
    bundles = pack_bundles(pack_dir)
    if not bundles:
        sys.exit("no level bundles in " + pack_dir)

    def clone_name(b):
        return "%s/%s" % (mount, b[len("levels/"):].replace("/", "_"))

    work = tempfile.mkdtemp(prefix="build_refs_")
    try:
        # Pass 1: which of them carry a terrain (Rime says, per bundle).
        cmds = os.path.join(work, "probe.cmds")
        with open(cmds, "w") as f:
            f.write('mount_game "%s" Frostbite2_0 true\n' % a.game)
            f.write('build_sb %s Frostbite2_0 "%s" true refsonly\n' % (sb_name, os.path.join(work, "probe")))
            for b in bundles:
                f.write("build_bundle Win32/%s\nclone_bundle win32/%s 1\nremove_terrain\nexit\n" % (clone_name(b), b))
            f.write("exit\nexit\n")
        code, out = rime(a, cmds, os.path.join(work, "probe.log"))
        counts = [int(m.group(1)) for m in re.finditer(r"remove_terrain: (\d+) terrain\(s\)", out)]
        if code != 0 or len(counts) != len(bundles):
            sys.exit("rime probe failed (exit %d, %d of %d bundles):\n%s" % (code, len(counts), len(bundles), out[-3000:]))
        with_terrain = [b for b, n in zip(bundles, counts) if n > 0]
        print("%d level bundle(s) in the %s pack; %d carry a terrain" % (len(bundles), a.pack, len(with_terrain)))

        # Pass 2: which of those can be written as references only. Expansion-pack levels keep much of their
        # content inside their own superbundle rather than the game's shared catalogs, so there is no
        # catalog entry to reference; such a bundle keeps loading (with its terrain) from its own level.
        refable, skipped = [], []
        for i, b in enumerate(with_terrain):
            cmds = os.path.join(work, "try%d.cmds" % i)
            with open(cmds, "w") as f:
                f.write('mount_game "%s" Frostbite2_0 true\n' % a.game)
                f.write('build_sb %s Frostbite2_0 "%s" true refsonly\n' % (sb_name, os.path.join(work, "try%d" % i)))
                f.write("build_bundle Win32/%s\nclone_bundle win32/%s 1\nremove_terrain\nbuild\nbuild\nexit\n" % (clone_name(b), b))
            code, out = rime(a, cmds, os.path.join(work, "try%d.log" % i))
            if code == 0 and "Superbundle successfully built" in out:
                refable.append(b)
            else:
                missing = len(re.findall(r"not in the game's cas\.cat", out))
                skipped.append(b)
                print("  %s: not references-only (%d game entries are in no shared catalog); it keeps loading from its "
                      "own level, terrain included" % (b, missing))
        with_terrain = refable

        # Pass 3: the terrain-free references-only clones.
        out_dir = os.path.join(work, "out")
        cmds = os.path.join(work, "build.cmds")
        with open(cmds, "w") as f:
            f.write('mount_game "%s" Frostbite2_0 true\n' % a.game)
            f.write('build_sb %s Frostbite2_0 "%s" true refsonly\n' % (sb_name, out_dir))
            for b in with_terrain:
                f.write("build_bundle Win32/%s\nclone_bundle win32/%s 1\nremove_terrain\nbuild\n" % (clone_name(b), b))
            f.write("build\nexit\n")
        code, out = rime(a, cmds, os.path.join(work, "build.log"))
        if code != 0 or "Superbundle successfully built" not in out:
            sys.exit("rime build failed (exit %d):\n%s" % (code, out[-3000:]))
        for line in out.splitlines():
            if line.startswith("refs-only:") or (line.startswith("remove_terrain:") and "terrain(s)" not in line):
                print("  " + line)

        dest = os.path.join(ROOT, "sb", "Win32", "mapeditor")
        os.makedirs(dest, exist_ok=True)
        for ext in (".sb", ".toc"):
            src = os.path.join(out_dir, "Win32", "mapeditor", tag + ext)
            if not os.path.exists(src):
                sys.exit("rime wrote no %s" % src)
            shutil.copyfile(src, os.path.join(dest, tag + ext))
    finally:
        shutil.rmtree(work, ignore_errors=True)

    refs = os.path.join(pack_dir, "Refs.lua")
    with open(refs, "w", newline="\n") as f:
        f.write("-- Generated by tools/content_packs/build_refs.py: do not edit.\n")
        f.write("-- The level bundles this pack loads that carry a terrain, each with its terrain-free references-only\n")
        f.write("-- clone in the mod's superbundle (no game bytes: every entry resolves from the player's own game).\n")
        f.write("return {\n\tsuperBundle = '%s',\n\tbundles = {\n" % mount)
        for b in with_terrain:
            f.write("\t\t['%s'] = '%s',\n" % (b, clone_name(b)))
        f.write("\t}\n}\n")
    size = os.path.getsize(os.path.join(ROOT, "sb", "Win32", "mapeditor", tag + ".sb"))
    print("wrote sb/%s.sb (%.1f MB) and %s" % (sb_name, size / 1e6, os.path.relpath(refs, ROOT)))
    if sb_name not in open(os.path.join(ROOT, "mod.json"), encoding="utf-8").read():
        print("add \"%s\" to mod.json's superbundles" % sb_name)


if __name__ == "__main__":
    main()
