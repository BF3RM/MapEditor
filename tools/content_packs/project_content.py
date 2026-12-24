"""Build editor bundles for a pack's published projects using the map exporter's dependency graph."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

import build_refs
import content_mod
import level

NAME = 'mapeditor-slice'


def sources(root):
    result = []
    for source in sorted((root / 'ext/Shared/ContentPacks').glob('*/Saves.lua')):
        text = source.read_text()
        repo = re.search(r'repo = "([\w.-]+/[\w.-]+)"', text)[1]
        commit = re.search(r'commit = "([a-f0-9]{40})"', text)[1]
        cache = Path(os.getenv('XDG_CACHE_HOME') or Path.home() / '.cache') / 'mapeditor' / repo
        checkout = root.parent / repo.split('/')[1]
        if not (checkout / '.git').exists() or subprocess.run(
                ['git', '-C', checkout, 'cat-file', '-e', commit], capture_output=True).returncode:
            checkout = cache
            if not (cache / 'HEAD').exists():
                subprocess.run(['git', 'init', '--bare', '-q', cache], check=True)
            if subprocess.run(['git', '-C', cache, 'cat-file', '-e', commit], capture_output=True).returncode:
                subprocess.run(['git', '-C', cache, 'fetch', '--depth=1', 'https://github.com/' + repo, commit],
                               check=True)
        for name in re.findall(r'"([^"/]+\.json)"', text):
            data = subprocess.check_output(['git', '-C', checkout, 'show', commit + ':in/map_saves/' + name])
            result.append((name, data))
    return result


def install(root, output, registry, key, keys, results):
    sb, mount = content_mod.names(NAME)
    entries = {}
    for plan, report in results:
        refs = registry.get(plan['header_key'], {})
        fields = {}
        for kind, values in refs.items():
            field = kind.split('.')[-1]
            fields[field[0].lower() + field[1:]] = [[v['PartitionGuid'], v['InstanceGuid']] for v in values]
        entries[plan['keys'][0]] = dict(bundle=plan['bundle'] if plan['keys'][0] in keys else '',
                                        main=plan['deps'][-1][len('win32/'):],
                                        registry=fields, forks=report.get('forked', {}), roots={guid: True for guid in plan['roots']})
    if not keys:
        raise SystemExit('No project content was produced for the installed packs')
    for suffix in ('.sb', '.toc'):
        path = Path('sb') / (sb + suffix)
        shutil.copyfile(output / path, root / path)
    dest = root / 'ext/Shared/ProjectContent.lua'
    tmp = dest.with_suffix('.tmp')
    tmp.write_text('-- ' + key + '\nreturn ' + content_mod.lua(dict(mount=mount, levels=entries)) + '\n')
    tmp.replace(dest)


def prepare(root, game, shared=(), target=None):
    if shared and not target:
        raise ValueError('A shared provider needs its own editor output directory')
    target = Path(target) if target else root
    files = sources(root)
    cmd = build_refs.rime_command(level.content_rime())
    hashes = [(name, hashlib.sha256(data).hexdigest()) for name, data in files]
    revisions = [hashlib.sha256(Path(path).read_bytes()).hexdigest() for path in (__file__, content_mod.__file__)]
    key = build_refs.stamp(NAME, cmd, game, [hashes, revisions, sorted(shared)])
    dest = target / 'ext/Shared/ProjectContent.lua'
    if dest.exists() and dest.read_text().startswith('-- ' + key + '\n') and all(
            (target / 'sb' / (content_mod.names(NAME)[0] + suffix)).exists() for suffix in ('.toc', '.sb')):
        return
    saves = [(name, json.loads(data)) for name, data in files]
    with tempfile.TemporaryDirectory() as work:
        output = Path(work) / 'projects'
        print(f'Building local dependencies for {len(saves)} projects', flush=True)
        keys, results = content_mod.build(saves, str(output), NAME, '1.0.0', level.content_rime(), game, shared=shared, load='main')
        dest.parent.mkdir(parents=True, exist_ok=True)
        (target / 'sb' / content_mod.names(NAME)[0]).parent.mkdir(parents=True, exist_ok=True)
        for plan, _ in results:
            warnings = list(content_mod.collision_warnings(plan))
            if warnings:
                print(f"{plan['save']} collision adjustments ({len(warnings)})", flush=True)
                print('\n'.join(warnings), flush=True)
        install(target, output, content_mod.registry(results), key, keys, results)
