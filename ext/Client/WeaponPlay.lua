---@class WeaponPlay
---Play of the weapon editor on the author's client: finds a place for the soldier. PlayMode hands the input between the
---game and the panels. Server side: ext/Server/WeaponPlay.lua.
WeaponPlay = class 'WeaponPlay'

local PLACE_FLAGS = RayCastFlags.DontCheckCharacter | RayCastFlags.DontCheckRagdoll | RayCastFlags.DontCheckPhantoms
local GROUND_FLAGS = PLACE_FLAGS | RayCastFlags.DontCheckWater

local MAX_DROP = 2000.0
local SOLDIER_HEIGHT = 1.9
local SOLDIER_RADIUS = 0.45
local MAX_WATER_DEPTH = 0.8
local MIN_GROUND_NORMAL = 0.7

function WeaponPlay:__init()
	-- The page update with the state of this Play.
	self.m_StateUpdate = 'WeaponPlayState'

	Events:Subscribe('MapEditor:WeaponPlay', self, self.OnRequest)
	NetEvents:Subscribe('WeaponPlay:Reply', PlayMode, PlayMode.OnReply)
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
		PlayMode:OnRequest(s_Request)
	end
end

function WeaponPlay:Start(p_Id, p_Weapon)
	local s_Place = m_FindPlace(ClientUtils:GetCameraTransform())

	if s_Place == nil then
		WebUpdater:Reply(p_Id, { error = 'There is no free ground below the camera. Move the camera and try again.' })
	elseif PlayMode:Start(self, p_Id) then
		NetEvents:SendLocal('WeaponPlay:Start', p_Id, json.encode(p_Weapon), s_Place)
	end
end

function WeaponPlay:OnPlayStopped()
	NetEvents:SendLocal('WeaponPlay:Stop')
end

WeaponPlay = WeaponPlay()

return WeaponPlay
