# Changelog

## 0.4.0-rc.1 (release candidate)

First release from the `standalone-emulator` line, merged into `development`. Last release from `development` was 0.3.1 (2024-08).
This entry covers everything since then.

### Upgrading from 0.3.x: read this first

- **Save format 0.1.2 → 0.1.3.** Saves from 0.3.x are upgraded automatically. This applies to imported JSON and to projects already in `mod.db`. On the first import or load:
  - objects without a `timeStamp` get one,
  - timestamps that collide (bulk spawns in the same millisecond) are re-spaced once, keeping the save's order,
  - the header is stamped `0.1.3`.

  After that, object order in the save and in Scene Instances stays the same from one load to the next. This was tested on all 21 RealityMod saves in `RMLevelLoaderGen/in/map_saves` (0.1.1 and 0.1.2, up to 16,720 objects): no objects lost, every timestamp unique, and saves that were already clean keep their order (`tools/e2e/server/save_upgrade_test.lua`).
- **The upgrade is one way.** 0.3.x refuses a 0.1.3 save ("higher save format version than supported"). Keep a copy of your exported JSON if you might go back.
- **New tables in `mod.db`:** `project_ebx`, `project_blueprint_layer`, `project_terrain_edits`, and the prefab, asset and vehicle-part tables. They are created on first start and are additive. Existing projects load unchanged, and projects with no overrides or terrain edits save the same rows as before.
- **New optional keys in the export JSON:** `ebx` (per-instance blueprint clones) and `terrainEdits` (terrain strokes). Each is present only when the project uses that feature. LevelLoaderGen ignores keys it does not know.

### In-game editor: Gameface port
- **Inspector cleanup:** readable labels, checkboxes and vector fields laid out for Gameface; consistent icons, buttons and font faces supported by the runtime. An offline font guard prevents unsupported faces from returning.
- The WebUI was ported to VU's Coherent Gameface runtime. Changes that come with the port:
  - native DebugRenderer selection boxes and gizmo,
  - a flexbox dock that replaces golden-layout,
  - virtualised trees,
  - Unreal-style camera: F frames the selection, Alt+LMB orbits, Alt+RMB dollies,
  - multi-select and visibility toggles.
- The WebUI boots lazily, so it no longer adds to the memory peak during level load.
- Large saves load in batches that wait for each batch to finish. Saves with 10k+ objects no longer crash the client. Objects that cannot be spawned are skipped with a log line instead of aborting the load.
- B2K and XP1 levels perform better: baked statics are skipped, hover is culled and WebUI updates are throttled.

