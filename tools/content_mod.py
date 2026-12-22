#!/usr/bin/env python3
"""The content of a built map: exactly the other levels' content its save places, and nothing else.

A MapEditor project places objects from any level (and from the Bundle Manager's packs and mounts). The level
loader LevelLoaderGen bakes only the layout: every placed blueprint stays a reference to the game's own partition.
The partitions the level itself loads resolve; the rest must come along. `tools/level.py build` therefore builds,
per save, ONE bundle holding the placed partitions the level does not already load, with their whole dependency
closure, with Rime (`reference_existing_partition` with the level's main bundle as a dependency), its own shader
slice and its own mesh variation database:

    <name>-content/
      mod.json                              Superbundles: Win32/mapeditor/<tag>
      sb/Win32/mapeditor/<tag>.{sb,toc}     the closure bundles, built from the local game (cas: what the game's
                                            catalog holds is a sha1 ref into the player's install, the rest, the
                                            expansions' noncas content, is embedded)
      ext/Shared/__init__.lua               LoadBundles hook: the level's closure bundle in the level loader's
                                            sub-world call, just ahead of the sub-world (or, --content-load main,
                                            right after the level's main bundle)
      ext/Shared/Content/Levels.lua         "<level>/<mode>" -> closure bundle

`build` folds this into the level loader mod (`fold`), so a built map is one mod.

Where it loads decides what it may leave out. Each sub-world (every game-mode bundle, and the level loader's
CustomLevels/<level>/<mode>, which places the save's objects) loads into a compartment of its own, a child of the
compartment of the sub-world that references it, and a partition resolves its references only up that parent
chain. The closure loads in the CustomLevels call, so it sees what the custom level sees: the main bundle, and,
in the save's own mode, the game-mode bundle the level loader nests the custom level under (LevelLoaderGen
in/subworld_parents.json, which `build` writes from parents()), and every sub-world above that one. Game-mode
sub-worlds nest (XP5_002's LevelData references Conquest, whose SubWorldData references CQL), so the nesting is a
chain from the LevelData down, found offline in the game's own LevelData and SubWorldDatas: every link an autoLoad
reference whose inclusion settings load it in the save's mode. Only a one-link chain is taken: nested any deeper
(under CQL, or XP3_Shield's ConquestLarge0) the server loads but a client dies joining, so what a placed object
needs from a deeper game-mode sub-world is carried, as from a sibling. Of the save mode's game-mode bundles (its
requiredBundles) a one-link chain reaches, the parent is the one whose chain holds most of the placed roots a probe built
against the main bundle had to copy. One no chain reaches is never chosen, so nothing is left out for a nesting
the loader cannot make. Sibling game-mode bundles stay invisible.

What the closure leaves out:
  - whatever the level's main bundle carries, and in the save's own mode whatever its nesting game-mode bundle
    carries. A mode gamemode_map.json adds gets a second bundle, built against the main bundle and nested in the
    level itself, since such a mode may not load the save mode's bundles. What a placed object needs from a sibling
    game-mode bundle it carries, a byte-identical copy of the game's; check_built_textures lists each such
    partition, and the build summary names the breakable/destruction blueprints among them;
  - the game's always-loaded bundles (GLOBAL_BUNDLES) and any `shared` bundles the caller names (the hook for a
    shared gameplay pack, RMBundles, loaded by another mod);
  - every terrain (Rime `exclude_terrain`): another level's objects, never its terrain (memory, and VU's terrain
    editing: VeniceUnleashed#945).
Rime writes each root's partitions dependencies first, so a partition is never ahead of what it references.

What the client needs to draw it, which a level that never shipped the content lacks:
  - a mesh variation database over the roots it adds (the renderer looks every drawn mesh up; no entry is a null
    read once the mesh is in view);
  - a shader slice: the shaders it draws that the level's own shader databases lack (Rime shader_coverage over a
    probe build), copied into one small database ahead of the roots. Never a whole foreign database: databases
    stack and the last registered answers, so another level's whole database overrides the level's own.
Both register with the renderer whichever compartment they load in (a shader database adds itself as it loads;
the level's game-mode bundles carry no database of their own and draw with the main bundle's). A shader no
database holds fails the build, and check_built_textures gates it: nothing the renderer would refuse,
no chunk unlike the game's, no mesh LOD and no slice texture not carried.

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


def scales(save):
    """{blueprint partition guid: (its name, the scales it is placed at other than 1)}: every placed object's world
    scale (a prefab's children carry the prefab's), to 3 decimals."""
    out = {}
    for obj in save.get('data') or []:
        ref = obj.get('blueprintCtrRef') or {}
        g, t = ref.get('partitionGuid'), obj.get('transform') or {}
        if not isinstance(g, str) or not g or not isinstance(t.get('left'), dict):
            continue
        scale = round(sum(float(v) ** 2 for v in t['left'].values()) ** 0.5, 3)
        if abs(scale - 1) > 1e-3:
            out.setdefault(g.lower(), (str(ref.get('name') or '').lower(), set()))[1].add(scale)
    return out


def variations(save):
    """The (blueprint, object variation) pairs a save places, as 'partition guid@hash' (hash decimal), deleted ones
    left out. A placement without a variation is placed plainly, @0: a blueprint the level's own bundles carry (so
    the closure adds no database entry for it) can still have a mesh no database loaded with the level binds plainly
    (XP5_002 placed missilecontainer_01, flatbedtrailer_01 and metalstack_01 so, and the client died drawing them at
    0x017DA96F)."""
    out = set()
    for obj in save.get('data') or []:
        g, v = (obj.get('blueprintCtrRef') or {}).get('partitionGuid'), obj.get('variation')
        if isinstance(g, str) and g and not obj.get('isDeleted'):
            out.add('%s@%d' % (g.lower(), (v if isinstance(v, int) else 0) & 0xffffffff))
    return sorted(out)


def level_bundle(header):
    """The level's main bundle: what every game mode of it loads."""
    level = str(header['mapName']).split('/')[-1].lower()
    return 'win32/levels/%s/%s' % (level, level)


def mode_bundles(header):
    """The level's game-mode bundles the save's own mode loads (the editor recorded them in requiredBundles)."""
    level = str(header['mapName']).split('/')[-1].lower()
    return sorted({'win32/' + b.lower() for b in header.get('requiredBundles') or {}
                   if b.lower().startswith('levels/%s/' % level)} - {level_bundle(header)})


