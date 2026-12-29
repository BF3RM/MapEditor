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
local FlightHeight = require '__shared/Modules/FlightHeight'
local GameplayPreview = require 'GameplayPreview'
local ProjectLevel = require '__shared/ProjectLevel'

local m_Logger = Logger("Gameplay", false)

-- How long an edit waits for the old vehicles, in seconds. The server waits as long for a client (VehicleRecords).
local PATIENCE = 30

local m_CatalogOps = {
	catalog = true,
	asset = true,
	uses = true,
	newInstance = true,
	examples = true,
	loadedObjects = true,
}

-- The answers with weapons of the game.
local m_NamesWeapons = {
	catalog = true,
	asset = true,
	uses = true,
	loadouts = true,
	otherAttachments = true,
	soundChoices = true,
	vehicleDamage = true,
	upgrades = true,
	otherUpgrades = true,
	gamePoses = true,
}

function Gameplay:__init()
	m_Logger:Write("Initializing Gameplay")
	-- False from Level:Destroy to Level:Loaded. The engine frees and loads the level's data over several frames then, so
	-- the previews open nothing.
	self.m_IsLevelLoaded = false
	-- The ops of the WebUI's requests without an answer yet, by the id of the request.
	self.m_Open = {}
	-- ProjectLevel.MenuTexts, once the level needed it.
	self.m_MenuNames = nil
	self.m_Described = nil
	-- Edit requests that wait until the server accepts this client, in their order.
	self.m_Held = {}
	-- What each preview shows once the level is loaded, a function by the id of the preview.
	self.m_WaitingPreviews = {}
	-- True when an edit could not be written since the last Sync.
	self.m_HasFailedEdits = false
	-- Messages of GameplayEdits:Broadcast that are not written yet, in their order, and how long the first one waits.
	self.m_Edits = {}
	self.m_WaitTime = 0

	Events:Subscribe('MapEditor:Gameplay', self, self.OnRequest)
	Events:Subscribe('MapEditor:GameNames', self, self.OnNames)
	NetEvents:Subscribe('MapEditorClient:GameplayReply', self, self.OnReply)
	NetEvents:Subscribe('GameplayEdits:Apply', self, self.OnApply)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('StagedBundles:LoadedLate', self, self.OnBundlesLoaded)
	Events:Subscribe('Player:TeamChange', ProjectLevel.OnTeamChange)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
end

---@param p_Json string
function Gameplay:OnRequest(p_Json)
	local s_Ok, s_Request = pcall(json.decode, p_Json)

	if not s_Ok or type(s_Request) ~= 'table' then
		m_Logger:Error("Bad gameplay request from the WebUI")
		return
	end

	if s_Request.id ~= nil then
		self.m_Open[s_Request.id] = s_Request.op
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

function Gameplay:_ReadMenuTexts()
	if self.m_MenuNames == nil then
		self.m_MenuNames, self.m_Described = ProjectLevel.MenuTexts()
	end
end

---Gives the weapons of the game in an answer the names that players know, and says which ones have a description in the
---deployment screen. Only the client has these texts, so the server sends the name of the asset and the identifier of the
---unlock.
function Gameplay:_NameWeapons(p_Value)
	local s_MenuName = self.m_MenuNames[p_Value.identifier]

	if s_MenuName ~= nil then
		p_Value.assetName = p_Value.name
		p_Value.name = s_MenuName
	end

	p_Value.hasDescription = self.m_Described[p_Value.identifier]

	for _, l_Value in pairs(p_Value) do
		if type(l_Value) == 'table' then
			self:_NameWeapons(l_Value)
		end
	end

	-- The game has two variants that no kit has, and their names are the same as that of the weapon.
	for i, l_Variant in ipairs(p_Value.variants or {}) do
		if i > 1 and l_Variant.name == p_Value.variants[1].name then
			l_Variant.name = l_Variant.assetName

			if l_Variant.unlock.instance == p_Value.variant then
				p_Value.name = l_Variant.name
			end
		end
	end
end

