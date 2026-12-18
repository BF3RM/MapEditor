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

**TerrainEditing changes the terrain only on the first level a game process loads.** This holds for the
server and for every client. After any later level load (a round restart, a map change, a project load
that reloads the level), `ApplyHeightEdit` still returns ids and `RevertEdit` / `RevertAll` still return
`true`, but the terrain does not change, for the rest of that process. The official docs (build 20939)
do not mention this; they only say edits survive a level load.

Measured on the dev server (build 21097, MP_001), each against the same probe on the first level, where a
+3 m edit reads 79.64 -> 82.64 in the same frame:

| Experiment | Level 2 (or later) |
|---|---|
| Round restart with no edit alive and no `RevertAll` at `Level:Destroy` | dead: 79.64 -> 79.64 |
| Same, with NO TerrainEditing call at all before it (no probe, no `RevertAll` at start) | dead |
| A different map (MP_003) as the fourth level | dead |
| An edit made on level 2, read on level 3 | absent |
| An edit applied during level 3's `Level:LoadResources`, before its terrain exists | absent |
| An edit alive when level 1 was destroyed | present on level 2 and level 3; `RevertAll` cannot remove it |
| An edit alive when level 1 was destroyed, `RevertAll` in that `Level:Destroy` (the old default) | gone on level 2, but see below |
| An edit applied during level 2's `Level:LoadResources` (the first transition) | absent on level 2 |

**`RevertAll` in `Level:Destroy` is not safe, and the editor no longer does it.** With edits alive, it makes
the dying level's heightfield write its saved tile baselines back while the level is torn down; the
client (and sometimes the server) then dies 5-17 s into the next level's load, a read fault in `lua.dll`
while VU unloads the mods, with no log line and no minidump. Bisected on XP1_002 -> XP1_001 under
RealityMod with the generated loader, one variable at a time: no strokes survive, strokes without the
revert survive, strokes with it die. Without it, the edits measured on XP1_002 did not show on XP1_001
at the same spot. What a same-map round restart keeps follows the row above (present, frozen); a frozen
leftover beats a dead client.

So nothing MapEditor does causes it, and nothing a mod can call undoes it: the only way back is a new
process. The edits alive when the first level is destroyed are carried into every later level and are
then **frozen** there.

### How the editor handles it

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

## Testing

- **In game:** vu-devenv's `contrib/devenv/MapEditor` check has steps for terrain mode and the brush
  on the ground, a stroke, exact undo and redo, and the terrain re-applied after the project reload.
  Run them with `./dev docker check mapeditor --only terrain`.
- **Standalone:** `contrib/devenv/MapEditor/e2e/standalone_terrain_e2e.py` drives a real browser over
  CDP with real input events. It covers loading the editor, the Terrain button, the brush, a stroke
  raising the mesh, Ctrl+Z and Ctrl+Shift+Z, `]` and Esc. Pass `--fixture` to use a synthetic
  heightfield server when Rime cannot mount the game.
