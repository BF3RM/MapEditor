---@class FastLoad
---@overload fun():FastLoad
FastLoad = class 'FastLoad'

---@type number
local m_InitialSimFPS = nil

function FastLoad:__init()
	local s_IsSet = false

	-- Use Lua's default pause. With the short pause of the engine the collector scans all data of the editor again each
	-- time it grew by 5%, which stops the game for a moment, also after the load when the client makes many pictures.
	-- The engine sets its pause after the scripts have loaded, and again when they are reloaded in a running level.
	Events:Subscribe('Engine:Update', function()
		if not s_IsSet then
			s_IsSet = true
			collectgarbage("setpause", 200)
		end
	end)
end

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
