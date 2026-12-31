-- Prepares a saved project for a playable mod built by Rime: the Rime partitions and the data that the
-- mod passes to ext/Shared/ProjectLevel.lua.
--
-- Placed objects become placements, from which ModeBuild makes the level's world parts. Every editor-authored asset the save
-- carries (project_ebx) becomes its own partition. An object's overrides become its EbxEdits records, which
-- ProjectLevel writes into a copy of the object's blueprint at level load. The blueprint layer (Apply to Blueprint), vehicle
-- parts, gameplay edits, connection edits and private surfaces become EbxEdits records of stock containers, which ProjectLevel
-- writes in place when their partition loads. Anything the build cannot express refuses the whole build and is listed:
-- NoHavok objects, Apply-to-Blueprint copies of older saves,
-- edited children of custom objects, fields the editor could not serialize and dependencies that did not load.
-- TerrainBuild prepares the terrain strokes.
local BuildLevel = {}

local EbxEdits = require '__shared/EbxEdits'
local MinimapData = require '__shared/Modules/MinimapData'
local GameplayAsset = require 'GameplayAsset'
local GamePartitions = require 'GamePartitions'
local ModeBuild = require 'ModeBuild'

local ZERO_GUID = '00000000-0000-0000-0000-000000000000'

local PRINTABLE = {}
for _, l_Type in ipairs({ 'CString', 'Single', 'Float8', 'Float16', 'Float32', 'Float64', 'Int8', 'Int16', 'Int32',
	'Int64', 'Uint8', 'Uint16', 'Uint32', 'Uint64', 'LinearTransform', 'Vec2', 'Vec3', 'Vec4', 'Boolean', 'Guid',
	'SByte' }) do
	PRINTABLE[l_Type] = true
end

-- Types PartitionSerializer reads as an empty struct: the value is lost.
local UNSERIALIZED = { ResourceRef = true, FileRef = true, TypeRef = true, BoxedValueRef = true }

-- json.decode gives json.null for a JSON null.
local function IsNull(p_Value)
	return p_Value == nil or p_Value == json.null
end

local function IsZero(p_Guid)
	return IsNull(p_Guid) or p_Guid == '' or p_Guid == 'nil' or tostring(p_Guid):lower() == ZERO_GUID
end

local function Lower(p_Value)
	return IsNull(p_Value) and '' or tostring(p_Value):lower()
end

local function GuidFor(...)
	local s_Parts = {}
	for l_Index, l_Part in ipairs({ ... }) do
		s_Parts[l_Index] = tostring(l_Part)
	end
	return EbxEdits.DeriveGuid(table.concat(s_Parts, '/')):lower()
end

local function Ref(p_PartitionGuid, p_InstanceGuid)
	return { PartitionGuid = p_PartitionGuid, InstanceGuid = p_InstanceGuid }
end

-- A saved {left, up, forward, trans} transform (a table, or a LinearTransform after DecodeParams) as 12 numbers.
local function TransformList(p_Saved)
	local s_Out = {}
	for _, l_Column in ipairs({ 'left', 'up', 'forward', 'trans' }) do
		local s_Vec = p_Saved[l_Column]
		table.insert(s_Out, s_Vec.x)
		table.insert(s_Out, s_Vec.y)
		table.insert(s_Out, s_Vec.z)
	end
	return s_Out
end

local function FindRod(p_Reference)
	return EbxEdits.Find({ partition = not IsZero(p_Reference.partitionGuid) and tostring(p_Reference.partitionGuid) or nil,
		instance = tostring(p_Reference.instanceGuid) })
end

local function ParentOf(p_Object)
	local s_Parent = p_Object.parentData and p_Object.parentData.guid
	return s_Parent and GameObjectManager:GetGameObject(tostring(s_Parent))
end

local function LocalTransform(p_Object, p_Parent)
	return p_Parent and ToLocal(p_Object.transform, p_Parent.transform) or p_Object.transform
end

-- The blueprint that links the members of p_Parent. A SubWorldData links those of its WorldPartData.
local function LinkOwner(p_Parent)
	while p_Parent and p_Parent.blueprintCtrRef.typeName == 'WorldPartData' do
		p_Parent = ParentOf(p_Parent)
	end
	return p_Parent and p_Parent.blueprintCtrRef:Get()
end

-- Adds the records that give a copy of the group p_Blueprint members of its own, as the running level has them.
local function AddMemberRecords(p_Records, p_Blueprint, p_Path)
	for _, l_Member in pairs(PrefabBlueprint(p_Blueprint).objects) do
		local s_Guid = tostring(l_Member.instanceGuid):upper()
		local s_Path = { table.unpack(p_Path) }
		table.insert(s_Path, 'objects')
		table.insert(s_Path, { guid = s_Guid })

		local function Set(p_Field, p_Type, p_Value)
			local s_FieldPath = { table.unpack(s_Path) }
			table.insert(s_FieldPath, p_Field)
			table.insert(p_Records, { op = 'set', label = s_Guid .. ': ' .. p_Field, path = s_FieldPath, type = p_Type, value = p_Value })
		end

		if l_Member:Is('ReferenceObjectData') then
			local s_Reference = ReferenceObjectData(l_Member)
			local s_Object = GameObjectManager:GetGameObject(s_Guid)
			local s_Transform = s_Object and LocalTransform(s_Object, ParentOf(s_Object)) or s_Reference.blueprintTransform
			Set('blueprintTransform', 'LinearTransform', AssetFactory.TransformToTable(s_Transform))
			Set('excluded', 'Boolean', s_Object == nil or s_Object.isDeleted == true)

			if s_Reference.blueprint and GameObjectManager:IsOfNewMap(s_Reference.blueprint.partitionGuid) then
				table.insert(s_Path, 'blueprint')
				AddMemberRecords(p_Records, s_Reference.blueprint, s_Path)
			end
		end
	end
end

-- The texts that a flag of a new map gives its prefab, by their index there: its letter, and for each team the name of the
-- flag, which ends with the letter. Empty for another object.
local function FlagTexts(p_Object)
	local s_Texts = {}
	if p_Object.blueprintCtrRef.name:find('/flag_%a$') then
		for l_Index, l_Field in ipairs(PrefabBlueprint(p_Object.blueprintCtrRef:Get()).descriptor.fields) do
			s_Texts[l_Index] = l_Field.value:match('^CString "(.*)"$')
		end
	end

	return s_Texts
end

-- The first letter that no flag of the level has, after the letters for the copies of flags that were made before p_Copy.
-- Nil when none is left: the game has names of flags from A to H.
local function FreeLetter(p_Copy)
	local s_Used, s_Position = {}, 1
	for _, l_Object in pairs(GameObjectManager.m_GameObjects) do
		local _, s_Text = next(l_Object.isDeleted and {} or FlagTexts(l_Object))
		if s_Text and l_Object.origin == GameObjectOriginType.Vanilla then
			s_Used[s_Text:sub(-1)] = true
		elseif s_Text and l_Object.timeStamp < p_Copy.timeStamp then
			s_Position = s_Position + 1
		end
	end

	local s_Free = ('ABCDEFGH'):gsub('%a', function(p_Letter) return s_Used[p_Letter] and '' end)
	return s_Free:match('%a', s_Position)
end

-- A copy of a group of a new map becomes a reference next to the original's, with the same links and its own members.
local function PlacementOfCopy(p_Object)
	local s_Blueprint = p_Object.blueprintCtrRef
	local s_Original = nil
	for _, l_Object in pairs(GameObjectManager.m_GameObjects) do
		if l_Object.origin == GameObjectOriginType.Vanilla and
			Lower(l_Object.blueprintCtrRef.instanceGuid) == Lower(s_Blueprint.instanceGuid) then
			s_Original = l_Object
		end
	end

	local s_Rod = s_Original and FindRod(s_Original.originalRef)
	if s_Rod == nil then
		return { problem = 'the object that it was copied from isn\'t loaded' }
	end

	local s_Parent = ParentOf(s_Original)
	local s_Owner = LinkOwner(s_Parent)
	local s_Self = { partition = Lower(s_Rod.partitionGuid), instance = Lower(p_Object.guid) }
	local s_New = { {
		op = 'add',
		label = p_Object.name,
		target = EbxEdits.Reference(s_Parent.blueprintCtrRef:Get()),
		path = { 'objects' },
		element = {
			guid = s_Self.instance,
			type = s_Rod.typeInfo.name,
			fields = {
				blueprint = { value = { partition = Lower(s_Blueprint.partitionGuid), instance = Lower(s_Blueprint.instanceGuid) } },
				castSunShadowEnable = { value = true }
			}
		}
	} }

	for _, l_Link in ipairs(PrefabBlueprint(s_Owner).linkConnections) do
		if l_Link.target and l_Link.target.instanceGuid == s_Rod.instanceGuid then
			local s_Link = EbxEdits.ConnectionElement(l_Link, 'linkConnections')
			s_Link.fields.target.value = s_Self
			table.insert(s_New, { op = 'add', label = p_Object.name, target = EbxEdits.Reference(s_Owner),
				path = { 'linkConnections' }, element = s_Link })
		end
	end

	local s_Edits = {}
	AddMemberRecords(s_Edits, s_Blueprint:Get(), {})

	for l_Index, l_Text in pairs(FlagTexts(p_Object)) do
		table.insert(s_Edits, { op = 'set', label = p_Object.name .. ': letter', path = { 'descriptor', 'fields', l_Index, 'value' },
			type = 'CString', value = 'CString "' .. l_Text:sub(1, -2) .. (FreeLetter(p_Object) or l_Text:sub(-1)) .. '"' })
	end

	return { partition = s_Self.partition, instance = s_Self.instance, guid = tostring(p_Object.guid):upper(), steps = {},
		excluded = false, transform = LocalTransform(p_Object, s_Parent), owner = EbxEdits.Reference(s_Owner), new = s_New, edits = s_Edits }
end

