---@class VehicleSwim
---Lets a vehicle on wheels or tracks swim as the armoured personnel carriers of the game do: a hull of the size of the
---vehicle floats, and a water jet pushes it.
VehicleSwim = class 'VehicleSwim'

local EbxEdits = require '__shared/EbxEdits'

local KINDS = { wheels = true, tracks = true }

-- The size of the hull in cubic metres for each 1000 kg that it carries. With less a light vehicle lies so deep that its nose
-- goes up, and then it hardly moves.
local LIFT = 2.3
local HULL = { Density = 0.5, FilledDensity = 1.2, SubSurfaceSplits = 10, FrontCurveDegree = 3, SideCurveDegree = 2,
	NonEngineSteer = 3.5, WaterDampeningMod = 2, SupportSizeMod = 1, AngularDampening = 0.01, FrontRatio = 0.6 }
-- The water slows every square metre of the hull. The LAV-25 has this weight on each one, in kilograms.
local LOAD = 270

-- Metres a second squared from standstill.
local PUSH = 2.8
local TORQUE = 1000
local JET = { RpmCurvePoints = { 0, 2500, 5000 }, TorqueCurvePoints = { 0, 350, TORQUE }, RpmMin = 0, RpmMax = 5000,
	InternalAccelerationFactor = 0.8, InternalDeaccelerationFactor = 0.6, PowerFadeOutRange = { x = 1000, y = 1500 },
	ForceMagnitudeMultiplier = 1, AngleInputYMultiplier = -11, MaxVelocity = 32, DirectionVectorIndex = 2, IsWaterJetEngine = true,
	IsTurnable = true }

-- What water does to a vehicle that cannot swim.
local DROWNS = { WaterDamage = 30, WaterDamageOffset = 0.28, BelowWaterDamageDelay = 2 }

function VehicleSwim:__init()
	GameplayEdits:AddOp('swim', function(...) return self:Switch(...) end)
end

local function m_IsThere(p_Reference)
	return p_Reference ~= nil and not EbxEdits.IsNullReference(p_Reference)
end

---Whether a vehicle swims, and whether the one that it was made from does.
---@param p_Source table|nil nil for a vehicle of the game
---@return table|nil swims { value, stock, targets }, targets when it is another one than stock, nil for one that does not drive on land
function VehicleSwim:Read(p_Vehicle, p_Kind, p_Source)
	if not KINDS[p_Kind] then
		return nil
	end

	local s_Config = VehicleRecords:Records(p_Vehicle, 'VehicleConfigData')[1]
	local s_Stock = GameplayEdits:StockValue(GameplayEdits:OriginalOf(s_Config), 'FloatPhysics')

	if p_Source ~= nil then
		s_Stock = GameplayEdits:CurrentValue(VehicleRecords:Records(p_Source, 'VehicleConfigData')[1], 'FloatPhysics')
	end

	local s_Swims = { value = m_IsThere(GameplayEdits:CurrentValue(s_Config, 'FloatPhysics')), stock = m_IsThere(s_Stock) }

	if s_Swims.value ~= s_Swims.stock then
		local s_Changes = { { s_Config, 'FloatPhysics' } }
		local s_Body = VehicleRecords:Records(p_Vehicle, 'VehicleEntityData')[1]

		for l_Field in pairs(DROWNS) do
			table.insert(s_Changes, { s_Body, l_Field })
		end

		s_Swims.targets = VehicleParts:Targets(p_Vehicle, s_Changes)
	end

	return s_Swims
end

local function m_IsJet(p_Part)
	local s_Part = EbxEdits.Typed(EbxEdits.Find(p_Part))

	if not s_Part:Is('EngineComponentData') then
		return false
	end

	local s_Config = EbxEdits.Typed(EngineComponentData(s_Part).config)

	return s_Config:Is('JetEngineConfigData') and s_Config.isWaterJetEngine
end

