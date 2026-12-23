# Animation editor for weapons and vehicles

**Design, partly implemented.** Rime's `inspect_animation` command reads the animation projects, packages and references of a mounted partition and writes `inspection.json`. The **Animation** tab of a weapon or vehicle document (`WebUI/src/script/components/EditorComponents/GameplayAnimation.vue`) shows that inspection, the clip timing markers with the gameplay fields they map to, and recordings from the running game. Editing controllers and clips is not implemented. Start by tracing a gameplay action through a real weapon or vehicle. An artist needs to see which controller moved the hands, which rig moved the magazine or steering wheel, and which events the game supplied. Build the [shared graph editor](materials.md) around those answers. Keep Blender as the source for clips, skin and bind poses.

The current animation writer (Rime `docs/formats/animation.md`) produces a self-contained model animation set. Weapons and vehicle occupants also use the shared animation project, streamed packages, gameplay signals and component transforms. Being able to play an exported clip on a prop does not establish that it will play on the equipped weapon or the soldier in a seat.

## Evidence and open questions

The data checks read the installed base data, without the update packages, with RimeREPL: the MP_007 main and Conquest Large bundles, Globals, MPChunks and Weapons. These checks cover data and runtime behaviour. The gameplay scenarios were not run and no animation was replaced.

### How does the game choose a weapon and its clips?

The AK-74 gives a reproducible case. Follow the weapon data from `weapons/ak74m/ak74` through the active weapon state, including active modifiers. Keep these relationships separate.

| Lookup | Result from this installation | Editor consequence |
| --- | --- | --- |
| `Mesh1p` and `MeshZoom1p` | Both resolve to `weapons/ak74m/ak74_1p_mesh` | Show the zoom slot as shared. Changing one assignment need not create a duplicate mesh. |
| `Mesh3p` | `weapons/ak74m/ak74_3p_mesh` | Resolve third-person bindings independently. |
| `AnimBaseSet` and `AnimationData` | `wabsRif` and `animations/antanimations/ak74` | Load the weapon family and the clip package. |
| `Weapon.AssetId` | `357087606` resolves to project 0, package 340, key `0x8b976` | This selects the shared `WeaponAsset` named `AK74`. It is not a clip index. |
| `animations/antanimations` project | Package 340 is `s_BasicAssets`. The project also names `ak74` at slot 2. | Keep project package order and distinguish project entries from standalone partitions with the same name. |
| Shared static bank | The `AK74` object has record index 10171 and key `0008B976000000000000000000000000` | Preserve both key and position. Never substitute one for the other. |

AnimationManager uses the project selector, the package array and the low bits of the reference. `-1` is null and `-2` is reserved. For other references, reinterpret the value as an unsigned word. The project is `(word >> 30) & 3`, the package slot is `(word >> 20) & 0x3ff` and the index is `word & 0xfffff`. The project comes from the level's `AntProjectAssets`, stored by `ProjectId`, so a later project with the same id replaces an earlier one. A missing project, an empty or out-of-range slot, or a package whose bank is not loaded ends the lookup with null. Never fall back to another bank. AntResourceSystemHelper finds the loaded bank by package name, ignoring case.

In a non-static bank the index is first a registration ordinal. AssetBank keeps its assets in the order `BaseAssetResolver::InternalOnReceive` registered them, which is the stream order of the records that created successfully. That function skips a record whose static-bit key is already registered and a record without a factory, so a stream index is only a predicted ordinal. Only when the index is past the bank's asset count does the manager ask the resolver, which treats the index as a key. A static bank has no ordinal vector and always goes to the resolver. The resolver puts keys with bit `0x80000` in static storage, whatever bank they came from, and keeps the first registration. Other keys go to bundle storage, where a later registration replaces an earlier one. Imports between bank records use the same key lookup directly, never a slot or an ordinal, and request an interface from the target. Use the shared bank key and import rules (Rime `docs/formats/animation-bank.md#package-prefixes-for-existing-project-banks`) for those keys. Do not copy the numbering rules from a private animation set.

