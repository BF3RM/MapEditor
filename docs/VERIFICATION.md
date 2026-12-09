# Verification log (what is measured, what is not)

Running notes for the real-time editing / prefab / component work, newest first. Every claim
names the instrument. "Server realm" means the RCON harness (`tools/e2e/server/`, no client);
"client e2e" means the CDP harness in the real client (`tools/e2e/*_e2e.py`).

Instance used: an isolated dedicated server (`vu-devenv`: `dev stage mapeditor`, unit
`vu-mapeditor-server`, ports 25201/47201/7949, `-unlisted`, MP_001 ConquestLarge0), staged from
this repo with `DEV_AUTO_ENTER_EDITOR` and `DEV_RCON_HARNESS` flipped on in the copy only.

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
