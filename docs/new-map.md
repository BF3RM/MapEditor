# New maps

**File > New Map** starts a project with a level of its own: flat ground, daylight and start positions for each game mode. It asks for a name, a file name, a size and the game modes. The same dialog opens from the project window. **File > Map Settings** changes them later.

[The shooting range tutorial](shooting-range-walkthrough.md) builds a whole small map step by step.

To start the next map from this one, save the project under another name with **File > Save as**. Then give the copy its own name and file name in **Map Settings**, because one server cannot have two maps with the same file name.

You fill the map with the usual tools: objects, prefabs, terrain, light and mode objects. The **Map** panel has the [border and the flight height](map-border.md) and the [water](water.md), and makes the [minimap](minimap.md). **Build** gives a mod with a real map superbundle, and a server adds it with `mapList.add NAME MODE ROUNDS`. That server and its players need only this mod.

## What the author can choose

| Field | Rule |
| --- | --- |
| Name | Free text. It names the project and is the title of the map. |
| File name | 3 to 32 letters, digits or `_`, first a letter. It cannot be part of the path of a map of the game, because the server finds a map by a part of its path. It cannot begin like `XP1_`, which the game takes for an expansion pack. |
| Width, length | Whole metres, from `MinSize` to `MaxSize` of `Maps.EditorMap` (`ext/Shared/GameData/Maps.lua`). The centre of the map is at 0, 0, so objects and terrain strokes stay in place when the size changes. |
| Game modes | At least one of `Maps.EditorMap.GameModes`. With more than one, **Edit in** chooses the mode that loads. |

## Light

The **Light** panel sets the direction, the height, the strength and the colour of the sun and the strength of the sky light. Every change shows at once, can be undone, and is in the save and in the build. Values are records on the map's own visual environment (`VE_EditorMap`), so they can also be edited in the EBX window. **Reset the light** gives back the light that the map was made with.

The panel also changes the sun of a stock map. A stock map can have several lights, and the game shows one of them for each area. The panel opens with the light that you see, and its menu chooses another. The sky light of a stock map comes from Enlighten, so the panel does not show it there.

