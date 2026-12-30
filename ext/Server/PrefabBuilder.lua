---@class PrefabBuilder
-- A sub-world or prefab of the project while it is filled, in the JSON form in which Rime reads and writes partitions.
--
-- A place is { x, z, rot, y }. rot is in degrees and 0 looks along z. Without y it is on the ground. All places are on the map,
-- also in a prefab that stands somewhere. The prefabs exist for the editor, which shows and moves the objects that place one.
--
-- p_Build is shared by a sub-world and its prefabs:
--   game        GamePartitions, the partitions of the game
--   seed        what all identifiers derive from
--   name        the name of the sub-world. Those of the prefabs begin with it.
--   ready       the ready-made objects of the game mode
--   partitions  gets the partitions of the prefabs. A prefab comes after those in it.
local PrefabBuilder = {}
PrefabBuilder.__index = PrefabBuilder

local Id = require('__shared/Modules/AssetFactory').NameHash
local EbxEdits = require '__shared/EbxEdits'
local GamePartitions = require 'GamePartitions'
local Transforms = require 'Transforms'

-- Realm as the numbers of the fields for connection targets.
local CLIENT_AND_SERVER, NOBODY = 2, 3
PrefabBuilder.CLIENT, PrefabBuilder.NOBODY = 0, NOBODY

-- Who gets an event.
PrefabBuilder.TO_CLIENT = 'EventConnectionTargetType_Client'
PrefabBuilder.TO_SERVER = 'EventConnectionTargetType_Server'
PrefabBuilder.TO_BOTH = 'EventConnectionTargetType_ClientAndServer'
PrefabBuilder.TO_NETWORKED = 'EventConnectionTargetType_NetworkedClientAndServer'

PrefabBuilder.MIDDLE = { x = 0, z = 0, rot = 0 }

local SPAWN = Id('Spawn')

-- Rime gives a field that is left out the default of its type. The objects of the project start with these values instead.
local BLACK = { x = 0, y = 0, z = 0 }
local START = {
	CameraEntityData = { Enabled = false },
	CharacterSpawnReferenceObjectData = {
		Enabled = false, IsTarget = false, HumanTargetPreference = 0, MaxCount = 0, MinimapIcon = 'UIHudIcon_Unused',
		PlayerType = 'PlayerSpawnType_HumanPlayer', ReturnControlOnIdle = false, SpawnProtectionCheckAllTeams = false,
		SpawnProtectionFriendlyKilledTime = 0, TakeControlOnTransformChange = false, UseAsSpawnPoint = false
	},
	CombatAreaTriggerEntityData = { InitalSpeed = 0, StrikeRadius = 0 },
	DamageAreaTriggerEntityData = { DamageBangers = false, DamageVehicles = false, RunOnce = false, TeamOfImmortalCharacters = 'TeamNeutral' },
	DelayEntityData = { RemoveDuplicateEvents = false },
	GameInteractionEntityData = { AllowInteractionViaRemoteEntry = false },
	GeometryTriggerEntityData = { RunOnce = false },
	MapMarkerEntityData = { ShowAirTargetBox = false, Snap = false },
	PointLightEntityData = {
		AttenuationOffset = 0, EnlightenColorScale = BLACK, ParticleColorScale = BLACK, TranslucencyDistortion = 0, TranslucencyPower = 0
	},
	SpotLightEntityData = { AttenuationOffset = 0, EnlightenColorScale = BLACK, OrthoHeight = 0, OrthoWidth = 0, ParticleColorScale = BLACK },
	VehicleSpawnReferenceObjectData = { EnterRestriction = 'EntryEnterRestriction_NoRestriction', MaxCount = 0 },
	VolumeVectorShapeData = { Tension = 0 }
}

---Adds to an array that is there only when it has something. JSON from Lua has no empty arrays.
local function Append(p_Table, p_Field, p_Value)
	p_Table[p_Field] = p_Table[p_Field] or {}
	table.insert(p_Table[p_Field], p_Value)
end

PrefabBuilder.Append = Append

function PrefabBuilder.Ref(p_Partition, p_Instance)
	return { PartitionGuid = p_Partition, InstanceGuid = p_Instance }
end

local Ref = PrefabBuilder.Ref

