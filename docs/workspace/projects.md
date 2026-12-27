# Terrain, local projects and builds

The MapEditor server owns the local SQLite project. Save commits the user's editable state. Build Local Mod reads a committed revision and produces derived files. Opening a document, changing the layout and saving do not package a level. Live inspection and temporary preview may use the running RimeREPL worker independently of Build.

A [project](decisions.md#projects) can contain assets alone or multiple levels and modes. Keep the level currently loaded for preview separate from the levels the author includes. The existing `project_header` stores one map and mode. Supporting the full project scope will require separating project identity from those level-specific records. Do not create a placeholder map record just to save a weapon.

## Level and mode scope

Keep **Playing mode** and **Editing layer** separate in the viewport toolbar. On Caspian Border in Conquest, **Shared level** creates a building for all modes. Choose **Conquest** or select several modes to limit an edit. A capture point or spawn defaults to its owning mode. Only offer other modes that can resolve the object and its dependencies. Changing the editing layer alone never [switches the running mode](gameplay.md#game-mode-editing).

Use **Scope** in Details to show where a property comes from and the modes affected by the next change. Show explicit exceptions before editing the shared value. A shared building can have a different position in Rush. Changing its shared material leaves that position intact. **Reset** on the Rush position restores the shared position. A shared edit cannot implicitly create a shared copy of an object that exists only in one mode.

Keep shared changes once per level. Store a mode override by level, mode, occurrence and property. Editing several modes writes the selected overrides together in one undoable operation. Resolve the shared value first, then the matching mode override. Use the same resolution for preview, reload and build. Scope within a level never adds a new build target by itself.

Terrain (Rime `docs/formats/terrain.md`) is owned by the level. Keep its asset identity independent of the object editing layer. When the terrain tool is active, show the terrain name and level-wide scope instead of the mode override picker. Resolve the same terrain when the game mode changes unless the loaded data establishes a different owner.

## Source boundary

Use MapEditor `origin/release/rc-1` at `b6b458d6db58c75e1167bc3482c6e7657492b401` for the terrain interaction, command, replication and project behavior below. Read a file without switching branches using `git show origin/release/rc-1:ext/Server/TerrainEditManager.lua` in MapEditor. The branch was fetched for review. Do not merge the release branch's build scripts, standalone exporter, build menus or toolchain into the authoring path.

| Responsibility | Release source in MapEditor |
| --- | --- |
| Brush settings, shortcuts and stroke encoding | `WebUI/src/script/modules/TerrainBrush.ts` and `WebUI/src/script/components/EditorComponents/TerrainDocument.vue` |
| Game ray, height sampling, ring and live dab preview | `ext/Client/TerrainBrush.lua` |
| Apply and undo commands | `WebUI/src/script/commands/TerrainStrokeCommand.ts` and `ext/Shared/Modules/CommandActions.lua` |
| Validation and edit handles | `ext/Shared/Modules/TerrainEdits.lua` |
| Late join, save, load and import | `ext/Server/TerrainEditManager.lua` and `ext/Server/ProjectManager.lua` |
| Header, placements and blueprint tables | `ext/Server/DataBaseManager.lua` |
| Saved asset recipes | `ext/Server/AssetManager.lua` |

Preserve the current authoring branch's Blender preview and asset compiler integration. Review changes in the shared project and transaction managers method by method. Register the terrain commands once. Route existing renderer and freecam input through the new viewport focus rules before enabling the brush. Keep the release's validation and sequence handling. Check native behavior against VU's TerrainEditing and TerrainEditManager. A return value alone cannot verify a change in height.

## Multiplayer projects

The server owns a folder per project. Keep editable records in `Project.sqlite`, imported source files under `Assets/` and linked bundle data under `Dependencies/`. Treat `Cache/` and `Builds/` as replaceable. Clients receive changes incrementally and request missing files by content hash. No client needs access to the project filesystem.

Everyone who joins the session has full editing access. Allow different users to edit different placements concurrently.

### Blender connection

Blender sends requests to the local VU game client. The client forwards preview imports and support sync through its active MapEditor session. Use the same path for local and remote servers. If no session is active, tell the artist to join a MapEditor server before sending.

An accepted import updates the working project and enters recovery like any other completed edit. The server can compile a temporary preview. Only MapEditor can save a project revision or build the playable mod. Saving a Blender scene remains independent.

The server identifies the author from the connection and applies the same editing locks and revision checks as in-game edits. Keep the request tied to the original project and asset. If the session changes during transfer, never redirect the request to the new project. The server runs Rime and returns the result through the client. A successful preview opens the asset only for the sender. Other editors can watch without losing their current selection.

### Blender asset storage

`ext/Server/AuthoringProject.lua` stores a workspace per project header ID. The unsaved workspace uses ID 0. The first save moves its records into the new project in the save transaction. Save As copies editor rows and gives the new project its own source and preview files. A failed save discards those copies. The toolbar shows when the project was last saved (`EditorToolbar.vue`). A refused save shows the reason in the project window, which opens for it when the save came from **File > Save**. Build the playable mod separately for the new project.

- `authoring_workspace` holds the current asset ID, revision, file handles for the source and summary, shared materials, effective editor, preview and latest playable build reference.
- `authoring_editor` holds the editable document per workspace and asset. Raw JSON preserves empty arrays, layout and unknown fields. The effective editor includes shared material changes.
- The base preview refers to the compiled bundle files, target, runtime records and mesh declarations. A shader update refers to its base revision. New viewers receive the base first.

An import, model edit or material edit advances the revision. Layout saves and playable builds keep it. MapEditor checks the project session, asset, expected revision and level generation before publication. It commits the editor and workspace together after the files are complete. It then discards replaced preview files. A failed operation leaves the previous preview available.

A file in the store of `AssetCompiler` stays on the server only when a saved project or the workspace names it. The server deletes the rest at the end of the session, or at its next start when it was killed. `AssetCompiler` marks every new file in `outputs/<session>` of its folder and removes the mark when the database gets a row that names the file. So every such row is written by `DataBaseManager:InsertWithFiles`. The author's own files in `sounds` and `images` have no mark.

Every project change or restore starts a new session. The development browser polls `GET /session`. Both editors send the session from the asset metadata with every edit and build request. A stale request returns 409. Blender can still read the numeric revision at `GET /revision`.

On first use the unsaved workspace imports the old files under `Admin/Authoring`. It reads pending replacements and removals from the manifest, keeps the original files and looks up old editors by the digest of the asset ID. It rebuilds previews with missing runtime records, summaries, bundle files or shader updates. If the source is missing, resend it from Blender.

### Blender sync

Compare only properties both tools can edit, including **Breakable**, **Fixed support** and structural connections. Use the last successful sync for this project and asset as the baseline. Match parts by persistent key. Geometry, rigs and clips remain Blender-owned. Game material edits follow the [material reimport rules](README.md#mesh-and-blender).

Accept a change made on only one side. If both sides made the same change, apply it once. For different changes to the same property, show the baseline and both proposed values. Offer **Keep Blender** or **Keep MapEditor** per conflict. If an edited part disappeared, offer **Reassign** or **Discard Edit**. For example, if Blender removes a column that gained a support connection in MapEditor, show the other endpoint so the artist can choose a replacement.

Apply the resolved changes together after checking the current revision. Update the baseline only after successful synchronization. Cancellation or failure preserves both drafts and the previous baseline.

### Editing locks

Selecting, inspecting and navigating a preview require no lock. On the first change, resolve the edit scope and have the server acquire the lock before applying the change. Moving a placement locks that placement. Editing a shared material locks the material. The [terrain lock](../terrain-editing.md#terrain-lock) covers the whole level terrain across all tools. If someone else holds the lock, show their name and keep inspection available. Leave unrelated objects editable.

Release the lock when the author selects a different placement, switches to a different asset, closes the last document view or chooses **Release Lock**. Moving between views of the same asset, including Details, the graph and the viewport, keeps the lock. A pinned inspector alone never retains it. After release, the next edit acquires the lock automatically and checks the current revision.

Show each connected participant and the object or asset they are editing in a compact list. Use the same lock information shown in Details. Keep each editor's viewport and graph selection private.

### Undo conflicts

Ctrl+Z checks the author's latest outstanding operation across all project tabs. If undoing any part would overwrite a later edit or invalidate a dependent change, leave the entire operation intact. Show who changed what and keep the blocked operation in history.

Offer **Undo previous independent change** with the action and target visible before confirmation. Find the most recent earlier operation by the same author that can be reversed while preserving every later change. If none qualifies, explain why the action is unavailable. Recheck on the server when the author confirms. Cancel leaves everything unchanged.

For example, you move a streetlight and then edit rifle damage. A teammate changes that damage again. Ctrl+Z explains the conflict and offers **Undo move of Streetlight 12**. Accepting restores only the streetlight. Redo reapplies the move and leaves the rifle untouched.

### Continuous recovery and explicit revisions

The server records each completed operation in SQLite with its author and project sequence number before acknowledging it. Record one completed drag or brush stroke, not each pointer movement. On restart, recover the working state by replaying operations after the last saved sequence. Show recovered changes as pending until the next explicit save.

**Ctrl+S** saves everyone's completed edits across all levels, modes and standalone assets without prompting. When the server handles Save, it captures the last committed operation's sequence number. Include all changes through that point, even from closed tabs. Leave unfinished gestures, unsent Blender edits and later operations out of this revision.

Record the included sequence number and retain the revision's contents and referenced source files in the save transaction. Later completed operations remain recoverable and pending. A failed save leaves the previous revision and recovery data intact. A named checkpoint identifies a saved revision. Restoring a single asset creates a new change against the current project and preserves unrelated work.

### Rolling history

**Project History** lists retained saves with revision, time and checkpoint name. **Create Checkpoint** names the selected revision without saving pending edits. A checkpoint stays available indefinitely outside the rolling limit. Set the number of recent saves to retain in project settings. Always keep the latest save. Show which ordinary saves will expire before lowering the limit.

Each save captures the editable records, terrain base and edited tiles, ordered preview operations, source file hashes and exact linked bundle versions at the saved sequence. Store unchanged source files once by content hash. A live bundle update changes only the working project until saved. Compare, restore, export and build read the selected snapshot even if someone saves again.

Prune expired saves only after a successful commit. Protect snapshots and files used by active builds and exports until those jobs finish. Reclaim a file only when no retained save, working edit, recovery or undo record, or active job references it. Expiring a save must leave the latest playable build available.

### Graph layouts

The project keeps where the authors put the nodes of a graph, the pins they added to nodes and their comments (`ext/Server/BlueprintLayouts.lua`). There is one record per graph in `project_edits`, also for a blueprint of the game. A graph that nobody arranged has none, so opening one changes nothing.

- One drag is one change and one step in the history. All authors see it at once, and changes merge by node.
- The first drag also stores where the other nodes are. The automatic layout would move the nodes that the dragged one covers. No author chose these places, so undo of an earlier **Arrange** may replace them.
- Undo is refused when another author moved the same node since.
- A saved project stores a change at once. An untitled project keeps it until the first save.
- A build has no layouts, so a move after a build does not ask for a new one.
- A copy of a vehicle and a prefab made from another one take the layout along.
- A new prefab with the name of a deleted one starts without a layout.

### Objects that do not load

A level can lack what a project places: an object of another map, a part of a game mode or a mod, or an old prefab that cannot be placed any more. `ext/Server/LeftOutObjects.lua` holds the saved objects that the load could not make, with the changed parts of a prefab, and each save writes them again. The project also keeps what they need: the recipe of the prefab, the objects of other maps and the wires. When the level has everything again, the next load makes them at their places with their changes.

- The Output Log has one line for each reason. It says why, and that the project keeps the objects.
- **Remove from the project** in this line takes them out with the next save. Undo puts them back. All authors see the same state.
- An object inside another one that did not load is left out with it.
- A build succeeds without them and names them in its result.
- The shared changes of a blueprint (**Apply to Blueprint**) stay in the project too while the level does not have the blueprint.
- An object is shown without a changed value that does not fit, for example an own sound whose files are missing. The Output Log says so, and the project keeps the value.

### A server that goes to another map

A round restart loads the project again. When the server goes to another map or mode by itself, such as through its map list, the project closes and the author has an untitled project there. The pages no longer have its vehicles, weapons and changes, and an open tab of one says that the open project does not have it. A save cannot replace the closed project. The Output Log says why, and loading the project again goes back to its map.

### Portable projects

**File → Export Project** downloads one editable archive from the server. Take a consistent snapshot of `Project.sqlite` and include the source files and resolved project dependencies it references under `Assets/` and `Dependencies/`. Include the retained saves and named checkpoints as of export start. Preserve pending edits separately. Leave out `Cache/` and `Builds/`. Keep references to installed game content and resolve them against the recipient’s installation.

**File → Import Project** uploads the archive to the editing server. Restore it as a new project so an existing project with the same name stays intact. Resolve files relative to the imported folder. Report missing game content by name. Neither action requires access to the server filesystem or a choice of archive contents.

## SQLite ownership and save transaction

VU's SQL currently opens `/mods/<mod name>/mod.db`. A separate `Project.sqlite` per project requires server support for opening the selected project's database. The current binding denies PRAGMA, ATTACH and DETACH. Use one server connection for the entire project transaction and bind parameters. `SQL:Query` prepares one statement per call. Call BEGIN, each statement and COMMIT separately. Do not depend on implicit foreign key cascades.

Keep existing tables and readers. New project data is additive.

| Table | Contents |
| --- | --- |
| `project_header` | Stable project id, name, bundles, save version and time. Use the release map and mode columns only to import an existing project. |
| `project_targets` (proposed) | Explicit build assignments keyed by project, level and mode. An asset-only project has no level assignments. |
| `project_data` | Object save records in the current serialized format |
| `project_ebx` | Object GUID, partition name and serialized cloned partition |
| `project_blueprint_layer` | Blueprint GUID, name and ordered structural overrides |
| `project_assets` | Existing recipe records where already supported |
| `project_terrain_edits` | Retain the release stroke id, order, operation, author and encoded dabs for height editing. Identify the level terrain and base revision. Keep edited tile references and layer settings in its project document. |
| `project_revision` (proposed) | One row per retained save. Primary key `(header_id, revision)`. Store the included sequence, save time, optional checkpoint name and immutable snapshot of editable records and file references. No rows means revision zero. |
| `project_documents` (proposed) | `header_id INTEGER, asset_key TEXT, document_json TEXT, PRIMARY KEY(header_id, asset_key)`. Editable material and animation graphs, aliases, node layout, links, material scope and asset inputs missing from the existing recipe. Keep a version inside the document. |

Record level and optional mode on level-specific changes. Keep reusable asset definitions independent of level assignments. Import an older single-map project using its header as the original assignment. Keep its changes scoped to that assignment until the author broadens them.

Reuse an existing record if it already owns a field. Reference it by stable identity from a document. Do not maintain a second editable copy. Keys include the partition and instance identity or a generated project asset identifier. A material override also identifies the slot, scope kind and target. Names and row positions are display data. Store large imported source payloads once under the project directory by content hash, with the hash and media type in the document. Stage and verify the source file before committing its reference. Never persist temporary game pointers, edit handles, credentials, window coordinates or a worker's absolute paths in project data.

### Record an edit against the source

Use the existing project tables when they own the value. For a new asset document keep the mounted revision, owning partition and instance, typed field path, original value and proposed value. Store the selected occurrence chain and scope separately from the owner. For an array element that references an object, verify the referenced identity at the index on reopen. A private edit also records each reference to retarget. Apply those changes together in one undo command. Block a build if the expected owner, original value or mount changed and show the conflicting field.

Resolve the source before editor patches. The [civilian car](field-notes.md) shows why serializing a live partition can replace authored health and discard external animation tracks. Never include a test entity, transient controller state, patch values or destruction progress in the asset delta. The [loadout cases](loadouts.md) distinguish an equipment choice from an edit to shared data.

### Changes required around rc-1

Release `SaveProjectHeader` uses INSERT OR REPLACE. Replacing the row can change the header id. `ProjectManager.lua` saves related rows after the main save. `TerrainEditManager:WriteProject` deletes previous rows, logs individual insert failures and returns a count. An empty successful layer and a failed write can both return zero. Preserve the tables and change this write sequence.

1. Gather the project records at the captured sequence without waiting for active drags to end. Validate strokes with `TerrainEdits.ReadStroke`, references, asset ownership and serialization before acquiring the write lock. Keep later edits dirty.
2. On the existing server connection issue `BEGIN IMMEDIATE`. Compare the expected revision with the stored value. If stale, roll back and return the current revision. Offer Reload, Compare and Save As. Never overwrite another editor's revision silently.
3. Insert a new header only for a new project or Save As. For Save update the existing header by id. Save As allocates a fresh identity and copies the full authored layer. Reject duplicate names consistently.
4. Save placements, cloned partitions, blueprint layers, asset recipes, parts, terrain and documents under that same id. When replacing a complete layer, delete only this header's previous rows first. Each manager must report success separately from count. A failed statement or invalid reference aborts the transaction. Preserve untouched unknown fields on old project load and save.
5. Insert the next revision and its snapshot in the same transaction. The replaceable rows in step 4 describe the latest save only. On any failure roll back, keep all dirty edits and name the failing item. No compiler calls, waiting on clients or external file writes inside the lock. After successful COMMIT update the in-memory header, clear only the saved versions and notify viewers. Loading a project with no terrain rows yields an empty layer. JSON project interchange uses `terrainEdits` only when nonempty.
6. Delete explicitly by project id from every related table in one transaction. Keep files referenced from another project or revision. Delete no user-owned Blender files. Deleting a project requires confirmation.

## From saved revision to a playable mod

Build the entire saved project into one playable VU mod. Keep the bundle boundaries and loading rules inside that mod. For example, custom weapons, a vehicle and Metro changes ship together. The Metro changes load only on Metro. Include required linked bundles at their resolved revisions. This first version has no build profiles or per-bundle mod outputs.

### Asset-only mods

By default, register assets for use by other mods through VeniceEXT (VEXT). Show **No gameplay assignment** when a weapon has no assignment. Authors can add it to a kit or replace a stock weapon explicitly. Registration alone never equips, spawns or replaces anything. A project can build without including its preview map.

The current packager depends on the loaded level's main bundle. Verify registration and lookup from another mod across level changes before enabling this build path. Report any dependency available only on the preview map instead of silently targeting that map.

### Build steps

**Build Local Mod** shows the saved revision, assets, dependencies, optional gameplay assignments, any targeted levels and modes, output and errors. If dirty, offer **Save and build**, **Build last saved revision** and **Cancel**. Disable the second option until a save exists. Saving alone never launches a build. Preview can compile a transient working copy without marking it saved.

1. Inside a short read transaction, read the selected revision’s snapshot and reserve its source files for the job. Release the transaction before file or compiler work. Reject missing source blobs by asset name. Never substitute the live layer of another project.
2. MapEditor supplies placement overrides and the target. VU creates a job directory and Rime resolves native dependencies. Use the persistent RimeREPL session via AssetCompiler and its `RimeRepl` wrapper. Missing or ambiguous dependencies get a selectable diagnostic. Do not default to Metro, guessed identifiers or the last mounted level.
3. Use current `build_asset` for supported native asset requests and `build_shaders` for applicable shader work. Rime's engine-specific libraries own native data. Its common asset documents carry the interchange. MapEditor owns project semantics. VU packages the mod with the runtime bindings Rime emitted. No Rime process opens the SQLite database. See Rime integration.
4. Regenerate native terrain (Rime `docs/formats/terrain.md#native-regeneration`) through Rime for each affected level. Include changed tile chunks and derived data. Validate the result against the saved revision. If regeneration is incomplete, block publication and explain which data could not be written. Never ship a runtime stroke replay or dispatch the release build tools.
5. Stage artifacts separately from the last successful output. Validate required references and read back native products. Record asset identities, saved revision, target, tool versions, input hashes, diagnostics and artifact paths. Publish a new output directory only when all required items succeed. Failure leaves the previous playable build intact. An intervening save leaves the completed older build labeled with its actual revision.

### Downloading a build

The server keeps the project's latest successful build. Show **Download Mod** to every connected editor, including those who joined after the build finished. Display the built revision and download size beside the action. If the project has never built successfully, disable the action and explain why.

Keep the previous build available while a new build runs or after it fails. A download already in progress finishes on the revision the editor selected, even if a newer build becomes available.

## Acceptance

- Place a shared building on Caspian Border. Move it in Rush alone. Save and reload Conquest, then Rush. Verify each position in the preview and the built mod. Reset the Rush override and confirm both modes use the shared position. An asset-only build has no preview level assignment.
- Paint Raise, Lower, Flatten and Smooth. Compare heights at the same points in game, on the server and on a late client. Undo, redo, save, load and reconnect. Verify matching values and no double application. Repeat with a long drag across the 150-dab boundary.
- Load an older project, then a different project after a level reload. Compare **Visible** and **Saved**. No application of one map's positions on another.
- Fail a terrain insert during a save. The previous revision, header id, object changes and terrain rows remain intact. Reopen after a successful save. Save As must not move rows out of the source project.
- Promote an old save to a checkpoint. Exceed the history limit during export. Reopen the archive and verify that the checkpoint, the saves retained at export start and pending work remain distinct. Confirm that shared source files survive expiry of one reference.
- Start a build of revision A, save B while it runs, and inspect the manifest. The build contains only A. Reject a missing blob, unresolved blueprint and unsupported terrain target independently. Check the original game data and last successful output are unchanged.
