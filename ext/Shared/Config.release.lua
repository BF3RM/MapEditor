ME_CONFIG = {
	LOAD_VANILLA = true,
	LOGGER_ENABLED = false,
	LOGGER_PRINT_ALL = false,

	-- Inject a loaded project's objects into the LevelData during the loading screen (native,
	-- no post-load popping). OFF: fall back to the post-load command-queue path. Injection hits an
	-- engine shader-state crash on huge saves (2500+), so we keep it off and load post-load in
	-- COMPLETION-GATED batches instead (see LOAD_BATCH_SIZE).

	QUEUE_DELAY_PER_COMMAND = 0.02,
	QUEUE_MAX_COMMANDS = 50,

	-- Post-load bulk spawn is sent in batches of this size; the server waits for the client to
	-- finish (ACK) a batch before sending the next, so batches never OVERLAP/pile up (which
	-- crashed the client). Completion-gated, not time-based.
	LOAD_BATCH_SIZE = 500,

	SAVE_LOAD_DELAY = 5,

	LOADING_TIMEOUT = 1000,

	-- Boot the Gameface WebUI lazily, on the FIRST F1 (editor enter), instead of at
	-- Extension:Loaded. The booted Gameface app costs ~400-500MB inside the 32-bit client
	-- process; on heavy maps whose load already peaks near the 4GB address-space ceiling,
	-- an eagerly-booted WebUI pushes the load over it (DirectX CreateBuffer E_OUTOFMEMORY).
	-- Booting after the load spike keeps the map loadable; the editor UI appears a few
	-- seconds after the first F1 while the web app boots.
	LAZY_WEBUI = true,

	-- Dev/test: auto-enter the editor (equivalent to the first F1) once the level finishes
	-- loading, so an e2e harness can drive the editor over CDP without injecting physical input
	-- (deploy + F1). F1 still toggles back to play. Set false for pure play-testing.
	DEV_AUTO_ENTER_EDITOR = false,

	-- Dev/test: register the mapeditor.* RCON commands (ext/Server/DevHarness.lua) so editor
	-- commands can be queued and the object table read from a shell, with no client connected.
	-- Anyone with the RCON password can then spawn/edit/delete through it -- which is exactly what
	-- an admin can do from the editor anyway, but keep it off outside dev instances.
	DEV_RCON_HARNESS = false,

	-- Dev/test: time every MapEditor event/hook handler per level load and print the top ones
	-- ([LoadProfile] lines in the server console; ext/Shared/Util/LoadProfile.lua).
	DEV_LOAD_PROFILE = false,

	-- Dev: lets the editor add an object of any type, for measuring one. Else GraphTypes says what each place can have.
	COMPONENT_ADD_UNRESTRICTED = false,

	-- Set interfaceHasConnections on an asset that has connections (stock prefabs with internal wiring
	-- carry True).
	ASSET_INTERFACE_HAS_CONNECTIONS = true,
	-- Engine-side owner for an asset's built containers besides the Lua pins (AssetFactory:Anchor):
	-- 'none' | 'holder' | 'descriptor' (comma-separated combinations allowed).
	ASSET_ANCHOR = 'none',
	-- indexInBlueprint of asset members: 'position' (1, 2, ...), 'none' (65535), or a number base.
	ASSET_MEMBER_INDEX = 'position',
	-- How asset containers are made: 'ctor' (guid constructor) or 'clone' (Clone() of a template).
	ASSET_BUILD = 'ctor',

	-- Seconds a freshly spawned object waits before the overrides it was spawned WITH are applied
	-- (GameObjectManager:OnPendingOverridesPump). Applying them a frame after the spawn tore down
	-- entities the engine had just built and killed the client (Duplicate of an edited static,
	-- prefab placement with an edited member). 0 restores the old immediate behaviour.
	SPAWN_OVERRIDES_SETTLE = 1.0,

	-- Let the partition serializer (the inspector, the overlay save) read LinearTransform FIELDS of
	-- DataContainers. Briefly false on 2026-12-10 on the claim that the read corrupts the heap; that
	-- claim did not survive a controlled repro (vu-devenv repros/lt-heap: every read arm alive for
	-- thousands of rounds, and this serializer with transforms on alive 30/30 twice), so the read is
	-- back on. false leaves them unread ($unread in the WebUI).
	SERIALIZE_TRANSFORMS = true,
	-- Re-measure a selected editor-spawned object's live entities for its outline
	-- (ReplicatedEntities:ReplicateSpatialEntities). Off: the box captured at spawn is used. The
	-- re-measure reads LinearTransforms off live entities several times a second (see above).
	LIVE_BOX_MEASURE = false,

	-- What GameObject:Destroy does with an entity built from a runtime-added component:
	--   'leave'   (default, measured) nothing -- it sits in the root entity's `components`, and the
	--             ROOT entity's teardown frees it (the engine's live list drops it). Touching it
	--             ourselves as well is the double teardown that killed the dedicated server.
	--   'disable' fire Disable + Stop at it first (the old BoolEntityData workaround; fatal for a
	--             CompareBoolEntity -- stock ones included -- on either event).
	--   'destroy' Destroy() it ourselves (fatal together with the root's teardown, either order).
	COMPONENT_ADD_TEARDOWN = 'leave',
	-- Entity types the editor must never fire Disable/Stop (or Enable/Start) at, by live entity
	-- type name (entity.typeInfo.name). DENYLIST: every other type is treated exactly as before.
	-- FireEvent("Disable") or ("Stop") on a CompareBoolEntity kills the dedicated server, STOCK
	-- gamemode entity or not (mapeditor.probe fire, 2026-12-09; Destroy() of the same entity is
	-- fine, a BoolEntity survives all three). The editor fires these on its disable paths at
	-- entities it did not build -- GameObject:Disable, MarkAsDeleted (deleting a vanilla object),
	-- the Disable/Enable refresh after an edit, the Destroy fallback for a type without Destroy --
	-- so a vanilla object owning one of these would take the server down on a plain hide or delete.
	-- GameEntity:_fire checks this list; the entity is left untouched (invisible to the toggle).
	EVENT_DENIED_ENTITY_TYPES = {
		CompareBoolEntity = true,
		-- Disabling the Conquest gamemode object with CompareBoolEntity already denied died here
		-- (DEV_EVENT_TRACE: the last line before the +seh fault was "CompareFloatEntity Disable").
		CompareFloatEntity = true,
	},
	-- The denylist is open-ended (see above), so for a LOGIC entity (one that is not a SpatialEntity)
	-- the events are fired only when its type is on the measured-safe list below; spatial entities --
	-- what hiding an object is about -- are fired at as before. To MEASURE a new logic type on a dev
	-- server: `mapeditor.probe knob EVENT_SKIP_UNMEASURED_LOGIC false`, `knob DEV_EVENT_TRACE true`,
	-- disable the owning object, read the trace; survivors go below, a death goes above.
	EVENT_SKIP_UNMEASURED_LOGIC = true,
	-- Logic entity types that received Disable + Stop (and Enable + Start) on the dedicated server
	-- and lived (event trace of the Conquest gamemode object, 2026-12-09; BoolEntity via probe fire).
	EVENT_SAFE_LOGIC_ENTITY_TYPES = {
		BoolEntity = true,
		AndEntity = true,
		NotEntity = true,
		CompareEntity = true,
		FloatEntity = true,
		MathOpEntity = true,
		BoolToEventEntity = true,
		ServerTeamFilterEntity = true,
	},
	-- Dev: print one line per entity before GameObject:Destroy touches it, so a native death names
	-- the entity it died on (the log line before the exception).
	DEV_DESTROY_TRACE = false,
	-- Dev bisect: comma list of entity type names GameObject:Destroy leaves alone (nil = none).
	DEV_DESTROY_SKIP = nil,
	-- Re-measure knob: true restores destroying component entities their owner also frees (GameObject:Destroy).
	DESTROY_OWNED_COMPONENTS = false,
	-- Dev: print one line per Disable/Stop/Enable/Start before GameEntity fires it (type, event,
	-- instanceId), so a native death on a disable path names the entity type it followed. This is
	-- how the EVENT_DENIED_ENTITY_TYPES list is extended: flip it with `mapeditor.probe knob`.
	DEV_EVENT_TRACE = false,
}
