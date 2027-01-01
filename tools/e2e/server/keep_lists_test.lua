-- A game list must stay alive while `pairs` walks it, even when nothing else uses it. Run from the repo root:
-- lua5.4 <this file>
local s_Pairs = pairs

-- A stand-in for a game list: like the real one, its loop does not hold on to it.
local function NewList(p_Size)
	local s_List = io.tmpfile()
	return debug.setmetatable(s_List, {
		__pairs = function(p_List)
			local s_Weak = setmetatable({ p_List }, { __mode = 'v' })
			return function(_, p_Index)
				assert(s_Weak[1] ~= nil, 'the list was freed during the loop')
				if p_Index < p_Size then
					return p_Index + 1, 'item ' .. (p_Index + 1)
				end
			end, {}, 0
		end
	})
end

local function Walk(p_PairsFunction)
	local s_Count = 0
	for l_Index, l_Item in p_PairsFunction(NewList(5)) do
		s_Count = s_Count + 1
		assert(l_Index == s_Count and l_Item == 'item ' .. s_Count)
		collectgarbage()
	end
	return s_Count
end

assert(not pcall(Walk, pairs), 'the stand-in must fail without the fix')

dofile('ext/Shared/Util/KeepLists.lua')
assert(pairs ~= s_Pairs)
assert(Walk(pairs) == 5)

-- Tables still work as before, including their own __pairs.
local s_Sum = 0
for _, l_Value in pairs({ 1, 2, a = 3 }) do s_Sum = s_Sum + l_Value end
assert(s_Sum == 6)
local s_Own = setmetatable({}, { __pairs = function() return next, { x = 1 }, nil end })
for l_Key in pairs(s_Own) do assert(l_Key == 'x') end

print('keep lists: ok')
