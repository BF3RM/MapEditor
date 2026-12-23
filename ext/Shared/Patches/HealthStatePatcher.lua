---@class HealthStatePatcher
HealthStatePatcher = class 'HealthStatePatcher'

local m_Logger = Logger("HealthStatePatcher", false)

local m_OriginalHealth = {}

function HealthStatePatcher:__init()
	m_Logger:Write("Initializing Patches")
	Events:Subscribe('Level:Destroy', function()
		m_OriginalHealth = {}
	end)
end

function HealthStatePatcher:GetOriginalHealth(p_Instance)
	return m_OriginalHealth[tostring(p_Instance.instanceGuid)]
end

function HealthStatePatcher:PatchHealthStateData(p_Instance)
	local s_Instance = HealthStateData(p_Instance)
	if SharedUtils:IsServerModule() then
		m_OriginalHealth[tostring(s_Instance.instanceGuid)] = s_Instance.health
	end
	s_Instance:MakeWritable()
	s_Instance.health = 10000000
end

return HealthStatePatcher()
