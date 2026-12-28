-- A command that fails on the server is reported to the player who sent it, and only to him. Run from the
-- repo root: lua5.4 <this file>
function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function()
		local s_Instance = setmetatable({}, s_Class)
		s_Instance:__init()
		return s_Instance
	end })
	return s_Class
end

local s_Noop = setmetatable({}, { __index = function() return function() end end })
function Logger() return s_Noop end
Events = s_Noop
UpdatePass = { UpdatePass_PreSim = 1 }
CARResponseType = { Success = 1, Queue = 2, Failure = 3 }
ME_CONFIG = { QUEUE_MAX_COMMANDS = 10, LOAD_BATCH_SIZE = 10, QUEUE_DELAY_PER_COMMAND = 0 }
json = { encode = function(p_Value) return p_Value end, decode = function(p_Value) return p_Value end }
function DecodeParams(p_Table) return p_Table end
dofile("ext/Shared/Enums/Enums.lua")

-- Everything the server sends, in order. The client below is the page's own player, ALICE.
local m_Handlers, m_Sent = {}, {}
local function Deliver(p_Event, p_Player, ...)
	table.insert(m_Sent, { event = p_Event, player = p_Player })
	local s_Handler = m_Handlers[p_Event]
	if s_Handler ~= nil and (p_Player == nil or p_Player.name == "ALICE") then s_Handler[2](s_Handler[1], ...) end
end
NetEvents = {
	Subscribe = function(_, p_Event, p_Self, p_Function) m_Handlers[p_Event] = { p_Self, p_Function } end,
	BroadcastLocal = function(_, p_Event, ...) Deliver(p_Event, nil, ...) end,
	SendToLocal = function(_, p_Event, p_Player, ...) Deliver(p_Event, p_Player, ...) end,
	SendLocal = function() end
}
local m_Players = { ALICE = { name = "ALICE", onlineId = 1 }, BOB = { name = "BOB", onlineId = 2 } }
PlayerManager = { GetPlayers = function() return m_Players end, GetPlayerByName = function(_, p_Name) return m_Players[p_Name] end }

local m_Object = { name = "Tree", transform = "server position", overrides = { colour = "server colour" } }
GameObjectManager = { GetGameObject = function(_, p_Guid) return p_Guid == "TREE" and m_Object or nil end }

local m_Page = {}
WebUpdater = { AddUpdate = function(_, p_Path, p_Payload) table.insert(m_Page, { path = p_Path, payload = p_Payload }) end }

local m_Ran, m_Realm = {}, nil
local function Run(p_Fails)
	return function(_, p_Command)
		table.insert(m_Ran, { realm = m_Realm, command = p_Command })
		if m_Realm == "server" and p_Fails == "throws" then error("no such field") end
		if m_Realm == "server" and p_Fails then return nil, CARResponseType.Failure, "it is locked" end
		return { type = "Done", gameObjectTransferData = p_Command.gameObjectTransferData }, CARResponseType.Success
	end
end
CommandActions = { SetTransformCommand = Run(true), SetEBXFieldCommand = Run("throws"), SetObjectNameCommand = Run(false) }

dofile("ext/Server/ServerTransactionManager.lua")
dofile("ext/Client/ClientTransactionManager.lua")
local Server, Client = ServerTransactionManager, ClientTransactionManager
Client.m_IsPlayerReady = true
Server.m_ReadyToProcess = true
Server:SetPlayerReady(m_Players.ALICE, true)
Server:SetPlayerReady(m_Players.BOB, true)

local function Tick()
	m_Sent, m_Page, m_Ran = {}, {}, {}
	m_Realm = "server"
	Server.m_QueueDelay = 0
	Server:OnUpdatePass(0.1, UpdatePass.UpdatePass_PreSim)
	m_Realm = "client"
	Client.m_Queue.delay = 0
	Client:OnUpdatePass(0.1, UpdatePass.UpdatePass_PreSim)
end
local function Update(p_Path)
	for _, l_Update in ipairs(m_Page) do if l_Update.path == p_Path then return l_Update.payload end end
end
local function Command(p_Id, p_Type, p_Guid) return { id = p_Id, type = p_Type, sender = "", gameObjectTransferData = { guid = p_Guid or "TREE" } } end

-- One batch: a move that fails, an edit that throws and a rename that works.
Server:OnInvokeCommands(m_Players.ALICE, { Command(1, "SetTransformCommand"), Command(2, "SetEBXFieldCommand"), Command(3, "SetObjectNameCommand") })
Tick()
local s_Failed = Update("CommandsFailed")
assert(s_Failed ~= nil, "the page is not told that a command failed")
assert(#s_Failed == 2 and s_Failed[1].id == 1 and s_Failed[2].id == 2 and s_Failed[1].name == "Tree", "the page is told which ones")
assert(s_Failed[1].reason == "it is locked", "the page is told why")
assert(#Server.m_Transactions == 1 and Client.m_LastTransactionId == 1, "the rest of the batch still runs")

-- What the page and the client showed ahead of the server goes back to the server's state.
local s_Last = m_Ran[#m_Ran]
assert(s_Last.realm == "client" and s_Last.command.type == "SetTransformCommand" and
	s_Last.command.gameObjectTransferData.transform == "server position", "the client puts the object back")
local s_Fields = Update("HandleResponse")[1]
assert(s_Fields.type == "SetField" and s_Fields.gameObjectTransferData.replaceOverrides and
	s_Fields.gameObjectTransferData.overrides.colour == "server colour", "the inspector gets the server's fields")

-- An object the server does not have.
Server:OnInvokeCommands(m_Players.ALICE, { Command(4, "SetTransformCommand", "GONE") })
Tick()
assert(Update("CommandsFailed")[1].id == 4 and #m_Ran == 1, "reported, nothing to put back")

-- Another player's failure is his alone.
Server:OnInvokeCommands(m_Players.BOB, { Command(5, "SetTransformCommand") })
Tick()
assert(#m_Sent == 1 and m_Sent[1].player == m_Players.BOB and #m_Page == 0, "only the sender is told")

-- A project load skips as before: a count for everyone, no report.
Server.m_LoadingInProgress = true
Server:QueueCommands({ { type = "SetTransformCommand", sender = "LoadingSaveFile", gameObjectTransferData = { guid = "GONE" } } })
Tick()
assert(#m_Sent == 1 and m_Sent[1].event == "ServerTransactionManager:CommandsSkipped" and Server.m_SkippedDuringLoad == 1, "load")
print("failed_command_test: ok")
