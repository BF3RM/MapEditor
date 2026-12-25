---@class VehicleHover
---The way of moving "Hovers", in place of wheels, rotor or wings: the vehicle stands still in the air without a key, flies
---forward and back, turns, rises and sinks, and sinks to the ground when nobody drives.
---
---The game has it for its small drone: a propeller of the kind of a rotor without a RotorConfig. It pushes at the centre of
---weight and in proportion to the weight, so it needs no numbers of the vehicle. A second propeller turns it.
VehicleHover = class 'VehicleHover'

local EbxEdits = require '__shared/EbxEdits'

local KEYS = 'Input/VeniceMavInputConcepts'

-- What the author sets. topSpeed: km/h. climb and sinks: metres a second, sinks is without a driver. ease: seconds until it
-- is almost as fast as the keys say. lean: degrees of the nose at top speed. yawRate: degrees a second.
local DEFAULTS = { topSpeed = 45, climb = 6, ease = 1, lean = 3, yawRate = 70, sinks = 1.3 }
local LIMITS = { topSpeed = { 5, 250 }, climb = { 0.5, 30 }, ease = { 0.2, 4 }, lean = { 0, 30 }, yawRate = { 10, 240 },
	sinks = { 0, 6 } }

-- In the order of the page, with the record and its fields that each one writes.
local FIELDS = { { 'topSpeed', 'engine', 'SPForwardStrength' }, { 'climb', 'engine', 'SPVerticalStrength' },
	{ 'ease', 'damping', 'LinearModifier' }, { 'yawRate', 'turn', 'ForceMagnitudeMultiplier', 'Position.z' },
	{ 'lean', 'engine', 'PitchFromVel' }, { 'sinks', 'config', 'GravityModifier' } }

local GRAVITY = 9.81
-- Up and down it follows faster than forward.
local CLIMB_EASE = 0.7
local TURN_EASE = 0.35
-- The game holds a standing vehicle still when it is pushed less than this, in metres a second squared at 120 steps a second.
local LEAST_PUSH = 2.4

-- The turning engine pushes the vehicle at the side of a long lever. This is its force for each kilogram and for each degree a
-- second squared. The game leaves out a force below 0.01 for each kilogram, and a larger one would move the vehicle to the side.
local TURN_FORCE = 0.0005
-- A vehicle turns a little slower than its weight says. Measured: 0.94 of it, a tank 0.96.
local TURN_LOSS = 0.945
-- The game takes half of the torque.
local TORQUE = 2

local ENGINE = { RpmCurvePoints = { 0, 10000 }, TorqueCurvePoints = { 0, TORQUE }, RpmMin = 0, RpmMax = 10000,
	InternalAccelerationFactor = 0.25, InternalDeaccelerationFactor = 2.4 }

-- The nose and the wings stay level. The game counts an entry with Advanced only when it is there twice.
local LEVEL = {}

for _ = 1, 2 do
	table.insert(LEVEL, { Property = StabilizerProperty.SPPitchAngle, Strength = 10, Advanced = true })
	table.insert(LEVEL, { Property = StabilizerProperty.SPRollAngle, Strength = 10, Advanced = true })
end

-- The propeller takes the third power of the stick.
local EVEN_STICK = {}

for _, l_Stick in ipairs({ 0, 0.1, 0.25, 0.5, 0.75, 1 }) do
	table.insert(EVEN_STICK, { x = l_Stick, y = l_Stick ^ (1 / 3) })
end

function VehicleHover:__init()
	self.DEFAULTS = DEFAULTS

	GameplayEdits:AddOp('hover', function(...) return self:Switch(...) end)
end

---The speed that a push of 1 reaches when the vehicle follows in p_Ease seconds. The game slows it down once in each step.
local function m_Reach(p_Ease)
	local s_Left = math.exp(-1 / (p_Ease * SharedUtils:GetTickrate()))

	return s_Left / (1 - s_Left) / SharedUtils:GetTickrate()
end

---The values of the records for some controls.
---@return table values by the names of VehicleHover:Records
local function m_Values(p_Controls)
	local s_Along, s_Up = p_Controls.ease, p_Controls.ease * CLIMB_EASE
	local s_Falls = p_Controls.sinks / (GRAVITY * m_Reach(s_Up))

	return {
		engine = { SPForwardStrength = p_Controls.topSpeed / 3.6 / m_Reach(s_Along), SPVerticalStrength = p_Controls.climb / m_Reach(s_Up),
			PitchFromVel = p_Controls.lean, GravityMod = 1 - s_Falls },
		turn = { ForceMagnitudeMultiplier = p_Controls.yawRate / m_Reach(TURN_EASE) },
		damping = { LinearModifier = { x = 1 / s_Along, y = 1 / s_Up, z = 1 / s_Along } },
		config = { GravityModifier = s_Falls },
	}
