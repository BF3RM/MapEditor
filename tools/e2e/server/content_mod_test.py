#!/usr/bin/env python3
"""Offline test of tools/content_mod.py (what `tools/level.py build` puts in a map mod besides its layout).

    python3 tools/e2e/server/content_mod_test.py        (LUA: a Lua 5.4 interpreter, default lua5.4)

No game and no Rime: the closure build is Rime's, so this checks everything around it. The roots a save places
(objects and EBX overrides, not the override partitions themselves), the bundles planned per save and mode (the
save's own mode with its game-mode bundles as dependencies, the modes gamemode_map.json adds with the main bundle
only), the Rime commands, the reading of a Rime log, the mod written from stand-in superbundle files (twice, byte
for byte the same), that two saves claiming one level and mode are refused, and that a bundle carrying nothing is
left out. Then runs content_mod_test.lua against the written mod under real Lua: the LoadBundles hook.
"""
import filecmp
import json
import os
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
        bundles = content_mod.plan(SAVES, 'xp1-002-b', GAMEMODE_MAP, ['Levels/RM/Core'])
        got = [(b['bundle'], b['keys']) for b in bundles]
        check('one bundle for the save\'s mode, one for the modes gamemode_map adds, one for a save in one mode', got == [
            ('mapeditor/xp1_002_b/xp1_002_conquestlarge0', ['xp1_002/conquestlarge0']),
            ('mapeditor/xp1_002_b/xp1_002', ['xp1_002/advanceandsecurestd']),
            ('mapeditor/xp1_002_b/mp_003_conquestlarge0', ['mp_003/conquestlarge0'])], got)
        check('the save\'s mode depends on its game-mode bundles, other levels\' bundles never',
              bundles[0]['deps'] == list(content_mod.GLOBAL_BUNDLES) + ['win32/levels/rm/core', 'win32/levels/xp1_002/xp1_002',
                                                                        'win32/levels/xp1_002/cq_l'], bundles[0]['deps'])
        check('the other modes depend on the main bundle only', bundles[1]['deps'][-1] == 'win32/levels/xp1_002/xp1_002'
              and 'win32/levels/xp1_002/cq_l' not in bundles[1]['deps'], bundles[1]['deps'])
        try:
            content_mod.plan(SAVES + [('XP1_002_d.json', save('XP1_002', 'AdvanceAndSecureStd'))], 'x', GAMEMODE_MAP)
            check('two saves loaded as one level and mode: refused', False)
        except SystemExit as e:
            check('two saves loaded as one level and mode: refused', 'xp1_002/advanceandsecurestd' in str(e), e)

        cmds = content_mod.rime_commands(bundles, '/game', '/out', 'Win32/mapeditor/xp1_002_b')
        check('Rime: one bundle each, terrain excluded, roots by guid, non-strict',
              cmds.count('build_bundle Win32/mapeditor/xp1_002_b/') == 3 and cmds.count('exclude_terrain') == 3
              and 'reference_existing_partition %s 1 false' % A in cmds and cmds.rstrip().endswith('build\nexit'), cmds)

        print('Rime log')
        reports = content_mod.parse_log(fake_log(bundles), bundles)
        check('added roots with where they came from', reports[0]['added'] == {
            A: ('levels/mp_013/props/crate', 'win32/levels/mp_013/mp_013 / win32/levels/mp_013/mp_013')}, reports[0]['added'])
        check('an unresolved root', reports[0]['unresolved_roots'] == [B], reports[0]['unresolved_roots'])
        check('a root the level carries', reports[2]['covered'] == [A] and reports[2]['partitions'] == 0, reports[2])
        check('terrain left out, content tallies', reports[0]['terrains'] and reports[0]['content']['chunk']['inline_bytes'] == 500000)
        check('a summary line per bundle', len([l for l in content_mod.summary(list(zip(bundles, reports))) if l.startswith('mapeditor/')]) == 3)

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
            argv = lua.split() + [os.path.join(HERE, 'content_mod_test.lua'), out]
            r = subprocess.run(argv)
            check('content_mod_test.lua', r.returncode == 0, 'exit %d' % r.returncode)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    print('FAILED: %s' % ', '.join(failed) if failed else 'all passed')
    return 1 if failed else 0


if __name__ == '__main__':
    sys.exit(main())