def slug(text):
    return re.sub(r'[^a-z0-9]+', '_', text.lower()).strip('_')


def names(mod_name):
    """(superbundle as built and listed in mod.json, as Lua mounts it) for a mod."""
    tag = slug(mod_name[:-len('-content')] if mod_name.endswith('-content') else mod_name)
    return 'Win32/mapeditor/' + tag, 'mapeditor/' + tag


LOADS = ('sub-world', 'main')


def plan(saves, mod_name, gamemode_map=None, shared=(), load='sub-world'):
    """The closure bundles of a build: one per save. [{bundle, keys, deps, roots, save, load}]; `bundle` without
    the Win32/ prefix (what LoadBundles takes). `load`: the LoadBundles call the closure joins (LOADS), the level
    loader's sub-world's own (default) or the level's main bundle's."""
    if load not in LOADS:
        raise SystemExit('error: --content-load is one of %s, not %s' % (', '.join(LOADS), load))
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
        # Every sub-world (each game-mode bundle, and the level loader's CustomLevels/<level>/<mode>) loads into a
        # compartment of its own, a child of the compartment of the sub-world that references it, and a partition
        # resolves its references only up that parent chain. The closure loads in the CustomLevels call, so it
        # sees what the custom level sees: the main bundle, and, when the level loader nests the custom level
        # under one of the save mode's game-mode sub-worlds (`parent`, chosen in closures()), that game-mode
        # bundle too. Sibling game-mode bundles stay invisible: what a placed object needs from one, the closure
        # carries (check_built_textures lists each such duplicate). Only the save's own mode is known to load its
        # game-mode bundles; the modes gamemode_map.json adds get a second bundle, built against the main bundle
        # and nested in the level itself.
        main = level_bundle(header)
        base = list(GLOBAL_BUNDLES) + shared + [main]
        level = keys[0].split('/')[0]
        modes = mode_bundles(header) if load == 'sub-world' else []
        common = {'roots': roots(save), 'scales': scales(save), 'variations': variations(save),
                  'save': os.path.basename(path), 'load': load,
                  'header_key': '%s/%s' % (str(header['mapName']).split('/')[-1], header['gameModeName'])}
        if modes and len(keys) > 1:
            bundles.append(dict(common, bundle='%s/%s_%s' % (mount, level, slug(keys[0].split('/')[1])),
                                keys=keys[:1], deps=list(base), candidates=modes))
            bundles.append(dict(common, bundle='%s/%s' % (mount, level), keys=keys[1:], deps=list(base), candidates=[]))
        else:
            bundles.append(dict(common, bundle='%s/%s' % (mount, level), keys=keys, deps=list(base), candidates=modes))
    return bundles


def shader_dbs(bundle):
    """A regex over the shader databases the bundle is drawn next to: the level's own (levels/<level>/...)."""
    return '^levels/%s/' % re.escape(bundle['keys'][0].split('/')[0])


def rime_commands(bundles, game, out_dir, sb_name, probe_dir=None):
    """The Rime build. With probe_dir: the probe, each bundle's closure with a mesh variation database over every
    root and the shaders it draws that the level's own databases lack (shader_coverage, probe_dir/shaders_<i>.json;
    coverage sees a mesh's shaders only through the bundle's database). Without: the build, each bundle's shader
    slice (b['slice'], b['slice_file']) ahead of its roots, and its database over the roots it adds (b['mvdb'])."""
    lines = ['mount_game "%s" Frostbite2_0 true' % game,
             'build_sb %s Frostbite2_0 "%s" true' % (sb_name, out_dir)]
    for i, b in enumerate(bundles):
        lines.append('build_bundle Win32/' + b['bundle'])
        lines += ['add_dependency_bundle ' + d for d in b['deps']]
        lines.append('exclude_terrain')
        # the shaders (and the textures they stream) ahead of the content that draws with them
        if probe_dir is None and b.get('slice_file'):
            lines.append('build_shader_slice %s "@%s"' % (b['slice'], b['slice_file']))
        # strict=false: an unresolved root is reported by the build, not a stop halfway through the list
        lines += ['reference_existing_partition %s 1 false' % r for r in b['roots']]
        # the scaled physics the level lacks for the roots it carries (scaled_physics); the build only
        lines += ['add_existing_resource %s 1' % r for r in (b.get('scaled_physics') or []) if probe_dir is None]
        # The renderer looks every drawn mesh up in the loaded mesh variation databases; a mesh the level never
        # shipped has no entry and the client null-derefs once it is in view. One database per bundle, with every
        # root: a root's placements decide the variation its meshes are looked up with.
        mvdb = b['roots'] if probe_dir is not None else b.get('mvdb')
        # the variations placements use that no database loaded with the level binds (placed_variations), from the
        # game database that does; '-' when the bundle adds no root of its own
        placed = [] if probe_dir is not None else b.get('placed_variations') or []
        if mvdb or placed:
            lines.append('build_mesh_variation_db %s 1%s' % (';'.join(mvdb) if mvdb else '-',
                                                              ' ' + ';'.join(placed) if placed else ''))
        # the blueprints the level loads too, carried under guids of their own (forks)
        if probe_dir is None and b.get('forks_file'):
            lines.append('fork_partitions "@%s"' % b['forks_file'])
        if probe_dir is not None and mvdb:
            lines.append('shader_coverage "%s" "%s"' % (shader_dbs(b), os.path.join(probe_dir, 'shaders_%d.json' % i)))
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


def run_rime(rime, commands, work, tag, log_path=None, keep_going=False):
    cmds = os.path.join(work, tag + '.cmds')
    with open(cmds, 'w', encoding='utf-8') as f:
        f.write(commands)
    log_path = log_path or os.path.join(work, tag + '.log')
    with open(log_path, 'w', encoding='utf-8') as log:
        code = subprocess.call(rime_command(rime) + (['--keep-going'] if keep_going else []) + [cmds],
                               stdout=log, stderr=subprocess.STDOUT)
    return code, open(log_path, encoding='utf-8', errors='replace').read(), log_path


def check_complete(text, log_path):
    """Each of these leaves a closure incomplete without failing it: a bundle it would leave out is not known, a
    converter or SharpDX is missing (no texture/mesh chunks, no shader textures), the game is partly mounted."""
    incomplete = ('could not enumerate dependency bundle', 'no texture converter', 'no mesh converter',
                  'could not read shader database', 'superbundles mounted')
    problems = sorted({l.strip() for l in text.splitlines() if 'WARN' in l and any(p in l for p in incomplete)})
    if problems:
        raise SystemExit('error: the closures would be incomplete (log %s):\n%s' % (log_path, '\n'.join(problems[:10])))


