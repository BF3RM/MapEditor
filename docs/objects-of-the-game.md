# Objects that the level does not have

The Content Browser lists every object of the installed game under **All maps**. **This level** has only what the running level loaded. A search there ends with a line such as `34 in all maps`, which opens **All maps** with the same search. The author selects one, sees it in the preview, and places it with **Place**, a double click, or by dragging it into the level. A drag shows the object under the mouse. Escape ends it without placing anything. The level does not load again for this. It works on the maps of the game and on [new maps](new-map.md).

Use the map menu beside the type filters to keep the same search and category while changing maps. **This map** opens the folders of the running level. **All maps** searches the installed game. The menu lists saved maps of the author by title, then maps of the game by name.

A game map includes the assets in its level bundles for all modes. **Shared** marks assets that these bundles reference in shared game files, including through other shared assets. They follow the level's own assets. Select an asset to see its maps. A saved map lists installed objects and dependencies from its latest save. **This map** includes live changes.

## What the author sees

- An object that the level does not have has a small arrow beside its type. After it is selected for 0.5 seconds, the game loads it and the preview shows it. An effect plays there.
- The browser makes a picture of each object that comes into view and keeps it on the computer of the author, also for other levels. An object without a mesh keeps its symbol.
- When the pointer stays on an object, a larger preview opens above it and the object turns.
- An object above 5 MB says so while it loads, because every player receives it.
- An object that cannot load into the running level comes with the next one. The browser then offers **Save and Reload**, and **Remove from project**.

## How it works

`ext/Server/ProjectObjects.lua` owns the objects of the current project.

1. It asks Rime for the object (`build_object`, the job of the same name in VU's asset compiler). Rime copies the blueprint and all that it needs into a superbundle with one bundle, `object_ID`, or `texture_ID` for a texture of the ground. The identifiers stay those of the game.
2. `StagedBundles` sends the files to every player and loads the bundle on the server and on every client. It loads after the game mode, and a player who joins later gets it in the same place. A texture loads with the level.
3. The browser hears which blueprints it can place (`ProjectObjects:Offer`). An object with network ids gets them first, and only when it is placed (`RegisteredCopies`).

The project keeps a record for each object that it uses: the catalog item, the two files, the blueprints in the bundle and the partitions that only the bundle brought into the level. An object is used if it is placed, or if a changed value names something of its bundle, for example its mesh. A save without the last use has no record. An object that the project [keeps without the level](workspace/projects.md#objects-that-do-not-load) counts as a placement. If the files are missing when a project loads, for example after an import, `MakeMissing` makes them again first.

A ground texture of another map (**Layer Textures** in the Terrain panel) comes the same way, as an object without blueprints. So does a picture of the author: Rime makes the texture from the file (`picture` of `build_object`), and the record keeps the copy of the file in the store. The project keeps its record while an edited ground surface or a changed value shows the texture.

A loaded bundle stays until a project loads, also when the author selected its object and did not place it.

## Pictures

Pictures and the preview under the pointer must not add anything to the level, so they do not use the bundles above. `ext/Client/ObjectBundle.lua` asks `ext/Server/ObjectBundles.lua` for a bundle of its own. Rime makes it for up to 32 objects of one source at a time, because it reads the whole source for the first of them. Only the client of the author gets the files. It loads them into a compartment of its own, and deletes them after the last picture.

`ext/Client/AssetThumbnail.lua` draws up to 8 objects at a time, each in a view of its own. The answer to an author's own request to Rime comes after the group that Rime works on.

The editor can come with pictures. `WebUI/public/pictures.zip` has one for each object of the game and says which objects have none, for example decals and collision shapes, whose picture would show only the background. Their tile has the symbol of the type. An object that is not in the file gets its picture as above.

The file is not in git. To make it, show all objects in the Content Browser, so that the client keeps their pictures in the folder `thumbnail_cache` of the game. Then run `tools/ship_pictures.py` with this folder. Every build of the page takes the file from `WebUI/public`. Without the file the build works, and all pictures are made in the game. The names in the file hold `SETTINGS` of `AssetThumbnail.vue`, so make the file again when it changes.

## Full detail of the expansion packs

The nearest model detail and the full textures of an expansion pack are only in `Xp1Chunks` to `Xp5Chunks`. The game mounts one of them only for levels of the same pack. On other levels these objects are black or do not show. So `ProjectLevel.MountExpansionChunks` mounts all five before each level load, in the editor and in a built mod.

## Build

- A new map gets the objects from Rime, which puts them into the bundles of the map.
- The mod of a level of the game carries one more superbundle with all placed objects that the level does not have, `<superbundle>_<list>`. `<list>` stands for the list of objects, because the game keeps the files of a name that it knows. What several objects need is in it once. `AssetServer.lua` has Rime make it before the build, and uses it again while the list stays the same. Every player downloads it, so the result of the build tells its size.
