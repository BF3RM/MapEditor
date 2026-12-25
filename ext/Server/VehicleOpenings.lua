---@class VehicleOpenings
---Parts of a vehicle that a player opens with a key, such as a door, a hatch or a ramp.
---
---A hinge goes between the part and what carries it. It is at the place of the part and turns around an axis of the vehicle
---while a player holds a key. That is the player whose seat turns what carries the part, so the driver for a part of the body,
---or a passenger, for whom the hinge goes beside his seat. Key, axis, angle and speed are values of the hinge's body.
VehicleOpenings = class 'VehicleOpenings'

local EbxEdits = require '__shared/EbxEdits'

local HINGE = 'ChildComponentData'
-- What turns a gun and the steering wheel.
local STEERS = { [EntryInputActionEnum.EIAPitch] = true, [EntryInputActionEnum.EIARoll] = true, [EntryInputActionEnum.EIAYaw] = true }

-- What carried the part of a hinge before it opened.
local NOTE = 'opening'

-- Like a ramp at the back: by 90 degrees in one second while the player holds R, and back after it.
local OPENS = { RotationInput = EntryInputActionEnum.EIAReload, RotationAxis = 0, AngularConstraintMin = -90, AngularConstraintMax = 0,
	UseAngularConstraint = true, UseLinearInput = true, Mass = 100, Inertia = 100, ForceModifier = 78500, ResetForceModifier = -78500,
	ResetForceInputThreshold = 0.1, UseAngularMomentumThreshold = true, AngularMomentumThreshold = 157, AngularMomentumMultiplier = 1,
	WorldSpaceLockEfficiency = 0 }

function VehicleOpenings:__init()
	GameplayEdits:AddOp('addOpening', function(...) return self:Add(...) end)
	GameplayEdits:AddOp('removeOpening', function(...) return self:Remove(...) end)
	GameplayEdits:AddOp('moveOpening', function(...) return self:Move(...) end)
end

local function m_Value(p_Vec3)
	return { x = p_Vec3.x, y = p_Vec3.y, z = p_Vec3.z }
end

---Where something is as seen from what carries it.
---@param p_World LinearTransform
---@param p_Above LinearTransform
local function m_Local(p_World, p_Above)
	local s_Transform = p_World * p_Above:Inverse()

	return { left = m_Value(s_Transform.left), up = m_Value(s_Transform.up), forward = m_Value(s_Transform.forward),
		trans = m_Value(s_Transform.trans) }
end

local function m_SlotOf(p_Slots, p_Target)
	for _, l_Slot in ipairs(p_Slots) do
		if p_Target ~= nil and l_Slot.target.instance == p_Target.instance:lower() then
			return l_Slot
		end
	end

	return nil
end

---What carries the hinge when the player in this seat opens the part, or nil without a seat.
local function m_HolderOf(p_Slots, p_Seat)
	local s_Seat = m_SlotOf(p_Slots, p_Seat)

	return s_Seat ~= nil and p_Slots[s_Seat.parent] or nil
end

---What carried the part before it opened, or the body when that is gone.
local function m_Before(p_Slots, p_Hinge)
	return m_SlotOf(p_Slots, GameplayEdits:NoteValue(p_Hinge.target, NOTE)) or p_Slots[1]
end

---Takes a part from what carries it and puts it at the same place on something else.
---@param p_From table a slot
---@param p_To table a slot
local function m_Carry(p_Op, p_Vehicle, p_Slot, p_From, p_To)
	local s_Ok, s_Error = VehicleSeats:SetPart(p_Op, p_Vehicle, p_From.target, nil, p_Slot.target)

	if s_Ok then
		s_Ok, s_Error = p_Op:Set(p_Slot.target, 'Transform', m_Local(p_Slot.world, p_To.world))
	end

	if s_Ok then
		s_Ok, s_Error = VehicleSeats:SetPart(p_Op, p_Vehicle, p_To.target, p_Slot.target)
	end

	if s_Ok then
		s_Ok, s_Error = VehicleMotions:Fit(p_Op, p_Vehicle)
	end

	return s_Ok, s_Error
end

---Whether a part of the vehicle only carries another one that opens with a key. Guns and steering
---wheels can have the same parts.
---@param p_Slot table of VehicleReceive:Slots
function VehicleOpenings:IsHinge(p_Slot)
	local s_Hinge = p_Slot.type == HINGE and ChildComponentData(EbxEdits.Find(p_Slot.target)) or nil

	-- A part that jumps back has its picture in a part of its own, such as a barrel that turns while the gun shoots.
	if s_Hinge == nil or #p_Slot.numbers > 0 or #s_Hinge.healthStates > 0 or #s_Hinge.components ~= 1 or
		s_Hinge.components[1].typeInfo.name ~= 'PartComponentData' or s_Hinge.movingBody == nil or
		not s_Hinge.movingBody:Is('ChildRotationBodyData') then
		return false
	end

	return not STEERS[ChildRotationBodyData(s_Hinge.movingBody).rotationInput]
end

