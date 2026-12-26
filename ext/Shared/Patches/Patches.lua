---@class Patches
Patches = class 'Patches'

require "__shared/Patches/CommonRosePatcher"
require "__shared/Patches/LevelPatcher"
require "__shared/Patches/SequencePatcher"
require "__shared/Patches/HealthStatePatcher"

VegetationPatcher = require "__shared/Patches/VegetationPatcher"
DynamicModelPatcher = require "__shared/Patches/DynamicModelPatcher"
MeshProxyPatcher = require "__shared/Patches/MeshProxyPatcher"
BreakablePartPatcher = require "__shared/Patches/BreakablePartPatcher"

local m_Logger = Logger("Patches", false)

function Patches:__init()
	m_Logger:Write("Initializing Patches")
	self.m_IsTestLevel = false
	Events:Subscribe('Level:LoadResources', self, self.OnLoadResources)
	Events:Subscribe('Partition:Loaded', self, self.OnPartitionLoaded)
end

local m_LevelTypes = { "LevelData", "LevelDescriptionAsset" }

local m_PatchTypes = {
	"LevelData", "LevelDescriptionAsset", "SequenceEntityData", "HealthStateData",
	"MeshProxyEntityData", "DynamicModelEntityData", "VegetationTreeEntityData", "BreakablePartComponentData"
}

-- The level of a Test Build plays like the mod, so its props break and move.
function Patches:OnLoadResources()
	if SharedUtils:IsServerModule() then
		self.m_IsTestLevel = BuildTest:IsLevelRunning()
	else
		self.m_IsTestLevel = ResourceManager:GetTestBuild() ~= nil
	end
end

function Patches:OnPartitionLoaded(p_Partition)
	if p_Partition == nil then
		return
	end

	local s_Instances = p_Partition:GetInstancesByType(self.m_IsTestLevel and m_LevelTypes or m_PatchTypes)

	-- The parts of vehicles break and move as in the game, because their author tests them here.
	local s_Primary = p_Partition.primaryInstance
	local s_IsVehicle = s_Primary ~= nil and s_Primary:Is('VehicleBlueprint')

	for _, l_Instance in ipairs(s_Instances) do
		if l_Instance == nil then
			m_Logger:Write('Instance is null?')
			goto continue
		end

		if l_Instance:Is('LevelData') then
			LevelPatcher:PatchLevelData(l_Instance)
		elseif l_Instance:Is('LevelDescriptionAsset') then
			LevelPatcher:PatchLevelDescription(l_Instance)
		elseif l_Instance:Is('SequenceEntityData') and not s_IsVehicle then
			SequencePatcher:PatchSequence(l_Instance)
		elseif l_Instance:Is('HealthStateData') and not s_IsVehicle then
			HealthStatePatcher:PatchHealthStateData(l_Instance)
		elseif l_Instance:Is('BreakablePartComponentData') and not s_IsVehicle then
			BreakablePartPatcher:Patch(l_Instance)
		elseif l_Instance:Is('MeshProxyEntityData') then
			-- A vehicle shows its cockpit only when it is still a mesh proxy.
			if not p_Partition.name:lower():find('^vehicle') then
				MeshProxyPatcher:Patch(l_Instance)
			end
		elseif l_Instance:Is('DynamicModelEntityData') then
			DynamicModelPatcher:Patch(l_Instance)
		elseif l_Instance:Is('VegetationTreeEntityData') then
			VegetationPatcher:Patch(l_Instance)
		end

		::continue::
	end
end

return Patches()
