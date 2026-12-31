-- The placed objects of a project as objects in world parts, all in one partition.
--
-- It uses tables only, so it also runs outside of the game.
local PlacedObjects = {}

local EbxEdits = require '__shared/EbxEdits'
local PrefabBuilder = require 'PrefabBuilder'
local Transforms = require 'Transforms'

local Append, Ref = PrefabBuilder.Append, PrefabBuilder.Ref

-- The game's registration of entities can't take one huge part.
local OBJECTS_PER_PART = 250

---A vehicle that both teams can take, with the values of the neutral vehicles in the levels of the game. The client crashes on a
---vehicle that a plain ReferenceObjectData made.
function PlacedObjects.VehicleSpawn()
	local s_Still = Transforms.New(0, 0, 0, 0)

	return {
		['$type'] = 'VehicleSpawnReferenceObjectData', AirdropTransform = s_Still, AirDropCarrierTransform = s_Still,
		ControllableInput = s_Still, ControllableTransform = s_Still, Team = 'TeamNeutral', Enabled = true, AutoSpawn = true,
		InitialAutoSpawn = true, SpawnDelay = 30, MaxCount = 0, MaxCountSimultaneously = 1, SpawnAreaRadius = 2.5,
		SpawnProtectionRadius = 20, SpawnProtectionFriendlyKilledTime = 30, SpawnProtectionCheckAllTeams = true,
		ClearBangersOnSpawn = true, TakeControlOnTransformChange = true, ReturnControlOnIdle = true, OnlySendEventForHumanPlayers = true,
		UseAsSpawnPoint = true, TimeUntilAbandoned = 10, TimeUntilAbandonedIsDestroyed = 10, BotBailOutDelay = 0.5, RespawnRange = 15,
		KeepAliveRadius = 20, AffectedByImpulse = true, EnterRestriction = 'EntryEnterRestriction_NoRestriction'
	}
end

---@param p_Values number[] left, up, forward and trans
local function TransformOf(p_Values)
	local function Vector(p_First)
		return { x = p_Values[p_First], y = p_Values[p_First + 1], z = p_Values[p_First + 2] }
	end

	return { right = Vector(1), up = Vector(4), forward = Vector(7), trans = Vector(10) }
end

local function ObjectOf(p_Placement)
	local s_Object

	if p_Placement.blueprint.type == 'VehicleBlueprint' then
		s_Object = PlacedObjects.VehicleSpawn()
	elseif p_Placement.blueprint.type == 'EffectBlueprint' then
		s_Object = { ['$type'] = 'EffectReferenceObjectData', AutoStart = true }
	else
		s_Object = { ['$type'] = 'ReferenceObjectData' }
	end

	s_Object.Blueprint = Ref(p_Placement.blueprint.partition, p_Placement.blueprint.instance)
	s_Object.BlueprintTransform = TransformOf(p_Placement.transform)
	s_Object.Excluded = p_Placement.excluded
	-- ProjectLevel or NewMapLevel numbers the objects.
	s_Object.IndexInBlueprint = 0

	if p_Placement.variation ~= nil then
		s_Object.ObjectVariation = Ref(p_Placement.variation.partition, p_Placement.variation.instance)
	end

	return s_Object
end

---@param p_Name string begins the name of the partition. The identifiers derive from it and from the ids of the placements.
---@param p_Placements table[] { id, blueprint, transform, excluded, variation }. blueprint is { partition, instance, type }, transform has
---12 numbers, and variation is { partition, instance } or nil.
---@return table|nil partition nil without placements
---@return table|nil world the identifiers for ProjectLevel: { partition, parts, objects }. objects has them by the ids of the placements.
function PlacedObjects.Build(p_Name, p_Placements)
	if #p_Placements == 0 then
		return nil
	end

	local function Key(p_Seed)
		return EbxEdits.DeriveGuid(p_Name .. p_Seed):lower()
	end

	local s_World = { partition = Key('/world'), parts = {}, objects = {} }
	local s_Instances = {}
	local s_Part

	for l_Index, l_Placement in ipairs(p_Placements) do
		if (l_Index - 1) % OBJECTS_PER_PART == 0 then
			local s_Id = Key('/world part/' .. #s_World.parts)
			table.insert(s_World.parts, s_Id)
			s_Part = { ['$type'] = 'WorldPartData', Name = p_Name .. '/World' .. #s_World.parts, Enabled = true }
			s_Instances[s_Id] = s_Part
		end

		local s_Type = l_Placement.blueprint.type
		s_Part.NeedNetworkId = s_Part.NeedNetworkId or s_Type == 'SpatialPrefabBlueprint' or s_Type == 'VehicleBlueprint'

		local s_Id = Key('/object/' .. l_Placement.id)
		s_Instances[s_Id] = ObjectOf(l_Placement)
		s_World.objects[l_Placement.id] = s_Id
		Append(s_Part, 'Objects', Ref(s_World.partition, s_Id))
	end

	return {
		Name = p_Name:lower() .. '/world', PartitionGuid = s_World.partition, PrimaryInstanceGuid = s_World.parts[1], Instances = s_Instances
	}, s_World
end

return PlacedObjects