def slices(bundles, reports, probe_dir, work):
    """From the probe: each bundle's shader slice (the shaders it draws that the level's own databases lack and some
    other database holds) and its database's roots (the roots it adds). Fails on a shader no database holds."""
    uncovered = []
    for i, (b, r) in enumerate(zip(bundles, reports)):
        b['mvdb'] = [root for root in b['roots'] if root in r['added'] and root not in (b.get('covered_by_parent') or ())]
        path = os.path.join(probe_dir, 'shaders_%d.json' % i)
        missing = json.load(open(path))['missing'] if os.path.isfile(path) else []
        wanted = sorted({m['shader'] for m in missing if m['databases']})
        uncovered += ['%s draws %s, which no shader database holds' % (b['bundle'], m['shader'])
                      for m in missing if not m['databases']]
        b['slice'] = b['bundle'] + '/shaderdb'
        b['slice_shaders'] = wanted
        b['slice_file'] = None
        if wanted:
            b['slice_file'] = os.path.join(work, 'slice_%d.txt' % i)
            with open(b['slice_file'], 'w', encoding='utf-8') as f:
                f.write(''.join(sh + '\n' for sh in wanted))
    if uncovered:
        raise SystemExit('error: shaders the level lacks and no database holds (the client would die drawing them):\n'
                         + '\n'.join(uncovered))


TEXTURES_CLEAN = (' 0 the renderer would refuse', ': 0 differ.', ': 0 LOD chunk(s) not carried',
                  'shader databases: 0 not carried')


# A breakable a level loads twice killed the server when it was placed (memory: a breakable garage in another
# level's bundle and the level's own); the duplicate report names the blueprints that look like one.
BREAKABLE = re.compile(r'destruct|breakable|wreck|destroy|debris|rubble|_dest(?:[_/]|$)', re.I)
DUP = re.compile(r'^    DUP (.*) \((\w+|\?)\) also in (.*)$')


def breakable(name, kind):
    """A duplicated partition that is (or may be) a breakable or destruction entity: a blueprint whose name says
    so, or a type that does. Its meshes and textures are not."""
    return bool(re.search(r'destruct|breakable', kind, re.I)) or (
        (kind.endswith('Blueprint') or kind == '?') and bool(BREAKABLE.search(name)))


def check_textures(rime, game, sb, work, loaded=(), levels=(), gate=True):
    """Rime check_built_textures on the built superbundle: what the client would refuse (a texture CreateTexture2D
    rejects, a chunk unlike the game's, a mesh LOD not carried, a texture a carried shader database names and
    nothing carries). `loaded`: the level's bundles it is built against, whose textures count as carried;
    `levels`: the levels' bundle folders (win32/levels/<level>/), every partition a built bundle carries that one
    of their bundles carries too is listed. Returns (report lines, {bundle: [(partition, type, level bundles)]}); fails
    the build unless every texture line is clean."""
    code, text, log_path = run_rime(rime, 'mount_game "%s" Frostbite2_0 true\nselect_game 1\ncheck_built_textures "%s" 40 "%s" "%s"\nexit\n'
                                    % (game, sb, ','.join(loaded), ','.join(levels)), work, 'check')
    report = [l for l in text.splitlines() if not DUP.match(l) and (
        'texture(s)' in l or 'mesh(es)' in l or 'chunk(s)' in l or 'partition(s)' in l or l.startswith('  '))]
    if code != 0 or gate and not all(any(w in l for l in report) for w in TEXTURES_CLEAN):
        raise SystemExit('error: the built superbundle has content the client would refuse (log %s):\n%s'
                         % (log_path, '\n'.join(report[:60])))
    return report, parse_duplicates(text)


def parse_duplicates(text):
    """check_built_textures' duplicate report: {built bundle (lower case): [(partition, type, level bundles)]}."""
    dups, bundle = {}, None
    for line in text.splitlines():
        m = re.match(r'^  (\S+): \d+$', line)
        if m:
            bundle = m.group(1).lower()
            continue
        m = DUP.match(line)
        if m and bundle:
            dups.setdefault(bundle, []).append(m.groups())
    return dups


# The partition holding the game's inclusion criteria; its "GameMode" criterion is what a game-mode sub-world's
# SubWorldInclusionSettings name.
INCLUSION_PARTITION = 'levellayerinclusion'


def subworld_graph(partitions):
    """{sub-world partition (lower case): [(referenced sub-world, autoLoad, [(criterion guid, enabled options)])]}
    from the EBX json of sub-world partitions (a LevelData and SubWorldDatas, Rime dump_partition_json)."""
    graph = {}
    for name, d in partitions.items():
        inst = d.get('Instances') or {}

        def get(ref):
            return inst.get((ref or {}).get('InstanceGuid')) if isinstance(ref, dict) else None
        primary = inst.get(d.get('PrimaryInstanceGuid')) or {}
        edges = []
        for ref in primary.get('Objects') or []:
            o = get(ref)
            if not o or o.get('$type') != 'SubWorldReferenceObjectData' or not o.get('BundleName'):
                continue
            settings = []
            for sref in (get(o.get('InclusionSettings')) or {}).get('Settings') or []:
                st = get(sref) or {}
                settings.append((str((st.get('Criterion') or {}).get('InstanceGuid') or '').lower(),
                                 [str(x).lower() for x in st.get('EnabledOptions') or []]))
            edges.append((o['BundleName'].lower(), bool(o.get('AutoLoad')), settings))
        graph[name.lower()] = edges
    return graph


def game_mode_criterion(inclusion):
    """The guid of the "GameMode" WorldPartInclusionCriterion in the levellayerinclusion partition's json."""
    for guid, i in (inclusion.get('Instances') or {}).items():
        if i.get('$type') == 'WorldPartInclusionCriterion' and str(i.get('Name')).lower() == 'gamemode':
            return guid.lower()
    return None


