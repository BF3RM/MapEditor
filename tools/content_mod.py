#!/usr/bin/env python3
"""The content of a built map: exactly the other levels' content its save places, and nothing else.

A MapEditor project places objects from any level (and from the Bundle Manager's packs and mounts). The level
loader LevelLoaderGen bakes only the layout: every placed blueprint stays a reference to the game's own partition.
The partitions the level itself loads resolve; the rest must come along. `tools/level.py build` therefore builds,
per save, ONE bundle holding the placed partitions the level does not already load, with their whole dependency
closure, with Rime (`reference_existing_partition` with the level's own bundles as dependencies):

    <name>-content/
      mod.json                              Superbundles: Win32/mapeditor/<tag>
      sb/Win32/mapeditor/<tag>.{sb,toc}     the closure bundles, built from the local game (cas: what the game's
                                            catalog holds is a sha1 ref into the player's install, the rest, the
                                            expansions' noncas content, is embedded)
      ext/Shared/__init__.lua               LoadBundles hook: the level's closure bundle after its own bundles
      ext/Shared/Content/Levels.lua         "<level>/<mode>" -> closure bundle

`build` folds this into the level loader mod (`fold`), so a built map is one mod.

What the closure leaves out:
  - whatever the level's own bundles carry: its main bundle always, and the save's game-mode bundles in the save's
    own mode. A save `gamemode_map.json` also serves in other modes gets a second bundle for those, with only the
    main bundle as a dependency, since the other modes do not load the save mode's bundles (XP3_Shield's wrecks
    are in its ConquestLarge0 bundle, which AdvanceAndSecureStd does not load);
  - the game's always-loaded bundles (GLOBAL_BUNDLES) and any `shared` bundles the caller names (the hook for a
    shared gameplay pack, RMBundles, loaded by another mod);
  - every terrain (Rime `exclude_terrain`): another level's objects, never its terrain (memory, and VU's terrain
    editing: VeniceUnleashed#945).
Rime writes each root's partitions dependencies first, so a partition is never ahead of what it references.

The packs (ext/Shared/ContentPacks) are the editor's: they load whole level bundles while a project is edited. A
built map does not ship them or their clones. Shared gameplay content (soldiers, kits, vehicles) is not a map's.
"""
import json
import os
import re
import shutil
import subprocess
import tempfile
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
TEMPLATES = os.path.join(HERE, 'content_mod')

# Loaded with every level: their partitions are never a map's to carry.
GLOBAL_BUNDLES = ('win32/gameconfigurations/game', 'win32/systems/frostbitestartupdata')
# LevelLoaderGen ebx_json.OVERRIDE_PARTITION_NS (tools/export_save.py): the guid the generator gives an
# editor-authored or blueprint-wide override partition. The save carries those itself.
OVERRIDE_PARTITION_NS = uuid.UUID('6f9619ff-8b86-d011-b42d-00c04fc964ff')
ZERO_GUID = '00000000-0000-0000-0000-000000000000'


def level_key(header):
    return '%s/%s' % (str(header['mapName']).split('/')[-1].lower(), str(header['gameModeName']).lower())


def level_keys(header, gamemode_map=None):
    """Every "<level>/<mode>" a save is loaded in: its own, and each mode the build's gamemode_map.json serves it
    in (LevelLoaderGen loads a RealityMod save of XP1_002/ConquestLarge0 in AdvanceAndSecureStd and the rest)."""
    keys = [level_key(header)]
    for target in (gamemode_map or {}).get('%s/%s' % (header['mapName'], header['gameModeName'])) or []:
        level, _, mode = str(target).partition('/')
        key = level_key({'mapName': level, 'gameModeName': mode})
        if key not in keys:
            keys.append(key)
    return keys


def _guids(node, out):
    if isinstance(node, dict):
        g = node.get('$partitionGuid')
        if isinstance(g, str):
            out.add(g.lower())
        for v in node.values():
            _guids(v, out)
    elif isinstance(node, list):
        for v in node:
            _guids(v, out)


