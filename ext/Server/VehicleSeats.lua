---@class VehicleSeats
---The seats and guns of a vehicle: a copy of a seat with everything around it, seats and guns away, the order of the seats,
---another place, another gun.
---
---A seat controls what is beside it below the same component, its holder: turret, guns and cameras. The body can hold only
---the seat of the driver, without which the vehicle does not move. So every new seat gets a holder of its own.
---
---The holders in the lists are VehicleReceive:Slots, the parts of the vehicle that it has without the excluded ones.
VehicleSeats = class 'VehicleSeats'

---@type Logger
local m_Logger = Logger('VehicleSeats', false)

local AssetFactory = require '__shared/Modules/AssetFactory'
local EbxEdits = require '__shared/EbxEdits'

local LIMIT = 255
local NOTE = 'seatName'
local SIGHT_NOTE = 'sight'
-- The number of a part that is not in the model.
local NO_PART = 4294967295
local BODY = { ChassisComponentData = true, VehicleComponentData = true }
local SEATS = { PlayerEntryComponentData = true, SoldierEntryComponentData = true }
local WIRES = { 'LinkConnections', 'EventConnections' }

-- An input of the game takes one source. These join two of them for it: an 'or' for what is on or off, a product for the
-- factors of upgrades.
local GATES = { OrEntityData = { 'In1', 'In2' }, MathOpEntityData = { 'In0', 'In1' } }

-- What makes a gun this gun. Its place and barrels belong to the vehicle.
local GUN_FIELDS = { 'WeaponFiring', 'CustomWeaponType', 'WeaponMesh', 'WeaponItemHash', 'DamageGiverName', 'Classification', 'AIData',
	'ImpulseStrength', 'SequentialFiring' }

-- What a copied part does not share with the old one, so that the author changes only one of them.
local OWN = { 'ChildRotationBodyData', 'ChildMovingBodyData', 'ExtendedConstraintsData', 'TargetCameraData',
	'AlternateCameraViewData', 'WeaponFiringData', 'FiringFunctionData', 'LockingWeaponData' }

-- A seat in which the soldier uses his own weapon, as the passengers of the game have it.
local OWN_WEAPON = { PoseConstraints = { StandPose = false, CrouchPose = true, PronePose = false }, LockSoldierAimingToEntry = false,
	IsAllowedToExitInAir = true, Show1pSoldierInEntry = true, Show3pSoldierWeaponInEntry = true, ShowSoldierWeaponInEntry = true,
	ShowSoldierInEntry = true, NumberOfStances = 1, IsShielded = false,
	AimingConstraints = { MinYaw = -90, MaxYaw = 90, MinPitch = -60, MaxPitch = 60 },
	-- The keys of a soldier on foot.
	InputMapping = { partition = '18a9880d-ffb4-456a-80b2-56b4edbe02e0', instance = '115d78b4-d4ce-46e5-84dc-73f5c092b882' } }
local OWN_WEAPON_RECORDS = { InputConceptDefinition = 'Input/VeniceSoldierInputConcepts',
	AIData = 'AI/Entries/Jeep_Passenger_AI_Entry' }

-- The game has five weapon choices, on the keys 1 to 5.
local CHOICES = 5
local SWITCH_TIME = 0.5
-- For which choices the player gets a camera, and with which ones he keeps it.
local CAMERA_CHOICES = { 'StanceData.DefaultCameraForStances', 'StanceData.ValidStances' }

-- The zoom that a view gets: it stays until the next press, and the player looks around slower.
local ZOOM = { FieldOfView = 20, ToggleViewChange = true, FadeInDuration = 0.1, BlackDuration = 0.1, FadeOutDuration = 0.1,
	InputSuppression = { SuppressVehicleInput = {
		{ ActionToSuppress = EntryInputActionEnum.EIAPitch, SuppressingValue = 0.33 },
		{ ActionToSuppress = EntryInputActionEnum.EIARoll, SuppressingValue = 0.33 } } } }

-- What the game shows over the view of a tank, with the thermal picture, and what a view tells it.
local THERMAL = 'Vehicles/common/logicalprefabs/Tank1pFX'

-- The sights that the game shows in any vehicle, each with its input of CROSSHAIR.
local CROSSHAIR = 'Vehicles/common/SimpleCrosshair'
local SIGHTS = { dot = 193445978, brackets = 11343402, cross = -1810789047, marks = 602772607 }
-- What shows a sight in the vehicles of the game. The displays of tanks and aircraft stay empty in other vehicles.
local SIGHT_PREFABS = { ['vehicles/common/simplecrosshair'] = true, ['vehicles/common/defaulttankhud'] = true,
	['vehicles/common/defaultremotegunhud'] = true, ['vehicles/common/defaultmissilehud'] = true,
	['vehicles/common/defaulthelihud'] = true, ['vehicles/common/defaultjethud'] = true,
	['vehicles/common/defaultgunshiphud'] = true }

-- Ahead and to the sides of the vehicle a gun can look lower than over its back, as the gun of a tank does.
local CLEAR = { Heading = 0, Width = 260, Falloff = 45 }

local BARREL_GAP = 0.15

-- Where a copied seat goes when the author does not say it: beside the old one.
local BESIDE = { x = 0.7, y = 0, z = 0 }

function VehicleSeats:__init()
	-- Own poses whose soldier moves after this op: { player, vehicle, row (SeatPoses:Seats), by, restore = nil or the values of
	-- RestoreSeat }.
	self.m_Poses = {}
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)

	GameplayEdits:AddOp('addSeat', function(...) return self:AddSeat(...) end)
	GameplayEdits:AddOp('removeSeat', function(...) return self:RemoveSeat(...) end)
	GameplayEdits:AddOp('orderSeats', function(...) return self:Order(...) end)
	GameplayEdits:AddOp('nameSeat', function(...) return self:Name(...) end)
	GameplayEdits:AddOp('moveSeat', function(...) return self:MoveSeat(...) end)
	GameplayEdits:AddOp('restoreSeat', function(...) return self:RestoreSeat(...) end)
	GameplayEdits:AddOp('setSeatKind', function(...) return self:SetKind(...) end)
	GameplayEdits:AddOp('setZoom', function(...) return self:SetZoomForAll(...) end)
	GameplayEdits:AddOp('setThermal', function(...) return self:SetThermal(...) end)
	GameplayEdits:AddOp('setSight', function(...) return self:SetSight(...) end)
	GameplayEdits:AddOp('setGun', function(...) return self:SetGun(...) end)
	GameplayEdits:AddOp('setClear', function(...) return self:SetClear(...) end)
	GameplayEdits:AddOp('setBarrels', function(...) return self:SetBarrels(...) end)
	GameplayEdits:AddOp('addGun', function(...) return self:AddGun(...) end)
	GameplayEdits:AddOp('removeGun', function(...) return self:RemoveGun(...) end)
	GameplayEdits:AddOp('addExit', function(...) return self:AddExit(...) end)
	GameplayEdits:AddOp('removeExit', function(p_Op, p_Args) return self:Remove(p_Op, p_Args, 'exit') end)
end

-- ---------------------------------------------------------------------------------------------
-- Questions

---The parts of a vehicle, and which of them are its seats, in the order of the keys F1, F2 and so on.
---@return table[]|nil slots VehicleReceive:Slots, table[]|string seats or the error
function VehicleSeats:Read(p_Vehicle)
	local s_Blueprint, s_Error = VehicleRecords:Blueprint(p_Vehicle)

	if s_Blueprint == nil then
		return nil, s_Error
	end

	local s_Slots = VehicleReceive:Slots(p_Vehicle, function(_, p_Component) return p_Component.transform end)
	local s_Seats = {}

	for i, l_Slot in ipairs(s_Slots) do
		l_Slot.index = i

		if SEATS[l_Slot.type] then
			table.insert(s_Seats, l_Slot)
		end
	end

	table.sort(s_Seats, function(p_A, p_B)
		return p_A.seat < p_B.seat or p_A.seat == p_B.seat and p_A.index < p_B.index
	end)

	return s_Slots, s_Seats
end

---@param p_Target table|nil a part of the vehicle, or the record that it was copied from for this vehicle
---@return table|nil slot, table[]|string slots or the error, table[]|nil seats
function VehicleSeats:Find(p_Vehicle, p_Target)
	local s_Slots, s_Seats = self:Read(p_Vehicle)

	if s_Slots == nil then
		return nil, s_Seats
	end

	local s_Guid = p_Target ~= nil and tostring(p_Target.instance):lower() or ''
	local s_Copy = GameplayEdits:OwnedCopyOf(tostring(p_Vehicle.instance):lower(), s_Guid)

	for _, l_Slot in ipairs(s_Slots) do
		if l_Slot.target.instance == s_Guid or l_Slot.target.instance == s_Copy then
			return l_Slot, s_Slots, s_Seats
		end
	end

	return nil, 'This vehicle does not have this part any more.'
