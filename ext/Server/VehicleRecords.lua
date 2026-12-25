---@class VehicleRecords
---Vehicles as items of GameplayEdits: how a changed value reaches the vehicles that stand in the level, what a vehicle
---is made of, new vehicles, and where each one spawns.
---
---A vehicle reads some values all the time (LIVE). The others count when it is made. A client that makes a vehicle from
---other values than the server loses the game. So a change of such a value is an exchange: VehicleReturn takes the
---vehicles away on the server, the server writes, each client writes when it has no old vehicle any more
---(Gameplay:WriteEdits) and answers, and then VehicleReturn puts new ones in their places. No vehicle spawns meanwhile.
---A client that still loads the level does not hold it up: it gets the values with RegisteredCopies before its first
---vehicle.
VehicleRecords = class 'VehicleRecords'

local EbxEdits = require '__shared/EbxEdits'
local ProjectLevel = require '__shared/ProjectLevel'

local m_Logger = Logger('VehicleRecords', false)

-- What a standing vehicle reads all the time, by type with its subtypes: all fields, or the listed ones by VEXT name.
local LIVE = {
	VehicleConfigData = { gravityModifier = true, bodyDrag = true, steeringSensitivity = true },
	GearboxConfigData = true,
	CombustionEngineConfigData = true,
	JetEngineConfigData = true,
	PropellerEngineConfigData = true,
	RotorParameters = true,
	HullFloatPhysicsData = { waterResistanceAxisMod = true, waterFrictionAxisMod = true, nonEngineSteer = true },
	WheelConfigData = { steeringSensitivity = true, trackedTurnSpeedLimit = true, brakeFactor = true, handBrakeFactor = true,
		transmissionLoss = true, longitudinalFrictionForceMaxFactor = true, lateralFrictionForceMaxFactor = true },
	ChildRotationBodyData = true,
	WingPhysicsData = { flapLift = true },
	VehicleEntityData = { armorMultiplier = true, decayDelay = true, decayRate = true, regenerationDelay = true,
		regenerationRate = true, upsideDownDamage = true, velocityDamageMagnifier = true, velocityDamageThreshold = true,
		waterDamage = true },
	WeaponComponentData = { impulseStrength = true },
	-- A shot reads these when it is fired or when it hits.
	FiringFunctionData = true,
	ProjectileEntityData = true,
	ProjectileBlueprint = true,
	ExplosionEntityData = true,
	EffectBlueprint = true,
	-- The next spawn reads the spawner.
	SpawnReferenceObjectData = true,
	-- The deployment screen reads the upgrades.
	VehicleCustomizationAsset = true,
	CustomizationTable = true,
	CustomizationUnlockParts = true,
}

-- Fields of types in LIVE, or a field of a field, that count when the vehicle is made.
local NOT_LIVE = {
	FiringFunctionData = { ammo = true, sound = true, ['fireLogic.fireLogicType'] = true },
}

local CONNECTIONS = { propertyConnections = true, linkConnections = true, eventConnections = true }

-- What a vehicle gets from its spawner when it is made.
local AT_SPAWN = { blueprint = true, team = true, setTeamOnSpawn = true, enterRestriction = true, timeUntilAbandoned = true,
	timeUntilAbandonedIsDestroyed = true }

-- What most spawners of the game have. A new record has other values, such as one vehicle in the whole round.
local USUAL_PLACE = { team = 0, spawnDelay = 30, initialSpawnDelay = 0, maxCount = 0, maxCountSimultaneously = 1,
	totalCountSimultaneouslyOfType = 0, spawnAreaRadius = 2.5, spawnProtectionRadius = 0, spawnProtectionFriendlyKilledCount = 0,
	spawnProtectionFriendlyKilledTime = 30, spawnProtectionCheckAllTeams = true, respawnRange = 15, keepAliveRadius = 20,
	timeUntilAbandoned = 10, timeUntilAbandonedIsDestroyed = 10, applyDamageToAbandonedVehicles = true, wreckDuration = 0,
	vehicleIsNearDistance = 0, enableAvailableSeatOutput = false, clearBangersOnSpawn = true, tryToSpawnOutOfSight = false,
	useAsSpawnPoint = false, lockedTeam = false, setTeamOnSpawn = false, disregardSpawnAllowedSetting = false,
	sendWeaponEvents = false, overwriteThrottle = false, throttle = 0, initialVelocity = 0, takeControlEntryIndex = 0,
	takeControlOnTransformChange = true, returnControlOnIdle = true, onlySendEventForHumanPlayers = true,
	botBailWhenHealthBelow = 0, botBailOutDelay = 0.5, activeStance = 0, activeStanceEntryIndex = 0, affectedByImpulse = true,
	isDynamicSpawn = false, castSunShadowEnable = true, excluded = false }

-- After this time a client that does not answer counts as gone.
local PATIENCE = 30

function VehicleRecords:__init()
	-- The exchange that runs, or nil: { id, gone (guid of a VehicleEntityData -> true), rewired (the same for those with
	-- other connections), held (key -> EbxEdits record that waits for the last shots), isSent, time }.
	self.m_Exchange = nil
	self.m_LastId = 0
	-- Guid of a stock blueprint -> the copy with stock values (Original).
	self.m_Originals = {}
	-- Calls that wait until every client has the copies: { done, blueprint }.
	self.m_WaitingForCopies = {}
	-- Player id -> the id of the last exchange that the client wrote.
	self.m_Ready = {}
	-- What the editors show about a client that takes long.
	self.m_Waits = nil
	-- Guid of a spawner -> its new values that its entities have from the start of the level.
	self.m_NewValues = {}
	-- Guid of a spawner that AddPlace made -> its entities in this level, and where they were made: { entities, at }.
	self.m_Added = {}
	-- True when m_Added can differ from the project.
	self.m_IsAddedOld = false

	NetEvents:Subscribe('VehicleRecords:Ready', self, self.OnReady)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Extension:Unloading', self, self.OnUnloading)
	Events:Subscribe('Player:Left', self, function(_, p_Player) self.m_Ready[p_Player.id] = nil end)

	GameplayEdits:AddOp('vehicle', function(_, p_Args) return self:Describe(p_Args.vehicle) end, true)
	GameplayEdits:AddOp('vehiclePlaces', function() return { places = self:Places() } end, true)
	GameplayEdits:AddOp('createVehicle', function(...) return self:Create(...) end)
	GameplayEdits:AddOp('placeVehicle', function(...) return self:Place(...) end)
	GameplayEdits:AddOp('addPlace', function(...) return self:AddPlace(...) end)
	GameplayEdits:AddOp('addPlaces', function(...) return self:AddPlaces(...) end)
	GameplayEdits:AddOp('removePlace', function(...) return self:RemovePlace(...) end)
	GameplayEdits:AddOp('setPlaceStart', function(...) return self:SetStart(...) end)
	GameplayEdits:AddOp('narrowVehicle', function(...) return self:Narrow(...) end)
	GameplayEdits:AddOp('vehicleMenu', function(...) return self:SetMenu(...) end)
