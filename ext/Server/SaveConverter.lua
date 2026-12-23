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

---The prefab definitions a member map converts in, as PrefabManager reads them.
function SaveConverter.Prefab(p_Data, p_Name)
	for l_Index, l_Member in ipairs(type(p_Data) == 'table' and p_Data.members or {}) do
		l_Member.overrides = SaveConverter.Overrides(l_Member.overrides, tostring(p_Name) .. ' member ' .. tostring(l_Index))
	end

	return p_Data
end

---Converts the sections of an old save in place.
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

	for _, l_Prefab in ipairs(p_ProjectSave.prefabs or {}) do
		SaveConverter.Prefab(l_Prefab.data, l_Prefab.name)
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

	return p_ProjectSave
end

return SaveConverter
