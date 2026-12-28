# From MapEditor to Reality Mod

How to change a Reality Mod map in MapEditor and play it on your own Reality Mod server. You don't need to know how to
program. You will copy a few commands into a black window.

**Written for** MapEditor 0.4.0-rc.1, Reality Mod 0.999.2, rm-levelloader 0.7.9 (RMLevelLoaderGen `4994380`,
LevelLoaderGen `df7267d`) and Windows, on 27 December 2026. With other versions, names and buttons can differ.

The example is Wake Island. For another map, use its row in [Maps and names](#maps-and-names).

| Part | What you do | What you have after it |
|---|---|---|
| [1](#1-set-up-the-mapeditor-server) | Set up the MapEditor server | An editor you open with F1 |
| [2](#2-load-a-level) | Load a level | Reality Mod's Wake Island, ready to edit |
| [3](#3-edit-and-save) | Edit and save | A saved project |
| [4](#4-set-up-the-level-builder) | Set up the level builder (once) | The folder `RMLevelLoaderGen` |
| [5](#5-export-and-build) | Export and build | The mod `rm-levelloader` with your map in it |
| [6](#6-set-up-the-reality-mod-server) | Set up the Reality Mod server (once) | A server that runs Reality Mod |
| [7](#7-play-your-map) | Play your map | Your map in Reality Mod |
| [8](#8-send-your-map-to-the-team) | Send it to the team | A pull request |

## Read this first

**You can only change maps Reality Mod already has.** Flags, spawns, vehicles and combat areas are part of Reality Mod
itself, not of your map. A map that is not in [Maps and names](#maps-and-names) needs a Reality Mod developer first.

**Not every edit reaches Reality Mod.**

| Reaches Reality Mod | Is left out, without a warning |
|---|---|
| Objects you place, move, rotate, scale, copy or delete | Terrain edits |
| Objects of the original map that you move or delete | Fields you change in the Inspector |
| | Changes to one part of a prefab (a group of objects placed as one) |
| | Things you made in the Assets, Prefabs or Vehicles menu |
| | Disabling an object: it still shows up. Delete it instead |

**You need:**

- A Windows PC with Battlefield 3 and **all five expansions**, and Venice Unleashed (VU) that starts and logs in.
- About 1 GB of free disk space.
- Two server keys from the [VU website](https://veniceunleashed.net/): one for the MapEditor server, one for the Reality
  Mod server.
- A **Reality Mod server licence**. Without it your Reality Mod server lets nobody in. Ask for it now, in the Reality Mod
  Discord, so you have it when you get to part 6. Send the GUID (the ID) of your second server key.
- File name extensions switched on in Windows: in a folder window, **View > Show > File name extensions**. Otherwise you
  can end up with `ModList.txt.txt`.

## 1. Set up the MapEditor server

1. Open your **Documents** folder and go to `Battlefield 3\Server`. Create the folders if they don't exist.
2. Put your first server key in `Server` and name it `server.key`.
3. In `Server`, create the folder `Admin`. In `Admin`, create the folder `Mods`. In `Mods`, create the folder `MapEditor`.
4. Download `MapEditor-0.4.0-rc.1.zip` from the
   [release page](https://github.com/BF3RM/MapEditor/releases/tag/0.4.0-rc.1).
5. Open the zip and copy everything in it into the `MapEditor` folder.

   You should see `Server\Admin\Mods\MapEditor\mod.json`.
6. In `Admin`, create these three text files with Notepad.

   `ModList.txt`
   ```
   MapEditor
   ```
   `MapList.txt`
   ```
   XP1_004 ConquestAssaultLarge0 1
   ```
   `Startup.txt`, with your own name and passwords
   ```
   admin.password "choose-a-password"
   vars.serverName "My MapEditor"
   vars.gamePassword "choose-another-password"
   vu.DisablePreRound true
   ```
7. In the Windows start menu, search for **VU Server** and start the 60 Hz one.

   You should see a window with server messages. Leave it open.
8. Start VU, find your server in the server browser and join it.
9. Choose a spawn point and spawn.
10. Press **F1**.

    You should see the editor's menus and panels. The first time takes a few seconds.

## 2. Load a level

Always start from Reality Mod's own version of the map. If you start from the plain Battlefield 3 map, your build
replaces everything the team already did on it.

1. Click **File > Import RealityMod Levels**.
2. In the window that opens, click **Import RealityMod levels**.

   You should see `RealityMod levels: 21 imported, 0 already there, 0 failed.` You only do this once.
3. Close the window.
4. Click **File > Project Settings**.
5. On the left, click `RealityMod XP1_004_Wake`.
6. Click **Load**.

   The map loads again. Spawn and press **F1** if the editor is not open. You should see Reality Mod's objects in place.
7. Look at the **Console** panel. There should be no line `Project loaded with ... objects skipped`.

## 3. Edit and save

1. Click **File > Save as**.
2. Type a name, for example `My Wake`. Use plain letters, numbers and spaces.
3. Click **Save**.

   You now have your own copy. The Reality Mod project stays as it was.
4. Place an object: search for it in the **Project** panel and click it. It appears where you look.
5. Move, rotate or scale it with **W**, **E** and **R**. **File > Hotkeys** shows all keys.
6. Press **Ctrl+S**. Do this often.
7. Check the save: click **File > Project Settings** and click `My Wake`.

   You should see your saves on the right with a number, for example `#23`, and below them `Map name: XP1_004` and
   `Gamemode: ConquestAssaultLarge0`. The newest save is at the top.

Two rules while you edit:

- **Don't add content in File > Bundle Manager**, and don't click **Load full packs** there. Reality Mod does not load
  that extra content, so those objects would be missing in the game.
- **Don't change the game mode.** It must stay the one in [Maps and names](#maps-and-names).

## 4. Set up the level builder

You do this part once.

1. Install [Git for Windows](https://git-scm.com/download/win). Keep the settings it suggests.
2. Install [Python](https://www.python.org/downloads/). In the installer, tick **Add python.exe to PATH**.
3. Open the start menu, type `cmd` and press Enter. A black window opens. This is the **command window**.
4. Copy these lines into it, one at a time, and press Enter after each:
   ```
   cd /d "%USERPROFILE%\Documents"
   git clone --recurse-submodules https://github.com/BF3RM/RMLevelLoaderGen
   cd RMLevelLoaderGen
   curl -fLo export_save.py https://raw.githubusercontent.com/BF3RM/MapEditor/0.4.0-rc.1/tools/export_save.py
   ```
   You should see `Documents\RMLevelLoaderGen`, with `export_save.py` and a folder `LevelLoaderGen` that is not empty.
5. Download [Rime](https://i.nofate.me/36goiuRT0V1fZWd.zip) in your **web browser**. It is the program that packs the
   level (35 MB). The builder tries to download it by itself, but that fails with `HTTP Error 403` at the moment.
6. In `RMLevelLoaderGen`, create a folder `rime`.
7. Open the zip and copy everything in it into `rime`.

   You should see `RMLevelLoaderGen\rime\RimeREPL.exe`.

## 5. Export and build

Repeat this part each time you want to try a new version of your map.

1. Open the command window and go to the builder:
   ```
   cd /d "%USERPROFILE%\Documents\RMLevelLoaderGen"
   ```
2. List your saves:
   ```
   python export_save.py --db "..\Battlefield 3\Server\Admin\Mods\MapEditor\mod.db" --list
   ```
   You should see a table with your projects. The newest is at the top. Remember the number in the `id` column of your
   newest `My Wake`.
3. Export that save. Replace `23` with your number:
   ```
   python export_save.py --db "..\Battlefield 3\Server\Admin\Mods\MapEditor\mod.db" --id 23 --out in\map_saves\XP1_004_Wake.json
   ```
   You should see `wrote in\map_saves\XP1_004_Wake.json: 559 object(s), ...` with your number of objects.

   This replaces Reality Mod's file for this map on your PC. That is right: there may be **only one file per map** in
   `in\map_saves`.
4. If there is a folder `mods` in `RMLevelLoaderGen`, delete it. It holds your previous build.
5. Build:
   ```
   python LevelLoaderGen\generate.py rm-levelloader 0.7.10
   ```
   Type the version exactly like this. Reality Mod 0.999.2 only accepts 0.7.9 or a higher 0.7 version.

   It takes under a minute. You should see `Superbundle successfully built!` many times, and at the end
   `You can find your generated mod here ...`.
6. **Check the result.** The last line also appears when the build failed. Open
   `RMLevelLoaderGen\mods\rm-levelloader\sb\Win32\CustomLevels`.

   You should see 21 folders. `XP1_004` must contain `XP1_004.sb` and `XP1_004.toc`.

Don't use `generate.bat`. It gives the mod version 0.3.9, which Reality Mod does not accept.

## 6. Set up the Reality Mod server

You do this part once. Reality Mod gets its own server folder, because it shuts the server down when MapEditor is loaded
with it.

1. In `Documents\Battlefield 3`, next to `Server`, create the folder `ServerRM`.
2. Put your second server key in it and name it `server.key`.
3. Download `Reality-Server-Full.zip` from [this release](https://github.com/BF3RM/Release_Packaging/releases/tag/release).
   Take it from this link: the links in that project's README lead to an old version.
4. Unpack the zip into `ServerRM`.

   You should see four folders in `ServerRM\Admin\Mods`: `RealityMod`, `rm-levelloader`, `BlueprintManager` and
   `VEManager`.
5. In `ServerRM\Admin`, create these three text files. The zip does not contain them.

   `ModList.txt`
   ```
   RealityMod
   rm-levelloader
   BlueprintManager
   VEManager
   ```
   `MapList.txt`
   ```
   XP1_004 AdvanceAndSecureStd 1
   ```
   `Startup.txt`, with your own passwords and the licence you got from the team
   ```
   admin.password "choose-a-password"
   vars.serverName "My Reality Mod test"
   vars.gamePassword "choose-another-password"
   RM.serverLicenseKey your-licence
   ```
6. In `ServerRM`, create the text file `start.bat`:
   ```
   "%LocalAppData%\VeniceUnleashed\client\vu.exe" -server -dedicated -high60 -skipChecksum -serverInstancePath "%~dp0."
   ```
   If you installed VU somewhere else, use that folder.
7. Close the MapEditor server and your game.
8. Double-click `start.bat`, start VU and join `My Reality Mod test`.

   You should be able to join and play Wake Island as it is in the current Reality Mod. Make sure this works before you
   put your own map in.

## 7. Play your map

1. Close the game and the Reality Mod server.
2. Delete the folder `ServerRM\Admin\Mods\rm-levelloader`.
3. Copy the folder `RMLevelLoaderGen\mods\rm-levelloader` into `ServerRM\Admin\Mods`.

   You should see `ServerRM\Admin\Mods\rm-levelloader\mod.json`.
4. Double-click `start.bat` and join.
5. Go to a place you changed.

   You should see your change.
6. Walk around, shoot and drive there. Look for floating objects, holes and places where you get stuck.

To change something: close the Reality Mod server, start the MapEditor server, load your newest save, edit, save, and
repeat parts 5 and 7.

## 8. Send your map to the team

1. Log in to [GitHub](https://github.com) and open
   [in/map_saves](https://github.com/BF3RM/RMLevelLoaderGen/tree/main/in/map_saves).
2. Click **Add file > Upload files**. If GitHub asks you to fork the repository, accept.
3. Drag in your `RMLevelLoaderGen\in\map_saves\XP1_004_Wake.json`. Keep the file name, so that it replaces the old file.
4. Write what you changed and where, and create the pull request.

The team checks it and puts it into the next version of `rm-levelloader`.

## Maps and names

| Map | File in `in\map_saves` | Game mode in MapEditor | Game modes for `ServerRM\Admin\MapList.txt` |
|---|---|---|---|
| Strike at Karkand | `XP1_001_Karkand.json` | `ConquestAssaultLarge0` | AAS, SKR, INS |
| Gulf of Oman | `XP1_002_Oman.json` | `ConquestLarge0` | AAS, SKR, INS, TRN |
| Sharqi Peninsula | `XP1_003_Sharqi.json` | `ConquestAssaultLarge0` | AAS, SKR, INS, TRN |
| Wake Island | `XP1_004_Wake.json` | `ConquestAssaultLarge0` | AAS, SKR |
| Alborz Mountains | `XP3_Alborz.json` | `ConquestLarge0` | AAS, SKR, TRN |
| Bandar Desert | `XP3_Desert_Bandar.json` | `ConquestLarge0` | AAS, SKR, INS, TRN |
| Armored Shield | `XP3_Shield.json` | `ConquestLarge0` | AAS, SKR |
| Azadi Palace | `XP4_Parl.json` | `ConquestLarge0` | AAS, SKR, INS |
| Operation Riverside | `XP5_001_Riverside.json` | `ConquestLarge0` | AAS, SKR, TRN |
| Nebandan Flats (Kandahar) | `XP5_002_Kandahar.json` | `ConquestLarge0` | AAS, SKR, INS |
| Kiasar Railroad | `XP5_003_Kiasar.json` | `ConquestLarge0` | AAS, SKR, INS |
| Sabalan Pipeline | `XP5_004_Sabalan.json` | `ConquestLarge0` | AAS, SKR |

- AAS is `AdvanceAndSecureStd`, SKR is `SkirmishStd`, INS is `InsurgencyStd` and TRN is `TrainingStd`.
- The map ID is the start of the file name: `XP1_004`, `XP3_Alborz`, `XP3_Desert`, `XP4_Parl`.
- All modes of a map use the same file, so your change shows up in every mode.
- The other nine imported levels are not in Reality Mod's normal map choice. Ask the team before you work on one.

## If it goes wrong

| What you see | What to do |
|---|---|
| F1 does nothing | Spawn first. Check that `ModList.txt` says `MapEditor` and that `Mods\MapEditor\mod.json` exists |
| The round restarts when you join, or the editor breaks | `vu.DisablePreRound true` is missing in `Startup.txt` |
| `Project loaded with ... objects skipped` | You loaded a project that needs other content. Load the `RealityMod ...` project from part 2 and start from that |
| A level failed to import | The server could not download it. Check your internet connection and click **Import RealityMod levels** again. It only fetches the missing ones |
| `python` is not recognized, or the Microsoft Store opens | Install Python again with **Add python.exe to PATH** ticked, then open a new command window |
| `git` is not recognized | Install Git, then open a new command window |
| `error: no database at ...` | The path after `--db` is wrong, often because Documents is in OneDrive. Find `mod.db` in your `MapEditor` folder, right-click it, choose **Copy as path** and paste that after `--db` |
| `can't open file ... generate.py` | The folder `LevelLoaderGen` is empty. Run `git submodule update --init` in `RMLevelLoaderGen` |
| `HTTP Error 403: Forbidden` | Rime is missing. Do steps 5 to 7 of part 4 |
| `FileNotFoundError` or "cannot find the file" after `Attempting to compile with Rime...` | `rime\RimeREPL.exe` is missing or in a folder too deep. If it disappeared, look in your antivirus |
| `JSONDecodeError` | A file in `in\map_saves` is damaged. The last `Processing file ...` line names it. Export it again |
| The build has no `XP1_004.sb` | Rime failed. Copy all the text from the command window when you ask for help |
| "This server is running an unlicensed version of Reality Mod" | The licence is missing or wrong in `ServerRM\Admin\Startup.txt`, or it belongs to another server key |
| The Reality Mod server closes a few seconds after it starts | There is another mod in `ServerRM\Admin\ModList.txt`. Only the four mods from part 6 are allowed |
| RealityMod does not load, with a message about `rm-levelloader` | The version is wrong. Build again with `0.7.10` |
| The map is there, but without your changes | Check these: you exported your newest save; there is only one file for this map in `in\map_saves`; the game mode in Project Settings is the one in [Maps and names](#maps-and-names); you copied the new build to `ServerRM` |
| Some objects are missing, the rest is there | They come from content Reality Mod does not load on this map, or they are edits from the "left out" list. Use other objects, or ask the team to load that content |

**Still stuck?** Open an issue at [BF3RM/MapEditor](https://github.com/BF3RM/MapEditor/issues). Write the map, the step
number and what you saw, and add your exported `.json` file. For a mistake in this guide, write in
[issue #409](https://github.com/BF3RM/MapEditor/issues/409).

More about the editor: [user guide](user-guide.md). How a build works inside: [bake pipeline](bake-pipeline.md).
