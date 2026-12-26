---@class LevelConnections
---Project edits of the connection arrays of LevelData and SubWorldData, and the objects added to them. A layer
---(WorldPartData) uses its parent's entity bus, so its wires live in the parent and their ends in the parent or the world
---parts it places.
---
---The server checks each edit against the owner's current state. An edit replies with the owner's edits before and
---after it, and the WebUI History undoes and redoes it by setting them back (setLevelConnection) with the edits the
---owner must still have, so a step another author overtook is refused. The running level is never changed, because
---entity buses read the arrays only when the level loads: the project build (ProjectLevel) applies the edits.
---Requests come from GameplayEdits:OnRequest, replies and pushes go through GameplayCatalog.
---
---The edits belong to the loaded project and map. Every reply and push carries a generation that changes when they
---are replaced, so a request made before a project load or a map change is refused.
---
---An edit is { kind, index, before?, after? }. index is the 1-based slot in the original array, or 0 for an
---addition. before is the original wire. Edits keep the order they were first made in, and a slot set back to its
---original wire drops its edit.
---
---An added object is an EbxEdits element { type, guid, fields } for the owner's objects array. A wire can end at one, or
---at an object that the author placed in the level. Such an end has an empty partitionGuid, and its instanceGuid is the
---id of the placed object. ProjectLevel puts the reference that the build made for that object in its place.
LevelConnections = class 'LevelConnections'

local EbxEdits = require '__shared/EbxEdits'

local m_Logger = Logger('LevelConnections', false)

local ZERO_GUID = '00000000-0000-0000-0000-000000000000'
local INT32_MIN = -2147483648
local INT32_MAX = 2147483647

-- Logic without a place in the world. Each type was seen working in a built level.
local OBJECT_TYPES = {
	'BoolEntityData', 'CompareBoolEntityData', 'DelayEntityData', 'EventAndGateEntityData', 'EventGateEntityData',
	'EventSplitterEntityData'
}

local m_Arrays = {
	event = { field = 'eventConnections', type = 'EventConnection' },
	property = { field = 'propertyConnections', type = 'PropertyConnection' },
	link = { field = 'linkConnections', type = 'LinkConnection' },
}

function LevelConnections:__init()
	self:RegisterVars()

	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

function LevelConnections:RegisterVars()
	-- Owner key -> { partitionGuid, instanceGuid, edits, objects }
	self.m_Owners = {}
	-- Owner keys in the order they were first edited, which is the project record order.
	self.m_Order = {}
	-- Owner key -> { event = { wire, ... }, property, link, partitions = { guid = true } } read from the loaded level.
	self.m_Originals = {}
	-- Changes each time the edits are replaced: project restore or another map.
	self.m_Generation = 1
	-- The map the edits were made on, and whether it is loaded now.
	self.m_MapName = nil
	self.m_LevelLoaded = false
end

-- ---------------------------------------------------------------------------------------------
-- Wires

local function m_Lower(p_Guid)
	if p_Guid == nil then
		return nil
	end

	return tostring(p_Guid):lower()
end

local function m_OwnerKey(p_PartitionGuid, p_InstanceGuid)
	return tostring(p_PartitionGuid):lower() .. '/' .. tostring(p_InstanceGuid):lower()
end

local function m_ReadEnd(p_Container, p_Id)
	if p_Container == nil then
		return { id = p_Id }
	end

	return {
		partitionGuid = m_Lower(p_Container.partitionGuid),
		instanceGuid = m_Lower(p_Container.instanceGuid),
		id = p_Id,
	}
end

local function m_ReadWire(p_Kind, p_Connection)
	local s_Typed = _G[m_Arrays[p_Kind].type](p_Connection)

	if p_Kind == 'event' then
		return {
			source = m_ReadEnd(s_Typed.source, s_Typed.sourceEvent.id),
			target = m_ReadEnd(s_Typed.target, s_Typed.targetEvent.id),
			targetType = math.tointeger(s_Typed.targetType) or tonumber(s_Typed.targetType),
		}
	end

	return {
		source = m_ReadEnd(s_Typed.source, s_Typed.sourceFieldId),
		target = m_ReadEnd(s_Typed.target, s_Typed.targetFieldId),
	}
end

