---@class DevVehicleHarness
---Dev-only RCON verbs for vehicle parts (registered with the rest of the harness, ME_CONFIG.DEV_RCON_HARNESS):
---
---  mapeditor.vehicle components <bpName>          chassis tree of a loaded vehicle (the part picker's data)
---  mapeditor.vehicle edit <bpName> <opsJson>      VehiclePartManager:Edit (one new layer version)
---  mapeditor.vehicle describe <bpName>            what the engine holds: chassis guid + its component types
---  mapeditor.vehicle layer                        the whole parts layer
---  mapeditor.vehicle entities <objectGuid>        live entity types of a placed vehicle + which part data built one
---  mapeditor.vehicle drive <objectGuid> <throttle> [seconds] [pitch]
---                                                 a bot drives it (seat 0, throttle held), sampled 4x a second
---  mapeditor.vehicle track                        the samples of the last drive: t, pos, speed, climb
---  mapeditor.vehicle stop                         release the throttle, take the bot out
---
---The drive is how "does the bike generate lift" is measured with no client: a server-side bot player
---(PlayerManager:CreatePlayer + EntryInput, as fun-bots drives vehicles) holds the throttle, and the
---vehicle entity's transform is sampled. Altitude above the start and the vertical speed at a given
---ground speed are compared between a stock vehicle and one carrying wings.
DevVehicleHarness = class 'DevVehicleHarness'

local m_Logger = Logger('DevVehicleHarness', true)

local SAMPLE_EVERY = 0.25

local function Reply(p_Table)
	local s_Ok, s_Json = pcall(function() return json.encode(p_Table) end)

	if not s_Ok then
		return { 'EncodeError', tostring(s_Json) }
	end

	return { 'OK', s_Json }
end

local function Fail(p_Message)
	return { 'Error', tostring(p_Message) }
end

local function V(p_V)
	return p_V and { x = p_V.x, y = p_V.y, z = p_V.z } or nil
end

function DevVehicleHarness:__init()
	self.m_Bot = nil
	self.m_Input = nil
	self.m_Drive = nil
	self.m_Samples = {}
end

---The live vehicle entity (ServerVehicleEntity) of a placed object.
local function VehicleEntityOf(p_GameObject)
	for _, l_GE in pairs(p_GameObject and p_GameObject.gameEntities or {}) do
		if l_GE ~= nil and l_GE.entity ~= nil and type(l_GE.typeName) == 'string' and
			l_GE.typeName:find('VehicleEntity') ~= nil then
			return l_GE.entity
		end
	end

	return nil
end

function DevVehicleHarness:Register(p_Harness)
	self.m_Harness = p_Harness
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)

	p_Harness:Register('mapeditor.vehicle', function(_, p_Args)
		local s_Verb = p_Args[1]

		if s_Verb == 'components' then
			return Reply(VehiclePartManager:Components(p_Args[2]))
		elseif s_Verb == 'edit' then
			local s_Ops = json.decode(p_Args[3] or '[]')
			local s_Entry, s_Err, s_Info = VehiclePartManager:Edit(p_Args[2], s_Ops, 'harness')

			if s_Entry == nil then
				return Fail(s_Err)
			end

			return Reply({ version = s_Entry.version, parts = #s_Entry.parts, info = s_Info,
				instanceGuid = s_Entry.instanceGuid })
		elseif s_Verb == 'describe' then
			local s_Ref, s_Err = VehiclePartManager:ResolveVehicle(p_Args[2])

			if s_Ref == nil then
				return Fail(s_Err)
			end

			return Reply(VehicleParts:Describe(s_Ref.instanceGuid))
		elseif s_Verb == 'layer' then
			return Reply(VehicleParts:Entries())
		elseif s_Verb == 'entities' then
			return Reply(self:Entities(p_Args[2]))
		elseif s_Verb == 'drive' then
			return self:Drive(p_Args[2], tonumber(p_Args[3]) or 1.0, tonumber(p_Args[4]) or 10, tonumber(p_Args[5]) or 0)
		elseif s_Verb == 'track' then
			return Reply({ driving = self.m_Drive ~= nil, samples = self.m_Samples })
		elseif s_Verb == 'stop' then
			self:StopDrive('stopped')
			return Reply({ stopped = true })
		end

		return Fail('usage: mapeditor.vehicle components|edit|describe|layer|entities|drive|track|stop ...')
	end)
end

