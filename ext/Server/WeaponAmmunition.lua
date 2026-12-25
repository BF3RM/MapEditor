---@class WeaponAmmunition
---Rounds for weapons and the guns of vehicles: new ones, which one a weapon fires, and the meshes a round can have.
---
---A round is a projectile data record. Grenades and missiles also have a ProjectileBlueprint whose object it is. A shot
---names both, and the game creates the blueprint when there is one. So the two references always change together.
WeaponAmmunition = class 'WeaponAmmunition'

local EbxEdits = require '__shared/EbxEdits'
local ProjectLevel = require '__shared/ProjectLevel'

local ROUND_TYPES = { BulletEntityData = true, GrenadeEntityData = true, MissileEntityData = true }

-- The stock round a new one of each type is a copy of, what the copy starts with, and what the shot of a weapon that
-- gets it starts with.
local TEMPLATES = {
	bullet = {
		name = '5.45 mm cartridge',
		source = { partition = '8215fe4d-0a2e-464a-b5f7-b4935f2a74a4', instance = '3b596dd4-b4ac-43c0-8822-8c816b03ea14' },
		values = {
			StartDamage = 30,
			EndDamage = 15,
			DamageFalloffStartDistance = 10,
			DamageFalloffEndDistance = 50,
			Gravity = -9.81,
			TimeToLive = 2,
		},
		shot = {},
	},
	grenade = {
		name = 'M67 grenade',
		source = { partition = 'cf031a0b-2492-11e0-85b7-f234a394297f', instance = 'f39ed0c9-6a18-c1ae-1363-7f14b4a0f95a' },
		values = {},
		shot = { InitialSpeed = { x = 0, y = 3, z = 18 }, NumberOfBulletsPerShell = 1 },
	},
	-- Without engine, guidance, warnings, effects and explosions. It has the material of a shotgun pellet. That of a rocket
	-- breaks walls with any damage and multiplies the damage to soldiers. That of a bullet goes through soldiers, and a
	-- missile can then hit the same soldier twice.
	missile = {
		name = 'RPG-7 rocket',
		source = { partition = '6c857fd9-6fb3-11de-b35e-864cf572e1c4', instance = '3dcc3fa8-3148-3773-e2a6-4f2e2afe5319' },
		values = {
			Damage = 50,
			ImpactImpulse = 100,
			MaterialPair = { partition = 'b50615c2-4743-4919-9a40-a738150debe9', instance = '522396a0-1b85-4336-8c5d-f04fc139c547' },
			Gravity = -9.81,
			ApplyGravityWhenGuided = true,
			TimeToLive = 10,
			DetonateOnTimeout = false,
			MaxSpeed = 500,
			Drag = 0,
			EngineStrength = 0,
			EngineTimeToIgnition = 0,
			['UnguidedData.UseStaticPosition'] = false,
			['UnguidedData.UseTargetPosition'] = false,
			['NearTargetDetonation.DetonateNearTarget'] = false,
			WarnTarget = WarnTarget.wtWarnNone,
			WarnOnPointingMissile = false,
			LockingController = EbxEdits.NULL_REFERENCE,
			EngineEffect = EbxEdits.NULL_REFERENCE,
			TrailEffect = EbxEdits.NULL_REFERENCE,
			FlyBySound = EbxEdits.NULL_REFERENCE,
			Explosion = EbxEdits.NULL_REFERENCE,
			DudExplosion = EbxEdits.NULL_REFERENCE,
		},
		shot = { InitialSpeed = { x = 0, y = 2, z = 22 }, NumberOfBulletsPerShell = 1 },
	},
}

function WeaponAmmunition:__init()
	GameplayEdits:AddOp('createAmmunition', function(...) return self:Create(...) end)
	GameplayEdits:AddOp('assignAmmunition', function(...) return self:Assign(...) end)
	GameplayEdits:AddOp('startAmmunition', function(...) return self:SetStart(...) end)
	GameplayEdits:AddOp('ammunitionChoices', function() return self:Choices() end, true)