local function m_SameEnd(p_A, p_B)
	if type(p_A) ~= 'table' or type(p_B) ~= 'table' then
		return false
	end

	if tonumber(p_A.id) ~= tonumber(p_B.id) or m_Lower(p_A.instanceGuid) ~= m_Lower(p_B.instanceGuid) then
		return false
	end

	-- A local reference can name its partition as zero.
	local s_PartitionA = m_Lower(p_A.partitionGuid)
	local s_PartitionB = m_Lower(p_B.partitionGuid)

	if s_PartitionA == nil or s_PartitionB == nil or s_PartitionA == ZERO_GUID or s_PartitionB == ZERO_GUID then
		return true
	end

	return s_PartitionA == s_PartitionB
end

local function m_SameWire(p_A, p_B)
	if p_A == nil or p_B == nil then
		return p_A == nil and p_B == nil
	end

	return m_SameEnd(p_A.source, p_B.source) and m_SameEnd(p_A.target, p_B.target) and
		tonumber(p_A.targetType) == tonumber(p_B.targetType)
end

local function m_Int32(p_Value)
	local s_Value = math.tointeger(tonumber(p_Value))

	if s_Value == nil or s_Value < INT32_MIN or s_Value > INT32_MAX then
		return nil
	end

	return s_Value
end

-- ---------------------------------------------------------------------------------------------
-- Loaded owners

---The owner container, if it is level data loaded on the server.
---@return DataContainer|nil owner, string|nil error
local function m_FindOwner(p_PartitionGuid, p_InstanceGuid)
	if EbxEdits.ToGuid(p_PartitionGuid) == nil or EbxEdits.ToGuid(p_InstanceGuid) == nil then
		return nil, 'the owner needs a partition and an instance guid'
	end

	local s_Container = EbxEdits.Find({ partition = p_PartitionGuid, instance = p_InstanceGuid })

	if s_Container == nil then
		return nil, 'owner ' .. tostring(p_InstanceGuid) .. ' is not loaded in this level'
	end

	if m_Lower(s_Container.partitionGuid) ~= m_Lower(p_PartitionGuid) then
		return nil, 'owner ' .. tostring(p_InstanceGuid) .. ' is not in partition ' .. tostring(p_PartitionGuid)
	end

	-- LevelData is a SubWorldData.
	if not s_Container:Is('SubWorldData') then
		return nil, 'only LevelData and SubWorldData own connections the engine runs, not ' .. s_Container.typeInfo.name
	end

	return EbxEdits.Typed(s_Container)
end

---The original arrays of an owner and the partitions its wire ends may use, read once per level.
---@return table|nil originals, string|nil error
function LevelConnections:Originals(p_PartitionGuid, p_InstanceGuid)
	local s_Key = m_OwnerKey(p_PartitionGuid, p_InstanceGuid)

	if self.m_Originals[s_Key] ~= nil then
		return self.m_Originals[s_Key]
	end

	local s_Owner, s_Error = m_FindOwner(p_PartitionGuid, p_InstanceGuid)

	if s_Owner == nil then
		return nil, s_Error
	end

	local s_Originals = { partitions = { [m_Lower(p_PartitionGuid)] = true } }

	for l_Kind, l_Array in pairs(m_Arrays) do
		local s_Connections = s_Owner[l_Array.field]
		local s_Wires = {}

		for i = 1, #s_Connections do
			s_Wires[i] = m_ReadWire(l_Kind, s_Connections[i])
		end

		s_Originals[l_Kind] = s_Wires
	end

	-- The world parts the owner places, whose objects its wires connect.
	for _, l_Object in pairs(s_Owner.objects) do
		if l_Object ~= nil and l_Object:Is('WorldPartReferenceObjectData') then
			local s_Blueprint = WorldPartReferenceObjectData(l_Object).blueprint
			local s_Partition = s_Blueprint ~= nil and m_Lower(s_Blueprint.partitionGuid) or nil

			if s_Partition ~= nil then
				s_Originals.partitions[s_Partition] = true
			end
		end
	end

	self.m_Originals[s_Key] = s_Originals

	return s_Originals
end