---{ vehicle, part, seat?, axis? }: a player opens the part with R. seat is that of a passenger who does it. axis is 1 for a part
---that opens like a door, not like a ramp.
---@return table|nil result { part, hinge, body }, string|nil error
function VehicleOpenings:Add(p_Op, p_Args)
	local s_Vehicle = p_Args.vehicle
	local s_Slot, s_Slots = VehicleSeats:Find(s_Vehicle, p_Args.part)

	if s_Slot == nil then
		return nil, s_Slots
	end

	local s_Before = s_Slots[s_Slot.parent]
	local s_Holder = m_HolderOf(s_Slots, p_Args.seat) or s_Before
	local s_Place = LinearTransform(Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1), s_Slot.world.trans)
	local s_Hinge, s_Ok = nil, nil
	local s_Part, s_Error = p_Op:Own(s_Vehicle, s_Slot.target)
	local s_Body, s_BodyError = VehicleParts:New(p_Op, s_Vehicle, 'ChildRotationBodyData', OPENS, { RotationAxis = p_Args.axis })

	if s_Part == nil or s_Body == nil then
		return nil, s_Error or s_BodyError
	end

	s_Ok, s_Error = VehicleSeats:SetPart(p_Op, s_Vehicle, s_Before.target, nil, s_Part)

	if s_Ok then
		s_Ok, s_Error = p_Op:Set(s_Part, 'Transform', m_Local(s_Slot.world, s_Place))
	end

	if s_Ok then
		s_Hinge, s_Error = VehicleParts:New(p_Op, s_Vehicle, HINGE,
			{ MovingBody = s_Body, Components = { s_Part }, Transform = m_Local(s_Place, s_Holder.world) })
		s_Ok = s_Hinge
	end

	if s_Ok then
		s_Ok, s_Error = VehicleSeats:SetPart(p_Op, s_Vehicle, s_Holder.target, s_Hinge)
	end

	if s_Ok then
		s_Ok, s_Error = VehicleMotions:Fit(p_Op, s_Vehicle)
	end

	if s_Ok then
		s_Ok, s_Error = p_Op:Own(s_Vehicle, s_Before.target)
	end

	if s_Ok then
		s_Ok, s_Error = p_Op:Note(s_Hinge, NOTE, s_Ok)
	end

	return s_Ok and { part = s_Part, hinge = s_Hinge, body = s_Body } or nil, s_Error
end

---{ vehicle, hinge }: the part is fixed to the vehicle again.
function VehicleOpenings:Remove(p_Op, p_Args)
	local s_Hinge, s_Slots = VehicleSeats:Find(p_Args.vehicle, p_Args.hinge)

	if s_Hinge == nil then
		return nil, s_Slots
	end

	for _, l_Slot in ipairs(s_Slots) do
		if s_Slots[l_Slot.parent] == s_Hinge then
			local s_Ok, s_Error = m_Carry(p_Op, p_Args.vehicle, l_Slot, s_Hinge, m_Before(s_Slots, s_Hinge))

			if not s_Ok then
				return nil, s_Error
			end
		end
	end

	return VehicleSeats:SetPart(p_Op, p_Args.vehicle, s_Slots[s_Hinge.parent].target, nil, s_Hinge.target)
end

---Gives the parts that open with the keys of a seat to the player who had them before, when the seat goes away.
---@param p_Seat table a slot
function VehicleOpenings:Release(p_Op, p_Vehicle, p_Slots, p_Seat)
	for _, l_Slot in ipairs(p_Slots) do
		if l_Slot.parent == p_Seat.parent and self:IsHinge(l_Slot) then
			local s_Ok, s_Error = self:Move(p_Op, { vehicle = p_Vehicle, hinge = l_Slot.target })

			if not s_Ok then
				return nil, s_Error
			end
		end
	end

	return true
end

---{ vehicle, hinge, seat?, key? }: the player in this seat opens it, or without seat who did it before. key is the input that
---he does it with, or R.
function VehicleOpenings:Move(p_Op, p_Args)
	local s_Hinge, s_Slots = VehicleSeats:Find(p_Args.vehicle, p_Args.hinge)

	if s_Hinge == nil then
		return nil, s_Slots
	end

	local s_To = m_HolderOf(s_Slots, p_Args.seat) or m_Before(s_Slots, s_Hinge)
	local s_Ok, s_Error = m_Carry(p_Op, p_Args.vehicle, s_Hinge, s_Slots[s_Hinge.parent], s_To)
	local s_Body = p_Op:Get(s_Hinge.target, 'MovingBody')
	local s_Key = p_Args.key or OPENS.RotationInput

	-- One key opens it and lets it close, two keys can leave it open.
	if s_Ok and p_Op:Get(s_Body, 'RotationInput') ~= s_Key then
		s_Ok, s_Error = VehicleParts:Set(p_Op, p_Args.vehicle, { { s_Body, 'RotationInput', s_Key },
			{ s_Body, 'ResetForceModifier', -math.abs(p_Op:Get(s_Body, 'ForceModifier')) } })
	end

	return s_Ok, s_Error
end

VehicleOpenings = VehicleOpenings()

return VehicleOpenings
