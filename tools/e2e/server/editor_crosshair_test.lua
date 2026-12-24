-- The game's crosshair stays hidden while the editor is open.
-- Run from the repo root with plain Lua 5.4: lua tools/e2e/server/editor_crosshair_test.lua
-- The engine is stubbed; Enums.lua, Freecam.lua and UIManager.lua are the real files.

local function NoOp() end

-- Answers every unknown field and call harmlessly
local function Stub(p_Fields)
	local s_Stub = p_Fields or {}
	return setmetatable(s_Stub, {
		__index = function() return NoOp end,
		__call = function() return Stub() end
	})
end

setmetatable(_G, { __index = function(_, p_Name)
	if p_Name:match("^[A-Z]") then return Stub() end
end })

function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	setmetatable(s_Class, { __call = function(_, ...)
		local s_Instance = setmetatable({}, s_Class)
		if s_Class.__init then s_Instance:__init(...) end
		return s_Instance
	end })
	_G[p_Name] = s_Class
	return s_Class
end

function Guid(p_Value) return p_Value end
function Entity(p_Entity) return p_Entity end
function UIGraphAsset(p_Asset) return p_Asset end
function CameraEntityData() return { transform = {} } end
MathUtils = Stub { FNVHash = function(_, p_Text) return "hash:" .. p_Text end }

-- The weapon graph of the game, which draws the crosshair
local m_Graph, m_CrosshairVisible

local function CreateGraph()
	m_CrosshairVisible = true
	local s_Callbacks, s_NextId = {}, 0
	m_Graph = Stub { data = { instanceGuid = "9F8D5FCA-9B2A-484F-A085-AFF309DC5B7A" } }

	function m_Graph:RegisterEventCallback(p_Context, p_Callback)
		s_NextId = s_NextId + 1
		s_Callbacks[s_NextId] = function(p_Event) return p_Callback(p_Context, self, p_Event) end
		return s_NextId
	end

	function m_Graph:UnregisterEventCallback(p_Id)
		assert(s_Callbacks[p_Id], "unknown callback")
		s_Callbacks[p_Id] = nil
	end

	function m_Graph:FireEvent(p_Name)
		for _, l_Callback in pairs(s_Callbacks) do
			if l_Callback({ eventId = MathUtils:FNVHash(p_Name) }) == false then return end
		end

		if p_Name == "ShowCrosshair" then m_CrosshairVisible = true end
		if p_Name == "HideCrosshair" then m_CrosshairVisible = false end
	end
end

EntityManager = Stub {
	CreateEntity = function() return Stub() end,
	GetIterator = function(_, p_Type)
		local s_Entities = { Stub { data = { instanceGuid = "another graph" } }, p_Type == "ClientUIGraphEntity" and m_Graph or nil }
		local s_Index = 0
		return { Next = function()
			s_Index = s_Index + 1
			return s_Entities[s_Index]
		end }
	end
}

local m_Mouse, m_Key, m_RightReleased = false, nil, false
WebUI = Stub { EnableMouse = function() m_Mouse = true end, DisableMouse = function() m_Mouse = false end }
InputDeviceKeys = { IDK_F1 = "F1", IDK_F2 = "F2" }
InputDeviceMouseButtons = { IDB_Button_1 = "right" }
InputManager = Stub {
	WentKeyDown = function(_, p_Key) return p_Key == m_Key end,
	WentMouseButtonUp = function() return m_RightReleased end
}
ClientUtils = Stub { GetCameraTransform = function() return { trans = { y = 0 }, forward = { x = 0, y = 0, z = 1 } } end }
PlayerManager = Stub { GetLocalPlayer = function() return { soldier = {} } end }

package.preload["__shared/Util/RotationHelper"] = function()
	return Stub { GetYPRfromLUF = function() return 0, 0, 0 end }
end

package.preload["HudToggle"] = function() return Stub() end
package.preload["NativeViewport"] = function() return Stub() end
ME_CONFIG = {}
WebUpdater = Stub { m_IsUIReady = true }

dofile("ext/Shared/Enums/Enums.lua")
dofile("ext/Client/Freecam.lua")
dofile("ext/Client/UIManager.lua")

local function Press(p_Key)
	m_Key = p_Key
	UIManager:OnUpdateInput(0.016)
	m_Key = nil
end

local function ReleaseRight()
	m_RightReleased = true
	UIManager:OnUpdateInput(0.016)
	m_RightReleased = false
end

local m_Failed = 0

local function Check(p_Name, p_Expected, p_Actual)
	local s_Ok = p_Expected == p_Actual
	if not s_Ok then m_Failed = m_Failed + 1 end
	print((s_Ok and "ok    " or "FAIL  ") .. p_Name)
end

CreateGraph()
UIManager.m_WebUIBooted = true
UIManager:OnLoadingComplete()
ReleaseRight()
Check("right click while playing does not take the mouse", false, m_Mouse)

Press("F1")
Check("editor open: mouse is on", true, m_Mouse)
Check("editor open: crosshair is hidden", false, m_CrosshairVisible)
m_Graph:FireEvent("ShowCrosshair")
Check("soldier stops aiming while the editor is open: crosshair stays hidden", false, m_CrosshairVisible)

-- The page answers MouseEnabled with controlStart, then VU takes the mouse when its console closes
FreeCam:OnControlStart()
WebUI:DisableMouse()
ReleaseRight()
Check("mouse lost in the editor: a right click gives it back", true, m_Mouse)

UIManager:OnEnableFreeCamMovement()
FreeCam:OnEnableFreeCamMovement()
Check("flying with right mouse held: mouse is off", false, m_Mouse)
ReleaseRight()
Check("right mouse released: mouse is on", true, m_Mouse)

Press("F1")
Check("editor closed: mouse is off", false, m_Mouse)
Check("editor closed: crosshair is back", true, m_CrosshairVisible)
m_Graph:FireEvent("HideCrosshair")
m_Graph:FireEvent("ShowCrosshair")
Check("editor closed: the game controls the crosshair again", true, m_CrosshairVisible)
ReleaseRight()
Check("editor closed: right click does not take the mouse", false, m_Mouse)

Press("F1")
FreeCam:OnLevelDestroy()
UIManager:OnLevelDestroy()
CreateGraph()
UIManager:OnLoadingComplete()
Press("F1")
m_Graph:FireEvent("ShowCrosshair")
Check("editor opened on the next level: crosshair is hidden", false, m_CrosshairVisible)
Press("F2")
Check("editor left with F2: crosshair is back", true, m_CrosshairVisible)

m_Graph = nil
Press("F1")
Check("no weapon graph: editor still opens", true, m_Mouse)
Press("F1")
Check("no weapon graph: editor still closes", false, m_Mouse)

if m_Failed > 0 then
	print(m_Failed .. " failed")
	os.exit(1)
end