end

---The records that hold the controls { engine, turn, config, damping }, or nil when it does not hover.
function VehicleHover:Records(p_Vehicle)
	local s_Records = {}

	for _, l_Part in ipairs(VehicleParts:Of(p_Vehicle, 'EngineComponentData')) do
		local s_Config = EbxEdits.Typed(EngineComponentData(EbxEdits.Find(l_Part)).config)

		if s_Config:Is('PropellerEngineConfigData') then
			local s_IsHover = s_Config.propellerType == PropellerType.PropellerType_Rotor and s_Config.rotorConfig == nil
			s_Records[s_IsHover and 'engine' or 'turn'] = EbxEdits.Reference(s_Config)
		end
	end

	if s_Records.engine == nil or s_Records.turn == nil then
		return nil
	end

	s_Records.config = VehicleRecords:Records(p_Vehicle, 'VehicleConfigData')[1]
	s_Records.damping = GameplayEdits:CurrentValue(s_Records.config, 'MotionDamping')

	-- The drone of the game has another damping, which these controls do not know.
	return GameplayEdits:CurrentValue(s_Records.damping, 'LinearModifier').z > 0 and s_Records or nil
end

---What the vehicle does now, in the units of the author.
---@return table<string, number> controls
function VehicleHover:Controls(p_Vehicle)
	local s_Records = self:Records(p_Vehicle)

	local function Read(p_Record, p_Field)
		return GameplayEdits:CurrentValue(s_Records[p_Record], p_Field)
	end

	local s_Ease = 1 / Read('damping', 'LinearModifier').z
	local s_Up = m_Reach(s_Ease * CLIMB_EASE)

	return { ease = s_Ease, topSpeed = Read('engine', 'SPForwardStrength') * m_Reach(s_Ease) * 3.6,
		climb = Read('engine', 'SPVerticalStrength') * s_Up, lean = Read('engine', 'PitchFromVel'),
		sinks = Read('config', 'GravityModifier') * GRAVITY * s_Up,
		yawRate = Read('turn', 'ForceMagnitudeMultiplier') * m_Reach(TURN_EASE) }
end

---The speed from standstill with full keys: { seconds, km/h }[].
function VehicleHover.Curve(p_Controls)
	local s_Points = {}

	for i = 0, 25 do
		local s_Share = i / 5
		table.insert(s_Points, { s_Share * p_Controls.ease, p_Controls.topSpeed * (1 - math.exp(-s_Share)) })
	end

	return s_Points
end

---Settings for the page as VehicleDrive:Handling has them.
---@param p_Stock table<string, number> the controls that the author compares with
function VehicleHover:Settings(p_Vehicle, p_Stock)
	local s_Controls = self:Controls(p_Vehicle)
	local s_Records = self:Records(p_Vehicle)
	local s_Settings = {}

	for _, l_Field in ipairs(FIELDS) do
		local s_Id = l_Field[1]
		local s_Record = s_Records[l_Field[2]]
		local s_Min, s_Max = LIMITS[s_Id][1], LIMITS[s_Id][2]

		if s_Id == 'topSpeed' then
			s_Min = math.max(s_Min, LEAST_PUSH * s_Controls.ease * 3.6)
		elseif s_Id == 'ease' then
			s_Max = math.min(s_Max, s_Controls.topSpeed / 3.6 / LEAST_PUSH)
		end

		local s_Targets = {}

		for i = 3, #l_Field do
			table.insert(s_Targets, { partition = s_Record.partition, instance = s_Record.instance, field = l_Field[i] })
		end

		table.insert(s_Settings, { id = s_Id, value = s_Controls[s_Id], stock = p_Stock[s_Id], min = s_Min, max = s_Max,
			targets = s_Targets })
	end

	return s_Settings
end

---How hard it is to turn a vehicle around its upright axis, in kg m2. The game calculates it from the collision model.
local function m_Inertia(p_Entity)
	local s_Body = PhysicsEntity(p_Entity).physicsEntityBase
	s_Body:ApplyTorque(1, Vec3(0, 1000, 0))

	return 1000 / s_Body.angularVelocity.y