---The reference to the primary instance of a partition.
function PrefabBuilder.RefTo(p_Partition)
	return Ref(p_Partition.PartitionGuid, p_Partition.PrimaryInstanceGuid)
end

---A partition from its instances by id. The primary one has its name.
function PrefabBuilder.Partition(p_Guid, p_Primary, p_Instances)
	return { Name = p_Instances[p_Primary].Name:lower(), PartitionGuid = p_Guid, PrimaryInstanceGuid = p_Primary, Instances = p_Instances }
end

-- ---------------------------------------------------------------------------------------------
-- Values of interface fields

function PrefabBuilder.Int(p_Number)
	return ('Int32 %d'):format(math.floor(p_Number + 0.5))
end

function PrefabBuilder.Float(p_Number)
	return ('Float32 %.9g'):format(p_Number)
end

function PrefabBuilder.Text(p_Text)
	return 'CString "' .. p_Text:gsub('\\', '\\\\'):gsub('"', '\\"') .. '"'
end

-- ---------------------------------------------------------------------------------------------
-- Copies of the game's partitions

---@param p_Value any not a reference to p_From that has to stay
local function Copied(p_Value, p_From, p_To)
	if type(p_Value) ~= 'table' then
		return p_Value
	elseif p_Value.PartitionGuid ~= nil and p_Value.PartitionGuid:lower() == p_From then
		return Ref(p_To, p_Value.InstanceGuid)
	end

	local s_Copy = {}

	for l_Key, l_Value in pairs(p_Value) do
		-- An array keeps its nulls. A field that is null or an empty array is as good as none.
		if type(l_Key) == 'number' or type(l_Value) ~= 'userdata' and (type(l_Value) ~= 'table' or next(l_Value) ~= nil) then
			s_Copy[l_Key] = Copied(l_Value, p_From, p_To)
		end
	end

	return s_Copy
end

---A partition of the game as one of the project. The instances keep their identifiers.
function PrefabBuilder.Moved(p_Partition, p_Guid, p_Name)
	local s_Instances = Copied(p_Partition.Instances, p_Partition.PartitionGuid:lower(), p_Guid)
	s_Instances[p_Partition.PrimaryInstanceGuid].Name = p_Name

	return PrefabBuilder.Partition(p_Guid, p_Partition.PrimaryInstanceGuid, s_Instances)
end

---Takes the instances out of a partition that its primary instance does not lead to.
function PrefabBuilder.KeepReached(p_Partition)
	local s_Kept = {}

	local function Keep(p_Value)
		if type(p_Value) ~= 'table' then
			return
		elseif p_Value.InstanceGuid == nil then
			for _, l_Value in pairs(p_Value) do
				Keep(l_Value)
			end
		elseif p_Value.PartitionGuid == p_Partition.PartitionGuid and s_Kept[p_Value.InstanceGuid] == nil then
			s_Kept[p_Value.InstanceGuid] = p_Partition.Instances[p_Value.InstanceGuid]
			Keep(s_Kept[p_Value.InstanceGuid])
		end
	end

	Keep(PrefabBuilder.RefTo(p_Partition))
	p_Partition.Instances = s_Kept
end

-- ---------------------------------------------------------------------------------------------
-- The prefab

---@param p_Path string the names of the prefabs around it, each with a / after it
---@param p_Origin table its place
---@param p_Ground number the height of what has none
local function New(p_Build, p_Path, p_Origin, p_Ground, p_Blueprint)
	local self = setmetatable({ build = p_Build, path = p_Path, origin = p_Origin, ground = p_Ground }, PrefabBuilder)
	self.blueprint = p_Blueprint
	self.interface = { ['$type'] = 'InterfaceDescriptorData' }
	self.instances, self.ids = {}, {}
	-- By the id of the ready-made object and the name of the output or action.
	self.outputs, self.actions = {}, {}

	return self
end

---A sub-world. Its objects are in a world part.
function PrefabBuilder.SubWorld(p_Build, p_Ground)
	local self = New(p_Build, '', PrefabBuilder.MIDDLE, p_Ground, {
		['$type'] = 'SubWorldData', Name = p_Build.name, NeedNetworkId = true, IsWin32SubLevel = true, IsXenonSubLevel = true,
		IsPs3SubLevel = true
	})
	self.partition, self.objects = self:Key('world partition'), self:Key('objects partition')
	-- The reference to the world part is the first object.
	self.firstIndex = 1

	return self
