--[[
Server side of the Bundle Manager (ext/Shared/BundleManager/BundleManager.lua): decides the manifest,
sends it to every client before their level load, checks what each client actually loaded, and
applies a change from the editor (saved into the loaded project, then the level reloads).
--]]

---@class BundleSync
---@overload fun():BundleSync
BundleSync = class 'BundleSync'

local m_Logger = Logger("BundleSync", true)

function BundleSync:__init()
	self.m_ClientApplied = {} -- player name -> encoded manifest that client's level loaded with

	-- A client learns the manifest from these before its own level load: on joining (arrives 2-3 s
	-- before its first LoadBundles), and on every level change (the server's Level:Destroy and
	-- Level:LoadResources both reach a client before its Level:Destroy).
	Events:Subscribe('Player:Authenticated', self, self.OnPlayerAuthenticated)
	Events:Subscribe('Player:Left', self, self.OnPlayerLeft)
	Events:Subscribe('Level:Destroy', self, self.Broadcast)
	Events:Subscribe('Level:LoadResources', self, self.Broadcast)

	NetEvents:Subscribe('BundleManager:Applied', self, self.OnClientApplied)
	NetEvents:Subscribe('BundleManager:RequestStatus', self, self.OnRequestStatus)
	NetEvents:Subscribe('BundleManager:Apply', self, self.OnRequestApply)
end

function BundleSync:ManifestJson()
	return json.encode(BundleManager:GetManifest())
end

function BundleSync:Broadcast()
	NetEvents:BroadcastLocal('BundleManager:Manifest', self:ManifestJson())
end

---@param p_Player Player
function BundleSync:OnPlayerAuthenticated(p_Player)
	NetEvents:SendToLocal('BundleManager:Manifest', p_Player, self:ManifestJson())
end

---@param p_Player Player
function BundleSync:OnPlayerLeft(p_Player)
	self.m_ClientApplied[p_Player.name] = nil
end

---Use a project's manifest from the next level load on (project load, server start). Sent to clients.
---@param p_Header table|nil project header (its bundleManifest), nil for none
---@return boolean changed
function BundleSync:SetFromProject(p_Header)
	local s_Changed = BundleManager:SetManifest(p_Header and p_Header.bundleManifest or { packs = ME_CONFIG.DEFAULT_CONTENT_PACKS or {} })

	if s_Changed then
		m_Logger:Write("Next level loads with " .. BundleManager:Encode(BundleManager:GetManifest()))
	end

	self:Broadcast()

	return s_Changed
end

---Whether a project's manifest is the one this level was loaded with (else it needs a level reload).
function BundleSync:MatchesLevel(p_Header)
	local s_Applied = BundleManager:GetApplied()

	if s_Applied == nil then
		return false
	end

	local s_Wanted = BundleManager:Normalize(p_Header and p_Header.bundleManifest or { packs = ME_CONFIG.DEFAULT_CONTENT_PACKS or {} })

	return BundleManager:Encode(s_Wanted) == BundleManager:Encode(s_Applied)
end

---@param p_Player Player
---@param p_Encoded string
function BundleSync:OnClientApplied(p_Player, p_Encoded)
	self.m_ClientApplied[p_Player.name] = p_Encoded

	local s_Applied = BundleManager:GetApplied()
	local s_Server = s_Applied and BundleManager:Encode(s_Applied) or nil

	if s_Server ~= nil and p_Encoded ~= s_Server then
		m_Logger:Warning(string.format("%s loaded this level with different content than the server: client '%s', server '%s'. " ..
			"Objects from the missing bundles will not show for that player; rejoining fixes it.", p_Player.name, tostring(p_Encoded), s_Server))
	end

	self:SendStatus(nil)
end

function BundleSync:Status()
	local s_Applied = BundleManager:GetApplied()
	local s_Server = s_Applied and BundleManager:Encode(s_Applied) or nil
	local s_Clients = {}

	for l_Name, l_Encoded in pairs(self.m_ClientApplied) do
		table.insert(s_Clients, { name = l_Name, matches = l_Encoded == s_Server })
	end

	local s_Header = ProjectManager.m_CurrentProjectHeader

	return {
		manifest = BundleManager:GetManifest(),
		applied = s_Applied,
		availablePacks = ME_CONFIG.CONTENT_PACKS or {},
		clients = s_Clients,
		project = s_Header and s_Header.id and { id = s_Header.id, name = s_Header.projectName } or nil,
		level = SharedUtils:GetLevelName(),
		gameMode = SharedUtils:GetCurrentGameMode(),
	}
end

