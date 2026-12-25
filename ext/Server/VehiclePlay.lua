---@class VehiclePlay
---Play of the vehicle editor: a vehicle for one author at a free place before the editor camera, with the author in it.
---The author's own soldier is put back when Play ends. Client side: ext/Client/VehiclePlay.lua.
VehiclePlay = class 'VehiclePlay'

local AuthorSoldier = require 'AuthorSoldier'
local EbxEdits = require '__shared/EbxEdits'

local m_Logger = Logger("VehiclePlay", false)

local RESPAWN_DELAY = 2.0
local INFO_INTERVAL = 0.2
-- A client turns the upgrades of a player on when it sees him enter.
local ENTER_DELAY = 0.3

local SOLID = RayCastFlags.DontCheckCharacter | RayCastFlags.DontCheckRagdoll | RayCastFlags.DontCheckPhantoms
local GROUND = SOLID | RayCastFlags.DontCheckWater
local MAX_DROP = 2000.0
local MAX_SLOPE = 0.25
local MIN_WATER_DEPTH = 1.5
local MARGIN = 1.0

-- A jet starts in the air, because few places have a runway.
local AIR_HEIGHT = 250.0
local AIR_SPEED = 90.0

local SHOT_DISTANCE = 40.0
local MIN_SHOT_DISTANCE = 3.0
local SHOT_TIMEOUT = 6.0
-- An explosion does its damage after its projectile is gone.
local DAMAGE_DELAY = 0.3
-- Shares of the height of a vehicle, the middle first.
local AIM_HEIGHTS = { 0.5, 0.4, 0.3, 0.2, 0.6, 0.7, 0.8 }

function VehiclePlay:__init()
	self:RegisterVars()
	self.m_TimeScale = 1

	NetEvents:Subscribe('VehiclePlay:Request', self, self.OnRequest)
	NetEvents:Subscribe('VehiclePlay:Stop', self, self.OnStop)
	Events:Subscribe('Engine:Update', self, self.OnUpdate)
	Events:Subscribe('Player:Left', self, self.OnPlayerLeft)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Extension:Unloading', self, self.OnUnloading)
end

function VehiclePlay:RegisterVars()
	-- Player id -> what the author plays:
	--   own, original: { vehicle or blueprint, entity, bus }. vehicle is { partition, instance } of the blueprint.
	--   entity is nil while it is destroyed. original is nil until the author compares.
	--   sitsIn: 'own' or 'original'. seat: the last seat of the author. start: where a fresh vehicle stands.
	--   buses: the entity buses of the vehicles so far. Their wrecks have them as parents.
	--   seats: who sat where, while TakeAway has the vehicles removed.
	--   previous: the soldier the author had, or nil.
	--   upgrades: the identifiers of those that the author has in Play. unlocks: what he had before.
	self.m_Sessions = {}
	-- { player, reply, played, entity, before, left }
	self.m_Shots = {}
	-- True between TakeAway and PutBack.
	self.m_IsAway = false
end

-- ---------------------------------------------------------------------------------------------
-- Place

local function m_Hit(p_From, p_To, p_Flags)
	return RaycastManager:CollisionRaycast(p_From, p_To, 1, 0, p_Flags)[1]
end

local function m_HeightBelow(p_Point, p_Flags)
	local s_Hit = m_Hit(p_Point, Vec3(p_Point.x, p_Point.y - MAX_DROP, p_Point.z), p_Flags)

	return s_Hit and s_Hit.position.y
end

