#!/usr/bin/env python3
"""Offline test of tools/content_mod.py (the content mod `tools/level.py build` writes next to the loader).

    python3 tools/e2e/server/content_mod_test.py        (LUA: a Lua 5.4 interpreter, default lua5.4)

Builds the content mod from synthetic saves (a mount on MP_001, the RealityMod pack on XP1_002 served in a
second mode through gamemode_map.json, a save with no content), checks the files, that two builds are byte for
byte the same, and that a disagreement between two saves is refused. Then runs content_mod_test.lua against the
built mod under real Lua: the LoadBundles hook a server and client run on a level load.
"""
import filecmp
import json
import os
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ME = os.path.normpath(os.path.join(HERE, '..', '..', '..'))
sys.path.insert(0, os.path.join(ME, 'tools'))
import content_mod  # noqa: E402

failed = []


def check(name, ok, detail=''):
    print('  %s %s%s' % ('PASS' if ok else 'FAIL', name, (': %s' % detail) if not ok and detail else ''))
    if not ok:
        failed.append(name)


def save(level, mode, manifest=None):
    header = {'projectName': '%s_%s' % (level, mode), 'mapName': level, 'gameModeName': mode, 'requiredBundles': {}}
    if manifest is not None:
        header['bundleManifest'] = manifest
    return {'header': header, 'data': []}


SAVES = [
    ('MP_001_a.json', save('MP_001', 'ConquestLarge0',
                           {'packs': [], 'mounts': [{'superBundle': 'Levels/SP_Tank/SP_Tank', 'bundles': ['Levels/SP_Tank/SP_Tank']}]})),
    ('XP1_002_b.json', save('XP1_002', 'ConquestLarge0', {'packs': ['RealityMod', 'RealityMod'], 'mounts': []})),
    ('MP_003_c.json', save('MP_003', 'ConquestLarge0')),
]
GAMEMODE_MAP = {'XP1_002/ConquestLarge0': ['XP1_002/AdvanceAndSecureStd']}


def main():
    work = tempfile.mkdtemp(prefix='content-mod-test-')
    try:
        # The clone superbundle is built from a local game (tools/content_packs/build_refs.py, not committed):
        # stand-ins with known bytes, which the mod must carry unchanged.
        sb_root = os.path.join(work, 'me')
        os.makedirs(os.path.join(sb_root, 'sb', 'Win32', 'mapeditor'))
        for ext in ('sb', 'toc'):
            with open(os.path.join(sb_root, 'sb', 'Win32', 'mapeditor', 'realitymod_refs.' + ext), 'w') as f:
                f.write('stand-in ' + ext)
        out = os.path.join(work, 'a', 'rm-levelloader-content')
        print('build')
        levels = content_mod.build(SAVES, out, 'rm-levelloader-content', '1.2.3', GAMEMODE_MAP, sb_root)
        check('levels served', levels == ['mp_001/conquestlarge0', 'xp1_002/advanceandsecurestd', 'xp1_002/conquestlarge0'], levels)
        mod = json.load(open(os.path.join(out, 'mod.json')))
        check('mod.json names the clones\' superbundle', mod.get('Superbundles') == ['Win32/mapeditor/realitymod_refs'], mod.get('Superbundles'))
        check('mod.json version and VEXT', mod.get('Version') == '1.2.3' and mod.get('HasVeniceEXT') is True)
        for rel in ('ext/Shared/__init__.lua', 'ext/Server/__init__.lua', 'ext/Client/__init__.lua',
                    'ext/Shared/Content/Levels.lua', 'ext/Shared/Content/Packs.lua', 'ext/Shared/Content/Runtime.lua',
                    'ext/Shared/ContentPacks/ContentPacks.lua', 'ext/Shared/ContentPacks/RealityMod/Common.lua',
                    'ext/Shared/ContentPacks/RealityMod/Refs.lua', 'sb/Win32/mapeditor/realitymod_refs.sb',
                    'sb/Win32/mapeditor/realitymod_refs.toc', 'ext/Shared/Util/Logger.lua'):
            check('has ' + rel, os.path.isfile(os.path.join(out, rel)))
        check('editor-only pack files left out', not os.path.exists(os.path.join(out, 'ext/Shared/ContentPacks/RealityMod/Saves.lua')))

        again = os.path.join(work, 'b', 'rm-levelloader-content')
        content_mod.build(SAVES, again, 'rm-levelloader-content', '1.2.3', GAMEMODE_MAP, sb_root)
        cmp = filecmp.dircmp(out, again)

        def same(c):
            return not (c.left_only or c.right_only or c.diff_files or c.funny_files) and all(same(s) for s in c.subdirs.values())
        check('two builds are the same', same(cmp))

        empty = os.path.join(work, 'c', 'x-content')
        check('no content: nothing written', content_mod.build([SAVES[2]], empty, 'x-content', '1', None) == []
              and not os.path.exists(empty))

        clash = SAVES + [('XP1_002_d.json', save('XP1_002', 'AdvanceAndSecureStd', {'packs': [], 'mounts': [
            {'superBundle': 'levels/mp_013/mp_013', 'bundles': ['levels/mp_013/mp_013']}]}))]
        try:
            content_mod.build(clash, os.path.join(work, 'd', 'x-content'), 'x-content', '1', GAMEMODE_MAP)
            check('two saves loading different content for one level: refused', False)
        except SystemExit as e:
            check('two saves loading different content for one level: refused', 'xp1_002/advanceandsecurestd' in str(e), e)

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
