-- Changing the variation of an original map object and undoing it leaves nothing to save. Run from the
-- repo root: lua5.4 <this file>
local s_Noop = setmetatable({}, { __index = function() return function() end end })

function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	_G[p_Name] = setmetatable(s_Class, { __call = function(p_Self, ...)
		if p_Name == "GameObjectManager" then return p_Self end
		local s_Instance = setmetatable({}, s_Class)
		s_Instance:__init(...)
		return s_Instance
	end })
	return s_Class
end

function Logger() return s_Noop end

-- As in the game, two transforms are never the same value (==).
function LinearTransform(p_From)
	local s_Transform = {}
	for _, l_Name in ipairs({ "left", "up", "forward", "trans" }) do
		local s_Vec = p_From[l_Name]
		s_Transform[l_Name] = { x = s_Vec.x, y = s_Vec.y, z = s_Vec.z }
	end
	s_Transform.Clone = LinearTransform
	return s_Transform
end

local function At(p_X)
	return LinearTransform({ left = { x = 1, y = 0, z = 0 }, up = { x = 0, y = 1, z = 0 }, forward = { x = 0, y = 0, z = 1 }, trans = { x = p_X, y = 2, z = 3 } })
end

EMPTY_GUID, PREVIEW_GUID = "empty", "preview"
GameObjectOriginType = { Vanilla = 1, Custom = 2, CustomChild = 3, NoHavok = 4 }
Realm, ME_CONFIG = {}, {}
function GetLength(p_Table) local s_Count = 0 for _ in pairs(p_Table) do s_Count = s_Count + 1 end return s_Count end
Events, VehiclePreview = s_Noop, s_Noop
BlueprintRecords = { BlueprintHasLayer = function() return false end, GetBlueprintOverrides = function() end }
AssetParts = { OwnMemberOf = function() end }
CARType = {}
SharedUtils = { IsClientModule = function() return false end }

package.preload["__shared/EbxEdits"] = function() return {} end
dofile("ext/Shared/Types/GameObject.lua")
dofile("ext/Shared/Modules/GameObjectManager.lua")
local GOM = GameObjectManager
GOM.UntrackDescendants = function() end
GOM.ForgetEntitiesOf = function() end
GOM.m_GameObjects, GOM.m_ReplacedVanilla, GOM.m_VanillaGameObjectGuids = {}, {}, {}
GOM.m_InstanceClones, GOM.m_PendingReinstantiate, GOM.m_Placeholders = {}, {}, {}
GOM.m_DeletedTimeStamps, GOM.m_EntityOwners, GOM.m_Unselectable = {}, {}, {}

local REF = { instanceGuid = "BLUEPRINT", partitionGuid = "PARTITION", GetTable = function(p_Self) return p_Self end }
local PARENT = { guid = EMPTY_GUID, GetTable = function(p_Self) return p_Self end }

local function New(p_Origin, p_Transform, p_Variation, p_Overrides)
	return GameObject { guid = "TREE", name = "Tree", origin = p_Origin, blueprintCtrRef = REF, originalRef = REF, parentData = PARENT, transform = p_Transform,
		variation = p_Variation, isDeleted = false, isEnabled = true, gameEntities = {}, children = {}, overrides = p_Overrides }
end

-- The game builds the object and ResolveRootObject registers it under the guid.
GOM.InvokeBlueprintSpawn = function(p_Self, _, _, _, _, _, p_Transform, p_Variation, _, p_Overrides)
	local s_New = New(GameObjectOriginType.Custom, p_Transform, p_Variation, p_Overrides)
	s_New.guid = "TEMP"
	p_Self:ResolveRootObject(s_New, { customGuid = "TREE", parentData = PARENT })
	return true
end
GOM.EnterInPrefab = function() end
GOM.IsModeObject = function() return false end
function Guid(p_Value) return p_Value end
function GameObjectParentData() return PARENT end

local function Current() return GOM.m_GameObjects.TREE end
local function Reset()
	GOM.m_ReplacedVanilla = {}
	GOM.m_GameObjects.TREE = New(GameObjectOriginType.Vanilla, At(10), 5)
	return Current()
end

local s_Tree = Reset()
GOM:SetVariation("TREE", 7)
assert(Current().origin == GameObjectOriginType.Custom and Current():IsUserModified(), "a changed variation is saved")
GOM:SetVariation("TREE", 5)
assert(Current() == s_Tree and not s_Tree.isDeleted, "the level's own object is back")
assert(not Current():IsUserModified(), "a variation change that was undone must not be saved")

GOM:SetVariation("TREE", 7)
assert(s_Tree.isDeleted and Current().variation == 7, "redo")
GOM:SetTransform("TREE", At(20), true)
GOM:SetVariation("TREE", 5)
assert(Current().transform.trans.x == 20 and Current():IsUserModified(), "a move in between is kept and saved")

Reset()
GOM:SetTransform("TREE", At(20), true)
GOM:SetVariation("TREE", 7)
GOM:SetVariation("TREE", 5)
assert(Current().transform.trans.x == 20 and Current():IsUserModified(), "a move before is kept and saved")

Reset()
GOM:SetVariation("TREE", 7)
GOM:SetObjectName("TREE", "My tree")
GOM:SetVariation("TREE", 5)
assert(Current().name == "My tree" and Current():IsUserModified(), "a new name is kept and saved")

Reset()
GOM:SetVariation("TREE", 7)
Current().overrides = { field = { value = 1 } }
GOM:SetVariation("TREE", 5)
assert(Current().origin == GameObjectOriginType.Custom and Current():HasOverrides(), "field edits are kept")

Reset()
GOM:SetVariation("TREE", 7)
local s_Part = New(GameObjectOriginType.Custom, At(11), 1)
s_Part.guid = "PART"
Current().children = { s_Part }
GOM.SpawnChangedParts = function(p_Self, _, p_Parts) p_Self.m_SpawnedParts = p_Parts end
GOM:SetVariation("TREE", 5)
assert(Current().origin == GameObjectOriginType.Custom and #GOM.m_SpawnedParts == 1, "a changed part is kept")
print("undone_variation_test: ok")