---The transform of a vehicle that stands on the ground, or floats, below a point.
---@param p_Bounds AABB of the vehicle, from its own origin
---@return LinearTransform|nil nil when it does not fit there
local function m_Stand(p_Point, p_Forward, p_Bounds, p_IsBoat)
	local s_Left = Vec3(p_Forward.z, 0, -p_Forward.x)
	local s_Height = m_HeightBelow(p_Point, p_IsBoat and SOLID or GROUND)

	if s_Height == nil then
		return nil
	end

	local s_Floor = m_HeightBelow(p_Point, GROUND)
	local s_Water = m_HeightBelow(p_Point, SOLID)
	local s_Depth = s_Water - (s_Floor or -math.huge)

	if p_IsBoat and s_Depth < MIN_WATER_DEPTH or not p_IsBoat and s_Depth > 0.5 then
		return nil
	end

	local s_Ground = Vec3(p_Point.x, s_Height, p_Point.z)
	local s_Size = p_Bounds.max - p_Bounds.min
	local s_Middle = s_Ground + Vec3(0, s_Size.y / 2 + 0.5, 0)

	for _, l_Side in ipairs({ { 1, 1 }, { 1, -1 }, { -1, 1 }, { -1, -1 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } }) do
		local s_Way = s_Left * (l_Side[1] * (s_Size.x / 2 + MARGIN)) + p_Forward * (l_Side[2] * (s_Size.z / 2 + MARGIN))
		local s_Edge = s_Middle + s_Way
		local s_EdgeHeight = m_HeightBelow(s_Edge, p_IsBoat and SOLID or GROUND)

		if m_Hit(s_Middle, s_Edge, SOLID) ~= nil or s_EdgeHeight == nil or
			math.abs(s_EdgeHeight - s_Height) > s_Way.magnitude * MAX_SLOPE then
			return nil
		end
	end

	return LinearTransform(s_Left, Vec3(0, 1, 0), p_Forward, s_Ground - Vec3(0, p_Bounds.min.y - 0.2, 0))
end

---A free place at a point or close to it, with nothing between it and p_From.
---@return LinearTransform|nil
local function m_FindAround(p_From, p_Point, p_Forward, p_Bounds, p_Kind)
	local s_Length = p_Bounds.max.z - p_Bounds.min.z

	for l_Ring = 0, 6 do
		for i = 0, l_Ring == 0 and 0 or 11 do
			local s_Angle = i * math.pi / 6
			local s_Point = p_Point + Vec3(math.cos(s_Angle), 0, math.sin(s_Angle)) * (l_Ring * s_Length)

			if m_Hit(p_From, s_Point, SOLID) == nil then
				local s_Place = m_Stand(s_Point, p_Forward, p_Bounds, p_Kind == 'boat')

				if s_Place ~= nil then
					return s_Place
				end
			end
		end
	end

	return nil
end

---A free place where vehicles spawn in this level: those of this vehicle first, then the nearest ones.
---@return LinearTransform|nil
local function m_FindSpawn(p_From, p_Forward, p_Vehicle, p_Bounds, p_Kind)
	local s_Instance = tostring(p_Vehicle.instance):lower()
	local s_Spawns = {}

	for _, l_Place in ipairs(VehicleRecords:Places()) do
		local s_Point = Vec3(l_Place.at[1], l_Place.at[2] + 2, l_Place.at[3])
		table.insert(s_Spawns, { point = s_Point, distance = (s_Point - p_From).magnitude,
			isOwn = l_Place.vehicle.instance == s_Instance })
	end

	table.sort(s_Spawns, function(p_A, p_B)
		if p_A.isOwn ~= p_B.isOwn then
			return p_A.isOwn
		end

		return p_A.distance < p_B.distance
	end)

	for _, l_Spawn in ipairs(s_Spawns) do
		local s_Place = m_FindAround(l_Spawn.point, l_Spawn.point, p_Forward, p_Bounds, p_Kind)

		if s_Place ~= nil then
			return s_Place
		end
	end

	return nil
end

