---@class GamePartitions
-- Partitions of the game as Rime reads them from the game files, so also those that the loaded game mode does not have. Rime
-- answers later. That is why code that needs a partition runs in a coroutine, which waits here for the answer.
--
-- A reference in a partition is { PartitionGuid, InstanceGuid }, or json.null.
local GamePartitions = {}
GamePartitions.__index = GamePartitions

-- Types with those that derive from them.
GamePartitions.PREFABS = {
	PrefabBlueprint = true, LogicPrefabBlueprint = true, SpatialPrefabBlueprint = true, SubWorldData = true, WorldData = true,
	LevelData = true, WorldPartData = true
}
GamePartitions.OBJECTS = {
	ReferenceObjectData = true, CharacterSpawnReferenceObjectData = true, EffectReferenceObjectData = true,
	LogicReferenceObjectData = true, SpatialReferenceObjectData = true, SpawnReferenceObjectData = true,
	SubWorldReferenceObjectData = true, VehicleSpawnReferenceObjectData = true, VisualEnvironmentReferenceObjectData = true,
	WorldPartReferenceObjectData = true
}
-- Those of OBJECTS that can place a prefab.
local PLACES = {
	ReferenceObjectData = true, LogicReferenceObjectData = true, SpatialReferenceObjectData = true, SubWorldReferenceObjectData = true,
	WorldPartReferenceObjectData = true
}
GamePartitions.CAMERAS = { CameraEntityData = true, LookAtCameraEntityData = true }
GamePartitions.SHAPES = { VolumeVectorShapeData = true, PathfindingBuildOrderData = true }

function GamePartitions.New()
	return setmetatable({ m_Partitions = {} }, GamePartitions)
end

---The keys of a table in a fixed order.
function GamePartitions.Keys(p_Table)
	local s_Keys = {}

	for l_Key, _ in pairs(p_Table) do
		table.insert(s_Keys, l_Key)
	end

	table.sort(s_Keys)

	return s_Keys
end

---Runs a function that reads partitions.
---@param p_Function function
---@param p_Read function (names, answer) asks Rime for partitions by their names or guids, and calls answer with the report of
---read_partitions or with nil and the reason
---@param p_Done function (error, ...) error is nil, or what p_Function gave to error(). The others are its results.
function GamePartitions.Run(p_Function, p_Read, p_Done)
	local s_Thread = coroutine.create(p_Function)

	local function Continue(...)
		local s_Results = table.pack(coroutine.resume(s_Thread, ...))

		if not s_Results[1] then
			p_Done(s_Results[2])
		elseif coroutine.status(s_Thread) == 'dead' then
			p_Done(nil, table.unpack(s_Results, 2, s_Results.n))
		else
			p_Read(s_Results[2], Continue)
		end
	end

	Continue()
end

---Reads the partitions that are not here yet with one request. Without it, each of them takes a request of its own.
---@param p_Wanted table[] names, or references
function GamePartitions:Load(p_Wanted)
	local s_Names, s_IsAsked = {}, {}

	for _, l_Wanted in ipairs(p_Wanted) do
		local s_Name = (l_Wanted.PartitionGuid or l_Wanted):lower()

		if self.m_Partitions[s_Name] == nil and not s_IsAsked[s_Name] then
			s_IsAsked[s_Name] = true
			table.insert(s_Names, s_Name)
		end
	end

	if #s_Names == 0 then
		return
	end

	local s_Report, s_Reason = coroutine.yield(s_Names)

	if s_Report == nil then
		error({ problem = s_Reason }, 0)
	elseif s_Report.missing[1] ~= nil then
		error({ problem = 'The game has no ' .. table.concat(s_Report.missing, ', ') .. '.' }, 0)
	end

	for l_Index, l_Partition in ipairs(s_Report.partitions) do
		l_Partition.ids = GamePartitions.Keys(l_Partition.Instances)
		self.m_Partitions[s_Names[l_Index]] = l_Partition
		self.m_Partitions[l_Partition.PartitionGuid:lower()] = l_Partition
	end
end

---@param p_Wanted string|table a name or a reference
function GamePartitions:Open(p_Wanted)
	self:Load({ p_Wanted })

	return self.m_Partitions[(p_Wanted.PartitionGuid or p_Wanted):lower()]
end

---The id of the instance that a reference names, or nil for no reference.
function GamePartitions.IdOf(p_Reference)
	return type(p_Reference) == 'table' and p_Reference.InstanceGuid or nil
end

---The instance that a reference names, or nil.
function GamePartitions:Find(p_Reference)
	if type(p_Reference) == 'table' then
		return self:Open(p_Reference).Instances[p_Reference.InstanceGuid]
	end
end

---Whether a type is one of p_Types: a name, or the names as keys.
local function IsOf(p_Type, p_Types)
	return p_Type == p_Types or type(p_Types) == 'table' and p_Types[p_Type] == true
end

---Every instance of a type, by its id: id, instance. The order does not depend on the file.
---@param p_Partition table one of the game, or a copy of PrefabBuilder
---@param p_Types string|table<string, boolean> one of the sets below for a type with derived ones
function GamePartitions.Each(p_Partition, p_Types)
	local s_Ids = p_Partition.ids or GamePartitions.Keys(p_Partition.Instances)
	local s_Index = 0

	return function()
		while s_Index < #s_Ids do
			s_Index = s_Index + 1
			local s_Id = s_Ids[s_Index]
			local s_Instance = p_Partition.Instances[s_Id]

			if IsOf(s_Instance['$type'], p_Types) then
				return s_Id, s_Instance
			end
		end
	end
end

---Whether p_Instance is there and has one of these types.
function GamePartitions.Is(p_Instance, p_Types)
	return p_Instance ~= nil and IsOf(p_Instance['$type'], p_Types)
end

---The field that a prefab or sub-world connects to a field of one of its objects, or nil.
---@param p_Root table the primary instance
---@param p_Id string the id of the object
function GamePartitions.SourceFieldOf(p_Root, p_Id, p_Field)
	for _, l_Wire in ipairs(p_Root.PropertyConnections) do
		if l_Wire.TargetFieldId == p_Field and GamePartitions.IdOf(l_Wire.Target) == p_Id then
			return l_Wire.SourceFieldId
		end
	end
end

---The primary instance.
function GamePartitions.Root(p_Partition)
	return p_Partition.Instances[p_Partition.PrimaryInstanceGuid]
end

---The blueprints that the objects of a partition refer to, for Load. Those of vehicles, soldiers, effects and environments are
---no prefabs, so they are not in the list.
function GamePartitions.Blueprints(p_Partition)
	local s_Blueprints = {}

	for _, l_Object in GamePartitions.Each(p_Partition, PLACES) do
		if type(l_Object.Blueprint) == 'table' then
			table.insert(s_Blueprints, l_Object.Blueprint)
		end
	end

	return s_Blueprints
end

return GamePartitions
