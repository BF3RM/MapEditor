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
---    a project loads -- BEFORE the level reload (CarryForProject), so the engine applies it to the new
---    level's terrain as soon as that loads (TerrainEdits.lua, header); the after-load SetLayer
---    (LoadForProject) then only reconciles and tells clients the layer;
---  * the layer rides along in the exported project JSON ("terrainEdits") and comes back on import;
---  * MapEditor:TerrainRequest from the WebUI (through the client) is answered here, by kind. Other
---    modules add kinds with RegisterRequest.
---
---If the server's per-level probe ever measures its terrain as FROZEN (TerrainEdits.lua, header), what
---the server's physics has can no longer change on that level. Then:
---  * the layer clients are sent is the frozen one -- what the server's physics really has -- so every
---    player sees the terrain soldiers, vehicles and bullets collide with;
---  * a project loaded meanwhile keeps its own strokes as the PROJECT layer (m_ProjectLayer): saved with
---    the project, exported, and applied when the server next starts with that project
---    (ProjectManager:ArmBootProject), but not shown, because it is not what the server has;
---  * every client is told (MapEditor:TerrainServerStatus) and its toolbar says why and what to do.
TerrainEditManager = class 'TerrainEditManager'

local m_Logger = Logger("TerrainEditManager", true)

local PROJECT_TABLE = 'project_terrain_edits'
-- Columns added after the first release of the table: stroke fields of paint, color, material and heightmap strokes.
local EXTRA_COLUMNS = { layer = 'INTEGER', color = 'TEXT', material = 'INTEGER', source = 'TEXT' }
TerrainEditManager.EXPORT_KEY = 'terrainEdits'

function TerrainEditManager:__init()
	self.m_TableReady = false
	-- the loaded project's strokes when they differ from what this (frozen) server has; nil: the same
	self.m_ProjectLayer = nil
	-- [kind] = function(player, args, reply): MapEditor:TerrainRequest handlers (RegisterRequest)
	self.m_Requests = {}
	-- the server's per-level probe (TerrainEdits:ProbeLive): every client's toolbar shows it
	TerrainEdits.OnLiveChanged = function(p_Live)
		self:SendStatus(nil)
	end

	NetEvents:Subscribe('MapEditor:TerrainRequest', self, self.OnRequest)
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

---Send p_Strokes to one player (or everyone), as a replace-the-layer message. The client reconciles: it applies
---what it lacks and reverts what is not listed (TerrainEdits:SetLayer).
function TerrainEditManager:SendLayer(p_Player, p_Strokes, p_Carry)
	local s_Payload = json.encode({ strokes = p_Strokes, carry = p_Carry == true })

	if p_Player == nil then
		NetEvents:BroadcastLocal('MapEditor:TerrainLayer', s_Payload)
	else
		NetEvents:SendToLocal('MapEditor:TerrainLayer', p_Player, s_Payload)
	end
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
-- WebUI requests (MapEditor:TerrainRequest { id, kind, ... } -> MapEditor:TerrainReply { id, reply })

---Adds a request kind. p_Handler(player, args, reply) answers by calling reply(table) once, now or later.
---For 'info' the fields given to reply are merged over the live part this manager fills (Info); terrain
---fields are added to the engine's terrain, never replace it.
function TerrainEditManager:RegisterRequest(p_Kind, p_Handler)
	self.m_Requests[p_Kind] = p_Handler
end