---Check one end of a wire and return it with lower case guids and its real partition.
---@return table|nil end, string|nil error
local function m_CheckEnd(p_Side, p_End, p_Originals, p_Objects)
	local s_Id = m_Int32(p_End.id)
	local s_Guid = m_Lower(p_End.instanceGuid)

	if s_Id == nil then
		return nil, 'the ' .. p_Side .. ' id must be a 32-bit integer'
	elseif EbxEdits.ToGuid(s_Guid) == nil then
		return nil, 'the ' .. p_Side .. ' has no instance guid'
	end

	-- Placed and added objects are not in the loaded level data.
	local s_IsAuthored = p_End.partitionGuid == ''

	for _, l_Object in ipairs(p_Objects) do
		s_IsAuthored = s_IsAuthored or m_Lower(l_Object.guid) == s_Guid
	end

	if s_IsAuthored then
		return { partitionGuid = m_Lower(p_End.partitionGuid), instanceGuid = s_Guid, id = s_Id }
	end

	local s_Container = EbxEdits.Find({ partition = p_End.partitionGuid, instance = p_End.instanceGuid })

	if s_Container == nil then
		return nil, 'the ' .. p_Side .. ' ' .. s_Guid .. ' is not loaded in this level'
	end

	local s_Partition = m_Lower(s_Container.partitionGuid)
	local s_Given = m_Lower(p_End.partitionGuid)

	if s_Given ~= nil and s_Given ~= ZERO_GUID and s_Given ~= s_Partition then
		return nil, 'the ' .. p_Side .. ' ' .. s_Guid .. ' is not in partition ' .. s_Given
	end

	if not p_Originals.partitions[s_Partition] then
		return nil, 'the ' .. p_Side .. ' ' .. s_Guid .. ' is outside this owner and the world parts it places'
	end

	return { partitionGuid = s_Partition, instanceGuid = m_Lower(s_Container.instanceGuid), id = s_Id }
end

---Check a wire from a request against the loaded level and the added objects.
---@return table|nil wire, string|nil error
local function m_CheckWire(p_Kind, p_Wire, p_Originals, p_Objects)
	if type(p_Wire) ~= 'table' or type(p_Wire.source) ~= 'table' or type(p_Wire.target) ~= 'table' then
		return nil, 'a wire needs a source and a target'
	end

	local s_Wire = {}

	for _, l_Side in ipairs({ 'source', 'target' }) do
		local s_End, s_Error = m_CheckEnd(l_Side, p_Wire[l_Side], p_Originals, p_Objects)

		if s_End == nil then
			return nil, s_Error
		end

		s_Wire[l_Side] = s_End
	end

	if p_Kind == 'event' then
		local s_TargetType = math.tointeger(tonumber(p_Wire.targetType))

		if s_TargetType == nil or s_TargetType < EventConnectionTargetType.EventConnectionTargetType_ClientAndServer or
			s_TargetType > EventConnectionTargetType.EventConnectionTargetType_NetworkedClientAndServer then
			return nil, 'an event needs a target type from ClientAndServer to NetworkedClientAndServer'
		end

		s_Wire.targetType = s_TargetType
	elseif p_Wire.targetType ~= nil then
		return nil, 'only events have a target type'
	end

	return s_Wire
end

-- ---------------------------------------------------------------------------------------------
-- Edits

local function m_CopyEdits(p_Edits)
	local s_Copy = {}

	for i, l_Edit in ipairs(p_Edits) do
		s_Copy[i] = { kind = l_Edit.kind, index = l_Edit.index, before = l_Edit.before, after = l_Edit.after }
	end

	return s_Copy
end

---Why an object cannot be added to a level, or nil.
local function m_ObjectProblem(p_Object)
	if type(p_Object) ~= 'table' or EbxEdits.ToGuid(p_Object.guid) == nil or type(p_Object.fields) ~= 'table' then
		return 'an added object needs a guid and fields'
	end

	for _, l_Type in ipairs(OBJECT_TYPES) do
		if l_Type == p_Object.type then
			return nil
		end
	end

	return 'a ' .. tostring(p_Object.type) .. ' cannot be added to a level'
end

---Position in p_Edits of the n-th addition, or nil.
local function m_AdditionAt(p_Edits, p_Number)
	local s_Count = 0

	for i, l_Edit in ipairs(p_Edits) do
		if l_Edit.index == 0 then
			s_Count = s_Count + 1

			if s_Count == p_Number then
				return i
			end
		end
	end

	return nil
