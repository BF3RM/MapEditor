---@class WeaponPlay
---Play of the weapon editor on the author's client: finds a place for the soldier, hands the input between the game and
---the panels, and goes back to the editor camera. Server side: ext/Server/WeaponPlay.lua.
WeaponPlay = class 'WeaponPlay'

---@enum WeaponPlayState
WeaponPlayState = {
	Off = 'off',
	-- Waiting for the server's soldier.
	Starting = 'starting',
	-- The game has the input.
	Game = 'game',
	-- The panels have the input. The soldier keeps the weapon.
	Editing = 'editing',
}

local PLACE_FLAGS = RayCastFlags.DontCheckCharacter | RayCastFlags.DontCheckRagdoll | RayCastFlags.DontCheckPhantoms
local GROUND_FLAGS = PLACE_FLAGS | RayCastFlags.DontCheckWater

local MAX_DROP = 2000.0
local SOLDIER_HEIGHT = 1.9
local SOLDIER_RADIUS = 0.45
local MAX_WATER_DEPTH = 0.8
local MIN_GROUND_NORMAL = 0.7

function WeaponPlay:__init()
	self:RegisterVars()

	Events:Subscribe('MapEditor:WeaponPlay', self, self.OnRequest)
	NetEvents:Subscribe('WeaponPlay:Reply', self, self.OnReply)
	Events:Subscribe('Level:Destroy', self, self.RegisterVars)
	Events:Subscribe('Player:Respawn', self, self.OnPlayerRespawn)
	Hooks:Install('UI:InputConceptEvent', 100, self, self.OnInputConcept)
end

function WeaponPlay:RegisterVars()
	self.m_State = WeaponPlayState.Off
	-- The state the author asked for. The change runs in OnUpdateInput, where UIManager changes modes too.
	self.m_Wanted = nil
	-- The author got a soldier. OnUpdateInput handles it.
	self.m_HasSpawned = false
	self.m_StartId = nil
end

function WeaponPlay:IsActive()
	return self.m_State == WeaponPlayState.Game or self.m_State == WeaponPlayState.Editing
end

function WeaponPlay:OnPlayerRespawn(p_Player)
	local s_LocalPlayer = PlayerManager:GetLocalPlayer()

	if s_LocalPlayer ~= nil and p_Player.id == s_LocalPlayer.id then
		self.m_HasSpawned = true
	end
end

function WeaponPlay:SetState(p_State)
	self.m_State = p_State
	WebUpdater:AddUpdate('WeaponPlayState', p_State)
end

-- ---------------------------------------------------------------------------------------------
-- Place

local function m_IsFree(p_From, p_To)
	return RaycastManager:Raycast(p_From, p_To, GROUND_FLAGS) == nil
end

---The ground below a point, when a soldier can stand there.
local function m_GroundBelow(p_Point)
	local s_Down = Vec3(p_Point.x, p_Point.y - MAX_DROP, p_Point.z)
	local s_Hit = RaycastManager:Raycast(p_Point, s_Down, GROUND_FLAGS)

	if s_Hit == nil or s_Hit.normal.y < MIN_GROUND_NORMAL then
		return nil
	end

	local s_Ground = s_Hit.position:Clone()
	local s_Water = RaycastManager:Raycast(p_Point, s_Down, PLACE_FLAGS)

	if s_Water ~= nil and s_Water.position.y - s_Ground.y > MAX_WATER_DEPTH then
		return nil
	end

	local s_Feet = s_Ground + Vec3(0, 0.1, 0)

	if not m_IsFree(s_Feet, s_Ground + Vec3(0, SOLDIER_HEIGHT, 0)) then
		return nil
	end

	local s_Chest = s_Ground + Vec3(0, SOLDIER_HEIGHT / 2, 0)

	for i = 0, 7 do
		local s_Angle = i * math.pi / 4
		local s_Side = Vec3(math.cos(s_Angle) * SOLDIER_RADIUS, 0, math.sin(s_Angle) * SOLDIER_RADIUS)

		if not m_IsFree(s_Chest, s_Chest + s_Side) then
			return nil
		end
	end

	return s_Feet
end

---A standing place below the camera, or close to it, that looks where the camera looks.
---@return LinearTransform|nil
local function m_FindPlace(p_Camera)
	local s_Origin = p_Camera.trans
	local s_Ground = m_GroundBelow(s_Origin)

	for _, l_Distance in ipairs({ 1.0, 2.0, 4.0 }) do
		for i = 0, 7 do
			local s_Angle = i * math.pi / 4
			local s_Point = s_Origin + Vec3(math.cos(s_Angle) * l_Distance, 0, math.sin(s_Angle) * l_Distance)

			if s_Ground == nil and m_IsFree(s_Origin, s_Point) then
				s_Ground = m_GroundBelow(s_Point)
			end
		end
	end

	if s_Ground == nil then
		return nil
	end

	-- A camera looks along its negative forward axis, a soldier along its positive one.
	local s_Forward = Vec3(-p_Camera.forward.x, 0, -p_Camera.forward.z)

	if s_Forward.magnitude < 0.01 then
		s_Forward = Vec3(p_Camera.up.x, 0, p_Camera.up.z)
	end

	s_Forward = s_Forward:Normalize()

	return LinearTransform(Vec3(s_Forward.z, 0, -s_Forward.x), Vec3(0, 1, 0), s_Forward, s_Ground)
