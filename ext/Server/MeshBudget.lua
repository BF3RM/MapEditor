--[[
Whether a client can hold the meshes of a level with the bundles it is about to load.

The client keeps every loaded mesh in one table of 2048 entries and does not check for its end: the entry
after the last overwrites what is behind the table and the client dies while the level loads. Nothing is
logged and the server does not notice. Whole-level bundles carry up to 1287 meshes, a level has 700 to 1300
of its own, so two or three of them are enough.

BundleMeshes.lua (generated) lists the meshes of every mountable bundle.
--]]

---@class MeshBudget
---@overload fun():MeshBudget
MeshBudget = class 'MeshBudget'

-- Entry 0 is never used.
local CLIENT_MESHES = 2047

function MeshBudget:__init()
	self.m_BundleMeshes = nil
	self.m_Own = nil -- the last level's meshes without mounts: { level, meshes by hash }
	self.m_Seen = {} -- hash of a mesh's name -> name, for every mesh this server loaded so far

	Events:Subscribe('Partition:Loaded', self, self.OnPartitionLoaded)
end

function MeshBudget:OnPartitionLoaded(p_Partition)
	local s_Name = p_Partition.name

	if s_Name ~= nil and s_Name:sub(-5):lower() == "_mesh" then
		s_Name = s_Name:lower()
		self.m_Seen[MathUtils:FNVHash(s_Name)] = s_Name
	end
end

---The meshes loaded now, by hash. Partitions seen on an earlier level may be gone, others (weapons,
---soldiers) stay loaded and are not announced again, so each one is looked up.
function MeshBudget:Loaded()
	local s_Loaded = {}

	for l_Hash, l_Name in pairs(self.m_Seen) do
		if ResourceManager:SearchForDataContainer(l_Name) ~= nil then
			s_Loaded[l_Hash] = true
		end
	end

	return s_Loaded
end

function MeshBudget:MeshesOf(p_Bundle)
	self.m_BundleMeshes = self.m_BundleMeshes or require("BundleMeshes")
	return self.m_BundleMeshes[p_Bundle] or {}
end

---The meshes of this level without any mount. Which of the loaded ones only a mount brought cannot be told
---afterwards, so they are remembered while there is no mount. Without that, this is every loaded mesh, and
---replacing a mount counts both: too many, never too few.
function MeshBudget:WithoutMounts()
	local s_Applied = BundleManager:GetApplied()
	local s_Packs = BundleManager:Encode({ packs = s_Applied and s_Applied.packs or {}, mounts = {}, packBundles = s_Applied and s_Applied.packBundles })
	local s_Level = tostring(SharedUtils:GetLevelName()) .. " " .. tostring(SharedUtils:GetCurrentGameMode()) .. " " .. s_Packs

	if s_Applied == nil or #s_Applied.mounts == 0 then
		self.m_Own = { level = s_Level, meshes = self:Loaded() }
	elseif self.m_Own == nil or self.m_Own.level ~= s_Level then
		return self:Loaded()
	end

	return self.m_Own.meshes
end

---How many meshes this level has once it loads with the mounts of a manifest.
---@param p_Manifest table normalized
---@return integer
function MeshBudget:Count(p_Manifest)
	local s_Meshes = {}

	for l_Hash in pairs(self:WithoutMounts()) do
		s_Meshes[l_Hash] = true
	end

	for _, l_Mount in ipairs(p_Manifest.mounts) do
		for _, l_Bundle in ipairs(l_Mount.bundles) do
			for _, l_Hash in ipairs(self:MeshesOf(l_Bundle)) do
				s_Meshes[l_Hash] = true
			end
		end
	end

	local s_Count = 0

	for _ in pairs(s_Meshes) do
		s_Count = s_Count + 1
	end

	return s_Count
end

---@param p_Manifest table normalized
---@return string|nil error why a client could not load the level with this manifest
function MeshBudget:Check(p_Manifest)
	if #p_Manifest.mounts == 0 then
		return nil
	end

	local s_Count = self:Count(p_Manifest)

	if s_Count > CLIENT_MESHES then
		return string.format("Too many meshes: this level would have %d with these bundles and the game client can hold %d. " ..
			"Remove a bundle and apply, or add a smaller one than a whole level.", s_Count, CLIENT_MESHES)
	end
end

MeshBudget = MeshBudget()

return MeshBudget