def roots(save):
    """The partitions a save places, as partition guids: every object's blueprint, and every partition an EBX
    override (or an editor asset) references. The override partitions themselves, which the save carries and
    the generator emits, are not roots."""
    own = set()
    for entry in save.get('ebx') or []:
        g = str((entry.get('partition') or {}).get('$guid') or '').lower()
        if g:
            own.add(g)
            own.add(str(uuid.uuid5(OVERRIDE_PARTITION_NS, 'blueprint:' + g)))
            own.add(str(uuid.uuid5(OVERRIDE_PARTITION_NS, 'blueprint:' + g.upper())))
    found = set()
    for obj in save.get('data') or []:
        g = (obj.get('blueprintCtrRef') or {}).get('partitionGuid')
        if isinstance(g, str) and g:
            found.add(g.lower())
    for entry in save.get('ebx') or []:
        _guids((entry.get('partition') or {}).get('$instances'), found)
    return sorted(found - own - {ZERO_GUID})


def level_bundles(header):
    """(main bundle, the save's game-mode bundles): the level's own bundles among what the editor had loaded."""
    level = str(header['mapName']).split('/')[-1].lower()
    main = 'win32/levels/%s/%s' % (level, level)
    modes = sorted({'win32/' + b.lower() for b in header.get('requiredBundles') or {}
                    if b.lower().startswith('levels/%s/' % level)} - {main})
    return main, modes


def slug(text):
    return re.sub(r'[^a-z0-9]+', '_', text.lower()).strip('_')


def names(mod_name):
    """(superbundle as built and listed in mod.json, as Lua mounts it) for a mod."""
    tag = slug(mod_name[:-len('-content')] if mod_name.endswith('-content') else mod_name)
    return 'Win32/mapeditor/' + tag, 'mapeditor/' + tag


def plan(saves, mod_name, gamemode_map=None, shared=()):
    """The closure bundles of a build: one per save and dependency set. [{bundle, keys, deps, roots, save}];
    `bundle` without the Win32/ prefix (what LoadBundles takes)."""
    _, mount = names(mod_name)
    shared = [b.lower() if b.lower().startswith('win32/') else 'win32/' + b.lower() for b in shared]
    bundles, claimed = [], {}
    for path, save in saves:
        header = save['header']
        keys = level_keys(header, gamemode_map)
        for key in keys:
            if key in claimed:
                raise SystemExit('error: %s and %s are both loaded as %s' % (claimed[key], path, key))
            claimed[key] = path
        main, modes = level_bundles(header)
        save_roots = roots(save)
        base = list(GLOBAL_BUNDLES) + shared + [main]
        level, mode = keys[0].split('/')
        # the save's own mode loads its game-mode bundles; every other mode it is served in only the main one
        groups = [([keys[0]], base + modes, '%s_%s' % (level, slug(mode)))]
        if len(keys) > 1:
            if modes:
                groups.append((keys[1:], base, level))
            else:
                groups[0] = (keys, base, level)
        for group_keys, deps, bundle in groups:
            bundles.append({'bundle': '%s/%s' % (mount, bundle), 'keys': group_keys, 'deps': deps,
                            'roots': save_roots, 'save': os.path.basename(path)})
    return bundles


def rime_commands(bundles, game, out_dir, sb_name):
    lines = ['mount_game "%s" Frostbite2_0 true' % game,
             'build_sb %s Frostbite2_0 "%s" true' % (sb_name, out_dir)]
    for b in bundles:
        lines.append('build_bundle Win32/' + b['bundle'])
        lines += ['add_dependency_bundle ' + d for d in b['deps']]
        lines.append('exclude_terrain')
        # strict=false: an unresolved root is reported by the build, not a stop halfway through the list
        lines += ['reference_existing_partition %s 1 false' % r for r in b['roots']]
        lines.append('build')
    lines += ['build', 'exit']
    return '\n'.join(lines) + '\n'


CLOSURE = re.compile(r"^Closure of '([^']*)': \+(\d+) partition\(s\), \+(\d+) resource\(s\), \+(\d+) chunk\(s\)")
CONTENT = re.compile(r'^CONTENT (\S+) (\w+) refs=(\d+) ref_bytes=(\d+) inline=(\d+) inline_bytes=(\d+)')


