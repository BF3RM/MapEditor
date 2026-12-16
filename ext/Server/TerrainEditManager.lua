---@class TerrainEditManager
---Server side of terrain editing (ext/Shared/Modules/TerrainEdits.lua says what a stroke is).
---
---Live edits travel as ordinary editor commands (ApplyTerrainStrokeCommand / RevertTerrainStrokeCommand)
---through ServerTransactionManager, so they are queued, applied here, broadcast to every client and
---undone exactly like any other edit. What this manager adds is what the command stream cannot do:
---
---  * a client that joins later gets the whole layer (SendLayerTo, from the ClientReady handshake) --
---    the transaction resync only replays game objects;
---  * the layer is saved with the project (table project_terrain_edits) and goes in on every realm when
---    a project loads -- BEFORE the level reload (CarryForProject), because VU's TerrainEditing only
---    takes edits on the first level a process loads and carries what exists then into the next one
---    (TerrainEdits.lua, header); the after-load SetLayer (LoadForProject) is then a no-op that tells
---    clients the layer;
---  * the layer rides along in the exported project JSON ("terrainEdits") and comes back on import.
---
---Big layers go out in several NetEvents (LAYER_CHUNK_BYTES): a reliable NetEvent is limited to
---~8 KB, and one save can hold hundreds of strokes.
TerrainEditManager = class 'TerrainEditManager'

local m_Logger = Logger("TerrainEditManager", true)

local PROJECT_TABLE = 'project_terrain_edits'
local LAYER_CHUNK_BYTES = 6000
TerrainEditManager.EXPORT_KEY = 'terrainEdits'

function TerrainEditManager:__init()
	self.m_TableReady = false
	self.m_Seq = 0
	-- the server's per-level probe (TerrainEdits:ProbeLive): every client's toolbar shows it
	TerrainEdits.OnLiveChanged = function(p_Live)
		NetEvents:BroadcastLocal('MapEditor:TerrainServerLive', json.encode({ live = p_Live }))
	end
end

-- ---------------------------------------------------------------------------------------------
-- Clients

---Send p_Strokes to one player (or everyone), as a replace-the-layer message in chunks. The client
---reconciles: it applies what it lacks and reverts what is not listed (TerrainEdits:SetLayer).
function TerrainEditManager:SendLayer(p_Player, p_Strokes, p_Carry)
	self.m_Seq = self.m_Seq + 1

	local s_Chunks = {}
	local s_Current = {}
	local s_Bytes = 0

	for _, l_Stroke in ipairs(p_Strokes) do
		local s_Size = #(l_Stroke.dabs or '') + 96

		if s_Bytes + s_Size > LAYER_CHUNK_BYTES and #s_Current > 0 then
			table.insert(s_Chunks, s_Current)
			s_Current = {}
			s_Bytes = 0
		end

		table.insert(s_Current, l_Stroke)
		s_Bytes = s_Bytes + s_Size
	end

	table.insert(s_Chunks, s_Current)

	for i, l_Chunk in ipairs(s_Chunks) do
		local s_Payload = json.encode({ seq = self.m_Seq, part = i, parts = #s_Chunks, strokes = l_Chunk,
			carry = p_Carry == true, serverLive = TerrainEdits:IsLive() })

		if p_Player == nil then
			NetEvents:BroadcastLocal('MapEditor:TerrainLayer', s_Payload)
		else
			NetEvents:SendToLocal('MapEditor:TerrainLayer', p_Player, s_Payload)
		end
	end

	return #s_Chunks
end

