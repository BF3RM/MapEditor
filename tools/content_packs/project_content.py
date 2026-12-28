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
# Builds kept for the other checkouts on this machine, about 100 MB each. One takes most of an hour on a busy machine.
KEPT = 3


def cache_dir():
    return Path(os.getenv('XDG_CACHE_HOME') or Path.home() / '.cache') / 'mapeditor'


def product(root):
    """The files of a build in an editor checkout. The one with the key comes last."""
    sb = content_mod.names(NAME)[0]
    return [root / 'sb' / (sb + '.sb'), root / 'sb' / (sb + '.toc'), root / 'ext/Shared/ProjectContent.lua']


def has_key(path, key):
    return path.exists() and path.read_text().startswith('-- ' + key + '\n')


def keep(files, key):
    """Put a finished build into the cache. Its folder gets its name when it is complete."""
    kept = cache_dir() / 'project-content'
    kept.mkdir(parents=True, exist_ok=True)
    work = Path(tempfile.mkdtemp(prefix='.new-', dir=kept))
    try:
        for file in files:
            shutil.copyfile(file, work / file.name)
        shutil.rmtree(kept / key, ignore_errors=True)
        work.replace(kept / key)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    builds = sorted((d for d in kept.iterdir() if not d.name.startswith('.')), key=lambda d: d.stat().st_mtime)
    for old in builds[:-KEPT]:
        shutil.rmtree(old, ignore_errors=True)


def reuse(files, key):
    """Copy a build of the cache into the checkout. False if there is none."""
    build = cache_dir() / 'project-content' / key
    if not all((build / file.name).exists() for file in files) or not has_key(build / files[-1].name, key):
        return False
    for file in files:
        file.parent.mkdir(parents=True, exist_ok=True)
        tmp = file.with_name(file.name + '.tmp')
        shutil.copyfile(build / file.name, tmp)
        tmp.replace(file)
    os.utime(build)
    return True


def sources(root):
    result = []
    for source in sorted((root / 'ext/Shared/ContentPacks').glob('*/Saves.lua')):
        text = source.read_text()
        repo = re.search(r'repo = "([\w.-]+/[\w.-]+)"', text)[1]
        commit = re.search(r'commit = "([a-f0-9]{40})"', text)[1]
        cache = cache_dir() / repo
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
    built = product(target)
    if has_key(built[-1], key) and all(file.exists() for file in built):
        return
    if reuse(built, key):
        print('Local dependencies of the projects: taken from an earlier build', flush=True)
        return
    saves = [(name, json.loads(data)) for name, data in files]
    with tempfile.TemporaryDirectory() as work:
        output = Path(work) / 'projects'
        print(f'Building local dependencies for {len(saves)} projects', flush=True)
        keys, results = content_mod.build(saves, str(output), NAME, '1.0.0', level.content_rime(), game, shared=shared, load='main')
        for file in built:
            file.parent.mkdir(parents=True, exist_ok=True)
        for plan, _ in results:
            warnings = list(content_mod.collision_warnings(plan))
            if warnings:
                print(f"{plan['save']} collision adjustments ({len(warnings)})", flush=True)
                print('\n'.join(warnings), flush=True)
        install(target, output, content_mod.registry(results), key, keys, results)
        keep(built, key)
