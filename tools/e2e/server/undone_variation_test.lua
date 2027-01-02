-- Changing the variation or a field of an original map object and undoing it leaves nothing to save. Run from the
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
	return s_Transform
end

local function At(p_X)
	return LinearTransform({ left = { x = 1, y = 0, z = 0 }, up = { x = 0, y = 1, z = 0 }, forward = { x = 0, y = 0, z = 1 }, trans = { x = p_X, y = 2, z = 3 } })
end

EMPTY_GUID, PREVIEW_GUID = "empty", "preview"
GameObjectOriginType = { Vanilla = 1, Custom = 2, CustomChild = 3, NoHavok = 4 }
Realm, ME_CONFIG = {}, {}
function GetLength(p_Table) local s_Count = 0 for _ in pairs(p_Table) do s_Count = s_Count + 1 end return s_Count end
Events, ShellPool, VehiclePreview = s_Noop, s_Noop, s_Noop
SharedUtils = { IsClientModule = function() return false end, IsServerModule = function() return true end }

dofile("ext/Shared/Types/GameObject.lua")
dofile("ext/Shared/Modules/GameObjectManager.lua")
UpdatePass, CARResponseType, CARType = { UpdatePass_PreSim = 1 }, { Success = 1, Failure = 2, Queue = 3 }, {}
function SanitizeEnum(p_Enum) return p_Enum end
dofile("ext/Shared/Modules/CommandActions.lua")
local GOM = GameObjectManager
GOM.UntrackDescendants = function() end
GOM.ForgetEntitiesOf = function() end
GOM.m_GameObjects, GOM.m_ReplacedVanilla, GOM.m_ReplacedRefs, GOM.m_VanillaGameObjectGuids = {}, {}, {}, {}
GOM.m_InstanceClones, GOM.m_PendingReinstantiate, GOM.m_Placeholders = {}, {}, {}
GOM.m_DeletedTimeStamps, GOM.m_EntityOwners, GOM.m_Unselectable, GOM.m_BlueprintOverrides = {}, {}, {}, {}
GOM.m_DeletedParts, GOM.m_RemovedParts, GOM.m_DeletedNames, GOM.m_DeletedHidden = {}, {}, {}, {}

local REF = { instanceGuid = "BLUEPRINT", partitionGuid = "PARTITION", GetTable = function(p_Self) return p_Self end }
local PARENT = { guid = EMPTY_GUID, GetTable = function(p_Self) return p_Self end }

local function New(p_Origin, p_Transform, p_Variation, p_Overrides)
	return GameObject { guid = "TREE", name = "Tree", origin = p_Origin, blueprintCtrRef = REF, originalRef = REF, parentData = PARENT, transform = p_Transform,
		variation = p_Variation, isDeleted = false, isEnabled = true, gameEntities = {}, children = {}, overrides = p_Overrides }
end

-- The game builds the object and ResolveRootObject registers it under the guid.
GOM.InvokeBlueprintSpawn = function(p_Self, _, _, _, _, _, p_Transform, p_Variation, _, p_Overrides, _, p_Prefab)
	local s_New = New(GameObjectOriginType.Custom, p_Transform, p_Variation, p_Overrides)
	s_New.guid, s_New.prefab = "TEMP", p_Prefab
	p_Self:ResolveRootObject(s_New, { customGuid = "TREE", parentData = PARENT })
end
function Guid(p_Value) return p_Value end
function CtrRef(p_Value) return p_Value end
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