end

---The blueprint and data references of a round named by either, or nil and why.
local function m_Round(p_Target)
	local s_Root = type(p_Target) == 'table' and EbxEdits.Find(p_Target) or nil

	if s_Root == nil then
		return nil, 'This ammunition is not loaded in the level.'
	end

	local s_Blueprint = s_Root:Is('ProjectileBlueprint') and ProjectileBlueprint(s_Root) or nil
	local s_Data = s_Blueprint and s_Blueprint.object or s_Root

	if not ROUND_TYPES[s_Data.typeInfo.name] then
		return nil, 'A weapon cannot fire a ' .. s_Data.typeInfo.name .. ' as ammunition.'
	end

	return { blueprint = s_Blueprint and EbxEdits.Reference(s_Blueprint) or EbxEdits.NULL_REFERENCE, data = EbxEdits.Reference(s_Data) }
end

---Writes p_Values, a map of field to value, into a record.
local function m_SetAll(p_Op, p_Target, p_Prefix, p_Values)
	for l_Field, l_Value in pairs(p_Values) do
		local s_Change, s_Error = p_Op:Set(p_Target, p_Prefix .. l_Field, l_Value)

		if s_Error ~= nil then
			return nil, s_Error
		end
	end

	return true
end

---{ weapon = its unlock or vehicle = its blueprint, shot = its FiringFunctionData, round = a blueprint or data record }
function WeaponAmmunition:Assign(p_Op, p_Args)
	local s_Round, s_RoundError = m_Round(p_Args.round)

	if s_Round == nil then
		return nil, s_RoundError
	end

	local s_Shot, s_ShotError = p_Op:Own(p_Args.vehicle or p_Args.weapon, p_Args.shot)

	if s_Shot == nil then
		return nil, s_ShotError
	end

	local s_Done, s_Error = m_SetAll(p_Op, s_Shot, 'Shot.', { Projectile = s_Round.blueprint, ProjectileData = s_Round.data })

	return s_Done and { shot = s_Shot }, s_Error
end

---Where the visible round starts: at the joint Wep_Mag of the weapon, or where the shot starts.
---{ weapon = its unlock, shot = its FiringFunctionData, atJoint }
function WeaponAmmunition:SetStart(p_Op, p_Args)
	local s_Shot, s_ShotError = p_Op:Own(p_Args.weapon, p_Args.shot)

	if s_Shot == nil then
		return nil, s_ShotError
	end

	-- getProjectileInfo reads the joint only for a shot from the camera, which guns do not have.
	local s_Values = p_Args.atJoint and { SpawnVisualAtWeaponBone = true, ForceSpawnToCamera = true }
		or { SpawnVisualAtWeaponBone = false }
	local s_Done, s_Error = m_SetAll(p_Op, s_Shot, 'Shot.', s_Values)

	return s_Done and { shot = s_Shot }, s_Error
end

---The round of a FiringFunctionData, or nil and why.
local function m_RoundOfShot(p_Op, p_Shot)
	local s_Blueprint = p_Op:Get(p_Shot, 'Shot.Projectile')

	if s_Blueprint ~= nil and not EbxEdits.IsNullReference(s_Blueprint) then
		return m_Round(s_Blueprint)
	end

	return m_Round(p_Op:Get(p_Shot, 'Shot.ProjectileData'))
end