end

---The fields that change in the records of the vehicle besides the two new engines, by type.
---@param p_Config table fields of the VehicleConfigData
local function m_Fields(p_Config)
	local s_Gone = { Excluded = true }
	local s_Config = { AeroDynamicPhysics = EbxEdits.NULL_REFERENCE, UseGearbox = false, UseWindResistance = false, Stabilizers = LEVEL,
		VehicleModeChangeEnteringTime = 0, VehicleModeChangeStartingTime = 0.3, VehicleModeChangeLeavingTime = 0,
		['Input.YawDeadzone'] = 0, ['Input.YawInertiaInDuration'] = 0, ['Input.YawInertiaOutDuration'] = 0.2 }

	for l_Field, l_Value in pairs(p_Config) do
		s_Config[l_Field] = l_Value
	end

	return { EngineComponentData = s_Gone, WingComponentData = s_Gone, RotorComponentData = s_Gone, VehicleConfigData = s_Config,
		-- The wheels are its feet. With stiff springs it creeps down a slope.
		WheelConfigData = { ['Spring.Stiffness'] = 0.15 }, ChassisComponentData = { AllowNegativeThrottle = true } }
end

---What m_Fields says for the records of a vehicle, also for parts that are taken away.
---@return table[] changes { target, field, value }
local function m_Changes(p_Vehicle, p_Fields)
	local s_Changes = {}

	for _, l_Record in ipairs(VehicleRecords:Tree(p_Vehicle)) do
		for l_Type, l_Fields in pairs(p_Fields) do
			for l_Field, l_Value in pairs(EbxEdits.IsA(_G[l_Record.type].typeInfo, l_Type) and l_Fields or {}) do
				table.insert(s_Changes, { l_Record, l_Field, l_Value })
			end
		end
	end

	return s_Changes
end

---What the keys do: W and S fly, A and D turn, Space rises, Ctrl sinks and the mouse looks.
---@return table[]|nil changes { target, field, value } of the first seat, string|nil error
local function m_Keys(p_Op, p_Vehicle)
	local _, s_Seats = VehicleSeats:Read(p_Vehicle)
	local s_Seat = s_Seats[1].target
	local s_Component = EbxEdits.Typed(EbxEdits.Find(s_Seat))
	local s_Actions = EntryInputActionEnum
	local s_Swapped = { [s_Actions.EIAYaw] = s_Actions.EIARoll, [s_Actions.EIARoll] = s_Actions.EIAYaw }
	local s_Mappings, s_Curves = {}, {}

	for i = 1, #s_Component.inputMapping.mappings do
		local s_Mapping = EbxEdits.Typed(s_Component.inputMapping.mappings[i])
		local s_Other = s_Swapped[s_Mapping.actionIdentifier]
		local s_Error = nil
		s_Mappings[i] = EbxEdits.Reference(s_Mapping)

		if s_Other ~= nil then
			s_Mappings[i], s_Error = VehicleParts:New(p_Op, p_Vehicle, s_Mapping.typeInfo.name,
				{ ActionIdentifier = s_Other, ConceptIdentifier = s_Mapping.conceptIdentifier })
		end

		if s_Mappings[i] == nil then
			return nil, s_Error
		end
	end

	for i = 1, #s_Component.inputCurves do
		if s_Component.inputCurves[i].affectedInputs[1] ~= s_Actions.EIAYaw then
			table.insert(s_Curves, EbxEdits.Reference(s_Component.inputCurves[i]))
		end
	end

	local s_Curve, s_Error = VehicleParts:New(p_Op, p_Vehicle, 'InputCurveData',
		{ AffectedInputs = { s_Actions.EIAYaw }, InputModifierCurve = EVEN_STICK })
	local s_Mapping = nil

	if s_Curve ~= nil then
		table.insert(s_Curves, s_Curve)
		s_Mapping, s_Error = VehicleParts:New(p_Op, p_Vehicle, 'InputActionMappingsData', { Mappings = s_Mappings })
	end

	if s_Mapping == nil then
		return nil, s_Error
	end

	return { { s_Seat, 'InputConceptDefinition', EbxEdits.Reference(ResourceManager:SearchForDataContainer(KEYS)) },
		{ s_Seat, 'InputMapping', s_Mapping }, { s_Seat, 'InputCurves', s_Curves } }
end

