---@class Editor
---@overload fun():Editor
Editor = class 'Editor'

local m_Logger = Logger("Editor", false)

local MAX_CAST_DISTANCE = 10000
local FALLBACK_DISTANCE = 10

function Editor:__init()
	m_Logger:Write("Initializing EditorClient")
	self:RegisterVars()
end

function Editor:RegisterVars()
	self.m_PendingRaycast = false

	self.m_CameraTransform = nil
	--self.m_LevelLoaded = false
end

function Editor:OnEngineMessage(p_Message)
	if p_Message.type == MessageType.ClientLevelFinalizedMessage then
		InstanceParser:FillVariations()
		self:InitializeUIData()
	end

	if p_Message.type == MessageType.ClientCharacterLocalPlayerSetMessage then
		local s_LocalPlayer = PlayerManager:GetLocalPlayer()

		if s_LocalPlayer == nil then
			m_Logger:Error("Local player is nil")
			return
		end

		--- Client requests all updates that the server has.
		NetEvents:SendLocal("ProjectManager:RequestProjectHeaders") -- Todo: move this to other class
		NetEvents:SendLocal("ProjectManager:RequestProjectHeaderUpdate") -- Todo: move this to other class
		WebUpdater:AddUpdate('SetPlayerName', s_LocalPlayer.name)
		m_Logger:Write("Set player name to: " .. s_LocalPlayer.name)
	end
end

function Editor:OnUpdatePassPreSim()
	-- Raycast has to be done in update
	self:Raycast()
end

function Editor:OnDrawHud()
	if FreeCam:GetCameraMode() == CameraMode.FreeCam and self:CameraHasMoved() == true then
		self:UpdateCameraTransform()
	end
end

function Editor:Raycast()
	if not self.m_PendingRaycast then
		return
	end

	local s_Transform = ClientUtils:GetCameraTransform()

	if s_Transform == nil then return end

	local s_Direction = self.m_PendingRaycast.direction

	if self.m_PendingRaycast.type == RaycastType.Camera then
		s_Direction = Vec3(s_Transform.forward.x * -1, s_Transform.forward.y * -1, s_Transform.forward.z * -1)
	end


	if s_Transform.trans == Vec3(0, 0, 0) then -- Camera is below the ground. Creating an entity here would be useless.
		return
	end

	-- The freeCam transform is inverted. Invert it back
	local s_CastPosition = Vec3(s_Transform.trans.x + (s_Direction.x * MAX_CAST_DISTANCE),
								s_Transform.trans.y + (s_Direction.y * MAX_CAST_DISTANCE),
								s_Transform.trans.z + (s_Direction.z * MAX_CAST_DISTANCE))

	local s_Raycast = RaycastManager:Raycast(s_Transform.trans, s_CastPosition, 2)

	if s_Raycast ~= nil then
		s_Transform.trans = s_Raycast.position
	else
		-- Raycast didn't hit anything. Spawn it in front of the player instead.
		s_Transform.trans = Vec3(s_Transform.trans.x + (s_Direction.x * FALLBACK_DISTANCE),
							s_Transform.trans.y + (s_Direction.y * FALLBACK_DISTANCE),
							s_Transform.trans.z + (s_Direction.z * FALLBACK_DISTANCE))
	end

	if self.m_PendingRaycast.type == RaycastType.Camera then
		-- Dedup: this now fires every frame the camera moves, and only the latest position
		-- matters. Without dedup it floods the (throttled) WebUI queue and starves the spawn
		-- response, so blueprints appeared not to spawn at all.
		WebUpdater:AddUpdate('SetRaycastPosition', s_Transform.trans, true)
	end

	if self.m_PendingRaycast.type == RaycastType.Mouse then
		WebUpdater:AddUpdate('SetScreenToWorldPosition', {
			type = "SetScreenToWorldPosition",
			position = s_Transform.trans
		}, true)
	end

	self.m_PendingRaycast = false
end

function Editor:OnControlUpdate()
	-- Recalculate camera raycast when the camera moves
	Editor:SetPendingRaycast(RaycastType.Camera)
end

function Editor:CameraHasMoved()
	-- IMPORTANT (Gameface): GetCameraTransform() returns a NEW object each frame, and
	-- `~=` compares by REFERENCE, so the old code was always true -> it fired
	-- WebUI:ExecuteJS every single frame (60/s), flooding Gameface and making it drop
	-- UI clicks (tree/slider). Compare by VALUE with a small threshold instead.
	local s_New = ClientUtils:GetCameraTransform()
	if s_New == nil then
		return false
	end
	if self.m_CameraTransform == nil then
		return true
	end
	local a = self.m_CameraTransform.trans
	local b = s_New.trans
	local f1 = self.m_CameraTransform.forward
	local f2 = s_New.forward
	local dPos = math.abs(a.x - b.x) + math.abs(a.y - b.y) + math.abs(a.z - b.z)
	local dRot = math.abs(f1.x - f2.x) + math.abs(f1.y - f2.y) + math.abs(f1.z - f2.z)
	return dPos > 0.0005 or dRot > 0.0005
end

