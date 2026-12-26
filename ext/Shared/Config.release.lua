ME_CONFIG = {
	-- Content packs MapEditor carries (ext/Shared/ContentPacks/<name>/): the extra bundles a family of
	-- levels needs, so its levels open and edit with nothing else installed. A project chooses which
	-- of them its level loads (Bundle Manager); RealityMod levels imported with "Import RealityMod
	-- levels" choose RealityMod. RealityMod's pack is synced from BF3RM/RMBundleLoader
	-- (tools/content_packs/sync_realitymod.sh).
	CONTENT_PACKS = { "RealityMod" },
	-- The packs a level loads when no project has chosen (a fresh server, a new project).
	DEFAULT_CONTENT_PACKS = {},

	LOAD_VANILLA = true,
	LOGGER_ENABLED = false,
	LOGGER_PRINT_ALL = false,

	-- Inject a loaded project's objects into the LevelData during the loading screen (native,
	-- no post-load popping). OFF: fall back to the post-load command-queue path. Injection hits an
	-- engine shader-state crash on huge saves (2500+), so we keep it off and load post-load in
	-- COMPLETION-GATED batches instead (see LOAD_BATCH_SIZE).
	LOAD_INJECTION = false,

	QUEUE_DELAY_PER_COMMAND = 0.02,
	QUEUE_MAX_COMMANDS = 50,

	-- Post-load bulk spawn is sent in batches of this size; the server waits for the client to
	-- finish (ACK) a batch before sending the next, so batches never OVERLAP/pile up (which
	-- crashed the client). Completion-gated, not time-based.
	LOAD_BATCH_SIZE = 500,

	SAVE_LOAD_DELAY = 5,

	-- Most spatial entities (static meshes, props, trees) the editor may spawn into one level. VU's
	-- entity grid keeps every static spatial entity of a level in one cell of at most 512 blocks x
	-- 64 entries, each editor-spawned static takes two entries, and the engine does not check the
	-- limit: past it the server corrupts its own memory and dies (on that load, or at the next level
	-- teardown). Measured: ~15,600 copies of one tree on Kiasar kill the server, and a Kiasar project
	-- capped at 14,000 still died on its 7th load; 11,799 survived 8 loads. 10,000 leaves room
	-- for the level's own entities. The physics world has its own unchecked limit of 16,383 bodies,
	-- shared with the level. Raise only on a server build that checks both limits.
	MAX_SPATIAL_ENTITIES = 10000,

	-- How many more may be placed once the project is loaded, so that a project at the limit can still be edited.
	SPATIAL_ENTITIES_FOR_EDITING = 1000,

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

	-- Component types "add component" may build at runtime, by exact type name. ALLOWLIST: each
	-- listed type was measured through add / value edit / second add / remove / structural revert /
	-- re-add / delete on the dedicated server with the engine's live-entity list confirming no leak
	-- (tools/e2e/server/server_component_sweep.py, docs/VERIFICATION.md 2026-12-09). The teardown
	-- rule that made this possible is COMPONENT_ADD_TEARDOWN below; what is still per type is
	-- whether the engine can BUILD the entity from a constructed container at all (TimerEntityData
	-- is refused by the engine on add; an unknown type could fault on the build). Types not listed
	-- are refused with a logged error. COMPONENT_ADD_UNRESTRICTED = true on a dev instance to
	-- measure a new type, then add it here.
	COMPONENT_ADD_ALLOWED = {
		BoolEntityData = true,
		CompareBoolEntityData = true,
		EventSplitterEntityData = true,
		DelayEntityData = true,
		EventGateEntityData = true,
		SpotLightEntityData = true,
		PointLightEntityData = true,
	},
	COMPONENT_ADD_UNRESTRICTED = false,

	-- Editor-authored assets (AssetFactory): entity data types an asset may carry as a MEMBER (a
	-- component of a new GameObject), by exact type name, in ADDITION to COMPONENT_ADD_ALLOWED.
	-- ReferenceObjectData and its subtypes (a nested blueprint, a vehicle spawner) are always allowed:
	-- they reference whole blueprints. ALLOWLIST for the same reason as above: each type listed was
	-- measured through build / spawn / delete on the dedicated server (docs/VERIFICATION.md).
	ASSET_MEMBER_ALLOWED = {
		SoundEntityData = true,
	},
	ASSET_MEMBER_UNRESTRICTED = false,
	-- Set interfaceHasConnections on an asset that has connections (stock prefabs with internal wiring
	-- carry True).
	ASSET_INTERFACE_HAS_CONNECTIONS = true,
	-- Engine-side owner for an asset's built containers besides the Lua pins (AssetFactory:Anchor):
	-- 'none' | 'holder' | 'partition' | 'descriptor' (comma-separated combinations allowed).
	ASSET_ANCHOR = 'none',
	-- indexInBlueprint of asset members: 'position' (1, 2, ...), 'none' (65535), or a number base.
	ASSET_MEMBER_INDEX = 'position',
	-- How asset containers are made: 'ctor' (guid constructor) or 'clone' (Clone() of a template).
	ASSET_BUILD = 'ctor',
	-- Vehicle parts (Modules/VehicleParts.lua): also file each part container in the vehicle's own
	-- partition (DatabasePartition:AddInstance), so it is resolvable by guid like stock data.
	VEHICLE_PART_ADD_INSTANCE = true,
	-- Respawn the editor's instances of a vehicle once every realm holds its new chassis (false: they
	-- keep the old one until they next spawn).
	VEHICLE_PART_RESPAWN = true,
	-- Apply vehicle parts inside Partition:Loaded (true) or only at Level:Loaded (false). Bisect knob.
	VEHICLE_PART_APPLY_AT_PARTITION_LOAD = true,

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
	-- (GameObjectManager:ReplicateSpatialEntities). Off: the box captured at spawn is used. The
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
	-- Give the new container the blueprint's next free indexInBlueprint instead of the constructor's
	-- 65535 (false: leave it). Stock-like; neither cause nor cure of the teardown deaths.
	COMPONENT_ADD_INDEX = true,
	-- Realm a runtime-built component's entity is built in when the add carries no `realm` field
	-- (Realm enum values: 0 Client, 1 Server, 2 ClientAndServer). The constructor leaves Server,
	-- which makes the dedicated server build an entity for a client-only type: a SpotLightEntityData
	-- added that way killed it on the add. '*' is the default for unlisted types. Constants, not a
	-- lookup into loaded data, so both realms build the same thing from the same override.
	COMPONENT_ADD_DEFAULT_REALM = {
		['*'] = 2,
		SpotLightEntityData = 0,
		PointLightEntityData = 0,
		SoundEntityData = 0,
	},
	-- Entity types the editor must never fire Disable/Stop (or Enable/Start) at, by live entity
	-- type name (entity.typeInfo.name). DENYLIST: every other type is treated exactly as before.
	-- FireEvent("Disable") or ("Stop") on a CompareBoolEntity kills the dedicated server, STOCK
	-- gamemode entity or not (mapeditor.probe fire, 2026-12-09; Destroy() of the same entity is
	-- fine, a BoolEntity survives all three). The editor fires these on its disable paths at
	-- entities it did not build -- GameObject:Disable, MarkAsDeleted (deleting a vanilla object),
	-- the Disable/Enable refresh after an edit, the Destroy fallback for a type without Destroy --
	-- so a vanilla object owning one of these would take the server down on a plain hide or delete.
	-- EditorEntity:_fire checks this list; the entity is left untouched (invisible to the toggle).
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
	-- Dev: print one line per Disable/Stop/Enable/Start before EditorEntity fires it (type, event,
	-- instanceId), so a native death on a disable path names the entity type it followed. This is
	-- how the EVENT_DENIED_ENTITY_TYPES list is extended: flip it with `mapeditor.probe knob`.
	DEV_EVENT_TRACE = false,

	-- Dev/test: let the editor open WITHOUT a live soldier.
	--
	-- UIManager:EnableFreeCam refuses while PlayerManager:GetLocalPlayer().soldier is nil, and
	-- FreeCam does not actually need one: FreeCam:Create builds its own camera entity with
	-- EntityManager:CreateEntity and takes its starting pose from ClientUtils:GetCameraTransform().
	-- Nothing in the enter chain reads the soldier. The guard is a UX check ("don't drop into
	-- freecam while dead"), and its own comment says as much.
	--
	-- That guard is why no in-game screenshot has ever been captured from this repo on a level the
	-- harness cannot deploy into: at BF3's deploy screen no soldier exists, so the editor never
	-- opens, and every capture is a picture of the deploy UI. Forcing a spawn instead breaks the
	-- join outright on some levels.
	--
	-- Default FALSE: normal MapEditor use is unchanged.
	DEV_FREECAM_WITHOUT_SOLDIER = false
}
