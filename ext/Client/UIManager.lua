---@class UIManager
---@overload fun():MessageActions
UIManager = class 'UIManager'

local m_Logger = Logger("UIManager", false)

-- UIWeaponGraphMP, the graph that draws the soldier's crosshair
local m_WeaponGraphGuid = Guid("9F8D5FCA-9B2A-484F-A085-AFF309DC5B7A")

function UIManager:__init()
	m_Logger:Write("Initializing UIManager")
	self:RegisterVars()
	self:RegisterEvents()
end

function UIManager:RegisterVars()
	self.m_ActiveMode = EditorMode.Loading
	self.m_CrosshairCallback = nil
end

function UIManager:RegisterEvents()
	Events:Subscribe('UIManager:LoadingComplete', self, self.OnLoadingComplete)
	Events:Subscribe('UIManager:SyncingProgress', self, self.OnSyncingProgress)
end

function UIManager:OnSyncingProgress(p_LoadedObjects, p_TotalObjects)
	if self.m_ActiveMode ~= EditorMode.Loading then
		self:SetEditorMode(EditorMode.Loading)
	end

	self:SetLoadingInfo(string.format('Syncing project state (%i/%i)', p_LoadedObjects, p_TotalObjects))
end

function UIManager:SetLoadingInfo(p_Info)
	WebUpdater:AddUpdate('SetLoadingInfo', p_Info)
end

function UIManager:OnLoadingComplete()
	self:SetEditorMode(EditorMode.Playing)
end

function UIManager:OnLevelDestroy()
	WebUI:ExecuteJS("window.location = window.location")
	self:SetEditorMode(EditorMode.Loading)
	self.m_CrosshairCallback = nil -- Destroyed with the level's UI graphs
end

function UIManager:SetEditorMode(p_Mode)
	m_Logger:Write('Setting editor mode to ' .. p_Mode)
	self.m_ActiveMode = p_Mode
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
	s_Screen.name == 'UI/Flow/Screen/HudMatchPreroundScreen' or
	s_Screen.name == 'UI/Flow/Screen/CommRoseScreen' then
		p_Hook:Return(nil)
	end
end

function UIManager:OnUpdateInput(p_Delta)
	if InputManager:WentKeyDown(InputDeviceKeys.IDK_F1) then
		if self.m_ActiveMode == EditorMode.Editor then
			self:DisableFreeCam()
		elseif self.m_ActiveMode == EditorMode.Playing then
			self:EnableFreeCam()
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
			self:DisableFreeCam()
		end
	end

	-- We let go of right mouse button. Activate the UI again.
	if InputManager:WentMouseButtonUp(InputDeviceMouseButtons.IDB_Button_1) then
		self:DisableFreeCamMovement()
	end
end

function UIManager:OnEnableFreeCamMovement()
	self:EnableFreeCamMovement()
end

function UIManager:EnableFreeCamMovement()
	WebUI:DisableKeyboard()
	WebUI:DisableMouse()
end

function UIManager:DisableFreeCamMovement()
	-- The camera is in Editor mode when the mouse got lost without flying (e.g. VU console closed), so check for both
	if FreeCam:GetCameraMode() ~= CameraMode.FirstPerson then
		Editor:SetPendingRaycast(RaycastType.Camera) -- Recalculate camera raycast when the camera finishes freecam
		WebUI:EnableMouse()
		WebUI:EnableKeyboard()
		WebUpdater:AddUpdate('MouseEnabled')
		WebUI:BringToFront()
	end
end

function UIManager:OnDisableEditorMode()
	self:DisableFreeCam()
end

function UIManager:GetWeaponGraphEntity()
	local s_Iterator = EntityManager:GetIterator("ClientUIGraphEntity")
	local s_Entity = s_Iterator:Next()

	while s_Entity do
		if s_Entity.data and s_Entity.data.instanceGuid == m_WeaponGraphGuid then
			return Entity(s_Entity)
		end

		s_Entity = s_Iterator:Next()
	end
end

function UIManager:HideCrosshair()
	local s_Entity = self:GetWeaponGraphEntity()

	if s_Entity == nil then
		return
	end

	-- The game shows it again on its own, e.g. when the soldier stops aiming, so block that while in the editor
	if self.m_CrosshairCallback == nil then
		self.m_CrosshairCallback = s_Entity:RegisterEventCallback(self, self.OnWeaponGraphEvent)
	end

	s_Entity:FireEvent("HideCrosshair")
end

function UIManager:ShowCrosshair()
	if self.m_CrosshairCallback == nil then
		return
	end

	local s_Entity = self:GetWeaponGraphEntity()

	if s_Entity ~= nil then
		s_Entity:UnregisterEventCallback(self.m_CrosshairCallback)
		s_Entity:FireEvent("ShowCrosshair")
	end

	self.m_CrosshairCallback = nil
end

function UIManager:OnWeaponGraphEvent(p_Entity, p_EntityEvent)
	if p_EntityEvent.eventId == MathUtils:FNVHash("ShowCrosshair") then
		return false
	end
end

function UIManager:EnableFreeCam()
	if self.m_ActiveMode ~= EditorMode.Playing then
		return
	end

	local s_LocalPlayer = PlayerManager:GetLocalPlayer()

	-- Don't change to freecam if the player isnt alive, maybe add message saying so?
	if s_LocalPlayer == nil or s_LocalPlayer.soldier == nil then
		return
	end

	NetEvents:SendLocal('EnableInputRestriction')

	FreeCam:Enable()
	self:HideCrosshair()

	WebUI:BringToFront()
	WebUI:EnableMouse()
	self:SetEditorMode(EditorMode.Editor)

	self:DisableFreeCamMovement()
end

function UIManager:DisableFreeCam()
	if self.m_ActiveMode ~= EditorMode.Editor then
		return
	end

	NetEvents:SendLocal('DisableInputRestriction')
	FreeCam:Disable()
	self:ShowCrosshair()
	self:SetEditorMode(EditorMode.Playing)
	WebUI:DisableMouse()

	self:EnableFreeCamMovement()
end

function UIManager:OnUIReloaded()
	self:SetEditorMode(self.m_ActiveMode)
end

UIManager = UIManager()

return UIManager
