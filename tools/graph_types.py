#!/usr/bin/env python3
"""Makes ext/Shared/GameData/GraphTypes.lua: the types that the graph editor offers in its "Add" menu, by place.

    graph_types.py EBX

EBX is a folder with the partitions of the whole game as JSON, from the command dump_mounted_partitions_json of Rime.

graph_types.json beside this script has what happened when each type was added to a running game with its default values:
"networked" are the types that the server sends to the players on their own, and "broken" is why a type never works in a
place, by place and type.
"""
import argparse
import collections
import json
import textwrap
from multiprocessing import Pool
from pathlib import Path

TRIED = Path(__file__).resolve().with_suffix('.json')
OUTPUT = Path(__file__).resolve().parents[1] / 'ext/Shared/GameData/GraphTypes.lua'

PLACES = {
    'LevelData': 'level',
    'SubWorldData': 'level',
    'WorldPartData': 'level',
    'PrefabBlueprint': 'prefab',
    'SpatialPrefabBlueprint': 'prefab',
    'LogicPrefabBlueprint': 'prefab',
    'ObjectBlueprint': 'object',
    'VehicleBlueprint': 'vehicle',
}

# The lists with the types that the game has only in other places and that a place can have too. A vehicle carries its
# parts, so a type with a place in the world does not move with it.
OTHERS = {'level': ['prefab', 'logic'], 'prefab': ['logic'], 'object': ['prefab', 'logic'], 'vehicle': ['logic']}

REALMS = {'Realm_Client': 0, 'Realm_Server': 1, 'Realm_ClientAndServer': 2}


def objects_of(path):
    """What one partition holds: its place and a row (type, type of what carries it) for each object, or None."""
    partition = json.loads(path.read_text(encoding='utf-8'))
    records = partition['Instances']
    primary = records[partition['PrimaryInstanceGuid']]

    if primary['$type'] not in PLACES:
        return None

    rows, seen = [], set()

    def add(references, above):
        for reference in references or []:
            if not reference or reference['PartitionGuid'] != partition['PartitionGuid'] or reference['InstanceGuid'] in seen:
                continue

            seen.add(reference['InstanceGuid'])
            record = records[reference['InstanceGuid']]

            # The game leaves these out.
            if record.get('Excluded'):
                continue

            # A type with a blueprint comes from the Content Browser. One with a transform has a place in the world.
            is_set = [name for name, value in record.items() if isinstance(value, dict) and 'InstanceGuid' in value]
            rows.append((record['$type'], above, record.get('Realm'), 'Transform' in record, 'Blueprint' in record, is_set))
            add(record.get('Components'), record['$type'])

    if 'Objects' in primary:
        add(primary['Objects'], primary['$type'])
    elif primary.get('Object') and primary['Object']['InstanceGuid'] in records:
        root = records[primary['Object']['InstanceGuid']]
        add(root.get('Components'), root['$type'])

    return PLACES[primary['$type']], primary['$type'] == 'LogicPrefabBlueprint', rows


def ordered(counter):
    return sorted(counter, key=lambda kind: (-counter[kind], kind))


def count(folder, broken):
    """The table. A place has what the game has there and what it has only in other places."""
    used = collections.defaultdict(collections.Counter)
    parts = collections.defaultdict(collections.Counter)
    everywhere = collections.Counter()
    realms = collections.defaultdict(set)
    logic = set()
    needs = {}

    with Pool() as pool:
        found = [one for one in pool.imap_unordered(objects_of, sorted(folder.rglob('*.json')), 200) if one]

    # A type counts once for each blueprint and part of a level, so a level full of one type does not put it first.
    for place, is_logic_prefab, rows in found:
        types, below = set(), set()

        for kind, above, realm, has_place, has_blueprint, references in rows:
            if has_blueprint:
                continue

            # The game always sets these references, and some types end the game without them.
            needs[kind] = [name for name in needs.get(kind, references) if name in references]
            realms[kind].add(realm)
            is_part = kind.endswith('ComponentData')

            if kind.endswith('EntityData') and (is_logic_prefab or not has_place):
                logic.add(kind)

            if place == 'vehicle' and is_part:
                below.add((above, kind))
            elif not (place == 'object' and above.endswith('ComponentData')):
                types.add(kind)

        used[place].update(types)
        everywhere.update(types)

        for above, kind in below:
            parts[above][kind] += 1

    lists = {place: ordered(counter) for place, counter in used.items()}
    lists['logic'] = [kind for kind in ordered(everywhere) if kind in logic]

    def offered(place, kinds):
        return [kind for kind in kinds if kind not in broken.get(place, {})]

    table = {}

    for place, names in OTHERS.items():
        others = dict.fromkeys(kind for name in names for kind in lists[name] if kind not in lists[place])
        table[place] = {'used': offered(place, lists[place]), 'others': offered(place, others)}

    table['vehiclePart'] = {above: offered('vehiclePart', ordered(counter)) for above, counter in sorted(parts.items())}
    table['needs'] = {kind: names for kind, names in sorted(needs.items()) if names}
    # A new object runs in both realms, so only the types that the game never has in both are in the table.
    table['realms'] = {kind: REALMS[next(iter(names))] for kind, names in sorted(realms.items())
                       if len(names) == 1 and names <= {'Realm_Client', 'Realm_Server'}}
    return table


def lua(value, depth=0):
    """A table as Lua: a list of names on wrapped lines, everything else with one key on each line."""
    inside = '\t' * (depth + 1)
    end = '\t' * depth + '}'

    if isinstance(value, dict):
        lines = [f'{inside}{key} = {lua(one, depth + 1)},' for key, one in value.items()]
    elif isinstance(value, list):
        names = ', '.join(f"'{name}'" for name in value)

        if len(names) < 100:
            return '{ ' + names + ' }'

        lines = [inside + line for line in textwrap.wrap(names, 120)]
    else:
        return json.dumps(value)

    return '\n'.join(['{', *lines, end])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('ebx', type=Path)
    tried = json.loads(TRIED.read_text())

    # Only the objects of a vehicle get network numbers while the game runs.
    for kind in tried.pop('networked'):
        for place in ('level', 'prefab', 'object'):
            tried['broken'][place][kind] = 'It ends the game of each player'

    table = count(parser.parse_args().ebx, tried['broken']) | tried

    OUTPUT.write_text('-- Made by tools/graph_types.py\n---@type table<string, any>\nreturn ' + lua(table) + '\n')


if __name__ == '__main__':
    main()