def subworld_chain(graph, main, target, mode, criterion):
    """The sub-worlds from the LevelData `main` down to `target` (both partition names, lower case) that the game
    loads in `mode`, as a list ending in `target`: every link an autoLoad SubWorldReferenceObjectData whose
    inclusion settings are all the game-mode criterion enabling `mode`. None when there is no such path (a link
    whose settings name another criterion counts as not loaded: nothing here can tell)."""
    mode = mode.lower()

    def included(settings):
        return all(c == criterion and mode in opts for c, opts in settings)
    paths, todo = {main: []}, [main]
    while todo:
        node = todo.pop(0)
        for child, auto, settings in graph.get(node, []):
            if child in paths or not auto or not included(settings):
                continue
            paths[child] = paths[node] + [child]
            if child == target:
                return paths[child]
            todo.append(child)
    return None


def choose_parents(bundles, probe, rime, game, sb, work):
    """The game-mode sub-world each bundle's custom level is nested under (b['chain']: the sub-worlds from the
    LevelData down to it, each referencing the next, all loaded in the save's mode, offline from the game's own
    LevelData and SubWorldDatas; b['parent'] its last). Every sub-world on the chain is above the custom level, so
    all of them are dependencies. Of the save mode's game-mode bundles a chain reaches, the one whose chain holds
    most of the placed roots the probe (built against the main bundle alone) had to copy, then most of the
    partitions, then the deeper; none when the probe copied nothing a reachable one carries. Only a reachable
    parent is chosen, so the closure never leaves out content for a nesting the loader cannot make. The roots the
    chain carries leave the bundle's mesh variation database (b['covered_by_parent'])."""
    levels = sorted({b['keys'][0].split('/')[0] for b in bundles})
    dumps = {}

    def want(name):
        if name not in dumps:
            dumps[name] = os.path.join(work, 'swd_%d.json' % len(dumps))
    for b in bundles:
        for c in [level_bundle({'mapName': b['keys'][0].split('/')[0]})] + b['candidates']:
            want(c[len('win32/'):])
    want(INCLUSION_PARTITION)
    lines = ['mount_game "%s" Frostbite2_0 true' % game, 'select_game 1']
    lines += ['dump_partition_json %s "%s"' % (n, p) for n, p in dumps.items()]
    lines.append('check_built_textures "%s" 0 "%s" "%s"' % (sb, ','.join(sorted({d for b in bundles for d in b['deps']})),
                                                          ','.join('win32/levels/%s/' % l for l in levels)))
    # a sub-world partition the game lacks is only not reachable: run on past it
    code, text, log_path = run_rime(rime, '\n'.join(lines + ['exit']) + '\n', work, 'choose', keep_going=True)
    if 'partition(s) carried that the level' not in text:
        raise SystemExit('error: Rime listed no duplicates to choose the game-mode sub-world from (log %s)' % log_path)
    # the sub-worlds between the LevelData and a candidate need not be among the save's bundles: dump what the
    # dumped ones reference in the level's folder until nothing new turns up
    for round in range(4):
        loaded = {n: json.load(open(p, encoding='utf-8')) for n, p in dumps.items() if os.path.isfile(p)}
        graph = subworld_graph({n: d for n, d in loaded.items() if n != INCLUSION_PARTITION})
        more = sorted({c for edges in graph.values() for c, _, _ in edges
                       if c not in dumps and any(c.startswith('levels/%s/' % l) for l in levels)})
        if not more:
            break
        for c in more:
            want(c)
        run_rime(rime, '\n'.join(['mount_game "%s" Frostbite2_0 true' % game, 'select_game 1']
                                 + ['dump_partition_json %s "%s"' % (c, dumps[c]) for c in more] + ['exit']) + '\n',
                 work, 'subworlds_%d' % round, keep_going=True)
    loaded = {n: json.load(open(p, encoding='utf-8')) for n, p in dumps.items() if os.path.isfile(p)}
    criterion = game_mode_criterion(loaded.pop(INCLUSION_PARTITION, {}))
    graph = subworld_graph(loaded)
    dups = parse_duplicates(text)
    for b, r in zip(bundles, probe):
        b['parent'], b['chain'], b['covered_by_parent'], b['unreachable'], b['too_deep'] = None, [], [], [], []
        if not b['candidates']:
            continue
        level, mode = b['keys'][0].split('/')
        main = level_bundle({'mapName': level})[len('win32/'):]
        mine = dups.get(('win32/' + b['bundle']).lower(), [])
        names = {n.lower(): g for g, (n, _) in r['added'].items()}
        score, chains, todo = {}, {}, list(b['candidates'])
        while todo:
            c = todo.pop(0)
            if c in score or c in b['unreachable'] or c in b['too_deep']:
                continue
            chain = subworld_chain(graph, main, c[len('win32/'):], mode, criterion) if criterion else None
            # no deeper than a sub-world the LevelData references itself: a custom level nested under XP3_Shield's
            # ConquestLarge0 (CONQUEST > ConquestLarge0) or XP5_002's CQL loads on a server, but a client dies as it
            # joins. Content placed from a deeper sub-world is carried, as from a sibling; the sub-world at the top of
            # its chain, which the mode loads too, is a candidate in its place.
            if chain is None:
                b['unreachable'].append(c)
                continue
            if len(chain) > 1:
                b['too_deep'].append(c)
                todo.append('win32/' + chain[0])
                continue
            chains[c] = chain
            seen = {'win32/' + x for x in chain}
            held = [p.lower() for p, _, where in mine if seen & {w.strip().lower() for w in where.split(',')}]
            score[c] = (len([p for p in held if p in names]), len(held), len(chain), held)
        b['choice'] = {c: score[c][:2] for c in score}
        if not score:
            continue
        best = max(score, key=lambda c: score[c][:3])
        if score[best][1]:
            b['chain'] = chains[best]
            b['parent'] = best
            b['deps'] += ['win32/' + x for x in chains[best]]
            b['covered_by_parent'] = sorted(names[p] for p in score[best][3] if p in names)


def havok_scales(partition):
    """[(resource name, scale)] of a dumped partition's HavokAssets: a physics entity's ScaledAssets, one per scale
    the blueprint ships physics for."""
    out = []
    for inst in (partition.get('Instances') or {}).values():
        if isinstance(inst, dict) and inst.get('$type') == 'HavokAsset' and inst.get('Name'):
            out.append((str(inst['Name']).lower(), float(inst.get('Scale') or 1.0)))
    return out


