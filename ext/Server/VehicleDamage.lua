---@class VehicleDamage
---What the damage page of the vehicle editor calculates with: everything in the loaded level that hurts a vehicle, and
---how tough each vehicle of the level is.
VehicleDamage = class 'VehicleDamage'

local EbxEdits = require '__shared/EbxEdits'
local ProjectLevel = require '__shared/ProjectLevel'

-- How tough a vehicle is, all of VehicleEntityData. MaterialPair decides what each weapon does to it.
local TOUGHNESS = { 'MaterialPair', 'ArmorMultiplier', 'DisabledDamageThreshold', 'EmergencyRepairHealth', 'DecayDelay',
	'DecayRate', 'RegenerationDelay', 'RegenerationRate' }

for _, l_Zone in ipairs({ 'Front', 'Rear', 'Left', 'Right' }) do
	for _, l_Field in ipairs({ 'MaxHealth', 'DamageAngleMultiplier', 'MinDamageAngle', 'UseDamageAngleCalculation' }) do
		table.insert(TOUGHNESS, l_Zone .. 'HealthZone.' .. l_Field)
	end
end

-- The events with which the logic that all vehicles share starts an effect -> what the effect shows.
local EFFECTS = { [2058474928] = 'smoke', [591113486] = 'fire', [1768174069] = 'heavyFire' }

function VehicleDamage:__init()
	-- How far away the game counts an explosion on the surface of a vehicle: not zero, but the way from the origin of the
	-- vehicle to the middle of its box. By the guid of the VehicleEntityData, for every vehicle that stood in the level.
	self.m_SurfaceDistances = {}
	GameplayEdits:AddOp('vehicleDamage', function() return self:Read() end, true)
end

---The loaded vehicles, the project's own included: { row of the catalog, data = its VehicleEntityData }.
local function m_Vehicles()
	local s_Vehicles = {}

	for _, l_Row in ipairs(GameplayCatalog:List('vehicle').rows) do
		local s_Root = EbxEdits.Find(l_Row)
		local s_Data = s_Root ~= nil and VehicleBlueprint(s_Root).object or nil

		if s_Data ~= nil and s_Data:Is('VehicleEntityData') then
			table.insert(s_Vehicles, { row = l_Row, data = VehicleEntityData(s_Data) })
		end
	end

	return s_Vehicles
end

---The armor of a vehicle as a key of the answer: the physics property of its material.
local function m_Armor(p_Data)
	return p_Data.materialPair ~= nil and MaterialContainerPair(p_Data.materialPair).physicsPropertyIndex & 0xFF or 0
end

---What a hit or an explosion with a material does to each armor: { [armor] = { factor, threshold } }.
local function m_Factors(p_Pair, p_Armors)
	local s_Factors = {}

	for l_Armor in pairs(p_Armors) do
		local s_Damage = ProjectLevel.DamageOf(p_Pair, l_Armor)
		s_Factors[tostring(l_Armor)] = s_Damage and
			{ factor = s_Damage.damageProtectionMultiplier, threshold = s_Damage.damageProtectionThreshold }
	end

	return s_Factors
end

---What a vehicle shows when its health is low: { smoke, fire, heavyFire }, each a list of { target = the record with the
---Effect, effect = the one that it has without the project }.
local function m_Effects(p_Row)
	local s_Effects = { smoke = {}, fire = {}, heavyFire = {} }

	for _, l_Connection in ipairs(VehicleBlueprint(EbxEdits.Find(p_Row)).eventConnections) do
		local s_Kind = EFFECTS[l_Connection.sourceEvent.id]
		local s_Component = l_Connection.target

		if s_Kind ~= nil and s_Component ~= nil and s_Component:Is('EffectComponentData') then
			local s_Target = EbxEdits.Reference(s_Component)
			local s_Effect = GameplayEdits:StockValue(s_Target, 'Effect')

			if s_Effect ~= nil and EbxEdits.Find(s_Effect) ~= nil then
				table.insert(s_Effects[s_Kind], { target = s_Target, effect = s_Effect })
			end
		end
	end

	return s_Effects
end

