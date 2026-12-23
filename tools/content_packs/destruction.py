"""Keep a single copy of shared Havok destruction data across manually mounted levels."""
from collections import Counter
from pathlib import Path
import re
import shutil
import tempfile

import build_refs

# A client holds a whole file in memory while it downloads it from the server, and exits when its 32-bit
# address space has no room for it: a 1.2 GB file could not be joined. The 19 expansion levels are not in
# the game's catalog, so their clones embed 77 to 148 MB each. Adjacent levels go to different files, which
# gives every expansion level its own.
MOUNT = 'mapeditor/destruction_refs'
MOUNTS = (MOUNT,) + tuple(f'{MOUNT}_{i}' for i in range(1, 20))
MAX_FILE = 256 << 20


def shared_resources(names, report):
    groups = re.split(r'^(?:Resources:|This bundle contains no resources\.)$', report, flags=re.M)[1:]
    if len(groups) != len(names):
        raise ValueError(f'Expected {len(names)} resource lists, got {len(groups)}')
    resources = {n: set(re.findall(r'^- (.+) \(HavokDestructionPhysicsData\)$', g, re.M))
                 for n, g in zip(names, groups)}
    counts = Counter(r for group in resources.values() for r in group)
    shared = {r for r, count in counts.items() if count > 1}
    return {n: sorted(group & shared) for n, group in resources.items() if group & shared}


def commands(groups, projects=()):
    # A side bundle can provide the resource if neither the current level nor
    # a previously mounted bundle owns it. Keep original blueprint GUIDs.
    ids = {r: i for i, r in enumerate(sorted({r for group in groups.values() for r in group}))}
    rows = ['return {', f"    mount = '{MOUNT}',", '    bundles = {']
    outputs = {mount: [] for mount in MOUNTS}
    for i, (name, resources) in enumerate(sorted(groups.items())):
        parts = ', '.join(f"'{MOUNT}/physics_{ids[r]}'" for r in resources)
        if name in projects:
            rows.append(f"        ['{name}'] = {{ physics = {{ {parts} }} }},")
            continue
        mount = MOUNTS[i % len(MOUNTS)]
        lines = outputs[mount]
        clone = f'{mount}/level_{i}'
        lines += [f'build_bundle Win32/{clone}', f'clone_bundle win32/{name} 1', 'remove_terrain']
        lines += [f'remove_resource {r}' for r in resources]
        lines.append('build')
        rows.append(f"        ['{name}'] = {{ mount = '{mount}', clone = '{clone}', physics = {{ {parts} }} }},")
    for name, i in ids.items():
        outputs[MOUNT] += [f'build_bundle Win32/{MOUNT}/physics_{i}', f'add_existing_resource {name} 1', 'build']
    return outputs, '\n'.join(rows + ['    }', '}', ''])


def prepare(root, game, cmd):
    shared = root / 'ext/Shared'
    # root can be a separate output directory, which holds only generated files.
    catalog = Path(build_refs.ROOT) / 'ext/Shared/BundleManager/Catalog.lua'
    names = sorted(set(re.findall(r'"(levels/[^"]+)"', catalog.read_text())))
    project = (shared / 'ProjectContent.lua').read_text()
    mount = re.search(r'\["mount"\] = "([^"]+)"', project).group(1)
    projects = sorted(set(re.findall(r'\["bundle"\] = "([^"]+)"', project)))
    index = shared / 'DestructionContent.lua'
    target = root / 'sb/Win32' / MOUNT
    stamp = target.with_suffix('.stamp')
    key = build_refs.stamp('destruction', cmd, game, [Path(__file__).read_text(), names, project.splitlines()[0], projects])
    if (stamp.exists() and stamp.read_text() == key and index.exists()
            and all((root / 'sb/Win32' / m).with_suffix(ext).is_file()
                    for m in MOUNTS for ext in ('.sb', '.toc'))):
        return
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
        outputs, lua = commands(groups, projects)
        # Release the serializer's in-memory copy before building the next file.
        for mount, lines in outputs.items():
            report = run([f'build_sb Win32/{mount} Frostbite2_0 "{work}" true', *lines, 'build'])
            if ('Superbundle successfully built' not in report or
                    report.count('Bundle successfully built') != lines.count('build')):
                raise RuntimeError('Incomplete destruction bundle build: ' + report[-4500:])
        for mount in outputs:
            size = (work / 'Win32' / mount).with_suffix('.sb').stat().st_size
            if size > MAX_FILE:
                raise RuntimeError(f'{mount}.sb is {size >> 20} MB: clients cannot download it. Add files to MOUNTS.')
        stamp.unlink(missing_ok=True)
        target.parent.mkdir(parents=True, exist_ok=True)
        for mount in outputs:
            for ext in ('.sb', '.toc'):
                dest = (root / 'sb/Win32' / mount).with_suffix(ext)
                shutil.copyfile((work / 'Win32' / mount).with_suffix(ext), dest)
        index.write_text(lua)
        stamp.write_text(key)
        print(f'Prepared shared destruction physics for {len(groups)} bundles')