function TerrainEditManager:OnRequest(p_Player, p_Json)
	local s_Ok, s_Request = pcall(function() return json.decode(p_Json) end)

	if not s_Ok or type(s_Request) ~= 'table' or s_Request.id == nil then
		m_Logger:Error('TerrainRequest from ' .. tostring(p_Player.name) .. ': undecodable request')
		return
	end

	local s_Name = p_Player.name
	local s_Replied = false
	local function Reply(p_Reply)
		if s_Replied then
			return
		end

		s_Replied = true
		local s_Player = PlayerManager:GetPlayerByName(s_Name)

		if s_Player ~= nil then
			NetEvents:SendToLocal('MapEditor:TerrainReply', s_Player, json.encode({ id = s_Request.id, reply = p_Reply }))
		end
	end

	local s_Kind = tostring(s_Request.kind)
	local s_Handler = self.m_Requests[s_Kind]

	local s_HandlerReply = Reply

	if s_Kind == 'info' then
		local s_Info = self:Info()

		if s_Handler == nil then
			Reply(s_Info)
			return
		end

		s_HandlerReply = function(p_Extra)
			for l_Key, l_Value in pairs(p_Extra or {}) do
				if l_Key ~= 'terrain' then
					s_Info[l_Key] = l_Value
				elseif type(l_Value) == 'table' and type(s_Info.terrain) == 'table' then
					-- adds to what the engine reports; a level without loaded terrain stays without
					for l_Field, l_FieldValue in pairs(l_Value) do
						s_Info.terrain[l_Field] = l_FieldValue
					end
				end
			end

			Reply(s_Info)
		end
	elseif s_Handler == nil then
		Reply({ ok = false, message = 'unknown terrain request "' .. s_Kind .. '"' })
		return
	end

	local s_Ran, s_Err = pcall(s_Handler, p_Player, s_Request, s_HandlerReply)

	if not s_Ran then
		m_Logger:Error('TerrainRequest ' .. s_Kind .. ' failed: ' .. tostring(s_Err))
		Reply({ ok = false, message = 'terrain request ' .. s_Kind .. ' failed: ' .. tostring(s_Err) })
	end
end

---The live part of the 'info' reply: the loaded terrain as the server's engine has it, and the live state.
function TerrainEditManager:Info()
	local s_Terrain = TerrainEdits:TerrainInfo()
	local s_Reason = 'native terrain tools are not available'
	local s_Info = {
		ok = true,
		terrain = json.null,
		status = self:Status(),
		layers = {},
		heightmap = { export = false, import = false },
		paint = false,
		material = false,
		color = false,
		reasons = { export = s_Reason, import = s_Reason, paint = s_Reason, material = s_Reason, color = s_Reason },
	}

	if s_Terrain ~= nil then
		s_Info.terrain = {
			bounds = { s_Terrain.minX, s_Terrain.minZ, s_Terrain.maxX, s_Terrain.maxZ },
			minHeight = 0,
			maxHeight = s_Terrain.worldSizeY,
			sampleSpacing = s_Terrain.sampleSpacing,
			heightScale = s_Terrain.heightScale,
		}
	end

	return s_Info
end

-- ---------------------------------------------------------------------------------------------
-- Project rows

function TerrainEditManager:CreateTable()
	if self.m_TableReady then
		return true
	end

	pcall(function() SQL:Open() end)

	if not SQL:Query('CREATE TABLE IF NOT EXISTS ' .. PROJECT_TABLE .. ' (id INTEGER PRIMARY KEY AUTOINCREMENT, ' ..
		'header_id INTEGER, stroke_index INTEGER, stroke_id TEXT, op TEXT, author TEXT, dabs TEXT, layer INTEGER, ' ..
		'color TEXT, material INTEGER, source TEXT);') then
		m_Logger:Error('Failed to create ' .. PROJECT_TABLE .. ': ' .. tostring(SQL:Error()))
		return false
	end

	for l_Name, l_Type in pairs(EXTRA_COLUMNS) do
		if not SQL:Query('SELECT ' .. l_Name .. ' FROM ' .. PROJECT_TABLE .. ' LIMIT 0') and
			not SQL:Query('ALTER TABLE ' .. PROJECT_TABLE .. ' ADD COLUMN ' .. l_Name .. ' ' .. l_Type) then
			m_Logger:Error('Failed to add ' .. PROJECT_TABLE .. '.' .. l_Name .. ': ' .. tostring(SQL:Error()))
			return false
		end
	end

	self.m_TableReady = true

	return true
end

