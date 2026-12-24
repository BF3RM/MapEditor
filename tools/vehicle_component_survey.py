#!/usr/bin/env python3
"""Survey which component types stock BF3 vehicles carry, and where (offline, Venice-EBX dumps).

For every vehicle partition (one holding a ChassisComponentData) it walks
VehicleEntityData.Components -> ChassisComponentData.Components -> ... recursively and records,
per component type: which vehicles carry it, its parent type, its depth, and which data
containers it references (WingComponentData -> WingPhysicsData, EngineComponentData ->
*EngineConfigData...). Also records each chassis's VehicleConfigData motion model.

    tools/vehicle_component_survey.py [--ebx ~/Projects/Venice-EBX] [--json out.json]

The output is what "Add part" offers: any type a stock vehicle carries under its chassis.
It is the CORPUS fact only; which of these the engine accepts on another vehicle is measured
in-engine (tools/e2e/server/server_vehicle_part.py).
"""
import argparse
import collections
import json
import os
import re
import sys

HEAD = re.compile(r'^([A-Za-z_][A-Za-z0-9_]*) ([0-9A-Fa-f-]{36})$')
GUID = re.compile(r'^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$')


def parse_partition(path):
    """-> (partition guid, {instance guid: (type, [lines])})"""
    insts = {}
    part = None
    cur = None
    with open(path, encoding='utf-8', errors='replace') as f:
        for raw in f:
            line = raw.rstrip('\n')
            if line.startswith('Partition '):
                part = line.split()[1].upper()
                continue
            m = HEAD.match(line)
            if m:
                cur = (m.group(1), [])
                insts[m.group(2).upper()] = cur
                continue
            if cur is not None:
                cur[1].append(line)
    return part, insts


def components_of(lines):
    """Guids in the FIRST 'Components::array' block (the component's own children)."""
    out = []
    inside = None
    for line in lines:
        s = line.strip()
        ind = len(line) - len(line.lstrip('\t'))
        if inside is None:
            if s == 'Components::array':
                inside = ind
            continue
        if ind <= inside:
            break
        m = re.match(r'member\(\d+\) (\S+)', s)
        if m:
            tok = m.group(1)
            out.append(tok)
    return out


def refs_of(lines):
    """Top-level-ish field -> guid references (fields whose value is a guid in this partition or a
    'partition/guid' cross reference)."""
    out = {}
    for line in lines:
        s = line.strip()
        parts = s.split(' ', 1)
        if len(parts) != 2 or parts[0].startswith('member('):
            continue
        val = parts[1]
        if GUID.match(val) or ('/' in val and GUID.match(val.split('/')[-1])):
            out.setdefault(parts[0], val)
    return out


def survey(ebx_root):
    vroot = os.path.join(ebx_root, 'Vehicles')
    per_type = collections.defaultdict(lambda: {'vehicles': set(), 'parents': collections.Counter(),
                                                'depths': collections.Counter(), 'refs': collections.Counter()})
    vehicles = {}
    for dirpath, _, files in os.walk(vroot):
        for fn in files:
            if not fn.endswith('.txt'):
                continue
            path = os.path.join(dirpath, fn)
            try:
                with open(path, encoding='utf-8', errors='replace') as f:
                    if 'ChassisComponentData ' not in f.read():
                        continue
            except OSError:
                continue
            part, insts = parse_partition(path)
            name = os.path.relpath(path, ebx_root)[:-4].replace(os.sep, '/')
            ved = [g for g, (t, _) in insts.items() if t == 'VehicleEntityData']
            chassis = [g for g, (t, _) in insts.items() if t == 'ChassisComponentData']
            if not chassis:
                continue
            motion = None
            for g in chassis:
                r = refs_of(insts[g][1])
                vc = r.get('VehicleConfig')
                if vc and vc.upper() in insts:
                    # The physics "model" is whichever of these VehicleConfigData references are set.
                    set_ = []
                    for l in insts[vc.upper()][1]:
                        kv = l.strip().split(' ', 1)
                        if len(kv) == 2 and kv[0] in ('AeroDynamicPhysics', 'ParachutePhysics', 'MotorbikePhysics',
                                                      'FloatPhysics', 'Stabilizer') and kv[1] != '*nullGuid*':
                            set_.append(kv[0])
                    motion = '+'.join(set_) or 'wheels/tracks only'
            info = {'partition': part, 'motion': motion, 'types': collections.Counter()}
            vehicles[name] = info

            def walk(guid, parent, depth, seen):
                guid = guid.upper()
                if guid in seen or guid not in insts:
                    return
                seen.add(guid)
                t, lines = insts[guid]
                e = per_type[t]
                e['vehicles'].add(name)
                e['parents'][parent] += 1
                e['depths'][depth] += 1
                info['types'][t] += 1
                for field, val in refs_of(lines).items():
                    target = insts.get(val.upper())
                    if target is not None and field not in ('Components',):
                        e['refs'][f'{field}:{target[0]}'] += 1
                for c in components_of(lines):
                    walk(c, t, depth + 1, seen)

            roots = ved or chassis
            for g in roots:
                walk(g, 'root', 0, set())
    return per_type, vehicles


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--ebx', default=os.path.expanduser('~/Projects/Venice-EBX'))
    ap.add_argument('--json')
    a = ap.parse_args()
    per_type, vehicles = survey(a.ebx)
    if not vehicles:
        sys.exit('no vehicle partitions found under ' + a.ebx)
    rows = []
    for t, e in sorted(per_type.items(), key=lambda kv: -len(kv[1]['vehicles'])):
        rows.append({'type': t, 'vehicles': sorted(e['vehicles']), 'count': len(e['vehicles']),
                     'parents': dict(e['parents']), 'depths': dict(e['depths']),
                     'refs': dict(e['refs'].most_common(6))})
    print(f'{len(vehicles)} vehicle partitions, {len(rows)} component types under VehicleEntityData')
    for r in rows:
        print(f"{r['type']:40s} {r['count']:3d} vehicles  parents={','.join(sorted(r['parents']))}  "
              f"refs={','.join(r['refs'])}")
    print('\nmotion models:')
    mm = collections.defaultdict(list)
    for n, v in vehicles.items():
        mm[v['motion']].append(n)
    for k, ns in sorted(mm.items(), key=lambda kv: str(kv[0])):
        print(f'  {k}: {len(ns)}  e.g. {", ".join(sorted(ns)[:4])}')
    if a.json:
        with open(a.json, 'w') as f:
            json.dump({'types': rows, 'vehicles': {n: {'partition': v['partition'], 'motion': v['motion'],
                                                      'types': dict(v['types'])} for n, v in vehicles.items()}},
                      f, indent=1)


if __name__ == '__main__':
    main()
