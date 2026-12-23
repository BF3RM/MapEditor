# From a level hit to an editable asset

Keep the normal click on the placed object. Highlight the geometry that was hit and open Details immediately. Show the owning placement, the selected part if known and the source of each value. Let the artist follow a reference to a material, blueprint, weapon, seat, effect or animation without losing that selection.

The same click can identify different things. A Metro lamp can be a prefab child or a member of a physics group. The Paris stairwell pairs a breakable wall with an audio volume. A nearby storefront prefab contains audio alone. A parked civilian car uses a static model and a sequence. It does not belong in the drivable vehicle editor.

[Workspace](README.md) · [Weapons, soldiers and vehicles](loadouts.md) · [Materials and blueprints](materials.md) · [Save and build](projects.md)

## Evidence and limits

These notes come from the installed Battlefield 3 base Data, read through RimeREPL. The mount exposed Data only. A full mount had failed on an expansion, so these results do not establish which Update or expansion asset wins on the user's server. No game files were changed. The relevant checkouts were Rime `c63eec3c` and MapEditor `origin/release/rc-1` at `b6b458d6`. Commit names identify the source baseline.

To repeat a trace, point RimeREPL at a scratch game root exposing the installed Data directory read-only. Use the actual game and patch set for production. Run in a scratch directory. The following example resolves the intact Metro entrance.

```text
mount_game "<scratch game root>" Frostbite2_0 false
select_game 1
mount_sb win32/levels/mp_subway/mp_subway false
mount_bundle win32/levels/mp_subway/mp_subway
mount_bundle win32/levels/mp_subway/rush
dump_partition_json levels/mp_subway/mp_subway metro.json
dump_partition_json levels/mp_subway/rush rush.json
dump_partition_json levels/mp_subway/rush/layer34_parkconstructionsiteevent park.json
dump_partition_json levels/mp_subway/rush/layer35_parkconstructionsiteevent_schematic logic.json
dump_partition_json levels/mp_subway/objects/parkentrance/parkentrance_01_prefab entrance.json
dump_partition_json props/streetprops/lamppostbig_02/lamppostbig_02 lamp.json
dump_partition_json props/streetprops/lamppostbig_02/lamppostbig_02_mesh mesh.json
dump_partition_json levels/mp_subway/rush/meshvariationdb_win32 variations.json
```

Use `mp_001/mp_001` for the civilian car, `mp_017/mp_017` plus `mp_017/cql` for the buggy spawn, and `mp_007/mp_007` plus `mp_007/conquest_large` for the tank and mounted gun. Substitute the corresponding level for the superbundle as well. Use `mp_subway/conquest_small` and `mp_subway/teams_small` for the Russian kit. These examples come from different mounts. They do not coexist on one running map.

