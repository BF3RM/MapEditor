# Gameplay and animation editors

[Workspace](README.md) · [Storage and builds](projects.md)

These are proposed tools for the loaded level. References to MapEditor release/rc-1 describe constraints and existing source code. Use [the equipment traces](loadouts.md) for field ownership, actual examples and preview limits.

## 1. Scope and ground rules

This spec covers dedicated editors for Weapons, Ammunition and Vehicles, asset inspection, individual Play, Shared Play, and an Animation editor. Other specialized editors are listed in section 9 as follow-on work.

- The editors open inside the level that is already loaded. There is no blank map and no separate
  editor launch in this phase.
- The docking host exists (`components/DockHost.vue`, `modules/DockLayout.ts`). Gameplay documents open as its tabs.
- Save writes to local SQLite. Live preview may compile a draft. Build Local Mod uses only a saved revision.

- Field labels use plain words with the Frostbite field name available in the tooltip and Advanced,
  for example "Rate of fire" over `FiringFunctionData.FireLogic.RateOfFire`. Where the engine meaning
  of a field is not known, the label says "Meaning unknown" and the value stays read-only until its encoding and safe range are known.

## 2. Shared layout

```
+----------------------------------------------------------------------------+
| Menu bar: File  Edit  View  Play   Shared Play             Save   Build     |
+-------------+----------------------------------------------+---------------+
| Asset       | Viewport (level camera, or test view)        | Details       |
| browser     |                                              | (property     |
| filter,     |                                              |  groups)      |
| type tabs   |                                              |               |
+-------------+----------------------------------------------+---------------+
| Bottom dock: Timeline | Graph | Output log | Overrides                     |
+----------------------------------------------------------------------------+
```

- Asset browser: tabs Weapons, Ammunition, Vehicles, Animation. A text filter and a "Modified only"
  checkbox. Each row shows name, blueprint path and a dot when it has unsaved changes.
- Details: collapsible groups. Each field shows the current value, the stock value on hover, and a
  **Restore** when the two differ. An edit shows at once, also while the server has not answered it. A refused
  edit goes back and the document shows the reason.
- Overrides panel: a list of every changed field in the open asset with columns Field, Stock, New,
  Scope. Clicking a row selects the field in Details.
- Tabs in the bottom dock can be dragged to any dock area. The layout is stored per user, not per
  project.

### Interaction conventions (Unreal style)