---What Start writes besides the new parts.
---@return table[] changes { target, field }
local function m_Switched(p_Vehicle)
	local s_Changes = m_Changes(p_Vehicle, m_Fields({ MotionDamping = true, CenterOfMassHandlingOffset = true, GravityModifier = true }))
	local _, s_Seats = VehicleSeats:Read(p_Vehicle)

	for _, l_Field in ipairs({ 'InputConceptDefinition', 'InputMapping', 'InputCurves' }) do
		table.insert(s_Changes, { s_Seats[1].target, l_Field })
	end

	return s_Changes
end

local function m_IsPropeller(p_Part)
	local s_Part = EbxEdits.Typed(EbxEdits.Find(p_Part))

	return s_Part:Is('EngineComponentData') and EbxEdits.Typed(EngineComponentData(s_Part).config):Is('PropellerEngineConfigData')
end

---False for a copy that is older than the hovering of its source.
local function m_WasMadeHovering(p_Vehicle)
	local s_Damping = GameplayEdits:StockValue(VehicleRecords:Records(p_Vehicle, 'VehicleConfigData')[1], 'MotionDamping')

	return s_Damping ~= nil and VehicleParts:IsNew(s_Damping)
end

---{ vehicle, isOn }: the op 'hover'. Without isOn the vehicle moves again as the one that it was made from.
---@return table|nil result, string|nil error
function VehicleHover:Switch(p_Op, p_Args)
	local s_Vehicle = p_Args.vehicle
	local s_Blueprint, s_Error = VehicleRecords:Blueprint(s_Vehicle)

	if s_Blueprint == nil then
		return nil, s_Error
	end

	local s_Kind = VehicleHandling.KindOf(s_Blueprint)

	if (s_Kind == 'hover') == p_Args.isOn then
		return {}
	elseif s_Kind == 'fixed' then
		return nil, 'This vehicle stands on the ground and cannot move. Start from one that drives or flies.'
	end

	local s_Source = VehicleParts:SourceOf(s_Vehicle)
	local s_Ok = nil

	if p_Args.isOn == (s_Source ~= nil and self:Records(s_Source) ~= nil) and p_Args.isOn == m_WasMadeHovering(s_Vehicle) then
		s_Ok, s_Error = VehicleParts:TakeBack(p_Op, s_Vehicle, m_Switched(s_Vehicle), m_IsPropeller)
	elseif p_Args.isOn then
		s_Ok, s_Error = self:Start(p_Op, s_Vehicle)
	else
		s_Ok, s_Error = self:Stop(p_Op, s_Vehicle)
	end

	return s_Ok and { copied = p_Op.m_Copied } or nil, s_Error
end

function VehicleHover:Start(p_Op, p_Vehicle)
	local s_Inertia, s_Error = VehicleParts:Probe(p_Vehicle, m_Inertia)

	if s_Inertia == nil then
		return nil, s_Error
	end

	local s_Values = m_Values(DEFAULTS)
	local s_Config = VehicleRecords:Records(p_Vehicle, 'VehicleConfigData')[1]
	local s_Mass = GameplayEdits:CurrentValue(s_Config, 'BodyMass')
	local s_Centre = GameplayEdits:CurrentValue(s_Config, 'CenterOfMass')
	local s_Keys = nil

	local function New(...)
		local s_New, s_NewError = VehicleParts:New(p_Op, p_Vehicle, ...)
		s_Error = s_Error or s_NewError

		return s_New
	end

	local s_Engine = New('PropellerEngineConfigData', ENGINE, s_Values.engine, { PropellerType = PropellerType.PropellerType_Rotor,
		SPDefault = true, BankingStrength = 10, BankingLimit = 10 })
	local s_Turn = New('PropellerEngineConfigData', ENGINE, s_Values.turn, { PropellerType = PropellerType.PropellerType_Regular,
		ForceMagnitudeInputType = ForceMagnitudeInputType.FMITYaw, DirectionVectorIndex = 0, EnginePowerMultiplier = s_Mass * TURN_FORCE,
		Position = { x = 0, y = 0, z = -math.rad(1) * s_Inertia / (s_Mass * TURN_FORCE * TURN_LOSS) } })
	local s_Damping = New('MotionDampingData', s_Values.damping, { Linear = 0.1, Pitch = 0.3, Roll = 0.3, Yaw = 0.1 / TURN_EASE })
	local s_Parts = s_Error == nil and { New('EngineComponentData', { Config = s_Engine }), New('EngineComponentData', { Config = s_Turn }) }

	if s_Error == nil then
		s_Keys, s_Error = m_Keys(p_Op, p_Vehicle)
	end

	if s_Error ~= nil then
		return nil, s_Error
	end

	s_Values.config.MotionDamping = s_Damping
	-- Else the engine pushes above or below the centre of weight, and the nose goes up.
	s_Values.config.CenterOfMassHandlingOffset = { x = -s_Centre.x, y = -s_Centre.y, z = -s_Centre.z }

	local s_Ok = nil
	s_Ok, s_Error = VehicleParts:Rebuild(p_Op, p_Vehicle, m_Changes(p_Vehicle, m_Fields(s_Values.config)))

	if s_Ok then
		s_Ok, s_Error = VehicleParts:Rebuild(p_Op, p_Vehicle, s_Keys)
	end

	for _, l_Part in ipairs(s_Parts) do
		if s_Ok then
			s_Ok, s_Error = VehicleSeats:SetPart(p_Op, p_Vehicle, VehicleRecords:Records(p_Vehicle, 'ChassisComponentData')[1], l_Part)
		end
	end

	return s_Ok, s_Error