def scaled_physics(bundles, probe, rime, game, work):
    """The physics a placement's scale selects that the level does not ship (b['scaled_physics']).

    A blueprint with physics ships one HavokAsset per scale it is drawn at, and an object placed at exactly one of
    those scales uses that one. A level ships only the scales it places: XP5_002 carries FlatbedTrailer_01's 1.0 and
    1.5 physics and not its 1.25, so two trailers a save places at 1.25 stop the server while it loads (vu.com exit
    5, no dump), though the trailer's partition is the level's and the closure rightly skips it. For each root the
    bundle's dependencies already carry and the save places scaled, the matching assets' resources not in one of
    those dependencies are carried as resources: the partition itself stays the level's."""
    todo = {}
    for b, r in zip(bundles, probe):
        covered = set(r['covered'])
        for g, (name, placed) in (b.get('scales') or {}).items():
            if g in covered and name:
                todo.setdefault(name, set()).update(placed)
    for b in bundles:
        b['scaled_physics'] = []
    if not todo:
        return
    dumps = {n: os.path.join(work, 'scaled_%d.json' % i) for i, n in enumerate(sorted(todo))}
    lines = ['mount_game "%s" Frostbite2_0 true' % game, 'select_game 1']
    lines += ['dump_partition_json %s "%s"' % (n, p) for n, p in dumps.items()]
    run_rime(rime, '\n'.join(lines + ['exit']) + '\n', work, 'scaled', keep_going=True)
    wanted = {}
    for n, p in dumps.items():
        if not os.path.isfile(p):
            continue
        for res, scale in havok_scales(json.load(open(p, encoding='utf-8'))):
            if abs(scale - 1) > 1e-3 and any(abs(scale - s) <= 1e-3 for s in todo[n]):
                wanted.setdefault(res, set()).add(n)
    if not wanted:
        return
    lines = ['mount_game "%s" Frostbite2_0 true' % game, 'select_game 1'] + ['where_is ' + r for r in sorted(wanted)]
    _, text, _ = run_rime(rime, '\n'.join(lines + ['exit']) + '\n', work, 'scaled_where', keep_going=True)
    # where_is rows: kind, superbundle, bundle, the name it answers (tab separated)
    where = {}
    for line in text.splitlines():
        cols = line.rstrip('\r').split('\t')
        if len(cols) == 4 and cols[0] == 'resource':
            where.setdefault(cols[3].strip().lower(), set()).add(cols[1].strip().lower())
    for b, r in zip(bundles, probe):
        deps = {d.lower() for d in b['deps']}
        names = {b['scales'][g][0] for g in r['covered'] if g in (b.get('scales') or {})}
        for res, owners in sorted(wanted.items()):
            if owners & names and not (where.get(res, set()) & deps):
                if where.get(res):
                    b['scaled_physics'].append(res)
                else:
                    r.setdefault('unresolved', []).append('resource %s (scaled physics of %s)' % (res, ', '.join(sorted(owners))))


def placed_variations(bundles, probe, rime, game, work):
    """The object variations placements use that no mesh variation database loaded with the level binds
    (b['placed_variations'], as 'root name@hash'), which the build binds from the game database that does.

    The client looks every drawn mesh up by (mesh, variation) in the databases loaded and draws one with none with
    no variation set: a null read once it is in view (XP3_Shield: 25 TreeBeech_M_02_Cluster placed with a variation
    only XP3_Alborz and XP5_003 bind, a client exit 5 at 0x017DACBE, the server fine). A save records a variation
    per placement, which no root's own content reaches, and a root the level ships is no exception. Rime
    check_placed_variations checks each bundle's pairs against the databases of the bundles loaded with it (its
    dependencies and the save mode's game-mode bundles); a pair no database in the game binds stops the build."""
    for b in bundles:
        b['placed_variations'] = []
    # a root the closure adds is in the bundle's own database with its plain entries (slices(): b['mvdb'])
    plain = [{g.lower() for g in r.get('added') or {} if g not in (b.get('covered_by_parent') or ())}
             for b, r in zip(bundles, probe)]
    pairs = [[v for v in b.get('variations') or [] if not (v.endswith('@0') and v.rsplit('@', 1)[0] in own)]
             for b, own in zip(bundles, plain)]
    todo = [(i, dict(b, variations=p)) for i, (b, p) in enumerate(zip(bundles, pairs)) if p]
    if not todo:
        return
    lines = ['mount_game "%s" Frostbite2_0 true' % game, 'select_game 1']
    for i, b in todo:
        path = os.path.join(work, 'variations_%d.txt' % i)
        with open(path, 'w', encoding='utf-8') as f:
            f.write('\n'.join(b['variations']) + '\n')
        loaded = sorted({d.lower() for d in b['deps'] + b.get('candidates', [])})
        lines.append('check_placed_variations "@%s" %s' % (path, ','.join(loaded)))
    code, text, log_path = run_rime(rime, '\n'.join(lines + ['exit']) + '\n', work, 'variations')
    parts = re.split(r'^check_placed_variations: .*$', text, flags=re.M)
    if code != 0 or len(parts) != len(todo) + 1:
        raise SystemExit('error: Rime check_placed_variations failed (exit %d, log %s):\n%s' % (code, log_path, text[-3000:]))
    nowhere = []
    for (i, b), part in zip(todo, parts):
        b = bundles[i]
        b['placed_variations'] = sorted({m.group(1) for m in re.finditer(r'^MISSING (\S+?):', part, re.M)})
        nowhere += ['%s (%s)' % (m.group(1), b['save']) for m in re.finditer(r'^UNBOUND (\S+?):', part, re.M)]
    if nowhere:
        raise SystemExit('error: placed with a variation no mesh variation database in the game binds; the client '
                         'would draw it with no variation set: %s (log %s)' % (', '.join(nowhere), log_path))


