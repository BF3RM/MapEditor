# Editing prefabs in a level

Select the streetlight. Double-click a banner to work on that banner in the level. Moving it should change that placement alone. **Open Prefab** should open the shared definition with the same banner selected. Show the difference in the viewport breadcrumb and in Details before the first change.

The [confirmed workflow](decisions.md#prefabs) supports local overrides, shared edits, named variants and independent copies. [What the editor has now](#what-the-editor-has-now) describes the EBX records, Apply to Blueprint and the prefabs of the author as built. The sections after it are the design. Not built yet: a definition tab (**Open Prefab**), entering a prefab with a double-click, and changes to the prefabs of the game. Existing game data is fixed. MapEditor stores inheritance and overrides in the project. Rime compiles the result into ordinary native prefabs in the mod. Artists should never have to choose which native records to duplicate.

[Workspace](README.md) · [Level objects and grouped geometry](field-notes.md) · [Blueprint graph](materials.md#blueprint-tab-ebx-editor) · [Projects and builds](projects.md)

## What the editor has now

An edit to a placed object's EBX is an EbxEdits record, kept on that object (`overrides`, by record id). The
header of `ext/Shared/EbxEdits.lua` defines the records: a stock container (`target`), a path below it, and
one of the ops `set`, `add`, `remove` and `duplicate`. The editor and a built level mod apply them with the
same file.

- **Local edit.** `GameObject:SetOverrides` copies the object's blueprint along the record paths
  (`EbxEdits.ClonePath`), writes the blueprint's shared records and then the object's own records into the
  copy, and rebuilds only that object from it. Other instances keep the stock blueprint. A new record that
  does not apply refuses the edit. A saved record that no longer applies stays in the project, and the object is built without it.
  When the blueprint or a new value is from another map or from the game mode, the copy goes into a partition of the
  game mode (`EbxEdits.JoinGameMode`), because the server cannot find the collision otherwise.
  A placeholder or a networked blueprint keeps its records for the save and the build only, because a
  networked entity cannot be built from a runtime copy ([bake pipeline](../bake-pipeline.md) section 11).
- **Apply to Blueprint.** The button in the overrides list (`OverridesComponent.vue`,
  `ApplyBlueprintOverridesCommand.ts`) moves the instance's records to the shared records of its blueprint,
  the blueprint layer. Every instance of the blueprint rebuilds, and keeps its own records not yet applied.
  Undo puts both sets of records back. A value from another map or from the game mode stays on the object when the
  blueprint is one of the level, because the objects of such a blueprint cannot find it.
- **Save.** The project stores the objects with their records, and the blueprint layer in `project_edits`.
  The [bake pipeline](../bake-pipeline.md#0-the-pipeline-in-one-page) lists the tables. A save older than 0.2.0
  is converted when it is read (`ext/Server/SaveConverter.lua`).
- **Build.** `ext/Server/BuildLevel.lua` passes the records to `ext/Shared/ProjectLevel.lua`. At level load,
  ProjectLevel writes an object's records into a copy of its blueprint, and writes the blueprint layer into
  the stock containers when their partition loads.
- **Parts of a prefab of the game.** A part that the author hides, moves or changes becomes an object of its own under the
  prefab (`GameObjectManager:GetChangedParts`). The build leaves out the prefab's own part, also for a part that the
  author deleted (`BuildLevel.PlacementOf`). A copy of the prefab gets the same parts. There are three limits:
  - Undo of the deletion of a hidden object brings it back visible.
  - When a hidden prefab holds a hidden part, showing the prefab shows that part too.
  - In a prefab that the level itself places, the changed parts do not move with the prefab.

### Prefabs of the author

A prefab that the author makes is an asset in the code: a recipe with a name, members and wires in the table `assets`
of `mod.db` (`ext/Server/AssetManager.lua`). A build turns it into a real blueprint.

- **The panel Prefab** (**Prefabs > Prefab library**, `PrefabsComponent.vue`) lists the prefabs. **New prefab** makes
  one from the selection, an empty one, a variant of another, or one from a changed use (**From this use**). The first
  selected object is the pivot. The objects become the first use, and objects of the level itself are replaced by it.
  With **Keep the selected objects in the level**, these objects stay and are no use of the prefab.
- **Parts.** A part is an object of its own below the placed prefab, so it can be a vehicle or a capture point and can
  be moved, hidden and edited (`ext/Shared/Modules/AssetParts.lua`). A part that a wire of the prefab ends at is built
  into the blueprint. The guid of a part follows from the guid of the placed prefab and the key of the member.
- **Local changes.** What the author changes on a part belongs to that use. The panel lists it. **Apply** puts it into
  the prefab, **Reset** takes it back.
- **A new version reaches all uses at once.** They keep their local changes. A change that the new version makes
  impossible is dropped with a message. To keep a use as it was, make a prefab of its own from it first.
- **Versions.** The table `asset_versions` holds the last 50 versions of each prefab with date, author and change. **Go
  back** writes an older one as the newest. Undo of a change is refused when the prefab was changed again since. The
  versions stay on the server and are not in an exported project.
- **Vehicle spawns.** **Turn into vehicle spawn** in the menu of a placed vehicle puts a prefab in its place that spawns
  the vehicle again and again. All spawns of one vehicle share the prefab. **Open Blueprint** has the team and the times.
  For another team, make a variant.
- **Wires.** **Open Blueprint** shows the components and wires of the prefab. It needs a use in the level.
- **Vehicles.** A vehicle is a part of its own. A prefab cannot have a spawner, because the editor places a prefab
  without the network ids that the spawner and its vehicle need. The vehicle editor makes places where a vehicle comes
  back. An older prefab with a spawner is not placed, and a build names it until **Remove** takes the spawner out. A
  project that loads leaves out its uses and [keeps them](projects.md#objects-that-do-not-load).
- **Parts of a game mode.** A map has some objects and most vehicles only in some modes. A prefab with such a part can be
  placed only in these modes, and the Output Log names the missing part in the others. When a project loads, the other
  parts stay and the Output Log names the missing one. If a wire connects it, the whole use is left out as above. A
  build with such a prefab needs another game mode, or the prefab without the part.
- **Known limit.** The server spawns a large paste in steps. A save directly after it stores only the objects that are
  spawned already.
- **Older projects.** Saves below 0.3.0 can hold prefabs that were flat groups of objects. `SaveConverter.Prefabs` makes
  each of them an asset and each use a placed prefab. Every object keeps its blueprint and place. An object stays an
  object of its own if it belongs to the level itself or if a wire of the level ends at it. All objects of a use stay
  objects if the prefab was saved again with other objects since. A prefab of another server that has the name of a different one here gets a new name, such as
  `House 2`. The log and the message of the import say how many uses were converted. The server converts its old
  library once, at the first level, and keeps the old rows in the table `old_prefabs` for projects that are opened
  later.

## What a placement means

A prefab is an ordered list of objects with connections. A member can itself be a reference to a blueprint. The same blueprint can occur several times in one parent. A definition describes the members once. A placement gives them a particular context in the level.

In Operation Metro, follow these entries in `Objects`. The numbers in brackets are zero-based array positions. Identifiers here are shortened for reading. Store the complete partition and instance identifiers for every reference.

```text
Levels/MP_Subway/MP_Subway
  [48] 53fce4a4  → mp_subway/layer36_old_03
    [29] 27fc5c63  → StreetLight_01_Ad_Prefab
      [0] 81c6736c  → StreetLight_01
      [1] d772bede  → FlagBanner_01_set
        [0] 1de2b788  → BannerHolder_01
        [1] e0f70589  → BannerHolder_01
        [2] 8c097730  → FlagBanner_Prefab
        [3] 12bbf071  → FlagBanner_Prefab
          [2] ebe62085  → FlagBanner_01 → Object → StaticModelEntityData 49fbe2a5
    [30] 385ea399  → StreetLight_01_Ad_Prefab
```

Layer entries 29 through 40 place 12 streetlights. Following both banner references yields 24 distinct paths to the same final model. These are counts for this layer. Level inclusion, streaming, exclusion and runtime behavior determine what a player sees.

Selecting `ebe62085` alone loses the streetlight and the side. Selecting `12bbf071` alone still loses the streetlight. The path must include the enclosing references. Keep the world part in that path even though it shares the parent’s runtime entity bus, the object that routes connections.

**What was checked in memory.** A copy of the layer in memory gave the streetlight definition and the banner set fresh partition and instance identifiers, with their internal references remapped. Layer member 29 pointed to the private streetlight and its member 1 to the private set. The local Y translation of set member 3 changed from `0.04735537` to `0.29735537`. Walking both trees again found exactly one changed banner at (29, 3). The other 23 transforms and all 24 model targets matched. The streetlight event and all four set events matched by member, descriptor, port and target type. The original holders, animated prefab and model remained shared. This check used decoded records. It did not serialize or load a mod.

## What the artist sees

At level scope, a click selects the placed assembly and highlights the hit part. Details shows **Streetlight → Banner set → Banner 2**. The first click still gives direct access to the hit surface and its material. Double-click the streetlight to enter it, then double-click the banner set to select its members individually. The tree provides direct access to the same local edits. Dim unrelated geometry. Escape steps out one level. Keep the camera and selection when switching between the placement and its definition.

- **This placement** is the default in the level. Dragging the whole streetlight changes the outer placement transform. Dragging Banner 2 changes just its local transform under that streetlight. Mark the property as a local override, show a reset arrow beside it and list it under **Local changes**.
- **Open Prefab** opens a definition tab. Show the owning asset beside the selected property. Moving Banner 2 in the banner set affects that slot on each use of the set. Changing the animation inside the banner prefab can affect both sides. Show uses by level and mode, and identify any uses hidden by local changes. Label incomplete counts with their search scope.
- **Apply to Prefab** promotes selected local changes only. For the banner offset, offer **Streetlight** (preselected) to change that slot on every streetlight of this type, or **Banner set** to change that slot wherever the set appears, including other models. Show the affected placement count beside each choice. Hovering a choice highlights its affected placements in the viewport without changing the selection. For a shipped definition, create a project override and redirect the intended project uses. Leave the installed files and other projects alone. For a linked bundle, respect its pinned revision and project overrides.
- **Reset** removes the selected local change. Restore the inherited value or wire. **Duplicate** makes another linked placement with its own local changes and identity.
- **Save as Variant** creates a named prefab linked to its source. For example, save **Damaged streetlight** with the light switched off. When the source gets a new banner position, the variant inherits that position and keeps the light off. Ordinary placement edits should never create visible library assets automatically.
- **Make Independent** saves the current result as a separate prefab. Later changes to the source prefab no longer apply. Keep references to shared assets such as meshes and materials.

## When the game already supports a local edit

Use the least invasive operation that preserves the requested scope. The same transform control can have different owners.

**Placement field.** `ReferenceObjectData` stores `BlueprintTransform`, `Blueprint`, `ObjectVariation`, `StreamRealm`, `CastSunShadowEnable` and `Excluded`. Some fields are property readers. Check for an incoming connection first. Preserve the full local basis including scale. The client and server compose the local transform with the parent transform during creation. Convert a world-space drag back to local coordinates. A non-null variation can replace the inherited variation hash. It does not encode arbitrary changes to children.

**Exposed input.** Grand Bazaar Conquest stores camera transforms in the game mode. In `levels/mp_001/conquest`, descriptor `c4f7368e` supplies these examples.

- Field `1279656517` supplies translation `(27.66547, 13.54322, 16.28299)` to reference `185d7f07`, blueprint index 43.
- Field `646477852` supplies `(24.78097, 10.13255, -7.913397)` to `7aef0f46`, index 42.

Both wires cross into `conquest/layer0_cq_logic` and target input `-1904173158`. Both references select `gameplay/level_setups/components/capturepointprefab`. Its descriptor `b5571dde` forwards that input to `CameraEntityData 65accb64`, field `Transform` (`-2024647575`). The stored camera translation is `(0, 1.28, 1)`. The descriptor input has an empty value. Changing that default alone would leave both cameras driven by Conquest.

Show **Camera transform · Supplied by Conquest**, with **Show connection**. Follow the source through the property graph. If the source is a constant used only here, edit the corresponding typed `LinearTransform` value in the project’s mode override, retaining the basis. If the source feeds other consumers, isolate the selected connection or ask for shared scope. If gameplay drives it, show the live value separately and open the driver. Never save a sampled value over the driver.

**Unconnected input.** Metro Rush places `levels/mp_subway/prefab_explosion` three times in `rush/layer12_base_2_logic`. Its descriptor field `126617269` holds `Float32 5` and feeds `DelayEntityData 88d1ad7e.Delay`. Another delay input has empty text. Neither the layer nor the Rush parent supplies a property connection to these placements. Preserve the distinction between an empty value, a typed value and `ValueRef`. To set one delay, supply a compatible parent value to that reference input using the existing bus. Confirm the parent supports the connection before offering it.

**Internal member.** The Metro banner set exposes an event and no property fields. There is no input for the banner offset. Specialize the definitions along the selected path as in the in-memory check. Changing the animation inside one banner requires copying the animated prefab as well. If the change applies to both banners on one streetlight, point both slots in its private set at the same modified animation definition.

## Connections that must survive a copy

Open the graph on the selected member. Show wires inside its definition and named ports at the boundary. Selecting a port should reveal its other side in the parent or child. Use the existing event name where known. Keep unresolved identifiers in Details and preserve them when saving.

In the Metro streetlight, follow `OnDestroyed` (`-1452333337`) from the lamp reference to input `1934054566` on the set. The set descriptor forwards that event to both animated flags and sends `Disable` (`-117303631`) to both holders. Each animated flag descriptor forwards its input as `Disable` to its model reference. The animated prefab also has a client delay event into the animation, a link from animation to model and a property wire from locator to sound transform. Copying just the visible meshes loses this behavior.

In Grand Bazaar, `mp_001/layer20_streetprops` places `levels/mp_001/prefabs/streetlight_lit_prefab` 17 times. This prefab has no descriptor. It has `NeedNetworkId` and both `AlwaysCreateEntityBus` flags set. Model reference `a58c4ddb` has two wires to spotlight `87738418`. Both target `Disable`. One starts at `-1452333337` on the client. The other starts at `-847278421` and uses `NetworkedClient`. Combining them by endpoint would delete behavior.

Keep the following rules in the editor and compiler.

1. Store each wire on its owning bus. Retain the separate event, link and property arrays, order, repeated edges, source and target instance pairs, signed port identifiers and event target types. Zero can be a valid link field. Keep connection target flags and the descriptor consistent with the final graph.
2. A new copy of a placement keeps the shared internal graph. If duplicating a selection with wires between its members, redirect both selected endpoints to their copies. Show incoming and outgoing connections to the rest of the level before reconnecting them. Do not silently add an extra recipient to a gameplay event.
3. When creating a prefab from a selection, keep wires entirely inside the selection in the new definition. Route crossing wires through supported boundary ports and reconnect the parent to the new reference. Retain original external targets where the bus allows them. Show any unsupported crossing before committing. A world part can share the parent bus, so a partition boundary alone does not require a new port.
4. When copying a definition, remap typed references to copied local instances, including descriptors, member arrays, component owners and wire endpoints. Keep external targets unless explicitly redirected. Retain other instances needed by the partition even if they are absent from `Objects`. A partition's instance table is not the Outliner.
5. For a changed graph, check port type, direction, realm, event bridge and target registration in both contexts. A wire drawn between two geometrically adjacent objects does not establish that the engine can route it. If a target is missing, keep the previous working revision active and show the broken wire.

## Project storage and multiplayer

The native `PrefabBlueprint` families examined have no base-prefab field or generic list of child edits. A project can still support inheritance. Keep that relationship in the server’s SQLite project. A game build only needs the result.

- Store an immutable source reference including the game or bundle revision, partition identifier and actual instance identifier. For imported members preserve original identities and `IndexInBlueprint`. Assign durable keys to new members independent of names, sorting and revision. Keep a separate order for serialization.
- A placement needs a stable identifier, parent, definition and revision, local transform and local changes. Address a nested change by the sequence of member keys from that placement, then by property or port. Keep a distinct key for each editable connection. A runtime entity identifier can change when a preview respawns.
- Read a definition once. Traverse it once per occurrence to populate the level. Detect cycles on the active path. A global visited set would hide the second banner. Use a visited set for dependency collection where only the assets matter.
- A placement edit locks that placement. A source edit locks the definition. Check the revision read by the author before committing either. Resolve affected nested definitions and placements against the proposed revision. Preserve local changes by key. Show conflicts for removed members, deleted ports and changed types. Let the author reassign or discard each affected edit before publishing. Never attach it to the next array element.
- Publish one resolved revision to the affected clients and include its dependencies for late joiners. Keep the saved source revisions in the project snapshot. Undoing a local change removes that change. Undoing a shared update must check subsequent edits. Respect pinned links across projects.
- A saved edit can require a rebuild or level reload. Say so in Details. Keep the previous live preview if a replacement fails. Never write into a shared runtime object just to show one placement’s draft.

## What Rime must emit

Use the Frostbite 2 library for native reading, editing and writing. Pass it the resolved project changes from the server. Keep the mutable project, permissions and revision history out of Rime.

1. Resolve the effective source for the selected game, patch, level, mode and bundle. Build an index of authored and mounted partitions by name and identifier. Follow each reference to its actual instance. Check incoming references as well as dependencies before deciding scope.
2. Write direct changes into mod-owned copies of the owning records. For an internal edit without an input, work from the changed member back to the first independently addressable placement. Reuse unmodified dependencies. Give each new definition its own name, partition identifier and instance identifiers. Persist the mapping for subsequent builds. For a named variant resolve its base and changes first.
3. Redirect the selected incoming reference in the mod's effective level or mode data. Preserve placement identity where possible. If a parent also receives a fresh identity, redirect all intended incoming references, including cross-partition wires, up to a loadable root. Simply adding a new prefab to a bundle leaves the old placement pointing at the old prefab. Require a verified level override or replacement path before declaring a build playable.
4. Preserve native order, indices, realm, streaming, exclusion, variation, connection and bus flags. Keep world-part indices in the context of their containing bus. Recompute affected registries across the full dependency set. Ship the same ordered records to server and clients. Reload the level when registration or creation-time data changes require it.
5. Reopen the generated bundle and resolve every affected reference against the final mounted set. Compare the intended placement changes, sibling transforms, connection endpoints, external imports and registry order. Report the first failing path. Do not infer success from a writer returning without an error.

### Specific Rime gaps

Paths below are relative to Rime. These are source findings. The in-memory check bypassed these commands.

- `RimeLib.Cmd/Commands/BundleBuilding/ClonePartitionFreshCommand.cs` adds the partition identifier first and reports its replacement as the primary. It remaps raw byte sequences. Metro's explosion has partition `36bc0f2e` and primary `d2e03368`. The printed value cannot identify that primary. Return both identifiers and the instance map from a typed copy operation. This finding concerns the reported identity. It does not show that every internal reference in a cloned file is broken.
- `SetReferenceCommand.cs` in that directory selects a field on the primary. Array mode removes nulls and all entries from the target partition before appending its primary. That cannot express “change only the second banner”. Address an exact owning instance and member or array occurrence. Keep unrelated entries in order.
- `RimeLib.Serialization.Frostbite2_0/Ebx/EbxWriter.cs`, `WriteImport`, checks internal instances. It can write an external pair without resolving the target. An incorrect external primary can therefore survive serialization.
- `RimeLib.Cmd/AssetReferenceScanner.cs` resolves partition identifiers from the mount and falls back to identifier text. `BundlePartitionVariant.All` indexes bundle objects by name. `RegistryDeriver.GetVariant` looks up names and `LevelClosure` skips missing results. An authored partition absent from the mount can be missed during registry derivation. Consult the authored index first and report unresolved required targets. Check the resulting entries against the actual objects.

Metro Rush illustrates why registry coverage matters. Its layer has `NeedNetworkId = false`. Its explosion prefab has `NeedNetworkId = true`. The Rush `BlueprintRegistry` contains both at positions 102 and 58 respectively. The layer's first three references have indices 159, 160 and 161 and occur at positions 12, 37 and 1 of `ReferenceObjectRegistry`. None of those orderings is interchangeable. `RimeLib.Serialization.Frostbite2_0/RegistryRules.cs` already follows listed members back to enclosing prefabs and their references. Retain that traversal and verify it against the effective mod data.

## Engine references and verification

The source baselines were Rime `c63eec3c`, MapEditor `47e2d8e8` and MapEditor `origin/release/rc-1` at `b6b458d6`.

- EntityBus chooses the bus, shares it for world parts and exposes the raw object for `ObjectBlueprint`. ClientEntityFactory and ServerEntityFactory handle traversal, transforms, variation and creation.
- Entity returns a null unique identifier for non-level entities or missing bus or data. For level entities it hashes the byte-swapped 16-bit leaf index followed by the parent representative runtime identifiers up the bus chain and uses `guid.data1`. Ordinary representatives supply `IndexInBlueprint`. Proxies have their own implementation. The EntityData schema reserves 65535 for unknown. Zero is valid. Preserve existing indices when reordering the tree.
- DataBus resolves typed values, references and parent connections by representative and field. FullEntityBus checks the descriptor bridge and transmits a networked event by its position in the event array. The engine's data link resolution follows interface links. The native fields are in the EntityBusData and BaseTypes schemas.
- Level walks ordered objects and references for the level checksum. NetworkDataRegistry assigns resource identifiers in registry order. EntityBusRegistry handles reconstruction of networked buses. Keep network identity separate from selection and saved project keys.

RimeREPL read 26 partitions from the installed base game. For each, the partition identifier, primary identifier and decoded `Instances` matched both `bin/bf3-ebx-json-base` and `bin/bf3-ebx-json-with-update` in Rime. These sources share Rime's decoder. The comparison does not independently verify every binary field. The scratch mount exposed only the installed Data directory because the full mount had failed on an expansion. Effective patch selection remains unverified. No game files changed.

To repeat the banner trace, use the [base mount procedure](field-notes.md#evidence-and-limits) and dump the following partitions from the mounted Metro bundles into scratch. Start at the level primary. Resolve each entry by both identifiers and follow its `Blueprint`.

```text
levels/mp_subway/mp_subway
levels/mp_subway/mp_subway/layer36_old_03
props/streetprops/streetlight_01/streetlight_01_ad_prefab
props/streetprops/streetlight_01/streetlight_01
objects/flagbanner_01/flagbanner_01_set
objects/flagbanner_01/bannerholder_01
animations/characters/sp/shared/objects/cloths/flags/flagbanner_prefab
animations/characters/sp/shared/objects/cloths/flags/flagbanner_01
```

For the camera trace mount `win32/levels/mp_001/mp_001` and `win32/levels/mp_001/conquest`. For the delay and registry trace add `win32/levels/mp_subway/rush` to the Metro mount. Use the same game and patch set on both peers for a playable check.

### Still to prove in a running build

- Load the mod's changed layer with the original level. Verify the selected banner moved, the sibling stayed put and destroying the streetlight still disables both flags and holders. Verify the shipped level loads unchanged without the mod.
- Move one capture point camera through the mode input. Compare a second point. Reset and verify the original connection and transform after save and reload.
- Add a networked prefab, rebuild registries, join with a second client and then a late viewer. Compare event delivery and placement identity on both sides. Test a removed member with a pending local edit before publishing a definition change.

The evidence supports linked editing and local changes in the project. It does not establish arbitrary live networked replacement, automatic conversion of grouped physics into editable prefabs, or a working native mod round trip.