function Editor:UpdateCameraTransform()
	local s_Transform = ClientUtils:GetCameraTransform()
	---@cast s_Transform -LinearTransform, -nil, +table
	--WebUpdater:AddUpdate('UpdateCameraTransform', s_Transform, true)
	--[[
		JSON encoded so it's faster to parse
	--]]
	-- Send the REAL render FOV along with the transform so the WebUI's picking camera matches
	-- the actual view (it's per-user: 55 * fovMultiplier). Without this the pick ray diverged
	-- off-centre and hover/click landed on the wrong object.
	local s_Fov = 55.0
	if FreeCam ~= nil and FreeCam.GetCameraFOV ~= nil then
		s_Fov = FreeCam:GetCameraFOV() or 55.0
	end
	-- Only push once the web APP is ready (not merely booted): while the page is still
	-- parsing its bundles, ExecuteJS calls pile up and all fire the moment it finishes —
	-- a burst of scripts against a half-initialized app, right when the lazy-boot editor
	-- appears (suspected freeze contributor).
	if WebUpdater ~= nil and WebUpdater.m_IsUIReady then
		WebUI:ExecuteJS(string.format('editor.threeManager.updateCameraTransform(JSON.parse(\'%s\'), %s)', json.encode(s_Transform), tostring(s_Fov)))
	end
	self.m_CameraTransform = s_Transform
end

function Editor:SetPendingRaycast(p_Type, p_Direction)
	self.m_PendingRaycast = {
		type = p_Type,
		direction = p_Direction
	}
end

function Editor:InitializeUIData(p_CommandActionResults)
	if p_CommandActionResults == nil then
		p_CommandActionResults = {}
	end

	local s_LevelDatas = InstanceParser:GetLevelDatas()
	local s_LocalPlayer = PlayerManager:GetLocalPlayer()

	if s_LocalPlayer ~= nil then
		WebUpdater:AddUpdate('SetPlayerName', s_LocalPlayer.name)
	end

	for _, l_LevelData in pairs(s_LevelDatas) do
		WebUpdater:AddUpdate('LoadLevel', json.encode(l_LevelData))
	end

	WebUpdater:AddUpdate('RegisterBlueprints', json.encode(InstanceParser.m_Blueprints))

	-- Editor knobs the WebUI has to agree with the ext on. The component allowlist is the one that
	-- matters: the ext refuses an "add component" of any other type (EBXManager:RefuseAdd), so
	-- the inspector offers exactly the types the realm will build rather than a refused edit.
	local s_AllowedTypes = {}

	for l_TypeName, l_Allowed in pairs(ME_CONFIG.COMPONENT_ADD_ALLOWED or {}) do
		if l_Allowed then
			s_AllowedTypes[#s_AllowedTypes + 1] = tostring(l_TypeName)
		end
	end

	table.sort(s_AllowedTypes)

	-- Member types an editor-authored asset may carry (AssetFactory:IsMemberAllowed): the component
	-- allowlist plus ASSET_MEMBER_ALLOWED. References (ReferenceObjectData and subtypes) are always
	-- allowed and are not listed.
	local s_AssetTypes, s_Seen = {}, {}

	for _, l_Table in ipairs({ ME_CONFIG.COMPONENT_ADD_ALLOWED or {}, ME_CONFIG.ASSET_MEMBER_ALLOWED or {} }) do
		for l_TypeName, l_Allowed in pairs(l_Table) do
			if l_Allowed and not s_Seen[l_TypeName] then
				s_Seen[l_TypeName] = true
				s_AssetTypes[#s_AssetTypes + 1] = tostring(l_TypeName)
			end
		end
	end

	table.sort(s_AssetTypes)
	WebUpdater:AddUpdate('SetEditorConfig', {
		componentAddAllowed = s_AllowedTypes,
		componentAddUnrestricted = ME_CONFIG.COMPONENT_ADD_UNRESTRICTED == true,
		assetMemberAllowed = s_AssetTypes,
		componentAddDefaultRealm = ME_CONFIG.COMPONENT_ADD_DEFAULT_REALM or {},
	})

	for _, l_CommandActionResult in ipairs(p_CommandActionResults) do
		WebUpdater:AddResponse(l_CommandActionResult)
	end

	-- A prefab can tag an existing object after its spawn response was recorded, before F1 opens the UI.
	if UIManager.m_WebUIBooted then
		local s_Tags = {}
		for _, l_Object in pairs(GameObjectManager.m_GameObjects) do
			if l_Object.prefab and not l_Object.isDeleted then
				s_Tags[#s_Tags + 1] = { guid = tostring(l_Object.guid), prefab = l_Object.prefab }
			end
		end

		if #s_Tags > 0 then
			WebUpdater:AddUpdate('SetPrefabTags', s_Tags)
		end
	end

	NetEvents:SendLocal("ProjectManager:RequestProjectHeaders") -- Todo: move this to other class
	NetEvents:SendLocal("ProjectManager:RequestProjectHeaderUpdate") -- Todo: move this to other class
	self:UpdateCameraTransform()
end

Editor = Editor()

return Editor
