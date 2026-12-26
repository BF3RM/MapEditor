---@class VehicleParts
---What the editor needs to build a part into a vehicle, such as an engine.
VehicleParts = class 'VehicleParts'

local EbxEdits = require '__shared/EbxEdits'

---Every part of the vehicle that is not taken away, by its type.
function VehicleParts:Of(p_Vehicle, p_Type)
	local s_Found = {}

	for _, l_Slot in ipairs(VehicleReceive:Slots(p_Vehicle, function(_, p_Component) return p_Component.transform end)) do
		if EbxEdits.IsA(_G[l_Slot.type].typeInfo, p_Type) then
			table.insert(s_Found, l_Slot.target)
		end
	end

	return s_Found
end

---Asks a new vehicle of this kind something and takes it away again, for what no record says.
---@param p_Ask fun(p_Vehicle: Entity): any
---@return any|nil answer, string|nil error
function VehicleParts:Probe(p_Vehicle, p_Ask)
	local s_Blueprint, s_Error = VehicleRecords:Find(p_Vehicle)

	if s_Blueprint == nil then
		return nil, s_Error
	end

	local s_New = VehiclePlay.NewVehicle(s_Blueprint, LinearTransform(Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1), Vec3(0, 900, 0)))

	if s_New == nil then
		return nil, 'The game could not make this vehicle.'
	end

	local s_Answer = p_Ask(s_New)
	s_New:Destroy()

	return s_Answer
end

---An entry for a record that belongs to the vehicle, with values that are its own and no changes of the author.
---@param ... table<string, any> field -> value
---@return table|nil entry, string|nil error
function VehicleParts:Entry(p_Op, p_Vehicle, p_Type, ...)
	local s_Instance = tostring(p_Vehicle.instance):lower()
	local s_Entry, s_Error = GameplayEdits:NewEntry(p_Type, p_Vehicle.partition, nil, s_Instance, p_Op.m_Author)

	if s_Entry == nil then
		return nil, s_Error
	end

	s_Entry.vehicle = { partition = p_Vehicle.partition, instance = s_Instance }
	GameplayEdits:KeepValues(s_Entry)

	for _, l_Values in ipairs({ ... }) do
		for l_Field, l_Value in pairs(l_Values) do
			table.insert(s_Entry.records, { op = 'set', target = { partition = s_Entry.partition, instance = s_Entry.instance },
				path = GameplayEdits.PathOf(l_Field), value = l_Value })
		end
	end

	return s_Entry
end

---Adds a record of an entry.
---@return table|nil target, string|nil error
function VehicleParts:New(p_Op, ...)
	local s_Record, s_Error = p_Op:Add(self:Entry(p_Op, ...))

	return s_Record ~= nil and { partition = s_Record.partition, instance = s_Record.instance } or nil, s_Error
end

---Sets fields of the vehicle's own records.
---@param p_Changes table[] { target, field, value }
---@return boolean|nil ok, string|nil error
function VehicleParts:Set(p_Op, p_Vehicle, p_Changes)
	for _, l_Change in ipairs(p_Changes) do
		local s_Own, s_Error = p_Op:Own(p_Vehicle, l_Change[1])
		local s_Done = nil

		if s_Own ~= nil then
			s_Done, s_Error = p_Op:Set(s_Own, l_Change[2], l_Change[3])
		end

		if s_Done == nil then
			return nil, s_Error
		end
	end

	return true
end

---The fields of a switch that adds parts, with the lists that hold them.
---@param p_Changes table[] { target, field }
---@return table[] targets { partition, instance, field }
function VehicleParts:Targets(p_Vehicle, p_Changes)
	local s_Targets = {}

	local function Add(p_Record, p_Field)
		table.insert(s_Targets, { partition = p_Record.partition, instance = p_Record.instance, field = p_Field })
	end

	for _, l_Change in ipairs(p_Changes) do
		Add(l_Change[1], l_Change[2])
	end

	Add(VehicleRecords:Records(p_Vehicle, 'ChassisComponentData')[1], 'Components')
	Add(VehicleRecords:Records(p_Vehicle, 'VehicleEntityData')[1], 'RuntimeComponentCount')

	return s_Targets
end

---Sets fields that belong together with parts that were added or taken away. The copies of the vehicle have their own parts, so
---they do not follow it here.
---@param p_Changes table[] { target, field, value }
---@return boolean|nil ok, string|nil error
function VehicleParts:Rebuild(p_Op, p_Vehicle, p_Changes)
	p_Op.m_IsForOneWeapon = true
	local s_Ok, s_Error = self:Set(p_Op, p_Vehicle, p_Changes)
	p_Op.m_IsForOneWeapon = false

	return s_Ok, s_Error
end

---The vehicle that a copy was made from, nil for one of the game.
function VehicleParts:SourceOf(p_Vehicle)
	local s_Copy = GameplayEdits.m_Copies[tostring(p_Vehicle.instance):lower()]

	return s_Copy ~= nil and { partition = s_Copy.sourcePartition, instance = s_Copy.source } or nil
end

---True for a record that a page of the editor made, not for a copy of one of the game or for what the author added to the graph.
function VehicleParts:IsNew(p_Record)
	local s_Copy = GameplayEdits.m_Copies[p_Record.instance]

	while s_Copy ~= nil and not s_Copy.entry.isOfGraph do
		if s_Copy.source == nil then
			return true
		end

		s_Copy = GameplayEdits.m_Copies[s_Copy.source]
	end

	return false
end

---Gives a vehicle again the parts and values that it was made with, after a switch.
---@param p_Changes table[] { target, field }: what the switch writes besides the parts
---@param p_IsIts fun(p_Part: table): boolean true for a part of the switch
---@return boolean|nil ok, string|nil error
function VehicleParts:TakeBack(p_Op, p_Vehicle, p_Changes, p_IsIts)
	local s_Chassis = VehicleRecords:Records(p_Vehicle, 'ChassisComponentData')[1]
	local s_Now = GameplayEdits:CurrentValue(s_Chassis, 'Components')
	local s_IsThere, s_IsStock, s_Parts = {}, {}, {}
	local s_Changes = {}

	for _, l_Part in ipairs(s_Now) do
		s_IsThere[l_Part.instance] = true
	end

	for _, l_Part in ipairs(GameplayEdits:StockValue(s_Chassis, 'Components')) do
		s_IsStock[l_Part.instance] = true

		if s_IsThere[l_Part.instance] or p_IsIts(l_Part) then
			table.insert(s_Parts, l_Part)
		end
	end

	-- Other parts that the author added or took away stay so.
	for _, l_Part in ipairs(s_Now) do
		if not s_IsStock[l_Part.instance] and not p_IsIts(l_Part) then
			table.insert(s_Parts, l_Part)
		end
	end

	for _, l_Change in ipairs(p_Changes) do
		table.insert(s_Changes, { l_Change[1], l_Change[2], GameplayEdits:StockValue(l_Change[1], l_Change[2]) })
	end

	table.insert(s_Changes, { s_Chassis, 'Components', s_Parts })
	local s_Ok, s_Error = self:Rebuild(p_Op, p_Vehicle, s_Changes)

	if not s_Ok then
		return nil, s_Error
	end

	return VehicleSeats:Count(p_Op, p_Vehicle)
end

VehicleParts = VehicleParts()

return VehicleParts