---@param p_Player Player|nil nil sends to everyone
function BundleSync:SendStatus(p_Player, p_Extra)
	local s_Status = self:Status()

	for l_Key, l_Value in pairs(p_Extra or {}) do
		s_Status[l_Key] = l_Value
	end

	if p_Player == nil then
		NetEvents:BroadcastLocal('MapEditorClient:BundleStatus', json.encode(s_Status))
	else
		NetEvents:SendToLocal('MapEditorClient:BundleStatus', p_Player, json.encode(s_Status))
	end
end

function BundleSync:OnRequestStatus(p_Player)
	self:SendStatus(p_Player)
end

---The editor's Apply: the manifest becomes the loaded project's (saved with it) and the level reloads
---with it. With no project loaded the current level reloads with it.
---@param p_Player Player
---@param p_Json string
function BundleSync:OnRequestApply(p_Player, p_Json)
	local s_Ok, s_Manifest = pcall(function() return json.decode(p_Json) end)

	if not s_Ok or type(s_Manifest) ~= "table" then
		self:SendStatus(p_Player, { error = "The manifest did not decode" })
		return
	end

	s_Manifest = BundleManager:Normalize(s_Manifest)

	for _, l_Mount in ipairs(s_Manifest.mounts) do
		if not self:InCatalog(l_Mount) then
			self:SendStatus(p_Player, { error = "Not in the catalog: " .. l_Mount.superBundle .. " " .. table.concat(l_Mount.bundles, ", ") })
			return
		end
	end

	local s_Refused = ContentPacks:CheckCopies(SharedUtils:GetLevelName() or '', SharedUtils:GetCurrentGameMode() or '', s_Manifest)
		or MeshBudget:Check(s_Manifest)

	if s_Refused ~= nil then
		self:SendStatus(p_Player, { error = s_Refused })
		return false, s_Refused
	end

	local s_Header = ProjectManager.m_CurrentProjectHeader
	m_Logger:Write((p_Player and p_Player.name or "RCON") .. " applies " .. BundleManager:Encode(s_Manifest))

	if s_Header ~= nil and s_Header.id ~= nil then
		-- Applying bundles saves the current edits with the new manifest. The
		-- selected revision keeps its original objects and dependencies.
		local ok, reason, id = ProjectManager:SaveProjectCoroutine(s_Header, s_Manifest)
		if not ok or not id then
			local s_Error = reason or ("Could not save the bundles into project " .. tostring(s_Header.projectName))
			self:SendStatus(p_Player, { error = s_Error })
			return false, s_Error
		end

		self:SendStatus(nil, { message = "Saved into " .. tostring(s_Header.projectName) .. "; reloading the project with them" })
		ProjectManager:OnRequestProjectLoad(p_Player, id)
		return true, id
	end

	BundleManager:SetManifest(s_Manifest)
	self:Broadcast()
	self:SendStatus(nil, { message = "Reloading the level with them" })
	self:ReloadLevel()
	return true
end

---Only bundles the catalog lists can be mounted: a typo would otherwise fail inside the engine's load.
function BundleSync:InCatalog(p_Mount)
	local s_Bundles = BundleManager:Catalog()[p_Mount.superBundle]

	if s_Bundles == nil then
		return false
	end

	local s_Set = {}

	for _, l_Bundle in ipairs(s_Bundles) do
		s_Set[l_Bundle] = true
	end

	for _, l_Bundle in ipairs(p_Mount.bundles) do
		if not s_Set[l_Bundle] then
			return false
		end
	end

	return true
end

function BundleSync:ReloadLevel()
	local s_Level = (SharedUtils:GetLevelName() or ""):gsub(".*/", "")
	local s_Mode = SharedUtils:GetCurrentGameMode()

	if s_Level == "" or s_Mode == nil then
		m_Logger:Error("No level is running to reload")
		return
	end

	for _, l_Command in ipairs({ { 'mapList.clear' }, { 'mapList.add', { s_Level, s_Mode, '1' } }, { 'mapList.runNextRound' } }) do
		-- No nil second argument: the binding has no overload for it (a Lua error out of a native call).
		local s_Response

		if l_Command[2] ~= nil then
			s_Response = RCON:SendCommand(l_Command[1], l_Command[2])
		else
			s_Response = RCON:SendCommand(l_Command[1])
		end

		if s_Response == nil or s_Response[1] ~= 'OK' then
			m_Logger:Error(l_Command[1] .. ' answered ' .. tostring(s_Response and s_Response[1]))
			return
		end
	end
end

BundleSync = BundleSync()

return BundleSync