Follow the [workspace shortcuts and focus rules](README.md#keyboard-shortcuts).

| Input | Action |
|---|---|
| Right mouse held + WASD, Q, E | Fly camera |
| F | Frame selection |
| W, E, R | Move, rotate, scale gizmo |
| Ctrl+S | Save |
| Ctrl+Z, Ctrl+Y | Undo and redo your project edits across tabs. [Conflicts](projects.md#undo-conflicts) stop undo and offer the previous independent change. |
| Alt+P | Start individual Play |
| Esc | Leave individual Play. In the level viewport, cancel a gesture or release camera capture first, then step up one prefab level or clear selection at the root. |
| Double click asset | Open in its dedicated editor tab |

## 3. Override scope

Show **Scope** in Details for the selected property. Apply an unambiguous local edit directly. Ask on the first ambiguous or shared edit and list the affected uses before broadening it. For ammunition reached from a weapon, offer changing the reference on the current weapon or editing the shared projectile itself. A faction assignment offers this level and mode or all project uses. Reuse the choice only while the target and affected uses stay the same.

For a networked vehicle, separate the placement and spawner from the shared definition. Disable private definition replacement on a running instance. MapEditor cannot create that network identity from an arbitrary private copy. A placement transform or spawn delay still belongs to the individual spawner. See [vehicle spawns and seats](loadouts.md#vehicle-spawns-and-seats).

If an asset is opened from a catalog without a placement, disable placement scope and explain how to pick one. Offer Duplicate and Assign when a shared reference needs to diverge.

## 4. Weapons editor

### 4.1 Screens

1. **Weapon list** (asset browser tab). Columns: Name, Class (assault, sniper and so on), Modified.
2. **Weapon tab**, with these Details groups:
   - Identity: display name, HUD icon, weapon class.
   - Firing: rate of fire, fire modes (single, burst, auto), burst count, capacity, total magazines including the loaded one, and reload timing for the selected reload type.
   - Projectile: linked ammunition asset and muzzle velocity. Use the [asset picker](README.md#asset-assignment) to change ammunition and **Open** to inspect it in the Ammunition editor.
   - Recoil and spread: base spread per stance (stand, crouch, prone) and per state (still, moving),
     spread increase per shot, recoil vertical and horizontal ranges, recovery rate.
   - Effects: muzzle flash, sound, tracers, smoke and impact references. Preview each in isolation.
   - Zoom: zoom field of view, zoom time, sway.
   - Attachments: list of allowed attachments with the stat changes each applies.
   - Presentation: first person model, third person model, animation set (opens section 8).
3. **Inspect view**: the weapon in the viewport on a turntable, first or third person toggle,
   bounds and socket markers on, attachment slots clickable.

Current implementation. The weapon document has a parts list, the preview, a timeline or chart, and the settings of the selected part in Details. See [Opening gameplay assets](decisions.md#opening-gameplay-assets). **Sounds and effects** has a page for the sounds and one for the effects. The search in Details also finds the effects by use or name. The Effects page lists the effects of the weapon, for the player and for others, of its projectile and of its hits on each surface, and plays each of them. **Model** takes a model from Blender for held, aiming and other players, each change as one undo step (`ext/Server/WeaponModels.lua`). A player sees it the next time he takes the weapon in hand. **Motions** gives an action a motion from Blender, for first and third person (`ext/Server/WeaponMotions.lua`). It plays the motion in the preview, with the times of the weapon above it and the Blender markers below it. The socket markers of this section are not built.

### 4.2 State transitions

```
Closed -> Open(clean) -> Open(dirty) -> Saved(clean)
Open(dirty) -> Play -> Open(dirty)   (Play never saves)
Open(completed edits) -> Close -> Closed (edits retained, lock released)
Open(unsubmitted input at risk) -> Close -> Apply / Discard Input / Cancel
```

### 4.3 Acceptance scenarios

- A1. Given the M16A4 is open, when the user sets Rounds loaded from 31 to 40 and presses Save, then
  the asset row loses its dot, the Overrides panel lists one row with the chosen scope, and reopening the
  project shows the saved capacity of 40. Confirm in-game capacity separately after a build.
- A2. Submit a capacity change, close without saving and verify the lock releases without a prompt. Reopen and verify the pending capacity. Type a different value without submitting it. Cancel close to keep typing, then close with **Discard Input** and verify the submitted capacity remains.
- A3. Given a field with unknown meaning, then its label reads "Meaning unknown" and editing it is
  blocked with an explanation.

## 5. Ammunition editor

Details groups:

- For bullets, plot start and end damage per projectile against the two falloff distances. Open the firing function for shot velocity and shell count. Keep the projectile’s own speed distinct.
- Show gravity and lifetime where present. Only show surface, hit location or range controls when a resolved record owns those values.
- For missiles, show impact damage, maximum speed and separate normal and dud explosions. Open the linked explosion for blast and shockwave fields.

**Used by** names the indexed sources and their coverage. Include replacement shots from attachments. Label a partial count and never present it as a global total.

Current implementation. The ammunition document shows a **Damage** tab with the falloff chart. Weapon and ammunition documents show a **Flight** tab when the projectile is `BulletEntityData`. Flight plots the side view of a level shot from a stationary shooter with the server's bullet motion, with the selected distance, time and drop. **Play** moves the marker at flight time, except for an instant hit. It uses the weapon's shot velocity while that shot references the ammunition, otherwise the ammunition's own speed. It excludes obstacles, attachments, spread and random fuse delays. See [the Flight decision](decisions.md#opening-gameplay-assets) for the planned change from tick-dependent to constant-acceleration motion. 

The **Ammunition** part of a weapon changes, creates and compares rounds. Choosing another loaded round leaves the weapon's launch settings alone. **New ammunition** makes a bullet, a grenade, a rocket like that of the RPG-7, or a copy of the current round, and the weapon then fires it. The settings follow the type. The model of a round can be one from Blender, or a rigid mesh of the game's weapons, which every level loads. It starts where the shot starts. **Model starts at the magazine** below **More settings** moves that to the magazine joint of the weapon, for a round that starts in the middle of the view. Below **Damage** stands what a hit on the body of a soldier does, when the material of the round changes it. The chart shows the flight and the damage of a hit, beside those of one other round when **Compare with** names one. Comparing changes nothing. The flight repeats the server's steps, which was checked against measured flights of a thrown missile and a grenade. A round that a launcher steers shows **Check in Play** instead of a path. Details names the allowed attachments that bring their own ammunition or launch speed, here and on the first page of the weapon. **Use the weapon's ammunition** takes the modifiers that do so (`WeaponProjectileModifier` and `WeaponShotModifier`) out of the weapon's data, so players get the damage and launch speed of the weapon with them too. A round or launch speed that the author gave an attachment stays. Attachments with a `WeaponFiringDataModifier`, such as slugs, are ammunition that the player chooses. They keep their settings and are listed in the Ammunition part.

Acceptance:

- B1. Given ammunition shared by 4 weapons, when the user changes base damage, then the footer
  warning reads "Changes 4 weapons" before Save.
- B2. Given the damage falloff fields, then a small chart under them plots damage against distance
  and updates on each edit.

## 6. Vehicles editor

The vehicle document works like the weapon document (section 4): a list of pages on the left, the vehicle in the middle, the settings of the open page in Details. It never needs an Apply. The server knows for each value if a standing vehicle reads it while it drives. All other changes take the standing vehicles away and put new ones at the same places, with the same people in the same seats (`ext/Server/VehicleRecords.lua`, `ext/Server/VehicleReturn.lua`).

| Page | Has |
| --- | --- |
| Vehicle | One sentence about it, its most used settings and the list of all changes, each with **Restore** |
| Model | The model from Blender, its materials, and which part of the vehicle each of its objects is. Each material has a **Heat in thermal view**, 50 % at the start |
| Handling | What the player notices: top speed, time to 50 km/h, turning circle, how far it brakes. The server finds the values of the game for them. **Drives like the** takes the numbers of another vehicle. A **Test drive** measures what the vehicle reaches. **Swims** lets one on wheels or tracks drive on water. Wheels can be added, moved and removed, and each pair can steer and drive. Also the boost, how long the start takes, and the protection of jets after the start |
| Seats | For each seat if players can sit there, how far it looks, the width of its view, its camera, its sight (four sights of the game, not an own picture) and its guns |
| Damage | Health, armor for each side, and how many hits of each weapon of the level it takes. Its smoke and fire, how much its doors, windows and panels withstand, which missiles lock on to it, and the speed at which mines go off |
| Upgrades | What players can choose for it when they spawn, what players get who never chose, and what each upgrade changes: numbers, guns, smoke, flares, a jammer, the fire extinguisher or a seat. **Add an upgrade** makes a new one or takes one from another vehicle of the level. **Use in Play** gives it to the author in Play |
| Sounds and effects | The sounds of the engine, the horn and each gun: like those of another vehicle, or own WAV files for single parts of them. **Listen** plays an engine at idle and at full speed. The effects of the exhaust and the explosion, and lights that shine on the ground |
| Spawning | The places of the level that bring it, how they bring it, its name and icon in the game, and if a team can spawn on it. **Its wreck** can be the wreck of another vehicle of the level. **Show** looks at a place from a free side. **Add one at the camera** makes a new place on this map, which you can move and remove |

**More settings** on a page has the other values of its records under their names in the game. **All records** has every value. A value that the game never reads says so.

**Seats and exits.** An author can add, remove, name and reorder the seats. The first seat always drives and stays the first. A copied seat has its own gun and turret, but nobody sees the second turret until a model from Blender has one. A seat without a gun can let the soldier use his own weapon. When only an upgrade gives a seat its zoom, as for the driver of a tank, **Everyone can zoom** makes the seat independent of the upgrade. A gun of any vehicle of the level can replace the gun of a seat or come beside it, together with the first gun or with its own number key. In the picture a handle moves the open seat, or the open place where people get out. All seats share these places. The edits are in `ext/Server/VehicleSeats.lua`.

**How the soldier sits.** A seat can have the pose of a seat of any vehicle of the level, or an own pose or motion from Blender. The camera of the seat moves with him. The game does not draw the soldiers in a tank or another closed vehicle, and the page of the seat says so. With another pose the soldier is seen. The poses of such a seat leave the camera where it is. Poses are for closed seats and for seats where the soldier uses his own weapon. The game has a fixed number of poses, so a level has room for as many own poses as it leaves poses unused, and the editor refuses one more. A driver with a new pose no longer turns the steering wheel, and the wheel stays in its place. The edits are in `ext/Server/SeatPoses.lua`.

**The guns of a seat** have the same settings as a weapon that a soldier carries: how they fire, what they fire, reload, heat, spread and the shake of the view. The game reads most of them from a standing vehicle. The fire mode, the rounds loaded and the number of magazines need a new vehicle. Below the picture are the flight and the damage of the round with **Compare with**, and the times of a shot and of a reload with marks to drag. A gun can fire another round of the level or **New ammunition**. A change of a round that other vehicles use too is only for this vehicle. A round starts in the middle of the view or, with that setting off, at the gun. From the gun the author can move the start. The page leaves out what only a soldier does, such as the pump of a shotgun, and what the game cannot do on a vehicle: a player cannot switch the fire mode there. **Sounds and effects** has its effects: at the muzzle, seen from inside and from outside, when it overheats, of the round and where it hits. The game hides quiet sounds while a loud gun fires, so an own recording for a hit can be hard to hear. **Position** shows a handle at the muzzle. Another effect or a changed effect is only for this vehicle.

**Upgrades.** Vehicles of the game share a list of upgrades. A vehicle whose upgrades change gets its own list, with its own name in the deployment screen, and players choose for it alone. A player who had chosen an upgrade that is not allowed any more keeps it until his next spawn, and then gets the first one of its group. When the author changes the upgrades while he drives in Play, the display of the vehicle can still show SMOKE READY until the next Play. The game takes at most 36 choices from a player for all vehicles of a level together, and the editor refuses a change that needs more. An upgrade of another vehicle comes with its guns and numbers, but not when it is a part of the body of its vehicle, such as reactive armor. A gun, and each seat but the first, has **Who has it** on the Seats page: everybody, or the players with or without one upgrade. The lists are in `ext/Server/VehicleUpgrades.lua`, and `ProjectLevel.SetUpgradeTables` puts them into the deployment screen.

**The graph.** **Graph** beside the name opens the objects and parts of the vehicle and their wires. An author can add, wire, copy and remove them. For example, **OnPlayerEnter** of a seat can start a delay, and the delay can switch on a light. A wire that can never work is refused with the reason. Seats and guns are added, removed and moved on the Seats page, so a part that carries one stays where it is. The pages do not touch what was made in the graph. Ctrl+C and Ctrl+V copy objects with the wires between them, also from another graph. Ctrl+click selects more than one, in the graph and in the list. A part comes with everything below it. Drag a part onto another one in the list to put it below that one. It then moves with it. When the other one is below the part, the two change places. A selected part gets a box in the level, on every vehicle that has it (`ext/Client/SelectedParts.lua`). The edits are in `ext/Server/GraphEdits.lua`.

**A vehicle that hovers.** Any vehicle can fly like the drone MAV. On a level that has the MAV:

1. Open the graph of your vehicle and select **Vehicle Config**. Add two elements to **Stabilizers**, one with SPPitchAngle and one with SPRollAngle, each with Strength 10 and **Advanced** on. The editor refuses the engines of the MAV in a vehicle without stabilizers.
2. Open the graph of the MAV. Select both engines in the list, the second one with Ctrl+click, and press Ctrl+C. In the graph of your vehicle, select Body, press Ctrl+V and then remove the old engine.
3. Select **Vehicle Config** again. Set **Gravity Modifier** to 1 and turn off **Use Gearbox**. With the gearbox the key for down moves the vehicle up. Set **Center Of Mass Handling Offset** to minus **Center Of Mass**, else the vehicle leans while it flies.
4. Select **Motion Damping** and set **Linear Modifier** to 1, 1, 1. Without it the vehicle never slows down. A higher number makes it slower.
5. Select the first seat. At **Input Concept Definition** choose **Replace** and `venicemavinputconcepts`. The player then flies with W, A, S and D, turns with the mouse, and goes up with Space and down with Ctrl.

**SP Forward Strength**, **SP Sideways Strength** and **SP Vertical Strength** in the config of the first engine set the speed. **Force Magnitude Multiplier** in that of the second engine sets how fast it turns. If the vehicle hardly turns while it flies, turn off **Enable New Helicopter** there. With the values of a new engine config, that setting cuts the turn to a fifth from 20 km/h on.

**What a vehicle cannot lose.** The game crashes when a vehicle lacks some of its parts or values, for example its first seat, an engine for its wheels, the config of an engine, or the stabilizers of the MAV's engines. The editor refuses each change that takes one of them away, also a paste, an undo and a value of one placed vehicle, and says what is missing. When a project from before has such a vehicle, it spawns without its changes. The project keeps them, the Output Log says what is missing, and they work again as soon as you add it. Until then the level cannot be built. The rules are in `ext/Server/VehicleNeeds.lua`.

**A part that opens with a key.** A door, a flap or a ramp turns on a hinge while a player holds a key:

1. Select the part in the graph and add a **Child Component**. It starts at the place of the part. Drag the part onto it in the list, and the two change places. If the origin of the part is not at its edge, move the Child Component to the edge before you drag.
2. At **Moving Body** choose **Set** and **Child Rotation Body**. Open it and set **Rotation Input** to the key, for example EIAReload for R, and **Rotation Axis** to 0 for a flap or 1 for a door. Turn on **Use Angular Constraint** and set **Angular Constraint Min** to -90. Turn on **Use Linear Input**.
3. Set **Mass** and **Inertia** to 100, **Force Modifier** to 78500, **Reset Force Modifier** to -78500 and **Reset Force Input Threshold** to 0.1. Turn on **Use Angular Momentum Threshold** and set **Angular Momentum Threshold** to 157.

A hinge below Body listens to the driver. For the key of a passenger, put it below the part that holds his seat.

**What a graph can have.** **Add** in the graph of a level, a prefab, a placed object or a vehicle lists what the game puts there, most used first, and below that other logic with a mark such as "Not used in original vehicles". For a vehicle the list also has the parts that the game puts below the selected part. An object that does not work without a value says what it needs, and the next list has the objects of this level to take it from. **Add component** in Details of a vehicle does the same as the graph. The lists are in `ext/Shared/GameData/GraphTypes.lua`. `tools/graph_types.py` makes them from the data of the game, and `tools/graph_types.json` has what a test in the running game found.

**Lists and references.** Every list in Details has **Add**, and each element has Remove and two arrows that move it. An empty reference has **Set**: a new record of a type that the game has there, or one that the level has. Details of a vehicle also changes the data behind a reference. When other vehicles use that data too, this one gets a copy of its own.

**What a change is for.** The menu beside the name of a stock vehicle says it: the stock vehicle, only this map, or only one place. A prefab that the level has twice is one place with two spots, and both change together. The last two move the changes to a new vehicle that spawns there. **Duplicate** makes a new vehicle that spawns nowhere until a place gets it. In a built mod the points and statistics of a player count a new vehicle as the one that it was made from.

**New vehicle** starts from a vehicle of this map or, when you search by name, kind or map, from any vehicle of the game. A vehicle that was made and undone keeps its open document. Its tab says that it is removed, and the document says that Redo brings it back.

**From the level.** A click on a vehicle selects it, and **Open in Vehicles** in Details or in the menu of the right mouse button opens its document. A copy of a vehicle (Ctrl+D, or copy and paste) is a new place beside it with the same team and delay. A vehicle at a place that you added can be moved and deleted in the level, and its place goes with it. Under **Properties** in Details, a value of a vehicle that you placed is only for this one, and shows in Test Build and in the built mod. Its arrow goes back to the value of the vehicle. For a vehicle that comes at one of its places, a value there changes all vehicles of this kind.

**The picture** shows the body with the guns and tracks that are models of their own. The numbers are the seats. **Seat** and **Behind** look through the cameras of the open seat with their real width of view. **People** puts a soldier into each seat in which players see him, with its pose and without a weapon, and **Motions** plays the poses that move.

The files are `WebUI/src/script/modules/Vehicle*.ts`, `WebUI/src/script/components/EditorComponents/Vehicle/`, `ext/Server/Vehicle*.lua` and `ext/Client/VehiclePlay.lua`. The settings that a page shows by name are in `VehicleFields.ts`. The names of the values that nothing reads are in `VehicleRecordFields.ts`.

## 7. Inspection and Play

### 7.1 Inspect

Inspect frames the asset. Toggle bounds, sockets and collision independently. Edit supported fields in Details against a draft. Show unsupported fields as read-only with a reason. Scrub linked animations and change attachments without possessing the object.

### 7.2 Independent Play

The **Play** action starts the individual asset test described below. Each editor can enter and leave independently. Others can keep editing. On exit, clean up only that participant's test entities and restore their editor view.

Prefer visible isolation if it can cover physical contact, damage and destruction. For the initial design, individual Play uses the running level’s shared simulation. Show **Others can interact with this test** before spawning. Other participants can watch, interact and keep editing. Reserve **Shared Play** for putting the entire session into gameplay.

The server entity factory binding uses the active destruction manager even when network identity changes. Vehicle contact and explosions apply damage separately. Explosions also call `applyCrater`. Terrain::resetModifications clears the terrain modifier database as a whole. A per-player rollback across these paths has not been demonstrated.

Track temporary entities by participant. On exit, release any occupants before removing a temporary vehicle. Keep gameplay damage separate from project records. Never restore an old level snapshot over newer edits or erase another participant’s active test. Leave shared damage in place until the last participant exits or a [world reset](#75-reset-world) completes.

1. Press **Play** (Alt+P). Show the asset name and whether the test uses unsaved edits.
2. Pick a valid spawn position in the existing level. Show a temporary footprint and explain blocked spawns. On confirmation, spawn a temporary soldier with the weapon or a temporary vehicle with the user seated.
3. Input goes to the game. Press Shift+F1 to use the overlay. Offer **Exit** (Esc), **Reset own test**, **Camera** (first person, third person or free camera) and **Spawn target dummy**. For weapons expose aim, reload, fire mode, recoil trace, spread, impacts and distance. For vehicles expose seat switch, turret limits, wheel contact, suspension travel, damage zones, part health and reset. Keep overlays local and off unless requested.
4. Esc ends the individual test and returns that editor to their previous camera position.

The weapon editor has steps 1, 3 (input, Shift+F1 and Esc) and 4. It chooses free ground below the camera itself and starts without a footprint or a confirmation. An author who has not deployed in this level yet plays with the first kit of the own team, here and with a vehicle. A soldier that dies in Play comes back at the start position with the weapon. When Play ends, the author gets the earlier soldier back. The test tools of step 3 are not built.

The vehicle editor plays a vehicle in the same way (`ext/Server/VehiclePlay.lua`, `ext/Client/VehiclePlay.lua`). A new vehicle stands on free ground before the camera, a boat on water, and a jet flies 250 m above the ground. Without free ground there, it stands where this vehicle spawns in the level, else at the nearest place where another vehicle spawns. The author sits in its first seat. F1 to F8 change the seat. **Home** makes a fresh vehicle at the start. **B** puts the original beside it and the author into the other one. A page can ask for slow motion, which counts for the whole server, and for a shot at one side of the vehicle with a projectile of the level. When the vehicle is destroyed, a fresh one comes at the start after 2 seconds. When Play ends, its vehicles and wrecks go, the time is normal again, and the author gets the earlier soldier back, also in a vehicle.

After a change that only a new vehicle has, the vehicles of Play come back at the start, with the same people in the same seats.

Rules:

- Temporary entities are never written to the level and never appear in the level hierarchy or in Save.
- Play uses unsaved edits. It never saves.
- If spawning fails, Play does not start and the Output log shows the engine error text.
- Resolve the temporary asset identity on the server and participating clients before spawning it. Leave existing placements and shared definitions unchanged. If a draft cannot be registered, identify the missing dependency.

Acceptance:

- D1. Given a dirty weapon, when the user enters Play and fires, then the edited rate of fire is
  used, and after Esc the asset is still dirty.
- D2. While one participant drives a test vehicle, another moves a prop and a third starts Play. On driver exit, the vehicle disappears. The prop edit and the other test survive.
- D3. In third-person Play, use the configured reload and fire mode bindings. The test and camera stay unchanged. Press Shift+F1 and choose **Camera → First person**. Verify the first-person model appears.

### 7.3 Shared Play

Use **Shared Play** to test objectives, game modes and complete matches together. Any editor can request it. Show everyone the requester’s name, time remaining and **Cancel**. The server runs one countdown for the session. Editing continues during the countdown. If anyone cancels, dismiss it for everyone and leave the workspace unchanged.

At expiry, pause level editing and start gameplay from the last completed operations accepted by the server. Preserve unfinished input as drafts for each author. Never commit a partial drag or brush stroke to start the session. If a draft cannot be preserved, cancel the transition and identify the affected editor. Starting Shared Play does not create a saved revision.

Anyone can switch between playing and spectating without interrupting other participants. In either view, open the editor overlay to inspect entities, follow live graph activity and select properties for **Keep Changes**. Level editing remains paused.

Any participant can request **Return to Editing**. Show the requester, countdown and **Cancel** to players and spectators. If anyone cancels, keep gameplay running and retain pending **Keep Changes** choices without writing them to the project. At expiry, preserve the selected changes before resetting the simulation. Restore each participant’s editor view and pending drafts, then resume editing. Leave match progress, damage and temporary entities out of the project.

### 7.4 Keep Changes

Select objects during Play and choose **Keep Changes** to capture their current transforms or other supported properties before the simulation resets. Show the destination placement for each object. For example, a parked vehicle can update its original placement when that mapping is known. A temporary test vehicle has no destination. Never move a spawner or change a shared blueprint by inference.

Apply the captured values through the normal editor locks and conflict checks. In Shared Play, wait until editing resumes. Record the operation in the author's undo history and the server recovery log. Ctrl+S still creates the project revision. Preserve explicit edits made through Details independently of this action. Discard all other gameplay state without a review dialog.

### 7.5 Reset World

Reset shared gameplay damage automatically when the last individual Play participant exits or disconnects. Check the active participant count on the server. Ending Shared Play uses the same reset after its return countdown. Spectating during Shared Play does not end the session.

During testing, anyone can request **Reset World**. Show the requester, countdown and **Cancel** to everyone, including editors outside Play. Cancellation leaves gameplay and pending **Keep Changes** selections intact. On expiry reset gameplay state and continue testing. A manual reset does not return participants to editing. If testing ends during the countdown, perform the automatic reset once.

Preserve values explicitly captured through **Keep Changes** before clearing damage. Run the normal ownership and conflict checks before applying them. In Shared Play defer application until editing resumes. Restore damaged buildings, vehicles and cratered terrain from the current authored state, including edits completed during Play. Leave unfinished drafts, locks and undo history intact. A reset creates no project revision.

Verify with two participants testing while another editor moves a building and sculpts nearby terrain. Damage the building and make a crater. Check that one participant leaving and a cancelled manual reset both preserve damage. Complete a manual reset and confirm the new placement and sculpt remain on every client. Repeat with the last participant exiting. Verify collision as well as appearance. The engine reset path still needs in-game verification.

## 8. Animation editor

The release contains tools for decoding Ant clips and round trip checks using Universal Scene Description (USD). Inspect channel to bone mapping through
`AnimationAsset.ChannelToDofAsset` and unresolved channels kept as indexed names
(`MapEditor/tools/usd/antanim.py`, `MapEditor/tools/usd/antanim_roundtrip_test.py`). Live playback of edited clips in the game is a
proposal.

### 8.1 Screens

For [vehicle animation](animation-editor.md#open-a-vehicle), open the selected action and its relevant tracks. **Full Timeline** shows the entire vehicle at the same time.

1. **Clip view**. Viewport shows the skeleton and linked models. Bottom dock shows the Timeline:
   - Tracks: one row per bone, grouped by body part. Unresolved channels show as "Channel 37 (bone
     unknown)".
   - Transport: play, pause, step frame, loop, speed (0.25, 0.5, 1, 2).
   - Keys can be selected and inspected. Curves open in a side panel. Send source pose edits back through Blender. Keep unmapped tracks intact.
2. **Graph view**. Bottom dock Graph tab shows the animation state graph for the selected asset:
   states as nodes, transitions as edges, blend controllers as nodes with their input signals.
   Open [recognized controller groups](animation-editor.md#full-controller-reconstruction) collapsed. Expand them to inspect and edit exact operations. Selecting a node shows its fields and native identity in Details.
   - Double-click a transition to open its rule graph. Show source, destination, boolean conditions, priorities, blend time, interrupt policy and live values. Use the same typed wire, breadcrumb and undo interactions as materials. Keep observed runtime values separate from editable defaults.
   - Opening Reload from a weapon lists tactical, empty and stance-specific bindings where known. Choose an action exported from Blender, preview both perspectives, check event timing, then confirm the replacement. Blender remains the source of keyed animation. The graph and clip bindings live in MapEditor.
3. **Links panel** (right dock tab). Fields:
   - First person hands model.
   - First person weapon model.
   - Third person soldier model.
   - Third person weapon model.
   - Attach socket for each weapon model (picker from the skeleton).
   - **Compare views** synchronizes action time. Resolve the hands, weapon and magazine through each view’s own bindings. Show [Shared, Linked or Independent](animation-editor.md#editing-both-perspectives) beside each editable property. Synchronizing playback leaves the edit scope unchanged.

### 8.2 Timeline markers and transitions

- **Gameplay** markers edit the same fields as Details. Enable dragging when the field and owner are known and editable. Show the field and preview the timing of every affected action before applying. For the base AK-74M, changing **Ammo loaded** edits `ReloadThreshold` for both empty and partial reloads.
- **Animation** markers belong to the clip. Inspect them here and edit them in Blender.
- **Observed** events show what the engine reported during playback. Keep these read-only.

Select an outgoing edge or the end of an action to **Preview Blend**. Label this as a manual preview. Fire, Reload and Sprint send inputs to the controller. Highlight and log only transitions the engine reports as taken, in execution order. Show the measured blend as an overlap between state bars when available. If only the current state is known, show it without guessing the transition.

### 8.3 State transitions

```
No clip -> Clip loaded -> Playing <-> Paused
Playing -> (observed blend) -> Blending -> Playing(new state)
Playing -> (rejected input) -> Playing(same state)
Any -> Edited(dirty) -> Saved
```

### 8.4 Acceptance scenarios

- E1. Given the AK-74M reload clip, when the user opens it, then the hands and weapon models are both
  shown and move together with Linked on.
- E2. Given Linked off, then only the hands move and the weapon stays at its bind pose.
- E3. Preview a reload blend, then send a rejected Reload input. Neither adds a transition to live history. When the controller takes the transition, show the reported edge and any measured blend overlap.
- E4. Given a channel whose bone is not resolved, then it is listed as "Channel N (bone unknown)" and
  its raw samples survive a save and the track cannot drive an unidentified bone.
- E5. Given an untouched clip, when it is saved and reloaded, then its data is identical. Use the release round trip test as a starting point and check the native clip separately.

## 9. Follow-on editors (brief)

Each uses the same dock layout, scope selector, Save and Build behaviour.

- **Soldiers** follows team, kit, active equipment and appearance. [Linked playback](loadouts.md#linked-playback) requires the weapon and both soldier skeleton maps.
- **Destruction** distinguishes static health states, breakable parts and replacement prefabs. [The prop examples](field-notes.md) define isolation and reset requirements.
- **Particles**: built. An effect opens as a document with a preview, a timeline and the values of the selected
  emitter. A repeating preview is not built.
- **Audio**: sound asset list, preview button, volume, pitch, attenuation distances, a 3D marker for
  the attenuation radius in the viewport.
- **Environment**: visual environment layers with priority, sky, fog, sun and tone mapping groups.
  Fact: MapEditor already knows `VisualEnvironmentBlueprint` (icon in
  `MapEditor/WebUI/src/icons/types/`).

### Destruction preview

Open on the intact building with all overlays off. Select a part in the viewport to inspect it in Details. Offer separate toggles for **Exploded View**, **Structural Support**, **Collision**, **Damage States** and **Debris**. Exploded View separates parts for inspection only. Keep the original transforms for physics and saving.

With **Structural Support** enabled, select a part to preview what would happen if it broke. Label the view **Prediction**. Color the affected geometry and show a legend for **Lost support**, **Breaks with a neighbor** and **Both**. Show each reason in Details. Count a part once even if both reasons apply. Label observed outcomes **Simulation results** and keep them separate from predictions.

**Show Connections** reveals selectable lines. Select a line to inspect its endpoints and edit supported connection properties. Select a part to change **Fragile**. Highlight every neighbor that change affects. Keep fields read-only when the writer cannot preserve the [native contacts and fracture data](field-notes.md#what-the-editor-can-preserve).

Suggest **Breakable** for suitable geometry. Artists can enable it in Blender or MapEditor. On first enable, generate connections from the contact geometry (Rime `docs/formats/destruction.md`). If Blender sends a new asset with the setting enabled, generate the initial connections on import. Reimporting the asset or deleting the last connection leaves **Breakable** unchanged and never triggers regeneration.

To revise one region, select its parts, adjust the contact tolerance and choose **Regenerate Connections**. Preview additions and removals, including contacts with neighboring parts outside the selection. Leave connections between unselected parts untouched.

In **Structural Support**, highlight suggested foundation pieces separately from confirmed fixed supports. Let artists accept or dismiss suggestions per part. Until accepted, a suggestion has no effect on simulation or export. Artists can set or clear **Fixed support** in Blender or MapEditor. Match those choices by part key when syncing. Regenerating connections leaves them intact.

Artists can add or remove individual connections. Preserve manual additions, edits and removals unless the artist explicitly chooses to replace them. The project needs to remember deleted contacts so regeneration cannot silently restore them. On reimport, match parts by persistent key and flag manual edits with missing endpoints for review.

Run the destruction toolbar in an [isolated simulation](field-notes.md#preview-save-and-verification). **Break Selected** forces a part to break, bypassing normal damage rules. **Apply Damage** lets the artist aim a bullet, place an explosion or direct a vehicle impact. Show damage, radius and direction where the source supports them. **Slow Motion** and **Step** affect only the preview.

**Reset** restores the intact preview from the current draft. **Replay** resets first, then repeats the scenario against that draft. Keep the sequence, timing, target part keys, model-space hit positions and damage settings. If an edit removed a target, ask the artist to pick its replacement. Replay repeats the inputs. Physics can produce different debris paths. Keep simulated damage and debris out of the saved asset.

### Debris and fracture presets

Select a part and choose a material preset such as **Concrete** to generate fragments and assign effects. Preview the break in the destruction viewport. Adjust the fracture pattern and fragment sizes, or select hand-authored fragments from Blender. Disable generation controls while using authored geometry. Changing presets must preserve that geometry.

For either source, edit physics, lifetime, effects and replacement meshes. Keep the intact part’s collision separate from the debris cluster (Rime `docs/formats/destruction.md#dynamic-fracture-and-cluster-construction`). **Save as Preset** makes the settings reusable on other assets. Share presets and their dependencies across projects through linked bundles.

### Game mode editing

Show the active mode beside the [editing layer](projects.md#level-and-mode-scope) in the level toolbar. Default objectives and spawns to their mode. Default buildings to **Shared level**. The terrain tool (Rime `docs/formats/terrain.md`) edits the level terrain independently of the object layer. In Conquest, select a capture point to move it, resize its capture area or change its initial owner. In Rush, select a sector to inspect its M-COM stations and progression. **Open in Graph** selects the corresponding logic in the EBX editor. Keep ordinary property edits separate from switching the active mode.

Browsing available modes leaves the session running. **Switch to Rush** requests a server load of the current level with Rush selected. Show who will be affected and protect unsaved changes before the reload. Keep the requested mode marked as pending until the server confirms the loaded map and mode. Refresh the object list, teams and tools from the newly loaded data. Restore the camera and only restore selections that still resolve. If loading fails, show the actual session state and retain the draft.

MapEditor's `ext/Server/ProjectManager.lua` can use `mapList.restartRound` when the map name matches and load injection is off. That branch does not compare the mode. Bypass it for a mode change. Hiding layers only changes visibility, and restarting the current round does not specify a new mode. Recheck [terrain availability](projects.md) after the load.

## 10. Save and Build

- **Save** (Ctrl+S) includes everyone's completed edits in one [project revision](projects.md#continuous-recovery-and-explicit-revisions). Show the saved revision and time. Keep later edits marked pending. On failure retain all pending edits and show the error in the Output Log.
- **Build Local Mod** is a separate menu entry. It lists the assets that need a Rime build
  (for example edited animation clips or meshes), with a Build button. Progress shows per asset.
  Use the saved revision and the server-owned RimeREPL path in [the project contract](projects.md).

Current implementation. **File > Save and Build Mod** saves the project and builds it in one step. **File > Test Build** plays the project on the loaded level, after a build when the project has changes that no build has. The test of a new map only saves the project first and does not write the mod folder. **File > Export Selected Asset as Mod** packages the focused Blender import alone for the loaded level. The per-asset list and progress above are not implemented.

## 11. Known limitations and unknowns

- The current networked vehicle path supports recording overrides. Live preview is skipped. See sections 3 and 6.
- Writer support for each gameplay asset needs confirmation before enabling Build for it.
- Live playback of edited animation clips in the running game is not verified.
- Many weapon, vehicle and graph fields have no confirmed meaning. Weapon and ammunition documents list them read-only
  under **Advanced** with the field path and "Meaning unknown" instead of a guessed label. A field gains a label and
  editor only after an engine reader confirms its meaning and encoding.
- Field paths given as examples in this document show the labelling format. They are not checked
  against the type database (`MapEditor/tools/hashes/bf3_type_layouts.tsv.gz`).
