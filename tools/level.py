#!/usr/bin/env python3
"""One command per step from a MapEditor project to a level on a server.

    tools/level.py export  <project> [-o FILE] [--db mod.db]      project -> file (no copy-paste)
    tools/level.py import  <FILE> [--db mod.db] [--replace]       file -> project (File > Open Project lists it)
    tools/level.py diff    <A> <B> [--keys data,ebx,...]          are two project files the same project?
    tools/level.py roundtrip <FILE>                               import + export through a scratch mod.db: lossless?
    tools/level.py build   <FILE|DIR>... [--base RMLevelLoaderGen] [-o OUT]
                                                                  files -> the rm-levelloader mod, with the generator
                                                                  CI uses (Rime from pinned source, drop report)
    tools/level.py install <MOD> <Server/Admin/Mods>              merge into a server, mod.json kept right
    tools/level.py ship    <project> <Server> [--builds DIR]      the mod of File > Save and Build Playable Mod ->
                                                                  installed and enabled on a server

The production path is the same file going the other way round: put it in RMLevelLoaderGen's
in/map_saves (replacing that map's save), open a pull request, and CI there builds the mod with the same
generator and attaches it to the run as an artifact a tester installs with `install`. See
docs/bake-pipeline.md, "The pipeline in one page".

`build` uses LevelLoaderGen, which does not know every part of a save that the editor's own build knows. `ship`
takes the editor's build, so it needs neither LevelLoaderGen nor Rime.

Settings (environment): LEVELLOADERGEN (a LevelLoaderGen checkout; default: one cloned into
~/.cache/mapeditor at LEVELLOADERGEN_REF, default master), MAPEDITOR_DB (default for --db).
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ME = os.path.dirname(HERE)
LLG_REPO = 'https://github.com/BF3RM/LevelLoaderGen.git'


def run(argv, **kw):
    print('+ ' + ' '.join(argv), flush=True)
    rc = subprocess.call(argv, **kw)
    if rc != 0:
        sys.exit(rc)


def default_db():
    return os.environ.get('MAPEDITOR_DB') or os.path.join(ME, 'mod.db')


def default_builds():
    return os.path.join(os.path.dirname(os.path.dirname(ME)), 'Authoring', 'builds')


def generator():
    """A LevelLoaderGen checkout: $LEVELLOADERGEN, else one cloned (and kept up to date) in the cache."""
    path = os.environ.get('LEVELLOADERGEN')
    if path:
        if not os.path.isfile(os.path.join(path, 'generate.py')):
            sys.exit('error: LEVELLOADERGEN=%s is not a LevelLoaderGen checkout' % path)
        return os.path.abspath(path)
    ref = os.environ.get('LEVELLOADERGEN_REF', 'master')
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
    finally:
        shutil.rmtree(work, ignore_errors=True)


def cmd_install(a):
    run([sys.executable, os.path.join(generator(), 'install.py'), a.mod, a.mods])


def built_mod(builds, project):
    """The folder in the server's Admin/Authoring/builds with the editor's build of a project. Two projects can want the
    same folder name, so the name in mod.json decides."""
    name = 'MapEditor ' + project  # ext/Server/BuildLevel.lua
    found = {}
    for folder in sorted(os.listdir(builds)) if os.path.isdir(builds) else []:
        manifest = os.path.join(builds, folder, 'mod.json')
        if os.path.isfile(manifest):
            found[load(manifest).get('Name')] = os.path.join(builds, folder)
    if name not in found:
        sys.exit('error: %s has no build of %r (it has: %s). Choose File > Save and Build Playable Mod in the editor '
                 'first' % (builds, project, ', '.join(sorted(map(str, found))) or 'none'))
    return found[name]


def cmd_ship(a):
    build = built_mod(a.builds, a.project)
    admin = os.path.join(a.server, 'Admin')
    if not os.path.isdir(os.path.join(admin, 'Mods')):
        sys.exit('error: %s has no Admin/Mods. Give the folder of the server' % a.server)
    name = os.path.basename(build)
    target = os.path.join(admin, 'Mods', name)
    if os.path.isdir(target):
        manifest = os.path.join(target, 'mod.json')
        installed = load(manifest).get('Name') if os.path.isfile(manifest) else None
        if installed != load(os.path.join(build, 'mod.json'))['Name']:
            sys.exit('error: %s is another mod (%s), so it stays. Move it first' % (target, installed))
    # A failed copy leaves the installed mod as it is.
    new = target + '.new'
    shutil.rmtree(new, ignore_errors=True)
    shutil.copytree(build, new)
    if os.path.isdir(target):
        shutil.rmtree(target)
    os.rename(new, target)

    modlist = os.path.join(admin, 'ModList.txt')
    text = ''
    if os.path.isfile(modlist):
        with open(modlist, encoding='utf-8') as f:
            text = f.read()
    listed = name.lower() in (line.strip().lower() for line in text.splitlines())
    if not listed:
        with open(modlist, 'a', encoding='utf-8') as f:
            f.write(('' if not text or text.endswith('\n') else '\n') + name + '\n')
    built = time.strftime('%Y-%m-%d %H:%M', time.localtime(os.path.getmtime(os.path.join(build, 'mod.json'))))
    print('installed %s (built %s), %s ModList.txt. Restart the server to run it'
          % (target, built, 'already in' if listed else 'added to'))


# What makes two project files the same project: the sections, each keyed so that order does not matter
# where the editor does not care about it (objects, partitions), and numbers equal to within what a
# JSON round trip through the game's Lua can change.
SECTIONS = {
    'header': lambda v: {k: (v or {}).get(k) for k in ('projectName', 'mapName', 'gameModeName', 'requiredBundles')},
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
    p.add_argument('--id', type=int, help='or the project id')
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
    p.set_defaults(fn=cmd_build)

    p = sub.add_parser('install', help='merge a built mod into <Server>/Admin/Mods')
    p.add_argument('mod')
    p.add_argument('mods')
    p.set_defaults(fn=cmd_install)

    p = sub.add_parser('ship', help="install and enable the editor's own build of a project on a server")
    p.add_argument('project', help='project name')
    p.add_argument('server', help='the folder of the server, the one with Admin/')
    p.add_argument('--builds', default=default_builds(),
                   help="Admin/Authoring/builds of the editor's server (default: of the server this MapEditor is on)")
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
