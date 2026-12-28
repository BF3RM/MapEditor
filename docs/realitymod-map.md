# From MapEditor to a Reality Mod map

How to change a map in MapEditor and play it in Reality Mod. How to use the editor itself is in the
[user guide](user-guide.md).

New to this, or on Windows with the release zip? [map-to-realitymod.md](map-to-realitymod.md) has every single step. This page is
the short way with the MapEditor source, where `level.py ship` builds and installs in one command.

Written for MapEditor 0.4.0-rc.1, RealityMod 0.999.2 and rm-levelloader 0.7.9.

## Who owns what

| Part of the map | Where it is |
|---|---|
| Buildings, props, terrain | the MapEditor project, built into the mod `rm-levelloader` |
| Flags, spawns, vehicles, tickets, borders, minimap | Lua files in [RealityMod](https://github.com/BF3RM/RealityMod), [step 5](#5-flags-spawns-and-vehicles) |

## 1. Setup

You need two servers, or one whose `Admin/ModList.txt` you switch:

- **Editor server:** install MapEditor as in [the user guide](user-guide.md#1-install).
- **Reality Mod server:** `vemanager`, `blueprintmanager`, `rm-levelloader` and `realitymod` in `ModList.txt`.

A released Reality Mod stops the server after three seconds when any other mod runs, and MapEditor is such a mod.
Only a Reality Mod from source allows both (`IS_DEBUG_MODE` in `ext/Shared/Config/Dev.lua`).

To build, you also need Python 3, the .NET SDK, Battlefield 3 on the same computer, and a checkout of these two:

```
git clone https://github.com/BF3RM/MapEditor
git clone https://github.com/BF3RM/RMLevelLoaderGen
```

## 2. Load the map

1. Join the editor server and press **F1**.
2. **File > Import RealityMod Levels**. It adds a project `RealityMod <map>` for each map.
3. **File > Project Settings**, choose your map, then **Load**.

Start from this project and not from the plain Battlefield map. Otherwise you lose all that Reality Mod already changed.

Keep the map and its Battlefield game mode. Reality Mod finds the layout by them: Gulf of Oman is saved in
`ConquestLarge0`, and Advance and Secure, Skirmish, Insurgency and Training all use that layout. The list is
[`in/gamemode_map.json`](https://github.com/BF3RM/RMLevelLoaderGen/blob/main/in/gamemode_map.json).

## 3. Edit and save

1. **File > Save as** with a name of your own.
2. Edit, and save often with **Ctrl S**. Each save is a revision that you can load again.
3. Note the ID of the revision in **Project Settings**.

Don't place flags, spawns or vehicles in the editor. Reality Mod brings its own.

## 4. Build it and play

Stop the Reality Mod server. Then, in the MapEditor checkout:

```
python3 tools/level.py ship --id <ID> --name rm-levelloader --version 0.7.10 --base ../RMLevelLoaderGen --db <EditorServer>/Admin/Mods/MapEditor/mod.db --server <RealityModServer>
```

`<EditorServer>` and `<RealityModServer>` are the folders with `Admin` in them.

- `--name rm-levelloader` is important. Without it the map gets a mod of its own, and Reality Mod stops the server
  because it does not know that mod.
- `--version` must be 0.7.9 or a higher 0.7, or Reality Mod does not accept the mod.
- `--base` keeps the other maps and tells the mod which game modes use your layout.
- The first build takes several minutes. If something in the project cannot be built, it says what and stops.

Put your map first in `Admin/MapList.txt` of the Reality Mod server and start it:

```
XP1_002 AdvanceAndSecureStd 1
```

The other modes are `AdvanceAndSecureAlt`, `SkirmishStd`, `InsurgencyStd` and `TrainingStd`. A map has only the modes that its
file in RealityMod lists. If you changed the terrain, the map must be the first one after the server starts.

Everyone who joins gets the map from the server. Nobody else needs the editor.

## 5. Flags, spawns and vehicles

They are in RealityMod, in `ext/Shared/Maps/MapDefinitions/<map>/GameModes/<Standard or Alternate>/<mode>.lua`:

| Field | What it is |
|---|---|
| `capturePointsDefinitions` | flags: name, position, radius, and which flag comes before and after |
| `cacheDefinitions` | weapon caches, only in Insurgency |
| `spawnPoints` | where the teams spawn |
| `vehicleSpawnDefinitions` | vehicles |
| `boundaries`, `playableVolumes` | main bases and the border of the map |
| `tickets`, `teams` | tickets and factions |

To get a position, move an object to the place in the editor and read its position in the Inspector. Test these changes with
a Reality Mod from source.

If you moved a building or closed a road, check the flags, spawns and vehicles near it.

A map that Reality Mod does not have also needs an entry in `ext/Shared/Maps/MapManager.lua`, and a line in
`in/gamemode_map.json` of RMLevelLoaderGen. Ask a developer first.

## 6. Send it to the team

1. Export the project to a file:
   `python3 tools/level.py export --id <ID> --db <EditorServer>/Admin/Mods/MapEditor/mod.db -o MyMap.json`
2. In RMLevelLoaderGen, replace the file of your map in `in/map_saves` with it. Keep the old file name. There must be only one
   file for a map and game mode.
3. Open a pull request there, with pictures of what you changed.
4. Open a second one in RealityMod if you changed step 5.

A developer then makes a release of `rm-levelloader`, and the servers get it from there.

**Check this before you send a map.** The generator that makes the releases today leaves some things out without a message: changed
fields of an object (such as the colour of a light), terrain, and moved or deleted parts of a prefab. Your own build in step
4 has them. Until [this pull request](https://github.com/BF3RM/RMLevelLoaderGen/pull/29) is merged, write in yours that the map
uses them.

## When something goes wrong

| What you see | What it is |
|---|---|
| The server stops a few seconds after the start | `ModList.txt` has a mod that Reality Mod does not know. The server log names it |
| The map looks as before | The mod is not named `rm-levelloader`, or the project was saved in another map or game mode |
| Objects are missing in the editor | The project was not made with **Import RealityMod Levels**, see [the user guide](user-guide.md#7-when-something-goes-wrong) |
| `Next map … is not supported` in the log | Reality Mod has no file for this map |
