# Verification log (what is measured, what is not)

Running notes for the real-time editing / prefab / component work, newest first. Every claim
names the instrument. "Server realm" means the RCON harness (`tools/e2e/server/`, no client);
"client e2e" means the CDP harness in the real client (`tools/e2e/*_e2e.py`).

Instance used: an isolated dedicated server (`vu-devenv`: `dev stage mapeditor`, unit
`vu-mapeditor-server`, ports 25201/47201/7949, `-unlisted`, MP_001 ConquestLarge0), staged from
this repo with `DEV_AUTO_ENTER_EDITOR` and `DEV_RCON_HARNESS` flipped on in the copy only.

## 2026-12-16 (later): vehicle parts -- a wing on the dirt bike flies it (server realm)

Instrument: `tools/e2e/server/server_vehicle_lift.py` on instance `mapeditor` (clean key),
XP5_001 ConquestLarge0 (`dev_boot.sh mapeditor --map "XP5_001 ConquestLarge0 1"`), no client. A
server-side bot (`mapeditor.vehicle drive`) holds full throttle on a fresh KLR650 spawned at
(560, 125, -205), sampled 4x/s; height is compared with the stock run at the same distance along
the runway (5 m bins), so terrain cancels. Raw runs: `debug/lift_run1.json`, `debug/lift_run2_aoa10.json`.

Parts used: the AH1Z stub wing (WingComponentData A24406C4, its WingPhysicsData copied on write
with `lift` overridden) and the AH1Z AIM-9 MeshComponentData, added to the KLR650 chassis.

What the engine did, every run (2 boots, 6 part edits, 10 drives, 10 vehicle deletes, 0 deaths):
- the server's respawned bike has a live ServerWingComponent and ServerMeshComponent built from
  the part containers (57+ entities vs 56 stock), and the vehicle is still networked;
- the chassis carries exactly the 2 parts after each edit (no stacking across versions);
- `clear` puts the stock chassis back: the stock control after 4 edits repeats the first stock
  run to 0.00 m in every bin.

Lift, height above the stock run (m), bins of 5 m from the start:

| run | top speed m/s | 25-60 m into the runway |
|---|---|---|
| wing, lift 18 (AH1Z value), 0 deg incidence | 17.9 | +0.00..+0.03 |
| wing, lift 4000, 0 deg | 18.1 | -0.23..+0.44 (pitching on bumps only) |
| wing, lift 18, baseAngleOfAttack 10 | 12.2 | +0.15..+0.85 |
| wing, lift 400, baseAngleOfAttack 10 | 11.8 | +2.07..+2.86 |
| wing, lift 4000, baseAngleOfAttack 10 | 12.9 | +2.15..+3.52, still climbing 0.3-0.4 m/s |

So a WingComponentData works on a MotorbikePhysics chassis -- no AeroDynamicPhysics needed. The
stub wing's LiftCoefficient curve is 0 between -0.75 and +0.75 deg angle of attack, and a bike on
level ground sits at ~0 deg, so without an incidence angle the wing gives lift * 0 whatever the
multiplier; with 10 deg it lifts the bike off the ground and its drag costs a third of the top
speed. 400 vs 4000 differ little: not explained yet (speed-limited by the wing's own drag is the
first guess, unmeasured).

Two defects found and fixed on the way: (1) `ReplaceInstance(old, new, true)` gives the new
container the OLD guid, so Apply's "is the current chassis ours" test (by guid) took our own clone
for stock; it now recognises our chassis by content (it carries a part this layer built). (2) the
bot stalled the editor's command queue (ServerTransactionManager: a bot is not a client).

Persistence (same day, `server_vehicle_parts_persist.py`, XP5_001, 12/12): parts set -> project
saved -> parts cleared -> `mapeditor.load` -> layer restored, chassis carries exactly the 2 parts,
a new bike builds ServerWingComponent + ServerMeshComponent -> full level reload
(`mapList.runNextRound`) -> the same three checks pass. A level reload passes with the apply inside
Partition:Loaded and with it left to Level:Loaded (`VEHICLE_PART_APPLY_AT_PARTITION_LOAD`, 1 boot
each). Side finding: deferring the harness's `mapeditor.load` to a self-unsubscribing
Engine:Update killed the server on the load (exit 0) on MP_001 and XP5_001 with NO parts, while
the nested form survived on both maps; the harness stays nested. One earlier XP5 load with parts
wedged the game thread (Lua waiting in a native call, `debug/threads-persist2`) before the
version-float fix; not reproduced in the one run since, not root-caused.

Not measured yet: a client (visuals, the client-side chassis swap, late join), collision. A MeshComponentData part has NO collision: it is a render
component; collision would need a Havok asset carrying the shape.

## 2026-12-16: the "prefab delete" death is a double free of an owned component -- root-caused, fixed

Instrument: server realm, `tools/e2e/server/bisect_runner.py` on instance `mapeditor` (its own
`mapeditor-dev.key`, MP_001), one cold boot per arm; results in `debug/mapeditor_clean.jsonl`.
Earlier runs on `mapeditor2` are VOID: its `dev-2.key` was live elsewhere, Zeus dropped the
server every ~3 s and it exited 0 even idle. Every death below was re-run on the clean key.

| arm (clean key) | result |
|---|---|
| idle 180 s | alive |
| stock OfficeDesk_01_prefab place/delete | 4/4 alive |
| asset [pallet, pallet] place/delete | 4/4 alive |
| stock OilBarrel_01 place/delete | DIED round 1 |
| asset [pallet, barrel] / asset [barrel] | DIED round 1 (both) |

