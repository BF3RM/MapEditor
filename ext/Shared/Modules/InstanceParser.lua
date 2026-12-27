---@class InstanceParser
InstanceParser = class 'InstanceParser'

local m_Logger = Logger("InstanceParser", false)

function InstanceParser:__init(p_Realm)
	m_Logger:Write("Initializing InstanceParser")
	self.m_Realm = p_Realm
	self:RegisterVars()
	self:RegisterEvents()
end

function InstanceParser:RegisterVars()
	m_Logger:Write("Registered vars")
	self.m_Blueprints = {}
	self.m_Meshes = {}
	self.m_Variations = {}
	self.m_StaticModelGroupDatabase = {}
	self.m_StaticModelGroupEntityDataGuids = {}
	-- A new round loads no bundle of the level again, so these two stay. The names are by hash, the databases by partition:
	-- { partitionGuid, instanceGuid, name }.
	self.m_ObjectVariations = self.m_ObjectVariations or {}
	self.m_VariationDatabases = self.m_VariationDatabases or {}
	-- Those that ReadVariations has not read yet: partition -> the bundle of the project that loads it, or ''.
	self.m_UnreadDatabases = {}

	for l_Partition, _ in pairs(self.m_VariationDatabases) do
		self.m_UnreadDatabases[l_Partition] = ''
	end

	-- The variations that the level has for each mesh: mesh guid -> hash -> the names of the databases that have it.
	self.m_LevelVariations = {}
	-- How many databases these come from.
	self.m_ReadDatabases = 0
	self.m_IsLevelLoaded = false
	-- Partition guid by instance guid, in lower case: weapon unlocks and projectile data.
	self.m_WeaponUnlocks = {}
	self.m_Projectiles = {}
	-- Name, partition and instance guid, in lower case, of each mesh that a projectile can show.
	self.m_RigidMeshes = {}

	self.m_IllegalTypes = Set {
		"DebrisClusterData",
		"MeshProxyEntityData"
	}

	self.m_BlueprintInstances = {}
	self.m_PrimaryInstances = {}
	self.m_Owners = {}
	self.m_LevelDatas = {}
end

function InstanceParser:OnLevelDestroy()
	self:RegisterVars()
end

function InstanceParser:Clear()
	--self:RegisterVars()
end

function InstanceParser:GetPartition(p_InstanceGuid)
	return self.m_BlueprintInstances[tostring(p_InstanceGuid)]
end

function InstanceParser:GetPrimaryInstance(p_PartitionGuid)
	return self.m_PrimaryInstances[tostring(p_PartitionGuid)]
end

---The blueprint that p_InstanceGuid belongs to: the one it was copied for, or the primary instance of its partition.
---@return string|nil
function InstanceParser:GetOwner(p_InstanceGuid)
	return self.m_Owners[tostring(p_InstanceGuid)] or self.m_PrimaryInstances[self:GetPartition(p_InstanceGuid) or '']
end

function InstanceParser:SetOwner(p_InstanceGuid, p_BlueprintGuid)
	self.m_Owners[tostring(p_InstanceGuid)] = tostring(p_BlueprintGuid)
end

function InstanceParser:GetLevelDatas()
	return self.m_LevelDatas
end

function InstanceParser:GetLevelData(guid)
	return self.m_LevelDatas[guid]
end

function InstanceParser:RegisterEvents()
end

--TODO: Redo this whole fucking thing.

function InstanceParser:OnLevelLoaded(p_MapName, p_GameModeName)
	--m_Logger:Write(self.m_StaticModelGroupEntityDataGuids)

	for _, l_Data in pairs(self.m_StaticModelGroupEntityDataGuids) do
		---@type StaticModelGroupEntityData|DataContainer|nil
		local s_Instance = ResourceManager:FindInstanceByGuid(Guid(l_Data.partitionGuid), Guid(l_Data.instanceGuid))

		if s_Instance == nil then
			m_Logger:Write('Couldn\'t find DataContainer. PartitionGuid: ' .. tostring(l_Data.partitionGuid) .. ', instanceGuid' .. tostring(l_Data.instanceGuid))
			goto continue
		end

		s_Instance = StaticModelGroupEntityData(s_Instance)

		for _, l_Member in ipairs(s_Instance.memberDatas) do
			local s_Member = StaticModelGroupMemberData(l_Member)

			if #s_Member.instanceObjectVariation > 0 then
				local s_MemberType = StaticModelEntityData(s_Member.memberType)

				if s_MemberType ~= nil then
					local s_Mesh = tostring(s_MemberType.mesh.instanceGuid)
					local s_Variations = {}

					for _, l_Variation in ipairs(s_Member.instanceObjectVariation) do
						-- Eww
						s_Variations[l_Variation] = l_Variation
					end

					if self.m_Variations[s_Mesh] == nil then
						self.m_Variations[s_Mesh] = {}
					end

					for _, l_Variation in pairs(s_Variations) do
						local s_Variation = {
							hash = l_Variation,
							name = self.m_ObjectVariations[l_Variation]
						}
						self.m_Variations[s_Mesh][l_Variation] = s_Variation
					end
				end
			end
		end

		::continue::
	end
