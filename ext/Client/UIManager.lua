-- The UIManager of VU. The class below takes its name.
local VuUIManager = UIManager

---@class UIManager
---@overload fun():MessageActions
UIManager = class 'UIManager'

local m_Logger = Logger("UIManager", false)
local m_NativeViewport = require "NativeViewport"
local m_ProjectLevel = require "__shared/ProjectLevel"

-- The visual environment behind the deploy screen. It makes the level dark, blurred and grey.
local DEPLOY_EFFECT_PRIORITY = 10000001
-- The crosshair of a soldier.
local WEAPON_GRAPH = 'UI/Flow/Graph/Ingame/Soldier/UIWeaponGraphMP'

-- The level keeps too few tiles for a distant view and makes only one per frame.
local EDITOR_TERRAIN_SETTINGS = {
	textureAtlasSampleCountXFactor = 2,
	textureAtlasSampleCountYFactor = 2,
	textureRenderJobCount = 8,
	textureRenderJobsLaunchedPerFrameCountMax = 8
}

local function m_SetDeployEffect(p_Enabled)
	for _, l_State in pairs(VisualEnvironmentManager:GetStates()) do
		if l_State.priority == DEPLOY_EFFECT_PRIORITY and l_State.excluded == p_Enabled then
			l_State.excluded = not p_Enabled
		end
	end
end

function UIManager:__init()
	m_Logger:Write("Initializing UIManager")
	self:RegisterVars()
	self:RegisterEvents()
end

function UIManager:RegisterVars()
	self.m_ActiveMode = EditorMode.Loading
	-- Gameface port: WebUI:EnableMouse() on the FIRST F1 activation doesn't reliably
	-- grab the cursor (timing/focus): clicks are dead until a console-toggle + F1 cycle
	-- forces it. Re-assert EnableMouse/BringToFront for a few frames after entering the
	-- editor so the WebUI reliably captures the mouse.
	self.m_ForceMouseFrames = 0
	-- True while the right mouse is held to fly the freecam (WebUI mouse intentionally
	-- disabled); used to not fight that with the force-enable above.
	self.m_MovementActive = false
	self.m_GameUIHidden = false
	self.m_LeavePending = false
	-- Whether the Gameface WebUI has been booted (WebUI:Init). With ME_CONFIG.LAZY_WEBUI the
	-- boot is deferred to the first F1 so its ~400-500MB don't stack on top of the level-load
	-- memory peak (32-bit process). WebUpdater drops UI updates while this is false.
	self.m_WebUIBooted = false
	-- The title of the loading view until the load is complete. nil shows the name of the map.
	self.m_LoadingTitle = nil
	-- What EDITOR_TERRAIN_SETTINGS replaced in this level.
	self.m_OriginalTerrainSettings = nil
	-- Lazy boot handshake: F1 (input context) only REQUESTS the boot; PumpPendingBoot does it
	-- from Engine:Update (clean context); OnUIReady requests the enter; the enter itself runs
	-- from OnUpdateInput (input context — the proven home of the EnableFreeCam chain).
	self.m_BootPending = false
	self.m_EnterAfterReady = false
	self.m_EnterPending = false
	-- Seconds that the editor waited for a camera in this level.
	self.m_CameraWait = 0.0
	-- Dev/test auto-enter (ME_CONFIG.DEV_AUTO_ENTER_EDITOR): one-shot guard + a delay timer so the
	-- editor opens a few seconds after Level:Loaded, without deploy or F1.
	self.m_DevAutoEntered = false
	self.m_DevAutoEnterPending = false
	self.m_DevAutoEnterTimer = 0.0
end

--- Opens the editor in the next input update, or when the level is ready. Safe to call from any context.
function UIManager:RequestEditor()
	if self.m_ActiveMode ~= EditorMode.Editor then
		self.m_EnterPending = true
	end
end

--- Runs from Engine:Update (MapEditorClient:OnUpdate): performs a boot requested by F1
--- OUTSIDE the input event (WebUI:Init from input context froze the client).
function UIManager:PumpPendingBoot()
	if self.m_BootPending then
		self.m_BootPending = false
		self:BootWebUI()
	end
end

--- Boots the Gameface WebUI. Input is handed to the GAME by default; the editor-enter flow
--- (EnableFreeCam) enables the WebUI mouse afterwards.
function UIManager:BootWebUI()
	if self.m_WebUIBooted then
		return
	end
	self.m_WebUIBooted = true

	WebUI:Init()
	WebUI:Show()
	pcall(function()
		WebUI:DisableMouse()
		WebUI:DisableKeyboard()
	end)
