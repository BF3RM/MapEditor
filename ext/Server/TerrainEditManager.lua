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
---    a project loads -- BEFORE the level reload (CarryForProject): VU carries the edits that exist when
---    a level goes down into the next one, and freezes TerrainEditing on a level whose load kept
---    resources (TerrainEdits.lua, header), so a project load with terrain asks for a FULL reload and
---    the after-load SetLayer (LoadForProject) applies what the reload could not carry;
---  * the layer rides along in the exported project JSON ("terrainEdits") and comes back on import.
---
---Big layers go out in several NetEvents (LAYER_CHUNK_BYTES): a reliable NetEvent is limited to
---~8 KB, and one save can hold hundreds of strokes.
---
---On a level whose load kept resources the terrain is FROZEN (TerrainEdits.lua, header): what the
---server's physics has can no longer change until the next full load. Then:
---  * the layer clients are sent is the frozen one -- what the server's physics really has -- so every
---    player sees the terrain soldiers, vehicles and bullets collide with;
---  * a project loaded meanwhile keeps its own strokes as the PROJECT layer (m_ProjectLayer): saved with
---    the project, exported, and applied on the next full load of the level (a project load asks for
---    one) or server start, but not shown, because it is not what the server has;
---  * every client is told (MapEditor:TerrainServerStatus) and its toolbar says why and what to do.
TerrainEditManager = class 'TerrainEditManager'

local m_Logger = Logger("TerrainEditManager", true)

local PROJECT_TABLE = 'project_terrain_edits'
local LAYER_CHUNK_BYTES = 6000
TerrainEditManager.EXPORT_KEY = 'terrainEdits'

function TerrainEditManager:__init()
	self.m_TableReady = false
	self.m_Seq = 0
	-- the loaded project's strokes when they differ from what this (frozen) server has; nil: the same
	self.m_ProjectLayer = nil
	-- the server's per-level probe (TerrainEdits:ProbeLive): every client's toolbar shows it
	TerrainEdits.OnLiveChanged = function(p_Live)
		self:SendStatus(nil)
	end
end

---The server's terrain state, for every client's toolbar: { live, frozen, levelLoads, count,
---projectCount (strokes of the loaded project when they are not what the server has), boot }
function TerrainEditManager:Status()
	local s_Status = TerrainEdits:Status()

	if self.m_ProjectLayer ~= nil then
		s_Status.projectCount = #self.m_ProjectLayer
	end

	s_Status.boot = ProjectManager ~= nil and ProjectManager.GetBootProject ~= nil and ProjectManager:GetBootProject() or nil
	s_Status.project = ProjectManager ~= nil and ProjectManager.m_CurrentProjectHeader ~= nil and
		ProjectManager.m_CurrentProjectHeader.id or nil

	return s_Status
end

---MapEditor:TerrainServerStatus to one player, or everyone.
function TerrainEditManager:SendStatus(p_Player)
	local s_Json = json.encode(self:Status())

	if p_Player == nil then
		NetEvents:BroadcastLocal('MapEditor:TerrainServerStatus', s_Json)
	else
		NetEvents:SendToLocal('MapEditor:TerrainServerStatus', p_Player, s_Json)
	end
end

---The strokes a save of the loaded project must hold: its own layer when the server is frozen on
---another one, else what the server has.
function TerrainEditManager:ProjectStrokes()
	return self.m_ProjectLayer or TerrainEdits:Strokes()
end

---p_Strokes become the loaded project's layer: in the terrain when this server can still change it,
---else kept as the project layer (pending a server start with this project).
---@return integer applied, integer reverted, integer failed
function TerrainEditManager:TakeProjectLayer(p_Strokes, p_Carry)
	local s_Applied, s_Reverted, s_Failed

	if TerrainEdits:IsFrozen() then
		s_Applied, s_Reverted, s_Failed = 0, 0, 0
		self.m_ProjectLayer = (not TerrainEdits:SameLayer(p_Strokes)) and p_Strokes or nil

		if self.m_ProjectLayer ~= nil then
			m_Logger:Warning('The project has ' .. #p_Strokes .. ' terrain stroke(s) this server cannot apply: its terrain ' ..
				'is frozen with ' .. TerrainEdits:Count() .. ' (' .. TerrainEdits:FrozenError() .. '). They are kept with ' ..
				'the project; arm the project for the next server start (the Terrain toolbar) and restart the server to apply them.')
		end
	else
		self.m_ProjectLayer = nil

		if p_Carry then
			s_Applied, s_Reverted, s_Failed = TerrainEdits:CarryIntoNextLevel(p_Strokes)
		else
			s_Applied, s_Reverted, s_Failed = TerrainEdits:SetLayer(p_Strokes)
		end
	end

	return s_Applied, s_Reverted, s_Failed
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
			carry = p_Carry == true })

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
	self:SendStatus(p_Player)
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
	local s_Count = self:WriteProject(p_HeaderId, self:ProjectStrokes())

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

	-- Terrain on either side of the load: the reload must be a full one, or the level it brings is
	-- frozen (TerrainEdits.lua) and the project's terrain could neither go in nor be edited there.
	if #s_Strokes > 0 or TerrainEdits:Count() > 0 or self.m_ProjectLayer ~= nil then
		BundleManager:RequestFullReload("project " .. tostring(p_HeaderId) .. " has terrain edits")
	end

	local s_Applied, s_Reverted, s_Failed = self:TakeProjectLayer(s_Strokes, true)

	if (#s_Strokes > 0 or (s_Reverted or 0) > 0) and self.m_ProjectLayer == nil then
		m_Logger:Write('Project ' .. tostring(p_HeaderId) .. ': terrain layer of ' .. #s_Strokes .. ' stroke(s) carried ' ..
			'into the reload (' .. s_Applied .. ' applied, ' .. s_Reverted .. ' reverted, ' .. s_Failed .. ' failed)')
	end

	-- Clients carry what the server has: on a frozen server that is the frozen layer, not the project's.
	self:SendLayer(nil, TerrainEdits:Strokes(), true)
	self:SendStatus(nil)

	return #s_Strokes
end

---A project finished loading its level (ProjectManager, PendingProjectLoad): its strokes become the
---layer on the server now, and on every client that is already in (clients joining later get it
---in their ClientReady handshake). Runs before the object commands are queued.
function TerrainEditManager:LoadForProject(p_HeaderId)
	local s_Strokes = self:ReadProject(p_HeaderId)
	local s_Applied, s_Reverted, s_Failed = self:TakeProjectLayer(s_Strokes, false)

	if (#s_Strokes > 0 or s_Reverted > 0) and self.m_ProjectLayer == nil then
		m_Logger:Write('Project ' .. tostring(p_HeaderId) .. ': terrain layer of ' .. #s_Strokes .. ' stroke(s) (' ..
			s_Applied .. ' applied, ' .. s_Reverted .. ' reverted, ' .. s_Failed .. ' failed)')
	end

	self:SendLayer(nil, TerrainEdits:Strokes())
	self:SendStatus(nil)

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
