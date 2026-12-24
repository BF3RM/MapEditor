---Converts a project saved before EbxEdits records (save version below 0.2.0) when it is read. Object and prefab
---member overrides, the blueprint layer and vehicle part edits were override chains: they become records. The rows of
---the old record tables (project_gameplay_edits, project_level_connections, project_vehicle_parts,
---project_blueprint_layer) join the save under the export keys. The next save writes project_edits, and the save of a
---header deletes the old rows (DataBaseManager.m_Project_Tables).
---
---An override chain: { field = 'object', value = { field = 'components', value = { field = '3', guid = G,
---value = { field = 'radius', type = 'Float32', value = 5, oldValue = 2 } } } }, or an array op leaf
---{ field = 'components', op = 'add', typeName, key, fields = { name = { type, value, ref? } } } /
---{ field = 'components', op = 'remove', guid }.
---
---A save below 0.3.0 can also hold uses of the first prefabs: each object of a use is a root object with the tag prefab =
---{ name, instanceId, member, version }. The prefabs become assets, and the uses placed assets.
local SaveConverter = {}

local EbxEdits = require '__shared/EbxEdits'

local m_Logger = Logger('SaveConverter', true)

local function Reference(p_Value)
	if type(p_Value) ~= 'table' then
		return p_Value
	end

	return { partition = p_Value.partitionGuid, instance = p_Value.instanceGuid }
end

local function IsArrayOp(p_Node)
	return p_Node.op == 'add' or p_Node.op == 'remove'
end

local function IsChain(p_Value)
	return type(p_Value) == 'table' and p_Value.field ~= nil and p_Value.path == nil
end

---A new component's entity is built in the realm Config names for its type, as the WebUI sets it on an add today.
local function AddRecord(p_Steps, p_Node)
	local s_TypeName = tostring(p_Node.typeName)
	local s_Fields = {}

	for l_Name, l_Leaf in pairs(p_Node.fields or {}) do
		local s_Name, s_Leaf = l_Name, l_Leaf

		-- A struct field is a chain to its leaf, as sourceEvent = { field = 'id', type = 'Int32', value = N }.
		while type(s_Leaf.value) == 'table' and s_Leaf.value.field ~= nil do
			s_Leaf = s_Leaf.value
			s_Name = s_Name .. '.' .. s_Leaf.field
		end

		s_Fields[s_Name] = { value = s_Leaf.ref and Reference(s_Leaf.value) or s_Leaf.value, ref = s_Leaf.ref or nil }
	end

	local s_Constructor = _G[s_TypeName]

	if s_Fields.realm == nil and s_Constructor ~= nil and EbxEdits.IsA(s_Constructor.typeInfo, 'GameObjectData') then
		local s_Defaults = ME_CONFIG.COMPONENT_ADD_DEFAULT_REALM or {}
		s_Fields.realm = { value = s_Defaults[s_TypeName] or s_Defaults['*'] or Realm.Realm_ClientAndServer }
	end

	return { op = 'add', path = p_Steps, element = { type = s_TypeName, guid = tostring(p_Node.key):upper(), fields = s_Fields } }
end

---@return table|nil record, string|nil why
local function ChainRecord(p_Chain)
	local s_Steps = {}
	local s_Node = p_Chain

	for _ = 1, 64 do
		if type(s_Node) ~= 'table' or s_Node.field == nil then
			return nil, 'malformed override chain'
		end

		if IsArrayOp(s_Node) then
			table.insert(s_Steps, tostring(s_Node.field))

			if s_Node.revert == true then
				return nil, 'a revert node was saved'
			end

			if s_Node.op == 'add' then
				return AddRecord(s_Steps, s_Node)
			end

			return { op = 'remove', path = s_Steps, key = tostring(s_Node.guid):upper() }
		end

		local s_Index = tonumber(s_Node.field)
		local s_IsLeaf = isPrintable(s_Node.type) or s_Node.ref == true or type(s_Node.value) ~= 'table'

		if s_Index ~= nil and not s_IsLeaf then
			table.insert(s_Steps, s_Node.guid ~= nil and { guid = tostring(s_Node.guid):upper() } or s_Index)
		else
			table.insert(s_Steps, s_Index or s_Node.field)
		end

		if s_IsLeaf then
			local s_Ref = s_Node.ref == true

			return { op = 'set', path = s_Steps, type = s_Node.type, ref = s_Ref or nil,
				value = s_Ref and Reference(s_Node.value) or s_Node.value,
				stock = s_Ref and Reference(s_Node.oldValue) or s_Node.oldValue }
		end

		s_Node = s_Node.value
	end

	return nil, 'override chain deeper than 64'