end

---Whether a vehicle hovers, and whether the one that it was made from does.
---@param p_Source table|nil nil for a vehicle of the game
---@return table hovers { value, stock, targets }, targets when it is another one than stock
function VehicleHover:Read(p_Vehicle, p_Kind, p_Source)
	local s_Value, s_Stock = p_Kind == 'hover', p_Source ~= nil and self:Records(p_Source) ~= nil

	return { value = s_Value, stock = s_Stock,
		targets = s_Value ~= s_Stock and VehicleParts:Targets(p_Vehicle, m_Switched(p_Vehicle)) or nil }
end

function VehicleHover:Stop(p_Op, p_Vehicle)
	local s_Chassis = VehicleRecords:Records(p_Vehicle, 'ChassisComponentData')[1]

	for _, l_Part in ipairs(VehicleParts:Of(p_Vehicle, 'EngineComponentData')) do
		local s_Ok, s_Error = VehicleSeats:SetPart(p_Op, p_Vehicle, s_Chassis, nil, l_Part)

		if not s_Ok then
			return nil, s_Error
		end
	end

	local s_Changes = m_Switched(p_Vehicle)

	for _, l_Change in ipairs(s_Changes) do
		l_Change[3] = GameplayEdits:StockValue(GameplayEdits:OriginalOf(l_Change[1]), l_Change[2])
	end

	return VehicleParts:Rebuild(p_Op, p_Vehicle, s_Changes)
end

---Sets controls.
---@param p_Wishes table<string, number|false> false for that of p_Stock
---@param p_Stock table<string, number>
---@param p_Turned number|nil the degrees a second that the last test drive reached, to correct the turning
---@return table|nil result, string|nil error
function VehicleHover:Handle(p_Op, p_Vehicle, p_Wishes, p_Stock, p_Turned)
	local s_Controls = self:Controls(p_Vehicle)
	local s_Records = self:Records(p_Vehicle)
	local s_Changes = {}

	if p_Turned ~= nil then
		local s_Lever = GameplayEdits:CurrentValue(s_Records.turn, 'Position.z')
		table.insert(s_Changes, { s_Records.turn, 'Position.z', s_Lever * s_Controls.yawRate / p_Turned })
	elseif p_Wishes.yawRate == false then
		table.insert(s_Changes, { s_Records.turn, 'Position.z', GameplayEdits:StockValue(s_Records.turn, 'Position.z') })
	end

	for l_Id, l_Value in pairs(p_Wishes) do
		s_Controls[l_Id] = MathUtils:Clamp(l_Value or p_Stock[l_Id], LIMITS[l_Id][1], LIMITS[l_Id][2])
	end

	for l_Name, l_Fields in pairs(m_Values(s_Controls)) do
		for l_Field, l_Value in pairs(l_Fields) do
			if not EbxEdits.SameValue(l_Value, GameplayEdits:CurrentValue(s_Records[l_Name], l_Field)) then
				table.insert(s_Changes, { s_Records[l_Name], l_Field, l_Value })
			end
		end
	end

	local s_Ok, s_Error = VehicleParts:Set(p_Op, p_Vehicle, s_Changes)

	return s_Ok and { copied = p_Op.m_Copied } or nil, s_Error
end

VehicleHover = VehicleHover()

return VehicleHover
