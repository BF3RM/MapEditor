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

## The engine limit: a reload that keeps resources

**TerrainEditing does not change the terrain on a level whose load kept the previous level's resources.**
That is a reload of the same level and game mode that nothing asked to be full: `mapList.restartRound`,
or `mapList.runNextRound` with only that level in the list. The engine then skips loading the level's
bundles (the `ResourceManager:LoadBundles` hook does not fire for the Game compartment) and reloads the
terrain in place, and `ApplyHeightEdit` still returns ids and `RevertEdit` / `RevertAll` still return
`true`, but nothing changes, on the server and on every client that came through that reload. **Any full
load makes editing live again**: a change of level or game mode, or a same-level reload with the Game
compartment cleared (`ResourceManager:AlwaysClearGameCompartment(true)`, which MapEditor keeps on, so
every level load on a MapEditor server is a full one). The official docs (build 20939) mention neither; they only say
edits survive a level load.

Across every load, full or kept, the engine keeps its edits and re-applies them to that level's terrain.

Measured 2026-12-18 on the dev server (MP_001 and MP_003; server `mapeditor.terrain` over RCON, client
`tools/e2e/client_terrain_edit_e2e.py`):

| Experiment | Result |
|---|---|
| A +3 m edit, then a full reload (mode change), a kept restart, and a full reload back | the edit is present on all three; the full ones are live, the kept one is not |
| `RevertAll` on the later full-load level | the carried edit is gone |
| Client, 4th level of the process (a full reload after a kept one) | 2 raw edits took +3 m and reverted exactly; client alive |
| MP_003, a fresh server's FIRST level, several spots | takes at -200,100 and -400,-400; not at 33,0, 100,-300, 500,0 |
| MP_003, a kept restart right after | no spot takes, including the two that did |
| MP_003 first, then MP_001 (a map change, full) | MP_001 live |

So on a full load an edit takes on most of a level's terrain but not every spot, and **a probe of one
spot cannot tell a frozen level from such a patch**. The editor's probe tries several spots
(`TerrainEdits:ProbeLive`).

This section used to say the limit was "the first level a game process loads, for the rest of that
process" (build 21097). Every later level measured then came through a same-level round restart, and
the one different map (MP_003) was probed at a spot that does not take even on a fresh server.

**`RevertAll` in `Level:Destroy` is not safe, and the editor does not do it.** With edits alive, it makes
the dying level's heightfield write its saved tile baselines back while the level is torn down; the
client (and sometimes the server) then dies 5-17 s into the next level's load, a read fault in `lua.dll`
while VU unloads the mods, with no log line and no minidump. Bisected on XP1_002 -> XP1_001 under
RealityMod with the generated loader, one variable at a time: no strokes survive, strokes without the
revert survive, strokes with it die. Without it, the edits measured on XP1_002 did not show on XP1_001
at the same spot.

### How the editor handles it

- **Each realm probes** shortly after each level load (the server by itself, a client when the brush is
  first used): a 1 m test dab at several open-terrain spots, each measured and reverted in the same
  frame; live as soon as one takes. The server sends its result to every client
  (`MapEditor:TerrainServerStatus`). Before the probe, a level whose load kept resources is taken to be
  frozen (`BundleManager:KeptResources`).
- **Every level load is a full one** (`BundleManager`, VU's `AlwaysClearGameCompartment`): project loads,
  Bundle Manager changes and an admin `restartRound` alike, so terrain stays editable after any reload. A
  project's strokes become the layer before the level goes down, on the server and every client, and the
  engine re-applies them to the new level. The cost on MP_001: ~15 s server / ~33 s client per reload
  instead of ~9 s / ~18 s.
- **The layer follows the engine.** It stays across a load of the same level (the engine re-applies it)
  and is dropped when another level loads (its terrain does not show the edits).
- **A frozen realm keeps its layer equal to what its engine has.** The server refuses strokes and undos
  it cannot apply instead of recording edits that do not exist, so what it sends a late joiner and what
  every client shows is the terrain the server's physics (soldiers, vehicles, bullets, bots) collides
  with. Painting is off and the toolbar says why; loading the project again reloads the level fully.
- **A project loads without a level reload when it can:** same map and mode, nothing edited on the level
  yet (no command run, no blueprint layer, vehicle parts or terrain strokes), every bundle it needs
  mounted, and no vehicle parts in the project.
- **Load at the next server start** (`ProjectManager:ArmBootProject`, the toolbar button, or
  `mapeditor.boot <id>` over RCON) still arms a project for one server start.

### What a player has to do

| Situation | Terrain editing |
|---|---|
| Fresh server, fresh game, load a project, edit | works for everyone |
| A project loaded, or any other reload on a MapEditor server | works for everyone who stayed through it |
| A server without MapEditor (a released map): a `restartRound` | frozen until the next full load (does not matter: nobody paints there) |
| A player joins a live server | works for them |

VU has no RCON command that restarts the server process, so the editor cannot restart it itself: that
is the host's restart (a hosting panel, `systemctl restart`, `./dev docker reload --restart` in
vu-devenv).

## The other limit: another level's content loaded

VU client build 21097's `TerrainEditing:ApplyHeightEdit` exits the game (vu.exe exit 5, no minidump) when the
level also loads a bundle from another level's folder, even one with no terrain of its own. This is what
RealityMod maps do: XP1_004 mounts MP_013, MP_012 and Coop_006.

The measurement used a minimal mod with no MapEditor (2026-12-18):
- XP1_004 with MP_013's main bundle loaded as a terrain-free, references-only clone: the client died inside
  the first edit.
- The same mod without that bundle: three edits at the same spot applied and reverted.

A wine `+seh` trace puts the fault in VU's own code: a `lua_gettop` on a garbage `lua_State`, reached from
`vu-core.dll` after a loop over corrupted records. It is reported to VU with that repro.

It is not about other levels at all. On 2026-12-19 one references-only bundle of vehicle blueprints, from no
level's folder and with no terrain, killed the client at its first edit on XP1_004 in 2 of 3 runs (posted on
VeniceUnleashed#945). Any bundle a mod adds to the level counts; MapEditor's own shell bundle
(`mapeditor/shellsb`) is the one exception, loaded on every level the terrain tests have edited.

Until VU fixes it, MapEditor turns terrain editing off on such a level, the same way it does for another
level's terrain:
- `TerrainEdits` hooks `ResourceManager:LoadBundles` twice: first (highest priority) to record what the
  engine asked for, last (lowest) to see the list every mod's hook made of it. The first bundle that the
  engine did not ask for, other than the shells and the loading screens' UI, turns editing off
  (`TerrainEdits:OnForeignContent`). `ContentPacks` reports its own bundles the same way.
- From then on neither realm makes a `TerrainEditing` call on that level.
- The toolbar says why. Objects stay editable. Removing the extra content in the Bundle Manager (or the mod
  that adds it) makes terrain editable again on the next load.

## Testing

- **In game:** vu-devenv's `contrib/devenv/MapEditor` check has steps for terrain mode and the brush
  on the ground, a stroke, exact undo and redo, and the terrain re-applied after the project reload.
  Run them with `./dev docker check mapeditor --only terrain`.
- **Standalone:** `contrib/devenv/MapEditor/e2e/standalone_terrain_e2e.py` drives a real browser over
  CDP with real input events. It covers loading the editor, the Terrain button, the brush, a stroke
  raising the mesh, Ctrl+Z and Ctrl+Shift+Z, `]` and Esc. Pass `--fixture` to use a synthetic
  heightfield server when Rime cannot mount the game.