end

---An override map (id or override path -> record or chain) as records keyed by id. A map of records comes back as it
---is, so this is safe on data already converted.
---@param p_Label string what owns the map, for messages
function SaveConverter.Overrides(p_Overrides, p_Label)
	if type(p_Overrides) ~= 'table' then
		return p_Overrides
	end

	local s_Out = {}

	for l_Key, l_Value in pairs(p_Overrides) do
		if IsChain(l_Value) then
			local s_Record, s_Why = ChainRecord(l_Value)

			if s_Record == nil then
				m_Logger:Warning(tostring(p_Label) .. ': override ' .. tostring(l_Key) .. ' is dropped: ' .. tostring(s_Why))
			else
				s_Out[EbxEdits.Id(s_Record)] = s_Record
			end
		else
			s_Out[l_Key] = l_Value
		end
	end

	return s_Out
end

---Old blueprint layer rows { blueprintGuid, name, overrides = chains } as shared records. The target's partition is
---known only when the blueprint is loaded: a record with the instance alone is found by guid.
local function LayerRecords(p_Layer)
	local s_Out = {}

	for _, l_Entry in ipairs(p_Layer) do
		local s_Target = { instance = tostring(l_Entry.blueprintGuid):upper() }
		local s_Blueprint = EbxEdits.ToGuid(s_Target.instance) and ResourceManager:SearchForInstanceByGuid(EbxEdits.ToGuid(s_Target.instance))

		if s_Blueprint ~= nil then
			s_Target.partition = tostring(s_Blueprint.partitionGuid)
		end

		for _, l_Record in ipairs(EbxEdits.Ordered(SaveConverter.Overrides(l_Entry.overrides, l_Entry.name))) do
			l_Record.target = s_Target
			table.insert(s_Out, l_Record)
		end
	end

	return s_Out
end

local function PartEdits(p_Edits, p_Label)
	local s_Out = {}

	for l_Index, l_Edit in ipairs(p_Edits or {}) do
		if IsChain(l_Edit) then
			local s_Record, s_Why = ChainRecord(l_Edit)

			if s_Record == nil then
				m_Logger:Warning(p_Label .. ': edit ' .. tostring(l_Index) .. ' is dropped: ' .. tostring(s_Why))
			else
				table.insert(s_Out, s_Record)
			end
		else
			table.insert(s_Out, l_Edit)
		end
	end

	return s_Out
end

---A value as a text that is the same after a save and a load.
local function TextOf(p_Value)
	if type(p_Value) == 'number' then
		return (string.format('%.2f', p_Value):gsub('^%-(0%.00)$', '%1'))
	elseif type(p_Value) ~= 'table' then
		return tostring(p_Value)
	end

	local s_Out = {}

	for l_Key, l_Value in pairs(p_Value) do
		table.insert(s_Out, tostring(l_Key) .. '=' .. TextOf(l_Value))
	end

	table.sort(s_Out)

	return '{' .. table.concat(s_Out, ',') .. '}'
end

---@return boolean whether every member can become a member of an asset
function SaveConverter.IsPrefab(p_Prefab)
	if type(p_Prefab.name) ~= 'string' or type(p_Prefab.data) ~= 'table' or type(p_Prefab.data.members) ~= 'table' then
		return false
	end

	for _, l_Member in ipairs(p_Prefab.data.members) do
		if l_Member.member == nil or type(l_Member.blueprintCtrRef) ~= 'table' or type(l_Member.localTransform) ~= 'table' then
			return false
		end
	end

	return true
end

