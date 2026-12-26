-- Tells every author with an open editor what the others selected and where their cameras are (ext/Client/OtherAuthors.lua).

-- By player name: { id, selection, camera }. Only of players whose editor is open.
local m_Authors = {}

local function SendToOthers(p_Event, p_Name, ...)
	for l_Name, _ in pairs(m_Authors) do
		local s_Player = l_Name ~= p_Name and PlayerManager:GetPlayerByName(l_Name) or nil

		if s_Player ~= nil then
			NetEvents:SendToLocal(p_Event, s_Player, ...)
		end
	end
end

-- An author who opens the editor gets what the others sent before.
local function AuthorOf(p_Player)
	local s_Author = m_Authors[p_Player.name]

	if s_Author == nil then
		s_Author = { id = p_Player.id }

		for l_Name, l_Other in pairs(m_Authors) do
			for _, l_Field in ipairs({ 'selection', 'camera' }) do
				if l_Other[l_Field] ~= nil then
					NetEvents:SendToLocal('OtherAuthors:Set', p_Player, l_Other.id, l_Name, l_Field, l_Other[l_Field])
				end
			end
		end

		m_Authors[p_Player.name] = s_Author
	end

	return s_Author
end

local function Set(p_Player, p_Field, p_Value)
	local s_Author = AuthorOf(p_Player)
	s_Author[p_Field] = p_Value
	SendToOthers('OtherAuthors:Set', p_Player.name, s_Author.id, p_Player.name, p_Field, p_Value)
end

local function Remove(p_Player)
	local s_Author = m_Authors[p_Player.name]

	if s_Author ~= nil then
		m_Authors[p_Player.name] = nil
		SendToOthers('OtherAuthors:Remove', p_Player.name, s_Author.id)
	end
end

NetEvents:Subscribe('OtherAuthors:Selection', function(p_Player, p_Guids) Set(p_Player, 'selection', p_Guids) end)
NetEvents:Subscribe('OtherAuthors:Camera', function(p_Player, p_Transform) Set(p_Player, 'camera', p_Transform) end)
NetEvents:Subscribe('OtherAuthors:Close', Remove)
Events:Subscribe('Player:Left', Remove)
Events:Subscribe('Level:Destroy', function() m_Authors = {} end)
