#!/usr/bin/env python3
"""Measures how the stock vehicles drive and writes ext/Server/VehicleDrives.lua.

A bot drives copies of each vehicle on a running server without players, with many factors on the values that
ext/Server/VehicleHandling.lua changes. Needs ME_CONFIG.DEV_RCON_HARNESS and the level Kharg Island (MP_018), whose
carrier has room to drive and the sea beside it, and vars.roundStartPlayerCount 64 in Startup.txt. The start of a round would
load the level again. Vehicles of other levels are loaded into it.

    measure_vehicles.py HOST PORT PASSWORD --results FILE [--only TEXT]

--only measures the vehicles whose name contains the text. --results has the raw numbers of all vehicles so far. A vehicle
in it is not measured again.
"""
import argparse
import json
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TABLE = ROOT / 'ext/Server/VehicleDrives.lua'

# Beside the row of parked jets, and in the open sea.
DECK = [[-109.19 - 0.828 * 20 * i, 109, -944.23 + 0.5608 * 20 * i, -0.828, 0.5608] for i in range(4)]
SEA = [[-193.3 + 0.5608 * 40 * i, 88.5, -1068.4 + 0.828 * 40 * i, -0.828, 0.5608] for i in range(4)]
AIR = [[-300 + 0.5608 * 60 * i, 400, -1500 + 0.828 * 60 * i, -0.828, 0.5608] for i in range(4)]
PLACES = {'wheels': DECK, 'tracks': DECK, 'boat': SEA, 'rotor': AIR, 'jet': AIR}

# The two factors that decide top speed and time together, by kind.
GRIDS = {
    'land': (('gears', (0.5, 0.7, 1, 1.4, 2, 2.8)), ('power', (0.5, 0.75, 1, 1.5, 2.5, 4))),
    'boat': (('glide', (0.4, 0.65, 1, 1.6, 2.5, 4)), ('thrust', (0.5, 0.75, 1, 1.5, 2.5, 4))),
}
# setting: (factor, its values), by kind.
BRAKES = (0.2, 0.3, 0.45, 0.65, 0.8, 1, 1.5, 2.5)
LISTS = {
    'wheels': {'turning': ('steering', (0.4, 0.6, 0.8, 1, 1.25, 1.6, 2.2, 3)), 'brakes': ('brakes', BRAKES)},
    'tracks': {'spin': ('spin', (0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2)), 'brakes': ('brakes', BRAKES)},
    'boat': {'turning': ('rudder', (0.4, 0.6, 0.8, 1, 1.25, 1.6, 2, 2.5))},
    'rotor': {'topSpeed': ('push', (0.4, 0.6, 0.8, 1, 1.25, 1.5, 1.75, 2)), 'climb': ('lift', (0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4)),
              'yawRate': ('tail', (0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4))},
    'jet': {'topSpeed': ('thrust', (0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4)), 'pitchRate': ('elevator', (0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4))},
}
# More of the factor makes these smaller.
FALLING = ('turning', 'brakes')
# The table has the times to these shares of the top speed.
SHARES = (0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 0.96)
TIME_FACTOR = 16


def drives(rcon, *words):
    answer = rcon('mapeditor.drives', *words)
    if answer[0] in ('EncodeError', 'Error'):
        raise RuntimeError(answer[1])
    # An empty table comes as an empty list.
    return json.loads(answer[-1]) or {}


def wait(ask, seconds):
    end = time.monotonic() + seconds
    while True:
        answer = ask()
        if not answer.get('waits'):
            if answer.get('error'):
                raise RuntimeError(answer['error'])
            return answer
        if time.monotonic() > end:
            raise TimeoutError(f'no answer in {seconds} s')
        time.sleep(0.5)


def run(rcon, vehicle, kind, sets):
    """Drives one round for each set and returns their results in the same order."""
    drives(rcon, 'start', json.dumps({'vehicle': vehicle, 'starts': PLACES[kind], 'sets': sets}))
    results = {}
    end = time.monotonic() + 60 + 5 * len(sets)
    while True:
        answer = drives(rcon, 'take')
        results.update(answer['results'] or {})
        if answer['left'] == 0:
            return [results[str(i + 1)] for i in range(len(sets))]
        if time.monotonic() > end:
            raise TimeoutError(f'{len(sets) - len(results)} drives did not end')
        time.sleep(0.1)


def time_to(points, speed):
    for (t0, v0), (t1, v1) in zip(points, points[1:]):
        if v1 >= speed:
            return t0 + max(speed - v0, 0) / max(v1 - v0, 1e-6) * (t1 - t0)
    return points[-1][0]