-- Deleting the copy deletes the level's object, or it is back after loading the project.
s_Tree = Reset()
GOM:SetVariation("TREE", 7)
s_Tree.overrides = { field = { value = 1 } }
GOM:DeleteGameObject("TREE")
assert(Current() == s_Tree and s_Tree.isDeleted and s_Tree:IsUserModified(), "a deleted copy is saved as a deleted level object")
assert(not s_Tree:HasOverrides(), "a deleted object has no field edits")
local s_Rebuilt = false
s_Tree.SetOverrides = function() s_Rebuilt = true end
GOM:RebuildInstancesOf("BLUEPRINT")
assert(not s_Rebuilt, "a change of its blueprint does not bring a deleted object back")
-- Undo: the page still knows the copy as an object of the level.
local function Undelete(p_Variation, p_Overrides)
	local s_Data = { guid = "TREE", name = "Tree", origin = GameObjectOriginType.Vanilla, blueprintCtrRef = REF, parentData = PARENT, transform = At(10),
		variation = p_Variation, overrides = p_Overrides }
	local _, s_Response = CommandActions:UndeleteGameObject({ gameObjectTransferData = s_Data }, 1)
	assert(s_Response == CARResponseType.Success, "undo of the deletion works")
end
Undelete(7, {})
assert(Current().origin == GameObjectOriginType.Custom and Current().variation == 7, "undo brings the copy back")
GOM:SetVariation("TREE", 5)
assert(Current() == s_Tree and not Current():IsUserModified(), "undoing the variation too leaves nothing to save")
GOM:DeleteGameObject("TREE")
Undelete(5, {})
assert(Current() == s_Tree and not s_Tree.isDeleted, "an unchanged level object is only shown again")
GOM:DeleteGameObject("TREE")
Undelete(5, { field = { value = 1 } })
assert(Current().origin == GameObjectOriginType.Custom and Current():HasOverrides(), "undo brings field edits back")

Reset()
GOM:SetVariation("TREE", 7)
Current().overrides = { field = { value = 1 } }
GOM:SetVariation("TREE", 5)
assert(Current().origin == GameObjectOriginType.Custom and Current():HasOverrides(), "field edits are kept")

Reset()
GOM:SetVariation("TREE", 7)
local s_Prefab = { name = "Trees" }
Current().prefab = s_Prefab
GOM:SetVariation("TREE", 5)
assert(Current().origin == GameObjectOriginType.Custom and Current().prefab == s_Prefab, "a prefab member keeps its tag")

-- A field: SetOverrides records it, and a moment later the object is built anew from its edited blueprint.
GOM.InvokeBlueprintSpawnFromClone = function(p_Self, _, _, _, _, p_Transform, p_Variation, p_Overrides, _, p_Prefab)
	local s_Copied = {}
	for l_Path, l_Field in pairs(p_Overrides) do s_Copied[l_Path] = l_Field end
	p_Self:InvokeBlueprintSpawn(nil, nil, nil, nil, nil, p_Transform, p_Variation, nil, s_Copied, nil, p_Prefab)
end
local function SetRadius(p_Value)
	Current().overrides[".object.radius"] = p_Value
	Current():SetField("overrides", Current().overrides)
	GOM.m_InstanceClones.TREE = { dc = "CLONE" }
	GOM:ReinstantiateFromClone("TREE", "CLONE")
end

s_Tree = Reset()
SetRadius(25)
assert(Current() ~= s_Tree and Current():IsUserModified() and Current():HasOverrides(), "a changed field is saved")
SetRadius(nil)
assert(Current() == s_Tree and not s_Tree.isDeleted and GOM.m_InstanceClones.TREE == nil, "the level's own object is back")
assert(not Current():IsUserModified() and not Current():HasOverrides(), "a field change that was undone must not be saved")

SetRadius(25)
assert(s_Tree.isDeleted and Current().overrides[".object.radius"] == 25, "redo")
SetRadius(30)
GOM:SetVariation("TREE", 7)
SetRadius(nil)
assert(Current().origin == GameObjectOriginType.Custom and Current().variation == 7, "a changed variation is kept")
GOM:SetVariation("TREE", 5)
assert(Current() == s_Tree and not Current():IsUserModified() and not Current():HasOverrides(), "both undone")

-- Undone before the object was built anew.
s_Tree = Reset()
SetRadius(nil)
assert(Current() == s_Tree and not Current():IsUserModified() and GOM.m_InstanceClones.TREE == nil, "nothing is built")
print("undone_variation_test: ok")