The parsed instance maps of the base lamp, car, stairwell facade, AK, 870, M16A4, tank, Viper and Metro root agree with the corresponding Rime `bin/bf3-ebx-json-with-update` exports. The multiplayer soldier has 224 base instances versus 218 in the updated export. Its root component list differs. The buggy also differs, as detailed in [vehicle sources](loadouts.md#vehicle-spawns-and-seats). Both match `bin/bf3-ebx-json-base`. This comparison checks revision and references. Both sets use Rime. Agreement does not independently verify its binary reader or writer. Use engine consumers for semantics. The sibling point light and additional weapon consumers described below use the updated export. They were not observed live.

Short identifiers below are prefixes for finding records. Array positions start at zero. Store complete identifiers. The browser shows a subset of authored values and example edits. Native hit resolution, live draws, damage, playback and repacking require the checks at the end of each chapter.

## Resolve the selection

1. Start with the loaded level, game mode, active bundle set and revision. Follow `LevelData.Objects`. For `SubWorldReferenceObjectData` use `BundleName`, inclusion settings, streaming realm and actual load state. A null `Blueprint` here is normal. Metro has 12 such references. Listing all 12 as active modes would include art, team setup and inactive layers.
2. Follow a world part or prefab with the pair `PartitionGuid` and `InstanceGuid`. Only use `PrimaryInstanceGuid` to open a partition at its root. Keep the parent path through every reference. Compose the full transforms in engine order, retaining the original local basis and translation. Keep array position, `IndexInBlueprint`, runtime identity and source identifier separate. Entity uses the parent and blueprint index for identification.
3. Match a viewport hit to a live entity and the recorded ownership path. MapEditor `ext/Client/__init__.lua`, `FindGuidAtPoint`, resolves an object from an instance or falls back to bounding boxes. If this leaves multiple matches, outline candidates and offer a choice. Never silently commit the first box. Preserve an exact physics part or render subset if the hit supplies one. A bounding box cannot select a material.
4. In Details, keep **Placement** above **Model**, **Materials** and **Behavior**. The breadcrumb for a child exposes the owner and an action to enter the prefab. Moving an isolated child stays local to the selected occurrence. Use **Open Prefab** or **Apply to Prefab** for shared edits. Preview the affected uses before writing. A private edit needs an existing occurrence override or a private copy along every shared reference up to the placement.
5. For each property distinguish stored default, incoming connection, active override and observed runtime value. Show an unknown state when a live read is unavailable. Keep outgoing references and reverse uses indexed by both identifiers. Include parents that own connections across layers. Label the coverage of reverse lookups. A loaded level cannot establish a global use count.

Load just the target path and nearby dependencies on selection. Build the reverse index from mounted source records outside the level load callback. Invalidate runtime handles on unload, replacement or preview reset. A reload must re-resolve by source identity before reusing a selection.

## Park entrance and lamp

In `levels/mp_subway/mp_subway`, object 22 (`97ff86a3`) selects the Rush bundle through inclusion settings `b6313b7d` for `RushLarge0`. Rush object 34 (`99822ae8`) opens the construction event world part. Object 1 there is `685a3f2b-2007-4c55-95fd-1fd561679fe8`, blueprint index 246. It places `ParkEntrance_01_Prefab`. Its object 14 (`282d986d`) is one of 12 direct references to `LamppostBig_02` in 44 children. Local translation is (23.825745, 0, 17.298828), with rotation and scale 1.25. Its parent translates by (-146.53447, 74.643486, -156.45438). Keep both transforms for undo.

**Why an object disappears.** Rush owns property wires between layers 35 and 34. Synchronized boolean `36631b6a` drives the destroyed entrance `7ee93ec3` directly. Its inverse through `82d4c363` drives the intact entrance `685a3f2b`. Both target field `1685418932`. Keep the numeric field until its name is known. The intact prefab descriptor routes that field to child `Enabled` inputs, including the lamp. The replacement is a different prefab with 64 references. GameEntity reads the effective enabled state. Show both branches and the driver. To inspect the inactive one use an isolated copy. Never toggle a live mission switch to reveal an object.

**What can break.** Follow `ObjectBlueprint.Object` to `StaticModelEntityData 95f9b266`. Fragile component `72ccc384` has states 10 and 0. Supported component `ee81b703` has 100 and 0. Their first physics parts are 0 and 1. Both final states store `0xffffffff`, an absent part. Keep the support link from component 1 to 0. Glass creates a shard effect and sound. Support failure creates a debris cluster, electrical effect and sounds. Both `OnDestroyed` and `OnHealthState1` on the glass route to `LightOff`. Preserve both wires, even with identical targets. This entrance has no receiving event wire. The separate `lamppostbig_02_pointlight` prefab couples an emissive variant to a point light of intensity 7 and radius 11. That variant listens to `LightOff`. Do not invent a light switch or intensity on the park lamp.

**Which material.** Follow `Mesh` to `CompositeMeshAsset 95f9b267`. Slot 0 (`9a77e784`) has `FresnelBias` 0.05, `FresnelExponent` 1, `SmoothnessScale` 6 and `SpecularScale` 5. Slot 1 (`af404205`) has `OpacityMul` 0.75. Both have null `ShaderInstance`. Follow `Shader.Shader`. The shader assets supply names and metadata. These records do not contain the original node graph. Start with the named inputs, then show a reconstructed graph only for a resolved program. Use **Specular scale** for the first edit.

Walk parent references for the effective variation (EntityBus). Use zero when absent. In Metro and Rush `meshvariationdb_win32`, entries 412 and 421 resolve to matching data at variation hash 0. Join each material by reference. Diffuse and Specular both use `LamppostBig_02_D`, Normal uses `LamppostBig_02_N`. Glass has no texture entries. The mesh's empty texture arrays would miss these bindings. Rebinding Diffuse alone differs from replacing the texture. MeshVariationManager caches by mesh and variation hash. Editing the later duplicate alone may have no effect.

**Grouped copy.** Metro object 75 (`c2113fdc`), member 176, refers directly to `95f9b266`. It reports 76 instances with empty transform, variation and shadow arrays. GroupMember derives the part from `PhysicsPartRange.First + instance × PhysicsPartCountPerInstance`, here `5069 + instance × 2`, and accounts for scale. Keep group, member, instance ordinal and part range. Do not deduplicate by mesh and rounded position as in `MeshManager.ts`. An empty transform list does not mean zero copies. Standalone physics has scales 1 and 1.25. Verify a matching collision shape before accepting a new scale.

ClientUtils requires a `ClientStaticModelEntity` for both `ApplyMaterialOverrides` and `StartDrawInspection`. This excludes the group and the breakable facade below. MeshModel clones the material set. SurfaceShaderInstance updates matching single vectors. A successful call does not prove a binding changed. Read back the selected binding before marking a preview applied.

## CivilianCar_03 has two ways to start an effect

Follow `levels/mp_001/mp_001` → `19aa86a0` → `layer4_buildings` → `21d06fd8-2d57-45d2-a85e-19a4202902bd`. The placement at (-44.643963, 74.02327, 127.73803) selects gray `f05f012d` and disables sun shadows. `layer17_roads` has a placement with neither change. Layer 4 has four copies and `layer20_streetprops` has 17. Move, variation and cast shadow belong to the placement.

The target `props/vehicles/civiliancar_03/civiliancar_03` contains `ObjectBlueprint 3384b6a4` → `StaticModelEntityData 19b26372`. The mesh is `0522eab2`. Physics `fa073dbf` resolves a scaled Havok asset `103bd506`. There are 39 physics part mappings, 22 part components, 54 health states, 42 event wires and 26 property wires. `PartLinks` connects components for support. Ordinary blueprint `LinkConnections` is empty. Preserve both arrays separately.

1. Map a collision hit with `PhysicsPartInfos[physicsIndex].PartComponentIndex` as in ClientStaticModelEntity. Parts 2 and 3 both select component 0 (`947aa7b5`). An absent index is not component 0. Open the component and only select a current state if the live state is known.
2. Keep `HealthStates` in authored order. Their `Health` values are 1000, 800, 400, 0. Their `PartIndex` values are 2, 2, 2, 3. The last state stops supporting neighbors. ServerPartComponent computes each threshold as `Health × 0.01 × material health`, with material health 100 as fallback. A hit can skip states. Show the stored percentage and material source. Read effective health from the simulation when possible.
3. For each state, show **Creates** from `HealthStateData.Objects` and **Triggers** from event connections. In state 1, `OnHealthState1` starts client smoke `42a22f21` and delay `7362c05b`. State 2 starts `1f1a05e0` and `c5c90e58`. Both delays run once and stop their effect after 15 seconds. `OnDestroyed` hides eight parts, starts sequence `92efce49`, fire `b18d2670` and the visible explosion reference `7ee879c5`. Preserve event realm and both signed event identifiers on each wire.
4. Final state `0d9f6af0` also lists the visible reference and `ExplosionEntityData c4e25f97`. No event wire targets the latter. ServerPartComponent and ServerHealthStateEntityManager create state objects for the applicable damage path, with an exception for `isAiDamage`. The explosion gets damage attribution. Show the gameplay center separately from the visual offset (0, 0.12234846, 1.2873704). Offer concentric overlays for inner radius 3, blast radius 7 and shockwave radius 15. Blast damage is 112 after a 0.1 second delay. Both occlusion-disable flags are set. ServerExplosionEntity consumes them.
5. The client sequence has six translation and rotation tracks sharing property 1090248419. They feed `TransformMultiplierEntityData c892611d` and 18 part transforms. Track `e39822d1` has six keys and empty `Times`. SequenceEntityRuntimeData reads the resource and `KeyStartIndex`. Preserve the authored resource suffix `92EFCE49-402B-4061-8594-CEC0DA2927D2_Movment`. Until the resource is available show **External keys**, disable curve edits and preserve it on save.

## Paris stairwell and storefront

In Metro, object 14 (`a9adeb50`) leads to `mp_subway/layer13_buildings_03`. Object 56 (`0126c6dd`, blueprint index 1603) is one of six uses of `ParisStairwell_02_Prefab_NonGroupable_Autogen`. Its child 0 (`58a2e7eb`) has local translation (0, 5.12, 0). It references `architecture/parisstairwell_01/parisstairwell_facade_02_destruction`. Select the outer placement in the level, the reference in prefab isolation, and the part in the destruction inspector. The audio volume moves with the parent.

**Rendering.** `BreakableModelEntityData b386193c` uses `CompositeMeshAsset 0fcf2931` with ten slots. MeshRenderer reads the subset's material index and tests a part mask for nonmoving parts. Keep the active level of detail, subset, material index and candidate parts separate. A mask can include several parts. Slots 0, 3, 5, 6 and 7 share a shader but have distinct records. Slot 4 (`e43565c0`) has `Color_1` (0.739, 0.752, 0.747, 0.747), two further colors and `DirtAmount` 0.4. Preserve the fourth component when changing red, green or blue. Variation entry `487f9ca3` supplies DirtDiffuse, MainDiffuse, MainNormal and RG_Mask1. Slot 9 is a valid record with no shader. Keep its index and show the default-shader fallback as a candidate. Only a draw can confirm use.

**Breaking.** One collision body backs twelve `BreakablePartComponentData` entries. They precede the destruction volume, edge model and controller, which declares 26 network identifiers. Controller lookup uses the ordinal among breakable components. Physics registration uses `PartIndex`. Here indices run 0 through 11 and blueprint indices 1 through 12. Preserve the order. Part 0 creates a facade effect and a wall cluster. Parts 0 through 4 can destroy nearby static objects. Part 5 is fixed. Parts 6 through 11 are fragile. ServerBreakablePartComponent reads `HealthPercentage` against material health and returns `Fragile` in `isInvulnerable`. The controller handles connected fragile pieces. A single health slider cannot model collapse. Check BreakableControllerComponent in the common components and ClientBreakablePartComponent on the client before enabling structural edits.

**Following a wire into the parent.** Nine facade event wires include individual outputs from parts 0 through 4 and shared `PartDestroyed` (-1911867759) from 0, 1, 3 and 4. Part 2 skips the shared output. In the parent, `58a2e7eb.PartDestroyed` decrements `FloatEntityData bb4cdae7` from 1 by 0.125 per event. `OnCollapse` (351212879) decrements `e0da2a00` from 0 by 1. The native controller fires the latter on the entity. Its absence from the descriptor does not invalidate the wire. `MathOp_Add 7ca856c0` feeds `SoundAreaEntityData 22892038.ProximityMultiplier`. The geometry link names `VolumeVectorShapeData 8e111829`. Proximity drives reverb and mixers. Trace across the prefab boundary and keep the breadcrumb. See the engine's state entities and SoundArea.

**The storefront counterexample.** Layer 13 object 59 (`753167cc`) opens the storefront audio prefab with a volume, sound area, reverb and mixers. The actual model is attached to group `c2113fdc`, member 0, through `MemberType 5a4e0500`. It has four copies, seven physics parts and six network identifiers per copy. Six final states create window shards despite `IsWindow` being false. Neither the name nor a count establishes which audio volume goes with which copy. Offer both paths independently.

## What the stairwell physics file actually contains

The installed base Metro facade uses the Havok building controller. Its twelve children have 22 undirected connections. Part 5 is the only fixed shape. The binary data lets us explain a break much more precisely than the component list alone.

### Read the native data

With Metro mounted as above, run this RimeREPL command in scratch.

```text
dump_resource architecture/parisstairwell_01/parisstairwell_facade_02_destruction_physics_0_win32 facade.bin
```

The checked file has 218808 bytes and SHA-256 digest `9d4a7564fb64df5a39903c4aca93343daceb9adc8ab2413ef745c77364de9d7e`. The following offsets locate this example only. Use resource ranges and section headers in a reader.

1. HavokPhysicsData selects the matching pointer layout. Here the 32-bit and 64-bit `hk_2010.2.0-r1` images start at 512 and 86032. The separate block at `0x2dea0` starts with two fixup lengths. Use the first table for 32-bit and skip its length for 64-bit. Local and global fixups identify pointer targets. Virtual fixups identify classes. A zero in the image before applying these tables does not establish a null pointer.
2. Follow the named containers `Breakable Bodies` and `Server Breakable Bodies`. Resolve the main body by its property set, as in HavokDestructionPhysicsData. The factory prefers the server main body for the simulation and falls back to the ordinary main body. The client also clones the ordinary main body for effects. HavokDestructionPhysicsManager replaces the controller by type. All the referenced controllers here resolve to `hkdBuildingController`. Its finishing constructor sets the type.
3. Starting at the body, read the compound's children. Keep child order, shape user data and component index separately. Every child here has user data equal to its index. Iterating all shapes by file position would include unrelated shapes. Read quality on each child. `QUALITY_FIXED` on 5 matches component `fb37636d`. All children store Full connectivity, which alone cannot identify neighbors.
4. Read the compound's `0xF0001010` connection list. Each connection holds two pivots, a separating normal, a contact area, both shape pointers and an optional contact details pointer. Resolve the endpoints to child user data as in BreakablePhysicsEntity. The engine copies this list when cloning the body.

Offsets relative to each image's data section let a reader check the path.

| Layout and body | Body | Compound | Controller | Connections |
| --- | --- | --- | --- | --- |
| 32-bit ordinary | `0xcbd0` | `0xce60` | `0x11340` | `0x10da0` |
| 32-bit server | `0x11790` | `0x117e0` | `0x12de0` | `0x12840` |
| 64-bit ordinary | `0xe940` | `0xecd0` | `0x14a40` | `0x14340` |
| 64-bit server | `0x14f20` | `0x14fc0` | `0x16d70` | `0x16670` |

All four lists give the same pairs. Each pair appears once below. Either endpoint can be selected.

```text
5–0   5–8   5–2   5–4   5–1   5–3   5–11
0–4   0–1   0–3
8–2   8–1
2–1   2–6   2–9   2–7   2–10  2–11
4–3
1–9   1–10  1–3
```

### What should happen if I break part 2?

Select `85463859`, blueprint index 3, physics part 2. Highlight its direct neighbors 1, 5 and 6 through 11. The following is a prediction from the data and code assuming an intact model. It has not been observed in a live simulation.

- **Lost support.** Remove 2 from the connection list for the prediction. Pieces 6 and 7 lose their only path to fixed piece 5. Pieces 8 and 11 still touch 5 directly. Pieces 9 and 10 can reach it through 1. The Havok building controller checks connected groups of remaining candidates and skips fixed groups when a split occurs. See hkdBuildingController.
- **Breaks with a neighbor.** The server receives a separate callback for a destroyed nonfragile part on the original body. With the destruction manager active, it queues destruction of direct fragile neighbors still enabled at that point. All pieces 6 through 11 are fragile. Pieces 8 and 11 can therefore break even when still supported. Show both reasons on a piece when relevant. Count each piece once. Callback ordering and enabled state affect the outcome.
- **Other effects.** Part 2 skips the shared audio event. Nearby damage is a separate spatial query over a bounding sphere. Explicit collapse checks `Collapsable` even on fixed parts. See ServerBreakableControllerComponent. An author asking to spare an adjacent prop needs the nearby damage control, not a connection edit.

A useful edit preview is to compare disabling fragile behavior on piece 8 with doing the same on 6. The first still has a direct connection to 5. The second still loses its only connection. A fragile flag affects all relevant neighbors. Show the scope before applying.

### What the editor can preserve

Keep the native fracture objects, debris clusters and part-spawned objects separate. Ordinary children 0 through 4 have individual fracture references and cluster index 0. Children 6 through 11 share Debris Fracture 5 and have no cluster index. Fixed child 5 has no fracture reference. Nonfixed server children share Debris Fracture 5. That name does not select external asset 5. External slot 0 refers to physics `19cf1f00` in partition `fbce2258`. Preserve shape keys as well. Child 2 starts at key 12 with 18 keys, while child 5 starts at 41 with 95 keys.

Rime's `RimeLib.Havok.Frostbite2_0/BreakableBuilder.cs` builds a new ordinary main body, uses a common fracture for nonfixed pieces, and derives pivots and normals from box centers with area 1. The sample stores 22 distinct contact areas, approximately 0.00425948 to 2.73966646. A fallback to the ordinary main body is valid for new assets. Regenerating this existing facade from endpoint pairs would discard authored data. For inspection, draw the actual connections on demand. Preserve the native resource unchanged for unrelated edits. Keep changes to geometry, fixed quality or topology unavailable until the writer can preserve or regenerate all required bodies, contacts, keys and layouts.

### Why the car needs different controls

The static car's `PartLinks` are a separate undirected graph. PartWalker follows links from destroyed parts into fragile neighbors, then checks reachability from live `IsSupported` roots. A reached state must have `CanSupportOtherParts` to carry support onward. The search repeats as more destroyable pieces become unsupported. The model's link list enables the walk and each endpoint holds its incident references. Change all three references together. Removing the last link disables the walk.

On `CivilianCar_03`, breaking 15 can break fragile 13 and 14 even though both connect to 0. Clearing the fragile flag on 13 changes its response to every neighbor. Removing link `88d0cb34` only disconnects 13 and 15, but also removes that path for support. Piece 6 instead depends on the path through 18 to 0. These cases support a shared **What changes** view with different editing controls for static and breakable models. This interaction remains a proposal.

## Preview, save and verification

MapEditor rc-1 `ext/Shared/Patches/Patches.lua` dispatches on partition load. `HealthStatePatcher.lua` changes `HealthStateData.health` to 10000000. `SequencePatcher.lua` empties property and custom sequence tracks. These changes apply to the static car's state data. The stairwell uses a different breakable type. Read the unmodified source from Rime and compare it with the editor instance. Never save a snapshot of the patched partition as the artist's asset.

- **Inspect** shows authored states, wires, render and collision evidence. State selection describes what can happen. It does not fire events.
- **Simulate** requires an isolated runtime with original state and tracks, synchronized damage and no effect on other level objects. An off-screen camera alone cannot isolate physics, triggers or sound. Disable damaging tests when that isolation is missing. **Reset** recreates the temporary model, parts, physics, delayed events, spawned objects, enabled branches, sequence time, audio and network state. Hide and isolate must never send Destroy.
- **Save** records the source revision, occurrence chain, field owner and typed before/after values as one undoable change. Keep appearance drafts separate from blueprint edits. For a private copy remap internal local references and connections consistently. Preserve external references that remain shared. Resolve incoming parent connections again. Block export for structural changes without corresponding mesh masks, physics indices, support links, controller counts, network mapping, destruction volumes, edges and lighting. `AssetFactory.lua` cannot add arbitrary explosion or part members through its recipe interface.
- **Build** reopens the emitted bundle from a clean mount and follows the same references. In an unpatched test session compare the intact and replacement entrances, both lamp part transitions, and glass bindings after a variation change. For the car test a skipped state, delayed smoke stop, gameplay radius and reset during the sequence. For the stairwell compare isolated breaks of 0 and 2, followed by collapse. Record the event source separately from secondary breaks. Check a second client and a late join. These runtime checks remain open.

## Design choices

For selection, the alternatives were the raw hit, the outer placement alone, or the placement with a path to the hit. Use the last. It preserves predictable transforms and lets the artist inspect the actual part. For destruction, the alternatives were firing world events, swapping visuals, or running an isolated simulation. Use inspection with optional visual comparison until isolated simulation works. Label it accordingly. For source data, the alternatives were live objects, a fixed export, or mounted assets compared with runtime state. Use mounted assets with a separate runtime view because MapEditor alters source values on load.
