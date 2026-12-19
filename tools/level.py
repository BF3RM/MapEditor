#!/usr/bin/env python3
"""One command per step from a MapEditor project to a level on a server.

    tools/level.py export  <project> [-o FILE] [--db mod.db]      project -> file (no copy-paste)
    tools/level.py import  <FILE> [--db mod.db] [--replace]       file -> project (Project Settings lists it)
    tools/level.py diff    <A> <B> [--keys data,ebx,...]          are two project files the same project?
    tools/level.py roundtrip <FILE>                               import + export through a scratch mod.db: lossless?
    tools/level.py build   <FILE|DIR>... [--base RMLevelLoaderGen] [-o OUT] [--no-content]
                                                                  files -> the rm-levelloader mod, with the generator
                                                                  CI uses (Rime from pinned source, drop report), and
                                                                  OUT-content: the levels' Bundle Manager content
    tools/level.py install <MOD> <Server/Admin/Mods>              merge into a server, mod.json kept right
    tools/level.py ship    <project>|--id N --server <Server>     all of the above in one: export, build, install,
                                                                  and enable both mods in ModList.txt

The production path is the same file going the other way round: put it in RMLevelLoaderGen's
in/map_saves (replacing that map's save), open a pull request, and CI there builds the mod with the same
generator and attaches it to the run as an artifact a tester installs with `install`. See
docs/bake-pipeline.md, "The pipeline in one page".

Settings (environment): BF3_GAME (the game the content packs' clones are built from), LEVELLOADERGEN (a LevelLoaderGen checkout; default: one cloned into
~/.cache/mapeditor at LEVELLOADERGEN_REF, default the commit builds were verified with), MAPEDITOR_DB (default for --db).
"""
import argparse
import json
import re
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ME = os.path.dirname(HERE)
LLG_REPO = 'https://github.com/BF3RM/LevelLoaderGen.git'


def run(argv, **kw):
    print('+ ' + ' '.join(argv), flush=True)
    rc = subprocess.call(argv, **kw)
    if rc != 0:
        sys.exit(rc)


# The LevelLoaderGen commit this MapEditor's builds were verified in-engine with (level-e2e: MP_001 + the RealityMod
# pack, and RealityMod's XP3_Desert, with neither MapEditor nor another bundle loader on the server). It pins the
# Rime that builds the content packs' hybrid clones. LEVELLOADERGEN_REF=master builds with the generator's latest.
LLG_VERIFIED = 'c2a735a069f19b5ba3abf8c7a771c32a0952f43b'


def default_db():
    return os.environ.get('MAPEDITOR_DB') or os.path.join(ME, 'mod.db')


def generator():
    """A LevelLoaderGen checkout: $LEVELLOADERGEN, else one cloned (and kept up to date) in the cache."""
    path = os.environ.get('LEVELLOADERGEN')
    if path:
        if not os.path.isfile(os.path.join(path, 'generate.py')):
            sys.exit('error: LEVELLOADERGEN=%s is not a LevelLoaderGen checkout' % path)
        return os.path.abspath(path)
    ref = os.environ.get('LEVELLOADERGEN_REF', LLG_VERIFIED)
    path = os.path.join(os.environ.get('XDG_CACHE_HOME') or os.path.expanduser('~/.cache'), 'mapeditor', 'LevelLoaderGen')
    if not os.path.isdir(os.path.join(path, '.git')):
        run(['git', 'clone', '-q', LLG_REPO, path])
    run(['git', '-C', path, 'fetch', '-q', 'origin', ref])
    run(['git', '-C', path, 'checkout', '-q', '--detach', 'FETCH_HEAD'])
    return path


def save_key(path):
    with open(path, encoding='utf-8') as f:
        header = json.load(f).get('header') or {}
    return '%s/%s' % (header.get('mapName'), header.get('gameModeName'))


def cmd_export(a):
    if (a.project is None) == (a.id is None):
        sys.exit('error: give a project name or --id')
    out = a.out
    argv = [sys.executable, os.path.join(HERE, 'export_save.py'), '--db', a.db]
    argv += ['--project', a.project] if a.project is not None else ['--id', str(a.id)]
    if out is None:
        # <map>_<project>.json, the way RMLevelLoaderGen names its saves
        listing = subprocess.run(argv + ['--out', '-'], capture_output=True, text=True)
        if listing.returncode != 0:
            sys.exit(listing.stderr.strip() or listing.returncode)
        header = json.loads(listing.stdout)['header']
        out = '%s_%s.json' % (header['mapName'], header['projectName'])
    run(argv + ['--out', out])


