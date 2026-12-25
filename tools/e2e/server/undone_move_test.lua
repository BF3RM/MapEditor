-- Moving an original map object and undoing it leaves nothing to save. Run from the repo root: lua5.4 <this file>
function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function(_, ...)
		local s_Instance = setmetatable({}, s_Class)
		s_Instance:__init(...)
		return s_Instance
	end })
	return s_Class
end

function Logger() return { Write = function() end, Error = function(_, p_Text) error(p_Text) end } end

-- A position is enough here. As in the game, two transforms are never the same value (==).
local AXES = { left = { 1, 0, 0 }, up = { 0, 1, 0 }, forward = { 0, 0, 1 } }

function LinearTransform(p_From)
	local s_Transform = { trans = { x = p_From.trans.x, y = p_From.trans.y, z = p_From.trans.z } }
	for l_Name, l_Axis in pairs(AXES) do s_Transform[l_Name] = { x = l_Axis[1], y = l_Axis[2], z = l_Axis[3] } end
	s_Transform.Clone = LinearTransform
	return s_Transform
end

local function Add(p_A, p_B, p_Sign)
	return LinearTransform({ trans = { x = p_A.trans.x + p_Sign * p_B.trans.x, y = p_A.trans.y + p_Sign * p_B.trans.y, z = p_A.trans.z + p_Sign * p_B.trans.z } })
end

function ToLocal(p_World, p_Parent) return Add(p_World, p_Parent, -1) end
function ToWorld(p_Local, p_Parent) return Add(p_Local, p_Parent, 1) end

local function At(p_X) return LinearTransform({ trans = { x = p_X, y = 2, z = 3 } }) end

EMPTY_GUID, PREVIEW_GUID = "empty", "preview"
GameObjectOriginType = { Vanilla = 1, Custom = 2, CustomChild = 3 }
ME_CONFIG = {}
local m_Objects = {}
GameObjectManager = { GetGameObject = function(_, p_Guid) return m_Objects[p_Guid] end }
package.preload["__shared/EbxEdits"] = function() return {} end
dofile("ext/Shared/Types/GameObject.lua")

local function Vanilla(p_Guid, p_Parent, p_X)
	m_Objects[p_Guid] = GameObject { guid = p_Guid, name = p_Guid, origin = GameObjectOriginType.Vanilla, parentData = { guid = p_Parent },
		transform = At(p_X), isDeleted = false, isEnabled = true, gameEntities = {}, children = {}, overrides = {} }
	return m_Objects[p_Guid]
end

local s_House, s_Door = Vanilla("house", EMPTY_GUID, 10), Vanilla("door", "house", 14)
assert(not s_Door:IsUserModified())

s_Door:SetTransform(At(20), true)
assert(s_Door:IsUserModified(), "a moved object is saved")
s_Door:SetTransform(At(14), true)
assert(not s_Door:IsUserModified(), "a move that was undone must not be saved")

s_House:SetTransform(At(11), true)
s_House:SetTransform(At(10), true)
assert(not s_House:IsUserModified())
print("undone_move_test: ok")
