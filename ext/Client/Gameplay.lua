---@class Gameplay
--- Transport between the gameplay editors in the WebUI and the server.
---
--- The WebUI sends window.vext.request('Gameplay', { op, ...args }) and this forwards the JSON
--- string to GameplayCatalog (catalog, asset, uses) or GameplayEdits (every other op). Replies and
--- pushes arrive from GameplayCatalog:Reply / Push. A reply goes to WebUpdater:Reply, a
--- push (id 0) to the WebUI's GameplayPush.
---
--- The server writes live gameplay edits on its realm and broadcasts them as EbxEdits records, which
--- this client writes too, so that client-side firing and projectile simulation read the same data.
Gameplay = class 'Gameplay'

local EbxEdits = require '__shared/EbxEdits'
local GameplayPreview = require 'GameplayPreview'

local m_Logger = Logger("Gameplay", false)

local m_CatalogOps = {
	catalog = true,
	asset = true,
	uses = true,
}

function Gameplay:__init()
	m_Logger:Write("Initializing Gameplay")
	-- False from Level:Destroy to Level:Loaded. The engine frees and loads the level's data over several frames then, so
	-- the previews open nothing.
	self.m_IsLevelLoaded = false
	-- Ids of the WebUI's requests without an answer yet, as a set.
	self.m_Open = {}
	-- Edit requests that wait until the server accepts this client, in their order.
	self.m_Held = {}
	-- What each preview shows once the level is loaded, a function by the id of the preview.
	self.m_WaitingPreviews = {}
	-- True when an edit could not be written since the last Sync.
	self.m_HasFailedEdits = false

	Events:Subscribe('MapEditor:Gameplay', self, self.OnRequest)
	NetEvents:Subscribe('MapEditorClient:GameplayReply', self, self.OnReply)
	NetEvents:Subscribe('GameplayEdits:Apply', self, self.OnApply)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('StagedBundles:LoadedLate', self, self.OnBundlesLoaded)
end

---@param p_Json string
function Gameplay:OnRequest(p_Json)
	local s_Ok, s_Request = pcall(json.decode, p_Json)

	if not s_Ok or type(s_Request) ~= 'table' then
		m_Logger:Error("Bad gameplay request from the WebUI")
		return
	end

	if s_Request.id ~= nil then
		self.m_Open[s_Request.id] = true
	end

	if m_CatalogOps[s_Request.op] then
		NetEvents:SendLocal('GameplayCatalog:Request', p_Json)
	elseif ClientTransactionManager.m_IsPlayerReady then
		NetEvents:SendLocal('GameplayEdits:Request', p_Json)
	else
		table.insert(self.m_Held, p_Json)
	end
end

function Gameplay:OnClientReady()
	for _, l_Json in ipairs(self.m_Held) do
		NetEvents:SendLocal('GameplayEdits:Request', l_Json)
	end

	self.m_Held = {}
end

---@param p_Id string the id of a preview
---@param p_Show function|nil nil when the preview was closed
function Gameplay:ShowWhenLoaded(p_Id, p_Show)
	self.m_WaitingPreviews[p_Id] = p_Show
end

function Gameplay:OnReply(p_Reply)
	local s_Id = math.tointeger(tonumber(p_Reply.id)) or 0
	local s_Text = p_Reply.data

	if s_Id == 0 then
		WebUpdater:AddUpdate('GameplayPush', s_Text)
	else
		self.m_Open[s_Id] = nil
		WebUpdater:Reply(s_Id, s_Text)
	end
end

---Write the duplicate and set records the server broadcasts, and report the ones that failed. A replace record is
---written on a copy that is swapped in for new spawns, as the server does.
function Gameplay:OnApply(p_Json)
	-- The answer to GameplayEdits:Sync brings everything that the server wrote before.
	if not self.m_IsLevelLoaded then
		return
	end

	local s_Errors = {}

	for _, l_Record in ipairs(json.decode(p_Json or '[]') or {}) do
		local s_Container = l_Record.replace and EbxEdits.Find(l_Record.target) or nil
		local s_Done, s_Error = nil, nil

		if s_Container ~= nil then
			s_Done, s_Error = EbxEdits.Replace(s_Container, function(p_Copy)
				return EbxEdits.Write(p_Copy, l_Record)
			end)
		else
			s_Done, s_Error = EbxEdits.Apply(l_Record)
		end

		if not s_Done then
			table.insert(s_Errors, { id = l_Record.id, error = tostring(s_Error) })
			m_Logger:Error('Could not apply ' .. tostring(l_Record.id) .. ': ' .. tostring(s_Error))
		end
	end

	WeaponEffects:OnEditsApplied()
	WeaponLoadouts:OnEditsApplied()
	GameplayPreview.OnEditsApplied()

	if #s_Errors > 0 then
		self.m_HasFailedEdits = true
		NetEvents:SendLocal('GameplayEdits:ClientResult', json.encode(s_Errors))
	end
end

---Asks for every live edit of the project.
function Gameplay:Sync()
	self.m_HasFailedEdits = false
	NetEvents:SendLocal('GameplayEdits:Sync')
end

---An edit that uses one of these bundles failed if it came before.
function Gameplay:OnBundlesLoaded()
	if self.m_HasFailedEdits then
		self:Sync()
	end
end

function Gameplay:OnLevelLoaded()
	self.m_IsLevelLoaded = true
	self:Sync()

	for _, l_Show in pairs(self.m_WaitingPreviews) do
		l_Show()
	end

	self.m_WaitingPreviews = {}
end

function Gameplay:OnLevelDestroy()
	self.m_IsLevelLoaded = false

	-- The server drops the requests that wait when its level ends.
	for l_Id, _ in pairs(self.m_Open) do
		WebUpdater:Reply(l_Id, { error = 'The level was closed.' })
	end

	self.m_Open = {}
	self.m_Held = {}
	self.m_WaitingPreviews = {}
end

Gameplay = Gameplay()

return Gameplay
