# Developer guide

How MapEditor is put together, which rules keep it from crashing the game, and how it is tested. For using the
editor see [user-guide.md](user-guide.md); for the words used here see [Terminology.md](../Docs/Terminology.md).

Several failures below end the game process without a line in the log: `pcall` catches Lua errors, not a bad read
inside the engine. That is why the rules are strict.

## 1. The three parts

| part | where | what it does |
|---|---|---|
| Page | `WebUI/` (Vue, three.js), shipped as `ui.vuic` | panels, selection, gizmo, history |
| Client | `ext/Client/` and `ext/Shared/` | passes page and server messages on, builds the objects in this game |
| Server | `ext/Server/` and `ext/Shared/` | decides the order of edits, builds the objects in its game, stores projects |

Server and client are two realms. Each runs the same edit on its own copy of the level. No engine object ever
crosses between them, only text and numbers.

### An edit, step by step

1. The page builds a command and `VEXT.ts` `SendCommand` gives it an id and a sender. It goes to the client as JSON
   (`MapEditor:SendToServer`).
2. `ClientTransactionManager` sends it to the server. Until the client is ready in the level it holds commands back.
3. `ServerTransactionManager` queues it and runs the queue in batches (`QUEUE_MAX_COMMANDS`,
   `QUEUE_DELAY_PER_COMMAND` in `Config.lua`). `CommandActions.lua` holds one function per command type.
4. The server sends the executed commands and its transaction count to every client
   (`ServerTransactionManager:CommandsInvoked`). A command that failed goes back to its sender only
   (`CommandsFailed`), and the page takes it out of the history.
5. Each client runs the same commands and compares the count. If it missed some, it asks for a sync.
6. The result goes to the page through `WebUpdater`, at most 40 updates per tick. `HandleResponse` raises the
   signals the panels listen to.

So the page changes on the **answer**, not when the user clicks. A command also needs its undo.

### Messages

A message (`WebUI/src/script/messages/`, `ext/Client/MessageActions.lua`) is not stored and not undoable.
There are two uses: fast previews on this client, such as `MoveObject` while dragging (a command follows on
release), and requests the client passes on to a server manager (prefabs, assets, vehicle parts, bundles, projects).

### Things that change on the way

- Numbers arrive as floats. Do not compare the text of an id or a version that went through JSON.
- An empty Lua table arrives in the page as `{}` or `[]`. Accept both.
- A reliable NetEvent has a size limit. Large data is cut up: partitions into 8000 characters, terrain layers into
  6000 bytes, timestamps into 100 entries. Cut up whatever grows with the project, too.

### Inspector data

The page asks for a partition by guid (`FBPartition.ts`). `ext/Server/PartitionSerializer.lua` reads it from the
running game and streams it back as JSON, one request per update. In a browser without the game the page uses
WebX instead, see [standalone-editor.md](standalone-editor.md).

### A client that joins late

`ServerTransactionManager` sends, in this order: the guids of the level's own objects, the blueprint overrides, the
assets, the vehicle parts, the terrain strokes, then the objects. Objects are built from the things before them, so
keep that order. Some level objects exist on clients only. The first client reports them, and placing a project
waits for that report. A bot is not a client and must never be waited for.

### Storage

Everything is in the server's `mod.db` (SQLite). `DataBaseManager.lua` holds the project headers, objects, cloned
blueprints and bundle choice. Prefabs, assets, vehicle parts and terrain strokes have their own managers and tables.
A new kind of project data needs all of: save, load, late join, `tools/export_save.py`, `tools/import_save.py` and
`SECTIONS` in `tools/level.py`. The in-game Export and Import (`ProjectManager:OnRequestProjectData`,
`ParseJSONProject`) are separate code and carry fewer sections: assets and vehicle parts are missing there.

### Start of the page

With `LAZY_WEBUI` the page starts on the first F1, which leaves the client more memory during the level load.
F1 only asks for it; `WebUI:Init()` runs in the next `Engine:Update`. Calling it inside the input event froze the
client. The page reloads itself on `Level:Destroy`.

## 2. Across a level change

A level change frees the engine objects of the old level. Lua tables made before it can still be there afterwards, so do
not count on a fresh start.

- **Never keep an engine object in a table that outlives the level**: no partition, container, blueprint or entity.
  Reading any field of a freed one, even `.guid`, can end the process. `pcall` does not help.
