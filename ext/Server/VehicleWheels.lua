---@class VehicleWheels
---The wheels of a vehicle in pairs: where they are, and which ones steer and drive.
VehicleWheels = class 'VehicleWheels'

local AssetFactory = require '__shared/Modules/AssetFactory'
local EbxEdits = require '__shared/EbxEdits'

local ROLLS, DRIVES = 0, 1
local FIXED, STEERS = 0, 1

-- In metres. The two wheels of a pair are not at the same place to the centimetre.
local PAIR = 0.2
-- The way from one pair to the next one, in radii of a wheel.
local STEP = 2.4

function VehicleWheels:__init()
	GameplayEdits:AddOp('addWheels', function(...) return self:Add(...) end)
	GameplayEdits:AddOp('removeWheels', function(...) return self:Remove(...) end)
	GameplayEdits:AddOp('setWheels', function(...) return self:Set(...) end)
end

local function m_Config(p_Slot)
	return WheelConfigData(WheelComponentData(EbxEdits.Find(p_Slot.target)).config)
end

---The pairs of wheels from the front to the rear, as lists of slots.
---@return table[] pairs, table[] slots VehicleReceive:Slots
local function m_Pairs(p_Vehicle)
	local s_Slots = VehicleReceive:Slots(p_Vehicle, function(_, p_Component) return p_Component.transform end)
	local s_Wheels = {}

	for _, l_Slot in ipairs(s_Slots) do
		if l_Slot.type == 'WheelComponentData' then
			table.insert(s_Wheels, l_Slot)
		end
	end

	table.sort(s_Wheels, function(p_A, p_B) return p_A.world.trans.z > p_B.world.trans.z end)

	local s_Pairs = {}

	for _, l_Wheel in ipairs(s_Wheels) do
		local s_Last = s_Pairs[#s_Pairs]

		if s_Last ~= nil and s_Last[1].world.trans.z - l_Wheel.world.trans.z < PAIR then
			table.insert(s_Last, l_Wheel)
		else
			table.insert(s_Pairs, { l_Wheel })
		end
	end

	return s_Pairs, s_Slots
end

---@return table[] wheels { wheels = targets, forward, steers, drives, isDrawn } for each pair from the front to the rear
function VehicleWheels:Read(p_Vehicle)
	local s_Read = {}

	for i, l_Pair in ipairs(m_Pairs(p_Vehicle)) do
		local s_Config = m_Config(l_Pair[1])
		s_Read[i] = { wheels = {}, forward = l_Pair[1].world.trans.z,
			steers = s_Config.steeringType == STEERS, drives = s_Config.drivingType == DRIVES, isDrawn = #l_Pair[1].numbers > 0 }

		for _, l_Wheel in ipairs(l_Pair) do
			table.insert(s_Read[i].wheels, l_Wheel.target)
		end
	end

	return s_Read
end

---The pair that the page means. A wheel can have become the vehicle's own copy since the page read it.
---@return table|nil pair, table[]|string slots or the error, table[]|nil pairs
local function m_Find(p_Args)
	local s_Slot, s_Error = VehicleSeats:Find(p_Args.vehicle, (p_Args.wheels or {})[1])

	if s_Slot == nil then
		return nil, s_Error
	end

	local s_Pairs, s_Slots = m_Pairs(p_Args.vehicle)

	for _, l_Pair in ipairs(s_Pairs) do
		for _, l_Wheel in ipairs(l_Pair) do
			if l_Wheel.target.instance == s_Slot.target.instance then
				return l_Pair, s_Slots, s_Pairs
			end
		end
	end

	return nil, 'This part is no wheel.'
end

---Where a wheel is after a move to the front in the space of the vehicle.
local function m_Moved(p_Slots, p_Wheel, p_By)
	local s_World = p_Wheel.world:Clone()
	local s_Above = p_Slots[p_Wheel.parent]
	s_World.trans = s_World.trans + Vec3(0, 0, p_By)

	return AssetFactory.Vec3Table((s_Above ~= nil and s_World * s_Above.world:Inverse() or s_World).trans)
end

---{ vehicle }: two more wheels behind the last ones, which they are copies of.
function VehicleWheels:Add(p_Op, p_Args)
	local s_Pairs, s_Slots = m_Pairs(p_Args.vehicle)
	local s_Last = s_Pairs[#s_Pairs]

	if s_Last == nil then
		return nil, 'This vehicle has no wheels.'
	end

	local s_By = -STEP * m_Config(s_Last[1]).radius
	local s_Added = {}

	for _, l_Wheel in ipairs(s_Last) do
		local s_Copy, s_Error = VehicleSeats:CopyPart(p_Op, p_Args.vehicle, l_Wheel.target, {})

		if s_Copy ~= nil then
			s_Copy, s_Error = VehicleSeats:Hide(p_Op, p_Args.vehicle, s_Copy, s_Copy)
		end

		local s_Ok = nil

		if s_Copy ~= nil then
			s_Ok, s_Error = p_Op:Set(s_Copy, 'Transform.trans', m_Moved(s_Slots, l_Wheel, s_By))
		end

		if s_Ok ~= nil then
			s_Ok, s_Error = VehicleSeats:SetPart(p_Op, p_Args.vehicle, s_Slots[l_Wheel.parent].target, s_Copy)
		end

		if s_Ok == nil then
			return nil, s_Error
		end

		table.insert(s_Added, s_Copy)
	end

	return { wheels = s_Added }
end

---{ vehicle, wheels }: a pair as Read gave it.
function VehicleWheels:Remove(p_Op, p_Args)
	local s_Pair, s_Slots, s_Pairs = m_Find(p_Args)

	if s_Pair == nil then
		return nil, s_Slots
	elseif #s_Pairs == 1 then
		return nil, 'A vehicle needs at least one pair of wheels.'
	end

	for _, l_Wheel in ipairs(s_Pair) do
		local s_Ok, s_Error = VehicleSeats:SetPart(p_Op, p_Args.vehicle, s_Slots[l_Wheel.parent].target, nil, l_Wheel.target)

		if s_Ok == nil then
			return nil, s_Error
		end
	end

	return {}
end

---How the wheels of the front steer, for a pair that never did.
local function m_Steering(p_Op, p_Pairs)
	for _, l_Pair in ipairs(p_Pairs) do
		local s_Config = EbxEdits.Reference(m_Config(l_Pair[1]))
		local s_Curve = p_Op:Get(s_Config, 'SteeringSensitivity')

		if #s_Curve > 0 then
			return { SteeringSensitivity = s_Curve, SteerInertia = p_Op:Get(s_Config, 'SteerInertia') }
		end
	end

	return {}
end

---The wheels of a pair by the record that says how they steer and drive. In some vehicles each side has its own.
---@return table<string, table[]>
local function m_ByConfig(p_Pair)
	local s_Wheels = {}

	for _, l_Wheel in ipairs(p_Pair) do
		local s_Instance = EbxEdits.Reference(m_Config(l_Wheel)).instance
		s_Wheels[s_Instance] = s_Wheels[s_Instance] or {}
		table.insert(s_Wheels[s_Instance], l_Wheel)
	end

	return s_Wheels
end

---{ vehicle, wheels, steers, drives, forward }: forward is in metres in the space of the vehicle.
function VehicleWheels:Set(p_Op, p_Args)
	local s_Pair, s_Slots, s_Pairs = m_Find(p_Args)

	if s_Pair == nil then
		return nil, s_Slots
	end

	local s_Changes = {}
	local s_At = s_Pair[1].world.trans.z

	for _, l_Wheel in ipairs(p_Args.forward ~= nil and s_Pair or {}) do
		table.insert(s_Changes, { l_Wheel.target, 'Transform.trans', m_Moved(s_Slots, l_Wheel, p_Args.forward - s_At) })
	end

	local s_Values = {}

	if p_Args.drives ~= nil then
		s_Values.DrivingType = p_Args.drives and DRIVES or ROLLS
	end

	if p_Args.steers ~= nil then
		local s_Rear = s_Pairs[#s_Pairs][1].world.trans.z
		s_Values.SteeringType = p_Args.steers and STEERS or FIXED

		if p_Args.steers and m_Config(s_Pair[1]).steeringSensitivity[1] == nil then
			for l_Field, l_Value in pairs(m_Steering(p_Op, s_Pairs)) do
				s_Values[l_Field] = l_Value
			end
		end

		-- Behind the middle they turn the other way, or the vehicle would only move to the side.
		s_Values.HasSteeringInverted = p_Args.steers and s_At < (s_Pairs[1][1].world.trans.z + s_Rear) / 2
	end

	for _, l_Wheels in pairs(next(s_Values) ~= nil and m_ByConfig(s_Pair) or {}) do
		local s_Config, s_Error = self:OwnConfig(p_Op, p_Args.vehicle, s_Pairs, s_Pair, l_Wheels)

		if s_Config == nil then
			return nil, s_Error
		end

		for l_Field, l_Value in pairs(s_Values) do
			table.insert(s_Changes, { s_Config, l_Field, l_Value })
		end
	end

	local s_Ok, s_Error = VehicleParts:Set(p_Op, p_Args.vehicle, s_Changes)

	return s_Ok and { copied = p_Op.m_Copied } or nil, s_Error
end

---The record that says how some wheels of a pair steer and drive, without the other pairs that use the same one in the game.
---@param p_Wheels table[] the wheels of p_Pair that use it
---@return table|nil target, string|nil error
function VehicleWheels:OwnConfig(p_Op, p_Vehicle, p_Pairs, p_Pair, p_Wheels)
	local s_Config = EbxEdits.Reference(m_Config(p_Wheels[1]))
	local s_IsShared = false

	for _, l_Pair in ipairs(p_Pairs) do
		s_IsShared = s_IsShared or l_Pair ~= p_Pair and m_ByConfig(l_Pair)[s_Config.instance] ~= nil
	end

	if not s_IsShared then
		return p_Op:Own(p_Vehicle, s_Config)
	end

	local s_Copy, s_Error = VehicleSeats:CopyRecord(p_Op, p_Vehicle, s_Config)
	local s_Changes = {}

	for _, l_Wheel in ipairs(s_Copy ~= nil and p_Wheels or {}) do
		table.insert(s_Changes, { l_Wheel.target, 'Config', s_Copy })
	end

	local s_Ok = s_Copy

	if s_Ok ~= nil then
		s_Ok, s_Error = VehicleParts:Set(p_Op, p_Vehicle, s_Changes)
	end

	return s_Ok and s_Copy or nil, s_Error
end

VehicleWheels = VehicleWheels()

return VehicleWheels
