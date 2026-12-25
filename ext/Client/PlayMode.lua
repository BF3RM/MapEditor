---@class PlayMode
---What Play of a weapon and of a vehicle share on the author's client: it hands the input between the game and the
---panels and goes back to the editor camera. One Play at a time. The owner (WeaponPlay, VehiclePlay) has m_StateUpdate,
---the name of the page update with the state, and OnPlayStopped.
PlayMode = class 'PlayMode'

---@enum PlayState
PlayState = {
	Off = 'off',
	-- Waiting for the server's soldier.
	Starting = 'starting',
	-- The game has the input.
	Game = 'game',
	-- The panels have the input. The soldier stays in the level.
	Editing = 'editing',
}

function PlayMode:__init()
	self:RegisterVars()

	Events:Subscribe('Level:Destroy', self, self.RegisterVars)
	Events:Subscribe('Player:Respawn', self, self.OnPlayerRespawn)
	Hooks:Install('UI:InputConceptEvent', 100, self, self.OnInputConcept)
end

function PlayMode:RegisterVars()
	self.m_State = PlayState.Off
	self.m_Owner = nil
	-- The state the author asked for. The change runs in OnUpdateInput, where UIManager changes modes too.
	self.m_Wanted = nil
	-- The author got a soldier. OnUpdateInput handles it.
	self.m_HasSpawned = false
	self.m_StartId = nil
end

function PlayMode:IsActive()
	return self.m_State == PlayState.Game or self.m_State == PlayState.Editing
end

function PlayMode:OnPlayerRespawn(p_Player)
	local s_LocalPlayer = PlayerManager:GetLocalPlayer()

	if s_LocalPlayer ~= nil and p_Player.id == s_LocalPlayer.id then
		self.m_HasSpawned = true
	end
end

function PlayMode:SetState(p_State)
	self.m_State = p_State
	WebUpdater:AddUpdate(self.m_Owner.m_StateUpdate, p_State)
end

---Waits for the soldier that the owner asks the server for. OnReply answers the request of the page.
---@return boolean started
function PlayMode:Start(p_Owner, p_Id)
	if self.m_State ~= PlayState.Off then
		WebUpdater:Reply(p_Id, { error = 'Play is already running.' })
		return false
	end

	self.m_Owner = p_Owner
	self.m_HasSpawned = false
	-- A stop that arrived after the last Play had ended.
	self.m_Wanted = nil
	self.m_StartId = p_Id
	self:SetState(PlayState.Starting)

	return true
end

---The server's answer to a request of the page.
function PlayMode:OnReply(p_Id, p_Error)
	if p_Id == self.m_StartId then
		self.m_StartId = nil

		if p_Error ~= nil then
			self:SetState(PlayState.Off)
		end
	end

	WebUpdater:Reply(p_Id, { error = p_Error })
end

---{ op = 'resume' | 'stop' }
function PlayMode:OnRequest(p_Request)
	self.m_Wanted = p_Request.op == 'stop' and PlayState.Off or PlayState.Game
	WebUpdater:Reply(p_Request.id, {})
end

function PlayMode:Resume()
	self.m_Wanted = PlayState.Game
end

---Called by UIManager in the input update, before its own keys.
---@return boolean handled true while Play decides what the editor keys do
function PlayMode:OnUpdateInput()
	if self.m_State == PlayState.Starting then
		if self.m_StartId == nil and self.m_HasSpawned then
			self.m_HasSpawned = false
			UIManager:DisableFreeCam()
			self:EnterGame()
		end

		return true
	end

	if not self:IsActive() then
		return false
	end

	local s_Wanted = self.m_Wanted
	self.m_Wanted = nil

	-- F1 alone is the first seat of a vehicle.
	if s_Wanted == nil and InputManager:WentKeyDown(InputDeviceKeys.IDK_F1) and
		(InputManager:IsKeyDown(InputDeviceKeys.IDK_LeftShift) or InputManager:IsKeyDown(InputDeviceKeys.IDK_RightShift)) then
		s_Wanted = self.m_State == PlayState.Game and PlayState.Editing or PlayState.Game
	end

	if s_Wanted == PlayState.Off then
		self:Stop()
	elseif s_Wanted == PlayState.Game and self.m_State == PlayState.Editing then
		UIManager:HidePanels()
		self:EnterGame()
	elseif s_Wanted == PlayState.Editing and self.m_State == PlayState.Game then
		UIManager:ShowPanels()
		self:SetState(PlayState.Editing)
	end

	return true
end

function PlayMode:EnterGame()
	-- The page shows only the Play hint over the game, without taking input.
	WebUI:Show()
	self:SetState(PlayState.Game)
end

function PlayMode:Stop()
	-- The editor camera takes over first, so the author never sees the soldier go.
	self.m_HasSpawned = false
	UIManager:EnterEditor()
	self:SetState(PlayState.Off)
	self.m_Owner:OnPlayStopped()
end

---Escape in the game ends Play in place of opening the pause menu.
function PlayMode:OnInputConcept(p_Hook, p_EventType, p_Action)
	if self.m_State == PlayState.Game and p_Action == UIInputAction.UIInputAction_Menu then
		-- The release of an earlier Escape arrives only when the game gets the input back.
		if p_EventType == UIInputActionEventType.UIInputActionEventType_Pressed then
			self.m_Wanted = PlayState.Off
		end

		p_Hook:Return()
	end
end

PlayMode = PlayMode()

return PlayMode