- **Keep the guid as text and look it up each time** with `ResourceManager`. A failed lookup gives `nil`, which is
  safe. `PartitionSerializer` keeps guid text -> name text and nothing else.
- **The same map can free them too.** With other levels' bundles loaded, a reload of the same level frees what those
  bundles brought. Comparing the map name is not a sufficient check.
- **Clear your state** in `Level:Destroy` or `Level:LoadResources`, as `GameObjectManager` and both transaction
  managers do.
- **Do not serve requests while the level is changing.** `PartitionSerializer` holds them from `Level:Destroy` until
  `Level:Loaded`.
- **Do not call the terrain library in `Level:Destroy`.** Reverting the strokes there killed the game during the next
  load. See the header of `TerrainEdits.lua`.
- A container made in Lua and put into the game's data must stay referenced for as long as the game may use it
  (`Pin` in `VehicleParts.lua`, `m_Pinned` in `EBXManager.lua` and `AssetFactory.lua`).
- Deep walks through EBX run inside `WithLuaCollectorPaused` (`DataContainerExt.lua`). A garbage collection in the
  middle of one killed the realm.

## 3. Full load and same-level reload

By default VU keeps the loaded content when the next round has the same map and mode:

| | full load | reload that keeps content |
|---|---|---|
| `Level:LoadResources` | fires | fires |
| `ResourceManager:LoadBundles` for the Game compartment | fires | **does not fire** |
| newly chosen bundles | load | silently do not load |
| `Partition:Loaded` | fires | does not fire for what was kept |
| terrain editing | works, if nothing else blocks it | calls return ids and change nothing |

MapEditor therefore calls `ResourceManager:AlwaysClearGameCompartment(true)` (`BundleManager:UpdateReloadMode`):
every load on a MapEditor server is a full one. It is slower. On one machine MP_001 took about 15 s instead of 9 s on
the server and 33 s instead of 18 s on the client.

- To know what is loaded, use `BundleManager:GetApplied()`, the list the load really carried. The manifest is only what
  was asked for.
- Never load a bundle into a running level. The client died within seconds.
- A project that is opened on an untouched level of the same map, mode and bundles is placed without a reload.
  `ProjectManager:CanLoadInPlace` lists the conditions.
- `modList.ReloadExtensions` is **not** a level load. `Partition:Loaded` does not fire again, the list in
  `PartitionSerializer` stays empty and the inspector says partitions are not loaded. After a Lua change restart the
  server.

## 4. Taking objects apart

- An entity's own components are freed with it. Destroying one as well frees it twice and kills the server.
  `GameObject:Destroy` leaves every entity alone that another entity of the object lists in `components`. The same
  holds for components added at run time (`COMPONENT_ADD_TEARDOWN = 'leave'`).
- Only types in `COMPONENT_ADD_ALLOWED` can be added at run time. Each one was tested. Test a new one on both realms
  before adding it to the list.
- A container made in Lua has realm Server. A light built on the server ends the process, so lights get realm
  Client (`COMPONENT_ADD_DEFAULT_REALM`).
- Send `Disable`, `Stop`, `Enable` and `Start` only through `GameEntity`. It leaves out logic entities that are not on
  `EVENT_SAFE_LOGIC_ENTITY_TYPES`. `Disable` on a stock `CompareBoolEntity` kills the server.
- Do not make a live vehicle blueprint writable. Every later spawn of that vehicle breaks, even if nothing was
  written. Replace the container instead, see [vehicle-edit-crash.md](vehicle-edit-crash.md).
- Do not rebuild an object right after its spawn. Saved overrides wait `SPAWN_OVERRIDES_SETTLE` seconds, and at most
  two objects are rebuilt per frame.
- Blueprints that need a running game mode are placed as markers (`PLACEHOLDER_NAME_PATTERNS` in
  `GameObjectManager.lua`). If a blueprint kills the game when placed, that list is the place for it.

## 5. Testing

### Without the game

These run on every push (`.github/workflows/lint.yml`). Start them in the repository root:

```
lua5.4 tools/e2e/server/undone_move_test.lua       # and the other *_test.lua files in that folder
python3 tools/e2e/server/content_mod_test.py
python3 tools/content_packs/test_prepare_editor.py
(cd WebUI && pnpm install && pnpm build && bash tests/run.sh)
```