def grid_sets(kind):
    first, second = GRIDS['boat' if kind == 'boat' else 'land']
    return first, second, [{first[0]: a, second[0]: b} for a in first[1] for b in second[1]]


def measure(rcon, vehicle, kind):
    """The raw results of one vehicle: { 'grid': [...], setting: [...] }."""
    raw = {}
    if kind in ('wheels', 'tracks', 'boat'):
        raw['grid'] = run(rcon, vehicle, kind, grid_sets(kind)[2])
    for setting, (factor, values) in LISTS[kind].items():
        raw[setting] = run(rcon, vehicle, kind, [{factor: v} for v in values])
    return raw


def monotone(pairs, way):
    """The pairs around factor 1 in which the value goes only up (way 1) or only down (way -1). Two equal drives differ a
    little, so a small step back only leaves its pair out."""
    middle = [factor for factor, _ in pairs].index(1)
    kept = []
    for part in (pairs[middle:], pairs[middle::-1]):
        last = part[0][1]
        for factor, value in part[1:]:
            step = (value / last - 1) * way * (1 if factor > 1 else -1) if value else -1
            if step < -0.1:
                break
            if step > 0.005:
                kept.append((factor, value))
                last = value
    return sorted(kept + [pairs[middle]])


def trim(first, second, cells):
    """The largest part of a grid around the stock vehicle without lost drives."""
    first, second = list(first), list(second)
    while True:
        lost = [(a, b) for a in first for b in second if 'error' in cells[a, b]]
        if not lost:
            return first, second
        in_first = {a: sum(a == x for x, _ in lost) / len(second) for a in first if a != 1}
        in_second = {b: sum(b == x for _, x in lost) / len(first) for b in second if b != 1}
        a, b = max(in_first, key=in_first.get), max(in_second, key=in_second.get)
        if in_first[a] >= in_second[b]:
            first.remove(a)
        else:
            second.remove(b)


def row(name, kind, raw):
    """The row of the table from the raw results, with a list of what could not be used."""
    problems = []
    out = {'name': name, 'kind': kind}
    if 'grid' in raw:
        first, second, sets = grid_sets(kind)
        cells = {(d[first[0]], d[second[0]]): cell for d, cell in zip(sets, raw['grid'])}
        stock = cells[1, 1]
        if 'error' in stock:
            raise RuntimeError(stock['error'])
        # The top speed grows by the same factor as the gears. When it does not, so much power lifts the vehicle off its wheels.
        for power in [p for p in second[1] if p > 1 and kind != 'boat']:
            line = {a: cells[a, power]['topSpeed'] / a for a in first[1] if 'error' not in cells[a, power]}
            if line and max(line.values()) > 1.2 * min(line.values()):
                cells.update({(a, power): {'error': f'{line[a] * a:.0f} km/h, not on its wheels'} for a in line})
        fastest = lambda a, b: max(c['topSpeed'] for (x, y), c in cells.items() if x <= a and y <= b and 'error' not in c)
        for (a, b), cell in cells.items():
            if 'error' not in cell and cell['topSpeed'] < 0.9 * fastest(a, b):
                cells[a, b] = {'error': f'only {cell["topSpeed"]:.0f} km/h'}
        problems += [f'{first[0]} {a} {second[0]} {b}: {cell["error"]}' for (a, b), cell in cells.items() if 'error' in cell]
        turns = 'turning' in LISTS[kind]
        if turns:
            cells.update({k: {'error': 'does not turn'} for k, c in cells.items() if 'error' not in c and not c.get('turning')})
        firsts, seconds = trim(first[1], second[1], cells)
        # Waves make a boat with a little more thrust a little slower. Each step must be faster, so that a speed has one answer.
        top = []
        for a in firsts:
            top.append([])
            for b in seconds:
                before = top[-1][-1:] + [line[len(top[-1])] for line in top[-2:-1]]
                top[-1].append(max([cells[a, b]['topSpeed']] + [1.005 * v for v in before]))
        out['grid'] = {'first': firsts, 'second': seconds,
                       'top': top,
                       'times': [[[time_to(cells[a, b]['points'], s * cells[a, b]['topSpeed']) for s in SHARES] for b in seconds] for a in firsts]}
        if turns:
            out['grid']['turning'] = [[cells[a, b]['turning'] for b in seconds] for a in firsts]
        out['speed'] = next(v for v in (50, 30, 20, 10, 5) if v <= 0.8 * stock['topSpeed'])
    else:
        values = LISTS[kind]['topSpeed'][1]
        stock = raw['topSpeed'][values.index(1)]
    # A point for each 3 hundredths of the top speed.
    curve = []
    for t, v in stock['points']:
        if not curve or v - curve[-1][1] > stock['topSpeed'] * 0.03 or t - curve[-1][0] > 2:
            curve.append([t, v])
    out['curve'] = curve
    for setting, (factor, values) in LISTS[kind].items():
        pairs = [(f, (r.get('stops') or {}).get(str(out['speed'])) if setting == 'brakes' else r.get(setting)) for f, r in zip(values, raw[setting])]
        if pairs[values.index(1)][1] is None:
            problems.append(f'{setting}: the stock vehicle has none')
            continue
        kept = monotone(pairs, -1 if setting in FALLING else 1)
        if len(kept) < len(pairs):
            problems.append(f'{setting}: only {factor} {kept[0][0]} to {kept[-1][0]} of {pairs}')
        # Less than this is only the difference between two equal drives.
        if max(kept[0][1], kept[-1][1]) > 1.1 * min(kept[0][1], kept[-1][1]):
            out[setting] = kept
    if kind == 'jet':
        out['pitchByThrust'] = [(f, r['pitchRate']) for f, r in zip(LISTS[kind]['topSpeed'][1], raw['topSpeed'])]
    return out, problems


