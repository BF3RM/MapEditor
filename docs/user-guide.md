# MapEditor user guide

From an empty server to a level other people play: install, edit, save, build, run. Each step names the menu
entry or command that does it. Deeper documents are linked where a step has more to it.

Making a map for Reality Mod? Follow [From MapEditor to Reality Mod](map-to-realitymod.md) instead.

## 1. Install

- A Venice Unleashed dedicated server, set up as in VU's hosting docs.
- `vumm install mapeditor@preview` in the server's `Admin` folder, or unpack a release zip into
  `Admin/Mods/MapEditor` and add `mapeditor` to `ModList.txt`.
- In `Admin/Startup.txt`: `vu.DisablePreRound true`. With a pre-round the round restarts on join.
- For RealityMod, run `python3 tools/content_packs/prepare_editor.py` in the source checkout before
  installing the mod. Set `BF3_GAME` to the Battlefield 3 folder if it is outside the default Steam library.
  vu-devenv runs this automatically before staging. On first use, allow several minutes for the pinned
  Rime builds and project content. It reads the exact RMLevelLoaderGen revision in the pack's Saves.lua
  from a sibling checkout or fetches it into the local cache. Keep the generated files with the server mod.
  They include local game data and must stay out of source control. Subsequent runs reuse cached builds.
  The script also adds the generated superbundles to `mod.json`; do not commit that change. Releases do not
  include the generated files: the editor then loads bundles from the game's own superbundles.
- Join the server, deploy, press **F1**. The first open takes a few seconds (the editor loads lazily). In a vehicle F1
  changes the seat, so get out first.
  With the content packs from `prepare_editor.py`, the first join downloads about 150 MB from the server. Later
  joins use the cached files. Each copied expansion level (section 4) adds 77 to 148 MB.

## 2. Edit

