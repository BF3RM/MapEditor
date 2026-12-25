---@class VehicleReturn
---Takes vehicles of the level away for a change that only a new vehicle has, and brings new ones back to the same places
---with the same people in the same seats. It knows the vehicles of spawners and of placed objects.
VehicleReturn = class 'VehicleReturn'

local EbxEdits = require '__shared/EbxEdits'

local m_Logger = Logger("VehicleReturn", false)

local TIMEOUT = 10.0

function VehicleReturn:__init()
	self:RegisterVars()

	Events:Subscribe('Engine:Update', self, self.OnUpdate)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Extension:Unloading', self, self.OnLevelDestroy)
end

function VehicleReturn:RegisterVars()
	-- What TakeAway removed, until PutBack: { transform, seats, spawner, object }. nil while nothing is away.
	self.m_Away = nil
	-- The vehicles that PutBack asked for, until they are there.
	self.m_Returning = {}
	-- Instance id -> true for the vehicles of their spawners that are others.
	self.m_Known = {}
	-- What the spawners get back: { data, field, value }.
	self.m_Held = {}
	self.m_IsSpawnAllowed = nil
end

-- ---------------------------------------------------------------------------------------------
-- People

---Everybody out.
---@return table seats seat -> player id
function VehicleReturn.Empty(p_Vehicle)
	local s_Players = {}

	for i = 0, p_Vehicle.entryCount - 1 do
		s_Players[i] = p_Vehicle:GetPlayerInEntry(i)
	end

	local s_Seats = {}

	for l_Seat, l_Player in pairs(s_Players) do
		s_Seats[l_Seat] = l_Player.id
		l_Player:ExitVehicle(true, true)
	end

	return s_Seats
end

---@param p_Seats table seat -> player id
function VehicleReturn.Fill(p_Vehicle, p_Seats)
	for l_Seat, l_Id in pairs(p_Seats) do
		local s_Player = PlayerManager:GetPlayerById(l_Id)

		if s_Player ~= nil and s_Player.soldier ~= nil and l_Seat < p_Vehicle.entryCount then
			s_Player:EnterVehicle(p_Vehicle, l_Seat)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Spawners

local function m_Entities(p_Type)
	local s_Entities = {}
	local s_Iterator = EntityManager:GetIterator(p_Type)
	local s_Entity = s_Iterator:Next()

	while s_Entity ~= nil do
		table.insert(s_Entities, s_Entity)
		s_Entity = s_Iterator:Next()
	end

	return s_Entities
end

---Changes a field of a spawner until ReleaseSpawners. Two spawners can have the same data.
function VehicleReturn:Hold(p_Data, p_Field, p_Value)
	if p_Data[p_Field] == p_Value then
		return
	end

	table.insert(self.m_Held, { data = EbxEdits.Reference(p_Data), field = p_Field, value = p_Data[p_Field] })
	p_Data:MakeWritable()
	p_Data[p_Field] = p_Value
end

---No spawner makes a vehicle while the clients do not have its new values yet.
function VehicleReturn:StopSpawners()
	local s_Settings = ServerSettings(ResourceManager:GetSettings('ServerSettings'))
	self.m_IsSpawnAllowed = s_Settings.vehicleSpawnAllowed
	s_Settings.vehicleSpawnAllowed = false

	for _, l_Entity in ipairs(m_Entities('ServerVehicleSpawnEntity')) do
		local s_Data = VehicleSpawnReferenceObjectData(l_Entity.data)
		self:Hold(s_Data, 'disregardSpawnAllowedSetting', false)
		-- One that may not spawn and has no distance to watch would never make a vehicle again.
		self:Hold(s_Data, 'vehicleIsNearDistance', math.max(s_Data.vehicleIsNearDistance, 0.01))
	end
end

function VehicleReturn:ReleaseSpawners()
	if self.m_IsSpawnAllowed ~= nil then
		ServerSettings(ResourceManager:GetSettings('ServerSettings')).vehicleSpawnAllowed = self.m_IsSpawnAllowed
		self.m_IsSpawnAllowed = nil
	end

	for _, l_Held in ipairs(self.m_Held) do
		local s_Data = EbxEdits.Find(l_Held.data)

		if s_Data ~= nil then
			VehicleSpawnReferenceObjectData(s_Data)[l_Held.field] = l_Held.value
		end
	end

	self.m_Held = {}
end

-- ---------------------------------------------------------------------------------------------
-- Away and back

