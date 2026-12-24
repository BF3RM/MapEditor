local m_Logger = Logger("FBSettingsManager", false)

local m_SettingsPartitionGuid = Guid('C4DCACFF-ED8F-BC87-F647-0BC8ACE0D9B4')

-- Large projects load for a long time: neither realm may time the other out while they load.
if SharedUtils:IsClientModule() then
	-- The game reads these once, when it connects. That is after the mods have loaded, but an instance load handler runs
	-- too late for it.
	local s_ClientSettings = ResourceManager:GetSettings('ClientSettings')

	if s_ClientSettings ~= nil then
		s_ClientSettings = ClientSettings(s_ClientSettings)
		s_ClientSettings.loadedTimeout = math.max(ME_CONFIG.LOADING_TIMEOUT, s_ClientSettings.loadedTimeout)
		s_ClientSettings.loadingTimeout = math.max(ME_CONFIG.LOADING_TIMEOUT, s_ClientSettings.loadingTimeout)
		s_ClientSettings.ingameTimeout = math.max(ME_CONFIG.LOADING_TIMEOUT, s_ClientSettings.ingameTimeout)
		m_Logger:Write("Changed ClientSettings")
	else
		m_Logger:Error("No ClientSettings: a level that loads for longer than 30 s will disconnect you")
	end
else
	-- Switching projects on the same map must reload LevelData and the project's bundles.
	ResourceManager:AlwaysClearGameCompartment(true)

	ResourceManager:RegisterInstanceLoadHandler(m_SettingsPartitionGuid, Guid('818334B3-CEA6-FC3F-B524-4A0FED28CA35'), function(p_Instance)
		p_Instance = ServerSettings(p_Instance)
		p_Instance:MakeWritable()
		p_Instance.loadingTimeout = math.max(ME_CONFIG.LOADING_TIMEOUT, p_Instance.loadingTimeout or 0)
		p_Instance.ingameTimeout = math.max(ME_CONFIG.LOADING_TIMEOUT, p_Instance.ingameTimeout or 0)
		p_Instance.timeoutTime = math.max(ME_CONFIG.LOADING_TIMEOUT, p_Instance.timeoutTime or 0)
		m_Logger:Write("Changed ServerSettings")
	end)
end
