# Objects that the level does not have

The Content Browser lists every object of the installed game under **All maps**. **This level** has only what the running level loaded. A search there ends with a line such as `34 in all maps`, which opens **All maps** with the same search. The author selects one, sees it in the preview, and places it with **Place**, a double click, or by dragging it into the level. A drag shows the object under the mouse. Escape ends it without placing anything. The level does not load again for this. It works on the maps of the game and on [new maps](new-map.md).

## What the author sees

- An object that the level does not have has a small arrow beside its type. After it is selected for 0.5 seconds, the game loads it and the preview shows it. An effect plays there.
- The browser keeps a picture of each object that it loaded once, also for other levels.
- An object above 5 MB says so while it loads, because every player receives it.
- An object that cannot load into the running level comes with the next one. The browser then offers **Save and Reload**, and **Remove from project**.

## How it works

`ext/Server/ProjectObjects.lua` owns the objects of the current project.

1. It asks Rime for the object (`build_object`, the job of the same name in VU's asset compiler). Rime copies the blueprint and all that it needs into a superbundle with one bundle, `object_ID`. The identifiers stay those of the game.
2. `StagedBundles` sends the files to every player and loads the bundle on the server and on every client. A player who joins later gets it with the level.
3. The browser hears which blueprints it can place (`ProjectObjects:Offer`). An object with network ids gets them first, and only when it is placed (`RegisteredCopies`), because a level has ids for 80 such objects.

The project keeps a record for each object with a placement: the catalog item, the two files and the blueprints in the bundle. A save without the last placement has no record. If the files are missing when a project loads, for example after an import, `MakeMissing` makes them again first.

A loaded bundle stays until a project loads, also when the author only looked at its object.

## Full detail of the expansion packs

The nearest model detail and the full textures of an expansion pack are only in `Xp1Chunks` to `Xp5Chunks`. The game mounts one of them only for levels of the same pack. On other levels these objects are black or do not show. So `ProjectLevel.MountExpansionChunks` mounts all five before each level load, in the editor and in a built mod.

## Build

- A new map gets the objects from Rime, which puts them into the bundles of the map.
- The mod of a level of the game carries one more superbundle with all placed objects that the level does not have, `<superbundle>_<list>`. `<list>` stands for the list of objects, because the game keeps the files of a name that it knows. What several objects need is in it once. `AssetServer.lua` has Rime make it before the build, and uses it again while the list stays the same. Every player downloads it, so the result of the build tells its size.