---A free place before the camera, or close to it, that looks where the camera looks. Without one it is where vehicles spawn.
---@return LinearTransform|nil
local function m_FindPlace(p_Camera, p_Vehicle, p_Bounds, p_Kind)
	-- A camera looks along its negative forward axis, a vehicle drives along its positive one.
	local s_Forward = Vec3(-p_Camera.forward.x, 0, -p_Camera.forward.z)

	if s_Forward.magnitude < 0.01 then
		s_Forward = Vec3(p_Camera.up.x, 0, p_Camera.up.z)
	end

	s_Forward = s_Forward:Normalize()

	local s_Length = p_Bounds.max.z - p_Bounds.min.z

	if p_Kind == 'jet' then
		local s_Height = m_HeightBelow(p_Camera.trans, SOLID) or p_Camera.trans.y

		return LinearTransform(Vec3(s_Forward.z, 0, -s_Forward.x), Vec3(0, 1, 0), s_Forward,
			Vec3(p_Camera.trans.x, s_Height + AIR_HEIGHT, p_Camera.trans.z))
	end

	return m_FindAround(p_Camera.trans, p_Camera.trans + s_Forward * (s_Length / 2 + 6), s_Forward, p_Bounds, p_Kind) or
		m_FindSpawn(p_Camera.trans, s_Forward, p_Vehicle, p_Bounds, p_Kind)
end

-- ---------------------------------------------------------------------------------------------
-- Vehicles

---@return ControllableEntity|nil
function VehiclePlay.NewVehicle(p_Blueprint, p_Transform)
	local s_Params = EntityCreationParams()
	s_Params.transform = p_Transform
	s_Params.networked = true

	local s_Bus = EntityManager:CreateEntitiesFromBlueprint(p_Blueprint, s_Params)
	local s_Vehicle

	for _, l_Entity in ipairs(s_Bus and s_Bus.entities or {}) do
		l_Entity:Init(Realm.Realm_Server, true)

		if l_Entity:Is('ServerVehicleEntity') then
			s_Vehicle = ControllableEntity(l_Entity)
		end
	end

	return s_Vehicle
end

local function m_EntitiesOf(p_Type, p_Test)
	local s_Found = {}
	local s_Iterator = EntityManager:GetIterator(p_Type)
	local s_Entity = s_Iterator:Next()

	while s_Entity ~= nil do
		if p_Test(s_Entity) then
			table.insert(s_Found, s_Entity)
		end

		s_Entity = s_Iterator:Next()
	end

	return s_Found
end

---The vehicle that the author sits in or sat in last, or nil when it is destroyed.
local function m_Current(p_Session)
	return p_Session[p_Session.sitsIn].entity
end

---Removes the vehicles of a session and their wrecks.
---@return table seats 'own' or 'original' -> seat -> player id
function VehiclePlay:RemoveVehicles(p_Session)
	local s_Seats = { own = {}, original = {} }

	for l_Which in pairs(s_Seats) do
		local s_Played = p_Session[l_Which]

		if s_Played ~= nil and s_Played.entity ~= nil then
			s_Seats[l_Which] = VehicleReturn.Empty(s_Played.entity)
			s_Played.entity:Destroy()
			s_Played.entity = nil
		end
	end

	for _, l_Wreck in ipairs(m_EntitiesOf('ServerBangerEntity', function(p_Entity)
		local s_Parent = p_Entity.bus ~= nil and p_Entity.bus.parent or nil

		return s_Parent ~= nil and p_Session.buses[s_Parent.instanceId] ~= nil
	end)) do
		l_Wreck:Destroy()
	end

	p_Session.buses = {}

	return s_Seats
end

---@return string|nil why
function VehiclePlay:Create(p_Session, p_Played, p_Transform)
	local s_Blueprint, s_Error = p_Played.blueprint, nil

	if s_Blueprint == nil then
		s_Blueprint, s_Error = VehicleRecords:Find(p_Played.vehicle)
	end

	if s_Blueprint == nil then
		return s_Error
	end

	local s_Entity = VehiclePlay.NewVehicle(s_Blueprint, p_Transform)

	if s_Entity == nil then
		return 'The game could not make this vehicle here.'
	end

	local s_Bus = s_Entity.bus.instanceId

	p_Played.entity = s_Entity
	p_Played.bus = s_Bus
	p_Session.buses[s_Bus] = true

	-- It is called one frame after Destroy, when the next vehicle can be there already.
	s_Entity:RegisterDestroyCallback(function()
		if p_Played.bus == s_Bus then
			p_Played.entity = nil
		end
	end)

	return nil
end

