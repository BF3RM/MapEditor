---@class ServerTransactionManager
---@overload fun():ServerTransactionManager
ServerTransactionManager = class 'ServerTransactionManager'

local ShaderEditServer = require "ShaderEditServer"

local m_Logger = Logger("ServerTransactionManager", false)

-- The commands whose guid can be of an object that does not exist yet, or of a stroke.
local MAKES_ITS_GUID = {
	SpawnGameObjectCommand = true,
	UndeleteGameObjectCommand = true,
	ApplyTerrainStrokeCommand = true,
	RevertTerrainStrokeCommand = true,
}

local UNPLACED_REASON = 'the project has a change of this object that this level could not take, and saves keep that change. ' ..
	'Delete the object, or remove the change with File > Save and Build Playable Mod'

function ServerTransactionManager:__init()
	m_Logger:Write("Initializing ServerTransactionManager")
	self:RegisterVars()
	self:RegisterEvents()
end

function ServerTransactionManager:RegisterEvents()
	NetEvents:Subscribe('ClientTransactionManager:InvokeCommands', self, self.OnInvokeCommands)
	NetEvents:Subscribe('ClientTransactionManager:ClientReady', self, self.OnClientReady)
	NetEvents:Subscribe('ClientTransactionManager:RequestSync', self, self.OnRequestSync)
	NetEvents:Subscribe('ClientTransactionManager:BatchDone', self, self.OnBatchDone)
	Events:Subscribe('ServerGameObjectManager:RealmsSynced', self, self.OnRealmsSynced)
end

