# Editor decisions

## VeniceEditor inspection

- Shader inspection shows the DirectX 11 path, the one the client selects at device creation.
- Materials and prefabs open beside the level. Frame uses the existing camera.
- Components shows the blueprint root and Details its properties. The graph shows the root only when a connection uses it. Each connected input and output of the descriptor is a node of its own, next to the logic that uses it.
- A recovered pixel shader opens on its material inputs and outputs. Each channel follows its recorded sources, and the user can open its operations, expand nested groups or see all operations. Named channels are used only for a known render target layout. A named input group summarizes dependencies and does not replace the original program.

## Workspace choices

These choices record intended behavior. A choice here does not establish a working engine feature.

### First release

Use **VeniceEditor** in the interface. Keep MapEditor as the repository, mod and event namespace. Start with docking, the Content Browser, Details, prefab editing and the shared graph canvas. Edit EBX blueprints. Open existing shaders for inspection with expandable groups. Defer writing reconstructed shaders until the program can be reproduced and verified.

### Entry, editing and storage

- Start in an existing level. Keep the current highlight and Details when selecting a placement. Open its material or blueprint from those properties. A blank map and a main-menu editor listen-server are future work.
- In the [level viewport](README.md#selection-and-navigation), single-click selects a placement. Double-click enters a prefab for local editing or opens an individual object's dedicated editor. Alt-click opens the surface material graph. **Open Blueprint** opens logic. Escape steps up one level. Shared prefab edits require **Open Prefab** or **Apply to Prefab**.
- Use one **Scope** control in Details. Show the affected uses for the selected property in every editor. Ask only when the target is ambiguous or shared. Keep prefab member edits local until **Apply to Prefab**. A faction assignment offers this level and mode or all project uses.
- Use the existing MapEditor style with Blender-like density and explicit labels. Keep the in-game tools inside MapEditor. Support docking, splitting and detachable windows where the game host permits. Use a project Content Browser with rendered thumbnails. Double-click an asset to open its dedicated editor in a dockable tab. The current top-bar records lists are research aids.
- Open every document and panel in a [tab](README.md#tab-and-window-behavior). Use the same controls to stack, split, move, detach and pin tabs. Support multiple Details tabs. Pinning Details keeps it on the current object, asset or graph node as the selection changes. Pinning never takes an editing lock.
- Opening an asset focuses its most recently used tab. **Open in New Tab** creates an independent view of the same document. Share edits and undo history. Keep cameras, selection and navigation separate.
- Use [Unreal-style shortcuts](README.md#keyboard-shortcuts) in MapEditor. The focused panel owns its commands. Preserve normal game bindings during Play and Blender’s native controls in the add-on.
- Keep [shared workspace panels](README.md#tab-and-window-behavior) such as Content Browser and Output in place when switching documents. Remember the internal layout for each editor type and support named custom workspace presets.
- Use the engine renderer with independent off-screen render target views, available to Gameface and native consumers. Support perspective, orthographic, lit, simple shaded, wireframe and shaded wireframe. Keep orbit, pan and zoom. Avoid a separate WebUI renderer.
- Save the editable project locally in SQLite. Build from a saved revision through the server’s persistent RimeREPL child. Keep the project and VU-specific mod files outside Rime. Reuse the terrain editing and persistence work from MapEditor release/rc-1. Keep generated build products separate from editable state.
- Treat shipped game data as immutable. Change Rime and MapEditor where needed. Prefer native assets. Rime's engine-specific libraries own format details and use shared records for interchange. Check behavior against the engine and distinguish source revisions.
- One author edits an asset at a time. Stream temporary preview assets to viewers, including late joiners. Preview and a playable local build are separate actions.
- Default the [Content Browser](README.md#content-browser) to asset categories. Offer native game paths in the same browser. Both views support rendered thumbnails, search, filters, Favorites and Recent.
- General search in both views lists only high-level assets. Give materials, textures, sounds, animations and particle effects dedicated categories. Include them in search only when their category or type filter is selected. Follow dependencies and inspect internal records through the owning asset’s editor.
- Assign asset references through a searchable picker or by dragging from the Content Browser. Filter by compatibility, offer inline previews and use **Browse to Asset** to locate the current assignment.
- **Create** in the Content Browser and **New** in each dedicated editor open the same [asset creation dialog](README.md#asset-creation). Offer a visual template gallery, duplication and a blank starting point where supported. Ask for a name and suggest a project folder and bundle.
- Duplicate the source asset’s own configuration and keep reusable dependencies shared by default. Mark shared references and offer **Make Independent** for each during duplication and later in the editor.
- Search project and installed game content together. Rank project assets first, then loaded assets. Dim assets that the level does not have and [load them on placement](../objects-of-the-game.md). Use Rime to build a persistent catalog and check for content changes at startup. Render thumbnails on demand with an engine render target view and cache them on disk.

### Models, materials and graphs

- Blender connects only to the [local VU game client](projects.md#blender-connection). The client forwards requests through the player's active MapEditor session for both local and remote servers. The server owns the project and runs Rime.
- Blender handles authoring and **Preview in MapEditor**. Only MapEditor offers project **Save**, **Save and Build Playable Mod** and **Export Selected Asset as Mod**. Sending a preview leaves the saved project revision and playable build unchanged.
- Blender starts with the current selection. It owns meshes, named slots, rigs and animation clips. Support automatic collision generation and authored collision. Preview in the running editor should open the asset directly with a consistent backdrop.
- For [properties editable in both tools](projects.md#blender-sync), compare each side with the last successful sync. Merge independent and identical changes automatically. Resolve conflicting edits individually. Reassign or explicitly discard edits to removed parts.
- Import Blender materials and textures on first use and automatically bake unsupported portions where possible. MapEditor owns game materials after import. A mesh update preserves edited bindings. Ask on first shared edit whether to change the selection, all placements of that model or every use of the material.
- Give each material slot a persistent key independent of its assigned material. Preserve assignments through renames and reordering. Import new slots automatically and keep removed slots with edits available for reassignment. Offer **Reimport Material from Blender** for explicit replacement.
- Open a material graph with properties alongside it. Show recognized groups collapsed and expandable to exact operations. Support built-in nodes and optional custom shader code. The goal is live replacement across shader changes, including changed bindings and state. A guessed program must never become the edit target.
- Require [complete reconstruction](materials.md#complete-reconstruction) for existing shaders. Every executable operation in the selected shader must be editable and reproducible. No locked fragments or parameter-only fallback. A missing artist label is acceptable when the type and binding are certain.
- Show one surface graph with affected passes in Details. Share a control only for verified common inputs and equivalent computations. Keep distinct formulas visible. Open a pass to inspect and edit its exact operations.
- Use one graph canvas for material, animation and EBX blueprint editing. Aim for Unreal-style interaction with values, transition rules and links from the relevant property. Build animation graphs in MapEditor alongside playback.
- Edit direct event connections in the blueprint graph or through **Details → Events** with a viewport target picker. Both views show the same connections and reflect edits immediately.
- Author multi-step logic exclusively in the blueprint graph using native logic nodes. Omit a separate rule editor.
- Show one schematic for each asset, in one display: the wired objects and the logic entities. Unwired objects stay in the list until the author drags them in. Move between level, layer and prefab with the breadcrumb, never with a display mode. The look follows the FrostEd schematics editor.
- Show live pin values, animate event wires and record which events fired, when and on which entities. Allow manual event triggering only in isolated tests and **Shared Play**. Restrict breakpoints and stepping to isolated tests where pausing cannot interrupt other editors.

### Weapons, attachments and Play

- Combine physical parts and functional components in one tree. Select physical parts in the viewport. Start from a [working weapon template](README.md#asset-creation). During creation, let the author choose different source weapons for animations, firing behavior, attachment choices and audio. Show compatibility issues and keep the template defaults for unchanged groups.
- Use the same [attachment editor](README.md#asset-creation) from the Content Browser and weapon editor. Offer attachment templates and a selectable preview weapon. Keep attachments reusable with weapon-specific overrides. Distinguish the assembled preview, allowed choices and the default loadout. Expose gameplay changes together with mounting, appearance, sound and effects. Preserve the underlying modifier owners.
- Use a [contextual ammunition editor](README.md#asset-creation) with projectile templates. Select a host weapon to inspect and edit its firing settings alongside projectile properties. Show the effective owner and scope. Compare trajectories and applicable damage curves using the same weapon.
- Keep the rig and clips in Blender. Adjust sockets, grips, sight alignment and attachment transforms in MapEditor. Automatic changes back to the Blender rig were not agreed.
- Standard weapon behavior uses dedicated controls, with optional graphs for advanced logic. Only offer controls backed by a known engine operation or a supported extension.
- **Play uses the current level.** Temporarily equip the unsaved weapon. The asset viewport is for inspection and playback. Do not design a separate shooting range as the default. Release mouse capture to edit during Play, then resume. Offer optional diagnostics for recoil, spread, trajectories, damage and animation. Identify changes that need re-equipping or respawning. Do not silently change other players’ equipment.

### Animation

- Require [full controller reconstruction](animation-editor.md#full-controller-reconstruction) for editing existing animation graphs. Show recognized behavior as expandable groups over the exact native operations. Preserve activation order, timing, shared references and bindings when rebuilding the bank.
- Start with the template's action list. Drop Blender clips onto actions, keep compatible inherited clips and identify missing bindings. Open a large first-person preview with a timeline. Switch to third person or split on demand. Keep a common action time across views.
- Use [contextual linking](animation-editor.md#editing-both-perspectives) between perspectives. Label properties **Shared**, **Linked** or **Independent**. Edit a common field once. Preview and confirm equivalent edits to separate compatible controls before applying both.
- Drag a gameplay marker such as **Ammo loaded** on the timeline. Before applying, identify its field and preview all affected timings. The base AK-74M uses the same `ReloadThreshold` for empty and partial reloads. Edit clip markers in Blender. Observed events are read-only.
- Label manual blend previews separately. Only highlight a transition as taken when the engine reports it.
- Select the end of an action for outgoing transitions. Preview each blend there and link to that transition in the graph. Include earlier interruption conditions where applicable. A named clip does not establish a transition rule.
- Open [vehicle animation](animation-editor.md#open-a-vehicle) on an action with relevant occupant, mechanical, camera and weapon tracks. Link each track to its owner. Offer **Full Timeline** to inspect the whole vehicle.

### Vehicles, props and soldiers

- Start with a working vehicle by type. Offer an optional [setup wizard](README.md#asset-creation) for major components. Skipping it opens the working example in the vehicle editor.
- Assemble vehicles through the component hierarchy and viewport, with explicit assignments for which seat controls each weapon, camera or moving part. Validate whether the native hierarchy can represent each assignment. Provide both tuning and mechanical configuration over the same data. Show live telemetry where available. Do not promise arbitrary edits to a standing networked vehicle.
- Use the same [prop editor](README.md#asset-creation) for a selected mesh, Blender import or working template. Suggest compatible behavior from the geometry. Let the author choose collision, physics, destruction, animation and logic explicitly.
- Author damage per part with stages where supported and object-level behavior where available. Keep static props, breakable buildings and drivable vehicles distinct. `CivilianCar_03` is a static prop. Support preview and reset.
- Open the [destruction editor](gameplay.md#destruction-preview) on the intact building. Offer toggles for exploded view, structural support, collision, damage states and debris. Put damage, stepping and reset controls in a dedicated simulation toolbar.
- With **Structural Support** enabled, color the geometry by predicted cause of failure. Show selectable connection lines and editable properties on demand. Distinguish predictions from simulation results.
- Expose one persistent **Breakable** setting in Blender and MapEditor. Suggest it for suitable geometry. Keep collision, animation and destruction independently configurable where the engine supports the combination.
- Generate initial structural connections when **Breakable** is first enabled. Reimports and removal of the last connection preserve the setting and manual edits. Let artists adjust contact thresholds, regenerate selected regions and add or remove individual connections.
- Suggest foundation pieces from geometry and highlight them in MapEditor. Let artists set or clear **Fixed support** in Blender and MapEditor. A suggestion changes no physics until accepted.
- Share material-based destruction presets across assets and projects. Let artists customize fracture patterns, fragment sizes, physics, lifetime, effects and replacement meshes, or supply hand-authored fragments.
- Test destruction by breaking individual parts directly or simulating bullets, explosions and vehicle impacts. Allow adjustable damage, radius and direction where applicable, replayable scenarios and optional slow motion.
- Create a [character](README.md#asset-creation) from a working soldier template or a rigged Blender model. Use one wizard for skeleton compatibility, both views, animation bindings and equipment sockets. Preview existing loadouts and actions without assigning the character to a team.
- Keep Character and Loadout editors separate. Character owns the body, rig and animation configuration. Loadout presents the playable kit, appearance, equipment and defaults in a character preview. Support simple compatibility lists plus visual conditions and actions for combinations. Distinguish native multi-unlocks from behavior that needs new engine support.
- Create a [loadout](README.md#asset-creation) from a kit template or an empty draft. Show allowed items, defaults and preview selections separately. Assign reusable loadouts explicitly to compatible class slots on existing factions.

### Factions

Focus on editing existing factions. Defer creating custom factions. Keep [team assignments and shared presets](loadouts.md#teams-and-factions) distinct so authors can see which teams and modes an edit would affect.

On the first shared edit, ask whether to apply it to the current level and game mode or every use of that faction in the project. List the affected levels, modes and teams before applying. Keep the chosen scope visible in Details.

### Game modes

Use [mode-specific viewport tools](gameplay.md#game-mode-editing) for ordinary changes and open the underlying EBX graph for advanced logic. When the author switches the active mode, reload the level with that mode so the server and clients use the correct objectives, spawns and rules.

Use [shared level edits and mode overrides](projects.md#level-and-mode-scope). Buildings default to the whole level. Objectives and spawns default to their mode. Allow one or more modes for compatible edits. Show the editing layer in the viewport toolbar and the affected modes in Details.

### Terrain

Build native terrain resources and chunks (Rime `docs/formats/terrain.md`) for the level. Keep brush history for editor preview, recovery and undo. Roads belong to a separate editor. The game expects one active terrain with multiple visual layers. Keep terrain level-wide pending evidence for mode-specific resource selection. Visual masks, color, ground materials and crater depth are distinct data. Use a [dedicated Terrain workspace](../terrain-editing.md#open-design) with tool categories, a persistent visual layer list and **Sample**. Select a result to open its editor at the sampled location.

Allow [optional physical material pairing](../terrain-editing.md#pairing-physical-materials-with-visual-layers) on each visual layer. Give the brush a **Paint physical material** toggle and a coverage threshold. Keep independent painting and a viewport overlay for physical materials.

Support [duplicating terrain layers, assigning a terrain material and creating one in the shader graph](../terrain-editing.md#creating-terrain-layers). Share terrain materials through bundles. Generate the required shader combinations automatically as painting creates new overlaps.

Combine [procedural scatter rules and local painting](../terrain-editing.md#scattering) with reusable presets, mesh previews and a density overlay. Painting can increase, reduce or exclude scattering. Independent distribution masks still need a verified native representation.

Keep [Sculpt](../terrain-editing.md#using-it) to Raise, Lower, Flatten and Smooth with adjustable radius, strength and falloff. Flatten can sample the ground or use a specified elevation. Support heightmap import and export.

Paint [crater depth](../terrain-editing.md#terrain-destruction) independently of physical materials. Show an intensity overlay and simulate impacts using existing ammunition and explosives. Reset clears simulated damage while preserving painted values.

Support [terrain color](../terrain-editing.md#terrain-color) painting, sampling, isolated preview and image import and export. Offer creation on levels without a color map when native tree generation and shader support are verified.

Use [one editing lock for the entire level terrain](../terrain-editing.md#terrain-lock). Other participants can inspect it and continue editing unrelated objects.

### Projects

A project can contain a single asset, reusable bundles or a complete mod with multiple levels and game modes. No level is required. An asset-only project can use an existing level for preview without adding that level to the project or the build.

Asset-only mods [register their assets](projects.md#asset-only-mods) for use by other mods through VeniceEXT (VEXT). Gameplay assignments are optional. A new weapon changes a kit or replaces a stock weapon only when the author explicitly assigns it.

The editing server owns the [project folder and SQLite database](projects.md#multiplayer-projects). Keep imported files alongside the database. Clients receive incremental updates and cache assets by content hash. Use the same editing and persistence path for multiplayer and a local listen-server.

Everyone who joins an editor session has full editing access. No role setup is required. Selecting or inspecting an object or asset leaves it unlocked. Acquire its [editing lock](projects.md#editing-locks) automatically on the first change. Release it when the author leaves the object or asset or chooses **Release Lock**. Allow simultaneous edits to different objects. Support named checkpoints and restoration of individual assets.

Keep one [undo history per author](projects.md#undo-conflicts) across the project. Ctrl+Z stops at a conflict and explains the later edit. Offer to undo the previous independent change by name. Never skip automatically or overwrite the conflicting edit.

Closing a tab preserves completed edits without creating a saved revision. Closing the last document view releases any remaining editing lock. Prompt only when closing would lose unsubmitted input.

Keep multiplayer presence to a participant list showing who is connected and what each person is editing. Leave other editors’ cameras, cursors and selection outlines out of the workspace.

Offer two ways to play in the current level. **Play** lets each editor test an asset and return independently while others keep editing. **Shared Play** puts the session into gameplay together and pauses level editing for objective, game mode and full match tests.

Prefer visible, isolated [individual Play](gameplay.md#72-independent-play) if the engine can contain its effects simply. Plan for shared simulation initially. Other participants can see and interact with temporary entities while editing continues. Keep gameplay damage out of the project and preserve unrelated edits during cleanup.

Any editor can request [Shared Play](gameplay.md#73-shared-play). Show the requester and a countdown to everyone. Any participant can cancel before it ends. Preserve unfinished drafts automatically.

Any participant can request **Return to Editing** with the same cancellable countdown. Participants can enter and leave spectator mode independently. The Shared Play overlay supports entity inspection, live graph activity and **Keep Changes**. Cancelling the return leaves the simulation and pending choices intact.

Automatically [reset world damage](gameplay.md#75-reset-world) when the last individual Play participant exits or Shared Play ends. During testing anyone can request **Reset World** with a cancellable countdown. Preserve explicit editor changes. **Keep Changes** lets an author copy the final position, rotation and other supported properties of selected objects back to their editable placements as one undoable edit.

Persist each completed operation automatically for recovery. Ctrl+S saves everyone's completed edits across the entire project in one revision, without a confirmation dialog. Authors can build, compare or restore that revision. Recovery alone never advances the saved revision.

Keep a [rolling history](projects.md#rolling-history) of recent saves with a configurable limit. Any retained revision can become a named checkpoint. Keep checkpoints indefinitely and store unchanged source files once.

Use [Export Project and Import Project](projects.md#portable-projects) to transfer an editable project in one archive. Include the SQLite database, source assets and required dependencies together. Keep the export options fixed for now.

### Bundles

Suggest a bundle automatically when creating an asset. Give new weapons, vehicles and game modes their own bundle by default. Authors can change membership, combine or split bundles and edit dependencies. Keep Content Browser folders independent of bundle membership. Moving a file between folders must leave loading behavior unchanged.

Link reusable bundles across projects by default. Authors can make an independent local copy of a bundle or override individual assets in the consuming project. Local overrides leave the source bundle unchanged and keep the remaining assets linked.

Pin linked bundles to a released version by default. Offer a live link during active development. Before applying a release update, show changed assets, affected local overrides and conflicts.

For now, **Save and Build Playable Mod** ([project build](projects.md#from-saved-revision-to-a-playable-mod)) produces one playable VU mod for the entire project. Include the project's bundles and required mod dependencies in that output. A bundle can stay linked during development and ship inside the mod. **Export Selected Asset as Mod** packages one Blender import on its own. Defer other separate distribution and configurable build profiles.

The server keeps the latest successful build for each project. Any connected editor can use **Download Mod** to retrieve it. Show the build revision and download size.

### Prefabs

Editing a [prefab member](prefabs.md) in the level changes only that occurrence by default. Mark the changed property as a local override and offer **Apply to Prefab** to share the change.

For nested changes, **Apply to Prefab** offers the enclosing prefab and the shared nested prefab. Preselect the enclosing prefab. Show the affected placement count for each choice and highlight the affected placements in the viewport on hover.

**Save as Variant** creates a reusable prefab that inherits updates from its source except where overridden. **Make Independent** saves the current result as a separate prefab that no longer inherits source changes. The project stores the inheritance relationship. Rime compiles variants into ordinary native prefabs.

### Still open

Exact window hosting, default template contents and native animation controller writer coverage remain design or implementation questions.

## VeniceEditor implementation choices

- Docking keeps the same panel mounted and moves its rectangle, so the graph selection, preview session and local controls survive a move. The split layout and pinned targets are stored locally. A missing target never redirects an edit to the current selection.
- A placement connection uses the copy map from `DataContainerExt:DeepCopy`. An edit is refused if the private copy fails. New components are constructed before their wires are replayed.
- Undo retains the prior override for the field. If none existed, it sends the base value with the original base still recorded, and the server and the editor use that equality to remove the override.

## Applying a prefab

All uses follow a change of a prefab at once and keep their local changes. An author who wants a use to stay as it is makes a prefab of its own from it first. Undo of a change is refused when the prefab was changed again since, so it never takes back the work of another author.

## Inspecting existing shaders

The Direct3D 11 program opens with recognized operations collapsed into expandable material groups, over the underlying operations. Controls appear only for operations Rime accepts edits on. They use the actually sampled components and direct output constants. An edit to a shared pixel program changes every user of that program within the chosen scope.

## Blueprint structure and connections

Direct component references show separately from events, property connections and links. The inspector shows the original damage thresholds while the editor keeps the level protected.

## Opening gameplay assets

- Each weapon, projectile and vehicle definition opens in a dock tab. The Gameplay menu opens a list for each kind. The Content Browser and Details jump directly to a definition. The instance identifier is kept, because one partition can contain several projectiles. Opening from Details also keeps the placement identifier.
- The active weapon, vehicle, ammunition or Blender import document supplies the target for unpinned Details. A pinned inspector keeps its own target. A pinned import inspector holds the asset identifier and shows the asset as unavailable after a replacement or when Blender imports closes. When Details shares a tab stack with its document, it shows in another stack.
- One color picker serves named color fields and graph swatches. Numeric channels stay linear, and the hex value is sRGB. Apply creates one edit. Cancel discards the draft.
- Terrain opens beside Level so the brush stays visible. The brush hides while the Level view is hidden. Blender imports use the same dock as other assets, and a Blender preview focuses that tab.
- A weapon opens as a list of parts: Weapon, Model, Firing, Ammunition, Reload, Aiming, Handling, Attachments, Motions, and Sounds and effects. The preview stays in the middle. Weapon, Firing, Reload and Ammunition show a timeline or chart below it. Details shows the settings of the selected part. Settings that the current fire mode does not use move to **More settings**, with the reason. **All records** opens the older view with every record, the clips and the changes.
- **Motions** of a weapon lists its actions with a first-person and a third-person motion for each. Every choice builds the complete list of the weapon's new motions and is one undo step. Selecting an action plays the motion in use. The timeline below the preview shows which part of the motion the game plays, which part repeats for each round, the times of the weapon above it and the markers of the Blender Action below it. The parts come from the times of the game's sequence in Rime's report (`WeaponMotionTimes.ts`), and the weapon's times from `WeaponTiming.ts`. The Blender marker closest to the first of these times is compared with it.
- A new weapon is made from a weapon of the loaded level. Its edits change this weapon only: the server copies a record that other weapons use at the first edit. A stock weapon shows **Changes the stock weapon** and offers **Duplicate**.
- The weapon's name in the toolbar and **from SOURCE** say which weapon it is. **Restore** beside a changed setting goes back to the inherited value.
- The timelines compute their times from the same fields as the engine's firing code, in `WebUI/src/script/modules/WeaponTiming.ts`. Dragging a marker edits its setting.
- A previewed attachment can replace a setting. Details then shows the value in use, the attachment and the weapon's own value. The setting is read-only until the preview of that attachment ends.
- Blender imports are laid out like the gameplay documents: the Materials, Animation and Destruction tabs under the header, the native preview in a resizable left area and the graph in the rest. The material, node, state, transition and connection editors are in the shared Details. A narrow tab stacks the preview above the graph. Outside the game the preview area states that no engine preview exists.
- **File > Export Selected Asset as Mod** stays separate from **File > Save and Build Playable Mod**. The export packages the focused import from its published revision in `Admin/Authoring` for the loaded level. The project build saves the SQLite project and builds all of it. Only the owner can export. The menu shows why the entry is unavailable, for example a material graph whose Surface has no Diffuse connection.
- **Flight** plots the closed form of the engine's bullet motion: constant gravity over the elapsed time, after `FirstFrameTravelDistance` along the launch velocity, clipped at `TimeToLive`. the engine's `BulletEntity::advanceFlight` moves the bullet the same way on every tick, so the flight does not depend on the tick rate. Each tick casts one straight ray, so hits follow chords of the arc. Flight is offered only for `BulletEntityData`.
- The chart uses the weapon's `Shot.InitialSpeed`, rotated by `Shot.InitialDirection`, while that shot still references the ammunition. Otherwise it uses the ammunition's own `InitialSpeed` and says why. The chart excludes obstacles, attachments, spread and random fuse delays.
- Fields without a confirmed reader are listed read-only as **Meaning unknown** rows under **Advanced**, with the record field path. A field gets a plain label, unit and editor only after an engine reader shows its meaning and encoding.

## Installing an asset from another level

- All maps starts in List view, because levels use very similar filenames and the path tells them apart. A filter that removes the selected result clears the selection.
- The catalog keeps Rime's platform prefix, and MapEditor removes it when it reads a dependency.
- An object loads with its own small bundle while the level runs ([how](../objects-of-the-game.md)). Whole bundles of another level load only when Rime cannot make the small one.
