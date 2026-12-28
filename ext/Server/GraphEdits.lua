---@class GraphEdits
---Edits of the graph of a vehicle: its objects, its parts and the wires between them. They change every vehicle of its kind.
GraphEdits = class 'GraphEdits'

local AssetFactory = require '__shared/Modules/AssetFactory'
local EbxEdits = require '__shared/EbxEdits'

local FIELDS = { event = 'EventConnections', property = 'PropertyConnections', link = 'LinkConnections' }
-- What the target of a wire needs, or the game does not give it anything.
local TARGET_FLAGS = { event = 'IsEventConnectionTarget', property = 'IsPropertyConnectionTarget', link = 'IsEventConnectionTarget' }

local BOTH, CLIENT, SERVER = Realm.Realm_ClientAndServer, Realm.Realm_Client, Realm.Realm_Server
-- How an event gets from where its source runs to where its target runs. A wire that is not here never does anything.
local ROUTES = {
	[BOTH] = {
		[BOTH] = EventConnectionTargetType.EventConnectionTargetType_ClientAndServer,
		[CLIENT] = EventConnectionTargetType.EventConnectionTargetType_Client,
		[SERVER] = EventConnectionTargetType.EventConnectionTargetType_Server,
	},
	[CLIENT] = {
		[BOTH] = EventConnectionTargetType.EventConnectionTargetType_Client,
		[CLIENT] = EventConnectionTargetType.EventConnectionTargetType_Client,
	},
	[SERVER] = {
		[BOTH] = EventConnectionTargetType.EventConnectionTargetType_NetworkedClientAndServer,
		[CLIENT] = EventConnectionTargetType.EventConnectionTargetType_NetworkedClient,
		[SERVER] = EventConnectionTargetType.EventConnectionTargetType_Server,
	},
}

function GraphEdits:__init()
	GameplayEdits:AddOp('addObjects', function(...) return self:Add(...) end)
	GameplayEdits:AddOp('addRecord', function(...) return self:AddRecord(...) end)
	GameplayEdits:AddOp('removeObjects', function(...) return self:Remove(...) end)
	GameplayEdits:AddOp('copyObjects', function(...) return self:Copy(...) end)
	GameplayEdits:AddOp('moveObject', function(...) return self:Move(...) end)
	GameplayEdits:AddOp('changeWires', function(...) return self:ChangeWires(...) end)
end

local function m_IsType(p_Type, p_Base)
	return EbxEdits.IsA(_G[p_Type].typeInfo, p_Base)
end

