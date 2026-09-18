#!/usr/bin/env python3
"""BF3's MAV -> an FPV quad, edited in USD and shipped as native bundle EBX.

The MAV already IS the machine an FPV drone needs: a VehicleBlueprint with a throttle-driven lift
rotor, a yaw propeller, aerodynamic drag, motion damping, stick curves, impact damage and an
explosion entity. Vanilla wires every one of them for an arcade recon camera -- simple physics on,
gravity off the rotor, 90% idle collective so it hovers itself, angle stabilizers holding it level,
and a pitch stick capped at 40%. So the FPV build is a retune of existing fields, not new code.

The edit is made IN USD, on the stage, because that is the pipeline's authoring surface: every EBX
instance is a prim and every scalar a typed attribute (level_entities), so the same trip a DCC user
takes is the one this takes. Nothing is patched at runtime -- the result is a partition a bundle
carries, which the engine reads the way it reads BF3's own (docs/usd-parity.md: a partition under
the game's name wins when its bundle is PREPENDED).

    fpv_mav.py export <ebx_dir> <out.usda>     # EBX JSON -> USD
    fpv_mav.py tune   <stage.usda>             # the FPV edit, made on the stage
    fpv_mav.py bake   <stage.usda> <ebx_dir> <out.json>   # USD -> EBX JSON
"""
import json
import os
import sys

from pxr import Gf, Sdf, Usd, UsdGeom

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import level_entities as LE

PART = 'weapons/gadgets/mav/mav'
B = LE.BF3                      # 'bf3' -- attributes are bf3<Field>, nested bf3<Field>:<Sub>


# --------------------------------------------------------------------------- USD edit helpers
class Edits:
    def __init__(self):
        self.log = []

    def _set(self, prim, attr, new, kind, tn):
        a = prim.GetAttribute(attr)
        if not a or not a.IsValid():
            return                                   # field absent on this type: nothing to retune
        old = a.Get()
        if old == new or (isinstance(new, float) and isinstance(old, float)
                          and abs(old - new) < 1e-6):
            return
        a.Set(new)
        self.log.append('  %-24s %-30s %12s -> %s' % (kind, attr[len(B):], _fmt(old), _fmt(new)))

    def num(self, prim, field, new, kind):
        self._set(prim, B + field, float(new), kind, Sdf.ValueTypeNames.Double)

    def flag(self, prim, field, new, kind):
        self._set(prim, B + field, bool(new), kind, Sdf.ValueTypeNames.Bool)

    def sub(self, prim, field, key, new, kind):
        self._set(prim, '%s%s:%s' % (B, field, key), float(new), kind, Sdf.ValueTypeNames.Double)

    def vec3(self, prim, field, xyz, kind):
        self._set(prim, B + field, Gf.Vec3d(*xyz), kind, Sdf.ValueTypeNames.Double3)


def _fmt(v):
    if isinstance(v, float):
        return '%g' % v
    if isinstance(v, Gf.Vec3d):
        return '(%g,%g,%g)' % (v[0], v[1], v[2])
    return str(v)


def _records(prim, field):
    """The child prims of an authored record array, in order."""
    scope = prim.GetChild(LE._safe(field))
    if not scope or not scope.IsValid():
        return []
    out = []
    i = 0
    while True:
        c = scope.GetChild('e%04d' % i)
        if not c or not c.IsValid():
            return out
        out.append(c)
        i += 1


# --------------------------------------------------------------------------- steps
def export(ebx_dir, out):
    stage = Usd.Stage.CreateInMemory()
    root = UsdGeom.Xform.Define(stage, '/World')
    counts, placed, _ = LE.author(stage, root, ebx_dir, [PART])
    stage.GetRootLayer().Export(out)
    print('authored     %d instance(s) across %d type(s) -> %s'
          % (sum(counts.values()), len(counts), out))
    return 0


