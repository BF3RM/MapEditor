-- HACK: in VU, a `pairs` loop over a game list (for example `pairs(s_Blueprint.objects)`) does not hold on to the
-- list. When nothing else uses it, Lua's garbage collector can free it in the middle of the loop and the game crashes.
-- The real fix belongs in VU. Until then this keeps the list in the loop's state, so it lives as long as the loop.
-- Load this before anything else. `ipairs` and tables are not affected.
local s_Pairs = pairs

local function _Next(p_State, p_Key)
	return p_State[1](p_State[2], p_Key)
end

function pairs(p_List)
	if type(p_List) ~= 'userdata' then
		return s_Pairs(p_List)
	end

	local s_Next, s_Iterator, s_Key = s_Pairs(p_List)
	return _Next, { s_Next, s_Iterator, p_List }, s_Key
end
