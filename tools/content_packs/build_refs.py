#!/usr/bin/env python3
"""Build a content pack's terrain-free copies of the other levels' bundles it loads.

A content pack (ext/Shared/ContentPacks/<Pack>) loads bundles of OTHER levels for their objects (RealityMod's
XP1_004 loads MP_013's and MP_012's main bundles for their vehicles and buildings). A level's main bundle also
carries that level's terrain, so the running level would stream extra terrains (memory, and VU's terrain editing
breaks: VeniceUnleashed#945).

Rime measures catalog coverage per bundle. Shared catalog bundles become terrain-free SHA1 references
in sb/Win32/mapeditor/<pack>_refs. Bundles with level-local streaming data load from their original
superbundles, where BF3 resolves their embedded assets. Refs.lua lists only the catalog-backed clones.

    tools/content_packs/build_refs.py --rime <RimeREPL.dll|rime dir> --game "<Battlefield 3 folder>" [--pack RealityMod]

prepare_editor.py runs it before the editor starts and caches the result. Needs Rime with remove_terrain (ModdersLink/Rime integration).
"""
import argparse
import hashlib
import json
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


def rime_command(rime, dotnet=None):
    """argv prefix running RimeREPL: a RimeREPL.dll, a native RimeREPL, or a folder holding either."""
    if os.path.isdir(rime):
        for d in (rime, os.path.join(rime, "bin", "Release"), os.path.join(rime, "src", "bin", "Release")):
            for n in ("RimeREPL.dll", "RimeREPL.exe", "RimeREPL"):
                if os.path.isfile(os.path.join(d, n)):
                    return rime_command(os.path.join(d, n), dotnet)
        sys.exit("no RimeREPL in " + rime)
    if rime.endswith(".dll"):
        return [dotnet or os.environ.get("DOTNET") or shutil.which("dotnet")
                or os.path.expanduser("~/.dotnet/dotnet"), rime]
    return [rime]


def run_rime(cmd, commands, log_path):
    with open(log_path, "w") as log:
        r = subprocess.run(cmd + [commands], stdout=log, stderr=subprocess.STDOUT)
    return r.returncode, open(log_path, encoding="utf-8", errors="replace").read()


def names(pack):
    tag = pack.lower() + "_refs"
    return "Win32/mapeditor/" + tag, "mapeditor/" + tag, tag


def clone_name(mount, b):
    return "%s/%s" % (mount, b[len("levels/"):].replace("/", "_"))


def stamp(pack, rime_cmd, game, bundles):
    """What the superbundle was built from: the bundle list, the Rime build and the game's catalogs."""
    h = hashlib.sha1()
    h.update(json.dumps(bundles).encode())
    for p in rime_cmd[-1:] + [os.path.join(game, "Data", "cas.cat"), os.path.join(game, "Data", "layout.toc")]:
        st = os.stat(p) if os.path.exists(p) else None
        h.update(("%s %s %s" % (os.path.basename(p), st and st.st_size, st and int(st.st_mtime))).encode())
    return h.hexdigest()