def cmd_import(a):
    argv = [sys.executable, os.path.join(HERE, 'import_save.py'), a.file, '--db', a.db]
    if a.replace:
        argv.append('--replace')
    if a.name:
        argv += ['--name', a.name]
    run(argv)


def cmd_build(a):
    llg = generator()
    out = os.path.abspath(a.out)
    a.base = os.path.abspath(a.base) if a.base else None
    work = tempfile.mkdtemp(prefix='level-build-')
    saves = os.path.join(work, 'in', 'map_saves')
    os.makedirs(saves)
    try:
        if a.base:
            base_in = os.path.join(a.base, 'in') if os.path.isdir(os.path.join(a.base, 'in')) else a.base
            for name in sorted(os.listdir(os.path.join(base_in, 'map_saves'))):
                if name.endswith('.json'):
                    shutil.copy(os.path.join(base_in, 'map_saves', name), saves)
            if os.path.isfile(os.path.join(base_in, 'gamemode_map.json')):
                shutil.copy(os.path.join(base_in, 'gamemode_map.json'), os.path.join(work, 'in'))
        files = []
        for p in a.saves:
            files += sorted(os.path.join(p, n) for n in os.listdir(p) if n.endswith('.json')) if os.path.isdir(p) else [p]
        # a file replaces the base's save of the same map and gamemode: that is what editing a map means
        replacing = {save_key(f) for f in files}
        for name in sorted(os.listdir(saves)):
            if save_key(os.path.join(saves, name)) in replacing:
                print('replacing %s (%s) from the base' % (name, save_key(os.path.join(saves, name))))
                os.remove(os.path.join(saves, name))
        for f in files:
            shutil.copy(f, saves)

        rime = os.path.join(llg, 'rime')
        if not any(os.path.exists(os.path.join(d, 'RimeREPL.dll')) for d in (rime, os.path.join(rime, 'src', 'bin', 'Release'))):
            run([sys.executable, os.path.join(llg, 'rime.py'), 'build', rime])
        version = a.version
        if version is None:
            # RMLevelLoaderGen numbers a build after its latest release (RealityMod depends on ^that)
            nv = os.path.join(a.base or '', 'next-version.py')
            version = subprocess.run([sys.executable, nv], cwd=a.base, capture_output=True, text=True,
                                     check=True).stdout.strip() if a.base and os.path.isfile(nv) else '0.0.1'
        run([sys.executable, os.path.join(llg, 'generate.py'), '-i', 'in', '-o', os.path.join(work, 'mods'),
             '--rimepath', rime, a.name, version], cwd=work)
        run([sys.executable, os.path.join(llg, 'report.py'), '-i', 'in', '-m', os.path.join('mods', a.name),
             '--intermediate', 'intermediate'], cwd=work)
        if os.path.exists(out):
            shutil.rmtree(out)
        shutil.copytree(os.path.join(work, 'mods', a.name), out)
        print('built %s (%d level save(s)); install: tools/level.py install %s <Server>/Admin/Mods'
              % (out, len(os.listdir(saves)), out))

        # The content the projects chose in the Bundle Manager, as a second mod next to the loader, so the
        # built levels load with neither MapEditor nor another bundle loader installed (tools/content_mod.py).
        import content_mod
        all_saves = [(n, load(os.path.join(saves, n))) for n in sorted(os.listdir(saves))]
        content = content_out(out)
        if a.no_content:
            all_saves = []
        gm_path = os.path.join(work, 'in', 'gamemode_map.json')
        gamemode_map = load(gm_path) if os.path.isfile(gm_path) else None
        # Each pack's terrain-free clones of other levels' bundles, built from this machine's game with the
        # build's Rime (tools/content_packs/build_refs.py; skipped when current). The content mod ships them.
        packs = sorted({p for m in content_mod.manifests(all_saves, gamemode_map).values() for p in m['packs']})
        if packs:
            sys.path.insert(0, os.path.join(HERE, 'content_packs'))
            import build_refs
            game = a.game or build_refs.default_game()
            if not game:
                raise SystemExit('error: the %s pack(s) need --game (the Battlefield 3 install, or $BF3_GAME)'
                                 % ', '.join(packs))
            for pack in packs:
                build_refs.build(pack, a.rime or rime, game)
        levels = content_mod.build(all_saves, content, os.path.basename(content), version, gamemode_map)
        if levels and a.separate_content:
            print('built %s: content for %s (installed with the loader; add %s to ModList.txt)'
                  % (content, ', '.join(levels), os.path.basename(content)))
        elif levels:
            # one mod per build: the level loader carries its levels' content itself
            content_mod.fold(content, out)
            shutil.rmtree(content)
            print('folded the content for %s into %s: one mod, nothing else to install' % (', '.join(levels), out))
        elif os.path.exists(content):
            shutil.rmtree(content)
    finally:
        shutil.rmtree(work, ignore_errors=True)