So it was never about prefabs or assets: deleting a stock OilBarrel kills the server.
`DEV_DESTROY_TRACE` named its three entities, destroyed in this order: ServerPartComponent,
ServerBangerEntity, RandomDelayEntity; then `+seh` shows an execute fault at eip=0, a call
through a freed object. The barrel's BangerEntityData lists `Components: [PartComponentData,
RandomDelayEntityData]`. Bisect with `DEV_DESTROY_SKIP` (types Destroy leaves alone), stock barrel,
3 rounds each: skip RandomDelayEntity -> alive 3/3; skip ServerBangerEntity -> alive 3/3; skip
ServerPartComponent -> DIED round 1. Destroying the banger AND the RandomDelayEntity it carries is
the death: the banger's teardown frees its components, and the editor freed one a second time.
The desk survived only because its StaticModelEntity's sole component is a PartComponent, whose
double destroy happens not to fault.

Fix (GameObject:Destroy): an entity whose data guid is listed in the `components` of another
entity's data in the same object (GameEntityData/ComponentData `components`, recursively) is left
to its owner's teardown. This is the rule the 2026-12-09 runtime-added-component teardown already
measured, generalised from "components the editor added" to all components. Measured after the fix:
stock barrel 4/4 alive with the live RandomDelayEntity count back to its pre-place value every
round (15->16->15: the owner frees it, nothing leaks); desk 4/4; asset [pallet, barrel] 4/4.
Control in the same session: `DESTROY_OWNED_COMPONENTS=true` (the old behaviour) -> DIED round 1.
Not measured: the client realm (same code path; needs the client slot). ServerPartComponent is not
visible to `mapeditor.probe entities`, so its count was not checked.

## 2026-12-11: editor-authored assets (a new GameObject from nothing) -- first engine facts

Branch `create-features`, instance `mapeditor2` (ports 25202/47202/7950, own server key), server
realm only. What an asset is and why it is a recipe: `ext/Shared/Modules/AssetFactory.lua` header.

**Measured (one boot, RCON harness, `mapeditor.asset` + `mapeditor.probe`):**

| Step | Result |
|---|---|
| construct `SpatialPrefabBlueprint(Guid)` / `ReferenceObjectData(Guid)` / `VehicleSpawnReferenceObjectData(Guid)` from Lua | all construct; ROD defaults `isEvent/PropertyConnectionTarget = 3`, `castSunShadowEnable = true`, `indexInBlueprint = 65535`; `DatabasePartition` has no guid constructor |
| spawn an EMPTY built `SpatialPrefabBlueprint` (no members, in no partition) through the ordinary SpawnGameObjectCommand | entity bus returned; the editor makes a GameObject with 0 entities; delete of it: alive, 2 of 2 |
| spawn a built prefab whose members are two RODs to stock statics (LoadingPallet, OilBarrel at +2 m) | both children built (CustomChild, 2 and 3 entities: ServerStaticModelEntity/ServerPartComponent, RandomDelay/ServerBanger/ServerPartComponent) at the right offsets |
| **delete that instance** | **server died, 2 of 2 boots** (exit 0; `+seh`: execute fault at `eip = 0`) |
| control: spawn + delete a STOCK `SpatialPrefabBlueprint` with ROD children (OfficeDesk_01_prefab, StoreStack_01_DoubleStack01_Prefab) | alive, 2 of 2 |

So the engine accepts a Lua-built prefab and builds its children; what kills the realm is tearing
down children built from Lua-OWNED reference containers. `eip = 0` is the signature the
runtime-component work recorded for a double teardown. Leading hypothesis (NOT verified): the
engine releases the member ROD when the child's bus is destroyed and a Lua-constructed container
has no engine-side owner, so it is freed while still referenced. Arms queued
(`ME_CONFIG.ASSET_ANCHOR` = `partition` | `holder` | `descriptor`, `ASSET_MEMBER_INDEX` =
`none`, `DEV_DESTROY_TRACE`), scenario `tools/e2e/server/server_asset.py`; blocked
since 05:48 by the BF3 license failure that stops every vu.com boot on this box.

**Measured offline (no game):**
- `tools/e2e/server/asset_recipe_test.lua` (lua54): 27/27 -- `NameHash` equals Venice-EBX's resolved
  ids (Geometry 838548383, OnCaptured 2099208964, CaptureRadius 1043301209, AlternativeSpawnPoints
  -2001390482), derived member guids are deterministic with no collision in 20000 seeds, variants
  follow base changes, cycles through nesting are refused, edit ops.
- `tools/e2e/server/asset_bake_offline_test.py`: 9/9 -- an instance of an asset that nests another
  goes through `export_save.py` and LevelLoaderGen's override pass with the instance's ROD repointed
  at the baked asset, the asset registered, and the nested reference pointing at the nested asset's
  BAKED partition (without the export rewrite it named a partition no bundle has). Rime compile and
  an in-engine load of such a bake are NOT measured.
- Standalone browser editor (no game): the Assets window drives create / add component / add child
  by name / connect / reorder / variant + override + revert, 9/9 (headless Chromium against
  `pnpm serve`, emulator stand-in for AssetManager).

## 2026-12-11: vehicle-edit deaths -- the edit's DeepCopy walk dies under the Lua collector; fixed

**Cause:** the per-instance edit's `DataContainerExt:DeepCopy` dies when a Lua collection lands
inside it. The section below says those deaths needed a client, and this corrects it: they do
not. The fix pauses the collector for the walk (`m_WithCollectorPaused` in
`Util/DataContainerExt.lua`, used by `DeepCopy` and `DeepClone`). The code is Shared, so it covers
both realms.

**Bisect, server realm, no client** (RCON harness, a cold boot per row):

| Arm | Before | After the fix |
|---|---|---|
| BMP2 spawn + delete, 40 rounds (`server_clone_gc --no-edit`) | alive, 2 of 2 | -- |
| BMP2 spawn + gravity edit + delete, 40 rounds | 6 of 7 died: rounds 9, 9, 6, 11, 6 and one unlogged | alive, 40 rounds, 3 of 3 |
| LoadingPallet edit, 40 rounds | alive | -- |
| `probe deepcopy` of BMP2's edited path only (no spawn, edit, registration or client) | died after 12-53 copies, 4 of 4 | alive, 300 copies, 4 of 4 (3 copy, 1 copy+SetField) |
| the same, collector stopped for the copy (`nogc`) | alive, 300 copies, 2 of 2 | -- |
| vu-devenv's port of the walk, run in MapEditor's process | died after 3 copies, 2 of 2 | -- |
| the same with the ShellPool unmounted (no ShellManifest) | died after 119, 16 and 34 copies | -- |

The earlier "no client survives" evidence was at most 12 rounds of RCON traffic. That is below the
round at which most edit loops die, so it never showed that a client was needed.

Every death has one of two signatures:
- exit 8, "Your game has run out of memory": a 0x8d39bd12-byte Lua allocation, the same value
  every time;
- exit 0: ASCII execute faults.

gdb on the dying server puts the allocation in `_deepCopyFields`, at the read of a Blueprint
field after `AlwaysCreateEntityBusServer`, under `GameObject:SetOverrides`.

**Standalone (vu-devenv `repros/clone-alias`, the only mod, no client):**
- A faithful port of the walk survives 300 copies with the default collector.
- It dies on copy 1 once the collector is made busy (`collectgarbage('incremental', 10, 1000, 0)`
  plus heap ballast, roughly MapEditor's state). It dies after 4 copies in 2 of 2 boots when it
  walks the STOCK blueprint with nothing cloned at all.
- The walk survives that collector when it skips arrays, or skips struct recursion on the stock
  walk.
- These survive a busy collector:
  - a full GC between operations;
  - dropping a clone's owner;
  - dropping an array object;
  - bare connection-array indexing.

So this is a collection landing inside a reflective EBX walk, which is a VEXT-level hazard and
not MapEditor data. `Clone()` does not alias arrays (`cloneal.check`), and the child-clone
lifetime is not the cause (`pin=1` still dies). The REPRO.md there is the VU report candidate.
The exact native call inside the walk is not isolated yet.

**The inspector's walk needed the same guard.** With only DeepCopy/DeepClone paused, the
client-joined soak survived three arms but one `v:bmp2:edit+sel+dup` boot still died in cycle 1
(exit 8, the same allocation):

| Arm | Result |
|---|---|
| `v:bmp2:edit+sel+dup` | 33 cycles |
| `v:bmp2:edit` | 58 cycles |
| `v:lav25:edit+sel+dup` | 33 cycles |
| `v:bmp2:edit+sel+dup` | **died in cycle 1** |

Selecting the object makes the server serialize its partition for the inspector. That is
PartitionSerializer, the other reflective EBX walk. Its entry points now run under the same pause
(`WithLuaCollectorPaused`):
- `SerializePartition`;
- `SerializeCloneSubtree`;
- `SerializeOverlayPartition`;
- `_SerializeInstanceFallback`;
- `_ServeRequest`.

**Client-joined soak** (`soak_e2e --arms v:<vehicle>:<flags>`: spawn an object, optionally edit,
select and duplicate it, then delete all; 8 min per arm, a cold boot each):

| Arm | Before (2026-12-10/11) | After both guards |
|---|---|---|
| `v:bmp2:edit+sel+dup` | died at cycle 1 (exit 8); earlier vehdup runs died at cycles 6-20 | alive, 3 of 3 (33, 33, 31 cycles) |
| `v:bmp2:edit` | died at cycle 20, 2 of 2 (exit 5, exit 0) | alive, 58 cycles (DeepCopy guard only) |
| `v:bmp2:edit+sel` | died at cycle 14 | -- |
| `v:bmp2:sel+dup` (unedited) | died at cycle 1 once (exit 8), survived 38 once | alive, 38 cycles |
| `v:lav25:edit+sel+dup` | died at cycle 9 (exit 8) | alive, 33 cycles (DeepCopy guard only) |
| `v:bmp2:` / `v:bmp2:sel` / `v:pallet:edit+sel+dup` | alive, 78 / 58 / 33 cycles | -- |

**Full suite on 94549305** (one boot with client, `final_suite.sh`, 05:22-05:44):
- **Passed, 26 scripts:**
  - client realm: mapeditor 8/8, client_component --vehicle 48/48 (stock remove included),
    client_prefab 32/32, duplicate_crash, hierarchy, reference_edit, bulk_edit 40/40,
    inspector_chips, inspector_order, inspector_sweep 40 blueprints, delete_clean, no_leak,
    gravity, apply_twice, apply_from_new, apply_sweep;
  - server realm: S_stress 36, S_component 41, S_prefab 23, S_apply 19, S_revert 20,
    S_vehdup 11, S_clone_gc 36.
- **live_edit:** FAIL, by design, as before (no live view for vehicles).
- **blueprint_layer:** FAIL in its new cleanup check only; the three layer checks passed. Undoing
  an apply restored the value but left the value key on the blueprint layer, so the inspector kept
  showing a blueprint override for a stock value. Fixed in GameObjectManager:
  - apply records `layerBefore`;
  - undo puts the layer back and republishes it.
  **The fix is NOT yet measured**: blueprint_layer could not be re-run (see below).
- **The CLIENT was gone after S_revert,** with the server alive. S_revert is the server-realm run
  that removes a STOCK component and reverts it. This matches the earlier stock-remove client death
  (client_component re-run, 2026-12-10). The collector pause does not cover it, so it is **still
  open**. There was no client minidump.
- **The client restart that followed came up at the VU login screen** (signed out). Following
  the rules, the run stopped there: no login was attempted. The client_component x3 repro and
  light_shot did not run. S_vehdup and S_clone_gc ran server-realm with no client.

**Blocked since 05:48 (not a MapEditor problem).** Every vu.com launch on the box, servers and
client alike, stalls before "Server Instance directory". BF3's EA license check fails with
"Mismatched machine hash in license / License Failure 3" (`gl_log_*.log` in the prefix's
`ProgramData/EA Logs`). It needs re-activation through the owner's EA account. These are queued
and not yet measured:
- blueprint_layer, for the undo-layer fix;
- client_component x3 on one boot;
- light_shot with the deploy probe;
- capturing the stock-remove client death (S_revert repeatedly with gdb on the client:
  `/tmp/me-client/step2.sh`);
- the long soak;
- more cold boots for vu-devenv `repros/clone-alias`.

**Which earlier deaths were not MapEditor's (shared wineserver).** The MapEditor server and the RM
bot server share one Wine prefix, so they share one wineserver. Until 2026-12-11 ~05:25, that
wineserver lived in the cgroup of whichever unit started first. Stopping that unit killed the other
server too. It is fixed in vu-devenv: a persistent `vu-wineserver` unit, which `dev server boot`
starts before every server.

I matched each death against `journalctl --user -u rm-vu-server` stop and exit times:
- **2026-12-11 00:00-04:28:** RM was down from 23:02 to 04:28. None of these deaths can be this
  kill: the client bisect (including the exit-0 deaths at cycle 20), the server-only edit loops,
  the `probe deepcopy` arms and the standalone repro.
- **The 04:35 death (cycle 1) after the DeepCopy guard:** exit 8 with the OOM line, and no RM
  stop near it. MapEditor's.
- **2026-12-10 soak deaths (18:00-21:46):** each has a per-line timestamp. No RM stop or exit
  falls within the detection window (about 15 s) before any of them, so they are MapEditor's.
  The kill ran the other way at least twice: RM exited 34 s after soak4b's death and stopped 45 s
  after soakA's, which fits the dead unit's cleanup taking the shared wineserver with it.
- **2026-12-10 afternoon deaths (duplicate_crash, v_selcmd*, client_component; 15:39-17:00):**
  these are timed only by log mtime. `v_selcmd_noboxes` (16:11) came 2 min after an RM stop
  (16:08:54) and **may** be the cross-unit kill. The others have no RM stop nearby.

## 2026-12-11: the LinearTransform attribution WITHDRAWN; standalone repro does not reproduce

The section below ("2026-12-10 (evening)") says reading a LinearTransform value from Lua corrupts the
server heap. **That attribution is withdrawn.**

**The standalone repro survived every arm.** vu-devenv `repros/lt-heap` is a one-file mod, the only mod
on its instance, on MP_001. It reads the stock Vehicles/BMP2/BMP2 partition's fields every frame (or
from RCON callbacks), discards them and runs a full Lua GC. Arms covered:
- the 238 LinearTransform fields, read bare and down to x/y/z;
- every field of every instance, including re-casting every round;
- a full serializer with json.encode;
- the Partition:Loaded handle MapEditor caches;
- a Float32 / all-but-transform control for each.

Results:
- Every arm survived 240-300 s cold-boot runs (2900-9000 rounds each), standalone.
- Co-loaded with MapEditor, it also survived.
- On that co-loaded instance, MapEditor's own `probe serpart` loop with `SERIALIZE_TRANSFORMS = true` --
  the loop that died at round 1 on 2026-12-10 -- survived 30/30 rounds, twice.
- The deaths that motivated the claim were 1-3 samples. Deaths also continued with transforms unread
  (`soak_e2e --arms vehdup`: cycle 20 with the read, cycle 9 with Vec2/3/4 unread as well).

**Changes this round:**
- `SERIALIZE_TRANSFORMS` is back to true (the inspector shows transforms again). The knob and
  `DEV_SER_SKIP_TYPES` remain for measurement.
- `LIVE_BOX_MEASURE = false` stays. It avoids live entity reads from a NetEvent-driven path that an
  older comment already blamed for an exit-8, but its benefit is unmeasured (vehdup soak: cycle 6
  before, 16 after; one sample each).
- `_IsRuntimeDc` by identity stays. It is a correctness fix: the overlay of a BMP2 edit is 4 instances,
  not the whole stock graph.

**Still open (CLOSED above, "vehicle-edit deaths"; the next sentence was wrong):** the server
deaths themselves: OOM 0x8d39bd12 from a Lua allocation, and exit 0 with ASCII execute faults in
the minidumps. They are reproducible only with a client joined. The traffic
that kills fastest is an edited BMP2 being selected and duplicated (`soak_e2e --arms vehdup`: cycles
6-20). The same edit/duplicate/delete traffic over RCON with no client survives 12 rounds.

## 2026-12-10 (evening): the two unexplained server deaths, the UI gaps, runtime lights

### 1. The deaths: one cause found and removed from two paths; a residual rate remains

The client-realm section below left two deaths unexplained: an allocation of 0x8d3a0000 bytes ("Your game
has run out of memory", exit 8) and silent exits with code 0.

**Making it reproducible.** `tools/e2e/soak_e2e.py` (new) loops the traffic that came before them --
inspector selections, an edited BMP2 selected, duplicated and deleted, a component add/revert on a static,
a prefab placement -- with a timestamped line per action. With the client joined, the build of the
afternoon died in cycle 1-5, every run.

**Finding the caller.** I attached `winedbg --gdb` to the mapeditor server only (the bot server shares the
prefix and was not touched). gdb Python breakpoints, which never stop the process:
- `NtAllocateVirtualMemory`, firing only for requests over 1 GiB;
- `NtTerminateProcess`.

Each dumps registers, the module-resolved native stack and the Lua stack. The Lua stack comes from a
walker over the Lua 5.4.2 `lua_State`/`CallInfo` of VU's lua.dll (source:line and string locals). The
scripts live outside this repo; this paragraph is the recipe.
- The 2.3 GB request is a Lua allocation of 0x8d39bd12 bytes: lua.dll -> veniceext -> vu-core -> vu.com's
  heap. It comes from `DataContainerExt.lua:223` (reading an array field of a fresh VehicleBlueprint clone)
  in `GameObject:SetOverrides`, i.e. an array length read out of corrupted memory. That is a symptom.
- Without any client: serialize the stock Vehicles/BMP2/BMP2 partition, run a full Lua GC
  (`mapeditor.probe gc`, new), repeat. The server dies at round 1-3 in every run, with either signature.
  `ME_CONFIG.DEV_SER_TRACE` (new: one log line before each serializer field read) puts the last read on
  component `transform` fields.

**The cause, by elimination.** Same loop on one boot each, `mapeditor.probe serpart` (new), 20 rounds:

| Variant | Result |
|---|---|
| LinearTransform fields NOT read | 20/20 alive (also with json.encode: 20/20) |
| LinearTransform fields read (`ME_CONFIG.SERIALIZE_TRANSFORMS = true`) | dead at round 1 |
| read the field, touch nothing else | dead at round 1 |
| read it and keep the wrapper alive forever | 8/8 once, then dead at round 1 (with deletes) |

**Reading a LinearTransform value from Lua corrupts the server's native heap.** This is a VEXT binding
issue. The damage surfaces at whatever next touches the heap: a DeepCopy, a spawn, an exit. That is why
the deaths moved around. The PartitionSerializer queue added this afternoon only changed their timing; its
comment is corrected.

**Changes.**
- `PartitionSerializer:_SerializeFields` no longer reads LinearTransform fields (or arrays of them). They
  are sent as `$unread`, and the WebUI shows "not read" instead of failing the partition (`Field.parseValue`,
  `Property.vue`). `_ValuesDiffer` skips them too, so a transform edit on a component is not seen as dirty
  by the overlay. `ME_CONFIG.SERIALIZE_TRANSFORMS = true` re-enables the read for measurement;
  `DEV_SER_SKIP_TYPES` adds more types to the skip list for bisecting.
- `GameObjectManager:ReplicateSpatialEntities` no longer re-measures a selected object's live entities
  (`LIVE_BOX_MEASURE = false`). That re-measure read `transform`/`aabbTransform` several times a second
  while a vehicle was selected. Outlines now use the box captured at spawn.
- The overlay serializer (project save, `mapeditor.serialize` of an edited object) walked an edited
  BMP2's entire stock graph, down into SoundGraphData. `_IsRuntimeDc` treated a zero partition guid as
  "runtime", but VEXT reports that for every container reached through another one. It now decides by
  identity: `DataContainerExt:ShallowCopy` records clone guids, plus EBXManager's added components; sound
  and voice types are never read. The overlay of a BMP2 gravity edit is now 4 instances. Edit + serialize
  the clone + delete + GC: dead at round 0-5 before, 10/10 rounds after.

**Soak results after the changes (one run each, so the numbers are indicative only):**

| Arms (`--arms`) | Before | After |
|---|---|---|
| all four | died in cycle 1-5 (many runs) | died in cycle 8 (exit 0) |
| inspect only | -- | died in cycle 131 (about 520 selections, OOM) |
| comp,prefab | -- | 12 min, 41 cycles, alive |
| vehdup only | died in cycle 6 (exit 0, before `LIVE_BOX_MEASURE`) | died in cycle 16 (exit 0) |

Server only, no client:
- edit + duplicate + delete of a BMP2: 12 rounds alive;
- 24 vehicle spawn/deletes: alive;
- stock serialize after 3 vehicle deletes: 8/8 alive.

**Still open: a residual death rate in the client realm**, highest with an edited vehicle selected. The
full suite below also lost the server once (exit 0, during `server_component` after about 16 minutes of
mixed traffic on one boot). Candidates, unmeasured:
- the other math types the serializer still reads (Vec2/3/4: `DEV_SER_SKIP_TYPES=Vec2,Vec3,Vec4` is
  the next A/B);
- the LinearTransform reads on live entities that remain in the create hook (`SpatialEntity.transform`,
  `aabbTransform` for every spawned entity) and in `NativeViewport` on the client.

### 2. UI gaps

- **No component add/remove on a vehicle.** `ArrayProperty.networked` (from the inspected partition's
  primary type, or the selection's blueprint) hides the Add and Remove buttons and says why.
  `client_component_e2e.py --vehicle` now checks this in the rendered inspector: the static offers
  Add (`addBtn: true`), the BMP2 does not (`networked: true, addBtn: false`). 48/48.
- **After an Apply sent as a bare command, the WebUI shows the applied state.** Two defects:
  - `GameObjectTransferData` dropped the `replaceOverrides` flag that Apply's echo carries, so the
    WebUI merged an empty set;
  - for a vehicle no echo reached the WebUI at all, because the client's own Apply has nothing to apply.

  The server now broadcasts `MapEditor:InstanceOverrides` (the applier's remaining set) after every
  Apply. The client adopts it and the WebUI replaces the personal set. `blueprint_layer_e2e.py` now also
  asserts `personal == 0` on the applier: it FAILED on the build without these two fixes (personal 1)
  -- result after them in the table below.

### 3. Runtime lights: not verified visually

`tools/e2e/light_shot_e2e.py` (new) adds a saturated PointLight/SpotLight to a framed pallet and compares
screenshots. The client did build the entities (`PointLightEntity` / `SpotLightEntity` in its entity list).
But the screenshots show BF3's native DEPLOY screen covering the world. The harness enters the editor
without spawning a soldier, and the deploy screen is native UI that CDP cannot click. The colour deltas
(0.9 / -0.2) therefore measure nothing. Whether a runtime light lights anything is still unknown. It needs
a deployed soldier (by hand, or a server-side spawn the harness does not have yet).

### 4. Full suites on the final build

Two runs on the final build: a full sequence on one boot (21:01-21:23), then a fresh boot for the gravity
family and the scripts touched by the last fixes (21:26-21:34).

| Script | Result |
|---|---|
| `mapeditor_e2e.py` | 8/8 (twice) |
| `client_component_e2e.py --vehicle` | 48/48 (incl. the two inspector checks); the re-run lost the CLIENT at "remove a stock component" on the static (27 steps, 2 failed) -- that step had passed 4 times before |
| `blueprint_layer_e2e.py` | FAIL before the InstanceOverrides/flag fix (personal 1), PASS after (personal 0, layer on both) |
| `client_prefab_e2e.py` | 32/32 |
| `duplicate_crash_e2e.py` | SURVIVED (BMP2 count 3 -> 4) |
| `hierarchy`, `reference_edit`, `bulk_edit` (40/40), `inspector_order` | PASS |
| `inspector_chips` | PASS (4/5 chips resolved, one expands) |
| `inspector_sweep` | 40/40, no drops, no errors |
| `delete_crash --arm clean` | SURVIVED |
| `no_leak`, `gravity`, `apply_twice`, `apply_from_new` | PASS on a fresh boot. FAIL / SETUP when run after `blueprint_layer` in the same session: that script applies gravity -4 to the BMP2 blueprint and leaves it applied, so later spawns rise. A test-order dependency, not a product failure |
| `apply_sweep` | 10/10 |
| `live_edit` | FAIL, by design (no live view for vehicles) |
| `server_stress --rounds 2` | 36/36 |
| `server_component --rounds 2` | 41/41 on the fresh boot. On the long boot the SERVER DIED during it (exit 0) after about 16 minutes of mixed client traffic -- the residual death above |
| `server_prefab` 23/23, `server_apply` 19/19, `server_component_revert` 20/20, `server_vehicle_duplicate --arm layer --same-spot` 11/11, `server_clone_gc --rounds 6 --serialize` 36/36 | PASS |

The exit-0 deaths do leave minidumps in the shared prefix (`AppData/Local/VeniceUnleashed/dumps`, one per
server death today, 20:18 / 20:28 / 20:52 / 21:17). Exception records:
- execute access violations at addresses that are ASCII text (0x32313039 "9012", 0x61656c63 "clea",
  0x65646e69 "inde");
- twice at `veniceext.dll+0x78182b0` (execute, i.e. a corrupted function pointer).

These are corrupted function pointers, overwritten with string bytes -- the same heap corruption, seen
from the other end.

## 2026-12-10: client realm -- the real game client, end to end

First measurement of the client realm on this branch (the VU login had expired; it is signed in again and the
Wine registry keeps it). Same isolated instance as below, a real client joined with `-dwebui` (`dev client play
--instance mapeditor`), scripts driven over CDP from `tools/e2e/`. Many cold boots: every realm death was
reproduced, bisected and re-run after its fix. Server log: the instance's `logs/server.log`; there is no client
log on this box (`powos mods vu play` drops `-debuglog`), so a client death is "vu.exe gone / CDP refused".

### Results per script (last run on the final build unless noted)

| Script | Result |
|---|---|
| `mapeditor_e2e.py` (smoke) | 8/8, three runs (first boot, after the fixes, final build) |
| `hierarchy_e2e.py` | PASS (81 top-level nodes, 3261 descendants, depth 6) |
| `reference_edit_e2e.py` | PASS (reassigned, shared blueprint intact) |
| `bulk_edit_e2e.py` | 40/40 edits recorded |
| `inspector_chips_e2e.py` | 4/4 chips resolved and expand |
| `inspector_order_e2e.py` | PASS (16 instances, inheritance order, nothing lost) |
| `inspector_sweep_e2e.py` | 40/40, then (after the serializer change) 40, 40, 60 and 20: zero drops, zero errors |
| `duplicate_crash_e2e.py` | was a VACUOUS pass; once fixed it killed the server 4/4; after the fix SURVIVED 4/4 |
| `delete_crash_e2e.py --arm clean` | SURVIVED (script did not start before: `fresh_guid` not imported) |
| `delete_crash_e2e.py --arm edited` | not run: needs the `RawWrite` probe removed in 7df13798 |
| `field_safety_e2e.py` | not run: same `RawWrite` dependency |
| `blueprint_layer_e2e.py` | FAIL on the first boot, PASS after the fix (2 runs) |
| `apply_sweep_e2e.py` | 10/10 fields applied, both realms alive |
| `no_leak_e2e.py` | PASS (the unapplied edit stayed on its instance: B fell -9.13 m) |
| `gravity_e2e.py` | PASS (edit moves nothing, apply -> fresh spawn rises, undo -> next does not) |
| `apply_twice_e2e.py` | PASS (+2.83 m, then -5.30 m) |
| `apply_from_new_e2e.py` | PASS |
| `live_edit_e2e.py` | FAIL by design: a standing vehicle never shows an edit (peak +0.00 m); VehiclePreview gives networked blueprints no live view and LIVE_RESPAWN is gone |
| `client_component_e2e.py --vehicle` (new) | 46/46 |
| `client_prefab_e2e.py` (new) | 32/32 |

The gravity family (`gravity`, `apply_twice`, `apply_from_new`, `live_edit`) read positions through a
client->server `ProbePositions` NetEvent that 7df13798 removed, so every one of them silently measured
nothing. They now ask the RCON harness (`mapeditor.probe positions <name>`, new; `tools/e2e/server_positions.py`).

### Crashes found, cause, fix

1. **Duplicate of an edited vehicle killed the dedicated server** ("Your game has run out of memory", exit 8;
   `WINEDEBUG=+seh`: `allocate_virtual_memory` of 0x8d3a0000 bytes). Hidden until now because the script's
   selection called a method that does not exist (`selectionGroup.selectGameObject`), so nothing was
   duplicated and the run "survived". Bisect, one variable at a time: the identical spawn command sent from
   the WebUI without a selection survived (2/2), selecting the edited source then spawning died (3/3),
   waiting 4 s between them survived, dropping the inspector's partition request survived, throttling its
   reply to one chunk a tick still died, and the same serialization from an RCON handler back to back with
   the same spawn survived (server only, 2/2). So: serving `MapEditor:RequestPartitionData` INSIDE the
   NetEvent handler, in the same moment as the copy's DeepClone + spawn. Fix:
   `PartitionSerializer:OnRequestPartitionData` only queues; `OnEngineUpdate` serves one request a tick.
   After: `duplicate_crash` 4/4, select-then-spawn 1/1, inspector sweeps unaffected.
2. **Spawning a static that carries overrides killed the CLIENT** (vu.exe gone) within 1-3 spawns: the
   prefab placement with an edited member, or a Duplicate/Paste of an edited object. Bisected with batch
   spawns over RCON while the client watched: plain pallets 6/6 alive; the SAME edit sent after the spawn
   had settled 5/5 alive; a pallet spawned WITH the override died in round 0-2 (4 runs); vehicles not
   needed. The pending-overrides pump applied the overrides one frame after the spawn, i.e. the just-built
   entities were torn down ~0.2 s after creation (clone + debounced respawn). Fix:
   `ME_CONFIG.SPAWN_OVERRIDES_SETTLE = 1.0`: a fresh spawn's overrides wait that long
   (`GameObjectManager:OnPendingOverridesPump`). After: the same batch 6/6 alive, `client_prefab` 32/32 twice
   with a vehicle member (it had died on Place and on Revert before).
3. **Component add on a vehicle, then Duplicate, exited the server silently** (exit 0). The add never built
   anything on either realm (server entity count 184 -> 184, nothing on the client: a networked entity
   cannot be built from runtime data, docs/bake-pipeline.md section 11), but the op was recorded and travelled
   with the copy. Fix: `GameObject:SetOverrides` refuses add/remove on a networked blueprint (logged error,
   nothing recorded; a structural revert is still let through). `client_component --vehicle` now asserts the
   refusal, then duplicates and deletes with both realms alive.

### Bugs found, not crashes

- **Applied (blueprint-layer) overrides never reached live instances in the WebUI** -- the open "delivery
  half" of 6469deca. The client stored the layer but only a NEW spawn's transfer data carried it. Fix: the
  client forwards each `MapEditor:BlueprintOverrides` to the WebUI (`VEXT.SetBlueprintOverrides`), which
  updates every live instance of that blueprint. `blueprint_layer_e2e` FAIL -> PASS.
- **A duplicated vehicle carried every override twice** (`object.components#add:K` and
  `.object.components#add:K`): the WebUI keys its map without the leading dot, the ext with it, and a spawn
  adopted the WebUI's map verbatim. Fix: `GameObject.CanonicalOverrides` re-keys a spawn's (and an injected
  object's) overrides by the canonical path.
- **Saving a selection as a prefab tagged the source objects on the server only**, so the WebUI never offered
  Update/Revert on them. Fix: `MapEditorClient:PrefabTags` broadcast on Save, adopted by the client and the
  WebUI (`VEXT.SetPrefabTags`); the Prefabs window re-reads the selection when the list arrives.
  `client_prefab` 31/32 -> 32/32.

### Server realm after these changes (client joined throughout)

| Scenario | Steps | Failed |
|---|---|---|
| `server_stress.py --rounds 2` | 36 | 0 |
| `server_component.py --rounds 2` | 41 | 0 |
| `server_prefab.py` | 23 | 0 |
| `server_apply.py --rounds 1` | 19 | 0 |
| `server_component_revert.py` | 20 | 0 |
| `server_vehicle_duplicate.py --arm layer --same-spot` (new) | 11 | 0 |

`server_vehicle_duplicate.py` was written for the bisect of crash 1: with no client, plain / layer /
same-spot / serialize-stock-then-duplicate arms all survive (so that crash needs a joined client).

### Still not verified / open

- **The 0x8d3a0000 out-of-memory is not closed.** Crash 1's fix removed one trigger, but the same allocation
  (same size, same message) ended one `server_component.py --rounds 1` run with a client joined (17:49, on a
  `WINEDEBUG=+seh` boot late in a long session: structural remove + clone respawn, no partition request in
  flight). The re-run on a fresh boot with the client joined passed 41/41. Engine-side, unattributed; the
  `+seh` trace shows only the failed allocation, no preceding exception.

- **Silent server exits (exit 0, no error line)**: four on this day, 5-11 min after boot, during
  inspector/serializer traffic or a vehicle duplicate (16:31, 16:44, 17:00, 17:38). Not reproduced on demand:
  the inspector sweep re-run 4 times (40/40/60/20 selections) stayed up, and a `+seh` boot showed zero
  Lua longjmp unwinds (`code=80000026`) across a 20-blueprint sweep, so it is not the error-flood pattern
  of the RM server. Unattributed; the next one should be caught on a `WINEDEBUG=+seh` boot.
- A standing vehicle does not show a per-instance edit (by design today, `live_edit_e2e` FAIL).
- `delete_crash --arm edited` and `field_safety` need a raw-write path that no longer exists.
- The inspector still OFFERS "Add component" on a vehicle; the ext refuses it (logged). The WebUI should
  hide it for networked blueprints.
- The WebUI keeps a personal override shown on the applier after an Apply sent as a bare command (the
  inspector's own Apply clears it locally); the server has it as `{}`.
- Lights added at runtime are built on the client (SpotLight/PointLight entities appear in the client's
  transfer data) but whether they LIGHT anything was not looked at (no screenshot verdict taken).

## 2026-12-10: full server-realm regression on the current build (da61721c)

One boot of `vu-mapeditor-server` (MP_001 ConquestLarge0, RCON harness), the bot server running alongside on its
own ports, every scenario in sequence, the unit's invocation id unchanged from first to last (no death):

| Scenario | Steps | Failed |
|---|---|---|
| `server_stress.py --rounds 3` (statics and vehicles: spawn, move, per-instance edit, duplicate, delete) | 53 | 0 |
| `server_apply.py --rounds 2` (edit, Apply to Blueprint, spawn after apply, Revert) | 36 | 0 |
| `server_component.py --rounds 2` (runtime component add/remove) | 41 | 0 |
| `server_prefab.py` (editor prefabs) | 23 | 0 |
| `server_apply_orig.py --rounds 6` (the sequence that crashed before the pin fix) | 84 | 0 |
| `server_component_bake.py` (layered blueprint in the bake) | 30 | 0 |
| `server_component_revert.py` | 20 | 0 |
| `server_disable_guard.py` (Disable/Stop on stock logic entities) | 45 | 0 |
| `server_topfield.py --field exitAllowed --rounds 3` (top-level vehicle field per instance) | 18 | 0 |

350 steps, 0 failed; custom objects and clones back to 0 after each. Still not verified: the client realm (the VU
client login has expired; no client e2e ran).

## 2026-12-09 (latest): the layer in the bake, on join, and Revert giving the level its objects back

Three items the previous section left open, in its order. Dedicated server `vu-mapeditor-server`, one boot
for everything below (`tools/e2e/server/server_component_bake.py`, new, then the two regressions).

### 1. Bake of a layered blueprint -- the overlay rows were missing

The bake path for a project is host-side, not in `ext/Server`: `tools/export_save.py` reads `mod.db` into
the JSON LevelLoaderGen consumes, `~/Projects/LevelLoaderGen/ebx_json.py::build_override_partitions` turns
the save's per-instance overlay rows (`project_ebx`, keyed by object guid) into override partitions, and
`tools/bake_run.sh` builds the superbundle with the Rime shim. `project_blueprint_layer` is read by the
EDITOR on load only; nothing in the bake reads it. So what has to hold is that every instance of a layered
blueprint has an overlay row carrying the added member.

It did not. `ProjectManager:SaveClonedBlueprints` wrote a row only for instances with overrides of their
own, and after Apply the applier's overrides are EMPTY (Apply moved them onto the layer) and the level's own
instances never had any -- the previous section's "the layer reaches the bake through each instance's
overlay row" was wrong. Control, from the database: the previous section's own save (`layer-171A0000`,
project 64, saved with the old code after the same Apply) has **0** `project_ebx` rows and 1 layer row.
Fix: a row is written when the instance has overrides OR its blueprint's layer has structural ops
(`BlueprintHasLayer`). `export_save.py` additionally carries the layer table as a `blueprintLayer`
section (self-describing input; the generator does not need it).

**Measured (`server_component_bake.py`): 30/30, alive.** Spawn A (2 entities) -> add CompareBool + Bool ->
Apply (instance overrides `{}`, layer carries both, 4 entities) -> the level's two LoadingPallets are
converted (`probe replaced` lists both; each has 4 entities, no overrides, a clone) -> save -> `export_save.py`
on the instance's `mod.db`: **3 ebx rows** (A and both converted instances), each partition naming both
component types; `blueprintLayer` carries the two paths; A and the converted instances are saved objects ->
LevelLoaderGen's `build_override_partitions` on that export: an override partition for A
(`CustomLevels/MP_001/<a>`) and for each converted instance, A's still naming both types. Not measured:
building the superbundle and loading the generated mod in a realm (stage 2/3 of the bake pipeline; stage 3
needs a client).

### 2. Late join: the layer is sent in the ClientReady handshake

`ServerTransactionManager:OnClientReady` is where a joining client gets its initial state
(`ServerGameObjectManager:ClientReady`, then `SyncClient(player, 0)`). It now calls
`GameObjectManager:SendBlueprintLayerTo(player)` in between: one `MapEditor:BlueprintOverrides` payload per
blueprint with a non-empty layer (`BlueprintLayerForJoin`, the same shape the broadcast sends, so the
client's existing `OnBlueprintOverrides` adopts it), BEFORE the sync replays the commands that spawn the
instances. One log line per join (`BlueprintLayer: sent the layer of N blueprint(s) to <name> on join`).

Server-side proof only (no client in this loop): `mapeditor.probe joinlayer` reports what the join path would
send now -- in the scenario above, 1 blueprint, the two `#add:` paths, 532 bytes, `players = {}`.
`probe joinlayer send <playerName>` performs the send to a connected player through the same function.
Whether the client builds its instances with it is unmeasured (the client's `SetOverrides` is the same code).

### 3. Revert gives a converted vanilla instance back to the level

Apply rebuilds every instance of the blueprint, the level's own included: `ReinstantiateFromClone` marks the
vanilla object deleted (entities disabled, never destroyed) and the clone respawn takes its guid as a Custom
object. Revert then re-cloned a stock copy that stayed tracked forever. Now the create hook
(`ResolveRootObject`) stashes the replaced vanilla GameObject in `m_ReplacedVanilla`, and
`RebuildInstancesOf` -- when the layer is empty and the instance has no overrides of its own -- calls
`RestoreReplacedVanilla`: the Custom incarnation goes the way a user delete goes (entities destroyed, clone
dropped), the level's object is re-registered under its guid, re-owns its entities and is undeleted through
`GameEntity:Enable` (guarded). Not `p_AutoModified`, so `isDeleted` compares equal to its original again and
the save leaves the object alone.

**Measured (same run): after Revert, `probe replaced` empty; both level instances report origin Vanilla,
not deleted, enabled, no clone, no overrides, and the entity counts they had at the baseline (1 and 2 -- the
editor tracked them differently at level load, so the check is per guid); `status` back to the pre-run
baseline: custom 0 -> 0, clones 0 -> 0, replacedVanilla 0.** Regressions on the same boot:
`server_component_sweep.py --rounds 1 --with-apply` (Bool, CompareBool): **39/39, 0 deaths, and the end-of-run
leak line now reads `all custom=0 clones=0`** (the previous section's runs ended with the two converted
LoadingPallets still counted there).
`server_component_apply.py` (with the save + `mapeditor.load` round restart): **31/31**, its last line now
`vanilla instances converted by apply: 0` where the previous section recorded 2.

### Not verified

- The client realm, as before: the restore runs on both realms through the shared command code; unmeasured.
- Stage 2/3 of the bake (superbundle build, load in a realm) for a layered blueprint.
- A converted vanilla instance that ALSO carries overrides of its own stays tracked (correct) and is not
  restored when it later loses them through a value revert (only `RebuildInstancesOf` restores).

## 2026-12-09: Disable/Stop on stock logic entities, and Apply to Blueprint of a structural add

### 1. The editor fired Disable/Stop at entities that die on it -- stock ones included

Every disable path of the editor -- `GameObject:Disable` (hide), `MarkAsDeleted` (deleting a VANILLA
object), the Disable/Enable refresh after an edit, `GameEntity:Destroy`'s fallback for a type without
`Destroy` -- goes through `GameEntity:_fire`, which sent `Disable` + `Stop` to every entity of the
object, including the ones that came with the level. The previous round measured that a
`CompareBoolEntity` dies on either event even as a stock gamemode entity.

Who owns those on MP_001 Conquest (`mapeditor.probe owners CompareBoolEntity`, new): all 9 live
`CompareBoolEntity` are wrapped by VANILLA editor GameObjects -- `Gameplay/GameModes/Conquest`
(35 entities, 16 types) and eight `Vehicles/Common/LogicalPrefabs/ArmorSwitcher` (5 entities each).
So hiding or deleting any of those nine objects in the editor killed the dedicated server.

**The denylist alone was not enough (measured).** With `CompareBoolEntity` denied,
`DisableGameObjectCommand` on the Conquest object died the same way (+seh `c0000005` at
`69746E45`, "Enti"). `ME_CONFIG.DEV_EVENT_TRACE` (new: one log line per event before it is fired)
named the type: the last line before the fault was `CompareFloatEntity Disable`. The same trace showed
`AndEntity`, `BoolToEventEntity`, `CompareEntity`, `FloatEntity`, `MathOpEntity`, `NotEntity`,
`ServerTeamFilterEntity` receiving Disable + Stop and living. A gamemode prefab holds a dozen logic
types nobody has fired these events at, and other levels and gamemodes hold others, so a denylist
found one death per boot is never complete.

**Fix (`GameEntity:IsEventDenied`, checked once in `_fire`, so every path above is covered):**

- `ME_CONFIG.EVENT_DENIED_ENTITY_TYPES` -- measured deaths by live type name
  (`CompareBoolEntity`, `CompareFloatEntity`). Never fired at, on either direction.
- `ME_CONFIG.EVENT_SKIP_UNMEASURED_LOGIC = true` -- a SPATIAL entity (`entity:Is('SpatialEntity')`:
  meshes, physics, lights, triggers, i.e. what hiding an object is about and what the editor has
  disabled for years) is fired at exactly as before; a LOGIC entity (not spatial) is fired at only
  when its type is on `EVENT_SAFE_LOGIC_ENTITY_TYPES` (the survivors above plus `BoolEntity`).
  Unmeasured logic types are skipped instead of guessed at. Enable/Start are withheld from the same
  set: nothing was disabled, so there is nothing to re-enable, and those two are unmeasured on them.
- To measure a new type on a dev server: `mapeditor.probe knob EVENT_SKIP_UNMEASURED_LOGIC false`,
  `knob DEV_EVENT_TRACE true`, disable the owning object, read the trace.

**Measured (`tools/e2e/server/server_disable_guard.py`, new; dedicated server, one boot): 45/45,
alive.** `probe gedisable` (`GameEntity:Disable` + `:Enable` through the owner's wrapper) on every one
of the 9 stock `CompareBoolEntity`: alive, `denied = true`; on 3 stock `BoolEntity`: alive,
`denied = false` (the guard changes nothing for a measured-safe type); then
`DisableGameObjectCommand` + `EnableGameObjectCommand` and `DeleteGameObjectCommand` +
`UndeleteGameObjectCommand` on the Conquest object and on all eight ArmorSwitchers: alive, live
`CompareBoolEntity` count 9 -> 9. The trace of that run shows Disable/Stop/Enable/Start reaching
`ServerStaticModelEntity`, `ServerCombatAreaTriggerEntity`, `ServerTicketCounterEntity`,
`ServerAutoTeamEntity`, `ServerHumanPlayerEntity`, `ServerInputRestrictionEntity`,
`ServerLevelControlEntity`, `ServerPreRoundEntity` (spatial per the engine) and the safe-listed logic
types, all alive. Before the fix the same first command (Conquest, Disable) killed the server; the raw
`probe fire CompareBoolEntity <id> Disable` control from the previous round is re-run as the last step of
this round's session (`--kill-control`), see below.

Found on the way: `UndeleteGameObjectCommand` without `origin` throws in `SanitizeEnum` (the WebUI always
sends it); the harness now sends it. Not a product change.

### 2. Apply to Blueprint of a structural add: implemented as a blueprint LAYER, measured through a save + reload

Why the shared container is not written: the add targets `object.components`, an array on the
blueprint's ROOT object. Writing it in place makes the shared blueprint writable (every later spawn of
it kills the client; `m_WritableBlueprints` exists to refuse those spawns), and writing it by
replacement means `ReplaceInstance` of the root object, the top-level write that two recorded client
crash sessions died on and that `WriteChainByReplacement` refuses. Both are client-realm deaths and
there is no client in this loop to re-measure them, so the engine's shared container is left alone.

What Apply does instead (`GameObjectManager:ApplyOverridesToBlueprint`): value chains go onto the
shared container by replacement as before; structural ops (`#add:` / `#remove:`) move off the applier
onto the blueprint LAYER (`m_BlueprintOverrides[bp]`, the table the inspector already shows as
`blueprintOverrides`) and are materialised per instance through the clone path:
`GameObject:SetOverrides` merges `GetBlueprintLayerOps` into every clone it (re)builds for an instance
of that blueprint, under the object's own overrides, flagged so `SetOverride` never records them as
instance overrides. Every instance is rebuilt from a fresh clone at Apply (clone-less ones too), every
later spawn gets a clone with the layer (create hook + `OnPendingOverridesPump`), a value edit on such an
instance replays the layer when it re-clones, and `RevertBlueprintOverride` / `UndoApply` drop the op
from the layer and rebuild every instance (`RebuildInstancesOf`; with nothing left, a forced re-clone
brings the object back to stock). Refused for networked blueprints (their instances cannot be rebuilt
from a clone). `m_AppliedBlueprints` (the stock partition shadow for the bake) is now set only when a
VALUE landed on the shared container; the layer reaches the bake through each instance's overlay row.

Save format, extended minimally: a new side table `project_blueprint_layer` (header id, blueprint guid,
blueprint name, `layer_json` = path -> override chain), one row per blueprint with structural ops,
written by `ProjectManager:SaveBlueprintLayer` after the per-instance overlay rows and read back by
`RestoreBlueprintLayer` BEFORE the project's objects are spawned, so each spawn's clone carries it.
Additive like `project_ebx`: old saves load unchanged, `SAVE_VERSION` does not move, `DeleteProject`
drops the rows. Value-layer entries are not persisted (unchanged: the editor never restored those on
load either; they reach the bake through `m_AppliedBlueprints`).

Also fixed on the way: project Load on a server with no running round. `OnRequestProjectLoad` used
`mapList.restartRound`, which answers `NoRuningLevel` with nobody connected, so the load did nothing
while the loading state stayed armed and the NEXT level load, whatever caused it, loaded the project.
It now falls back to the clear/add/runNextRound reload.

**Measured (`tools/e2e/server/server_component_apply.py`, new; dedicated server): 31/31, alive**, on
the boot after the one above. On `Objects/LoadingPallet_01` (2 entities): add `CompareBoolEntityData`
+ `BoolEntityData` -> 4 entities -> Apply -> instance overrides `[]`, `blueprintOverrides` carries both
`#add:` paths, `mapeditor.layer` (new) agrees, A keeps 4 entities -> a STOCK sibling B spawned
afterwards comes up with 4 entities, no instance overrides, a clone -> value edit on B: alive, 4
entities, 1 instance override -> delete B -> `mapeditor.save` -> `mapeditor.load` (new; the level is
torn down, A disappears) -> A respawns from the save with 4 entities, no instance overrides, the two
layer paths restored from `project_blueprint_layer` -> C spawned after the reload: 4 entities ->
`RevertBlueprintOverridesCommand`: A and C back to 2 entities, layer empty -> D spawned after: stock ->
delete all, 0 of this run's `CompareBoolEntity` / `BoolEntity` left in the engine's live list, 0 custom
objects of this run. Same scenario on the previous boot: 29/31, the two FAILs being the load that did
nothing (fixed above) and the leak check counting the level's own two LoadingPallets, which Apply
converts to tracked custom objects with a clone (the same conversion a per-instance edit of a vanilla
object performs; Revert leaves them tracked, stock, 2 entities) -- recorded, not a leak.

Independent confirmation of the restore from the database: on that previous boot, after the save, a
manual `mapList.runNextRound` reloaded the level (`Level:Destroy` wipes every editor table), and the
armed load then loaded the project: `mapeditor.layer` showed the two structural paths back, A (saved
without instance overrides) had 4 entities and a clone.

Regression on the same boot, after the apply scenario: `server_component_sweep.py --rounds 3` (the
previous round's 276/277 scenario) **275/277, 0 deaths** -- the two FAILs are the TimerEntityData
refusal (not a type in this VU build, as before) and the end-of-run leak check counting the two
LoadingPallets the apply scenario had converted (now counted by run prefix); all seven allowlisted
types through 3 full cycles, 0 leaked entities. `server_component_sweep.py --rounds 1 --with-apply`
(Bool, CompareBool, SpotLight): 57/58, alive, the one FAIL the same leak count; per type the re-added
component moves onto the layer, the stock sibling comes up with it (3 entities), Revert brings the
applier back to 2. That run also showed an instance's `#add:<k>` + `#remove:<k>` pair (add a component,
remove it again) riding onto the layer together; Apply now cancels such pairs instead of applying them.
Then `server_disable_guard.py` again on the same boot: 45/45, this time with a working Undelete.

The session's last step on that boot, the control: `server_disable_guard.py --kill-control` runs the 45
steps again and then the raw `mapeditor.probe fire CompareBoolEntity <id> Disable`, the event the guard
withholds: 29/29 and then **the server died** (unit inactive within 4 s), as measured before. So on one
boot: the editor's own disable paths at the same entity, alive; the raw event, dead. (29 steps rather
than 45 because after the project load earlier on that boot `probe owners` found no owning object for
the 9 entities -- they were driven through built wrappers -- an observation about ownership after a
load, not about the guard.)

Cold save + load (`server_component_apply.py --cold`, fresh boot, the server REBOOTED between the save
and the load so nothing but the database carries the layer): **32/32, alive** -- A respawned with 4
entities, no instance overrides, both layer paths back; C after the reload 4; Revert back to 2; D stock.
Same boot afterwards, `server_component_sweep.py --rounds 1 --with-apply` (Bool, CompareBool) with the
pair cancellation in place: **39/39**, the layer carrying exactly the one re-added component per type.

### Not verified

- The CLIENT realm, again: nothing here ran in a client. `IsEventDenied` runs on both realms with the
  same lists (client logic entity types differ; unmeasured either way, and unmeasured means skipped).
  The layer reaches the client's `m_BlueprintOverrides` through the existing `MapEditor:BlueprintOverrides`
  broadcast on Apply/Revert/restore; a client joining later does not receive it (pre-existing gap of
  that layer, now with a visible consequence: its instances would build without the component until a
  reload). The client's own `SetOverrides` would build the same clones from the same ops; unmeasured.
- The bake of a layered blueprint: each instance's overlay row carries the added member (the serializer
  change from the previous round); not baked and loaded this round.
- Structural `#remove:` on the layer: same code path as `#add:`, exercised by the sweep's remove per
  instance but not Applied in this round's scenarios.
- Value-layer overrides still do not survive an editor reload (unchanged, documented above).

## 2026-12-09: runtime-added components -- the teardown death, root-caused

### The defect

Any object carrying a component added at runtime (`EBXManager:ApplyArrayOp`) killed the dedicated
server on its next teardown (value edit, remove, second add, revert, delete) for every type but
`BoolEntityData`, which only survived because such entities were disabled instead of destroyed. The
allowlist `COMPONENT_ADD_ALLOWED = { BoolEntityData }` was the containment. The previous reading
("an entity built from a Lua-constructed container cannot be freed; the engine owns data through
the partition") was tested here and is wrong.

### Instruments added

- `mapeditor.probe <what>` RCON command (`ext/Server/DevHarness.lua`, dev-only): `knob` flips an
  `ME_CONFIG` value on the running server; `ctor`/`find` show a constructed container's fields next
  to a stock instance's; `addinstance` tries `DatabasePartition:AddInstance` live; `entities` lists
  the ENGINE's live entities of a type with the guid of the data each came from
  (`EntityManager:GetIterator`); `fire`/`destroyentity` act on ONE live entity; `clonecomp` reads
  the clone's components through Lua. The VM has no `load`/`loadstring` (measured), so there is no
  generic Lua-chunk command.
- `tools/e2e/server/server_component_sweep.py`: per type, add -> value edit -> second add ->
  remove -> structural revert -> re-add -> delete, N rounds, with `probe entities` as the leak check.
- `ME_CONFIG.DEV_DESTROY_TRACE`: one log line per entity before `GameObject:Destroy` touches it, so
  the +seh exception names the entity it followed.

### What was ruled out (one cold boot each, `server_component_probe.py` / ad-hoc drivers, all on
CompareBoolEntityData unless noted; every death the same signature: +seh
`c0000005 info[0]=8 info[1]=69746E45`, an EXECUTE fault at the bytes "Enti", i.e. a call through a
function pointer overwritten by a type-name string)

| treatment | result |
|---|---|
| control: Lua-owned container, entity disabled on teardown (the shipped state) | add, then value edit: died |
| `DatabasePartition:AddInstance` of the new container into the blueprint's partition (the container then reports `partition`, `ResourceManager:SearchForInstanceByGuid` finds it) | died on the value edit, and on a plain delete |
| stock-like `indexInBlueprint` (ctor leaves 65535; stock components carry 0, 1, 2) | assigned (serialized clone shows 2); died on delete |
| build the container with `DataContainer:Clone()` of a STOCK CompareBoolEntityData (realm 2, connection targets 2, index 2) instead of the constructor | died on delete |
| Destroy() instead of Disable (index 2) | died on delete, the trace line before the fault is our entity |
| BoolEntityData, Destroy(), index 2 | died on delete (so Bool was never "safe", only Disable-tolerant) |
| **leave the runtime entity untouched** on delete (siblings torn down as before) | alive, and `probe entities` no longer lists it afterwards: the engine freed it with its parent |

### The controls that settled it (stock entities, `probe fire` / `probe destroyentity`)

| operation on a STOCK entity | result |
|---|---|
| `FireEvent("Disable")` on the conquest gamemode's CompareBoolEntity | server died (twice) |
| `FireEvent("Stop")` on it | server died |
| `Destroy()` on it | alive |
| `FireEvent("Disable")`, `"Stop"`, `Destroy()` on a stock BoolEntity | all alive |
| `Destroy()` on OUR CompareBoolEntity alone, through the engine | alive; the engine stops listing it; the container still reads fine through Lua |
| ...and then the object's root entity destroyed | died |
| root (and part component) destroyed with OUR entity left alone | alive, ours gone from the live list |

### Root cause

Two independent facts, both unrelated to how the container was built or who owns it:

1. An entity built from a member of the root entity data's `components` is freed by the ROOT
   entity's teardown. `GameObject:Destroy` freeing it as well (before or after the root) is a
   double teardown; the old "disable" workaround was a third kind of touch. Stock components
   (`PartComponentData` -> ServerPartComponent) tolerate the separate Destroy because a
   ComponentEntity unlinks from its parent; a logic/light EntityData placed in `components` is not
   a ComponentEntity and does not, so the parent's list dangles.
2. `FireEvent("Disable")`/`"Stop"` on a `CompareBoolEntity` kills the dedicated server, stock
   entity or not. This is why the disable workaround "worked for Bool and not for CompareBool".

Fix (`GameObject:Destroy`, `ME_CONFIG.COMPONENT_ADD_TEARDOWN = 'leave'`): entities built from a
runtime-added component are not touched; their parent frees them. `COMPONENT_ADD_DEFAULT_REALM`
gives a constructed component a realm (ctor default is Server, which made the server build a light
entity and die on the add; lights default to Client, everything else to ClientAndServer; an add may
carry `fields.realm`). Enum-typed initial fields are now written as numbers. `indexInBlueprint`
is assigned stock-like (harmless, bake-consistent). Not kept: partition registration and the
clone-build path (measured irrelevant).

### Measured (server realm, `server_component_sweep.py`, same scenario before and after)

Before, teardown `disable` (the shipped workaround), 1 round: died at the first CompareBoolEntityData
teardown (its value edit); BoolEntityData completed (17 steps). Before, teardown `destroy`: died at
the first teardown of all, BoolEntityData's value edit (4 steps). Both exactly as predicted by the
table above.

After, teardown `leave`, 1 round, one boot, 8 types: 94/95 steps -- BoolEntityData,
CompareBoolEntityData, EventSplitterEntityData, DelayEntityData, EventGateEntityData,
SpotLightEntityData, PointLightEntityData each through the full cycle with 0 entities of theirs left
in the engine's live list and 0 custom objects / clones leaked; TimerEntityData is not a type in
this VU build (`unknown type`, refused, alive). Lights build no server entity (realm Client), the
data is in the clone for the client and the bake.

After, teardown `leave`, **3 rounds**, one boot, 8 types: **276/277 steps, 0 deaths** (the one FAIL
is the TimerEntityData refusal), 21 full add/edit/add/remove/revert/re-add/delete cycles, each with
0 leaked entities and 0 leaked objects/clones. Crash count on the same scenario: before 1 of 1 boot
(disable) and 1 of 1 (destroy), each at the first teardown of the first non-tolerant type; after 0
of 1 boot across 21 cycles. Earlier in the same session, 9 single-sequence cold boots with the old
treatments died 9 times; the same sequences with `leave` survived every time they were run.

`--with-apply` (Bool, CompareBool, SpotLight, 1 round, one boot): 52/52, alive. Apply to Blueprint
REFUSES the structural ops (`ApplyOverridesToBlueprint: replacement write failed for
'.object.components#add:...'`/`#remove:...`, logged), keeps them per instance, and a sibling spawned
afterwards is stock (2 entities, no overrides); Revert blueprint overrides afterwards is alive. So
"apply" of an added component is a refusal today, not a crash -- the shared blueprint is never
given a runtime component.

Regression on a fresh boot afterwards: `server_component_revert.py` 20/20, `server_prefab.py` 23/23,
`server_stress.py --rounds 2` 36/36, `server_component.py --rounds 2` 39/41 -- the two FAILs were
the scenario asserting that SpotLightEntityData is refused, which it no longer is (now a
non-existent type stands in for "not allowlisted", and the step is skipped when the staged copy
runs unrestricted).

Final build (measuring-only knobs removed, SHIPPED allowlist, `COMPONENT_ADD_UNRESTRICTED = false`),
fresh boot: `server_component_sweep.py --rounds 1` 94/95 (TimerEntityData now refused by the
allowlist, alive), `server_component.py --rounds 2` 41/41 (SoundEntityData refused by the allowlist
both rounds, alive).

Observed while measuring, not a result: the bot server (`rm-vu-server`) restarting took the shared
wineserver down with it and left this dev server alive-but-frozen (unit active, all threads asleep,
RCON listener gone, log stopped) in the middle of a scenario, which read as "connection refused"
mid-run. A `dev server stop` + boot and a re-run settled it. If a scenario dies with the unit still
active, check `ps` for a wineserver younger than your server before reading it as a freeze of yours.

Observed while measuring, not understood: 2 of ~25 cold boots wedged before "Registering team"
(after "Update check complete"; unit active, no progress for minutes, no exception), both after a
long series of back-to-back boots in the shared prefix. `dev server stop` + boot cleared it. Not
related to the mod (the mod's level code had not run yet); recorded so the next person does not
read it as a crash.

### Not verified

- The CLIENT realm: nothing here ran in a client (session expired, scripted login off limits). The
  realm default for lights (Client) means the client now builds a light entity from the added
  component; whether the client's teardown of it is as clean as the server's is unmeasured, as is
  whether Gameface shows the new chips.
- Types outside the allowlist: `COMPONENT_ADD_UNRESTRICTED` stays a dev knob. The teardown rule is
  general, but whether the engine can BUILD an entity from a constructed container is per type
  (Timer does not exist; a type whose server entity cannot stand alone could still fault on the add),
  so the allowlist is extended with the measured types rather than lifted.
- Apply to Blueprint of a structural add writes the new component into the SHARED blueprint and
  rebuilds every instance; see the with-apply numbers above for what was measured.

## 2026-12-09 (later): WebUI for prefabs and component add/remove, structural revert

### What exists now

- WebUI prefab library (`WebUI/src/script/components/WindowComponents/PrefabsComponent.vue`, menu
  `Prefabs > Prefab library` / `Save selection as prefab...`): list (`SetPrefabs`), Save selection
  (name prompt, selected guids), Place (pivot at the last viewport cursor position, like a blueprint
  spawn), Delete (two clicks), and Update from instance / Revert instance when a selected object
  carries a prefab tag. The inspector shows a badge with the same two actions on a tagged object.
  Messages: `messages/PrefabMessages.ts`; bridge: `VEXT.ts SetPrefabs`; the transfer data and the
  GameObject carry `prefab`.
- Inspector component add/remove (`EBXComponents/ArrayProperty.vue` on any `components` array):
  per-element Remove, a chip per allowlisted type + "Add component". The allowlist is PUSHED by the
  client ext on UI init (`Editor:InitializeUIData` -> `SetEditorConfig`, from
  `ME_CONFIG.COMPONENT_ADD_ALLOWED`), so the WebUI offers exactly what the realm builds. The grammar
  lives in `modules/StructuralOverrides.ts` (no imports; unit-tested offline, `WebUI/tests/run.sh`).
  Runtime adds are listed under the array; removed elements are struck through; the Overrides panel
  lists both (`components + BoolEntityData` / `components - <guid>`) with revert; undo works.
- Structural REVERT (new, ext): an op node re-sent with `revert = true` drops the recorded
  `#add:`/`#remove:` override and rebuilds the object from a fresh clone, replaying what remains
  (`GameObject:SetOverrides`). This is what undo and the Overrides panel send for an array op.

### Fixed on the way

- `GameObject:SetOverrides` tested `EBXManager:IsArrayOp` on the chain's WRAPPER node
  (`{field='object', value={field='components', op='add', ...}}`), never on the op, so the
  "structural edit on a built clone re-clones and replays" branch and the adds-first ordering never
  fired (and the first revert attempt matched nothing). Now `m_StructuralLeaf` walks to the op.
  With the branch actually firing, `server_component.py --rounds 2` is still 41/41.
- First revert implementation rebuilt the object from the SHARED blueprint
  (`RequestReinstantiate(guid, sharedDC)`): the dedicated server exited silently on the first revert,
  no minidump, RCON gone with the unit still active. Routed through the clone path instead (fresh
  root-only clone, nothing replayed): alive.
- WebUI: `InspectorComponent.onEBXInput` stamped the object guid onto the first chain node, which
  for a `remove` op IS the element guid -- the remove named the object, not the component. Found by
  the standalone smoke test; ops are no longer stamped.

### Verified (server realm, dedicated server `vu-mapeditor-server`, one boot)

- `server_component_revert.py --rounds 1`: 20/20. add BoolEntityData (2 -> 3 entities) -> revert
  the add (override gone, 3 -> 2, alive) -> add -> remove a stock component -> revert the remove
  (add kept) -> revert the add (0 overrides, back to 2 entities) -> delete; 0 leaked objects/clones.
  Each revert is a teardown of an object carrying a runtime-built BoolEntity.
- Regression on the same boot afterwards: `server_component.py --rounds 2` 41/41,
  `server_prefab.py` 23/23.

### Verified (WebUI, no realm)

- `WebUI/tests/run.sh` (tsc + node, `dev webui test MapEditor`): 7/7 on the override grammar
  (paths, structural leaf, invert, labels, guid shape).
- `dev webui smoke MapEditor mapeditor_prefabs_smoke.mjs` (headless Chromium against the built
  dist, VEXT emulator, a routed partition fixture for the inspector): 20/20. Save sends
  `{name, guids}`, the list renders v1 / 1 member, Place sends `{name, transform{left,up,forward,trans}}`,
  Delete arms then sends, Add sends `{field:'object', value:{field:'components', op:'add', typeName,
  key}}` with no value node, the Overrides panel shows and reverts it (`revert:true`, same key),
  Remove sends the ELEMENT guid and strikes the element through. Screenshots in `--out`.
- Production build compiles with 0 errors; `ui.vuic` packed (14 MB) with
  `powos mods vu mod build MapEditor`.

### Not verified

- Anything on the CLIENT realm: the VU client sits at `webui://main/login` (session expired) and a
  scripted login is off limits, so the new WebUI has not run in Gameface. Gameface-specific risks:
  the new controls are plain divs/buttons/inputs (no `<select>`), flex only, but untested there.
  `SetEditorConfig` arriving through `WebUpdater` and `prefab` tags reaching the WebUI's GameObject
  via `SpawnedGameObject` are wired by reading, not measured.
- `PlacePrefabMessage` -> `TableToTransform` on the server with a WebUI `toTable()` transform: the
  shape matches the harness' `transform_at` which `server_prefab.py` measured; the WebUI path itself
  is unmeasured on a realm.
- Revert of a `#remove:` of a component that a VALUE edit also addressed by index afterwards.

## 2026-12-09

### Verified (server realm)

- `server_stress.py --rounds 5`: 87/87 steps, 0 Logger errors, server alive. Per round, statics
  (`Objects/LoadingPallet_01`): spawn -> move -> per-instance EBX edit (clone + respawn) ->
  duplicate carrying the override -> delete both. Vehicles (`Vehicles/BMP2/BMP2`): spawn ->
  gravityModifier edit (clone + shell rebuild, 185 entities) -> second spawn from the same
  blueprint -> despawn both. Custom-object and clone counts return to 0 at the end.
- `server_apply.py --rounds 3`: 53 steps, server alive: edit -> Apply to Blueprint -> spawn after
  apply -> edit again -> duplicate the modified instance -> edit the duplicate -> delete the edited
  vehicle -> delete the rest -> spawn from the applied blueprint -> Revert blueprint overrides ->
  delete. (Before the apply fix below, 3 "overrides moved to blueprint layer" assertions failed
  because the server kept the instance overrides for networked blueprints.)
- `server_topfield.py --field exitAllowed --rounds 6` (no apply): 36/36. A top-level
  VehicleEntityData field edited per instance and carried into a duplicate is safe server-side.

### Final regression on the finished build (commit ad7830f4, one boot, both servers active)

`server_stress.py --rounds 3`: 53/53. `server_apply.py --rounds 2`: 36/36. `server_component.py
--rounds 2`: 41/41. `server_prefab.py`: 23/23. `server_apply_orig.py --rounds 6`: 84/84 (on the
pin commit). Custom objects and clones back to 0 after each.

### Fixed (each with the measurement that found it)

- Wrong field name threw a native binding error out of the command loop
  (`EBXManager.lua:225 sol: cannot set (new_index)`); the rest of the batch never ran.
  SetField now refuses (nil path, logged); both transaction managers pcall each command.
- Deleting a custom object leaked every child GameObject (84 after 6 vehicles; they count as
  user-modified and were saved) and its per-instance clone. `UntrackDescendants` + clone drop on
  user delete; the two delete-then-respawn callers keep the clone.
- `RevertBlueprintOverridesCommand` / `UndoApply` return no result on success and the server loop
  indexed it (`ServerTransactionManager.lua:337 attempt to index a nil value`).
- Apply on a networked blueprint left the instance overrides in place server-side while the CAR
  told the WebUI they were gone. The applier's successfully-applied overrides are now cleared
  (failed writes are kept) and the CAR echoes what remains.

### Crashes seen

- Server, native AV reading `<wild>+0x10`, eip `vu.com+0x1F2497`, esi `0xFF990000` then
  `0xFFD80000` (a never-allocated table base, the signature family in the memory notes).
  Sequence (`server_apply_orig.py`): edit exitAllowed + gravity -> Apply (exitAllowed refused by
  design, kept per instance) -> spawn -> edit gravity -> duplicate carrying both overrides ->
  delete -> spawn -> UndoApply (fails: applier gone) -> Revert -> delete, repeated. Died at round 1
  of 2 (03:41:39, dump `5ea4ec7f...`) and at round 2 of 3 (03:5x, dump via `dev diag crash`),
  both on a vehicle SPAWN after prior Apply/Revert replacements. Narrower sequences did not
  reproduce it: same without exitAllowed (3 rounds), exitAllowed without Apply (6), with Apply but
  without Revert/Undo (6).
  **Fix (hypothesis: collector)**: VehiclePreview's ReplaceField swapped a Lua-owned clone into the
  partition and kept no reference to it; both clone and original are now pinned for the level.
  Measured after the fix: the exact sequence survives 6 rounds (84/84). Two deaths before, none
  after, is evidence, not proof; the scenario stays in the suite.

- Server, native AV on the clone rebuild after a SECOND structural add on the same object:
  first seen as a `SpotLightEntityData` added after a `BoolEntityData` (read 0x0, eip
  `vu.com+0xDE579F`), then as a `CompareBoolEntityData` after a `BoolEntityData` (eip = 0, callers
  `vu.com+0x156C8C / +0x6E1BF0 / +0x6E08F2`), then as a second `BoolEntityData` after a first one
  (`server_component_probe.py --types BoolEntityData,BoolEntityData`): the TYPE is irrelevant, the
  second add is what dies. The first add mutates a fresh clone; the second mutates a clone the
  engine already built entities from, then rebuilds. (The light denylist written after the first
  death was a wrong first reading; it is kept as an empty-by-default knob,
  `COMPONENT_ADD_DENIED_BASES`, until a light is tried as a FIRST add.)
  First fix attempt: a structural edit on a built clone drops the clone and replays every
  accumulated override onto a fresh copy (GameObject:SetOverrides, `DropInstanceCloneDC`). Kept,
  but it did NOT stop the death. Isolation with `server_component_probe.py`, one cold boot per
  sequence (all with the re-clone in place):

  | sequence | result |
  |---|---|
  | add Bool, then a VALUE edit on the same object | died on the value edit |
  | add Bool on A, new object B, add Bool on B | both adds fine; died deleting the objects |
  | add Bool, remove it | died on the remove |
  | add Bool, add Bool | died on the second add |

  Every death is a TEARDOWN of an object that carries an entity built from a Lua-constructed
  container (value edit, remove and second add all delete + rebuild; the plain delete dies too).
  Adding is never what dies. GameObject:Destroy frees editor-spawned entities with Destroy(), and
  freeing one whose data is a runtime container is the null call (eip = 0).
  Fix: such entities are treated as unfreeable (disabled, like vehicles): EBXManager records the
  guids it constructs (`IsRuntimeGuid`), MustNotDestroy consults it. Measured after the fix, one
  cold boot each:

  | sequence | result |
  |---|---|
  | add Bool, value edit, add Bool, remove last, delete (one object) | all alive; entities 3 -> 3 -> 4 -> 3 |
  | add Bool on A, new B, add CompareBool on B, value edit on B | died on B's value edit: AV reading `0x69746E45` ("Enti" as a pointer: freed memory), callers `vu.com+0x14CF9C` |

  So the treatment holds for BoolEntityData and not for CompareBoolEntityData, and a
  SpotLightEntityData died the same way earlier. Decision: runtime component adding is
  ALLOWLISTED by exact type (`ME_CONFIG.COMPONENT_ADD_ALLOWED = { BoolEntityData = true }`,
  `COMPONENT_ADD_UNRESTRICTED` for measuring new types on a dev instance); anything else is
  refused with a logged error rather than built. Why a runtime-built entity cannot be torn down
  (and why some types survive disabling) is NOT understood: OPEN. Likely direction: the engine
  owns entity data through the partition, and a container that is in no partition is freed or
  rewritten under the entity; `DatabasePartition:AddInstance` of the new container is the
  untested next step (registering clones that way crashed in the vehicle work, so it needs its
  own cold-boot probes).

### Component adding (runtime, per instance)

Structural override nodes (`EBXManager:ApplyArrayOp`): `{field:'components', op:'add',
typeName, key, fields}` appends a new container to the clone's array, `{op:'remove', guid}`
rebuilds the array without that element (the VEXT array wrapper has add()/clear(), no remove()).
Recorded as `.object.components#add:<key>` / `#remove:<guid>`, applied adds -> removes -> values
on every respawn/load, persisted like any override, and emitted by the overlay serializer.
Measured by `server_component.py --rounds 2` on the allowlisted build: 41/41, server alive. Per
round: add BoolEntityData (entities 2 -> 3, override recorded, clone), add a second one, the
serialized overlay holds both new instances with their initial value, a sibling spawned from the
shared blueprint stays stock (2 entities), a duplicate spawned with the overrides rebuilds to the
same entity count, a non-allowlisted SpotLightEntityData is refused (no override, alive), remove
drops one (entities back to 3, gone from the overlay), the project save carries both structural
override keys and the project_ebx overlay row holds the added BoolEntityData, delete all, no
leaked custom objects. The overlay serializer needed a fix for this: it paired array members
only when the clone and original arrays had the SAME length, so a runtime-added member was never
emitted (and would have been dropped by the bake); it now pairs up to the shorter length, pairs
extra clone members with nil (emitted as new) and marks the owner dirty on any length change.

### Editor prefabs

`ext/Server/PrefabManager.lua`: save a selection (pivot = first member, members with relative
transforms, blueprint refs, variations, per-instance overrides) into mod.db table `prefabs`
(name, version, data); place as a tagged group through ordinary SpawnGameObjectCommands; update
a prefab from a placed instance (new version); revert an instance to the definition; delete.
Tags `{name, instanceId, member, version}` travel in transfer and save data. Driven from the WebUI
through `SavePrefabMessage` / `ListPrefabsMessage` / `PlacePrefabMessage` / `UpdatePrefabMessage` /
`RevertPrefabMessage` / `DeletePrefabMessage` (MessageActions) and listed back as `SetPrefabs`.
The WebUI panel for it is NOT built yet; `server_prefab.py` measures the whole server side.
First full run: save / list / get (pivot-relative offsets, override carried) / place (every
member at the right offset, override and tags carried) all passed; the placed instance then
showed 2 of 3 members. Cause: a member that carries an override is respawned from its clone
right after the spawn, and the clone respawn rebuilt the GameObject from pending info that had no
`prefab` field, so the tag was lost (the same loss applied to any edited prefab member, and to
SetVariation). Fixed by carrying the tag through both respawn paths. Also found on the way:
`SQL:Open()` returns false when the connection is already open (DataBaseManager opened it at
init), so a table create gated on it never ran ("no such table: prefabs"); the create is now lazy
and verified against sqlite_master.
After both fixes `server_prefab.py`: 23/23, server alive -- save v1, list, get (pivot identity,
offsets, override), source objects tagged, place (3 members at the right offsets, override and
tags carried, instance tracked), move a member + Update -> v2 with the new local transform,
second placement reflects v2, drift a member + Revert -> same instance id, fresh objects, back at
the definition, project save carries the prefab tags (6 tagged objects), delete prefab, delete
all, no leaked custom objects.

### Not verified

- Anything on the CLIENT realm. The VU client's session had expired ("Login Failed: your session
  has expired"); a scripted login over CDP was refused by the permission guard, so no client e2e
  ran in this session. Renderer/replication failure modes are untested by the above.
- Deleted-children untracking on the WebUI tree (the removals are sent; whether the tree drops
  them is a client check).
- Known by-design refusal, unchanged: Apply of a TOP-LEVEL field of a vehicle's root object
  (`object.exitAllowed`) is refused ("refusing to replace the blueprint root object") and kept as
  an instance override.