function ServerTransactionManager:RegisterVars()
	self.m_QueueDelay = 0
	self.m_Queue = {}
	self.m_Transactions = {}
	self.m_PlayersReady = {}
	self.m_LoadingProjectLastTransactionId = nil
	self.m_ReadyToProcess = false -- Server is ready to process when the first client has loaded and it has synced client/server only objects with the server

	-- Completion-gated bulk loading: send a batch of LOAD_BATCH_SIZE, then WAIT for the client to
	-- report it finished (OnBatchDone) before sending the next, so batches never overlap/pile up.
	self.m_LoadingInProgress = false
	self.m_WaitingForBatchAck = false
	self.m_BatchAckSafety = 0
	-- Load commands executed or failed so far, and how many of them failed (e.g. a save referencing
	-- blueprints whose bundles aren't loaded on this level). Progress only: a client finishes its sync
	-- when LoadState says done and its own queue is empty.
	self.m_LoadProcessed = 0
	self.m_SkippedDuringLoad = 0
	-- What the save holds for the object of each command of a project load: { records }, the object itself first. Commands of
	-- one object share it.
	self.m_SavedObjects = {}
	-- Those of m_SavedObjects that the load could not place or change. A save writes them as they were.
	self.m_Unplaced = {}
	-- The same by the guid of each of their records.
	self.m_UnplacedByGuid = {}
	-- Those that the author deleted, by guid. An undo of the delete brings back the object of the level, which has no record.
	self.m_DeletedUnplaced = {}
	-- Those of m_SavedObjects whose object the level did not have. It can come with the first client (OnRealmsSynced).
	self.m_WaitingForObject = {}
	-- The command that runs comes from a save, which has the record that counts.
	self.m_IsFromSave = false
	-- An object of the running level got lost, and the authors do not know yet.
	self.m_IsUnplacedNew = false
	-- Why the load left out objects: text = true, because an object with many uses has one line.
	self.m_RefusedDuringLoad = {}
end

local function _IsChange(p_Object)
	local s_Record = p_Object.records[1]

	return s_Record.isDeleted or s_Record.origin ~= GameObjectOriginType.Custom
end

-- A line of the Output Log for something that a project load leaves out.
local function _ReasonOf(p_Text)
	return 'Not loaded, and kept in the project: ' .. p_Text
end

local function _LiveObject(p_Guid)
	local s_GameObject = p_Guid and GameObjectManager:GetGameObject(tostring(p_Guid):upper())

	return s_GameObject and not s_GameObject.isDeleted and s_GameObject or nil
end

---Keeps the records of an object that a project load could not place or change, or whose respawn failed.
function ServerTransactionManager:KeepUnplaced(p_Object)
	local s_Record = p_Object.records[1]

	if self.m_UnplacedByGuid[s_Record.guid:upper()] ~= nil then
		return
	end

	local s_ParentGuid = s_Record.parentData and s_Record.parentData.guid
	local s_Above = s_ParentGuid and self.m_UnplacedByGuid[tostring(s_ParentGuid):upper()]

	-- It is in one that is not in the level, and goes with that one.
	if s_Above ~= nil and _LiveObject(s_ParentGuid) == nil then
		for _, l_Record in ipairs(p_Object.records) do
			table.insert(s_Above.records, l_Record)
			self.m_UnplacedByGuid[l_Record.guid:upper()] = s_Above
		end

		return
	end

	local s_Parent = _LiveObject(s_ParentGuid)

	-- The objects that it is in, the nearest first.
	p_Object.parents = {}

	while s_Parent ~= nil do
		table.insert(p_Object.parents, { guid = s_Parent.guid, transform = s_Parent.transform })
		s_Parent = s_Parent.parentData and _LiveObject(s_Parent.parentData.guid)
	end

	table.insert(self.m_Unplaced, p_Object)

	for _, l_Record in ipairs(p_Object.records) do
		self.m_UnplacedByGuid[l_Record.guid:upper()] = p_Object
	end

	m_Logger:Warning('Not placed, and kept in the project: ' .. tostring(s_Record.name) .. ' (' .. s_Record.guid .. ')')
end

---An object of the running level is gone, because its respawn failed (GameObjectManager:SpawnWithParts).
---@param p_Records ProjectDataEntry[] the object itself first
function ServerTransactionManager:KeepLost(p_Records)
	if self.m_IsFromSave then
		return
	end

	self:KeepUnplaced({ records = p_Records, isLost = true })
	self.m_IsUnplacedNew = true
end

---The object is in the level again, or the author deleted it: its kept record goes.
---@return table|nil object with what was kept
function ServerTransactionManager:ReleaseUnplaced(p_Guid)
	local s_Guid = tostring(p_Guid):upper()
	local s_Object = self.m_UnplacedByGuid[s_Guid]

	if s_Object == nil then
		return nil
	end

	-- One of the records below the object.
	if s_Object.records[1].guid:upper() ~= s_Guid then
		self.m_UnplacedByGuid[s_Guid] = nil

		for l_Index, l_Record in ipairs(s_Object.records) do
			if l_Record.guid:upper() == s_Guid then
				return { records = { table.remove(s_Object.records, l_Index) } }
			end
		end
	end

	for _, l_Record in ipairs(s_Object.records) do
		self.m_UnplacedByGuid[l_Record.guid:upper()] = nil
	end

	for l_Index, l_Object in ipairs(self.m_Unplaced) do
		if l_Object == s_Object then
			table.remove(self.m_Unplaced, l_Index)
			break
		end
	end

	return s_Object
end

---What the success of a command means for the kept record of its object.
function ServerTransactionManager:UpdateUnplaced(p_Command)
	local s_Guid = p_Command.gameObjectTransferData and p_Command.gameObjectTransferData.guid

	if s_Guid == nil then
		return
	end

	s_Guid = tostring(s_Guid):upper()

	if p_Command.type == CommandActionType.DeleteGameObjectCommand then
		self.m_DeletedUnplaced[s_Guid] = self:ReleaseUnplaced(s_Guid)
	elseif p_Command.type == CommandActionType.SpawnGameObjectCommand then
		self:ReleaseUnplaced(s_Guid)
		self.m_DeletedUnplaced[s_Guid] = nil
	elseif p_Command.type == CommandActionType.UndeleteGameObjectCommand then
		local s_GameObject = _LiveObject(s_Guid)

		if s_GameObject ~= nil and s_GameObject.origin == GameObjectOriginType.Custom then
			self:ReleaseUnplaced(s_Guid)
		elseif self.m_DeletedUnplaced[s_Guid] ~= nil then
			self:KeepUnplaced(self.m_DeletedUnplaced[s_Guid])
		end

		self.m_DeletedUnplaced[s_Guid] = nil
	end
end

---An undo of a delete failed: the author wants the object, so what the project had of it stays in the project.
function ServerTransactionManager:KeepDeleted(p_Command)
	local s_Guid = p_Command.gameObjectTransferData and p_Command.gameObjectTransferData.guid
	s_Guid = s_Guid ~= nil and tostring(s_Guid):upper()

	if not s_Guid or self.m_DeletedUnplaced[s_Guid] == nil or p_Command.type ~= CommandActionType.SpawnGameObjectCommand and
		p_Command.type ~= CommandActionType.UndeleteGameObjectCommand then
		return
	end

	self:KeepUnplaced(self.m_DeletedUnplaced[s_Guid])
	self.m_DeletedUnplaced[s_Guid] = nil
	self.m_IsUnplacedNew = true
end

---An object was placed. Keeps the records of its parts that were not.
function ServerTransactionManager:KeepUnplacedParts(p_Object, p_Data)
	local s_Records = {}

	for _, l_Record in ipairs(p_Object.records) do
		s_Records[l_Record.guid:upper()] = l_Record
	end

	for _, l_Part in ipairs(p_Data.parts or {}) do
		local s_Record = s_Records[tostring(l_Part.guid):upper()]

		if s_Record ~= nil and not l_Part.isDeleted and _LiveObject(l_Part.guid) == nil then
			self:KeepUnplaced({ records = { s_Record } })
		end
	end
end

---The parent of a kept part, where it was and where it is. When it is not in the level, that is the nearest object above the
---part with a kept record. Nil when the author deleted it.
---@param p_Parents table[] { guid, transform } (KeepUnplaced)
---@return LinearTransform|nil before, LinearTransform|nil now
function ServerTransactionManager:ParentPlace(p_Parents)
	local s_GameObject = _LiveObject(p_Parents[1].guid)

	if s_GameObject ~= nil then
		return p_Parents[1].transform, s_GameObject.transform
	end

	for _, l_Parent in ipairs(p_Parents) do
		local s_Guid = tostring(l_Parent.guid):upper()
		local s_Above = self.m_UnplacedByGuid[s_Guid]

		if s_Above ~= nil then
			for _, l_Record in ipairs(s_Above.records) do
				if l_Record.guid:upper() == s_Guid and not l_Record.isDeleted then
					return l_Parent.transform, AssetParts.AsTransform(l_Record.transform)
				end
			end

			return nil
		elseif GameObjectManager:GetGameObject(s_Guid) ~= nil then
			return nil
		end
	end

	return nil
end

---The objects of the project that are not in the level, or not as the project has them. A part goes with the prefab that
---it is in: it moves with it, and is not in the list while the prefab is deleted.
---@return table[] { records, isChange }
function ServerTransactionManager:GetUnplaced()
	local s_Out = {}

	for _, l_Object in ipairs(self.m_Unplaced) do
		local s_IsPart = #l_Object.parents > 0
		local s_Before, s_Now = nil, nil
		local s_Records = l_Object.records

		if s_IsPart then
			s_Before, s_Now = self:ParentPlace(l_Object.parents)
		end

		if s_Now ~= nil and not GameObject.IsSameTransform(s_Before, s_Now) then
			s_Records = {}

			for l_Index, l_Record in ipairs(l_Object.records) do
				s_Records[l_Index] = AssetFactory.ShallowCopy(l_Record)
				s_Records[l_Index].transform = ToWorld(ToLocal(AssetParts.AsTransform(l_Record.transform),
					s_Before), s_Now)
			end
		end

		if not s_IsPart or s_Now ~= nil then
			table.insert(s_Out, { records = s_Records, isChange = _IsChange(l_Object) })
		end
	end

	return s_Out
end

---All records of GetUnplaced.
---@return ProjectDataEntry[]
function ServerTransactionManager:GetUnplacedRecords()
	local s_Out = {}

	for _, l_Object in ipairs(self:GetUnplaced()) do
		table.move(l_Object.records, 1, #l_Object.records, #s_Out + 1, s_Out)
	end

	return s_Out
end

---Takes the unplaced objects out of the project. The next save is without them.
function ServerTransactionManager:DropUnplaced()
	for _, l_Object in ipairs(self.m_Unplaced) do
		m_Logger:Warning('Removed from the project: ' .. tostring(l_Object.records[1].name) .. ' (' .. l_Object.records[1].guid .. ')')
	end

	self.m_Unplaced = {}
	self.m_UnplacedByGuid = {}
	self.m_WaitingForObject = {}
	self.m_RefusedDuringLoad = {}
end

---What clients need to know about a project load: whether the server has finished it, and its progress.
---@return table { done, processed, total, unplaced, unchanged, refused } unplaced and unchanged count the objects that are not in the level, and
---those of the level that are not as the project has them. refused has the reasons (LeaveOutOfLoad).
function ServerTransactionManager:LoadState()
	local s_Refused = {}

	for l_Text, _ in pairs(self.m_RefusedDuringLoad) do
		s_Refused[l_Text] = true
	end

	for _, l_Object in ipairs(self.m_WaitingForObject) do
		local s_Record = l_Object.records[1]
		local s_Unplaced = self.m_UnplacedByGuid[s_Record.guid:upper()]

		-- A part of an object that is not in the level goes without saying.
		if s_Unplaced ~= nil and s_Unplaced.records[1] == s_Record then
			s_Refused[_ReasonOf("The changes of '" .. tostring(s_Record.name) .. "'. This level and game mode do not have this object.")] = true
		end
	end

	local s_Unchanged = 0

	for _, l_Object in ipairs(self.m_Unplaced) do
		s_Unchanged = s_Unchanged + (_IsChange(l_Object) and 1 or 0)
	end

	return {
		-- The load goes on with the objects that only the client makes, once it has sent them.
		done = not self.m_LoadingInProgress and (self.m_ReadyToProcess or #self.m_WaitingForObject == 0),
		processed = self.m_LoadProcessed,
		total = self.m_LoadingProjectLastTransactionId or 0,
		unplaced = #self.m_Unplaced - s_Unchanged,
		unchanged = s_Unchanged,
		refused = s_Refused
	}
end

---Tells the authors what a project load leaves out. A save keeps it (KeepUnplaced).
function ServerTransactionManager:LeaveOutOfLoad(p_Text)
	self.m_RefusedDuringLoad[_ReasonOf(p_Text)] = true
end

---@param p_Reason string|nil why the command of a project load failed
function ServerTransactionManager:LeaveOutCommand(p_Command, p_Reason)
	local s_Text = p_Reason or 'The server could not do it.'

	if p_Command.type ~= CommandActionType.SpawnGameObjectCommand then
		s_Text = "The changes of '" .. tostring(p_Command.name) .. "'. " .. s_Text
	end

	self:LeaveOutOfLoad(s_Text)
end

--- Client finished spawning the previous batch -> release the next one.
function ServerTransactionManager:OnBatchDone(p_Player)
	self.m_WaitingForBatchAck = false
end

function ServerTransactionManager:OnLevelDestroy()
	self:RegisterVars()
end

function ServerTransactionManager:OnLoadResources()
	self:RegisterVars()
end

---The server has the objects that only the client makes. A project load with nobody connected ran without them.
function ServerTransactionManager:OnRealmsSynced()
	self.m_ReadyToProcess = true

	if #self.m_WaitingForObject == 0 then
		return
	end

	local s_Commands = {}
	local s_Waiting = self.m_WaitingForObject
	self.m_WaitingForObject = {}

	for _, l_Saved in ipairs(s_Waiting) do
		local s_Guid = l_Saved.records[1].guid

		if GameObjectManager:GetGameObject(s_Guid:upper()) == nil then
			table.insert(self.m_WaitingForObject, l_Saved)
		else
			local s_Kept = self:ReleaseUnplaced(s_Guid)
			local s_Record = l_Saved.records[1]

			-- What was kept with it (KeepUnplaced) stays kept.
			for _, l_Record in ipairs(s_Kept and s_Kept.records or {}) do
				if l_Record ~= s_Record then
					self:KeepUnplaced({ records = { l_Record } })
				end
			end

			local s_Saved = { records = { s_Record } }

			for _, l_Command in ipairs(l_Saved.commands) do
				self.m_SavedObjects[l_Command] = s_Saved
				table.insert(s_Commands, l_Command)
			end
		end
	end

	self:QueueCommands(s_Commands)

	if self.m_LoadingInProgress then
		self.m_LoadingProjectLastTransactionId = self.m_LoadingProjectLastTransactionId + #s_Commands
	else
		-- Without commands this only tells the clients that the load is done.
		self:SetLoadingProjectLastTransactionId(#s_Commands)
	end
end

--- True when at least one CLIENT is connected. Several gates below exist to keep the server in
--- step with clients; with nobody connected they can never be satisfied and would stall the queue
--- indefinitely rather than merely delay it.
---
--- A bot (PlayerManager:CreatePlayer, onlineId 0) is a player with no client: it never runs the
--- realm handshake or ACKs a batch. Counting it stalled every queued command for as long as it
--- existed (measured 2026-12-16: one server-side bot on XP5_001, an editor spawn sat in the queue
--- indefinitely) -- the same stall a fun-bots server would hit.
---@return boolean
function ServerTransactionManager:_HasConnectedPlayers()
	local s_Any = false

	pcall(function()
		for _, l_Player in pairs(PlayerManager:GetPlayers() or {}) do
			if l_Player ~= nil and l_Player.onlineId ~= 0 then
				s_Any = true
				return
			end
		end
	end)

	return s_Any
end

---@param p_Player Player
function ServerTransactionManager:IsPlayerReady(p_Player)
	return self.m_PlayersReady[p_Player.name]
end

---@param p_Player Player
---@param p_IsReady boolean
function ServerTransactionManager:SetPlayerReady(p_Player, p_IsReady)
	self.m_PlayersReady[p_Player.name] = p_IsReady
end

---@param p_Player Player
function ServerTransactionManager:OnPlayerLeft(p_Player)
	self:SetPlayerReady(p_Player, false)
end

---@param p_Player Player
function ServerTransactionManager:OnClientReady(p_Player)
	if p_Player == nil then
		return
	end

	self:SetPlayerReady(p_Player, true)

	-- TODO: maybe do #self.m_PlayersReady to know if it's the first player that is ready
	ServerGameObjectManager:ClientReady(p_Player)

	-- The blueprint LAYER (component add/remove Applied to Blueprint) is broadcast on Apply/Revert/
	-- restore only; a client joining later has to be given the current one, and before the sync
	-- below replays the commands that spawn its instances.
	BlueprintRecords:SendBlueprintLayerTo(p_Player)
	-- Editor-authored assets the same way: a client builds them from their recipes before it replays
	-- the spawns that name them.
	AssetManager:SendLibraryTo(p_Player)
	-- The terrain layer: the transaction resync below replays game objects only, never terrain.
	TerrainEditManager:SendLayerTo(p_Player)
	self:SyncClient(p_Player, 0)
end

---@param p_Player Player
---@param p_TransactionId number
function ServerTransactionManager:OnRequestSync(p_Player, p_TransactionId)
	self:SyncClient(p_Player, p_TransactionId)
end

---@param p_Player Player
---@param p_TransactionId number
function ServerTransactionManager:SyncClient(p_Player, p_TransactionId)
	--- Client up to date
	if p_TransactionId == #self.m_Transactions then
		-- Empty response, so the player know it has finished syncing.
		NetEvents:SendToLocal("ServerTransactionManager:SyncClientContext", p_Player, nil, nil, self:LoadState())
		return
	--- Desync should only happen when a player first loads in (transactionId is 0), otherwise we fucked up.
	elseif p_TransactionId ~= 0 then
		m_Logger:Warning(p_Player.name .. "'s client is desynced, syncing it. This should rarely happen, did the client hung up? network problem? Please report it on the repo.")
	end

	if p_TransactionId > #self.m_Transactions then
		m_Logger:Error("Client's transaction id is greater than the server's. This should never happen.")
		return
	end

	-- In the order of the first change, so that a prefab comes before its changed parts.
	local s_UpdatedGameObjectTransferDatas = {}
	local s_UpdatedGuids = {}

	local s_LastTransaction = #self.m_Transactions

	for l_TransactionId = p_TransactionId + 1, s_LastTransaction do
		local s_Guid = self.m_Transactions[l_TransactionId]

		if s_Guid == false then
			-- a transaction with no game object (see ExecuteCommands): nothing to resend
		elseif s_Guid ~= nil then
			local s_GameObject = GameObjectManager:GetGameObject(s_Guid)

			if s_GameObject ~= nil and not s_UpdatedGuids[s_Guid] then
				local s_TransferData = s_GameObject:GetGameObjectTransferData()
				s_TransferData.parts = GameObjectManager:GetChangedParts(s_GameObject)
				AssetParts:Update(s_TransferData)

				s_UpdatedGuids[s_Guid] = true
				table.insert(s_UpdatedGameObjectTransferDatas, s_TransferData)
			end
		else
			m_Logger:Write("Transaction not found " .. tostring(l_TransactionId))
		end
	end

	-- Material overrides can name a surface that the server created. The client creates it before it applies them.
	ShaderEditServer:SendSurfaceAssets(p_Player)

	NetEvents:SendToLocal(
		"ServerTransactionManager:SyncClientContext",
		p_Player,
		s_UpdatedGameObjectTransferDatas,
		s_LastTransaction,
		self:LoadState()
	)
end

---@param p_Id number
function ServerTransactionManager:SetLoadingProjectLastTransactionId(p_Id)
	self.m_LoadingProjectLastTransactionId = p_Id

	-- A project is loading in bulk -> use completion-gated batches (see OnUpdatePass).
	self.m_LoadingInProgress = (p_Id ~= nil and p_Id > 0)
	self.m_WaitingForBatchAck = false
	self.m_LoadProcessed = 0
	self.m_SkippedDuringLoad = 0

	-- Usually nobody is ready yet: the server loads before clients. A client that is not ready ignores it.
	NetEvents:BroadcastLocal('ServerTransactionManager:LoadProgress', self:LoadState())
end

---@param p_Player Player
---@param p_CommandsJson string
function ServerTransactionManager:OnInvokeCommands(p_Player, p_CommandsJson)
	if not self:IsPlayerReady(p_Player) then
		m_Logger:Warning('Player invoked command before being ready, should not happen.')
		return
	end

	-- The test level is discarded on Return to Editing, which reloads the saved project.
	if BuildTest:IsActive() then
		m_Logger:Warning('Commands from ' .. p_Player.name .. ' dropped: a Test Build is running')
		return
	end

	local s_Commands = DecodeParams(json.decode(p_CommandsJson))

	if s_Commands then
		-- The sender is whoever sent the NetEvent, not what the client wrote into the command.
		for _, l_Command in pairs(s_Commands) do
			l_Command.sender = p_Player.name
		end

		self:QueueCommands(s_Commands)
	end
end

---@param p_DeltaTime number
---@param p_UpdatePass UpdatePass
function ServerTransactionManager:OnUpdatePass(p_DeltaTime, p_UpdatePass)
	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return
	end

	if self.m_IsUnplacedNew and not self.m_LoadingInProgress then
		self.m_IsUnplacedNew = false
		NetEvents:BroadcastLocal('ServerTransactionManager:Unplaced', self:LoadState())
	end

	if #self.m_Queue == 0 then
		return
	end

	-- Wait until client/server only objects are synced to prevent errors.
	--
	-- EXCEPT with nobody connected: m_ReadyToProcess is only set by the client/server realm
	-- handshake, so an empty server can never satisfy it — and loading a project RESTARTS the
	-- level, which drops the client that asked for the load. The queued commands then sat forever
	-- and the project silently applied nothing: it looked like "the load did nothing" rather than
	-- "the load is waiting for a client that is never coming back". Applying server-side with no
	-- players is also just correct on a dedicated server; a client that joins later syncs the
	-- resulting state through the normal SyncClient path.
	if not self.m_ReadyToProcess and self:_HasConnectedPlayers() then
		return
	end

	local s_BatchSize

	if self.m_LoadingInProgress then
		-- COMPLETION-GATED: don't send the next batch until the client reports it finished the
		-- previous one (OnBatchDone), so batches never overlap/pile up. A safety timer keeps it
		-- from deadlocking if an ACK is ever lost.
		-- Completion gating only makes sense while someone is there to ACK. With no players the
		-- wait can never be satisfied, so don't stall the load behind it.
		if self.m_WaitingForBatchAck and self:_HasConnectedPlayers() then
			self.m_BatchAckSafety = self.m_BatchAckSafety - p_DeltaTime
			if self.m_BatchAckSafety > 0 then
				return
			end
			m_Logger:Warning('Batch ACK timed out, proceeding anyway')
		elseif self.m_WaitingForBatchAck then
			self.m_WaitingForBatchAck = false
		end
		s_BatchSize = ME_CONFIG.LOAD_BATCH_SIZE
	else
		-- Normal (user-edit) commands: original time-paced path.
		self.m_QueueDelay = self.m_QueueDelay - p_DeltaTime

		if self.m_QueueDelay > 0 then
			return
		end
		s_BatchSize = ME_CONFIG.QUEUE_MAX_COMMANDS
	end

	local s_CommandsToExecute = {}
	local s_NewQueue = {}

	local s_nProcessedCommands = 0
	local s_ObjectCount = 0

	for i, l_Command in pairs(self.m_Queue) do
		if s_ObjectCount >= s_BatchSize then
			-- Limit reached, shift remaining commands in the queue to the beginning of the array
			table.insert(s_NewQueue, l_Command)
		else
			table.insert(s_CommandsToExecute, l_Command)
			s_nProcessedCommands = i
			s_ObjectCount = s_ObjectCount + AssetParts:CountObjects(l_Command.gameObjectTransferData)
		end
	end

	self.m_Queue = s_NewQueue
	m_Logger:Write('Executing ' .. s_nProcessedCommands .. ' queued commands, ' .. #self.m_Queue .. ' left in queue')

	if self.m_LoadingInProgress then
		self.m_WaitingForBatchAck = true
		self.m_BatchAckSafety = 20
	else
		self.m_QueueDelay = ME_CONFIG.QUEUE_DELAY_PER_COMMAND * s_nProcessedCommands
	end

	local s_ExecutedCount = self:_executeCommands(s_CommandsToExecute, p_UpdatePass)

	if not self.m_LoadingInProgress then
		return
	end

	-- If nothing was actually executed (e.g. the whole batch failed on missing blueprints) nothing
	-- was broadcast, so the client has nothing to spawn and no BatchDone will ever come back ->
	-- don't wait for an ACK, move straight on to the next batch.
	if s_ExecutedCount == nil or s_ExecutedCount == 0 then
		self.m_WaitingForBatchAck = false
	end

	-- The load is done once its commands have left the queue. Its last ACK is not waited for: with no
	-- client connected none comes. Sent after the batch, so a client has queued it before it sees done.
	if #self.m_Queue == 0 then
		self.m_LoadingInProgress = false
		self.m_WaitingForBatchAck = false

		if self.m_SkippedDuringLoad > 0 then
			m_Logger:Warning('Project load finished with ' .. self.m_SkippedDuringLoad .. ' failed commands. Their objects stay in the project (see the warnings above)')
		end
	end

	NetEvents:BroadcastLocal('ServerTransactionManager:LoadProgress', self:LoadState())
end

---@param p_Commands table
function ServerTransactionManager:QueueCommands(p_Commands)
	for _, l_Command in pairs(p_Commands) do
		table.insert(self.m_Queue, l_Command)
	end
end

-- The author can select, delete and place again an object with a kept record (UpdateUnplaced).
local WORKS_UNPLACED = {
	SelectGameObjectCommand = true,
	DeleteGameObjectCommand = true,
	SpawnGameObjectCommand = true,
	UndeleteGameObjectCommand = true,
}

---Whether a command deletes an object of which the server has nothing but a kept record.
function ServerTransactionManager:IsLost(p_Command)
	local s_Guid = p_Command.type == CommandActionType.DeleteGameObjectCommand and p_Command.gameObjectTransferData and
		p_Command.gameObjectTransferData.guid

	return s_Guid and self.m_UnplacedByGuid[tostring(s_Guid):upper()] ~= nil and
		GameObjectManager:GetGameObject(tostring(s_Guid):upper()) == nil
end

---Whether a command changes an object of which the project has a record that is not in the level.
function ServerTransactionManager:IsUnplaced(p_Command)
	local s_Guid = p_Command.gameObjectTransferData and p_Command.gameObjectTransferData.guid

	return s_Guid ~= nil and not WORKS_UNPLACED[p_Command.type] and
		self.m_UnplacedByGuid[tostring(s_Guid):upper()] ~= nil
end

---Whether a command gives an object the variation that the level's own object has, which came back when its last change
---failed. Without another change, nothing of the kept record is left.
function ServerTransactionManager:IsUndoOfLost(p_Command)
	if p_Command.type ~= CommandActionType.SetVariationCommand then
		return false
	end

	local s_Data = p_Command.gameObjectTransferData
	local s_Object = self.m_UnplacedByGuid[tostring(s_Data.guid):upper()]
	local s_GameObject = _LiveObject(s_Data.guid)

	if s_Object == nil or not s_Object.isLost or #s_Object.records > 1 or s_GameObject == nil or
		s_GameObject.origin == GameObjectOriginType.Custom or s_GameObject.variation ~= s_Data.variation then
		return false
	end

	local s_Record = s_Object.records[1]
	local s_Live = GameObjectSaveData(s_GameObject)

	return s_Record.overrides == nil and s_Live.overrides == nil and s_Record.name == s_Live.name and
		s_Record.isEnabled == s_Live.isEnabled and s_Record.isSelectable == s_Live.isSelectable and
		GameObject.IsSameTransform(AssetParts.AsTransform(s_Record.transform), s_Live.transform)
end

---@param p_Commands table
---@param p_UpdatePass UpdatePass
---@return number|nil executedCount
function ServerTransactionManager:_executeCommands(p_Commands, p_UpdatePass)
	local s_ExecutedCommands = {}
	local s_SkippedCount = 0

	for _, l_Command in pairs(p_Commands) do
		local s_CommandAction = CommandActions[l_Command.type]

		if s_CommandAction == nil then
			m_Logger:Error("Attempted to call a nil command action: " .. l_Command.type)
			return nil
		end

		-- A command that throws must not take the rest of the batch (or the frame) with it. Before
		-- this, one bad edit -- a field name the engine type does not have -- raised out of here, the
		-- remaining commands of the batch were never run, and the client was never told.
		local s_Called, s_CommandActionResult, s_CARResponseType, s_Reason
		local s_Saved = self.m_SavedObjects[l_Command]
		local s_IsRefused = s_Saved == nil and self:IsUnplaced(l_Command)

		if s_IsRefused and self:IsUndoOfLost(l_Command) then
			self:ReleaseUnplaced(l_Command.gameObjectTransferData.guid)
			s_IsRefused = false
		end

		if s_IsRefused then
			-- The save holds the record of the project for this object, so an edit would be lost.
			s_Called, s_CARResponseType, s_Reason = true, CARResponseType.Failure, UNPLACED_REASON
		elseif s_Saved == nil and self:IsLost(l_Command) then
			-- Nothing to delete here but the record. The clients can still have the object.
			s_Called, s_CARResponseType = true, CARResponseType.Success
			s_CommandActionResult = { gameObjectTransferData = l_Command.gameObjectTransferData }
		else
			self.m_IsFromSave = s_Saved ~= nil
			s_Called, s_CommandActionResult, s_CARResponseType, s_Reason = pcall(s_CommandAction, self, l_Command, p_UpdatePass)
			self.m_IsFromSave = false
		end

		if not s_Called then
			m_Logger:Error("Command " .. tostring(l_Command.type) .. " threw: " .. tostring(s_CommandActionResult))
			s_CommandActionResult, s_CARResponseType = nil, CARResponseType.Failure
		end

		if s_CARResponseType == CARResponseType.Success then
			self.m_SavedObjects[l_Command] = nil

			if s_Saved ~= nil and l_Command.type == CommandActionType.SpawnGameObjectCommand then
				self:KeepUnplacedParts(s_Saved, l_Command.gameObjectTransferData)
			end

			if s_Saved == nil then
				self:UpdateUnplaced(l_Command)
			end

			-- A command may succeed without producing a result to echo (RevertBlueprintOverrides,
			-- UndoApplyBlueprintOverrides return nil, Success). Indexing that nil threw
			-- "attempt to index a nil value (local 's_CommandActionResult')" out of this loop, so a
			-- successful revert aborted the rest of the batch. Such a command is still executed on
			-- every client (it is broadcast below); it just records no transaction guid.
			local s_GameObjectTransferData = s_CommandActionResult ~= nil and s_CommandActionResult.gameObjectTransferData or nil

			if s_GameObjectTransferData == nil then
				m_Logger:Write("Command " .. tostring(l_Command.type) .. " succeeded without a gameObjectTransferData; nothing to record")
			end

			table.insert(s_ExecutedCommands, l_Command)

			-- Every broadcast command is one transaction: the client advances its transaction id by the
			-- number of commands it receives and compares that with #m_Transactions. A command without a
			-- transfer data (ApplyBlueprintOverrides, its undo, RevertBlueprintOverrides) used to record
			-- nothing, so the counts drifted apart by one per such command, the client saw "not synced",
			-- requested a resync, and that resync's LoadingComplete closed its open editor (2026-12-16,
			-- the editor check's apply-to-blueprint step). `false` keeps the count with no object to resend.
			table.insert(self.m_Transactions, s_GameObjectTransferData ~= nil and s_GameObjectTransferData.guid or false)
		elseif s_CARResponseType == CARResponseType.Queue then
			m_Logger:Write("Queued command: " .. l_Command.type)
			table.insert(self.m_Queue, l_Command)
		elseif s_CARResponseType == CARResponseType.Failure then
			-- TODO: Handle errors
			m_Logger:Warning("Failed to execute command: " .. l_Command.type)
			s_SkippedCount = s_SkippedCount + 1
			self.m_SavedObjects[l_Command] = nil

			local s_Guid = l_Command.gameObjectTransferData and l_Command.gameObjectTransferData.guid
			local s_HasNoObject = s_Guid == nil or GameObjectManager:GetGameObject(s_Guid) == nil

			if s_Saved ~= nil then
				if s_HasNoObject and not MAKES_ITS_GUID[l_Command.type] then
					if s_Saved.commands == nil then
						s_Saved.commands = {}
						table.insert(self.m_WaitingForObject, s_Saved)
					end

					table.insert(s_Saved.commands, l_Command)
				end

				self:KeepUnplaced(s_Saved)

				-- LoadState names an object that can still come.
				if s_Saved.commands == nil then
					self:LeaveOutCommand(l_Command, s_Reason)
				end
			else
				self:KeepDeleted(l_Command)
			end

			if s_Reason == nil then
				s_Reason = s_HasNoObject and not MAKES_ITS_GUID[l_Command.type] and 'the object no longer exists' or
					'the server could not do this. Its log has the cause'
			end

			-- The history of the sender already holds the edit. A project load has no sender.
			local s_Sender = PlayerManager:GetPlayerByName(tostring(l_Command.sender))

			if s_Sender ~= nil then
				NetEvents:SendToLocal('ServerTransactionManager:CommandRefused', s_Sender, json.encode({
					guid = s_Guid,
					type = l_Command.type,
					reason = s_Reason,
					history = l_Command.history,
					-- The next try would be refused as well.
					final = s_HasNoObject or s_IsRefused
				}))
			end
		else
			m_Logger:Error("Unknown CommandCARResponseType for command: " .. l_Command.type)
		end
	end

	-- m_Logger:Write(json.encode(self.m_GameObjects))

	if self.m_LoadingInProgress then
		self.m_LoadProcessed = self.m_LoadProcessed + #s_ExecutedCommands + s_SkippedCount
		self.m_SkippedDuringLoad = self.m_SkippedDuringLoad + s_SkippedCount
	end

	if #s_ExecutedCommands > 0 then
		NetEvents:BroadcastLocal('ServerTransactionManager:CommandsInvoked', json.encode(s_ExecutedCommands), #self.m_Transactions)
	end

	return #s_ExecutedCommands
end

ServerTransactionManager = ServerTransactionManager()

return ServerTransactionManager
