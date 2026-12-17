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

  The brush dims when the cursor is over an object instead of terrain. In game, the client Lua draws
  it with `DebugRenderer`, because Gameface has no canvas. In the standalone build it is a three.js
  overlay on the terrain mesh.
- **Toolbar:**
  - Raise, Lower, Flatten and Smooth.
  - Size and strength, each with a slider and a number field.
  - A count of the strokes on the level.
  - A warning when an edit cannot take effect (see the engine limit below).
- **Keys:**

  | Key | Action |
  |---|---|
  | LMB | Paint |
  | Shift | Invert the op (Raise and Lower swap) |
  | `[` `]` | Brush size |
  | Shift + `[` `]` | Strength |
  | 1 to 4 | Op |
  | Esc | Leave terrain mode |
  | Ctrl+Z, Ctrl+Shift+Z | Undo and redo, as everywhere else |

- **Strokes:** one stroke runs from press to release and becomes one command,
  `ApplyTerrainStrokeCommand`. It appears in History as "Terrain Raise", "Terrain Smooth" and so on.
  Undo is `RevertTerrainStrokeCommand`.

## How it works

| Part | Where |
|---|---|
| Brush, preview and stroke capture | `WebUI/src/script/modules/TerrainBrush.ts`, `ext/Client/TerrainBrush.lua` |
| Toolbar | `WebUI/src/script/components/EditorComponents/TerrainToolbar.vue` |
| Commands | `WebUI/src/script/commands/TerrainStrokeCommand.ts`, `ext/Shared/Modules/CommandActions.lua` |
| The realm's edit layer | `ext/Shared/Modules/TerrainEdits.lua` |
| Persistence, late join, project load | `ext/Server/TerrainEditManager.lua` |
| Test verbs | `ext/Server/DevHarness.lua` (`mapeditor.terrain ...`) |

- **A stroke is a list of dabs** `(x, z, radius, delta)`, quantised and stored as text. The op decides
  the deltas:
  - Raise and Lower use the strength and the brush time.
  - Flatten moves toward the height under the stroke's first dab.
  - Smooth moves toward the average height around the dab.

  Flatten and Smooth sample the terrain at the moment the stroke is painted, and the resulting deltas
  are what gets stored. That way a replay gives the same result.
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
- **Late join:** the server sends a joining client the whole layer. The client re-sends it to its
  WebUI when the WebUI boots, because the WebUI boots lazily.

## The engine limit: first level per process

This was measured with the `mapeditor.terrain live|test|apply|revertall` verbs, over three round
restarts on MP_001, on both server and client.

- **TerrainEditing changes the terrain only on the first level a game process loads.** After any
  later level load, `ApplyHeightEdit`, `RevertEdit` and `RevertAll` keep returning ids and `true`, but
  they change nothing. A later level load means a round restart, a map change, or a project load
  (which restarts the round). This holds for the rest of the process.
- **Edits that exist when the first level is destroyed are applied by the engine to the next level,
  and are then frozen there.** `RevertAll` on level 2 does not remove them. An edit made on level 2
  does not carry to level 3. `RevertAll` *during* level 1's `Level:Destroy` does work.

The editor works within this limit:

- **Loading a project carries its terrain.** Before the round restarts, the server sets the project's
  layer as the live edits, on both realms, and they are not reverted at `Level:Destroy`. The engine
  then carries them into the reloaded level.

  Verified in game:
  1. Paint a stroke, then save the project.
  2. Load the project. The round restarts, and the client drops on the known reload timeout.
  3. Rejoin.
  4. The server reads 82.34 at the stroke's centre, where the terrain was 73.84 before the stroke.
     The rejoined client reads the same 82.34.
- **Each realm probes whether edits are live.** Shortly after each level load it applies a 1 m test
  dab at open terrain, measures it, and reverts it in the same frame. The server broadcasts the result
  to the clients. The toolbar warns when this realm's edits, or the server's, no longer take effect.
  See `evidence/level2-warning.png` in the PR.
- **This means:** terrain edits work from a fresh server start (level 1), and a project load carries
  them once. Painting after a second level load on the same server process needs a server restart.
  A client that joins later is a fresh process, so its own first level is live.

## Testing

- **In game:** vu-devenv's `contrib/devenv/MapEditor` check has steps for terrain mode and the brush
  on the ground, a stroke, exact undo and redo, and the terrain re-applied after the project reload.
  Run them with `./dev docker check mapeditor --only terrain`.
- **Standalone:** `contrib/devenv/MapEditor/e2e/standalone_terrain_e2e.py` drives a real browser over
  CDP with real input events. It covers loading the editor, the Terrain button, the brush, a stroke
  raising the mesh, Ctrl+Z and Ctrl+Shift+Z, `]` and Esc. Pass `--fixture` to use a synthetic
  heightfield server when Rime cannot mount the game.
