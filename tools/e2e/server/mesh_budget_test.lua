-- The mesh check of the Bundle Manager counts the content packs too, with the real pack and the real mesh
-- lists. Run from the repo root: lua5.4 <this file>
local function noop() end
function class()
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function()
		local s_Instance = setmetatable({}, s_Class)
		s_Instance:__init()
		return s_Instance
	end })
end
Logger = function() return { Write = noop, Warning = noop, Error = noop } end
Hooks, Events, NetEvents = { Install = noop }, { Subscribe = noop, Dispatch = noop }, { Subscribe = noop }
ResourceCompartment = { ResourceCompartment_Game = 3 }
ME_CONFIG = { CONTENT_PACKS = { "RealityMod" } }
MathUtils = { FNVHash = function(_, p_Name) return p_Name end }

local m_Level, m_Mode = "Levels/XP4_Parl/XP4_Parl", "ConquestLarge0"
SharedUtils = { GetLevelName = function() return m_Level end, GetCurrentGameMode = function() return m_Mode end,
	IsClientModule = function() return false end }
ResourceManager = { SearchForDataContainer = function() return {} end }

local s_Require = require
function require(p_Name) return s_Require((p_Name:gsub("^__shared/", "ext/Shared/"))) end
package.path = "./?.lua;./ext/Server/?.lua"

BundleManager = dofile("ext/Shared/BundleManager/BundleManager.lua")
ContentPacks = dofile("ext/Shared/ContentPacks/ContentPacks.lua")
dofile("ext/Server/MeshBudget.lua")
local s_Meshes = require("BundleMeshes")

---The running level: its own meshes and those of the bundles it was loaded with.
local function Load(p_Level, p_Own, p_Manifest)
	m_Level = "Levels/" .. p_Level .. "/" .. p_Level
	BundleManager.m_Applied = BundleManager:Normalize(p_Manifest)
	MeshBudget:__init()
	local s_Bundles = { table.unpack(p_Own) }
	for _, l_Bundle in ipairs(ContentPacks:PackBundles(BundleManager.m_Applied)) do table.insert(s_Bundles, l_Bundle) end
	for _, l_Mount in ipairs(BundleManager.m_Applied.mounts) do
		for _, l_Bundle in ipairs(l_Mount.bundles) do table.insert(s_Bundles, l_Bundle) end
	end
	for _, l_Bundle in ipairs(s_Bundles) do
		for _, l_Hash in ipairs(s_Meshes[l_Bundle] or {}) do MeshBudget.m_Seen[l_Hash] = "mesh" end
	end
end
local function Check(p_Manifest) return MeshBudget:Check(BundleManager:Normalize(p_Manifest)) end
local function Count(p_Manifest) return MeshBudget:Count(BundleManager:Normalize(p_Manifest)) end

local PACK = { packs = { "RealityMod" }, mounts = {} }
local NONE = { packs = {}, mounts = {} }
local PARL = { "levels/xp4_parl/xp4_parl", "levels/xp4_parl/conquest_large" }

-- The pack alone is counted, bundle by bundle and with the ones of the level.
Load("XP4_Parl", PARL, NONE)
local s_Own = Count(NONE)
assert(Count(PACK) > s_Own + 500, "a pack alone adds its meshes: " .. s_Own .. " -> " .. Count(PACK))
assert(Check(PACK) == nil, "it is allowed while a client can hold it")

-- Soldiers, weapons and gadgets take entries as well. With 100 of them the same pack is too much.
for i = 1, 100 do MeshBudget.m_Seen["gadget" .. i] = "mesh" end
local s_Error = Check(PACK)
assert(s_Error ~= nil and s_Error:find("content pack", 1, true), "a pack that does not fit is refused, with what to do")

-- Loading the level again with what it has, or with less, is never refused.
Load("XP4_Parl", PARL, PACK)
for i = 1, 100 do MeshBudget.m_Seen["gadget" .. i] = "mesh" end
assert(Check(PACK) == nil, "the packs this level is running with")
assert(Check(NONE) == nil, "taking the pack out")

-- The bundles a project needs of a pack: only those count.
Load("XP4_Parl", PARL, NONE)
local s_Part = { packs = { "RealityMod" }, packBundles = { "levels/sp_tank/desertfort" }, mounts = {} }
assert(Count(s_Part) > Count(NONE) and Count(s_Part) < Count(PACK), "a part of a pack counts as that part")

-- A pack and a mount in one go: both count, although neither is loaded.
Load("XP1_002", { "levels/xp1_002/xp1_002", "levels/xp1_002/cq_l" }, NONE)
local MOUNT = { { superBundle = "levels/mp_001/mp_001", bundles = { "levels/mp_001/mp_001" } } }
assert(Check({ packs = {}, mounts = MOUNT }) == nil and Check(PACK) == nil, "each of them fits")
assert(Check({ packs = { "RealityMod" }, mounts = MOUNT }) ~= nil, "both together do not")
print("mesh_budget_test: ok")