end

local function m_Guid(p_Container)
	return tostring(p_Container.instanceGuid):lower()
end

---Calls p_Visit for every entity of a type.
local function m_Entities(p_Type, p_Visit)
	local s_Iterator = EntityManager:GetIterator(p_Type)
	local s_Entity = s_Iterator:Next()

	while s_Entity ~= nil do
		p_Visit(s_Entity)
		s_Entity = s_Iterator:Next()
	end
end

-- ---------------------------------------------------------------------------------------------
-- Questions

---@param p_Vehicle table { partition, instance } of the blueprint
---@return DataContainer|nil blueprint, string|nil error
function VehicleRecords:Blueprint(p_Vehicle)
	local s_Blueprint = p_Vehicle ~= nil and EbxEdits.Find(p_Vehicle) or nil

	if s_Blueprint == nil or not s_Blueprint:Is('VehicleBlueprint') then
		return nil, 'This level does not have this vehicle.'
	elseif GameplayEdits.m_Undone[m_Guid(s_Blueprint)] ~= nil then
		return nil, GameplayEdits.REMOVED_ERROR
	end

	return VehicleBlueprint(s_Blueprint)
end

---The blueprint of a vehicle that may be spawned now.
---@return DataContainer|nil blueprint, string|nil error
function VehicleRecords:Find(p_Vehicle)
	local s_Blueprint, s_Error = self:Blueprint(p_Vehicle)

	if s_Blueprint ~= nil then
		s_Error = self:Waits()
	end

	return s_Error == nil and s_Blueprint or nil, s_Error
end

---The guid of the blueprint that a vehicle in the level was made from, or nil.
function VehicleRecords:BlueprintOf(p_Entity)
	local s_Copy = GameplayEdits:EntryOf(m_Guid(p_Entity.data))

	if s_Copy ~= nil then
		return s_Copy.instance
	end

	local s_Partition = ResourceManager:FindDatabasePartition(p_Entity.data.partitionGuid)

	return s_Partition ~= nil and s_Partition.primaryInstance ~= nil and m_Guid(s_Partition.primaryInstance) or nil
end

---@return Entity[] the vehicles in the level that were made from this blueprint
function VehicleRecords:Standing(p_Vehicle)
	local s_Guid = tostring(p_Vehicle.instance):lower()
	local s_Standing = {}

	m_Entities('ServerVehicleEntity', function(p_Entity)
		if self:BlueprintOf(p_Entity) == s_Guid then
			table.insert(s_Standing, p_Entity)
		end
	end)

	return s_Standing
end

-- Fields that connect records of the vehicle and hold none.
local function m_IsConnection(p_Field)
	return p_Field:find('Connections[', 1, true) ~= nil
end

-- What a vehicle shares with everything else and has hundreds of records below it.
local WITHOUT_CONTENT = { EffectBlueprint = true, EntryInputActionMapsData = true, InputActionMappingsData = true }

---Every record that a vehicle uses, in the order of its tree, without the content of effects and key assignments.
---@return table[]|nil records { partition, instance, type, parent, field, isShared, isExcluded, source }, string|nil error
function VehicleRecords:Tree(p_Vehicle)
	local s_Graph, s_Error = GameplayRecords:Graph(p_Vehicle)

	if s_Graph == nil then
		return nil, s_Error
	end

	local s_Root = s_Graph.order[1]
	local s_Seen = {}
	local s_Records = {}

	local function Visit(p_Guid, p_Parent, p_Field)
		local s_Node = s_Graph.nodes[p_Guid]
		local s_Copy = GameplayEdits.m_Copies[p_Guid]
		local s_Container = EbxEdits.Find({ partition = s_Node.partition, instance = p_Guid })
		s_Seen[p_Guid] = true

		table.insert(s_Records, { partition = s_Node.partition, instance = p_Guid, type = s_Node.type, parent = p_Parent,
			field = p_Field, isShared = not GameplayRecords:IsOwn(s_Root, p_Guid),
			isExcluded = s_Container:Is('ComponentData') and ComponentData(s_Container).excluded,
			source = s_Copy ~= nil and s_Copy.source and { partition = s_Copy.sourcePartition, instance = s_Copy.source } or nil })

		if s_Node.isLeaf and p_Guid ~= s_Root or WITHOUT_CONTENT[s_Node.type] then
			return
		end

		local s_Index = #s_Records

		for _, l_Reference in ipairs(GameplayRecords:ReferencesOf(p_Guid)) do
			if not s_Seen[l_Reference.to] and not m_IsConnection(l_Reference.field) then
				Visit(l_Reference.to, s_Index, l_Reference.field)
			end
		end
	end

	WithLuaCollectorPaused(function() Visit(s_Root) end)

	return s_Records
end

---The targets of all records of a type in a vehicle, in the order of its tree.
---@return table[]|nil targets { partition, instance }, string|nil error
function VehicleRecords:Records(p_Vehicle, p_Type)
	local s_Tree, s_Error = self:Tree(p_Vehicle)

	if s_Tree == nil then
		return nil, s_Error
	end

	local s_Targets = {}

	for _, l_Record in ipairs(s_Tree) do
		if EbxEdits.IsA(_G[l_Record.type].typeInfo, p_Type) then
			table.insert(s_Targets, { partition = l_Record.partition, instance = l_Record.instance })
		end
	end

	return s_Targets
end