end

---The identifier of something in this prefab.
function PrefabBuilder:Key(p_Name)
	return EbxEdits.DeriveGuid(self.build.seed .. '/' .. self.path .. p_Name):lower()
end

---The interface of this prefab, as the end of a connection.
function PrefabBuilder:Self()
	return Ref(self.partition, self:Key('interface'))
end

---Puts a prefab of the project at a place.
---@param p_Fill function gets the PrefabBuilder of the new prefab
---@return table the reference to the object that places it
function PrefabBuilder:Group(p_Name, p_At, p_Fill)
	local s_Path = self.path .. p_Name .. '/'
	local s_Group = New(self.build, s_Path, p_At, 0, {
		['$type'] = 'SpatialPrefabBlueprint', Name = self.build.name .. '/' .. s_Path:sub(1, -2):gsub('[ /]', '_')
	})
	s_Group.partition, s_Group.firstIndex = s_Group:Key('partition'), 0
	s_Group.objects = s_Group.partition

	p_Fill(s_Group)
	self:Expose(s_Group, p_Name)

	local s_Blueprint, s_Instances = s_Group.blueprint, s_Group.instances
	s_Blueprint.Descriptor = s_Group:Self()

	for _, l_Id in ipairs(s_Group.ids) do
		Append(s_Blueprint, 'Objects', Ref(s_Group.objects, l_Id))
	end

	s_Instances[s_Group:Key('interface')] = s_Group.interface
	s_Instances[s_Group:Key('prefab')] = s_Blueprint

	local s_Partition = PrefabBuilder.Partition(s_Group.partition, s_Group:Key('prefab'), s_Instances)
	table.insert(self.build.partitions, s_Partition)

	return self:Reference(p_Name, s_Partition, self:At(p_At))
end

---The partitions of a sub-world: the one with its name, and that of its objects.
function PrefabBuilder:Finish()
	local s_Part, s_Reference = self:Key('part'), self:Key('part reference')
	local s_World = self.blueprint
	local s_Objects = { ['$type'] = 'WorldPartData', Name = s_World.Name .. '/Objects', Enabled = true }

	for _, l_Id in ipairs(self.ids) do
		Append(s_Objects, 'Objects', Ref(self.objects, l_Id))
	end

	self.instances[s_Part] = s_Objects
	s_World.Descriptor = self:Self()
	s_World.Objects = { Ref(self.partition, s_Reference) }

	return PrefabBuilder.Partition(self.partition, self:Key('world'), {
		[self:Key('world')] = s_World,
		[self:Key('interface')] = self.interface,
		[s_Reference] = {
			['$type'] = 'WorldPartReferenceObjectData', IndexInBlueprint = 0, Blueprint = Ref(self.objects, s_Part),
			BlueprintTransform = Transforms.New(0, 0, 0, 0), IsEventConnectionTarget = NOBODY, IsPropertyConnectionTarget = NOBODY,
			StreamRealm = 'StreamRealm_None', CastSunShadowEnable = true
		}
	}), PrefabBuilder.Partition(self.objects, s_Part, self.instances)
end

-- ---------------------------------------------------------------------------------------------
-- Objects

---@param p_Object table with its $type
---@return table the reference to it
function PrefabBuilder:Add(p_Name, p_Object)
	local s_Id = self:Key(p_Name)
	p_Object.IndexInBlueprint = self.firstIndex + #self.ids
	p_Object.IsEventConnectionTarget, p_Object.IsPropertyConnectionTarget = NOBODY, NOBODY

	for l_Field, l_Value in pairs(START[p_Object['$type']] or {}) do
		if p_Object[l_Field] == nil then
			p_Object[l_Field] = l_Value
		end
	end

	if p_Object['$type']:find('EntityData$') or p_Object['$type'] == 'VehicleSpawnReferenceObjectData' then
		self.blueprint.NeedNetworkId = true
	end

	self.instances[s_Id] = p_Object
	table.insert(self.ids, s_Id)

	return Ref(self.objects, s_Id)
end