def parse_log(text, bundles):
    """Per bundle: roots added / covered by the level / unresolved, the references the closure could not resolve,
    the terrain parts it left out, and the CONTENT tallies (Rime prints one line per root, in command order)."""
    reports = [{'added': {}, 'covered': [], 'unresolved_roots': [], 'unresolved': [], 'terrains': [],
                'partitions': 0, 'resources': 0, 'chunks': 0, 'content': {}} for _ in bundles]
    order = [(i, r) for i, b in enumerate(bundles) for r in b['roots']]
    pos, current, root_name, section = -1, None, None, None
    by_name = {('Win32/' + b['bundle']).lower(): i for i, b in enumerate(bundles)}
    for line in text.splitlines():
        m = CLOSURE.match(line)
        if m:
            pos += 1
            if pos >= len(order):
                raise SystemExit('error: Rime reported more closures than the build asked for')
            current, root = order[pos]
            root_name, section = m.group(1), None
            rep = reports[current]
            rep['partitions'] += int(m.group(2))
            rep['resources'] += int(m.group(3))
            rep['chunks'] += int(m.group(4))
            rep['_root'] = (root, root_name)
            rep['_added'] = False
            continue
        if line.startswith('ROOT ') and current is not None:
            src = line.split(' from ', 1)[1] if ' from ' in line else '?'
            reports[current]['added'][reports[current]['_root'][0]] = (root_name, src)
            reports[current]['_added'] = True
            continue
        if re.match(r'^\d+ unresolved reference\(s\):', line):
            section = 'unresolved'
            continue
        if re.match(r'^\d+ terrain part\(s\) left out', line):
            section = 'terrain'
            continue
        if line.startswith('  ') and section and current is not None:
            item = line.strip()
            rep = reports[current]
            root, name = rep['_root']
            if section == 'terrain':
                rep['terrains'].append(item.replace('TERRAIN ', '', 1))
            elif item in ('partition ' + root, 'partition ' + name):
                rep['unresolved_roots'].append(root)
            else:
                rep['unresolved'].append('%s (closure of %s)' % (item, name))
            continue
        section = None if not line.startswith('  ') else section
        m = CONTENT.match(line)
        if m and m.group(1).lower() in by_name:
            reports[by_name[m.group(1).lower()]]['content'][m.group(2)] = {
                'refs': int(m.group(3)), 'ref_bytes': int(m.group(4)),
                'inline': int(m.group(5)), 'inline_bytes': int(m.group(6))}
    if pos + 1 != len(order):
        raise SystemExit('error: Rime reported %d closures of %d' % (pos + 1, len(order)))
    for i, rep in enumerate(reports):
        for root in bundles[i]['roots']:
            if root not in rep['added'] and root not in rep['unresolved_roots']:
                rep['covered'].append(root)
        rep.pop('_root', None)
        rep.pop('_added', None)
    return reports


def rime_command(rime, dotnet=None):
    """argv prefix running RimeREPL: a RimeREPL.dll, a native RimeREPL, or a folder holding either."""
    if os.path.isdir(rime):
        for d in (rime, os.path.join(rime, 'bin', 'Release'), os.path.join(rime, 'src', 'bin', 'Release')):
            for n in ('RimeREPL.dll', 'RimeREPL.exe', 'RimeREPL'):
                if os.path.isfile(os.path.join(d, n)):
                    return rime_command(os.path.join(d, n), dotnet)
        raise SystemExit('error: no RimeREPL in ' + rime)
    if rime.endswith('.dll'):
        return [dotnet or os.environ.get('DOTNET') or shutil.which('dotnet') or os.path.expanduser('~/.dotnet/dotnet'),
                rime]
    return [rime]


def closures(bundles, rime, game, sb_name, log_path=None):
    """Build the closure bundles into one superbundle with Rime. Returns ({'.sb': path, '.toc': path} in a
    temporary folder the caller removes, reports, the folder)."""
    work = tempfile.mkdtemp(prefix='level-content-')
    out_dir = os.path.join(work, 'out')
    cmds = os.path.join(work, 'closure.cmds')
    with open(cmds, 'w', encoding='utf-8') as f:
        f.write(rime_commands(bundles, game, out_dir, sb_name))
    log_path = log_path or os.path.join(work, 'closure.log')
    with open(log_path, 'w', encoding='utf-8') as log:
        code = subprocess.call(rime_command(rime) + [cmds], stdout=log, stderr=subprocess.STDOUT)
    text = open(log_path, encoding='utf-8', errors='replace').read()
    if code != 0 or 'Superbundle successfully built' not in text:
        raise SystemExit('error: Rime could not build the closure bundles (exit %d, log %s):\n%s'
                         % (code, log_path, text[-3000:]))
    # Each of these leaves a closure incomplete without failing it: a bundle it would leave out is not known, a
    # converter or SharpDX is missing (no texture/mesh chunks, no shader textures), the game is partly mounted.
    incomplete = ('could not enumerate dependency bundle', 'no texture converter', 'no mesh converter',
                  'could not read shader database', 'superbundles mounted')
    problems = sorted({l.strip() for l in text.splitlines() if 'WARN' in l and any(p in l for p in incomplete)})
    if problems:
        raise SystemExit('error: the closures would be incomplete (log %s):\n%s' % (log_path, '\n'.join(problems[:10])))
    built = os.path.join(out_dir, *sb_name.split('/'))
    files = {ext: built + ext for ext in ('.sb', '.toc')}
    for path in files.values():
        if not os.path.isfile(path):
            raise SystemExit('error: Rime wrote no %s (log %s)' % (path, log_path))
    return files, parse_log(text, bundles), work