function VehicleRecords:Describe(p_Vehicle)
	local s_Tree, s_Error = self:Tree(p_Vehicle)

	if s_Tree == nil then
		return nil, s_Error
	end

	local s_Blueprint = VehicleBlueprint(EbxEdits.Find(p_Vehicle))
	local s_Row = GameplayCatalog:_Row('vehicle', s_Blueprint)

	return { vehicle = EbxEdits.Reference(s_Blueprint), name = s_Row.name, isStock = s_Row.origin == 'game', records = s_Tree,
		kind = VehicleHandling.KindOf(s_Blueprint),
		-- The game saves the count in a signed byte.
		count = VehicleEntityData(s_Blueprint.object).runtimeComponentCount & 255, limit = 255 }
end

---The stock vehicle that a vehicle comes from, with the values that it has in the game. When the project changes the stock
---vehicle, that is a copy without these changes, which is never saved. A record that other vehicles use too has the
---project's values.
---@param p_Done fun(p_Blueprint: DataContainer|nil, p_Error: string|nil) called when every client has it
function VehicleRecords:Original(p_Vehicle, p_Done)
	local s_Stock = GameplayEdits:OriginalOf({ partition = p_Vehicle.partition, instance = tostring(p_Vehicle.instance):lower() })
	local s_Tree, s_Error = self:Tree(s_Stock)

	if s_Tree == nil then
		p_Done(nil, s_Error)
		return
	end

	local s_Edits = { { op = 'copy', path = {}, follow = 'partition' } }

	for _, l_Record in ipairs(s_Tree) do
		for _, l_Change in ipairs(l_Record.partition == s_Tree[1].partition and GameplayEdits:ChangesOf(l_Record.instance) or {}) do
			local s_Path = GameplayEdits.PathOf(l_Change.field)
			local s_Holder = l_Record

			while s_Holder.parent ~= nil do
				local s_Above = GameplayEdits.PathOf(s_Holder.field)
				s_Path = table.move(s_Path, 1, #s_Path, #s_Above + 1, { table.unpack(s_Above) })
				s_Holder = s_Tree[s_Holder.parent]
			end

			table.insert(s_Edits, { op = 'set', path = s_Path, value = l_Change.stock })
		end
	end

	local s_Original = self.m_Originals[s_Stock.instance] or #s_Edits == 1 and s_Stock or nil

	if s_Original == nil then
		s_Original = { partition = s_Stock.partition, instance = tostring(GenerateGuid()):lower() }
		local s_Why = RegisteredCopies:Add({ { { op = 'duplicate', target = s_Stock, guid = s_Original.instance, register = true,
			edits = s_Edits } } })[1]

		if s_Why ~= nil then
			p_Done(nil, s_Why)
			return
		end

		self.m_Originals[s_Stock.instance] = s_Original
	end

	table.insert(self.m_WaitingForCopies, { done = p_Done, blueprint = s_Original })
end

---Why a vehicle cannot have a value, or nil. The game stops when a vehicle without its first seat spawns.
function VehicleRecords:Refusal(p_Target, p_Field, p_Value)
	if p_Field ~= 'Excluded' or p_Value ~= true or not EbxEdits.Find(p_Target):Is('EntryComponentData') then
		return nil
	end

	local s_Seat = p_Target.instance
	local s_Entry = GameplayEdits:EntryOf(s_Seat)
	local s_Partition = ResourceManager:FindDatabasePartition(Guid(p_Target.partition))
	local s_Vehicle = s_Entry ~= nil and s_Entry.vehicle or
		s_Partition ~= nil and s_Partition.primaryInstance ~= nil and EbxEdits.Reference(s_Partition.primaryInstance)
	local s_Seats = s_Vehicle and self:Blueprint(s_Vehicle) ~= nil and self:Records(s_Vehicle, 'EntryComponentData') or {}

	return s_Seats[1] ~= nil and s_Seats[1].instance == s_Seat and 'A vehicle cannot be without its first seat.' or nil
end

-- ---------------------------------------------------------------------------------------------
-- Exchange

---@param p_Path table an EbxEdits path from p_Container
local function m_IsLive(p_Container, p_Path)
	for l_Type, l_Fields in pairs(NOT_LIVE) do
		if (l_Fields[p_Path[1]] or l_Fields[p_Path[1] .. '.' .. tostring(p_Path[2])]) and p_Container:Is(l_Type) then
			return false
		end
	end

	for l_Type, l_Fields in pairs(LIVE) do
		if p_Container:Is(l_Type) then
			return l_Fields == true or l_Fields[p_Path[1]] == true
		end
	end

	return false
end

---Starts an exchange or joins the one that is not sent yet, and takes the vehicles away for which p_IsMeant is true.
function VehicleRecords:Exchange(p_IsMeant)
	self.m_Exchange = self.m_Exchange or { gone = {}, rewired = {}, held = {} }
	self.m_Exchange.isSent = false

	-- VehicleReturn removes every vehicle that is meant, also the ones of Play.
	VehiclePlay:TakeAway(p_IsMeant)
	VehicleReturn:TakeAway(p_IsMeant)
end

---GameplayEdits writes a value next.
---@param p_Path table an EbxEdits path from p_Container
function VehicleRecords:BeforeWrite(p_Container, p_Path)
	local s_Spawner = p_Container:Is('VehicleSpawnReferenceObjectData') and m_Guid(p_Container) or nil

	if s_Spawner ~= nil and (p_Path[1] == 'team' or p_Path[1] == 'spawnDelay') then
		self.m_NewValues[s_Spawner] = self.m_NewValues[s_Spawner] or {}
		self.m_NewValues[s_Spawner][p_Path[1]] = true
	end

	-- The clients need not wait here: others of the same vehicle go on standing, and no record of a standing one changes.
	if s_Spawner ~= nil and AT_SPAWN[p_Path[1]] then
		if GameplayEdits:EntryOf(s_Spawner) ~= nil and self.m_Added[s_Spawner] == nil then
			return
		end

		self:Exchange(function(p_Entity)
			local s_Data = p_Entity.bus.parentRepresentative
			return s_Data ~= nil and m_Guid(s_Data) == s_Spawner
		end)

		return
	end

	if m_IsLive(p_Container, p_Path) then
		return
	end

	local s_Guid = m_Guid(p_Container)
	local s_Above = GameplayRecords:UsersOf(s_Guid)
	local s_Users = {}
	local s_HasUsers = false

	m_Entities('ServerVehicleEntity', function(p_Entity)
		local s_Blueprint = self:BlueprintOf(p_Entity)

		if s_Blueprint ~= nil and s_Users[s_Blueprint] == nil then
			if GameplayRecords:IsRead(s_Blueprint) then
				s_Users[s_Blueprint] = s_Above[s_Blueprint] == true
			else
				local s_Graph = GameplayRecords:Graph({ partition = tostring(p_Entity.data.partitionGuid), instance = s_Blueprint })
				s_Users[s_Blueprint] = s_Graph ~= nil and s_Graph.nodes[s_Guid] ~= nil
			end

			s_HasUsers = s_HasUsers or s_Users[s_Blueprint]
		end
	end)

	-- A spawner could make one before every client has the value.
	local s_Entry = GameplayEdits:EntryOf(s_Guid)
	local s_Partition = ResourceManager:FindDatabasePartition(p_Container.partitionGuid)
	local s_IsOfVehicle = s_Entry ~= nil and s_Entry.vehicle ~= nil or s_Partition ~= nil and
		s_Partition.primaryInstance ~= nil and s_Partition.primaryInstance:Is('VehicleBlueprint')

	if s_HasUsers or s_IsOfVehicle then
		self:Exchange(function(p_Entity)
			local s_IsMeant = s_Users[self:BlueprintOf(p_Entity) or ''] == true

			if s_IsMeant then
				self.m_Exchange.gone[m_Guid(p_Entity.data)] = true
			end

			return s_IsMeant
		end)

		if p_Container:Is('VehicleBlueprint') and CONNECTIONS[p_Path[1]] then
			self.m_Exchange.rewired[m_Guid(VehicleBlueprint(p_Container).object)] = true
		end
	end
end

local function m_HeldKey(p_Guid, p_Path)
	return tostring(p_Guid):lower() .. '/' .. table.concat(p_Path, '/')
end

---Keeps new connections of a vehicle until its last shots have ended (VehicleBuses). BeforeWrite comes first.
---@param p_Record table EbxEdits record
---@return boolean isHeld false when the caller has to write it
function VehicleRecords:Hold(p_Container, p_Record)
	local s_Exchange = self.m_Exchange

	if s_Exchange == nil or not p_Container:Is('VehicleBlueprint') or not CONNECTIONS[p_Record.path[1]] then
		return false
	end

	local s_Key = m_HeldKey(p_Container.instanceGuid, p_Record.path)

	if s_Exchange.held[s_Key] == nil and not VehicleBuses:HasAny({ [m_Guid(VehicleBlueprint(p_Container).object)] = true }) then
		return false
	end

	s_Exchange.held[s_Key] = p_Record

	return true
end

---The value that Hold keeps for a field, or nil.
---@param p_Path table an EbxEdits path
function VehicleRecords:HeldValue(p_Guid, p_Path)
	local s_Record = self.m_Exchange ~= nil and self.m_Exchange.held[m_HeldKey(p_Guid, p_Path)] or nil

	return s_Record ~= nil and s_Record.value or nil
end

function VehicleRecords:WriteHeld()
	for _, l_Record in pairs(self.m_Exchange.held) do
		local s_Done, s_Error = EbxEdits.Apply(l_Record)

		if not s_Done then
			m_Logger:Error('Could not write the connections of a vehicle: ' .. tostring(s_Error))
		end

		GameplayRecords:Forget(l_Record.target.instance)
	end

	self.m_Exchange.held = {}
end

---What the clients must know about an exchange that began since the last call, or nil.
---@return table|nil { id, gone, rewired }
function VehicleRecords:TakeExchange()
	local s_Exchange = self.m_Exchange

	if s_Exchange == nil or s_Exchange.isSent then
		return nil
	end

	self.m_LastId = self.m_LastId + 1
	s_Exchange.id = self.m_LastId
	s_Exchange.isSent = true
	s_Exchange.time = 0
	VehicleBuses:EndShots(s_Exchange.rewired)

	return { id = s_Exchange.id, gone = s_Exchange.gone, rewired = s_Exchange.rewired }
end

function VehicleRecords:OnReady(p_Player, p_Id)
	self.m_Ready[p_Player.id] = p_Id
end

---Why no vehicle may spawn now, as text for the author, or nil.
function VehicleRecords:Waits()
	local s_Refusal = RegisteredCopies:Refusal(true)

	if s_Refusal ~= nil or self.m_Exchange == nil then
		return s_Refusal
	elseif not self.m_Exchange.isSent then
		return 'The vehicles are being exchanged. Try again.'
	elseif next(self.m_Exchange.held) ~= nil then
		return 'The last shots and wrecks of the old vehicle must end first.'
	end

	for _, l_Player in pairs(PlayerManager:GetPlayers()) do
		-- A bot has onlineId 0 and no client.
		if l_Player.onlineId ~= 0 and RegisteredCopies:HasLoaded(l_Player) and (self.m_Ready[l_Player.id] or 0) < self.m_Exchange.id then
			return next(self.m_Exchange.rewired) == nil and 'Wait for ' .. l_Player.name .. ' to receive it.' or
				'The last shots and wrecks of the old vehicle must end first, also at ' .. l_Player.name .. '.'
		end
	end

	return nil
end

function VehicleRecords:OnEngineUpdate(p_Delta)
	if self.m_Exchange ~= nil and self.m_Exchange.isSent and not VehicleBuses:HasAny(self.m_Exchange.rewired) then
		self:WriteHeld()
	end

	while #self.m_WaitingForCopies > 0 and self:Waits() == nil do
		local s_Call = table.remove(self.m_WaitingForCopies, 1)
		s_Call.done(EbxEdits.Typed(EbxEdits.Find(s_Call.blueprint)))
	end

	local s_Exchange = self.m_Exchange

	if s_Exchange == nil then
		if self.m_IsAddedOld and #VehicleReturn.m_Returning == 0 and self:Waits() == nil then
			self:UpdateAdded()
		end

		return
	elseif not s_Exchange.isSent then
		-- An edit stopped with an error before its own Flush.
		GameplayEdits:Flush()
	end

	s_Exchange.time = s_Exchange.time + p_Delta
	local s_Waits = self:Waits()

	-- A client that still has the last shots would stop at a new vehicle with other connections.
	if s_Waits ~= nil and (s_Exchange.time < PATIENCE or next(s_Exchange.rewired) ~= nil) then
		if s_Exchange.time > 1 then
			self:PushWaits(s_Waits)
		end

		return
	end

	if s_Waits ~= nil then
		m_Logger:Error('A client did not write the new values of a vehicle: ' .. s_Waits)
	end

	self.m_Exchange = nil
	self:PushWaits(nil)
	VehicleReturn:PutBack()
	VehiclePlay:PutBack()
end

function VehicleRecords:PushWaits(p_Waits)
	if p_Waits ~= self.m_Waits then
		self.m_Waits = p_Waits
		GameplayCatalog:Push(nil, { event = 'vehicles', waits = p_Waits })
	end
end

function VehicleRecords:OnLevelDestroy()
	self.m_Exchange = nil
	self.m_Ready = {}
	self.m_Waits = nil
	self.m_Originals = {}
	self.m_WaitingForCopies = {}
	self.m_NewValues = {}
	self.m_Added = {}
	self.m_IsAddedOld = false
end

-- The level goes on without the project.
function VehicleRecords:OnUnloading()
	for l_Guid in pairs(self.m_Added) do
		self:DestroyAdded(l_Guid)
	end
end

-- ---------------------------------------------------------------------------------------------
-- New vehicles and places

local function m_KnowsArmor(p_Data)
	return p_Data.materialPair ~= nil and
		ProjectLevel.KnowsArmor(MaterialContainerPair(p_Data.materialPair).physicsPropertyIndex & 0xFF)
end

---The body mass of a vehicle in kg, or nil.
local function m_Mass(p_Data)
	for _, l_Component in pairs(p_Data.components) do
		if l_Component ~= nil and l_Component:Is('ChassisComponentData') then
			local s_Config = ChassisComponentData(l_Component).vehicleConfig
			return s_Config ~= nil and VehicleConfigData(s_Config).bodyMass or nil
		end
	end

	return nil
end

---The armor of the vehicle whose weight is nearest, of those that stand in this level.
---@return table|nil reference
function VehicleRecords:ArmorLike(p_Data)
	local s_Mass = m_Mass(p_Data) or 0
	local s_Armor, s_Distance = nil, math.huge

	for _, l_Place in ipairs(self:Places()) do
		local s_Data = VehicleEntityData(VehicleBlueprint(EbxEdits.Find(l_Place.vehicle)).object)
		local s_New = m_KnowsArmor(s_Data) and math.abs((m_Mass(s_Data) or math.huge) - s_Mass) or math.huge

		if s_New < s_Distance then
			s_Armor, s_Distance = EbxEdits.Reference(s_Data.materialPair), s_New
		end
	end

	return s_Armor
end

---@return table|nil result { row }, string|nil error
function VehicleRecords:Create(p_Op, p_Args)
	local s_Entry, s_Error = GameplayEdits:VehicleEntry(p_Args.vehicle, p_Args.name, p_Op.m_Author)

	if s_Entry == nil then
		return nil, s_Error
	end

	local s_Data = VehicleEntityData(self:Blueprint(p_Args.vehicle).object)
	local s_Armor = not m_KnowsArmor(s_Data) and self:ArmorLike(s_Data) or nil

	if s_Armor ~= nil then
		-- It is no change of the author, because without it weapons do nothing to the vehicle.
		table.insert(s_Entry.records[1].edits, { op = 'set', path = { 'object', 'materialPair' }, value = s_Armor })
		table.insert(s_Entry.copies[2].own, 'materialPair')
	end

	local s_Copy, s_AddError = p_Op:Add(s_Entry)

	if s_Copy == nil then
		return nil, s_AddError
	end

	return { row = GameplayCatalog:_Row('vehicle', EbxEdits.Find(s_Copy)) }
end

local function m_Name(p_Blueprint)
	local s_Row = GameplayCatalog:_Row('vehicle', p_Blueprint)
	return s_Row.name
end

---Where vehicles spawn in this level. Two places can have one record, because the level uses a prefab twice. They change
---together and have isShared.
---@return table[]
function VehicleRecords:Places()
	local s_Places = {}
	local s_ByRecord = {}
	local s_Points = self:_SpawnPoints()

	m_Entities('ServerVehicleSpawnEntity', function(p_Entity)
		local s_Data = VehicleSpawnReferenceObjectData(p_Entity.data)

		if s_Data.blueprint == nil then
			return
		end

		local s_Place = EbxEdits.Reference(s_Data)
		local s_At = SpatialEntity(p_Entity).transform.trans
		local s_Stock = GameplayEdits:StockValue(s_Place, 'Blueprint')
		local s_Other = s_ByRecord[s_Place.instance]
		s_ByRecord[s_Place.instance] = s_Place

		if s_Other ~= nil then
			s_Other.isShared = true
		end

		s_Place.at = { s_At.x, s_At.y, s_At.z }
		s_Place.team = s_Data.team
		s_Place.points = s_Points[s_Place.instance]
		s_Place.delay = s_Data.spawnDelay
		s_Place.start = GameplayEdits:NoteValue(s_Place, 'start')
		s_Place.vehicle = EbxEdits.Reference(s_Data.blueprint)
		s_Place.name = m_Name(s_Data.blueprint)
		s_Place.stock = s_Stock
		s_Place.stockName = m_Name(EbxEdits.Find(s_Stock))
		s_Place.isShared = s_Other ~= nil
		s_Place.isAdded = GameplayEdits:EntryOf(s_Place.instance) ~= nil
		table.insert(s_Places, s_Place)
	end)

	return s_Places
end

---The level, then the parts of it that the running game mode loads.
---@return DataContainer[]
local function m_Worlds()
	local s_Level = LevelData(ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName()))
	local s_Worlds = { s_Level }

	for _, l_Object in pairs(s_Level.objects) do
		if l_Object ~= nil and l_Object:Is('SubWorldReferenceObjectData') then
			local s_World = ResourceManager:SearchForDataContainer(SubWorldReferenceObjectData(l_Object).bundleName)
			table.insert(s_Worlds, s_World ~= nil and s_World:Is('SubWorldData') and SubWorldData(s_World) or nil)
		end
	end

	return s_Worlds