---Places the primary instance of a partition.
function PrefabBuilder:Reference(p_Name, p_Partition, p_Transform)
	local s_Blueprint = GamePartitions.Root(p_Partition)
	self.blueprint.NeedNetworkId = self.blueprint.NeedNetworkId or s_Blueprint.NeedNetworkId

	return self:Add(p_Name, {
		['$type'] = s_Blueprint['$type'] == 'LogicPrefabBlueprint' and 'LogicReferenceObjectData' or 'ReferenceObjectData',
		Blueprint = PrefabBuilder.RefTo(p_Partition), BlueprintTransform = p_Transform, StreamRealm = 'StreamRealm_None',
		CastSunShadowEnable = true
	})
end

function PrefabBuilder:Open(p_Name)
	return self.build.game:Open(p_Name)
end

---Places a prefab of the game.
---@param p_At table|nil a place. Without it the prefab stands where this one does.
---@param p_Up number|nil meters above it
function PrefabBuilder:Prefab(p_Name, p_Prefab, p_At, p_Up)
	local s_Transform = self:At(p_At or self.origin)
	s_Transform.trans.y = s_Transform.trans.y + (p_Up or 0)

	return self:Reference(p_Name, self:Open(p_Prefab), s_Transform)
end

---A copy of a partition of the game that the caller can change.
---@param p_Suffix string what its name has after that of this prefab
function PrefabBuilder:Copy(p_Name, p_Suffix, p_Partition)
	local s_Copy = PrefabBuilder.Moved(p_Partition, self:Key(p_Name), self.blueprint.Name .. '_' .. p_Suffix)
	table.insert(self.build.partitions, s_Copy)

	return s_Copy
end

---The reference to an asset of the game.
function PrefabBuilder:Asset(p_Name)
	return PrefabBuilder.RefTo(self:Open(p_Name))
end

---@param p_Corners number[][] { x, z } of each
function PrefabBuilder:Shape(p_Name, p_Corners)
	local s_Points, s_Normals = {}, {}

	for l_Index, l_Corner in ipairs(p_Corners) do
		s_Points[l_Index] = { x = l_Corner[1], y = self.ground, z = l_Corner[2] }
		s_Normals[l_Index] = { x = 0, y = 1, z = 0 }
	end

	return self:Add(p_Name, { ['$type'] = 'VolumeVectorShapeData', Points = s_Points, Normals = s_Normals, IsClosed = true })
end

---Places spawns. The game cannot use a spawn that is linked and not there, so an editor that takes one away has to disable it
---in its prefab. Because of that no two spawns share one.
---@param p_Links table[] { from, field } of each link to them
---@param p_Team string|nil
function PrefabBuilder:Spawns(p_Name, p_Places, p_Links, p_Team)
	for l_Index, l_Place in ipairs(p_Places) do
		local s_Spawn = self:Group(p_Name .. ' ' .. l_Index, l_Place, function(p_Group)
			local s_Entity = p_Group:Add('entity', {
				['$type'] = 'AlternateSpawnEntityData', Transform = Transforms.New(0, 0, 0, 0), Priority = 1, Enabled = true,
				Team = p_Team or 'TeamNeutral'
			})
			-- The server looks for the entity bus of a spawn, and drops one without an entity or a connection.
			p_Group:UseInterface()
			p_Group:AddPort('InputLinks', SPAWN)
			p_Group:Link(p_Group:Self(), SPAWN, s_Entity)
		end)

		for _, l_Link in ipairs(p_Links) do
			self:Link(l_Link[1], l_Link[2], s_Spawn, SPAWN)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Transforms

---The transform of a place, relative to this prefab.
function PrefabBuilder:At(p_Place)
	local s_Origin = self.origin
	local s_Turn = math.rad(s_Origin.rot)
	local s_Sin, s_Cos = math.sin(s_Turn), math.cos(s_Turn)
	local s_X, s_Z = p_Place.x - s_Origin.x, p_Place.z - s_Origin.z

	return Transforms.New(s_X * s_Cos - s_Z * s_Sin, p_Place.y ~= nil and p_Place.y - (s_Origin.y or 0) or self.ground,
		s_X * s_Sin + s_Z * s_Cos, p_Place.rot - s_Origin.rot)
end

-- ---------------------------------------------------------------------------------------------
-- Connections