end

local function m_SlotAt(p_Edits, p_Kind, p_Index)
	for i, l_Edit in ipairs(p_Edits) do
		if l_Edit.kind == p_Kind and l_Edit.index == p_Index then
			return i
		end
	end

	return nil
end

local function m_SameEdits(p_A, p_B)
	if #p_A ~= #p_B then
		return false
	end

	for i, l_Edit in ipairs(p_A) do
		local s_Other = p_B[i]

		if l_Edit.kind ~= s_Other.kind or tonumber(l_Edit.index) ~= tonumber(s_Other.index) or
			not m_SameWire(l_Edit.before, s_Other.before) or not m_SameWire(l_Edit.after, s_Other.after) then
			return false
		end
	end

	return true
end

---Whether p_Next has a link that p_Current does not have.
local function m_BringsLink(p_Current, p_Next)
	local s_Gone = {}

	for _, l_Edit in ipairs(p_Current) do
		if l_Edit.kind == 'link' then
			table.insert(s_Gone, l_Edit)
		end
	end

	for _, l_Edit in ipairs(p_Next) do
		local s_Position = nil

		for i, l_Old in ipairs(s_Gone) do
			if m_SameEdits({ l_Old }, { l_Edit }) then
				s_Position = i
				break
			end
		end

		if s_Position ~= nil then
			table.remove(s_Gone, s_Position)
		elseif l_Edit.kind == 'link' and l_Edit.after ~= nil then
			return true
		end
	end

	-- Without its edit, the link of the level is there again.
	for _, l_Edit in ipairs(s_Gone) do
		if l_Edit.index > 0 and m_SlotAt(p_Next, 'link', l_Edit.index) == nil then
			return true
		end
	end

	return false
end

---The edits of an owner after one request edit, relative to its current state.
---@return table|nil edits, string|nil error
local function m_ApplyEdit(p_Current, p_Originals, p_Edit, p_InsertAt)
	if type(p_Edit) ~= 'table' or m_Arrays[p_Edit.kind] == nil then
		return nil, "unknown connection kind '" .. tostring(type(p_Edit) == 'table' and p_Edit.kind) .. "'"
	end

	local s_Index = math.tointeger(tonumber(p_Edit.index))

	if s_Index == nil then
		return nil, 'the edit needs an integer index'
	end

	local s_Edits = m_CopyEdits(p_Current.edits)
	local s_Original = s_Index > 0 and p_Originals[p_Edit.kind][s_Index] or nil

	if s_Index > 0 and s_Original == nil then
		return nil, 'the owner has no ' .. p_Edit.kind .. ' connection ' .. s_Index
	end

	-- Putting a slot back to its original wire needs no check, also when that wire has an empty end.
	local s_After = s_Original

	if p_Edit.after ~= nil and not m_SameWire(p_Edit.after, s_Original) then
		local s_Error = nil
		s_After, s_Error = m_CheckWire(p_Edit.kind, p_Edit.after, p_Originals, p_Current.objects)

		if s_After == nil then
			return nil, s_Error
		end
	elseif p_Edit.after == nil then
		s_After = nil
	end

	if s_Index > 0 then

		local s_Position = m_SlotAt(s_Edits, p_Edit.kind, s_Index)
		local s_Current = s_Original

		if s_Position ~= nil then
			s_Current = s_Edits[s_Position].after
		end

		if not m_SameWire(s_Current, p_Edit.before) then
			return nil, p_Edit.kind .. ' connection ' .. s_Index .. ' was changed by someone else'
		end

		if m_SameWire(s_After, s_Original) then
			if s_Position ~= nil then
				table.remove(s_Edits, s_Position)
			end
		elseif s_Position ~= nil then
			s_Edits[s_Position].after = s_After
		else
			table.insert(s_Edits, { kind = p_Edit.kind, index = s_Index, before = s_Original, after = s_After })
		end

		return s_Edits
	end

	if s_Index == 0 then
		if p_Edit.before ~= nil or s_After == nil then
			return nil, 'an addition has a new wire and no old one'
		end

		local s_Edit = { kind = p_Edit.kind, index = 0, after = s_After }
		local s_Before = p_InsertAt ~= nil and m_AdditionAt(s_Edits, math.tointeger(tonumber(p_InsertAt)) or 0) or nil

		if s_Before ~= nil then
			table.insert(s_Edits, s_Before, s_Edit)
		else
			table.insert(s_Edits, s_Edit)
		end

		return s_Edits
	end

	local s_Position = m_AdditionAt(s_Edits, -s_Index)

	if s_Position == nil or s_Edits[s_Position].kind ~= p_Edit.kind then
		return nil, 'there is no added ' .. p_Edit.kind .. ' connection ' .. -s_Index
	end

	if not m_SameWire(s_Edits[s_Position].after, p_Edit.before) then
		return nil, 'added ' .. p_Edit.kind .. ' connection ' .. -s_Index .. ' was changed by someone else'
	end

	if s_After == nil then
		table.remove(s_Edits, s_Position)
	else
		s_Edits[s_Position].after = s_After
	end

	return s_Edits