---The game turns upgrades on when a player enters.
function VehiclePlay:GiveUpgrades(p_Player, p_Session)
	local s_Vehicle = p_Session.own.vehicle

	if p_Session.sitsIn == 'original' then
		s_Vehicle = EbxEdits.Reference(p_Session.original.blueprint)
	end

	local s_Unlocks = VehicleUpgrades:Give(p_Player, s_Vehicle, p_Session.upgrades)
	p_Session.unlocks = p_Session.unlocks or s_Unlocks
end

---Fresh vehicles at the start place, with everybody in the same seat as before.
---@return string|nil why
function VehiclePlay:Place(p_Player, p_Session)
	local s_Seats = p_Session.seats or self:RemoveVehicles(p_Session)
	p_Session.seats = nil

	if p_Player.soldier == nil or not p_Player.soldier.isAlive then
		AuthorSoldier.Remove(p_Player)

		if AuthorSoldier.Spawn(p_Player, p_Session.start) == nil then
			return 'The game could not spawn a soldier here.'
		end
	end

	for l_Which, l_Seats in pairs(s_Seats) do
		local s_Played = p_Session[l_Which]

		if s_Played ~= nil then
			local s_Start = p_Session.start:Clone()

			if l_Which == 'original' then
				s_Start.trans = s_Start.trans + p_Session.beside
			end

			local s_Error = self:Create(p_Session, s_Played, s_Start)

			if s_Error ~= nil then
				return s_Error
			end

			if p_Session.kind == 'jet' then
				PhysicsEntity(s_Played.entity).physicsEntityBase.linearVelocity = s_Start.forward * AIR_SPEED
			end

			for l_Seat, l_Id in pairs(l_Seats) do
				if l_Id == p_Player.id then
					l_Seats[l_Seat] = nil
				end
			end

			VehicleReturn.Fill(s_Played.entity, l_Seats)
		end
	end

	local s_Vehicle = m_Current(p_Session)

	if p_Session.seat >= s_Vehicle.entryCount then
		p_Session.seat = 0
	end

	self:GiveUpgrades(p_Player, p_Session)
	p_Player:EnterVehicle(s_Vehicle, p_Session.seat)

	return nil
end

-- ---------------------------------------------------------------------------------------------
-- Requests of the author

---@return string|nil why
function VehiclePlay:Start(p_Player, p_Vehicle, p_Upgrades, p_Camera)
	if not ServerTransactionManager:IsPlayerReady(p_Player) then
		return 'The level is still loading.'
	end

	local s_HasKit, s_KitError = AuthorSoldier.GiveKit(p_Player)

	if not s_HasKit then
		return s_KitError
	end

	local s_Blueprint, s_Error = VehicleRecords:Find(p_Vehicle)

	if s_Blueprint == nil then
		return s_Error
	end

	local s_High = LinearTransform()
	s_High.trans = p_Camera.trans + Vec3(0, 100, 0)

	-- Its size is known when it is there.
	local s_Entity = VehiclePlay.NewVehicle(s_Blueprint, s_High)

	if s_Entity == nil then
		return 'The game could not make this vehicle here.'
	end

	local s_Bounds = s_Entity.aabb
	s_Entity:Destroy()

	local s_Kind = VehicleHandling.KindOf(s_Blueprint)
	local s_Start = m_FindPlace(p_Camera, p_Vehicle, s_Bounds, s_Kind)

	if s_Start == nil then
		return s_Kind == 'boat' and 'There is no free water before the camera or where vehicles spawn. Move the camera and try again.' or
			'There is no free ground before the camera or where vehicles spawn. Move the camera and try again.'
	end

	local s_Session = {
		own = { vehicle = p_Vehicle },
		upgrades = p_Upgrades,
		sitsIn = 'own',
		seat = 0,
		start = s_Start,
		bounds = s_Bounds,
		kind = s_Kind,
		buses = {},
		previous = AuthorSoldier.Read(p_Player),
		deadFor = 0,
		nextInfo = 0,
	}

	AuthorSoldier.Remove(p_Player)
	self.m_Sessions[p_Player.id] = s_Session
	AuthorSoldier.AllowOutside(self, next(self.m_Sessions) ~= nil)
	s_Error = self:Place(p_Player, s_Session)

	if s_Error ~= nil then
		self:OnStop(p_Player)
	end

	return s_Error