### Terrain editing (new)
- Terrain mode: toolbar mountain button or T. It has Raise, Lower, Flatten and Smooth brushes, with size and strength controls.
- Each stroke is one undoable command and shows in History.
- Strokes are saved per project, exported and imported as `terrainEdits` (import keeps them), carried through a project load, and sent to clients that join late.
- Each realm is either **live** or **frozen** (see Known limitations). On a frozen realm the toolbar turns painting off and says why and what to do. The server refuses strokes it cannot apply, so its physics and late joiners always match what the engine shows.
- **Every level load on a MapEditor server is a full one** (VU's `AlwaysClearGameCompartment`), so terrain stays editable after a project load, a Bundle Manager change or an admin `restartRound`. A reload takes ~15 s on the server and ~33 s on a client instead of ~9 s / ~18 s.
- **Load at next server start** (Terrain toolbar): a one-shot that loads the project with the server's first level.

### EBX editing, overrides and prefabs (new)
- **Live in-game EBX editing:** edit an object's blueprint fields in the inspector.
- **Per-instance overrides:** the first edit clones the blueprint for that instance only, so other instances of the same blueprint are not affected.
- **Overrides panel:** dockable, with revert and Apply-to-Blueprint. Apply is undoable. Applied changes are kept as a separate blueprint layer: vanilla, then applied, then personal.
- Overrides survive save and reload, and they bake. `project_ebx` and `tools/export_save.py` give LevelLoaderGen a per-instance override partition for each edited instance (copy-on-write: only changed fields are emitted).
- **Reference picker:** search for compatible targets and repoint a reference. A mismatched reference is refused instead of crashing the client.
- **Editor prefabs:** save a selection as a prefab, place it, update it (instances follow), and add or remove allowlisted components at runtime.
- **Assets window:** author blueprint assets from nothing. Assets can have components, children, nesting, connections and variants. Placed objects can be reparented under an asset instance.
- **Vehicle parts:** add, offset, edit and remove parts on a vehicle. Parts persist through save and load and through a level reload.
- Inspector fields are grouped by the type that declares them, base-most first.

### Extra content: content packs and the Bundle Manager (new)
- A project chooses the extra content its level loads (content packs such as RealityMod, and mounts of other levels' bundles) in the Bundle Manager. It is saved with the project, exported and imported as `header.bundleManifest`, and applied on the server and every client at the level load.
- **A built map carries what it places, and only that.** `tools/level.py build` folds into the map's mod one bundle per save holding the partitions its save places from other levels, with everything they reference, built with Rime as a partition closure from the local game against the level's main bundle: terrains are left out, and the game's catalog content is a reference rather than a copy. Each bundle carries its own shader slice (the shaders the level's databases lack; a shader no database holds fails the build) and mesh variation database, and `check_built_textures` gates it and lists what it duplicates from the level's own bundles, naming the breakable ones. In the save's own mode the level loader nests the custom level under the game-mode sub-world holding most of what it places (LevelLoaderGen `in/subworld_parents.json`), and the closure is built against that bundle too, so it copies only what sibling game-mode bundles hold. It loads in the level loader's sub-world call, just ahead of the sub-world (`--content-load main`: with the main bundle, no nesting), never in a game-mode bundle's call, whose compartment the sub-world cannot see; every LoadBundles call is logged. The whole RealityMod pack's clones (486 MB) are no longer shipped in every map. `--shared-bundles` leaves out what another mod loads with every level (RMBundles). Covered offline by `tools/e2e/server/content_mod_test.py`.
- **Transient bangers in a layout are named, and placed last.** A placed blueprint whose Object is a `BangerEntityData` and which has no connections (the AH6 and AH-1Z wreck parts, the delivery truck doors) is not kept as a level object: the server removes it `TimeToLive` seconds after the round starts (60 s for the wrecks), and on XP3_Shield and XP5_002 every static banger spawned after the first one never reached a client that joined later. `tools/level.py build` prints a `WARNING` line per such blueprint (count and when the server removes it) and the level loader emits their placements after every other placement (LevelLoaderGen `in/transient_bangers.json`), so late joiners get every static wreck.
- In the editor, a content pack never loads another level's bundle twice: when another loader (RMBundles) already added the original, its terrain-free clone is not added on top.

### Standalone web editor (new)
- MapEditor runs in a normal browser with no game attached. Run `pnpm serve` and open `localhost:8080`.
- It loads any of the 49 levels from WebX EBX and draws them with geometry, textures, terrain, sky, roads and baked statics. These are extracted from your game install with Rime on demand by `tools/meshes/mesh_server.py`.
- The hierarchy, inspector, gizmos, selection and undo are the same code as in game. The layout works on mobile. See `docs/standalone-editor.md`.

### Saving, loading and projects
- Object order in saves is deterministic (save format 0.1.3, #384).
- Loading a project restores object names and disabled objects.
- A loaded project is applied even when no client is connected.
- Every Paste makes new objects with fresh GUIDs.
- Rename reaches the server.
- Undo of an inspector field edit restores the old value.
- The History panel's highlight, duplicate entries and time-travel are fixed.
- Projects load onto the running level without a round restart when nothing has been edited on it yet: same map and mode, and no commands, blueprint layer, vehicle parts or strokes. Otherwise they reload as before.
- Project Settings:
  - It refreshes the project list again.
  - It no longer closes as soon as it opens once a project has been saved or loaded.
  - It opens on the loaded project.
  - File > Save saves the loaded project, and New Save has its own name field.
- Sliders and other controls respond to every press again. Gameface events carry no `timeStamp`, and Vue dropped bubbled events because of it. A polyfill (`hacks/EventTimeStamp.ts`) fixes this.
- Commands sent before the client is ready are held instead of lost. A connected bot no longer stalls the command queue.
- Client resync: syncing no longer hangs after errors, and the editor stays open through a resync.
- New `tools/export_save.py` exports a project from `mod.db` into the JSON that LevelLoaderGen bakes. It includes the `ebx` override section, which the copy-paste Export textarea does not.

### Stability
These all used to crash or hang the server or client:
- deleting vehicles,
- spawning weapons,
- spawning BMP2 and other awkward blueprints,
- paste,
- deleting runtime-added components,
- sending Disable or Stop to logic entities that die on it,
- the type guard hanging the game,
- RealityMod's own levels.

Other fixes:
- Entity buses the editor creates are freed (#391). Spawns no longer leak child objects.
- An EBX edit no longer desyncs the realms (#391).
- InstanceManager is hardened against freed instances.
- Gameplay prefabs that cannot be instantiated are placed as markers (#394).
- Viewport overlays have visibility controls (#395).

### Tooling and CI
- In-game e2e harness (`tools/e2e/`): a server-side RCON harness, and record and replay of editor sessions.
- Offline Lua tests: the asset recipe test and the save-format upgrade test. Offline WebUI tests. CI runs all three.
- CI checks that `Config.release.lua` matches `Config.lua`. In this release the release config was missing 26 keys added since 0.3.1 (including `LAZY_WEBUI` and the component and asset allowlists), and is now resynced.
- The release workflow uses current actions (artifact v4), takes pnpm and node from `package.json`, sets any `mod.json` version, and allows vextpack's install script, so the release build gets `vuicc.exe` and produces `ui.vuic`.
- A USD level export and import pipeline for research lives under `tools/usd` and `tools/meshes`. It is not part of the mod at runtime.

### Known limitations
- **Terrain editing is off on a level that loads extra content**, such as a RealityMod map's extra bundles or any other mod's added bundle. VU client build 21097's `TerrainEditing` exits the game client when another level's bundle is loaded, even one without a terrain, and also with a references-only bundle of vehicle blueprints from no level at all (VeniceUnleashed#945). It was reproduced with a minimal mod and no MapEditor. Every bundle a mod adds to the level counts, except MapEditor's own shells. The toolbar says why, and objects stay editable. See `docs/terrain-editing.md`.
- **Terrain edits do not take on a level whose load kept the previous level's resources** (an engine limit, measured): an admin `restartRound`, or a one-level map list rotating onto itself. Any full load makes them live again, and MapEditor makes every level load a full one. On a full load an edit takes on most of a level's terrain but not every spot (MP_003). See `docs/terrain-editing.md`. (This was first measured as "the first level of a process only"; that reading came from same-level restarts and a one-spot probe.)
- **A RealityMod save loads fully only when its `requiredBundles` are mounted.** RealityMod mounts them when it runs alongside MapEditor; MapEditor itself never mounts them, in this release or on `development`. On a MapEditor-only server, objects whose blueprints live in another level's bundle are skipped:
  - the server logs one "Couldn't find the specified instance" error per object,
  - the client logs a warning with the count, "Project loaded with N objects skipped".

  The rest of the save loads where it was placed. Tested with RealityMod's `XP1_004_Wake.json` on a MapEditor-only server: 109 of 558 objects placed as saved, 449 skipped across 11 blueprints.
- `LOAD_INJECTION` (spawning saved objects during the loading screen) is off by default. It can hit an engine crash on very large saves.
