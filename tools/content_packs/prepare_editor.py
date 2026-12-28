"""Build local editor references and exact blueprint ownership from the same BF3 install."""
import argparse
import json
import os
from pathlib import Path
import re
import sys
import tempfile

import build_refs
import destruction

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import content_mod
import level
import project_content

TYPES = "PrefabBlueprint,EffectBlueprint,ObjectBlueprint,SpatialPrefabBlueprint,VehicleBlueprint,SoldierBlueprint"

# What this script builds (.gitignore): never in the committed mod.json.
GENERATED = re.compile(r'Win32/mapeditor/(\w+_refs(_\w+)?|mapeditor_slice)$')


def index(root, packs, game, cmd):
    shared = root / "ext/Shared"
    catalog = (shared / "BundleManager/Catalog.lua").read_text()
    supplied = {b for p in packs for b in build_refs.pack_bundles(shared / "ContentPacks" / p)}
    names = sorted(set(re.findall(r'"(levels/[^"]+)"', catalog)) | supplied)
    bundles = list(content_mod.GLOBAL_BUNDLES) + ['win32/' + b for b in names]
    dest = root / "ext/Server/BlueprintBundles.lua"
    key = '-- ' + build_refs.stamp('editor', cmd, game, [TYPES, bundles, sorted(supplied)])
    if dest.exists() and dest.read_text().startswith(key + '\n'):
        return
    with tempfile.TemporaryDirectory() as work:
        bp = Path(work) / 'blueprints.txt'
        script = Path(work) / 'index.cmd'
        script.write_text(f'mount_game "{game}" Frostbite2_0 true\nselect_game 1\n'
                          f'find_partitions {TYPES} - - "{bp}"\n' +
                          ''.join(f'list_bundle_partitions {b}\n' for b in bundles) + 'exit\n')
        code, log = build_refs.run_rime(cmd, str(script), Path(work) / 'index.log')
        groups = re.split(r'^(?:Partitions:|This bundle contains no partitions\.)$', log, flags=re.M)[1:]
        if code or len(groups) != len(bundles) or not bp.exists():
            sys.exit('Rime could not enumerate editor bundle dependencies: ' + log[-500:])
        blueprints = set(bp.read_text(encoding='utf-8-sig').lower().splitlines())
    owners = {}
    for bundle, group in zip(bundles, groups):
        members = blueprints.intersection(re.findall(r'^- (.+)$', group.lower(), re.M))
        if bundle in content_mod.GLOBAL_BUNDLES:
            blueprints.difference_update(members)
            continue
        for name in members:
            owners.setdefault(name, []).append(bundle[len('win32/'):])
    rows = [f'[{json.dumps(name)}] = {{' + ','.join(map(json.dumps, providers)) + '},'
            for name, providers in sorted(owners.items()) if supplied.intersection(providers)]
    if not rows:
        sys.exit('No editor blueprint dependencies found in mounted game')
    tmp = dest.with_suffix('.tmp')
    tmp.write_text(key + '\nreturn {\n' + '\n'.join(rows) + '\n}\n')
    tmp.replace(dest)
    print(f'Indexed {len(rows)} pack blueprints')


def declare(root, mounts, output=None):
    """List the built superbundles in mod.json: VU loads only listed ones, and logs an error for a missing one.
    With a separate output, the list goes into a copy there, to be installed over the mod with the bundles."""
    text = (root / 'mod.json').read_text(encoding='utf-8')
    built = ['Win32/' + m for m in mounts]
    names = [n for n in json.loads(text)['Superbundles'] if not GENERATED.match(n)] + built
    rows = ',\n'.join('\t\t' + json.dumps(n) for n in names)
    new = re.sub(r'"Superbundles": \[.*?\]', lambda _: '"Superbundles": [\n' + rows + '\n\t]', text, count=1, flags=re.S)
    dest = (output or root) / 'mod.json'
    if not dest.exists() or dest.read_text(encoding='utf-8') != new:
        dest.write_text(new, encoding='utf-8')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--shared-bundles', help='comma-separated guaranteed gameplay bundles')
    parser.add_argument('--project-output', type=Path, help='separate directory for provider-specific bundles')
    parser.add_argument('--expansions', default=os.getenv('MAPEDITOR_EXPANSIONS', ''),
                        help='comma-separated expansion levels (xp5_003) to copy, so that they can be mounted together with '
                             'a level that has the same destructible buildings. Every player downloads each copy once '
                             '(77 to 148 MB). Copies built before are kept; "none" removes them')
    args = parser.parse_args()
    if bool(args.shared_bundles) != bool(args.project_output):
        parser.error('--shared-bundles and --project-output must be used together')
    root = Path(build_refs.ROOT)
    packs = sorted(p.parent.name for p in (root / "ext/Shared/ContentPacks").glob("*/Common.lua"))
    if not packs:
        return
    game = build_refs.default_game()
    if not game:
        sys.exit("MapEditor content packs need a local Battlefield 3 install. Set BF3_GAME.")
    rime = level.generator_rime(level.generator())
    refs = [build_refs.build(pack, str(rime), game) for pack in packs]
    index(root, packs, game, build_refs.rime_command(str(rime)))
    with level.cache_lock('editor-projects'):
        shared = args.shared_bundles.split(',') if args.shared_bundles else ()
        project_content.prepare(root, game, shared, args.project_output)
        # The content build keeps non-CAS DLC chunks and their bundle metadata.
        expansions = [name.strip().lower() for name in args.expansions.split(',') if name.strip()]
        copies = destruction.prepare(args.project_output or root, game, build_refs.rime_command(level.content_rime()), expansions)
        slice_mount = content_mod.names(project_content.NAME)[1]
        declare(root, [m for m in refs if m] + [slice_mount, *copies], args.project_output)


if __name__ == "__main__":
    main()