end

---The place of the original, beside the start.
---@return Vec3|nil offset from the start
local function m_FindBeside(p_Session)
	local s_Left = p_Session.start.left * (p_Session.bounds.max.x - p_Session.bounds.min.x + 2)

	for _, l_Offset in ipairs({ s_Left, s_Left * -1 }) do
		if p_Session.kind == 'jet' or m_Stand(p_Session.start.trans + l_Offset + Vec3(0, 2, 0), p_Session.start.forward,
			p_Session.bounds, p_Session.kind == 'boat') ~= nil then
			return l_Offset
		end
	end

	return nil
end

---Changes between the own vehicle and the original, which stand beside each other.
function VehiclePlay:Compare(p_Player, p_Session, p_Reply)
	if p_Session.original ~= nil then
		p_Session.sitsIn = p_Session.sitsIn == 'own' and 'original' or 'own'
		p_Reply(self:Place(p_Player, p_Session))
		return
	end

	local s_Id = p_Player.id

	VehicleRecords:Original(p_Session.own.vehicle, function(p_Blueprint, p_Error)
		if self.m_Sessions[s_Id] ~= p_Session then
			p_Reply('Play has ended.')
			return
		elseif p_Blueprint == nil then
			p_Reply(p_Error)
			return
		end

		p_Session.beside = m_FindBeside(p_Session)

		if p_Session.beside == nil then
			p_Reply('There is no free place beside the vehicle. Stop, move the camera and play again.')
			return
		end

		p_Session.original = { blueprint = p_Blueprint }
		p_Session.sitsIn = 'original'
		p_Reply(self:Place(p_Player, p_Session))
	end)
end

---@return string|nil why
function VehiclePlay:TakeSeat(p_Player, p_Session, p_Seat)
	local s_Vehicle = m_Current(p_Session)

	if s_Vehicle == nil or p_Player.soldier == nil then
		return 'The vehicle is destroyed. Go back to the start.'
	end

	if p_Seat >= s_Vehicle.entryCount then
		return 'It has only ' .. s_Vehicle.entryCount .. ' seats.'
	end

	if s_Vehicle:GetPlayerInEntry(p_Seat) ~= nil then
		return 'Somebody sits there.'
	end

	p_Player:ExitVehicle(true, true)
	p_Player:EnterVehicle(s_Vehicle, p_Seat)

	return nil
end

---Other upgrades for the author, who enters his seat again.
function VehiclePlay:ChangeUpgrades(p_Player, p_Session, p_Upgrades)
	local s_Vehicle = m_Current(p_Session)
	p_Session.upgrades = p_Upgrades

	-- A fresh vehicle comes with them.
	if s_Vehicle == nil or p_Player.soldier == nil then
		return
	end

	self:GiveUpgrades(p_Player, p_Session)
	p_Player:ExitVehicle(true, true)
	p_Session.enterIn = ENTER_DELAY
end

---@return string|nil why
function VehiclePlay:SlowDown(p_Session, p_Scale)
	if VehicleDrive:IsDriving() then
		return 'A test drive runs. Wait until it ends.'
	end

	for _, l_Session in pairs(self.m_Sessions) do
		l_Session.isSlow = false
	end

	p_Session.isSlow = p_Scale ~= 1
	self:SetTimeScale(p_Scale)

	return nil
end

function VehiclePlay:SetTimeScale(p_Scale)
	if p_Scale == self.m_TimeScale then
		return
	end

	self.m_TimeScale = p_Scale
	GameTimeSettings(ResourceManager:GetSettings('GameTimeSettings')).timeScale = p_Scale
	NetEvents:BroadcastRetainedLocal('VehiclePlay:TimeScale', p_Scale)
end

