# Terrain editing

The editor has a Terrain mode. Open it with the mountain button in the toolbar, or press T.
It paints the level's heightfield through VU's
[TerrainEditing](https://docs.veniceunleashed.net/vext/ref/shared/library/terrainediting/) library.

## Using it

- **Brush:** a ring that lies flat in the horizontal plane under the cursor. It also shows:
  - an inner ring where the strength is half,
  - a centre cross,
  - an arrow for the strength and its sign,
  - plumb lines down to the ground.

  The brush is on the ground under the cursor, also when an object is in front of it. In game, the
  client Lua draws it with `DebugRenderer`, because Gameface has no canvas. In the standalone build it
  is a three.js overlay on the terrain mesh.
- **Terrain panel:** a dock tab that opens with Terrain mode. It has:
  - the brush on/off switch, the count of strokes, and a warning when an edit cannot take
    effect (see the engine limit below);
  - **Sculpt:** Raise, Lower, Flatten and Smooth, with radius (2.5 to 200 m, default 12) and strength
    (0.05 to 50 m/s, default 2), each with a slider and a number field. Flatten goes to the height under
    the first press, or to an elevation typed in metres;
  - **Visual Layers:** the terrain's native layers as Rime reads them, with the area that each covers and its
    scatter meshes, and **Paint selected layer**. Its strength is in percent, and at 100 % the centre of the
    brush is covered in a fifth of a second. Shift erases coverage;
  - **Layer Textures:** the textures that the selected layer repeats, and the metres that one repeat covers. Normals and
    masks are under **More textures**. A new size shows at once for everybody and is one undo step. Layers that
    show a texture with one size change together, and the panel names them. Click a texture to show another one that the
    level loads, a ground texture of another map, or your own PNG or DDS file from `Admin/Authoring/images` on the
    server. It changes at all sizes and in all layers that show it. Some shaders of the game read only the brightness
    of a texture, for example those of the asphalt, so a picture does not bring its colors there.
    The layer **Sand** of a new map shows Sand 02 only in some places, which a mask of the game chooses. A new
    texture for it shows in the same places.
    **Open shader** opens a ground surface with the texture in the shader editor, for all other changes;
  - **Color:** a color for the color map of the terrain and **Paint color**. The game multiplies the ground with
    the color map. Gray (`#808080`) leaves it as it is. Shift erases painted color. A terrain
    without a color map cannot be painted;
  - **Physical Materials:** the physical materials of the terrain by name, with the background marked, and
    **Paint selected material**;
  - **Heightmap:** **Export** writes a raw 16-bit `.r16` with a `.json` sidecar. **Import** takes a file name
    in the server's `Admin/Authoring/terrain/`, previews its size, height range, changed samples, coverage
    and out-of-range samples, then applies it;
  - **Strokes:** every stroke of the project, the newest first, with its brush radius. A click selects a stroke
    and draws a white outline around it in the level. **Delete** in its row, or the Delete key, takes it out.

  Layer strokes change the ground, its grass and its scattered meshes at once. Color strokes change the ground at
  once, with the detail of the terrain's color map. Material strokes change footsteps, bullet impacts and craters
  at once. Heightmap strokes apply only when the project is built. When the loaded terrain does not support one,
  the panel shows Rime's reason.

  A material does not change the look of the ground. While you paint materials, an outline shows each material
  stroke in the color that its material has in the panel. The newest stroke counts where strokes overlap.

  A higher layer covers a lower one, in any order of the strokes. A map of the game shows a layer only where its
  terrain has a shader that draws the layer together with the layers that are there. Where it has none, the brush
  is red and the panel says so. A build leaves out the same places and warns about them.

  The brush is off while a Test Build runs, because the server takes no edits then.
- **Keys:**

  | Key | Action |
  |---|---|
  | LMB | Paint |
  | Shift | Invert the op (Raise and Lower swap) |
  | `[` `]` | Brush size |
  | Shift + `[` `]` | Strength |
  | 1 to 4 | Op |
  | Delete | Delete the stroke that is selected in the panel |
  | Esc | Leave terrain mode |
  | Ctrl+Z, Ctrl+Shift+Z | Undo and redo, as everywhere else |

- **Strokes:** one stroke runs from press to release and becomes one command,
  `ApplyTerrainStrokeCommand`. It appears in History as "Terrain Raise", "Terrain Layer Paint", "Terrain Heightmap Import"
  and so on. Undo is `RevertTerrainStrokeCommand`. The delete of a stroke is the same command the other way round:
  its undo applies the stroke again, in front of the stroke `before`, so that it gets its old place in the order.
  A drag that reaches 150 dabs is sent, and painting carries on in a new stroke.

## How it works

| Part | Where |
|---|---|
| Brush, preview and stroke capture | `WebUI/src/script/modules/TerrainBrush.ts`, `ext/Client/TerrainBrush.lua` |
| Terrain panel | `WebUI/src/script/components/EditorComponents/TerrainDocument.vue` |
| Commands | `WebUI/src/script/commands/TerrainStrokeCommand.ts`, `ext/Shared/Modules/CommandActions.lua` |
| The realm's edit layer | `ext/Shared/Modules/TerrainEdits.lua` |
| Persistence, late join, project load | `ext/Server/TerrainEditManager.lua` |
| Native layers, heightmap export, preview and import (Rime inspections) | `ext/Server/TerrainServer.lua` |
| Layer textures | `WebUI/src/script/modules/LayerTextures.ts`, `ext/Server/TerrainServer.lua`, `ext/Server/ShaderEditServer.lua` |
| Strokes in Rime's form for the build | `ext/Server/TerrainBuild.lua` |
| Test verbs | `ext/Server/DevHarness.lua` (`mapeditor.terrain ...`) |

- **A height stroke is a list of dabs** `(x, z, radius, delta)`, quantised and stored as text, for
  example `10.25,-3.50,12.00,0.125;14.00,-3.50,12.00,0.050`. A new dab starts when the cursor has moved a
  quarter radius. The op decides the deltas:
  - Raise and Lower use the strength and the brush time.
  - Flatten also stores a height in each dab: the one under the stroke's first dab, or the typed elevation.
    The ground inside the circle moves toward it by at most the delta and never past it.
  - Smooth moves toward the average height around the dab.

  Smooth samples the terrain at the moment the stroke is painted, and the resulting deltas
  are what gets stored. That way a replay gives the same result.
  A layer stroke also stores the native layer index, a material stroke the material grid index, and a
  heightmap stroke only the stored file name.
- **The command path:**
  1. The command goes through the normal transaction path. The server applies it, and so does every
     client.
  2. TerrainEditing is not replicated between realms, so each realm makes its own engine calls.
  3. Each realm keeps the engine ids of a stroke's dabs. Undo is `RevertEdit` on those ids, which
     restores the exact prior heights. That was measured on both realms: 72.001068 before, during and
     after an undo.
- **While painting,** the painting client previews its own dabs locally, so the brush responds at
  frame rate. When the command comes back, the client adopts the previewed dabs instead of applying
  them a second time.
- **Persistence:**
  - Strokes are saved per project in SQLite, in `project_terrain_edits`.
  - They are exported and imported with the project JSON as `terrainEdits`, a key that is present
    only when the project has strokes.
  - Projects without terrain edits load and save exactly as before.
- For a playable build, `TerrainBuild.Prepare` supplies ordered strokes and stored heightmap names.
  Rime applies the strokes to the decoded terrain in `build_level_bundle`. Manual exports are independent.
  `ProjectLevel` loads `<superbundle>_terrain` before the level bundle because the engine keeps the first
  resource of a name.
  `TerrainMaskPainter` of Rime writes paint strokes into the mask tree by the rule of the engine class with the
  same name, so a build looks like the live ground.
  The ground of a [new map](new-map.md) starts with layer 0 everywhere. There a paint stroke can add any other
  layer, and `TerrainServer` leaves layer 0 out of the panel.
- **Late join:** the server sends a joining client the whole layer. The client re-sends it to its
  WebUI when the WebUI boots, because the WebUI boots lazily.

## Later levels of one process

In a newer VU, terrain edits work on every level that a process loads. Measured on MP_007 with a server and one
client that stayed connected: the probe of the editor finds the edits live on level 1, on level 2
(`mapList.restartRound`) and on level 3 (`mapList.runNextRound`), on both.

A newer VU empties the list of edits after `Level:Destroy`. The strokes of a project that reloads its level
are applied again at the next `Level:LoadResources`, before the terrain exists.

On the dedicated server a ray of `RaycastManager` sees every edit that a script made before it. Without a ray the
heights change at the end of the update. A client changes its heights in the next frame.

**VU build 21097 changes the terrain only on the first level that a game process loads.** This holds for the
server and for every client of that build. The rest of this section is about it. After any later level load (a round restart, a map change, a project load
that reloads the level), `ApplyHeightEdit` still returns ids and `RevertEdit` / `RevertAll` still return
`true`, but the terrain does not change, for the rest of that process. The official docs (build 20939)
do not mention this; they only say edits survive a level load.

Measured on a dedicated server (build 21097, MP_001), each against the same probe on the first level, where a
+3 m edit reads 79.64 -> 82.64 in the same frame:

| Experiment | Level 2 (or later) |
|---|---|
| Round restart with no edit alive and no `RevertAll` at `Level:Destroy` | dead: 79.64 -> 79.64 |
| Same, with NO TerrainEditing call at all before it (no probe, no `RevertAll` at start) | dead |
| A different map (MP_003) as the fourth level | dead |
| An edit made on level 2, read on level 3 | absent |
| An edit applied during level 3's `Level:LoadResources`, before its terrain exists | absent |
| An edit alive when level 1 was destroyed | present on level 2 and level 3; `RevertAll` cannot remove it |
| An edit alive when level 1 was destroyed, `RevertAll` in that `Level:Destroy` (the default before) | gone on level 2 |
| An edit applied during level 2's `Level:LoadResources` (the first transition) | absent on level 2 |

So nothing MapEditor does causes it, and nothing a mod can call undoes it: the only way back is a new
process. The edits alive when the first level is destroyed are carried into every later level and are
then **frozen** there.

**`RevertAll` in `Level:Destroy` is not safe, so the editor does not call it.** With edits alive, the client
(and sometimes the server) died 5-17 s into the load of the next level: a read fault in `lua.dll` while VU unloads
the mods, without a log line or a minidump. Tested from XP1_002 to XP1_001 under RealityMod, one change at a time:
without strokes and with strokes but no `RevertAll` the load works, with both it dies. The edits of a running
probe and of a brush preview are forgotten without a revert for the same reason. The strokes did not show on
XP1_001. A restart of the same map on build 21097 keeps them frozen, as in the table.

### How the editor handles it

The editor does not look at the version. It measures each level, so in a newer VU nothing of this section happens.

- **Each realm probes** shortly after each level load: a 1 m test dab at open terrain, measured and
  reverted in the same frame. The server sends its result to every client (`MapEditor:TerrainServerStatus`).
- **A frozen realm keeps its layer equal to what its engine has.** The server refuses strokes and undos
  it cannot apply instead of recording edits that do not exist, so what it sends a late joiner and what
  every client shows is the terrain the server's physics (soldiers, vehicles, bullets, bots) collides
  with. A frozen client keeps counting the server's commands but cannot show them.
- **Painting is off on a frozen realm,** and the terrain toolbar says why and what to do:
  - the server is frozen: every player's toolbar offers *Load this project at the next server start*;
  - only this client is frozen: restart the game and rejoin. The server and the other players are fine.
- **A project loads without a level reload when it can,** so nobody's terrain freezes: same map and mode,
  nothing edited on the level yet (no command run, no blueprint layer, vehicle parts or terrain strokes),
  every bundle it needs mounted, and no vehicle parts in the project. That is the case right after a
  server start. Otherwise it reloads the level, as before.
- **A project load that reloads the level carries its terrain** while the server is still live: its
  strokes become the layer before the round restarts, on the server and every client, and the engine
  re-applies them to the new level. After that, the server is frozen.
- **A project loaded on a frozen server** keeps its strokes as the project's layer: they are not shown
  (the server does not have them), they are saved and exported with the project, and the toolbar says so.
- **Load at the next server start** (`ProjectManager:ArmBootProject`, the toolbar button, or
  `mapeditor.boot <id>` over RCON) arms a project for one server start. That start loads the project with
  its first level, the only level on which its terrain can be applied and edited again. It is one-shot:
  a project that fails to load cannot take every later start down with it.

### What a player has to do

| Situation | Terrain editing |
|---|---|
| Fresh server, fresh game, load a project, edit | works for everyone (the project loads in place) |
| A project load or round restart reloaded the level | frozen on the server and on every game that was in. Arm the project, restart the server, players restart their game and rejoin |
| A player joins a live server with a freshly started game | works for them |
| A player who stayed through a reload | frozen for that player only until they restart their game |

VU has no RCON command that restarts the server process, so the editor cannot restart it itself: that
is the host's restart (a hosting panel, `systemctl restart`, `./dev docker reload --restart` in
vu-devenv).