def content_out(mod):
    """Where a build puts its content mod: next to the level loader, named after it."""
    mod = os.path.normpath(mod)
    return os.path.join(os.path.dirname(mod), os.path.basename(mod) + '-content')


def levels_in(mod):
    """The levels a level loader mod carries: its ext/Shared/Levels/<level> folders."""
    d = os.path.join(mod, 'ext', 'Shared', 'Levels')
    return sorted(n for n in os.listdir(d) if os.path.isdir(os.path.join(d, n))) if os.path.isdir(d) else []


def cmd_install(a):
    if os.path.isfile(os.path.join(a.mod, 'ext', 'Shared', 'Content', 'Init.lua')):
        # A mod with its content folded in is one map's (or one build's) mod: it REPLACES an installed copy.
        # Merging it into a loader holding other levels would overwrite their content table, so that refuses.
        with open(os.path.join(a.mod, 'mod.json'), encoding='utf-8') as f:
            name = json.load(f)['Name']
        target = os.path.join(a.mods, name)
        others = sorted(set(levels_in(target)) - set(levels_in(a.mod))) if os.path.isdir(target) else []
        if others:
            sys.exit('error: %s also carries %s; build this map under its own name (--name), or build every '
                     'level together' % (target, ', '.join(others)))
        if os.path.isdir(target):
            shutil.rmtree(target)
        shutil.copytree(a.mod, target)
        print('installed %s (%s)' % (target, ', '.join(levels_in(a.mod))))
        return
    run([sys.executable, os.path.join(generator(), 'install.py'), a.mod, a.mods])
    content = content_out(a.mod)
    if os.path.isdir(content):
        import content_mod
        print('installed %s; enable it in ModList.txt with the loader' % content_mod.install(content, a.mods))


def enable(modlist, names):
    """Add each mod to <Server>/Admin/ModList.txt unless it is listed (case-insensitive): a built level whose
    content mod is installed but not listed loads without its content, which looks like a build fault."""
    lines = open(modlist, encoding='utf-8').read().splitlines() if os.path.isfile(modlist) else []
    have = {l.strip().lower() for l in lines}
    new = [n for n in names if n.lower() not in have]
    if new:
        with open(modlist, 'w', encoding='utf-8') as f:
            f.write('\n'.join([l for l in lines] + new) + '\n')
    return new