- `save_upgrade_test.lua` needs save files as arguments: the `in/map_saves/*.json` of RMLevelLoaderGen.
- The Lua tests replace the engine with small stand-ins. They check logic, not whether the game survives it.
- `Config.release.lua` must match `Config.lua` except for `LOGGER_ENABLED`. Change both. CI compares them.
- `WebUI/tests/run.sh` compiles single modules. A module can be tested there if it imports nothing.

### Server only

Set `DEV_RCON_HARNESS = true` in the server's copy of `Config.lua`. The server then takes `mapeditor.*` commands over
RCON and runs edits with nobody connected. The head of `ext/Server/DevHarness.lua` lists them. The scripts are
`tools/e2e/server/server_*.py`. `me_rcon.py` in the same folder is the RCON helper they share; its head shows how to
use it.

This is the quick way to find a server crash. It says nothing about the client.

### With a client

`tools/e2e/*_e2e.py` drive the page through its DevTools port (start the client with `-dwebui`).
`DEV_AUTO_ENTER_EDITOR` opens the editor without F1. `tools/e2e_run.sh <script>` starts server and client fresh and
runs one script. In the page, `window.editor` gives access to the objects, the selection and the history.

- Restart the server for every Lua change, otherwise the old code is tested.
- A changed page needs `pnpm build`, which writes `ui.vuic`, and a client restart.
- Before trusting "nothing happened", run the same check on something that is known to work.
- Test both realms, a late join, a second level load, and undo after a save and load.

What was measured, with date and tool, is in [VERIFICATION.md](VERIFICATION.md).

### Switches for finding a crash (`Config.lua`)

| switch | use |
|---|---|
| `DEV_EVENT_TRACE` | prints every entity event before it is sent; the last line names the entity |
| `DEV_DESTROY_TRACE` | the same for destroying entities |
| `DEV_LOAD_PROFILE` | where the time of a level load goes |
| `DEV_FREECAM_WITHOUT_SOLDIER` | opens the editor on the deploy screen |

## 6. The page in Gameface

The game shows the page in Gameface, not in a browser. What works in Chrome can fail there.

- Native selects and checkboxes are unreliable. The inspector uses its own controls (`BoolControl`, chips in
  `ArrayProperty.vue`).
- No CSS grid and no wrapping flex rows (`GridComponent.vue` builds its rows itself), and `flex-flow` is ignored. A
  nested flex item needs `min-width: 0` or `min-height: 0` to shrink.
- `scrollIntoView` is unreliable. Set `scrollTop` instead.
- Roboto draws only at weight 400, 500 and 700 and never in italics. Icon font characters written as `content: "\e..."`
  show up as text. `WebUI/tests/gameface_css.test.mjs` finds these.
- Never put a large text into the document. A pasted project of 200,000 lines crashed the client, so
  `ImportProjectComponent.vue` keeps the text out of the text field.
- The viewport is transparent. The game draws the world; three.js draws the handles over it.

## 7. Traps

| symptom | cause |
|---|---|
| server gone (exit code 5) after a map change, nothing in the log | an engine object kept from the previous level (section 2) |
| server gone after deleting or hiding an object | a component freed twice, or an event sent to a logic entity that cannot take it (section 4) |
| client gone when a vehicle is placed after an edit | the live vehicle blueprint was made writable |
| new bundles "applied" but nothing in them can be found | the reload kept its content, `LoadBundles` did not run (section 3) |
| inspector: partition not loaded, for every object | extensions were reloaded without a server restart |
| terrain edits return ids and nothing moves | a reload that kept its content; or this spot takes no edits, which happens on some maps. Try several spots |
| client gone during a level load with extra bundles | more than 2047 meshes, see the limits in [user-guide.md](user-guide.md#8-limits) |
| joining clients are kicked, nothing in the server log | network ids used up. `LevelPatcher.lua` adds 16,384 on both realms; both must use the same number |
| client seems stuck after "Connecting to VU server" | it is downloading changed mod files. "Received VeniceEXT module" in the client log marks the end |
| client frozen when the editor opens | `WebUI:Init()` called inside the input event |
| a change to the page has no effect in the game | `ui.vuic` was not rebuilt, or the client was not restarted |
| an option works in development and is `nil` in a release | it is missing in `Config.release.lua` |