end

local m_IndexTypes = {
	"Blueprint", "MeshAsset", "MeshVariationDatabase", "ObjectVariation",
	"StaticModelGroupEntityData", "LevelData"
}

-- Whether a partition is in a bundle of the project, which every player has. The other bundles that load while the level runs
-- are for the pictures and previews of one player, and go away with them.
local function IsOfProject(p_PartitionName)
	for _, l_Bundle in ipairs(ResourceManager:GetStagedBundles()) do
		if p_PartitionName:lower():find(l_Bundle:lower() .. '/', 1, true) == 1 then
			return true
		end
	end

	return false
end

function InstanceParser:OnPartitionLoaded(p_Partition)
	if p_Partition == nil then
		return
	end

	local s_PrimaryInstance = p_Partition.primaryInstance
	if s_PrimaryInstance == nil then
		m_Logger:Error("Primary instance is nil")
		return
	end

	local s_Blueprint = s_PrimaryInstance:Is("Blueprint")
	local s_PartitionGuid = tostring(p_Partition.guid)
	self.m_PrimaryInstances[s_PartitionGuid] = tostring(s_PrimaryInstance.instanceGuid)

	for _, l_Instance in ipairs(p_Partition:GetInstancesByType({ "SoldierWeaponUnlockAsset", "ProjectileEntityData" })) do
		local s_List = l_Instance:Is("ProjectileEntityData") and self.m_Projectiles or self.m_WeaponUnlocks
		s_List[tostring(l_Instance.instanceGuid):lower()] = s_PartitionGuid:lower()
	end

	-- Blueprint ownership also covers child instances that have no separate index.
	local s_Instances = s_Blueprint and p_Partition.instances or p_Partition:GetInstancesByType(m_IndexTypes)
	for _, l_Instance in ipairs(s_Instances) do
		if l_Instance == nil then
			m_Logger:Write('Instance is null?')
			goto continue
		end

		if s_Blueprint then
			self.m_BlueprintInstances[tostring(l_Instance.instanceGuid)] = s_PartitionGuid
		end

		local s_Type = l_Instance.typeInfo
		local s_TypeName = s_Type.name
		-- The root of the bundle that Rime makes for an object or a texture (ProjectObjects) is nothing that an author can place.
		if l_Instance:Is("Blueprint") and not p_Partition.name:match('^object_%x+$') and not p_Partition.name:match('^texture_%x+$') then
			local s_Instance = _G[s_TypeName](l_Instance)
			local s_Guid = tostring(l_Instance.instanceGuid)
			self.m_Blueprints[s_Guid] = {
				instanceGuid = s_Guid,
				partitionGuid = s_PartitionGuid,
				name = s_Instance.name,
				typeName = s_TypeName,
				variations = {}
			}
		end

		-- Catch all mesh assets
		if s_Type.super.name == "MeshAsset" then
			local s_Instance = MeshAsset(l_Instance)
			self.m_Meshes[s_Instance.name:lower()] = tostring(l_Instance.instanceGuid)

			if s_TypeName == "RigidMeshAsset" then
				table.insert(self.m_RigidMeshes, {
					name = s_Instance.name:lower(),
					partition = s_PartitionGuid:lower(),
					instance = tostring(l_Instance.instanceGuid):lower()
				})
			end
		end

		-- Catch all variations
		if s_TypeName == "MeshVariationDatabase" and (not self.m_IsLevelLoaded or IsOfProject(p_Partition.name)) then
			self.m_UnreadDatabases[tostring(p_Partition.guid)] = StagedBundles:Loading() or ''
			self.m_VariationDatabases[tostring(p_Partition.guid)] = {
				instanceGuid = l_Instance.instanceGuid,
				partitionGuid = p_Partition.guid,
				name = p_Partition.name
			}
		end

		if s_TypeName == "ObjectVariation" then
			local s_Instance = ObjectVariation(l_Instance)
			self.m_ObjectVariations[s_Instance.nameHash] = s_Instance.name
		end

		if s_TypeName == "StaticModelGroupEntityData" then
			table.insert(self.m_StaticModelGroupEntityDataGuids, {
				instanceGuid = l_Instance.instanceGuid,
				partitionGuid = p_Partition.guid
			})
		end

		if s_TypeName == "LevelData" then
			local s_Instance = LevelData(l_Instance)
			m_Logger:Write(s_Instance.name)
			self.m_LevelDatas[tostring(l_Instance.instanceGuid)] = {
				partitionGuid = s_PartitionGuid,
				instanceGuid = tostring(l_Instance.instanceGuid),
				name = s_Instance.name
			}
		end

		::continue::
	end
end

---The guids of the partitions that the level has loaded.
---@return string[]
function InstanceParser:GetPartitions()
	local s_Guids = {}

	for l_Guid, _ in pairs(self.m_PrimaryInstances) do
		table.insert(s_Guids, l_Guid)
	end

	return s_Guids
end