---@param p_IsMeant fun(p_Entity: Entity): boolean
function VehicleReturn:TakeAway(p_IsMeant)
	if self.m_Away == nil then
		-- One can be there since the last update.
		self:OnUpdate(0)

		-- The ones that are not back yet stay away.
		self.m_Away = self.m_Returning
		self.m_Returning = {}
		self.m_Known = {}
		self:ReleaseSpawners()
		self:StopSpawners()
	end

	for _, l_Entity in ipairs(m_Entities('ServerVehicleEntity')) do
		if p_IsMeant(l_Entity) then
			local s_Vehicle = ControllableEntity(l_Entity)
			local s_Object = GameObjectManager.m_EntityOwners[l_Entity.instanceId]
			local s_IsPlaced = s_Object ~= nil and s_Object.origin == GameObjectOriginType.Custom
			local s_Seats = VehicleReturn.Empty(s_Vehicle)

			-- One without both is left of a deleted object, or another mod made it. For a destroyed one the spawner makes
			-- the next by itself.
			if (s_Vehicle.owner ~= nil or s_IsPlaced) and PhysicsEntity(l_Entity).internalHealth > 0 then
				table.insert(self.m_Away, {
					transform = s_Vehicle.transform:Clone(),
					seats = s_Seats,
					spawner = s_Vehicle.owner ~= nil and SpawnEntity(s_Vehicle.owner) or nil,
					object = s_IsPlaced and s_Object or nil,
				})
			end

			s_Vehicle:Destroy()
		end
	end
end

function VehicleReturn:PutBack()
	self:ReleaseSpawners()

	for _, l_Vehicle in ipairs(self.m_Away) do
		if l_Vehicle.spawner ~= nil then
			for _, l_Standing in pairs(l_Vehicle.spawner.spawnedControllables) do
				self.m_Known[l_Standing.instanceId] = true
			end

			-- It does not spawn while somebody stands close, as the people who sat in it do.
			self:Hold(VehicleSpawnReferenceObjectData(l_Vehicle.spawner.data), 'spawnAreaRadius', 0)
			l_Vehicle.spawner:FireEvent('Spawn')
		else
			local s_Data = l_Vehicle.object:GetGameObjectTransferData()
			s_Data.gameEntities = nil

			ServerTransactionManager:QueueCommands({ {
				type = CommandActionType.SpawnGameObjectCommand,
				sender = 'vehiclereturn',
				gameObjectTransferData = s_Data,
			} })
		end

		l_Vehicle.left = TIMEOUT
		table.insert(self.m_Returning, l_Vehicle)
	end

	self.m_Away = nil
end

---The new vehicle of a spawner or of a placed object, when it is there.
---@return ControllableEntity|nil
function VehicleReturn:FindReturned(p_Vehicle)
	if p_Vehicle.spawner ~= nil then
		for _, l_Entity in pairs(p_Vehicle.spawner.spawnedControllables) do
			if self.m_Known[l_Entity.instanceId] == nil then
				self.m_Known[l_Entity.instanceId] = true
				return ControllableEntity(l_Entity)
			end
		end

		-- It does not wait for its spawn delay.
		p_Vehicle.spawner.spawnTimer = 0

		return nil
	end

	local s_Object = GameObjectManager:GetGameObject(p_Vehicle.object.guid)

	for _, l_GameEntity in pairs(s_Object ~= nil and s_Object.gameEntities or {}) do
		if l_GameEntity.entity ~= nil and l_GameEntity.entity:Is('ServerVehicleEntity') then
			return ControllableEntity(l_GameEntity.entity)
		end
	end

	return nil
end

function VehicleReturn:OnUpdate(p_Delta)
	if #self.m_Returning == 0 then
		return
	end

	for i = #self.m_Returning, 1, -1 do
		local s_Vehicle = self.m_Returning[i]
		local s_Entity = self:FindReturned(s_Vehicle)
		s_Vehicle.left = s_Vehicle.left - p_Delta

		if s_Entity ~= nil then
			s_Entity.transform = s_Vehicle.transform
			VehicleReturn.Fill(s_Entity, s_Vehicle.seats)
			table.remove(self.m_Returning, i)
		elseif s_Vehicle.left <= 0 then
			m_Logger:Error('A vehicle did not come back at ' .. tostring(s_Vehicle.transform.trans))
			table.remove(self.m_Returning, i)
		end
	end

	-- A new vehicle can get the id of one that is gone, so the ids count only for one return.
	if #self.m_Returning == 0 then
		self.m_Known = {}
		self:ReleaseSpawners()
	end
end

function VehicleReturn:OnLevelDestroy()
	self:ReleaseSpawners()
	self:RegisterVars()
end

VehicleReturn = VehicleReturn()

return VehicleReturn