The AK-74 package partition alone did not supply its stream. Mounting `win32/mpchunks` made chunk `359d499b-a306-63ae-f337-143952f8b7f7` available. Rime reported 38 objects, 34 decoded clips and no failed decodes. Its type summary lists 10 frame animation assets, 24 compressed Dct animation assets and 4 raw assets. No state machine appears in that package. The decoder's count alone cannot describe all objects.

For example, the following records both display as `M26_Reload Anim`. Each refers to the same channel map, which resolves to a `ChannelToDofAsset` in the static bank. That object maps animation channels to degrees of freedom on a rig.

| Bank index | Object key prefix | Animation identifier | End frame | Decoded keys |
| --- | --- | --- | --- | --- |
| 10 | `000006CC` | 3336159933 | 85 | 74 |
| 12 | `00000882` | 3336159878 | 110 | 95 |

Keep timing, trim, cycle, additive flag, channel map and key times with the binding. Do not infer the view or reload type from the name, key count or duration. Even an animation identifier can repeat. The two `M320_Fire Anim` records in this package both use `1405246944`. Identify a use by its owning package, object key and incoming controller reference. Show the labels and numbers in Details only when useful.

### Which system moves the weapon, hands and attachments?

1. ClientSoldierWeapon builds view-specific animation objects. It reads state configuration or a modifier override. Its first-person resource request uses the blueprint name with `_SoldierWeaponBundle`, state hashes and enabled socket asset hashes. On this mount the named bundle is `win32/weapons/ak74m/ak74_soldierweaponbundle`. Distinguish a missing asset from first-person resources that have yet to stream.
2. AnimatedSoldierWeapon::getAntWeaponInfo resolves the weapon and class enumerators. ClientSoldierWeaponsComponent::selectWeaponAnimation writes chooser and class signals and updates the weapon selection signal on both available animatables. The server weapons component also resolves weapon information.
3. Gameplay callbacks supply deploy, undeploy, quick switch, fire modes, reload, per-round reload, bolt, pump and aiming signals. Fire logic, magazine state and modifiers affect these values. The weapon handler selects the active view and weapon state. A graph may react to a shot. The graph must never award ammunition or create another gameplay shot.
4. SoldierEntityRenderer takes the weapons component's `WeaponSkeleton` and obtains a subset of the soldier's bone transforms for the skinned weapon draw. It also draws attached skinned and rigid meshes. The socket and projectile bone lookups in `ClientSoldierWeapon` use the separate view rigs. Show the resolved bones, bind offsets and active view in the editor.

The shared bank includes `1P_RifleHandlingStateFlow`, `3P_Master_WepHandlingStateFlow`, `3P_Wep_Master_Rifle_M26_ReloadBlendArray` and layered controllers. These names are useful search entries. They do not prove which branch reached either M26 clip. **The missing evidence is the active path from the soldier's root to the selected clip in each view.**

### Which parts of a vehicle use animation?

ClientVehicleEntity creates the exterior mesh and, when supplied, a cockpit from a mesh proxy blueprint. Its mesh selection checks first-person mode and the available cockpit. A cockpit can be absent. The occupied entry and camera determine what can actually be seen.

| Blueprint inspected | Observations from the mounted data | First check |
| --- | --- | --- |
| `vehicles/vdv_buggy/vdv_buggy` | Three player entry components, an animated driver and an animation turret rotation component. No cockpit mesh reference. | Driver, passenger and gunner assignments, steering and exterior pose |
| `vehicles/m1a2/m1abrams` | Three player entries and no cockpit mesh reference | First-person camera, external hull and turret, occupant visibility |
| `vehicles/ah1z/ah1z` | Cockpit `vehicles/ah1z/ah1z-cockpit`, two player entries and two rotor components | Pilot, gunner, cockpit visibility and rotor model switch |
| `vehicles/f18-f/f18` | Cockpit `vehicles/f18-f/f18_cockpit` and one player entry | Compare pilot pose and cockpit with the exterior |

Trace the occupied player entry on entry and seat change. It uses `AntEntryEnumeration` when present, otherwise `AntEntryId`. It sends the selected entry and separate first- and third-person visibility flags to the soldier listener. Follow the actual component references and entry order. The similarly named text field alone cannot identify the role.

ClientAnimatedDriverEntity can drive brake and clutch on the first-person actor, speed and boost on both, and movement state on the third-person actor. Bindings are optional. The sampled buggy has `-1` for driver speed and movement state. Show those as unbound. Do not manufacture a speed input because the class has that field. Trace steering and the wheel transform separately.