function DevVehicleHarness:Entities(p_Guid)
	local s_GO = GameObjectManager.m_GameObjects[tostring(p_Guid)]

	if s_GO == nil then
		return { error = 'no object ' .. tostring(p_Guid) }
	end

	local s_Types, s_FromParts, s_Total = {}, {}, 0
	local s_Owned = VehicleParts.m_Owned

	for _, l_GE in pairs(s_GO.gameEntities or {}) do
		if l_GE ~= nil then
			s_Total = s_Total + 1
			local s_Type = tostring(l_GE.typeName)
			s_Types[s_Type] = (s_Types[s_Type] or 0) + 1

			local s_DataGuid = nil
			pcall(function() s_DataGuid = tostring(l_GE.entity.data.instanceGuid):upper() end)

			if s_DataGuid ~= nil and s_Owned[s_DataGuid] then
				s_FromParts[#s_FromParts + 1] = s_Type .. ':' .. s_DataGuid
			end
		end
	end

	local s_Vehicle = VehicleEntityOf(s_GO)
	local s_Pos = nil
	pcall(function() s_Pos = V(SpatialEntity(s_Vehicle).transform.trans) end)

	return { total = s_Total, types = s_Types, fromParts = s_FromParts, vehiclePos = s_Pos }
end

function DevVehicleHarness:EnsureBot(p_Transform)
	if self.m_Bot ~= nil then
		local s_Alive = false
		pcall(function() s_Alive = self.m_Bot.soldier ~= nil end)

		if s_Alive then
			return self.m_Bot
		end
	end

	if self.m_Bot == nil then
		self.m_Bot = PlayerManager:GetPlayerByName('partsbot') or PlayerManager:CreatePlayer('partsbot', TeamId.Team1, SquadId.SquadNone)

		if self.m_Bot == nil then
			return nil, 'CreatePlayer refused'
		end

		self.m_Input = EntryInput()
		self.m_Input.deltaTime = 1.0 / SharedUtils:GetTickrate()
		self.m_Input.flags = EntryInputFlags.AuthoritativeAiming
		self.m_Bot.input = self.m_Input
	end

	local s_Kit = ResourceManager:SearchForDataContainer('Characters/Soldiers/MpSoldier')

	if s_Kit == nil then
		return nil, 'no MpSoldier blueprint'
	end

	self.m_Bot.selectedKit = s_Kit
	local s_Soldier = self.m_Bot:CreateSoldier(s_Kit, p_Transform)

	if s_Soldier == nil then
		return nil, 'CreateSoldier failed'
	end

	self.m_Bot:SpawnSoldierAt(s_Soldier, p_Transform, CharacterPoseType.CharacterPoseType_Stand)

	return self.m_Bot
end

function DevVehicleHarness:Drive(p_Guid, p_Throttle, p_Seconds, p_Pitch)
	local s_GO = GameObjectManager.m_GameObjects[tostring(p_Guid)]
	local s_Vehicle = VehicleEntityOf(s_GO)

	if s_Vehicle == nil then
		return Fail('no live vehicle entity on ' .. tostring(p_Guid))
	end

	local s_At = LinearTransform()
	pcall(function() s_At.trans = SpatialEntity(s_Vehicle).transform.trans + Vec3(3, 1, 0) end)

	local s_Bot, s_Err = self:EnsureBot(s_At)

	if s_Bot == nil then
		return Fail(s_Err)
	end

	local s_Ok, s_EnterErr = pcall(function() s_Bot:EnterVehicle(s_Vehicle, 0) end)

	if not s_Ok then
		return Fail('EnterVehicle: ' .. tostring(s_EnterErr))
	end

	local s_Start = nil
	pcall(function() s_Start = SpatialEntity(s_Vehicle).transform.trans end)

	self.m_Samples = {}
	self.m_Drive = { guid = tostring(p_Guid), vehicle = s_Vehicle, throttle = p_Throttle, pitch = p_Pitch, left = p_Seconds, t = 0,
		next = 0, start = s_Start, last = nil }

	return Reply({ driving = true, start = V(s_Start), seconds = p_Seconds })
end

function DevVehicleHarness:StopDrive(p_Why)
	if self.m_Input ~= nil then
		pcall(function()
			self.m_Input:SetLevel(EntryInputActionEnum.EIAThrottle, 0.0)
			self.m_Input:SetLevel(EntryInputActionEnum.EIAPitch, 0.0)
		end)
	end

	if self.m_Bot ~= nil then
		pcall(function() self.m_Bot:ExitVehicle(true, false) end)
	end

	if self.m_Drive ~= nil then
		m_Logger:Write('drive ended (' .. tostring(p_Why) .. ') after ' .. #self.m_Samples .. ' samples')
	end

	self.m_Drive = nil
end

function DevVehicleHarness:OnEngineUpdate(p_Delta)
	local s_Drive = self.m_Drive

	if s_Drive == nil then
		return
	end

	pcall(function()
		self.m_Input:SetLevel(EntryInputActionEnum.EIAThrottle, s_Drive.throttle)
		self.m_Input:SetLevel(EntryInputActionEnum.EIAPitch, s_Drive.pitch)
	end)

	s_Drive.t = s_Drive.t + p_Delta
	s_Drive.left = s_Drive.left - p_Delta

	if s_Drive.t >= s_Drive.next then
		s_Drive.next = s_Drive.next + SAMPLE_EVERY

		-- Re-resolve through the GameObject every sample: a held entity handle outlives a respawn or
		-- re-instantiate, and reading a dead one is a native error.
		local s_Vehicle = VehicleEntityOf(GameObjectManager.m_GameObjects[s_Drive.guid])

		if s_Vehicle == nil then
			self:StopDrive('vehicle gone (no live vehicle entity on ' .. s_Drive.guid .. ')')
			return
		end

		s_Drive.vehicle = s_Vehicle
		local s_Pos = SpatialEntity(s_Vehicle).transform.trans

		local s_Speed, s_Climb = 0, 0

		if s_Drive.last ~= nil then
			local s_D = s_Pos - s_Drive.last
			s_Speed = math.sqrt(s_D.x * s_D.x + s_D.z * s_D.z) / SAMPLE_EVERY
			s_Climb = s_D.y / SAMPLE_EVERY
		end

		s_Drive.last = s_Pos
		self.m_Samples[#self.m_Samples + 1] = { t = math.floor(s_Drive.t * 100 + 0.5) / 100,
			y = s_Pos.y, dy = s_Drive.start and (s_Pos.y - s_Drive.start.y) or nil,
			speed = math.floor(s_Speed * 100 + 0.5) / 100, climb = math.floor(s_Climb * 100 + 0.5) / 100,
			x = s_Pos.x, z = s_Pos.z }
	end

	if s_Drive.left <= 0 then
		self:StopDrive('time')
	end
end

DevVehicleHarness = DevVehicleHarness()

return DevVehicleHarness