def write(bundles, reports, files, out, name, version):
    """Write the content mod: the closure superbundle, the per-level table and the hook. Returns the level keys
    it serves ([] and nothing written when no bundle carries anything)."""
    sb_name, mount = names(name)
    kept = [(b, r) for b, r in zip(bundles, reports) if r['partitions'] > 0]
    if not kept:
        return []
    if os.path.exists(out):
        shutil.rmtree(out)
    shared = os.path.join(out, 'ext', 'Shared')
    os.makedirs(os.path.join(shared, 'Content'))
    shutil.copy(os.path.join(TEMPLATES, '__init__.lua'), os.path.join(shared, '__init__.lua'))
    header = '-- Generated by MapEditor tools/level.py build: do not edit.\n'
    for realm in ('Server', 'Client'):
        _write(os.path.join(out, 'ext', realm, '__init__.lua'), header + '-- Everything this mod does is in ext/Shared.\n')
    # `after`: the level's own bundles the closure was built against (main, and the save mode's game-mode bundles).
    # The closure references what they carry, so it loads in the LoadBundles call that completes that set, right
    # after them: game-mode bundles load in later calls than the main bundle, and a closure added to the main
    # bundle's call references content not loaded yet (the XP3_Shield client exited after Level:Loaded).
    # (shared bundles, e.g. RMBundles', are another mod's to load: never waited for)
    def own(b):
        prefix = 'win32/levels/%s/' % b['keys'][0].split('/')[0]
        return [d[len('win32/'):] for d in b['deps'] if d.startswith(prefix)]
    levels = {k: {'bundle': b['bundle'], 'after': own(b)} for b, _ in kept for k in b['keys']}
    _write(os.path.join(shared, 'Content', 'Levels.lua'),
           header + '-- The bundle each level and game mode loads, once every one of its own bundles it was built\n'
           '-- against (`after`) has loaded: what its save places from other levels, with its closure (tools/content_mod.py).\n'
           'return ' + lua({'superBundle': mount, 'levels': levels}) + '\n')
    for ext, src in files.items():
        dst = os.path.join(out, 'sb', *sb_name.split('/')) + ext
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(src, dst)
    mod = {
        'Name': name,
        'Description': 'What the levels of %s place from other levels (MapEditor tools/level.py build)'
                       % (name[:-len('-content')] if name.endswith('-content') else name),
        'Version': version,
        'HasVeniceEXT': True,
        'Superbundles': [sb_name],
        'Dependencies': {'veniceext': '^1.0.0'},
    }
    _write(os.path.join(out, 'mod.json'), json.dumps(mod, indent='\t') + '\n')
    return sorted(levels)


def build(saves, out, name, version, rime, game, gamemode_map=None, shared=(), log_path=None):
    """Plan, build with Rime and write the content mod for `saves` [(path, save dict)]. Returns (level keys
    served, [(bundle plan, report)])."""
    bundles = plan(saves, name, gamemode_map, shared)
    if not any(b['roots'] for b in bundles):
        return [], []
    files, reports, work = closures(bundles, rime, game, names(name)[0], log_path)
    try:
        levels = write(bundles, reports, files, out, name, version)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    return levels, list(zip(bundles, reports))


