local m_Logger = Logger("FBSettingsManager", false)

-- The server sends nothing while it loads a level. The client gave up after 30 s, so a level that took the server
-- longer kicked everyone. The game reads these once, when it connects, and that is after the mods have loaded: set them
-- here and not in an instance load handler, which runs too late.
local s_ClientSettings = ResourceManager:GetSettings("ClientSettings")

if s_ClientSettings == nil then
	print("[MapEditor] No ClientSettings: a level that loads for longer than 30 s will disconnect you")
else
	s_ClientSettings = ClientSettings(s_ClientSettings)
	s_ClientSettings.loadedTimeout = math.max(ME_CONFIG.LOADING_TIMEOUT, s_ClientSettings.loadedTimeout)
	s_ClientSettings.loadingTimeout = math.max(ME_CONFIG.LOADING_TIMEOUT, s_ClientSettings.loadingTimeout)
	s_ClientSettings.ingameTimeout = math.max(ME_CONFIG.LOADING_TIMEOUT, s_ClientSettings.ingameTimeout)
	m_Logger:Write("Changed ClientSettings")
end