The buggy package contains named driver, turn, passenger, gunner and death poses. It stores 9 animation objects. Rime reported 3 decoded clips. The AH-1Z package contains `AH1Z_Gunner1p_Pose Anim` as well as pilot and gunner records. The F-18 package contains two animation objects and Rime reported zero decoded clips with zero failures. Distinguish missing payload, unhandled codec, unresolved channel map and a usable clip in the browser.

Mechanical parts can have their own drivers. RotorComponent updates rotation and switches physics parts between the low and high speed models. ClientAnimationTurretRotationComponent selects a reference frame depending on the occupant view and component hierarchy. Identify the owner of each transform before enabling animation on that channel. A clip must not compete with steering, aiming, suspension or physics for the same transform.

### Reproduce the asset checks

Use a fresh session with the base game selected. The commands below exist in the inspected Rime build. Write outputs in a scratch directory. The dedicated weapon bundle is included for resource inspection. The animation chunk in this sample was already available after mounting MPChunks.

```text
mount_sb win32/levels/mp_007/mp_007 false
mount_bundle win32/levels/mp_007/mp_007
mount_bundle win32/levels/mp_007/conquest_large
mount_sb win32/globals true
mount_sb win32/mpchunks false
mount_sb win32/weapons false
mount_bundle win32/weapons/ak74m/ak74_soldierweaponbundle
dump_partition_json weapons/ak74m/ak74 weapon.json
dump_partition_json animations/antanimations project.json
dump_animation_bank animations/antanimations/s_basicassets shared.json
dump_animation_bank animations/antanimations/ak74 weapon-bank.json
dump_partition_json vehicles/vdv_buggy/vdv_buggy buggy.json
dump_animation_bank animations/antanimations/b_vehicle_vdvbuggy buggy-bank.json
dump_partition_json vehicles/ah1z/ah1z helicopter.json
dump_animation_bank animations/antanimations/b_vehicle_ah-1z helicopter-bank.json
```

The current bank report shows object names, types and selected fields. Extend the Rime bank reader to return typed references and their target interfaces before using it as a graph importer. The existing reader discrepancies (Rime `docs/formats/animation-graphs.md#rime-checks-before-enabling-export`) affect direct clip subjects, loop subjects, initialization parameters, blend overrides and mixed tags. Read the actual layout and its implemented interfaces. Preserve unknown objects and links. Never synthesize empty states for an unknown controller.

## What must be proved before enabling editing

Start with read-only observation. Rime can discover candidates offline. The running game must confirm which ones were used. Record a small capture per action with the selected blueprint, active state or entry, view, modifiers, skeleton, root, controller path, clip keys, effective inputs and output bones. Include simulation tick and target generation. Compare the same action from the owner and an observer. Do not assume both view rigs are active on one client.

| Open question | Check after review | Editor behavior until answered |
| --- | --- | --- |
| Which controller picks each weapon clip? | Capture deploy, hold aim, fire, partial and empty reload, interrupted reload and underbarrel switch. Follow both view paths through selectors, layers and shared references. | List candidates with their users. Allow clip audition. Keep ambiguous replacements disabled. |
| Which rig drives each joint? | Resolve bind pose, hierarchy, channel map, skin palette, weapon subset, sockets and projectile bone. Compare the muzzle, magazine and both hands in the two views. | Show unmapped channels and affected draws. Require an explicit compatible mapping before replacing a clip. |
| Who owns vehicle movement? | Trace driver, gunner and passenger entry, change seat, turn, aim, accelerate and exit. Check camera visibility, cockpit, occupant and mechanical transforms together. | Expose bound signals and read-only component motion. Keep missing channels distinct from zero. |
| Can a changed action stay private? | Enumerate all callers of its package and controller. Change one use and compare another weapon, another seat and a remote actor. | Never modify a shared runtime bank in place. Permit a private preview or a verified existing replacement only. |
| Can a new gameplay graph be installed? | Rebuild references, imports, capacities, package metadata and streaming dependencies in a local mod. Verify load, equip, camera switch, respawn and unload on client and server. | Keep private model export separate from equipped weapon or vehicle installation. Report the first unresolved dependency. |
| Can a joint drive authoritative collision? | Check who supplies the shared pose, then compare the server ray and client joint throughout motion. | Keep client animation visual. ServerModelAnimationEntity registers a no-spatial slave with null actor, root, scene operation and skeleton. Its callback alone does not establish a simulated server pose. |