def summary(results):
    """Lines describing what each closure bundle carries and what it could not resolve."""
    lines = []
    for b, r in results:
        c = r['content']
        inline = sum(v['inline_bytes'] for v in c.values())
        refs = sum(v['ref_bytes'] for v in c.values())
        chunk = c.get('chunk', {})
        lines.append('%s (%s; %s): %d root(s): %d added, %d already the level\'s, %d unresolved; +%d partition(s), '
                     '+%d resource(s), +%d chunk(s); %.1f MB inline (%.1f MB of it chunks), %.1f MB ref\'d (%.1f MB '
                     'chunks)' % (b['bundle'], b['save'], ', '.join(b['keys']), len(b['roots']), len(r['added']),
                                  len(r['covered']), len(r['unresolved_roots']), r['partitions'], r['resources'],
                                  r['chunks'], inline / 1e6, chunk.get('inline_bytes', 0) / 1e6, refs / 1e6,
                                  chunk.get('ref_bytes', 0) / 1e6))
        for root in r['unresolved_roots']:
            lines.append('  WARNING: placed partition %s is in no mounted superbundle; the objects using it cannot load'
                         % root)
        for item in r['unresolved'][:20]:
            lines.append('  WARNING: unresolved %s' % item)
        if len(r['unresolved']) > 20:
            lines.append('  WARNING: ... %d more unresolved' % (len(r['unresolved']) - 20))
        for item in r['terrains']:
            lines.append('  terrain left out: %s' % item)
    return lines


def lua(value, indent=0):
    """Deterministic Lua literal (sorted keys)."""
    pad = '\t' * (indent + 1)
    if isinstance(value, dict):
        if not value:
            return '{}'
        items = ['%s[%s] = %s,' % (pad, json.dumps(k), lua(value[k], indent + 1)) for k in sorted(value)]
        return '{\n' + '\n'.join(items) + '\n' + '\t' * indent + '}'
    if isinstance(value, list):
        if not value:
            return '{}'
        return '{\n' + '\n'.join('%s%s,' % (pad, lua(v, indent + 1)) for v in value) + '\n' + '\t' * indent + '}'
    if isinstance(value, bool):
        return 'true' if value else 'false'
    if isinstance(value, (int, float)):
        return repr(value)
    return json.dumps(value)


def _write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', encoding='utf-8', newline='\n') as f:
        f.write(text)


def fold(content, mod):
    """Merge a built content mod into the level loader mod `mod`, so a built level is ONE mod: the loader's
    superbundle plus the closure superbundle, and one ext/Shared/__init__.lua that runs both. The content's
    scripts keep their paths (Content/: the loader has none); its entry point becomes ext/Shared/Content/Init.lua,
    required at the end of the loader's."""
    shared, cshared = os.path.join(mod, 'ext', 'Shared'), os.path.join(content, 'ext', 'Shared')
    for name in sorted(os.listdir(cshared)):
        if name == '__init__.lua':
            continue
        if os.path.exists(os.path.join(shared, name)):
            raise SystemExit('error: cannot fold %s into %s: both have ext/Shared/%s' % (content, mod, name))
        shutil.copytree(os.path.join(cshared, name), os.path.join(shared, name))
    os.makedirs(os.path.join(shared, 'Content'), exist_ok=True)
    shutil.copy(os.path.join(cshared, '__init__.lua'), os.path.join(shared, 'Content', 'Init.lua'))
    with open(os.path.join(shared, '__init__.lua'), 'a', encoding='utf-8') as f:
        f.write('\n-- What this level places from other levels, folded in by tools/level.py build\n'
                'require "__shared/Content/Init"\n')
    if os.path.isdir(os.path.join(content, 'sb')):
        shutil.copytree(os.path.join(content, 'sb'), os.path.join(mod, 'sb'), dirs_exist_ok=True)
    with open(os.path.join(mod, 'mod.json'), encoding='utf-8') as f:
        meta = json.load(f)
    with open(os.path.join(content, 'mod.json'), encoding='utf-8') as f:
        extra = json.load(f).get('Superbundles') or []
    # listed ahead of the level's: the level's sub-level places what the closure carries
    meta['Superbundles'] = extra + [s for s in meta.get('Superbundles') or [] if s not in extra]
    _write(os.path.join(mod, 'mod.json'), json.dumps(meta, indent=2) + '\n')


def install(built, mods_dir):
    """Copy a built content mod into <Server>/Admin/Mods (replacing an older copy). Returns its folder there."""
    target = os.path.join(mods_dir, os.path.basename(os.path.normpath(built)))
    if os.path.exists(target):
        shutil.rmtree(target)
    shutil.copytree(built, target)
    return target