---The WebUI asks for names that players know.
---@param p_Json string { id, identifiers } identifiers of weapons and vehicles
function Gameplay:OnNames(p_Json)
	local s_Request = json.decode(p_Json)
	local s_Reply = { names = {}, maps = {} }
	self:_ReadMenuTexts()

	for i, l_Identifier in ipairs(s_Request.identifiers) do
		s_Reply.names[i] = self.m_MenuNames[l_Identifier] or ''
	end

	for l_Level, l_Map in pairs(Maps) do
		s_Reply.maps[l_Level:upper()] = l_Map.DisplayName
	end

	WebUpdater:Reply(s_Request.id, s_Reply)
end

function Gameplay:OnReply(p_Reply)
	local s_Id = math.tointeger(tonumber(p_Reply.id)) or 0
	local s_Text = p_Reply.data

	if s_Id == 0 then
		WebUpdater:AddUpdate('GameplayPush', s_Text)
	else
		if m_NamesWeapons[self.m_Open[s_Id]] then
			local s_Answer = json.decode(s_Text)
			self:_ReadMenuTexts()
			self:_NameWeapons(s_Answer)
			s_Text = json.encode(s_Answer)
		end

		self.m_Open[s_Id] = nil
		WebUpdater:Reply(s_Id, s_Text)
	end
end

function Gameplay:OnApply(p_Json)
	-- The answer to GameplayEdits:Sync and the values of RegisteredCopies bring everything that the server wrote before.
	if self.m_IsLevelLoaded then
		table.insert(self.m_Edits, json.decode(p_Json))
		self:WriteEdits()
	end
end

function Gameplay:OnEngineUpdate(p_Delta)
	if self.m_Edits[1] ~= nil then
		self.m_WaitTime = self.m_WaitTime + p_Delta
		self:WriteEdits()
	end
end

---@param p_Data table<string, boolean> the guids of VehicleEntityData
---@return boolean
local function m_HasVehicle(p_Data)
	for _, l_Entity in ipairs(EntitiesOfType('ClientVehicleEntity')) do
		if l_Entity.data ~= nil and p_Data[tostring(l_Entity.data.instanceGuid):lower()] then
			return true
		end
	end

	return false
end

---Writes what the server sent. New values for the build of a vehicle wait until the last old one is gone here
---(VehicleRecords), and everything after them waits too. After PATIENCE the server has put new ones there with the same
---data, so the wait would never end. For other connections the server waits too, until the last shot has ended.
function Gameplay:WriteEdits()
	while self.m_Edits[1] ~= nil do
		local s_Exchange = self.m_Edits[1].exchange

		if s_Exchange ~= nil and (m_HasVehicle(s_Exchange.gone) or VehicleBuses:HasAny(s_Exchange.rewired)) then
			if self.m_WaitTime < PATIENCE or next(s_Exchange.rewired) ~= nil then
				return
			end

			m_Logger:Error('An old vehicle did not go away before its new values came')
		end

		self.m_WaitTime = 0
		self:Write(table.remove(self.m_Edits, 1).records)

		if s_Exchange ~= nil then
			NetEvents:SendLocal('VehicleRecords:Ready', s_Exchange.id)
		end
	end
end

---Write duplicate and set records of the server, and report the ones that failed.
function Gameplay:Write(p_Records)
	local s_Errors = {}

	-- In a listen server the server part wrote them for both.
	for _, l_Record in ipairs(SharedUtils:IsListenServer() and {} or p_Records) do
		local s_Done, s_Error = EbxEdits.Apply(l_Record)

		if not s_Done then
			table.insert(s_Errors, { id = l_Record.id, error = tostring(s_Error) })
			m_Logger:Error('Could not apply ' .. tostring(l_Record.id) .. ': ' .. tostring(s_Error))
		end
	end

	WeaponEffects:OnEditsApplied()
	WeaponLoadouts:OnEditsApplied()
	ProjectLevel.SetUpgradeTables()
	GameplayPreview.OnEditsApplied()
	FlightHeight.Apply()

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
	self.m_MenuNames = nil
	self:Sync()

	for _, l_Show in pairs(self.m_WaitingPreviews) do
		l_Show()
	end

	self.m_WaitingPreviews = {}
end

function Gameplay:OnLevelDestroy()
	self.m_IsLevelLoaded = false
	self.m_Edits = {}
	self.m_WaitTime = 0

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