---@param p_ToField number|nil a link that the interface of p_To takes. Without it the link goes to the object itself.
function PrefabBuilder:Link(p_From, p_Field, p_To, p_ToField)
	Append(self.blueprint, 'LinkConnections', { Source = p_From, Target = p_To, SourceFieldId = p_Field, TargetFieldId = p_ToField or 0 })
	self.instances[p_To.InstanceGuid].IsEventConnectionTarget = CLIENT_AND_SERVER
end

function PrefabBuilder:Feed(p_From, p_FromField, p_To, p_ToField)
	Append(self.blueprint, 'PropertyConnections', { Source = p_From, Target = p_To, SourceFieldId = p_FromField, TargetFieldId = p_ToField })
	self.instances[p_To.InstanceGuid].IsPropertyConnectionTarget = CLIENT_AND_SERVER
end

---Gives a prefab a fixed value by a field of the interface.
---@param p_Value string such as Int(5)
---@param p_Object table|nil the reference to the object that shows the value's place in the editor. The id of the field is the hash
---of its guid, which is how ProjectLevel finds the value when the object moves.
function PrefabBuilder:Set(p_To, p_Field, p_Value, p_Object)
	local s_Field = Id(p_Object and p_Object.InstanceGuid or p_To.InstanceGuid .. '/' .. p_Field)
	self:AddField(s_Field, p_Value)
	self:Feed(self:Self(), s_Field, p_To, p_Field)
end

function PrefabBuilder:AddField(p_Field, p_Value)
	Append(self.interface, 'Fields', { Id = p_Field, AccessType = 'FieldAccessType_Target', Value = p_Value })
end

---Gives the interface a link or event.
---@param p_List string 'InputLinks', 'InputEvents' or 'OutputEvents'
function PrefabBuilder:AddPort(p_List, p_Id)
	Append(self.interface, p_List, { Id = p_Id })
end

---Makes the server follow what comes through the interface.
function PrefabBuilder:UseInterface()
	self.blueprint.InterfaceHasConnections = true
	self.blueprint.AlwaysCreateEntityBusServer = true
end

---@param p_From table { source, event }
---@param p_Side string|nil TO_SERVER without it
function PrefabBuilder.Event(p_From, p_To, p_Event, p_Side)
	return {
		Source = p_From.source, SourceEvent = { Id = p_From.event }, Target = p_To, TargetEvent = { Id = p_Event },
		TargetType = p_Side or PrefabBuilder.TO_SERVER
	}
end

function PrefabBuilder:Connect(p_From, p_To, p_Event, p_Side)
	Append(self.blueprint, 'EventConnections', PrefabBuilder.Event(p_From, p_To, p_Event, p_Side))
	local s_Target = self.instances[p_To.InstanceGuid]

	if s_Target ~= nil then
		s_Target.IsEventConnectionTarget = CLIENT_AND_SERVER
	end
end

---An output of an entity, by the name of its event.
function PrefabBuilder.Output(p_Source, p_Event)
	return { source = p_Source, event = Id(p_Event) }
end

local Output = PrefabBuilder.Output

---An output some seconds later.
function PrefabBuilder:After(p_Name, p_From, p_Seconds)
	if p_Seconds == 0 then
		return p_From
	end

	local s_Wait = self:Add(p_Name, { ['$type'] = 'DelayEntityData', Realm = 'Realm_Server', Delay = p_Seconds })
	self:Connect(p_From, s_Wait, Id('In'))

	return Output(s_Wait, 'Out')
end

-- ---------------------------------------------------------------------------------------------
-- Connections between ready-made objects

---Whether a connection leads to an object.
function PrefabBuilder:HasInput(p_Object)
	for _, l_Object in ipairs(self.build.ready) do
		for _, l_Link in ipairs(l_Object.links or {}) do
			if l_Link.target == p_Object.id then
				return true
			end
		end
	end

	return false
end

---Whether a connection begins at this output of an object.
function PrefabBuilder.HasOutput(p_Object, p_Output)
	for _, l_Link in ipairs(p_Object.links or {}) do
		if l_Link.output == p_Output then
			return true
		end
	end

	return false
end

---Tells which event of an entity is an output of an object.
function PrefabBuilder:OutputOf(p_Object, p_Output, p_From, p_Event)
	if PrefabBuilder.HasOutput(p_Object, p_Output) then
		self.outputs[p_Object.id .. ' ' .. p_Output] = Output(p_From, p_Event)
	end
end