def tune(path):
    stage = Usd.Stage.Open(path)
    if not stage:
        print('FAIL         cannot open %s' % path)
        return 1

    e = Edits()
    seen = {}

    for prim in stage.Traverse():
        raw = prim.GetCustomDataByKey(B + 'Entity')
        if not raw:
            continue
        try:
            t = json.loads(raw).get('type')
        except Exception:                                            # noqa: BLE001
            continue
        seen[t] = seen.get(t, 0) + 1

        # ---- the lift rotor: throttle -> thrust along the drone's own up axis ---------------
        if t == 'PropellerEngineConfigData' and _get(prim, 'PropellerType') == 'PropellerType_Rotor':
            e.flag(prim, 'SPDefault', False, 'rotor')     # simple physics IS the arcade model
            e.flag(prim, 'SPAllowed', False, 'rotor')
            e.num(prim, 'GravityMod', 1.0, 'rotor')       # vanilla rotor ignores gravity entirely
            e.num(prim, 'CollectiveInputIdle', 0.0, 'rotor')   # 0.9 = it hovers without you
            e.num(prim, 'ForceMagnitudeMultiplier', 6.0, 'rotor')   # ~3:1 thrust-to-weight
            e.num(prim, 'CollectiveThrottleInputScale', 1.0, 'rotor')
            e.num(prim, 'CollectiveBrakeInputScale', 1.0, 'rotor')
            e.num(prim, 'CyclicInputScaleRoll', 1.0, 'rotor')       # stick deflection IS the tilt
            e.num(prim, 'CyclicInputScalePitch', 1.0, 'rotor')
            for f in ('StabilizerMod', 'PitchFromVel', 'VelocityFromPitch', 'PitchStrength',
                      'BankingStrength', 'PitchUpWhenBankStrength', 'AttackAngleMod',
                      'PitchLimit', 'BankingLimit'):     # every self-levelling term -> acro
                e.num(prim, f, 0.0, 'rotor')

        # ---- the yaw propeller --------------------------------------------------------------
        elif t == 'PropellerEngineConfigData' and _get(prim, 'ForceMagnitudeInputType') == 'FMITYaw':
            e.num(prim, 'ForceMagnitudeMultiplier', 60.0, 'yaw prop')
            for f in ('BankingStrength', 'RollStrength', 'PitchStrength', 'PitchFromVel',
                      'PitchUpWhenBankStrength', 'PitchUpWhenBankLimit', 'GravityMod'):
                e.num(prim, f, 0.0, 'yaw prop')

        # ---- rate mode: you stop the rotation, the airframe does not ------------------------
        elif t == 'MotionDampingData':
            e.num(prim, 'Pitch', 0.02, 'damping')
            e.num(prim, 'Roll', 0.02, 'damping')
            e.num(prim, 'Yaw', 0.05, 'damping')
            e.num(prim, 'Linear', 0.0, 'damping')

        elif t == 'AeroDynamicPhysicsData':
            e.vec3(prim, 'BodyDrag', (0.08, 0.10, 0.04), 'aero')

        # ---- the airframe --------------------------------------------------------------------
        elif t == 'VehicleConfigData':
            for i, child in enumerate(_records(prim, 'Stabilizers')):
                a = child.GetAttribute(B + 'Strength')
                if a and a.Get():
                    prop = child.GetAttribute(B + 'Property')
                    e.log.append('  %-24s %-30s %12s -> 0' % (
                        'stabilizer', prop.Get() if prop else 'e%d' % i, _fmt(a.Get())))
                    a.Set(0.0)
            for f in ('ThrottleDeadzone', 'BrakeDeadzone', 'PitchDeadzone', 'RollDeadzone',
                      'YawDeadzone'):
                e.sub(prim, 'Input', f, 0.0, 'deadzone')
            e.num(prim, 'BodyMass', 40.0, 'airframe')

        elif t == 'RigidBodyData' and _get(prim, 'RigidBodyType') == 'RBTypeCollision':
            e.num(prim, 'Mass', 40.0, 'rigid body')
            e.num(prim, 'Restitution', 0.15, 'rigid body')    # it does not bounce, it breaks
            e.num(prim, 'Friction', 0.6, 'rigid body')

        # ---- explodes on impact: vanilla is (speed-10)*5 against 50hp zones -----------------
        elif t == 'VehicleEntityData':
            e.num(prim, 'VelocityDamageThreshold', 2.5, 'vehicle')
            e.num(prim, 'VelocityDamageMagnifier', 40.0, 'vehicle')
            e.num(prim, 'PreExplosionTime', 0.0, 'vehicle')
            e.num(prim, 'PreDestructionDamageThreshold', 0.0, 'vehicle')
            e.num(prim, 'RegenerationRate', 0.0, 'vehicle')
            e.num(prim, 'RegenerationDelay', 999.0, 'vehicle')
            e.num(prim, 'EmergencyRepairHealth', 0.0, 'vehicle')
            for zone in ('FrontHealthZone', 'RearHealthZone', 'LeftHealthZone', 'RightHealthZone'):
                e.sub(prim, zone, 'MaxHealth', 12.0, 'health')

        # ---- the warhead: vanilla's is a dud, 0 damage over 0.5m ----------------------------
        elif t == 'VeniceExplosionEntityData':
            e.num(prim, 'BlastDamage', 110.0, 'warhead')
            e.num(prim, 'BlastRadius', 6.5, 'warhead')
            e.num(prim, 'InnerBlastRadius', 2.5, 'warhead')
            e.num(prim, 'BlastImpulse', 65.0, 'warhead')
            e.num(prim, 'ShockwaveDamage', 45.0, 'warhead')
            e.num(prim, 'ShockwaveRadius', 9.0, 'warhead')
            e.num(prim, 'CameraShockwaveRadius', 12.0, 'warhead')
            e.flag(prim, 'IsCausingSuppression', True, 'warhead')
            e.flag(prim, 'HasStunEffect', True, 'warhead')

        elif t == 'CameraComponentData':
            e.num(prim, 'FieldOfView', 120.0, 'camera')
            e.sub(prim, 'RegularView', 'FieldOfView', 120.0, 'camera')

        # ---- the stick curve: vanilla caps pitch at 0.4. Full deflection, with expo ---------
        elif t == 'InputCurveData':
            pts = _records(prim, 'InputModifierCurve')
            if len(pts) >= 2:
                # A real FPV rate curve is expo: soft around centre, full at the stops. Vanilla
                # caps this stick at 0.4, which is the "not manual" feel.
                #
                # ORDER IS THE CURVE. read() appends children past the exported length to the END
                # of the array (a generic rule -- it cannot know an array is ordered by x), so
                # adding the mid point as a new child yields [(0,0),(1,1),(0.5,0.22)]: a curve that
                # doubles back. Write the wanted points into the slots that already exist, in
                # order, and let only the LAST one be the appended child.
                want = [(0.0, 0.0), (0.5, 0.22), (1.0, 1.0)]
                scope = prim.GetChild(LE._safe('InputModifierCurve'))
                before = []

                for i, (x, y) in enumerate(want):
                    child = pts[i] if i < len(pts) else scope.GetStage().DefinePrim(
                        scope.GetPath().AppendChild('e%04d' % i))
                    ax = child.GetAttribute(B + 'x') or child.CreateAttribute(
                        B + 'x', Sdf.ValueTypeNames.Double)
                    ay = child.GetAttribute(B + 'y') or child.CreateAttribute(
                        B + 'y', Sdf.ValueTypeNames.Double)
                    before.append('(%g,%g)' % (ax.Get() or 0.0, ay.Get() or 0.0)
                                  if i < len(pts) else '-')
                    ax.Set(x)
                    ay.Set(y)

                e.log.append('  %-24s %-30s %12s -> %s' % (
                    'input curve', 'expo, full deflection', ' '.join(before),
                    ' '.join('(%g,%g)' % p for p in want)))

    stage.GetRootLayer().Save()
    print('tuned        %d field(s) on %d instance(s) in %s'
          % (len(e.log), sum(seen.values()), path))
    print('\n'.join(e.log))
    return 0 if e.log else 1


def _get(prim, field):
    a = prim.GetAttribute(B + field)
    return a.Get() if a and a.IsValid() else None


def bake(path, ebx_dir, out):
    edits = LE.read(path)
    recs = edits.get(PART) or {}
    if not recs:
        print('FAIL         stage carried no %s records' % PART)
        return 1

    doc = json.load(open(os.path.join(ebx_dir, PART + '.json')))
    ins = doc['Instances']
    n = 0
    for guid, rec in recs.items():
        for g in (guid, str(guid).lower(), str(guid).upper()):
            if g in ins:
                ins[g] = rec
                n += 1
                break

    json.dump(doc, open(out, 'w'), indent=1)
    print('baked        %d/%d instance(s) from USD -> %s' % (n, len(ins), out))
    return 0


if __name__ == '__main__':
    cmd = sys.argv[1] if len(sys.argv) > 1 else ''
    if cmd == 'export':
        sys.exit(export(sys.argv[2], sys.argv[3]))
    elif cmd == 'tune':
        sys.exit(tune(sys.argv[2]))
    elif cmd == 'bake':
        sys.exit(bake(sys.argv[2], sys.argv[3], sys.argv[4]))
    print(__doc__)
    sys.exit(2)
