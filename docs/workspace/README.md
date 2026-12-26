# MapEditor workspace

[Workspace decisions](decisions.md#workspace-choices) take precedence over earlier layout proposals.

Design for review. The first usability check is to select a lamp in a loaded level and open its material in one more click. The user should never have to identify a rendering pass or a compiled shader to do that.

[Material, graph and blueprint editors](materials.md) specifies how selection becomes a graph. [Gameplay and animation](gameplay.md) covers the dedicated asset tools. Native terrain (Rime `docs/formats/terrain.md`) covers the level resources and editor capabilities. [Terrain, local projects and builds](projects.md) describes the server contract and the changes to take from MapEditor release/rc-1. These proposals replace the navigation and project persistence parts of the earlier plan. Its Blender ownership and native format requirements still apply.

[Real level objects and complex props](field-notes.md) traces selection through prefab references, physics groups, material bindings, damage and audio. [Weapons, soldiers and vehicles](loadouts.md) traces loadouts, animation controllers and vehicle spawns. Use those source constraints when applying the interaction designs.

For examples from shipped levels, see [nested prefabs and placement overrides](prefabs.md), [team assignments and faction limits](loadouts.md#teams-and-factions) and [the stairwell’s native physics connections](field-notes.md#what-the-stairwell-physics-file-actually-contains).

## The first screen

F1 opens the workspace on the **existing level**, with the editor camera at its previous position and the existing object selection intact. It also opens on the deploy screen, before the author has a soldier. The author's own soldier stays where it stands and is not drawn while the workspace is open. F1 again hides the workspace and restores the game input state. After New Map, Open Project, Save and Reload and Return to Editing the workspace opens by itself when the level is ready. F1 during a load also opens it then. When the same level loads again, the camera stays where it was. Do not start a listen-server, load a blank map, open an asset panel, compile anything, or enumerate every asset on entry. A future main menu action can start an editor listen-server and enter this same workspace.

At 1920 × 1080 reserve a 36 px menu and 30 px status bar. Start with a 280 px Outliner, a flexible level viewport and a 340 px Details panel. The bottom drawer starts closed. At a smaller width reduce side panel widths first. Below 1000 px collapse the left dock to a named toggle before shrinking the viewport below 480 px. Keep Details reachable. At higher display scales use logical pixels. Allow scrolling within a panel. Keep its title and close controls visible.

- The menu contains **File**, **Edit**, **View**, **Window**, **Tools** and **Help**. File contains Open Project, Save, Save As, [Import Project, Export Project](projects.md#portable-projects), Save and Build Mod, Export Selected Asset as Mod and recent projects. The export packages only the focused Blender import. Keep Weapons, Ammunition, Vehicles and Props on the top bar. More lists the other dedicated editors. Window reopens a panel, controls the layout and lists open documents. F3 searches actions in context. Show the real shortcut and the reason a command is unavailable.
- The level toolbar contains Select, Move, Rotate, Scale, coordinate space, snapping, Terrain and Play. Show the projection, camera orientation, shading and overlay controls in the viewport that owns them. Each button has a short action tooltip. Prefer words for tools that are hard to recognize by icon.
- The footer gives access to Content Browser and Output Log and shows the most recent action, project name, save state and build state. Show who holds the [editing lock](projects.md#editing-locks) for the current object or asset. Offer **Release Lock** to its holder. A saved revision and a playable build can differ. Display both, for example **Saved 12 · Built 10**. A compiler failure never becomes **Save failed** after a committed transaction.
- Preserve MapEditor typography and dark blue-gray panels. Use Roboto at 13 logical px for controls, 12 px or larger for supporting text. Use compact rows, aligned fields, understated separators, blue focus and selection with the existing scene outline. Match the user’s theme and scale. Add labels, wire shapes and icons alongside color. Keep raw engine paths and identifiers in Advanced or a copy action.

## Selection and navigation

The selected object is the placed entity, identified by level, partition and stable placement identifier. A runtime pointer is a transient lookup. The editor must discard it at a level change. The Outliner, outline and Details consume one selection event, including source and selection generation. Ignore stale results. A single click on empty space clears selection. Holding Ctrl toggles an object. Shift extends a range in the Outliner. In multi-selection show only common editable fields, with a mixed value marker. Do not modify the selection just because the user moved the pointer.

The first line in Details is the readable object name with an editable label and a link to its source. Order the sections as follows.

| Section | Contents and actions |
| --- | --- |
| Transform | Position in metres, rotation in degrees, scale, local/world selector, reset per axis. Drag a value for live changes or click to type. Escape cancels the gesture. |
| Mesh | Thumbnail, display name, Open, Browse to Asset. Show submesh and material slot count. If there are multiple meshes, name and thumbnail each one. |
| Materials | Thumbnail, slot label, effective assignment, source of override. Hover temporarily outlines just those subsets. Click opens the graph. A separate picker changes the assignment. |
| Behavior | Open Blueprint, linked animations and dedicated asset tools when applicable. A vehicle links directly to the Vehicles editor. |
| Physics and Destruction | Collision summary, dimensions, shape and material, Show Collision, piece count, connections and Test Destruction when supported. Hide sections that have no meaning for the object. |
| Advanced | Raw Frostbite data, resource paths, variation, source identifiers, effective binding evidence, copy and inspect actions. |

Single-click selects the placement at the current depth. Double-click a prefab to enter it and edit its members locally. Double-click an individual object to open its dedicated editor. **Open Blueprint** opens the logic graph. Use **Open Prefab** to edit the shared definition or **Apply to Prefab** to promote selected changes. Alt-click opens the material graph for the hit surface. If the surface cannot be resolved, focus the object's slot list. Most buildings and rocks of a level are fixed parts of it, which the game keeps in groups. A click on one selects nothing, and Details says so.

Right-click for actions on the item hit. A right drag navigates the camera and does not also open the menu. F frames the selection. W, E and R select gizmos when the viewport has focus. Right mouse capture uses WASD for flight instead. Escape cancels an active gesture or releases camera capture first. Otherwise it steps up one prefab level and selects the enclosing placement. At the level root it clears selection.

### Mesh and Blender

Open a mesh in an independent document. Left lists mesh sections, levels of detail, bones and slots. Center uses a dedicated engine render target. Right shows selected properties. Toolbar toggles shaded, simple shaded, wireframe, shaded wireframe, normals, skeleton and collision. Provide perspective and orthographic axis views, frame, links back to uses, and an optional four-view layout. Drag left to orbit, right to pan, wheel to zoom, F to frame. Suspend level gizmos, picking and freecam for the entire preview gesture. Do not send triangle data to the WebUI.

A Blender preview focuses this asset or opens it. Preserve its camera. Reset Destruction clears transient simulation, including physics and detached pieces. Sending authored connections back to Blender must never send a simulated pose as rest geometry.

Match each slot by its persistent key across renames and reordering. For new slots, import supported materials and textures, bake unsupported expressions where possible and show unresolved inputs beside the affected slot. A slot without edits in MapEditor follows Blender. A slot with edits keeps them, and Rime merges them (Rime `docs/asset-requests.md`). When a slot with edits gets another material, loses its image or disappears, Details lists it under **Changed in Blender**. **Use Blender** drops the edits of the slot, **Use on...** moves the edits of a removed slot to another one and **Discard** deletes them. Each is one undo step. The models of a weapon use the same editor (`WeaponMaterials.lua`).

For example, the doors and body of a car can share red paint. Assign blue paint to the doors in MapEditor. After a Blender mesh update, the doors stay blue and the body stays red, even if the slot order changed.

### Content Browser

Start in **Categories**. Browse Weapons, Vehicles, Buildings, Props and Materials by type. Switch to **Native Paths** to see where the selected game asset lives in the original folder hierarchy. Keep the same selection, search and filters across both views. Favorites and Recent refer to the same asset in either view. Switching views leaves project folders and bundle membership unchanged.

General search in both views lists only high-level assets. Searching for **AK-74M** shows the weapon. Open its editor to follow references to its meshes, textures, animations and sounds. Keep internal records in the catalog for resolution and inspection through the owning editor. The browser has no raw record mode or expandable dependency tree.

Give **Materials**, **Textures**, **Sounds**, **Animations** and **Particle Effects** dedicated categories. Include reusable assets in search results only when their category or type filter is selected. For example, select **Sounds** to find AK-74M audio independently. Clearing the category and type filter restores general search.

Ctrl+Space toggles the last drawer, initially the Content Browser. Dock or detach it like a panel. Include This level, All maps, Project Content, Favorites and Recent, a path breadcrumb, type filters, name/path search, thumbnails, list view, sort and references. Keep a single result cursor and scroll position per folder.

Search all installed and project content by default. For equally relevant matches, rank project assets first, then assets loaded in the current level, then other installed assets. Dim assets that the level does not have. **Place** loads such an [object of the game](../objects-of-the-game.md) into the running level and places it. Browsing alone never changes project bundle membership.

The content of the game is read-only source material. Opening it resolves the effective project version. Show Stock, Overridden, Modified, Missing or Unresolved explicitly. Compare to Original keeps the selection and temporarily displays stock values. Duplicate creates an independent project identity and asks for destination. **Find references** shows placement, model and project locations grouped by level. Distinguish an incomplete index from zero uses. **Browse to Asset** selects and reveals the item without opening another editor. Broken references offer Relink and retain the original identity for undo.

### Asset creation

Open the same dialog from **Create** in the Content Browser or **New** in a dedicated editor. The browser lets the author choose an asset type. A dedicated editor preselects its own type.

Show a visual gallery of compatible templates. **Duplicate Existing** lets the author choose a source asset. Offer **Start Blank** only for types that support it. For a new weapon, start with the template gallery and show the inherited defaults.

**Weapon templates.** Choose **Assault Rifle** to start with a working example. Under **Customize**, show the source weapon beside each group of settings. Use the asset picker to take animations, firing behavior, attachment choices or audio from different weapons. Leave any group at its template default. Show which settings will be copied and which assets will stay shared. **Duplicate Existing** remains available for a specific starting weapon.

Preview the assembled weapon as choices change. Check first- and third-person rigs and action bindings, firing and ammunition compatibility, and attachment mounts. Flag conflicts beside the affected group and offer **Restore template default** for that group. Never change another group silently.

The author should be able to inspect both views and use **Play** to equip, fire and reload the new rifle before importing anything. Leave existing loadouts unchanged. As components are replaced, identify incompatible bindings and retain compatible defaults.

**Attachment templates.** **Create → Attachment** in the Content Browser and **New Attachment** on a weapon open the same editor. Offer templates for supported types such as optics, suppressors, grips and underbarrel weapons. When opened from a weapon, use it as the initial **Preview weapon**. Otherwise let the author pick a compatible weapon.

Switch the preview weapon to check mounting, sight alignment, aiming, animation and [gameplay effects](loadouts.md#weapon-and-projectile-inspectors). Keep the attachment selected. Show shared values and weapon-specific overrides separately. Previewing a combination leaves the allowed attachments and default loadout unchanged. **Add to Weapon** makes the attachment available on the selected weapon. Setting it as the default is a separate choice.

**Ammunition templates.** Create a projectile from a compatible template or open the current round from a weapon. When opened from a weapon, carry its firing mode and selected attachments into **Preview weapon**. Opening ammunition directly shows projectile properties first. Select a host to add firing properties and a trajectory preview using the resolved launch settings.

**Compare** overlays trajectories and applicable damage curves for different rounds on the same weapon. Keep the comparison separate from assigning ammunition. Show the [effective source](loadouts.md#weapon-and-projectile-inspectors) and **Scope** beside editable values. Changing the preview weapon never retargets a shot.

**Vehicle templates.** Choose a working example by vehicle type. **Create** uses its defaults. **Customize** opens an optional setup wizard for the chassis and propulsion, seats and cameras, then weapon stations. Start each step with the template values. Highlight the selected part in the assembled preview and show which seat controls it. Allow the author to skip unchanged steps.

Use the vehicle editor's component controls and [seat ownership rules](loadouts.md#vehicle-spawns-and-seats). Show any assignment the native hierarchy cannot represent before finishing. Review the assembled vehicle and shared references together. Creating a vehicle leaves level spawners unchanged.

**Props.** Choose **Create Prop** on an existing mesh or a Blender import, or start from a working static, movable, breakable or destructible building template. Both paths open the same prop editor. Show the assembled prop with controls for collision, physics, destruction, animation and logic. Explain unavailable combinations alongside the affected controls.

Use the mesh structure to suggest a setup. For example, highlight separate wall sections as candidates for **Breakable**. Preserve choices already authored in Blender. Only generate initial connections when the author enables the feature. An empty set of connections on reimport can be deliberate.

When replacing a template mesh, preview the result before applying. Preserve compatible references by stable identity. Show unmatched material slots, collision parts, supports, animation bindings and logic targets for reassignment or explicit removal. Never transfer an attachment or structural connection by part order alone.

**Characters.** Start from a working soldier or choose a rigged Blender model. The same setup wizard checks the skeleton, resolves the first-person arms and third-person body, then shows animation bindings and equipment sockets. Keep compatible template bindings. Highlight missing bones, clips and sockets in the affected view.

Select **Preview loadout** to equip an existing kit on the draft character. Resolve the [appearance and bindings](loadouts.md#linked-playback) separately for each view. Play actions such as aiming and reloading to check hand placement, weapon alignment and magazine movement. Switching loadouts or views keeps the character draft. Creation leaves the original soldier, loadout and faction assignments unchanged.

**Loadouts.** Choose a kit template to copy its equipment choices, defaults, appearance and specializations, or **Start Blank** to configure them from an empty draft. Show a live character preview alongside the slots. Preserve slot order and empty slots. Keep **Allowed**, **Default** and **Preview** distinct. Trying an item in the preview changes neither the defaults nor the allowed list.

**Assign to Faction** lists compatible [class slots](loadouts.md#where-native-behavior-limits-new-content) on existing factions. Show the resolved appearance, fallback equipment and affected uses before applying. An empty draft can be saved. Identify missing required bindings before deployment. Creating a loadout leaves faction assignments unchanged.

**Ownership.** Apply the same rules to templates, settings taken from other assets and duplicates. **Duplicate Existing** copies the asset’s own configuration. For the [AK-74M](loadouts.md#weapon-and-projectile-inspectors), the new weapon owns its firing settings, magazine capacity and attachment choices. Keep the ammunition, attachments, clips, meshes, sounds and materials shared by default. Mark each shared reference **Shared** and offer **Make Independent** beside it in the dialog and wherever it is edited.

For example, changing magazine capacity on the duplicate leaves the original weapon unchanged. Choosing **Make Independent** on its ammunition creates a project copy of the round and redirects the selected shot to it. Other weapons keep their original ammunition. Leave unrelated dependencies shared.

Enter a name and review the suggested project folder and bundle. Allow either destination to change independently. Follow the [bundle defaults](decisions.md#bundles) for new weapons, vehicles and game modes. **Create** opens the new project asset in its dedicated editor.

### Asset assignment

Use the same controls for sounds, meshes, materials, animations, effects and other asset references. Open the field’s picker to search compatible assets and preview candidates inline. For a firing sound, play a candidate without changing the weapon. Choose the sound to assign it, or drag it from the Content Browser onto the field. Apply the same compatibility rules to drops. Explain an incompatible drop and keep the previous assignment.

**Browse to Asset** reveals the current assignment in the Content Browser. Select its category or type filter and clear any conflicting search terms. **Open** takes the author to the assigned asset’s editor.

### Catalog and thumbnails

The proposed server catalog covers the installed game, updates and expansions. Rime's current `list_partitions` enumerates only mounted partitions. Its `PartitionCache` lasts one build. Add a Rime operation to enumerate installed content independently of the active level. Store asset identity, type, path, source revision and bundle locations in a replaceable server cache shared by projects. Keep source variants distinct. Merge project changes and live load status when serving results.

Build the catalog once. At editor startup, compare the installed content inventory with the saved one. Refresh added, changed and removed sources in the background. Keep the last complete catalog available until the refresh succeeds. On first use, show indexing progress and distinguish partial results from an empty search. Keep deep dependency scans off the level loading path.

Request only visible thumbnails. Check the client disk cache first. On a miss, queue a render using one reusable off-screen render target view with consistent framing and lighting. Cancel obsolete requests when scrolling or changing folders. An unloaded asset needs its render dependencies available before capture. Keep a type icon until then. Never start gameplay logic just to draw a thumbnail.

The current `ClientUtils` view controls support rendering and pausing. Add a one-frame capture operation for the cache. Read back the completed frame asynchronously and encode it off the render thread. Cache by effective asset content, visual dependencies, thumbnail size and preview settings. A material edit must invalidate affected model thumbnails. Bound disk use by evicting least recently used images. Keep cached images out of project saves and builds.

## Tab and window behavior

Every document and panel opens in a tab. This includes the level, asset editors, viewports, graphs, timelines, Details, Content Browser and Output. Use the same tab strip and drag targets throughout. An editor’s default arrangement simply places these tabs into stacks and splits. Keep ordinary selection and navigation inside the current tab. Clicking a lamp updates Details. Opening its material creates a material tab. Opening the same document again focuses its most recently used tab, including in another window.

**Open in New Tab** creates a second view of the same document. Start at the current view when invoked from a tab. Each view can then change camera, selection, zoom and graph breadcrumb independently. An edit or undo updates every view of the document without moving the other cameras. Unpinned Details follows the focused view.

**Pin Tab** keeps the tab at the start of its stack and excludes it from **Close Others**. Pinned tabs can still be moved, detached or explicitly closed. Keep pin state with the tab when moving it. Use a single pin control in the tab header.

**New Details Tab** opens an additional inspector following the active selection. Pinning a Details tab also holds its current object, asset or graph node. Show the target name and pin icon on the tab. Continue showing live values for that target. Unpinning resumes following selection. If the target disappears, show which target is missing until the author unpins or closes the tab. Pinning is personal and never acquires or extends an editing lock.

For example, pin **Details · AK-74M**, open another Details tab and select an M16A4. Drop one tab on a split edge to compare both rifles. Closing either inspector leaves the weapon documents open. All inspectors of the same target use the same draft and undo history.

The main workspace owns shared panels such as Content Browser and Output. Switching between a level, a material and a weapon keeps those panels in place, including when detached. Preserve the current search, filters and log contents.

Each editor type remembers its own internal panel arrangement. For example, enlarging the Animation timeline leaves the Material graph layout unchanged. Opening another animation uses the same arrangement with the new document’s own playhead, selection and camera. Two visible editors keep their panels when focus moves between them.

**Window → Save Workspace As** saves a named preset containing the shared arrangement and each editor type’s layout. Select a preset from **Window → Workspaces** to apply it without closing documents or changing drafts. Keep presets personal. A preset contains panel arrangements only. It never restores an old asset selection or project state.

The dock layout is a split tree in `WebUI/src/script/modules/DockLayout.ts`, drawn by `WebUI/src/script/components/DockHost.vue`. A split stores direction, fraction and two children. A leaf stores ordered tab identifiers and its active tab. Each tab has its own identity, panel type, pin state and optional target reference. Multiple Details tabs can therefore share the same panel type. The document owns the asset key, working revision and shared draft. Each view owns its selection, camera, graph breadcrumb and navigation state. Keep both outside the layout tree. Moving a tab moves a reference. It never creates a second model, writer or compiler.

Drag a tab to show the drop regions. Center joins a tab stack, edge splits it. To open a desktop window, activate a tab and click the overlapping windows beside Maximize in the pane header. This control is available in supported game clients for all tabs except Level. Use **Dock** or close the window to return the tab next to its former neighbors. If both are gone, the editor uses the panel's default location. Double-click a header to maximize and restore. Dragging tabs between desktop windows is still planned.

Closing one view preserves completed edits and leaves other views open. Closing the last document view releases any remaining editing lock. Redocking a panel keeps the document open. Prompt only if closing would lose unsubmitted input. Offer **Apply**, **Discard Input** and **Cancel**. Apply submits just that input and closes after acknowledgement. If submission fails, keep the tab and input open. Discard Input leaves completed edits intact. None of these actions creates a project revision.

Persist layout per user and display arrangement, separately from the project. Save ratios, visible tabs, stable references, floating bounds, monitor and scale after completed gestures. Clamp restored windows to visible work areas. Restore missing monitors into the main window. An unavailable panel gets a recoverable placeholder. **Reset layout** never changes the project. Ship Level, Materials, Animation and Blueprint arrangements, all editable.

### Keyboard shortcuts

Use Unreal-style controls throughout MapEditor. The focused tab receives shortcuts even in a detached window. A text field handles typing, selection, clipboard, undo and redo locally. A popup or active gesture handles Escape first. Consume each key once. Clear held controls and pointer capture on focus loss.

| Context | Input | Action |
| --- | --- | --- |
| Editor | F1 | Show or hide MapEditor. Preserve the current layout and selection. |
| Editor | Ctrl+S | Save the project. Exclude unfinished input. |
| Editor | Ctrl+Z / Ctrl+Y | Undo / redo one completed operation in the author’s project history across tabs. |
| Editor | Ctrl+Space | Toggle the last drawer, initially the Content Browser. |
| Editor | Alt+P | Start individual Play. Shared Play uses its separate countdown action. |
| Level selection | W / E / R | Move / rotate / scale. |
| Level or terrain camera | Hold right mouse, then WASD, Q / E, Shift | Fly, descend / ascend, move faster. Suppress gizmos and painting during flight. |
| Level selection | T | Enter Terrain. |
| Terrain sculpt | 1 / 2 / 3 / 4 | Raise / lower / flatten / smooth. See [Terrain editing](../terrain-editing.md#using-it). |
| Viewport or graph | F | Frame the selection in that view. |
| Level selection | Numpad 1 / 3 / 7 | Frame the selection from the front / the right / above. |
| Graph | Tab / Home / Ctrl+F | Open the action menu / frame all / search. See [graph controls](materials.md#interaction-contract). |
| Animation timeline | Space / Left / Right | Play or pause / step back / step forward one frame. |
| Individual Play | Shift+F1 | Release the game cursor to the editor overlay. Click the game view to resume control. |
| Test Build, or in a vehicle | Shift+F1 | Open the editor and go back to the game. In a vehicle F1 alone is the first seat. |
| Individual Play | Escape | Exit after any foreground gesture or popup closes. |

During gameplay, leave movement, reload, fire mode and other configured game actions with the game. Use the overlay for **Reset own test** and **Camera**. In Shared Play, use **Return to Editing** to initiate the group countdown. Escape never ends the session for everyone.

### Native hosts and input

1. First deliver complete docking inside one Gameface view. Keep the same panel identifiers and commands in every host. The owning MapEditor session holds document state. Send small commands and revisioned state changes to detached hosts. Recreate a panel from state on transfer. Do not move browser elements between Gameface views.
2. Verify the shared Gameface page on Windows and Wine. Check focus, text entry, scaling changes across monitors, clipboard, drag capture, close, minimize and device reset. Use the existing engine render target and live texture path for previews. A document may expose several cameras, each with a separate target and explicit lifetime.
3. Create and validate the destination before removing the source. If creation, texture sharing, fullscreen or input routing fails, keep the panel docked and explain why. Use desktop drag tracking only during a transfer. Closing the game drains view callbacks before destroying targets. Hidden tabs stop rendering and release unused targets. Native windows are an implementation investigation. A browser popup proves only the interaction.
4. One host owns keyboard focus. Text input, popup and graph gestures consume keys before viewport commands. Losing focus cancels pointer capture and releases camera keys. Ask for a level raycast only when the level viewport owns the pointer, at most once per frame after pointer or camera movement. Asset preview and panel motion issue no level raycasts. Do not redraw the inspector, decode graphs or send whole scenes on pointer movement.

All tabs share the author's project history. Scope changes and dependent overrides are one operation. On an [undo conflict](projects.md#undo-conflicts), stop and offer the previous independent change by name. Keep camera navigation, layout, workspace focus and test simulation out of project history. A graph layout edit can be saved without shader compilation. Allow one editor per asset. Viewers receive temporary revisioned preview resources on join or change and can navigate independently. Disconnection keeps the last usable preview. Reacquire ownership and recheck revision before accepting edits.

## Design decisions

| Question | Options reviewed | Choice |
| --- | --- | --- |
| What should users see when a shader is ambiguous? | First program found, complete shader list, unresolved slot with a targeted comparison | Show the unresolved slot and compare only compatible candidates. An incorrect automatic selection could edit another draw. |
| How should the terrain changes arrive? | Merge release/rc-1, reuse its editing and storage logic, write another brush | Reuse the editing and storage logic. Keep the existing server and RimeREPL build path. |
| Where do authored changes live? | Generated mod files, worker scratch documents, local project database | SQLite owns the editable state. Worker inputs and packages are replaceable outputs of a selected revision. |

## Checks before replacing the current UI

- Start on an existing level with no catalog loaded. F1 works immediately. Selecting a lamp then its material opens the readable graph in two clicks. An unresolved binding gives a named reason in the same tab.
- Open a weapon twice using **Open in New Tab**. Frame the muzzle in one view and the stock in the other. Edit and undo through either view. Check both models update without moving either camera. Close one tab and confirm reopening the weapon focuses the remaining tab.
- Pin a weapon inspector, open a second inspector and select a different weapon. Split the stack, move the pinned inspector to another window and edit the first weapon. Verify its live values update while the other inspector follows selection. Unpin and check that both follow the current selection.
- Detach Output, filter the Content Browser and resize the Animation timeline. Switch to Materials and back. Verify the shared panels stay put, the filter survives and only Animation uses the resized timeline. Apply a saved workspace with an unsent field edit and verify the input survives.
- Dock the level beside the graph, float Details to another monitor, change tint, undo, close Details and reset layout. Both views agree. No model respawn or duplicate editor session occurs. Repeat without a second display and with a failed host creation.
- Type WASD in search, fly in the level, rotate a mesh, then switch windows mid-drag. No leaked movement, stale gizmo, level highlight or background raycast is acceptable.
- Run the terrain, saved-revision, material and gameplay checks in the linked chapters. Observe errors in the action context with the original input still present.