end

---The points where the vehicles of spawners stand. Each has a team too, and a spawner of another team does not use it.
---@return table<string, table[]> points guid of the spawner -> { partition, instance }
function VehicleRecords:_SpawnPoints()
	local s_Field = MathUtils:FNVHash('AlternativeSpawnPoints')
	local s_Points = {}

	for _, l_World in ipairs(m_Worlds()) do
		for _, l_Link in pairs(l_World.linkConnections) do
			if l_Link.sourceFieldId == s_Field and l_Link.source ~= nil and l_Link.target ~= nil then
				local s_Spawner = m_Guid(l_Link.source)
				s_Points[s_Spawner] = s_Points[s_Spawner] or {}
				table.insert(s_Points[s_Spawner], EbxEdits.Reference(l_Link.target))
			end
		end
	end

	return s_Points
end

---@param p_Places table[] { partition, instance } of the spawners
---@param p_Values table<string, any> field of the spawner -> value
---@return boolean|nil ok, string|nil error
function VehicleRecords:SetPlaces(p_Op, p_Places, p_Values)
	p_Op.m_Args.scope = 'placement'

	for _, l_Place in ipairs(p_Places) do
		for l_Field, l_Value in pairs(p_Values) do
			local s_Change, s_Error = p_Op:Set({ partition = l_Place.partition, instance = l_Place.instance:lower() }, l_Field, l_Value)

			if s_Change == nil then
				return nil, s_Error
			end
		end
	end

	if p_Values.Team ~= nil then
		local s_Points = self:_SpawnPoints()

		for _, l_Place in ipairs(p_Places) do
			for _, l_Point in ipairs(s_Points[l_Place.instance:lower()] or {}) do
				local s_Change, s_Error = p_Op:Set(l_Point, 'Team', p_Values.Team)

				if s_Change == nil then
					return nil, s_Error
				end
			end
		end
	end

	return true
