---@class GraphTypes
---The types that the graph editor can add in each place: 'level', 'prefab', 'object' (a placed object), 'vehicle' for its logic and
---'vehiclePart'. tools/graph_types.py makes the table from the data of the game and from adding each type to a running game.
GraphTypes = class 'GraphTypes'

GraphTypes.TABLE = require '__shared/GameData/GraphTypes'

local function m_Has(p_List, p_Type)
	for _, l_Type in ipairs(p_List or {}) do
		if l_Type == p_Type then
			return true
		end
	end

	return false
end

---Why the editor cannot add a type in a place, or nil.
---@param p_Above string|nil the type of the part that carries the new one, only for 'vehiclePart'
---@return string|nil error
function GraphTypes:Problem(p_Place, p_Type, p_Above)
	if ME_CONFIG.COMPONENT_ADD_UNRESTRICTED then
		return nil
	end

	local s_Offered = GraphTypes.TABLE[p_Place]

	if p_Place == 'vehiclePart' and m_Has(s_Offered[p_Above], p_Type) or m_Has(s_Offered.used, p_Type) or m_Has(s_Offered.others, p_Type) then
		return nil
	end

	local s_Broken = (GraphTypes.TABLE.broken[p_Place] or {})[p_Type]

	return ("%s can't be added here%s"):format(tostring(p_Type), s_Broken ~= nil and ': ' .. s_Broken or '')
end

---Whether the server sends the objects of a type to the players on their own.
function GraphTypes:IsNetworked(p_Type)
	return m_Has(GraphTypes.TABLE.networked, p_Type)
end

---The realm that a new object of a type runs in.
function GraphTypes:Realm(p_Type)
	return GraphTypes.TABLE.realms[p_Type] or Realm.Realm_ClientAndServer
end

GraphTypes = GraphTypes()

return GraphTypes
