---@class ClientTransactionManager
---@overload fun():ClientTransactionManager
ClientTransactionManager = class 'ClientTransactionManager'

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
	self.m_Syncing = {
		inProgress = false,
		targetCommandNum = 0,
		currentCommandNum = 0
	}
	self.m_LastTransactionId = 0 -- Last synced transaction
	self.m_CommandActionResults = {}
	self.m_ExecutedCommandActions = {}
	-- Commands the server SKIPPED during a bulk load (failed server-side, never broadcast); they
	-- count into the syncing progress or the target is never reached (stuck syncing -> timeout kick).
	self.m_SyncSkippedCount = 0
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
	NetEvents:Subscribe('ServerTransactionManager:CommandsSkipped', self, self.OnServerCommandsSkipped)
	NetEvents:Subscribe('ServerTransactionManager:CommandsFailed', self, self.OnServerCommandsFailed)
	NetEvents:Subscribe('ServerTransactionManager:SyncClientContext', self, self.OnSyncClientContext)
	NetEvents:Subscribe('ServerTransactionManager:ResetVars', self, self.ResetVars)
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
---@param p_TransferDatas table
---@param p_LastTransactionId any
---@param p_ProjectLastTransactionId any
---@param p_PreviousSkips number|nil
function ClientTransactionManager:OnSyncClientContext(p_TransferDatas, p_LastTransactionId, p_ProjectLastTransactionId, p_PreviousSkips)
	-- The server has already subtracted earlier failures from the sync target.
	-- Carry them only for the load report, including when the client joins late.
	self.m_SyncSkippedCount = p_PreviousSkips or 0
	m_Logger:Write('Syncing client context')

	if p_LastTransactionId ~= nil and p_TransferDatas ~= nil then -- There is desync
		self:UpdateTransactionId(p_LastTransactionId, true)
		self:SyncClientTransferDatas(p_TransferDatas, p_ProjectLastTransactionId)
	else -- No desync
		if p_ProjectLastTransactionId then
			self.m_Syncing = {
				inProgress = true,
				targetCommandNum = p_ProjectLastTransactionId,
				currentCommandNum = 0
			}

			Events:DispatchLocal('UIManager:SyncingProgress', self.m_Syncing.currentCommandNum, self.m_Syncing.targetCommandNum)
		else
			self:FinishProjectSync()
		end
	end
end