The sky light is all the light in the shade. A stock map calculates that light for each place with Enlighten, but a new map has one colour from above and one from below for the whole map. So the inside of a closed building is as bright as the shade outside, and a coloured wall does not colour the ground beside it. [Baked light](#baked-light) changes this in the built mod.

A map that was made before the sky light existed has black shade until its **Sky light** strength changes in the panel.

## Symbols

Objects with nothing to see in the game show a small symbol in the viewport that always faces the camera.

| Symbol | Object |
|---|---|
| Person | Start position |
| Vehicle | Vehicle spawn |
| Flag | Flag, base, Rush station |
| Lamp | Light |
| Speaker | Sound |
| Spark | Effect, for example smoke or fire |
| Camera | Camera |
| Frame of four corners | Area, trigger |
| Joined points | Logic |
| Diamond | All others |

A click on a symbol selects its object, also when the symbol is far away or behind a wall. A symbol behind a wall is weaker. A start position, a vehicle spawn and a camera show an arrow in the direction in which they look when the mouse is on them or they are selected.

**Overlays > Symbols** turns them off, and **Draw distance** limits them. A map of the game has hundreds of its own lights, sounds, effects and logic objects. Their symbols show only with **Overlays > Lights, sounds of the level**. The symbols of the objects that you placed always show. Symbols are not in Test Build or in the built mod.

**Overlays > Selection collision** shows with green lines what vehicles and other objects bump into, for each selected object. It is off at first. The lines have the scale that the collision has in the game, so they show when it differs from the model.

An object without a place of its own, such as a light directly in a world part of the level, has no symbol, because a click could only select the whole world part.

## Objects of the game modes

The outliner shows the objects of the loaded mode under **Vanilla**, in the folder of the mode: `base_us`, `flag_A`, `flag_A_spawn_1`, `stage_1_station_A` and so on. Move, turn, copy and delete them with the normal tools. Undo works as usual. The start positions of Team Deathmatch are in one row for each zone. The tick of that row selects all of them. Players see the change after **Save and Reload**, because the game reads these objects only when a level loads.

- A flag takes its spawns along. Each spawn is also an object of its own, below the flag.
- A copy of a flag has its own spawns and gets the first letter that no other flag has. Its letter stays when another flag goes later. The outliner shows it with the name of the original.
- The game has names for flags from A to H, so with eight flags the next copy keeps the letter of its original. The row of flags above the tickets shows seven flags.
- A copy belongs to the mode of its original. Other placed objects are in every mode.
- `stage_1_station_A` and `stage_1_station_B` place the crates of a Rush stage and the attack zone around them. A copy of a station does nothing, and a deleted station leaves its crate.
- A deleted object of the level is not in the outliner after the project loads again. Undo brings it back only before that.

## Logic between objects

Placed objects can switch each other on and off, with a delay if needed. Example: a target that falls when it is hit and stands up again after 3 seconds.

1. Find `PopperTarget_Figure` under **All maps** in the Content Browser, select it and click **Place**.
2. Select the target in the level and choose **Prefabs > Prefab library**. Type a name, for example `popup target`, below **New prefab** and click **From selection**. The target is now a prefab that can hold its own logic.
3. Click **Open Blueprint** in Details. The graph shows the target as a node.
4. Right-click empty space in the graph, search for `Delay` and click it. Set **Delay** to 3 in Details.
5. Drag a wire from **Finished** of the target to **In** of the Delay, and one from **Out** of the Delay to **Activate** of the target.
6. The target lies on the ground when the level starts. Add a second Delay, set it to 1, tick **Auto Start** and drag a wire from its **Out** to **Activate** of the target.
7. Click **Test Build** and shoot the target.

Logic does not run while you edit. It runs in Test Build and in the built mod.

To make more targets, go back to the tab **Level**, select the target and use **Edit > Duplicate**, or place the prefab again. Each one falls and stands up by itself. A change in the graph of the prefab reaches all of them. To give one target another delay, select it in the level, type `delay` in **Filter properties** of Details and change the value. It keeps this value when the prefab changes.

To join objects of the level without a prefab, click **Open Blueprint** for one of them and then the name of the level, `EditorMap`, in the path above the graph. The graph of the level has every placed object. Ctrl+D copies the selected nodes with the wires between them. **Edit > Duplicate** copies only the object, without these wires.

The server and each player run the logic on their own. A player who joins while a target lies on the ground can see it in the wrong position until the next hit.

## How it works

`ext/Server/MapProject.lua` owns the map of the current project.

1. `NewMapLevel.lua` makes the level, its ground and its light, `NewMapModes.lua` the game modes, see [Game modes](#game-modes). Their partitions go to Rime with a request (`create_level`, the job of the same name in VU's asset compiler). Rime makes the terrain, copies what the partitions refer to, and returns two superbundles: `Levels/NAME/NAME` with the complete level, and `Chunks/NAME` with the fine parts of the terrain, which the game streams while a player moves.
2. The project gets one record with the request and the four files (`.toc` and `.sb` of both) of the asset compiler's store (`MapProjectRecords` in `GameplayProject.lua`). An export has the record without the files. If the files are missing when a project loads, for example after an import, `MakeMissing` makes them again first.
3. `StagedBundles` stages both superbundles on the server and sends them to every player. The level changes when all of them have it. A player who joins later gets it before the level's bundles load.

While you edit it, the level is always `Levels/EditorMap/EditorMap`. The server copies the game's list of levels once at its start and `mapList.add` refuses any other name, so MapEditor adds this one name at the start and every new map uses it. Build gives the level its own file name.

Two maps therefore have the same bundle names. The game takes a bundle from the first mounted superbundle that has it, in no fixed order. For this reason the superbundles of a map have names that begin with `map_`, and only the last staged pair stays mounted. `ext/Shared/Modules/StagedBundles.lua` takes the older pair away in `Level:LoadResources`, when no level uses it.

Making a map again keeps the ids of its objects. A change in Map Settings makes the level again, saves the project and loads it. It is not an undo step.

### The level

The settings of the level and the materials of its ground come from Operation Firestorm (`levels/mp_012`), the light, sky and exposure from the day of Kharg Island as one set (`levels/mp_018/lighting/ve_mp018_night`). The objects, the ground and the minimap pictures of Operation Firestorm are not used. The minimap has three small black pictures, so that MapEditor can put others in their place while the level runs.

The light in the shade is `SkyColor` (surfaces that look up) and `GroundColor` (surfaces that look down) of the outdoor light. The maps of the game get it from Enlighten, which needs data calculated for all objects of a map. Without it, objects also have no reflections of their surroundings.

`PlacedObjects.lua` puts the placed objects into world parts, with at most 250 in each. A level of the game gets its placed objects from it in the same form.

### Game modes

`NewMapModes.lua` has a table with the modes. `ModeBuild.lua` puts them into the request. Each one is a sub-world with a bundle of its own, which the level loads when the server starts the mode.

| Mode | At the start | A round ends when |
| --- | --- | --- |
| `ConquestLarge0` | Two bases, five flags in a zigzag between them, 300 tickets | A team has no tickets |
| `ConquestSmall0` | Two bases, three flags, 250 tickets | A team has no tickets |
| `TeamDeathMatch0` | Four zones with spawns around the middle | A team has 100 kills |
| `GunMaster0` | As Team Deathmatch | A player has gone through the 17 weapons, 32 kills |
| `SquadDeathMatch0` | As Team Deathmatch, for four teams | A team has 50 kills |
| `RushLarge0` | Four stages with two stations each, 75 lives | The attackers destroy the last stage or have no lives |
| `SquadRush0` | Two stages, 20 lives. The mode uses the first station of a stage only | As Rush |
| `CaptureTheFlag0` | Two bases with a flag each, 20 minutes | A team has 3 captures or the time is over |

The logic, teams, score, screens and voices are prefabs of the game (`gameplay/gamemodes/conquest`, `gameplay/level_setups/...`). The mode of a map holds only what differs between maps.

`NewMapPlaces.lua` calculates the places from the two sides of the map. The mode follows the longer side:

- The bases stand 3/8 of the longer side from the middle, 250 m at most. The flags or stages lie between them.
- The combat area is the whole rectangle. In Conquest each team has its own shape for it, and in Rush also each stage, so that one can change alone.
- Each base, flag, zone and stage has 8 spawns.
- A flag has a radius of 10 m. On a map below about 120 m (Conquest Large) or 92 m (Conquest Small) the circles end where they would touch.

The partitions of a mode:

- `levels/<name>/<mode>` is the `SubWorldData`. It links the prefabs to spawns and areas, and it holds their fixed values in its interface: tickets, cameras of the spawn screen, the places of the Rush stations.
- `levels/<name>/<mode>/objects` is the world part with the objects: `ReferenceObjectData` for prefabs, `VolumeVectorShapeData` for the combat areas and the zones, and a `UICombatAreaEntityData` for each combat area. That one shows the outside of the area on the minimap, with a picture that all modes share.
- `levels/<name>/<mode>/flag_a`, `base_us` and so on are prefabs with a flag or base, its fixed values and its spawns, so that they move together.
- `levels/<name>/<mode>/flag_a_spawn_1` and so on are prefabs with one `AlternateSpawnEntityData`. The interface takes the link `Spawn`. The editor shows objects that place a prefab, so a spawn is one. The spawns of the other modes are the same, placed in the world part.
- `levels/<name>/<mode>/stage_1_station_a` and so on are prefabs without objects that show the places of the Rush stations. The game makes the station from a value in the interface of the sub-world. The id of that field is the hash of the guid of the object that places the prefab. `ProjectLevel.lua` writes the value when the object moves: the place relative to the Rush prefab, which is 50 m below the ground.

The prefab of a spawn has `AlwaysCreateEntityBusServer` and `InterfaceHasConnections` set. Without them the server finds no entity bus for the spawn and crashes at the deploy. A spawn works only through its link. To take one away in a running level, disable the entity in its prefab: the game crashes when a linked spawn has no entity.

To add a mode, add a row to `MODES` in `NewMapModes.lua`. Read the links and fields from a level of the game that has the mode.

## Build and Test Build

Props do not break, fall or move while you edit, on every map, so a test shot cannot destroy your work. They do in Test Build and in the built mod.

`BuildLevel.lua` sends Rime the request together with the content: the game modes with the ready-made objects, placed objects, changes of the map's own objects, terrain strokes and imported assets. Nothing of the edited level's file is read back, so a build depends on the project only.

The server does not know the author's file name, so Test Build has Rime make the same content as `EditorMap` and stages it like the map of a project. It only saves the project first. **Save and Build Mod** is what writes the mod folder. **Return to Editing** loads the saved project again.

`ProjectLevel.lua` in the built mod adds the level to the game's list of levels, on the server and on the client. It applies the changes of the map's own objects when the level's data loads, in the editor and in the built mod. It also mounts `Chunks/NAME`. Without that the server waits forever at "Loading terrain".

`Levels` in the built `mod.json` has the name and title of the map and the name and title of each game mode, for programs that list the map before the mod runs.

A round restart keeps the data of a built map, as on a map of the game. The server needs a version of VU that keeps the checksum of the level's first load. An older one refuses every player who joins after a restart ("Level Checksum Failed!").

### Baked light

**Bake the light** in the build window calculates how the sun, the sky and the lamps light the shade and the rooms of the level, with the objects, the ground and the lamps of the project. It works for a new map and for a changed map of the game. The level in the editor does not change. The light is in the built mod and in the next **Test Build** of the same build.

The bake starts when the mod is built, and the mod works without it. The author can go on with the work, close the window, or clear the box to stop. The tool bar shows the step. On a computer with an RTX 5090 that was busy with other work, a small new map took 24 seconds, Caspian Border and Operation Métro 5 to 8 minutes, and Operation Firestorm 7 minutes. An older card takes much longer: a GTX 1650, which has no ray tracing, needed 474 seconds for Donya Fortress, and an RTX 5090 16 seconds. The GTX 1650 was not done with Grand Bazaar after 20 minutes. Without a graphics card the processor does the work, which takes much longer. The window says at the end how much the light adds to the download, and what it does not know. A surface with a changed material still gives the light of its old colour.

`LevelLight.lua` starts the bake with `AssetCompiler:BakeLight` and puts the light into Test Build. A new build stops the bake of the last one. Test Build plays a new map as `EditorMap`, and the game finds the light by the name of the level, so the same light is packed a second time under that name. `ProjectLevel.lua` loads the light before the level (`data.light`), because the first bundle with a name wins. When two mods bring light for the same level, the one that comes first in `ModList.txt` wins.