-- ---------------------------------------------------------------------------------------------
-- Hits

---A point in the vehicle that a straight shot meets. The middle of an open car is empty.
local function m_FindAim(p_Transform, p_Bounds, p_Reach)
	local s_Center = (p_Bounds.min + p_Bounds.max) * 0.5
	local s_Middle = p_Transform.trans + p_Transform.left * s_Center.x + p_Transform.forward * s_Center.z

	for _, l_Share in ipairs(AIM_HEIGHTS) do
		local s_Height = p_Bounds.min.y + (p_Bounds.max.y - p_Bounds.min.y) * l_Share
		local s_Point = s_Middle + p_Transform.up * s_Height

		if m_Hit(s_Point + p_Reach, s_Point - p_Reach, SOLID | RayCastFlags.CheckDetailMesh) ~= nil then
			return s_Point
		end
	end

	return nil
end

---One projectile of the game flies at the vehicle. The reply comes after its hit, from EndShot.
---@param p_Side string 'front', 'back', 'left' or 'right'
function VehiclePlay:Shoot(p_Player, p_Session, p_Projectile, p_Side, p_Reply)
	local s_Vehicle = m_Current(p_Session)

	if s_Vehicle == nil then
		p_Reply('The vehicle is destroyed. Go back to the start.')
		return
	end

	local s_Data = EbxEdits.Find(p_Projectile)

	if s_Data == nil then
		p_Reply('This level does not have this projectile.')
		return
	end

	local s_At = s_Vehicle.transform
	local s_Bounds = p_Session.bounds
	local s_From = ({ front = s_At.forward, back = s_At.forward * -1, left = s_At.left, right = s_At.left * -1 })[p_Side]
	local s_IsAlong = p_Side == 'front' or p_Side == 'back'
	local s_Size = s_Bounds.max - s_Bounds.min
	local s_Reach = s_From * ((s_IsAlong and s_Size.z or s_Size.x) / 2 + 0.5)
	local s_Aim = m_FindAim(s_At, s_Bounds, s_Reach)

	if s_Aim == nil then
		p_Reply('A shot from this side does not meet the vehicle.')
		return
	end

	local s_Edge = s_Aim + s_Reach
	local s_Obstacle = m_Hit(s_Edge, s_Edge + s_From * SHOT_DISTANCE, SOLID)
	local s_Distance = s_Obstacle and (s_Obstacle.position - s_Edge).magnitude - 1 or SHOT_DISTANCE

	if s_Distance < MIN_SHOT_DISTANCE then
		p_Reply('Something stands too close to this side. Drive to a free place.')
		return
	end

	local s_Way = s_From * -1
	local s_Left = Vec3(0, 1, 0):Cross(s_Way):Normalize()
	local s_Params = EntityCreationParams()
	s_Params.transform = LinearTransform(s_Left, s_Way:Cross(s_Left), s_Way, s_Edge + s_From * s_Distance)
	s_Params.networked = true

	local s_Shot = {
		player = p_Player.id,
		reply = p_Reply,
		played = p_Session[p_Session.sitsIn],
		entity = s_Vehicle,
		before = PhysicsEntity(s_Vehicle).internalHealth,
		left = SHOT_TIMEOUT,
	}

	local s_Primary = s_Data.partition.primaryInstance
	local s_Entities

	if s_Primary:Is('ObjectBlueprint') then
		s_Entities = EntityManager:CreateEntitiesFromBlueprint(EbxEdits.Typed(s_Primary), s_Params).entities
	else
		-- A bullet has no blueprint.
		s_Entities = { EntityManager:CreateEntity(s_Data, s_Params) }
	end

	for _, l_Entity in ipairs(s_Entities) do
		l_Entity:Init(Realm.Realm_Server, true)
		PhysicsEntity(l_Entity):Spawn(s_Params.transform, true)
		l_Entity:RegisterDestroyCallback(function()
			s_Shot.left = DAMAGE_DELAY
		end)
	end

	table.insert(self.m_Shots, s_Shot)
end

