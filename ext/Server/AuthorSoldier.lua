-- The soldier of an author around Play (WeaponPlay, VehiclePlay): what it is before, a new one for Play, and the
-- earlier one again.
local AuthorSoldier = {}

local m_Logger = Logger("AuthorSoldier", false)

-- Who lets players leave the combat area now, and what the server allows without them.
local m_Outside = {}
local m_WasAllowed = nil

---Play starts where the camera is, so a player outside of the combat area stays alive meanwhile.
---@param p_User table who asks
function AuthorSoldier.AllowOutside(p_User, p_IsAllowed)
	local s_Settings = ServerSettings(ResourceManager:GetSettings('ServerSettings'))

	if next(m_Outside) == nil then
		m_WasAllowed = s_Settings.isDesertingAllowed
	end

	m_Outside[p_User] = p_IsAllowed or nil
	s_Settings.isDesertingAllowed = m_WasAllowed or next(m_Outside) ~= nil
end

function AuthorSoldier.Remove(p_Player)
	if p_Player.soldier ~= nil then
		p_Player.soldier:Destroy()
	end

	if p_Player.corpse ~= nil then
		p_Player.corpse:Destroy()
	end
end

---Gives a player who has not deployed in this level yet the first kit of the own team.
---@return boolean|nil ok, string|nil error
function AuthorSoldier.GiveKit(p_Player)
	if p_Player.selectedKit ~= nil and p_Player.customization ~= nil then
		return true
	end

	local s_Iterator = EntityManager:GetIterator('ServerTeamEntity')
	local s_Entity = s_Iterator:Next()

	while s_Entity ~= nil do
		local s_Data = TeamEntityData(s_Entity.data)
		local s_Team = s_Data.id == p_Player.teamId and s_Data.team or nil
		local s_Kit = s_Team ~= nil and s_Team.soldierCustomization[1] or nil

		if s_Kit ~= nil and s_Team.soldier ~= nil then
			p_Player.selectedKit = s_Team.soldier
			p_Player:SelectUnlockAssets(VeniceSoldierCustomizationAsset(s_Kit), {})

			return true
		end

		s_Entity = s_Iterator:Next()
	end

	return nil, 'Deploy once in this level first, so your soldier has a kit.'
end

---@return SoldierEntity|nil
function AuthorSoldier.Spawn(p_Player, p_Transform)
	local s_Soldier = p_Player:CreateSoldier(p_Player.selectedKit, p_Transform)

	if s_Soldier ~= nil then
		p_Player:SpawnSoldierAt(s_Soldier, p_Transform, CharacterPoseType.CharacterPoseType_Stand)
	end

	return p_Player.soldier
end

---The place of a player in a vehicle. controlledEntryId is 0 for a passenger who uses his own weapon.
---@return integer|nil
function AuthorSoldier.SeatIn(p_Vehicle, p_Player)
	for i = 0, p_Vehicle.entryCount - 1 do
		local s_Occupant = p_Vehicle:GetPlayerInEntry(i)

		if s_Occupant ~= nil and s_Occupant.id == p_Player.id then
			return i
		end
	end

	return nil
end

function AuthorSoldier.Read(p_Player)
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

	local s_Vehicle = p_Player.attachedControllable

	if s_Vehicle ~= nil and s_Vehicle:Is('ServerVehicleEntity') then
		s_State.vehicle = s_Vehicle
		s_State.entry = AuthorSoldier.SeatIn(s_Vehicle, p_Player)
	end

	return s_State
end

---Ends the soldier of Play.
---@param p_Previous table|nil the soldier that the player had before it, from Read
function AuthorSoldier.GiveBack(p_Player, p_Previous)
	local s_Soldier = p_Player.soldier

	if p_Previous == nil and s_Soldier ~= nil and s_Soldier.isAlive then
		-- Only after a death the game shows the deployment screen again.
		s_Soldier:Kill()
		return
	end

	AuthorSoldier.Remove(p_Player)

	if p_Previous ~= nil then
		AuthorSoldier.Restore(p_Player, p_Previous)
	end
end

function AuthorSoldier.Restore(p_Player, p_State)
	local s_Soldier = AuthorSoldier.Spawn(p_Player, p_State.transform)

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

	-- Setting health works as damage, and a soldier that just spawned takes none.
	PhysicsEntity(s_Soldier).internalHealth = p_State.health
	s_Soldier:SetPose(p_State.pose, true, true)

	if p_State.vehicle ~= nil then
		-- The vehicle can be destroyed or its seat taken meanwhile. The soldier then stands where it was.
		pcall(function() p_Player:EnterVehicle(p_State.vehicle, p_State.entry) end)
	end
end

return AuthorSoldier