---{ vehicle, isOn }: the op 'swim'.
---@return table|nil result, string|nil error
function VehicleSwim:Switch(p_Op, p_Args)
	local s_Vehicle = p_Args.vehicle
	local s_Blueprint, s_Error = VehicleRecords:Blueprint(s_Vehicle)

	if s_Blueprint == nil then
		return nil, s_Error
	end

	local s_Swims = self:Read(s_Vehicle, VehicleHandling.KindOf(s_Blueprint), VehicleParts:SourceOf(s_Vehicle))

	if s_Swims == nil then
		return nil, 'Only vehicles on wheels or tracks can swim.'
	elseif s_Swims.value == p_Args.isOn then
		return {}
	end

	local s_Config = VehicleRecords:Records(s_Vehicle, 'VehicleConfigData')[1]
	local s_Body = VehicleRecords:Records(s_Vehicle, 'VehicleEntityData')[1]
	local s_Changes = {}

	for l_Field, l_Value in pairs(DROWNS) do
		table.insert(s_Changes, { s_Body, l_Field, l_Value })
	end

	-- False for a copy that is older than the swimming of its source.
	local s_WasMadeSo = m_IsThere(GameplayEdits:StockValue(s_Config, 'FloatPhysics')) == p_Args.isOn

	if s_WasMadeSo and s_Swims.stock == p_Args.isOn then
		table.insert(s_Changes, { s_Config, 'FloatPhysics' })
		local s_Back, s_BackError = VehicleParts:TakeBack(p_Op, s_Vehicle, s_Changes, m_IsJet)

		return s_Back and { copied = p_Op.m_Copied } or nil, s_BackError
	end

	if p_Args.isOn then
		local s_Ok, s_AddError = self:Add(p_Op, s_Vehicle, s_Config)

		if not s_Ok then
			return nil, s_AddError
		end

		s_Changes = { { s_Body, 'WaterDamage', 0 } }
	else
		table.insert(s_Changes, { s_Config, 'FloatPhysics', EbxEdits.NULL_REFERENCE })

		-- Also a jet that is off while the vehicle hovers.
		for _, l_Jet in ipairs(VehicleRecords:Records(s_Vehicle, 'EngineComponentData')) do
			-- Without its hull it sinks, so a jet of the game can stay.
			if m_IsJet(l_Jet) and VehicleParts:IsNew(l_Jet) then
				local s_Gone, s_GoneError = VehicleSeats:SetPart(p_Op, s_Vehicle,
					VehicleRecords:Records(s_Vehicle, 'ChassisComponentData')[1], nil, l_Jet)

				if not s_Gone then
					return nil, s_GoneError
				end
			end
		end

		-- Back to what the game has.
		for _, l_Change in ipairs(s_Swims.stock and {} or s_Changes) do
			l_Change[3] = GameplayEdits:StockValue(GameplayEdits:OriginalOf(l_Change[1]), l_Change[2])
		end
	end

	local s_Ok = nil
	s_Ok, s_Error = VehicleParts:Rebuild(p_Op, s_Vehicle, s_Changes)

	return s_Ok and { copied = p_Op.m_Copied } or nil, s_Error
end

---How deep and high the vehicle is, from its collision model.
local function m_Box(p_Entity)
	local s_Box = SpatialEntity(p_Entity).aabb

	return { bottom = s_Box.min.y, width = s_Box.max.x - s_Box.min.x, height = s_Box.max.y - s_Box.min.y,
		length = s_Box.max.z - s_Box.min.z }
end

---Builds the hull and the water jet into a vehicle that has none.
---@return boolean|nil ok, string|nil error
function VehicleSwim:Add(p_Op, p_Vehicle, p_Config)
	local s_Box, s_Error = VehicleParts:Probe(p_Vehicle, m_Box)

	if s_Box == nil then
		return nil, s_Error
	end

	local s_Gearbox = VehicleRecords:Records(p_Vehicle, 'GearboxConfigData')[1]
	local s_Mass = GameplayEdits:CurrentValue(p_Config, 'BodyMass')
	local s_Centre = GameplayEdits:CurrentValue(p_Config, 'CenterOfMass')
	local s_Depth = MathUtils:Clamp(s_Box.height * 0.6, 0.5, 1.5)
	local s_Weight = s_Mass / 1000 * GameplayEdits:CurrentValue(p_Config, 'GravityModifier')
	-- So that a light vehicle is as fast on water as a heavy one. Up and down it needs all of it, or it dives too deep to rise.
	local s_Area = s_Box.width * s_Box.length
	local s_Heavy = s_Mass / (s_Area * LOAD)
	local s_Gear = GameplayEdits:CurrentValue(s_Gearbox, 'ForwardGearRatios')[1] *
		GameplayEdits:CurrentValue(s_Gearbox, 'TransmissionEfficiency')

	local s_Hull, s_Jet, s_Part = nil, nil, nil
	s_Hull, s_Error = VehicleParts:New(p_Op, p_Vehicle, 'BoatFloatPhysicsData', HULL, { Depth = s_Depth,
		Width = s_Box.width, Length = s_Box.length,
		Offset = { x = 0, y = s_Box.bottom, z = 0 }, WaterResistanceAxisMod = { x = s_Heavy, y = 1, z = s_Heavy },
		WaterFrictionAxisMod = { x = 8 * s_Heavy, y = 1, z = 0.25 * s_Heavy },
		LiftModifier = LIFT * s_Weight / (s_Area * s_Depth) })

	if s_Hull ~= nil then
		s_Jet, s_Error = VehicleParts:New(p_Op, p_Vehicle, 'JetEngineConfigData', JET, {
			EnginePowerMultiplier = PUSH * s_Mass / (TORQUE * s_Gear),
			-- It pushes only below the water.
			Position = { x = 0, y = s_Box.bottom + s_Depth * 0.2 - s_Centre.y, z = s_Box.length * -0.36 } })
	end

	if s_Jet ~= nil then
		s_Part, s_Error = VehicleParts:New(p_Op, p_Vehicle, 'EngineComponentData', { Config = s_Jet })
	end

	if s_Part == nil then
		return nil, s_Error
	end

	local s_Ok = nil
	s_Ok, s_Error = VehicleParts:Rebuild(p_Op, p_Vehicle, { { p_Config, 'FloatPhysics', s_Hull } })

	if not s_Ok then
		return nil, s_Error
	end

	return VehicleSeats:SetPart(p_Op, p_Vehicle, VehicleRecords:Records(p_Vehicle, 'ChassisComponentData')[1], s_Part)
end

VehicleSwim = VehicleSwim()

return VehicleSwim
