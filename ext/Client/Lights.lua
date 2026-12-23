-- The visual environments of the level that hold a sun.
local function LightStates()
	local s_States = {}

	for _, l_State in pairs(VisualEnvironmentManager:GetStates()) do
		if l_State.outdoorLight ~= nil then
			table.insert(s_States, l_State)
		end
	end

	return s_States
end

-- The names of the lights that can change, and the one that the player sees.
Events:Subscribe('MapEditor:Lights', function(p_Json)
	local s_Names, s_Shown = {}, nil
	local s_States = LightStates()
	table.sort(s_States, function(a, b) return a.priority > b.priority end)

	for _, l_State in ipairs(s_States) do
		if not l_State.excluded then
			table.insert(s_Names, l_State.entityName)

			if l_State.visibility > 0 then
				s_Shown = s_Shown or l_State.entityName
			end
		end
	end

	WebUpdater:Reply(json.decode(p_Json).id, { names = s_Names, shown = s_Shown })
end)

-- The level switches its lights with the visibility. An edit hides the light of the level and shows a copy, which the
-- connections of the level do not reach.
Events:Subscribe('Engine:Update', function()
	if next(GameObjectManager.m_ReplacedVanilla) == nil then
		return
	end

	local s_Hidden = {}
	local s_States = LightStates()

	for _, l_State in ipairs(s_States) do
		if l_State.excluded then
			s_Hidden[l_State.entityName] = l_State.visibility
		end
	end

	for _, l_State in ipairs(s_States) do
		local s_Visibility = s_Hidden[l_State.entityName]

		if not l_State.excluded and s_Visibility ~= nil and l_State.visibility ~= s_Visibility then
			l_State.visibility = s_Visibility
		end
	end
end)
