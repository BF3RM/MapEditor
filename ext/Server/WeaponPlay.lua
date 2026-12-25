---@class WeaponPlay
---Play of the weapon editor: a soldier for one author with the open weapon in its hands. The author's own soldier is
---put back when Play ends. Client side: ext/Client/WeaponPlay.lua.
WeaponPlay = class 'WeaponPlay'

local AuthorSoldier = require 'AuthorSoldier'

local RESPAWN_DELAY = 2.0

local m_Logger = Logger("WeaponPlay", false)

function WeaponPlay:__init()
	-- Player id -> { args, transform, previous, deadFor }. args name the weapon and its attachments, as in
	-- GameplayEdits:FindWeapon. previous is the soldier the author had, or nil.
	self.m_Sessions = {}

	NetEvents:Subscribe('WeaponPlay:Start', self, self.OnStart)
	NetEvents:Subscribe('WeaponPlay:Equip', self, self.OnEquip)
	NetEvents:Subscribe('WeaponPlay:Stop', self, self.OnStop)
	Events:Subscribe('Engine:Update', self, self.OnUpdate)
	Events:Subscribe('Player:Left', self, self.OnPlayerLeft)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Extension:Unloading', self, self.OnLevelDestroy)
end

---Put the session's weapon into the soldier's hands.
---@return string|nil why
function WeaponPlay:Equip(p_Player, p_Args)
	local s_Unlock, s_Attachments = GameplayEdits:FindWeapon(p_Args)

	if s_Unlock == nil then
		return s_Attachments
	end

	if p_Player.soldier == nil then
		return 'Wait for your soldier to spawn again.'
	end

	p_Player.soldier.weaponsComponent:EquipWeapon(WeaponSlot.WeaponSlot_0, s_Unlock, s_Attachments)

	return nil
end

---@return string|nil why
function WeaponPlay:Start(p_Player, p_Args, p_Transform)
	if not ServerTransactionManager:IsPlayerReady(p_Player) then
		return 'The level is still loading.'
	end

	local s_Unlock, s_Error = GameplayEdits:FindWeapon(p_Args)

	if s_Unlock == nil then
		return s_Error
	end

	if p_Player.selectedKit == nil or p_Player.customization == nil then
		return 'Deploy once in this level first, so your soldier has a kit.'
	end

	local s_Session = self.m_Sessions[p_Player.id] or { previous = AuthorSoldier.Read(p_Player) }

	AuthorSoldier.Remove(p_Player)

	if AuthorSoldier.Spawn(p_Player, p_Transform) == nil then
		if s_Session.previous ~= nil then
			AuthorSoldier.Restore(p_Player, s_Session.previous)
		end

		self.m_Sessions[p_Player.id] = nil

		return 'The game could not spawn a soldier here.'
	end

	s_Session.args = p_Args
	s_Session.transform = p_Transform
	s_Session.deadFor = 0
	self.m_Sessions[p_Player.id] = s_Session
	AuthorSoldier.AllowOutside(self, next(self.m_Sessions) ~= nil)

	return self:Equip(p_Player, p_Args)
end

function WeaponPlay:Reply(p_Player, p_Id, p_Error)
	NetEvents:SendToLocal('WeaponPlay:Reply', p_Player, p_Id, p_Error)
end

function WeaponPlay:OnStart(p_Player, p_Id, p_Json, p_Transform)
	self:Reply(p_Player, p_Id, self:Start(p_Player, json.decode(p_Json), p_Transform))
end

function WeaponPlay:OnEquip(p_Player, p_Id, p_Json)
	local s_Session = self.m_Sessions[p_Player.id]

	if s_Session == nil then
		self:Reply(p_Player, p_Id, 'Play has ended.')
		return
	end

	local s_Args = json.decode(p_Json)
	local s_Error = self:Equip(p_Player, s_Args)

	if s_Error == nil then
		s_Session.args = s_Args
	end

	self:Reply(p_Player, p_Id, s_Error)
end

function WeaponPlay:OnStop(p_Player)
	local s_Session = self.m_Sessions[p_Player.id]

	if s_Session == nil then
		return
	end

	self.m_Sessions[p_Player.id] = nil
	AuthorSoldier.AllowOutside(self, next(self.m_Sessions) ~= nil)
	AuthorSoldier.Remove(p_Player)

	if s_Session.previous ~= nil then
		AuthorSoldier.Restore(p_Player, s_Session.previous)
	end
end

---A soldier that dies during Play comes back where Play started.
function WeaponPlay:OnUpdate(p_Delta)
	for l_Id, l_Session in pairs(self.m_Sessions) do
		local s_Player = PlayerManager:GetPlayerById(l_Id)

		if s_Player.soldier ~= nil and s_Player.soldier.isAlive then
			l_Session.deadFor = 0
		else
			l_Session.deadFor = l_Session.deadFor + p_Delta
		end

		if l_Session.deadFor >= RESPAWN_DELAY then
			l_Session.deadFor = 0
			AuthorSoldier.Remove(s_Player)
			AuthorSoldier.Spawn(s_Player, l_Session.transform)

			local s_Error = self:Equip(s_Player, l_Session.args)

			if s_Error ~= nil then
				m_Logger:Error('Could not equip the weapon again: ' .. s_Error)
			end
		end
	end
end

function WeaponPlay:OnPlayerLeft(p_Player)
	self.m_Sessions[p_Player.id] = nil
	AuthorSoldier.AllowOutside(self, next(self.m_Sessions) ~= nil)
end

function WeaponPlay:OnLevelDestroy()
	self.m_Sessions = {}
	AuthorSoldier.AllowOutside(self, false)
end

WeaponPlay = WeaponPlay()

return WeaponPlay