function VehiclePlay:EndShot(p_Shot)
	local s_Session = self.m_Sessions[p_Shot.player]

	if s_Session == nil then
		p_Shot.reply('Play has ended.')
		return
	end

	local s_Result = { before = p_Shot.before, after = 0, state = 'wreck' }

	if p_Shot.played.entity == p_Shot.entity then
		s_Result.after = math.max(0, PhysicsEntity(p_Shot.entity).internalHealth)

		if s_Result.after > 0 then
			local s_BurnsAt = VehicleEntityData(p_Shot.entity.data).disabledDamageThreshold
			s_Result.state = s_Result.after <= s_BurnsAt and 'burns' or 'ok'
		end
	end

	s_Session.hit = s_Result
	p_Shot.reply(nil, s_Result)
end

-- ---------------------------------------------------------------------------------------------
-- New versions, for the exchange of VehicleRecords

---Removes the vehicles of Play that a change is about. PutBack makes new ones at the start.
---@param p_IsMeant fun(p_Entity: Entity): boolean
function VehiclePlay:TakeAway(p_IsMeant)
	self.m_IsAway = true

	for _, l_Session in pairs(self.m_Sessions) do
		local s_Own, s_Original = l_Session.own.entity, l_Session.original and l_Session.original.entity

		if s_Own ~= nil and p_IsMeant(s_Own) or s_Original ~= nil and p_IsMeant(s_Original) then
			l_Session.seats = self:RemoveVehicles(l_Session)
		end
	end
end

function VehiclePlay:PutBack()
	self.m_IsAway = false

	for l_Id, l_Session in pairs(self.m_Sessions) do
		if l_Session.seats ~= nil then
			local s_Error = self:Place(PlayerManager:GetPlayerById(l_Id), l_Session)

			if s_Error ~= nil then
				m_Logger:Error('Could not make the new version: ' .. s_Error)
			end
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Events

---@param p_Reply fun(p_Error: string|nil, p_Result: table|nil)
function VehiclePlay:Serve(p_Player, p_Request, p_Camera, p_Reply)
	local s_Session = self.m_Sessions[p_Player.id]
	local s_Op = p_Request.op

	if self.m_IsAway then
		p_Reply('The vehicle is changing. Try again in a moment.')
	elseif s_Op == 'start' then
		p_Reply(self:Start(p_Player, p_Request.vehicle, p_Request.upgrades, p_Camera))
	elseif s_Session == nil then
		p_Reply('Play has ended.')
	elseif s_Op == 'home' then
		p_Reply(self:Place(p_Player, s_Session))
	elseif s_Op == 'compare' then
		self:Compare(p_Player, s_Session, p_Reply)
	elseif s_Op == 'seat' then
		p_Reply(self:TakeSeat(p_Player, s_Session, p_Request.seat))
	elseif s_Op == 'upgrades' then
		p_Reply(self:ChangeUpgrades(p_Player, s_Session, p_Request.upgrades))
	elseif s_Op == 'slow' then
		p_Reply(self:SlowDown(s_Session, p_Request.scale))
	elseif s_Op == 'hit' then
		self:Shoot(p_Player, s_Session, p_Request.projectile, p_Request.side, p_Reply)
	end
end

---@param p_Camera LinearTransform|nil of the editor, for 'start'
function VehiclePlay:OnRequest(p_Player, p_Json, p_Camera)
	local s_Request = json.decode(p_Json)
	local s_PlayerId = p_Player.id

	self:Serve(p_Player, s_Request, p_Camera, function(p_Error, p_Result)
		local s_Player = PlayerManager:GetPlayerById(s_PlayerId)

		if s_Player ~= nil then
			NetEvents:SendToLocal('VehiclePlay:Reply', s_Player, s_Request.id, p_Error, p_Result and json.encode(p_Result))
		end
	end)
end

