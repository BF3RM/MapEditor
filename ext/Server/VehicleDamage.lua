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

---{ attackers, vehicles, crash }. An attacker is a projectile with everything that fires it in the same way: count
---projectiles with one shot, and a factor for each of its two damages. Guns without a name have a number when their
---vehicle has several.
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
			values = s_Values, surface = self.m_SurfaceDistances[s_Target.instance] })
	end

	s_Answer.crash = m_Crash(s_Armors)

	local s_Damages = {}
	local s_Attackers = {}

	-- True when it does damage.
	local function Add(p_Firing, p_Name, p_HitScale, p_ExplosionScale)
		local s_Projectile, s_Count = m_ProjectileOf(p_Firing)

		if s_Projectile == nil then
			return
		end

		-- The factor of a gun does not count for the direct hit of a bullet, only for rockets and missiles.
		if s_Projectile:Is('BulletEntityData') then
			p_HitScale = 1.0
		end

		local s_Reference = EbxEdits.Reference(s_Projectile)
		s_Damages[s_Reference.instance] = s_Damages[s_Reference.instance] or m_Damage(s_Projectile, s_Armors)
		local s_Damage = s_Damages[s_Reference.instance]

		-- Smoke, flares, medic bags and the like.
		if next(s_Damage) == nil then
			return
		end

		local s_Key = table.concat({ s_Reference.instance, s_Count, p_HitScale, p_ExplosionScale }, '/')

		if s_Attackers[s_Key] == nil then
			s_Attackers[s_Key] = { id = s_Key, projectile = s_Reference, names = {}, count = s_Count, hit = s_Damage.hit,
				explosion = s_Damage.explosion, hitScale = p_HitScale, explosionScale = p_ExplosionScale }
			table.insert(s_Answer.attackers, s_Attackers[s_Key])
		end

		table.insert(s_Attackers[s_Key].names, p_Name)
		return true
	end

	local s_Seen = {}

	for _, l_Target in ipairs(WeaponRecords:Unlocks()) do
		local s_Unlock = GameplayEdits:FindUnlock(l_Target)
		local s_Blueprint = s_Unlock ~= nil and s_Unlock.weapon or nil
		local s_Guid = s_Blueprint ~= nil and tostring(s_Blueprint.instanceGuid) or nil

		if s_Guid ~= nil and not s_Seen[s_Guid] then
			s_Seen[s_Guid] = true
			Add(SoldierWeaponData(SoldierWeaponBlueprint(s_Blueprint).object).weaponFiring,
				{ name = s_Unlock.name:lastSegment():gsub('^U_', ''), identifier = s_Unlock.identifier }, 1.0, 1.0)
		end
	end

	for _, l_Vehicle in ipairs(s_Vehicles) do
		local s_Name = { name = l_Vehicle.row.name, identifier = l_Vehicle.row.identifier }

		local s_Nameless = {}

		for _, l_Target in ipairs(VehicleRecords:Records(l_Vehicle.row, 'WeaponComponentData') or {}) do
			local s_Weapon = WeaponComponentData(EbxEdits.Find(l_Target))
			local s_Gun = { name = s_Weapon.damageGiverName, vehicle = s_Name }

			if Add(s_Weapon.weaponFiring, s_Gun, s_Weapon.damageMultiplier, s_Weapon.explosionDamageMultiplier) and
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
