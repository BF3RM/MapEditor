---@class ClientTransactionManager
---@overload fun():ClientTransactionManager
ClientTransactionManager = class 'ClientTransactionManager'

local EbxEdits = require '__shared/EbxEdits'

---@type Logger
local m_Logger = Logger("ClientTransactionManager", false)

function ClientTransactionManager:__init()
	m_Logger:Write("Initializing ClientTransactionManager")

	self:RegisterVars()
	self:RegisterEvents()
end

function ClientTransactionManager:RegisterVars()
	self:ResetVars()
end

function ClientTransactionManager:ResetVars()
	self.m_Queue = {
		commands = {},
		messages = {},
		delay = 0
	}

	self.m_IsPlayerReady = false
	-- Editor commands sent before the client is ready (see OnSendCommandsToServer).
	self.m_PendingOutgoing = {}
	-- load: the server's LoadState. A sync ends when the server's load is done and the local queue is empty.
	self.m_Syncing = {
		inProgress = false,
		executed = 0,
		load = nil
	}
	-- A resync was requested and its SyncClientContext has not arrived yet.
	self.m_AwaitingSync = false
	-- What the last project load left out (LeftOutObjects.m_Lines), nil until it has ended.
	self.m_RefusedInLoad = nil
	-- The objects whose variation the level does not have, as JSON (MissingVariations), and whether this author brought them.
	self.m_MissingVariations = { groups = '[]', isOwn = true }
	self.m_LastTransactionId = 0 -- Last synced transaction
	self.m_CommandActionResults = {}
	self.m_ExecutedCommandActions = {}
end

function ClientTransactionManager:OnLevelDestroy()
	self:ResetVars()
end

function ClientTransactionManager:OnLoadResources()
	self:ResetVars()
end

function ClientTransactionManager:RegisterEvents()
	Events:Subscribe('GameObjectManager:GameObjectReady', self, self.OnGameObjectReady)
	Events:Subscribe('ClientGameObjectManager:UpdateGameObjectRealm', self, self.OnUpdateGameObjectRealm)

	NetEvents:Subscribe('ServerTransactionManager:CommandsInvoked', self, self.OnServerCommandsInvoked)
	NetEvents:Subscribe('ServerTransactionManager:LoadProgress', self, self.OnServerLoadProgress)
	NetEvents:Subscribe('ServerTransactionManager:CommandRefused', self, self.OnServerCommandRefused)
	NetEvents:Subscribe('ServerTransactionManager:SyncClientContext', self, self.OnSyncClientContext)
	NetEvents:Subscribe('LeftOutObjects:Line', self, self.OnLeftOutLine)
	NetEvents:Subscribe('MissingVariations:Groups', self, self.OnMissingVariations)
end

---@param p_Message Message
function ClientTransactionManager:OnEngineMessage(p_Message)
	if p_Message.type == MessageType.CoreEnteredIngameMessage then
		self:ClientReady()
	elseif p_Message.type == MessageType.ClientStateRequestUnloadMessage then
		self:ClientUnready()
	end
end