---Where the level places a game object, for the save. Nil for an object that the author placed.
---partition, instance and excluded are of the first ReferenceObjectData up the editor's parent chain that the level places
---once, and guid is the object that it places. steps lead from that object's blueprint down to the object's own
---ReferenceObjectData ({} when that one is placed once). A change written there is a copy for this placement only.
---transform is the object's place there, or nil when it has steps and did not move. owner is the blueprint with the link
---connections to the object, or nil when it has steps. A changed or deleted part of a prefab that the author placed has
---only placedBy, the guid of that prefab, and steps. new are the records (EbxEdits) that add the copy of a group of a new
---map, and edits those of its members.
---@param p_Object GameObject
---@return table|nil placement { problem } when a build cannot change the object
function BuildLevel.PlacementOf(p_Object)
	local s_IsCustom = p_Object.origin == GameObjectOriginType.Custom
	local s_IsDeletedPart = p_Object.origin == GameObjectOriginType.CustomChild and p_Object.isDeleted
	local s_Reference = p_Object.originalRef or {}

	if AssetParts:IsOwnPart(p_Object) then
		return nil
	elseif s_IsCustom and IsZero(s_Reference.instanceGuid) then
		if IsZero(p_Object.blueprintCtrRef.partitionGuid) or not GameObjectManager:IsOfNewMap(p_Object.blueprintCtrRef.partitionGuid) then
			return nil
		end

		return PlacementOfCopy(p_Object)
	elseif not s_IsCustom and p_Object.origin ~= GameObjectOriginType.Vanilla and not s_IsDeletedPart then
		return nil
	elseif IsZero(s_Reference.instanceGuid) then
		return { problem = 'spawned by game logic, not placed by the level, so the build can\'t exclude or edit it (a capture ' ..
			'point\'s flagpole goes away when capturePoint is cleared on its capture point)' }
	end

	local s_Rod = FindRod(s_Reference)
	local s_Owner = p_Object
	local s_Steps = {}

	while true do
		if s_Rod == nil then
			return { problem = 'its level object isn\'t loaded' }
		end

		if GameObjectManager:PlacesOnce(s_Rod) then
			local s_IsOwn = #s_Steps == 0
			local s_Parent = ParentOf(p_Object)
			local s_LinkOwner = s_IsOwn and LinkOwner(s_Parent)
			return {
				partition = tostring(s_Rod.partitionGuid),
				instance = tostring(s_Rod.instanceGuid),
				guid = tostring(s_Owner.guid):upper(),
				steps = s_Steps,
				excluded = ReferenceObjectData(s_Rod).excluded,
				transform = (s_IsOwn or p_Object.userModifiedFields.transform) and LocalTransform(p_Object, s_Parent) or nil,
				owner = s_LinkOwner and EbxEdits.Reference(s_LinkOwner) or nil
			}
		end

		s_Owner = ParentOf(s_Owner)
		local s_IsPlaced = s_Owner ~= nil and s_Owner.origin == GameObjectOriginType.Custom

		if s_Owner == nil or not s_IsPlaced and (s_Owner.originalRef == nil or IsZero(s_Owner.originalRef.instanceGuid)) then
			return { problem = 'it is inside a blueprint placed more than once, and the editor doesn\'t know the placement' }
		end

		local s_Above = { 'objects', { guid = tostring(s_Rod.instanceGuid):upper() } }
		if #s_Steps > 0 then
			table.insert(s_Above, 'blueprint')
		end
		for i = #s_Above, 1, -1 do
			table.insert(s_Steps, 1, s_Above[i])
		end

		if s_IsPlaced then
			return { placedBy = tostring(s_Owner.guid):upper(), steps = s_Steps }
		end

		s_Rod = FindRod(s_Owner.originalRef)
	end
end

---The change of the level's own object (ProjectLevel) that leaves it out or puts it in its place.
---@param p_Placement table PlacementOf without steps
function BuildLevel.PlacementChange(p_Placement, p_IsExcluded)
	return {
		partition = p_Placement.partition,
		instance = p_Placement.instance,
		guid = p_Placement.guid,
		excluded = p_IsExcluded,
		transform = p_Placement.transform and TransformList(p_Placement.transform),
		owner = p_Placement.owner,
		new = p_Placement.new,
		edits = p_Placement.edits
	}
end

local function Prefixed(p_Steps, p_Record)
	local s_Record = {}
	for l_Key, l_Value in pairs(p_Record) do
		s_Record[l_Key] = l_Value
	end
	s_Record.path = {}
	for _, l_Step in ipairs(p_Steps) do
		table.insert(s_Record.path, l_Step)
	end
	for _, l_Step in ipairs(p_Record.path) do
		table.insert(s_Record.path, l_Step)
	end
	return s_Record
end

-- An object's records in the order they apply, and whether one edits a mesh material on its own entity, or nil.
-- A set on an element the records remove stays saved for the editor and is not built.
-- p_Layers: the blueprint layer of each blueprint, by blueprint instance guid in upper case (BlueprintLayers).
local function InstanceRecords(p_Saved, p_Label, p_Layers)
	local s_Blueprint = tostring((p_Saved.blueprintCtrRef or {}).instanceGuid):upper()
	local s_Records = GameObject.RecordsWithLayer(p_Layers[s_Blueprint] or {}, p_Saved.overrides or {})
	if #s_Records == 0 then
		return nil, false
	end

	-- Copies: a layer record is in the list of every instance of its blueprint.
	local s_Materials = false
	for i, l_Record in ipairs(s_Records) do
		local s_Record = {}
		for l_Key, l_Value in pairs(l_Record) do
			s_Record[l_Key] = l_Value
		end
		s_Record.label = p_Label .. ': ' .. tostring(l_Record.label or EbxEdits.Id(l_Record))
		s_Records[i] = s_Record
		s_Materials = s_Materials or GameObject.MaterialSlot(l_Record) ~= nil
	end

	return s_Records, s_Materials and (p_Saved.variation or 0) == 0
end

