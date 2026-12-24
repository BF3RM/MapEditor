-- Offline test (no game): the player who sent a command that failed is told why, and the rest of the batch still runs.
-- Run from the root of the repo:
--
--     lua5.4 tools/e2e/server/refused_command_test.lua
local s_Noop = setmetatable({}, { __index = function() return function() end end })

function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function(p_Self, ...)
		local s_Instance = setmetatable({}, p_Self)
		if s_Instance.__init then s_Instance:__init(...) end
		return s_Instance
	end })
	return s_Class
end

function Logger() return s_Noop end

local s_Refused, s_Broadcast = {}, nil
json = { encode = function(p_Value) return p_Value end }
Events = s_Noop
NetEvents = {
	Subscribe = function() end,
	SendToLocal = function(_, p_Name, p_Player, p_Data)
		if p_Name == 'ServerTransactionManager:CommandRefused' then
			p_Data.player = p_Player.name
			table.insert(s_Refused, p_Data)
		end
	end,
	BroadcastLocal = function(_, p_Name, p_Commands)
		if p_Name == 'ServerTransactionManager:CommandsInvoked' then s_Broadcast = p_Commands end
	end
}
SharedUtils = { IsClientModule = function() return false end, IsServerModule = function() return true end }
Realm = {}
PlayerManager = { GetPlayerByName = function(_, p_Name) return p_Name == 'ALICE' and { name = p_Name } or nil end }
GameObjectManager = {
	GetGameObject = function(_, p_Guid) return p_Guid == 'TREE' and { origin = 2 } or nil end,
	SetTransform = function(_, p_Guid, p_Transform) return p_Guid == 'TREE' and p_Transform ~= 'BAD' end,
	EnableGameObject = function(_, p_Guid) return p_Guid == 'TREE' end,
	SetObjectName = function() error('broken') end
}
package.preload['ShaderEditServer'] = function() return {} end
dofile('ext/Shared/Enums/Enums.lua')
dofile('ext/Shared/Modules/CommandActions.lua')
dofile('ext/Server/ServerTransactionManager.lua')

local function Run(p_Sender, p_Type, p_Data, p_History)
	s_Refused, s_Broadcast = {}, nil
	ServerTransactionManager:_executeCommands({
		{ type = p_Type, sender = p_Sender, gameObjectTransferData = p_Data, history = p_History },
		{ type = 'SetTransformCommand', sender = p_Sender, gameObjectTransferData = { guid = 'TREE', transform = 'GOOD' } }
	}, nil)
	assert(#s_Broadcast == 1, 'the rest of the batch still runs')
	return s_Refused[1]
end

local s_Failed = 0
local function Check(p_What, p_Ok)
	print((p_Ok and 'PASS  ' or 'FAIL  ') .. p_What)
	s_Failed = s_Failed + (p_Ok and 0 or 1)
end

local s_Tag = { id = 3 }
local s_Answer = Run('ALICE', 'EnableGameObjectCommand', { guid = 'GONE' }, s_Tag) or {}
Check('enabling a missing object says that it is gone', s_Answer.player == 'ALICE' and s_Answer.guid == 'GONE' and
	s_Answer.reason == 'the object no longer exists' and s_Answer.history == s_Tag and s_Answer.final == true)

s_Answer = Run('ALICE', 'SetTransformCommand', { guid = 'TREE', transform = 'BAD' }) or {}
Check('a failed move of an object that exists is told and can be tried again', s_Answer.reason ~= nil and
	s_Answer.reason ~= 'the object no longer exists' and s_Answer.final == false)

s_Answer = Run('ALICE', 'SetObjectNameCommand', { guid = 'TREE', name = 'x' }) or {}
Check('a command that threw is told', s_Answer.reason ~= nil)

Check('a project load tells nobody', Run('LoadingSaveFile', 'EnableGameObjectCommand', { guid = 'GONE' }) == nil)

print(s_Failed == 0 and 'refused commands: all checks passed' or 'refused commands: ' .. s_Failed .. ' failed')
os.exit(s_Failed == 0 and 0 or 1)