function ClientTransactionManager:ClientUnready()
	m_Logger:Write("Client Unready")
	self.m_IsPlayerReady = false

	-- Held commands belong to the level that is going away.
	if self.m_PendingOutgoing ~= nil and #self.m_PendingOutgoing > 0 then
		m_Logger:Warning('Dropping ' .. #self.m_PendingOutgoing .. ' editor command batch(es) held before ready: level unloading')
	end

	self.m_PendingOutgoing = {}
end

function ClientTransactionManager:ClientReady()
	--- Client requests all updates that the server has.
	m_Logger:Write("Client READY")
	self.m_IsPlayerReady = true

	-- Debug
	if self.m_LastTransactionId ~= 0 then
		m_Logger:Warning('Some commands were executed before player was ready, should never happen')
	end

	NetEvents:SendLocal("ClientTransactionManager:ClientReady")
	Gameplay:OnClientReady()

	-- Now the server accepts them: send what the editor issued before this point, in order.
	local s_Pending = self.m_PendingOutgoing or {}
	self.m_PendingOutgoing = {}

	for _, l_CommandsJson in ipairs(s_Pending) do
		NetEvents:SendLocal('ClientTransactionManager:InvokeCommands', l_CommandsJson)
	end

	if #s_Pending > 0 then
		m_Logger:Write('Sent ' .. #s_Pending .. ' editor command batch(es) held until ready')
	end
end

---Syncs client content, queuing the missing commands and updating the project loading/syncing state
---@param p_TransferDatas table|nil
---@param p_LastTransactionId number|nil
---@param p_LoadState table the server's LoadState
function ClientTransactionManager:OnSyncClientContext(p_TransferDatas, p_LastTransactionId, p_LoadState)
	m_Logger:Write('Syncing client context')
	self.m_AwaitingSync = false

	if p_LastTransactionId ~= nil and p_TransferDatas ~= nil then -- There is desync
		self:UpdateTransactionId(p_LastTransactionId, true)
		self:SyncClientTransferDatas(p_TransferDatas)
	end

	self.m_Syncing = {
		inProgress = true,
		executed = 0,
		load = p_LoadState
	}

	-- An empty replay of a finished load completes here: no command batch will run to do it.
	self:UpdateSyncingProgress()
end

---@param p_LoadState table the server's LoadState
function ClientTransactionManager:OnServerLoadProgress(p_LoadState)
	-- A client that is not ready gets the load state with its SyncClientContext.
	if not self.m_IsPlayerReady then
		return
	end

	-- Also when done: a project load without commands still ends the client's loading state.
	if not self.m_Syncing.inProgress then
		self.m_Syncing = {
			inProgress = true,
			executed = 0
		}
	end

	self.m_Syncing.load = p_LoadState
	self:UpdateSyncingProgress()
end

--- Recreates the commands that lead to the current state of the server, so the client's GameObjects and UI get updated properly
--- Not a pretty solution, but the only way to avoid having a complicated command storing and updating logic on the server (which would probably still be better)
---@param p_UpdatedGameObjectTransferDatas table[]
function ClientTransactionManager:SyncClientTransferDatas(p_UpdatedGameObjectTransferDatas)
	local s_Commands = {}

	for _, l_GameObjectTransferData in ipairs(p_UpdatedGameObjectTransferDatas) do
		local l_Guid = l_GameObjectTransferData.guid
		local s_Command
		local s_GameObject = GameObjectManager.m_GameObjects[l_Guid]

		-- The server has a copy with the author's values in place of a changed object of the level.
		local s_IsCopy = s_GameObject ~= nil and s_GameObject.origin == GameObjectOriginType.Vanilla and
			l_GameObjectTransferData.origin == GameObjectOriginType.Custom

		if s_GameObject == nil or s_IsCopy then
			if l_GameObjectTransferData ~= nil and l_GameObjectTransferData.isDeleted == false then
				s_Command = {
					type = CommandActionType.SpawnGameObjectCommand,
					gameObjectTransferData = l_GameObjectTransferData
				}

				table.insert(s_Commands, s_Command)
			else
				m_Logger:Error("Object desynced: " .. tostring(l_Guid))
			end
		else
			if l_GameObjectTransferData == nil or l_GameObjectTransferData.isDeleted == true then
				s_Command = {
					type = CommandActionType.DeleteGameObjectCommand,
					gameObjectTransferData = {
						guid = l_Guid
					}
				}

				table.insert(s_Commands, s_Command)
			elseif s_GameObject.isDeleted == true and l_GameObjectTransferData.isDeleted == false then
				s_Command = {
					type = CommandActionType.UndeleteGameObjectCommand,
					gameObjectTransferData = l_GameObjectTransferData
				}

				table.insert(s_Commands, s_Command)
			else
				if not EbxEdits.SameValue(s_GameObject.overrides or {}, l_GameObjectTransferData.overrides or {}) then
					table.insert(s_Commands, {
						type = CommandActionType.SetEBXFieldCommand,
						gameObjectTransferData = {
							guid = l_Guid,
							edits = GameObject.EditsBetween(s_GameObject.overrides, l_GameObjectTransferData.overrides)
						}
					})
				end

				local s_ComparisonGameObjectTransferData = s_GameObject:GetGameObjectTransferData()
				local s_Changes = GetChanges(s_ComparisonGameObjectTransferData, l_GameObjectTransferData)

				for _, l_Change in pairs(s_Changes) do
					-- Reset per change: the no-op branches below don't set s_Command, so inserting a
					-- stale value from a previous iteration would replay a bogus/duplicate command.
					s_Command = nil

					if l_Change == "transform" then
						s_Command = {
							type = CommandActionType.SetTransformCommand,
							gameObjectTransferData = l_GameObjectTransferData
						}
					elseif l_Change == "isEnabled" then
						if l_GameObjectTransferData.isEnabled then
							s_Command = {
								type = CommandActionType.EnableGameObjectCommand,
								gameObjectTransferData = {
									guid = l_Guid
								}
							}
						else
							s_Command = {
								type = CommandActionType.DisableGameObjectCommand,
								gameObjectTransferData = {
									guid = l_Guid
								}
							}
						end
					elseif l_Change == "variation" then
						s_Command = {
							type = CommandActionType.SetVariationCommand,
							gameObjectTransferData = {
								guid = l_Guid,
								variation = l_GameObjectTransferData.variation
							}
						}
					elseif l_Change == "name" then
						s_Command = {
							type = CommandActionType.SetObjectNameCommand,
							gameObjectTransferData = {
								guid = l_Guid,
								name = l_GameObjectTransferData.name
							}
						}
					-- elseif l_Change == "gameEntities" then
					-- 	m_Logger:Write("Before: ")
					-- 	m_Logger:WriteTable(s_ComparisonGameObjectTransferData.gameEntities)
					-- 	m_Logger:Write("--------------")

					-- 	m_Logger:Write("Updated Game Entities: ")
					-- 	m_Logger:WriteTable(l_GameObjectTransferData.gameEntities)
					-- 	m_Logger:Write("--------------")

					elseif l_Change == "parentData" then
						-- TODO: add this when changing parent data is implemented
					elseif l_Change == "realm" or l_Change == "origin" or l_Change == "gameEntities" or l_Change == "localTransform" or l_Change == "timeStamp" or l_Change == "parts" or l_Change == "overrides" then
						-- Engine-managed / internal fields, not user-editable: realm & origin are set by the
						-- server, gameEntities/localTransform are derived from the spawn+transform we already
						-- replay, timeStamp is bookkeeping, a changed part has its own entry, and the overrides have
						-- their command above. None map to a client command, so intentionally do nothing instead of
						-- logging them as unhandled (they fire on every normal update).
					else
						m_Logger:Error("Found an unhandled change: " .. l_Change)
					end

					-- Only queue a real command; no-op branches above leave s_Command nil.
					if s_Command ~= nil then
						table.insert(s_Commands, s_Command)
					end
				end
			end
		end
	end

	self:QueueCommands(s_Commands)
end

---@param p_DeltaTime number
---@param p_UpdatePass UpdatePass
function ClientTransactionManager:OnUpdatePass(p_DeltaTime, p_UpdatePass)
	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim or (#self.m_Queue.commands == 0 and #self.m_Queue.messages == 0) then
		return
	end

	-- The server can have a new object earlier than this client. Without its data the object would be missing here, and
	-- with its data but no meshes the game would crash.
	if StagedBundles:IsLoading() then
		return
	end

	local s_Messages = {}

	for _, l_Message in pairs(self.m_Queue.messages) do
		m_Logger:Write("Executing message in the correct UpdatePass: " .. l_Message.type)
		table.insert(s_Messages, l_Message)
	end

	self:ExecuteMessages(s_Messages, p_UpdatePass)

	if #self.m_Queue.messages > 0 then
		self.m_Queue.messages = {}
	end

	-- During a bulk load/sync we drain FAST (no time delay): the SERVER gates the batches (waits
	-- for our BatchDone before sending the next), so we can't be flooded. Outside loading keep the
	-- original time pacing for smooth user-edit replays.
	local s_Syncing = self.m_Syncing.inProgress

	if not s_Syncing then
		self.m_Queue.delay = self.m_Queue.delay - p_DeltaTime

		if self.m_Queue.delay > 0 then
			return
		end
	end

	local s_CommandsToExecute = {}
	local s_NewQueue = {}
	local s_nProcessedCommands = 0

	for i, l_Command in pairs(self.m_Queue.commands) do
		if i > ME_CONFIG.QUEUE_MAX_COMMANDS then
			-- Limit reached, shift remaining commands in the queue to the beginning of the array
			table.insert(s_NewQueue, l_Command)
		else
			table.insert(s_CommandsToExecute, l_Command)
			s_nProcessedCommands = i
		end
	end

	self.m_Queue.commands = s_NewQueue
	m_Logger:Write('Executing ' .. s_nProcessedCommands .. ' queued commands, ' .. #self.m_Queue.commands .. ' left in queue')

	if not s_Syncing then
		self.m_Queue.delay = ME_CONFIG.QUEUE_DELAY_PER_COMMAND * s_nProcessedCommands
	end

	self:_executeCommands(s_CommandsToExecute, p_UpdatePass)

	-- Finished the current batch during a bulk load -> let the server send the next one. (This tick
	-- only runs when there were commands, and next tick early-returns on an empty queue, so it fires
	-- once per drained batch.)
	if s_Syncing and #self.m_Queue.commands == 0 then
		NetEvents:SendLocal('ClientTransactionManager:BatchDone')
	end
end

---@param p_CommandsJson string
---@param p_TransactionId number
function ClientTransactionManager:OnServerCommandsInvoked(p_CommandsJson, p_TransactionId)
	m_Logger:Write('OnServerCommandsInvoked')

	-- Check if player is ready, otherwise ignore as it will be sent when the player tells the server that it's ready
	if not self.m_IsPlayerReady then
		m_Logger:Write('Received commands before client is ready, ignoring.')
		return
	end

	local s_Commands = DecodeParams(json.decode(p_CommandsJson))

	if not s_Commands then
		m_Logger:Warning('Commands not queued due to incorrect command format ')
		return
	end

	if self.m_LastTransactionId + #s_Commands ~= p_TransactionId then
		m_Logger:Warning('Client is not synced, requesting sync')
		self.m_AwaitingSync = true
		NetEvents:SendLocal('ClientTransactionManager:RequestSync', self.m_LastTransactionId)
		return
	end

	self:UpdateTransactionId(p_TransactionId, false)

	-- Queue commands, in case there are commands pending that are first in order
	self:QueueCommands(s_Commands)
end

---The server refused one of this client's commands: { guid, type, reason }. It was never broadcast.
function ClientTransactionManager:OnServerCommandRefused(p_Json)
	local s_Ok, s_Data = pcall(function() return json.decode(p_Json) end)

	if s_Ok and type(s_Data) == 'table' then
		WebUpdater:AddUpdate('CommandRefused', s_Data)
	end
end

---Shows what the project load left out, as refused commands of the author. A page that boots later asks for it.
function ClientTransactionManager:ReportRefusedInLoad()
	if not WebUpdater.m_TakesResponses then
		return
	end

	local s_Lines = self.m_RefusedInLoad or {}
	local s_Texts = {}

	for l_Text, _ in pairs(s_Lines) do
		table.insert(s_Texts, l_Text)
	end

	table.sort(s_Texts)

	for _, l_Text in ipairs(s_Texts) do
		WebUpdater:AddUpdate('CommandRefused', { type = CommandActionType.SpawnGameObjectCommand, reason = l_Text, leftOut = s_Lines[l_Text] })
	end
end

---@param p_Groups string JSON
---@param p_Author string|nil the player whose command changed them. Nil when a load did.
function ClientTransactionManager:OnMissingVariations(p_Groups, p_Author)
	local s_IsOwn = p_Author == nil or p_Author == PlayerManager:GetLocalPlayer().name
	self.m_MissingVariations = { groups = p_Groups, isOwn = s_IsOwn }
	self:ReportMissingVariations()
end

---A page that boots later asks for them.
function ClientTransactionManager:ReportMissingVariations()
	if WebUpdater.m_TakesResponses then
		WebUpdater:AddUpdate('SetMissingVariations', self.m_MissingVariations)
	end
end

---The server has a new line for the Output Log, or an author took what a line names out of the project or put it back.
---@param p_State 'kept'|'removed'|''
function ClientTransactionManager:OnLeftOutLine(p_Text, p_State)
	local s_Lines = self.m_RefusedInLoad or (self.m_Syncing.load or {}).refused
	-- Until the load has ended, ReportRefusedInLoad shows it.
	local s_IsNew = self.m_RefusedInLoad ~= nil and s_Lines[p_Text] == nil

	if s_Lines ~= nil then
		s_Lines[p_Text] = p_State
	end

	if s_IsNew then
		WebUpdater:AddUpdate('CommandRefused', { type = CommandActionType.SpawnGameObjectCommand, reason = p_Text, leftOut = p_State })
	else
		WebUpdater:AddUpdate('SetLeftOut', { reason = p_Text, leftOut = p_State })
	end
end

---Queues commands for their execution
---@param p_Commands table
function ClientTransactionManager:QueueCommands(p_Commands)
	for _, l_Command in pairs(p_Commands) do
		table.insert(self.m_Queue.commands, l_Command)
	end
end

---Executes the commands given
---@param p_Commands table
---@param p_UpdatePass UpdatePass
---@return boolean
function ClientTransactionManager:_executeCommands(p_Commands, p_UpdatePass)
	for _, l_Command in pairs(p_Commands) do
		local s_CommandAction = CommandActions[l_Command.type]
		---@cast s_CommandAction function

		if s_CommandAction == nil then
			m_Logger:Error("Attempted to call a nil command action: " .. l_Command.type)
			return false
		end

		if self.m_Syncing.inProgress then
			self.m_Syncing.executed = self.m_Syncing.executed + 1
		end

		m_Logger:Write('Executing command ' .. l_Command.type)
		-- Same guard as the server: a throwing command is a failed command, not an aborted batch
		-- (and, mid-sync, not a load that never reaches its progress target).
		local s_Called, s_CommandActionResult, s_CARResponseType = pcall(s_CommandAction, self, l_Command, p_UpdatePass)
		---@cast s_CommandActionResult CommandActionResult
		---@cast s_CARResponseType CARResponseType

		if not s_Called then
			m_Logger:Error("Command " .. tostring(l_Command.type) .. " threw: " .. tostring(s_CommandActionResult))
			s_CommandActionResult, s_CARResponseType = nil, CARResponseType.Failure
		end

		if s_CARResponseType == CARResponseType.Success then
			-- Same as the server: a revert/undo-apply succeeds with no result to echo to the WebUI.
			if s_CommandActionResult == nil then
				m_Logger:Write("Command " .. tostring(l_Command.type) .. " succeeded without a result")
			elseif s_CommandActionResult.gameObjectTransferData == nil then
				m_Logger:Error("There must be a gameObjectTransferData defined for sending back the CommandActionResult.")
			end

			if s_CommandActionResult == nil then
				-- nothing to echo
			elseif s_CommandActionResult.type == CARType.UndeletedGameObject then
				-- Vanilla undeleted objects are already spawned and in lua, we set the parent ready so it's sent alongside
				-- its children plus all their entities to WebUI
				local s_GameObject = GameObjectManager.m_GameObjects[s_CommandActionResult.gameObjectTransferData.guid]
				self:OnGameObjectReady(s_GameObject)
			elseif s_CommandActionResult.type ~= CARType.SpawnedGameObject then
				-- Spawned objects are sent when they are ready on OnGameObjectReady
				table.insert(self.m_CommandActionResults, s_CommandActionResult)
			end
		elseif s_CARResponseType == CARResponseType.Queue then
			m_Logger:Write("Queued command: " .. l_Command.type)
			table.insert(self.m_Queue.commands, l_Command)
		elseif s_CARResponseType == CARResponseType.Failure then
			-- TODO: Handle errors
			m_Logger:Warning("Failed to execute command: " .. l_Command.type)
		else
			m_Logger:Error("Unknown CARResponseType for command: " .. l_Command.type)
		end
	end

	self:UpdateSyncingProgress()

	if #self.m_CommandActionResults > 0 then
		self:SendCommandActionResults()
	end

	return true
end

---Sends the results in the order in which the commands ran. A respawn deletes and spawns the same guid.
function ClientTransactionManager:SendCommandActionResults()
	self:AddResponse(self.m_CommandActionResults)
	self.m_CommandActionResults = {}
end

---Advances the syncing UI state, completing the sync once the server's load is done and every command
---it sent has run here. Called after executing a command batch and on each server load state.
function ClientTransactionManager:UpdateSyncingProgress()
	local s_Syncing = self.m_Syncing

	if not s_Syncing.inProgress then
		return
	end

	local s_Load = s_Syncing.load
	local s_Queued = #self.m_Queue.commands

	if s_Load.done and s_Queued == 0 and not self.m_AwaitingSync then
		Events:DispatchLocal('UIManager:LoadingComplete')

		if s_Load.skipped > 0 then
			m_Logger:Warning('Project loaded with ' .. s_Load.skipped .. ' objects skipped: their assets are not loaded on this level (save from another map, or made with extra content/bundle mods?)')
		end

		-- A resync ends here too, with the load that the author knows already.
		if self.m_RefusedInLoad == nil then
			self.m_RefusedInLoad = s_Load.refused
			self:ReportRefusedInLoad()
		end

		self.m_Syncing = {
			inProgress = false,
			executed = 0,
			load = nil
		}
		return
	end

	local s_ServerRemaining = 0

	if not s_Load.done then
		self.m_RefusedInLoad = nil
		s_ServerRemaining = math.max(s_Load.total - s_Load.processed, 0)
	end

	Events:DispatchLocal('UIManager:SyncingProgress', s_Syncing.executed, s_Syncing.executed + s_Queued + s_ServerRemaining)
end

---comment
---@return table
function ClientTransactionManager:GetExecutedCommandActions()
	return self.m_ExecutedCommandActions
end

---Sends results to the UI, and keeps them for a UI that starts later.
---@param p_CommandActionResults CommandActionResult[]
function ClientTransactionManager:AddResponse(p_CommandActionResults)
	local s_Response = assert(json.encode(p_CommandActionResults))
	table.insert(self.m_ExecutedCommandActions, s_Response)
	WebUpdater:AddResponse(s_Response)
end

---@param p_Messages string
function ClientTransactionManager:OnReceiveMessages(p_Messages)
	self:ExecuteMessages(p_Messages, nil)
end

---@param p_Messages string|table
---@param p_UpdatePass UpdatePass?
---@return boolean success
function ClientTransactionManager:ExecuteMessages(p_Messages, p_UpdatePass)
	local s_Messages = p_Messages

	if type(p_Messages) == "string" then
		---@cast s_Messages table
		s_Messages = DecodeParams(json.decode(p_Messages))
	end

	for _, l_Message in pairs(s_Messages) do
		local s_MessageAction = MessageActions[l_Message.type]

		if s_MessageAction == nil then
			m_Logger:Error("Attempted to call a nil function: " .. l_Message.type)
			return false
		end

		m_Logger:Write('Executing message ' .. l_Message.type)
		local s_CARResponseType = s_MessageAction(self, l_Message, p_UpdatePass)

		if s_CARResponseType == CARResponseType.Success then
			m_Logger:Write('Executed message of type ' .. l_Message.type .. ' successfully')
		elseif s_CARResponseType == CARResponseType.Queue then
			table.insert(self.m_Queue.messages, l_Message)
		elseif s_CARResponseType == CARResponseType.Failure then
			m_Logger:Error("Failed to get a valid return for executing message: " .. tostring(l_Message.type))
		else
			m_Logger:Error("Unknown CARResponseType for message: " .. l_Message.type)
		end
	end

	return true
end

---@param p_TransactionId number
---@param p_IsFirstUpdate boolean?
function ClientTransactionManager:UpdateTransactionId(p_TransactionId, p_IsFirstUpdate)
	if p_TransactionId < self.m_LastTransactionId then
		m_Logger:Error("Client's transaction id is greater than the server's. This should never happen.")
		return
	end

	--- Desync should only happen when a player first loads in (transactionId is 0), otherwise we fucked up.
	if p_IsFirstUpdate and p_TransactionId ~= self.m_LastTransactionId and self.m_LastTransactionId ~= 0 then
		m_Logger:Warning("Client is desynced, syncing it. This should rarely happen, did the client hung up? network problem? Please report it on the repo.")
	end

	self.m_LastTransactionId = p_TransactionId
end

---@param p_GameObject GameObject
function ClientTransactionManager:CreateCommandActionResultsRecursively(p_GameObject)
	local s_GameObjectTransferData = p_GameObject:GetGameObjectTransferData()

	local s_CommandActionResult = {
		sender = p_GameObject.creatorName,
		type = CARType.SpawnedGameObject,
		gameObjectTransferData = s_GameObjectTransferData,
	}

	if p_GameObject.children then
		for _, s_ChildGameObject in pairs(p_GameObject.children) do
			self:CreateCommandActionResultsRecursively(s_ChildGameObject)
		end
	end

	table.insert(self.m_CommandActionResults, s_CommandActionResult)
	p_GameObject.isAnnounced = true
end

---@param p_GameObject GameObject
function ClientTransactionManager:OnGameObjectReady(p_GameObject)
	--m_Logger:Write("ClientTransactionManager:OnGameObjectReady(p_GameObject)")
	self:CreateCommandActionResultsRecursively(p_GameObject)

	if #self.m_CommandActionResults > 0 then
		--m_Logger:Write("Sending stuff to JS")
		self:SendCommandActionResults()
	else
		m_Logger:Error("OnGameObjectReady: No results were yielded for some reason")
	end
end

---@param p_GameObject GameObject
function ClientTransactionManager:OnUpdateGameObjectRealm(p_GameObject)
	if p_GameObject == nil then
		m_Logger:Error("OnUpdateGameObjectRealm: GameObject is nil")
		return
	end

	-- A deferred spawn will carry the current realm when it reaches the page.
	if not p_GameObject.isAnnounced then
		return
	end

	self:AddResponse({ {
		type = CARType.SetRealm,
		gameObjectTransferData = {
			guid = tostring(p_GameObject.guid),
			realm = p_GameObject.realm
		}
	} })
end

function ClientTransactionManager:OnSendCommandsToServer(p_Commands)
	-- The editor can be open before the client is in game (the WebUI boots on Level:Loaded, e.g. the
	-- DEV_AUTO_ENTER_EDITOR path, ~2 s before CoreEnteredIngameMessage on a slow client). The server
	-- drops commands from a player that is not ready yet, with only a console warning, while the
	-- WebUI already recorded them in its history: a spawn made in that window silently never
	-- happened. Hold them until ClientReady instead.
	if not self.m_IsPlayerReady then
		table.insert(self.m_PendingOutgoing, p_Commands)
		m_Logger:Write('Holding editor commands until the client is ready (' .. #self.m_PendingOutgoing .. ' batch(es))')
		return
	end

	NetEvents:SendLocal('ClientTransactionManager:InvokeCommands', p_Commands)
end

ClientTransactionManager = ClientTransactionManager()

return ClientTransactionManager
