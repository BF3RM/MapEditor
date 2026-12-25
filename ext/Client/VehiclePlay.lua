---@class VehiclePlay
---Play of the vehicle editor on the author's client: requests of the page and the keys. PlayMode hands the input between
---the game and the panels. Server side: ext/Server/VehiclePlay.lua.
VehiclePlay = class 'VehiclePlay'

-- R, Q and H reload, spot and change the chat in the game.
local HOME_KEY = InputDeviceKeys.IDK_Home
local COMPARE_KEY = InputDeviceKeys.IDK_B

function VehiclePlay:__init()
	-- The page update with the state of this Play.
	self.m_StateUpdate = 'VehiclePlayState'

	Events:Subscribe('MapEditor:VehiclePlay', self, self.OnRequest)
	Events:Subscribe('Client:UpdateInput', self, self.OnUpdateInput)
	Events:Subscribe('Level:Destroy', self, self.ResetTimeScale)
	Events:Subscribe('Extension:Unloading', self, self.ResetTimeScale)
	NetEvents:Subscribe('VehiclePlay:Reply', self, self.OnReply)
	NetEvents:Subscribe('VehiclePlay:Info', self, self.OnInfo)
	NetEvents:Subscribe('VehiclePlay:TimeScale', self, self.SetTimeScale)
end

---{ op = 'start' | 'resume' | 'stop' | 'home' | 'compare' | 'seat' | 'upgrades' | 'slow' | 'hit', ... }
function VehiclePlay:OnRequest(p_Json)
	local s_Request = json.decode(p_Json)

	if s_Request.op == 'start' then
		if PlayMode:Start(self, s_Request.id) then
			NetEvents:SendLocal('VehiclePlay:Request', p_Json, ClientUtils:GetCameraTransform())
		end
	elseif s_Request.op == 'resume' or s_Request.op == 'stop' then
		PlayMode:OnRequest(s_Request)
	else
		NetEvents:SendLocal('VehiclePlay:Request', p_Json)
	end
end

---@param p_Id string|nil nil after a key
---@param p_Result string|nil JSON
function VehiclePlay:OnReply(p_Id, p_Error, p_Result)
	if p_Id == nil then
		if p_Error ~= nil then
			WebUpdater:AddUpdate('VehiclePlayRefusal', p_Error)
		end
	elseif p_Result ~= nil then
		WebUpdater:Reply(p_Id, p_Result)
	else
		PlayMode:OnReply(p_Id, p_Error)
	end
end

function VehiclePlay:OnInfo(p_Json)
	WebUpdater:AddUpdate('VehiclePlayInfo', json.decode(p_Json))
end

function VehiclePlay:OnUpdateInput()
	if PlayMode.m_Owner ~= self or PlayMode.m_State ~= PlayState.Game then
		return
	end

	if InputManager:WentKeyDown(HOME_KEY) then
		NetEvents:SendLocal('VehiclePlay:Request', json.encode({ op = 'home' }))
	elseif InputManager:WentKeyDown(COMPARE_KEY) then
		NetEvents:SendLocal('VehiclePlay:Request', json.encode({ op = 'compare' }))
	end
end

function VehiclePlay:OnPlayStopped()
	NetEvents:SendLocal('VehiclePlay:Stop')
end

function VehiclePlay:SetTimeScale(p_Scale)
	GameTimeSettings(ResourceManager:GetSettings('GameTimeSettings')).timeScale = p_Scale
end

function VehiclePlay:ResetTimeScale()
	self:SetTimeScale(1)
end

VehiclePlay = VehiclePlay()

return VehiclePlay