end

function UIManager:RegisterEvents()
	Events:Subscribe('Extension:Unloading', self, self.RestoreTerrainSettings)
	Events:Subscribe('UIManager:LoadingComplete', self, self.OnLoadingComplete)
	Events:Subscribe('UIManager:SyncingProgress', self, self.OnSyncingProgress)
	Events:Subscribe('MapEditor:UIReady', self, self.OnUIReady)
	NetEvents:Subscribe('UIManager:RequestEditor', self, self.RequestEditor)
	Hooks:Install('UI:EnableCursorMode', 100, self, self.OnEnableCursorMode)
	Hooks:Install('UI:InputConceptEvent', 100, self, self.OnInputConcept)
end

--- The web app finished booting. If the boot was requested by an F1 (lazy path), request the
--- editor enter — but do NOT run EnableFreeCam here: this handler runs in the WebUI-event
--- delivery context, where the enter chain (FreeCam/EnableMouse) has never run
--- before (froze the client). The enter is performed from OnUpdateInput (the input context
--- the eager-boot F1 path always used).
function UIManager:OnUIReady()
	if self.m_EnterAfterReady then
		self.m_EnterAfterReady = false
		self.m_EnterPending = true
	else
		self:SetEditorMode(self.m_ActiveMode)
	end
end

---During a Test Build the page shows the keys over the game, so it starts without F1.
function UIManager:ShowTestHint()
	if not self.m_WebUIBooted then
		self.m_BootPending = true
	end
end

function UIManager:OnSyncingProgress(p_LoadedObjects, p_TotalObjects)
	if self.m_ActiveMode == EditorMode.Editor then
		self:DisableFreeCam()
		self.m_EnterPending = true
	end

	if self.m_ActiveMode ~= EditorMode.Loading then
		self:SetEditorMode(EditorMode.Loading)
	end

	self:SetLoadingInfo(string.format('Syncing project state (%i/%i)', p_LoadedObjects, p_TotalObjects))
end

function UIManager:SetLoadingInfo(p_Info)
	local s_Map = Maps[tostring(SharedUtils:GetLevelName()):match('[^/]*$')]
	local s_Title = self.m_LoadingTitle or MapProjectClient.Title() or s_Map and s_Map.DisplayName or ''

	WebUpdater:AddUpdate('SetLoadingInfo', { title = s_Title, step = p_Info })
end