def forks(bundles, rime, game, sb, work):
    """The blueprints each bundle carries that a bundle of the level loads too (b['forks'], [(partition, type, level
    bundles)]), which the build carries as forks: fresh guids and a new name, every reference the bundle makes to
    them repointed (Rime fork_partitions), and the save's placements repointed with them (repoint()).

    A blueprint the level's own bundles carry too is the same partition guid twice, and listed in the custom
    level's registry (carried_registry) it kept XP3_Shield's layout from ever finishing its load on the server; the
    same build with the blueprint forked loaded and a client joined. A fork is the same content under guids of its
    own; what it references keeps pointing at the game's partitions, so meshes, textures and their variations
    are untouched. Only blueprints are forked: a mesh or texture carried twice is no entity."""
    _, dups = check_textures(rime, game, sb, work, sorted({d for b in bundles for d in b['deps']}),
                             sorted({'win32/levels/%s/' % b['keys'][0].split('/')[0] for b in bundles}), gate=False)
    for i, b in enumerate(bundles):
        b['forks'] = sorted((p, k, w) for p, k, w in dups.get(('win32/' + b['bundle']).lower(), [])
                            if k.endswith('Blueprint'))
        b['forks_file'] = None
        if b['forks']:
            b['forks_file'] = os.path.join(work, 'forks_%d.txt' % i)
            with open(b['forks_file'], 'w', encoding='utf-8') as f:
                f.write(''.join(p + '\n' for p, _, _ in b['forks']))


FORKGUID = re.compile(r'^FORKGUID (\S+) (\S+) (\S+)$', re.M)


def repoint(results, saves_dir):
    """Point the placements of each forked blueprint in the saves (in saves_dir, as the level loader reads them) at
    the fork: blueprintCtrRef and parentData guids. Returns {save: placements repointed}."""
    done = {}
    for b, r in results:
        remap = r.get('forked') or {}
        if not remap:
            continue
        path = os.path.join(saves_dir, b['save'])
        with open(path, encoding='utf-8') as f:
            save = json.load(f)
        n = 0
        for obj in save.get('data') or []:
            hit = False
            for key in ('blueprintCtrRef', 'parentData'):
                ref = obj.get(key)
                if not isinstance(ref, dict):
                    continue
                for g in ('partitionGuid', 'instanceGuid', 'guid', 'primaryInstanceGuid'):
                    new = remap.get(str(ref.get(g) or '').lower())
                    if new:
                        ref[g] = new.upper()
                        hit = True
            n += hit
        with open(path, 'w', encoding='utf-8') as f:
            json.dump(save, f)
        done[b['save']] = n
    return done


def carried_registry(bundles, reports, rime, game, work):
    """The registry entries each bundle's carried content needs (r['registry'], {'RegistryContainer.<Kind>':
    [{PartitionGuid, InstanceGuid}]}), for the level loader to list in the custom level's RegistryContainer
    (registry()).

    A client resolves the entities the server ghosts through the registries the level and its sub-worlds list,
    and a closure bundle has none of its own: with carried vehicle wrecks (from game modes the custom level cannot
    see) listed nowhere, XP3_Shield and XP5_002 ran on the server and every joining client exited 5 at deploy, and
    with their entries in the custom level's RegistryContainer the client joins. A game sub-world lists the same
    entries for the blueprints it ships (XP5_002's CQL: a T90 wreck's PhysicsEntityData and its blueprint). Rime
    derive_roots_registry derives them from each carried root's closure with the registry rules derive_registry
    measures against the game; a forked
    blueprint's entries name the fork."""
    todo = [(i, b, r) for i, (b, r) in enumerate(zip(bundles, reports)) if r['added']]
    for r in reports:
        r['registry'] = {}
    if not todo:
        return
    lines = ['mount_game "%s" Frostbite2_0 true' % game, 'select_game 1']
    outs = {}
    for i, b, r in todo:
        roots = os.path.join(work, 'carried_%d.txt' % i)
        with open(roots, 'w', encoding='utf-8') as f:
            f.write(''.join(root + '\n' for root in sorted(r['added'])))
        outs[i] = os.path.join(work, 'registry_%d.json' % i)
        lines.append('derive_roots_registry "@%s" "%s"' % (roots, outs[i]))
    code, text, log_path = run_rime(rime, '\n'.join(lines + ['exit']) + '\n', work, 'registry')
    for i, b, r in todo:
        if code != 0 or not os.path.isfile(outs[i]):
            raise SystemExit('error: Rime derive_roots_registry failed (exit %d, log %s):\n%s' % (code, log_path, text[-3000:]))
        forked = r.get('forked') or {}
        with open(outs[i], encoding='utf-8') as f:
            entries = json.load(f)
        r['registry'] = {kind: [{k: forked.get(str(v).lower(), str(v).lower()) for k, v in ref.items()} for ref in refs]
                         for kind, refs in sorted(entries.items()) if refs}


def transient_bangers(saves, results, rime, game, log_path=None):
    """For the level loader (LevelLoaderGen in/transient_bangers.json): "<Level>/<GameMode>" of each save -> the
    blueprints it places that the server keeps as transient bangers, {partition guid: {Name, TimeToLive}}, a
    forked blueprint under its fork's guid too (repoint). The level loader emits their placements after every
    other placement.

    Rime find_transient_bangers lists them: a blueprint whose Object is a BangerEntityData and which has no
    connections (the AH6 and AH-1Z wreck parts, the delivery truck hood). Observed on XP3_Shield and XP5_002
    layouts: the server removes such a banger TimeToLive seconds after the round starts, and every static banger
    the level spawned after the first one never reached a client that joined later (the client held the two
    wrecks placed ahead of the first AH6 wreck and none of the six bangers after it). The game's own levels place
    none; they are the wreckage a vehicle spawns when it is destroyed."""
    todo = []
    for name, save in saves:
        header = save.get('header') or {}
        guids = sorted({str((o.get('blueprintCtrRef') or {}).get('partitionGuid') or '').lower()
                        for o in save.get('data') or []} - {''})
        if guids:
            todo.append(('%s/%s' % (str(header.get('mapName')).split('/')[-1], header.get('gameModeName')), name, guids))
    if not todo:
        return {}
    work = tempfile.mkdtemp(prefix='level-transient-')
    try:
        lines = ['mount_game "%s" Frostbite2_0 true' % game, 'select_game 1']
        outs = []
        for i, (key, name, guids) in enumerate(todo):
            listed = os.path.join(work, 'blueprints_%d.txt' % i)
            with open(listed, 'w', encoding='utf-8') as f:
                f.write(''.join(g + '\n' for g in guids))
            outs.append(os.path.join(work, 'transient_%d.json' % i))
            lines.append('find_transient_bangers "@%s" "%s"' % (listed, outs[-1]))
        code, text, log = run_rime(rime, '\n'.join(lines + ['exit']) + '\n', work, 'transient', log_path)
        forked = {}
        for b, r in results:
            forked.setdefault(b['save'], {}).update(r.get('forked') or {})
        out = {}
        for (key, name, guids), path in zip(todo, outs):
            if code != 0 or not os.path.isfile(path):
                raise SystemExit('error: Rime find_transient_bangers failed (exit %d, log %s):\n%s' % (code, log, text[-3000:]))
            with open(path, encoding='utf-8') as f:
                found = {k.lower(): v for k, v in json.load(f).items()}
            remap = forked.get(name) or {}
            found.update({remap[g].lower(): v for g, v in list(found.items()) if g in remap})
            if found:
                out.setdefault(key, {}).update(found)
        return out
    finally:
        shutil.rmtree(work, ignore_errors=True)


