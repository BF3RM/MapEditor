---@class ServerTransactionManager
---@overload fun():ServerTransactionManager
ServerTransactionManager = class 'ServerTransactionManager'

local m_Logger = Logger("ServerTransactionManager", false)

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
	self.m_PendingProjectRecords = {}
	self.m_RealmEdits = {}
	self.m_Transactions = {}
	self.m_PlayersReady = {}
	self.m_LoadingProjectLastTransactionId = nil
	self.m_ReadyToProcess = false -- Server is ready to process when the first client has loaded and it has synced client/server only objects with the server

	-- Completion-gated bulk loading: send a batch of LOAD_BATCH_SIZE, then WAIT for the client to
	-- report it finished (OnBatchDone) before sending the next, so batches never overlap/pile up.
	self.m_LoadingInProgress = false
	self.m_WaitingForBatchAck = false
	self.m_BatchAckSafety = 0
	-- Commands that FAILED server-side during a bulk load (e.g. a save referencing blueprints whose
	-- bundles aren't loaded on this level). They are never broadcast, so the client must be told
	-- about them separately or its sync progress target is unreachable (stuck syncing -> timeout kick).
	self.m_SkippedDuringLoad = 0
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
	NetEvents:BroadcastLocal('ServerTransactionManager:ResetVars')
end

function ServerTransactionManager:OnRealmsSynced()
	self.m_ReadyToProcess = true
	-- The first client just supplied its client-only vanilla objects. Complete those
	-- edits through the normal transaction path, including skipped-command reporting.
	if #self.m_RealmEdits > 0 then
		self.m_LoadingInProgress = true
		self:QueueCommands(self.m_RealmEdits)
		self.m_RealmEdits = {}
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
	GameObjectManager:SendBlueprintLayerTo(p_Player)
	-- Editor-authored assets the same way: a client builds them from their recipes before it replays
	-- the spawns that name them.
	AssetManager:SendLibraryTo(p_Player)
	-- Vehicle parts before the object sync: the vehicles it spawns must build from the parted chassis.
	VehiclePartManager:SendLayerTo(p_Player)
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
	-- Effective project target = commands the client can still expect to receive. Commands that
	-- failed server-side (m_SkippedDuringLoad) were never stored/broadcast, so a client syncing
	-- mid/post-load would otherwise wait for them forever.
	local s_ProjectTarget = self.m_LoadingProjectLastTransactionId

	if s_ProjectTarget ~= nil then
		s_ProjectTarget = s_ProjectTarget - self.m_SkippedDuringLoad

		if s_ProjectTarget <= 0 then
			s_ProjectTarget = nil
		end
	end

	--- Client up to date
	if p_TransactionId == #self.m_Transactions then
		-- m_Logger:Write("Client up to date")
		-- Empty response, so the player know it has finished syncing.
		NetEvents:SendToLocal("ServerTransactionManager:SyncClientContext", p_Player, nil, nil, s_ProjectTarget, self.m_SkippedDuringLoad)
		return
	--- Desync should only happen when a player first loads in (transactionId is 0), otherwise we fucked up.
	elseif p_TransactionId ~= 0 then
		m_Logger:Warning(p_Player.name .. "'s client is desynced, syncing it. This should rarely happen, did the client hung up? network problem? Please report it on the repo.")
	end

	if p_TransactionId > #self.m_Transactions then
		m_Logger:Error("Client's transaction id is greater than the server's. This should never happen.")
		return
	end

	local s_UpdatedGameObjectTransferDatas = {}

	local s_LastTransaction = #self.m_Transactions

	for l_TransactionId = p_TransactionId + 1, s_LastTransaction do
		local s_Guid = self.m_Transactions[l_TransactionId]

		if s_Guid == false then
			-- a transaction with no game object (see ExecuteCommands): nothing to resend
		elseif s_Guid ~= nil then
			local s_GameObject = GameObjectManager:GetGameObject(s_Guid)

			if s_GameObject == nil then
				-- Its prefab builds a deleted part on the client too, so the client has to hear of it.
				local s_Part = GameObjectManager.m_DeletedParts[s_Guid]

				if s_Part ~= nil and GameObjectManager:GetPrefabOfPart(s_Part) ~= nil then
					s_UpdatedGameObjectTransferDatas[s_Guid] = { guid = s_Guid, isDeleted = true,
						origin = GameObjectOriginType.CustomChild, timeStamp = s_Part.timeStamp }
				end
			else
				s_UpdatedGameObjectTransferDatas[s_Guid] = s_GameObject:GetGameObjectTransferData()
			end
		else
			m_Logger:Write("Transaction not found " .. tostring(l_TransactionId))
		end
	end

	NetEvents:SendToLocal(
		"ServerTransactionManager:SyncClientContext",
		p_Player,
		s_UpdatedGameObjectTransferDatas,
		s_LastTransaction,
		s_ProjectTarget,
		self.m_SkippedDuringLoad
	)
end

---@param p_Id number
function ServerTransactionManager:SetLoadingProjectLastTransactionId(p_Id)
	self.m_LoadingProjectLastTransactionId = p_Id

	-- A project is loading in bulk -> use completion-gated batches (see OnUpdatePass).
	self.m_LoadingInProgress = (p_Id ~= nil and p_Id > 0)
	self.m_WaitingForBatchAck = false
	self.m_SkippedDuringLoad = 0

	-- Notify ready players that there is a project loading. Probably not needed, the server loads before clients so at this point there shouldn't be ready players
	-- But just to be safe.
	for l_PlayerName, l_IsReady in pairs(self.m_PlayersReady) do
		local l_Player = PlayerManager:GetPlayerByName(l_PlayerName)

		if l_IsReady and l_Player then
			NetEvents:SendToLocal(
				"ServerTransactionManager:SyncClientContext",
				l_Player,
				nil,
				nil,
				self.m_LoadingProjectLastTransactionId
			)
		end
	end
end

---@param p_Player Player
---@param p_CommandsJson string
function ServerTransactionManager:OnInvokeCommands(p_Player, p_CommandsJson)
	if not self:IsPlayerReady(p_Player) then
		m_Logger:Warning('Player invoked command before being ready, should not happen.')
		return
	end

	local s_Commands = DecodeParams(json.decode(p_CommandsJson))

	if s_Commands then
		-- A failed command is reported to its sender, and the page does not always know its player's name.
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

	if #self.m_Queue == 0 then
		-- Bulk load drained; clear the loading flag once the last batch was ACKed.
		if self.m_WaitingForBatchAck then
			self.m_BatchAckSafety = self.m_BatchAckSafety - p_DeltaTime
			if self.m_BatchAckSafety <= 0 or not self:_HasConnectedPlayers() then
				self.m_WaitingForBatchAck = false
			end
		end
		if self.m_LoadingInProgress and not self.m_WaitingForBatchAck then
			self.m_LoadingInProgress = false

			if self.m_SkippedDuringLoad > 0 then
				m_Logger:Warning('Project load finished with ' .. self.m_SkippedDuringLoad .. ' skipped commands (assets not found on this level, see errors above)')
			end
		end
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
		if self.m_QueueDelay > 0 then
			self.m_QueueDelay = self.m_QueueDelay - p_DeltaTime
			return
		end
		s_BatchSize = ME_CONFIG.QUEUE_MAX_COMMANDS
	end

	local s_CommandsToExecute = {}
	local s_NewQueue = {}

	local s_nProcessedCommands = 0

	for i, l_Command in pairs(self.m_Queue) do
		if i > s_BatchSize then
			-- Limit reached, shift remaining commands in the queue to the beginning of the array
			table.insert(s_NewQueue, l_Command)
		else
			table.insert(s_CommandsToExecute, l_Command)
			s_nProcessedCommands = i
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

	-- If nothing was actually executed (e.g. the whole batch failed on missing blueprints) nothing
	-- was broadcast, so the client has nothing to spawn and no BatchDone will ever come back ->
	-- don't wait for an ACK, move straight on to the next batch.
	if self.m_LoadingInProgress and (s_ExecutedCount == nil or s_ExecutedCount == 0) then
		self.m_WaitingForBatchAck = false
	end
end

---@param p_Commands table
function ServerTransactionManager:QueueCommands(p_Commands)
	for _, l_Command in pairs(p_Commands) do
		-- Dedicated servers can load the whole scene before anyone connects. Keep
		-- vanilla edits with no server object until the first client supplies its realm.
		if not self.m_ReadyToProcess and self.m_PendingProjectRecords[l_Command]
			and l_Command.type ~= CommandActionType.SpawnGameObjectCommand
			-- not a part: its prefab is spawned earlier in this queue
			and self.m_PendingProjectRecords[l_Command].origin ~= GameObjectOriginType.CustomChild
			and not GameObjectManager:GetGameObject(l_Command.guid) then
			table.insert(self.m_RealmEdits, l_Command)
		else
			table.insert(self.m_Queue, l_Command)
		end
	end
end

---@param p_Commands table
---@param p_UpdatePass UpdatePass
---@return number|nil executedCount
function ServerTransactionManager:_executeCommands(p_Commands, p_UpdatePass)
	local s_ExecutedCommands = {}
	local s_FailedCommands = {}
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
		local s_Called, s_CommandActionResult, s_CARResponseType, s_Reason = pcall(s_CommandAction, self, l_Command, p_UpdatePass)

		if not s_Called then
			m_Logger:Error("Command " .. tostring(l_Command.type) .. " threw: " .. tostring(s_CommandActionResult))
			s_CommandActionResult, s_CARResponseType = nil, CARResponseType.Failure
		end

		if s_CARResponseType == CARResponseType.Success then
			-- A successful load belongs to the scene now. A later deletion must stay deleted.
			self.m_PendingProjectRecords[l_Command] = nil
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
			m_Logger:Warning("Failed to execute command: " .. l_Command.type)
			s_SkippedCount = s_SkippedCount + 1
			table.insert(s_FailedCommands, { command = l_Command, reason = s_Reason })
		else
			m_Logger:Error("Unknown CommandCARResponseType for command: " .. l_Command.type)
		end
	end

	-- m_Logger:Write(json.encode(self.m_GameObjects))

	if self.m_LoadingInProgress and s_SkippedCount > 0 then
		self.m_SkippedDuringLoad = self.m_SkippedDuringLoad + s_SkippedCount
		-- Failed commands are never broadcast, so clients must count them into their sync progress
		-- separately or the progress target is unreachable (stuck syncing -> timeout kick).
		NetEvents:BroadcastLocal('ServerTransactionManager:CommandsSkipped', s_SkippedCount)
	end

	if #s_ExecutedCommands > 0 then
		NetEvents:BroadcastLocal('ServerTransactionManager:CommandsInvoked', json.encode(s_ExecutedCommands), #self.m_Transactions)
	end

	-- After the executed ones: it carries the state the objects have now.
	self:_reportFailedCommands(s_FailedCommands)

	return #s_ExecutedCommands
end

---Tells each sender which of its commands failed, with the state the server kept for the object.
---Only commands from an editor page have an id: a project load reports its skips as a count.
---@param p_Failures table[] { command, reason }
function ServerTransactionManager:_reportFailedCommands(p_Failures)
	local s_Reports = {}

	for _, l_Failure in ipairs(p_Failures) do
		local l_Command = l_Failure.command

		if l_Command.id ~= nil then
			local s_Report = { id = l_Command.id, type = l_Command.type, reason = l_Failure.reason }
			local s_Guid = l_Command.gameObjectTransferData ~= nil and l_Command.gameObjectTransferData.guid or nil
			local s_GameObject = s_Guid ~= nil and GameObjectManager:GetGameObject(s_Guid) or nil

			if s_GameObject ~= nil and s_GameObject.isDeleted ~= true then
				s_Report.name = s_GameObject.name
				s_Report.gameObjectTransferData = {
					guid = s_Guid,
					transform = s_GameObject.transform,
					overrides = s_GameObject.overrides
				}
			end

			s_Reports[l_Command.sender] = s_Reports[l_Command.sender] or {}
			table.insert(s_Reports[l_Command.sender], s_Report)
		end
	end

	for l_PlayerName, l_Report in pairs(s_Reports) do
		local s_Player = PlayerManager:GetPlayerByName(l_PlayerName)

		if s_Player ~= nil then
			NetEvents:SendToLocal('ServerTransactionManager:CommandsFailed', s_Player, l_Report)
		end
	end
end

ServerTransactionManager = ServerTransactionManager()

return ServerTransactionManager
