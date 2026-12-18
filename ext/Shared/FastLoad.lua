---@class FastLoad
---@overload fun():FastLoad
FastLoad = class 'FastLoad'

---@type number
local m_InitialSimFPS = nil
local m_InitialGCPause = nil

local function _SetSimFPS()
	---@type DataContainer|GameTimeSettings|nil
	local s_GameTimeSettings = ResourceManager:GetSettings('GameTimeSettings')

	if s_GameTimeSettings ~= nil then
		s_GameTimeSettings = GameTimeSettings(s_GameTimeSettings)

		if s_GameTimeSettings.maxSimFps > 200.0 then
			return
		end

		m_InitialSimFPS = s_GameTimeSettings.maxSimFps
		s_GameTimeSettings.maxSimFps = 10000.0
	end
end

local function _ResetLoadSettings()
	if m_InitialGCPause ~= nil then
		collectgarbage("setpause", m_InitialGCPause)
		m_InitialGCPause = nil
	end

	if m_InitialSimFPS == nil then
		return
	end

	---@type DataContainer|GameTimeSettings|nil
	local s_GameTimeSettings = ResourceManager:GetSettings('GameTimeSettings')

	if s_GameTimeSettings ~= nil then
		s_GameTimeSettings = GameTimeSettings(s_GameTimeSettings)
		s_GameTimeSettings.maxSimFps = m_InitialSimFPS
		m_InitialSimFPS = nil
	end
end

---@param p_LevelName string
---@param p_GameMode string
---@param p_IsDedicatedServer boolean
function FastLoad:OnLoadResources(p_LevelName, p_GameMode, p_IsDedicatedServer)
	-- Use Lua's default pause while building the level index. The engine's short pause
	-- makes the collector repeatedly scan the growing set of live objects.
	if m_InitialGCPause == nil then
		m_InitialGCPause = collectgarbage("setpause", 200)
	end

	_SetSimFPS()
end

---@param p_LevelName string
---@param p_GameMode string
function FastLoad:OnLevelLoaded(p_LevelName, p_GameMode)
	_ResetLoadSettings()
end

function FastLoad:OnExtensionUnloading()
	_ResetLoadSettings()
end

FastLoad = FastLoad()

return FastLoad
