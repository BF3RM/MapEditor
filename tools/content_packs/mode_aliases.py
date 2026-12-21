"""Convert a LevelLoaderGen gamemode_map.json to the editor's reverse layout lookup."""
import json
import re
import sys

aliases = {}
for layout, modes in json.load(sys.stdin).items():
    level, source = layout.split('/')
    for target in modes:
        dest, mode = target.split('/')
        if dest.lower() != level.lower() or not all(re.fullmatch(r'[A-Za-z0-9_]+', s) for s in (level, source, mode)):
            raise ValueError(f'Invalid layout alias {layout} -> {target}')
        if aliases.setdefault(target.lower(), source) != source:
            raise ValueError(f'Ambiguous layout for {target}')
print('-- Generated from gamemode_map.json by mode_aliases.py')
print('return {')
for key, value in sorted(aliases.items()):
    print(f'\t["{key}"] = "{value}",')
print('}')