---Takes the outputs of a station from the logic of Rush, or from this prefab when the logic is outside of it.
function PrefabBuilder:StationOutputs(p_Station, p_Logic)
	for _, l_Link in ipairs(p_Station.links or {}) do
		local s_Name = p_Station.id .. ' ' .. l_Link.output

		if self.outputs[s_Name] == nil then
			self.outputs[s_Name] = { source = p_Logic or self:Self(), event = Id(s_Name) }

			if p_Logic == nil then
				self:AddPort('InputEvents', Id(s_Name))
			end
		end
	end
end

---Tells which event of an entity does an action of an object.
function PrefabBuilder:ActionOf(p_Object, p_Action, p_To, p_Event)
	if self:HasInput(p_Object) then
		self.actions[p_Object.id .. ' ' .. p_Action] = { target = p_To, event = Id(p_Event) }
	end
end

function PrefabBuilder:EnableActions(p_Object, p_To)
	self:ActionOf(p_Object, 'on', p_To, 'Enable')
	self:ActionOf(p_Object, 'off', p_To, 'Disable')
end

---Gives the connections of a prefab in this one, such as a flag or a base with vehicles, a way through its interface.
function PrefabBuilder:Expose(p_Group, p_Name)
	if next(p_Group.actions) == nil and next(p_Group.outputs) == nil then
		return
	end

	local s_Reference = Ref(self.objects, self:Key(p_Name))
	p_Group:UseInterface()

	for _, l_Name in ipairs(GamePartitions.Keys(p_Group.outputs)) do
		p_Group:AddPort('OutputEvents', Id(l_Name))
		p_Group:Connect(p_Group.outputs[l_Name], p_Group:Self(), Id(l_Name))
		self.outputs[l_Name] = Output(s_Reference, l_Name)
	end

	for _, l_Name in ipairs(GamePartitions.Keys(p_Group.actions)) do
		local s_Action = p_Group.actions[l_Name]
		p_Group:AddPort('InputEvents', Id(l_Name))
		p_Group:Connect(Output(p_Group:Self(), l_Name), s_Action.target, s_Action.event)
		self.actions[l_Name] = { target = s_Reference, event = Id(l_Name) }
	end
end

---Makes the connections between the objects that are placed.
function PrefabBuilder:Connections()
	local s_Objects = table.move(self.build.ready, 1, #self.build.ready, 1, {})
	table.sort(s_Objects, function(p_A, p_B) return p_A.id < p_B.id end)
	local s_Count = 0

	for _, l_Object in ipairs(s_Objects) do
		for _, l_Link in ipairs(l_Object.links or {}) do
			local s_Source = self.outputs[l_Object.id .. ' ' .. l_Link.output]
			local s_Target = self.actions[l_Link.target .. ' ' .. l_Link.action]

			-- The mode can have only one of the two, and Rush can have fewer stages than the base of a vehicle needs.
			if s_Source ~= nil and s_Target ~= nil then
				s_Count = s_Count + 1
				self:Connect(self:After(l_Object.id .. ' delay ' .. s_Count, s_Source, l_Link.delay), s_Target.target, s_Target.event)
			end
		end
	end

	-- The prefab around this one has nothing left to connect.
	self.outputs, self.actions = {}, {}
end

---Two actions that turn something of the clients on and off. The server keeps the state, so a client that joins later gets it
---too.
---@param p_Actions string[] the names of the two actions
---@param p_Events string[] the events that p_Target gets for them
---@return table the reference to the state, which has the events OnTrue and OnFalse
function PrefabBuilder:Sync(p_Object, p_IsOn, p_Actions, p_Target, p_Events, p_Side)
	local s_State = self:Add(p_Object.id .. ' state', { ['$type'] = 'SyncedBoolEntityData', In = p_IsOn })
	self:ActionOf(p_Object, p_Actions[1], s_State, 'SetTrue')
	self:ActionOf(p_Object, p_Actions[2], s_State, 'SetFalse')
	self:Connect(Output(s_State, 'OnTrue'), p_Target, Id(p_Events[1]), p_Side or PrefabBuilder.TO_CLIENT)
	self:Connect(Output(s_State, 'OnFalse'), p_Target, Id(p_Events[2]), p_Side or PrefabBuilder.TO_CLIENT)

	return s_State
end

return PrefabBuilder