-- One project_ebx partition (PartitionSerializer's shape) as Rime partition JSON. An empty array is left out, because
-- json.encode writes an empty table as an object and Rime's types start every array empty.
local Converter = {}
Converter.__index = Converter

local function NewConverter(p_Entry, p_Name, p_PartitionGuid, p_AssetGuids, p_Problems)
	local s_Self = setmetatable({
		partition = p_Entry.partition,
		where = tostring(p_Entry.name),
		name = p_Name,
		guid = p_PartitionGuid,
		sourceGuid = Lower(p_Entry.partition['$guid']),
		assetGuids = p_AssetGuids,
		problems = p_Problems,
		localGuids = {}
	}, Converter)

	for _, l_Instance in ipairs(s_Self.partition['$instances'] or {}) do
		s_Self.localGuids[Lower(l_Instance['$guid'])] = true
	end

	return s_Self
end

function Converter:Problem(p_Text)
	table.insert(self.problems, self.where .. ': ' .. p_Text)
end

function Converter:Convert()
	local s_Primary = Lower(self.partition['$primaryInstance'])
	if not self.localGuids[s_Primary] then
		self:Problem('the primary instance ' .. s_Primary .. ' isn\'t in the partition')
	end

	local s_Instances = {}
	for _, l_Instance in ipairs(self.partition['$instances'] or {}) do
		local s_Type = l_Instance['$type']
		local s_Fields = IsNull(l_Instance['$fields']) and {} or l_Instance['$fields']
		local s_Converted = { ['$type'] = s_Type }
		for l_Name, l_Field in pairs(s_Fields) do
			s_Converted[l_Name] = self:Field(l_Field, s_Type .. '.' .. l_Name)
		end
		s_Instances[Lower(l_Instance['$guid'])] = s_Converted
	end

	return { Name = self.name, PartitionGuid = self.guid, PrimaryInstanceGuid = s_Primary, Instances = s_Instances }
end

function Converter:Field(p_Field, p_Path)
	if p_Field['$unread'] then
		self:Problem(p_Path .. ' wasn\'t read by the editor')
		return nil
	end

	local s_Type = p_Field['$type']
	local s_Value = p_Field['$value']

	if p_Field['$array'] then
		if IsNull(s_Value) or #s_Value == 0 then
			return nil
		end
		local s_Out = {}
		for l_Index, l_Element in ipairs(s_Value) do
			s_Out[l_Index] = self:Element(s_Type, l_Element, p_Path .. '[' .. (l_Index - 1) .. ']')
		end
		return s_Out
	end
	if p_Field['$enum'] then
		return s_Value
	end
	if p_Field['$ref'] then
		if IsNull(s_Value) then
			return nil
		end
		return self:Reference(s_Value, p_Path)
	end
	if PRINTABLE[s_Type] then
		return self:Primitive(s_Type, s_Value)
	end
	if UNSERIALIZED[s_Type] then
		self:Problem(p_Path .. ' (' .. tostring(s_Type) .. ') isn\'t serialized by the editor')
		return nil
	end
	if type(s_Value) ~= 'table' then
		return s_Value
	end
	return self:Struct(s_Value, p_Path)
end

function Converter:Struct(p_Value, p_Path)
	local s_Out = {}
	for l_Name, l_Sub in pairs(p_Value) do
		s_Out[l_Name] = self:Field(l_Sub, p_Path .. '.' .. l_Name)
	end
	return s_Out
end

-- Array elements keep json.null, so a null element does not shorten the array.
function Converter:Element(p_Type, p_Element, p_Path)
	if PRINTABLE[p_Type] then
		return self:Primitive(p_Type, p_Element)
	end
	if IsNull(p_Element) then
		return json.null
	end
	if UNSERIALIZED[p_Type] then
		self:Problem(p_Path .. ' (' .. tostring(p_Type) .. ') isn\'t serialized by the editor')
		return json.null
	end
	if type(p_Element) == 'table' and p_Element['$instanceGuid'] ~= nil then
		return self:Reference(p_Element, p_Path)
	end
	if type(p_Element) == 'table' then
		return self:Struct(p_Element, p_Path)
	end
	return p_Element
end

function Converter:Primitive(p_Type, p_Value)
	if p_Type == 'Vec2' or p_Type == 'Vec3' or p_Type == 'Vec4' or p_Type == 'LinearTransform' then
		local s_Out = {}
		for l_Name, l_Sub in pairs(p_Value) do
			s_Out[l_Name] = self:Primitive(l_Sub['$type'], l_Sub['$value'])
		end
		return s_Out
	end
	if p_Type == 'Guid' then
		return (IsNull(p_Value) or p_Value == '') and ZERO_GUID or p_Value
	end
	return p_Value
end

function Converter:Reference(p_Value, p_Path)
	local s_Instance = Lower(p_Value['$instanceGuid'])
	local s_Partition = Lower(p_Value['$partitionGuid'])

	if IsZero(s_Partition) or s_Partition == self.sourceGuid then
		if not self.localGuids[s_Instance] then
			self:Problem(p_Path .. ' points at ' .. s_Instance .. ', which is neither in this partition nor in a known one')
		end
		return Ref(self.guid, s_Instance)
	end

	return Ref(self.assetGuids[s_Partition] or s_Partition, s_Instance)
end

-- The superbundles to mount, bundles to load around the level bundle and registry bundles to add, from the load plan
-- the editor resolved for each dependency. Deduplicated, in record order. The bundles of a record from the project's
-- own level go after the level bundle, which is their main bundle, the others before it.
local function Dependencies(p_Records, p_Map, p_Problems)
	local s_Out = { superBundles = {}, before = {}, after = {}, registries = {} }
	local s_Seen = {}

	local function Add(p_List, p_Value)
		local s_Key = p_List .. ':' .. tostring(p_Value):lower()
		if not s_Seen[s_Key] then
			s_Seen[s_Key] = true
			table.insert(s_Out[p_List], p_Value)
		end
	end

	for _, l_Record in ipairs(p_Records) do
		local s_Load = l_Record.load
		if IsNull(s_Load) or IsNull(s_Load.registry) then
			table.insert(p_Problems, 'Reload the saved project to load ' .. tostring(l_Record.name) .. ' before building.')
		else
			local s_Source = tostring(s_Load.superBundles[1] or ''):gsub('.*/', ''):lower()
			local s_Position = s_Source == tostring(p_Map):lower() and 'after' or 'before'
			for _, l_SuperBundle in ipairs(s_Load.superBundles) do
				Add('superBundles', l_SuperBundle)
			end
			for _, l_Bundle in ipairs(s_Load.bundles) do
				Add(s_Position, l_Bundle)
			end
			Add('registries', s_Load.registry)
		end
	end

	return s_Out
end

-- What the mod's bundle with the placed objects has: { name, items }, or nil. A name stands for one content, because the
-- game keeps the files of a name that it knows (StagedBundles).
local function ObjectBundle(p_Records, p_Superbundle)
	if #p_Records == 0 then
		return nil
	end

	local s_Items = {}
	local s_Ids = {}

	for l_Index, l_Object in ipairs(p_Records) do
		s_Items[l_Index] = l_Object.item
		s_Ids[l_Index] = l_Object.item.id
	end

	local s_Content = GuidFor(p_Superbundle, table.unpack(s_Ids)):sub(1, 8)

	return { name = p_Superbundle .. '_' .. s_Content, items = s_Items }
end

-- The shader databases of the edited surfaces, in base64.
local function Shaders(p_Edits, p_Problems)
	local s_Out = {}
	for l_Index, l_Edit in ipairs(p_Edits) do
		if type(l_Edit.data) ~= 'string' then
			table.insert(p_Problems, 'shader edit ' .. l_Index .. ': no data')
		else
			table.insert(s_Out, l_Edit.data)
		end
	end
	return s_Out
end

-- The loaded SubWorldDatas that p_World has. The Conquest of an expansion's level has one more for its size.
local function SubWorldsIn(p_World)
	local s_SubWorlds = {}
	for _, l_Object in pairs(p_World.objects) do
		if l_Object and l_Object:Is('SubWorldReferenceObjectData') then
			-- A SubWorldReferenceObjectData names its subworld by bundle: its blueprint reference is not set.
			local s_SubWorld = ResourceManager:SearchForDataContainer(SubWorldReferenceObjectData(l_Object).bundleName)
			if s_SubWorld and s_SubWorld:Is('SubWorldData') then
				table.insert(s_SubWorlds, SubWorldData(s_SubWorld))
			end
		end
	end
	return s_SubWorlds
end

BuildLevel.SubWorldsIn = SubWorldsIn

-- The name of the loaded SubWorldData below p_World that is in p_Compartment, or nil.
local function FindSubWorld(p_World, p_Compartment)
	for _, l_SubWorld in ipairs(SubWorldsIn(p_World)) do
		local s_Name = ResourceManager:FindDatabasePartition(l_SubWorld.partitionGuid).compartment == p_Compartment and
			l_SubWorld.name or FindSubWorld(l_SubWorld, p_Compartment)
		if s_Name then
			return s_Name
		end
	end
	return nil
end

-- Takes each subworld out of the set p_Names that has another one of them inside, because that one finds what the outer
-- one has too. Returns if one of p_Names is below p_World.
local function DropOuterSubWorlds(p_World, p_Names)
	local s_IsAny = false
	for _, l_SubWorld in ipairs(SubWorldsIn(p_World)) do
		local s_HasInner = DropOuterSubWorlds(l_SubWorld, p_Names)
		s_IsAny = s_IsAny or s_HasInner or p_Names[l_SubWorld.name] ~= nil
		if s_HasInner then
			p_Names[l_SubWorld.name] = nil
		end
	end
	return s_IsAny
end

-- The name of the loaded SubWorldData (a game mode's) whose compartment holds the partition p_PartitionGuid, or nil when
-- the level's own bundles load it. ProjectLevel loads what refers to it with that subworld's bundle, so that the
-- references resolve. A mod loads the objects that the level does not have with the level.
local function SubWorldOf(p_PartitionGuid)
	if ProjectObjects:Find(Lower(p_PartitionGuid)) ~= nil then
		return nil
	end
	local s_Guid = EbxEdits.ToGuid(p_PartitionGuid)
	local s_Partition = s_Guid and ResourceManager:FindDatabasePartition(s_Guid)
	local s_Level = ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName())
	if s_Partition == nil or s_Level == nil or
		ResourceManager:FindDatabasePartition(s_Level.partitionGuid).compartment == s_Partition.compartment then
		return nil
	end
	return FindSubWorld(LevelData(s_Level), s_Partition.compartment)
end

-- Adds the SubWorldOf of a partition to the set p_Names.
local function AddSubWorld(p_PartitionGuid, p_Names)
	local s_Name = SubWorldOf(p_PartitionGuid)
	if s_Name then
		p_Names[s_Name] = true
	end
end

-- The same for the blueprint of a placed object. The members of a prefab of the project can have different ones.
local function AddSubWorldsOfBlueprint(p_Reference, p_Names)
	local s_Prefab = AssetFactory:Resolve(p_Reference.instanceGuid)
	if s_Prefab == nil then
		AddSubWorld(p_Reference.partitionGuid, p_Names)
		return
	end
	for _, l_Member in pairs(s_Prefab.objects) do
		if l_Member:Is('ReferenceObjectData') then
			local s_Object = ReferenceObjectData(l_Member)
			if s_Object.blueprint then
				AddSubWorldsOfBlueprint(s_Object.blueprint, p_Names)
			end
			if s_Object.objectVariation then
				AddSubWorld(s_Object.objectVariation.partitionGuid, p_Names)
			end
		else
			-- Such as the sound of a SoundEntityData.
			for _, l_Value in ipairs(PartitionSerializer:_ChildDataContainers(l_Member)) do
				AddSubWorld(PartitionSerializer:_RefPartitionGuid(l_Value), p_Names)
			end
		end
	end
end

-- If a level loads a sub-world only in some game modes, p_Mode among them.
local function IsForMode(p_Reference, p_Mode)
	local s_Settings = p_Reference.inclusionSettings
	for _, l_Setting in ipairs(s_Settings and s_Settings.settings or {}) do
		for _, l_Option in ipairs(l_Setting.enabledOptions) do
			if l_Option == p_Mode then
				return true
			end
		end
	end
	return false
end

-- Adds the sub-worlds below p_World that load only in some game modes, p_Mode among them, to the set p_Names.
local function AddSubWorldsOfMode(p_World, p_Mode, p_Names)
	for _, l_Object in pairs(p_World.objects) do
		if l_Object and l_Object:Is('SubWorldReferenceObjectData') and IsForMode(SubWorldReferenceObjectData(l_Object), p_Mode) then
			p_Names[SubWorldReferenceObjectData(l_Object).bundleName] = true
		end
	end
	for _, l_SubWorld in ipairs(SubWorldsIn(p_World)) do
		AddSubWorldsOfMode(l_SubWorld, p_Mode, p_Names)
	end
end

-- The shared set records of blueprints (Apply to Blueprint, BlueprintRecords:ExportBlueprintLayer), appended to p_Out.
-- ProjectLevel writes them in place when the blueprint's partition loads, before any entity exists, so they reach every
-- instance, the level's own included. The shared add and remove records (the blueprint layer) go into the records of
-- each placed object of the blueprint instead (BlueprintLayers), as the editor builds them: written into the stock
-- data they also reach the blueprint's entity data where a static model group uses it as a member type, and the group
-- reads every component there as a PartComponentData. A record converted from an older save may name its blueprint by
-- instance alone. A blueprint that this level does not have has no objects in the mod (LeftOutObjects).
local function BlueprintRecords(p_Records, p_Out)
	for _, l_Record in ipairs(p_Records) do
		local s_Blueprint = EbxEdits.Find(l_Record.target)
		if s_Blueprint ~= nil and l_Record.op == 'set' then
			l_Record.target = { partition = Lower(s_Blueprint.partitionGuid), instance = Lower(s_Blueprint.instanceGuid) }
			table.insert(p_Out, l_Record)
		end
	end
end

-- The blueprint layer of each blueprint (its shared add and remove records, by id), by blueprint instance guid in
-- upper case.
local function BlueprintLayers(p_Records)
	local s_Layers = {}
	for _, l_Record in ipairs(p_Records) do
		if l_Record.op ~= 'set' then
			local s_Blueprint = tostring(l_Record.target.instance):upper()
			s_Layers[s_Blueprint] = s_Layers[s_Blueprint] or {}
			s_Layers[s_Blueprint][EbxEdits.Id(l_Record)] = l_Record
		end
	end
	return s_Layers
end

-- The partitions that edits refer to. For a new map Rime puts them into the map's bundles, where nothing else brings them.
-- The map's own partitions and those of the project's assets are there already.
local function ReferredPartitions(p_Edits, p_AssetGuids)
	local s_Found = {}

	local function Search(p_Table)
		for l_Key, l_Value in pairs(p_Table) do
			if type(l_Value) == 'table' and l_Key ~= 'target' then
				if l_Value.partition ~= nil and l_Value.instance ~= nil then
					s_Found[Lower(l_Value.partition)] = true
				else
					Search(l_Value)
				end
			end
		end
	end

	Search(p_Edits)

	local s_Guids = {}
	for l_Guid, _ in pairs(s_Found) do
		if not IsZero(l_Guid) and p_AssetGuids[l_Guid] == nil and not GameObjectManager:IsOfNewMap(l_Guid) and
			ResourceManager:FindDatabasePartition(Guid(l_Guid)) ~= nil then
			table.insert(s_Guids, l_Guid)
		end
	end
	table.sort(s_Guids)

	return s_Guids
end

-- The name by which ProjectLevel finds a variation, '' for the plain look and nil for one that the game draws like it.
local function VariationName(p_Hash)
	if p_Hash == 0 then
		return ''
	end
	local s_Variation = InstanceParser:FindVariation(p_Hash)
	return s_Variation and s_Variation.name
end

-- The reference to a variation for the placed object of a new map, or nil for one without a VariationName.
local function ReferenceToVariation(p_Hash)
	local s_Variation = p_Hash and InstanceParser:FindVariation(p_Hash)
	return s_Variation and EbxEdits.Reference(s_Variation)
end

-- Adds the sub-world that has a variation, by its VariationName.
local function AddSubWorldOfVariation(p_Name, p_Names)
	local s_Variation = p_Name and p_Name ~= '' and ResourceManager:SearchForDataContainer(p_Name)
	if s_Variation then
		AddSubWorld(s_Variation.partitionGuid, p_Names)
	end
end

-- The private surface of each named shader edit (PrivateSurfaces.Create) as EbxEdits records, appended to p_Out: a
-- copy of the original ShaderGraph in its partition, renamed.
local function PrivateSurfaceRecords(p_Edits, p_Out, p_Problems)
	for _, l_Edit in ipairs(p_Edits) do
		if type(l_Edit.name) == 'string' then
			local s_Label = 'private surface ' .. l_Edit.name
			local s_Original = type(l_Edit.surface) == 'string' and ResourceManager:SearchForDataContainer(l_Edit.surface)
			if not s_Original or not s_Original:Is('ShaderGraph') then
				table.insert(p_Problems, s_Label .. ': the surface ' .. tostring(l_Edit.surface) .. ' isn\'t loaded')
			else
				local s_Partition = Lower(s_Original.partitionGuid)
				local s_Guid = Lower(PrivateSurfaces.Guid(l_Edit.name))
				table.insert(p_Out, { op = 'duplicate', label = s_Label, guid = s_Guid,
					target = { partition = s_Partition, instance = Lower(s_Original.instanceGuid) } })
				table.insert(p_Out, { op = 'set', label = s_Label, target = { partition = s_Partition, instance = s_Guid },
					path = { 'name' }, value = l_Edit.name })
			end
		end
	end
end

-- The value of a gameplay edit record.
local function ValueOf(p_Record)
	if p_Record.ref then
		return { partition = Lower(p_Record.value.partitionGuid), instance = Lower(p_Record.value.instanceGuid) }
	end
	return p_Record.value
end

-- The new places for vehicles (VehicleRecords:AddPlace) as add records of the level or its game mode, with their changes.
---@return table[] places, table<string, boolean> isPlace the guids of the places, also of the removed ones
local function VehiclePlaces(p_Records)
	local s_Places, s_ByGuid, s_IsPlace = {}, {}, {}
	for _, l_Record in ipairs(p_Records) do
		local s_Guid = Lower(l_Record.instanceGuid)
		if l_Record.kind == 'duplicate' and l_Record.type == 'VehicleSpawnReferenceObjectData' then
			s_IsPlace[s_Guid] = true
			local s_Spawner = l_Record.records[1]
			local s_World = ResourceManager:SearchForDataContainer(SubWorldOf(l_Record.partitionGuid) or SharedUtils:GetLevelName())
			s_ByGuid[s_Guid] = { op = 'add', label = l_Record.label, target = EbxEdits.Reference(s_World), path = { 'objects' }, element = {
				guid = s_Guid, type = s_Spawner.type, source = s_Spawner.type == nil and s_Spawner.target or nil,
				edits = table.move(s_Spawner.edits, 1, #s_Spawner.edits, 1, {}) } }
			table.insert(s_Places, s_ByGuid[s_Guid])
		elseif s_IsPlace[s_Guid] and l_Record.scope ~= 'note' then
			table.insert(s_ByGuid[s_Guid].element.edits, { op = 'set', path = l_Record.path, value = ValueOf(l_Record) })
			s_ByGuid[s_Guid].isRemoved = l_Record.field == 'Excluded' and l_Record.value or s_ByGuid[s_Guid].isRemoved
		end
	end
	for i = #s_Places, 1, -1 do
		if s_Places[i].isRemoved then
			table.remove(s_Places, i)
		end
	end
	return s_Places, s_IsPlace
end

-- Gameplay edit records (GameplayEdits:ExportForProject) as EbxEdits records, appended to p_Out.
---@param p_IsPlace table<string, boolean> guids that VehiclePlaces has
local function Gameplay(p_Records, p_IsPlace, p_Out, p_Problems)
	for l_Index, l_Record in ipairs(p_Records) do
		local s_Label = tostring(l_Record.label or l_Record.field or ('gameplay edit ' .. l_Index))
		local s_Target = { partition = Lower(l_Record.partitionGuid), instance = Lower(l_Record.instanceGuid) }
		if l_Record.scope == 'note' or p_IsPlace[s_Target.instance] then
			-- The editor's own data, or in the new places.
		elseif IsZero(l_Record.partitionGuid) or IsZero(l_Record.instanceGuid) then
			table.insert(p_Problems, s_Label .. ': no partition or instance')
		elseif l_Record.records then
			for _, l_Made in ipairs(l_Record.records) do
				local s_Made = { label = s_Label, seq = l_Record.seq }
				for l_Key, l_Value in pairs(l_Made) do
					s_Made[l_Key] = l_Value
				end
				table.insert(p_Out, s_Made)
			end
		elseif l_Record.kind == 'duplicate' then
			if IsZero(l_Record.sourceInstanceGuid) then
				table.insert(p_Problems, s_Label .. ': a duplicate without its source')
			else
				table.insert(p_Out, { op = 'duplicate', label = s_Label, guid = s_Target.instance, seq = l_Record.seq,
					target = { partition = s_Target.partition, instance = Lower(l_Record.sourceInstanceGuid) } })
			end
		elseif type(l_Record.path) ~= 'table' or #l_Record.path == 0 or IsNull(l_Record.value) then
			table.insert(p_Problems, s_Label .. ': not a field edit this build can apply')
		elseif l_Record.ref and (type(l_Record.value) ~= 'table' or IsNull(l_Record.value.instanceGuid)) then
			table.insert(p_Problems, s_Label .. ': a reference without its target')
		else
			table.insert(p_Out, { op = 'set', label = s_Label, target = s_Target, path = l_Record.path, value = ValueOf(l_Record),
				seq = l_Record.seq })
		end
	end
end

-- p_Records sorted by their edit stamp (ProjectManager:NextEditSeq), so of two edits to one field the later one is
-- applied last. Records without a stamp count as 0 and keep their order.
local function InEditOrder(p_Records)
	local s_Keyed = {}
	for l_Index, l_Record in ipairs(p_Records) do
		table.insert(s_Keyed, { record = l_Record, seq = tonumber(l_Record.seq) or 0, index = l_Index })
	end
	table.sort(s_Keyed, function(p_A, p_B)
		if p_A.seq ~= p_B.seq then
			return p_A.seq < p_B.seq
		end
		return p_A.index < p_B.index
	end)

	local s_Sorted = {}
	for _, l_Keyed in ipairs(s_Keyed) do
		table.insert(s_Sorted, l_Keyed.record)
	end
	return s_Sorted
end

local CONNECTION_KINDS = { event = true, property = true, link = true }

-- EventConnectionTargetType from ClientAndServer (1) to NetworkedClientAndServer (5).
local MIN_TARGET_TYPE = EventConnectionTargetType.EventConnectionTargetType_ClientAndServer
local MAX_TARGET_TYPE = EventConnectionTargetType.EventConnectionTargetType_NetworkedClientAndServer

local function IsInt32(p_Value)
	local s_Integer = type(p_Value) == 'number' and math.tointeger(p_Value)
	return s_Integer and s_Integer >= -2147483648 and s_Integer <= 2147483647
end

local function ConnectionEnd(p_End)
	if type(p_End) ~= 'table' or IsZero(p_End.instanceGuid) or not IsInt32(p_End.id) then
		return nil
	end
	return { partitionGuid = Lower(p_End.partitionGuid), instanceGuid = Lower(p_End.instanceGuid), id = math.tointeger(p_End.id) }
end

-- A before or after wire with lowercase guids and integer ids, or nil when it is incomplete.
local function Wire(p_Wire, p_Kind)
	if type(p_Wire) ~= 'table' then
		return nil
	end
	local s_Source = ConnectionEnd(p_Wire.source)
	local s_Target = ConnectionEnd(p_Wire.target)
	if s_Source == nil or s_Target == nil then
		return nil
	end
	local s_Wire = { source = s_Source, target = s_Target }
	if p_Kind == 'event' then
		local s_Type = type(p_Wire.targetType) == 'number' and math.tointeger(p_Wire.targetType)
		if not s_Type or s_Type < MIN_TARGET_TYPE or s_Type > MAX_TARGET_TYPE then
			return nil
		end
		s_Wire.targetType = s_Type
	end
	return s_Wire
end

local CONNECTION_ARRAYS = { event = 'eventConnections', property = 'propertyConnections', link = 'linkConnections' }
local CONNECTION_TYPES = { event = 'EventConnection', property = 'PropertyConnection', link = 'LinkConnection' }

-- An end without a partition is a placed object (LevelConnections). ProjectLevel knows the reference it got in the build.
local function EndGuid(p_End, p_OwnerPartition)
	if p_End.partitionGuid == '' then
		return { object = p_End.instanceGuid:upper() }
	end
	return { partition = IsZero(p_End.partitionGuid) and p_OwnerPartition or p_End.partitionGuid, instance = p_End.instanceGuid }
end

-- EbxEdits.ConnectionKey of a wire.
local function WireKey(p_Wire)
	return p_Wire.source.instanceGuid:upper() .. '_' .. p_Wire.source.id .. '_' .. p_Wire.target.instanceGuid:upper() ..
		'_' .. p_Wire.target.id
end

local function AddWire(p_Owner, p_Kind, p_Wire, p_Label)
	local s_Fields = {
		source = { value = EndGuid(p_Wire.source, p_Owner.partition) },
		target = { value = EndGuid(p_Wire.target, p_Owner.partition) },
	}
	if p_Kind == 'event' then
		s_Fields['sourceEvent.id'] = { value = p_Wire.source.id }
		s_Fields['targetEvent.id'] = { value = p_Wire.target.id }
		s_Fields.targetType = { value = p_Wire.targetType }
	else
		s_Fields.sourceFieldId = { value = p_Wire.source.id }
		s_Fields.targetFieldId = { value = p_Wire.target.id }
	end
	return { op = 'add', label = p_Label, target = p_Owner, path = { CONNECTION_ARRAYS[p_Kind] },
		element = { type = CONNECTION_TYPES[p_Kind], fields = s_Fields } }
end

-- The wire has both ends in the build. A deleted placed object keeps its wires in the project, because undo can bring it
-- back.
local function IsPlaced(p_Wire, p_Placed)
	for _, l_End in ipairs({ p_Wire.source, p_Wire.target }) do
		if l_End.partitionGuid == '' and not p_Placed[l_End.instanceGuid:upper()] then
			return false
		end
	end
	return true
end

-- Connection edit records (LevelConnections:ExportForProject) as EbxEdits records, appended to p_Out: per owner the
-- added objects, the removes of the changed and deleted wires, then the adds of the changed and new ones.
-- p_Placed has the ids of the placed objects of the build.
local function LevelConnections(p_Records, p_Placed, p_Out, p_Problems)
	for l_Index, l_Record in ipairs(p_Records) do
		local s_Label = 'connections of ' .. tostring(l_Record.instanceGuid) .. ' (record ' .. l_Index .. ')'
		local s_Owner = { partition = Lower(l_Record.partitionGuid), instance = Lower(l_Record.instanceGuid) }
		local s_Removes = {}
		local s_Adds = {}
		local s_Slots = {}
		if IsZero(l_Record.partitionGuid) or IsZero(l_Record.instanceGuid) then
			table.insert(p_Problems, s_Label .. ': no partition or instance')
		elseif type(l_Record.edits) ~= 'table' then
			table.insert(p_Problems, s_Label .. ': no edits')
		end
		for _, l_Object in ipairs(l_Record.objects or {}) do
			table.insert(p_Out, { op = 'add', label = s_Label, target = s_Owner, path = { 'objects' }, element = l_Object })
		end
		for l_EditIndex, l_Edit in ipairs(type(l_Record.edits) == 'table' and l_Record.edits or {}) do
			local s_Where = s_Label .. ', edit ' .. l_EditIndex .. ': '
			local s_Kind = l_Edit.kind
			local s_Slot = type(l_Edit.index) == 'number' and math.tointeger(l_Edit.index)
			local s_Before = Wire(l_Edit.before, s_Kind)
			local s_After = Wire(l_Edit.after, s_Kind)
			if not CONNECTION_KINDS[s_Kind] then
				table.insert(p_Problems, s_Where .. 'unknown kind ' .. tostring(s_Kind))
			elseif not s_Slot or s_Slot < 0 then
				table.insert(p_Problems, s_Where .. 'not an original array position or an addition')
			elseif s_Slot > 0 and s_Before == nil then
				table.insert(p_Problems, s_Where .. 'a change without the complete original connection')
			elseif s_Slot == 0 and (s_After == nil or not IsNull(l_Edit.before)) then
				table.insert(p_Problems, s_Where .. 'an addition without a complete connection')
			elseif not IsNull(l_Edit.after) and s_After == nil then
				table.insert(p_Problems, s_Where .. 'an incomplete new connection')
			elseif s_Slot > 0 and s_Slots[s_Kind .. s_Slot] then
				table.insert(p_Problems, s_Where .. 'a second edit of ' .. s_Kind .. ' ' .. s_Slot)
			else
				if s_Slot > 0 then
					s_Slots[s_Kind .. s_Slot] = true
					table.insert(s_Removes, { op = 'remove', label = s_Label, target = s_Owner,
						path = { CONNECTION_ARRAYS[s_Kind] }, key = WireKey(s_Before) })
				end
				if s_After and IsPlaced(s_After, p_Placed) then
					table.insert(s_Adds, AddWire(s_Owner, s_Kind, s_After, s_Label))
				end
			end
		end
		for _, l_List in ipairs({ s_Removes, s_Adds }) do
			for _, l_Edit in ipairs(l_List) do
				table.insert(p_Out, l_Edit)
			end
		end
	end
end

-- The records with register on each one that adds an object with a network id of its own.
local function WithNetworkIds(p_Records)
	local s_Records = {}
	for l_Index, l_Record in ipairs(p_Records) do
		if l_Record.op == 'add' and GraphTypes:IsNetworked(l_Record.element.type) then
			l_Record = AssetFactory.ShallowCopy(l_Record)
			l_Record.register = true
		end
		s_Records[l_Index] = l_Record
	end
	return s_Records
end

-- The names of the objects of p_Placed that connections of the level end at, in order.
local function ConnectedObjects(p_Records, p_Placed)
	local s_Names = {}
	for _, l_Record in ipairs(p_Records) do
		for _, l_Edit in ipairs(l_Record.edits) do
			for _, l_End in ipairs(l_Edit.after and { l_Edit.after.source, l_Edit.after.target } or {}) do
				local s_Name = l_End.partitionGuid == '' and p_Placed[l_End.instanceGuid:upper()]
				if s_Name and not s_Names[s_Name] then
					s_Names[s_Name] = true
					table.insert(s_Names, s_Name)
				end
			end
		end
	end
	table.sort(s_Names)
	return s_Names
end

-- What the connections of the level join to p_Object, one of its own objects, as texts for the author.
-- p_Records has the changes of the connections, and p_Placed the names of the placed objects by id.
local function ConnectionsOf(p_Object, p_Records, p_Placed)
	local s_Owner = LinkOwner(ParentOf(p_Object)) or ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName())
	s_Owner = EbxEdits.Typed(s_Owner)
	local s_Reference = Lower(p_Object.originalRef.instanceGuid)
	local s_Changed = { event = {}, property = {}, link = {} }
	local s_Texts = {}

	local function Add(p_Kind, p_Source, p_Target)
		local s_Other = Lower(p_Source.instanceGuid) == s_Reference and p_Target or p_Source
		if s_Other == p_Source and Lower(p_Target.instanceGuid) ~= s_Reference then
			return
		end

		local s_End = EbxEdits.Find({ partition = tostring(s_Other.partitionGuid), instance = tostring(s_Other.instanceGuid) })
		local s_Blueprint = s_End and s_End:Is('ReferenceObjectData') and ReferenceObjectData(s_End).blueprint
		local s_Name = p_Placed[tostring(s_Other.instanceGuid):upper()] or s_Blueprint and Blueprint(s_Blueprint).name or
			s_End and s_End.typeInfo.name or tostring(s_Other.instanceGuid)
		table.insert(s_Texts, 'the ' .. p_Kind .. ' connection with ' .. s_Name)
	end

	for _, l_Record in ipairs(p_Records) do
		if Lower(l_Record.instanceGuid) == Lower(s_Owner.instanceGuid) then
			for _, l_Edit in ipairs(l_Record.edits) do
				s_Changed[l_Edit.kind][l_Edit.index] = true
				if l_Edit.after then
					Add(l_Edit.kind, l_Edit.after.source, l_Edit.after.target)
				end
			end
		end
	end

	for l_Kind, l_Array in pairs(CONNECTION_ARRAYS) do
		for l_Index, l_Connection in ipairs(s_Owner[l_Array]) do
			if not s_Changed[l_Kind][l_Index] and l_Connection.source and l_Connection.target then
				Add(l_Kind, l_Connection.source, l_Connection.target)
			end
		end
	end

	table.sort(s_Texts)
	return s_Texts
end

local function Count(p_Count, p_One, p_Many)
	return p_Count == 1 and '1 ' .. p_One or p_Count .. ' ' .. p_Many
end

-- What ties the project to the level it was made in, in the words of the author. Empty for a project of weapons.
local function LevelParts(p_Save, p_Data, p_Ready, p_Blueprints, p_HasTerrain)
	local s_Parts = {}

	local function Add(p_List, p_One, p_Many)
		if #p_List > 0 then
			table.insert(s_Parts, Count(#p_List, p_One, p_Many))
		end
	end

	-- One place can have several changes, and VehiclePlaces has those of the new ones.
	local s_Placements, s_Seen = {}, {}
	for _, l_Record in ipairs(p_Save.gameplayEdits or {}) do
		if l_Record.kind == 'duplicate' and l_Record.type == 'VehicleSpawnReferenceObjectData' then
			s_Seen[l_Record.instanceGuid] = true
		elseif l_Record.scope == 'placement' and not s_Seen[l_Record.instanceGuid] then
			s_Seen[l_Record.instanceGuid] = true
			local s_Found = EbxEdits.Find({ partition = l_Record.partitionGuid, instance = l_Record.instanceGuid })
			-- The team of a place is a change of its spawn point too.
			if s_Found == nil or not s_Found:Is('AlternateSpawnEntityData') then
				table.insert(s_Placements, l_Record)
			end
		end
	end

	Add(p_Ready, 'ready-made object', 'ready-made objects')
	Add(p_Data.objects, 'placed object', 'placed objects')
	Add(p_Data.vanilla, 'changed object of the level', 'changed objects of the level')
	if p_HasTerrain then
		table.insert(s_Parts, 'terrain changes')
	end
	if p_Data.water ~= nil then
		table.insert(s_Parts, 'water')
	end
	Add(p_Blueprints, 'own blueprint', 'own blueprints')
	Add(p_Save.blueprintRecords or {}, 'change of a blueprint', 'changes of blueprints')
	Add(p_Save.levelConnections or {}, 'object with changed wires', 'objects with changed wires')
	Add(s_Placements, 'changed vehicle place', 'changed vehicle places')
	Add(p_Data.vehiclePlaces, 'new vehicle place', 'new vehicle places')
	Add(p_Save.shaders or {}, 'shader change', 'shader changes')
	Add(p_Save.dependencies or {}, 'object from another level', 'objects from other levels')

	return s_Parts
end

-- The name of a partition with content of vehicles, which many levels do not have, or nil.
local function VehicleContent(p_Guid)
	local s_Guid = EbxEdits.ToGuid(p_Guid)
	local s_Partition = s_Guid and ResourceManager:FindDatabasePartition(s_Guid)
	local s_Name = s_Partition and s_Partition.name:lower()

	return s_Name and ('/' .. s_Name):find('/vehicles/', 1, true) and s_Name:match('[^/]+$') or nil
end

-- Where the mod works, as lines for the author. p_Rules has the borders, score rules and deployment cameras.
local function WhereItWorks(p_Header, p_Parts, p_Records, p_Data, p_Rules)
	if #p_Parts > 0 then
		local s_Mode = tostring(p_Header.gameModeName):gsub('%d+$', ''):gsub('(%l)(%u)', '%1 %2')
		local s_Text = 'Only works in ' .. p_Header.mapName .. ', ' .. s_Mode .. ', because of: ' ..
			table.concat(p_Parts, ', ') .. '.'
		for _, l_Rule in ipairs(p_Rules) do
			for _, l_Mode in ipairs(l_Rule.modes) do
				if l_Mode ~= p_Header.gameModeName then
					return s_Text .. ' Borders, score rules and spawn screen cameras also work in their other modes on this map.'
				end
			end
		end
		return s_Text
	end

	-- Those rules are for one map, each in its modes.
	local s_Lines = { p_Data.map and 'Only works in ' .. p_Header.mapName .. '.' or 'Works in every level and mode.' }
	local s_Seen = {}
	local s_Names = {}
	local s_Copies = {}

	local function Add(p_Line)
		if not s_Seen[p_Line] then
			s_Seen[p_Line] = true
			table.insert(s_Lines, p_Line)
		end
	end

	for _, l_Record in ipairs(p_Records) do
		if l_Record.kind == 'duplicate' and l_Record.parts ~= nil and l_Record.name ~= nil then
			s_Names[l_Record.name:lower()] = l_Record.name
		end
	end

	for _, l_Edit in ipairs(p_Data.edits) do
		if l_Edit.op == 'duplicate' then
			s_Copies[l_Edit.guid:lower()] = true
		end
	end

	local function AddReferences(p_Owner, p_Value)
		if type(p_Value) ~= 'table' then
			return
		end

		local s_Content = VehicleContent(p_Value.partition or p_Value.partitionGuid)
		if s_Content then
			Add(p_Owner .. ' needs ' .. s_Content .. ', which some levels don\'t have. There the original is used.')
		end

		for _, l_Value in pairs(p_Value) do
			AddReferences(p_Owner, l_Value)
		end
	end

	if #p_Data.loadouts > 0 then
		Add('Players can\'t choose your weapons in Gun Master and Scavenger.')
	end

	for _, l_Edit in ipairs(p_Data.edits) do
		local s_Content = VehicleContent(l_Edit.target.partition)

		if s_Content == nil then
			local s_Owner = tostring(l_Edit.label):match('^(.-): ') or tostring(l_Edit.label)
			AddReferences(s_Names[s_Owner] or s_Owner, l_Edit.value)
			AddReferences(s_Names[s_Owner] or s_Owner, l_Edit.element)
		elseif l_Edit.op ~= 'duplicate' and not s_Copies[l_Edit.target.instance:lower()] then
			Add('The changes of ' .. s_Content .. ' only work in levels that have it.')
		end
	end

	return table.concat(s_Lines, '\n')
end

local function SuperbundleName(p_Key)
	return 'mapeditor_' .. GuidFor(p_Key):gsub('-', ''):sub(1, 16)
end

---Adds what the gameplay edits change to the data of a mod.
---@return table[] images of the weapon menu, for Rime
local function AddGameplay(p_Records, p_Data, p_Problems)
	local s_WeaponMenu, s_Images = WeaponLoadouts:Menu(p_Records)
	local s_Loadouts, s_GameplayEdits = WeaponLoadouts:Choices(p_Records)
	local s_VehiclePlaces, s_IsPlace = VehiclePlaces(s_GameplayEdits)

	p_Data.weaponMenu = s_WeaponMenu
	p_Data.scopeLenses = ScopeLens:Lenses(p_Records)
	p_Data.loadouts = s_Loadouts
	p_Data.vehiclePlaces = s_VehiclePlaces
	p_Data.impacts = WeaponEffects:ImpactList(p_Records)
	p_Data.seatPoses = SeatPoses:List(p_Records)
	p_Data.statistics = VehicleRecords:Statistics(p_Records)
	Gameplay(s_GameplayEdits, s_IsPlace, p_Data.edits, p_Problems)

	return s_Images
end

---Runs when p_Data.edits has all other records.
local function FinishEdits(p_Records, p_Data)
	for _, l_Record in ipairs(MotionSounds.Records(WeaponSounds:MarkList(p_Records))) do
		l_Record.label = 'sound at a mark'
		table.insert(p_Data.edits, l_Record)
	end

	p_Data.edits = WithNetworkIds(InEditOrder(p_Data.edits))
end

---The mod of one weapon or vehicle.
---@param p_Save table as in Prepare
---@param p_Instance string the unlock of the weapon or the blueprint of the vehicle, in lower case
---@return table|nil result as of Prepare, string[]|nil problems
function BuildLevel.PrepareAsset(p_Save, p_Instance)
	local s_Save, s_Asset, s_Loadouts = GameplayAsset.Select(p_Save, p_Instance)
	if s_Save == nil then
		return nil, { s_Asset }
	end

	local s_Problems = {}
	table.insert(s_Problems, GameplayAsset.Conflict(s_Save))
	local s_Data = {
		gameplayAsset = {
			partition = s_Asset.partitionGuid,
			instance = p_Instance,
			name = s_Asset.name,
			parts = s_Asset.parts
		},
		edits = {},
		objects = {},
		blueprints = {},
		vanilla = {},
		dependencies = Dependencies(s_Save.dependencies or {}, p_Save.header.mapName, s_Problems)
	}
	local s_Images = AddGameplay(s_Save.gameplayEdits, s_Data, s_Problems)
	-- Select took the kits out of the records.
	s_Data.loadouts = s_Loadouts
	FinishEdits(s_Save.gameplayEdits, s_Data)

	local s_Bundles = StagedBundles:ForBuild(s_Save, { s_Data.edits, s_Data.impacts, s_Data.seatPoses }, s_Problems)
	if #s_Problems > 0 then
		return nil, s_Problems
	end

	if #s_Images > 0 or #s_Bundles > 0 then
		s_Data.superbundle = SuperbundleName('asset:' .. p_Instance)
		s_Data.bundle = s_Data.superbundle
		s_Data.menuBundle = #s_Images > 0 and s_Data.superbundle .. '_menu' or nil
	end

	return {
		name = 'MapEditor ' .. s_Asset.name .. ' ' .. p_Instance:sub(1, 8),
		superbundle = s_Data.superbundle,
		partitions = {},
		bundles = #s_Bundles > 0 and s_Bundles or nil,
		images = #s_Images > 0 and s_Images or nil,
		data = s_Data,
		where = WhereItWorks(p_Save.header, {}, s_Save.gameplayEdits, s_Data, {}),
		report = {
			project = s_Asset.name, saveTimeStamp = p_Save.header.timeStamp, superbundle = s_Data.superbundle,
			partitions = {}, edits = #s_Data.edits
		}
	}
end

---@param p_Save table the project that was just saved, as ProjectManager:OnRequestProjectData exports it
---@return table|nil result { name, superbundle, partitions, level, subBundles, terrain, data, where, report }. level is the
---request for the map of a project that began with New map (MapProject). AddModes completes it.
---@return string[]|nil problems every reason the project cannot be built
function BuildLevel.Prepare(p_Save)
	local s_Header = p_Save.header
	local s_Objects, s_LeftOut = LeftOutObjects:TakeFrom(p_Save.data or {})
	local s_Problems = {}
	table.insert(s_Problems, GameplayAsset.Conflict(p_Save))
	local s_Superbundle = SuperbundleName('project:' .. tostring(s_Header.projectName))

	local s_Map = MapProject.InSave(p_Save)
	-- A map of the game gets the ready-made objects of the open mode, and the borders, score rules and deployment cameras of
	-- every mode.
	local s_Ready, s_Rules = ReadyObjects.ForBuild(p_Save, s_Map == nil and s_Header.gameModeName or nil)
	local s_LevelReady, s_ModeReady = s_Ready, {}

	if s_Map == nil then
		-- The modes of a map that a mod brings are not known, so all objects load with the open one.
		local s_Level = Maps[s_Header.mapName]
		s_LevelReady, s_ModeReady = ReadyObjects.SplitByMode(s_Ready, s_Level and #s_Level.GameModes or math.huge)
	end

	local s_Terrain = require('TerrainBuild').Prepare(p_Save, s_Problems)

	-- Every partition gets a fresh guid. References to an editor asset from another partition are mapped to it.
	local s_Rows = p_Save.ebx or {}
	local s_AssetGuids = {}
	local s_Baked = {}
	for _, l_Row in ipairs(s_Rows) do
		if IsZero(l_Row.objectGuid) and tostring(l_Row.name):sub(1, #'MapEditorAssets/') == 'MapEditorAssets/' then
			s_AssetGuids[Lower(l_Row.partition['$guid'])] = GuidFor('blueprint:' .. tostring(l_Row.partition['$guid']))
			s_Baked[tostring(l_Row.name) .. '/' .. tostring(l_Row.partition['$primaryInstance']):upper()] = true
		end
	end

	-- The save leaves out the row of an asset whose bake failed, and an older row can belong to an earlier recipe.
	local s_IsInLevel = AssetManager:AssetsUsedBy(GameObjectManager.m_GameObjects)
	for _, l_Asset in ipairs(p_Save.assets or {}) do
		local s_Recipe = tostring(type(l_Asset.recipe) == 'table' and l_Asset.recipe.guid or ''):upper()
		if s_IsInLevel[l_Asset.name] and not s_Baked['MapEditorAssets/' .. tostring(l_Asset.name) .. '/' .. s_Recipe] then
			local s_Blueprint, s_Error = AssetFactory:Resolve(s_Recipe)
			local s_Reason = s_Blueprint and ' is out of date. Save again.' or
				' can\'t be built. ' .. s_Error .. ' You can remove this part in Prefabs.'
			table.insert(s_Problems, 'prefab ' .. tostring(l_Asset.name) .. s_Reason)
		end
	end

	local s_Partitions = {}
	local s_Blueprints = {}
	-- The names of the game modes whose content the project uses. What refers to it loads with the game mode.
	local s_SubWorlds = {}
	local s_ModePlacements, s_ModePartitions, s_ModeBundles = {}, {}, {}
	local s_ModeBlueprints = {}

	-- p_Names is the set of game modes that one thing needs. A new map has one world for all.
	local function IsInMode(p_Names)
		if s_Map ~= nil then
			return false
		end
		for l_Name, _ in pairs(p_Names) do
			s_SubWorlds[l_Name] = true
		end
		return next(p_Names) ~= nil
	end

	for _, l_Row in ipairs(s_Rows) do
		local s_PartitionGuid = s_AssetGuids[Lower(l_Row.partition['$guid'])]
		-- A row with an object guid is that object's clone, which its overrides rebuild at load.
		if not IsZero(l_Row.objectGuid) then
		elseif s_PartitionGuid == nil then
			table.insert(s_Problems, tostring(l_Row.name) .. ': an Apply to Blueprint copy saved by an older MapEditor, ' ..
				'which this build can\'t read')
		else
			local s_Name = s_Superbundle .. '/' .. tostring(l_Row.name)
			local s_Partition = NewConverter(l_Row, s_Name, s_PartitionGuid, s_AssetGuids, s_Problems):Convert()
			table.insert(s_Partitions, s_Partition)
			local s_Needed = {}
			AddSubWorldsOfBlueprint({
				partitionGuid = l_Row.partition['$guid'], instanceGuid = l_Row.partition['$primaryInstance'] }, s_Needed)
			local s_IsInMode = IsInMode(s_Needed)
			if s_IsInMode then
				table.insert(s_ModePartitions, s_Name)
			end
			table.insert(s_IsInMode and s_ModeBlueprints or s_Blueprints, Ref(s_PartitionGuid, s_Partition.PrimaryInstanceGuid))
		end
	end

	local s_Placements = {}
	local s_Rods = {}
	-- The names of the placed objects by id, and of those that load with the game mode.
	local s_Placed = {}
	local s_PlacedInMode = {}
	local s_Vanilla = {}
	local s_VanillaByRod = {}
	-- The edits that leave the original parts out of the placed prefabs, by the guid of the prefab.
	local s_PartEdits = {}
	local s_Edited = 0
	local s_ByGuid = {}
	local s_Layers = BlueprintLayers(p_Save.blueprintRecords or {})
	for _, l_Saved in ipairs(s_Objects) do
		s_ByGuid[tostring(l_Saved.guid):upper()] = l_Saved
	end

	local function BlueprintOf(p_Saved)
		local s_Reference = p_Saved.blueprintCtrRef or {}
		local s_Partition = Lower(s_Reference.partitionGuid)
		return { partition = s_AssetGuids[s_Partition] or s_Partition, instance = Lower(s_Reference.instanceGuid),
			type = s_Reference.typeName }
	end

	-- The change of the level's ReferenceObjectData of p_Placement, made once per ReferenceObjectData.
	local function ChangeOf(p_Placement)
		local s_Key = p_Placement.instance:upper()
		local s_Change = s_VanillaByRod[s_Key]
		if s_Change == nil then
			s_Change = {
				partition = p_Placement.partition,
				instance = p_Placement.instance,
				excluded = p_Placement.excluded,
				guid = p_Placement.guid,
				edits = {},
				materials = false
			}
			s_VanillaByRod[s_Key] = s_Change
			table.insert(s_Vanilla, s_Change)
		end
		return s_Change
	end

	for _, l_Saved in ipairs(s_Objects) do
		local s_Guid = tostring(l_Saved.guid):upper()
		local s_Label = tostring(l_Saved.name) .. ' (' .. s_Guid .. ')'
		local s_Origin = l_Saved.origin
		local s_Placement = l_Saved.placement
		local s_Disabled = l_Saved.isEnabled == false
		local s_Records, s_EditsMaterials = nil, false
		if (s_Origin == GameObjectOriginType.Vanilla or s_Origin == GameObjectOriginType.Custom) and not l_Saved.isDeleted then
			s_Records, s_EditsMaterials = InstanceRecords(l_Saved, s_Label, s_Layers)
			s_Edited = s_Edited + (s_Records and 1 or 0)
		end

		if s_Placement and s_Placement.problem then
			table.insert(s_Problems, s_Label .. ': ' .. s_Placement.problem)

		elseif s_Origin == GameObjectOriginType.Vanilla or s_Placement and #s_Placement.steps == 0 then
			local s_Change = ChangeOf(s_Placement)
			local s_Excluded = l_Saved.isDeleted == true or s_Disabled
			if #s_Placement.steps == 0 then
				for l_Key, l_Value in pairs(BuildLevel.PlacementChange(s_Placement, s_Excluded)) do
					s_Change[l_Key] = l_Value
				end
				-- The save leaves out the plain look. An object that the editor did not make again has the look of the level.
				if l_Saved.variation or s_Origin == GameObjectOriginType.Custom then
					s_Change.variation = VariationName(l_Saved.variation or 0)
				end
			else
				table.insert(s_Change.edits, { op = 'set', path = Prefixed(s_Placement.steps, { path = { 'excluded' } }).path,
					type = 'Boolean', value = s_Excluded, label = s_Label .. ': excluded' })
				if s_Placement.transform then
					table.insert(s_Change.edits, { op = 'set', path = Prefixed(s_Placement.steps, { path = { 'blueprintTransform' } }).path,
						value = AssetFactory.TransformToTable(s_Placement.transform), label = s_Label .. ': transform' })
				end
				if l_Saved.variation and l_Saved.variation ~= 0 then
					s_Change.variations = s_Change.variations or {}
					table.insert(s_Change.variations, { path = s_Placement.steps, variation = VariationName(l_Saved.variation) })
				end
			end
			local s_Below = Prefixed(s_Placement.steps, { path = #s_Placement.steps > 0 and { 'blueprint' } or {} }).path
			for _, l_Record in ipairs(s_Records or {}) do
				table.insert(s_Change.edits, Prefixed(s_Below, l_Record))
			end
			s_Change.materials = s_Change.materials or (s_EditsMaterials and #s_Placement.steps == 0)

		elseif s_Origin == GameObjectOriginType.Custom or s_Placement and s_Placement.placedBy then
			-- A level object whose blueprint the editor copied for its records is a custom object with the placement of the
			-- level's object. The level must not place that one too.
			if s_Placement then
				local s_Prefab = s_Placement.placedBy
				local s_Edits
				if s_Prefab then
					s_Edits = s_PartEdits[s_Prefab] or {}
					s_PartEdits[s_Prefab] = s_Edits
				else
					s_Edits = ChangeOf(s_Placement).edits
				end
				table.insert(s_Edits, { op = 'set', path = Prefixed(s_Placement.steps, { path = { 'excluded' } }).path,
					type = 'Boolean', value = true, label = s_Label .. ': excluded' })
			end

			local s_Reference = l_Saved.blueprintCtrRef or {}
			if IsZero(s_Reference.instanceGuid) or IsZero(s_Reference.partitionGuid) then
				table.insert(s_Problems, s_Label .. ': no blueprint reference')
			elseif not l_Saved.isDeleted then
				local s_Needed = {}
				AddSubWorldsOfBlueprint(s_Reference, s_Needed)
				local s_Variation = VariationName(l_Saved.variation or 0)
				AddSubWorldOfVariation(s_Variation, s_Needed)
				for _, l_Guid in ipairs(ReferredPartitions(s_Records or {}, {})) do
					AddSubWorld(l_Guid, s_Needed)
				end
				local s_IsInMode = IsInMode(s_Needed)
				table.insert(s_IsInMode and s_ModePlacements or s_Placements, { id = s_Guid, blueprint = BlueprintOf(l_Saved),
					transform = TransformList(l_Saved.transform), excluded = s_Disabled,
					variation = s_Map and ReferenceToVariation(l_Saved.variation) or nil })
				s_Placed[s_Guid] = tostring(l_Saved.name)
				s_PlacedInMode[s_Guid] = s_IsInMode and s_Placed[s_Guid] or nil
				table.insert(s_Rods, { id = s_Guid, variation = s_Variation, guid = s_Records and s_Guid,
					edits = s_Records, materials = s_Records and s_EditsMaterials })
			end

		elseif s_Origin == GameObjectOriginType.CustomChild then
			-- Instantiated by its parent's ReferenceObjectData, as the editor's own load does.
			local s_Parent = tostring(type(l_Saved.parentData) == 'table' and l_Saved.parentData.guid or ''):upper()
			local s_Edits = {}
			if next(type(l_Saved.overrides) == 'table' and l_Saved.overrides or {}) then table.insert(s_Edits, 'overrides') end
			-- The parts of a disabled prefab are disabled with it.
			if s_Disabled and (s_ByGuid[s_Parent] or {}).isEnabled ~= false then table.insert(s_Edits, 'disabled') end
			if #s_Edits > 0 then
				table.insert(s_Problems, s_Label .. ' is part of another object, so the mod can\'t keep: ' ..
					table.concat(s_Edits, ', ') .. '. Change the parent instead.')
			end
			if s_ByGuid[s_Parent] == nil then
				table.insert(s_Problems, s_Label .. ': a child of a custom object whose parent ' .. s_Parent ..
					' isn\'t in the project')
			end

		elseif s_Origin == GameObjectOriginType.NoHavok then
			table.insert(s_Problems, s_Label .. ' belongs to the NoHavok mod, which can\'t be built. Delete it to build.')
		else
			table.insert(s_Problems, s_Label .. ': unknown origin ' .. tostring(s_Origin))
		end
	end

	for _, l_Problem in ipairs(MissingVariations:Problems(s_Objects, p_Save[ProjectObjectsRecords.EXPORT_KEY] or {})) do
		table.insert(s_Problems, l_Problem)
	end

	for _, l_Problem in ipairs(VehicleNeeds:Problems()) do
		table.insert(s_Problems, l_Problem)
	end

	for _, l_List in ipairs({ s_Rods, s_Vanilla }) do
		for _, l_Prefab in ipairs(l_List) do
			local s_Guid = l_Prefab.id or l_Prefab.guid
			for _, l_Edit in ipairs(s_PartEdits[s_Guid] or {}) do
				l_Prefab.guid = s_Guid
				l_Prefab.edits = l_Prefab.edits or {}
				table.insert(l_Prefab.edits, l_Edit)
			end
		end
	end

	-- An object of the level cannot use what only a game mode has. Then the level leaves it out, and the mode gets a copy.
	local function PutInMode(p_Change)
		local s_Needed = {}
		AddSubWorld(p_Change.partition, s_Needed)
		local s_Own = next(s_Needed)
		for _, l_Guid in ipairs(ReferredPartitions(p_Change.edits, {})) do
			AddSubWorld(l_Guid, s_Needed)
		end
		AddSubWorldOfVariation(p_Change.variation, s_Needed)
		for _, l_Nested in ipairs(p_Change.variations or {}) do
			AddSubWorldOfVariation(l_Nested.variation, s_Needed)
		end

		DropOuterSubWorlds(LevelData(ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName())), s_Needed)
		local s_Name = next(s_Needed)
		if s_Name == s_Own and next(s_Needed, s_Name) == nil then
			return
		end

		local s_Object = GameObjectManager:GetGameObject(p_Change.guid)
		local s_Label = s_Object.name .. ' (' .. p_Change.guid .. ')'
		if next(s_Needed, s_Name) ~= nil then
			table.insert(s_Problems, s_Label .. ': its changes need two game modes, and the level can only load one. ' ..
				'Undo some of the changes.')
			return
		end

		-- The game mode has another entity bus than the level.
		local s_Connections = ConnectionsOf(s_Object, p_Save.levelConnections or {}, s_Placed)
		if #s_Connections > 0 then
			table.insert(s_Problems, s_Label .. ': its changes need ' .. s_Name .. ', and an object of that game mode can\'t have ' ..
				table.concat(s_Connections, ', '))
			return
		end

		p_Change.excluded = true
		p_Change.inMode = {
			op = 'add',
			label = s_Label,
			target = EbxEdits.Reference(ResourceManager:SearchForDataContainer(s_Name)),
			path = { 'objects' },
			element = {
				guid = GuidFor('object in the mode', p_Change.guid),
				source = { partition = p_Change.partition, instance = p_Change.instance },
				edits = {
					{ op = 'set', path = { 'excluded' }, value = false },
					{ op = 'set', path = { 'blueprintTransform' }, value = AssetFactory.TransformToTable(s_Object.transform) }
				}
			}
		}
	end

	if s_Map == nil then
		for _, l_Change in ipairs(s_Vanilla) do
			if not l_Change.excluded then
				PutInMode(l_Change)
			end
		end
	end

	for _, l_List in ipairs({ s_Rods, s_Vanilla }) do
		for _, l_Object in ipairs(l_List) do
			l_Object.edits = l_Object.edits and WithNetworkIds(l_Object.edits)
		end
	end

	for _, l_Change in ipairs(s_Vanilla) do
		if #l_Change.edits == 0 then
			l_Change.edits, l_Change.guid, l_Change.materials = nil, nil, nil
		end
	end

	-- The mod of a level of the game carries a bundle with the placed objects that the level does not have. Rime puts those
	-- of a new map into the bundles of the map.
	local s_IsKept = ProjectObjects:PartitionsOf(LeftOutObjects:Kept())
	local s_Records = {}
	for _, l_Record in ipairs(p_Save.dependencies or {}) do
		if not IsNull(l_Record.load) or not s_IsKept[Lower(l_Record.id)] then
			table.insert(s_Records, l_Record)
		end
	end
	local s_Dependencies = Dependencies(s_Records, s_Header.mapName, s_Problems)
	local s_ObjectBundle = nil
	local s_GameObjects = {}
	local s_PictureBundles = {}
	-- The partitions that the mod's own bundles bring. The game does not have them.
	local s_IsOwn = {}

	for _, l_Object in ipairs(ProjectObjects:ExportForProject(GameObjectManager.m_GameObjects)) do
		if l_Object.item.picture ~= nil or l_Object.item.border ~= nil then
			table.insert(s_PictureBundles, { toc = l_Object.bundle.toc, sb = l_Object.bundle.sb })
			s_IsOwn[l_Object.item.id] = true

			if not AssetCompiler:HasFile(l_Object.bundle.toc) or not AssetCompiler:HasFile(l_Object.bundle.sb) then
				table.insert(s_Problems, l_Object.item.border ~= nil and
					'The minimap picture of a border is missing on this server. Move a corner of the border to make it again.' or
					'The texture of ' .. l_Object.item.file .. ' isn\'t on this server. Choose the file again ' ..
					'under Layer Textures in the Terrain panel.')
			end
		else
			table.insert(s_GameObjects, l_Object)
		end
	end

	if s_Map == nil then
		ReadyObjects.AddAssets(s_Ready, s_GameObjects)
		s_ObjectBundle = ObjectBundle(s_GameObjects, s_Superbundle)
	end

	if s_ObjectBundle ~= nil then
		for _, l_List in ipairs({ 'superBundles', 'after', 'registries' }) do
			table.insert(s_Dependencies[l_List], s_ObjectBundle.name)
		end
	end

	local s_Shaders = Shaders(p_Save.shaders or {}, s_Problems)
	local s_Data = {
		terrainBundle = s_Terrain and s_Superbundle .. '_terrain',
		shaderBundle = #s_Shaders > 0 and s_Superbundle .. '_shaders' or nil,
		objects = s_Rods,
		blueprints = s_Blueprints,
		vanilla = s_Vanilla,
		dependencies = s_Dependencies,
		edits = {}
	}
	PrivateSurfaceRecords(p_Save.shaders or {}, s_Data.edits, s_Problems)
	BlueprintRecords(p_Save.blueprintRecords or {}, s_Data.edits)

	-- Without the gameplay edits below: they refer to weapons and gadgets, which load from bundles of their own.
	local s_ObjectEdits = { s_Data.edits }
	for _, l_List in ipairs({ s_Rods, s_Vanilla }) do
		for _, l_Object in ipairs(l_List) do
			table.insert(s_ObjectEdits, l_Object.edits)
		end
	end
	local s_Referred = ReferredPartitions(s_ObjectEdits, s_AssetGuids)

	local s_Images = AddGameplay(p_Save.gameplayEdits or {}, s_Data, s_Problems)
	s_Data.menuBundle = #s_Images > 0 and s_Superbundle .. '_menu' or nil
	LevelConnections(p_Save.levelConnections or {}, s_Placed, s_Data.edits, s_Problems)
	table.insert(s_Problems, LevelLinks:Problem())
	FinishEdits(p_Save.gameplayEdits or {}, s_Data)

	local s_Bundles = StagedBundles:ForBuild(p_Save, { s_Data.edits, s_Data.impacts, s_Data.seatPoses, s_Rods, s_Vanilla, s_Partitions },
		s_Problems)
	for l_Index, l_Bundle in ipairs(s_Bundles) do
		s_IsOwn[l_Bundle.partition] = true

		-- A model of a vehicle refers to what only the vehicle's game mode has.
		if not StagedBundles.IsBesideObject(l_Bundle.name) then
			local s_Needed = {}
			AddSubWorld(l_Bundle.partition, s_Needed)
			if IsInMode(s_Needed) then
				table.insert(s_ModeBundles, l_Index - 1)
			end
		end
	end
	table.move(s_PictureBundles, 1, #s_PictureBundles, #s_Bundles + 1, s_Bundles)

	local s_Water = LevelWater.InSave(p_Save)

	if s_Water ~= nil then
		local s_WaterBundles = LevelWater.BundlesOf(s_Water)

		if s_Water.shown == nil or #s_WaterBundles ~= #s_Water.bundles then
			table.insert(s_Problems, 'The water isn\'t ready yet. Wait until the level shows it, then build again.')
		end

		table.move(s_WaterBundles, 1, #s_WaterBundles, #s_Bundles + 1, s_Bundles)
		s_Data.water = { name = s_Water.shown, hidesLevel = not s_Water.state.level }
	end

	if #s_ModeReady > 0 then
		AddSubWorldsOfMode(LevelData(ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName())), s_Header.gameModeName,
			s_SubWorlds)

		if next(s_SubWorlds) == nil then
			table.insert(s_Problems, 'Ready-made objects of one game mode can\'t be built in this mode of the map yet.')
		end
	end

	if next(s_SubWorlds) ~= nil then
		DropOuterSubWorlds(LevelData(ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName())), s_SubWorlds)
	end
	local s_SubWorldNames = {}
	for l_Name, _ in pairs(s_SubWorlds) do
		table.insert(s_SubWorldNames, l_Name)
	end
	table.sort(s_SubWorldNames)
	if #s_SubWorldNames > 1 then
		table.insert(s_Problems, 'Your objects come from ' .. table.concat(s_SubWorldNames, ' and ') ..
			', and a level can only load one of them. Remove the objects of the others.')
	end

	-- The game mode has another entity bus than the level.
	local s_Connected = ConnectedObjects(p_Save.levelConnections or {}, s_PlacedInMode)
	if #s_Connected > 0 then
		table.insert(s_Problems, 'connections of the level can\'t reach ' .. table.concat(s_Connected, ', ') ..
			', which can only load with ' .. s_SubWorldNames[1])
	end

	-- A project that only changes level objects, gameplay or connections has no bundle: no Rime job and no
	-- superbundle in mod.json.
	local s_HasContent = #s_Ready > 0 or #s_Partitions > 0 or #s_Rods > 0 or s_Terrain ~= nil or #s_Images > 0 or #s_Bundles > 0 or
		#s_Shaders > 0
	local s_ProjectBundle = s_Superbundle

	if not s_HasContent then
		s_Superbundle = nil
	end

	s_Data.superbundle = s_Superbundle
	s_Data.bundle = s_Superbundle
	if #s_SubWorldNames > 0 then
		s_Data.subWorld = { name = s_SubWorldNames[1], bundle = s_Superbundle .. '_mode', blueprints = s_ModeBlueprints }
	end

	local s_LevelParts = LevelParts(p_Save, s_Data, s_Ready, s_Partitions, s_Terrain ~= nil)
	if #s_LevelParts > 0 then
		s_Data.map = s_Header.mapName
		s_Data.mode = s_Header.gameModeName
	elseif #s_Rules > 0 then
		s_Data.map = s_Header.mapName
	end

	if s_Map == nil and #s_Ready == 0 and #s_Rules == 0 and #s_Problems == 0 and #s_Partitions == 0 and #s_Rods == 0 and #s_Vanilla == 0 and
		#s_Shaders == 0 and #s_Data.edits == 0 and #s_Data.loadouts == 0 and #s_Data.scopeLenses == 0 and
		s_Terrain == nil and s_Water == nil then
		table.insert(s_Problems, 'There is nothing to build yet. Place or change something first.')
	end
	if #s_Problems > 0 then
		table.insert(s_Problems, s_LeftOut)
		return nil, s_Problems
	end

	-- Rime puts the placed objects and all that they need into the map's bundles. The changes of the map's own objects and
	-- the edits of placed objects stay in the mod, as on a map of the game.
	local s_Level = nil
	local s_Levels = nil
	if s_Map ~= nil then
		s_Level = MapProject:Request(s_Map, s_Map.level)
		local s_Assets = {}

		for _, l_Guid in ipairs(s_Referred) do
			if not s_IsOwn[l_Guid] then
				table.insert(s_Assets, l_Guid)
			end
		end

		-- Rime finds the placed objects itself, but not the textures that only an edited surface names, and not what a new
		-- vehicle was made from.
		for _, l_Object in ipairs(s_GameObjects) do
			table.insert(s_Assets, l_Object.item.variation or l_Object.item.id)
		end

		s_Level.assets = #s_Assets > 0 and s_Assets or nil

		s_Data.map = s_Map.level
		s_Data.superbundle = 'Chunks/' .. s_Map.level
		s_Data.menuBundle = s_Data.menuBundle and 'Chunks/' .. s_Map.level .. '_menu'
		s_Data.shaderBundle = s_Data.shaderBundle and 'Chunks/' .. s_Map.level .. '_shaders'
		s_Data.level = { name = 'Levels/' .. s_Map.level .. '/' .. s_Map.level, title = s_Map.title, modes = s_Map.modes }

		local s_Modes = {}

		for _, l_Mode in ipairs(s_Map.modes) do
			table.insert(s_Modes, { Name = l_Mode, Title = GameModes[l_Mode].DisplayName })
		end

		s_Levels = { { Name = s_Data.level.name, Title = s_Data.level.title, Modes = s_Modes } }

		-- What ProjectLevel would add to a level of the game.
		for _, l_Field in ipairs({ 'mode', 'blueprints', 'dependencies', 'bundle', 'terrainBundle' }) do
			s_Data[l_Field] = nil
		end
	end

	local s_Where = s_Level ~= nil and 'To run the map on a server: mapList.add ' .. s_Map.level .. ' ' .. s_Map.modes[1] .. ' 1'
		or WhereItWorks(s_Header, s_LevelParts, p_Save.gameplayEdits or {}, s_Data, s_Rules)

	-- An empty list would be an empty object in the request.
	local function Filled(p_List)
		return #p_List > 0 and p_List or nil
	end

	-- For AddModes.
	local s_Modes = nil
	if s_Map ~= nil then
		s_Modes = MapProject.ModeRequest(s_Map, s_Map.level, s_Placements, s_Ready,
			EbxEdits.Reference(ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName())))
	else
		local s_Component = MinimapData.Component()
		local s_Frame = s_Component and MinimapData.Frame(s_Component)
		s_Modes = {
			level = SharedUtils:GetLevelName(), mode = s_Header.gameModeName, rules = s_Rules, placements = s_Placements,
			modePlacements = s_ModePlacements, levelObjects = s_LevelReady, objects = s_ModeReady, name = s_ProjectBundle,
			center = s_Frame and { s_Frame.x, s_Frame.z }, size = s_Frame and s_Frame.size
		}
	end

	local s_PartitionNames = {}
	for l_Index, l_Partition in ipairs(s_Partitions) do
		s_PartitionNames[l_Index] = l_Partition.Name
	end

	return {
		name = 'MapEditor ' .. tostring(s_Header.projectName),
		superbundle = s_Superbundle,
		partitions = s_Partitions,
		bundles = #s_Bundles > 0 and s_Bundles or nil,
		objects = s_ObjectBundle,
		level = s_Level,
		levels = s_Levels,
		subBundles = s_Data.subWorld and { {
			name = 'win32/' .. s_Data.subWorld.bundle, partitions = Filled(s_ModePartitions), bundles = Filled(s_ModeBundles)
		} },
		modes = s_Modes,
		terrain = s_Terrain,
		images = #s_Images > 0 and s_Images or nil,
		shaders = #s_Shaders > 0 and s_Shaders or nil,
		data = s_Data,
		where = s_LeftOut and s_LeftOut .. '\n' .. s_Where or s_Where,
		report = {
			project = s_Header.projectName, saveTimeStamp = s_Header.timeStamp, map = s_Header.mapName, mode = s_Header.gameModeName,
			superbundle = s_Superbundle, partitions = s_PartitionNames, placedObjects = #s_Rods,
			levelObjectChanges = #s_Vanilla, blueprints = #s_Partitions, editedObjects = s_Edited,
			dependencies = #(p_Save.dependencies or {}), shaders = #s_Shaders, edits = #s_Data.edits,
			terrainStrokes = s_Terrain and #p_Save.terrainEdits or 0
		}
	}
end

---Runs a function of ModeBuild. Rime reads the partitions of the game for it while the server goes on.
---@param p_Function fun(p_Game: GamePartitions)
---@param p_Done function (problem, ...) problem is nil, or why the build cannot go on. The others are the results of p_Function.
function BuildLevel.ReadModes(p_Function, p_Done)
	GamePartitions.Run(function()
		return p_Function(GamePartitions.New())
	end, function(p_Names, p_Answer)
		CompilerJobs:ReadPartitions(p_Names, p_Answer)
	end, function(p_Error, ...)
		if type(p_Error) == 'string' then
			print('Could not make the game modes: ' .. p_Error)
			p_Error = { problem = 'Couldn\'t prepare the project. Check the server log.' }
		end

		p_Done(p_Error and p_Error.problem, ...)
	end)
end

---Lists partitions for the registry of the level or game mode.
local function AddBlueprints(p_Data, p_Partitions)
	for _, l_Partition in ipairs(p_Partitions) do
		table.insert(p_Data.blueprints, Ref(l_Partition.PartitionGuid, l_Partition.PrimaryInstanceGuid))
	end
end

---Completes a build of Prepare with the placed objects, and with a new map and its game modes, or the ready-made objects of a map of
---the game and what they change in the game's own data.
---@param p_EditorMap string the name of the level in the editor
---@param p_Done function (problem, test) problem is nil, or why the build cannot go on. test is the request that makes a new map for
---Test Build.
function BuildLevel.AddModes(p_Build, p_EditorMap, p_Done)
	local s_Request = p_Build.modes
	p_Build.modes = nil

	if s_Request == nil then
		p_Done()
		return
	end

	BuildLevel.ReadModes(function(p_Game)
		local s_Made = ModeBuild.Make(p_Game, s_Request)

		if p_Build.level == nil then
			return s_Made
		end

		s_Request.level = p_EditorMap

		return s_Made, ModeBuild.Make(p_Game, s_Request)
	end, function(p_Problem, p_Made, p_Test)
		if p_Problem ~= nil then
			p_Done(p_Problem)
			return
		end

		p_Build.data.rules = next(p_Made.rules) and p_Made.rules

		if p_Test ~= nil then
			local s_Test = BuildTest.UseEditorMap(p_Build, p_EditorMap)
			ModeBuild.Add(p_Build, p_Made)
			ModeBuild.Add(s_Test, p_Test)
			p_Done(nil, s_Test)
			return
		end

		ModeBuild.Add(p_Build, p_Made)

		AddBlueprints(p_Build.data, p_Made.level.prefabs)
		AddBlueprints(p_Build.data.subWorld, p_Made.mode.prefabs)

		-- A project can have a superbundle only for the pictures of borders.
		if p_Build.borders ~= nil then
			p_Build.superbundle = s_Request.name
			p_Build.report.superbundle = s_Request.name
			p_Build.data.superbundle = s_Request.name
			p_Build.data.bundle = s_Request.name
		end

		p_Done()
	end)
end

return BuildLevel
