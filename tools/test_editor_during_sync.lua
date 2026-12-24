-- F1 while the project is still syncing: the editor opens and must stay open when the sync goes on and completes.
-- Run from the MapEditor root with vu-devenv/tools/lua54 tools/test_editor_during_sync.lua [other UIManager.lua].
local s_Handlers, s_Keyboard, s_F1 = {}, false, false
local function Any()
	return setmetatable({}, { __index = function() return function() end end })
end

function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function()
		local s_New = setmetatable({}, s_Class)
		s_New:__init()
		return s_New
	end })
end

function Logger() return Any() end
EditorMode = { Loading = 1, Editor = 2, Playing = 3 }
RaycastType, ME_CONFIG = {}, {}
InputDeviceKeys = setmetatable({}, { __index = function(_, p_Key) return p_Key end })
InputDeviceMouseButtons = InputDeviceKeys
-- The game sees a key only while the page does not hold the keyboard.
InputManager = setmetatable({ WentKeyDown = function(_, p_Key) return p_Key == 'IDK_F1' and s_F1 and not s_Keyboard end },
	{ __index = function() return function() return false end end })
PlayerManager = { GetLocalPlayer = function() return { soldier = {} } end }
Events = { Subscribe = function(_, p_Name, p_Self, p_Function)
	s_Handlers[p_Name] = function(...) p_Function(p_Self, ...) end
end }
NetEvents, Editor, FreeCam = Any(), Any(), Any()
WebUpdater = { m_IsUIReady = false, AddUpdate = function() end }
WebUI = setmetatable({
	EnableKeyboard = function() s_Keyboard = true end,
	DisableKeyboard = function() s_Keyboard = false end,
}, { __index = function() return function() end end })

local s_Active = false
package.loaded['HudToggle'] = Any()
package.loaded['NativeViewport'] = { SetActive = function(_, p_Active) s_Active = p_Active end }

local s_UI = dofile(arg[1] or 'ext/Client/UIManager.lua')

local function PressF1()
	s_F1 = true
	s_UI:OnUpdateInput(0.016)
	s_F1 = false
	s_UI:OnUpdateInput(0.016)
end

s_Handlers['UIManager:SyncingProgress'](10, 100)
PressF1()
s_UI:PumpPendingBoot()
WebUpdater.m_IsUIReady = true
s_Handlers['MapEditor:UIReady']()
s_UI:OnUpdateInput(0.016)
assert(s_UI.m_ActiveMode == EditorMode.Editor, 'the editor did not open')

s_Handlers['UIManager:SyncingProgress'](60, 100)
s_Handlers['UIManager:LoadingComplete']()

for _ = 1, 3 do
	if s_UI.m_ActiveMode ~= EditorMode.Editor then
		PressF1()
	end
end

assert(s_UI.m_ActiveMode == EditorMode.Editor, string.format('the sync closed the editor and F1 does not open it again (mode %d, viewport active %s)',
	s_UI.m_ActiveMode, tostring(s_Active)))
print('ok: the editor stays open while the project syncs')