---Puts objects below the records that hold them, or takes them away from there. The server reads the whole vehicle again after
---each change of a list, so each list changes once.
---@param p_Changes table[] { holder, new, gone }: holder and one of the two are targets
---@return boolean|nil ok, string|nil error
local function m_ChangeHolders(p_Op, p_Vehicle, p_Changes)
	local s_Lists, s_IsPart = {}, false

	-- A holder that becomes the vehicle's own changes the lists above it, so all of them come first.
	for _, l_Change in ipairs(p_Changes) do
		local s_Holder, s_Error = p_Op:Own(p_Vehicle, l_Change.holder)

		if s_Holder == nil then
			return nil, s_Error
		end

		s_Lists[s_Holder.instance] = s_Lists[s_Holder.instance] or { holder = s_Holder, new = {}, isGone = {} }

		if l_Change.new ~= nil then
			table.insert(s_Lists[s_Holder.instance].new, l_Change.new)
		else
			s_Lists[s_Holder.instance].isGone[l_Change.gone.instance] = true
		end

		s_IsPart = s_IsPart or m_IsType(p_Op:Type(l_Change.new or l_Change.gone), 'ComponentData')
	end

	for _, l_List in pairs(s_Lists) do
		local s_Objects = {}

		for _, l_Object in ipairs(p_Op:Get(l_List.holder, 'Components')) do
			if not l_List.isGone[l_Object.instance] then
				table.insert(s_Objects, l_Object)
			end
		end

		table.move(l_List.new, 1, #l_List.new, #s_Objects + 1, s_Objects)
		local s_Change, s_Error = p_Op:Set(l_List.holder, 'Components', s_Objects)

		if s_Change == nil then
			return nil, s_Error
		end
	end

	if s_IsPart then
		return VehicleSeats:Count(p_Op, p_Vehicle)
	end

	return true
end

---Finds the record that a new object goes below: a part below p_Holder or the body, an object below the vehicle.
---@param p_Holder table|nil the part that the author means
---@return fun(p_Type: string): table
local function m_HolderOf(p_Vehicle, p_Holder)
	local s_Object = EbxEdits.Reference(VehicleBlueprint(EbxEdits.Find(p_Vehicle)).object)
	local s_Part = p_Holder or VehicleRecords:Records(p_Vehicle, 'ChassisComponentData')[1]

	return function(p_Type)
		return m_IsType(p_Type, 'ComponentData') and s_Part or s_Object
	end
end

-- A record that no page of the vehicle takes for its own.
local function m_New(p_Op, p_Vehicle, p_Type, ...)
	local s_Entry, s_Error = VehicleParts:Entry(p_Op, p_Vehicle, p_Type, ...)

	if s_Entry ~= nil then
		s_Entry.isOfGraph = true
	end

	return p_Op:Add(s_Entry, s_Error)
end

---{ vehicle, objects = list of { type, guid = the name of the object in the wires, fields = field -> value },
---wires = list of { kind, source, sourceId, target, targetId, targetType } between them,
---holder = the part that new parts go below, or nil for the body }
---@return table|nil result { copies = guid -> guid }, string|nil error
function GraphEdits:Add(p_Op, p_Args)
	local s_Objects, s_Copies, s_Changes = {}, {}, {}
	local HolderOf = m_HolderOf(p_Args.vehicle, p_Args.holder)

	for i, l_Object in ipairs(p_Args.objects) do
		local s_Constructor = _G[tostring(l_Object.type)]

		if s_Constructor == nil or s_Constructor.typeInfo == nil or not m_IsType(l_Object.type, 'GameObjectData') then
			return nil, "Vehicles can't have a " .. tostring(l_Object.type) .. '.'
		end

		local s_Holder = HolderOf(l_Object.type)
		local s_Problem = GraphTypes:Problem(m_IsType(l_Object.type, 'ComponentData') and 'vehiclePart' or 'vehicle', l_Object.type,
			p_Op:Type(s_Holder))

		if s_Problem ~= nil then
			return nil, s_Problem
		end

		local s_Realm = s_Constructor().realm ~= nil and { Realm = GraphTypes:Realm(l_Object.type) } or {}
		local s_Record, s_Error = m_New(p_Op, p_Args.vehicle, l_Object.type, s_Realm, l_Object.fields)

		if s_Record == nil then
			return nil, s_Error
		end

		s_Changes[i] = { holder = s_Holder, new = s_Record }
		s_Objects[l_Object.guid] = { partition = s_Record.partition, instance = s_Record.instance }
		s_Copies[l_Object.guid] = s_Record.instance
	end

	local s_Placed, s_PlaceError = m_ChangeHolders(p_Op, p_Args.vehicle, s_Changes)

	if not s_Placed then
		return nil, s_PlaceError
	end

	local s_Wires = {}

	for i, l_Wire in ipairs(p_Args.wires or {}) do
		s_Wires[i] = { after = { kind = l_Wire.kind, source = s_Objects[l_Wire.source], sourceId = l_Wire.sourceId,
			target = s_Objects[l_Wire.target], targetId = l_Wire.targetId, targetType = l_Wire.targetType } }
	end

	local s_Ok, s_WireError = self:ChangeWires(p_Op, { vehicle = p_Args.vehicle, wires = s_Wires })

	return s_Ok and { copies = s_Copies }, s_WireError
end

---{ vehicle, holder = the record that gets the new one, field, type, index = the zero-based place in a list, or nil,
---fields = field -> value of the new record, or nil }
---@return table|nil result { copies = { new = guid } }, string|nil error
function GraphEdits:AddRecord(p_Op, p_Args)
	local s_Holder, s_Error = p_Op:Own(p_Args.vehicle, p_Args.holder)

	if s_Holder == nil then
		return nil, s_Error
	end

	local s_Record, s_AddError = m_New(p_Op, p_Args.vehicle, p_Args.type, p_Args.fields)

	if s_Record == nil then
		return nil, s_AddError
	end

	local s_Change, s_SetError

	if p_Args.index ~= nil then
		s_Change, s_SetError = p_Op:Insert(s_Holder, p_Args.field, s_Record, p_Args.index)
	else
		s_Change, s_SetError = p_Op:Set(s_Holder, p_Args.field, s_Record)
	end

	return s_Change and { copies = { new = s_Record.instance } }, s_SetError
end

---The records that the author means, with everything below them.
---@return table|nil tree, table|string tops the ones that are below no other one, or the error
---@return table<string, boolean> isMeant by the guid of each record
function GraphEdits:Find(p_Vehicle, p_Objects)
	local s_Tree, s_Error = VehicleRecords:Tree(p_Vehicle)

	if s_Tree == nil then
		return nil, s_Error, {}
	end

	local s_Item = tostring(p_Vehicle.instance):lower()
	local s_IsMeant, s_IsGone, s_Tops = {}, {}, {}

	for _, l_Object in ipairs(p_Objects) do
		local s_Instance = tostring(l_Object.instance):lower()
		s_Instance = GameplayEdits:OwnedCopyOf(s_Item, s_Instance) or s_Instance
		s_IsMeant[s_Instance], s_IsGone[s_Instance] = true, true
	end

	for _, l_Record in ipairs(s_Tree) do
		local s_Parent = s_Tree[l_Record.parent]
		s_IsGone[l_Record.instance] = nil
		local s_IsBelow = s_Parent ~= nil and s_IsMeant[s_Parent.instance]

		if s_IsBelow or s_IsMeant[l_Record.instance] then
			s_IsMeant[l_Record.instance] = true

			if m_IsType(l_Record.type, 'EntryComponentData') or m_IsType(l_Record.type, 'WeaponComponentData') then
				return nil, 'Change seats and guns on the Seats page', {}
			elseif l_Record.type == 'ChassisComponentData' or s_Parent == nil then
				return nil, 'A vehicle needs its body', {}
			elseif not s_IsBelow and not l_Record.field:find('^Components%[') then
				return nil, GameplayRecords:Name(l_Record) .. ' belongs to another object', {}
			elseif not s_IsBelow then
				table.insert(s_Tops, l_Record)
			end
		end
	end

	if next(s_IsGone) ~= nil then
		return nil, 'This object was removed from its vehicle. Undo that first.', {}
	end

	return s_Tree, s_Tops, s_IsMeant
end

---{ vehicle, objects }: takes objects and parts away with everything below them and their wires.
function GraphEdits:Remove(p_Op, p_Args)
	local s_Tree, s_Tops, s_IsGone = self:Find(p_Args.vehicle, p_Args.objects)

	if s_Tree == nil then
		return nil, s_Tops
	end

	local s_Changes = {}

	for _, l_Field in pairs(FIELDS) do
		local s_Old, s_Wires = p_Op:Get(p_Args.vehicle, l_Field), {}

		for _, l_Wire in ipairs(s_Old) do
			if not s_IsGone[l_Wire.Source.instance] and not s_IsGone[l_Wire.Target.instance] then
				table.insert(s_Wires, l_Wire)
			end
		end

		if #s_Wires < #s_Old then
			table.insert(s_Changes, { p_Args.vehicle, l_Field, s_Wires })
		end
	end

	local s_Set, s_SetError = VehicleParts:Set(p_Op, p_Args.vehicle, s_Changes)

	if not s_Set then
		return nil, s_SetError
	end

	local s_Holders = {}

	for i, l_Record in ipairs(s_Tops) do
		s_Holders[i] = { holder = s_Tree[l_Record.parent], gone = l_Record }
	end

	return m_ChangeHolders(p_Op, p_Args.vehicle, s_Holders)
end

---{ vehicle, objects, from = the vehicle that has them }: copies objects and parts with everything below them and the wires
---between them.
---@return table|nil result { copies = guid -> guid }, string|nil error
function GraphEdits:Copy(p_Op, p_Args)
	local s_Tree, s_Tops, s_IsMeant = self:Find(p_Args.from, p_Args.objects)

	if s_Tree == nil then
		return nil, s_Tops
	end

	local s_Item = tostring(p_Args.vehicle.instance):lower()
	local s_IsSame = tostring(p_Args.from.instance):lower() == s_Item
	local s_Copies, s_Guids = {}, {}

	-- What is below a record comes first, because its copy names the copies of them.
	for i = #s_Tree, 1, -1 do
		local s_Record = s_Tree[i]
		local s_Maker = GameplayEdits:EntryOf(s_Record.instance)

		-- What the author pasted from another vehicle can be shared with the vehicle that this one was made from.
		if s_IsMeant[s_Record.instance] and (not s_Record.isShared or s_Maker ~= nil and s_Maker.vehicle ~= nil) then
			local s_Entry, s_Error = GameplayEdits:CopyEntry(s_Record, nil, s_Item, p_Op.m_Author)

			if s_Entry ~= nil then
				s_Entry.vehicle = { partition = p_Args.vehicle.partition, instance = s_Item }
				s_Entry.isOfGraph = true
				GameplayEdits:KeepValues(s_Entry)

				for _, l_Reference in ipairs(GameplayRecords:ReferencesOf(s_Record.instance)) do
					if s_Copies[l_Reference.to] ~= nil then
						table.insert(s_Entry.records, { op = 'set', target = { partition = s_Entry.partition, instance = s_Entry.instance },
							path = GameplayEdits.PathOf(l_Reference.field), value = s_Copies[l_Reference.to] })
					end
				end
			end

			local s_Copy, s_AddError = p_Op:Add(s_Entry, s_Error)

			if s_Copy == nil then
				return nil, s_AddError
			end

			s_Copies[s_Record.instance] = { partition = s_Copy.partition, instance = s_Copy.instance }
			s_Guids[s_Record.instance] = s_Copy.instance
		end
	end

	local HolderOf = m_HolderOf(p_Args.vehicle)
	local s_Holders = {}

	for i, l_Record in ipairs(s_Tops) do
		s_Holders[i] = { holder = s_IsSame and s_Tree[l_Record.parent] or HolderOf(l_Record.type), new = s_Copies[l_Record.instance] }
	end

	local s_Placed, s_PlaceError = m_ChangeHolders(p_Op, p_Args.vehicle, s_Holders)

	if not s_Placed then
		return nil, s_PlaceError
	end

	local s_Changes = {}

	for _, l_Field in pairs(FIELDS) do
		local s_Wires = p_Op:Get(p_Args.vehicle, l_Field)
		local s_Count = #s_Wires

		for _, l_Wire in ipairs(p_Op:Get(p_Args.from, l_Field)) do
			if s_Copies[l_Wire.Source.instance] ~= nil and s_Copies[l_Wire.Target.instance] ~= nil then
				table.insert(s_Wires, (GameplayEdits.MapReferences(l_Wire, s_Copies)))
			end
		end

		if #s_Wires > s_Count then
			table.insert(s_Changes, { p_Args.vehicle, l_Field, s_Wires })
		end
	end

	local s_Ok, s_Error = VehicleParts:Set(p_Op, p_Args.vehicle, s_Changes)

	return s_Ok and { copies = s_Guids }, s_Error
end

---Takes a part from what carries it and puts it at the same place on something else.
---@param p_Slot table of VehicleSeats:Find
---@param p_From table a slot
---@param p_To table a slot
local function m_Carry(p_Op, p_Vehicle, p_Slot, p_From, p_To)
	local s_Ok, s_Error = m_ChangeHolders(p_Op, p_Vehicle,
		{ { holder = p_From.target, gone = p_Slot.target }, { holder = p_To.target, new = p_Slot.target } })

	if s_Ok then
		s_Ok, s_Error = p_Op:Set(p_Slot.target, 'Transform', AssetFactory.TransformToTable(p_Slot.world * p_To.world:Inverse()))
	end

	if s_Ok then
		s_Ok, s_Error = VehicleMotions:Fit(p_Op, p_Vehicle)
	end

	return s_Ok, s_Error
end

---{ vehicle, object, holder }: a part goes below another part and keeps its place on the vehicle. When the other one is below it,
---the two change places.
function GraphEdits:Move(p_Op, p_Args)
	local s_Part, s_PartError = p_Op:Own(p_Args.vehicle, p_Args.object)
	local s_Holder, s_HolderError = p_Op:Own(p_Args.vehicle, p_Args.holder)

	if s_Part == nil or s_Holder == nil then
		return nil, s_PartError or s_HolderError
	end

	local s_Tree, s_FindError, s_IsBelow = self:Find(p_Args.vehicle, { s_Part })

	if s_Tree == nil then
		return nil, s_FindError
	end

	local s_Slot, s_Slots = VehicleSeats:Find(p_Args.vehicle, s_Part)
	local s_To, s_ToError = VehicleSeats:Find(p_Args.vehicle, s_Holder)

	if s_Slot == nil or s_To == nil then
		return nil, s_Slot == nil and s_Slots or s_ToError
	elseif s_Slot.index == s_To.index then
		return nil, "A part can't go below itself"
	end

	local s_From, s_Swaps = s_Slots[s_Slot.parent], s_IsBelow[s_To.target.instance]
	local s_Problem = GraphTypes:Problem('vehiclePart', s_Slot.type, s_To.type) or
		s_Swaps and GraphTypes:Problem('vehiclePart', s_To.type, s_From.type)

	if s_Problem then
		return nil, s_Problem
	end

	if s_Swaps then
		local s_Ok, s_Error = m_Carry(p_Op, p_Args.vehicle, s_To, s_Slots[s_To.parent], s_From)

		if not s_Ok then
			return nil, s_Error
		end
	end

	return m_Carry(p_Op, p_Args.vehicle, s_Slot, s_From, s_To)
end

---A wire of the page { kind, source, sourceId, target, targetId, targetType } as the game has it.
local function m_Wire(p_Wire, p_Source, p_Target)
	if p_Wire.kind == 'event' then
		return { Source = p_Source, Target = p_Target, SourceEvent = { Id = p_Wire.sourceId }, TargetEvent = { Id = p_Wire.targetId },
			TargetType = p_Wire.targetType }
	end

	return { Source = p_Source, Target = p_Target, SourceFieldId = p_Wire.sourceId, TargetFieldId = p_Wire.targetId }
end

local function m_IsSameWire(p_A, p_B)
	return p_A.Source.instance == p_B.Source.instance and p_A.Target.instance == p_B.Target.instance and
		p_A.SourceFieldId == p_B.SourceFieldId and p_A.TargetFieldId == p_B.TargetFieldId and
		(p_A.SourceEvent or {}).Id == (p_B.SourceEvent or {}).Id and (p_A.TargetEvent or {}).Id == (p_B.TargetEvent or {}).Id
end

---Makes the ends of a new wire the vehicle's own and lets the target receive it.
---@return table|nil wire, string|nil error
local function m_NewWire(p_Op, p_Vehicle, p_Wire)
	local s_Source, s_Error = p_Op:Own(p_Vehicle, p_Wire.source)
	local s_Target = nil

	if s_Source ~= nil then
		s_Target, s_Error = p_Op:Own(p_Vehicle, p_Wire.target)
	end

	if s_Target == nil then
		return nil, s_Error
	end

	local s_HasInterface = VehicleBlueprint(EbxEdits.Find(p_Vehicle)).interfaceHasConnections

	if not s_HasInterface and (p_Op:Type(s_Source) == 'InterfaceDescriptorData' or p_Op:Type(s_Target) == 'InterfaceDescriptorData') then
		return nil, 'This vehicle has no inputs and outputs of its own'
	end

	-- Parts have no realm, they run on both sides.
	local s_From, s_To = p_Op:Get(s_Source, 'Realm') or BOTH, p_Op:Get(s_Target, 'Realm') or BOTH
	local s_Unused = ROUTES[s_From] == nil and s_Source or ROUTES[s_To] == nil and s_Target or nil

	if s_Unused ~= nil then
		return nil, ("%s doesn't run in the game. A wire can't connect it."):format(GameplayRecords:Name(s_Unused))
	end

	local s_Route = ROUTES[s_From][s_To]

	if s_Route == nil then
		return nil, ("%s runs on clients and %s on the server. A wire can't connect them."):format(
			GameplayRecords:Name(s_Source), GameplayRecords:Name(s_Target))
	elseif p_Wire.kind == 'property' and s_From == SERVER and s_To == CLIENT then
		return nil, ("%s runs on the server and %s on clients. Only events can connect them."):format(
			GameplayRecords:Name(s_Source), GameplayRecords:Name(s_Target))
	end

	local s_Flag = p_Op:Get(s_Target, TARGET_FLAGS[p_Wire.kind])

	if s_Flag ~= nil and s_Flag ~= BOTH then
		local s_Set, s_SetError = p_Op:Set(s_Target, TARGET_FLAGS[p_Wire.kind], BOTH)

		if s_Set == nil then
			return nil, s_SetError
		end
	end

	local s_Wire = m_Wire(p_Wire, s_Source, s_Target)
	s_Wire.TargetType = p_Wire.kind == 'event' and (p_Wire.targetType or s_Route) or nil

	return s_Wire
end

---{ vehicle, wires = list of { before, after } }: without before a wire is new, without after it goes away.
function GraphEdits:ChangeWires(p_Op, p_Args)
	local s_Item = tostring(p_Args.vehicle.instance):lower()
	local s_New = {}

	-- The vehicle can get copies of the ends, which changes its wires.
	for i, l_Change in ipairs(p_Args.wires) do
		local s_Error = nil

		if l_Change.after ~= nil then
			s_New[i], s_Error = m_NewWire(p_Op, p_Args.vehicle, l_Change.after)
		end

		if s_Error ~= nil then
			return nil, s_Error
		end
	end

	local function m_End(p_End)
		local s_Instance = tostring(p_End.instance):lower()

		return { instance = GameplayEdits:OwnedCopyOf(s_Item, s_Instance) or s_Instance }
	end

	local s_Lists = {}

	for i, l_Change in ipairs(p_Args.wires) do
		local s_Kind = (l_Change.before or l_Change.after).kind
		local s_Wires = s_Lists[s_Kind] or p_Op:Get(p_Args.vehicle, FIELDS[s_Kind])
		s_Lists[s_Kind] = s_Wires
		local s_Before = l_Change.before ~= nil and m_Wire(l_Change.before, m_End(l_Change.before.source), m_End(l_Change.before.target))
		local s_Index = l_Change.before == nil and #s_Wires + 1 or nil

		for j, l_Wire in ipairs(s_Wires) do
			if s_Before and s_Index == nil and m_IsSameWire(l_Wire, s_Before) and l_Wire.TargetType == s_Before.TargetType then
				s_Index = j
			elseif s_New[i] ~= nil and m_IsSameWire(l_Wire, s_New[i]) then
				return nil, 'These pins are already connected'
			elseif s_New[i] ~= nil and s_Kind == 'property' and l_Wire.Target.instance == s_New[i].Target.instance and
				l_Wire.TargetFieldId == s_New[i].TargetFieldId then
				return nil, 'This input already has a wire. Remove that one first.'
			end
		end

		if s_Index == nil then
			return nil, 'This wire no longer exists'
		elseif s_New[i] == nil then
			table.remove(s_Wires, s_Index)
		else
			s_Wires[s_Index] = s_New[i]
		end
	end

	local s_Changes = {}

	for l_Kind, l_Wires in pairs(s_Lists) do
		table.insert(s_Changes, { p_Args.vehicle, FIELDS[l_Kind], l_Wires })
	end

	return VehicleParts:Set(p_Op, p_Args.vehicle, s_Changes)
end

GraphEdits = GraphEdits()

return GraphEdits