---{ name, type = 'bullet', 'grenade', 'missile', or 'copy' of what the shot fires, weapon = its unlock
---or vehicle = its blueprint, shot = its FiringFunctionData }. The weapon or the gun then fires it.
function WeaponAmmunition:Create(p_Op, p_Args)
	if type(p_Args.name) ~= 'string' or p_Args.name == '' then
		return nil, 'Give the ammunition a name.'
	end

	local s_Template = TEMPLATES[p_Args.type]
	local s_Source, s_SourceError

	if s_Template ~= nil then
		s_Source = m_Round(s_Template.source)
		s_SourceError = 'The ' .. s_Template.name .. ' it starts from is not in this level. Copy a round of this level instead.'
	else
		s_Source, s_SourceError = m_RoundOfShot(p_Op, p_Args.shot)
	end

	if s_Source == nil then
		return nil, s_SourceError
	end

	local s_Round, s_CopyError = p_Op:Copy(s_Source.blueprint ~= EbxEdits.NULL_REFERENCE and s_Source.blueprint or s_Source.data, p_Args.name)

	if s_Round == nil then
		return nil, s_CopyError
	end

	-- Two rounds must not share an explosion that the author changed.
	local s_Data = s_Round.object or s_Round
	local s_Explosion = p_Op:Get(s_Data, 'Explosion')
	local s_Entry = s_Explosion ~= nil and GameplayEdits:EntryOf(s_Explosion.instance) or nil

	if s_Entry ~= nil or s_Explosion ~= nil and #GameplayEdits:ChangesOf(s_Explosion.instance) > 0 then
		local s_Own, s_OwnError = p_Op:Copy(s_Explosion, nil, s_Entry and s_Entry.owner)

		if s_Own == nil then
			return nil, s_OwnError
		end

		local s_Change, s_SetError = p_Op:Set(s_Data, 'Explosion', s_Own, { redirect = true })

		if s_Change == nil then
			return nil, s_SetError
		end
	end

	if s_Template ~= nil then
		local s_Done, s_Error = m_SetAll(p_Op, s_Round.object or s_Round, '', s_Template.values)

		if not s_Done then
			return nil, s_Error
		end
	end

	local s_Assigned, s_AssignError = self:Assign(p_Op, {
		weapon = p_Args.weapon,
		vehicle = p_Args.vehicle,
		shot = p_Args.shot,
		round = s_Round,
	})

	if s_Assigned == nil then
		return nil, s_AssignError
	end

	if s_Template ~= nil then
		local s_Done, s_ShotError = m_SetAll(p_Op, s_Assigned.shot, 'Shot.', s_Template.shot)

		if not s_Done then
			return nil, s_ShotError
		end
	end

	return { round = s_Round, shot = s_Assigned.shot }
end

---The explosions of the loaded rounds, and what a hit of each round on the body of a soldier does, by projectile data. An
---explosion has no name, so it gets that of its first round.
local function m_ExplosionsAndHits()
	local s_Explosions = {}
	local s_Seen = {}
	local s_Hits = {}

	for _, l_Row in ipairs(GameplayCatalog:List('ammo').rows) do
		local s_Round = m_Round(l_Row)
		local s_Data = s_Round and EbxEdits.Find(s_Round.data)
		local s_Explosion = s_Data and EbxEdits.Typed(s_Data).explosion

		if s_Explosion ~= nil and not s_Seen[tostring(s_Explosion.instanceGuid)] then
			s_Seen[tostring(s_Explosion.instanceGuid)] = true
			local s_Entry = EbxEdits.Reference(s_Explosion)
			s_Entry.name = l_Row.name
			table.insert(s_Explosions, s_Entry)
		end

		if s_Data ~= nil then
			s_Hits[s_Round.data.instance] = ProjectLevel.BodyHit(s_Data)
		end
	end

	return s_Explosions, s_Hits
end

---What the interface offers for a round, and the numbers it calculates with.
function WeaponAmmunition:Choices()
	local s_Explosions, s_Hits = m_ExplosionsAndHits()
	-- ProjectileEntityRenderer draws rigid meshes only.
	local s_Choices = {
		models = InstanceParser.m_RigidMeshes,
		explosions = s_Explosions,
		bodyHits = s_Hits,
		tickRate = SharedUtils:GetTickrate()
	}

	for _, l_List in ipairs({ s_Choices.models, s_Choices.explosions }) do
		table.sort(l_List, function(a, b) return a.name < b.name end)
	end

	return s_Choices
end

WeaponAmmunition = WeaponAmmunition()

return WeaponAmmunition
