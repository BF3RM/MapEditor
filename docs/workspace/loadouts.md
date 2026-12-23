# How equipment and animation resolve

Keep Weapons, Ammunition and Vehicles directly accessible. Each opens a searchable list with a selected record, plain field names, references and Details. Entering from the level carries the placement, team, kit, active equipment slot, selected unlocks and view where known. Entering from the global list opens the base definition. Label preview choices separately from observed equipment.

[Evidence, mounts and versions](field-notes.md) · [Editor interactions](gameplay.md) · [Local projects](projects.md)

Identifiers are shortened for reading. Store complete partition and instance identifiers. The implementation should resolve this data on demand. The browser uses selected examples of these paths, with local number drafts. The effective loadout, runtime pose, gameplay test and build steps below are specifications.

## Teams and factions

The current scope is [editing existing factions](decisions.md#factions). Custom faction creation is deferred.

Open **Teams** from the current level and mode. Show one row per actual team assignment. A team is a numbered participant in a match. Its **Team preset** is a reusable `TeamData` asset with a faction identifier, a soldier blueprint, an ordered list of soldier kits and an ordered list of vehicle customization assets. A kit can be shared by multiple presets. There is no parent faction or inherited level override field in this structure.

The following paths resolve in the installed base Data. Mount the indicated mode bundles in addition to the base level. Object indices below follow `Objects` through the two references, first in the subworld, then in its world part. Read each target using the complete partition and instance pair. The setup files are under `gameplay/level_setups`.

| Level and bundle | Object path | Last layer reference | Shared setup |
| --- | --- | --- | --- |
| MP_Subway teams_small | 1 → 0 | `71ceb2dd` | `components/conquestteamssmall` |
| MP_Subway teams_large | 1 → 0 | `eb4156fe` | `components/conquestteamslarge` |
| MP_007 conquest_large | 1 → 4 | `af900497` | `components/conquestteamslarge` |
| MP_Subway rush | 2 → 13 | `a1c07ba6` | `complete_setup/full_rush_level` |
| MP_007 rush | 0 → 31 | `6892c052` | `complete_setup/full_rush_level` |
| MP_Subway squaddeathmatch | 1 → 0 | `7229ce40` | `complete_setup/full_squaddeathmatch_novehicles` |
| MP_007 squaddeathmatch | 0 → 0 | `7003b1d0` | `complete_setup/full_squaddeathmatch` |

Both Rush references resolve to the same partition `dab4f4c8-b769-11df-841c-d78d51189a7d` and primary `1f9e378e-2a3f-99c0-350d-ab7e09474cbf`. For these levels the branch is `full_rush_level`, even though a `full_rush_level_v3` exists in the export. Metro's base Squad Deathmatch setup matches the base export. The updated export changes `AirdropTransform` and `MinimapIcon` on four spawn records. The team bindings agree. Do not select a setup by filename similarity or silently combine revisions.

### Assignment and sharing

- Rush and Conquest Small assign Team1 to `gameplay/teams/us`, Team2 to `ru` and TeamNeutral to `neutral`. In the two Squad Deathmatch setups, Team1 and Team3 share `us`. Team2 and Team4 share `ru`. Neither has a neutral assignment. Neutral, when present, references the multiplayer soldier and has empty customization lists.
- Conquest Large uses separate `us_large`, `ru_large` and `neutral_large` assets. The installed US and Russian large presets differ from their ordinary counterparts in name alone within the primary payload. Each pair references the same kits. US and Russian presets also refer to the same eight vehicle customization records. Changing a kit or vehicle upgrade can therefore cross team and mode boundaries.
- The updated export for `xp4_rubble` illustrates mode-specific presets. Scavenger uses `conquestteamssmall_xp4_scv` with `us_xp4_scv` and `ru_xp4_scv`. Gun Master uses `full_gunmaster_xp4` with `us_gm_xp4` and `ru_gm_xp4`. These expansion examples are export-only evidence.

See the LogicEntityData schema. `TeamEntityData.Id` selects the numbered slot and `Team` points to the preset. The schema declares neutral and Team1 through Team16. Active assignments depend on the mode. ClientTeamEntity and ServerTeamEntity register each assignment. TeamInfo replaces the value for a duplicate ID and tracks the highest ID plus one. List actual records and flag duplicates in the active set. Do not use the reported count to create missing teams.

### What changes when an artist assigns a preset

On the first edit to shared faction data, offer **This level and mode** or **Every use of this faction in the project**. Show the affected teams grouped by level and mode before applying. Keep the choice visible in Details. Resolve uses across the project, including distinct presets that share the edited kit. If another faction also uses the underlying asset, preserve its settings by separating the edited references.

Keep the numeric team slot stable. Changing its referenced preset changes the soldier, faction and customization sources it reads. Editing only the faction enum leaves the existing references intact. Keep mode logic, spawn ownership, vehicle blueprints and match roles visible as separate targets. For example, the MP_017 spawner described below owns `Team2` and its buggy blueprint. Vehicle customization lists describe upgrades. A team change does not pick substitute vehicles for the level.

In the proposed editor, selecting **Team 3 → Kit → Assault** shows the soldier in the chosen kit and lists affected uses before editing. A private edit for this team in this mode needs an independent path from the layer to the changed kit. Copy the shared setup where necessary, retarget only the selected team to a private preset and change only its affected kit reference. Preserve unrelated references, ordinal slots, wires and the original source revision. Show the exact objects to copy. Disable a local build if these references cannot be registered, localized and verified after remount. A shared edit must show the coverage of the reference search. The native data does not implement inheritance. Recording project differences in SQLite is a separate editor choice.

### Where native behavior limits new content

**Names and artwork.** UITeamComp normally builds a localization key from `ID_M_` and the uppercase last path component. Rush and Squad Rush label Team1 as attacker and the other side as defender. Match settings can supply names for Team1 and Team2. Keep a project display name separate and show the resolved game label. `TeamData` has no general insignia or voice pack field. Friendly and enemy flag artwork in one widget does not establish a universal national emblem binding.

**Classes and appearance.** The stock enum includes neutral, US, Russian and MEC factions. The customization client specifically recognizes US and Russian sides. uiCustomizationComp maps kit indices Assault, Engineer, Support and Recon to camouflage positions 0, 1, 3 and 2, offset by four for Russia. Other factions use the US positions through this path. Later kits reuse the fourth kit mapping. A fifth kit can appear in an array without having an independent appearance. Show the resolved preview for each slot and preserve order. Prevent empty link sets from being published through this path.

**Loadout and progression.** UIKitComp uses kit index, count and `LabelSid`. ServerPlayer can fall back to the first selections when player choices are absent. Keep empty slots and distinguish availability from defaults. The engine's menu utilities recognize stock asset names for scoring. An unknown kit falls back to bucket 12, Assault. The frontend statistics lookup in uiCustomizationComp can return zero for unknown names. Even a private copy needs a naming and progression check.

**Voice.** The voice-over object readers read kit voice labels and local player faction separately. Renaming a preset or kit cannot create recordings. Show the voice labels and referenced assets where known. Verify routing and playback before offering a complete voice replacement.

**Assignment.** Use reusable loadouts, the existing class slots and links to the Character and Loadout editors. Authoring a new combination of existing assets is distinct from adding a new faction identity or independent class across the engine, deployment interface, scoring, appearance and audio. No game session, round swap, new class deployment or repack was tested here.

## Team, kit and active slot

1. From `levels/mp_subway/mp_subway` resolve `d8e1a0bf` by `BundleName` to `Teams_Small`. Inclusion `770685a3` names `ConquestSmall0`. Follow world part `da1c89c1` → `teams_small/layer1_teams_small_logic_schematic` → logic reference `71ceb2dd` → `gameplay/level_setups/components/conquestteamssmall`. Its `TeamEntityData 1dce1ea7` reads `Team2` and refers to `gameplay/teams/ru`. The separate `conquest_small` bundle contains the mode and flags. Its logic object 77 refers to `gameplay/gamemodes/conquest`. Neither the flags layer's name nor the number of objects in it counts playable flags.
2. The Russian team uses `Soldier 261e43bf` and `SoldierCustomization[0] 28ec16e7`, the Assault kit. The US team uses the same soldier and another kit (`a15ee431`). In the updated export `Teams_Large` resolves through `conquestteamslarge` to `ru_large`, again sharing the Russian kit. Show the kit's separate weapon, visual and specialization tables. A soldier health edit would affect both factions.
3. For `gameplay/kits/ruassault` follow `WeaponTable 37e834b4` → `UnlockParts[0] c352fc45` → `SelectableUnlocks`. The primary slot has 28 choices including `U_AK74M` and `U_870`. Keep slot 3 even when empty. Slot 2 offers `U_M320_HE`. These are choices. For the selected loadout read the player's slot and unlocks. ServerPlayer has separate paths for saved selections and defaults. Show a default as such when inspecting without a player.
4. Follow `SoldierWeaponUnlockAsset.Weapon`. Resolve changes across slots before choosing firing data. `U_AK74M.UnlockUserData` points to `AK74M_MultiUnlock`. Its first condition tests `NoSecondaryRail`. With that selected, `U_M320_HE` in the other slot and the result available, the server can substitute `U_AK74M_M320_HE` and add `Extra 8693716c` to the rifle. The gadget and rifle now refer to the same blueprint. The rifle's modifier 17 selects `WeaponAnimType_40mm_GL`. Modifier 25 for the gadget selects `WeaponAnimType_40mm_GL_Fire`, firing `58748373` and velocity (0, 1.5, 45). Changing the active slot must update both the weapon controls and the animation context.

Keep the selected equipment set as preview state. A change to an allowed option is a kit edit. A change to a replacement firing function is an edit to that function. Switching slots alone must never create either edit.

### Adding a weapon to a loadout

The weapon document has a **Loadouts** section. It lists the class slots of the open level and mode that offer the weapon. **Add to Loadout** asks for the class and the slot, and either adds a choice or replaces one. It shows the affected teams before the change. The assignment is optional and can be undone. `ext/Server/WeaponLoadouts.lua` stores it as an edit of `SelectableUnlocks`. The first choices of gadget 1 (slot 4) come before those of slot 2 in the menu, and the game saves a gadget by its position. The form warns about that.

A new weapon also has **In the deployment screen**: name and picture, and for a grenade or a gadget also the description. The menu shows no description for other weapons. The information panel of the menu follows the weapon's own magazine, rate of fire and fire modes. The picture comes from its source, from another weapon, or from a PNG file in `Admin/Authoring/images` on the server. The project keeps a copy of the file. Only the built mod shows it.

A built mod changes the class on every level and in every mode, except Gun Master and Scavenger. It holds only the choices that were added, replaced or taken out, so several weapon mods can change one slot. The form says for each class where the change holds.

## Weapon and projectile inspectors

`weapons/ak74m/u_ak74m` points to `weapons/ak74m/ak74`, partition `a7c73a1a-ecd7-11df-9b09-83a1f299b70d`. Follow `SoldierWeaponBlueprint 3ac0b0c2` → `Object fdadad22` → `WeaponFiring 155d0d4f` → `PrimaryFire e2ebb09b-c23c-4718-b506-089d336948d3`. The first firing function in the dump (`c1702dfa`) belongs to the artificial intelligence unlock `849c7ce1`. Choosing by type alone would show capacity 62 and speed 250 instead of 31 and 600.

**Firing.** Use `FireLogic.FireLogicType` plus `FireLogicTypeArray`. The AK has automatic and single fire, 650 rounds per minute, reload 3.1 seconds and partial reload 2.1 seconds. A burst count of 3 does not enable burst fire. `Ammo.MagazineCapacity` is 31 and `NumberOfMagazines` is 5, including the loaded magazine. The installed M16A4 also has 31 and 5. The WeaponData schema defaults to 30 and 6. **Reset** returns to the loaded value. Offer schema defaults separately. WeaponFiring applies capacity modifiers and unlimited values. Preserve signed -1 fields.

**Projectiles.** Follow `Shot.ProjectileData` to `BulletEntityData 3b596dd4` in `weapons/common/bullets/545x45mmwp`. The partition primary is a wrapper, `09f3ace7`. `Shot.Projectile` is null. Keep the shot's velocity vector (0, 0, 600) separate from the projectile's scalar `InitialSpeed` 350. Preserve all axes. If the editor changes only Z, write only Z. Show the firing source beside launch speed and a link beside projectile damage.

**Attachments.** Resolve `SoldierWeaponData.Customization` → `ak74m_customization` → `Customization.UnlockParts[2]`. Suppressor and heavy barrel compete for this slot. Join available unlocks to authored `WeaponModifierData`, visual sockets and weapon sway by reference. Do not infer choices from visible meshes. Weapon applies matching modifiers in authored order. Later assignments of a type can win, while miscellaneous modifiers merge fields that differ from defaults. GunSway reads additional sway modifiers. ClientSoldierWeapon and ServerSoldierWeapon choose replacement firing data. ServerWeapon resolves the shot for spawning.

The **Attachments** part of the weapon document edits these records. A tick decides whether players can pick an attachment. **Preview** draws it on the weapon, one of each type, and never changes the weapon. **Add attachment** makes a custom one from an existing attachment or from nothing. Its Details hold the model, the position in centimetres and degrees, and only changes that a game modifier supports. The position can also be dragged in the viewport. Undo works for every edit. `ext/Server/WeaponAttachments.lua` stores them.

A weapon made from a rifle with launchers gets its own multi unlock and launcher unlocks, so the player keeps the new rifle in hand when the launcher is out. A changed magazine or shot of an attachment does not change the launcher.

When the weapon gets another held model, the attachments that show a model turn off until the author places them. The earlier model brings its positions back. **Leave them off** at the top of the list accepts that they stay off and clears the warning.

Show **Base**, **With selected equipment**, and the owner of the change. For the suppressor, modifier 12 replaces the projectile through `d14f7c2d` with the cold round and velocity through `80c7d46d` with (0, 0, 330). The signed projectile count -1 inherits the shot count. Modifier 16 for the heavy barrel replaces the projectile alone. All three rounds store damage 25 to 18.4. Their falloff intervals in metres are 8 to 50, 4 to 35 and 8 to 65 for standard, cold and heavy respectively.

**870 MCS.** The base function `23ea5a02` stores capacity 5, magazines 7, single-round reload 0.67 seconds, reload delay 1.15 seconds and bolt time 0.48 seconds. The bolt limits cadence even with a stored rate of 600 (WeaponFiring). One shell launches 12 pellets at speed 300. Per-pellet damage falls from 18 to 6 over 8 to 25 metres. Slug unlock `df5bc116` selects modifier 15 → `9c386241` → `WeaponFiring 12466d08` → `PrimaryFire 71e1e801`. This replaces the whole firing branch. It launches one slug at 300, damage 100 to 40 over 15 to 50 metres. The extended magazine has its own modifier. Recompute the owner of each displayed value on every change.

**Compare ammunition.** Keep the host, firing mode, equipment and launch conditions fixed when comparing rounds. Substitute only the projectile in each preview. Show the equipped round separately if an attachment replaces it. For example, comparing the standard and cold rounds on the suppressed AK uses the suppressor’s velocity for both previews. Switching to the unsuppressed weapon changes the launch conditions for both. Label each curve with its projectile and show the effective launch velocity. Use the actual projectile model for the trajectory. If a standalone round lacks a resolved launch context, prompt for a preview weapon.

**Ammunition graph.** Read `StartDamage`, `EndDamage`, `DamageFalloffStartDistance` and `DamageFalloffEndDistance` as floats. BulletEntity measures distance from the spawn position to the hit. Hold the start value before the first distance, interpolate linearly in the interval, hold the end value beyond it. For a span below `1e-6` the value jumps at the start. Label this base damage per projectile. Protection, penetration, threshold and bonus change the result. A specific headshot multiplier or maximum range needs its own confirmed source. The RPG-7 uses `MissileEntityData cdd3a384`. Show direct damage 225, launch speed 40, maximum speed 100 and distinct `Explosion` and `DudExplosion` owners instead of a bullet chart.

The updated export includes direct references to the standard 5.45 round from the AK, RPK, AEK971 and AN94. The sample covers a subset. For a change to this weapon alone, clone the shared round, assign a new identity and retarget only the selected shot. Copy any shared parents up to the requested scope. If that path cannot be written and resolved on both peers, disable that scope. A projectile reference picker and an edit to a shared projectile are separate actions.

## Linked playback

`characters/soldiers/mpsoldier` has empty root `Meshes1p` and `Meshes3p`. Resolve the hands through `CharacterCustomizationComponentData.SocketList` and the selected appearance. In the client, Russian Assault default camo follows `VisualTable.UnlockParts[0].SelectableUnlocks[0]` → `u_camo_default.LinkedTo[4]` → `MP_RU_Assault_Appearance01.LinkedTo[2]` → `MP_RU_Assault_UpperBody01`. The index depends on faction and kit remapping in uiCustomizationComp. The server fallback can choose the first linked entry. Capture the effective choice.

The upper body pairs `arms1p_rus_mesh a6eda21b` with variation `bb1209db` and `ru_upperbody01_mesh 72d427bc` with `8cde9129`. Both match `soldiersocketlist_mp.SkinnedVisualSockets[5].AvailableObjects[0]`. A variation alone can match several objects. Preserve base and variation references. See ServerCharacterCustomizationComponent.

For **First person** use client component `83cb9e70`, actor 357048564 and root controller 357094738. For **Third person** use `9159731e`, actor 357049965 and root 357085316. Keep server and parachute components out of this selector. Resolve the weapon's active `WeaponStates` entry with loaded bundle hashes and unlocks. The AK entry uses weapon key 357087606 and different first and third person meshes. ClientSoldierWeaponsComponent registers shared and view-specific bindings.

In both master skeletons, `SubSkeletons[0]` references `WeaponSke01 c6bdaf0f`. For each weapon bone apply the corresponding `TransformMap` and active pose addressed by `BoneMap` as in the engine's Animatable. Weapon root index 1 maps to 153 in first person and 155 in third. Magazine index 7 maps to 159 and 161. Hand indices are 50 and 123 versus 14 and 126. Use the actual maps. A single hand attachment cannot reproduce a reload.

Show timeline rows for the firing state, animation signals, active controller children, clip weights and resulting linked pose. `AnimatedWeaponBinding.Reload` is 357092327. `ReloadShotgun` is 357066644. AnimatedSoldierWeapon raises the rifle signal and clears its single-frame state. Single-round reload drives a timer and the shotgun signal. Capture signals at the engine update that writes them. Polling the interface once a frame can miss a pulse.

The AK animation package streams chunk `359d499b-a306-63ae-f337-143952f8b7f7`. The captured reader output lists 38 objects and 34 decoded clips. `ReloadClipEmpty` and `ReloadClipFull` have animation identifiers 2944777817 and 3670568263. Even `M26_Reload` occurs with different identifiers. The buggy package uses a named bundle resource with a zero streaming identifier. Its capture lists nine objects and three decoded clips. Preserve unsupported objects. A package listing cannot identify an active state, transition rule or synchronized playback. Keep **Browse clips**, **Observed playback** and **Authored graph** separate. The first can work offline. For observed playback require the active entity, component, controller path, time and view. Show unavailable paths explicitly.
## Vehicle spawns and seats

**Spawn point.** In `levels/mp_017/cql` follow `09fabb9d` to `cql/layer2_cql_ru`. Seven vehicle spawners there refer to the buggy. Select `2e8f3dc9-b606-49c6-87bc-4b2a5326e234` at (-353.69687, 70.43431, 262.99918). It belongs to Team2, initial delay 0, later delay 15, one simultaneous vehicle. `MaxCount` and `TotalCountSimultaneouslyOfType` are 0. Keep the automatic spawn flags and the whole transform. ServerSpawnEntity checks count limits by blueprint and ServerVehicleSpawnEntity scales the delay. A private vehicle blueprint can change which spawns share a limit.

The parent subworld owns two links. A layer 3 reference `9432c7d4` links to the spawner. Its `AlternativeSpawnPoints` output (-2001390482) targets `e41b7c28` in layer 2, at the same transform. Offer **Move linked alternate** alongside the transform. Preserve the reference registry and both cross-layer endpoints. Coordinate equality cannot identify a duplicate.

**Definition.** `vehicles/vdv_buggy/vdv_buggy` → `VehicleBlueprint d68e417f` → `VehicleEntityData 21987a58` → `Components[0] 3eebb2a5` → `VehicleConfig 1b0c018f`. Gravity multiplier 1.65 belongs to the chassis configuration. Front, rear, left and right zones each have maximum health 500 with shared damage. Disable threshold is 300. Show these independently of individual part states and physics indices. ServerVehicleEntity checks threshold crossing and excludes child zones with zero maximum health.

The installed base instance maps in MP_017 and MP_007 match at 188 entries. The updated export has 187, a different component list, `RenderVehicleMesh` false instead of true and changed `Show3pSoldierWeaponInEntry` values. Driver and gunner animation enumeration asset 357078069 becomes 351835189. Stop a saved edit for review if the version or expected field has changed. A different mount can explain these differences. A property reader can also override the stored mesh flag at runtime.

**Entries.** Walk the component tree in authored order. Collect player entries after evaluating unlock conditions. Keep the source component and the runtime index separate. Buggy driver `208d3953` has order 0, gunner `919948dc` order 1, passenger `99dc5074` order 2. A separate `SoldierEntryComponentData 82e145d6` also has order 1. It is not evidence of another selectable seat. The Viper's player entries start at 1. ServerControllableEntity assigns runtime entries. ClientPlayerEntryComponent prefers `AntEntryEnumeration.Value` over `AntEntryId`. Driver and gunner share a driver fallback but resolve to 26 and 27. The passenger uses its fallback.

**Gunner.** ServerEntryComponent assigns the entry to the parent. ServerComponent propagates it to children until replaced. Resolve the parent before assigning descendants. Part `3aa7b4b8` contains the gunner and a sibling branch `374161e9` → `894088fb` → `6a7d5996` → gun `1e362e5e`. A search under the seat alone misses it. The driver's `WeaponComponentData e80d240d` is a horn. Preserve the physical yaw and pitch constraints separately from `AnimationTurretRotationComponentData` ranges. The latter uses yaw -180 to 180, pitch -20 to 20 and `SoldierBaseIndex` 1.

The gun points to `vehicles/common/weapondata/mounted_hmg_firing` instance `78ba315a`, distinct from primary `3387f2f1`. Follow `PrimaryFire 3f6af461`. Capacity and magazines are -1. Show **Unlimited** with the stored value in Details. Rate is 550, heat per bullet 0.075, cooling per second 0.5 and penalty 1.2 seconds. Internal bullet `6ae3b4ac` has its own damage curve. A buggy-only rate change needs a separate firing branch linked from that gun. Leave its round shared unless explicitly edited.

**Upgrades.** The M1 Abrams contains 27 unlock components and eight weapon components. `c0bbb6eb` conditions `b06a095a` on `mbtsmokelaunchers 9f1c0d24`. The weapon uses `tank_smoke_firing 0ce87db2`. Offer the active equipment choice and explain inactive branches. Evaluate inversion, entry ownership and null unlocks as in ServerUnlockComponent. A list of every weapon component would misrepresent the loadout.

**Preview limits.** MapEditor rc-1 `ext/Shared/Modules/VehiclePreview.lua`, lines 399–441 and 544–558, refuses blueprint root replacement and deliberately skips networked preview. A handled result can mean that no preview occurred. Save a draft and keep the live vehicle unchanged. Explicit Apply for supported nested fields affects future spawns. Indicate the need for a respawn. `VehicleParts.lua` and `ext/Server/VehiclePartManager.lua` use a separate chassis copy and client coordination path with `project_vehicle_parts` persistence. Do not promise arbitrary structural edits, private live clones or automatic rollback of other players' vehicles.

## Acceptance and decisions

- Open Russian Assault through Conquest teams. Select rifle then grenade gadget. Keep the blueprint stable while firing and animation owners change. Remove the required unlock and verify the fallback. Compare both views during an empty and a partial reload. Record actual signals separately from clip names.
- Compare AK standard, suppressed and heavy barrel. Change only the suppressed velocity. A clean reopen must leave the base shot and heavy barrel untouched. Compare buckshot and slug after switching ammunition. Resolve the magazine modifier independently.
- Move the buggy spawner with its alternate. Reopen the parent links and verify the team, limit and transform on both records. Confirm gunner ownership on a new vehicle. Compare an already spawned vehicle with one created after an explicit change. Switch the Abrams loadout and verify smoke availability.
- For every build, remount the emitted output, resolve the exact owner and compare unchanged consumers. Verify server and client behavior before enabling repeatable Test. Source traces and the browser exercise do not establish this runtime behavior.

For weapon identity the alternatives were blueprint, unlock or equipped slot with resolved unlocks. Use the complete slot context for the active view and the actual field owner for edits. For seat ownership the alternatives were tree descendants of a seat, order number or inherited control. Use inherited control. For animation the alternatives were matching names, forcing a clip or observing the active controller. Use forced clips for inspection and controller evidence for gameplay playback.
