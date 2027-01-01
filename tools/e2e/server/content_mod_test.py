#!/usr/bin/env python3
"""Offline test of tools/content_mod.py (what `tools/level.py build` puts in a map mod besides its layout).

    python3 tools/e2e/server/content_mod_test.py        (LUA: a Lua 5.4 interpreter, default lua5.4)

No game and no Rime: the closure build is Rime's, so this checks everything around it. The roots a save places
(objects and EBX overrides, not the override partitions themselves), the bundles planned per save (the save's own
mode, whose custom level the loader may nest under one of its game-mode sub-worlds, and the modes gamemode_map.json
adds, built against the main bundle alone), the choice of that game-mode sub-world from the probe's duplicates, the
Rime probe and build commands (shader slice ahead of the roots, the mesh
variation database after them), the reading of a Rime log and of check_built_textures' duplicate report, the mod
written from stand-in superbundle files (twice, byte for byte the same), that two saves claiming one level and mode
are refused, and that a bundle carrying nothing is left out. Then runs content_mod_test.lua against the written mod
under real Lua: the LoadBundles hook, in both load positions.
"""
import filecmp
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import uuid

HERE = os.path.dirname(os.path.abspath(__file__))
ME = os.path.normpath(os.path.join(HERE, '..', '..', '..'))
sys.path.insert(0, os.path.join(ME, 'tools'))
import content_mod  # noqa: E402

failed = []


def check(name, ok, detail=''):
    print('  %s %s%s' % ('PASS' if ok else 'FAIL', name, (': %s' % detail) if not ok and detail else ''))
    if not ok:
        failed.append(name)


A = 'aaaaaaaa-0000-0000-0000-00000000000a'   # placed: another level's prop
B = 'bbbbbbbb-0000-0000-0000-00000000000b'   # referenced from an EBX override
OWN = 'cccccccc-0000-0000-0000-00000000000c'  # the override partition itself


def save(level, mode, data=(), ebx=(), required=()):
    header = {'projectName': 'p', 'mapName': level, 'gameModeName': mode,
              'requiredBundles': {b: True for b in required}}
    return {'header': header, 'data': list(data), 'ebx': list(ebx)}


def obj(guid):
    return {'guid': 'x', 'blueprintCtrRef': {'typeName': 'ObjectBlueprint', 'name': 'n', 'partitionGuid': guid.upper()}}


OVERRIDE = {'objectGuid': 'o', 'name': 'n', 'partition': {'$guid': OWN, '$instances': [
    {'$type': 'ObjectBlueprint', 'Object': {'$partitionGuid': B, '$instanceGuid': 'i'},
     'Self': {'$partitionGuid': OWN, '$instanceGuid': 'j'}}]}}
SAVES = [
    ('XP1_002_b.json', save('XP1_002', 'ConquestLarge0', [obj(A), obj(A), obj(content_mod.ZERO_GUID)], [OVERRIDE],
                            ['Levels/XP1_002/XP1_002', 'Levels/XP1_002/CQ_L', 'Levels/MP_013/MP_013', 'gameconfigurations/game'])),
    ('MP_003_c.json', save('MP_003', 'ConquestLarge0', [obj(A)])),
]
GAMEMODE_MAP = {'XP1_002/ConquestLarge0': ['XP1_002/AdvanceAndSecureStd']}


def fake_log(bundles):
    """What Rime prints for these bundles: XP1_002's root A added (B unresolved), MP_003's covered by the level."""
    lines = ['Mounting game. Please wait...']
    for b in bundles:
        for r in b['roots']:
            name = {A: 'levels/mp_013/props/crate', B: B}[r]
            covered = b['save'].startswith('MP_003')
            lines.append('Root %s is \'%s\'.' % (r, name) if r == A else '')
            lines.append("Closure of '%s': +%d partition(s), +2 resource(s), +3 chunk(s), 1 already covered." % (name, 0 if covered or r == B else 4))
            if r == A and not covered:
                lines.append('ROOT %s from win32/levels/mp_013/mp_013 / win32/levels/mp_013/mp_013' % name)
                lines += ['1 terrain part(s) left out (exclude_terrain):', '  TERRAIN resource levels/mp_013/terrain/terrain.streamingtree <- x']
            if r == B:
                lines += ['1 unresolved reference(s):', '  partition %s' % B]
        lines.append('Building bundle. Please wait...')
    for b in bundles:
        lines.append('CONTENT Win32/%s chunk refs=3 ref_bytes=3000000 inline=1 inline_bytes=500000' % b['bundle'])
    lines.append('Superbundle successfully built!')
    return '\n'.join(lines) + '\n'


