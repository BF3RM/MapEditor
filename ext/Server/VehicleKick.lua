---@class VehicleKick
---A part of a vehicle that jumps back with each shot of a gun, such as a barrel, and comes back to its place.
---
---The picture of the part goes to a new part below it, and only that one moves. So the gun, its camera and the start of the
---round stay where they are, also when the part is a barrel that the player turns. A sequence moves it, as the game does with
---the ammunition belts of its machine guns.
VehicleKick = class 'VehicleKick'

local AssetFactory = require '__shared/Modules/AssetFactory'
local EbxEdits = require '__shared/EbxEdits'

local HASH = AssetFactory.NameHash
local SHOT = HASH('OnProjectileSpawned')
-- The part goes back in this many ms, less than the time between two shots of a fast gun. Then it slides to its place.
local BACK = 60
local WORDS = { Barrel = true, ['Moving Part'] = true }

function VehicleKick:__init()
	GameplayEdits:AddOp('kick', function(_, p_Args) return self:Read(p_Args.vehicle, p_Args.gun) end, true)
	GameplayEdits:AddOp('setKick', function(...) return self:Set(...) end)
end

---The part that has the picture of p_Component, when p_Component jumps back.
---@param p_Component DataContainer
---@return DataContainer|nil part
function VehicleKick:PictureOf(p_Component)
	if not p_Component:Is('PartComponentData') or #PartComponentData(p_Component).healthStates > 0 then
		return nil
	end

	local s_Components = PartComponentData(p_Component).components

	for i = 1, #s_Components do
		if s_Components[i].typeInfo.name == 'PartComponentData' and VehicleParts:IsNew(EbxEdits.Reference(s_Components[i])) then
			return PartComponentData(s_Components[i])
		end
	end

	return nil
end

---Whether a record is the sequence of a part that jumps back.
local function m_IsKick(p_Record)
	return VehicleParts:IsNew(p_Record) and EbxEdits.Find(p_Record):Is('SequenceEntityData')
end

---Whether a connection of the vehicle belongs to a part that jumps back. The copy of a gun does not take it over.
function VehicleKick:IsIts(p_Wire)
	return m_IsKick(p_Wire.Source) or m_IsKick(p_Wire.Target)
end

---A gun with all kinds of its shells.
---@return table[]|nil guns slots, table[]|string slots or error
local function m_Guns(p_Vehicle, p_Gun)
	local s_Gun, s_Slots = VehicleSeats:Find(p_Vehicle, p_Gun)

	if s_Gun == nil then
		return nil, s_Slots
	end

	local s_First, s_Guns = s_Slots[s_Gun.first] or s_Gun, {}

	for _, l_Slot in ipairs(s_Slots) do
		if l_Slot == s_First or s_Slots[l_Slot.first] == s_First then
			table.insert(s_Guns, l_Slot)
		end
	end

	return s_Guns, s_Slots
end

---The sequence of a gun, and the part that it moves.
---@return table|nil sequence, table|nil part a slot
local function m_Kick(p_Vehicle, p_Gun, p_Slots)
	local s_Sequence = nil

	for _, l_Wire in ipairs(GameplayEdits:CurrentValue(p_Vehicle, 'EventConnections')) do
		if l_Wire.Source.instance == p_Gun.target.instance and l_Wire.SourceEvent.Id == SHOT and m_IsKick(l_Wire.Target) then
			s_Sequence = l_Wire.Target
		end
	end

	for _, l_Wire in ipairs(s_Sequence ~= nil and GameplayEdits:CurrentValue(p_Vehicle, 'PropertyConnections') or {}) do
		for _, l_Slot in ipairs(l_Wire.Source.instance == s_Sequence.instance and p_Slots or {}) do
			if l_Slot.drawn.instance == l_Wire.Target.instance then
				return s_Sequence, l_Slot
			end
		end
	end

	return nil
end