---The projectile that a WeaponFiringData shoots, and how many leave with one shot.
local function m_ProjectileOf(p_Firing)
	local s_Primary = p_Firing ~= nil and WeaponFiringData(p_Firing).primaryFire or nil

	if s_Primary == nil then
		return nil
	end

	s_Primary = FiringFunctionData(s_Primary)

	-- A laser designator has a bullet with damage and never fires it.
	if s_Primary.fireLogic.fireInputAction == EntryInputActionEnum.EIAUndefined then
		return nil
	end

	local s_Shot = s_Primary.shot
	-- The game creates the blueprint when there is one.
	local s_Data = s_Shot.projectile ~= nil and ProjectileBlueprint(s_Shot.projectile).object or s_Shot.projectileData

	if s_Data == nil or not s_Data:Is('ProjectileEntityData') then
		return nil
	end

	return EbxEdits.Typed(s_Data), math.max(1, s_Shot.numberOfBulletsPerShell)
end

---What a projectile does: { hit = its direct hit, explosion }, each with what it does to every armor. Only what does
---damage at all.
local function m_Damage(p_Projectile, p_Armors)
	local s_Damage = {}

	-- A grenade does damage only when it explodes.
	local s_Hit = p_Projectile:Is('BulletEntityData') and p_Projectile.startDamage or
		p_Projectile:Is('MissileEntityData') and p_Projectile.damage or 0

	if s_Hit > 0 then
		s_Damage.hit = { damage = s_Hit, armors = m_Factors(p_Projectile.materialPair, p_Armors) }
	end

	local s_Explosion = p_Projectile.explosion

	s_Explosion = s_Explosion ~= nil and s_Explosion:Is('ExplosionEntityData') and ExplosionEntityData(s_Explosion) or nil

	if s_Explosion ~= nil and s_Explosion.blastDamage > 0 then
		s_Damage.explosion = { damage = s_Explosion.blastDamage, inner = s_Explosion.innerBlastRadius,
			radius = s_Explosion.blastRadius, least = s_Explosion.shockwaveDamage,
			armors = m_Factors(s_Explosion.materialPair, p_Armors) }
	end

	return s_Damage
end

function VehicleDamage:MeasureStanding()
	local s_Iterator = EntityManager:GetIterator('ServerVehicleEntity')
	local s_Entity = s_Iterator:Next()

	while s_Entity ~= nil do
		local s_Box = SpatialEntity(s_Entity).aabb
		local s_Data = s_Entity.data

		if s_Data ~= nil then
			self.m_SurfaceDistances[tostring(s_Data.instanceGuid):lower()] = ((s_Box.min + s_Box.max) * 0.5).magnitude
		end

		s_Entity = s_Iterator:Next()
	end
end

---What a crash into the usual ground does to each armor, by the speed in metres per second: { [armor] = { factor,
---threshold } }.
local function m_Crash(p_Armors)
	local s_Factors = {}

	for l_Armor in pairs(p_Armors) do
		local s_Damage = ProjectLevel.DamageOf(nil, l_Armor)
		s_Factors[tostring(l_Armor)] = s_Damage and
			{ factor = s_Damage.collisionDamageMultiplier, threshold = s_Damage.collisionDamageThreshold }
	end

	return s_Factors
end

---The weapons of soldiers, those without an attachment of their own first.
local function m_WeaponUnlocks()
	local s_Unlocks = {}

	for _, l_Target in ipairs(GameplayRecords:Unlocks()) do
		local s_Unlock = GameplayEdits:FindUnlock(l_Target)

		if s_Unlock ~= nil then
			table.insert(s_Unlocks, s_Unlock)
		end
	end

	table.sort(s_Unlocks, function(a, b)
		if (a.extra == nil) ~= (b.extra == nil) then
			return a.extra == nil
		end

		return a.name < b.name
	end)

	return s_Unlocks
end

---What a weapon fires with the attachment that belongs to its unlock, such as the smoke grenade of the M320. nil for a
---launcher below a rifle, which has the grenades of the M320.
local function m_FiringOf(p_Unlock)
	local s_Weapon = SoldierWeaponData(SoldierWeaponBlueprint(p_Unlock.weapon).object)
	local s_Firing = s_Weapon.weaponFiring

	for _, l_Entry in ipairs(s_Weapon.weaponModifierData) do
		local s_Attachment = l_Entry.unlockAsset ~= nil and l_Entry.unlockAsset.instanceGuid or nil

		if s_Attachment == p_Unlock.instanceGuid then
			return nil
		elseif s_Attachment ~= nil and p_Unlock.extra ~= nil and s_Attachment == p_Unlock.extra.instanceGuid then
			for _, l_Modifier in ipairs(l_Entry.modifiers) do
				if l_Modifier:Is('WeaponFiringDataModifier') then
					s_Firing = WeaponFiringDataModifier(l_Modifier).weaponFiring or s_Firing
				end
			end
		end
	end

	return s_Firing