---The whole layer to a joining client (ServerTransactionManager:OnClientReady, before the object sync).
---Sent even when empty: the client may still carry edits from a previous level or server.
function TerrainEditManager:SendLayerTo(p_Player)
	local s_Strokes = TerrainEdits:Strokes()
	self:SendLayer(p_Player, s_Strokes)

	if #s_Strokes > 0 then
		m_Logger:Write("Sent " .. #s_Strokes .. " terrain stroke(s) to " .. tostring(p_Player.name))
	end

	return #s_Strokes
end

-- ---------------------------------------------------------------------------------------------
-- Project rows

function TerrainEditManager:CreateTable()
	if self.m_TableReady then
		return true
	end

	pcall(function() SQL:Open() end)

	if not SQL:Query('CREATE TABLE IF NOT EXISTS ' .. PROJECT_TABLE .. ' (id INTEGER PRIMARY KEY AUTOINCREMENT, ' ..
		'header_id INTEGER, stroke_index INTEGER, stroke_id TEXT, op TEXT, author TEXT, dabs TEXT);') then
		m_Logger:Error('Failed to create ' .. PROJECT_TABLE .. ': ' .. tostring(SQL:Error()))
		return false
	end

	self.m_TableReady = true

	return true
end

---Replace a project's rows with p_Strokes (default: the live layer).
---@return integer saved
function TerrainEditManager:WriteProject(p_HeaderId, p_Strokes)
	if not self:CreateTable() then
		return 0
	end

	SQL:Query('DELETE FROM ' .. PROJECT_TABLE .. ' WHERE header_id = ?', p_HeaderId)

	local s_Count = 0

	for i, l_Stroke in ipairs(p_Strokes or TerrainEdits:Strokes()) do
		local s_Ok, _, s_Err = TerrainEdits.ReadStroke(l_Stroke)

		if s_Ok == nil then
			m_Logger:Error('Not saving terrain stroke ' .. tostring(l_Stroke.id) .. ': ' .. tostring(s_Err))
		elseif not SQL:Query('INSERT INTO ' .. PROJECT_TABLE .. ' (header_id, stroke_index, stroke_id, op, author, dabs) VALUES (?, ?, ?, ?, ?, ?)',
			p_HeaderId, i, tostring(l_Stroke.id), tostring(l_Stroke.op or 'raise'), tostring(l_Stroke.author or ''), l_Stroke.dabs) then
			m_Logger:Error('Could not save terrain stroke ' .. tostring(l_Stroke.id) .. ': ' .. tostring(SQL:Error()))
		else
			s_Count = s_Count + 1
		end
	end

	return s_Count
end

function TerrainEditManager:SaveIntoProject(p_HeaderId)
	local s_Count = self:WriteProject(p_HeaderId, nil)

	if s_Count > 0 then
		m_Logger:Write('Saved ' .. s_Count .. ' terrain stroke(s) into project ' .. tostring(p_HeaderId))
	end

	return s_Count
end

---@return table[] strokes in their saved order (empty for projects without terrain edits)
function TerrainEditManager:ReadProject(p_HeaderId)
	local s_Strokes = {}

	if p_HeaderId == nil or not self:CreateTable() then
		return s_Strokes
	end

	local s_Rows = SQL:Query('SELECT stroke_index, stroke_id, op, author, dabs FROM ' .. PROJECT_TABLE ..
		' WHERE header_id = ? ORDER BY stroke_index ASC', p_HeaderId) or {}

	for _, l_Row in ipairs(s_Rows) do
		table.insert(s_Strokes, { id = l_Row.stroke_id, op = l_Row.op, author = l_Row.author, dabs = l_Row.dabs })
	end

	return s_Strokes
end

function TerrainEditManager:DeleteProject(p_HeaderId)
	if self:CreateTable() then
		SQL:Query('DELETE FROM ' .. PROJECT_TABLE .. ' WHERE header_id = ?', p_HeaderId)
	end
end

---A project is about to load (ProjectManager:LoadProject, before the level restart): its strokes
---become the layer NOW, on the server and on every client in the game, and ride the level reload
---(the engine re-applies them to the new level's terrain; see TerrainEdits:CarryIntoNextLevel).
function TerrainEditManager:CarryForProject(p_HeaderId)
	local s_Strokes = self:ReadProject(p_HeaderId)
	local s_Applied, s_Reverted, s_Failed = TerrainEdits:CarryIntoNextLevel(s_Strokes)

	if #s_Strokes > 0 or s_Reverted > 0 then
		m_Logger:Write('Project ' .. tostring(p_HeaderId) .. ': terrain layer of ' .. #s_Strokes .. ' stroke(s) carried ' ..
			'into the reload (' .. s_Applied .. ' applied, ' .. s_Reverted .. ' reverted, ' .. s_Failed .. ' failed)')
	end

	self:SendLayer(nil, TerrainEdits:Strokes(), true)

	return #s_Strokes
end

---A project finished loading its level (ProjectManager, PendingProjectLoad): its strokes become the
---layer on the server now, and on every client that is already in (clients joining later get it
---in their ClientReady handshake). Runs before the object commands are queued.
function TerrainEditManager:LoadForProject(p_HeaderId)
	local s_Strokes = self:ReadProject(p_HeaderId)
	local s_Applied, s_Reverted, s_Failed = TerrainEdits:SetLayer(s_Strokes)

	if #s_Strokes > 0 or s_Reverted > 0 then
		m_Logger:Write('Project ' .. tostring(p_HeaderId) .. ': terrain layer of ' .. #s_Strokes .. ' stroke(s) (' ..
			s_Applied .. ' applied, ' .. s_Reverted .. ' reverted, ' .. s_Failed .. ' failed)')
	end

	self:SendLayer(nil, TerrainEdits:Strokes())

	return #s_Strokes
end

-- ---------------------------------------------------------------------------------------------
-- Export / import (the project JSON)

---Adds the project's strokes to an exported project table ({ header, data } -> + terrainEdits).
---Projects without terrain edits export exactly as before (no key).
function TerrainEditManager:AddToExport(p_ProjectSave, p_HeaderId)
	if p_ProjectSave == nil then
		return p_ProjectSave
	end

	local s_Strokes = self:ReadProject(p_HeaderId)

	if #s_Strokes > 0 then
		p_ProjectSave[TerrainEditManager.EXPORT_KEY] = s_Strokes
	end

	return p_ProjectSave
end

---Stores an imported project's strokes (if it has any) under its new header id.
function TerrainEditManager:ImportInto(p_HeaderId, p_ProjectSave)
	local s_Strokes = p_ProjectSave and p_ProjectSave[TerrainEditManager.EXPORT_KEY]

	if p_HeaderId == nil or type(s_Strokes) ~= 'table' then
		return 0
	end

	return self:WriteProject(p_HeaderId, s_Strokes)
end

TerrainEditManager = TerrainEditManager()

return TerrainEditManager