---{ vehicle, gun }
---@return table|nil kick { parts = what moves with the gun, barrel = that of the gun, part = the one that jumps back, distance (m), seconds }
---@return string|nil error
function VehicleKick:Read(p_Vehicle, p_Gun)
	local s_Guns, s_Slots = m_Guns(p_Vehicle, p_Gun)

	if s_Guns == nil then
		return nil, s_Slots
	end

	-- Its turret carries other parts too.
	local s_Holder, s_Barrel, s_Parts, s_IsAdded = s_Slots[s_Guns[1].parent], nil, {}, {}

	local function s_Add(p_Slot)
		if WORDS[p_Slot.word] and p_Slot.first == nil and #p_Slot.numbers > 0 and not s_IsAdded[p_Slot] then
			s_IsAdded[p_Slot] = true
			table.insert(s_Parts, p_Slot.target)
		end
	end

	while s_Holder ~= nil and s_Holder.word ~= 'Turret' do
		s_Add(s_Holder)
		s_Barrel = s_Barrel or s_Holder.word == 'Barrel' and s_Holder.target or nil
		s_Holder = s_Slots[s_Holder.parent]
	end

	for _, l_Slot in ipairs(s_Slots) do
		local s_Above = l_Slot

		while s_Above ~= nil and s_Above ~= s_Holder do
			s_Above = s_Slots[s_Above.parent]
		end

		if s_Above == s_Holder then
			s_Add(l_Slot)
		end
	end

	local s_Sequence, s_Part = m_Kick(p_Vehicle, s_Guns[1], s_Slots)

	if s_Sequence == nil then
		return { parts = s_Parts, barrel = s_Barrel }
	end

	local s_Track = GameplayEdits:CurrentValue(s_Sequence, 'PropertyTracks')[1]
	local s_Back = GameplayEdits:CurrentValue(s_Track, 'Values')[2].trans

	return { parts = s_Parts, barrel = s_Barrel, part = s_Part.target, distance = Vec3(s_Back.x, s_Back.y, s_Back.z).magnitude,
		seconds = GameplayEdits:CurrentValue(s_Sequence, 'SequenceLength') / 1000 }
end

local function m_Transform(p_Trans)
	return { left = { x = 1, y = 0, z = 0 }, up = { x = 0, y = 1, z = 0 }, forward = { x = 0, y = 0, z = 1 },
		trans = { x = p_Trans.x, y = p_Trans.y, z = p_Trans.z } }
end