end

---{ attackers, vehicles, crash }. An attacker is a projectile with everything that fires it in the same way: count
---projectiles with one shot, and a factor for its explosion. The factor that a gun has for the direct hit does nothing in
---the game. Guns without a name have a number when their vehicle has several.
function VehicleDamage:Read()
	self:MeasureStanding()
	local s_Vehicles = m_Vehicles()
	local s_Answer = { attackers = {}, vehicles = {} }
	local s_Armors = {}

	for _, l_Vehicle in ipairs(s_Vehicles) do
		local s_Armor = m_Armor(l_Vehicle.data)
		s_Armors[s_Armor] = true

		local s_Values = {}
		local s_Target = EbxEdits.Reference(l_Vehicle.data)

		for _, l_Field in ipairs(TOUGHNESS) do
			s_Values[l_Field] = GameplayEdits:CurrentValue(s_Target, l_Field)
		end

		table.insert(s_Answer.vehicles, { name = l_Vehicle.row.name, identifier = l_Vehicle.row.identifier,
			partition = l_Vehicle.row.partition, instance = l_Vehicle.row.instance, data = s_Target, armor = s_Armor,
			values = s_Values, effects = m_Effects(l_Vehicle.row), surface = self.m_SurfaceDistances[s_Target.instance] })
	end

	s_Answer.crash = m_Crash(s_Armors)

	local s_Damages = {}
	local s_Attackers = {}

	-- True when it does damage.
	local function Add(p_Firing, p_Name, p_ExplosionScale)
		local s_Projectile, s_Count = m_ProjectileOf(p_Firing)

		if s_Projectile == nil then
			return
		end

		local s_Reference = EbxEdits.Reference(s_Projectile)
		s_Damages[s_Reference.instance] = s_Damages[s_Reference.instance] or m_Damage(s_Projectile, s_Armors)
		local s_Damage = s_Damages[s_Reference.instance]

		-- Smoke, flares, medic bags and the like.
		if next(s_Damage) == nil then
			return
		end

		local s_Key = table.concat({ s_Reference.instance, s_Count, p_ExplosionScale }, '/')

		if s_Attackers[s_Key] == nil then
			s_Attackers[s_Key] = { id = s_Key, projectile = s_Reference, names = {}, count = s_Count, hit = s_Damage.hit,
				explosion = s_Damage.explosion, explosionScale = p_ExplosionScale }
			table.insert(s_Answer.attackers, s_Attackers[s_Key])
		end

		table.insert(s_Attackers[s_Key].names, p_Name)
		return true
	end

	local s_Seen = {}

	for _, l_Unlock in ipairs(m_WeaponUnlocks()) do
		local s_Firing = m_FiringOf(l_Unlock)
		-- The M9 with a silencer is the M9 here, and each grenade of the M320 is a weapon of its own.
		local s_Key = s_Firing ~= nil and tostring(l_Unlock.weapon.instanceGuid) .. tostring(s_Firing.instanceGuid) or nil

		if s_Key ~= nil and not s_Seen[s_Key] then
			s_Seen[s_Key] = true
			Add(s_Firing, { name = l_Unlock.name:lastSegment():gsub('^U_', ''), identifier = l_Unlock.identifier }, 1.0)
		end
	end

	for _, l_Vehicle in ipairs(s_Vehicles) do
		local s_Name = { name = l_Vehicle.row.name, identifier = l_Vehicle.row.identifier }

		local s_Nameless = {}

		for _, l_Target in ipairs(VehicleRecords:Records(l_Vehicle.row, 'WeaponComponentData') or {}) do
			local s_Weapon = WeaponComponentData(EbxEdits.Find(l_Target))
			local s_Gun = { name = s_Weapon.damageGiverName, vehicle = s_Name }

			if Add(s_Weapon.weaponFiring, s_Gun, s_Weapon.explosionDamageMultiplier) and
				s_Gun.name == '' then
				table.insert(s_Nameless, s_Gun)
			end
		end

		if #s_Nameless > 1 then
			for i, l_Gun in ipairs(s_Nameless) do
				l_Gun.number = i
			end
		end
	end

	return s_Answer
end

VehicleDamage = VehicleDamage()

return VehicleDamage