--- Recreates the commands that lead to the current state of the server, so the client's GameObjects and UI get updated properly
--- Not a pretty solution, but the only way to avoid having a complicated command storing and updating logic on the server (which would probably still be better)
---@param p_UpdatedGameObjectTransferDatas table
---@param p_ProjectLastTransactionId number|nil
function ClientTransactionManager:SyncClientTransferDatas(p_UpdatedGameObjectTransferDatas, p_ProjectLastTransactionId)
	local s_Commands = {}
	-- Changes on parts of placed prefabs. The prefab builds its parts, so they come after all spawns.
	local s_PartCommands = {}
	-- In creation order: a prefab has to be there before an object that replaces one of its parts.
	local s_Guids = {}

	for l_Guid, _ in pairs(p_UpdatedGameObjectTransferDatas) do
		table.insert(s_Guids, l_Guid)
	end

	table.sort(s_Guids, function(a, b)
		local s_A = p_UpdatedGameObjectTransferDatas[a].timeStamp or 0
		local s_B = p_UpdatedGameObjectTransferDatas[b].timeStamp or 0

		if s_A == s_B then
			return tostring(a) < tostring(b)
		end

		return s_A < s_B
	end)

	for _, l_Guid in ipairs(s_Guids) do
		local l_GameObjectTransferData = p_UpdatedGameObjectTransferDatas[l_Guid]
		local s_Command
		local s_GameObject = GameObjectManager.m_GameObjects[l_Guid]

		if s_GameObject == nil then
			if l_GameObjectTransferData.origin == GameObjectOriginType.CustomChild then
				local function AddPartCommand(p_Type, p_Data)
					p_Data.guid = l_Guid
					table.insert(s_PartCommands, { type = p_Type, gameObjectTransferData = p_Data })
				end

				if l_GameObjectTransferData.isDeleted then
					AddPartCommand(CommandActionType.DeleteGameObjectCommand, {})
				else
					AddPartCommand(CommandActionType.SetTransformCommand, { transform = l_GameObjectTransferData.transform })
					AddPartCommand(CommandActionType.SetObjectNameCommand, { name = l_GameObjectTransferData.name })

					if l_GameObjectTransferData.isEnabled == false then
						AddPartCommand(CommandActionType.DisableGameObjectCommand, {})
					end

					if l_GameObjectTransferData.isSelectable == false then
						AddPartCommand(CommandActionType.SetSelectableCommand, { isSelectable = false })
					end
				end
			elseif l_GameObjectTransferData ~= nil and l_GameObjectTransferData.isDeleted == false then
				s_Command = {
					type = CommandActionType.SpawnGameObjectCommand,
					gameObjectTransferData = l_GameObjectTransferData
				}

				table.insert(s_Commands, s_Command)

				-- The spawn makes a visible, selectable object with the name of its blueprint.
				if l_GameObjectTransferData.name ~= l_GameObjectTransferData.blueprintCtrRef.name then
					table.insert(s_Commands, {
						type = CommandActionType.SetObjectNameCommand,
						gameObjectTransferData = { guid = l_Guid, name = l_GameObjectTransferData.name }
					})
				end

				if l_GameObjectTransferData.isEnabled == false then
					table.insert(s_Commands, {
						type = CommandActionType.DisableGameObjectCommand,
						gameObjectTransferData = { guid = l_Guid }
					})
				end

				if l_GameObjectTransferData.isSelectable == false then
					table.insert(s_Commands, {
						type = CommandActionType.SetSelectableCommand,
						gameObjectTransferData = { guid = l_Guid, isSelectable = false }
					})
				end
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
					elseif l_Change == "isSelectable" then
						s_Command = {
							type = CommandActionType.SetSelectableCommand,
							gameObjectTransferData = {
								guid = l_Guid,
								isSelectable = l_GameObjectTransferData.isSelectable
							}
						}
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
					elseif l_Change == "realm" or l_Change == "origin" or l_Change == "gameEntities" or l_Change == "localTransform" or l_Change == "timeStamp" then
						-- Engine-managed / internal fields, not user-editable: realm & origin are set by the
						-- server, gameEntities/localTransform are derived from the spawn+transform we already
						-- replay, and timeStamp is bookkeeping. None map to a client command, so intentionally
						-- do nothing instead of logging them as unhandled (they fire on every normal update).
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

	for _, l_Command in ipairs(s_PartCommands) do
		table.insert(s_Commands, l_Command)
	end

	self.m_Syncing = {
		inProgress = true,
		targetCommandNum = p_ProjectLastTransactionId or #s_Commands, -- Target is either the last command that is sent or, if there is a project loading, the last command number
		currentCommandNum = 0
	}

	self:QueueCommands(s_Commands)
end