def transient_warnings(transient, saves):
    """One loud line per transient banger blueprint a save places (transient_bangers): how many placements, and
    when the server removes them."""
    lines = []
    for name, save in saves:
        header = save.get('header') or {}
        key = '%s/%s' % (str(header.get('mapName')).split('/')[-1], header.get('gameModeName'))
        found = transient.get(key) or {}
        counts = {}
        for o in save.get('data') or []:
            g = str((o.get('blueprintCtrRef') or {}).get('partitionGuid') or '').lower()
            if g in found:
                counts[g] = counts.get(g, 0) + 1
        for g, n in sorted(counts.items(), key=lambda p: found[p[0]]['Name']):
            ttl = float(found[g].get('TimeToLive') or 0)
            when = ('the server removes each %g s after the round starts (its TimeToLive)' % ttl
                    if ttl > 0 else 'the server keeps each, but as a dynamic object rather than a level object, which '
                    'a client that joins later is not sure to get')
            lines.append('WARNING %s: %d placement(s) of %s are transient bangers: %s. They are emitted after every '
                         'other placement so they cannot hide the level\'s static objects from joining clients.'
                         % (key, n, found[g]['Name'], when))
    return lines


def registry(results):
    """For the level loader (LevelLoaderGen in/content_registry.json): "<Level>/<GameMode>" of each save -> the
    registry entries its carried content needs (carried_registry)."""
    out = {}
    for b, r in results:
        for kind, refs in (r.get('registry') or {}).items():
            have = out.setdefault(b['header_key'], {}).setdefault(kind, [])
            have += [ref for ref in refs if ref not in have]
    return out


def closures(bundles, rime, game, sb_name, log_path=None):
    """Build the closure bundles into one superbundle with Rime: a probe (closures, mesh variation databases over
    every root, shader coverage against the level's own databases), then the build (each bundle's shader slice
    ahead of its roots and its database over the roots it adds), then check_built_textures as a gate. Returns
    ({'.sb': path, '.toc': path} in a temporary folder the caller removes, reports, the check's lines, the folder)."""
    work = tempfile.mkdtemp(prefix='level-content-')
    probe_dir = os.path.join(work, 'probe')
    os.makedirs(probe_dir)
    code, text, plog = run_rime(rime, rime_commands(bundles, game, os.path.join(work, 'probe-out'), sb_name, probe_dir),
                                work, 'probe', log_path and log_path.replace('.log', '-probe.log'))
    if code != 0 or 'Superbundle successfully built' not in text:
        raise SystemExit('error: the Rime probe failed (exit %d, log %s):\n%s' % (code, plog, text[-3000:]))
    check_complete(text, plog)
    probe = parse_log(text, bundles)
    if any(b['candidates'] for b in bundles):
        choose_parents(bundles, probe, rime, game, os.path.join(work, 'probe-out', *sb_name.split('/')) + '.sb', work)
    scaled_physics(bundles, probe, rime, game, work)
    placed_variations(bundles, probe, rime, game, work)
    forks(bundles, rime, game, os.path.join(work, 'probe-out', *sb_name.split('/')) + '.sb', work)
    slices(bundles, probe, probe_dir, work)

    out_dir = os.path.join(work, 'out')
    code, text, log_path = run_rime(rime, rime_commands(bundles, game, out_dir, sb_name), work, 'closure', log_path)
    if code != 0 or 'Superbundle successfully built' not in text:
        raise SystemExit('error: Rime could not build the closure bundles (exit %d, log %s):\n%s'
                         % (code, log_path, text[-3000:]))
    check_complete(text, log_path)
    reports = parse_log(text, bundles)
    # what each bundle's slice and database came to (Rime prints one bundle's lines before its "Building bundle")
    for b, r, part in zip(bundles, reports, text.split('Building bundle. Please wait...')):
        m = re.search(r"^Built slice '[^']*' \(\d+ bytes\): (\d+) of (\d+) shader\(s\)", part, re.M)
        r['slice'] = (int(m.group(1)), int(m.group(2))) if m else (0, 0)
        m = re.search(r"^Built '[^']*meshvariationdb[^']*' with (\d+) entries", part, re.M)
        r['mvdb_entries'] = int(m.group(1)) if m else 0
        # every placed variation found missing is bound by the database built for it, or the build is not shipped
        bound = {'%s@%s' % (m.group(2).lower(), m.group(1))
                 for m in re.finditer(r'^Variation (\d+) of (\S+): \d+ key\(s\)', part, re.M)}
        lost = [v for v in b.get('placed_variations') or [] if v.lower() not in bound]
        if lost:
            raise SystemExit('error: %s: placed variation(s) the build did not bind, which the client would draw with '
                             'no variation set: %s (log %s)' % (b['bundle'], ', '.join(lost), log_path))
        r['forked'] = {m.group(1).lower(): m.group(2).lower() for m in FORKGUID.finditer(part)}
        if b.get('forks') and not r['forked']:
            raise SystemExit('error: %s: Rime forked none of the %d blueprint(s) the level loads too (log %s)'
                             % (b['bundle'], len(b['forks']), log_path))
        if b['slice_shaders'] and r['slice'][0] != len(b['slice_shaders']):
            raise SystemExit('error: %s: the shader slice has %d of %d shaders (log %s)'
                             % (b['bundle'], r['slice'][0], len(b['slice_shaders']), log_path))
    built = os.path.join(out_dir, *sb_name.split('/'))
    files = {ext: built + ext for ext in ('.sb', '.toc')}
    for path in files.values():
        if not os.path.isfile(path):
            raise SystemExit('error: Rime wrote no %s (log %s)' % (path, log_path))
    # the superbundle is checked as a whole: what any of its bundles was built against counts as loaded
    check, dups = check_textures(rime, game, files['.sb'], work, sorted({d for b in bundles for d in b['deps']}),
                                 sorted({'win32/levels/%s/' % b['keys'][0].split('/')[0] for b in bundles}))
    carried_registry(bundles, reports, rime, game, work)
    for b, r in zip(bundles, reports):
        r['duplicates'] = dups.get(('win32/' + b['bundle']).lower(), [])
        twice = [p for p, k, _ in r['duplicates'] if k.endswith('Blueprint')]
        if twice:
            raise SystemExit('error: %s carries blueprint(s) the level loads too, not forked (the server hangs loading the level): %s '
                             '(log %s)' % (b['bundle'], ', '.join(twice), log_path))
    return files, reports, check, work


