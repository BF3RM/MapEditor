---@class VehiclePartManager
---Server side of vehicle PARTS (ext/Shared/Modules/VehicleParts.lua says what a part is and how it
---reaches the engine).
---
---Owns: the layer edits (each one a new layer version), applying them on the server, publishing them
---to every client and waiting for their acknowledgement, respawning the editor's instances of the
---vehicle once every realm holds the new chassis, sending the layer to a joining client, and the
---project rows (table project_vehicle_parts) that make parts survive a save and a level reload.
---
---Order of an edit, and why:
---  1. server applies (ReplaceInstance of its chassis) -- new server spawns now carry the parts;
---  2. every client is sent the entry and applies it, and acknowledges;
---  3. only then are the instances respawned. A ghost of a vehicle whose chassis has N components on
---     the server and N-1 on the client is the inconsistency this ordering exists to prevent.
---A client that does not answer within ACK_TIMEOUT is logged by name and the respawn goes ahead.
VehiclePartManager = class 'VehiclePartManager'

local m_Logger = Logger('VehiclePartManager', true)

local PROJECT_TABLE = 'project_vehicle_parts'
local ACK_TIMEOUT = 5.0

local function Upper(p_Guid)
	return tostring(p_Guid):upper()
end

local function DeepCopy(p_T)
	if type(p_T) ~= 'table' then
		return p_T
	end

	local s_Out = {}

	for k, v in pairs(p_T) do
		s_Out[k] = DeepCopy(v)
	end

	return s_Out
end

function VehiclePartManager:__init()
	self.m_Seq = 0
	---[seq] = { pending = {playerName = true}, waited = seconds, bpGuid, sender }
	self.m_Waiting = {}
	self.m_TableReady = false

	NetEvents:Subscribe('MapEditor:VehiclePartsAck', self, self.OnAck)
	NetEvents:Subscribe('VehiclePartManager:Edit', self, self.OnNetEdit)
	NetEvents:Subscribe('VehiclePartManager:Describe', self, self.OnNetDescribe)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
end

-- ---------------------------------------------------------------------------------------------
-- Edits

---The blueprint reference of a vehicle by name or guid (only loaded blueprints can carry parts).
function VehiclePartManager:ResolveVehicle(p_Ref)
	local s_Name, s_Guid, s_Partition

	if type(p_Ref) == 'table' then
		s_Name, s_Guid, s_Partition = p_Ref.name, p_Ref.instanceGuid, p_Ref.partitionGuid
	else
		s_Name = tostring(p_Ref)
	end

	if s_Guid == nil and s_Name ~= nil then
		for l_Guid, l_Bp in pairs(InstanceParser.m_Blueprints or {}) do
			if l_Bp ~= nil and l_Bp.name == s_Name then
				s_Guid = l_Guid
				s_Partition = l_Bp.partitionGuid
				break
			end
		end
	end

	if s_Guid == nil then
		return nil, 'no loaded blueprint ' .. tostring(s_Name)
	end

	if s_Partition == nil and InstanceParser.m_Blueprints ~= nil and InstanceParser.m_Blueprints[tostring(s_Guid)] ~= nil then
		s_Partition = InstanceParser.m_Blueprints[tostring(s_Guid)].partitionGuid
		s_Name = s_Name or InstanceParser.m_Blueprints[tostring(s_Guid)].name
	end

	if s_Partition == nil then
		local s_Bp = nil
		pcall(function() s_Bp = ResourceManager:SearchForInstanceByGuid(Guid(tostring(s_Guid))) end)
		pcall(function() s_Partition = tostring(s_Bp.partitionGuid) end)
		pcall(function() s_Name = s_Name or s_Bp.name end)
	end

	return { name = s_Name, instanceGuid = Upper(s_Guid), partitionGuid = Upper(s_Partition) }, nil
end