end

---Whether p_Slot is below p_Above or the same.
local function m_IsIn(p_Slots, p_Slot, p_Above)
	while p_Slot ~= nil and p_Slot ~= p_Above do
		p_Slot = p_Slots[p_Slot.parent]
	end

	return p_Slot ~= nil
end

---The parts of a type below p_Above.
local function m_Below(p_Slots, p_Above, p_Type)
	local s_Found = {}

	for _, l_Slot in ipairs(p_Slots) do
		if l_Slot.type == p_Type and m_IsIn(p_Slots, l_Slot, p_Above) then
			table.insert(s_Found, l_Slot)
		end
	end

	return s_Found
end

---The cameras of a seat that every player has with its first gun. A driver has them anywhere in the vehicle.
function VehicleSeats:Cameras(p_Slots, p_Seats, p_Seat)
	local s_Holder = p_Slots[p_Seat.parent]
	local s_Found = {}

	for _, l_Camera in ipairs(m_Below(p_Slots, s_Holder, 'CameraComponentData')) do
		local s_IsMeant = true
		local s_Above = p_Slots[l_Camera.parent]

		while s_IsMeant and s_Above ~= s_Holder do
			local s_Component = EbxEdits.Typed(EbxEdits.Find(s_Above.target))

			if s_Above.type == 'UnlockComponentData' then
				-- The game turns a camera off with an inverted one that has no unlock.
				s_IsMeant = s_Component.invertUnlockTest and s_Component.unlockAsset ~= nil
			elseif s_Above.type == 'StanceFilterComponentData' then
				s_IsMeant = s_Component.validStances[1] == 0
			end

			for _, l_Other in ipairs(p_Seats) do
				s_IsMeant = s_IsMeant and (l_Other == p_Seat or p_Slots[l_Other.parent] ~= s_Above)
			end

			s_Above = p_Slots[s_Above.parent]
		end

		if s_IsMeant then
			table.insert(s_Found, l_Camera)
		end
	end

	return s_Found
end

local function m_CountParts(p_Components)
	local s_Count = 0

	for i = 1, #p_Components do
		if p_Components[i]:Is('ComponentData') then
			s_Count = s_Count + 1 + m_CountParts(ComponentData(p_Components[i]).components)
		end
	end

	return s_Count
end

-- ---------------------------------------------------------------------------------------------
-- Changes of the structure

local function m_Value(p_Vec3)
	return { x = p_Vec3.x, y = p_Vec3.y, z = p_Vec3.z }
end

local function m_ToValue(p_Transform)
	return { left = m_Value(p_Transform.left), up = m_Value(p_Transform.up), forward = m_Value(p_Transform.forward),
		trans = m_Value(p_Transform.trans) }
end

local function m_Values(p_Op, p_Target, p_Fields)
	local s_Values = {}

	for _, l_Field in ipairs(p_Fields) do
		s_Values[l_Field] = p_Op:Get(p_Target, l_Field)
	end

	return s_Values
end

---Adds an entry of GameplayEdits as a record that belongs to the vehicle.
local function m_Add(p_Op, p_Vehicle, p_Entry, p_Error)
	if p_Entry == nil then
		return nil, p_Error
	end

	p_Entry.vehicle = { partition = p_Vehicle.partition, instance = tostring(p_Vehicle.instance):lower() }

	local s_Record, s_Error = p_Op:Add(p_Entry)

	return s_Record ~= nil and { partition = s_Record.partition, instance = s_Record.instance } or nil, s_Error
end

---@param p_Transform table|nil the place that it is made with, which is no change of it
local function m_New(p_Op, p_Vehicle, p_Type, p_Transform)
	local s_Entry, s_Error = GameplayEdits:NewEntry(p_Type, p_Vehicle.partition, nil, tostring(p_Vehicle.instance):lower(), p_Op.m_Author)

	if s_Entry ~= nil and p_Transform ~= nil then
		table.insert(s_Entry.records, { op = 'set', target = { partition = s_Entry.partition, instance = s_Entry.instance },
			path = { 'transform' }, value = AssetFactory.DeepCopyTable(p_Transform) })
	end

	return m_Add(p_Op, p_Vehicle, s_Entry, s_Error)
end

---@param p_Values table<string, any> field -> value
---@return boolean|nil ok, string|nil error
local function m_SetAll(p_Op, p_Target, p_Values)
	for l_Field, l_Value in pairs(p_Values) do
		local s_Change, s_Error = p_Op:Set(p_Target, l_Field, l_Value)

		if s_Change == nil then
			return nil, s_Error
		end
	end

	return true
end

local function m_SetOwn(p_Op, p_Vehicle, p_Target, p_Field, p_Value)
	local s_Target, s_Error = p_Op:Own(p_Vehicle, p_Target)

	if s_Target == nil then
		return nil, s_Error
	end

	return p_Op:Set(s_Target, p_Field, p_Value)
end

function VehicleSeats:CopyRecord(p_Op, p_Vehicle, p_Target)
	local s_Entry, s_Error = GameplayEdits:CopyEntry(p_Target, nil, tostring(p_Vehicle.instance):lower(), p_Op.m_Author)

	if s_Entry ~= nil then
		GameplayEdits:KeepValues(s_Entry)
	end

	return m_Add(p_Op, p_Vehicle, s_Entry, s_Error)
end

---Copies a part of the vehicle with what is below it, without excluded parts.
---@param p_Copies table<string, table> gets guid -> copy
---@param p_IsAlone boolean|nil without what is below it
function VehicleSeats:CopyPart(p_Op, p_Vehicle, p_Target, p_Copies, p_IsAlone)
	local s_Copy, s_Error = self:CopyRecord(p_Op, p_Vehicle, p_Target)

	if s_Copy == nil then
		return nil, s_Error
	end

	p_Copies[p_Target.instance] = s_Copy

	local s_New = {}

	EbxEdits.References(EbxEdits.Find(s_Copy), function(_, p_Value, _, p_Field)
		for _, l_Type in ipairs(OWN) do
			if not p_Value.isLazyLoaded and p_Value:Is(l_Type) then
				s_New[p_Field] = EbxEdits.Reference(p_Value)
			end
		end
	end)

	for l_Field, l_Target in pairs(s_New) do
		s_New[l_Field], s_Error = p_Copies[l_Target.instance] or self:CopyPart(p_Op, p_Vehicle, l_Target, p_Copies)

		if s_New[l_Field] == nil then
			return nil, s_Error
		end
	end

	if EbxEdits.Find(s_Copy):Is('ComponentData') then
		s_New.Components = {}

		for _, l_Target in ipairs(p_IsAlone and {} or p_Op:Get(p_Target, 'Components')) do
			if not p_Op:Get(l_Target, 'Excluded') then
				local s_Part, s_PartError = self:CopyPart(p_Op, p_Vehicle, l_Target, p_Copies)

				if s_Part == nil then
					return nil, s_PartError
				end

				table.insert(s_New.Components, s_Part)
			end
		end
	end

	local s_Ok, s_SetError = m_SetAll(p_Op, s_Copy, s_New)

	return s_Ok and s_Copy or nil, s_SetError
end

---Takes the part of the model away from a copied part. A model from Blender can give it another one.
---@return any ok p_Ok when it worked, string|nil error
function VehicleSeats:Hide(p_Op, p_Vehicle, p_Part, p_Ok)
	local s_State, s_Error = self:CopyRecord(p_Op, p_Vehicle, p_Op:Get(p_Part, 'HealthStates[0]'))
	local s_Change = nil

	if s_State ~= nil then
		s_Change, s_Error = p_Op:Set(s_State, 'PartIndex', NO_PART)
	end

	if s_Change ~= nil then
		s_Change, s_Error = p_Op:Set(p_Part, 'HealthStates', { s_State })
	end

	return s_Change ~= nil and p_Ok or nil, s_Error
end

local function m_TypeOf(p_Record)
	return EbxEdits.Find(p_Record).typeInfo.name
end

---The connections that bring a value to the parts that use it, on the other side of the gates of the game.
---@param p_Ends table[]|nil
---@return table[]
local function m_Ends(p_Wires, p_Wire, p_Ends)
	local s_Ends = p_Ends or {}
	local s_Type = m_TypeOf(p_Wire.Target)

	if s_Type ~= 'OrEntityData' and s_Type ~= 'Or4EntityData' then
		table.insert(s_Ends, p_Wire)

		return s_Ends
	end

	for _, l_Wire in ipairs(p_Wires) do
		if l_Wire.Source.instance == p_Wire.Target.instance then
			m_Ends(p_Wires, l_Wire, s_Ends)
		end
	end

	return s_Ends
end