def lua(value):
    if isinstance(value, str):
        return "'" + value + "'"
    if isinstance(value, (int, float)):
        return f'{value:.4g}'
    if isinstance(value, dict):
        return '{ ' + ', '.join(f'{k} = {lua(v)}' for k, v in value.items()) + ' }'
    return '{ ' + ', '.join(lua(v) for v in value) + ' }'


HEAD = '''-- How each stock vehicle drives, by the partition guid of its blueprint. Made by tools/measure_vehicles.py, do not edit.
--
-- topSpeed, turning, spin, brakes, climb, yawRate, pitchRate: { factor, value } pairs of the setting.
-- pitchByThrust: { factor of the thrust, pitchRate } pairs.
-- grid: top[i][j] is the top speed with the factors first[i] and second[j], times[i][j] the seconds to the shares of it and
--       turning[i][j] the circle.
-- speed: the km/h that "time to" and the brakes count for this vehicle. curve: { seconds, km/h } of the stock vehicle at full throttle.
return {
	shares = ''' + lua(SHARES) + ''',
'''


def write(rows):
    lines = [HEAD]
    for guid, r in sorted(rows.items(), key=lambda item: item[1]['name'].lower()):
        lines.append(f"\t['{guid}'] = {{\n" + ''.join(f'\t\t{k} = {lua(v)},\n' for k, v in r.items()) + '\t},\n')
    TABLE.write_text(''.join(lines) + '}\n')


def measure_all(rcon, items, results, say=print):
    """Measures these catalog items. results is a file with the raw numbers of all vehicles so far."""
    known = json.loads(results.read_text()) if results.exists() else {}
    drives(rcon, 'time', str(TIME_FACTOR))
    for item in items:
        if item['id'] in known:
            continue
        begin = time.monotonic()
        try:
            wait(lambda: drives(rcon, 'load', json.dumps(item)), 120)
            kind = drives(rcon, 'kind', item['id'])['kind']
            if kind == 'fixed':
                continue
            raw = measure(rcon, item['id'], kind)
            _, problems = row(item['name'], kind, raw)
            known[item['id']] = {'name': item['name'], 'kind': kind, 'raw': raw}
            results.write_text(json.dumps(known))
            write({guid: row(v['name'], v['kind'], v['raw'])[0] for guid, v in known.items()})
            say(f'{item["name"]} {kind} {time.monotonic() - begin:.0f} s', *problems, sep='\n   ')
        except (RuntimeError, TimeoutError) as error:
            say(f'{item["name"]} FAILED after {time.monotonic() - begin:.0f} s: {error}')
    drives(rcon, 'time', '1')


def main():
    arguments = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    arguments.add_argument('host'), arguments.add_argument('port', type=int), arguments.add_argument('password')
    arguments.add_argument('--only', default='')
    arguments.add_argument('--results', type=Path, required=True)
    options = arguments.parse_args()
    sys.path.insert(0, str(ROOT / 'tools/e2e/server'))
    from me_rcon import Harness
    rcon = Harness(options.host, options.port, options.password).raw
    items = wait(lambda: drives(rcon, 'catalog'), 300)['items']
    measure_all(rcon, [i for i in items if options.only.lower() in i['name'].lower()], options.results)


if __name__ == '__main__':
    main()