---The name of the asset that a blueprint reference is for, or nil.
local function AssetNameIn(p_Reference)
	local s_Name = tostring(p_Reference.name)

	return s_Name:sub(1, #ASSET_NAME_PREFIX) == ASSET_NAME_PREFIX and s_Name:sub(#ASSET_NAME_PREFIX + 1) or nil
end

---The asset that a prefab becomes. The same prefab gets the same asset in every project that uses it: its history starts
---with a guid that is made from the name and the members. Another asset can have the name already.
---@param p_Prefab table { name, version, data = { members } }
---@param p_Assets table<string, table> recipes by name that are not in the library yet
---@return table recipe
function SaveConverter.RecipeOfPrefab(p_Prefab, p_Assets)
	local s_Id = EbxEdits.DeriveGuid('mapeditor-prefab/' .. p_Prefab.name .. '/' .. TextOf(p_Prefab.data.members)):upper()
	local s_ValidName = p_Prefab.name:gsub('[^%w _%-%.]', '_'):sub(1, 60)
	local s_Name = s_ValidName
	local s_Number = 1

	local function IsOther(p_Recipe)
		return p_Recipe ~= nil and (p_Recipe.history or {})[1] ~= s_Id
	end

	while IsOther(AssetFactory:GetRecipe(s_Name)) or IsOther(p_Assets[s_Name]) do
		s_Number = s_Number + 1
		s_Name = s_ValidName .. ' ' .. s_Number
	end

	local s_Members = {}

	for l_Index, l_Member in ipairs(p_Prefab.data.members) do
		local s_Blueprint = l_Member.blueprintCtrRef
		local s_Overrides = SaveConverter.Overrides(l_Member.overrides or {}, p_Prefab.name .. ' member ' .. tostring(l_Index))
		local s_Asset = AssetNameIn(s_Blueprint)

		if AssetFactory:AssetNameOf(s_Blueprint.instanceGuid) ~= nil then
			s_Overrides = AssetFactory:CurrentRecords(s_Overrides, s_Blueprint.instanceGuid)
		end

		table.insert(s_Members, {
			key = EbxEdits.DeriveGuid('mapeditor-prefab/' .. p_Prefab.name .. '/' .. tostring(l_Member.member)):upper(),
			typeName = 'ReferenceObjectData',
			label = l_Member.name,
			blueprint = s_Asset and { asset = s_Asset } or s_Blueprint,
			transform = l_Member.localTransform,
			variation = l_Member.variation or 0,
			isEnabled = l_Member.isEnabled ~= false,
			overrides = s_Overrides
		})
	end

	return {
		name = s_Name,
		version = p_Prefab.version or 1,
		guid = EbxEdits.DeriveGuid(s_Id .. '/v' .. tostring(p_Prefab.version)):upper(),
		members = s_Members,
		connections = {},
		history = { s_Id }
	}
end

---The guids in the wires of the level, which name a placed object by its guid.
local function GuidsInWires(p_ProjectSave)
	local s_Guids = {}

	local function Collect(p_Value)
		if type(p_Value) == 'table' then
			for _, l_Value in pairs(p_Value) do
				Collect(l_Value)
			end
		elseif type(p_Value) == 'string' then
			s_Guids[p_Value:upper()] = true
		end
	end

	Collect(p_ProjectSave.levelConnections)

	return s_Guids
end

---The entries of one use as a placed asset at the place of the use, with all of its parts. The load drops the parts that are
---like the asset (AssetParts:Update).
---@param p_Entries table<integer, table> the entries of the objects by the number of the member
---@param p_Below table<string, table[]> the entries of the objects below an object, by its guid
local function PlacedAsset(p_Guid, p_Prefab, p_Recipe, p_Entries, p_Below)
	local s_Reference = AssetParts.ReferenceTo(p_Recipe)
	local s_Place = nil
	local s_TimeStamp = nil
	local s_Parts = {}

	for _, l_Member in ipairs(p_Prefab.data.members) do
		local s_Entry = p_Entries[l_Member.member]

		if s_Entry ~= nil and s_Place == nil then
			local s_Local = AssetFactory.TableToTransform(l_Member.localTransform)
			s_Place = ToWorld(ToLocal(LinearTransform(), s_Local), AssetParts.AsTransform(s_Entry.transform))
			s_TimeStamp = s_Entry.timeStamp
		end
	end

	for l_Index, l_Member in ipairs(p_Prefab.data.members) do
		local s_Entry = p_Entries[l_Member.member] or {
			name = l_Member.name,
			blueprintCtrRef = l_Member.blueprintCtrRef,
			transform = ToWorld(AssetFactory.TableToTransform(l_Member.localTransform), s_Place),
			origin = GameObjectOriginType.Custom,
			timeStamp = s_TimeStamp,
			isDeleted = true
		}

		-- The objects below it get the guids that go with its new one.
		s_Entry.parts = s_Entry.guid and p_Below[s_Entry.guid:upper()]
		AssetParts:Renew(s_Entry, AssetParts:PartGuid(p_Guid, p_Recipe.name, p_Recipe.members[l_Index].key))
		s_Entry.parts = nil
		s_Entry.originalRef = nil
		s_Entry.parentData = {
			guid = p_Guid,
			typeName = s_Reference.typeName,
			primaryInstanceGuid = s_Reference.instanceGuid,
			partitionGuid = s_Reference.partitionGuid
		}
		table.insert(s_Parts, s_Entry)
	end

	return {
		guid = p_Guid,
		name = s_Reference.name,
		blueprintCtrRef = s_Reference,
		transform = s_Place,
		origin = GameObjectOriginType.Custom,
		timeStamp = s_TimeStamp
	}, s_Parts
end

---Takes the tags out of the save.
---@return table[] tagged the objects that can be members of a use: { entry, tag }
---@return integer count of all objects with a tag
local function TakeTags(p_Data)
	local s_Tagged = {}
	local s_Count = 0

	for _, l_Entry in ipairs(p_Data) do
		local s_Tag = l_Entry.prefab
		l_Entry.prefab = nil

		if type(s_Tag) == 'table' and not l_Entry.isDeleted then
			s_Count = s_Count + 1

			if s_Tag.name ~= nil and s_Tag.instanceId ~= nil and l_Entry.origin == GameObjectOriginType.Custom and
				l_Entry.placement == nil and l_Entry.parentData == nil then
				table.insert(s_Tagged, { entry = l_Entry, tag = s_Tag })
			end
		end
	end

	return s_Tagged, s_Count
end

local function MemberOf(p_Prefab, p_Number)
	for _, l_Member in ipairs(p_Prefab.data.members) do
		if l_Member.member == p_Number then
			return l_Member
		end
	end

	return nil
end

local function IsSameBlueprint(p_A, p_B)
	local s_Asset = AssetNameIn(p_A)

	return s_Asset ~= nil and s_Asset == AssetNameIn(p_B) or
		tostring(p_A.instanceGuid):upper() == tostring(p_B.instanceGuid):upper()
end

---Makes the prefabs of a save assets, and their uses placed assets. An object of the level and an object that a wire of the
---level ends at stay as they are, and the use does not have that part. A prefab that was saved again under its name can
---have other objects under the same numbers. All objects of a use that shows this stay as they are.
---@return string|nil note what happened to them, for the author
function SaveConverter.Prefabs(p_ProjectSave)
	local s_Prefabs = {}

	for _, l_Prefab in ipairs(p_ProjectSave.prefabs or {}) do
		if SaveConverter.IsPrefab(l_Prefab) then
			s_Prefabs[l_Prefab.name] = l_Prefab
		else
			m_Logger:Warning('Prefab ' .. tostring(l_Prefab.name) .. ' of the save has unreadable data')
		end
	end

	p_ProjectSave.prefabs = nil

	local s_Tagged, s_ObjectsLeft = TakeTags(p_ProjectSave.data)

	if s_ObjectsLeft == 0 then
		return nil
	end

	local s_Assets = {}

	for _, l_Asset in ipairs(p_ProjectSave.assets or {}) do
		s_Assets[l_Asset.name] = l_Asset.recipe
	end

	local s_IsInWires = GuidsInWires(p_ProjectSave)
	local s_ByGuid = {}
	local s_Below = {}

	for _, l_Entry in ipairs(p_ProjectSave.data) do
		s_ByGuid[l_Entry.guid:upper()] = l_Entry
	end

	for _, l_Entry in ipairs(p_ProjectSave.data) do
		local s_Above = l_Entry.parentData

		while s_Above ~= nil and s_Above.guid ~= nil do
			local s_Guid = s_Above.guid:upper()

			s_Below[s_Guid] = s_Below[s_Guid] or {}
			table.insert(s_Below[s_Guid], l_Entry)
			s_IsInWires[s_Guid] = s_IsInWires[s_Guid] or s_IsInWires[l_Entry.guid:upper()]
			s_Above = s_ByGuid[s_Guid] and s_ByGuid[s_Guid].parentData
		end
	end

	local s_IsOther = {}

	for _, l_Tagged in ipairs(s_Tagged) do
		local s_Tag = l_Tagged.tag

		if s_Prefabs[s_Tag.name] == nil then
			s_Prefabs[s_Tag.name] = AssetManager:OldPrefab(s_Tag.name) or false
		end

		l_Tagged.member = s_Prefabs[s_Tag.name] and MemberOf(s_Prefabs[s_Tag.name], s_Tag.member)

		if l_Tagged.member and not IsSameBlueprint(l_Tagged.entry.blueprintCtrRef, l_Tagged.member.blueprintCtrRef) then
			s_IsOther[s_Tag.instanceId] = true
		end
	end

	local s_Recipes = {}
	local s_Uses = {}
	local s_UseOf = {}
	local s_UseCount = 0
	local s_NewNames = {}

	for _, l_Tagged in ipairs(s_Tagged) do
		local s_Entry, s_Tag = l_Tagged.entry, l_Tagged.tag
		local s_Name = s_Tag.name
		local s_Use = s_Uses[s_Tag.instanceId] or { guid = tostring(s_Tag.instanceId):upper(), name = s_Name, entries = {} }

		if l_Tagged.member and not s_IsOther[s_Tag.instanceId] and s_Use.name == s_Name and
			s_Use.entries[s_Tag.member] == nil and not s_IsInWires[s_Entry.guid:upper()] then
			s_UseCount = s_UseCount + (s_Uses[s_Tag.instanceId] == nil and 1 or 0)
			s_ObjectsLeft = s_ObjectsLeft - 1
			s_Uses[s_Tag.instanceId] = s_Use
			s_Use.entries[s_Tag.member] = s_Entry
			s_UseOf[s_Entry] = s_Use

			if s_Recipes[s_Name] == nil then
				local s_Recipe = SaveConverter.RecipeOfPrefab(s_Prefabs[s_Name], s_Assets)
				s_Recipes[s_Name] = s_Recipe
				s_Assets[s_Recipe.name] = s_Recipe
				p_ProjectSave.assets = p_ProjectSave.assets or {}
				table.insert(p_ProjectSave.assets, { name = s_Recipe.name, recipe = s_Recipe })

				if s_Recipe.name ~= s_Name then
					table.insert(s_NewNames, s_Name .. ' is now ' .. s_Recipe.name)
				end
			end
		end
	end

	local s_Data = {}

	for _, l_Entry in ipairs(p_ProjectSave.data) do
		local s_Use = s_UseOf[l_Entry]

		if s_Use == nil then
			table.insert(s_Data, l_Entry)
		elseif not s_Use.isDone then
			local s_Placed, s_Parts = PlacedAsset(s_Use.guid, s_Prefabs[s_Use.name], s_Recipes[s_Use.name], s_Use.entries,
				s_Below)
			table.insert(s_Data, s_Placed)

			for _, l_Part in ipairs(s_Parts) do
				table.insert(s_Data, l_Part)
			end

			s_Use.isDone = true
		end
	end

	p_ProjectSave.data = s_Data

	local s_Note = 'Placed prefabs of an older release that were converted: ' .. s_UseCount .. '.'

	if s_ObjectsLeft > 0 then
		s_Note = s_Note .. ' Objects that are not part of a prefab any more: ' .. s_ObjectsLeft .. '.'
	end

	if #s_NewNames > 0 then
		s_Note = s_Note .. ' New names: ' .. table.concat(s_NewNames, ', ') .. '.'
	end

	m_Logger:Write(s_Note)

	return s_Note
end

---What a save has that this release does not read, for the author.
---@return string|nil note
function SaveConverter.LostSettings(p_ProjectSave)
	local s_Notes = {}
	local s_Count = 0

	for _, l_Entry in ipairs(p_ProjectSave.data or {}) do
		s_Count = s_Count + (l_Entry.isSelectable == false and 1 or 0)
	end

	if s_Count > 0 then
		table.insert(s_Notes, 'Objects that can be selected again: ' .. s_Count .. '.')
	end

	local s_Manifest = p_ProjectSave.header.bundleManifest

	if type(s_Manifest) == 'table' and next(s_Manifest) ~= nil then
		local s_Packs = {}

		for _, l_Pack in ipairs(type(s_Manifest.packs) == 'table' and s_Manifest.packs or {}) do
			table.insert(s_Packs, tostring(l_Pack))
		end

		table.insert(s_Notes, 'The content that this project loaded was not taken over' ..
			(#s_Packs > 0 and ' (packs: ' .. table.concat(s_Packs, ', ') .. ')' or '') .. '. Add what it needs as dependencies.')
	end

	if #s_Notes == 0 then
		return nil
	end

	local s_Note = table.concat(s_Notes, ' ')
	m_Logger:Warning(s_Note)

	return s_Note
end

---Converts the sections of a save below 0.2.0 in place.
function SaveConverter.Upgrade(p_ProjectSave)
	for _, l_Entry in ipairs(p_ProjectSave.data or {}) do
		l_Entry.overrides = SaveConverter.Overrides(l_Entry.overrides, l_Entry.name)
	end

	if type(p_ProjectSave.blueprintLayer) == 'table' then
		local s_Records = p_ProjectSave.blueprintRecords or {}

		for _, l_Record in ipairs(LayerRecords(p_ProjectSave.blueprintLayer)) do
			table.insert(s_Records, l_Record)
		end

		p_ProjectSave.blueprintRecords = s_Records
		p_ProjectSave.blueprintLayer = nil
	end

	for _, l_Row in ipairs(p_ProjectSave.vehicleParts or {}) do
		for _, l_Part in ipairs(type(l_Row.data) == 'table' and l_Row.data.parts or {}) do
			l_Part.edits = PartEdits(l_Part.edits, 'vehicle part ' .. tostring(l_Part.label or l_Part.key))
		end
	end

	return p_ProjectSave
end

local function Rows(p_Query, p_HeaderId)
	local s_Out = {}

	for _, l_Row in ipairs(SQL:Query(p_Query, p_HeaderId) or {}) do
		local s_Ok, s_Data = pcall(function() return json.decode(l_Row.data) end)

		if s_Ok and type(s_Data) == 'table' then
			table.insert(s_Out, { row = l_Row, data = s_Data })
		else
			m_Logger:Error('A row of an old project table does not decode: ' .. p_Query)
		end
	end

	return s_Out
end

---Adds the rows the old record tables hold for p_HeaderId to the save, in the shape of its export keys. A table that
---does not exist answers no rows.
function SaveConverter.ReadOldTables(p_ProjectSave, p_HeaderId)
	local s_Sections = {
		gameplayEdits = 'SELECT data FROM project_gameplay_edits WHERE header_id = ? ORDER BY ordinal',
		levelConnections = 'SELECT data FROM project_level_connections WHERE header_id = ? ORDER BY ordinal',
	}

	for l_Key, l_Query in pairs(s_Sections) do
		for _, l_Row in ipairs(Rows(l_Query, p_HeaderId)) do
			p_ProjectSave[l_Key] = p_ProjectSave[l_Key] or {}
			table.insert(p_ProjectSave[l_Key], l_Row.data)
		end
	end

	for _, l_Row in ipairs(Rows('SELECT blueprint_guid, blueprint_name, data FROM project_vehicle_parts WHERE header_id = ? ' ..
		'ORDER BY id', p_HeaderId)) do
		p_ProjectSave.vehicleParts = p_ProjectSave.vehicleParts or {}
		table.insert(p_ProjectSave.vehicleParts, { blueprintGuid = l_Row.row.blueprint_guid, name = l_Row.row.blueprint_name,
			data = l_Row.data })
	end

	for _, l_Row in ipairs(Rows('SELECT blueprint_guid, blueprint_name, layer_json AS data FROM project_blueprint_layer ' ..
		'WHERE project_header_id = ? ORDER BY id', p_HeaderId)) do
		p_ProjectSave.blueprintLayer = p_ProjectSave.blueprintLayer or {}
		table.insert(p_ProjectSave.blueprintLayer, { blueprintGuid = l_Row.row.blueprint_guid, name = l_Row.row.blueprint_name,
			overrides = l_Row.data })
	end

	for _, l_Row in ipairs(Rows('SELECT manifest_json AS data FROM project_bundle_manifest WHERE project_header_id = ?',
		p_HeaderId)) do
		p_ProjectSave.header.bundleManifest = l_Row.data
	end

	return p_ProjectSave
end

return SaveConverter