end

function LevelConnections:AddOwner(p_PartitionGuid, p_InstanceGuid)
	local s_Key = m_OwnerKey(p_PartitionGuid, p_InstanceGuid)
	local s_Owner = {
		partitionGuid = m_Lower(p_PartitionGuid),
		instanceGuid = m_Lower(p_InstanceGuid),
		edits = {},
		objects = {},
	}

	self.m_Owners[s_Key] = s_Owner
	table.insert(self.m_Order, s_Key)

	return s_Owner
end

---The edits and added objects that an owner has now.
function LevelConnections:Current(p_Args)
	local s_Owner = self.m_Owners[m_OwnerKey(p_Args.partitionGuid, p_Args.instanceGuid)] or {}

	return { edits = s_Owner.edits or {}, objects = s_Owner.objects or {} }
end

function LevelConnections:State(p_Owner)
	return {
		partitionGuid = p_Owner.partitionGuid,
		instanceGuid = p_Owner.instanceGuid,
		edits = p_Owner.edits,
		objects = p_Owner.objects,
		buildRequired = true,
	}
end

function LevelConnections:States()
	local s_States = {}

	for _, l_Key in ipairs(self.m_Order) do
		table.insert(s_States, self:State(self.m_Owners[l_Key]))
	end

	return s_States
end

---The default values of the types that can be added to a level, as the inspector shows an instance.
function LevelConnections:ObjectTypes()
	local s_Types = {}

	WithLuaCollectorPaused(function()
		for _, l_Type in ipairs(OBJECT_TYPES) do
			s_Types[l_Type] = PartitionSerializer:_SerializeInstance(_G[l_Type]())
		end
	end)

	return s_Types
end

---Why the game would end with the links of p_Edits, or nil. Other changes work, also when the project has such a link already.
function LevelConnections:LinkProblem(p_Args, p_Edits)
	if not m_BringsLink(self:Current(p_Args).edits, p_Edits) then
		return nil
	end

	return LevelLinks:Problem(nil, nil, { partitionGuid = p_Args.partitionGuid, instanceGuid = p_Args.instanceGuid, edits = p_Edits })
end

---@return table|nil owner, string|nil error
function LevelConnections:Edit(p_Args)
	local s_Originals, s_Error = self:Originals(p_Args.partitionGuid, p_Args.instanceGuid)

	if s_Originals == nil then
		return nil, s_Error
	end

	local s_Owner = self.m_Owners[m_OwnerKey(p_Args.partitionGuid, p_Args.instanceGuid)]
	local s_Edits, s_EditError = m_ApplyEdit(self:Current(p_Args), s_Originals, p_Args.edit, p_Args.insertAt)

	if s_Edits == nil then
		return nil, s_EditError
	end

	local s_Problem = self:LinkProblem(p_Args, s_Edits)

	if s_Problem ~= nil then
		return nil, s_Problem
	end

	s_Owner = s_Owner or self:AddOwner(p_Args.partitionGuid, p_Args.instanceGuid)
	s_Owner.edits = s_Edits

	return s_Owner
end

