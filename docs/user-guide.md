# MapEditor user guide

From an empty server to a level other people play: install, edit, save, build, run. Each step names the menu
entry or command that does it. Deeper documents are linked where a step has more to it.

## 1. Install

- A Venice Unleashed dedicated server, set up as in VU's hosting docs.
- `vumm install mapeditor@preview` in the server's `Admin` folder, or unpack a release zip into
  `Admin/Mods/MapEditor` and add `mapeditor` to `ModList.txt`.
- In `Admin/Startup.txt`: `vu.DisablePreRound true`. With a pre-round the round restarts on join.
- With vu-devenv, `./dev docker up` prepares the content packs before staging. For a standalone
  server run `python3 tools/content_packs/prepare_editor.py` from the source checkout before installing
  the mod. Set `BF3_GAME` to your BF3 folder if Steam is elsewhere. The script uses the level
  generator's Rime build or `RIME_REPL` if supplied. Keep the generated files under `sb/Win32/mapeditor`
  local to your installation. A second run reuses the cached references.
- Join the server, deploy, press **F1**. The first open takes a few seconds (the editor loads lazily).

## 2. Edit

- **Place:** find a blueprint in the **Project** panel (the level's blueprints, searchable) and click it: it is
  placed where the camera looks. **Select:** click the object, or pick it in the Hierarchy.
  **Move/rotate/scale:** the gizmo, W / E / R. **F** frames the selection, Alt+LMB orbits.
- **Undo/redo:** Ctrl+Z / Ctrl+Shift+Z, also in the History panel. Every player on the server sees every edit.
- **Inspector:** any field of the selected object's blueprint. The first edit clones the blueprint for that one
  object; the Overrides panel lists and reverts them, or applies one to every instance. See `ebx-editing.md`.
- **Terrain:** the mountain button or **T**: Raise, Lower, Flatten, Smooth. Each stroke is one undo step.
  Painting is off, and the toolbar says why, on a level that loads extra content (a content pack, another
  mod's bundles): VU's terrain editing crashes the client there (VeniceUnleashed#945). See `terrain-editing.md`.
- File > **Hotkeys** lists every key.

## 3. Extra content: the Bundle Manager

File > **Bundle Manager** chooses what else the level loads, saved with the project:

- **Content packs**: a family of levels' extra content in one tick box. The **RealityMod** pack is what
  RealityMod's maps need (other levels' vehicles, buildings and props, the terrain of those levels left out).
- **Extra bundles**: any bundle of any level, from the catalog (search e.g. `xp1_002`). A level's main bundle
  carries that whole level and is marked as such.

**Apply and reload level** reloads the level with the new content on the server and every client; the Players
list shows each client loaded the same. Save first: the reload starts from the saved project.

## 4. RealityMod maps in one click

File > **Import RealityMod Levels** downloads RealityMod's 21 level saves and stores each as a project named
`RealityMod <map>` with the RealityMod pack chosen. File > **Project Settings**, pick one, **Load**: the level
loads with the content it needs, nothing else to install. Edit, then save under your own name (File > Save as).

When importing an older JSON file or opening a project without a bundle manifest, the editor
checks the required bundles and the source levels of custom blueprints against each installed
pack's common bundle list. An explicit manifest takes precedence, including an empty selection.
Use **File > Bundle Manager** to change which packs load.

If the Console reports missing assets, the editor keeps the unavailable custom objects when
you save. Loading extra bundles prevents live terrain edits on affected VU versions.

## 5. Save and export

- File > **Save** (Ctrl+S) stores the project in the server's `mod.db`. File > **Save as** starts a new one.
- File > **Project Settings** lists projects and their saves: **Load**, **Delete**, **Export**.
- **Export** shows the project file (JSON: objects, overrides, terrain strokes, Bundle Manager content) to copy,
  and the three commands that build it, filled in for that save. A game client cannot write files, so the
  build runs where the server's `mod.db` is.
- File > **Import Project** takes a project file's text back in, on any server.

## 6. Build a level and run it

In the MapEditor folder (Python 3, and the .NET SDK for Rime; the first build fetches LevelLoaderGen and builds Rime),
one command, the one the Export panel shows filled in:

```
tools/level.py ship --id <id> --server <Server>
```

It exports the save to `build/<map>_<project>.json`, builds it, installs the mods into `<Server>/Admin/Mods` and adds
them to `ModList.txt`. Restart the server. The same, step by step:

```
tools/level.py export --id <id> --db <Server>/Admin/Mods/MapEditor/mod.db -o MP_001_MyLevel.json
tools/level.py build MP_001_MyLevel.json -o mods/rm-levelloader
tools/level.py install mods/rm-levelloader <Server>/Admin/Mods
```

- `build` (LevelLoaderGen at the commit the builds were verified with; `LEVELLOADERGEN_REF` overrides) bakes the project into the level loader mod (`rm-levelloader`) with LevelLoaderGen, and prints a
  drop report: anything it could not bake fails the build instead of going missing.
- When the project chose Bundle Manager content, `build` also writes `mods/rm-levelloader-content`, and
  `install` installs it. Add both to `ModList.txt`. A content pack's clones are built from the game on this
  machine (`--game`, default `$BF3_GAME` or Steam's Battlefield 3) with the generator's Rime. The level then loads with its content on a server that
  has neither MapEditor nor any other bundle loader.
- **RealityMod servers:** pass `--base <RMLevelLoaderGen checkout>` so the other RealityMod levels come from
  the team's saves, and `--no-content`: RealityMod's own bundle loader already loads the RealityMod pack, and
  RealityMod stops a server that runs a mod it does not allow. For production, the project file goes to
  RMLevelLoaderGen's `in/map_saves` as a pull request instead; its CI builds the same thing.
- `tools/level.py roundtrip FILE` and `tools/level.py diff A B` check a file without a game.

The whole pipeline, its guarantees and the engine limits behind them: `bake-pipeline.md`.

## 7. When something goes wrong

| symptom | what it is |
|---|---|
| "Project loaded with N objects skipped" in the Console | the save's blueprints live in content this level does not load: choose the pack or bundles in the Bundle Manager (a RealityMod map: Import RealityMod Levels) |
| terrain painting is off | the toolbar's text says why: extra content loaded (VU#945), or a level reload that kept its resources (load the project again) |
| a client shows "loaded different content" in the Bundle Manager | it joined with an older manifest: rejoin |
| the round restarts on join and the editor breaks | `vu.DisablePreRound true` is missing |
| a built level loads without its extra content | `rm-levelloader-content` is not in `ModList.txt` (`ship` adds it) |