---@param p_DeltaTime number
---@param p_UpdatePass UpdatePass
function ClientTransactionManager:OnUpdatePass(p_DeltaTime, p_UpdatePass)
	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim or (#self.m_Queue.commands == 0 and #self.m_Queue.messages == 0) then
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
		if self.m_Queue.delay > 0 then
			self.m_Queue.delay = self.m_Queue.delay - p_DeltaTime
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
		NetEvents:SendLocal('ClientTransactionManager:RequestSync', self.m_LastTransactionId)
		return
	end

	self:UpdateTransactionId(p_TransactionId, false)

	-- Queue commands, in case there are commands pending that are first in order
	self:QueueCommands(s_Commands)
end

---The server SKIPPED p_Count commands of a bulk load (they failed server-side, e.g. a save
---referencing blueprints whose bundles aren't loaded on this level). They are never broadcast,
---so count them into the syncing progress here or the target is never reached.
---@param p_Count number
function ClientTransactionManager:OnServerCommandsSkipped(p_Count)
	if not self.m_Syncing.inProgress or type(p_Count) ~= 'number' or p_Count <= 0 then
		return
	end

	self.m_Syncing.currentCommandNum = self.m_Syncing.currentCommandNum + p_Count
	-- Counts arrive over NetEvents as floats (449.0); keep an integer so the message reads "449".
	self.m_SyncSkippedCount = self.m_SyncSkippedCount + math.floor(tonumber(p_Count) or 0)
	self:UpdateSyncingProgress()
end

---The server could not run these commands of ours. A drag and an inspector edit show here before the
---server answers, so put back what the server still has, then let the WebUI drop them from its history.
---@param p_FailedCommands table
function ClientTransactionManager:OnServerCommandsFailed(p_FailedCommands)
	if not self.m_IsPlayerReady then
		return
	end

	local s_CommandActionResults = {}
	local s_Failures = {}

	for _, l_Command in ipairs(p_FailedCommands) do
		local s_ServerState = l_Command.gameObjectTransferData

		if s_ServerState == nil then
			-- the server does not have the object: nothing to put back
		elseif l_Command.type == CommandActionType.SetTransformCommand then
			self:QueueCommands({ {
				type = CommandActionType.SetTransformCommand,
				gameObjectTransferData = { guid = s_ServerState.guid, transform = s_ServerState.transform }
			} })
		elseif l_Command.type == CommandActionType.SetEBXFieldCommand or l_Command.type == CommandActionType.ApplyBlueprintOverridesCommand then
			table.insert(s_CommandActionResults, {
				type = CARType.SetField,
				gameObjectTransferData = { guid = s_ServerState.guid, overrides = s_ServerState.overrides or {}, replaceOverrides = true }
			})
		end

		table.insert(s_Failures, { id = l_Command.id, type = l_Command.type, name = l_Command.name, reason = l_Command.reason })
	end

	if #s_CommandActionResults > 0 then
		WebUpdater:AddUpdate('HandleResponse', s_CommandActionResults)
	end

	WebUpdater:AddUpdate('CommandsFailed', s_Failures)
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
	local s_CommandActionResults = {} ---@cast s_CommandActionResults CommandActionResult[]

	for _, l_Command in pairs(p_Commands) do
		local s_CommandAction = CommandActions[l_Command.type]
		---@cast s_CommandAction function

		if s_CommandAction == nil then
			m_Logger:Error("Attempted to call a nil command action: " .. l_Command.type)
			return false
		end

		if self.m_Syncing.inProgress then
			self.m_Syncing.currentCommandNum = self.m_Syncing.currentCommandNum + 1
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
				table.insert(s_CommandActionResults, s_CommandActionResult)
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

	if #s_CommandActionResults > 0 then
		WebUpdater:AddUpdate('HandleResponse', s_CommandActionResults)
		table.insert(self.m_ExecutedCommandActions, json.encode(s_CommandActionResults))
	end

	return true
end

function ClientTransactionManager:FinishProjectSync()
	Events:DispatchLocal('UIManager:LoadingComplete')
	if self.m_SyncSkippedCount > 0 then
		local s_Message = string.format('Project loaded with %d objects skipped. Check the required bundles and content packs.', self.m_SyncSkippedCount)
		m_Logger:Warning(s_Message)
		-- Logger writes to the game log. Also notify the editor Console (LOGLEVEL.WARNING).
		WebUI:ExecuteJS('window.Log(3, ' .. json.encode(s_Message) .. ')')
		self.m_SyncSkippedCount = 0
	end
end

---Advances the syncing UI state, completing the load when the target is reached. Called after
---executing a command batch and when the server reports skipped commands.
function ClientTransactionManager:UpdateSyncingProgress()
	if not self.m_Syncing.inProgress then
		return
	end

	if self.m_Syncing.currentCommandNum < self.m_Syncing.targetCommandNum then
		Events:DispatchLocal('UIManager:SyncingProgress', self.m_Syncing.currentCommandNum, self.m_Syncing.targetCommandNum)
	else
		-- This command batch finished the loading of the project
		self:FinishProjectSync()

		self.m_Syncing = {
			inProgress = false,
			targetCommandNum = 0,
			currentCommandNum = 0
		}
	end
end

---comment
---@return table
function ClientTransactionManager:GetExecutedCommandActions()
	return self.m_ExecutedCommandActions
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
			-- The page has no deleted objects. One can be here: an undeleted object keeps the parts deleted before it.
			if not s_ChildGameObject.isDeleted then
				self:CreateCommandActionResultsRecursively(s_ChildGameObject)
			end
		end
	end

	table.insert(self.m_CommandActionResults, s_CommandActionResult)
end

---@param p_GameObject GameObject
function ClientTransactionManager:OnGameObjectReady(p_GameObject)
	--m_Logger:Write("ClientTransactionManager:OnGameObjectReady(p_GameObject)")
	self:CreateCommandActionResultsRecursively(p_GameObject)

	if #self.m_CommandActionResults > 0 then
		--m_Logger:Write("Sending stuff to JS")
		WebUpdater:AddUpdate('HandleResponse', self.m_CommandActionResults)
		table.insert(self.m_ExecutedCommandActions, json.encode(self.m_CommandActionResults))
	else
		m_Logger:Error("OnGameObjectReady: No results were yielded for some reason")
	end

	self.m_CommandActionResults = {}
end

---@param p_GameObject GameObject
function ClientTransactionManager:OnUpdateGameObjectRealm(p_GameObject)
	if p_GameObject == nil then
		m_Logger:Error("OnUpdateGameObjectRealm: GameObject is nil")
		return
	end

	WebUpdater:AddUpdate('HandleRealmUpdate', {
		guid = tostring(p_GameObject.guid),
		realm = p_GameObject.realm
	})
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