---Replace an owner's edits and added objects, if the owner still has the expected ones.
---@return table|nil owner, string|nil error
function LevelConnections:Set(p_Args)
	local s_Expect = p_Args.expect
	local s_Next = p_Args.next

	if type(s_Expect) ~= 'table' or type(s_Next) ~= 'table' or type(s_Next.edits) ~= 'table' or
		type(s_Next.objects) ~= 'table' then
		return nil, 'the request needs the expected and the new edits'
	end

	local s_Current = self:Current(p_Args)

	if not m_SameEdits(s_Current.edits, s_Expect.edits) or not EbxEdits.SameValue(s_Current.objects, s_Expect.objects) then
		return nil, 'the connections of this owner were changed by someone else'
	end

	local s_Edits = m_CopyEdits(s_Next.edits)
	local s_Problem = self:RecordProblem({ partitionGuid = p_Args.partitionGuid, instanceGuid = p_Args.instanceGuid,
		edits = s_Edits, objects = s_Next.objects }) or self:LinkProblem(p_Args, s_Edits)

	if s_Problem ~= nil then
		return nil, s_Problem
	end

	local s_Owner = self.m_Owners[m_OwnerKey(p_Args.partitionGuid, p_Args.instanceGuid)] or
		self:AddOwner(p_Args.partitionGuid, p_Args.instanceGuid)
	s_Owner.edits = s_Edits
	s_Owner.objects = s_Next.objects

	return s_Owner
end

-- ---------------------------------------------------------------------------------------------
-- Network

---A request from the gameplay transport, already decoded.
function LevelConnections:OnRequest(p_Player, p_Args)
	local s_Result = nil

	if p_Player == nil or not ServerTransactionManager:IsPlayerReady(p_Player) then
		s_Result = { error = 'only a loaded editor client can edit level connections' }
	elseif p_Args.op == 'levelConnections' then
		-- The test level's arrays already hold the built edits, so editors show them without the records.
		if BuildTest:IsLevelRunning() then
			s_Result = { records = {}, testing = true }
		else
			s_Result = { records = self:States() }
		end

		s_Result.objectTypes = self:ObjectTypes()
	elseif BuildTest:IsActive() then
		s_Result = { error = BuildTest.RUNNING_ERROR }
	elseif not self.m_LevelLoaded or ProjectManager.m_ProjectLoadingState ~= ProjectLoadingState.Loaded then
		s_Result = { error = 'The level or a project is loading. Try again when it has loaded.' }
	elseif math.tointeger(tonumber(p_Args.generation)) ~= self.m_Generation then
		s_Result = { error = 'The project or level changed. Reload the connections.' }
	else
		local s_Before = self:Current(p_Args)
		local s_Owner, s_Error = nil, nil

		if p_Args.op == 'setLevelConnection' then
			s_Owner, s_Error = self:Set(p_Args)
		else
			s_Owner, s_Error = self:Edit(p_Args)
		end

		if s_Owner ~= nil then
			s_Result = { record = self:State(s_Owner), before = s_Before }
		else
			m_Logger:Warning(p_Args.op .. ' refused for ' .. tostring(p_Player.name) .. ': ' .. tostring(s_Error))
			s_Result = { error = s_Error }
		end
	end

	s_Result.generation = self.m_Generation
	GameplayCatalog:Reply(p_Player, p_Args.id, s_Result)

	if s_Result.record ~= nil and s_Result.error == nil then
		BuildTest:Changed()
		GameplayCatalog:Push(nil, { event = 'levelConnection', record = s_Result.record, generation = self.m_Generation })
	end
end

-- ---------------------------------------------------------------------------------------------
-- Level and project lifecycle

---Drop every edit. The new generation refuses requests made before.
function LevelConnections:Reset()
	self.m_Owners = {}
	self.m_Order = {}
	self.m_Generation = self.m_Generation + 1
end

function LevelConnections:PushReset()
	GameplayCatalog:Push(nil, { event = 'levelConnections', records = self:States(), generation = self.m_Generation, reset = true })
end

---The edits name owners of one map. Another map drops them. The same map loading again (round restart, Test
---Build) keeps them.
function LevelConnections:OnLevelLoaded(p_Map)
	local s_MapName = p_Map:gsub('.*/', ''):lower()

	self.m_LevelLoaded = true

	if self.m_MapName ~= nil and self.m_MapName ~= s_MapName then
		m_Logger:Write('Another map loaded: dropping the level connection edits of ' .. self.m_MapName)
		self:Reset()
		self:PushReset()
	end

	self.m_MapName = s_MapName