---What the sequence and its track have for a distance and a time.
local function m_Values(p_Gun, p_Part, p_Distance, p_Seconds)
	-- As seen from the part, which can be turned in another way than the gun.
	local s_World, s_Forward = p_Part.world, p_Gun.world.forward
	local s_Back = Vec3(s_World.left:Dot(s_Forward), s_World.up:Dot(s_Forward), s_World.forward:Dot(s_Forward)) * -p_Distance
	local s_Length = math.floor(p_Seconds * 1000 + 0.5)
	local s_Rest = m_Transform(Vec3(0, 0, 0))

	return { SequenceLength = s_Length },
		{ Times = { 0, math.min(BACK, s_Length // 2), s_Length }, Values = { s_Rest, m_Transform(s_Back), s_Rest } }
end

local function m_Change(p_Op, p_Vehicle, p_Sequence, p_Gun, p_Part, p_Distance, p_Seconds)
	local s_Length, s_Keys = m_Values(p_Gun, p_Part, p_Distance, p_Seconds)
	local s_Track = p_Op:Get(p_Sequence, 'PropertyTracks')[1]

	return VehicleParts:Set(p_Op, p_Vehicle, { { p_Sequence, 'SequenceLength', s_Length.SequenceLength }, { s_Track, 'Times', s_Keys.Times },
		{ s_Track, 'Values', s_Keys.Values } })
end

---Takes the wires that p_IsGone names from a list of connections of the vehicle, and adds new ones.
local function m_SetWires(p_Op, p_Vehicle, p_Field, p_New, p_IsGone)
	local s_Wires = {}

	for _, l_Wire in ipairs(p_Op:Get(p_Vehicle, p_Field)) do
		if not p_IsGone(l_Wire) then
			table.insert(s_Wires, l_Wire)
		end
	end

	table.move(p_New, 1, #p_New, #s_Wires + 1, s_Wires)

	return p_Op:Set(p_Vehicle, p_Field, s_Wires)
end

---The part has its picture itself again.
local function m_Remove(p_Op, p_Vehicle, p_Sequence, p_Part)
	local s_IsShared = false

	local function s_IsIts(p_Wire)
		s_IsShared = s_IsShared or p_Wire.Target.instance == p_Part.drawn.instance and p_Wire.Source.instance ~= p_Sequence.instance

		return p_Wire.Source.instance == p_Sequence.instance or p_Wire.Target.instance == p_Sequence.instance
	end

	local s_Ok, s_Error = m_SetWires(p_Op, p_Vehicle, 'EventConnections', {}, s_IsIts)

	if s_Ok then
		s_Ok, s_Error = m_SetWires(p_Op, p_Vehicle, 'PropertyConnections', {}, s_IsIts)
	end

	if s_Ok then
		-- The sequence is in there, so the vehicle has this part as its own already.
		local s_Entity = VehicleRecords:Records(p_Vehicle, 'VehicleEntityData')[1]
		s_Ok, s_Error = p_Op:Remove(s_Entity, 'Components', p_Op:Find(s_Entity, 'Components', p_Sequence))
	end

	-- Another gun can move the same part.
	if s_Ok and not s_IsShared then
		s_Ok, s_Error = p_Op:Set(p_Part.target, 'HealthStates', p_Op:Get(p_Part.drawn, 'HealthStates'))

		if s_Ok then
			s_Ok, s_Error = VehicleSeats:SetPart(p_Op, p_Vehicle, p_Part.target, nil, p_Part.drawn)
		end
	end

	return s_Ok, s_Error
end

---Gives the picture of a part to a new part below it.
---@return table|nil picture, string|nil error
local function m_Picture(p_Op, p_Vehicle, p_Part)
	if p_Part.drawn.instance ~= p_Part.target.instance then
		return p_Part.drawn
	end

	local s_Part, s_Error = p_Op:Own(p_Vehicle, p_Part.target)
	local s_Picture = nil

	if s_Part ~= nil then
		s_Picture, s_Error = VehicleParts:New(p_Op, p_Vehicle, 'PartComponentData', { HealthStates = p_Op:Get(s_Part, 'HealthStates'),
			IsNetworkable = true, IsPropertyConnectionTarget = Realm.Realm_Client })
	end

	local s_Ok = s_Picture

	if s_Ok then
		s_Ok, s_Error = p_Op:Set(s_Part, 'HealthStates', {})
	end

	if s_Ok then
		s_Ok, s_Error = VehicleSeats:SetPart(p_Op, p_Vehicle, s_Part, s_Picture)
	end

	return s_Ok and s_Picture or nil, s_Error
end

---@param p_Guns table[] slots, all kinds of shells of one gun
local function m_Add(p_Op, p_Vehicle, p_Guns, p_Part, p_Distance, p_Seconds)
	local s_Length, s_Keys = m_Values(p_Guns[1], p_Part, p_Distance, p_Seconds)
	local s_Picture, s_Error = m_Picture(p_Op, p_Vehicle, p_Part)
	local s_Id = HASH('Kick')
	local s_Track, s_Sequence, s_Ok = nil, nil, nil

	if s_Picture ~= nil then
		s_Track, s_Error = VehicleParts:New(p_Op, p_Vehicle, 'TransformPropertyTrackData',
			{ Id = s_Id, InterpolationType = InterpolationType.InterpolationType_Linear }, s_Keys)
	end

	if s_Track ~= nil then
		s_Sequence, s_Error = VehicleParts:New(p_Op, p_Vehicle, 'SequenceEntityData', { PropertyTracks = { s_Track }, Realm = Realm.Realm_Client,
			IsEventConnectionTarget = Realm.Realm_Client, ClientUpdatePass = UpdatePass.UpdatePass_PostFrame }, s_Length)
		s_Ok = s_Sequence
	end

	if s_Ok then
		s_Ok, s_Error = p_Op:Own(p_Vehicle, VehicleRecords:Records(p_Vehicle, 'VehicleEntityData')[1])
	end

	if s_Ok then
		s_Ok, s_Error = p_Op:Insert(s_Ok, 'Components', s_Sequence)
	end

	local s_Wires = {}

	-- A sequence that plays does not start again, and a fast gun shoots before the end.
	for _, l_Gun in ipairs(p_Guns) do
		for _, l_Action in ipairs({ 'Stop', 'Start' }) do
			table.insert(s_Wires, { Source = p_Op:Own(p_Vehicle, l_Gun.target), Target = s_Sequence, SourceEvent = { Id = SHOT },
				TargetEvent = { Id = HASH(l_Action) }, TargetType = EventConnectionTargetType.EventConnectionTargetType_NetworkedClient })
		end
	end

	local function s_IsGone() return false end

	if s_Ok then
		s_Ok, s_Error = m_SetWires(p_Op, p_Vehicle, 'EventConnections', s_Wires, s_IsGone)
	end

	if s_Ok then
		s_Ok, s_Error = m_SetWires(p_Op, p_Vehicle, 'PropertyConnections',
			{ { Source = s_Sequence, Target = s_Picture, SourceFieldId = s_Id, TargetFieldId = HASH('Transform') } }, s_IsGone)
	end

	return s_Ok, s_Error
end

---{ vehicle, gun, part = what jumps back, distance (m), seconds }. Without part nothing jumps back.
function VehicleKick:Set(p_Op, p_Args)
	local s_Vehicle = p_Args.vehicle
	local s_Guns, s_Slots = m_Guns(s_Vehicle, p_Args.gun)

	if s_Guns == nil then
		return nil, s_Slots
	end

	local s_Sequence, s_Before = m_Kick(s_Vehicle, s_Guns[1], s_Slots)

	if s_Sequence ~= nil and p_Args.part ~= nil and s_Before.target.instance == p_Args.part.instance:lower() then
		return m_Change(p_Op, s_Vehicle, s_Sequence, s_Guns[1], s_Before, p_Args.distance, p_Args.seconds)
	end

	if s_Sequence ~= nil then
		local s_Ok, s_Error = m_Remove(p_Op, s_Vehicle, s_Sequence, s_Before)

		if not s_Ok then
			return nil, s_Error
		end
	end

	if p_Args.part == nil then
		return true
	end

	local s_Part, s_Error = VehicleSeats:Find(s_Vehicle, p_Args.part)

	if s_Part == nil then
		return nil, s_Error
	end

	return m_Add(p_Op, s_Vehicle, s_Guns, s_Part, p_Args.distance, p_Args.seconds)
end

---A new model can turn a gun, so its parts jump back in the new direction.
---@return boolean|nil ok, string|nil error
function VehicleKick:Fit(p_Op, p_Vehicle)
	local s_Slots, s_IsDone = VehicleSeats:Read(p_Vehicle), {}

	for _, l_Slot in ipairs(s_Slots) do
		local s_Sequence, s_Part = nil, nil

		if l_Slot.word == 'Muzzle' then
			s_Sequence, s_Part = m_Kick(p_Vehicle, l_Slot, s_Slots)
		end

		if s_Sequence ~= nil and not s_IsDone[s_Sequence.instance] then
			s_IsDone[s_Sequence.instance] = true
			local s_Kick = self:Read(p_Vehicle, l_Slot.target)
			local s_Ok, s_Error = m_Change(p_Op, p_Vehicle, s_Sequence, l_Slot, s_Part, s_Kick.distance, s_Kick.seconds)

			if not s_Ok then
				return nil, s_Error
			end
		end
	end

	return true
end

VehicleKick = VehicleKick()

return VehicleKick