def build(pack, rime, game, dotnet=None, force=False, quiet=False):
    """Build <pack>'s clone superbundle into ROOT/sb (and its Refs.lua) unless it is current.
    Returns the superbundle's mount name, or None when the pack loads no other level's bundle."""
    say = (lambda *a: None) if quiet else print
    pack_dir = os.path.join(ROOT, "ext", "Shared", "ContentPacks", pack)
    sb_name, mount, tag = names(pack)
    bundles = pack_bundles(pack_dir)
    if not bundles:
        return None
    rime_cmd = rime_command(rime, dotnet)
    dest = os.path.join(ROOT, "sb", "Win32", "mapeditor")
    stamp_path = os.path.join(dest, tag + ".stamp")
    key = stamp(pack, rime_cmd, game, ['catalog-only-v1', bundles])
    refs = os.path.join(pack_dir, "Refs.lua")
    if (not force and os.path.isfile(refs) and all(os.path.isfile(os.path.join(dest, tag + e)) for e in (".sb", ".toc"))
            and os.path.isfile(stamp_path) and open(stamp_path).read().strip() == key):
        say("%s: sb/%s is current" % (pack, sb_name))
        return mount

    work = tempfile.mkdtemp(prefix="build_refs_")
    try:
        # Pass 1: which of them carry a terrain (Rime says, per bundle).
        cmds = os.path.join(work, "probe.cmds")
        with open(cmds, "w") as f:
            f.write('mount_game "%s" Frostbite2_0 true\n' % game)
            f.write('build_sb %s Frostbite2_0 "%s" true\n' % (sb_name, os.path.join(work, "probe")))
            for b in bundles:
                f.write("build_bundle Win32/%s\nclone_bundle win32/%s 1\nremove_terrain\nexit\n" % (clone_name(mount, b), b))
            f.write("exit\nexit\n")
        code, out = run_rime(rime_cmd, cmds, os.path.join(work, "probe.log"))
        counts = [int(m.group(1)) for m in re.finditer(r"remove_terrain: (\d+) terrain\(s\)", out)]
        if code != 0 or len(counts) != len(bundles):
            sys.exit("rime probe failed (exit %d, %d of %d bundles):\n%s" % (code, len(counts), len(bundles), out[-3000:]))
        with_terrain = [b for b, n in zip(bundles, counts) if n > 0]
        say("%d level bundle(s) in the %s pack; %d carry a terrain" % (len(bundles), pack, len(with_terrain)))

        # Distinguish shared catalog assets from content owned by a level's
        # superbundle. The latter must stay in its native streaming context.
        # Only the disposable probes use refsonlydrop. Each produces one
        # coverage report. The shipped reference bundle uses strict refsonly.
        with open(cmds, "w") as f:
            f.write('mount_game "%s" Frostbite2_0 true\n' % game)
            for i, bundle in enumerate(with_terrain):
                probe = os.path.join(work, 'catalog%d' % i)
                f.write('build_sb %s Frostbite2_0 "%s" true refsonlydrop\n' % (sb_name, probe))
                f.write('build_bundle Win32/%s\nclone_bundle win32/%s 1\nremove_terrain\nbuild\nbuild\n'
                        % (clone_name(mount, bundle), bundle))
            f.write('exit\n')
        code, out = run_rime(rime_cmd, cmds, os.path.join(work, "catalog.log"))
        counts = re.findall(r'^refs-only: .*? (\d+) game entries dropped', out, re.M)
        if code or len(counts) != len(with_terrain) or out.count('Superbundle successfully built') != len(counts):
            sys.exit('Rime failed to measure catalog coverage: ' + out[-1000:])
        with_terrain = [b for b, missing in zip(with_terrain, counts) if int(missing) == 0]
        out_dir = os.path.join(work, "out")
        cmds = os.path.join(work, "build.cmds")
        with open(cmds, "w") as f:
            f.write('mount_game "%s" Frostbite2_0 true\n' % game)
            f.write('build_sb %s Frostbite2_0 "%s" true refsonly\n' % (sb_name, out_dir))
            for b in with_terrain:
                f.write("build_bundle Win32/%s\nclone_bundle win32/%s 1\nremove_terrain\nbuild\n" % (clone_name(mount, b), b))
            f.write("build\nexit\n")
        code, out = run_rime(rime_cmd, cmds, os.path.join(work, "build.log"))
        if code != 0 or "Superbundle successfully built" not in out:
            sys.exit("rime build failed (exit %d):\n%s" % (code, out[-3000:]))
        built = os.path.join(out_dir, "Win32", "mapeditor")
        produced = sorted(os.listdir(built))
        if tag + ".sb" not in produced or tag + ".toc" not in produced:
            sys.exit("rime wrote no %s.sb/.toc in %s (%s)" % (tag, built, produced))
        extra = [n for n in produced if not n.startswith(tag + ".")]
        if extra:
            sys.exit("rime wrote files besides the superbundle, which the mod would not ship: %s" % extra)
        os.makedirs(dest, exist_ok=True)
        for ext in (".sb", ".toc"):
            shutil.copyfile(os.path.join(built, tag + ext), os.path.join(dest, tag + ext))
    finally:
        shutil.rmtree(work, ignore_errors=True)

    with open(refs, "w", newline="\n") as f:
        f.write("-- Generated by tools/content_packs/build_refs.py: do not edit.\n")
        f.write("-- Catalog-backed bundles with terrain-free clones in the\n")
        f.write("-- superbundle build_refs.py builds from the local game (sb/%s, not committed).\n" % sb_name)
        f.write("return {\n\tsuperBundle = '%s',\n\tbundles = {\n" % mount)
        for b in with_terrain:
            f.write("\t\t['%s'] = '%s',\n" % (b, clone_name(mount, b)))
        f.write("\t}\n}\n")
    with open(stamp_path, "w") as f:
        f.write(key + "\n")
    size = os.path.getsize(os.path.join(dest, tag + ".sb"))
    say("wrote sb/%s.sb (%.1f MB, %d clone(s)) and %s" % (sb_name, size / 1e6, len(with_terrain), os.path.relpath(refs, ROOT)))
    if sb_name not in open(os.path.join(ROOT, "mod.json"), encoding="utf-8").read():
        say("add \"%s\" to mod.json's superbundles" % sb_name)
    return mount


def default_game():
    for p in (os.environ.get("BF3_GAME"), os.path.expanduser("~/.local/share/Steam/steamapps/common/Battlefield 3")):
        if p and os.path.isfile(os.path.join(p, "Data", "cas.cat")):
            return p
    return None


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--rime", required=True, help="RimeREPL.dll (run with --dotnet), a native RimeREPL, or its folder")
    ap.add_argument("--game", default=default_game(), help="Battlefield 3 install folder (default: $BF3_GAME, Steam's)")
    ap.add_argument("--pack", default="RealityMod")
    ap.add_argument("--dotnet", default=None)
    ap.add_argument("--force", action="store_true", help="rebuild even when the superbundle is current")
    a = ap.parse_args()
    if not a.game:
        sys.exit("--game: no Battlefield 3 install found")
    if build(a.pack, a.rime, a.game, a.dotnet, a.force) is None:
        sys.exit("no level bundles in the %s pack" % a.pack)


if __name__ == "__main__":
    main()
