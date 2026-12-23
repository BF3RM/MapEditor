---@class WebUpdater
---@overload fun():WebUpdater
WebUpdater = class "WebUpdater"

local m_Logger = Logger("WebUpdater", false)

local UI_UPDATE_TIME = 0.016667 -- 60 fps

-- A single response can contain a whole subtree. Keep it together for the tree builder.
local MAX_UPDATES_PER_TICK = 40
local MAX_BATCH_BYTES = 256 * 1024

function WebUpdater:__init()
	m_Logger:Write("Initializing WebUpdater")
	self:RegisterEvents()
	self:RegisterVars()
end

function WebUpdater:RegisterVars()
	self.m_WebUpdateStack = {}
	self.m_FirstUpdate = 1
	self.m_IsUIReady = false
	-- True after the UI asked for all responses so far (Editor:InitializeUIData). Before that, a response would come
	-- ahead of older ones, and a child ahead of its parent.
	self.m_TakesResponses = false
	self.m_ElapsedTime = 0
end

function WebUpdater:RegisterEvents()
	Events:Subscribe('MapEditor:UIReady', self, self.OnUIReady)
end

function WebUpdater:OnUIReady()
	m_Logger:Write('UI is ready')
	self.m_IsUIReady = true
end

function WebUpdater:OnUIReloaded()
	self.m_TakesResponses = true
end

function WebUpdater:AddUpdate(p_Path, p_Payload, p_RemoveDuplicates)
	-- No WebUI booted yet (lazy boot pending) -> drop the update instead of queueing (the
	-- queue would grow unbounded since UIReady never fires, and on boot the UIReloaded ->
	-- InitializeUIData handshake resends the full state anyway).
	if UIManager == nil or not UIManager.m_WebUIBooted then
		return
	end

	local s_Json = assert(json.encode({ path = p_Path, payload = p_Payload }))
	if p_RemoveDuplicates then
		for i = self.m_FirstUpdate, #self.m_WebUpdateStack do
			local s_Update = self.m_WebUpdateStack[i]
			if s_Update.path == p_Path then
				s_Update.json = s_Json
				return
			end
		end
	end

	table.insert(self.m_WebUpdateStack, { path = p_Path, json = s_Json })
end

-- The answer to vext.request. p_Reply is a table or JSON text, and a reply with an error field rejects.
function WebUpdater:Reply(p_Id, p_Reply)
	self:AddUpdate('Reply', { id = p_Id, reply = p_Reply })
end

function WebUpdater:AddResponse(p_Response)
	if self.m_TakesResponses then
		table.insert(self.m_WebUpdateStack, { response = p_Response })
	end
end

function WebUpdater:OnUpdate(p_DeltaTime, p_SimulationDelta)
	if not self.m_IsUIReady then
		return
	end

	self.m_ElapsedTime = self.m_ElapsedTime + p_DeltaTime
	if self.m_ElapsedTime < UI_UPDATE_TIME or #self.m_WebUpdateStack == 0 then
		return
	end
	self.m_ElapsedTime = 0

	local s_Batch = {}
	local s_Bytes = 0
	local s_Queue = self.m_WebUpdateStack
	while self.m_FirstUpdate <= #s_Queue and #s_Batch < MAX_UPDATES_PER_TICK do
		local s_Update = s_Queue[self.m_FirstUpdate]
		local s_Size = #(s_Update.json or s_Update.response)
		if s_Bytes > 0 and s_Bytes + s_Size > MAX_BATCH_BYTES then
			break
		end

		local s_Json = s_Update.json or '{"path":"HandleResponse","payload":' .. s_Update.response .. '}'
		table.insert(s_Batch, s_Json)
		s_Bytes = s_Bytes + #s_Json
		s_Queue[self.m_FirstUpdate] = false
		self.m_FirstUpdate = self.m_FirstUpdate + 1
	end

	if self.m_FirstUpdate > #s_Queue then
		self.m_WebUpdateStack = {}
		self.m_FirstUpdate = 1
	end
	WebUI:ExecuteJS("window.vext.WebUpdateBatch([" .. table.concat(s_Batch, ",") .. "])")
end

WebUpdater = WebUpdater()

return WebUpdater
