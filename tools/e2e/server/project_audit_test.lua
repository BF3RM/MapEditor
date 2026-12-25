-- mapeditor.audit counts the placed objects of the loaded project that are missing or moved.
-- Run from the repo root: lua5.4 <this file>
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

local m_Logger = { Write = function() end, Warning = function() end, Error = function() end }
Logger = setmetatable(m_Logger, { __call = function() return m_Logger end })

local m_Commands = {}
RCON = { RegisterCommand = function(_, p_Name, _, p_Handler) m_Commands[p_Name] = p_Handler end }
RemoteCommandFlag = { RequiresLogin = 1 }
ME_CONFIG = { DEV_RCON_HARNESS = true }
DevVehicleDrives = { Register = function() end }
DevVehicleHarness = { Register = function() end }
json = { encode = function(p_Value) return p_Value end }
GameObjectOriginType = { Vanilla = 1, Custom = 2, CustomChild = 3 }

local function At(p_X) return { trans = { x = p_X, y = 2, z = 3 } } end

local function Saved(p_Guid, p_X, p_Origin, p_IsDeleted)
	return { guid = p_Guid, name = "name of " .. p_Guid, transform = At(p_X), origin = p_Origin or GameObjectOriginType.Custom,
		isDeleted = p_IsDeleted }
end

local m_Level = {
	PLACED = { transform = At(10.01) },
	MOVED = { transform = At(25) },
	DELETED = { transform = At(30), isDeleted = true },
}
GameObjectManager = { GetGameObject = function(_, p_Guid) return m_Level[p_Guid] end }
DataBaseManager = { m_ExportDataName = "data" }
ProjectManager = { ExportProject = function(_, p_Id)
	assert(p_Id == 7)
	return { data = { Saved("placed", 10), Saved("moved", 20), Saved("deleted", 30), Saved("skipped", 40),
		-- The parent makes its parts, a map object is not placed by the project, and nobody wants a deleted object back.
		Saved("part", 50, GameObjectOriginType.CustomChild), Saved("map", 60, GameObjectOriginType.Vanilla),
		Saved("gone", 70, nil, true) } }
end }

dofile("ext/Server/DevHarness.lua")
assert(m_Commands["mapeditor.audit"], "there is no mapeditor.audit")

assert(m_Commands["mapeditor.audit"]()[1] == "Error", "no project is loaded")

ProjectManager.m_CurrentProjectHeader = { id = 7, projectName = "Test" }
local s_Status, s_Result = table.unpack(m_Commands["mapeditor.audit"]())
assert(s_Status == "OK", s_Result)
assert(s_Result.expected == 4, s_Result.expected)
assert(s_Result.missing == 2, s_Result.missing)
assert(s_Result.moved == 1, s_Result.moved)
assert(#s_Result.examples == 3)
assert(s_Result.examples[1].guid == "moved" and s_Result.examples[1].problem == "moved")
print("project_audit_test: ok")