end

-- ---------------------------------------------------------------------------------------------
-- Requests of the page

---{ op = 'start' | 'equip' | 'resume' | 'stop', weapon = { partition, instance, attachments } }
function WeaponPlay:OnRequest(p_Json)
	local s_Request = json.decode(p_Json)

	if s_Request.op == 'start' then
		self:Start(s_Request.id, s_Request.weapon)
	elseif s_Request.op == 'equip' then
		NetEvents:SendLocal('WeaponPlay:Equip', s_Request.id, json.encode(s_Request.weapon))
	else
		self.m_Wanted = s_Request.op == 'stop' and WeaponPlayState.Off or WeaponPlayState.Game
		WebUpdater:Reply(s_Request.id, {})
	end
end

function WeaponPlay:Start(p_Id, p_Weapon)
	if self.m_State ~= WeaponPlayState.Off then
		WebUpdater:Reply(p_Id, { error = 'Play is already running.' })
		return
	end

	local s_Place = m_FindPlace(ClientUtils:GetCameraTransform())

	if s_Place == nil then
		WebUpdater:Reply(p_Id, { error = 'There is no free ground below the camera. Move the camera and try again.' })
		return
	end

	self.m_HasSpawned = false
	-- A stop that arrived after the last Play had ended.
	self.m_Wanted = nil
	self.m_StartId = p_Id
	self:SetState(WeaponPlayState.Starting)
	NetEvents:SendLocal('WeaponPlay:Start', p_Id, json.encode(p_Weapon), s_Place)
end

function WeaponPlay:OnReply(p_Id, p_Error)
	if p_Id == self.m_StartId then
		self.m_StartId = nil

		if p_Error ~= nil then
			self:SetState(WeaponPlayState.Off)
		end
	end

	WebUpdater:Reply(p_Id, { error = p_Error })
end

-- ---------------------------------------------------------------------------------------------
-- Modes

---Called by UIManager in the input update, before its own keys.
---@return boolean handled true while Play decides what the editor keys do
function WeaponPlay:OnUpdateInput()
	if self.m_State == WeaponPlayState.Starting then
		if self.m_StartId == nil and self.m_HasSpawned then
			self.m_HasSpawned = false
			UIManager:DisableFreeCam()
			self:EnterGame()
		end

		return true
	end

	if not self:IsActive() then
		return false
	end

	local s_Wanted = self.m_Wanted
	self.m_Wanted = nil

	if s_Wanted == nil and InputManager:WentKeyDown(InputDeviceKeys.IDK_F1) then
		s_Wanted = self.m_State == WeaponPlayState.Game and WeaponPlayState.Editing or WeaponPlayState.Game
	end

	if s_Wanted == WeaponPlayState.Off then
		self:Stop()
	elseif s_Wanted == WeaponPlayState.Game and self.m_State == WeaponPlayState.Editing then
		UIManager:HidePanels()
		self:EnterGame()
	elseif s_Wanted == WeaponPlayState.Editing and self.m_State == WeaponPlayState.Game then
		UIManager:ShowPanels()
		self:SetState(WeaponPlayState.Editing)
	end

	return true
end

function WeaponPlay:EnterGame()
	-- The page shows only the Play hint over the game, without taking input.
	WebUI:Show()
	self:SetState(WeaponPlayState.Game)
end

function WeaponPlay:Stop()
	-- The editor camera takes over first, so the author never sees the soldier go.
	self.m_HasSpawned = false
	UIManager:EnterEditor()
	self:SetState(WeaponPlayState.Off)
	NetEvents:SendLocal('WeaponPlay:Stop')
end

---Escape in the game ends Play in place of opening the pause menu.
function WeaponPlay:OnInputConcept(p_Hook, p_EventType, p_Action)
	if self.m_State == WeaponPlayState.Game and p_Action == UIInputAction.UIInputAction_Menu then
		-- The release of an earlier Escape arrives only when the game gets the input back.
		if p_EventType == UIInputActionEventType.UIInputActionEventType_Pressed then
			self.m_Wanted = WeaponPlayState.Off
		end

		p_Hook:Return()
	end
end

WeaponPlay = WeaponPlay()

return WeaponPlay