---Apply ops to one vehicle's part list, as ONE new version.
---  add    { part = { key?, label?, typeName? | source = {partitionGuid, instanceGuid}, transform?, edits? }, index? }
---  remove { key }
---  move   { key, index }
---  set    { key, transform? , edits? (replaces the part's edits), label? }
---  edit   { key, chain }          (appends one override chain to the part's edits)
---  clear  {}
---@return table|nil entry, string|nil err
function VehiclePartManager:Edit(p_Vehicle, p_Ops, p_Sender)
	local s_Ref, s_Err = self:ResolveVehicle(p_Vehicle)

	if s_Ref == nil then
		return nil, s_Err
	end

	local s_Old = VehicleParts:GetEntry(s_Ref.instanceGuid)
	local s_Entry = DeepCopy(s_Old) or { name = s_Ref.name, instanceGuid = s_Ref.instanceGuid,
		partitionGuid = s_Ref.partitionGuid, version = 0, parts = {} }
	s_Entry.parts = s_Entry.parts or {}

	local function Find(p_Key)
		for i, l_Part in ipairs(s_Entry.parts) do
			if tostring(l_Part.key) == tostring(p_Key) then
				return i, l_Part
			end
		end
	end

	for _, l_Op in ipairs(p_Ops or {}) do
		local s_Kind = l_Op.op

		if s_Kind == 'add' then
			local s_Part = DeepCopy(l_Op.part or {})

			if s_Part.source == nil and s_Part.typeName == nil then
				return nil, 'a part needs a source component or a typeName'
			end

			s_Part.key = tostring(s_Part.key or GenerateGuid())

			if Find(s_Part.key) then
				return nil, 'duplicate part key ' .. s_Part.key
			end

			table.insert(s_Entry.parts, math.min(tonumber(l_Op.index) or (#s_Entry.parts + 1), #s_Entry.parts + 1), s_Part)
		elseif s_Kind == 'remove' then
			local i = Find(l_Op.key)

			if i == nil then
				return nil, 'no part ' .. tostring(l_Op.key)
			end

			table.remove(s_Entry.parts, i)
		elseif s_Kind == 'move' then
			local i, s_Part = Find(l_Op.key)

			if i == nil then
				return nil, 'no part ' .. tostring(l_Op.key)
			end

			table.remove(s_Entry.parts, i)
			table.insert(s_Entry.parts, math.max(1, math.min(tonumber(l_Op.index) or 1, #s_Entry.parts + 1)), s_Part)
		elseif s_Kind == 'set' or s_Kind == 'edit' then
			local _, s_Part = Find(l_Op.key)

			if s_Part == nil then
				return nil, 'no part ' .. tostring(l_Op.key)
			end

			if s_Kind == 'edit' then
				s_Part.edits = s_Part.edits or {}
				s_Part.edits[#s_Part.edits + 1] = DeepCopy(l_Op.chain)
			else
				if l_Op.transform ~= nil then s_Part.transform = DeepCopy(l_Op.transform) end
				if l_Op.edits ~= nil then s_Part.edits = DeepCopy(l_Op.edits) end
				if l_Op.label ~= nil then s_Part.label = tostring(l_Op.label) end
			end
		elseif s_Kind == 'clear' then
			s_Entry.parts = {}
		else
			return nil, 'unknown op ' .. tostring(s_Kind)
		end
	end

	s_Entry.version = (tonumber(s_Entry.version) or 0) + 1

	return self:Commit(s_Entry, s_Old, p_Sender)
end

---Apply an entry on the server (restoring the previous one if it does not build), publish it, and
---arrange the respawn once the clients have it.
function VehiclePartManager:Commit(p_Entry, p_Old, p_Sender)
	local s_Ok, s_Err, s_Info = VehicleParts:SetEntry(p_Entry)

	if not s_Ok then
		-- Leave the engine and the layer as they were.
		if p_Old ~= nil then
			VehicleParts:SetEntry(p_Old)
		else
			VehicleParts:SetEntry({ instanceGuid = p_Entry.instanceGuid, partitionGuid = p_Entry.partitionGuid,
				name = p_Entry.name, parts = {} })
		end

		return nil, s_Err
	end

	self:Publish(p_Entry, p_Sender)

	return p_Entry, nil, s_Info
end

function VehiclePartManager:Publish(p_Entry, p_Sender)
	self.m_Seq = self.m_Seq + 1

	local s_Pending = {}
	local s_Any = false

	for _, l_Player in pairs(PlayerManager:GetPlayers()) do
		if l_Player ~= nil and l_Player.onlineId ~= 0 then
			s_Pending[l_Player.name] = true
			s_Any = true
		end
	end

	self.m_Waiting[self.m_Seq] = { pending = s_Pending, waited = 0, bpGuid = p_Entry.instanceGuid, sender = p_Sender }

	local s_Payload = { seq = self.m_Seq, entry = p_Entry }

	if (p_Entry.parts == nil or #p_Entry.parts == 0) then
		s_Payload.entry = { name = p_Entry.name, instanceGuid = p_Entry.instanceGuid,
			partitionGuid = p_Entry.partitionGuid, version = p_Entry.version, parts = {} }
	end

	NetEvents:Broadcast('MapEditor:VehicleParts', json.encode(s_Payload))

	if not s_Any then
		self:FinishWait(self.m_Seq)
	end
end

function VehiclePartManager:OnAck(p_Player, p_Json)
	local s_Ack = type(p_Json) == 'string' and json.decode(p_Json) or p_Json

	if s_Ack == nil or s_Ack.seq == nil then
		return
	end

	for l_Key, l_Result in pairs(s_Ack.results or {}) do
		if l_Result ~= 'ok' then
			m_Logger:Error('client ' .. tostring(p_Player.name) .. ' could not apply the parts of ' ..
				tostring(l_Key) .. ': ' .. tostring(l_Result))
		end
	end

	local s_Wait = self.m_Waiting[tonumber(s_Ack.seq)]

	if s_Wait ~= nil then
		s_Wait.pending[p_Player.name] = nil

		if next(s_Wait.pending) == nil then
			self:FinishWait(tonumber(s_Ack.seq))
		end
	end
end

function VehiclePartManager:OnEngineUpdate(p_Delta)
	for l_Seq, l_Wait in pairs(self.m_Waiting) do
		l_Wait.waited = l_Wait.waited + p_Delta

		if l_Wait.waited > ACK_TIMEOUT then
			local s_Names = {}

			for l_Name, _ in pairs(l_Wait.pending) do
				s_Names[#s_Names + 1] = l_Name
			end

			m_Logger:Warning('no parts acknowledgement from ' .. table.concat(s_Names, ', ') .. ' after ' ..
				ACK_TIMEOUT .. ' s; respawning anyway')
			self:FinishWait(l_Seq)
		end
	end
end

function VehiclePartManager:FinishWait(p_Seq)
	local s_Wait = self.m_Waiting[p_Seq]
	self.m_Waiting[p_Seq] = nil

	if s_Wait ~= nil and ME_CONFIG.VEHICLE_PART_RESPAWN ~= false then
		self:RespawnInstances(s_Wait.bpGuid, s_Wait.sender)
	end
end

---Delete + respawn (same guid, same transform) every editor instance of the vehicle, so it is built
---from the chassis every realm now holds. Vehicles that came with the level keep theirs until they
---next spawn.
function VehiclePartManager:RespawnInstances(p_BpGuid, p_Sender)
	local s_Deletes, s_Spawns = {}, {}

	for _, l_GO in pairs(GameObjectManager.m_GameObjects) do
		if l_GO ~= nil and not l_GO.isDeleted and l_GO.origin == GameObjectOriginType.Custom and
			l_GO.blueprintCtrRef ~= nil and Upper(l_GO.blueprintCtrRef.instanceGuid) == Upper(p_BpGuid) then
			local s_Data = l_GO:GetGameObjectTransferData()
			s_Data.gameEntities = nil
			s_Data.isDeleted = false

			s_Deletes[#s_Deletes + 1] = {
				type = CommandActionType.DeleteGameObjectCommand,
				sender = p_Sender or 'vehicleparts',
				gameObjectTransferData = { guid = tostring(l_GO.guid) },
			}
			s_Spawns[#s_Spawns + 1] = {
				type = CommandActionType.SpawnGameObjectCommand,
				sender = p_Sender or 'vehicleparts',
				gameObjectTransferData = s_Data,
			}
		end
	end

	if #s_Deletes > 0 then
		ServerTransactionManager:QueueCommands(s_Deletes)
		ServerTransactionManager:QueueCommands(s_Spawns)
		m_Logger:Write('respawning ' .. #s_Deletes .. ' instance(s) of ' .. tostring(p_BpGuid))
	end

	return #s_Deletes
end

-- ---------------------------------------------------------------------------------------------
-- Join

---The whole layer to a joining client (ServerTransactionManager's ClientReady handshake, before the
---object sync).
function VehiclePartManager:SendLayerTo(p_Player)
	local s_Entries = VehicleParts:Entries()

	if next(s_Entries) == nil then
		return 0
	end

	self.m_Seq = self.m_Seq + 1
	NetEvents:SendTo('MapEditor:VehicleParts', p_Player, json.encode({ seq = self.m_Seq, entries = s_Entries }))

	return GetLength(s_Entries)
end

-- ---------------------------------------------------------------------------------------------
-- Project

function VehiclePartManager:CreateTable()
	if self.m_TableReady then
		return true
	end

	pcall(function() SQL:Open() end)

	if not SQL:Query('CREATE TABLE IF NOT EXISTS ' .. PROJECT_TABLE .. ' (id INTEGER PRIMARY KEY AUTOINCREMENT, ' ..
		'header_id INTEGER, blueprint_guid TEXT, blueprint_name TEXT, data TEXT);') then
		m_Logger:Error('Failed to create ' .. PROJECT_TABLE .. ': ' .. tostring(SQL:Error()))
		return false
	end

	self.m_TableReady = true

	return true
end

function VehiclePartManager:SaveIntoProject(p_HeaderId)
	if not self:CreateTable() then
		return 0
	end

	SQL:Query('DELETE FROM ' .. PROJECT_TABLE .. ' WHERE header_id = ?', p_HeaderId)

	local s_Count = 0

	for l_Key, l_Entry in pairs(VehicleParts:Entries()) do
		if not SQL:Query('INSERT INTO ' .. PROJECT_TABLE .. ' (header_id, blueprint_guid, blueprint_name, data) VALUES (?, ?, ?, ?)',
			p_HeaderId, l_Key, tostring(l_Entry.name), json.encode(l_Entry)) then
			m_Logger:Error('Could not save the parts of ' .. tostring(l_Entry.name) .. ': ' .. tostring(SQL:Error()))
		else
			s_Count = s_Count + 1
		end
	end

	return s_Count
end

function VehiclePartManager:ReadProject(p_HeaderId)
	local s_Layer = {}

	if not self:CreateTable() then
		return s_Layer
	end

	for _, l_Row in pairs(SQL:Query('SELECT blueprint_guid, data FROM ' .. PROJECT_TABLE .. ' WHERE header_id = ?', p_HeaderId) or {}) do
		local s_Ok, s_Entry = pcall(function() return json.decode(l_Row.data) end)

		if s_Ok and type(s_Entry) == 'table' then
			s_Layer[Upper(l_Row.blueprint_guid)] = s_Entry
		else
			m_Logger:Error('parts row for ' .. tostring(l_Row.blueprint_guid) .. ' does not decode')
		end
	end

	return s_Layer
end

---Adds the project's vehicle parts to an exported project table ({ header, data } -> + vehicleParts), in the
---shape tools/export_save.py writes. Projects without parts export without the key.
function VehiclePartManager:AddToExport(p_ProjectSave, p_HeaderId)
	if p_ProjectSave == nil or not self:CreateTable() then
		return p_ProjectSave
	end

	local s_Parts = {}

	for _, l_Row in ipairs(SQL:Query('SELECT blueprint_guid, blueprint_name, data FROM ' .. PROJECT_TABLE ..
		' WHERE header_id = ? ORDER BY id', p_HeaderId) or {}) do
		local s_Ok, s_Entry = pcall(function() return json.decode(l_Row.data) end)

		if s_Ok and type(s_Entry) == 'table' then
			s_Parts[#s_Parts + 1] = { blueprintGuid = l_Row.blueprint_guid, name = l_Row.blueprint_name, data = s_Entry }
		else
			m_Logger:Error('parts row for ' .. tostring(l_Row.blueprint_guid) .. ' does not decode')
		end
	end

	if #s_Parts > 0 then
		p_ProjectSave.vehicleParts = s_Parts
	end

	return p_ProjectSave
end

---Stores an imported project's vehicle parts (if it has any) under its new header id.
function VehiclePartManager:ImportInto(p_HeaderId, p_ProjectSave)
	if type(p_ProjectSave.vehicleParts) ~= 'table' or not self:CreateTable() then
		return
	end

	for _, l_Part in ipairs(p_ProjectSave.vehicleParts) do
		if type(l_Part.data) == 'table' and not SQL:Query('INSERT INTO ' .. PROJECT_TABLE ..
			' (header_id, blueprint_guid, blueprint_name, data) VALUES (?, ?, ?, ?)',
			p_HeaderId, l_Part.blueprintGuid, l_Part.name, json.encode(l_Part.data)) then
			m_Logger:Error('Could not import the parts of ' .. tostring(l_Part.name) .. ': ' .. tostring(SQL:Error()))
		end
	end
end

---A project is about to load (before its level reload): its parts become the layer now, so each
---vehicle partition gets them AT LOAD, before anything is built from it; a partition that stays
---mounted is replaced at Level:Loaded (VehicleParts). Clients get the layer in their join handshake
---and when it changes.
function VehiclePartManager:LoadForProject(p_HeaderId)
	local s_Layer = self:ReadProject(p_HeaderId)
	VehicleParts:SetLayer(s_Layer)
	self.m_Seq = self.m_Seq + 1
	NetEvents:Broadcast('MapEditor:VehicleParts', json.encode({ seq = self.m_Seq, entries = s_Layer }))

	return GetLength(s_Layer)
end

-- ---------------------------------------------------------------------------------------------
-- WebUI

local function Reply(p_Player, p_Payload)
	NetEvents:SendToLocal('MapEditorClient:VehiclePartResult', p_Player, json.encode(p_Payload))
end

function VehiclePartManager:OnNetEdit(p_Player, p_Json)
	local s_Msg = type(p_Json) == 'string' and json.decode(p_Json) or p_Json
	local s_Entry, s_Err = self:Edit(s_Msg and s_Msg.vehicle, s_Msg and s_Msg.ops, p_Player and p_Player.name)

	Reply(p_Player, { ok = s_Entry ~= nil, error = s_Err, entry = s_Entry })
end

---Every component under a loaded vehicle's chassis (for the "copy a component from another vehicle"
---picker), and the vehicle's current parts.
function VehiclePartManager:OnNetDescribe(p_Player, p_Json)
	local s_Msg = type(p_Json) == 'string' and json.decode(p_Json) or p_Json
	Reply(p_Player, { ok = true, describe = self:Components(s_Msg and s_Msg.vehicle) })
end

---The chassis tree of a loaded vehicle: { name, instanceGuid, partitionGuid, components = { {type, guid, depth, parent} } }
function VehiclePartManager:Components(p_Vehicle)
	local s_Ref, s_Err = self:ResolveVehicle(p_Vehicle)

	if s_Ref == nil then
		return { error = s_Err }
	end

	local s_Out = { name = s_Ref.name, instanceGuid = s_Ref.instanceGuid, partitionGuid = s_Ref.partitionGuid,
		components = {}, parts = VehicleParts:GetEntry(s_Ref.instanceGuid) }

	WithLuaCollectorPaused(function()
		local s_Bp, s_Object = VehicleParts:FindVehicle(s_Ref)

		if s_Bp == nil then
			return
		end

		local function Walk(p_DC, p_Depth, p_Parent)
			if p_DC == nil or p_Depth > 6 or #s_Out.components > 400 then
				return
			end

			local s_Typed = p_DC
			pcall(function() s_Typed = _G[p_DC.typeInfo.name](p_DC) end)
			s_Out.components[#s_Out.components + 1] = { type = s_Typed.typeInfo.name,
				guid = tostring(s_Typed.instanceGuid), partitionGuid = tostring(s_Typed.partitionGuid),
				depth = p_Depth, parent = p_Parent }

			-- Ask the type, never index blind: a field a type lacks raises from the native binding,
			-- and those errors are what take a VU server down even under pcall.
			local s_Children = nil

			if s_Typed:Is('ComponentData') then
				s_Children = ComponentData(s_Typed).components
			elseif s_Typed:Is('GameEntityData') then
				s_Children = GameEntityData(s_Typed).components
			end

			if s_Children ~= nil then
				for i = 1, #s_Children do
					Walk(s_Children[i], p_Depth + 1, tostring(s_Typed.instanceGuid))
				end
			end
		end

		for i = 1, #s_Object.components do
			Walk(s_Object.components[i], 0, nil)
		end
	end)

	return s_Out
end

VehiclePartManager = VehiclePartManager()

return VehiclePartManager
