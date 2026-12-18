---One click: every RealityMod level save becomes a MapEditor project ("RealityMod XP1_001_Karkand"),
---ready to open. The saves are RealityMod's own (BF3RM/RMLevelLoaderGen in/map_saves), pinned to the
---commit in ContentPacks/RealityMod/Saves.lua; the content they need comes from the RealityMod
---content pack (ContentPacks.lua), so nothing else has to be installed.
---@class RealityModLevels
RealityModLevels = class 'RealityModLevels'

local m_Logger = Logger("RealityModLevels", true)
local m_Saves = require "__shared/ContentPacks/RealityMod/Saves"

local PREFIX = "RealityMod "

function RealityModLevels:__init()
	self.m_Queue = {}        -- file names still to fetch
	self.m_Responses = {}    -- filled by the HTTP worker thread, drained on the game thread
	self.m_InFlight = nil
	self.m_Requester = nil
	self.m_Imported, self.m_Skipped, self.m_Failed = 0, 0, {}

	NetEvents:Subscribe("RealityModLevels:RequestImport", self, self.OnRequestImport)
	Events:Subscribe("Engine:Update", self, self.OnEngineUpdate)
end

function RealityModLevels:ProjectName(p_File)
	return PREFIX .. p_File:gsub("%.json$", "")
end

function RealityModLevels:Tell(p_Message)
	m_Logger:Write(p_Message)

	if self.m_Requester ~= nil then
		NetEvents:SendToLocal("MapEditorClient:RealityModImportProgress", self.m_Requester, p_Message)
	end
end

function RealityModLevels:OnRequestImport(p_Player)
	if self.m_InFlight ~= nil or #self.m_Queue > 0 then
		NetEvents:SendToLocal("MapEditorClient:RealityModImportProgress", p_Player, "An import is already running.")
		return
	end

	local s_Existing = {}

	for _, l_Header in ipairs(DataBaseManager:GetProjectHeaders() or {}) do
		s_Existing[l_Header.projectName] = true
	end

	self.m_Requester = p_Player
	self.m_Imported, self.m_Skipped, self.m_Failed = 0, 0, {}

	for _, l_File in ipairs(m_Saves.files) do
		if s_Existing[self:ProjectName(l_File)] then
			self.m_Skipped = self.m_Skipped + 1
		else
			self.m_Queue[#self.m_Queue + 1] = l_File
		end
	end

	self:Tell(string.format("Importing %d RealityMod level(s) (%d already imported)...", #self.m_Queue, self.m_Skipped))
	self:FetchNext()
end

function RealityModLevels:FetchNext()
	local s_File = table.remove(self.m_Queue, 1)

	if s_File == nil then
		self:Finish()
		return
	end

	self.m_InFlight = s_File

	local s_Url = string.format("https://raw.githubusercontent.com/%s/%s/in/map_saves/%s", m_Saves.repo, m_Saves.commit, s_File)
	local s_Options = HttpOptions({}, 120)

	-- The callback runs on an HTTP worker thread: only hand the result over. Importing (SQL, NetEvents)
	-- happens on the game thread in OnEngineUpdate; calling into the engine from here deadlocks it.
	Net:GetHTTPAsync(s_Url, s_Options, function(p_Response)
		self.m_Responses[#self.m_Responses + 1] = {
			file = s_File,
			status = p_Response and p_Response.status or 0,
			body = p_Response and p_Response.body or nil,
		}
	end)
end

function RealityModLevels:OnEngineUpdate()
	local s_Response = table.remove(self.m_Responses, 1)

	if s_Response == nil then
		return
	end

	self.m_InFlight = nil

	if s_Response.status ~= 200 or s_Response.body == nil then
		self.m_Failed[#self.m_Failed + 1] = s_Response.file .. " (HTTP " .. tostring(s_Response.status) .. ")"
		self:Tell("Could not download " .. s_Response.file .. " (HTTP " .. tostring(s_Response.status) .. ")")
	else
		local s_Ok, s_Success, s_Msg = pcall(ProjectManager.ImportProjectJSON, ProjectManager, s_Response.body, self:ProjectName(s_Response.file), { packs = { "RealityMod" } })

		if s_Ok and s_Success then
			self.m_Imported = self.m_Imported + 1
			self:Tell("Imported " .. self:ProjectName(s_Response.file))
		else
			local s_Why = s_Ok and tostring(s_Msg) or tostring(s_Success)
			self.m_Failed[#self.m_Failed + 1] = s_Response.file .. " (" .. s_Why .. ")"
			self:Tell("Could not import " .. s_Response.file .. ": " .. s_Why)
		end
	end

	self:FetchNext()
end

function RealityModLevels:Finish()
	local s_Message = string.format("RealityMod levels: %d imported, %d already there, %d failed.",
		self.m_Imported, self.m_Skipped, #self.m_Failed)

	if #self.m_Failed > 0 then
		s_Message = s_Message .. " Failed: " .. table.concat(self.m_Failed, ", ")
	end

	self:Tell(s_Message)

	if self.m_Requester ~= nil then
		NetEvents:SendToLocal("MapEditorClient:ProjectImportFinished", self.m_Requester, s_Message)
	end

	self.m_Requester = nil
end

return RealityModLevels()
