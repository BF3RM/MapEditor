---@class GraphObjects
---What the graph editor needs to add an object: its default values, and what the level has for a type that needs a value first.
GraphObjects = class 'GraphObjects'

local EbxEdits = require '__shared/EbxEdits'

-- A type such as DataContainer has so many objects that the server would stand still for minutes.
local MAX_LOADED = 5000

---A new value of a type with its default values, as the inspector shows it.
---@return table result { instance } for a type that references point at, { struct }, or { error }
function GraphObjects:NewInstance(p_Type)
	local s_Constructor = _G[tostring(p_Type)]

	if s_Constructor == nil or s_Constructor.typeInfo == nil then
		return { error = 'There is no type ' .. tostring(p_Type) }
	elseif EbxEdits.IsA(s_Constructor.typeInfo, 'DataContainer') then
		return { instance = PartitionSerializer:_SerializeInstance(AssetFactory:NewComponent(p_Type)) }
	end

	return { struct = PartitionSerializer:_EncodeField(s_Constructor.typeInfo, s_Constructor(), 0) }
end

---The loaded partitions, in the same order in every session.
---@return DatabasePartition[]
local function m_Partitions()
	local s_Guids = {}

	for l_Guid in pairs(PartitionSerializer.m_Partitions) do
		table.insert(s_Guids, l_Guid)
	end

	table.sort(s_Guids)

	local s_Partitions = {}

	for i, l_Guid in ipairs(s_Guids) do
		s_Partitions[i] = PartitionSerializer.m_Partitions[l_Guid]
	end

	return s_Partitions
end

local function m_NameOf(p_Partition)
	return p_Partition.name:lastSegment()
end

---The loaded objects that a reference field of a type can point at.
---@return table result { objects = { name, type, reference }[], isCut = whether the level has more }
function GraphObjects:Loaded(p_Type)
	local s_Objects, s_Keys = {}, {}

	local function CollectAll()
		for _, l_Partition in ipairs(m_Partitions()) do
			for _, l_Object in ipairs(l_Partition:GetInstancesByType({ p_Type })) do
				if #s_Objects == MAX_LOADED then
					return false
				end

				local s_Object = { name = m_NameOf(l_Partition), type = l_Object.typeInfo.name, reference = EbxEdits.Reference(l_Object) }
				s_Keys[s_Object] = s_Object.name .. s_Object.type .. s_Object.reference.instance
				table.insert(s_Objects, s_Object)
			end
		end

		return true
	end

	local s_IsCut = not CollectAll()

	table.sort(s_Objects, function(a, b)
		return s_Keys[a] < s_Keys[b]
	end)

	return { objects = s_Objects, isCut = s_IsCut }
end

---What the objects of a type in this level have in the fields that a new one needs, each combination once.
---@return table result { examples = { name, about, values = VEXT field name -> reference }[] }
function GraphObjects:Examples(p_Type)
	local s_Fields = GraphTypes.TABLE.needs[p_Type] or {}
	local s_Examples, s_IsThere = {}, {}

	local function Add(p_Object, p_Name)
		local s_Values, s_Key, s_First = {}, '', nil

		for _, l_Field in ipairs(s_Fields) do
			local s_Value = p_Object[firstToLower(l_Field)]

			if s_Value == nil then
				return
			end

			s_First = s_First or s_Value
			s_Values[firstToLower(l_Field)] = EbxEdits.Reference(s_Value)
			s_Key = s_Key .. tostring(s_Value.instanceGuid)
		end

		if not s_IsThere[s_Key] then
			s_IsThere[s_Key] = true
			table.insert(s_Examples, { name = p_Name, values = s_Values,
				about = s_First:Is('Asset') and Asset(s_First).name:lastSegment() or s_First.typeInfo.name })
		end
	end

	for _, l_Partition in ipairs(m_Partitions()) do
		for _, l_Object in ipairs(l_Partition:GetInstancesByType({ p_Type })) do
			Add(EbxEdits.Typed(l_Object), m_NameOf(l_Partition))
		end
	end

	table.sort(s_Examples, function(a, b)
		return a.name .. a.about < b.name .. b.about
	end)

	return { examples = s_Examples }
end

GraphObjects = GraphObjects()

return GraphObjects