def cmd_ship(a):
    """export + build + install + enable: a MapEditor save to a level the server runs, in one command."""
    admin = os.path.join(a.server, 'Admin') if os.path.isdir(os.path.join(a.server, 'Admin')) else a.server
    mods = os.path.join(admin, 'Mods')
    if not os.path.isdir(mods):
        sys.exit('error: %s has no Admin/Mods: give the server folder' % a.server)
    a.db = a.db or os.path.join(mods, 'MapEditor', 'mod.db')
    if not os.path.isfile(a.db):
        sys.exit('error: no MapEditor mod.db at %s (--db)' % a.db)
    work = os.path.abspath(a.work)
    os.makedirs(work, exist_ok=True)
    a.out = None
    cwd = os.getcwd()
    os.chdir(work)   # the export names its file <map>_<project>.json here
    try:
        before = set(os.listdir(work))
        cmd_export(a)
        made = sorted(set(os.listdir(work)) - before) or sorted(n for n in os.listdir(work) if n.endswith('.json'))
    finally:
        os.chdir(cwd)
    save = os.path.join(work, [n for n in made if n.endswith('.json')][-1])
    if a.name is None:
        # a map is its own mod, named after it: <map>-<project>
        header = load(save)['header']
        a.name = re.sub(r'[^a-z0-9]+', '-', ('%s-%s' % (header['mapName'], header['projectName'])).lower()).strip('-')
    b = argparse.Namespace(saves=[save], base=a.base, out=os.path.join(work, 'mods', a.name), name=a.name,
                           version=a.version, no_content=a.no_content, game=a.game, rime=a.rime,
                           separate_content=False)
    cmd_build(b)
    cmd_install(argparse.Namespace(mod=b.out, mods=mods))
    names = [a.name] + ([os.path.basename(content_out(b.out))] if os.path.isdir(content_out(b.out)) else [])
    added = enable(os.path.join(admin, 'ModList.txt'), names)
    print('shipped %s: %s %s ModList.txt; restart the server (or load the level) to run it'
          % (os.path.basename(save), ', '.join(names), 'added to' if added else 'already in'))


# What makes two project files the same project: the sections, each keyed so that order does not matter
# where the editor does not care about it (objects, partitions), and numbers equal to within what a
# JSON round trip through the game's Lua can change.
SECTIONS = {
    'header': lambda v: {k: (v or {}).get(k) for k in ('projectName', 'mapName', 'gameModeName', 'requiredBundles', 'bundleManifest')},
    'data': lambda v: {str(o.get('guid')).upper(): o for o in v or []},
    'ebx': lambda v: {'%s %s' % (str(e.get('objectGuid') or '').upper(), e.get('name')): e.get('partition') for e in v or []},
    'blueprintLayer': lambda v: {str(e.get('blueprintGuid')).upper(): e.get('overrides') for e in v or []},
    'terrainEdits': lambda v: [{'op': t.get('op'), 'dabs': t.get('dabs')} for t in v or []],
    'assets': lambda v: {e.get('name'): e.get('recipe') for e in v or []},
    'vehicleParts': lambda v: {str(e.get('blueprintGuid')).upper(): e.get('data') for e in v or []},
}


def differences(a, b, path='', tol=1e-4, out=None):
    out = [] if out is None else out
    empty = ({}, [], None)
    if a in empty and b in empty:
        return out   # Lua's JSON writes an empty list as {} and drops nulls
    if isinstance(a, bool) or isinstance(b, bool):
        if a is not b:
            out.append('%s: %r != %r' % (path, a, b))
    elif isinstance(a, (int, float)) and isinstance(b, (int, float)):
        if abs(a - b) > tol * max(1.0, abs(a), abs(b)):
            out.append('%s: %r != %r' % (path, a, b))
    elif isinstance(a, dict) and isinstance(b, dict):
        for k in sorted(set(a) | set(b), key=str):
            if a.get(k) in empty and b.get(k) in empty:
                continue
            if k not in a or k not in b:
                out.append('%s.%s: only in %s' % (path, k, 'A' if k in a else 'B'))
            else:
                differences(a[k], b[k], '%s.%s' % (path, k), tol, out)
    elif isinstance(a, list) and isinstance(b, list):
        if len(a) != len(b):
            out.append('%s: %d items != %d' % (path, len(a), len(b)))
        for i, (x, y) in enumerate(zip(a, b)):
            differences(x, y, '%s[%d]' % (path, i), tol, out)
    elif a != b:
        out.append('%s: %r != %r' % (path, a, b))
    return out


def diff_saves(a, b, keys=None):
    """{section: [difference, ...]} for every section that differs."""
    found = {}
    for key in keys or SECTIONS:
        d = differences(SECTIONS[key](a.get(key)), SECTIONS[key](b.get(key)), key)
        if d:
            found[key] = d
    return found


def load(path):
    with open(path, encoding='utf-8') as f:
        return json.load(f)


def report_diff(a, b, keys):
    found = diff_saves(load(a), load(b), keys)
    for key, d in found.items():
        print('%s: %d difference(s)' % (key, len(d)))
        for line in d[:10]:
            print('  ' + line)
    if not found:
        save = load(a)
        print('same project: %d object(s), %d override partition(s), %d terrain stroke(s)'
              % (len(save.get('data') or []), len(save.get('ebx') or []), len(save.get('terrainEdits') or [])))
    return 1 if found else 0