---What the page shows. Sent when it changes.
function VehiclePlay:SendInfo(p_Player, p_Session)
	local s_Vehicle = m_Current(p_Session)
	local s_Health = s_Vehicle ~= nil and PhysicsEntity(s_Vehicle).internalHealth or 0
	local s_Info = json.encode({
		seat = p_Session.seat,
		seats = s_Vehicle ~= nil and s_Vehicle.entryCount or 0,
		original = p_Session.sitsIn == 'original',
		slow = self.m_TimeScale,
		health = math.max(0, math.floor(s_Health + 0.5)),
		hit = p_Session.hit,
	})

	if s_Info ~= p_Session.info then
		p_Session.info = s_Info
		NetEvents:SendToLocal('VehiclePlay:Info', p_Player, s_Info)
	end
end

function VehiclePlay:UpdateSession(p_Player, p_Session, p_Delta)
	local s_Vehicle = m_Current(p_Session)

	if s_Vehicle ~= nil then
		p_Session.seat = AuthorSoldier.SeatIn(s_Vehicle, p_Player) or p_Session.seat
	end

	if p_Session.enterIn ~= nil then
		p_Session.enterIn = p_Session.enterIn - p_Delta

		if p_Session.enterIn <= 0 and s_Vehicle ~= nil and p_Player.soldier ~= nil then
			p_Player:EnterVehicle(s_Vehicle, p_Session.seat)
			p_Session.enterIn = nil
		end
	end

	-- When the vehicle or the author is dead, a fresh vehicle comes at the start.
	if s_Vehicle ~= nil and p_Player.soldier ~= nil and p_Player.soldier.isAlive then
		p_Session.deadFor = 0
	else
		p_Session.deadFor = p_Session.deadFor + p_Delta
	end

	if p_Session.deadFor >= RESPAWN_DELAY and not self.m_IsAway then
		p_Session.deadFor = 0

		local s_Error = self:Place(p_Player, p_Session)

		if s_Error ~= nil then
			m_Logger:Error('Could not make the vehicle again: ' .. s_Error)
		end
	end

	p_Session.nextInfo = p_Session.nextInfo - p_Delta

	if p_Session.nextInfo <= 0 then
		p_Session.nextInfo = INFO_INTERVAL
		self:SendInfo(p_Player, p_Session)
	end
end

function VehiclePlay:OnUpdate(p_Delta)
	for l_Id, l_Session in pairs(self.m_Sessions) do
		self:UpdateSession(PlayerManager:GetPlayerById(l_Id), l_Session, p_Delta)
	end

	for i = #self.m_Shots, 1, -1 do
		local s_Shot = self.m_Shots[i]
		s_Shot.left = s_Shot.left - p_Delta

		if s_Shot.left <= 0 then
			table.remove(self.m_Shots, i)
			self:EndShot(s_Shot)
		end
	end
end

---Takes away what Play left in the level.
---@param p_PlayerId integer
function VehiclePlay:End(p_PlayerId)
	local s_Session = self.m_Sessions[p_PlayerId]
	self.m_Sessions[p_PlayerId] = nil
	AuthorSoldier.AllowOutside(self, next(self.m_Sessions) ~= nil)

	if s_Session.isSlow then
		self:SetTimeScale(1)
	end

	self:RemoveVehicles(s_Session)

	return s_Session
end

function VehiclePlay:OnStop(p_Player)
	if self.m_Sessions[p_Player.id] == nil then
		return
	end

	local s_Session = self:End(p_Player.id)
	if s_Session.unlocks ~= nil then
		VehicleUpgrades:Select(p_Player, s_Session.unlocks)
	end

	AuthorSoldier.GiveBack(p_Player, s_Session.previous)
end

function VehiclePlay:OnPlayerLeft(p_Player)
	if self.m_Sessions[p_Player.id] ~= nil then
		self:End(p_Player.id)
	end
end

function VehiclePlay:OnLevelDestroy()
	self:RegisterVars()
	self:SetTimeScale(1)
	AuthorSoldier.AllowOutside(self, false)
end

function VehiclePlay:OnUnloading()
	for l_Id in pairs(self.m_Sessions) do
		self:End(l_Id)
	end

	self:SetTimeScale(1)
end

VehiclePlay = VehiclePlay()

return VehiclePlay
