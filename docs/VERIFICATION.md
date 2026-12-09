# Verification log (what is measured, what is not)

Running notes for the real-time editing / prefab / component work, newest first. Every claim
names the instrument. "Server realm" means the RCON harness (`tools/e2e/server/`, no client);
"client e2e" means the CDP harness in the real client (`tools/e2e/*_e2e.py`).

Instance used: an isolated dedicated server (`vu-devenv`: `dev stage mapeditor`, unit
`vu-mapeditor-server`, ports 25201/47201/7949, `-unlisted`, MP_001 ConquestLarge0), staged from
this repo with `DEV_AUTO_ENTER_EDITOR` and `DEV_RCON_HARNESS` flipped on in the copy only.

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

- Server, native AV reading `0xFF990010`, eip `vu.com+0x1F2497`, esi `0xFF990000` (a
  never-allocated table base, the signature family in the memory notes). Sequence (first
  `server_apply.py` run, round 1 of 2): edit exitAllowed + gravity -> Apply (exitAllowed refused by
  design: root-object replacement, kept per instance) -> spawn -> edit gravity -> spawn a
  duplicate carrying both overrides. Round 0 of the identical sequence passed. Minidump
  `5ea4ec7f-90b1-4b6f-aece-75ae462a0d57.dmp` (03:41:39). Not reproduced by the same sequence
  without the top-level field (3 rounds) nor by the top-level field without Apply (6 rounds);
  with Apply: see the next entry once run. Status: OPEN, not understood, do not claim a cause.

### Not verified

- Anything on the CLIENT realm. The VU client's session had expired ("Login Failed: your session
  has expired"); a scripted login over CDP was refused by the permission guard, so no client e2e
  ran in this session. Renderer/replication failure modes are untested by the above.
- Deleted-children untracking on the WebUI tree (the removals are sent; whether the tree drops
  them is a client check).
- Known by-design refusal, unchanged: Apply of a TOP-LEVEL field of a vehicle's root object
  (`object.exitAllowed`) is refused ("refusing to replace the blueprint root object") and kept as
  an instance override.
