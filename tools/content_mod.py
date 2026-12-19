#!/usr/bin/env python3
"""The content mod of a level build: what a built level loads besides its own bundles.

A MapEditor project chooses extra content in the Bundle Manager: content packs (ext/Shared/ContentPacks/<Pack>,
e.g. RealityMod: other levels' objects) and mounts (bundles of any level superbundle). The project header carries
that choice as `bundleManifest = {packs, mounts}`. LevelLoaderGen bakes the level and knows nothing about it, so
`tools/level.py build` writes this second mod next to the level loader:

    <name>-content/
      mod.json                              Superbundles: every pack's terrain-free clones (Refs.lua)
      sb/Win32/<pack refs>.{sb,toc}         the clones (tools/content_packs/build_refs.py, from the local game)
      ext/Shared/__init__.lua               LoadBundles hook -> ContentPacks:GetBundles
      ext/Shared/ContentPacks/...           MapEditor's ContentPacks runtime and the packs, unchanged
      ext/Shared/Content/Levels.lua         "<level>/<mode>" -> {packs, mounts}, from the saves
      ext/Shared/Content/Packs.lua          the packs any level uses
      ext/Shared/Content/Runtime.lua        what ContentPacks needs from the editor, answered statically

The level then loads with neither MapEditor nor another bundle loader installed. Output is sorted and has no
timestamps, so two builds of the same saves are identical.
"""
import json
import os
import re
import shutil

HERE = os.path.dirname(os.path.abspath(__file__))
ME = os.path.normpath(os.path.join(HERE, '..'))
PACKS_DIR = os.path.join(ME, 'ext', 'Shared', 'ContentPacks')
TEMPLATES = os.path.join(HERE, 'content_mod')
# Files of a pack that only the editor uses (RealityMod/Saves.lua: the level saves Import RealityMod Levels adds).
EDITOR_ONLY = {'Saves.lua', 'SOURCE.txt'}


def _lower(v):
    return v.lower() if isinstance(v, str) else None


def normalize(manifest):
    """The manifest the editor would apply (BundleManager:Normalize): packs deduplicated, mounts lowercased and
    each bundle listed once."""
    manifest = manifest if isinstance(manifest, dict) else {}
    packs, seen = [], set()
    for pack in manifest.get('packs') or []:
        if isinstance(pack, str) and pack not in seen:
            seen.add(pack)
            packs.append(pack)
    mounts, seen_bundles = [], set()
    for mount in manifest.get('mounts') or []:
        sb = _lower(mount.get('superBundle')) if isinstance(mount, dict) else None
        if not sb:
            continue
        bundles = []
        for b in mount.get('bundles') or []:
            b = _lower(b)
            if b and b not in seen_bundles:
                seen_bundles.add(b)
                bundles.append(b)
        mounts.append({'superBundle': sb, 'bundles': bundles})
    return {'packs': packs, 'mounts': mounts}


def level_key(header):
    return '%s/%s' % (str(header['mapName']).split('/')[-1].lower(), str(header['gameModeName']).lower())


def level_keys(header, gamemode_map=None):
    """Every "<level>/<mode>" a save is loaded in: its own, and each mode the build's gamemode_map.json serves it
    in (LevelLoaderGen loads a RealityMod save of XP1_002/ConquestLarge0 in AdvanceAndSecureStd and the rest)."""
    keys = [level_key(header)]
    for target in (gamemode_map or {}).get('%s/%s' % (header['mapName'], header['gameModeName'])) or []:
        level, _, mode = str(target).partition('/')
        keys.append(level_key({'mapName': level, 'gameModeName': mode}))
    return keys


def manifests(saves, gamemode_map=None):
    """{level key: manifest} for every save that loads extra content. A key two saves disagree on is an error:
    the built level could only load one of them."""
    out = {}
    for path, save in saves:
        m = normalize(save['header'].get('bundleManifest'))
        if not m['packs'] and not m['mounts']:
            continue
        for key in level_keys(save['header'], gamemode_map):
            if key in out and out[key] != m:
                raise SystemExit('error: two saves for %s load different content (%s)' % (key, path))
            out[key] = m
    return out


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


def refs_superbundle(pack):
    """The superbundle holding a pack's terrain-free clones (its Refs.lua), or None."""
    path = os.path.join(PACKS_DIR, pack, 'Refs.lua')
    if not os.path.isfile(path):
        return None
    m = re.search(r"superBundle\s*=\s*['\"]([^'\"]+)['\"]", open(path, encoding='utf-8').read())
    return m.group(1) if m else None


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, 'w', encoding='utf-8', newline='\n') as f:
        f.write(text)