end

---The blueprint of a vehicle that can stand in this level for the players.
---@return DataContainer|nil blueprint, string|nil error
function VehicleRecords:ForPlace(p_Vehicle)
	local s_Vehicle, s_Error = self:Blueprint(p_Vehicle)

	if s_Vehicle ~= nil and not m_KnowsArmor(VehicleEntityData(s_Vehicle.object)) then
		return nil, 'Weapons do nothing to this vehicle in this level. Duplicate it, and place the copy.'
	end

	local s_Refusal = s_Vehicle ~= nil and VehicleUpgrades:RefusalFor(s_Vehicle) or nil

	if s_Refusal ~= nil then
		return nil, s_Refusal
	end

	return s_Vehicle, s_Error
end

---{ vehicle, places, values }: another vehicle for these places, other values of their spawners by field, or both.
---@return table|nil result, string|nil error
function VehicleRecords:Place(p_Op, p_Args)
	local s_Values = p_Args.values or {}

	if p_Args.vehicle ~= nil then
		local s_Vehicle, s_Error = self:ForPlace(p_Args.vehicle)

		if s_Vehicle == nil then
			return nil, s_Error
		end

		s_Values.Blueprint = EbxEdits.Reference(s_Vehicle)
	end

	return self:SetPlaces(p_Op, p_Args.places or {}, s_Values)