Use the bank format (Rime `docs/formats/animation-bank.md`) to qualify changes separately. First verify replacement of a compatible clip in an existing slot, including the limits of the current fixed-size patcher. Next verify an isolated controller branch with unchanged external signals. Then qualify new shared graph objects and rebuilt package references. A private model's package type 3 writer does not handle these shared project changes. Keep the common records independent of the chosen export path.

## Editor workflow

Use the [shared graph surface](materials.md) for controller graphs, state machines, transitions and poses. Keep the existing viewport, clip list and editor panels. The artist starts from an action or occupied seat. The full shared animation project is available through reference navigation.

### Open a weapon

1. Select the equipped weapon or choose its blueprint. Pick the weapon state and attachment configuration. The header shows the selected weapon, action, view and the active edit scope. An unloaded view shows its pending bundle. Do not silently substitute the other mesh.
2. Pick **Reload** in Actions. The browser lists the observed variants, for example partial, empty and underbarrel. Show separate first-person hands and weapon, third-person body and weapon, and any active zoom variant. An adjacent link opens the exact shared controller and lists other consumers.
3. Choose **Compare views**. Use engine render targets for the first-person camera and an external camera. Time-align the views by action start and gameplay events, preserving each clip's own duration. A character seen from outside is not a suitable proxy for the remote player's animation. Label separately captured remote playback. Allow soloing a rig and overlaying the other view's event markers.
4. Drag a compatible Blender action onto the selected clip use. Show the source and destination skeleton, missing bones, affected layers and whether other actions share the use. Default to the selected use. If the writer cannot isolate it, list the additional consumers and leave the live graph unchanged. Keep both versions available for comparison.
5. Compare clip markers for hand contact, magazine removal, insertion and bolt motion with gameplay timing and observed events. Follow the [timeline editing rules](gameplay.md#82-timeline-markers-and-transitions). Drag **Ammo loaded** to edit the resolved gameplay field. Preview both reload timings before applying a shared threshold. Edit clip markers in Blender. Keep observed shots and interruptions read-only. Test a weapon switch during reload and a return to aim before publishing.

### Editing both perspectives

Use the same labels in Details, the graph and the timeline. Resolve the owning record and field for each perspective before showing a relationship. Identical names, values or clip lengths alone cannot establish one.

- **Shared** means both views read the same field on the same owner. Write it once. Show all affected actions, including other reload variants that use the same threshold.
- **Linked** means separate controls have a verified correspondence. Edit the active view by default. Offer **Apply to both views** with the proposed value and target for each. Compare the result on a synchronized timeline before confirming. Recheck both targets and commit the pair as one undoable change. If either target changed, keep the draft and refresh the comparison.
- **Independent** means the change stays in the selected perspective. Explain any missing or incompatible counterpart. A view-specific hand pose must not overwrite the other rig.

Synchronizing playback never changes edit scope. Each view evaluates its own [bone mappings and controllers](loadouts.md#linked-playback). For example, compare the magazine position in both views without copying bone indices or forcing both clips to the same length.

### Open a vehicle

Open **Actions** on the vehicle. Offer actions supported by its [entries and components](loadouts.md#vehicle-spawns-and-seats), such as entering a seat, steering or firing. Use the selected seat when known. When several seats can perform the action, show the available seats beside it. Update both previews, the camera and the available controls. Show a cockpit only when one exists. Explain why an occupant is hidden.

Start the timeline with tracks relevant to the action. For example, steering can show the driver’s hands alongside steering wheel motion. For a gunner, trace the assigned weapon through the component hierarchy even if it is outside the seat’s branch. Show camera, aim, turret, occupant and firing tracks where bound. Link each track to its controller, gameplay field or mechanical component in Details. Distinguish an unavailable signal from a measured zero.

**Full Timeline** reveals the other seats and components at the same playhead time. Switching back restores the action filter and keeps the selected time. A mechanical track shows the component’s output. Edit its driver through the component editor.

Record a short action from the running game or supply preview inputs to a private actor. Keep recorded values separate from overrides. Compare the steering wheel with both hands, gunner aim with turret motion and weapon alignment, and occupant motion with the seat. Scrub or loop the same event interval across the linked views. Mark component-driven channels read-only and open the defining component from Details. When a seat changes, release overrides for the previous actor and invalidate its observations.

### Full controller reconstruction

Recover the complete controller graph for the selected action and view, including alternate branches that did not execute in the capture. Use the recorded path to highlight the active branch. Preserve controller types, ordered inputs, selectors, state and transition priority, timing, blends, pose layers, procedural operations and signal references. Resolve each shared controller by identity. Show all callers before changing a shared definition.

Group recognized behavior only when the exact underlying operations and their inputs are known. For example, a **Reload** group can expose a selector for empty versus partial reload when that selector is present in the recovered controller. Two similarly named clips alone do not establish that rule. Expose every connection crossing the group boundary. Expand to the original operations without changing playback, recompiling or copying shared nodes. Keep unrecognized patterns as their exact editable operations when their semantics are known.

If a required operation or binding is unresolved, show its package, record and affected action in diagnostics. Keep the original controller active. Allow inspection and clip audition. Do not present an incomplete controller as an editable graph. Independent clip checks and gameplay timing fields remain separate from controller reconstruction.

Before enabling an imported graph, serialize and reopen the editor document, rebuild its native records (Rime `docs/formats/animation-graphs.md`) and read back the bank. Compare identities, references, ordered rules, curves and external bindings. Replay the same input sequence against both versions and compare active states, clip selections, blend weights, events and poses at matching ticks. Exercise interrupted actions and alternate paths. Verify an edited private use leaves other callers unchanged. The bank writer limits (Rime `docs/formats/animation-bank.md#rime-coverage-and-differences`) still apply. A fixed-size clip patch cannot demonstrate controller regeneration.

### Edit the graph

- **Overview** shows the entry controller and its immediate branches. Double-click a state to open its pose graph. Double-click a transition to open the rule. The breadcrumb takes the artist back to the same selection and zoom. Expand repeated controllers by reference, with an explicit **Make local copy** operation when supported.
- **State machine** has an Entry arrow, states with clip or pose names and directional transitions. Drag a clip to create a state. Drag from a state's border to create an edge. Show transition priority in an ordered list per source, independent of screen position. Reverse edges and parallel rules have separate handles. Editing a state's display name preserves its identity.
- **Rule** ends in a Boolean result. Offer inputs, constants, comparisons, And, Or and Not. Put blend time, curve, destination phase and interruption settings on the edge. Display each evaluated input and the accepted rule from the engine when available. Start with the native transition semantics (Rime `docs/formats/animation-graphs.md#evaluation-order-and-phase`). Required true and false lists express a conjunction. Use ordered equivalent edges for alternatives only when this preserves priority and timing. Reject unsupported rules at the responsible node.
- **Pose** begins with Clip Player, Loop, a one-dimensional blend and Output Pose. Show the active clips and weights where measured. Preserve separate playback rate, start offset, phase and synchronization. Add directional blend spaces, layered poses, masks and additive poses only after checking their native layouts and runtime behavior. Use the [reconstruction checks](#full-controller-reconstruction) for imported controllers.
- **Timeline** has separate clip, controller, transition, event and gameplay tracks. Show seconds and source frames. Convert to engine ticks once on export. Distinguish an annotation, a timed value write and a branch window. A timed Boolean write persists until another write changes it. Offer paired start and end writes for a bounded window. A branch window needs a compatible subject and branch table.
- **Inputs** show the binding name, type, owner, current value and preview override. Mark unavailable measurements as unavailable. Provide reset per override and for the whole actor. Viewers can inspect and navigate without driving the session.

### Correct the preview before trusting its highlights

In MapEditor, `AssetWorkbench.vue::setInput` searches transitions locally and `playState` sets the highlighted state. In `ext/Client/AssetClient.lua` any nonempty state selects the same controller index, −1. A selected state name does not enter that state. Restarting while the selector is unchanged can also skip the clip-selection call. Rime's current `AnimationBank.StateMachine` wraps every state in a loop and emits a Boolean per threshold. The visible control labelled as a blend is a transition duration. It does not author a pose blend.

Implement these controls separately.

| Control | Runtime operation and feedback |
| --- | --- |
| Audition clip | Resolve the clip selector and explicitly restart it. Show clip time. Do not advance or highlight an inferred state machine. |
| Play graph, Restart graph | Select the actual graph root. A restart is a command even if the selector did not change. Read back the entered state after evaluation. |
| Select state | Inspect its contents. Offer **Audition pose** separately. Leave a forced state jump unavailable until it can initialize a graph correctly. |
| Preview blend | Show the selected transition as a manual preview. Keep it out of the running controller's transition history. |
| Scrub | Seek the current subject only when duration is positive. For historical graph time, reset and replay recorded inputs from a known start. Keep events from affecting gameplay during replay. |
| Change input | Queue a typed write for the selected preview actor. Show pending until the runtime reports its applied value. Never infer the accepted transition from the input alone. |

ClientModelAnimationEntity implements clip selection, phase seeking and Boolean writes. GameAnimatable drains Boolean, integer and float values. Preview writes of integer and Boolean values are supported. Float values need their own preview write. The one-dimensional blend (Rime `docs/formats/animation-graphs.md#one-dimensional-blends`) needs a float signal. Zero damping freezes movement. Verify real interpolation, clamping, wrap and phase with differing source lengths.

Use the same controller access as Animatable::getControllerTiming. `ControllerFeature::GetController` returns the live controller. `Animatable::getController()` returns an integer selector. For a state flow, follow GetCurrentNode and GetAsset. Resolve the asset against the loaded bank and the build report's mapping to the saved state. Do not rely on names or send pointers to the interface.

A snapshot gives the current node, phase, subject and available blend data. UpdateSubController can take several edges in one update. The node controller evaluates candidates before it commits to one. Capture actual taken edges at the transition, including their order, when an asset is under inspection. If that observation is unavailable, show the current state without a guessed edge. Capture plain values on the animation update path and deliver changes to MapEditor on the game thread. Release observations on deselection, actor destruction and level change.

### What the animation writer receives

Extend the existing typed clip and state records. Use stable keys for actors, view rigs, actions, state nodes, ordered transitions, parameters and clip uses. A clip use points either to an exported action on a specific rig or to a resolved bank object with its controller use. Several uses may refer to the same underlying clip. Distinguish a missing optional zoom override from an intentionally shared reference. Keep live values, timeline zoom, selection and node positions outside the build input.

For each weapon or seat binding, preserve the owning blueprint and component, effective view and actor, selected controller, source package and references to its signals. Rime returns the emitted asset and controller identities, ordered transition identifiers, typed input bindings, clip selectors, bone mapping and any unchanged external references. The client resolves this report for the current model generation. A fresh export can reorder bank objects, so do not restore watches by numeric index alone.

## Implementation and review checks

1. **Inspect first.** Add a reusable Rime `inspect_animation` operation for the project, packages and controller references. Open the AK-74 and buggy with no writes. Correlate a live action with both view roots and report missing references. Verify an observer independently.
2. **Make playback reliable.** Separate audition, restart, seek and graph input. Verify two outgoing rules true on the same tick, multiple transitions in one update, a repeated restart and the last frame of a loop. The timeline and state highlight must agree with the running controller.
3. **Edit supported operations.** Migrate old state and threshold graphs without changing edge order, phase defaults or clip identity. Implement single-play clips, typed inputs, one-dimensional blends and timed markers with native readback before enabling them in the palette. Reject zero-time cycles that can fire indefinitely. A transition with no conditions can fire immediately. It never implicitly means clip end.
4. **Verify gameplay delivery.** Package a scoped weapon clip replacement and a seat-specific occupant change. Check partial and empty reload, switching views, weapon and seat changes, respawn, late join and unrelated users of the original asset. Verify the actual draw and server behavior. Enable larger graph replacement only as the corresponding reference and package checks pass.

Record format support, runtime observation and successful gameplay installation separately. The artist should see what can be inspected, previewed, saved and packaged for the exact selection.