end

function LevelConnections:OnLevelDestroy()
	self.m_Originals = {}
	self.m_LevelLoaded = false
end

---Owner records for the project save, in first-edit order. Owners whose edits are all undone are left out.
function LevelConnections:ExportForProject()
	local s_Records = {}

	for _, l_Key in ipairs(self.m_Order) do
		local s_Owner = self.m_Owners[l_Key]

		if #s_Owner.edits > 0 or #s_Owner.objects > 0 then
			table.insert(s_Records, {
				partitionGuid = s_Owner.partitionGuid,
				instanceGuid = s_Owner.instanceGuid,
				edits = m_CopyEdits(s_Owner.edits),
				objects = s_Owner.objects,
			})
		end
	end

	return s_Records
end

---Why a stored record does not match the loaded level, or nil. The record is kept either way, so the next save
---does not lose it.
function LevelConnections:RecordProblem(p_Owner)
	local s_Originals, s_Error = self:Originals(p_Owner.partitionGuid, p_Owner.instanceGuid)

	if s_Originals == nil then
		return s_Error
	end

	for _, l_Object in ipairs(p_Owner.objects) do
		local s_ObjectProblem = m_ObjectProblem(l_Object)

		if s_ObjectProblem ~= nil then
			return s_ObjectProblem
		end
	end

	for _, l_Edit in ipairs(p_Owner.edits) do
		if m_Arrays[l_Edit.kind] == nil then
			return 'an edit has no known connection kind'
		end

		local s_Index = math.tointeger(l_Edit.index)

		if s_Index == nil or s_Index < 0 then
			return 'a ' .. l_Edit.kind .. ' edit has no valid index'
		end

		if s_Index == 0 and (l_Edit.before ~= nil or l_Edit.after == nil) then
			return 'an added ' .. l_Edit.kind .. ' connection needs a new wire and no old one'
		end

		if s_Index > 0 and not m_SameWire(s_Originals[l_Edit.kind][s_Index], l_Edit.before) then
			return l_Edit.kind .. ' connection ' .. s_Index .. ' differs from the one the edit was made on'
		end

		if l_Edit.after ~= nil then
			local s_Wire, s_WireError = m_CheckWire(l_Edit.kind, l_Edit.after, s_Originals, p_Owner.objects)

			if s_Wire == nil then
				return s_WireError
			end
		end
	end

	return nil
end

---Replace the staged edits with saved records, also with none for an older project. Every editor gets the new
---state by push.
---@return number count, table|nil errors
function LevelConnections:RestoreFromProject(p_Records)
	self:Reset()

	local s_Count = 0
	local s_Errors = {}

	for i, l_Record in ipairs(p_Records or {}) do
		if type(l_Record) ~= 'table' or type(l_Record.edits) ~= 'table' or
			EbxEdits.ToGuid(l_Record.partitionGuid) == nil or EbxEdits.ToGuid(l_Record.instanceGuid) == nil then
			table.insert(s_Errors, 'Level connection record ' .. i .. ' is malformed and was dropped')
		else
			local s_Key = m_OwnerKey(l_Record.partitionGuid, l_Record.instanceGuid)
			local s_Owner = self.m_Owners[s_Key] or self:AddOwner(l_Record.partitionGuid, l_Record.instanceGuid)

			-- Lua decodes [] and {} alike. An edit the level does not match is kept for the next save and reported.
			for _, l_Edit in ipairs(l_Record.edits) do
				if type(l_Edit) == 'table' then
					table.insert(s_Owner.edits, l_Edit)
				end
			end

			s_Owner.objects = l_Record.objects or {}

			local s_Problem = self:RecordProblem(s_Owner)

			if s_Problem ~= nil then
				table.insert(s_Errors, 'Level connections of ' .. s_Key .. ': ' .. s_Problem)
			else
				s_Count = s_Count + 1
			end
		end
	end

	self:PushReset()

	return s_Count, #s_Errors > 0 and s_Errors or nil
end

LevelConnections = LevelConnections()

return LevelConnections
