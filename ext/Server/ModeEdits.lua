---@class ModeEdits
-- The changes of the game's own data in one game mode that ready-made objects need, as EbxEdits records. ProjectLevel writes them
-- when the level loads.
--
-- A sub-world gives its prefabs their values through the fields of its interface and property connections. World below is such
-- a sub-world: { partition, root, target, fields }.
local ModeEdits = {}
ModeEdits.__index = ModeEdits

local AssetFactory = require '__shared/Modules/AssetFactory'
local GamePartitions = require 'GamePartitions'
local Transforms = require 'Transforms'

local Id = AssetFactory.NameHash

local TARGET = 1 -- FieldAccessType_Target
-- EventConnectionTargetType: who gets an event.
ModeEdits.CLIENT = 2
ModeEdits.SERVER = 3

-- The prefab of the ready-made objects (ReadyPrefabs). ProjectLevel puts in the reference to it.
ModeEdits.READY = { object = 'ready', mode = true }

function ModeEdits.New()
	return setmetatable({ records = {} }, ModeEdits)
end

---A setting for a field that takes a whole number.
function ModeEdits.Whole(p_Number)
	return math.floor(p_Number + 0.5)
end

---What a record needs to name an instance.
---@param p_Reference table a reference in a partition of the game
function ModeEdits.Ref(p_Reference)
	return { partition = p_Reference.PartitionGuid, instance = p_Reference.InstanceGuid }
end

function ModeEdits.RefIn(p_Partition, p_Id)
	return { partition = p_Partition.PartitionGuid, instance = p_Id }
end

---A sub-world of the level.
function ModeEdits.World(p_Partition)
	local s_Root = GamePartitions.Root(p_Partition)

	return {
		partition = p_Partition, root = s_Root, target = ModeEdits.RefIn(p_Partition, p_Partition.PrimaryInstanceGuid),
		fields = type(s_Root.Descriptor) == 'table' and p_Partition.Instances[s_Root.Descriptor.InstanceGuid].Fields or {}
	}
end

---The spawn protection of a score rule, flag or base as { field, value } of a spawn, with the field names of records.
---@param p_Values table its settings
function ModeEdits.Protection(p_Values)
	return {
		{ 'spawnProtectionRadius', p_Values.enemy },
		{ 'spawnProtectionFriendlyKilledCount', ModeEdits.Whole(p_Values.deaths) },
		{ 'spawnProtectionFriendlyKilledTime', p_Values.deathTime },
		{ 'spawnProtectionCheckAllTeams', p_Values.allTeams }
	}
end

---Gives a spawn the protection of a score rule, flag or base.
---@param p_Values table its settings
function ModeEdits:ProtectSpawn(p_Target, p_Values)
	for _, l_Setting in ipairs(ModeEdits.Protection(p_Values)) do
		self:Set(p_Target, { l_Setting[1] }, l_Setting[2])
	end
end

-- ---------------------------------------------------------------------------------------------
-- Records

function ModeEdits:Set(p_Target, p_Path, p_Value)
	table.insert(self.records, { label = 'Ready-made object', op = 'set', target = p_Target, path = p_Path, value = p_Value })
end

---Adds an element to an array.
---@param p_Fields table<string, any>
function ModeEdits:Add(p_Target, p_Path, p_Type, p_Fields)
	local s_Fields = {}

	for l_Name, l_Value in pairs(p_Fields) do
		s_Fields[l_Name] = { value = l_Value }
	end

	table.insert(self.records, {
		label = 'Ready-made object', op = 'add', target = p_Target, path = p_Path, element = { type = p_Type, fields = s_Fields }
	})
end

---Gives the interface of a sub-world or prefab a field with a value.
---@param p_Value string such as "Int32 5"
function ModeEdits:AddField(p_Target, p_Field, p_Value)
	self:Add(p_Target, { 'descriptor', 'fields' }, 'DataField', { id = p_Field, value = p_Value, accessType = TARGET })
end

---Changes the value of a field that the interface has.
function ModeEdits:SetField(p_World, p_Field, p_Value)
	for l_Index, l_Field in ipairs(p_World.fields) do
		if l_Field.Id == p_Field then
			self:Set(p_World.target, { 'descriptor', 'fields', l_Index, 'value' }, p_Value)
			return
		end
	end

	error('no interface field ' .. p_Field .. ' in ' .. p_World.partition.Name)
end

function ModeEdits:Wire(p_Target, p_Source, p_From, p_To, p_Field)
	self:Add(p_Target, { 'propertyConnections' }, 'PropertyConnection',
		{ source = p_Source, sourceFieldId = p_From, target = p_To, targetFieldId = p_Field })
end

function ModeEdits:WireLink(p_Target, p_Source, p_From, p_To, p_Field)
	self:Add(p_Target, { 'linkConnections' }, 'LinkConnection',
		{ source = p_Source, sourceFieldId = p_From, target = p_To, targetFieldId = p_Field })
end

---@param p_Side number|nil CLIENT, or SERVER without it
function ModeEdits:WireEvent(p_Target, p_Source, p_Event, p_To, p_Action, p_Side)
	self:Add(p_Target, { 'eventConnections' }, 'EventConnection', {
		source = p_Source, ['sourceEvent.id'] = p_Event, target = p_To, ['targetEvent.id'] = p_Action,
		targetType = p_Side or ModeEdits.SERVER
	})
end

---Gives a field of the prefabs in a sub-world a value.
---@param p_Object string|nil the id of the only object that gets it. Without it all get it.
---@return boolean whether the sub-world sets that field
function ModeEdits:SetValue(p_World, p_Field, p_Value, p_Object)
	local s_Input = p_Object == nil and p_Field or Id(('%s/%d'):format(p_Object, p_Field))
	local s_IsSet = false

	for l_Index, l_Wire in ipairs(p_World.root.PropertyConnections) do
		if l_Wire.TargetFieldId == p_Field and (p_Object == nil or GamePartitions.IdOf(l_Wire.Target) == p_Object) then
			-- Some levels give both teams one field. This gives each a field of its own.
			self:Set(p_World.target, { 'propertyConnections', l_Index, 'sourceFieldId' }, s_Input)

			if not s_IsSet then
				self:AddField(p_World.target, s_Input, p_Value)
				s_IsSet = true
			end
		end
	end

	return s_IsSet
end

---Gives a transform of the level to one placed prefab.
---@param p_Layer table the partition of the world part with the prefab
---@param p_Id string the id of the prefab there
---@param p_Field number the field of the prefab for the transform
function ModeEdits:PlaceTransform(p_World, p_Layer, p_Id, p_Field, p_Transform)
	local s_Value = Transforms.Text(Transforms.ToLocal(p_Transform, p_Layer.Instances[p_Id].BlueprintTransform))

	if self:SetValue(p_World, p_Field, s_Value, p_Id) then
		return
	end

	-- The sub-world does not give this field to each place. Jets and some stages of Rush are examples.
	local s_Input = Id(('%s/%d'):format(p_Id, p_Field))
	self:AddField(p_World.target, s_Input, s_Value)
	self:Wire(p_World.target, ModeEdits.Ref(p_World.root.Descriptor), s_Input, ModeEdits.RefIn(p_Layer, p_Id), p_Field)
end

return ModeEdits
