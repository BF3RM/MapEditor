---@class Editor
---@overload fun():Editor
Editor = class 'Editor'

local m_Logger = Logger("Editor", false)

local MAX_CAST_DISTANCE = 10000
local FALLBACK_DISTANCE = 10
local VIEW_FLAGS = RayCastFlags.DontCheckCharacter | RayCastFlags.DontCheckRagdoll | RayCastFlags.DontCheckPhantoms
-- In degrees, the first free one is taken.
local VIEW_PITCHES = { -25, -45, -70 }
local VIEW_TURNS = { 0, 45, -45, 90, -90, 135, -135, 180 }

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
		self:SetPendingRaycast(RaycastType.Camera)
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
		s_Direction = LevelView:GetDirection(s_Transform)
	end


	if s_Transform.trans == Vec3(0, 0, 0) then -- Camera is below the ground. Creating an entity here would be useless.
		return
	end

	s_Transform.trans = self:PointOnRay(s_Transform.trans, s_Direction)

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

---Where an object goes that is placed along a ray: on the first surface, or in front of the camera when there is none.
---@param p_From Vec3
---@param p_Direction Vec3
---@return Vec3, Vec3|nil the normal of the surface
function Editor:PointOnRay(p_From, p_Direction)
	local s_Hit = RaycastManager:Raycast(p_From, p_From + p_Direction * MAX_CAST_DISTANCE, 2)

	if s_Hit == nil then
		return p_From + p_Direction * FALLBACK_DISTANCE
	end

	return s_Hit.position, s_Hit.normal
end

---The WebUI asks for the point under the pointer. It sends the ray of the player's camera, and the pointer can be over
---another of the four views. No position when it is between them, and no normal when the point is on no surface.
---@param p_Json string { id, direction }
function Editor:OnLevelPoint(p_Json)
	local s_Request = json.decode(p_Json)
	local s_Camera = ClientUtils:GetCameraTransform()
	local s_Direction = s_Request.direction
	s_Direction = Vec3(s_Direction.x, s_Direction.y, s_Direction.z)

	local s_Eye, s_X, s_Y = LevelView:FindCursor(s_Camera.trans, s_Direction)

	if s_Eye == nil then
		WebUpdater:Reply(s_Request.id, {})
		return
	end

	local s_Point, s_Normal = self:PointOnRay(LevelView:GetRay(s_Eye, s_X, s_Y))
	WebUpdater:Reply(s_Request.id, {
		position = { x = s_Point.x, y = s_Point.y, z = s_Point.z },
		normal = s_Normal and { x = s_Normal.x, y = s_Normal.y, z = s_Normal.z } or nil
	})
end

---The WebUI asks for angles from which nothing stands between the camera and a sphere, near the present angle.
---@param p_Json string { id, point, radius, distance }
function Editor:OnFreeView(p_Json)
	local s_Request = json.decode(p_Json)
	local s_Point = Vec3(s_Request.point.x, s_Request.point.y, s_Request.point.z)
	local s_Back = ClientUtils:GetCameraTransform().forward
	local s_Yaw = math.deg(math.atan(s_Back.x, s_Back.z))

	for _, l_Pitch in ipairs(VIEW_PITCHES) do
		for _, l_Turn in ipairs(VIEW_TURNS) do
			local s_Pitch, s_Turned = math.rad(l_Pitch), math.rad(s_Yaw + l_Turn)
			local s_Direction = Vec3(math.sin(s_Turned) * math.cos(s_Pitch), -math.sin(s_Pitch),
				math.cos(s_Turned) * math.cos(s_Pitch))
			local s_Edge = s_Point + s_Direction * s_Request.radius
			local s_Eye = s_Point + s_Direction * s_Request.distance

			-- Both ways, because a ray that starts inside of an object does not hit it.
			if RaycastManager:Raycast(s_Edge, s_Eye, VIEW_FLAGS) == nil and
				RaycastManager:Raycast(s_Eye, s_Edge, VIEW_FLAGS) == nil then
				WebUpdater:Reply(s_Request.id, { pitch = l_Pitch, yaw = s_Yaw + l_Turn })
				return
			end
		end
	end

	WebUpdater:Reply(s_Request.id, { pitch = VIEW_PITCHES[1], yaw = s_Yaw })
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
		self.m_CameraTransform = s_Transform
	end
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

	NetEvents:SendLocal("ProjectManager:RequestProjectHeaders") -- Todo: move this to other class
	NetEvents:SendLocal("ProjectManager:RequestProjectHeaderUpdate") -- Todo: move this to other class
	-- A new page does not have the camera that the last page got.
	self.m_CameraTransform = nil
	self:UpdateCameraTransform()
end

Editor = Editor()

return Editor
