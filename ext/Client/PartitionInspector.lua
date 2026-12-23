---@class PartitionInspector
--- Client-side transport bridge for the live EBX partition inspector.
---
--- Flow:
---   1. WebUI (JS) sends vext.request('RequestPartitionData', { guid, name, instance }).
---   2. This module forwards it to the server (NetEvents:SendLocal).
---   3. PartitionSerializer (server) serializes the live partition and sends it back.
---   4. This module answers the request with the JSON string.
PartitionInspector = class 'PartitionInspector'

local m_Logger = Logger("PartitionInspector", false)

function PartitionInspector:__init()
	m_Logger:Write("Initializing PartitionInspector")
	self:RegisterEvents()
end

function PartitionInspector:RegisterEvents()
	Events:Subscribe('MapEditor:RequestPartitionData', self, self.OnRequestPartitionData)

	NetEvents:Subscribe('MapEditorClient:PartitionData', self, self.OnPartitionData)
	NetEvents:Subscribe('MapEditorClient:PartitionDataError', self, self.OnPartitionDataError)
end

--- WebUI asked for a partition. Forward the raw JSON request straight to the server.
---@param p_RequestJson string JSON string { id, guid, name, instance }
function PartitionInspector:OnRequestPartitionData(p_RequestJson)
	if type(p_RequestJson) ~= "string" then
		m_Logger:Error("RequestPartitionData expected a JSON string")
		return
	end

	m_Logger:Write("Forwarding partition request to server")
	NetEvents:SendLocal('MapEditor:RequestPartitionData', p_RequestJson)
end

---@param p_Reply table { requestId, data } data is the partition's JSON string
function PartitionInspector:OnPartitionData(p_Reply)
	WebUpdater:Reply(p_Reply.requestId, p_Reply.data)
end

--- Server could not serve the partition.
function PartitionInspector:OnPartitionDataError(p_Info)
	if p_Info == nil or p_Info.requestId == nil then
		return
	end

	WebUpdater:Reply(p_Info.requestId, { error = tostring(p_Info.message or "unknown error") })
end

PartitionInspector = PartitionInspector()

return PartitionInspector