end

---The record of a new place with the values of p_Source, or with the usual ones when there is none, as on a new map.
---@param p_Source table|nil one of VehicleRecords:Places
local function m_PlaceRecord(p_Source)
	local s_Record = { op = 'duplicate', register = true, edits = {} }

	if p_Source == nil then
		local s_Worlds = m_Worlds()
		s_Record.type = 'VehicleSpawnReferenceObjectData'
		s_Record.target = { partition = tostring(s_Worlds[#s_Worlds].partitionGuid):lower() }

		for l_Field, l_Value in pairs(USUAL_PLACE) do
			table.insert(s_Record.edits, { op = 'set', path = { l_Field }, value = l_Value })
		end

		return s_Record
	end

	local s_Entry = GameplayEdits:EntryOf(p_Source.instance)

	if s_Entry ~= nil then
		local s_Own = s_Entry.records[1]
		s_Record.type, s_Record.target = s_Own.type, s_Own.target

		for _, l_Edit in ipairs(s_Own.edits) do
			table.insert(s_Record.edits, l_Edit)
		end
	else
		s_Record.target = { partition = p_Source.partition, instance = p_Source.instance }
	end

	-- The new place does not follow its source, so it takes the values that the project gave the source.
	for _, l_Change in ipairs(GameplayEdits:ChangesOf(p_Source.instance)) do
		table.insert(s_Record.edits, { op = 'set', path = GameplayEdits.PathOf(l_Change.field), value = l_Change.value })
	end

	return s_Record
end

---{ vehicle, transform, from }: a new place for a vehicle. It is a copy of a spawner, because a vehicle has its collision
---only where the game mode's own spawners are: of the place `from`, else of one that the game gives this vehicle, else of
---any one. Without `from` it is of the side that has the nearest place, and its first vehicle comes at once.
---@return table|nil result { place }, string|nil error
function VehicleRecords:AddPlace(p_Op, p_Args)
	local s_Vehicle, s_Error = self:ForPlace(p_Args.vehicle)

	if s_Vehicle == nil then
		return nil, s_Error
	end

	if type(p_Args.transform) ~= 'table' then
		return nil, 'addPlace needs a transform.'
	end

	local s_Stock = GameplayEdits:OriginalOf(EbxEdits.Reference(s_Vehicle))
	local s_Source, s_From, s_Nearest, s_Distance = nil, nil, nil, math.huge
	local s_At = p_Args.transform.trans

	for _, l_Place in ipairs(self:Places()) do
		local s_ToPlace = Vec3(s_At.x, s_At.y, s_At.z):Distance(Vec3(table.unpack(l_Place.at)))

		if s_ToPlace < s_Distance then
			s_Nearest, s_Distance = l_Place, s_ToPlace
		end

		if p_Args.from ~= nil and l_Place.instance == p_Args.from.instance:lower() then
			s_From = l_Place
		elseif not l_Place.isAdded and (s_Source == nil or l_Place.stock.instance == s_Stock.instance) then
			s_Source = l_Place
		end
	end

	local s_Guid = tostring(GenerateGuid()):lower()
	local s_Record = m_PlaceRecord(s_From or s_Source)
	s_Record.guid = s_Guid

	local s_Values = { blueprint = EbxEdits.Reference(s_Vehicle), blueprintTransform = p_Args.transform, enabled = true, autoSpawn = true,
		initialAutoSpawn = true }

	if s_From == nil then
		s_Values.initialSpawnDelay = 0
		s_Values.team = s_Nearest ~= nil and s_Nearest.team or nil
	end

	for l_Field, l_Value in pairs(s_Values) do
		table.insert(s_Record.edits, { op = 'set', path = { l_Field }, value = l_Value })
	end

	local s_Prefab = { partition = s_Record.target.partition, instance = ProjectLevel.PlacePrefab(s_Guid) }
	local s_Added, s_AddError = p_Op:Add({
		partition = s_Prefab.partition,
		instance = s_Guid,
		type = 'VehicleSpawnReferenceObjectData',
		label = 'New place of ' .. m_Name(s_Vehicle),
		author = p_Op.m_Author,
		seq = ProjectManager:NextEditSeq(),
		records = {
			s_Record,
			{ op = 'duplicate', type = 'SpatialPrefabBlueprint', target = { partition = s_Prefab.partition }, guid = s_Prefab.instance,
				register = true },
			-- Without it a client loses the game when the spawner arrives.
			{ op = 'set', target = s_Prefab, path = { 'needNetworkId' }, value = true },
			{ op = 'set', target = s_Prefab, path = { 'objects' }, value = { { partition = s_Prefab.partition, instance = s_Guid } } },
		},
		copies = { { instance = s_Guid, own = {} } },
	})

	if s_Added == nil then
		return nil, s_AddError
	end

	local s_Place = { partition = s_Added.partition, instance = s_Added.instance }

	if s_From ~= nil and s_From.start ~= nil then
		local s_Ok, s_NoteError = p_Op:Note(s_Place, 'start', s_From.start)

		if not s_Ok then
			return nil, s_NoteError
		end
	end

	return { place = s_Place }
end

---{ vehicle, list = { { transform, from } } }: several new places for a vehicle, as with addPlace.
---@return table|nil result { places }, string|nil error
function VehicleRecords:AddPlaces(p_Op, p_Args)
	local s_Places = {}

	for _, l_New in ipairs(p_Args.list) do
		local s_Result, s_Error = self:AddPlace(p_Op, { vehicle = p_Args.vehicle, transform = l_New.transform, from = l_New.from })

		if s_Result == nil then
			return nil, s_Error
		end

		table.insert(s_Places, s_Result.place)
	end

	return { places = s_Places }
end

---@return table|nil result, string|nil error
function VehicleRecords:RemovePlace(p_Op, p_Args)
	if GameplayEdits:EntryOf(p_Args.place.instance:lower()) == nil then
		return nil, 'Only a place that you added can be removed.'
	end

	return self:SetPlaces(p_Op, { p_Args.place }, { Excluded = true })
end

---The places can have changed.
function VehicleRecords:ChangePlaces()
	if next(self.m_NewValues) ~= nil then
		m_Entities('ServerVehicleSpawnEntity', function(p_Entity)
			local s_New = self.m_NewValues[m_Guid(p_Entity.data)]
			local s_Spawner = SpawnEntity(p_Entity)

			if s_New ~= nil and s_New.team then
				s_Spawner.teamId = VehicleSpawnReferenceObjectData(p_Entity.data).team
			end

			if s_New ~= nil and s_New.spawnDelay then
				s_Spawner.spawnTimer = s_Spawner.spawnDelay
			end
		end)

		self.m_NewValues = {}
	end

	-- In a Test Build the project's own places are in the level already.
	self.m_IsAddedOld = not BuildTest:IsActive()
end

---Takes the spawners of an own place away, with their vehicles.
function VehicleRecords:DestroyAdded(p_Guid)
	for _, l_Entity in pairs(self.m_Added[p_Guid].entities) do
		for _, l_Vehicle in pairs(l_Entity:Is('ServerVehicleSpawnEntity') and SpawnEntity(l_Entity).spawnedControllables or {}) do
			VehicleReturn.Empty(ControllableEntity(l_Vehicle))
			l_Vehicle:Destroy()
		end

		l_Entity:Destroy()
	end

	self.m_Added[p_Guid] = nil
end

---Makes the spawners of the project's own places in this level, and takes those away that the project does not have any
---more or has at another place.
function VehicleRecords:UpdateAdded()
	self.m_IsAddedOld = false

	local s_Wanted = {}
	local s_IsNew = false

	for _, l_Entry in ipairs(GameplayEdits.m_Duplicates) do
		local s_Found = l_Entry.type == 'VehicleSpawnReferenceObjectData' and EbxEdits.Find(l_Entry)

		if s_Found then
			local s_Spawner = VehicleSpawnReferenceObjectData(s_Found)
			s_Wanted[l_Entry.instance] = not s_Spawner.excluded and s_Spawner or nil
		end
	end

	for l_Guid, l_Added in pairs(self.m_Added) do
		if s_Wanted[l_Guid] == nil or tostring(s_Wanted[l_Guid].blueprintTransform) ~= l_Added.at then
			self:DestroyAdded(l_Guid)
			s_IsNew = true
		end
	end

	for l_Guid, l_Spawner in pairs(s_Wanted) do
		if self.m_Added[l_Guid] == nil then
			local s_Params = EntityCreationParams()
			s_Params.transform = LinearTransform()
			s_Params.networked = true

			local s_Bus = EntityManager:CreateEntitiesFromBlueprint(EbxEdits.Typed(EbxEdits.Find({
				partition = tostring(l_Spawner.partitionGuid), instance = ProjectLevel.PlacePrefab(l_Guid) })), s_Params)

			if s_Bus ~= nil then
				s_IsNew = true
				self.m_Added[l_Guid] = { entities = s_Bus.entities, at = tostring(l_Spawner.blueprintTransform) }

				for _, l_Entity in pairs(s_Bus.entities) do
					l_Entity:Init(Realm.Realm_Server, true)
				end
			else
				m_Logger:Error('Could not make the place ' .. l_Guid)
			end
		end
	end

	-- The editors read the places again.
	if s_IsNew then
		GameplayEdits:PushChanges()
	end
end

---A copy takes over the changes of a stock vehicle and stands at some of its places. The stock vehicle goes back.
---@return table|nil result { row }, string|nil error
function VehicleRecords:Narrow(p_Op, p_Args)
	local s_Stock = tostring(p_Args.vehicle.instance):lower()
	local s_Places = p_Args.places

	if GameplayEdits:EntryOf(s_Stock) ~= nil then
		return nil, 'This is a vehicle of your own already. Duplicate it.'
	end

	if s_Places == nil then
		s_Places = {}

		for _, l_Place in ipairs(self:Places()) do
			if l_Place.vehicle.instance == s_Stock then
				table.insert(s_Places, l_Place)
			end
		end
	end

	-- A change that points the stock vehicle at its own copy of a shared record has no meaning for the new vehicle, which
	-- gets own copies itself.
	local function IsOwnCopy(p_Record)
		local s_Entry = p_Record ~= nil and GameplayEdits:EntryOf(p_Record.instance)
		return s_Entry and s_Entry.owner == s_Stock and s_Entry.isReplacement
	end

	local s_Resets, s_Changes = {}, {}

	for _, l_Id in ipairs(GameplayEdits.m_Order) do
		local s_Change = GameplayEdits.m_Changes[l_Id]

		if s_Change.kind == 'vehicle' and s_Change.scope == 'vehicle' and self:Owns(p_Args.vehicle, s_Change.instance) then
			table.insert(s_Resets, { id = s_Change.id, before = s_Change, after = nil })

			if type(s_Change.value) ~= 'table' or not IsOwnCopy(s_Change.value.instance and s_Change.value) then
				table.insert(s_Changes, s_Change)
			end
		end
	end

	local s_Reset, s_ResetError = p_Op:Run(s_Resets)

	if not s_Reset then
		return nil, s_ResetError
	end

	local s_Result, s_Error = self:Create(p_Op, p_Args)

	if s_Result == nil then
		return nil, s_Error
	end

	local s_Guid = s_Result.row.instance:lower()
	local s_Vehicle = { partition = s_Result.row.partition:lower(), instance = s_Guid }
	p_Op.m_Args.path = s_Result.row.path
	p_Op.m_Args.scope = 'vehicle'

	-- A value that names a record of the stock vehicle names that of the new one.
	local function ValueOf(p_Value)
		if type(p_Value) ~= 'table' then
			return p_Value
		elseif p_Value.instance ~= nil then
			local s_Copy = GameplayEdits:OwnedCopyOf(s_Guid, p_Value.instance:lower())
			return s_Copy ~= nil and { partition = p_Value.partition, instance = s_Copy } or p_Value
		end

		local s_Value = {}

		for l_Key, l_Value in pairs(p_Value) do
			s_Value[l_Key] = ValueOf(l_Value)
		end

		return s_Value
	end

	for _, l_Change in ipairs(s_Changes) do
		local s_Target, s_OwnError = p_Op:Own(s_Vehicle, GameplayEdits:OriginalOf(l_Change))

		if s_Target == nil then
			return nil, s_OwnError
		end

		local s_Done, s_SetError = p_Op:Set(s_Target, l_Change.field, ValueOf(l_Change.value))

		if s_Done == nil then
			return nil, s_SetError
		end
	end

	local s_Ok, s_PlaceError = self:SetPlaces(p_Op, s_Places, { Blueprint = s_Vehicle })

	return s_Ok and s_Result or nil, s_PlaceError
end

---{ vehicle, name, picture, image }, as WeaponLoadouts:MenuNote takes them. Without a field the kill feed and the vehicle's
---display show the name of the vehicle in the project and the picture of its source.
function VehicleRecords:SetMenu(p_Op, p_Args)
	if GameplayEdits:EntryOf(tostring(p_Args.vehicle.instance):lower()) == nil then
		return nil, 'Only a new vehicle can have its own name and picture. Duplicate this vehicle first.'
	end

	local s_Menu, s_Error = WeaponLoadouts:MenuNote(p_Args)

	if s_Menu == nil then
		return nil, s_Error
	end

	return p_Op:Note(p_Args.vehicle, 'menu', next(s_Menu) ~= nil and s_Menu or nil)
end

---{ places, start }: start is { height, speed } in m above the place and in m/s, or nil for a start on the ground. A vehicle
---goes there when a driver gets in at the place.
---@return boolean|nil ok, string|nil error
function VehicleRecords:SetStart(p_Op, p_Args)
	local s_Start = p_Args.start

	if s_Start ~= nil and (type(s_Start.height) ~= 'number' or type(s_Start.speed) ~= 'number') then
		return nil, 'A start in the air needs a height and a speed.'
	end

	for _, l_Place in ipairs(p_Args.places) do
		local s_Ok, s_Error = p_Op:Note(l_Place, 'start', s_Start)

		if not s_Ok then
			return nil, s_Error
		end
	end

	return true
end

---The places of a project whose vehicles start in the air, for ProjectLevel.SetVehicleStarts.
---@param p_Records table[] GameplayEdits:ExportForProject
function VehicleRecords:Starts(p_Records)
	local s_Starts = {}

	for _, l_Record in ipairs(p_Records) do
		if l_Record.scope == 'note' and l_Record.field == '@start' then
			s_Starts[l_Record.instanceGuid:lower()] = l_Record.value
		end
	end

	return s_Starts
end

---The new vehicles of a project for the statistics of the game, which know a vehicle by its VehicleEntityData.
---@param p_Records table[] GameplayEdits:ExportForProject
---@return table[] list { copy, source = that of the game's vehicle }
function VehicleRecords:Statistics(p_Records)
	local s_Sources, s_List = {}, {}

	for _, l_Record in ipairs(p_Records) do
		-- The VehicleEntityData is the second copy (GameplayEdits:VehicleEntry). An earlier entry can be its source.
		local s_Data = l_Record.kind == 'duplicate' and l_Record.type == 'VehicleBlueprint' and l_Record.copies[2]

		if s_Data then
			s_Sources[s_Data.instance] = s_Sources[s_Data.source] or s_Data.source
			table.insert(s_List, { copy = s_Data.instance, source = s_Sources[s_Data.instance] })
		end
	end

	return s_List
end

---True when a record belongs to one stock vehicle alone.
function VehicleRecords:Owns(p_Vehicle, p_Instance)
	local s_Graph = GameplayRecords:Graph(p_Vehicle)

	return s_Graph ~= nil and s_Graph.nodes[p_Instance] ~= nil and
		GameplayRecords:IsOwn(tostring(p_Vehicle.instance):lower(), p_Instance)
end

VehicleRecords = VehicleRecords()

return VehicleRecords