## Open design

Nothing in this section exists in the editor yet. It is the design for the rest of the terrain workspace,
with what has been found about the native data. The native terrain data and how Rime rebuilds it are in
Rime `docs/formats/terrain.md`.

### Sample

Add **Sample** beside the other tools. **Sample** picks a point without painting. Keep the result in Details until the next sample or dismissal. Show the elevation and local sample spacing, contributing visual layers with mask values and swatches, color where available, physical material, crater depth and associated scatter rules. Show mask values as coverage, since the shader can change their contribution to the final pixel. Distinguish rules associated with a layer from a confirmed mesh instance at the cursor. Identify missing or coarser data explicitly.

Select a sampled layer to open Paint on that layer, a scatter rule to open Scatter, or the ground material to open Physical Materials. Keep the camera and sampled point fixed. Provide the same direct access to elevation, color and crater depth. Put native indices, tile bounds, combinations and resource diagnostics in Advanced. Sampling and tool changes create no edit or lock.

### Adjustable falloff

The brush uses a fixed radial falloff, the engine's 1 - smoothstep. Adjustable falloff needs matching
evaluation in preview and native regeneration. Compare the center and edge of the brush across tile
boundaries.

### Creating terrain layers

In the layer list, **Duplicate Layer** starts with the selected layer’s settings. **Add Layer** opens the Content Browser filtered to compatible terrain materials. **New Terrain Material** opens the [shader graph](workspace/materials.md#complete-reconstruction) and returns the saved material to the new layer. Show the resulting material, blend settings and scattering rules together before painting.

Keep the terrain material reusable through bundles. Each level owns its layer index, painted coverage and local assignments. A new layer starts with an empty mask so adding it cannot change the whole level. When duplicating, offer **Copy coverage** explicitly. Show which references remain shared. Use **Make Independent** before changing a shared material for just this layer.

**Automatic shader combinations** are a design requirement. When a stroke changes which layers overlap, find the affected tiles and detail levels. Check the existing ordered combinations first. Reuse a matching method only if its shader and bindings cover the intended inputs. Generate missing texture, direct draw and scatter methods as needed. Check that the existing renderer selects the intended entry for both new and previously supported overlaps. Avoid generating combinations that never occur.

Keep the proposed stroke visible as a draft while compiling. Publish its masks and shader resources together. If compilation fails, preserve the previous working surface and identify the conflicting layers and location. Keep the stroke available for correction or cancellation. Include paired physical edits in the same operation.

Rime can replace shader references on existing draws. Creating a new combination requires a writer for the nested draw and scatter methods, a matching shader for each path and a check of the selection order. The following procedure applies to an existing level.

1. Enumerate requests before and after the edit. For direct drawing follow `getOverlappingMaskSubtiles` in the terrain build job, including the mask level offset, coverage bits and sorted layer indices. Select the method at the patch level. For texture and scatter generation follow `TerrainTextureGenerator::drawTerrainLayers` and its subdivision of the target into draw cells. A draw can need both layers even if their painted pixels never coincide.
2. Run the engine’s first matching combination lookup for every request. Include each method’s level interval, including the exclusive end for scatter. Check every mask index in order for exact membership. Both native binding loops advance to the first index at least as large as the requested one. A missing index can bind the next mask or go past the list. An extra layer in a matching combination is safe only when the selected method can run with the actual inputs.
3. Check limits at their point of use. The direct job collects at most 16 distinct subtiles. Each direct method or texture generation pass has eight mask transforms and binds one mask atlas. `VisualTerrain::drawPatch` binds mask atlas zero even though the direct job records an atlas index. Require direct inputs there. For texture generation, all masks in a pass must use the atlas selected by the last mask. Account for all per-stage bindings in the DirectX dispatcher, including its caches of 16 samplers and 32 resources. These limits do not set a maximum layer count for the level.
4. Reuse an existing compatible method first. Otherwise derive the missing passes from a verified solution for that render path. Preserve the stage interfaces, blend order, target formats, state and output packing. Rebuild the layer bindings and expressions through the shader writer. A mesh color pass cannot supply the terrain outputs. For example, Bazaar solution 3282 samples `t8` through `cb1[4]` to `cb1[7]`, scales the third sample by 0.3 and distributes remaining weight in reverse order. Preserve this arithmetic when changing a layer reference.
5. Insert a more specific entry before a broader entry if necessary. Replay lookup on unaffected subsets too. A lower direct start level changes the global minimum. Compare selected methods, bindings and results outside the stroke. If any request fails, report the path, cell, level and layer set. Keep the edit as a draft.

First prove the writer by remapping a masked layer to a new index on a copy of the Bazaar area with identical inputs. Compare the selected passes and pixels. Then change one material and cross an existing layer boundary. Check near and far detail, transitions, scatter, shadows and a fresh load. Neither new combination generation nor this runtime comparison has been demonstrated.

### Scattering

Select a visual layer and open **Scatter**. List its scatter rules with mesh previews. Select a rule to inspect its mesh and variation, density, scale, orientation, randomness, mask thresholds and distance settings. Preview the distribution on the actual terrain. **Save as Preset** stores reusable rules and mesh references. Painted coverage stays with the level.

Use **Increase**, **Reduce** or **Exclude** to adjust the selected rule locally. **Reset** clears the painted adjustment under the brush and restores the procedural result. Keep the underlying visual layer and physical surface unchanged. For example, exclude bushes from a clearing without removing the grass that uses the same layer. The density overlay shows the selected rule’s effective distribution and marks excluded areas. Undo a completed stroke as one change.

**How rules share masks.** `MeshScatteringTree::getMeshScatteringJobData` maps each position in `outputLayerOrder` to a mask index. The byte at that position selects a terrain layer. Every eligible type on that layer receives the same mask index. Repeating the byte repeats the eligible types. All draw cells writing one target must agree on the output order because they write the same order pointer.

buildCellPart reads the mask from texture `index >> 2` at byte `index % 4`. The same byte in texture `(index >> 2) + 2` supplies scale. The four textures provide eight pairs. Verify component order against mapped bytes. The rule thresholds convert the mask to a weight. The code compares `(random >> 23) & 0xF0` with the integer part of `weight * 255`. It also uses the weight in scale. Lowering a shared mask can shrink surviving plants and affect several rules.

**Native experiment.** On a copy of Caspian, find two simultaneous types with spare output and placement capacity. Move the last type to an appended layer used only for scattering. Place its new mask and scale immediately after the source in every applicable output order. Duplicate both values in the shader. Require identical positions, scales and seeds before painting. Then sample the painted world-space adjustment for the copied output only. Verify that zero suppresses this rule and the surface draws are unchanged. This depends on the scatter shader inputs and on the extra layer working without a painted surface subtile. Both need a game check.

**General case.** If the split changes placement, lacks capacity or changes scale, the game's terrain data cannot express this and the rule is marked unsupported. **Increase** can admit more existing candidates up to the grid limit. Show that limit in the density preview.

Check the limit of 20 parts per cell and the per-layer allocation estimate. Each part can emit up to 4,096 instances or the capacity left in the shared buffer, whichever is smaller. A layer split can lower the estimate while total demand stays the same. Even with stable seeds, filling the buffer can displace other types. Compare neighboring rules by transform after a clearing, undo, streaming and a fresh load. Reject a result that silently drops other types.

### Pairing physical materials with visual layers

The panel paints visual layers and physical materials separately. Pairing is open: in Paint, let the artist assign a physical material to the selected visual layer. Store the pairing in the project. Choosing or changing it leaves existing terrain untouched. Without a pairing, **Paint physical material** is disabled and offers **Choose material**.

When **Paint physical material** is on, show **Coverage threshold**. Preview the affected physical cells in the viewport. For each physical sample touched by the stroke, sample the selected visual mask at the same world location after painting. Assign the paired material only where coverage increased and reached or exceeded the threshold. This uses the painted mask value, independent of the brush strength or final shaded color. A soft grass edge below the threshold keeps its previous physical surface.

Erasing a visual mask leaves the physical material in place because the underlying surface may be ambiguous. Use independent painting to replace it. A paired stroke records both changes as one undoable operation. Undo restores the previous physical samples even if the pairing changes later. Build the saved physical grid directly.

The **Physical Materials** overlay colors the terrain by its resolved ground material. Include a legend and show the name at the cursor. Distinguish unresolved samples from a confirmed background material. Show the pending brush footprint separately from the current values.

### Terrain color

In **Color**, offer a color swatch, eyedropper, radius, strength and falloff. **Show color map** isolates the raster from lighting, textures and other shading. Sample the stored color at the cursor. Switch back to the shaded view to judge the result. Leave layer masks, physical materials and destruction depth unchanged.

**Export Color Map** writes an image with the terrain’s orientation and coverage. **Import Color Map** previews its alignment and flags any resampling or color conversion before applying. Preserve the native tile borders and format when building. Check the decoded result after compression.

If the level has no color tree, show **Create Color Map**. Start from the engine’s neutral fallback so creation alone preserves the appearance. Verify that the active terrain shaders consume the map and that the writer can generate its native tree and streamed tiles. If either check fails, explain the missing support. Opening Color never creates data.

### Terrain destruction

In **Destruction**, paint values from 0 to 15. Label the ends **No lowering** and **Full effect**. Show a continuous overlay with a legend and the exact stored value under the cursor. Quantize painted values to the native range. Painting a physical material leaves this raster unchanged.

Choose **Simulate impact**, select existing ammunition or an explosive and pick an impact point. Use the engine’s terrain damage calculation with the current painted values. Show the resulting crater and let the author inspect its depth. **Reset simulation** restores the pre-impact terrain and collision while retaining all brush edits. Keep simulated damage out of project history and native builds. Verify that testing cannot affect other editors’ live terrain before enabling simulation in a shared session.

### Terrain lock

Apply the [project locking rules](workspace/projects.md#editing-locks) to the whole terrain. On the first change the server acquires the terrain lock. It covers every region and tool, including heightmap and color imports, layer changes and terrain undo or redo. Switching brushes keeps the lock. Leaving Terrain or choosing **Release Lock** releases it.

Other editors can sample, inspect and view overlays without taking the lock. Show the current editor’s name and leave unrelated objects editable. If ownership changes during a gesture, discard its uncommitted preview. Recheck the revision and ownership before applying an import or reversing an operation.

### Live preview of the other channels

The Terrain mode brush and VU's TerrainEditing expose live height and layer changes. Additional live paint channels need a verified way to reload terrain tiles at runtime. Setting the terrain loader's reload flag alone does not do it. Decide which tools must preview continuously after testing tile invalidation, shader refresh and synchronization on a second client.

## Testing

- **In game:** vu-devenv's `contrib/devenv/MapEditor` check has steps for terrain mode and the brush
  on the ground, a stroke, exact undo and redo, and the terrain re-applied after the project reload.
  Run them with `./dev docker check mapeditor --only terrain`.
- **Standalone:** `contrib/devenv/MapEditor/e2e/standalone_terrain_e2e.py` drives a real browser over
  CDP with real input events. It covers loading the editor, the Terrain button, the brush, a stroke
  raising the mesh, Ctrl+Z and Ctrl+Shift+Z, `]` and Esc. Pass `--fixture` to use a synthetic
  heightfield server when Rime cannot mount the game.