def cmd_diff(a):
    sys.exit(report_diff(a.a, a.b, a.keys.split(',') if a.keys else None))


def cmd_roundtrip(a):
    """FILE -> a scratch mod.db (import) -> a file again (export): the two files must be the same project."""
    work = tempfile.mkdtemp(prefix='level-roundtrip-')
    try:
        db, back = os.path.join(work, 'mod.db'), os.path.join(work, 'back.json')
        name = load(a.file)['header']['projectName']
        run([sys.executable, os.path.join(HERE, 'import_save.py'), a.file, '--db', db])
        run([sys.executable, os.path.join(HERE, 'export_save.py'), '--db', db, '--project', name, '--out', back])
        sys.exit(report_diff(a.file, back, None))
    finally:
        shutil.rmtree(work, ignore_errors=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest='cmd', required=True)

    p = sub.add_parser('export', help='project in mod.db -> file')
    p.add_argument('project', nargs='?', help='project name (the newest save of it)')
    p.add_argument('--id', type=int, help='or the project id (Project Settings)')
    p.add_argument('-o', '--out')
    p.add_argument('--db', default=default_db())
    p.set_defaults(fn=cmd_export)

    p = sub.add_parser('import', help='file -> project in mod.db')
    p.add_argument('file')
    p.add_argument('--db', default=default_db())
    p.add_argument('--name')
    p.add_argument('--replace', action='store_true')
    p.set_defaults(fn=cmd_import)

    p = sub.add_parser('build', help='files -> level loader mod')
    p.add_argument('saves', nargs='+', help='project files, or folders of them')
    p.add_argument('--base', help="RMLevelLoaderGen checkout (or an in/ folder): every other map's save from there")
    p.add_argument('-o', '--out', default='mods/rm-levelloader')
    p.add_argument('--name', default='rm-levelloader')
    p.add_argument('--version', help="default: the base's next-version.py (the patch after its latest release)")
    p.add_argument('--no-content', action='store_true',
                   help="no <out>-content mod for the projects' Bundle Manager content (a server that loads it another way)")
    p.add_argument('--game', help="Battlefield 3 install the content packs' clones are built from (default: $BF3_GAME, "
                                  "then Steam's)")
    p.add_argument('--rime', help="Rime for those clones (default: the generator's)")
    p.add_argument('--separate-content', action='store_true',
                   help='write the content as a second mod <out>-content instead of folding it into <out>')
    p.set_defaults(fn=cmd_build)

    p = sub.add_parser('install', help='merge a built mod into <Server>/Admin/Mods')
    p.add_argument('mod')
    p.add_argument('mods')
    p.set_defaults(fn=cmd_install)

    p = sub.add_parser('ship', help='export + build + install + enable in ModList.txt, in one command')
    p.add_argument('project', nargs='?', help='project name (the newest save of it)')
    p.add_argument('--id', type=int, help='or the project id (Project Settings)')
    p.add_argument('--server', required=True, help='the VU server folder (the one with Admin/)')
    p.add_argument('--db', help='default: <Server>/Admin/Mods/MapEditor/mod.db')
    p.add_argument('--work', default='build', help='where the project file and built mods are kept (default ./build)')
    p.add_argument('--base', help="RMLevelLoaderGen checkout: every other map's save from there")
    p.add_argument('--name', help='the mod name (default <map>-<project>: a map is its own mod)')
    p.add_argument('--version')
    p.add_argument('--no-content', action='store_true', help='as build --no-content (a RealityMod server)')
    p.add_argument('--game')
    p.add_argument('--rime')
    p.set_defaults(fn=cmd_ship)

    p = sub.add_parser('diff', help='are two project files the same project')
    p.add_argument('a')
    p.add_argument('b')
    p.add_argument('--keys', help='only these sections (comma list of: %s)' % ', '.join(SECTIONS))
    p.set_defaults(fn=cmd_diff)

    p = sub.add_parser('roundtrip', help='import + export through a scratch mod.db, then diff')
    p.add_argument('file')
    p.set_defaults(fn=cmd_roundtrip)

    a = ap.parse_args()
    a.fn(a)


if __name__ == '__main__':
    main()