---Reads the partitions that a running level loaded before these scripts started, without those that they know.
---@param p_Guids string[]
function InstanceParser:ReadPartitions(p_Guids)
	for _, l_Guid in ipairs(p_Guids) do
		local s_Guid = Guid(l_Guid:upper())

		if self.m_PrimaryInstances[tostring(s_Guid)] == nil then
			self:OnPartitionLoaded(ResourceManager:FindDatabasePartition(s_Guid))
		end
	end
end

function InstanceParser:IsValidVariation(p_InstanceGuid, p_VariationHash)
	local s_Blueprint = self.m_Blueprints[tostring(p_InstanceGuid)]

	if not s_Blueprint then
		m_Logger:Error('Could not find blueprint with instanceGuid: ' .. tostring(p_InstanceGuid))
		return false
	end

	for _, l_Variation in pairs(s_Blueprint.variations) do
		if p_VariationHash == l_Variation.hash then
			return true
		end
	end
	return false
end

function InstanceParser:GetDefaultVariation(p_InstanceGuid)
	local s_Blueprint = self.m_Blueprints[tostring(p_InstanceGuid)]

	if not s_Blueprint then
		m_Logger:Error('Could not find blueprint with instanceGuid: ' .. tostring(p_InstanceGuid))
		return nil
	end

	if s_Blueprint.variations[1] then
		return s_Blueprint.variations[1].hash
	end
end

---@param p_Entries MeshVariationDatabaseEntry[]
---@param p_Database string
function InstanceParser:AddVariations(p_Entries, p_Database)
	for _, l_Entry in ipairs(p_Entries) do
		local s_Entry = MeshVariationDatabaseEntry(l_Entry)

		if s_Entry.mesh ~= nil then
			local s_Mesh = tostring(s_Entry.mesh.instanceGuid)
			local s_Hash = s_Entry.variationAssetNameHash

			self.m_Variations[s_Mesh] = self.m_Variations[s_Mesh] or {}
			self.m_Variations[s_Mesh][s_Hash] = { hash = s_Hash, name = self.m_ObjectVariations[s_Hash] }

			self.m_LevelVariations[s_Mesh] = self.m_LevelVariations[s_Mesh] or {}
			self.m_LevelVariations[s_Mesh][s_Hash] = self.m_LevelVariations[s_Mesh][s_Hash] or {}
			self.m_LevelVariations[s_Mesh][s_Hash][p_Database] = true
		end
	end
end

---Reads the databases that loaded since the last call. Parts of a bundle can still be missing while it loads.
function InstanceParser:ReadVariations()
	if not self.m_IsLevelLoaded then
		return
	end

	for l_Partition, l_Bundle in pairs(self.m_UnreadDatabases) do
		if l_Bundle == StagedBundles:Loading() then
			goto continue
		end

		self.m_UnreadDatabases[l_Partition] = nil

		local s_Data = self.m_VariationDatabases[l_Partition]
		local s_Instance = ResourceManager:FindInstanceByGuid(s_Data.partitionGuid, s_Data.instanceGuid)

		if s_Instance == nil then
			-- It went away with its level.
			self.m_VariationDatabases[l_Partition] = nil
		else
			local s_Database = MeshVariationDatabase(s_Instance)

			self:AddVariations(s_Database.entries, s_Data.name)
			-- The game draws these like the normal variation.
			self:AddVariations(s_Database.redirectEntries, s_Data.name)
			self.m_ReadDatabases = self.m_ReadDatabases + 1
		end

		::continue::
	end
end

---The loaded ObjectVariation of a variation, or nil.
function InstanceParser:FindVariation(p_Hash)
	local s_Name = self.m_ObjectVariations[p_Hash]

	return s_Name and ResourceManager:SearchForDataContainer(s_Name)
end

function InstanceParser:FillVariations()
	self.m_IsLevelLoaded = true
	self:ReadVariations()

	for _, l_Blueprint in pairs(self.m_Blueprints) do
		local s_MeshGuid = self.m_Meshes[l_Blueprint.name:lower() .. "_mesh"]

		if s_MeshGuid == nil then
			--m_Logger:Write("Missing: " .. v.name .. "_mesh")
		else
			if self.m_Variations[s_MeshGuid] ~= nil then
				l_Blueprint.variations = {}

				for _, l_Variation in pairs(self.m_Variations[s_MeshGuid]) do
					table.insert(l_Blueprint.variations, l_Variation)
				end

				-- The editor places an object with the first one.
				table.sort(l_Blueprint.variations, function(a, b) return a.hash < b.hash end)

				--- NOTE: json.encode causes a crash when the round restarts for some reason
				--local jsonTest = (json.encode(self.m_Variations[l_MeshGuid]))
				--if(jsonTest == nil) then
				--	m_Logger:Write("------------------")
				--	m_Logger:Write(self.m_Variations[l_MeshGuid])
				--	m_Logger:Write("------------------")
				--end
			else
				m_Logger:Write("No variation for " .. l_Blueprint.name)
			end
		end
	end
end

if SharedUtils:IsClientModule() then
	InstanceParser = InstanceParser(Realm.Realm_Client)
else
	InstanceParser = InstanceParser(Realm.Realm_Server)
end

return InstanceParser