def main():
    work = tempfile.mkdtemp(prefix='content-mod-test-')
    try:
        print('roots')
        roots = content_mod.roots(SAVES[0][1])
        check('placed blueprints and what overrides reference; not the overrides, not the zero guid', roots == [A, B], roots)
        asset = {'objectGuid': '', 'name': 'MapEditorAssets/x', 'partition': {'$guid': OWN, '$instances': []}}
        nested = str(uuid.uuid5(content_mod.OVERRIDE_PARTITION_NS, 'blueprint:' + OWN))
        check('an editor asset is the save\'s own', content_mod.roots(save('MP_001', 'm', [obj(nested)], [asset])) == [])

        print('plan')
        scoped = content_mod.plan(SAVES, 'example', GAMEMODE_MAP, ['XP1_002=Levels/Shared/Prop'])
        check('level providers cover every alias of that layout only',
              ['win32/levels/shared/prop' in b['deps'] for b in scoped] == [True, False])
        check('main bundle remains last for editor insertion',
              scoped[0]['deps'][-1].endswith('/xp1_002'))
        aliases = content_mod.plan(SAVES, 'xp1-002-b', GAMEMODE_MAP, ['Levels/RM/Core'])
        check('one closure for all aliases, with no mode-specific parent',
              len(aliases) == 2 and aliases[0]['keys'] == ['xp1_002/conquestlarge0', 'xp1_002/advanceandsecurestd']
              and aliases[0]['candidates'] == [])
        # Exercise nesting separately with two independently authored layouts.
        separate = SAVES[:1] + [('aas.json', save('XP1_002', 'AdvanceAndSecureStd',
                                                 SAVES[0][1]['data'], [OVERRIDE]))] + SAVES[1:]
        bundles = content_mod.plan(separate, 'xp1-002-b', None, ['Levels/RM/Core'])
        got = [(b['bundle'], b['keys']) for b in bundles]
        check('independent saves use distinct content paths', got == [
            ('mapeditor/xp1_002_b/xp1_002_conquestlarge0', ['xp1_002/conquestlarge0']),
            ('mapeditor/xp1_002_b/xp1_002_advanceandsecurestd', ['xp1_002/advanceandsecurestd']),
            ('mapeditor/xp1_002_b/mp_003', ['mp_003/conquestlarge0'])], got)
        base = list(content_mod.GLOBAL_BUNDLES) + ['win32/levels/rm/core', 'win32/levels/xp1_002/xp1_002']
        check('built against the main bundle, globals and shared until a game-mode sub-world is chosen',
              bundles[0]['deps'] == base and bundles[1]['deps'] == base, bundles[0]['deps'])
        check('only the save\'s own mode may nest, under the game-mode bundles it loads',
              bundles[0]['candidates'] == ['win32/levels/xp1_002/cq_l'] and bundles[1]['candidates'] == []
              and bundles[2]['candidates'] == [], [b['candidates'] for b in bundles])
        main_plan = content_mod.plan(SAVES, 'xp1-002-b', GAMEMODE_MAP, ['Levels/RM/Core'], 'main')
        check('loads in the sub-world call unless asked; in the main call, one bundle per save and no nesting',
              bundles[0]['load'] == 'sub-world' and [(b['load'], b['keys'], b['candidates']) for b in main_plan] == [
                  ('main', ['xp1_002/conquestlarge0', 'xp1_002/advanceandsecurestd'], []), ('main', ['mp_003/conquestlarge0'], [])],
              main_plan)
        try:
            content_mod.plan(SAVES, 'x', None, (), 'conquest')
            check('an unknown load position: refused', False)
        except SystemExit:
            check('an unknown load position: refused', True)
        try:
            content_mod.plan(SAVES + [('XP1_002_d.json', save('XP1_002', 'AdvanceAndSecureStd'))], 'x', GAMEMODE_MAP)
            check('two saves loaded as one level and mode: refused', False)
        except SystemExit as e:
            check('two saves loaded as one level and mode: refused', 'xp1_002/advanceandsecurestd' in str(e), e)

        probe = content_mod.rime_commands(bundles, '/game', '/out', 'Win32/mapeditor/xp1_002_b', '/probe')
        check('probe: a database over every root, then shader coverage against the level\'s own databases',
              'build_mesh_variation_db %s;%s 1\nshader_coverage "^levels/xp1_002/" "/probe/shaders_0.json"' % (A, B) in probe
              and 'build_shader_slice' not in probe, probe)
        bundles[0].update(slice='mapeditor/xp1_002_b/xp1_002/shaderdb', slice_file='/w/slice_0.txt', mvdb=[A])
        cmds = content_mod.rime_commands(bundles, '/game', '/out', 'Win32/mapeditor/xp1_002_b')
        check('Rime: one bundle each, terrain excluded, roots by guid, non-strict',
              cmds.count('build_bundle Win32/mapeditor/xp1_002_b/') == 3 and cmds.count('exclude_terrain') == 3
              and 'reference_existing_partition %s 1 false' % A in cmds and cmds.rstrip().endswith('build\nexit'), cmds)
        first = cmds.index('reference_existing_partition %s' % A)
        check('the slice ahead of the roots, the database over the roots it adds after them',
              cmds.index('build_shader_slice mapeditor/xp1_002_b/xp1_002/shaderdb "@/w/slice_0.txt"') < first
              < cmds.index('build_mesh_variation_db %s 1' % A) and 'shader_coverage' not in cmds, cmds)

        print('Rime log')
        reports = content_mod.parse_log(fake_log(bundles), bundles)
        check('added roots with where they came from', reports[0]['added'] == {
            A: ('levels/mp_013/props/crate', 'win32/levels/mp_013/mp_013 / win32/levels/mp_013/mp_013')}, reports[0]['added'])
        check('an unresolved root', reports[0]['unresolved_roots'] == [B], reports[0]['unresolved_roots'])
        check('a root the level carries', reports[2]['covered'] == [A] and reports[2]['partitions'] == 0, reports[2])

        print('game-mode sub-world')
        choice_log = ('3 partition(s) carried that the level\'s own bundles carry too.\n'
                      '  Win32/mapeditor/xp1_002_b/xp1_002_conquestlarge0: 2\n'
                      '    DUP levels/mp_013/props/crate (ObjectBlueprint) also in Win32/levels/xp1_002/conquest\n'
                      '    DUP levels/mp_013/props/crate_mesh (RigidMeshAsset) also in Win32/levels/xp1_002/cq_l, Win32/levels/xp1_002/rush\n'
                      '  Win32/mapeditor/xp1_002_b/xp1_002_advanceandsecurestd: 1\n'
                      '    DUP levels/mp_013/props/crate (ObjectBlueprint) also in Win32/levels/xp1_002/cq_l\n')
        # the game's sub-world graph, as Rime dumps it: XP1_002's LevelData references Conquest (ConquestLarge0 and
        # ConquestSmall0), whose SubWorldData references CQ_L (ConquestLarge0); Conquest is not among the save's bundles
        def swd(kind, refs):
            inst = {'p': {'$type': kind, 'Objects': [{'InstanceGuid': 'r%d' % i} for i in range(len(refs))]}}
            for i, (bundle, modes) in enumerate(refs):
                inst['r%d' % i] = {'$type': 'SubWorldReferenceObjectData', 'BundleName': bundle, 'AutoLoad': True,
                                   'InclusionSettings': {'InstanceGuid': 's%d' % i}}
                inst['s%d' % i] = {'$type': 'SubWorldInclusionSettings', 'Settings': [{'InstanceGuid': 't%d' % i}]}
                inst['t%d' % i] = {'$type': 'SubWorldInclusionSetting', 'Criterion': {'InstanceGuid': 'gm'},
                                   'EnabledOptions': modes}
            return {'PrimaryInstanceGuid': 'p', 'Instances': inst}
        game_data = {
            'levels/xp1_002/xp1_002': swd('LevelData', [('Levels/XP1_002/Conquest', ['ConquestLarge0', 'ConquestSmall0']),
                                                         ('Levels/XP1_002/Rush', ['RushLarge0'])]),
            'levels/xp1_002/conquest': swd('SubWorldData', [('Levels/XP1_002/CQ_L', ['ConquestLarge0'])]),
            'levels/xp1_002/cq_l': swd('SubWorldData', []),
            'levelLayerInclusion'.lower(): {'PrimaryInstanceGuid': 'gm', 'Instances': {
                'gm': {'$type': 'WorldPartInclusionCriterion', 'Name': 'GameMode'}}},
        }
        dumped = []

        def fake_rime(rime, commands, work_dir, tag, log_path=None, keep_going=False):
            for line in commands.splitlines():
                m = re.match(r'^dump_partition_json (\S+) "(.*)"$', line)
                if m:
                    dumped.append(m.group(1))
                    if m.group(1) in game_data:
                        with open(m.group(2), 'w') as f:
                            json.dump(game_data[m.group(1)], f)
            return 0, choice_log if 'check_built_textures' in commands else '', '/w/%s.log' % tag
        real = content_mod.run_rime
        content_mod.run_rime = fake_rime
        try:
            content_mod.choose_parents(bundles, reports, 'rime', '/game', '/probe.sb', work)
        finally:
            content_mod.run_rime = real
        check('the sub-worlds between the LevelData and a candidate are dumped too, nothing outside the level',
              'levels/xp1_002/conquest' in dumped and 'levels/xp1_002/rush' in dumped
              and not any(d.startswith('levels/mp_003') and d != 'levels/mp_003/mp_003' for d in dumped), dumped)
        check('never nested deeper than the sub-world the LevelData references (a client dies joining CQ_L): CQ_L, '
              'two links down, gives way to Conquest at the top of its chain, which holds the placed root, and the '
              'build is against it; what CQ_L holds is carried, as from a sibling',
              bundles[0]['parent'] == 'win32/levels/xp1_002/conquest'
              and bundles[0]['chain'] == ['levels/xp1_002/conquest']
              and bundles[0]['deps'][-1:] == ['win32/levels/xp1_002/conquest']
              and 'win32/levels/xp1_002/cq_l' not in bundles[0]['deps']
              and bundles[0]['too_deep'] == ['win32/levels/xp1_002/cq_l'] and bundles[0]['unreachable'] == []
              and bundles[0]['choice'] == {'win32/levels/xp1_002/conquest': (1, 1)}, bundles[0])
        graph = content_mod.subworld_graph({k: v for k, v in game_data.items() if k != 'levellayerinclusion'})
        check('a sub-world the mode does not load is not reachable',
              content_mod.subworld_chain(graph, 'levels/xp1_002/xp1_002', 'levels/xp1_002/cq_l', 'ConquestSmall0', 'gm') is None
              and content_mod.subworld_chain(graph, 'levels/xp1_002/xp1_002', 'levels/xp1_002/cq_l', 'ConquestLarge0', 'other') is None)
        unreach = [dict(bundles[0], candidates=['win32/levels/xp1_002/dm'], deps=list(base)), bundles[1], bundles[2]]
        content_mod.run_rime = fake_rime
        try:
            content_mod.choose_parents(unreach, reports, 'rime', '/game', '/probe.sb', work)
        finally:
            content_mod.run_rime = real
        check('a candidate no chain reaches is never the parent: nothing left out for it',
              unreach[0]['parent'] is None and unreach[0]['deps'] == base and unreach[0]['covered_by_parent'] == []
              and unreach[0]['unreachable'] == ['win32/levels/xp1_002/dm'], unreach[0])
        check('its roots that bundle carries leave the mesh variation database', bundles[0]['covered_by_parent'] == [A],
              bundles[0]['covered_by_parent'])
        check('a mode gamemode_map adds stays in the level, against the main bundle',
              bundles[1]['parent'] is None and bundles[1]['deps'] == base, bundles[1])
        check('the level loader is told the chain', content_mod.parents(list(zip(bundles, reports))) == {
            'XP1_002/ConquestLarge0': ['levels/xp1_002/conquest']},
              content_mod.parents(list(zip(bundles, reports))))
        empty = [dict(reports[0], partitions=0)] + reports[1:]
        check('nested even when the bundle carries nothing: the layout reaches what the chain holds only from under it',
              content_mod.parents(list(zip(bundles, empty))) == {
                  'XP1_002/ConquestLarge0': ['levels/xp1_002/conquest']},
              content_mod.parents(list(zip(bundles, empty))))
        # scaled physics: XP5_002 ships FlatbedTrailer_01's 1.0 and 1.5 physics, not its 1.25
        T = 'dddddddd-0000-0000-0000-00000000000d'
        def placed(guid, scale):
            return {'guid': 'x', 'blueprintCtrRef': {'typeName': 'ObjectBlueprint', 'partitionGuid': guid.upper(),
                                                      'name': 'Objects/FlatbedTrailer_01/FlatbedTrailer_01'},
                    'transform': {'left': {'x': scale, 'y': 0, 'z': 0}, 'up': {'x': 0, 'y': scale, 'z': 0},
                                  'forward': {'x': 0, 'y': 0, 'z': scale}, 'trans': {'x': 0, 'y': 0, 'z': 0}}}
        sc = content_mod.scales({'data': [placed(T, 1.25), placed(T, 1.5), placed(T, 1.0), placed(T, 1.2501)]})
        check('world scales include unit transforms', sc == {T: ('objects/flatbedtrailer_01/flatbedtrailer_01', {1.0, 1.25, 1.5})}, sc)
        trailer = {'Instances': {'a': {'$type': 'HavokAsset', 'Name': 'Objects/FlatbedTrailer_01/FlatbedTrailer_01_Physics_0_Win32', 'Scale': 1.0},
                                 'b': {'$type': 'HavokAsset', 'Name': 'Objects/FlatbedTrailer_01/FlatbedTrailer_01_Physics_1_Win32', 'Scale': 1.25},
                                 'c': {'$type': 'HavokAsset', 'Name': 'Objects/FlatbedTrailer_01/FlatbedTrailer_01_Physics_2_Win32', 'Scale': 1.5}}}
        # Rime's where_is rows from a command file (no command echo): kind, superbundle, bundle, name
        where_log = ('resource\twin32/levels/mp_017/mp_017\twin32/levels/mp_017/mp_017\t'
                     'objects/flatbedtrailer_01/flatbedtrailer_01_physics_1_win32\n'
                     'resource\twin32/levels/xp5_002/xp5_002\tWin32/levels/xp5_002/xp5_002\t'
                     'objects/flatbedtrailer_01/flatbedtrailer_01_physics_2_win32\n')
        where_log += ('resource\twin32/levels/xp5_002/xp5_002\tWin32/levels/xp5_002/xp5_002\t'
                      'objects/flatbedtrailer_01/flatbedtrailer_01_physics_0_win32\n')
        asked = []
        def fake_scaled(rime, commands, work_dir, tag, log_path=None, keep_going=False):
            asked.append(commands)
            for m in re.finditer(r'^dump_partition_json (\S+) "([^"]+)"', commands, re.M):
                if m.group(1) == 'objects/flatbedtrailer_01/flatbedtrailer_01':
                    with open(m.group(2), 'w') as f:
                        json.dump(trailer, f)
            return 0, where_log if 'where_is' in commands else '', '/w/%s.log' % tag
        sb = [{'scales': sc, 'deps': ['win32/levels/xp5_002/xp5_002'], 'roots': [T]},
              {'scales': sc, 'deps': ['win32/levels/xp5_002/xp5_002'], 'roots': [T]}]
        sp = [{'covered': [T], 'unresolved': []}, {'covered': [], 'unresolved': []}]
        content_mod.run_rime = fake_scaled
        try:
            content_mod.scaled_physics(sb, sp, 'rime', '/game', work)
        finally:
            content_mod.run_rime = real
        check('the scaled physics the level lacks is carried for a root the level carries: 1.25, not the 1.5 it ships',
              sb[0]['scaled_physics'] == ['objects/flatbedtrailer_01/flatbedtrailer_01_physics_1_win32'], sb[0])
        check('a root the closure adds brings its own physics', sb[1]['scaled_physics'] == [], sb[1])
        # A native level carries only the 0.8 variant. A unit transform needs
        # the 1.1 variant, even though neither scale is exactly one.
        trailer['Instances']['a']['Scale'] = 0.8
        trailer['Instances']['b']['Scale'] = 1.1
        del trailer['Instances']['c']
        layouts = [dict(sb[0], scales=content_mod.scales({'data': [placed(T, scale)]}))
                   for scale in (1, 0.8, 0.799)]
        probes = [{'covered': [T], 'unresolved': []} for _ in layouts]
        content_mod.run_rime = fake_scaled
        try:
            content_mod.scaled_physics(layouts, probes, 'rime', '/game', work)
        finally:
            content_mod.run_rime = real
        check('unit scale chooses the closer asset without leaking it into another layout',
              layouts[0]['scaled_physics'] == sb[0]['scaled_physics'] and
              not layouts[1]['scaled_physics'] and not any(r['unresolved'] for r in probes), layouts)
        warnings = list(content_mod.collision_warnings(layouts[0]))
        check('the export explains the collision adjustment and exact matches stay quiet',
              len(warnings) == 1 and 'requested scale 1, nearest collision scale 1.1' in warnings[0]
              and not list(content_mod.collision_warnings(layouts[1]))
              and not list(content_mod.collision_warnings(layouts[2])), warnings)
        check('deleted placements do not request collision assets',
              not content_mod.scales({'data': [dict(placed(T, 1), isDeleted=True)]}))
        trailer['Instances']['physics_a'] = {'ScaledAssets': [{'InstanceGuid': 'A'}]}
        trailer['Instances']['physics_b'] = {'ScaledAssets': [{'InstanceGuid': 'B'}]}
        groups = content_mod.collision_groups(trailer)
        check('each physics entity has its own set of collision scales',
              sorted(s for group in groups for _, s in group) == [0.8, 1.1] and len(groups) == 2, groups)
        cmds = content_mod.rime_commands([dict(bundles[0], scaled_physics=sb[0]['scaled_physics'])], '/game', '/o', 'mapeditor/x')
        check('the build adds it as a resource, after the roots',
              'add_existing_resource objects/flatbedtrailer_01/flatbedtrailer_01_physics_1_win32 1' in cmds
              and cmds.index('add_existing_resource') > cmds.index('reference_existing_partition'), cmds)
        check('the probe does not', 'add_existing_resource' not in content_mod.rime_commands(
            [dict(bundles[0], scaled_physics=sb[0]['scaled_physics'])], '/game', '/o', 'mapeditor/x', '/probe'))
        # placed variations: XP3_Shield ships TreeBeech_M_02_Cluster's mesh with variation 2888823937, a save places
        # it with 3553520786, which only XP3_Alborz and XP5_003 bind
        TB = 'eeeeeeee-0000-0000-0000-00000000000e'
        pv = content_mod.variations({'data': [
            {'blueprintCtrRef': {'partitionGuid': TB.upper()}, 'variation': 3553520786},
            {'blueprintCtrRef': {'partitionGuid': TB.upper()}, 'variation': 3553520786},
            {'blueprintCtrRef': {'partitionGuid': TB.upper()}, 'variation': 2888823937},
            {'blueprintCtrRef': {'partitionGuid': TB.upper()}, 'variation': 0},
            {'blueprintCtrRef': {'partitionGuid': TB.upper()}},
            {'blueprintCtrRef': {'partitionGuid': TB.upper()}, 'variation': 12345, 'isDeleted': True}]})
        check('the placed (blueprint, variation) pairs: each once, a plain placement @0, none deleted',
              pv == [TB + '@0', TB + '@2888823937', TB + '@3553520786'], pv)
        SOUND = 'aaaaaaaa-0000-5000-8000-00000000000a'
        pv = content_mod.variations({
            'data': [{'blueprintCtrRef': {'partitionGuid': SOUND.upper()}}, {'blueprintCtrRef': {'partitionGuid': TB}}],
            'ebx': [{'name': 'MapEditorAssets/Sound', 'partition': {'$guid': SOUND.upper()}},
                    {'name': 'objects/tree', 'partition': {'$guid': TB}}]})
        check('an asset made in the editor is not looked for in the game', pv == [TB + '@0'], pv)
        check_log = ('MISSING objects/vegetation/treebeech_m_02_cluster/treebeech_m_02_cluster@3553520786: 1 of 1 key(s) unbound here; '
                     'bound in levels/xp3_alborz/xp3_alborz/meshvariationdb_win32\n'
                     'check_placed_variations: 2 pair(s) against 3 database(s); 1 bound, 1 missing (another level binds them), 0 bound nowhere.\n')
        asked = []
        def fake_variations(rime, commands, work_dir, tag, log_path=None, keep_going=False):
            asked.append(commands)
            return 0, check_log, '/w/%s.log' % tag
        vb = [{'variations': pv, 'deps': ['win32/levels/xp3_shield/xp3_shield'], 'candidates': ['win32/levels/xp3_shield/conquestlarge0'],
               'save': 's.json'}, {'variations': [], 'deps': [], 'save': 't.json'}]
        content_mod.run_rime = fake_variations
        try:
            content_mod.placed_variations(vb, [{}, {}], 'rime', '/game', work)
        finally:
            content_mod.run_rime = real
        check('checked against what loads with the level: its dependencies and the mode\'s game-mode bundles',
              len(asked) == 1 and 'win32/levels/xp3_shield/conquestlarge0,win32/levels/xp3_shield/xp3_shield' in asked[0], asked)
        check('a variation only another level binds is bound by the build',
              vb[0]['placed_variations'] == ['objects/vegetation/treebeech_m_02_cluster/treebeech_m_02_cluster@3553520786']
              and vb[1]['placed_variations'] == [], vb)
        check_log = check_log.replace('MISSING', 'UNBOUND')
        content_mod.run_rime = fake_variations
        try:
            content_mod.placed_variations(vb, [{}, {}], 'rime', '/game', work)
            stopped = None
        except SystemExit as e:
            stopped = str(e)
        finally:
            content_mod.run_rime = real
        check('a variation no database in the game binds stops the build, named', stopped and '@3553520786 (s.json)' in stopped, stopped)
        probe_commands = content_mod.rime_commands(
            [dict(bundles[0], variations=[TB + '@55', TB + '@0'])], '/game', '/o', 'mapeditor/x', '/probe')
        check('shader probe binds placed appearances before checking coverage',
              TB + '@0' not in probe_commands and probe_commands.index(TB + '@55') < probe_commands.index('shader_coverage'),
              probe_commands)
        plain = {'blueprintCtrRef': {'partitionGuid': TB.upper()}}
        explicit = dict(plain, variation=12)
        deleted = dict(plain, isDeleted=True)
        staged = [('edit.json', {'data': [plain, explicit, deleted]})]
        check_log = ('UNBOUND props/a@0: unavailable\n'
                     'check_placed_variations: 1 pair(s) against 0 database(s); 0 bound, 0 missing, 1 bound nowhere.\n')
        content_mod.run_rime = fake_variations
        try:
            try:
                content_mod.pin_defaults(staged, 'rime', '/game', work)
                stopped = None
            except SystemExit as exc:
                stopped = str(exc)
            check('no unambiguous replacement stops the export', stopped and 'props/a' in stopped, stopped)
            check_log = 'UNIQUE %s@0: props/a@55\n' % TB.lower() + check_log
            changes = content_mod.pin_defaults(staged, 'rime', '/game', work)
            check('pin only a missing default to the unique authored appearance',
                  changes == {'edit.json': {('props/a', 55)}} and plain['variation'] == 55
                  and explicit['variation'] == 12 and 'variation' not in deleted, staged)
        finally:
            content_mod.run_rime = real
        cmds = content_mod.rime_commands([dict(bundles[0], mvdb=[], placed_variations=['objects/x/x@5'])], '/game', '/o', 'mapeditor/x')
        check('a bundle adding no root of its own still builds a database for its placed variations',
              'build_mesh_variation_db - 1 objects/x/x@5' in cmds, cmds)
        cmds = content_mod.rime_commands([dict(bundles[0], mvdb=[A], placed_variations=['objects/x/x@5'])], '/game', '/o', 'mapeditor/x')
        check('with roots, the variations go with them', 'build_mesh_variation_db %s 1 objects/x/x@5' % A in cmds, cmds)
        check('the probe binds none', 'objects/x/x@5' not in content_mod.rime_commands(
            [dict(bundles[0], placed_variations=['objects/x/x@5'])], '/game', '/o', 'mapeditor/x', '/probe'))
        cmds = content_mod.rime_commands([dict(bundles[0], mvdb=[A], forks_file='/w/forks_0.txt')], '/game', '/o', 'mapeditor/x')
        check('the blueprints the level loads too are forked after the database, before the bundle is built',
              cmds.index('build_mesh_variation_db') < cmds.index('fork_partitions "@/w/forks_0.txt"') < cmds.index('\nbuild\n'), cmds)
        check('the probe forks nothing', 'fork_partitions' not in content_mod.rime_commands(
            [dict(bundles[0], forks_file='/w/forks_0.txt')], '/game', '/o', 'mapeditor/x', '/probe'))
        real_check = content_mod.check_textures
        content_mod.check_textures = lambda *a, **k: ([], {'win32/' + bundles[0]['bundle'].lower(): [
            ('vehicles/t90/other_level_only', 'ObjectBlueprint', 'win32/levels/xp5_002/cql'),
            ('vehicles/t90/t90_wreck', 'ObjectBlueprint', 'win32/levels/xp1_002/cq_l'),
            ('vehicles/t90/t90_wreck_mesh', 'RigidMeshAsset', 'win32/levels/xp1_002/cq_l')]})
        try:
            fb = [dict(bundles[0]), dict(bundles[1])]
            content_mod.forks(fb, 'rime', '/game', '/w/probe.sb', work)
        finally:
            content_mod.check_textures = real_check
        check('only the duplicated blueprints are forked, not their meshes',
              fb[0]['forks'] == [('vehicles/t90/t90_wreck', 'ObjectBlueprint', 'win32/levels/xp1_002/cq_l')]
              and open(fb[0]['forks_file']).read() == 'vehicles/t90/t90_wreck\n' and fb[1]['forks_file'] is None, fb)
        fork = fb[0]
        try:
            content_mod.confirmed_forks(fork, 'FORKGUID a b unrelated', 'test.log')
            check('unreported fork rejected', False)
        except SystemExit as exc:
            check('unreported fork rejected', 't90_wreck' in str(exc))
        omitted = 'FORK vehicles/t90/t90_wreck: not carried; nothing to fork'
        check('parent provides blueprint after probe',
              content_mod.confirmed_forks(fork, omitted, 'test.log') == {} and not fork['forks'])
        sd = os.path.join(work, 'saves')
        os.makedirs(sd, exist_ok=True)
        with open(os.path.join(sd, 's.json'), 'w') as f:
            json.dump({'data': [
                {'blueprintCtrRef': {'partitionGuid': '2D37F1E5-0CA2-11DE-82E0-ACED01FD4B56', 'instanceGuid': '2D37F1E6-0CA2-11DE-82E0-ACED01FD4B56'}},
                {'blueprintCtrRef': {'partitionGuid': 'AAAAAAAA-0CA2-11DE-82E0-ACED01FD4B56', 'instanceGuid': 'BBBBBBBB-0CA2-11DE-82E0-ACED01FD4B56'}},
                {'blueprintCtrRef': {'partitionGuid': '2D37F1E5-0CA2-11DE-82E0-ACED01FD4B56', 'instanceGuid': '2D37F1E6-0CA2-11DE-82E0-ACED01FD4B56'},
                 'originalRef': {'partitionGuid': '2D37F1E5-0CA2-11DE-82E0-ACED01FD4B56'}}]}, f)
        done = content_mod.repoint([({'save': 's.json'}, {'forked': {
            '2d37f1e5-0ca2-11de-82e0-aced01fd4b56': 'ceacdf35-6ca0-1f53-8283-8c40ba9e9f84',
            '2d37f1e6-0ca2-11de-82e0-aced01fd4b56': 'c70cd9ef-78fb-2068-8cc8-838513ce75fe'}}), ({'save': 't.json'}, {})], sd)
        data = json.load(open(os.path.join(sd, 's.json')))['data']
        check('placements of a forked blueprint load the fork; others and the original refs are untouched',
              done == {'s.json': 2} and data[0]['blueprintCtrRef'] == {'partitionGuid': 'CEACDF35-6CA0-1F53-8283-8C40BA9E9F84',
                                                                       'instanceGuid': 'C70CD9EF-78FB-2068-8CC8-838513CE75FE'}
              and data[1]['blueprintCtrRef']['partitionGuid'].startswith('AAAAAAAA')
              and data[2]['originalRef']['partitionGuid'].startswith('2D37F1E5'), (done, data))
        def fake_registry(rime, commands, work_dir, tag, log_path=None, keep_going=False):
            out = re.search(r'derive_roots_registry "@([^"]+)" "([^"]+)"', commands)
            asked.append(open(out.group(1)).read())
            with open(out.group(2), 'w') as f:
                json.dump({'RegistryContainer.EntityRegistry': [{'PartitionGuid': '2D37F1E5-0CA2-11DE-82E0-ACED01FD4B56',
                                                                 'InstanceGuid': '2d37f1e7-0ca2-11de-82e0-aced01fd4b56'}],
                           'RegistryContainer.AssetRegistry': []}, f)
            return 0, 'derive_roots_registry: 1 root(s)', '/w/registry.log'
        asked[:] = []
        rb = [dict(bundles[0], header_key='XP5_002/ConquestLarge0'), dict(bundles[1], header_key='XP5_002/ConquestLarge0')]
        rr = [{'added': {'2d37f1e5-0ca2-11de-82e0-aced01fd4b56': ('vehicles/t90/t90_wreck', 'x')},
               'forked': {'2d37f1e5-0ca2-11de-82e0-aced01fd4b56': 'ceacdf35-6ca0-1f53-8283-8c40ba9e9f84'}}, {'added': {}}]
        content_mod.run_rime = fake_registry
        try:
            content_mod.carried_registry(rb, rr, 'rime', '/game', work)
        finally:
            content_mod.run_rime = real
        check('the carried roots, and only bundles that carry any, get their registry derived',
              asked == ['2d37f1e5-0ca2-11de-82e0-aced01fd4b56\n'], asked)
        check('a forked blueprint\'s entries name the fork; empty kinds are dropped',
              rr[0]['registry'] == {'RegistryContainer.EntityRegistry': [{'PartitionGuid': 'ceacdf35-6ca0-1f53-8283-8c40ba9e9f84',
                                                                          'InstanceGuid': '2d37f1e7-0ca2-11de-82e0-aced01fd4b56'}]}
              and rr[1]['registry'] == {}, rr)
        check('the level loader gets them per save',
              list(content_mod.registry(list(zip(rb, rr)))) == ['XP5_002/ConquestLarge0'], content_mod.registry(list(zip(rb, rr))))
        check('terrain left out, content tallies', reports[0]['terrains'] and reports[0]['content']['chunk']['inline_bytes'] == 500000)
        reports[0]['duplicates'] = [('levels/mp_013/props/crate', 'ObjectBlueprint', 'win32/levels/xp1_002/cq_l'),
                                    ('vehicles/lav25/lav25_ad_wreck_mesh', 'RigidMeshAsset', 'win32/levels/xp1_002/cq_l'),
                                    ('architecture/me_house01/me_house01_garage_destruction', 'ObjectBlueprint', 'win32/levels/xp1_002/cq_l')]
        lines = content_mod.summary(list(zip(bundles, reports)))
        check('a summary line per bundle', len([l for l in lines if l.startswith('mapeditor/')]) == 3, lines)
        check('where it nests, and why not deeper',
              any('custom level nested under levels/xp1_002/conquest (' in l and 'too deep to nest in (a client dies joining): '
                  'levels/xp1_002/cq_l)' in l for l in lines), lines)
        check('duplicates counted, the breakable ones named',
              any('3 partition(s) the level\'s own bundles carry too, 1 of them breakable' in l for l in lines)
              and any('me_house01_garage_destruction (ObjectBlueprint; also in win32/levels/xp1_002/cq_l)' in l for l in lines)
              and not any('crate (' in l or 'wreck_mesh (' in l for l in lines), lines)
        dups = content_mod.parse_duplicates(
            '3 partition(s) carried that the level\'s own bundles carry too.\n  Win32/mapeditor/x/xp1_002: 1\n'
            '    DUP vehicles/a/a_wreck (ObjectBlueprint) also in Win32/levels/xp1_002/cq_l\n'
            '40 mesh(es): 0 LOD chunk(s) not carried.\n')
        check('the duplicate report parses', dups == {'win32/mapeditor/x/xp1_002': [
            ('vehicles/a/a_wreck', 'ObjectBlueprint', 'Win32/levels/xp1_002/cq_l')]}, dups)

        print('write')
        files = {}
        for ext in ('.sb', '.toc'):
            files[ext] = os.path.join(work, 'stand-in' + ext)
            with open(files[ext], 'w') as f:
                f.write('stand-in ' + ext)
        out = os.path.join(work, 'a', 'xp1-002-b-content')
        levels = content_mod.write(bundles, reports, files, out, 'xp1-002-b-content', '1.2.3')
        check('levels served (a bundle carrying nothing is left out)',
              levels == ['xp1_002/advanceandsecurestd', 'xp1_002/conquestlarge0'], levels)
        table = open(os.path.join(out, 'ext/Shared/Content/Levels.lua')).read()
        check('Levels.lua: the own mode after the main bundle and its chain, the others after the main bundle alone',
              table.count('["after"] = {\n\t\t\t\t"levels/xp1_002/xp1_002",\n\t\t\t\t"levels/xp1_002/conquest",\n'
                          '\t\t\t},') == 1
              and table.count('["after"] = {\n\t\t\t\t"levels/xp1_002/xp1_002",\n\t\t\t},') == 1
              and table.count('["parent"] = "levels/xp1_002/conquest"') == 1
              and table.count('["load"] = "sub-world"') == 2, table)
        mod = json.load(open(os.path.join(out, 'mod.json')))
        check('mod.json names the closure superbundle', mod.get('Superbundles') == ['Win32/mapeditor/xp1_002_b'], mod.get('Superbundles'))
        check('mod.json version and VEXT', mod.get('Version') == '1.2.3' and mod.get('HasVeniceEXT') is True)
        for rel in ('ext/Shared/__init__.lua', 'ext/Server/__init__.lua', 'ext/Client/__init__.lua',
                    'ext/Shared/Content/Levels.lua', 'sb/Win32/mapeditor/xp1_002_b.sb', 'sb/Win32/mapeditor/xp1_002_b.toc'):
            check('has ' + rel, os.path.isfile(os.path.join(out, rel)))
        check('no content packs in a built map', not os.path.exists(os.path.join(out, 'ext/Shared/ContentPacks')))

        again = os.path.join(work, 'b', 'xp1-002-b-content')
        content_mod.write(bundles, reports, files, again, 'xp1-002-b-content', '1.2.3')
        cmp = filecmp.dircmp(out, again)

        def same(c):
            return not (c.left_only or c.right_only or c.diff_files or c.funny_files) and all(same(s) for s in c.subdirs.values())
        check('two builds are the same', same(cmp))

        empty = os.path.join(work, 'c', 'x-content')
        check('nothing placed from other levels: nothing written',
              content_mod.write(bundles[2:], reports[2:], files, empty, 'x-content', '1') == [] and not os.path.exists(empty))

        print('fold')
        loader = os.path.join(work, 'loader')
        os.makedirs(os.path.join(loader, 'ext', 'Shared'))
        with open(os.path.join(loader, 'ext', 'Shared', '__init__.lua'), 'w') as f:
            f.write('-- loader\n')
        with open(os.path.join(loader, 'mod.json'), 'w') as f:
            json.dump({'Name': 'xp1-002-b', 'Superbundles': ['Win32/CustomLevels/XP1_002/XP1_002']}, f)
        content_mod.fold(out, loader)
        meta = json.load(open(os.path.join(loader, 'mod.json')))
        check('one mod: both superbundles, the content entry point required',
              meta['Superbundles'] == ['Win32/mapeditor/xp1_002_b', 'Win32/CustomLevels/XP1_002/XP1_002']
              and 'require "__shared/Content/Init"' in open(os.path.join(loader, 'ext', 'Shared', '__init__.lua')).read()
              and os.path.isfile(os.path.join(loader, 'sb', 'Win32', 'mapeditor', 'xp1_002_b.sb')), meta)

        print('runtime (Lua)')
        lua = os.environ.get('LUA') or shutil.which('lua5.4') or shutil.which('lua')
        if not lua:
            check('a Lua 5.4 interpreter (LUA=...)', False)
        else:
            main = os.path.join(work, 'm', 'xp1-002-b-content')
            main_reports = [reports[0], reports[2]]
            content_mod.write(main_plan, main_reports, files, main, 'xp1-002-b-content', '1.2.3')
            for mod, load in ((out, 'sub-world'), (main, 'main')):
                r = subprocess.run(lua.split() + [os.path.join(HERE, 'content_mod_test.lua'), mod, load])
                check('content_mod_test.lua (%s)' % load, r.returncode == 0, 'exit %d' % r.returncode)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print('FAILED: %s' % ', '.join(failed) if failed else 'all passed')
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
