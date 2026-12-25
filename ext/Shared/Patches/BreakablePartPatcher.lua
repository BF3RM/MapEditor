---@class BreakablePartPatcher
---Keeps the parts of breakable models whole. The client makes a placed object without its network id, so it cannot
---take a broken part from the server: the message ends its connection.
BreakablePartPatcher = class 'BreakablePartPatcher'

function BreakablePartPatcher:__init()
	-- Not cleared with the level: a round restart can keep partitions loaded, with their parts still fixed.
	self.m_Patched = {}
end

---Whether the part breaks in the game and is only fixed while the level is edited.
function BreakablePartPatcher:IsPatched(p_Instance)
	return self.m_Patched[tostring(p_Instance.instanceGuid)] == true
end

function BreakablePartPatcher:Patch(p_Instance)
	local s_Instance = BreakablePartComponentData(p_Instance)

	-- The preview of an own object breaks on the client.
	if SharedUtils:IsClientModule() or s_Instance.fixed then
		return
	end

	self.m_Patched[tostring(s_Instance.instanceGuid)] = true
	s_Instance:MakeWritable()
	s_Instance.fixed = true
end

return BreakablePartPatcher()
