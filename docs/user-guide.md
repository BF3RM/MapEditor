# User guide

From an empty server to a map that other people play. New to the editor? Start with the
[tutorial](shooting-range-walkthrough.md): it makes a small map step by step, with pictures.

## 1. Install

1. Set up a Venice Unleashed server ([VU's guide](https://docs.veniceunleashed.net/hosting/setup-win/)).
2. Run `vumm install mapeditor@preview` in the server's `Admin` folder. Or unpack a release into `Admin/Mods/MapEditor` and
   add the line `mapeditor` to `Admin/ModList.txt`.
3. Add the line `vu.DisablePreRound true` to `Admin/Startup.txt`. Without it the round starts again when you join.
4. Join the server and press **F1**. You do not need a soldier for that. The first time takes a few seconds.

**F1** switches between the editor and the game.

## 2. The window

- **Outliner**, on the left, lists the objects of the level. Yours are below **Custom**.
- **Details**, on the right, shows the selected object.
- **Content Browser**, at the bottom, lists the objects that you can place.
- The menu **Window** opens every panel, and **Reset layout** puts them back.
- **File > Hotkeys** lists all keys and mouse buttons.

Hold the right mouse button to look around, and fly with **W**, **A**, **S** and **D**. **F** goes to the selected object.

## 3. Edit

- **Place:** find an object in the Content Browser, then press **Place**, double-click it or drag it into the level.
  **All maps** has every object of the game. The level does not load again for most of them
  ([more](objects-of-the-game.md)).
- **Select:** click an object in the level or in the Outliner. A click with **Ctrl** adds one.
- **Click through:** the dotted square next to the eye in the Outliner makes clicks in the level go through an object. The
  project keeps it.
- **Move, turn, scale:** the buttons at the top, or type the numbers in Details.
- **Copy:** **Ctrl D** makes a copy. **Edit > Duplicate in a Row** makes many at equal distances.
- **Undo:** **Ctrl Z**, and **Ctrl Shift Z** to do it again. The panel **History** lists the steps.
- **Change an object:** edit a field in Details. The change belongs to this one object. The panel **Local Changes** lists the
  changed fields and takes one back. **Apply to Blueprint** there changes every object of this kind.
- **Prefabs:** **Prefabs > Prefab library** keeps groups of objects that you want to use again. A change of the prefab
  reaches all its uses ([more](workspace/prefabs.md#prefabs-of-the-author)).
- **Ground:** press **T**. You can raise, lower, flatten and smooth it, and paint its layers, colours and materials. **Esc**
  ends it ([more](terrain-editing.md)).
- **Weapons, ammunition and vehicles:** the menu **Gameplay**.

Everybody on the server sees each edit at once.

## 4. A new map

**File > New Map** makes an empty map with a name, a size and game modes. **File > Map Settings** changes them later.
Objects that only one mode has, light and the symbols in the level: [New maps](new-map.md).

## 5. Projects

- **File > Save** (**Ctrl S**) saves on the server. The top bar says **Unsaved changes** until then.
- **File > Save as** saves under another name.
- **File > Open Project** lists the projects. **Load** opens one and loads its level for everybody. **Delete** has no undo.
- To take a project to another server, press **Export** there and copy the text. On the other server choose
  **File > Import Project** and paste it. The text does not hold the models, motions, sounds and pictures of weapons.

The projects are in `mod.db` in the folder of the mod, and the files of the weapons are in `Admin/Authoring/store`. Copy
both for a backup.

## 6. Play it and give it to players

1. **File > Test Build** builds the project and loads the result for everybody on the server.
   **Return to Editing** at the top brings the project back.
2. **File > Save and Build Playable Mod** writes a mod to the server's `Admin/Authoring/builds`. To install it, copy its
   folder to `Admin/Mods` of the server that you play on, and add the name of the folder to `Admin/ModList.txt`.

   One command can do both. It needs Python and a git checkout of
   [MapEditor](https://github.com/BF3RM/MapEditor), because the installed editor does not have the script. Run it in
   the checkout:

   ```
   python3 tools/level.py ship "<project>" <Server> --builds <EditorServer>/Admin/Authoring/builds
   ```

   `<Server>` is the folder with `Admin` in it of the server that you play on, and `<EditorServer>` that of the server
   with the editor.
3. A new map also needs a line in `Admin/MapList.txt`. The tutorial has [an example](shooting-range-walkthrough.md#give-the-range-to-the-players).
4. Start the server again. The players do not need the editor.

A mod for a map of the game does nothing on other maps.

RealityMod's level pack has its own way: [Baking a save](bake-pipeline.md#0-the-pipeline-in-one-page).

## 7. When something goes wrong

| What you see | What it is |
|---|---|
| The brush for the ground is red or off | The Terrain panel says why |
| **Save and Reload** in the Content Browser | A few objects cannot load while the level runs. Press it, then place the object |
| Objects of a project are missing after it loads | The level does not have them, for example because the project is from another map. The Console says how many. A save keeps them. **File > Save and Build Playable Mod** names them and can remove them |
| A menu entry is grey | Hold the mouse on it to read why |
| The round starts again when somebody joins | `vu.DisablePreRound true` is missing |
| A built mod does nothing | Its name is not in `ModList.txt`, or the server runs another map or mode than the one it was built for |

More for the first map: [If something looks wrong](shooting-range-walkthrough.md#if-something-looks-wrong).
