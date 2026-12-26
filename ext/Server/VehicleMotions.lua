---@class VehicleMotions
---The parts of a vehicle that the game moves by itself, such as the gear of a jet or the belt of a machine gun.
---
---Such a motion says where in the vehicle a part is at each moment, so a part that the author has moved jumps back to its old
---place when the motion starts. A record between the two turns the places of the motion into those of the moved part.
VehicleMotions = class 'VehicleMotions'

local AssetFactory = require '__shared/Modules/AssetFactory'
local EbxEdits = require '__shared/EbxEdits'

local WIRES = 'PropertyConnections'
local MOVER = 'TransformMultiplierEntityData'
local TRANSFORM, IN, OUT = AssetFactory.NameHash('Transform'), AssetFactory.NameHash('In1'), AssetFactory.NameHash('Out')
local NOT_MOVED = { left = { x = 1, y = 0, z = 0 }, up = { x = 0, y = 1, z = 0 }, forward = { x = 0, y = 0, z = 1 }, trans = { x = 0, y = 0, z = 0 } }

---@param p_By table what comes after the motion
---@return table|nil mover, string|nil error
local function m_NewMover(p_Op, p_Vehicle, p_By)
	local s_Mover, s_Error = VehicleParts:New(p_Op, p_Vehicle, MOVER, { In2 = p_By, Realm = Realm.Realm_ClientAndServer,
		IsPropertyConnectionTarget = Realm.Realm_ClientAndServer })
	local s_Ok = s_Mover

	if s_Ok then
		s_Ok, s_Error = p_Op:Own(p_Vehicle, VehicleRecords:Records(p_Vehicle, 'VehicleEntityData')[1])
	end

	if s_Ok then
		s_Ok, s_Error = p_Op:Insert(s_Ok, 'Components', s_Mover)
	end

	return s_Ok and s_Mover or nil, s_Error
end

---True when a property connection moves a part. That of the steering wheel does not count, because the game puts it into the
---hands of the driver.
local function m_IsMotion(p_Wire)
	local s_Target = p_Wire.TargetFieldId == TRANSFORM and EbxEdits.Find(p_Wire.Target) or nil

	return s_Target ~= nil and s_Target:Is('ComponentData') and not EbxEdits.Find(p_Wire.Source):Is('AnimatedDriverEntityData')
end

local function m_Key(p_Source, p_SourceFieldId, p_Part)
	return ('%s %d %s'):format(p_Source.instance, p_SourceFieldId, p_Part.instance)
end

---The wires into Transform that the game has in the vehicle of a partition.
---@return table<string, boolean> wires by m_Key
local function m_GameWires(p_Partition)
	local s_Vehicle = ResourceManager:FindDatabasePartition(EbxEdits.ToGuid(p_Partition)).primaryInstance
	local s_Wires = {}

	for _, l_Wire in ipairs(GameplayEdits:StockValue(EbxEdits.Reference(s_Vehicle), WIRES) or {}) do
		if l_Wire.TargetFieldId == TRANSFORM then
			s_Wires[m_Key(l_Wire.Source, l_Wire.SourceFieldId, l_Wire.Target)] = true
		end
	end

	return s_Wires
end

---The motions of the game among the wires of a vehicle. A wire of the author already has the place that he wants.
---@return table[] motions { wire, intoMover = the wire from the motion to the record between the two, nil without one }
local function m_Motions(p_Wires)
	local s_IntoMover, s_GameWires, s_Motions = {}, {}, {}

	for _, l_Wire in ipairs(p_Wires) do
		if l_Wire.TargetFieldId == IN and VehicleParts:IsNew(l_Wire.Target) and EbxEdits.Find(l_Wire.Target):Is(MOVER) then
			s_IntoMover[l_Wire.Target.instance] = l_Wire
		end
	end

	for _, l_Wire in ipairs(p_Wires) do
		if m_IsMotion(l_Wire) then
			local s_Motion = s_IntoMover[l_Wire.Source.instance] or l_Wire
			-- A part from another vehicle can bring its motion.
			local s_Part = GameplayEdits:OriginalOf(l_Wire.Target)
			s_GameWires[s_Part.partition] = s_GameWires[s_Part.partition] or m_GameWires(s_Part.partition)

			if s_GameWires[s_Part.partition][m_Key(GameplayEdits:OriginalOf(s_Motion.Source), s_Motion.SourceFieldId, s_Part)] then
				table.insert(s_Motions, { wire = l_Wire, intoMover = s_IntoMover[l_Wire.Source.instance] })
			end
		end
	end

	return s_Motions
end

---How far the author moved a part.
---@return table|nil by, nil when it is where the game has it
local function m_MovedBy(p_Op, p_Part)
	local s_Stock = GameplayEdits:GameValue(p_Part, 'Transform')
	local s_Now = p_Op:Get(p_Part, 'Transform')

	if EbxEdits.SameValue(s_Stock, s_Now) then
		return nil
	end

	return AssetFactory.TransformToTable(AssetFactory.TableToTransform(s_Stock):Inverse() * AssetFactory.TableToTransform(s_Now))
end

---The parts that move by themselves.
---@return table<string, boolean> parts by guid
function VehicleMotions:Parts(p_Vehicle)
	local s_Parts = {}

	for _, l_Motion in ipairs(m_Motions(GameplayEdits:CurrentValue(p_Vehicle, WIRES))) do
		s_Parts[l_Motion.wire.Target.instance] = true
	end

	return s_Parts
end

---Call it after an edit that moves parts.
---@return boolean|nil ok, string|nil error
function VehicleMotions:Fit(p_Op, p_Vehicle)
	local s_Wires, s_New, s_IsFit = p_Op:Get(p_Vehicle, WIRES), {}, {}

	for _, l_Motion in ipairs(m_Motions(s_Wires)) do
		local s_Wire, s_Motion, s_By = l_Motion.wire, l_Motion.intoMover, m_MovedBy(p_Op, l_Motion.wire.Target)
		local s_Ok, s_Error = true, nil

		-- The copy of a part has the mover of the first one.
		if s_Motion ~= nil and not s_IsFit[s_Wire.Source.instance] then
			s_IsFit[s_Wire.Source.instance] = true
			s_Ok, s_Error = p_Op:Set(s_Wire.Source, 'In2', s_By or NOT_MOVED)
		elseif s_Motion ~= nil or s_By ~= nil then
			s_Ok, s_Error = m_NewMover(p_Op, p_Vehicle, s_By or NOT_MOVED)
			s_Motion = s_Motion or s_Wire
			table.insert(s_New, { Source = s_Motion.Source, SourceFieldId = s_Motion.SourceFieldId, Target = s_Ok, TargetFieldId = IN })
			s_Wire.Source, s_Wire.SourceFieldId = s_Ok, OUT
		end

		if not s_Ok then
			return nil, s_Error
		end
	end

	if #s_New == 0 then
		return true
	end

	table.move(s_New, 1, #s_New, #s_Wires + 1, s_Wires)

	return p_Op:Set(p_Vehicle, WIRES, s_Wires)
end

VehicleMotions = VehicleMotions()

return VehicleMotions