---Replace a project's rows with p_Strokes (default: the live layer).
---@return boolean ok, string|nil error
function TerrainEditManager:WriteProject(p_HeaderId, p_Strokes)
	if not self:CreateTable() then
		return false, 'Could not create the terrain edit table'
	end

	if not SQL:Query('DELETE FROM ' .. PROJECT_TABLE .. ' WHERE header_id = ?', p_HeaderId) then
		m_Logger:Error('Could not clear the terrain strokes of project ' .. tostring(p_HeaderId) .. ': ' .. tostring(SQL:Error()))
		return false, 'Could not store the terrain edits'
	end

	for i, l_Stroke in ipairs(p_Strokes or TerrainEdits:Strokes()) do
		local s_Stroke, _, s_Err = TerrainEdits.ReadStroke(l_Stroke)

		if s_Stroke == nil then
			m_Logger:Error('Invalid terrain stroke ' .. tostring(l_Stroke.id) .. ': ' .. tostring(s_Err))
			return false, 'Terrain stroke ' .. tostring(l_Stroke.id) .. ' is invalid: ' .. tostring(s_Err)
		end

		if not self:InsertStroke(p_HeaderId, i, s_Stroke, l_Stroke.author) then
			m_Logger:Error('Could not save terrain stroke ' .. tostring(l_Stroke.id) .. ': ' .. tostring(SQL:Error()))
			return false, 'Could not store the terrain edits'
		end
	end

	return true
end

-- SQL:Query binds nil as NULL, so strokes without layer, color, material or source share this insert.
function TerrainEditManager:InsertStroke(p_HeaderId, p_Index, p_Stroke, p_Author)
	return SQL:Query('INSERT INTO ' .. PROJECT_TABLE .. ' (header_id, stroke_index, stroke_id, op, author, dabs, layer, ' ..
		'color, material, source) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)', p_HeaderId, p_Index, p_Stroke.id, p_Stroke.op,
		tostring(p_Author or ''), p_Stroke.dabs, p_Stroke.layer, p_Stroke.color, p_Stroke.material,
		p_Stroke.source) ~= nil
end

---@return boolean ok, string|nil error
function TerrainEditManager:SaveIntoProject(p_HeaderId)
	local s_Strokes = self:ProjectStrokes()
	local s_Ok, s_Err = self:WriteProject(p_HeaderId, s_Strokes)

	if s_Ok and #s_Strokes > 0 then
		m_Logger:Write('Saved ' .. #s_Strokes .. ' terrain stroke(s) into project ' .. tostring(p_HeaderId))
	end

	return s_Ok, s_Err
end

---@return table[] strokes in their saved order (empty for projects without terrain edits)
function TerrainEditManager:ReadProject(p_HeaderId)
	local s_Strokes = {}

	if p_HeaderId == nil or not self:CreateTable() then
		return s_Strokes
	end

	local s_Rows = SQL:Query('SELECT stroke_index, stroke_id, op, author, dabs, layer, color, material, source FROM ' ..
		PROJECT_TABLE .. ' WHERE header_id = ? ORDER BY stroke_index ASC', p_HeaderId) or {}

	for _, l_Row in ipairs(s_Rows) do
		table.insert(s_Strokes, { id = l_Row.stroke_id, op = l_Row.op, author = l_Row.author, dabs = l_Row.dabs,
			layer = l_Row.layer, color = l_Row.color, material = l_Row.material, source = l_Row.source })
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
---(see TerrainEdits:CarryIntoNextLevel).
function TerrainEditManager:CarryForProject(p_HeaderId)
	local s_Strokes = self:ReadProject(p_HeaderId)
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

---A Test Build is about to reload the level with the built terrain, which already holds the layer's height
---strokes. The engine carries an empty layer into that level on the server and every client, so nothing
---applies twice. The strokes stay the project's layer (ProjectStrokes, saves, status projectCount) until the
---next project load brings them back.
function TerrainEditManager:CarryEmptyForTestBuild()
	local s_Strokes = self:ProjectStrokes()
	TerrainEdits:CarryIntoNextLevel({})
	self.m_ProjectLayer = #s_Strokes > 0 and s_Strokes or nil

	self:SendLayer(nil, {}, true)
	self:SendStatus(nil)

	m_Logger:Write('Test Build: ' .. #s_Strokes .. ' terrain stroke(s) kept with the project, none carried into the built level')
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
---@return boolean ok, string|nil error
function TerrainEditManager:ImportInto(p_HeaderId, p_ProjectSave)
	local s_Strokes = p_ProjectSave and p_ProjectSave[TerrainEditManager.EXPORT_KEY]

	if p_HeaderId == nil or type(s_Strokes) ~= 'table' then
		return true
	end

	return self:WriteProject(p_HeaderId, s_Strokes)
end

TerrainEditManager = TerrainEditManager()

return TerrainEditManager