local function m_IsSight(p_Record)
	local s_Record = EbxEdits.Find(p_Record)
	local s_Blueprint = s_Record:Is('LogicReferenceObjectData') and LogicReferenceObjectData(s_Record).blueprint or nil

	return s_Blueprint ~= nil and SIGHT_PREFABS[s_Blueprint.name:lower()] == true
end

---What the editor made for the connections of a vehicle, also what is not in it now.
---@param p_IsMeant fun(p_Record: table): boolean
local function m_Made(p_Vehicle, p_IsMeant)
	local s_Vehicle = tostring(p_Vehicle.instance):lower()
	local s_Made = {}

	for _, l_Entry in ipairs(GameplayEdits.m_Duplicates) do
		local s_IsIts = l_Entry.instance == s_Vehicle or l_Entry.vehicle ~= nil and l_Entry.vehicle.instance == s_Vehicle

		for _, l_Copy in ipairs(s_IsIts and l_Entry.copies or {}) do
			local s_Record = GameplayEdits:CopyReference(l_Copy.instance)

			if VehicleParts:IsNew(s_Record) and p_IsMeant(s_Record) then
				table.insert(s_Made, s_Record)
			end
		end
	end

	return s_Made
end

local function m_IsGate(p_Record)
	return GATES[m_TypeOf(p_Record)] ~= nil
end

local function m_IsConnected(p_Wires, p_Target)
	for _, l_Wire in ipairs(p_Wires) do
		if l_Wire.Target.instance == p_Target.instance then
			return true
		end
	end

	return false
end

---The property connections of a vehicle, with every source of an input in place of the gates that SetWires made.
function VehicleSeats:Wires(p_Op, p_Vehicle)
	local s_All = p_Op:Get(p_Vehicle, 'PropertyConnections')
	local s_Wires = {}
	local s_Into = {}

	for _, l_Gate in ipairs(m_Made(p_Vehicle, m_IsGate)) do
		s_Into[l_Gate.instance] = {}
	end

	for _, l_Wire in ipairs(s_All) do
		if s_Into[l_Wire.Target.instance] ~= nil then
			table.insert(s_Into[l_Wire.Target.instance], l_Wire)
		end
	end

	local function s_Add(p_From, p_To)
		if s_Into[p_From.Source.instance] == nil then
			table.insert(s_Wires, { Source = p_From.Source, SourceFieldId = p_From.SourceFieldId, Target = p_To.Target,
				TargetFieldId = p_To.TargetFieldId })
		end

		for _, l_Wire in ipairs(s_Into[p_From.Source.instance] or {}) do
			s_Add(l_Wire, p_To)
		end
	end

	for _, l_Wire in ipairs(s_All) do
		if s_Into[l_Wire.Target.instance] == nil then
			s_Add(l_Wire, l_Wire)
		end
	end

	return s_Wires
end

---The type of the gate that joins a source with another one, or nil for a value that cannot have two.
local function m_GateFor(p_Wire)
	if m_TypeOf(p_Wire.Source) == 'UnlockComponentData' and p_Wire.SourceFieldId ~= AssetFactory.NameHash('IsUnlocked') then
		return 'MathOpEntityData'
	end

	for _, l_Name in ipairs({ 'IsUnlocked', 'ActiveForLocalPlayer', 'AlternateViewEnabledOut', 'Value', 'Out' }) do
		if p_Wire.SourceFieldId == AssetFactory.NameHash(l_Name) then
			return 'OrEntityData'
		end
	end

	return nil
end

local function m_NewGate(p_Op, p_Vehicle, p_Type)
	return VehicleParts:New(p_Op, p_Vehicle, p_Type, { Realm = Realm.Realm_ClientAndServer,
		IsPropertyConnectionTarget = Realm.Realm_ClientAndServer,
		Operators = p_Type == 'MathOpEntityData' and { MathOp.MathOp_Multiply } or nil })
end

---Sets the property connections of a vehicle. An input can have several sources here. What the editor made for connections
---is in the vehicle while it has some.
---@param p_Wires table[] as Wires gives them
function VehicleSeats:SetWires(p_Op, p_Vehicle, p_Wires)
	local s_Gates = m_Made(p_Vehicle, m_IsGate)
	local s_Wires = {}
	local s_ByInput = {}

	for _, l_Wire in ipairs(p_Wires) do
		local s_Input = ('%s %d'):format(l_Wire.Target.instance, l_Wire.TargetFieldId)
		local s_Other = s_ByInput[s_Input]
		local s_Type = s_Other ~= nil and m_GateFor(l_Wire) or nil

		if s_Other == nil then
			s_ByInput[s_Input] = l_Wire
			table.insert(s_Wires, l_Wire)
		elseif s_Type ~= nil then
			local s_Gate, s_Error = nil, nil

			for i, l_Gate in ipairs(s_Gates) do
				if m_TypeOf(l_Gate) == s_Type then
					s_Gate = table.remove(s_Gates, i)
					break
				end
			end

			if s_Gate == nil then
				s_Gate, s_Error = m_NewGate(p_Op, p_Vehicle, s_Type)
			end

			if s_Gate == nil then
				return nil, s_Error
			end

			for i, l_From in ipairs({ s_Other, l_Wire }) do
				table.insert(s_Wires, { Source = l_From.Source, SourceFieldId = l_From.SourceFieldId, Target = s_Gate,
					TargetFieldId = AssetFactory.NameHash(GATES[s_Type][i]) })
			end

			s_Other.Source, s_Other.SourceFieldId = s_Gate, AssetFactory.NameHash('Out')
		end
	end

	local s_Ok, s_Error = p_Op:Set(p_Vehicle, 'PropertyConnections', s_Wires)

	if not s_Ok then
		return nil, s_Error
	end

	local s_Entity = EbxEdits.Reference(VehicleBlueprint(EbxEdits.Find(p_Vehicle)).object)
	local s_Parts = {}
	local s_IsUsed = {}
	local s_IsThere = {}
	local s_IsChanged = false
	local s_Made = m_Made(p_Vehicle, function(p_Record) return m_IsGate(p_Record) or m_IsSight(p_Record) end)

	for _, l_Made in ipairs(s_Made) do
		s_IsUsed[l_Made.instance] = m_IsConnected(s_Wires, l_Made)
	end

	for _, l_Part in ipairs(p_Op:Get(s_Entity, 'Components')) do
		if s_IsUsed[l_Part.instance] == false then
			s_IsChanged = true
		else
			s_IsThere[l_Part.instance] = true
			table.insert(s_Parts, l_Part)
		end
	end

	for _, l_Made in ipairs(s_Made) do
		if s_IsUsed[l_Made.instance] and not s_IsThere[l_Made.instance] then
			s_IsChanged = true
			table.insert(s_Parts, l_Made)
		end
	end

	if not s_IsChanged then
		return true
	end

	return p_Op:Set(p_Op:Own(p_Vehicle, s_Entity), 'Components', s_Parts)
end

