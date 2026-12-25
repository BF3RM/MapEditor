---@class VehicleEffects
---The exhaust, the lights and the explosion of a vehicle.
---
---An exhaust is a part with an effect that the engine starts and stops. A light is a part with a light entity of its own. The
---driver turns it on when he gets in, or it is always on. The body of a car has lamps that glow, but these light nothing.
VehicleEffects = class 'VehicleEffects'

local AssetFactory = require '__shared/Modules/AssetFactory'
local EbxEdits = require '__shared/EbxEdits'

local WIRES = 'EventConnections'
local LIGHTS = { headlight = 'SpotLightEntityData', lamp = 'PointLightEntityData' }

local VALUES = {
	headlight = { Color = { x = 1, y = 0.95, z = 0.85 }, Intensity = 60, Radius = 60, ConeInnerAngle = 10, ConeOuterAngle = 55 },
	lamp = { Color = { x = 1, y = 0.85, z = 0.6 }, Intensity = 10, Radius = 8 }
}

function VehicleEffects:__init()
	GameplayEdits:AddOp('addExhaust', function(...) return self:AddExhaust(...) end)
	GameplayEdits:AddOp('addLight', function(...) return self:AddLight(...) end)
	GameplayEdits:AddOp('setLightOn', function(...) return self:SetLightOn(...) end)
	GameplayEdits:AddOp('removeVehicleEffect', function(...) return self:Remove(...) end)
end

local function m_Wire(p_Source, p_Event, p_Target, p_Action)
	return { Source = p_Source, Target = p_Target, SourceEvent = { Id = AssetFactory.NameHash(p_Event) },
		TargetEvent = { Id = AssetFactory.NameHash(p_Action) }, TargetType = EventConnectionTargetType.EventConnectionTargetType_Client }
end

---The driver's seat.
local function m_Seat(p_Vehicle)
	local s_Slots, s_Seats = VehicleSeats:Read(p_Vehicle)

	if s_Slots == nil then
		return nil, s_Seats
	elseif s_Seats[1] == nil then
		return nil, 'This vehicle has no seat.'
	end

	return s_Seats[1].target
end

---Puts a new part into the body, with its connections.
local function m_Add(p_Op, p_Vehicle, p_Part, p_Wires)
	local s_Slots, s_Error = VehicleSeats:Read(p_Vehicle)
	local s_Ok = s_Slots

	if s_Ok then
		-- The body is the first part.
		s_Ok, s_Error = VehicleSeats:SetPart(p_Op, p_Vehicle, s_Slots[1].target, p_Part)
	end

	for _, l_Wire in ipairs(p_Wires) do
		if s_Ok then
			s_Ok, s_Error = p_Op:Insert(p_Vehicle, WIRES, l_Wire)
		end
	end

	return s_Ok and { part = p_Part } or nil, s_Error
end

---{ vehicle, effect, transform }
function VehicleEffects:AddExhaust(p_Op, p_Args)
	local s_Engine = VehicleParts:Of(p_Args.vehicle, 'EngineComponentData')[1]

	if s_Engine == nil then
		return nil, 'This vehicle has no engine.'
	end

	local s_Part, s_Error = VehicleParts:New(p_Op, p_Args.vehicle, 'EffectComponentData', { Transform = p_Args.transform, Effect = p_Args.effect,
		IsEventConnectionTarget = Realm.Realm_Client })

	if s_Part == nil then
		return nil, s_Error
	end

	return m_Add(p_Op, p_Args.vehicle, s_Part, { m_Wire(s_Engine, 'OnStart', s_Part, 'Start'), m_Wire(s_Engine, 'OnStop', s_Part, 'Stop') })
end

local function m_DriverWires(p_Seat, p_Light)
	return { m_Wire(p_Seat, 'OnPlayerEnter', p_Light, 'Enable'), m_Wire(p_Seat, 'OnPlayerExit', p_Light, 'Disable') }
end

---{ vehicle, lightKind = 'headlight' | 'lamp', transform }
function VehicleEffects:AddLight(p_Op, p_Args)
	local s_Seat, s_Error = m_Seat(p_Args.vehicle)

	if s_Seat == nil then
		return nil, s_Error
	end

	local s_Light, s_Part = nil, nil
	s_Light, s_Error = VehicleParts:New(p_Op, p_Args.vehicle, LIGHTS[p_Args.lightKind], VALUES[p_Args.lightKind],
		{ Visible = false, SpecularEnable = true, IsEventConnectionTarget = Realm.Realm_Client })

	if s_Light ~= nil then
		s_Part, s_Error = VehicleParts:New(p_Op, p_Args.vehicle, 'LightComponentData', { Transform = p_Args.transform, Light = s_Light })
	end

	if s_Part == nil then
		return nil, s_Error
	end

	return m_Add(p_Op, p_Args.vehicle, s_Part, m_DriverWires(s_Seat, s_Light))
end

---{ vehicle, light = its entity, isOn }: whether a light is always on, or only with a driver.
function VehicleEffects:SetLightOn(p_Op, p_Args)
	local s_Seat, s_Error = m_Seat(p_Args.vehicle)
	local s_Light = nil

	if s_Seat ~= nil then
		s_Light, s_Error = p_Op:Own(p_Args.vehicle, p_Args.light)
	end

	if s_Light == nil then
		return nil, s_Error
	end

	local s_Wires = {}

	for _, l_Wire in ipairs(p_Op:Get(p_Args.vehicle, WIRES)) do
		if not EbxEdits.SameValue(l_Wire.Target, s_Light) then
			table.insert(s_Wires, l_Wire)
		end
	end

	if not p_Args.isOn then
		table.move(m_DriverWires(s_Seat, s_Light), 1, 2, #s_Wires + 1, s_Wires)
	end

	local s_Ok = nil
	s_Ok, s_Error = p_Op:Set(s_Light, 'Visible', p_Args.isOn)

	if s_Ok then
		s_Ok, s_Error = p_Op:Set(p_Args.vehicle, WIRES, s_Wires)
	end

	return s_Ok, s_Error
end

---{ vehicle, part }: takes an exhaust or a light away.
function VehicleEffects:Remove(p_Op, p_Args)
	return VehicleSeats:Remove(p_Op, p_Args, 'part')
end

VehicleEffects = VehicleEffects()

return VehicleEffects