def build(saves, out, name, version, gamemode_map=None, sb_root=None):
    """Write the content mod for `saves` [(path, save dict)] to `out`. Returns the level keys it serves, or []
    (and writes nothing) when no save loads extra content. `gamemode_map`: the build's gamemode_map.json.
    `sb_root`: where the packs' clone superbundles were built (default: this MapEditor; build_refs.py)."""
    levels = manifests(saves, gamemode_map)
    if not levels:
        return []
    packs = sorted({p for m in levels.values() for p in m['packs']})
    for pack in packs:
        if not os.path.isfile(os.path.join(PACKS_DIR, pack, 'Common.lua')):
            raise SystemExit('error: content pack %r is not in this MapEditor (%s)' % (pack, PACKS_DIR))

    if os.path.exists(out):
        shutil.rmtree(out)
    shared = os.path.join(out, 'ext', 'Shared')
    os.makedirs(shared)

    shutil.copy(os.path.join(TEMPLATES, '__init__.lua'), os.path.join(shared, '__init__.lua'))
    for sub in ('Content', 'Util', 'ContentPacks'):
        os.makedirs(os.path.join(shared, sub))
    shutil.copy(os.path.join(TEMPLATES, 'Runtime.lua'), os.path.join(shared, 'Content', 'Runtime.lua'))
    shutil.copy(os.path.join(ME, 'ext', 'Shared', 'Util', 'Logger.lua'), os.path.join(shared, 'Util', 'Logger.lua'))
    shutil.copy(os.path.join(PACKS_DIR, 'ContentPacks.lua'), os.path.join(shared, 'ContentPacks', 'ContentPacks.lua'))
    for pack in packs:
        shutil.copytree(os.path.join(PACKS_DIR, pack), os.path.join(shared, 'ContentPacks', pack),
                        ignore=lambda d, names: [n for n in names if n in EDITOR_ONLY])

    header = '-- Generated by MapEditor tools/level.py build: do not edit.\n'
    # Both realms load the Shared scripts; each realm folder only has to exist.
    for realm in ('Server', 'Client'):
        write(os.path.join(out, 'ext', realm, '__init__.lua'), header + '-- Everything this mod does is in ext/Shared.\n')
    write(os.path.join(shared, 'Content', 'Levels.lua'), header + 'return ' + lua(levels) + '\n')
    write(os.path.join(shared, 'Content', 'Packs.lua'), header + 'return ' + lua(packs) + '\n')

    superbundles = []
    for pack in packs:
        sb = refs_superbundle(pack)
        if sb is None:
            continue
        for ext in ('sb', 'toc'):
            src = os.path.join(sb_root or ME, 'sb', 'Win32', sb + '.' + ext)
            if not os.path.isfile(src):
                raise SystemExit('error: %s missing; run tools/content_packs/build_refs.py --pack %s' % (src, pack))
            dst = os.path.join(out, 'sb', 'Win32', sb + '.' + ext)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            shutil.copy(src, dst)
        superbundles.append('Win32/' + sb)

    mod = {
        'Name': name,
        'Description': 'Content the levels of %s load (MapEditor Bundle Manager: %s)'
                       % (name[:-len('-content')] if name.endswith('-content') else name, ', '.join(packs) or 'mounts'),
        'Version': version,
        'HasVeniceEXT': True,
        'Superbundles': superbundles,
        'Dependencies': {'veniceext': '^1.0.0'},
    }
    write(os.path.join(out, 'mod.json'), json.dumps(mod, indent='\t') + '\n')
    return sorted(levels)


def fold(content, mod):
    """Merge a built content mod into the level loader mod `mod`, so a built level is ONE mod: the loader's
    superbundle plus the content's clones, and one ext/Shared/__init__.lua that runs both. The content's scripts
    keep their paths (Content/, ContentPacks/, Util/: the loader has none of those); its entry point becomes
    ext/Shared/Content/Init.lua, required at the end of the loader's. The clones are listed ahead of the
    level's superbundle: content must be mounted before the partitions that reference it."""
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
        f.write('\n-- The content this level loads (MapEditor Bundle Manager), folded in by tools/level.py build\n'
                'require "__shared/Content/Init"\n')
    if os.path.isdir(os.path.join(content, 'sb')):
        shutil.copytree(os.path.join(content, 'sb'), os.path.join(mod, 'sb'), dirs_exist_ok=True)
    with open(os.path.join(mod, 'mod.json'), encoding='utf-8') as f:
        meta = json.load(f)
    with open(os.path.join(content, 'mod.json'), encoding='utf-8') as f:
        extra = json.load(f).get('Superbundles') or []
    meta['Superbundles'] = extra + [s for s in meta.get('Superbundles') or [] if s not in extra]
    write(os.path.join(mod, 'mod.json'), json.dumps(meta, indent=2) + '\n')


def install(built, mods_dir):
    """Copy a built content mod into <Server>/Admin/Mods (replacing an older copy). Returns its folder there."""
    target = os.path.join(mods_dir, os.path.basename(os.path.normpath(built)))
    if os.path.exists(target):
        shutil.rmtree(target)
    shutil.copytree(built, target)
    return target