---Gives copies the connections of their sources in the blueprint: what the display shows, effects, sounds.
function VehicleSeats:Connect(p_Op, p_Vehicle, p_Copies)
	local s_Entity = EbxEdits.Reference(VehicleBlueprint(EbxEdits.Find(p_Vehicle)).object)

	-- Whether a player sits there. Each seat of the game has its own.
	for _, l_Wire in ipairs(p_Op:Get(p_Vehicle, 'EventConnections')) do
		if p_Copies[l_Wire.Source.instance] ~= nil and p_Copies[l_Wire.Target.instance] == nil and
			m_TypeOf(l_Wire.Target) == 'BoolEntityData' then
			local s_Copy, s_Error = self:CopyRecord(p_Op, p_Vehicle, l_Wire.Target)
			local s_Ok = s_Copy

			if s_Ok then
				s_Ok, s_Error = p_Op:Insert(p_Op:Own(p_Vehicle, s_Entity), 'Components', s_Copy)
			end

			if not s_Ok then
				return nil, s_Error
			end

			p_Copies[l_Wire.Target.instance] = s_Copy
		end
	end

	local function s_Added(p_Wires)
		local s_New = {}

		for _, l_Wire in ipairs(p_Wires) do
			local s_Source, s_Target = p_Copies[l_Wire.Source.instance], p_Copies[l_Wire.Target.instance]

			if (s_Source ~= nil or s_Target ~= nil) and not VehicleKick:IsIts(l_Wire) then
				local s_Wire = AssetFactory.DeepCopyTable(l_Wire)
				s_Wire.Source, s_Wire.Target = s_Source or s_Wire.Source, s_Target or s_Wire.Target
				table.insert(s_New, s_Wire)
			end
		end

		table.move(s_New, 1, #s_New, #p_Wires + 1, p_Wires)

		return #s_New > 0
	end

	for _, l_Field in ipairs(WIRES) do
		local s_Wires = p_Op:Get(p_Vehicle, l_Field)

		if s_Added(s_Wires) then
			local s_Change, s_Error = p_Op:Set(p_Vehicle, l_Field, s_Wires)

			if s_Change == nil then
				return nil, s_Error
			end
		end
	end

	local s_Wires = self:Wires(p_Op, p_Vehicle)

	return not s_Added(s_Wires) or self:SetWires(p_Op, p_Vehicle, s_Wires)
end

---The game needs the number of parts of a vehicle.
function VehicleSeats:Count(p_Op, p_Vehicle)
	local s_Entity = VehicleEntityData(VehicleBlueprint(EbxEdits.Find(p_Vehicle)).object)
	local s_Count = nil
	WithLuaCollectorPaused(function() s_Count = m_CountParts(s_Entity.components) end)

	if s_Count > LIMIT then
		return nil, ('This vehicle would have %d parts, and the game allows %d. Remove a seat or a gun first.'):format(s_Count, LIMIT)
	end

	-- The game saves it in a signed byte.
	return p_Op:Set(EbxEdits.Reference(s_Entity), 'RuntimeComponentCount', s_Count > 127 and s_Count - 256 or s_Count)
end

---Puts a part below another one, or takes it away from there when p_Part is nil. Its connections stay for an undo, and
---without the part they do nothing.
---@param p_Above table the target of the part above
---@param p_Gone table|nil the target of the part that goes away
function VehicleSeats:SetPart(p_Op, p_Vehicle, p_Above, p_Part, p_Gone)
	local s_Above, s_Error = p_Op:Own(p_Vehicle, p_Above)

	if s_Above == nil then
		return nil, s_Error
	end

	local s_Change = nil

	if p_Part ~= nil then
		s_Change, s_Error = p_Op:Insert(s_Above, 'Components', p_Part)
	else
		local s_Index = nil
		s_Index, s_Error = p_Op:Find(s_Above, 'Components', p_Gone)
		s_Change = s_Index

		if s_Index ~= nil then
			s_Change, s_Error = p_Op:Remove(s_Above, 'Components', s_Index)
		end
	end

	if s_Change == nil then
		return nil, s_Error
	end

	return self:Count(p_Op, p_Vehicle)
end

---Moves a part by p_By, in the space of the vehicle, and turns it to the left.
---@param p_Turn number|nil degrees
local function m_Shift(p_Op, p_Vehicle, p_Slots, p_Slot, p_By, p_Turn)
	local s_Above = p_Slots[p_Slot.parent]
	local s_Cos, s_Sin = math.cos(math.rad(p_Turn or 0)), math.sin(math.rad(p_Turn or 0))

	local function s_Turned(p_Side)
		return Vec3(p_Side.x * s_Cos + p_Side.z * s_Sin, p_Side.y, p_Side.z * s_Cos - p_Side.x * s_Sin)
	end

	local s_World = LinearTransform(s_Turned(p_Slot.world.left), s_Turned(p_Slot.world.up), s_Turned(p_Slot.world.forward),
		p_Slot.world.trans + Vec3(p_By.x, p_By.y, p_By.z))
	local s_Target, s_Error = p_Op:Own(p_Vehicle, p_Slot.target)

	if s_Target == nil then
		return nil, s_Error
	end

	return p_Op:Set(s_Target, 'Transform', m_ToValue(s_Above ~= nil and s_World * s_Above.world:Inverse() or s_World))
end

-- ---------------------------------------------------------------------------------------------
-- Seats

---A passenger at the place of a seat, for the body, with its cameras.
---@return table|nil holder, string|nil error
function VehicleSeats:CopyView(p_Op, p_Vehicle, p_Slots, p_Seats, p_Seat)
	local s_Cameras = self:Cameras(p_Slots, p_Seats, p_Seat)
	local s_Holder, s_Error = m_New(p_Op, p_Vehicle, 'PartComponentData')
	local s_Parts = {}

	if #s_Cameras == 0 then
		return nil, 'This seat has no view of its own. Duplicate another seat.'
	elseif s_Holder == nil then
		return nil, s_Error
	end

	local s_CopiedCameras = {}

	for _, l_Slot in ipairs({ p_Seat, table.unpack(s_Cameras) }) do
		local s_Copy, s_CopyError = self:CopyPart(p_Op, p_Vehicle, l_Slot.target, l_Slot ~= p_Seat and s_CopiedCameras or {}, true)
		local s_Change = nil

		if s_Copy ~= nil then
			s_Change, s_CopyError = p_Op:Set(s_Copy, 'Transform', m_ToValue(l_Slot.world * p_Slots[1].world:Inverse()))
		end

		if s_Change ~= nil and l_Slot == p_Seat then
			s_Change, s_CopyError = p_Op:Set(s_Copy, 'NumberOfStances', 1)
		end

		if s_Change == nil then
			return nil, s_CopyError
		end

		table.insert(s_Parts, s_Copy)
	end

	local s_Change = nil
	s_Change, s_Error = p_Op:Set(s_Holder, 'Components', s_Parts)

	if s_Change == nil then
		return nil, s_Error
	end

	local s_Ok, s_WireError = self:Connect(p_Op, p_Vehicle, s_CopiedCameras)

	return s_Ok and s_Holder or nil, s_WireError, s_Parts[1]
end

---{ vehicle, seat, by }: a copy of a seat with its turret, guns and views, as the last seat.
---@return table|nil result { seat }, string|nil error
function VehicleSeats:AddSeat(p_Op, p_Args, p_Player)
	local s_Seat, s_Slots, s_Seats = self:Find(p_Args.vehicle, p_Args.seat)

	if s_Seat == nil then
		return nil, s_Slots
	end

	local s_Holder = s_Slots[s_Seat.parent]
	local s_Above, s_New, s_Error, s_Copy = nil, nil, nil, nil
	local s_Copies = {}

	if BODY[s_Holder.type] then
		s_Above = s_Slots[1]
		s_New, s_Error, s_Copy = self:CopyView(p_Op, p_Args.vehicle, s_Slots, s_Seats, s_Seat)
	else
		s_Above = s_Slots[s_Holder.parent]
		s_New, s_Error = self:CopyPart(p_Op, p_Args.vehicle, s_Holder.target, s_Copies)
		s_Copy = s_Copies[s_Seat.target.instance]

		-- The game draws a part of a model once. The old seat keeps its turret.
		for _, l_Slot in ipairs(s_Slots) do
			if s_New ~= nil and s_Copies[l_Slot.target.instance] ~= nil and #l_Slot.numbers > 0 then
				s_New, s_Error = self:Hide(p_Op, p_Args.vehicle, s_Copies[l_Slot.drawn.instance], s_New)
			end
		end

		if s_New ~= nil then
			local s_Ok, s_WireError = self:Connect(p_Op, p_Args.vehicle, s_Copies)
			s_New, s_Error = s_Ok and s_New or nil, s_WireError
		end
	end

	if s_New == nil then
		return nil, s_Error
	end

	local s_Moved = nil
	local s_Ok, s_AddError = p_Op:Set(s_Copy, 'EntryOrderNumber', s_Seats[#s_Seats].seat + 1)

	if s_Ok ~= nil then
		s_Ok, s_AddError = self:SetPart(p_Op, p_Args.vehicle, s_Above.target, s_New)
	end

	if s_Ok ~= nil then
		s_Ok, s_AddError = self:Move(p_Op, p_Args.vehicle, s_Copy, p_Args.by or BESIDE, p_Player)
		s_Moved = s_Ok
	end

	if s_Ok ~= nil then
		s_Ok, s_AddError = VehicleKick:Copy(p_Op, p_Args.vehicle, s_Copies)
	end

	return s_Ok ~= nil and { seat = s_Copy, isBuilding = type(s_Moved) == 'table' } or nil, s_AddError
end

---Takes a seat away with its turret, guns and views.
---@return any ok, string|nil error
function VehicleSeats:TakeAway(p_Op, p_Vehicle, p_Slots, p_Seats, p_Seat)
	local s_Holder = p_Slots[p_Seat.parent]

	for i, l_Other in ipairs(p_Seats) do
		if l_Other ~= p_Seat and m_IsIn(p_Slots, l_Other, s_Holder) then
			return nil, ('Seat %d is on this one. Remove that seat first.'):format(i)
		end
	end

	local s_Ok, s_Error = VehicleOpenings:Release(p_Op, p_Vehicle, p_Slots, p_Seat)

	if not s_Ok then
		return nil, s_Error
	end

	s_Ok, s_Error = self:SetPart(p_Op, p_Vehicle, p_Slots[s_Holder.parent].target, nil, s_Holder.target)

	if not s_Ok then
		return nil, s_Error
	end

	return VehicleKick:Clean(p_Op, p_Vehicle)
end

---{ vehicle, seat }
function VehicleSeats:RemoveSeat(p_Op, p_Args)
	local s_Seat, s_Slots, s_Seats = self:Find(p_Args.vehicle, p_Args.seat)

	if s_Seat == nil then
		return nil, s_Slots
	elseif s_Seat == s_Seats[1] then
		return nil, 'A vehicle cannot be without its first seat.'
	end

	return self:TakeAway(p_Op, p_Args.vehicle, s_Slots, s_Seats, s_Seat)
end

---{ vehicle, seats }: all seats in the new order.
function VehicleSeats:Order(p_Op, p_Args)
	local s_First, s_Slots, s_Seats = self:Find(p_Args.vehicle, (p_Args.seats or {})[1])

	if s_First == nil then
		return nil, s_Slots
	elseif s_First ~= s_Seats[1] then
		return nil, 'The first seat drives the vehicle, so it stays the first.'
	elseif #p_Args.seats ~= #s_Seats then
		return nil, 'The seats of this vehicle changed. Try again.'
	end

	local s_Number = s_First.seat

	for i, l_Target in ipairs(p_Args.seats) do
		local s_Seat, s_Error = p_Op:Own(p_Args.vehicle, l_Target)
		local s_Change = nil

		if s_Seat ~= nil then
			s_Change, s_Error = p_Op:Set(s_Seat, 'EntryOrderNumber', s_Number + i - 1)
		end

		if s_Change == nil then
			return nil, s_Error
		end
	end

	return true
end

---{ vehicle, seat, name }: '' for the name that the page makes. The note '@seatName' has it as { name }.
function VehicleSeats:Name(p_Op, p_Args)
	local s_Seat, s_Error = p_Op:Own(p_Args.vehicle, p_Args.seat)

	if s_Seat == nil then
		return nil, s_Error
	end

	return p_Op:Note(s_Seat, NOTE, p_Args.name ~= '' and { name = p_Args.name } or nil)
end

---{ vehicle, seat, by, turn }: turn is for a seat with a gun, in degrees to the left.
function VehicleSeats:MoveSeat(p_Op, p_Args, p_Player)
	return self:Move(p_Op, p_Args.vehicle, p_Args.seat, p_Args.by, p_Player, p_Args.turn)
end

---What turns with a gunner, or nil for a seat without a gun.
local function m_TurretOf(p_Slots, p_Seat)
	local s_Holder = p_Slots[p_Seat.parent]

	return not BODY[s_Holder.type] and #m_Below(p_Slots, s_Holder, 'WeaponComponentData') > 0 and s_Holder or nil
end

---@return table row SeatPoses:Seats
local function m_RowOf(p_Vehicle, p_Seat)
	for _, l_Row in ipairs(SeatPoses:Seats(p_Vehicle)) do
		if l_Row.seat.instance == p_Seat.target.instance then
			return l_Row
		end
	end
end

local function m_Vec3(p_Value)
	return Vec3(p_Value.x, p_Value.y, p_Value.z)
end

---Where the soldier of a seat sits, in the space of the vehicle.
local function m_SitOf(p_Row)
	local s_Above = p_Row.above

	return LinearTransform(m_Vec3(s_Above.left), m_Vec3(s_Above.up), m_Vec3(s_Above.forward), m_Vec3(s_Above.trans)) * m_Vec3(p_Row.sit)
end

---Moves the turret of a gunner, or the views of another seat and where people get in.
---@param p_By table { x, y, z } in metres in the space of the vehicle
---@param p_Turn number|nil degrees to the left
---@return boolean|nil ok, string|nil error
function VehicleSeats:Shift(p_Op, p_Vehicle, p_Seat, p_By, p_Turn)
	local s_Seat, s_Slots, s_Seats = self:Find(p_Vehicle, p_Seat)

	if s_Seat == nil then
		return nil, s_Slots
	end

	local s_Turret = m_TurretOf(s_Slots, s_Seat)
	local s_Parts = { s_Turret or s_Seat }

	if s_Turret == nil then
		for _, l_Camera in ipairs(self:Cameras(s_Slots, s_Seats, s_Seat)) do
			if not m_IsIn(s_Slots, l_Camera, s_Seat) then
				table.insert(s_Parts, l_Camera)
			end
		end
	end

	for _, l_Part in ipairs(s_Parts) do
		local s_Change, s_Error = m_Shift(p_Op, p_Vehicle, s_Slots, l_Part, p_By, p_Turn)

		if s_Change == nil then
			return nil, s_Error
		end
	end

	return true
end

---Moves a seat with its soldier.
---@param p_By table { x, y, z } in metres in the space of the vehicle
---@return any ok { isBuilding = true } when a push 'seatPose' with isMove brings the rest, string|nil error
function VehicleSeats:Move(p_Op, p_Vehicle, p_Seat, p_By, p_Player, p_Turn)
	local s_Seat, s_FindError = self:Find(p_Vehicle, p_Seat)

	if s_Seat == nil then
		return nil, s_FindError
	end

	local s_Row = m_RowOf(p_Vehicle, s_Seat)
	-- The soldier goes with some turrets, and with a seat in which he uses his own weapon.
	local s_IsCarried = s_Row.isCarried or s_Row.isOpen

	if not s_IsCarried and s_Row.pose ~= nil then
		-- The place is in the pose. Rime builds it again, and SeatPoses:Set moves the seat.
		table.insert(self.m_Poses, { player = p_Player.name, vehicle = p_Vehicle, row = s_Row, by = p_By })
		return { isBuilding = true }
	end

	local s_Ok, s_Error = self:Shift(p_Op, p_Vehicle, p_Seat, p_By, p_Turn)

	if not s_Ok or s_IsCarried then
		return s_Ok, s_Error
	end

	local s_Target = p_Op:Own(p_Vehicle, p_Seat)
	local s_Offset = p_Op:Get(s_Target, 'SoldierOffset')

	return p_Op:Set(s_Target, 'SoldierOffset', { x = s_Offset.x + p_By.x, y = s_Offset.y + p_By.y, z = s_Offset.z + p_By.z })
end

---{ vehicle, seat, targets }: puts a seat with an own pose, which does not turn with a turret, back to its original place.
---@return table|nil result { isBuilding } as Move, string|nil error
function VehicleSeats:RestoreSeat(p_Op, p_Args, p_Player)
	local s_Seat, s_Slots = self:Find(p_Args.vehicle, p_Args.seat)

	if s_Seat == nil then
		return nil, s_Slots
	end

	local s_Part = m_TurretOf(s_Slots, s_Seat) or s_Seat
	local s_Above = s_Slots[s_Part.parent]
	local s_Place = m_Vec3(GameplayEdits:StockValue(s_Part.target, 'Transform').trans)
	local s_By = (s_Above ~= nil and s_Above.world * s_Place or s_Place) - s_Part.world.trans

	table.insert(self.m_Poses, { player = p_Player.name, vehicle = p_Args.vehicle, row = m_RowOf(p_Args.vehicle, s_Seat), by = s_By,
		restore = p_Args.targets })

	return { isBuilding = true }
end

function VehicleSeats:OnEngineUpdate()
	local s_Poses = self.m_Poses
	self.m_Poses = {}

	for _, l_Pose in ipairs(s_Poses) do
		local s_Player = PlayerManager:GetPlayerByName(l_Pose.player)

		if s_Player ~= nil then
			local s_Place, s_By, s_Above = l_Pose.row.place, Vec3(l_Pose.by.x, l_Pose.by.y, l_Pose.by.z), l_Pose.row.above
			local s_Way = {}

			for l_Axis, l_Side in pairs({ x = s_Above.left, y = s_Above.up, z = s_Above.forward }) do
				s_Way[l_Axis] = s_Place[l_Axis] + s_By.x * l_Side.x + s_By.y * l_Side.y + s_By.z * l_Side.z
			end

			local s_Ok, s_Error = pcall(SeatPoses.Build, SeatPoses, s_Player, l_Pose.vehicle, l_Pose.row.seat, { place = s_Way, isMove = true,
				restore = l_Pose.restore })

			-- The edits of the author wait for the push.
			if not s_Ok then
				m_Logger:Error('Could not move the pose of a seat: ' .. tostring(s_Error))
				GameplayCatalog:PushTo(l_Pose.player, { event = 'seatPose', vehicle = l_Pose.vehicle, seat = l_Pose.row.seat, isMove = true,
					error = 'The server could not use the pose. Check the server log.' })
			end
		end
	end
end

---{ vehicle, seat, ownWeapon }: a seat in which the soldier uses his own weapon, or one like that of the driver.
---@return table|nil result { seat }, string|nil error
function VehicleSeats:SetKind(p_Op, p_Args, p_Player)
	local s_Seat, s_Slots, s_Seats = self:Find(p_Args.vehicle, p_Args.seat)

	if s_Seat == nil then
		return nil, s_Slots
	elseif s_Seat == s_Seats[1] then
		return nil, 'The first seat drives the vehicle, so its soldier cannot use his own weapon.'
	end

	local s_Holder = s_Slots[s_Seat.parent]

	if #m_Below(s_Slots, s_Holder, 'WeaponComponentData') > 0 then
		return nil, 'This seat has a gun. Remove the gun first.'
	elseif (s_Seat.type == 'SoldierEntryComponentData') == p_Args.ownWeapon then
		return { seat = s_Seat.target }
	end

	local s_New, s_Error, s_Copy = nil, nil, nil
	local s_Values = m_Values(p_Op, s_Seat.target, { 'EntryOrderNumber', 'EntryRadius', 'IsShielded' })
	local s_By = m_SitOf(m_RowOf(p_Args.vehicle, s_Seat)) - m_SitOf(m_RowOf(p_Args.vehicle, s_Seats[1]))

	if p_Args.ownWeapon then
		s_New, s_Error = m_New(p_Op, p_Args.vehicle, 'PartComponentData')
		s_Copy = s_New ~= nil and m_New(p_Op, p_Args.vehicle, 'SoldierEntryComponentData') or nil
		s_Values.Transform = m_ToValue(s_Seat.world * s_Slots[1].world:Inverse())

		for l_Field, l_Value in pairs(OWN_WEAPON) do
			s_Values[l_Field] = l_Value
		end

		for l_Field, l_Name in pairs(OWN_WEAPON_RECORDS) do
			local s_Record = ResourceManager:SearchForDataContainer(l_Name)
			s_Values[l_Field] = s_Record ~= nil and EbxEdits.Reference(s_Record) or nil
		end
	else
		s_New, s_Error, s_Copy = self:CopyView(p_Op, p_Args.vehicle, s_Slots, s_Seats, s_Seats[1])
	end

	if s_Copy == nil then
		return nil, s_Error
	end

	local s_Ok = nil
	s_Ok, s_Error = m_SetAll(p_Op, s_Copy, s_Values)

	if s_Ok and p_Args.ownWeapon then
		s_Ok, s_Error = p_Op:Set(s_New, 'Components', { s_Copy })
	end

	if s_Ok then
		s_Ok, s_Error = self:Connect(p_Op, p_Args.vehicle, { [s_Seat.target.instance] = s_Copy })
	end

	if s_Ok then
		s_Ok, s_Error = self:TakeAway(p_Op, p_Args.vehicle, s_Slots, s_Seats, s_Seat)
	end

	if s_Ok then
		s_Ok, s_Error = self:SetPart(p_Op, p_Args.vehicle, s_Slots[1].target, s_New)
	end

	if s_Ok and not p_Args.ownWeapon then
		-- From the place of the first seat to that of the old one.
		s_Ok, s_Error = self:Move(p_Op, p_Args.vehicle, s_Copy, s_By, p_Player)
	end

	return s_Ok and { seat = s_Copy, isBuilding = type(s_Ok) == 'table' and s_Ok.isBuilding } or nil, s_Error
end

---{ vehicle, camera, isOn }: whether a view can zoom.
function VehicleSeats:SetZoom(p_Op, p_Args)
	local s_Camera, s_Error = p_Op:Own(p_Args.vehicle, p_Args.camera)

	if s_Camera == nil then
		return nil, s_Error
	end

	local s_Values = { AlternateViewEnabled = p_Args.isOn }

	if p_Args.isOn and CameraComponentData(EbxEdits.Find(s_Camera)).alternateView == nil then
		s_Values.AlternateView, s_Error = m_New(p_Op, p_Args.vehicle, 'AlternateCameraViewData')

		local s_Ok = s_Values.AlternateView

		if s_Ok then
			s_Ok, s_Error = m_SetAll(p_Op, s_Values.AlternateView, ZOOM)
		end

		if s_Ok then
			-- The display stays the same.
			s_Ok, s_Error = p_Op:Set(s_Values.AlternateView, 'Hud', p_Op:Get(p_Op:Get(s_Camera, 'Camera'), 'Hud'))
		end

		if not s_Ok then
			return nil, s_Error
		end
	end

	return m_SetAll(p_Op, s_Camera, s_Values)
end

---The same for all players: no upgrade gives this view its zoom any more.
function VehicleSeats:SetZoomForAll(p_Op, p_Args)
	local s_Camera, s_Error = p_Op:Own(p_Args.vehicle, p_Args.camera)

	if s_Camera == nil then
		return nil, s_Error
	end

	local s_Field = AssetFactory.NameHash('AlternateViewEnabled')
	local s_All = self:Wires(p_Op, p_Args.vehicle)
	local s_Wires = {}

	for _, l_Wire in ipairs(s_All) do
		if l_Wire.Target.instance ~= s_Camera.instance or l_Wire.TargetFieldId ~= s_Field then
			table.insert(s_Wires, l_Wire)
		end
	end

	if #s_Wires < #s_All then
		local s_Ok = nil
		s_Ok, s_Error = self:SetWires(p_Op, p_Args.vehicle, s_Wires)

		if not s_Ok then
			return nil, s_Error
		end
	end

	return self:SetZoom(p_Op, p_Args)
end

---The part of a vehicle that shows the thermal picture.
local function m_Thermal(p_Entity)
	for _, l_Object in ipairs(p_Entity.components) do
		if l_Object:Is('LogicReferenceObjectData') then
			local s_Blueprint = LogicReferenceObjectData(l_Object).blueprint

			if s_Blueprint ~= nil and s_Blueprint.name:lower() == THERMAL:lower() then
				return EbxEdits.Reference(l_Object)
			end
		end
	end
end

---A part of a vehicle that shows something over the view of a player.
---@return table|nil display, string|nil error
local function m_NewDisplay(p_Op, p_Vehicle, p_Prefab)
	local s_Prefab = ResourceManager:SearchForDataContainer(p_Prefab)

	if s_Prefab == nil then
		return nil, 'No vehicle of this level has this display.'
	end

	local s_Display, s_Error = VehicleParts:New(p_Op, p_Vehicle, 'LogicReferenceObjectData', { Blueprint = EbxEdits.Reference(s_Prefab),
		IsPropertyConnectionTarget = Realm.Realm_ClientAndServer })

	if s_Display == nil then
		return nil, s_Error
	end

	local s_Entity = EbxEdits.Reference(VehicleBlueprint(EbxEdits.Find(p_Vehicle)).object)
	local s_Ok = nil
	s_Ok, s_Error = p_Op:Insert(p_Op:Own(p_Vehicle, s_Entity), 'Components', s_Display)

	return s_Ok and s_Display or nil, s_Error
end

---{ vehicle, camera, isOn }: whether the zoomed view shows heat.
function VehicleSeats:SetThermal(p_Op, p_Args)
	local s_Camera, s_Error = p_Op:Own(p_Args.vehicle, p_Args.camera)

	if s_Camera == nil then
		return nil, s_Error
	end

	local s_Entity = VehicleEntityData(VehicleBlueprint(EbxEdits.Find(p_Args.vehicle)).object)
	local s_Thermal = m_Thermal(s_Entity)

	if s_Thermal == nil then
		if not p_Args.isOn then
			return true
		end

		s_Thermal, s_Error = m_NewDisplay(p_Op, p_Args.vehicle, THERMAL)
	end

	if s_Thermal == nil then
		return nil, s_Error
	end

	-- The prefab shows its screen while CameraActive is set, and heat on it with FLIRActive. A stock tank has its screen
	-- also without zoom.
	local s_Zoomed = AssetFactory.NameHash('AlternateViewEnabledOut')
	local s_Missing = p_Args.isOn and { [AssetFactory.NameHash('CameraActive')] = true, [AssetFactory.NameHash('FLIRActive')] = true } or {}
	local s_All = self:Wires(p_Op, p_Args.vehicle)
	local s_Wires = {}

	for _, l_Wire in ipairs(s_All) do
		local s_IsThermal = false

		for _, l_End in ipairs(l_Wire.Source.instance == s_Camera.instance and m_Ends(s_All, l_Wire) or {}) do
			if l_End.Target.instance == s_Thermal.instance then
				s_IsThermal = true
				s_Missing[l_End.TargetFieldId] = nil
			end
		end

		if p_Args.isOn or not s_IsThermal or l_Wire.SourceFieldId ~= s_Zoomed then
			table.insert(s_Wires, l_Wire)
		end
	end

	for l_Field in pairs(s_Missing) do
		table.insert(s_Wires, { Source = s_Camera, Target = s_Thermal, SourceFieldId = s_Zoomed, TargetFieldId = l_Field })
	end

	return self:SetWires(p_Op, p_Args.vehicle, s_Wires)
end

---{ vehicle, camera, sight }: a name of SIGHTS, 'none', or nil for the sight that the view had first.
---The note '@sight' of the camera has { name, wires }, with the connections to the first sight.
function VehicleSeats:SetSight(p_Op, p_Args)
	local s_Camera, s_Error = p_Op:Own(p_Args.vehicle, p_Args.camera)

	if s_Camera == nil then
		return nil, s_Error
	end

	local s_All = self:Wires(p_Op, p_Args.vehicle)
	local s_Wires = {}
	local s_Taken = {}

	for _, l_Wire in ipairs(s_All) do
		local s_IsSight = false

		for _, l_End in ipairs(l_Wire.Source.instance == s_Camera.instance and m_Ends(s_All, l_Wire) or {}) do
			s_IsSight = s_IsSight or m_IsSight(l_End.Target)
		end

		table.insert(s_IsSight and s_Taken or s_Wires, l_Wire)
	end

	local s_Note = GameplayEdits:NoteValue(s_Camera, SIGHT_NOTE)
	local s_First = s_Note ~= nil and s_Note.wires or s_Taken

	if p_Args.sight == nil then
		for _, l_Wire in ipairs(s_First) do
			table.insert(s_Wires, l_Wire)
		end
	elseif SIGHTS[p_Args.sight] ~= nil then
		local s_Display = nil

		for _, l_Display in ipairs(m_Made(p_Args.vehicle, m_IsSight)) do
			if not m_IsConnected(s_Wires, l_Display) then
				s_Display = l_Display
			end
		end

		if s_Display == nil then
			s_Display, s_Error = m_NewDisplay(p_Op, p_Args.vehicle, CROSSHAIR)
		end

		if s_Display == nil then
			return nil, s_Error
		end

		table.insert(s_Wires, { Source = s_Camera, Target = s_Display, SourceFieldId = AssetFactory.NameHash('ActiveForLocalPlayer'),
			TargetFieldId = SIGHTS[p_Args.sight] })
	end

	local s_Ok = nil
	s_Ok, s_Error = p_Op:Note(s_Camera, SIGHT_NOTE, p_Args.sight ~= nil and { name = p_Args.sight, wires = s_First } or nil)

	if not s_Ok then
		return nil, s_Error
	end

	return self:SetWires(p_Op, p_Args.vehicle, s_Wires)
end

-- ---------------------------------------------------------------------------------------------
-- Guns

---Makes the gun p_Gun shoot like the gun p_From of any vehicle.
local function m_SetGun(p_Op, p_Gun, p_From)
	if p_From == nil or p_Op:Type(p_From) ~= 'WeaponComponentData' then
		return nil, 'This level does not have this gun.'
	end

	for _, l_Field in ipairs(GUN_FIELDS) do
		-- Without a value the field has no reference.
		local s_Value, s_Error = p_Op:Get(p_From, l_Field)
		local s_Change = nil

		if s_Error == nil then
			s_Change, s_Error = p_Op:Set(p_Gun, l_Field, s_Value == nil and EbxEdits.NULL_REFERENCE or s_Value)
		end

		if s_Change == nil then
			return nil, s_Error
		end
	end

	return true
end

---{ vehicle, gun, from }
function VehicleSeats:SetGun(p_Op, p_Args)
	local s_Gun, s_Error = p_Op:Own(p_Args.vehicle, p_Args.gun)

	if s_Gun == nil then
		return nil, s_Error
	end

	return m_SetGun(p_Op, s_Gun, p_Args.from)
end

---Puts a gun below a new filter, so that it fires in one weapon choice only.
---@return table|nil filter, string|nil error
local function m_NewChoice(p_Op, p_Vehicle, p_Gun, p_Choice)
	local s_Filter, s_Error = m_New(p_Op, p_Vehicle, 'StanceFilterComponentData')
	local s_Ok = s_Filter

	if s_Ok then
		s_Ok, s_Error = m_SetAll(p_Op, s_Filter, { ValidStances = { p_Choice }, StanceChangeTime = SWITCH_TIME, Components = { p_Gun } })
	end

	return s_Ok and s_Filter or nil, s_Error
end

---Gives a seat one more weapon choice, and its first guns the first one.
---@return integer|nil choice, string|nil error
function VehicleSeats:AddChoice(p_Op, p_Vehicle, p_Slots, p_Seats, p_Seat)
	local s_Seat, s_Error = p_Op:Own(p_Vehicle, p_Seat.target)

	if s_Seat == nil then
		return nil, s_Error
	end

	local s_HasChoices = p_Op:Get(s_Seat, 'StancesEnabled')
	local s_Choice = s_HasChoices and p_Op:Get(s_Seat, 'NumberOfStances') or 1

	if s_Choice >= CHOICES then
		return nil, 'A seat can have five weapon choices. Remove a gun first.'
	end

	local s_Holder = p_Slots[p_Seat.parent]
	local s_Ok = nil
	s_Ok, s_Error = m_SetAll(p_Op, s_Seat, { StancesEnabled = true, NumberOfStances = s_Choice + 1 })

	for _, l_Gun in ipairs(s_HasChoices and {} or m_Below(p_Slots, s_Holder, 'WeaponComponentData')) do
		local s_Firing = WeaponComponentData(EbxEdits.Find(l_Gun.target)).weaponFiring

		if s_Ok and s_Firing ~= nil and WeaponFiringData(s_Firing).primaryFire.fireLogic.fireInputAction == EntryInputActionEnum.EIAFire then
			local s_Gun, s_Above = p_Op:Own(p_Vehicle, l_Gun.target), p_Op:Own(p_Vehicle, p_Slots[l_Gun.parent].target)
			local s_Filter = nil
			s_Filter, s_Error = m_NewChoice(p_Op, p_Vehicle, s_Gun, 0)
			s_Ok = s_Filter

			if s_Ok then
				s_Ok, s_Error = p_Op:Set(s_Above, ('Components[%d]'):format(p_Op:Find(s_Above, 'Components', s_Gun)), s_Filter)
			end
		end
	end

	-- Every choice needs a camera.
	for i, l_Camera in ipairs(self:Cameras(p_Slots, p_Seats, p_Seat)) do
		for _, l_Field in ipairs(CAMERA_CHOICES) do
			local s_Choices = p_Op:Get(l_Camera.target, l_Field)

			if not s_HasChoices and i == 1 and #s_Choices == 0 and l_Field == CAMERA_CHOICES[1] then
				s_Choices = { 0 }
			end

			if s_Ok and s_Choices[1] == 0 then
				table.insert(s_Choices, s_Choice)
				s_Ok, s_Error = m_SetOwn(p_Op, p_Vehicle, l_Camera.target, l_Field, s_Choices)
			end
		end
	end

	return s_Ok and s_Choice or nil, s_Error
end

---The seat that a gun belongs to.
local function m_SeatOf(p_Slots, p_Seats, p_Gun)
	local s_Above = p_Slots[p_Gun.parent]

	while s_Above ~= nil do
		for _, l_Seat in ipairs(p_Seats) do
			if p_Slots[l_Seat.parent] == s_Above then
				return l_Seat
			end
		end

		s_Above = p_Slots[s_Above.parent]
	end
end

---{ vehicle, gun or seat, from, isChoice }: a second gun beside a gun, or a gun that shoots ahead for a seat without one.
---With isChoice the player changes between the guns, else they fire together.
---@return table|nil result { gun }, string|nil error
function VehicleSeats:AddGun(p_Op, p_Args)
	local s_Slot, s_Slots, s_Seats = self:Find(p_Args.vehicle, p_Args.gun or p_Args.seat)

	if s_Slot == nil then
		return nil, s_Slots
	elseif s_Slot.type == 'SoldierEntryComponentData' then
		return nil, 'In this seat the soldier uses his own weapon. Give the gun to another seat.'
	end

	local s_Gun, s_Error, s_Copies = nil, nil, {}
	local s_Above = s_Slot

	if p_Args.gun ~= nil then
		s_Gun, s_Error = self:CopyPart(p_Op, p_Args.vehicle, s_Slot.target, s_Copies)
		s_Above = s_Slots[s_Slot.parent]

		if s_Gun ~= nil and not p_Args.isChoice then
			-- Shells that leave from one place at one time hit each other and destroy the vehicle.
			local s_Place = p_Op:Get(s_Gun, 'Transform')
			s_Place.trans.x = s_Place.trans.x + BARREL_GAP * #m_Below(s_Slots, s_Above, 'WeaponComponentData')
			local s_Done = nil
			s_Done, s_Error = p_Op:Set(s_Gun, 'Transform', s_Place)
			s_Gun = s_Done and s_Gun
		end
	else
		s_Gun, s_Error = m_New(p_Op, p_Args.vehicle, 'WeaponComponentData')
	end

	local s_Ok, s_New = s_Gun, s_Gun

	if s_Ok then
		s_Ok, s_Error = self:Connect(p_Op, p_Args.vehicle, s_Copies)
	end

	if s_Ok then
		s_Ok, s_Error = m_SetGun(p_Op, s_Gun, p_Args.from)
	end

	if s_Ok and p_Args.isChoice and p_Args.gun ~= nil then
		local s_Choice = nil
		s_Choice, s_Error = self:AddChoice(p_Op, p_Args.vehicle, s_Slots, s_Seats, m_SeatOf(s_Slots, s_Seats, s_Slot) or s_Seats[1])

		if s_Choice ~= nil then
			s_New, s_Error = m_NewChoice(p_Op, p_Args.vehicle, s_Gun, s_Choice)
			s_Ok = s_New
			-- Beside the filter of the old gun, not below it.
			s_Above = s_Above.type == 'StanceFilterComponentData' and s_Slots[s_Above.parent] or s_Above
		else
			s_Ok = nil
		end
	end

	if s_Ok then
		s_Ok, s_Error = self:SetPart(p_Op, p_Args.vehicle, s_Above.target, s_New)
	end

	if s_Ok then
		s_Ok, s_Error = VehicleKick:Copy(p_Op, p_Args.vehicle, s_Copies)
	end

	return s_Ok and { gun = s_Gun } or nil, s_Error
end

---{ vehicle, gun, count }: the barrels of a gun fire in turn. A new one is beside the last one.
function VehicleSeats:SetBarrels(p_Op, p_Args)
	local s_Gun, s_Slots = self:Find(p_Args.vehicle, p_Args.gun)

	if s_Gun == nil then
		return nil, s_Slots
	end

	local s_Barrels = {}
	local s_Place = m_ToValue(LinearTransform(Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1), Vec3(0, 0, 0)))

	for _, l_Barrel in ipairs(m_Below(s_Slots, s_Gun, 'ChildBarrelComponentData')) do
		table.insert(s_Barrels, l_Barrel.target)
		s_Place = p_Op:Get(l_Barrel.target, 'Transform')
	end

	for i = #s_Barrels, p_Args.count + 1, -1 do
		local s_Ok, s_Error = self:SetPart(p_Op, p_Args.vehicle, s_Gun.target, nil, s_Barrels[i])

		if not s_Ok then
			return nil, s_Error
		end
	end

	for i = #s_Barrels + 1, p_Args.count do
		-- A gun without barrels fires from its own place.
		s_Place.trans.x = i == 1 and 0 or s_Place.trans.x + BARREL_GAP

		local s_Barrel, s_Error = m_New(p_Op, p_Args.vehicle, 'ChildBarrelComponentData', s_Place)
		local s_Ok = s_Barrel

		if s_Ok then
			s_Ok, s_Error = self:SetPart(p_Op, p_Args.vehicle, s_Gun.target, s_Barrel)
		end

		if not s_Ok then
			return nil, s_Error
		end
	end

	return true
end

---{ vehicle, body, isOn }: whether a gun looks no lower than straight ahead over the back of the vehicle. body is the
---record that turns it up and down.
function VehicleSeats:SetClear(p_Op, p_Args)
	local s_Body, s_Error = p_Op:Own(p_Args.vehicle, p_Args.body)

	if s_Body == nil then
		return nil, s_Error
	end

	local s_Limits = { 'AngularConstraintMin', 'AngularConstraintMax' }

	if not p_Args.isOn then
		local s_Values = m_Values(p_Op, p_Op:Get(s_Body, 'ExtendedConstraints'), s_Limits)
		local s_Ok = nil
		s_Ok, s_Error = m_SetAll(p_Op, s_Body, s_Values)

		if s_Ok then
			s_Ok, s_Error = p_Op:Set(s_Body, 'ExtendedConstraints', EbxEdits.NULL_REFERENCE)
		end

		return s_Ok, s_Error
	end

	local s_Ahead = nil
	s_Ahead, s_Error = m_New(p_Op, p_Args.vehicle, 'ExtendedConstraintsData')
	local s_Ok = s_Ahead

	if s_Ok then
		s_Ok, s_Error = m_SetAll(p_Op, s_Ahead, m_Values(p_Op, s_Body, s_Limits))
	end

	if s_Ok then
		s_Ok, s_Error = m_SetAll(p_Op, s_Ahead, CLEAR)
	end

	if s_Ok then
		s_Ok, s_Error = m_SetAll(p_Op, s_Body, { ExtendedConstraints = s_Ahead, AngularConstraintMax = 0 })
	end

	return s_Ok, s_Error
end

---Takes a part away that { vehicle, [p_Key] } names.
function VehicleSeats:Remove(p_Op, p_Args, p_Key)
	local s_Slot, s_Slots = self:Find(p_Args.vehicle, p_Args[p_Key])

	if s_Slot == nil then
		return nil, s_Slots
	end

	return self:SetPart(p_Op, p_Args.vehicle, s_Slots[s_Slot.parent].target, nil, s_Slot.target)
end

---{ vehicle, gun }. Its weapon choice goes with it, and the later ones move up.
function VehicleSeats:RemoveGun(p_Op, p_Args)
	local s_Gun, s_Slots, s_Seats = self:Find(p_Args.vehicle, p_Args.gun)
	local s_Filter = s_Gun ~= nil and s_Slots[s_Gun.parent] or nil
	local s_Ok, s_Error = self:Remove(p_Op, p_Args, 'gun')

	if s_Ok then
		s_Ok, s_Error = VehicleKick:Clean(p_Op, p_Args.vehicle)
	end

	if s_Ok == nil or s_Filter == nil or s_Filter.type ~= 'StanceFilterComponentData' or
		#m_Below(s_Slots, s_Filter, 'WeaponComponentData') > 1 then
		return s_Ok, s_Error
	end

	local s_Seat = m_SeatOf(s_Slots, s_Seats, s_Filter)

	if s_Seat == nil then
		return s_Ok, s_Error
	end

	local s_Choice = p_Op:Get(s_Filter.target, 'ValidStances[0]')
	local s_Gone, s_Lists = {}, {}

	for _, l_Filter in ipairs(m_Below(s_Slots, s_Slots[s_Seat.parent], 'StanceFilterComponentData')) do
		if p_Op:Get(l_Filter.target, 'ValidStances[0]') ~= s_Choice then
			table.insert(s_Lists, { target = l_Filter.target, field = 'ValidStances' })
		elseif l_Filter == s_Filter or #m_Below(s_Slots, l_Filter, 'WeaponComponentData') == 0 then
			table.insert(s_Gone, l_Filter)
		else
			-- Another gun has the same choice, for example with an upgrade.
			s_Gone, s_Lists = { s_Filter }, nil
			break
		end
	end

	for _, l_Filter in ipairs(s_Gone) do
		if s_Ok then
			s_Ok, s_Error = self:SetPart(p_Op, p_Args.vehicle, s_Slots[l_Filter.parent].target, nil, l_Filter.target)
		end
	end

	if s_Lists == nil then
		return s_Ok, s_Error
	end

	for _, l_Camera in ipairs(m_Below(s_Slots, s_Slots[s_Seat.parent], 'CameraComponentData')) do
		for _, l_Field in ipairs(CAMERA_CHOICES) do
			table.insert(s_Lists, { target = l_Camera.target, field = l_Field })
		end
	end

	for _, l_List in ipairs(s_Lists) do
		local s_Old, s_New = p_Op:Get(l_List.target, l_List.field), {}

		for _, l_Choice in ipairs(s_Old) do
			if l_Choice ~= s_Choice then
				table.insert(s_New, l_Choice > s_Choice and l_Choice - 1 or l_Choice)
			end
		end

		-- A camera only for this choice is gone with its filter.
		if s_Ok and #s_New > 0 and table.concat(s_New, ' ') ~= table.concat(s_Old, ' ') then
			s_Ok, s_Error = m_SetOwn(p_Op, p_Args.vehicle, l_List.target, l_List.field, s_New)
		end
	end

	if s_Ok then
		local s_Count = p_Op:Get(s_Seat.target, 'NumberOfStances')
		s_Ok, s_Error = m_SetOwn(p_Op, p_Args.vehicle, s_Seat.target, 'NumberOfStances', math.max(s_Count - 1, 1))
	end

	return s_Ok, s_Error
end

-- ---------------------------------------------------------------------------------------------
-- Exits

---{ vehicle, transform in the space of the vehicle }: a point where people get out.
---@return table|nil result { exit }, string|nil error
function VehicleSeats:AddExit(p_Op, p_Args)
	local s_Slots, s_Error = self:Read(p_Args.vehicle)

	if s_Slots == nil then
		return nil, s_Error
	end

	-- The body is the first part.
	local s_Exit = nil
	s_Exit, s_Error = m_New(p_Op, p_Args.vehicle, 'VehicleExitPointComponentData', p_Args.transform)

	local s_Ok = s_Exit

	if s_Ok then
		s_Ok, s_Error = self:SetPart(p_Op, p_Args.vehicle, s_Slots[1].target, s_Exit)
	end

	return s_Ok and { exit = s_Exit } or nil, s_Error
end

VehicleSeats = VehicleSeats()

return VehicleSeats
