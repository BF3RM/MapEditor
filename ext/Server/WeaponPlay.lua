---@class WeaponPlay
---Play of the weapon editor: a soldier for one author with the open weapon in its hands. The author's own soldier is
---put back when Play ends. Client side: ext/Client/WeaponPlay.lua.
WeaponPlay = class 'WeaponPlay'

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
end

local function m_RemoveSoldier(p_Player)
	if p_Player.soldier ~= nil then
		p_Player.soldier:Destroy()
	end

	if p_Player.corpse ~= nil then
		p_Player.corpse:Destroy()
	end
end

---@return SoldierEntity|nil
local function m_Spawn(p_Player, p_Transform)
	local s_Soldier = p_Player:CreateSoldier(p_Player.selectedKit, p_Transform)

	if s_Soldier ~= nil then
		p_Player:SpawnSoldierAt(s_Soldier, p_Transform, CharacterPoseType.CharacterPoseType_Stand)
	end

	return p_Player.soldier
end

local function m_ReadSoldier(p_Player)
	local s_Soldier = p_Player.soldier

	if s_Soldier == nil or not s_Soldier.isAlive then
		return nil
	end

	local s_State = {
		transform = s_Soldier.worldTransform:Clone(),
		pose = s_Soldier.pose,
		health = s_Soldier.health,
		slot = s_Soldier.weaponsComponent.currentWeaponSlot,
		ammo = {},
	}

	-- pairs visits an empty slot with nil.
	for l_Index, l_Weapon in pairs(s_Soldier.weaponsComponent.weapons) do
		if l_Weapon ~= nil then
			s_State.ammo[l_Index] = { l_Weapon.primaryAmmo, l_Weapon.secondaryAmmo }
		end
	end

	if p_Player.attachedControllable ~= nil and p_Player.attachedControllable:Is('ServerVehicleEntity') then
		s_State.vehicle = p_Player.attachedControllable
		s_State.entry = p_Player.controlledEntryId
	end

	return s_State
end

local function m_RestoreSoldier(p_Player, p_State)
	local s_Soldier = m_Spawn(p_Player, p_State.transform)

	if s_Soldier == nil then
		m_Logger:Error('Could not give ' .. p_Player.name .. ' the previous soldier back')
		return
	end

	-- A new soldier holds its first weapon. Equipping the loadout's weapon of a slot also draws it.
	local s_Unlock = p_Player.weapons[p_State.slot + 1]

	if p_State.slot ~= s_Soldier.weaponsComponent.currentWeaponSlot and s_Unlock ~= nil then
		s_Soldier.weaponsComponent:EquipWeapon(p_State.slot, s_Unlock, p_Player.weaponUnlocks[p_State.slot + 1] or {})
	end

	for l_Index, l_Weapon in pairs(s_Soldier.weaponsComponent.weapons) do
		local s_Ammo = p_State.ammo[l_Index]

		if l_Weapon ~= nil and s_Ammo ~= nil then
			l_Weapon.primaryAmmo = s_Ammo[1]
			l_Weapon.secondaryAmmo = s_Ammo[2]
		end
	end

	s_Soldier.health = p_State.health
	s_Soldier:SetPose(p_State.pose, true, true)

	if p_State.vehicle ~= nil then
		-- The vehicle can be destroyed or its seat taken meanwhile. The soldier then stands where it was.
		pcall(function() p_Player:EnterVehicle(p_State.vehicle, p_State.entry) end)
	end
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

	local s_Session = self.m_Sessions[p_Player.id] or { previous = m_ReadSoldier(p_Player) }

	m_RemoveSoldier(p_Player)

	if m_Spawn(p_Player, p_Transform) == nil then
		if s_Session.previous ~= nil then
			m_RestoreSoldier(p_Player, s_Session.previous)
		end

		self.m_Sessions[p_Player.id] = nil

		return 'The game could not spawn a soldier here.'
	end

	s_Session.args = p_Args
	s_Session.transform = p_Transform
	s_Session.deadFor = 0
	self.m_Sessions[p_Player.id] = s_Session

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
	m_RemoveSoldier(p_Player)

	if s_Session.previous ~= nil then
		m_RestoreSoldier(p_Player, s_Session.previous)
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
			m_RemoveSoldier(s_Player)
			m_Spawn(s_Player, l_Session.transform)

			local s_Error = self:Equip(s_Player, l_Session.args)

			if s_Error ~= nil then
				m_Logger:Error('Could not equip the weapon again: ' .. s_Error)
			end
		end
	end
end

function WeaponPlay:OnPlayerLeft(p_Player)
	self.m_Sessions[p_Player.id] = nil
end

function WeaponPlay:OnLevelDestroy()
	self.m_Sessions = {}
end

WeaponPlay = WeaponPlay()

return WeaponPlay