function UIManager:OnLoadingComplete()
	-- LoadingComplete also fires when a mid-session resync finishes (ClientTransactionManager:
	-- OnSyncClientContext after a 'Client is not synced, requesting sync'). Switching to Playing then
	-- threw the user out of an open editor: every panel hidden and the camera left where it was
	-- (measured 2026-12-16: the editor check's apply-to-blueprint step at 13:33:03). Only a real load
	-- (not in the editor) goes to Playing; an open editor stays open.
	if self.m_ActiveMode == EditorMode.Editor then
		m_Logger:Write('LoadingComplete while the editor is open (a resync): staying in the editor')
		return
	end

	self.m_LoadingTitle = nil
	self:SetEditorMode(EditorMode.Playing)

	-- Dev/test: auto-enter the editor once (see ME_CONFIG.DEV_AUTO_ENTER_EDITOR) so e2e tests can
	-- drive the editor over CDP without physical deploy/F1 input. F1 still toggles back to play.
end

--- Dev/test auto-enter: requested from Level:Loaded (fires at the soldier screen once the level
--- is up), then fired after a short delay by TickAutoEnter so the WebUI boot lands AFTER the
--- load-memory spike settles (mirrors when a human would press F1). Depends on neither deploy nor
--- the server sync context (OnLoadingComplete only fires after those).
function UIManager:RequestDevAutoEnter()
	if not ME_CONFIG.DEV_AUTO_ENTER_EDITOR or self.m_DevAutoEntered then
		return
	end
	self.m_DevAutoEnterPending = true
	self.m_DevAutoEnterTimer = 0.0
end

function UIManager:TickAutoEnter(p_Delta)
	if not self.m_DevAutoEnterPending then
		return
	end
	self.m_DevAutoEnterTimer = self.m_DevAutoEnterTimer + (p_Delta or 0.016)
	if self.m_DevAutoEnterTimer >= 5.0 then
		self.m_DevAutoEnterPending = false
		self.m_DevAutoEntered = true
		self:RequestEditor()
	end
end

function UIManager:OnLevelDestroy()
	self:RestoreTerrainSettings()

	if self.m_WebUIBooted then
		WebUI:Destroy()
	end
	if self.m_GameUIHidden then
		self:ShowGameUI(true)
	end
	WebUpdater:RegisterVars()
	self:RegisterVars()

	local s_Title = BuildTestClient.LoadingTitle()
	if s_Title ~= nil then
		self.m_LoadingTitle = s_Title
		self:BootWebUI()
		self:SetEditorMode(EditorMode.Loading)
		self:SetLoadingInfo('Leaving the level')
	end
end

function UIManager:SetEditorMode(p_Mode)
	m_Logger:Write('Setting editor mode to ' .. p_Mode)
	self.m_ActiveMode = p_Mode
	if self.m_WebUIBooted then
		if p_Mode == EditorMode.Playing and not BuildTestClient.IsRunning() then
			WebUI:Hide()
		else
			WebUI:Show()
		end
	end
	WebUpdater:AddUpdate('EditorModeChanged', p_Mode)
end

----------- Game functions----------------
function UIManager:OnPushScreen(p_Hook, p_Screen, p_GraphPriority, p_ParentGraph)
	self:RemoveUINodes(p_Hook, p_Screen, p_GraphPriority, p_ParentGraph)
end

function UIManager:RemoveUINodes(p_Hook, p_Screen, p_GraphPriority, p_ParentGraph)
	local s_Screen = UIGraphAsset(p_Screen)

	if s_Screen.name == 'UI/Flow/Screen/PreRoundWaitingScreen' or
	s_Screen.name == 'UI/Flow/Screen/HudMatchPreroundScreen' or
	s_Screen.name == 'UI/Flow/Screen/CommRoseScreen' then
		p_Hook:Return(false)
	end
end

-- The editor camera starts at the eyes of the author's soldier, inside its body.
local function _ShowOwnSoldier(p_Show)
	local s_Player = PlayerManager:GetLocalPlayer()

	if s_Player ~= nil and s_Player.soldier ~= nil then
		s_Player.soldier.forceInvisible = not p_Show
	end
end

---The game's screens stay as they are, also the deploy screen. While hidden they get no input.
function UIManager:ShowGameUI(p_Show)
	self.m_GameUIHidden = not p_Show
	VuUIManager:SetHudVisible(p_Show)
	m_SetDeployEffect(p_Show)
	_ShowOwnSoldier(p_Show)
end

function UIManager:OnEnableCursorMode(p_Hook, p_Enable, p_Cursor)
	if self.m_GameUIHidden then
		p_Hook:Pass(false, p_Cursor)
	end
end

function UIManager:OnInputConcept(p_Hook)
	if self.m_GameUIHidden then
		p_Hook:Return()
	end
end

---In a vehicle F1 alone is the first seat, and Shift+F1 opens the editor.
function UIManager:IsSeatKey()
	local s_Player = PlayerManager:GetLocalPlayer()

	return self.m_ActiveMode == EditorMode.Playing and s_Player ~= nil and s_Player.attachedControllable ~= nil and
		not InputManager:IsKeyDown(InputDeviceKeys.IDK_LeftShift) and not InputManager:IsKeyDown(InputDeviceKeys.IDK_RightShift)
end

function UIManager:OnUpdateInput(p_Delta)
	-- The author can also die and deploy while the editor is open.
	if self.m_GameUIHidden then
		m_SetDeployEffect(false)
		_ShowOwnSoldier(false)
	end

	if self.m_LeavePending then
		self.m_LeavePending = false
		self:DisableFreeCam()
	end

	-- Deferred lazy-boot editor enter (requested by OnUIReady): run it HERE, in the input
	-- context where the eager-boot F1 path always ran it. It waits for the level, which the camera needs.
	if self.m_EnterPending and self.m_ActiveMode == EditorMode.Playing then
		self.m_CameraWait = self.m_CameraWait + p_Delta

		-- The author can delete the cameras of a level, so the wait has an end.
		if FreeCam:HasGameCamera() or self.m_CameraWait > 5.0 then
			self.m_EnterPending = false
			self:EnableFreeCam()
		end
	end

	-- Re-assert the WebUI mouse for a few frames after entering the editor (the first
	-- EnableMouse doesn't reliably grab the cursor in Gameface). Skip while flying the
	-- freecam with right-mouse (mouse is intentionally handed to the game then).
	if self.m_ActiveMode == EditorMode.Editor and self.m_ForceMouseFrames > 0 and not self.m_MovementActive then
		self.m_ForceMouseFrames = self.m_ForceMouseFrames - 1
		WebUI:EnableMouse()
		WebUI:EnableKeyboard()
		WebUI:BringToFront()
	end

	if PlayMode:OnUpdateInput() then
		return
	end

	if InputManager:WentKeyDown(InputDeviceKeys.IDK_F1) and not self:IsSeatKey() then
		if self.m_ActiveMode == EditorMode.Editor then
			self:LeaveEditor()
		else
			self:RequestEditor()
		end
	end

	if InputManager:WentKeyDown(InputDeviceKeys.IDK_F2) then
		if self.m_ActiveMode == EditorMode.Editor then
			local s_NewSoldierTransform = ClientUtils:GetCameraTransform()

			if s_NewSoldierTransform == nil then
				return
			end

			s_NewSoldierTransform.trans.y = s_NewSoldierTransform.trans.y - 1.8
			s_NewSoldierTransform.forward = Vec3(s_NewSoldierTransform.forward.x * -1, s_NewSoldierTransform.forward.y * -1, s_NewSoldierTransform.forward.z * -1)

			NetEvents:SendLocal("TeleportSoldierToPosition", s_NewSoldierTransform)
			self:LeaveEditor()
		end
	end

	-- (Right-mouse DOWN is detected in the WebUI/JS since it owns the mouse in editor
	-- mode; it dispatches 'MapEditor:EnableFreeCamMovement'. We only handle the UP
	-- here, because by then the game owns the mouse again.)

	-- Re-enabling the mouse after a context click would move focus from the menu to the map.
	if InputManager:WentMouseButtonUp(InputDeviceMouseButtons.IDB_Button_1) and self.m_MovementActive then
		self:DisableFreeCamMovement()
	end
end

function UIManager:OnEnableFreeCamMovement()
	-- The camera is the soldier's during Play.
	if PlayMode:IsActive() then
		return
	end

	self:EnableFreeCamMovement()
end

function UIManager:EnableFreeCamMovement()
	self.m_MovementActive = true
	WebUI:DisableKeyboard()
	WebUI:DisableMouse()
end

function UIManager:DisableFreeCamMovement()
	self.m_MovementActive = false
	-- Gameface port robustness: ALWAYS re-enable the WebUI mouse on right-mouse release.
	-- The old `if GetCameraMode() == FreeCam` guard could skip EnableMouse when a
	-- `controlStart` event had flipped the camera mode to Editor mid-look, leaving the UI
	-- mouse STUCK disabled (clicks dead) until an F1 toggle re-ran EnableMouse. This was
	-- the intermittent "folders stop selecting, F1 fixes it" bug. Re-enabling an
	-- already-enabled mouse is harmless, so drop the guard for the mouse part.
	WebUI:EnableMouse()
	WebUI:EnableKeyboard()
	WebUpdater:AddUpdate('MouseEnabled')
	WebUI:BringToFront()
end

function UIManager:OnDisableEditorMode()
	if PlayMode:IsActive() then
		PlayMode:Resume()
		return
	end

	self:DisableFreeCam()
end

function UIManager:EnableFreeCam()
	if self.m_ActiveMode ~= EditorMode.Playing then
		m_Logger:Write('EnableFreeCam: not in Playing mode (' .. tostring(self.m_ActiveMode) .. '), abort')
		return false
	end

	-- Lazy WebUI: this F1 arrives inside the Client:UpdateInput event; calling WebUI:Init()
	-- from input context hard-froze the client (input-system re-entrancy). Request the boot
	-- and do it on the next Engine:Update tick (PumpPendingBoot); the editor is entered when
	-- the web app reports ready (OnUIReady), not now.
	if not self.m_WebUIBooted then
		if not self.m_BootPending then
			self.m_BootPending = true
			self.m_EnterAfterReady = true
			print('[MapEditor] Booting editor UI... (the editor opens by itself once it is ready)')
		end
		return false
	end

	-- Booted, but the web app has not reported ready yet (MapEditor:UIReady): the enter is already queued
	-- (m_EnterAfterReady -> OnUIReady -> m_EnterPending). A second F1 in this window (a human pressing it again
	-- because the boot takes seconds, or an X key autorepeat) used to run the whole enter chain against a page
	-- that was still parsing its bundles: HideAll, FreeCam:Enable, BringToFront/EnableMouse, then the real enter
	-- again once ready. On the Docker client that ended with "Could not spawn camera" and a WebUI whose CDP never
	-- answered again (vu-devenv evidence mac-test-20261216-013140 / -015354-editor). Keep the request instead.
	if not WebUpdater.m_IsUIReady then
		self.m_EnterAfterReady = true
		return false
	end

	self:EnterEditor()

	return true
end

---Changing the atlas discards its tiles. Keep it when the author switches back and forth with F1.
function UIManager:IncreaseTerrainDetail()
	if self.m_OriginalTerrainSettings or BuildTestClient.IsRunning() then
		return
	end

	local s_Settings = ResourceManager:GetSettings('VisualTerrainSettings')
	if not s_Settings then
		return
	end

	local s_Terrain = VisualTerrainSettings(s_Settings)
	self.m_OriginalTerrainSettings = {}
	for l_Name, l_Value in pairs(EDITOR_TERRAIN_SETTINGS) do
		self.m_OriginalTerrainSettings[l_Name] = s_Terrain[l_Name]
		s_Terrain[l_Name] = math.max(s_Terrain[l_Name], l_Value)
	end
	m_ProjectLevel.ApplyTerrainSettings(s_Terrain)
end

function UIManager:RestoreTerrainSettings()
	if not self.m_OriginalTerrainSettings then
		return
	end

	local s_Terrain = VisualTerrainSettings(ResourceManager:GetSettings('VisualTerrainSettings'))
	for l_Name, l_Value in pairs(self.m_OriginalTerrainSettings) do
		s_Terrain[l_Name] = l_Value
	end
	self.m_OriginalTerrainSettings = nil
end

---The editor camera, the panels and the native viewport, without the game's HUD.
function UIManager:EnterEditor()
	self:IncreaseTerrainDetail()
	self:ShowGameUI(false)
	-- Enable the native DebugRenderer viewport overlay (object boxes).
	pcall(function() m_NativeViewport:SetActive(true) end)

	FreeCam:Enable()
	self:ShowPanels()
end

---Gives the input to the editor panels.
function UIManager:ShowPanels()
	NetEvents:SendLocal('EnableInputRestriction')
	WebUI:BringToFront()
	WebUI:EnableMouse()
	self:SetEditorMode(EditorMode.Editor)

	self:DisableFreeCamMovement()
	-- Re-assert the WebUI mouse over the next several input frames so it reliably grabs
	-- the cursor on the FIRST activation (see RegisterVars note).
	self.m_ForceMouseFrames = 8
end

---The game hides the crosshair of a soldier without input, and shows it when he can shoot again. In Play the player is in a
---vehicle by then, so its sights would stay hidden. The start of a round shows the crosshair too.
local function _ShowCrosshair()
	for _, l_Entity in ipairs(EntitiesOfType('ClientUIGraphEntity')) do
		local s_Graph = UIGraphEntityData(l_Entity.data).graphAsset

		if s_Graph ~= nil and UIGraphAsset(s_Graph).name == WEAPON_GRAPH then
			l_Entity:FireEvent('StartRound')
			return
		end
	end
end

---Gives the input to the game.
function UIManager:HidePanels()
	NetEvents:SendLocal('DisableInputRestriction')
	self:SetEditorMode(EditorMode.Playing)
	WebUI:DisableMouse()
	WebUI:DisableKeyboard()
	_ShowCrosshair()
	-- No flight now, or the next release of the right button in the game would give the input to the page.
	self.m_MovementActive = false
end

---Leaves in the next input update. The game turns the cursor of the deploy screen on again only when the page
---gives the mouse back, so a flight has to end first.
function UIManager:LeaveEditor()
	if self.m_MovementActive then
		self:DisableFreeCamMovement()
	end
	self.m_LeavePending = true
end

function UIManager:DisableFreeCam()
	if self.m_ActiveMode ~= EditorMode.Editor then
		return
	end

	FreeCam:Disable()
	self:HidePanels()

	self:ShowGameUI(true)
	-- Stop drawing the native viewport overlay.
	pcall(function() m_NativeViewport:SetActive(false) end)
end

function UIManager:OnUIReloaded()
	self:SetEditorMode(self.m_ActiveMode)
	-- Lazy boot: the web app finishes booting SECONDS after the first F1, long after the
	-- editor-enter re-assert frames expired — re-assert the WebUI mouse again now so the
	-- freshly-booted page reliably captures the cursor.
	if self.m_ActiveMode == EditorMode.Editor then
		WebUI:BringToFront()
		WebUI:EnableMouse()
		self.m_ForceMouseFrames = 8
	end
end

UIManager = UIManager()

return UIManager
