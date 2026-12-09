ME_CONFIG = {
	LOAD_VANILLA = true,
	LOGGER_ENABLED = true,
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

	-- Component types "add component" may build at runtime, by exact type name. ALLOWLIST, because
	-- the measured rule is "an entity built from a runtime-constructed container cannot be torn
	-- down": BoolEntityData survives add / value edit / second add / remove / delete once such
	-- entities are disabled rather than destroyed; CompareBoolEntityData builds but the next
	-- teardown of its object still kills the dedicated server; a SpotLightEntityData died the same
	-- way (docs/VERIFICATION.md). Types not listed are refused with a logged error. Set
	-- COMPONENT_ADD_UNRESTRICTED = true on a dev instance to measure a new type.
	COMPONENT_ADD_ALLOWED = { BoolEntityData = true },
	COMPONENT_ADD_UNRESTRICTED = false,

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
