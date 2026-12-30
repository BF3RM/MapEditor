-- The level's own objects are deleted by disabling their entities. A deleted part must not come back when the
-- object it belongs to is moved, enabled or undeleted. Run from the repo root: lua5.4 <this file>
local s_Noop = setmetatable({}, { __index = function() return function() end end })

function class()
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function(_, ...)
		local s_Instance = setmetatable({}, s_Class)
		s_Instance:__init(...)
		return s_Instance
	end })
end

function Logger() return s_Noop end

-- The place is one number here.
function LinearTransform(p_From) return p_From end
function ToLocal(p_World, p_Parent) return p_World - p_Parent end
function ToWorld(p_Local, p_Parent) return p_Local + p_Parent end
function SpatialEntity(p_Entity) return p_Entity end

EMPTY_GUID, PREVIEW_GUID = "empty", "preview"
ME_CONFIG = {}
WebUpdater = { m_Sent = {}, AddUpdate = function(p_Self, _, p_Results)
	p_Self.m_Sent = {}
	for _, l_Result in ipairs(p_Results) do p_Self.m_Sent[l_Result.gameObjectTransferData] = true end
end }
Events, NetEvents = s_Noop, s_Noop
json = { encode = function() return "" end }
GameObjectManager = { m_PendingEntities = {}, m_ProcessedEntities = {}, GetGameObject = function() end }
dofile("ext/Shared/Enums/Enums.lua")
dofile("ext/Shared/Types/EditorEntity.lua")
dofile("ext/Shared/Types/GameObject.lua")
dofile("ext/Client/ClientTransactionManager.lua")
GameObject.GetGameObjectTransferData = function(p_Object) return p_Object.guid end

-- The engine: an entity is visible from Enable to Disable.
local function Object(p_Guid, p_Place, p_Children)
	local s_Entity = { visible = true, typeInfo = { name = "StaticModelEntity" }, Is = function() return true end,
		RegisterDestroyCallback = function() end }
	function s_Entity:FireEvent(p_Event)
		if p_Event == "Enable" then self.visible = true elseif p_Event == "Disable" then self.visible = false end
	end
	local s_Object = GameObject { guid = p_Guid, name = p_Guid, origin = GameObjectOriginType.Vanilla, parentData = { guid = EMPTY_GUID },
		transform = p_Place, isDeleted = false, isEnabled = true, children = p_Children,
		gameEntities = { EditorEntity { entity = s_Entity, instanceId = p_Guid, isSpatial = true, transform = 0 } } }
	s_Object.IsVisible = function() return s_Entity.visible end
	return s_Object
end

local function House()
	local s_Door, s_Window = Object("door", 11), Object("window", 12)
	return Object("house", 10, { s_Door, s_Window }), s_Door, s_Window
end

local s_Failed = 0
local function Check(p_Name, p_Ok)
	print((p_Ok and "ok   " or "FAIL ") .. p_Name)
	if not p_Ok then s_Failed = s_Failed + 1 end
end

local s_House, s_Door, s_Window = House()
s_Door:MarkAsDeleted()
s_House:SetTransform(20, true)
Check("moving the house: the deleted door stays away", not s_Door.IsVisible())
Check("moving the house: the window moves and stays", s_Window.IsVisible() and s_Window.transform == 22)

s_House:Disable()
s_House:Enable()
Check("hiding and showing the house: the deleted door stays away", not s_Door.IsVisible() and s_Window.IsVisible())

s_House:MarkAsDeleted()
s_House:MarkAsUndeleted()
Check("undo of deleting the house: the door stays deleted", not s_Door.IsVisible() and s_Door.isDeleted)
Check("undo of deleting the house: the rest is back", s_House.IsVisible() and s_Window.IsVisible() and not s_Window.isDeleted)
Check("the house is unchanged for the save, the door is not",
	not s_House.userModifiedFields.isDeleted and s_Door.userModifiedFields.isDeleted)

ClientTransactionManager:OnGameObjectReady(s_House)
Check("the page gets the house and the window, not the door",
	WebUpdater.m_Sent.house and WebUpdater.m_Sent.window and not WebUpdater.m_Sent.door)

s_Door:MarkAsUndeleted()
Check("undo of deleting the door: it is back at the house", s_Door.IsVisible() and s_Door.transform == 21)

s_House:Disable()
s_House:MarkAsDeleted()
s_House:MarkAsUndeleted()
Check("a hidden house that is deleted and undeleted stays hidden", not s_House.IsVisible() and not s_Window.IsVisible())

os.exit(s_Failed == 0)
