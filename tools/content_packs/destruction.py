"""Keep a single copy of shared Havok destruction data across manually mounted levels."""
from collections import Counter
from pathlib import Path
import re
import shutil
import tempfile

import build_refs

# Every client downloads every file listed in mod.json when it joins. The base game's levels are in the game's
# catalog: their clones are references, a few MB together. The expansion levels are not: a clone embeds 77 to
# 148 MB. Those are built only when asked for (--expansions), one file per level: a client holds a whole file in
# memory while it downloads it, and exits when its 32-bit address space has no room for it.
MOUNT = 'mapeditor/destruction_refs'
MAX_FILE = 256 << 20


def expansion(name):
    """'xp5_003' for that expansion level's bundles, None for the base game's."""
    match = re.match(r'levels/(xp\d\w*)/', name)
    return match and match[1]


def selected(root, asked):
    """The expansion levels to build: those asked for and those built before ('none' drops them)."""
    if 'none' in asked:
        return []
    built = {p.stem[len('destruction_refs_'):] for p in (root / 'sb/Win32/mapeditor').glob('destruction_refs_xp*.sb')}
    return sorted(built | set(asked))


def shared_resources(names, report):
    groups = re.split(r'^(?:Resources:|This bundle contains no resources\.)$', report, flags=re.M)[1:]
    if len(groups) != len(names):
        raise ValueError(f'Expected {len(names)} resource lists, got {len(groups)}')
    resources = {n: set(re.findall(r'^- (.+) \(HavokDestructionPhysicsData\)$', g, re.M))
                 for n, g in zip(names, groups)}
    counts = Counter(r for group in resources.values() for r in group)
    shared = {r for r, count in counts.items() if count > 1}
    return {n: sorted(group & shared) for n, group in resources.items() if group & shared}


def commands(groups, projects=(), expansions=()):
    # A side bundle can provide the resource if neither the current level nor
    # a previously mounted bundle owns it. Keep original blueprint GUIDs.
    ids = {r: i for i, r in enumerate(sorted({r for group in groups.values() for r in group}))}
    rows = ['return {', f"    mount = '{MOUNT}',", '    bundles = {']
    outputs = {MOUNT: []}
    for i, (name, resources) in enumerate(sorted(groups.items())):
        parts = ', '.join(f"'{MOUNT}/physics_{ids[r]}'" for r in resources)
        level = expansion(name)
        if name in projects:
            rows.append(f"        ['{name}'] = {{ physics = {{ {parts} }} }},")
            continue
        if level and level not in expansions:
            rows.append(f"        ['{name}'] = {{ missing = '{level}', physics = {{ {parts} }} }},")
            continue
        mount = f'{MOUNT}_{level}' if level else MOUNT
        lines = outputs.setdefault(mount, [])
        clone = f'{mount}/level_{i}'
        lines += [f'build_bundle Win32/{clone}', f'clone_bundle win32/{name} 1', 'remove_terrain']
        lines += [f'remove_resource {r}' for r in resources]
        lines.append('build')
        rows.append(f"        ['{name}'] = {{ mount = '{mount}', clone = '{clone}', physics = {{ {parts} }} }},")
    for name, i in ids.items():
        outputs[MOUNT] += [f'build_bundle Win32/{MOUNT}/physics_{i}', f'add_existing_resource {name} 1', 'build']
    return outputs, '\n'.join(rows + ['    }', '}', ''])


def prepare(root, game, cmd, asked=()):
    """Returns the superbundles to list in mod.json."""
    shared = root / 'ext/Shared'
    # root can be a separate output directory, which holds only generated files.
    catalog = Path(build_refs.ROOT) / 'ext/Shared/BundleManager/Catalog.lua'
    names = sorted(set(re.findall(r'"(levels/[^"]+)"', catalog.read_text())))
    project = (shared / 'ProjectContent.lua').read_text()
    mount = re.search(r'\["mount"\] = "([^"]+)"', project).group(1)
    projects = sorted(set(re.findall(r'\["bundle"\] = "([^"]+)"', project)))
    expansions = selected(root, asked)
    unknown = sorted(set(expansions) - {expansion(n) for n in names})
    if unknown:
        raise SystemExit(f"Not an expansion level: {', '.join(unknown)}. Use names like xp5_003.")
    mounts = [MOUNT] + [f'{MOUNT}_{level}' for level in expansions]
    index = shared / 'DestructionContent.lua'
    target = root / 'sb/Win32' / MOUNT
    stamp = target.with_suffix('.stamp')
    key = build_refs.stamp('destruction', cmd, game, [Path(__file__).read_text(), names, project.splitlines()[0], projects, expansions])
    if (stamp.exists() and stamp.read_text() == key and index.exists()
            and all((root / 'sb/Win32' / m).with_suffix(ext).is_file()
                    for m in mounts for ext in ('.sb', '.toc'))):
        return mounts
    with tempfile.TemporaryDirectory() as folder:
        work = Path(folder)
        def run(lines):
            script = work / 'script.cmd'
            script.write_text('\n'.join([f'mount_game "{game}" Frostbite2_0 true', *lines, 'exit', '']))
            code, report = build_refs.run_rime(cmd, str(script), work / 'build.log')
            if code:
                raise RuntimeError(report[-4500:])
            return report
        source = root / 'sb/Win32' / (mount + '.sb')
        report = run(['select_game 1', f'mount_standalone_sb win32/{mount} "{source}" true'] +
                     ['list_bundle_resources win32/' + n for n in names + projects])
        groups = shared_resources(names + projects, report)
        # Only resources present in a selectable source need a companion bundle.
        supplied = {r for name in names for r in groups.get(name, [])}
        groups = {n: sorted(set(v) & supplied) for n, v in groups.items() if supplied.intersection(v)}
        needless = sorted(set(expansions) - {expansion(n) for n in groups})
        if needless:
            raise SystemExit(f"{', '.join(needless)}: shares no destructible buildings, so it needs no copy.")
        outputs, lua = commands(groups, projects, expansions)
        # Release the serializer's in-memory copy before building the next file.
        for mount, lines in outputs.items():
            report = run([f'build_sb Win32/{mount} Frostbite2_0 "{work}" true', *lines, 'build'])
            if ('Superbundle successfully built' not in report or
                    report.count('Bundle successfully built') != lines.count('build')):
                raise RuntimeError('Incomplete destruction bundle build: ' + report[-4500:])
        for mount in outputs:
            size = (work / 'Win32' / mount).with_suffix('.sb').stat().st_size
            if size > MAX_FILE:
                raise RuntimeError(f'{mount}.sb is {size >> 20} MB: clients cannot download it.')
        target.parent.mkdir(parents=True, exist_ok=True)
        for old in target.parent.glob('destruction_refs*'):
            old.unlink()
        for mount in outputs:
            for ext in ('.sb', '.toc'):
                dest = (root / 'sb/Win32' / mount).with_suffix(ext)
                shutil.copyfile((work / 'Win32' / mount).with_suffix(ext), dest)
        index.write_text(lua)
        stamp.write_text(key)
        print(f'Prepared shared destruction physics for {len(groups)} bundles')
    return mounts
