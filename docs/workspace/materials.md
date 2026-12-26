# Material, graph and blueprint editors

[Workspace](README.md) · [Storage and builds](projects.md) · [Animation](animation-editor.md)

One MapEditor graph component draws material expressions, animation controllers, transition rules and Frostbite partition (EBX) connections. The [animation investigation](animation-editor.md) explains the needs of weapons, vehicles and their first- and third-person actors. The Rime integration covers the process, native writers and packaging. This doc covers the editor side.

[What exists now](#what-exists-now) describes the saved graphs, the palette, the canvas and the game inspector as built. Everything under [Open design](#open-design) is the intended editor. Example names and binding indices come from specific draws. Never use them as defaults for another model.

## What exists now

### Saved material graphs

`editor.graphs[slot]` holds Rime's expression schema and one editor-only field, `layout`.

```json
{
  "nodes": [
    {"id": "texture", "op": "Sample", "texture": "Diffuse"},
    {"id": "tint", "op": "Vector", "value": [0.8, 0.2, 0.1]},
    {"id": "mix", "op": "Multiply"},
    {"id": "surface", "op": "Surface"}
  ],
  "links": [
    {"id": "l1", "from": "texture", "output": "rgb", "to": "mix", "input": "a"},
    {"id": "l2", "from": "tint", "output": "value", "to": "mix", "input": "b"},
    {"id": "l3", "from": "mix", "output": "value", "to": "surface", "input": "diffuse"}
  ],
  "output": "surface",
  "layout": {"nodes": {"texture": [24, 22], "tint": [24, 210], "mix": [264, 110], "surface": [504, 110]}}
}
```

- A node has `id`, `op` and only the fields of its operation: `value`, `texture`, `code` or `components`. A link has `id`, `from`, `output`, `to` and `input`. `output` is the identifier of the Surface node. A graph with a string `output` is a typed graph.
- `layout` holds the node positions. Rime ignores it. An edit that changes only `layout` saves without a compile and keeps the revision.
- Rime builds the nodes that `output` depends on and every link into them. The other nodes stay in the project. A node with an unknown operation or field stays intact and shows **Not supported**. Rime refuses it only when Surface depends on it.
- A typed slot has no implicit texture multiply. A Sample of `Diffuse` reads the slot's Blender texture. MapEditor does not write `editor.colors[slot]` for a typed graph, and Rime binds a white Tint to a slot with an expression.
- A slot saved in the earlier form builds as an unedited slot. The earlier form is a graph with `type`, `x` and `y` on its nodes, with the generated source in `editor.sources[slot]`, or a source alone. Its links have `from`, `to` and an `input` name but no `output` name. MapEditor converts it when the asset opens (`fromLegacy` in `AssetGraph.ts`), and the owner saves the typed graph of each slot with a scope. Material becomes Surface with `diffuse`, Scalar stays Scalar because Rime widens a float as the earlier expansion did, and a source alone becomes MaterialColor. A slot with a Blender texture gets one explicit Multiply of Sample(`Diffuse`).`rgba` and the earlier result.
- A failed save returns Rime's diagnostic. Every field is optional. It can have `code`, `message`, `slot`, `field`, `node`, `pin`, `line`, `profile` and `state`, and VU adds the failed `command` and its `args`. MapEditor marks the node and pin when the slot matches, and keeps the draft.
- The add menu shows only the operations that the color pass supports now. Color and MaterialColor stay only in converted graphs. Surface takes only `diffuse`. Parameter, VertexColor, Time and the other Surface inputs show Rime's reason and cannot be added or linked.

### Palette

MapEditor reads the palette from `WebUI/src/script/modules/MaterialPalette.json`. Rime writes it from `MaterialExpressionSource.Operations` and `MaterialExpressionSource.Unavailable`. Do not edit it by hand. To regenerate it, start `RimeREPL --json` and send `{"id": 1, "command": "list_material_nodes", "args": ["<absolute path of MaterialPalette.json>"]}` before `mount_game` or `select_game`.

### Canvas

Right-click, Tab, or release a pin on empty space opens the searchable action menu. A drag from the dot of a pin connects, with the reason shown at an incompatible target. A drag from the name of a pin moves the node. A wire can be dropped on both. Ctrl-drag moves a link. Alt-click disconnects. Marquee, Shift and Ctrl selection. Delete, Ctrl+C, X, V, D, Z, Y, A. F frames selection, Home frames all. Escape, blur or focus loss cancels a gesture. Inline values hide below zoom 0.5. Board listeners are native to work around the Vue event timestamp check. Gameface behavior is not verified.

### Inspect the loaded game

Its read-only regions identify work required for [complete reconstruction](#complete-reconstruction).

**Inspect game** in the Assets panel header opens a read-only view of the loaded level. It uses the same graph surface as the material editor. It changes neither the asset, the preview nor the level. One inspection runs at a time. The previous report stays on screen until the next one arrives. A failed request shows its message and the HTTP status in the hint line under the graph. **Back to asset** or **Close inspection** returns to the asset view without losing its graph or selection.

The panel has three columns. The left column holds the **Shader** and **Animation** tabs with their inputs and lists. The center holds the graph. The right column shows details of the selected node. **Maximize** gives the graph the whole panel. **Esc** restores it. **Ctrl+F** or **Find** searches nodes. Double-click a group to expand it, or a record to open it. Enter opens the selected node. A narrow panel shows **Browse** and **Details** as tabs.

Live selection, draw capture and player snapshots need MapEditor in game. In a plain browser the buttons stay disabled and the panel says so. Inspection of a surface name, surface key or subject partition needs only the server.

#### Find a surface from a draw

1. Select one placed object in the map.
2. Open **Shader** and press **Read selection**. The panel lists each static model of the object and its material slots as `index - shader name`. A slot whose mesh data names no shader has only **Capture draw**.
3. Press **Inspect** on a slot to inspect its named surface. This lists every variant of the surface in the loaded level.
4. Press **Capture draw** on a slot to ask the engine for the draw that actually uses it. The result lists each LOD, subset and instance row. Under each one, every pass shows its render mode, path, pool index and any `overridden` or `suppressed` mark. The tooltip shows the database. Press **Open** on a pass to inspect that exact solution. The panel then selects that variant.

Capture stops when the selection changes. The status tag shows `pending`, `missing` (object gone), `stale` (model replaced), `unsupported` or `unavailable` (not in game). **Open** is disabled for a pass whose solution did not resolve.

#### Choose an exact variant

Typing a surface name or a surface key (`0x` and up to eight hex digits) lists all its variants. Use one, not both. **Exact fields** adds the following filters to the request.

- **Database.** A shader database name.
- **Path.** `Any`, `Dx11` or `Dx10Plus`.
- **Pool index.** A whole number. It needs a database and a path.
- **State hash.** `0x` and up to 16 hex digits.

Below the graph inputs, the variant list shows each variant as `path #pool - render mode - skinning - instancing`. The path buttons and the text filter narrow it. The filter also matches the state hash. Select one variant. **Pixel** and **Vertex** switch its stage. A stage the variant lacks stays disabled.

#### Read the graph and its read-only regions

Rime recovers pixel programs only. A vertex program shows its instructions, its bindings and diagnostics in Details, with no graph. For a pixel program, the graph shows recovered operations, grouped where Rime recognizes a pattern.

- A large program opens on the nodes behind its first output, and the hint says so. **Output** in the heading offers `Automatic`, `All outputs`, each output register, and `discard` when the program has side effects. The limit is 250 nodes.
- Selecting a group shows its inputs, members, output and shared producers. **Expand group** shows the exact operations. **Collapse group** hides them again.
- Selecting an operation shows its instruction text, byte range, register, lanes, type, arguments and the variant's bindings that name those registers.
- A node marked **Read-only** is a region Rime kept as original instructions instead of a typed expression. Its reason appears in Details. An output row also lists the read-only nodes behind it.
- With no node selected, Details shows the program size and instruction count, the number of variants that use it, and the byte coverage as `exact`, `read-only` and `declarations` of the total.

Nothing in this view can be edited or connected. A recovered graph here is evidence of what the program does. It is not proof that recompiling it gives the same result. See [Achieving useful coverage](#achieving-useful-coverage).

#### Inspect a live actor

1. Open **Animation** and press **List players**. Players without a soldier are disabled.
2. Press a player name. The panel reads that player's animation snapshot. It shows `status`, and for each of **First person** and **Third person** the view state (`active` or not, `visible` or `hidden`, generation) and its controller tree. Each row shows the controller kind and its asset. The kinds are `other`, `clip`, `blendPolicy`, `stateFlow`, `stateFlowNode`, `layers`, `signalBlendArray` and `blendArray`.
3. Press **Inspect weapon** or **Inspect vehicle** to inspect the subject the player currently holds or drives.

The snapshot is only available while the engine has finished its animation update and waited for its jobs. Other statuses are `noAnimationManager`, `jobsNotBlocked`, `updateInProgress`, `noPlayer` and `noSoldier`. The panel shows the controllers present at the moment of the read. It does not record transitions, and it does not show which edge a state flow took.

A controller row has **Open** or **Clip** only when its asset key is in the inspected report. The match uses the bank name in lower case and the 32-digit key. Any other asset shows the short bank name and the first eight digits of its key. An asset of a bank that is no longer registered shows `unresolved`. Inspect with the right packages to make more keys known (see below).

#### Inspect a weapon or vehicle by name

1. Open **Animation** and enter the partition name of the subject, for example `weapons/m16a4/m16a4`. **Use selected object** fills in the blueprint of the selected map object.
2. Press **Inspect**.
3. The **References** list shows each reference of the subject with its kind and resolution. A reference whose status is not `resolved` shows why in Details.

**Options** adds the reference **Depth** (default 2) and **Packages**. Packages is one animation package name per line. Add a package when a reference is not listed because its bank is not loaded for the subject, or when a live controller shows an unknown key. The **Packages** list in the report shows each package as `records listed`, `loaded for key lookups`, `unavailable` or `partition not mounted`. For a loaded package without listed records, **Inspect with this package** repeats the inspection with that name added.

#### View a recovered record

Select a reference, or search the **Search** list by name, type, key or `project:slot:index`. The list shows 200 results at most and says how many more exist. **Open** focuses the record. The graph then shows the record, the records it refers to and the records that use it. Details shows its type, package, key, user count and, for a clip, its codec, frames, end frame, flags and payload. **Back** returns to the earlier focus. A reference or user link that the report does not list shows its field, key, expected type and resolution reason. Add its package to the request to list it.

#### Worked example: MP_Subway

This example records what was entered in one run on MP_Subway. It shows the procedure. It is not a result for other maps, other surfaces or active transitions.

Shader. Enter the surface key `0xa92e2c3c` in **Exact fields**, with the `Surface name` field empty. Inspect, then press the `Dx11` path button. In the run, the variant list included two Dx11 pools for this surface.

| Pool | Pass role in the run |
| --- | --- |
| 158 | emissive |
| 6909 | geometry |

Select each pool and read its pixel stage. To reach the same pools from a draw, select an object that uses the surface, press **Capture draw** on the slot and press **Open** on the emissive or geometry pass.

Weapon. In **Animation**, enter the subject `weapons/m16a4/m16a4`. Press **Options** and enter these two lines in **Packages**.

```text
Animations/AntAnimations/M16A2
animations/antanimations/b_basicassetsmp
```

Press **Inspect**. Open the **Packages** list to see whether each package loaded. The references and records that these packages supply are then available to **References**, **Search** and the live controller rows.

## Open design

Open a material on the selected model, change its appearance with built-in nodes and compare the result in the game renderer. For an existing shader, show recognizable groups first. Expand any group to see the exact recovered operations. Keep High-Level Shader Language (HLSL) available for custom work and diagnostics. Routine material work must be possible with the code panel closed.

### Entry point

An artist selects a lamp in the level, sees its material slots in Details, and clicks one slot row. The material editor opens on that slot with properties alongside the graph. When the program is unresolved, show the available inputs and identify the missing draw. There is no shader list or search step in between.

Today `Inspector/MaterialInspector.vue` shows a **Materials** heading in Details with one button per slot, which expands the slot parameters inline as EBX properties with overrides. [Inspect the loaded game](#inspect-the-loaded-game) reaches the draw in four clicks and is read-only.

Click the material row itself to open a graph. Keep the existing inline parameter list behind a disclosure button with a separate hit area. Hovering over the row highlights the corresponding subsets and shows the effective material origin. Hover never changes selection or starts a compile.

Resolve in this order.

1. Check for an authored graph tied to the selected placement, model, named slot and effective variation. Prefer the narrowest applicable override.
2. Otherwise inspect the actual draw for that placed object and subset. Keep the level load generation, mesh, subset, variation, visible detail level, rendering path, pass, skinning, instancing, declaration, program state, solution and effective resources together. Inspect the existing batch before making any preview clone. Cloning can itself select another shader.
3. Prefer a confirmed visible surface draw. If the object is offscreen, offer **Frame and retry**. A named database match without a captured draw may be shown as an explicitly unconfirmed, read-only candidate. Never pick a first result silently. Where multiple solutions remain, identify differences by property or material context, let the user preview candidates and keep unconfirmed changes out of the project.
4. Bind every asynchronous request to the selection generation. Discard old responses. Keep tab history when returning to the level. A tab stays bound to its asset when the level selection changes.

### Workspace

Keep the existing Assets panel for selection, inspection and small parameter changes. **Open graph** expands the asset into a resizable workspace inside MapEditor. Use the existing editor fonts, menus, focus treatment and compact controls. Keep the viewport, selection and camera when moving between the inspector and graph. Use [Unreal Engine's Material Editor](https://dev.epicgames.com/documentation/en-us/unreal-engine/unreal-engine-material-editor-ui) as the interaction reference.

```text
Assets / AK74 / Receiver / Paint              Undo  Redo    Live preview    Apply   Build
┌──────────────────────┬──────────────────────────────────────────┬──────────────────┐
│ Engine preview       │ Paint  /  Base color                     │ Details          │
│                      │                                          │                  │
│                      │   Texture ───┐                           │ Tint             │
│                      │              Multiply ─── Base color     │ Color     [   ]  │
│ Compare    Fit       │   Tint ──────┘               Material    │ Parameter  Name  │
├──────────────────────┤                                          │                  │
│ Slots and parameters │   Normal map ──────────── Normal         │ Used by          │
│  Receiver            │                                          │  Receiver        │
│  Magazine            │   Packed masks ────────── Smoothness     │                  │
│  Sight               │                                          │                  │
├──────────────────────┴──────────────────────────────────────────┴──────────────────┤
│ Problems    Compiler    References                                       Preview  │
└───────────────────────────────────────────────────────────────────────────────────┘
```

- The left column uses an engine render target. Keep orbit, pan, zoom, fit, projection and view mode controls local to that view. In animation, it can show linked first- and third-person previews. Allow the preview to expand temporarily. Never render models with a second WebUI renderer.
- The center has the most space. Show a restrained grid, readable node names, typed pins, directed curves and labels for ambiguous links. Use a single selection outline and a distinct live-state indicator. Never rely on color alone for pin type, error or active state. At low zoom hide inline editors before labels. Keep the selected item identifiable.
- Details follows a node, edge, parameter or background selection. Show units, defaults, binding source and affected users beside the value. Place infrequent settings under Advanced. Context search replaces a permanent toolbar button for each node. A dockable palette remains available.
- Problems opens on a failed operation. Select a row to enter its graph, frame the node and focus the failing pin. Show pass and variant if relevant. Keep raw diagnostics under Compiler. Preserve the last working preview. A visible status distinguishes the edited draft, compiling version, applied revision and failed draft.
- At a smaller window size, collapse the browser and Details into tabs before reducing the canvas. Allow maximizing the graph and restoring the previous split. Save split positions and camera per user. Do not send these preferences to other viewers.

The tab is named after the material. The toolbar shows preview shape, Frame, scope and Revert. Put source, pass, stage, variant and program details behind Advanced. Start on the surface graph. The selected model is the default for an existing placement. A new material opens on the sphere.

Left column, preview:
- **Preview model** select: `Selected model` (default when opened from a selection), `Sphere`, `Cube`, `Plane`.
- Selected model uses the engine's offscreen render target framed on the mesh with the resolved slot binding. An isolated preview instance keeps the main camera unchanged. Frame on the subset when requested. Reuse the same camera when changing materials. Do not copy game draw geometry into a browser renderer.

- Sphere, cube and plane use the same surface and variant on engine primitives. If no primitive mesh with a compatible vertex declaration exists, the option is disabled with the reason `No preview mesh with this vertex layout`.
- Status line under the preview: `Live`, `Compiling`, `Original shown, last edit failed`, `Not in game`.

Details shows artist-facing properties for the selected node. With nothing selected, show the material inputs with texture thumbnails, swatches and numerical values. Every field has a reset and a source. The Advanced disclosure contains database, path, pool index, state hash, size, instruction count and coverage. Never put candidate lists, hashes or registers in the default inspector. If an input cannot be named, show an unresolved input and link to the raw record.

Use the [shared panel and typography rules](README.md). Preview and Details remain in place when entering a group. Double-click empty space or use the breadcrumb to return, restoring the parent view transform and selection.

### Interaction contract

Follow the familiar [Blueprint graph controls](https://dev.epicgames.com/documentation/en-us/unreal-engine/blueprint-editor-cheat-sheet-in-unreal-engine). Keep shortcuts local to the focused graph. The view and canvas both use right drag, so the region under the initial press owns the gesture until release or cancellation.

| Action | Behavior |
| --- | --- |
| Right-click a node, pin or wire | Open its menu. A node offers open, frame, comment, straighten, align, break links, duplicate and delete. A pin and a wire offer the nodes at the other end and the links to break. |
| Right-click empty space or press Tab | Open a searchable, keyboard-navigable action menu at the pointer. Search by label, aliases, category and pin type. Enter creates the selected node. Escape dismisses it. |
| Right drag or middle drag | Pan without opening a menu on release. Wheel zooms around the cursor. F frames selection, Home frames the graph. Any other drag at the edge pans too. |
| Left click or drag | Select, move selected nodes by the header, or draw a selection rectangle on the background. Shift adds. Control toggles. Empty click clears. |
| Drag from either pin | Show a provisional wire, compatible targets and a reason at incompatible targets. Release on empty space to search only compatible actions and connect the new node. Cancel leaves the original link intact. |
| Replace, move or remove a wire | Drop on an occupied single input to replace in one undoable edit. Control-drag a pin to move a link. Alt-click a pin or wire to disconnect. Point at a pin or wire to fade the others. Give individual wires context menus for multi-link pins. Double-click a value wire for a reroute. |
| Double-click a group, state or transition | Open its contents or rule. Breadcrumbs and Back restore the prior selection, scroll and zoom. Expand a recovered group in place to inspect exact operations. |
| Control+C, X, V, D and Delete | Copy, cut, paste, duplicate and delete. Generate fresh identities on paste, preserve internal wiring and keep external asset references explicit. Never delete a mandatory result node. |
| Control+Z and Control+Y | Undo and redo one completed edit. A continuous drag, pin replacement or pasted selection is one edit. Text fields retain normal text editing. |
| Q and Shift+W, A, S, D | Straighten the wires between the selected nodes. Align the selected nodes at the top, left, bottom or right. |
| Alt+Left, Alt+Right and Page Up | Blueprint tab: step back, step forward, or open the schematic above. |
| C, F2 and Control+F | Comment the selection, rename and find. Search also finds references to a parameter, clip or field. |
| Escape, focus loss or panel close | Cancel a partial gesture, release capture and restore input routing. No camera movement, entity picking, world raycast or editor shortcut can leak through the graph. |

Dragging a wire over a collapsed group reveals compatible boundary pins. Drop on a wire to insert a compatible node only when its input and output choices are unique. Offer a choice otherwise. Allow straightening, alignment and distribution on the selection. Auto-arrange newly imported graphs once. Never move existing user layout on compile, asset resend or re-open.

### Component boundary

`GraphEditor.vue` is the shared canvas, with the types in `modules/Graph.ts`. `AssetMaterialGraph.vue`, `AssetAnimationGraph.vue`, `BlueprintEditor.vue` and `GameInspection.vue` use it. The shared canvas owns navigation, hit tests, selection, clipboard, history and layout. Each graph type supplies a palette, pins, valid connections, rendering for its values and semantic edit commands. Animation graphs reuse the canvas and replace the node and edge semantics. Support right-drag to pan, cursor-centered wheel zoom, double-click wire to reroute, C to comment, and contextual shortcuts shown in search. Right-click without a drag opens the menu. A double-click on a group drills down. Double-click a title to rename. Preserve input focus while typing.

The table is the minimum each graph keeps.

| Data | Minimum fields and ownership |
| --- | --- |
| Node | Stable identifier, title, ordered input and output pins, position, optional group, diagnostics. The owning editor supplies the operation and values. |
| Pin | Stable key local to the node, direction, displayed type, label, cardinality and optional default editor. Labels can change without breaking links. |
| Edge | Stable identifier, source node and pin, target node and pin. The editor can supply a description, ordering, diagnostics and active state. |
| Layout | Positions in graph coordinates, comments, reroutes and saved grouping. Viewport transform, temporary wire, hover and selection remain local. |
| Edits | The component proposes create, move, connect, replace, disconnect, delete or group operations. The owner validates the complete edit and records a single inverse in history. An invalid edit changes nothing. |
| Runtime feedback | A separate map keyed by document revision and stable node, edge or pin identifier. Never include a live value in undo, clipboard or saved source. |

Measure actual pin locations after layout. Keep a node index and the incident wires for each node. Pan and zoom the graph as a unit. Redraw only affected paths when nodes move. Use one wire layer behind normal editable controls and an expanded invisible hit area per wire. Verify curve rendering and pointer behavior in Gameface before committing to a browser drawing technique. Test long wires whose endpoints are off screen, high display scaling, text entry and rapid zoom. Batch movement per display frame. No full graph serialization, server call or native compile while navigating.

**Domain rules stay with the owner.** Material expressions reject data cycles. Pose expressions reject recursive pose evaluation. State machines permit loops and parallel edges with ordered transition rules. An EBX consumer can identify nodes by partition and instance, pins by field identity, and connections as property, event or link. It must preserve external references and permitted cycles. Reuse MapEditor's existing instance inspector and field edit commands. Verify reuse with a read-only blueprint containing all three connection types before designing write support for EBX.

#### What crosses the Rime boundary

MapEditor keeps comments, group boundaries, positions, collapsed state and reference navigation. VU sends only the typed expression graph, parameter bindings and target needed to build the material. Rime returns the same expression records for recovered operations. Use one explicit link representation for multiple outputs. [Saved material graphs](#saved-material-graphs) shows the records.

Use the same node and pin identifiers in compiler diagnostics and the optional map from recovered values to instructions. If a node expands to a reusable function, include the call path so an error selects the right occurrence. Serialize engine hashes as hexadecimal strings. The browser never has to interpret native binary records.

#### Saving and collaboration

Keep the current single editor and live viewers. Viewers may pan, select and expand without modifying the shared graph. Only the owner can apply edits. Use [Scope in Details](#first-edit-and-scope). Prompt on the first shared or ambiguous edit only. Browsing, expanding and organizing nodes must never create a material override.

Keep each existing domain document. Add stable source pin keys, explicit output nodes, edge identifiers and a layout section when upgrading. Convert old positions and infer the old implicit source pin from its operation. Preserve scalar expansion, custom functions, clip references, start state, transition order and thresholds. Make the implicit Blender texture multiply explicit exactly once when migrating a legacy material. Verify identical output before saving in the new form. Keep a copy of the pre-migration project. An unknown node remains intact and visible.

Apply edits locally first. Undo also works while a draft is incomplete. Save layout independently of compiled content. With **Live preview** enabled, submit the latest valid semantic edit after a completed gesture. With it disabled, **Apply** submits the draft explicitly. Keep one operation in flight and retain the newest unsent draft. Associate replies with asset, scope, target, base revision and draft sequence. A delayed reply cannot replace newer edits. On conflict, show the newer revision and preserve the local draft for comparison. Build uses the last successful application of the current draft. Never package an older result without saying so.

### Native Frostbite inputs

Use the [actual park lamp and stairwell](field-notes.md) as the first selection cases. The painted lamp is illustrative. Resolve the parent variation, slot and level texture bindings before drawing connections. A grouped lamp or breakable wall can expose source parameters even when the current inspection interface rejects its runtime type.

Input nodes show the native names Frostbite uses, read from the variant bindings. Kinds:

| Kind | Source | Example (MP_Subway weapon, `shader-mapping-report.md`) |
| --- | --- | --- |
| External value | PixelConstants external values, name hash, index, array size | `DiffuseDarkening` (0x4a4dc15c), feeds `cb1[0]` |
| External texture | external textures, register, optional or required | `Diffuse` (0xa6c6f28b) at t1, `Specular` (0x082be2ca) at t2, both optional |
| Fixed texture | pixel permutation textures | engine textures, shown read-only |
| Sampler | samplers per permutation | `s0` |
| Texture coordinate, vertex input | declaration | `TEXCOORD0` |

Rules:
- Binding order follows `DxShaderDispatcher`: samplers, fixed textures, external textures, texture functions last. A missing optional texture binds white. A missing required texture skips binding. Details shows `binds white when missing` or `skipped when missing` on the texture node.
- Details lists binding candidates and the effective resource separately.
- If only the name is missing, use a typed label such as **Vector input** and show the verified register (`cb1[2].xyz`) in Advanced. A missing register mapping or unknown source is a reconstruction error. Link to it from Details.
- Instance parameters from the mesh material (the values `MaterialInspector.vue` already edits) appear as input nodes with the same name and current value. Changing the value in the graph and in Details is the same edit.

### Labels and aliases

- A label that Rime inferred (a recognized group like **Base color**, or a guessed input meaning) is drawn with a dotted underline. Its tooltip says `Inferred from <reason>`.
- A native name from the database is drawn plain.
- Double-click a label, or press F2, to type an alias. The alias is saved in the project layout data for that slot and variant. It never changes the native name. Details shows both, `Alias` and `Native name`.
- Clearing the alias restores the inferred or native label.

### First edit and scope

Opening, panning, zooming, selecting and expanding groups affect only navigation. Moving nodes and adding aliases change the saved presentation. None of these actions requests a compile or asks for scope.

Show **Scope** and affected uses in Details. Apply an unambiguous local edit directly. For a shared or ambiguous target, the first semantic edit opens a prompt with the applicable choices. Omit placement scope when there is no placement.

> Apply changes to
> - This placement only
> - All placements of this model
> - Every use of this material

Each option shows its count, for example `14 placements in this level` or `3 meshes, 2 levels in the loaded packages`. If the index is incomplete, report the known count as a lower bound. If the editor cannot identify the target set safely, disable that scope and give a reason. **Cancel** discards the edit. Reuse the choice in the graph and Details for the same target and uses. Show the current edits and updated counts before changing scope. Reconfirm if another editor changes the affected set.

No option writes game files. All edits live in the project and reach the game as overrides through the existing mod package path. **Revert** removes only this override. Re-resolve the next applicable version. A model override may still supply a value after removing a placement override.

Before broadening scope, list narrower overrides that would be affected. Default to keeping explicit exceptions. If a change would be hidden by them, say which objects would look unchanged and offer **Replace these overrides** with an explicit count. Capture previous entries for undo.

### Author a new material without code

Start from an existing slot, a blank surface or a named recipe. Provide painted metal, camouflage, decal or cutout where supported, and a simple untextured surface. A recipe creates ordinary editable nodes, with exposed controls and actual texture parameters. It has no separate compiler. Import Blender's image assignments and baked outputs as parameters. Keep the initial graph small.

For a painted weapon, drag the diffuse texture onto the graph. Connect its color to Multiply and drag from the free input to create a vector parameter named Paint. Connect Multiply to Base Color. Drag in a mask, choose its channel and use it as the alpha of Lerp between original and painted color. Add Normal Map and a scalar Smoothness parameter. Promote the scale and tint to named instance parameters. Compare the receiver and magazine. No generated source should be needed to author, inspect, share or undo this material.

For a vehicle, add a second coordinate set, a tiled detail normal, packed wear masks and a livery texture. Use a reusable layer function to apply the livery. Select a different variation without losing the graph. The inspector must show whether the texture came from the base mesh, variation, instance or local replacement.

### Built-in palette coverage

The table defines intended coverage. Put ordinary operations first in search results. Offer exact instruction-level operations when expanding recovered code or using Advanced. Availability depends on the selected pass, stage, mesh and renderer bindings. A disabled operation must name its missing requirement. Compiling a node to a constant placeholder is never acceptable.

| Category | Nodes and controls |
| --- | --- |
| Values and parameters | Scalar, integer, Boolean, vector of two to four components, linear color, scalar or vector parameter, texture parameter, static switch, named constant, reroute, function input and output |
| Arithmetic | Add, Subtract, Multiply, Divide, Multiply Add, reciprocal, reciprocal square root, Power, Square Root, logarithm and exponential with base, Min, Max, Abs, Negate, Sign, One Minus, Saturate, Clamp, Remap |
| Curves and masks | Lerp, inverse interpolation, Step, Smoothstep, contrast, bias, scale, fractional part, remainder, Floor, Ceil, Round, Truncate, sine, cosine, tangent, inverse trigonometry, angle conversion |
| Vectors | Split, Append, Make Vector, Component Mask, Swizzle, Dot, Cross, Normalize, Length, Distance, Reflect, Refract, Project, Transform Position, Transform Direction, Transform Normal |
| Coordinates | Texture Coordinate with set selection, Scale and Offset, Pan, Rotate around pivot, Mirror, Polar, planar and triplanar projection, atlas tile, screen position and pixel coordinates |
| Images and sampling | Texture Object, Sampler, 2D, cube, array and volume sample, explicit mip level, bias, gradients, comparison sample, texel load, texture size, channel unpack, screen derivatives |
| Geometry and time | Vertex Color, vertex normal, tangent and handedness, world position, object position, view direction, camera position, facing, time, periodic time and per-instance values where the selected pass supplies them |
| Surface functions | Normal Map, reconstruct normal Z, normal strength, combine detail normals, tangent basis transform, Fresnel, tint, desaturate, color space conversion, hue shift, packed masks, layer blend, edge wear, camouflage, emissive mask and opacity cutoff |
| Logic and exact operations | Compare, Select, And, Or, Not, bit masks, shifts, integer and float conversions, reinterpret bits, vector comparisons, conditional discard, raw interpolator and resolved constant buffer field |
| Composition | Reusable material function, local group, texture layer, parameter collection for the material, switch by supported variant, typed Custom expression and per-pass outputs |

Use native material terms on the output. Expose diffuse/base color, normal with space, smoothness, specular, other verified lighting parameters, opacity or cutoff and emissive only where supported. Show the selected lighting model and render state in Details. A roughness control may offer an explicit conversion where appropriate. The name Metallic in a lighting model is insufficient evidence for a continuous metalness input. Do not offer an unsupported rendering feature merely because a reference editor has a pin for it.

Each built-in needs a stable operation key, typed inputs and outputs, defaults, search terms, stage requirements, output expression and a diagnostic tied to its pins. Define primitive semantics once in Rime's shared shader library. Produce a small palette description for the MapEditor build. The editor supplies presentation, menus and domain checks. Keep engine-specific surface packing and binding rules in the Frostbite library. Build compound nodes from ordinary expressions wherever possible. Opening a group exposes its stored expression graph. Editing inside it invalidates a recognition label if the expression no longer matches.

Use explicit vector widths, numeric kinds, color spaces and normal spaces. Allow scalar broadcast where well-defined and display the conversion on the wire. Ask for a channel when reducing a vector. Preserve swizzle order, signedness, texture dimensionality and sampler type. Inline constants become defaults on unconnected pins. **Promote to parameter** preserves value and type. Parameter defaults and instance overrides are separate. A static switch changes compiled variants. An ordinary parameter change updates its binding wherever the runtime allows it.

The Custom node accepts named typed pins and an output type. Keep code scoped to the node with a source mapping for diagnostics and no filesystem access. Show generated HLSL in a read-only panel for debugging. Routine changes must never require editing the generated wrapper.

### Opening an existing game shader

Use the approach in [RimeCamoStudio's translator](https://github.com/keku645/RimeCamoStudio/blob/773cb57800531632486d5a125addbd2a65190941/RimeShaderEditor/Translate/GraphBuilder.cs), [output matcher](https://github.com/keku645/RimeCamoStudio/blob/773cb57800531632486d5a125addbd2a65190941/RimeShaderEditor/Translate/FrameMatcher.cs) and [expression simplifier](https://github.com/keku645/RimeCamoStudio/blob/773cb57800531632486d5a125addbd2a65190941/RimeShaderEditor/Translate/GraphPeepholes.cs) as a reference. These observations come from source review. No coverage or visual equivalence measurement of that application is implied.

#### Find the program and bindings

1. Open from an actual selection, subset, material slot and variation. Prefer the saved source graph when its origin matches. Otherwise capture the effective draw, including geometry declaration, skinning, instancing, lighting, render path, pass, state, vertex and pixel program identifiers, binding layout and effective resources. Record the target generation. An offline import can only offer candidates until a draw confirms them.
2. Use `inspect_shader` in the mounted Rime session. Match the precise solution and inspect each variant separately. [Camo Studio's reference selector](https://github.com/keku645/RimeCamoStudio/blob/773cb57800531632486d5a125addbd2a65190941/RimeShaderEditor/Emit/ShaderIndex.cs) can use render target count and bytecode length to rank candidates. In game, the actual draw should settle the choice. Never use a single representative program as proof of all states.
3. Resolve shader constants, external values, texture overrides, sampler and streamable texture records from the material bindings (Rime `docs/formats/materials.md`) and selected variation. Distinguish an engine texture from an artist texture. Record stage, register, array index, component range and resource identity. An unresolved binding remains visible as a named question in Details. Register order and filename suffixes may suggest candidates. They cannot establish a binding.
4. Save the original bytecode identity and references to its native state. Track the original program for comparisons and untouched passes. Do not lose the old revision when a patch changes the game. Offer to inspect the new source and show the changed bindings before reapplying authored edits.

#### Recover expressions directly from bytecode

Use the shared Rime shader reader to decode Direct3D bytecode (DXBC) instructions and operands. Keep the Frostbite-specific pass interpretation in its engine library. The source decompiler is useful for inspection. Feeding reconstructed HLSL back through a parser would lose instruction boundaries and could change the meaning of register writes. The proposed `decompile_shader` result includes typed expressions, instruction references, disassembly, optional reconstructed source and unresolved operations.

1. Record each input, literal, buffer range, resource, sampler, temporary component and output. For each instruction, read all sources against the previous register contents. Apply source swizzles and modifiers, compute typed outputs, apply saturation and replace only the destination lanes in its mask. Keep immutable references to earlier values. Record stage, program, instruction, operand and component on each result.
2. Represent sampling modes separately, including ordinary sampling, explicit level, bias, gradients, comparison and array indices. Preserve the sampler and texture separately. The reviewed translator shares a path for several sample modes. Passing only the coordinates would discard bias or derivatives. Test each such case explicitly.
3. Trace all stage outputs, depth, sample coverage, discard and other side effects. Keep execution order. Model a conditional branch separately from a select that evaluates both inputs. Preserve loops and indexed accesses as operations with their own inputs and outputs. A missing definition on one path stays undefined. Never substitute zero or a guessed resource.
4. Recognize pass output packing before hiding engine calculations. Check all writes, constants, component masks, normal space, lighting model and coverage. For a known deferred family, recover normal, smoothness, diffuse and specular expressions upstream of packing. If only some expressions match, retain the exact remaining output operations. Expose a raw pass output when the family is uncertain. A failed recognition can still yield a completely editable graph.
5. Recognize normal reconstruction, basis transforms, texture coordinate math, One Minus, Lerp, masks and material layers. Group connected operations with explicit boundaries. Preserve shared outputs that feed another use. Folding into a named group changes presentation only. Store the original nodes and connections so expanding shows exactly what was recovered. Do not rewrite an approximate expression into a convenient node.
6. Arrange output nodes on the right, inputs on the left and shared producers once. Start with recognized groups collapsed. In diagnostics, flag unresolved operations on the affected group and output. The artist can expand directly to the instruction and trace its consumers. Save positions after first import. Keep original program identity and graph operations on subsequent edits. Never re-import after compiling the user's graph.

For example, consider this illustrative sequence. Assume the chosen pass has confirmed the meaning of these outputs.

```text
sample r0.xyzw, v2.xyxx, t3.xyzw, s1
mul    r0.xyz, r0.xyzx, cb1[2].xyzx
mov    o0.w, r0.w
sqrt   o1.xyz, r0.xyzx
```

The sample's color goes to Multiply with the constant buffer value. Its original alpha goes directly to Smoothness. The multiply writes only the first three lanes. The square root belongs to the confirmed diffuse packing. Expanding **Base color** shows the sample, multiply and its input. Expanding the pass output reveals the square root. Editing tint must leave the smoothness wire unchanged. Without confirmation, keep the output register and component labels.

#### Complete reconstruction

A shader is editable when the graph describes every executable instruction, binding and interface of the selected shader across its passes and variants, and Rime can regenerate them. Recover the behavior of the compiled program. Compilation can discard artist labels, graph layout and unused alternatives. An unknown label can use a typed pin with the register in Advanced. An unknown operation, binding source or stage is a reconstruction failure. Report the first failure with its program, instruction offset and affected outputs. Keep the original or last working preview. Neither Details nor the graph may edit a subset of the shader in that state.

**What the samples establish.** A scan of cached base DirectX 11 programs from Operation Metro and Grand Bazaar found 3,054 unique pixel programs and 1,499 unique vertex programs. The counts below are programs, with overlap between columns.

| Stage | Contains branches | Nested branches | Indexed constant reads | Branches and indexed reads |
| --- | ---: | ---: | ---: | ---: |
| Pixel | 275 | 47 | 3 | 0 |
| Vertex | 439 | 6 | 326 | 168 |

Rime currently recovers pixel graphs only. Of the 2,776 pixel programs with no read-only nodes, 739 contain operations outside the direct material mapping in `ShaderGraphRecovery.s_Ops` after allowing for `sincos` and `ret`. This measures a gap in the mapping. It does not measure compiler failures. For example, Rime records discard separately from ordinary values. Across the pixel sample, 356 programs discard samples and eight write a coverage mask.

Use those programs to prioritize work. They contain no loops, switches or calls. Collect examples from other levels, patches, expansions, other stages and shader model 4.1 before drawing wider conclusions. Record each new instruction form and its users. Count a failed decode in the denominator.

**Program representation in Rime.**

1. Extend `RimeLib.Shader/Inspection/DxbcInstructions.cs` to retain the typed fields needed to encode each declaration, operand and instruction. Keep literal bits, operand extensions, relative index encoding, source modifiers, precision flags, result masks and instruction controls. Recover from the token stream. Disassembly rounds literals and omits encoding choices.
2. Keep one ordered program per distinct bytecode identity. Derive lane connections from those operations. A group is a view over the same operations. A graph change must update those operands or replace the corresponding operations. Never save a second independently editable high-level formula. Share the program across uses until scope requires a copy.
3. Represent an **If** with the original zero or nonzero test and ordered true and false blocks. At entry both paths inherit the current lane definitions. At the join, connect every changed lane to the last producer on each returning path. With no write, keep the incoming definition. Repeat for nested branches and output registers. The join describes data flow and emits no extra select. Keep samples and derivatives inside their original branches. A loop carries values from entry and the previous iteration. Keep exits explicit and forbid arbitrary cycles between expression pins.
4. Represent **Indexed read** with buffer identity, declared length, index expression, constant offset and selected lanes. Preserve index bits and the original addressing mode. Keep buffer loads, texture arrays and indexable temporaries distinct. Order indexed writes against later reads. Do not clamp an index or convert its bits to a float for display. Keep the original number of results for operations such as integer multiply, including a discarded destination.
5. Keep comparisons as masks where the consumer reads bits. Preserve conditional moves, integer and bit operations, explicit level and gradient sampling, coarse derivatives and ordered effects. Include every output even when no surface name is known. Trace from discard, coverage and stores as well as color, position and depth. Keep unused executable instructions for exact re-encoding.
6. Extend `InspectShaderCommand.Programs` beyond its pixel check. Resolve geometry permutations through the solution in `ShaderInspector` and heightfield hull and domain programs through the core database used by `DxShaderDispatcher::setupPass`. Capture stream emission and cuts, control points, patch constants, phases and tessellation settings when present. Verify each against its actual stage before claiming support.

Use these cases to check how the graph behaves in the editor.

- Grand Bazaar terrain pixel program `00d15882cfc43132` tests `if_nz r2.w` and overwrites that register inside the branch. Editing a texture sample inside the branch must retain the original condition and the other path. Expanding the group shows the condition, conditional samples and lane outputs.
- `Characters/Parachute/Parachute_base` pixel program `7fcfcb23fa9105eb` copies `v6.x` to `r1.w` and reads `cb1[r1.w + 9].x` and `cb1[r1.w + 0].x`. The first read supplies the array slice for `t5`. Show the common index once with separate offsets. Byte coverage alone misses these unresolved operands in the current inspector.
- Vertex program `0003bae87cbef18c` multiplies an input index by three and reads consecutive rows from `cb0`. A matrix group can hide the row arithmetic only when expansion restores the integer multiply, offsets and dot products.

**Regenerating the program.**

Rime already regenerates pixel programs from their graphs. `GraphRegeneration` compiles a changed program graph back to bytecode, and `PixelRegeneration` regenerates the other pixel programs of the database (Rime `docs/formats/shaders-and-materials.md#build-and-inspect-a-surface`). Vertex programs and the steps below are still open.

1. For an edit, reuse register assignments while their values remain live and valid. Allocate new temporaries for overlapping lifetimes and insert masked moves on outgoing paths when a join needs a common destination. Recompute declarations, program length, reflection, signatures, statistics, container offsets and checksum as required. Re-read the result. Check all stage links, resource slots and vertex layouts.
2. Keep Frostbite records in the engine library. Rebuild changed permutations, constants, layout records and solution references together. A changed input can require a matching upstream output. A new vertex stream needs actual mesh data. Test the written database with the engine reader. Preserve unselected uses of shared records.
3. Publish one live replacement for every affected pass and variant. Preserve the entity, camera, animation and destruction state. Only after full recovery may a value-only change take the faster parameter update path. If any candidate fails, publish none and retain the draft with its diagnostic.

#### Achieving useful coverage

Start with the weapon and vehicle materials in the [animation examples](animation-editor.md). Count unique program and binding combinations by path and pass. Separately report programs decoded, programs represented without unsupported reachable operations, recognized output families, resolved material bindings and verified recompiled results. Rank missing built-ins by the actual programs they prevent artists from editing. Never count an unmodified original shader displayed by the renderer as successful reconstruction.

Require the following checks before calling a family editable. Replay both branch outcomes, different valid indices and masked pixels. Edit inside one branch and change an index expression. Check that the other path and sibling draws retain their original results.

1. Open a stock material before creating an override. Compare the original with an independently recompiled untouched graph in the same engine view, camera, lighting, time and pose. Compare individual render targets, depth and coverage where available. Label comparisons that were only visual. Check both render paths, relevant first- and third-person draws, and a skinned or instanced variant.
2. Change a single color, texture, mask channel, normal strength and cutoff independently. Confirm the affected passes and intended scope. Check a neighbouring instance, shadows and the other view. Repeat with a malformed custom expression. Preserve the prior program through the error.
3. Build a painted weapon and a layered vehicle livery without opening HLSL. Reopen the project, expand recognized groups, undo a connection replacement, switch variation, resend the model from Blender and package the asset. Confirm texture assignment and per-slot changes survive.
4. Check graph gestures in the development browser and in Gameface. Include overlapping edges, large recovered graphs, focus loss during a drag, undo during compilation, a viewer joining mid-edit, and a layout-only save. Count compiler requests for navigation and layout. The expected count is zero.

### Graph simplification rules

**Existing** Rime recovers pixel graphs only. The vertex inspector shows instructions and bindings. The editor requires [complete reconstruction](#complete-reconstruction) of the selected shader. **Expand group** shows the exact operations and wires. **Collapse group** restores the group without changing the program.

Rules that may hide operations, grouped:

1. **Swizzle and mask folding.** A move or swizzle that only selects lanes becomes a lane label on the wire (`.rgb`, `.a`). Each sample keeps its own coordinate and resource swizzle. Example: `c83353e0_3_0_0_0.ps.txt:16-20`, the second sample reads `t2.y` through `yxzw`. The wire is labeled `Specular.g`, not `Specular`.
2. **Constant buffer reads.** `cb1[0].xyz` with a resolved binding becomes the input node `DiffuseDarkening.rgb`. Unresolved reads stay as register nodes.
3. **Normalize.** `dp3`, `rsq`, `mul` become one **Normalize** node only when the dot inputs and the final vector match component by component and the reciprocal square root broadcasts unchanged (`56576ebb_3_1_0_0.ps.txt:34-36`).
4. **Output packing.** A known deferred family packing, for example `sqrt` into `o1.xyz`, folds into the pass output named by the family. If the family is uncertain the output shows as `o1` with its raw operations.
5. **Multiply and multiply-add.** Kept as nodes. A `mad` that reuses an untouched lane (`56576ebb_3_1_0_0.ps.txt:24-26`) shows the lane source on each input wire.

Keep negation, absolute value and saturation visible on the pin (`-`, `abs`, `sat`). Keep level, bias, gradients and comparison explicit on sample nodes. A branch exposes its condition and both paths. An indexed read exposes its index, offset and range. Expansion must reach every operation.

For a large program, slice backwards from the meaningful surface outputs. Include shared dependencies once. Collapse recognized groups, then lay out columns by dependency order with output at the right. Route shared values through labeled reroutes and preserve authored positions. If the result still needs more room, use named subgraphs by output. Show all boundary pins. Never truncate a dependency and pretend its value is a constant.

Other recognition rules for the first implementation:

| Display | Required evidence | Preserve when expanded |
| --- | --- | --- |
| Tinted texture | One sample multiplied by a color with compatible lanes | Channel selection, color space and alpha path |
| Linear interpolation | Matched A, B and factor in the captured operation order | Exact subtraction, multiplication and add or fused operation |
| Unpack normal | Confirmed normal encoding, scale, bias and reconstruction | Component order, sign, clamp and normalization |
| Fresnel | Normal and view direction confirmed, facing term and power matched | Every dot, clamp, exponent and bias |
| Panner | Coordinates plus a time-scaled speed with identified time source | Units, coordinate set, scale and offset |

Match by data flow and binding evidence, never by instruction adjacency alone. If an intermediate has another consumer, expose an extra output or leave it visible. Store each original operation, operand modifiers, precision, output lanes and source range. A display group can be opened and closed without regenerating code. Reuse the same nodes in the palette, but author new code only for nodes with a defined lowering. Do not reassociate floating point operations or discard a saturate for readability.

If recovery or verification fails, show **Shader reconstruction failed** with the pass, stage, blocking operation or binding and a link to the diagnostic. Keep the original or last verified preview. Disable semantic edits in the graph and Details together. Never offer a partially editable graph or a parameter-only mode.

### Variants and passes

- **Variant** lists `path #pool - render mode - skinning - instancing` in the current GameInspection view. In the editor it lists only variants of the current slot.
- Start on one surface graph. Details lists affected passes and variants for the selected input. Open a pass in place and use the breadcrumb to return. Editing a shared cutout updates each verified use once. If shadows apply a different threshold, expose that difference and keep the two thresholds independent.
- Resolve the complete set from the confirmed binding and scope. Matching pixel bytecode alone is insufficient. Show why a variant is outside scope. If any required variant fails, publish none of the change.
- **Pass** shows each pass of the draw with `overridden` or `suppressed` marks. A color-only edit leaves depth and shadow passes unchanged. An edit to alpha cutoff marks depth and shadow passes `Needs rebuild` and they rebuild with the same edit.
- A pass input the target pass cannot bind is listed under **Not available in this pass** with its reason **Existing** in the authored material editor.

### Switching without flicker

Switching variant, pass, stage, preview model or maximize keeps the current graph on screen until the new one is ready. The new graph replaces it in one frame. The viewport keeps the old view transform when node ids match, else frames the outputs. Saved positions win over automatic layout. The preview keeps the previous program running until the replacement compiled and bound. A failed compile leaves the old program and shows **Last working preview shown**.

For a new resource layout, build the declaration, textures, samplers, constants, render states, required passes and shader objects as one candidate. Validate all bindings against the actual mesh. Swap the complete binding set at a renderer-safe boundary. Retire old resources only after in-flight draws are finished. A newer draft supersedes a pending result. An unsupported change must name its missing capability and preserve the object, selection and last working appearance. No superbundle remount or entity respawn as a side effect of a graph click. This is a target behavior, not a claim that every binding change works today.

### Optional code

A **Custom** node holds a function body with explicit inputs **Existing** (palette from `MapEditor/WebUI/src/script/modules/MaterialPalette.json`, 47 operations, unavailable ones listed disabled with reason). Common material tasks must be possible with built-in nodes. Keep custom code opt-in. A painted material uses Sample, mask, Lerp and tint nodes. Compile errors from a preview or build are attached to the node and pin **Existing** (`{error:{code,slot,node,pin,message}}`).

### Blueprint tab (EBX editor)

`BlueprintEditor.vue` shows one schematic at a time in one display, after the FrostEd schematics editor. The items marked **Planned** are not built.

- A schematic is one asset: a prefab or object blueprint, a layer, a subworld or the level. It shows the objects of that asset and every wire that touches them. A layer stores no wires, so they come from the level or subworld that references it, and edits go there.
- The breadcrumb leads from the level through its subworld, layer and prefabs to the shown asset. Click a name to open it. The arrows step back and forward through the opened schematics. The tab has the name of the schematic it shows.
- The graph draws the wired objects and the logic entities, which have no place in the world. Other objects wait in the list on the left. Selecting one draws it until the selection changes. Drag it into the graph to keep it there, or right-click empty space and search for it. The list groups the objects by what they are and nests each part below the object that owns it, such as a rigid body below its physics. Owned parts have no wires in the game data, so the graph does not join them. The first edit of a wire keeps all node positions, so a new wire moves nothing and a node stays when its last wire goes. **Arrange** drops the kept positions and returns the unwired objects to the list.
- While the tab is visible, a click in the Outliner shows that object in it. A layer or subworld opens as its own schematic. Any other object is selected as a node in the schematic that holds it. A click in the viewport does not move the graph.
- The graph of the level also holds the objects that the author placed in it. A right-click on empty space adds a logic object, such as a Delay. Del removes an added object with its wires, and Ctrl+D copies the selected added and placed objects with the wires between them. The level's own objects cannot be removed or copied there. The server keeps added objects next to the wires of the level (`LevelConnections.lua`), and `BuildLevel.lua` writes them into the build. They run only in Test Build and in the built mod. A mod loads a placed object together with the game mode when only the game mode has what the object is made of, such as a vehicle. An object of the level whose changes need the game mode loads with it in the same way. The build then refuses a connection of the level to this object and names it. The other placed objects stay with the level. [New maps](../new-map.md#logic-between-objects) has an example.
- A node has a head with the type, the object's own name, the first values of its type and the letters C and S for its realm. The head is orange for a referenced blueprint, red for an object placed in the world and grey for logic. Inputs are on the left, outputs on the right, in the order links, events, properties. A pin without a wire is hollow.
- Event wires are white, property wires green and link wires blue. The blue pin on the head is the object itself, where links to the whole object end. Numbers on the wires of one output give the order in which it fires.
- Each input and output of the asset itself is a node of its own, next to the logic that uses it. A wire to an object in another layer ends in a small tag with the name of the object and pin. **Open**, Enter or a double-click goes to that object.
- The shipped data has no list of the pins that an entity type supports. The generated file `WebUI/src/data/entityPins.json` has the pins that the game uses. **Add pin** in Details adds any other.
- A new event wire runs on the client and the server. Change its route in Details.
- Details shows the selected object in collapsible sections: **Transform**, the fields of its own type, the fields of its base types, **Advanced** and **Connections**. Advanced starts closed and holds the values that the game's own tools write, the partition and the instance guid. In a plain browser the declaring types are unknown, so all fields are in **Properties**. The search box filters fields and connections.
- An underlined name has a short explanation. Hover it in Details, or hover a value in a node. The texts are in `WebUI/src/script/modules/PropertyHelp.ts`, by declaring type and field. A subclass takes the text of the class that declares the field.
- **Connections** lists each wire of the object with the object and pin at the other end. Click the row to select the wire, or the name at the other end to go to that object. **Add pin** is on the section head.
- Values that cannot change are shown as text. References and arrays still open. In a level graph, the entities of a layer take field edits in the game. The server keeps them with the gameplay edits as drafts, and they run after a build. Transforms, placed objects, components and the data behind a reference stay read-only there. Open a placed prefab to edit its fields for that placement.

The material editor and the Blueprint editor share the panel. The Blueprint tab opens from **Open blueprint** in Details on any selected object.

**Planned**

- Highlight the selected component in the viewport (bounds outline).
- Normal level picking stays as it is. While the Blueprint tab has focus, a viewport click selects the component only when the hit resolves it. Otherwise retain the parent and show candidate parts. The same collision part can represent several health states. A click outside it does nothing in the tab. The level selection does not change from inside the tab.
- Details shows the EBX instance through the existing `Inspector/EBXComponents` property editors. Use the existing override commands (`ApplyBlueprintOverridesCommand.ts`). **Scope** shows the affected instance or definition for that property. Keep a prefab member edit local. **Apply to Prefab** lists the enclosing definitions and affected occurrences. A wire edit identifies the owner of the connection.
- In **Details → Events**, choose an output such as **Destroyed** on the selected wall. Choose **Pick target**, click the light in the viewport and select **Disable** from its compatible inputs. Keep the wall selected during picking. Escape cancels without adding a connection.
- The Events row and the graph wire edit the same `EventConnection`. Creating, changing, deleting or undoing a connection updates both views immediately. Use the same scope and [prefab boundary rules](prefabs.md#connections-that-must-survive-a-copy) in both views.
- Use the blueprint graph exclusively for multi-step logic. For example, to open a door when a player enters a volume after both generators have been destroyed, track each generator’s state and check both states on entry using native logic nodes. **Details → Events** shows direct connections only. Follow a connection into the graph to edit the logic.

#### Live debugging

Enable **Live Debug** for a running game. Otherwise disable it and show **Needs game**. Observation is read-only. Property pins show the current value and time of the last change. When an event fires, animate the wire and flash its count (`fired 3`) for one second. **Event History** lists the time, event, source and target placements. Select an entry to reveal the corresponding connection.

Enable **Trigger Event** on supported inputs only in isolated tests and **Shared Play**. During regular editing or individual Play on the shared server, disable it and show **Requires an isolated test or Shared Play**. Show the target placement and event before firing. In Shared Play, make clear that everyone shares the result. Triggering an event creates no project edit.

Offer **Break on Event**, **Step** and **Continue** only in an isolated test. Step follows the next event dispatch. In a shared session, keep observation available and explain why pausing is unavailable. A participant entering Play alone on the shared server does not establish isolation.

### Incomplete data and errors

| Condition | Behavior |
| --- | --- |
| Plain browser, no game | **Open graph** uses the project graph or the named surface. Preview shows `Not in game`. Live debug disabled. |
| Slot names no shader | Row shows `No shader name`, **Open graph** uses capture only. If capture fails, the editor shows `No program found for this slot`. |
| Capture `pending` | Graph area shows `Waiting for draw`. Previous graph stays. |
| Capture `missing`, `stale` | Editor keeps the graph, marks it `Selection changed`, offers **Reopen**. |
| Capture `unsupported`, `unavailable` | Show a named match for inspection only until the target is confirmed. |
| Incomplete program, binding or failed round trip | Show the failing stage and instructions in Details. Keep the active program. Disable shader editing across both views. |
| Save conflict (HTTP 409) | Keeps local edits, shows `Changed by another user`, offers **Compare**, **Reload** and **Save As**. |
| Compile error | Error badge on node and pin, previous program stays live. |
| Another editor holds the lock | Show their name. Keep this asset available for inspection and other unlocked assets editable. |

### Acceptance steps

1. In game, select a lamp, click the first material row. The graph is visible in at most 2 clicks and no shader list appears. Measure: request log shows one capture request and zero compile requests.
2. Pan, zoom, move 5 nodes, expand and collapse a group, add an alias, close and reopen. Compiler request count is 0. Positions and alias return.
3. Change a shared tint value. The scope prompt appears once with counts. Pick `This placement only`. A second placement of the same model is unchanged in the viewport.
4. Switch variant and pass 10 times. No blank graph frame in a recording at 60 frames per second.
5. Connect a float4 into a float2 input. Connection refused with the reason at the target.
6. Break a Custom node. Error badge on that node, preview shows the previous program.
7. **Revert**. Level matches a screenshot taken before step 3.
8. Blueprint tab: click 3 components in the tree. Graph selection, Details and viewport outline match each time. A level click outside the blueprint does not change the level selection.
9. Repeat steps 1, 2 and 5 in Gameface.
10. Change a local property with one target. Verify Details shows that target without a prompt. Edit a shared cutoff and check the listed passes. A separate shadow threshold must retain its value.
11. Open a shader with a missing stage or binding. Verify that neither the graph nor Details offers shader edits. Restore the missing data and verify the whole shader before enabling edits.

### Design choices

| Question | Options | Proposed choice |
| --- | --- | --- |
| What is shared? | Separate canvases, a universal graph data model, or one canvas with domain-owned edits | Share interaction and drawing. Domain editors retain their native rules and persistent representations. |
| How does recovery work? | Parse decompiled text, translate instructions directly, or provide parameter overrides alone | Translate instructions to the same typed operations used for new shaders. Keep parameter editing available when a program is opaque. |
| How much detail opens by default? | Full instruction graph, parameter list, or expandable recognized groups | Open the groups. Preserve exact underlying operations, original bindings and the raw pass output where needed. |
| Who generates source? | Generate in WebUI, translate separately in multiple tools, or use one Rime implementation | Rime compiles portable typed operations. MapEditor retains visual layout and local editing. This adds a command round trip for authoritative compilation. |
| How should animation appear live? | Predict in the browser, show only a clip clock, or inspect actual runtime controllers | Inspect the evaluated controllers. Show timing alone when observation is incomplete and never guess a transition. |

### Source paths

- `MapEditor/WebUI/src/script/components/EditorComponents/GraphEditor.vue`, `AssetWorkbench.vue`, `AssetMaterialGraph.vue`, `AssetAnimationGraph.vue`, `BlueprintEditor.vue`, `GameInspection.vue`, `Inspector/MaterialInspector.vue`, `Inspector/EBXComponents/`
- `MapEditor/WebUI/src/script/modules/AssetGraph.ts`, `Graph.ts`, `MaterialPalette.json`, `LiveInspection.ts`, `BlueprintManager.ts`
- `MapEditor/WebUI/src/script/commands/ApplyBlueprintOverridesCommand.ts`
- Shader runtime and shader database (Rime `docs/formats/shader-database.md`)

### Open checks

Confirm primitive mesh compatibility, scope counts, simultaneous offscreen preview and draw inspection, Blueprint component selection and live event debugging in the engine. Verify full recovery for each linked stage. A shader that fails the check is available for diagnostics only.
