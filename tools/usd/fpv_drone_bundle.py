#!/usr/bin/env python3
"""Assemble the FPV quad as an ADDITIVE bundle: new blueprint, new mesh asset, new geometry.

Why additive. Overriding `weapons/gadgets/mav/mav` wedges the server -- the level's RegistryContainer
lists that partition, and replacing a registry-listed partition hangs the load. Shipping the same
content under a name BF3 has never heard of loads fine, VehicleBlueprint included. So the drone is
DELIVERED rather than substituted, and nothing is patched at runtime.

    fpvmav/quadbody_mesh   MeshSet resource + chunks   (the quadcopter geometry)
    fpvmav/quadbody_mesh   RigidMeshAsset partition    (binds the resource by NAME)
    fpvmav/quaddrone       VehicleBlueprint partition  (the FPV retune, Mesh -> the asset above)

Verified in-engine on stock MP_001:

    probe fpvmav/quaddrone     -> FOUND VehicleBlueprint blast=110 mesh=fpvmav/quadbody_mesh
    probe fpvmav/quadbody_mesh -> FOUND RigidMeshAsset

`blast=110` is the discriminator -- vanilla's MAV explosion is 0.0 -- so those are the USD-authored
numbers arriving from a bundle.

    fpv_drone_bundle.py <work_dir>     # expects the dumps + meshset already in work_dir

STILL OPEN: the mesh has no MeshVariationDatabase entry, so its materials are not expected to bind
(see obj_to_meshset's own note) -- the body may render untextured or not at all. The SERVER accepts
it; how it draws is unmeasured.
"""
import json
import os
import sys
import uuid

MESH_NAME = 'fpvmav/quadbody_mesh'
DRONE_NAME = 'fpvmav/quaddrone'


def remap(doc, new_name=None):
    """Fresh guids for a partition, with every reference INTO it rewritten to match."""
    old = str(doc['PartitionGuid']).lower()
    new = str(uuid.uuid4())
    imap = {g.lower(): str(uuid.uuid4()) for g in doc['Instances']}

    def fix(o):
        if isinstance(o, dict):
            if set(o.keys()) == {'PartitionGuid', 'InstanceGuid'}:
                if str(o['PartitionGuid']).lower() == old:
                    return {'PartitionGuid': new,
                            'InstanceGuid': imap[str(o['InstanceGuid']).lower()]}
                return o
            return {k: fix(v) for k, v in o.items()}
        if isinstance(o, list):
            return [fix(x) for x in o]
        return o

    return {'PartitionGuid': new,
            'PrimaryInstanceGuid': imap[str(doc['PrimaryInstanceGuid']).lower()],
            'Name': new_name or doc['Name'],
            'Instances': {imap[g.lower()]: fix(v) for g, v in doc['Instances'].items()}}


def main(work):
    # The mesh ASSET is modelled on a stock RigidMeshAsset with one material; its Name is what
    # binds it to the MeshSet resource, so both carry MESH_NAME.
    mesh = remap(json.load(open(os.path.join(work, 'pallet_mesh.json'))), MESH_NAME)
    mesh['Instances'][mesh['PrimaryInstanceGuid']]['Name'] = MESH_NAME
    json.dump(mesh, open(os.path.join(work, 'quadbody_mesh_ebx.json'), 'w'), indent=1)

    # The drone is the USD-authored retune with its Mesh pointed at the asset above.
    drone = json.load(open(os.path.join(work, 'mav_fpv_usd.json')))
    ref = {'PartitionGuid': mesh['PartitionGuid'], 'InstanceGuid': mesh['PrimaryInstanceGuid']}
    repointed = 0

    for v in drone['Instances'].values():
        if v.get('$type') == 'VehicleEntityData' and v.get('Mesh'):
            v['Mesh'] = ref
            repointed += 1

    json.dump(drone, open(os.path.join(work, 'quaddrone_body.json'), 'w'), indent=1)

    # build_bundle MUST carry the Win32/ prefix. Without it the toc records a bundle id the engine
    # cannot resolve, the build reports success, and the server wedges with no error at all.
    cmds = [
        'mount_game "%s" Frostbite2_0 true'
        % os.path.expanduser('~/.local/share/Steam/steamapps/common/Battlefield 3'),
        'build_sb Win32/FpvMav/FpvMav Frostbite2_0 "%s"' % os.path.join(work, 'sb'),
        'build_bundle Win32/FpvMav/FpvMavB',
        'add_resource %s MeshSet "%s" %s' % (MESH_NAME, os.path.join(work, 'mesh/quadbody_fresh.bin'),
                                             'C0030000000000005800000070009400'),
    ]
    for guid in ('82fe35d3-05dd-5683-af98-7481d41a473e', '6725bda8-465b-5ae4-8d32-2687ee3f711f'):
        cmds.append('add_chunk %s %s "%s"'
                    % (guid, MESH_NAME, os.path.join(work, 'mesh/quadpallet_chunk.bin')))
    cmds += ['add_json_partition %s "%s"' % (MESH_NAME, os.path.join(work, 'quadbody_mesh_ebx.json')),
             'add_json_partition %s "%s"' % (DRONE_NAME, os.path.join(work, 'quaddrone_body.json')),
             'build', 'build']

    out = os.path.join(work, 'fpv_drone.cmds')
    open(out, 'w').write("\n".join(cmds) + "\n")
    print('mesh asset  %s (%d instances)' % (MESH_NAME, len(mesh['Instances'])))
    print('drone       %s, Mesh repointed on %d instance(s)' % (DRONE_NAME, repointed))
    print('recipe      %s' % out)
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1] if len(sys.argv) > 1 else '/tmp/mav'))