def write(bundles, reports, files, out, name, version):
    """Write the content mod: the closure superbundle, the per-level table and the hook. Returns the level keys
    it serves ([] and nothing written when no bundle carries anything)."""
    sb_name, mount = names(name)
    kept = [(b, r) for b, r in zip(bundles, reports)
            if r['partitions'] > 0 or b.get('scaled_physics') or b.get('placed_variations')]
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
    # `after`: the level's own bundles the closure was built against (its main bundle), which must have loaded
    # when it does; `load`: the call it joins (ext/Shared/__init__.lua). Shared bundles, e.g. RMBundles', are
    # another mod's to load: never waited for.
    def own(b):
        prefix = 'win32/levels/%s/' % b['keys'][0].split('/')[0]
        return [d[len('win32/'):] for d in b['deps'] if d.startswith(prefix)]
    levels = {k: dict({'bundle': b['bundle'], 'after': own(b), 'load': b.get('load', LOADS[0])},
                      **({'parent': b['parent'][len('win32/'):], 'chain': list(b['chain'])} if b.get('parent') else {}))
              for b, _ in kept for k in b['keys']}
    _write(os.path.join(shared, 'Content', 'Levels.lua'),
           header + '-- The bundle each level and game mode loads: what its save places from other levels, with its\n'
           '-- closure (tools/content_mod.py), after the level\'s own bundles it was built against (`after`), in the\n'
           '-- LoadBundles call `load` names.\n'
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


def build(saves, out, name, version, rime, game, gamemode_map=None, shared=(), log_path=None, load='sub-world'):
    """Plan, build with Rime and write the content mod for `saves` [(path, save dict)]. Returns (level keys
    served, [(bundle plan, report)])."""
    bundles = plan(saves, name, gamemode_map, shared, load)
    if not any(b['roots'] for b in bundles):
        return [], []
    files, reports, check, work = closures(bundles, rime, game, names(name)[0], log_path)
    try:
        levels = write(bundles, reports, files, out, name, version)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    for r in reports:
        r['check'] = check
    return levels, list(zip(bundles, reports))


def parents(results):
    """For the level loader (LevelLoaderGen in/subworld_parents.json): "<Level>/<GameMode>" of each save -> the
    sub-worlds from the LevelData down to the one its custom level is nested under, each referencing the next, for
    the bundles that chose one. Also when the bundle carries nothing and is not written: a chain is chosen only
    when it holds something the save places, and the layout then reaches that only by being nested under it."""
    return {b['header_key']: list(b['chain']) for b, r in results if b.get('parent')}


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
        if b.get('scaled_physics'):
            lines.append('  scaled physics the level lacks for objects placed at that scale: ' + ', '.join(b['scaled_physics']))
        if r.get('registry'):
            lines.append('  registered in the custom level\'s RegistryContainer for what it carries (with a carried networked '
                         'entity listed nowhere, a joining client died at deploy): %s'
                         % ', '.join('%d %s' % (len(v), k.split('.')[-1]) for k, v in sorted(r['registry'].items())))
        if b.get('forks'):
            lines.append('  forked (fresh guids, placements repointed) as the level loads them too (listed in the registry '
                         'under the level\'s own guid, the server never finished loading): %d blueprint(s):' % len(b['forks']))
            lines += ['    %s (%s; also in %s)' % (p, k, w) for p, k, w in b['forks']]
        if b.get('placed_variations'):
            lines.append('  placed variations no database loaded with the level binds, bound from the game\'s: '
                         + ', '.join(b['placed_variations']))
        for root in r['unresolved_roots']:
            lines.append('  WARNING: placed partition %s is in no mounted superbundle; the objects using it cannot load'
                         % root)
        for item in r['unresolved'][:20]:
            lines.append('  WARNING: unresolved %s' % item)
        if len(r['unresolved']) > 20:
            lines.append('  WARNING: ... %d more unresolved' % (len(r['unresolved']) - 20))
        lines.append('  shader slice: %d of %d shader(s) the level lacks; mesh variation database: %d entries over %d root(s)'
                     % (r.get('slice', (0, 0))[0], r.get('slice', (0, 0))[1], r.get('mvdb_entries', 0), len(b.get('mvdb') or [])))
        for item in r['terrains']:
            lines.append('  terrain left out: %s' % item)
        if b.get('candidates'):
            choice = ', '.join('%s %d root(s)/%d partition(s)' % (c[len('win32/'):], n, m)
                               for c, (n, m) in sorted((b.get('choice') or {}).items()))
            lines.append('  custom level nested under %s (what the main-bundle probe copied from each reachable one, with '
                         'its chain: %s%s)' % (' > '.join(b['chain']) if b.get('parent') else 'the level itself',
                                                 choice or 'nothing',
                                                 ''.join('; %s: %s' % (what, ', '.join(c[len('win32/'):] for c in b[key]))
                                                         for key, what in (
                                                             ('too_deep', 'below the sub-world the level references, '
                                                              'so too deep to nest in (a client dies joining)'),
                                                             ('unreachable', 'not reachable in this mode'))
                                                         if b.get(key))))
        if 'duplicates' in r:
            dups = r['duplicates']
            named = sorted((p, k, w) for p, k, w in dups if breakable(p, k))
            lines.append('  loads in the %s call; %d partition(s) the level\'s own bundles carry too, %d of them '
                         'breakable/destruction blueprints%s' % (b.get('load', LOADS[0]), len(dups), len(named),
                                                                 ':' if named else ''))
            lines += ['    %s (%s; also in %s)' % (p, k, w) for p, k, w in named]
    if results and results[0][1].get('check'):
        lines.append('check_built_textures:')
        lines += ['  ' + l.strip() for l in results[0][1]['check'] if not l.startswith('  ')
                  and 'level\'s own bundles carry too' not in l]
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