- **Place:** find a blueprint in the **Project** panel (the level's blueprints, searchable) and click it: it is
  placed where the camera looks. **Select:** click the object, or pick it in the Hierarchy.
  **Move/rotate/scale:** the gizmo, W / E / R. **F** frames the selection, **F** again centres its origin, Alt+LMB orbits that point.
  **Rotate by 90 degrees:** `[` / `]` turn the selection, with Shift they tilt it. In rotate mode a right click on a ring
  turns around that axis, with Shift the other way. Copy and paste buttons for position, rotation and scale are in the Inspector.
- **Undo/redo:** Ctrl+Z / Ctrl+Shift+Z, also in the History panel. Every player on the server sees every edit.
- **Inspector:** any field of the selected object's blueprint. The first edit clones the blueprint for that one
  object; the Overrides panel lists and reverts them, or applies one to every instance. See `ebx-editing.md`.
- **Sounds:** an object with a sound (**Assets > Place sound...**) has **Volume**, **Radius** (full volume up to here) and
  **Fade** (softer over this distance) above its fields. They belong to that one object.
- **Prefabs:** see below. To add an object to one, select all and the new object and save under the same name.
- **Terrain:** the mountain button or **T**: Raise, Lower, Flatten, Smooth. Each stroke is one undo step.
  Painting is off, and the toolbar says why, on a level that loads extra content (a content pack, another
  mod's bundles): VU's terrain editing crashes the client there (VeniceUnleashed#945). See `terrain-editing.md`.
- **Things the game does not show:** vehicle spawns, spawn points, capture points, triggers and placed logic have a green
  box with their name and an arrow for their direction. Objects that the editor does not build (weapons, flags) have a
  blue one. Click it to select the object. The spawns of the level's own world parts cannot be clicked, because the
  whole world part is one object. **Overlays** in the Viewport turns them off and sets the distance.
- File > **Hotkeys** lists every key. **F1** opens and leaves the editor, **F2** puts your soldier where the camera is.
- **Markers:** capture points, weapons, flags and other blueprints that need a running game mode are placed as a
  marker only, because creating them in the editor crashes the game. They can be moved and are saved. The built level
  contains the real thing.
- Do not place a level's own group, such as `Levels/MP_001/Buildings`. It creates every building of the map a second
  time and has crashed the client. The editor refuses groups with 300 objects or more; place the objects you need.

### Prefabs: a selection you can place again

- **Make one:** select the objects, then Prefabs > **Save selection as prefab...** and give it a name. The first object
  you selected is the pivot. Positions, variations, hidden objects and inspector changes are stored with it. The selected
  objects become the first copy. An existing name is overwritten as a new version.
- **Place one:** Prefabs > **Prefab library**, **Place**. It appears where the camera looks.
- **Change one:** edit a placed copy, select one of its objects and press **Update prefab** in the inspector. New copies
  use the new version. Copies already placed stay as they are until you press **Update all copies** in the library,
  which drops changes made to them. **Select all** in the inspector selects every object of a copy.
- **Revert instance** replaces that copy with the prefab's current version, at the place of its first object.
- **Delete** in the library removes the prefab. Placed copies stay.

The library belongs to the server (`mod.db`), not to a project, and is not part of an export. Placed copies are normal
objects: they are saved, exported and built like any other, also on a server that does not know the prefab.

### Assets: objects you put together yourself

Assets > **Asset library**, **New empty object...** or **Group selection under new root...**. An asset is a new blueprint
made of others, with its own members, components and connections. Unlike with prefabs, placed copies **follow** every
change. An asset can contain other assets (up to 8 deep) and can have variants. Only a small list of tested component
types is offered. Assets a project uses are saved with it and built into the level. An asset cannot be deleted while
a copy of it is placed or another asset uses it.

### Vehicle parts

Vehicles > **Vehicle parts...** adds parts such as wings or meshes to a vehicle. This changes the vehicle **type**: every
vehicle of that type gets them. They are saved with the project. An added mesh has no collision.

## 3. Extra content: the Bundle Manager

For older projects without a bundle manifest, MapEditor checks recorded bundle names and looks up placed
blueprints in the local game index. It checks the map and recorded mode bundles before selecting a pack
that supplies missing content. For published RM projects the server builds a bundle containing only
the extra assets the project uses, with their shaders, variations and network registry entries.
Maps covered by the base game load without a pack. For other saves the editor checks bundle membership
against the installed game and loads the matching providers and their parent levels.
Use **Load full packs** in the Bundle Manager to browse the entire library, then **Apply and reload level**.
An explicit pack selection, including an empty one, takes precedence.

File > **Bundle Manager** chooses what else the level loads, saved with the project:

- **Content packs**: a family of levels' extra content in one tick box. The **RealityMod** pack is what
  RealityMod's maps need (other levels' vehicles, buildings and props, the terrain of those levels left out).
- **Extra bundles**: any bundle of any level, from the catalog (search e.g. `xp1_002`). A level's main bundle
  carries that whole level and is marked as such.

Only bundles of the game's own levels can be chosen here. Content of another mod has to be loaded by that mod.

If the console says **Too many meshes**, the chosen bundles would crash every client (see [Limits](#8-limits)). Take
one out, or pick a smaller one than a whole level.

**Apply and reload level** reloads the level with the new content on the server and every client; the Players
list shows each client loaded the same. Save first: the reload starts from the saved project.

## 4. RealityMod maps in one click

File > **Import RealityMod Levels** downloads RealityMod's 21 level saves and stores each as a project named
`RealityMod <map>` with its dependencies selected. File > **Project Settings**, pick one, **Load**: the level
loads with the content it needs, nothing else to install. Edit, then save under your own name (File > Save as).

On a RealityMod server, MapEditor keeps the current mode when the destination supports it.
Otherwise it selects the first compatible mode in the layout’s published order using the server’s
registered modes. This lets a project open in Training on a training-only map. The saved layout
stays the same. Standalone servers use the project’s original Battlefield mode.

When a server starts with a project selected, it mounts the bundles immediately. Object placement
starts after the first client reports its level objects, then proceeds in batches as the client
confirms each one. Headless development loads preserve client-only edits until a client joins.

Bundle Manager preserves manually added bundles when reopening a prepared project. During editor
preparation, MapEditor checks the local BF3 catalog for shared destruction physics. When a building
is in multiple mounted levels, the editor loads its destruction physics once: the second level loads from
a copy without it. The copies of the base game's levels are small and always built.

A copy of an expansion level (`xp1_001` to `xp5_004`) takes 77 to 148 MB, which every player downloads on
joining. It is needed only when that level is an extra source on a level with the same buildings, for example
`xp5_001` on Kiasar Railroad. The editor then refuses the combination and names the command to run:

```
python3 tools/content_packs/prepare_editor.py --expansions xp5_001
```

Then install the mod again and restart the server. Later runs keep the copies, `--expansions none` removes them.
`MAPEDITOR_EXPANSIONS=xp5_001` does the same where a script runs `prepare_editor.py`, as in vu-devenv.
A release cannot build copies. It comes with a list of the buildings in every level and refuses every extra bundle
that shares one with the level or another source. Use another level as the source, or set the server up from the
source code as in section 1.

The generated files are local to the editor. Keep them out of gameplay packages and source control.

### Other levels, also ones that are not from the game

A project belongs to one map and mode, and **Load** in Project Settings switches the server to it. To start on another
map, change to that map on the server and open the editor there.

A level from another mod works the same way if its mod runs on the server and the server knows the map and mode. MapEditor
only writes a warning that it does not list them and lets the server decide. If the level does not load, check the
mod and the map list first. Building a level on top of such a map (section 6) has not been tested: the build reads
the content from the game's files, where that map is missing.

## 5. Save and export

- File > **Save** (Ctrl+S) adds a revision to the project in the server's `mod.db`. **Save as** with a new name starts a separate history. Each revision has a permanent ID.
- In **Project Settings**, select a project and a revision. The newest is first. **Load** opens that revision. To restore it as the latest version, load it and press Ctrl+S. The intervening saves remain available.
- **Apply and reload level** in Bundle Manager saves the current project with the new bundles as a revision. If no project is open, save your work first.
- **Delete** removes the selected revision. **Export** and the build command use its exact ID. A startup selection also stays on the revision you picked.
- The command-line importer accepts `--replace` for an existing name and appends a revision. A name-based export uses the newest ID.
- **Export** shows the project file (JSON: objects, overrides, terrain strokes, Bundle Manager content) to copy,
  and the three commands that build it, filled in for that save. A game client cannot write files, so the
  build runs where the server's `mod.db` is.
- File > **Import Project** takes a project file's text back in, on any server.
- Export and Import in the game carry the whole project, assets and vehicle parts too. To build a level that has an asset
  inside another asset, import the export first and then use `tools/level.py export`: a build straight from the in-game
  export can lose the inner one.
- Saving is refused while a project is still loading. Wait until its objects are placed.
- A project stores what you changed, not the whole level. Objects that could not be placed because their content is not
  loaded are kept in the project and saved again.
- Deleting the open project's saves does not remove its objects from the running level.

### Collision on scaled objects

The exporter selects the nearest collision size supplied by the blueprint, including
for objects at scale 1. It adds missing physics resources to the level bundle.
If the sizes differ, the build log names the object, requested scale and available
collision scale. The visible model and saved transform keep their original size.
Collision can extend beyond the mesh or fall inside it. For an exact fit, set the
object to a reported collision size and export again. At a midpoint the build
includes both adjacent sizes so the engine can resolve the rounded transform.

## 6. Build a level and run it

In the MapEditor folder (Python 3, and the .NET SDK for Rime; the first build fetches LevelLoaderGen and builds Rime),
one command, the one the Export panel shows filled in:

```
tools/level.py ship --id <id> --server <Server>
```

A map is its own mod. `ship` exports the save to `build/<map>_<project>.json`, builds it into one mod named
`<map>-<project>` (the layout and any content it chose in the Bundle Manager, nothing else to install), installs
it into `<Server>/Admin/Mods` and adds it to `ModList.txt`. Run it again after the next save: it replaces the mod.
Restart the server. The same, step by step:

```
tools/level.py export --id <id> --db <Server>/Admin/Mods/MapEditor/mod.db -o MP_001_MyLevel.json
tools/level.py build MP_001_MyLevel.json -o mods/rm-levelloader
tools/level.py install mods/rm-levelloader <Server>/Admin/Mods
```

- `build` (LevelLoaderGen at the commit the builds were verified with; `LEVELLOADERGEN_REF` overrides) bakes the project into the level loader mod (`rm-levelloader`) with LevelLoaderGen, and prints a
  drop report: anything it could not bake fails the build instead of going missing.
- What the project places from other levels (whatever the Bundle Manager loaded while you edited) goes into the
  same mod, and only that: per save, a bundle holding the placed partitions the level does not carry where its
  custom level loads (the main bundle and, for single-mode saves, the game-mode bundle the custom level is nested
  under), with everything they reference, its own shader slice and mesh variation database, terrains left out (`--separate-content` writes it as a second mod
  `<out>-content` instead). It is built from the game on this machine (`--game`, default `$BF3_GAME` or Steam's
  Battlefield 3) with a pinned Rime (`--rime` or `$RIME_CONTENT` for another). What the game's catalog holds is a
  reference into the player's own install; the expansions' content is copied in. `build` prints per bundle what
  it carries and every placed blueprint it could not find. The level then loads on a server that has neither
  MapEditor nor any other bundle loader. All modes for one edit share one content bundle. `--gamemode-map` gives the modes a save is also served in (default:
  the base's `gamemode_map.json`); `--shared-bundles` lists bundles another mod loads globally
  or on one level (`level=bundle`). `--content-load main` loads it with the level's main bundle
  instead of just ahead of the level loader's sub-world (the default).
- **RealityMod servers:** the steps from the first load to a pull request are in [realitymod-map.md](realitymod-map.md).
  Pass `--base <RMLevelLoaderGen checkout>` so the other RealityMod levels come from the team's saves. Keep content generation enabled. The vu-devenv level workflow reads the target's
  global and level-specific Game bundles and passes them to `--shared-bundles`. Leave that option unset for standalone maps.
  In a joint vu-devenv session, open an imported project while the corresponding gameplay mode is
  running. MapEditor resolves the layout from the level pack's mode aliases and saves the original
  layout mode. For example, Oman on Advance and Secure uses the Conquest Large layout. Gameplay
  bundles stay with their provider. Running the editor alone uses the standalone map bundle.
  Use `--no-content` only when the server already supplies every asset the layout needs.
  For production, submit the project file to RMLevelLoaderGen's `in/map_saves` as a pull request.
- `tools/level.py roundtrip FILE` and `tools/level.py diff A B` check a file without a game.

The whole pipeline, its guarantees and the engine limits behind them: `bake-pipeline.md`.

## 7. When something goes wrong

| symptom | what it is |
|---|---|
| "Project loaded with N objects skipped" in the Console | the save's blueprints live in content this level does not load: choose the pack or bundles in the Bundle Manager (a RealityMod map: Import RealityMod Levels) |
| terrain painting is off | the toolbar's text says why: extra content loaded (VU#945), or a level reload that kept its resources (load the project again) |
| a client shows "loaded different content" in the Bundle Manager | it joined with an older manifest: rejoin |
| the round restarts on join and the editor breaks | `vu.DisablePreRound true` is missing |
| the client seems stuck after "Connecting to VU server" | it is downloading mod files that changed, up to 2.3 GB with the content packs. Let it finish. "Received VeniceEXT module" in the client's log marks the end |
| "Too many meshes" in the Bundle Manager | see [Limits](#8-limits) |
| the client closes while the level loads | too many meshes or too little memory. The editor counts the meshes beforehand, the memory not: load fewer packs and bundles |
| the inspector says a partition is not loaded, for every object | the mods were reloaded on a running server. Restart the server |
| a placed flag, weapon or capture point is only a marker | intended, see section 2 |
| a project does not open: "No compatible gameplay mode registered" in the server log | the gameplay mod on this server offers no mode that fits the project's layout |
| a built level loads without its extra content | the map's mod is not in `ModList.txt` (`ship` adds it) |

## 8. Limits

| what | limit | what happens |
|---|---|---|
| meshes loaded at once | 2047 per client | past it the client closes during the load. A level has 700 to 1300, a whole extra level up to about 1290 more. The Bundle Manager counts extra bundles and content packs and refuses |
| placed objects in one spot | about 15,000 of one kind close together closed a server | the editor does not warn. Spread over the map more may fit, but large numbers are slow for every client |
| one terrain stroke | 150 dabs | see [terrain-editing.md](terrain-editing.md) |
| terrain brush radius | 2.5 to 200 m | |
| terrain editing | off with any extra content loaded | paint the terrain in a project without packs or extra bundles |
| editing vehicles in the inspector | not every change can be shown live | see [vehicle-edit-crash.md](vehicle-edit-crash.md) |

The object number comes from one test on one server. Take it as a warning, not as an exact border.

Developers: how it works inside, and how to test it, is in [developer-guide.md](developer-guide.md).
