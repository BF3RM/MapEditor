---@class GraphObjects
---What the graph editor needs to add an object: its default values, and what the level has for a type that needs a value first.
GraphObjects = class 'GraphObjects'

local EbxEdits = require '__shared/EbxEdits'

---A new record of a type with its default values, as the inspector shows an instance.
---@return table result { instance } or { error }
function GraphObjects:NewInstance(p_Type)
	local s_Constructor = _G[tostring(p_Type)]

	if s_Constructor == nil or s_Constructor.typeInfo == nil or not EbxEdits.IsA(s_Constructor.typeInfo, 'DataContainer') then
		return { error = 'There is no type ' .. tostring(p_Type) }
	end

	return { instance = PartitionSerializer:_SerializeInstance(AssetFactory:NewComponent(p_Type)) }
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

	for _, l_Partition in pairs(PartitionSerializer.m_Partitions) do
		for _, l_Object in ipairs(l_Partition:GetInstancesByType({ p_Type })) do
			Add(EbxEdits.Typed(l_Object), l_Partition.name:lastSegment())
		end
	end

	table.sort(s_Examples, function(a, b)
		return a.name .. a.about < b.name .. b.about
	end)

	return { examples = s_Examples }
end

GraphObjects = GraphObjects()

return GraphObjects
