-- Edits to existing EBX as records, written the same way by the editor and by a built level mod, which ships this
-- file next to ProjectLevel. It uses nothing of the editor.
--
-- A record names a stock container (target = { partition, instance }) and a path below it. A string step is a VEXT
-- field name, a number a 1-based array index and { guid = G } the array element with instance guid G, so that a
-- removal before it does not shift the edit. The path may cross references. Ops:
--   set        value: a scalar, { x, y, z[, w] }, an enum number, a reference { partition, instance } (the zero instance
--              guid for null) or a new record { type, guid, fields } as add has it, a struct as { FieldName = value }
--              with EBX names, or a list for a whole array
--   add        element = { type, guid, fields = { name = { value[, ref] } } } appended to the array the path names, or
--              inserted at index. With source = { partition, instance } in place of type, the element is a copy of
--              that container. Its own records (edits, paths from the element) are written into a copy of their
--              paths (ClonePath), so that an edit below a reference never writes the stock container.
--   remove     key: the element's instance guid, or ConnectionKey for a connection
--   duplicate  guid: a copy of the target with that guid, added to the target's partition. With edits, the copy and the
--              containers on the edits' paths are copies (ClonePath), all added to that partition. With register, the
--              copies get network ids (Register), which a blueprint needs. With type and no target.instance, a new
--              container of that type. With with, a list of duplicate and set records, the copies of these exist and
--              the containers have these values while the copy is made, and then their own again.
--   copy       only among a copy's own records: gives the container at the path a copy, changing nothing. With follow, a
--              list of field names, also every container that these fields of the copied ones lead to (Follow). With
--              follow = 'partition' and an empty path, every record of the root's partition that belongs to it (Members).
-- Copies (instance guid in upper case -> container) stand in for the containers a clone copied: a reference, a
-- connection end or a { guid } step that names an original resolves to its copy.
local EbxEdits = {}

local ZERO_GUID = '00000000-0000-0000-0000-000000000000'

local FLOAT_TYPES = { Float32 = true, Float64 = true, Float16 = true, Float8 = true, Single = true, Double = true }

local INT_RANGES = {
	Int8 = { -128, 127 },
	Int16 = { -32768, 32767 },
	Int32 = { -2147483648, 2147483647 },
	Int64 = { -9007199254740992, 9007199254740992 },
	Uint8 = { 0, 255 },
	Uint16 = { 0, 65535 },
	Uint32 = { 0, 4294967295 },
	Uint64 = { 0, 9007199254740992 },
	SByte = { -128, 127 },
}

local VECTOR_AXES = {
	Vec2 = { 'x', 'y' },
	Vec3 = { 'x', 'y', 'z' },
	Vec4 = { 'x', 'y', 'z', 'w' },
}

local CONNECTION_FIELDS = {
	eventConnections = 'EventConnection',
	propertyConnections = 'PropertyConnection',
	linkConnections = 'LinkConnection',
}

-- The engine registers an entity as a receiver only in the realms its flag names (EntityBusPeer::onCreateHelper).
local TARGET_FLAGS = {
	EventConnection = 'isEventConnectionTarget',
	LinkConnection = 'isEventConnectionTarget',
	PropertyConnection = 'isPropertyConnectionTarget',
}

-- EventConnectionTargetType_NetworkedClient and _NetworkedClientAndServer.
local NETWORKED_TARGET_TYPES = { [4] = true, [5] = true }

-- Containers made or swapped out here: { container, compartment }. A handle collected after the compartment of its
-- container was cleared asserts (Vext Ctr), so each goes when its compartment starts to clear (a client weapon or
-- preview bundle clears before the level goes), and the rest when the level goes.
local pinned = {}

-- Containers Replace swapped into their partition, by instance guid in upper case (a replacement takes the original's
-- guid): { original, current, partition, partitionGuid }. One map for every feature, so that two edits of one container stack.
local replaced = {}

-- Flags RaiseFlag changed, by "instance field": { partition, instance, field, original, written }.
local raisedFlags = {}

-- What a field held before Write put a reference in it, by the owner's instance guid in upper case, oldest first:
-- { partition (guid in upper case), path, value (JSON form) }. A restart of a round keeps the compartment of the level and
-- clears those of the mode, so the record that a field names can go before the owner. The old value goes back before that.
local referenceEdits = {}

-- The client clears the compartments of all weapons of a player in one frame, and a look at all edits takes long in a large
-- project. So these clears share the result of EditCompartments, until an edit changes.
local editCompartments = nil

local fieldCache = {}

-- What ReferenceFields returned, by type name.
local referenceFields = {}

---Holds p_Container until the compartment of p_Owner's partition clears.
local function Pin(p_Container, p_Owner)
	local s_Partition = p_Owner.partitionGuid and ResourceManager:FindDatabasePartition(p_Owner.partitionGuid)
	table.insert(pinned, { container = p_Container, compartment = s_Partition and s_Partition.compartment })
end

-- Nobody may change this table.
EbxEdits.NULL_REFERENCE = { partition = ZERO_GUID, instance = ZERO_GUID }

function EbxEdits.IsNullReference(p_Value)
	return type(p_Value) == 'table' and p_Value.instance ~= nil and tostring(p_Value.instance) == ZERO_GUID
end

local function Key(p_Guid)
	return tostring(p_Guid):upper()
end

---p_Container cast to its real type.
function EbxEdits.Typed(p_Container)
	return _G[p_Container.typeInfo.name](p_Container)
end

local Typed = EbxEdits.Typed

---The reference { partition, instance } to p_Container.
function EbxEdits.Reference(p_Container)
	return { partition = tostring(p_Container.partitionGuid):lower(), instance = tostring(p_Container.instanceGuid):lower() }
end

local function Writable(p_Container)
	local s_Typed = Typed(p_Container)
	s_Typed:MakeWritable()
	return s_Typed
end

local function IsFinite(p_Number)
	return type(p_Number) == 'number' and p_Number == p_Number and p_Number ~= math.huge and p_Number ~= -math.huge
end

-- murmur3's finalizer: without it two seeds differing in their last character hash to guids that
-- differ in a few bits only.
local function Mix32(p_H)
	p_H = p_H & 0xFFFFFFFF
	p_H = ((p_H ~ (p_H >> 16)) * 0x85EBCA6B) & 0xFFFFFFFF
	p_H = ((p_H ~ (p_H >> 13)) * 0xC2B2AE35) & 0xFFFFFFFF
	return (p_H ~ (p_H >> 16)) & 0xFFFFFFFF
end

local function Hash32(p_String, p_Seed)
	local s_Hash = p_Seed

	for i = 1, #p_String do
		s_Hash = ((s_Hash * 33) ~ p_String:byte(i)) & 0xFFFFFFFF
	end

	return Mix32(s_Hash)
end

---A guid derived from a string, identical on every realm (so a member container has the same
---instance guid on the server and on each client without any of them sending it).
function EbxEdits.DeriveGuid(p_Seed)
	local s_A = Hash32(p_Seed, 5381)
	local s_B = Hash32(p_Seed .. '|b', 2166136261)
	local s_C = Hash32(p_Seed .. '|c', 16777619)
	local s_D = Hash32(p_Seed .. '|d', 1315423911)

	-- Version nibble 5 and the RFC variant bits, so it reads as a name-based guid.
	return string.format('%08X-%04X-5%03X-%04X-%04X%08X',
		s_A, (s_B >> 16) & 0xFFFF, s_B & 0x0FFF, ((s_C >> 16) & 0x3FFF) | 0x8000, s_C & 0xFFFF, s_D)
end

---Guid from a string, or nil. Guid() raises from inside the native binding on a malformed string.
function EbxEdits.ToGuid(p_Text)
	local s_Text = tostring(p_Text):upper()

	if not s_Text:match('^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$') then
		return nil
	end

	return Guid(s_Text)
end

---True when a type or one of its bases is called p_Name. The root class is its own super.
function EbxEdits.IsA(p_TypeInfo, p_Name)
	local s_Info = p_TypeInfo
	local s_Depth = 0

	while s_Info ~= nil and s_Depth < 32 do
		if s_Info.name == p_Name then
			return true
		end

		if s_Info.super == s_Info then
			return false
		end

		s_Info = s_Info.super
		s_Depth = s_Depth + 1
	end

	return false
end

-- The VEXT name of an EBX field: a leading run of capitals is lowered up to the start of the next word, as in
-- FLIRValue -> flirValue.
local function VextName(p_Name)
	local s_Run = p_Name:match('^%u+') or ''

	if #s_Run > 1 and #s_Run < #p_Name then
		s_Run = s_Run:sub(1, -2)
	end

	return s_Run:lower() .. p_Name:sub(#s_Run + 1)
end

-- The fields of a type and its bases by VEXT name.
local function FieldInfos(p_TypeInfo)
	local s_Fields = fieldCache[p_TypeInfo.name]

	if s_Fields == nil then
		s_Fields = {}
		local s_Info = p_TypeInfo
		local s_Depth = 0

		while s_Info ~= nil and s_Depth < 32 do
			for _, l_Field in ipairs(s_Info.fields or {}) do
				local s_Name = VextName(l_Field.name)
				s_Fields[s_Name] = s_Fields[s_Name] or l_Field
			end

			if s_Info.super == s_Info then
				break
			end

			s_Info = s_Info.super
			s_Depth = s_Depth + 1
		end

		fieldCache[p_TypeInfo.name] = s_Fields
	end

	return s_Fields
end

local function FieldInfo(p_TypeInfo, p_Name)
	return FieldInfos(p_TypeInfo)[p_Name]
end

local function IsScalar(p_Type)
	local s_Name = p_Type.name
	return p_Type.enum or FLOAT_TYPES[s_Name] or INT_RANGES[s_Name] or s_Name == 'Boolean' or s_Name == 'CString' or
		s_Name == 'Guid'
end

---The fields of a type that can hold a reference, those of its bases first, so that the order is the same in every realm.
---@return table[] fields { name (VEXT), ebx, typeInfo }
function EbxEdits.ReferenceFields(p_TypeInfo)
	local s_Fields = referenceFields[p_TypeInfo.name]

	if s_Fields ~= nil then
		return s_Fields
	end

	s_Fields = {}
	-- A struct cannot contain itself, but its array can.
	referenceFields[p_TypeInfo.name] = s_Fields

	local s_Types = { p_TypeInfo }

	while s_Types[1].super ~= nil and s_Types[1].super ~= s_Types[1] do
		table.insert(s_Types, 1, s_Types[1].super)
	end

	for _, l_Info in ipairs(s_Types) do
		for _, l_Field in ipairs(l_Info.fields or {}) do
			local s_Type = l_Field.typeInfo

			while s_Type ~= nil and s_Type.array do
				s_Type = s_Type.elementType
			end

			if s_Type ~= nil and not IsScalar(s_Type) and VECTOR_AXES[s_Type.name] == nil and
				(EbxEdits.IsA(s_Type, 'DataContainer') or #EbxEdits.ReferenceFields(s_Type) > 0) then
				table.insert(s_Fields, { name = VextName(l_Field.name), ebx = l_Field.name, typeInfo = l_Field.typeInfo })
			end
		end
	end

	return s_Fields
end

local function VisitReferences(p_Holder, p_Key, p_Type, p_Path, p_Field, p_Visit)
	local s_Value = p_Holder[p_Key]

	if s_Value == nil then
		return
	end

	local s_Path = { table.unpack(p_Path) }
	table.insert(s_Path, p_Key)

	if p_Type.array then
		for i = 1, #s_Value do
			VisitReferences(s_Value, i, p_Type.elementType, s_Path, p_Field .. '[' .. (i - 1) .. ']', p_Visit)
		end
	elseif EbxEdits.IsA(p_Type, 'DataContainer') then
		p_Visit(s_Path, s_Value, p_Holder, p_Field)
	else
		for _, l_Field in ipairs(EbxEdits.ReferenceFields(p_Type)) do
			VisitReferences(s_Value, l_Field.name, l_Field.typeInfo, s_Path, p_Field .. '.' .. l_Field.ebx, p_Visit)
		end
	end
end

---Calls p_Visit(path, container, holder, field) for every reference in a container. holder is the container, array or
---struct that has it under the last step of the path, field the path in EBX names with zero-based indices.
function EbxEdits.References(p_Container, p_Visit)
	local s_Typed = Typed(p_Container)

	for _, l_Field in ipairs(EbxEdits.ReferenceFields(s_Typed.typeInfo)) do
		VisitReferences(s_Typed, l_Field.name, l_Field.typeInfo, {}, l_Field.ebx, p_Visit)
	end
end

---A loaded container by { partition, instance }, its copy first. A zero or unknown partition falls back to the global
---search, because Frostbite leaves the partition guid zero for imported references.
function EbxEdits.Find(p_Reference, p_Copies)
	local s_Copy = p_Copies and p_Copies[Key(p_Reference.instance)]

	if s_Copy ~= nil then
		return s_Copy
	end

	local s_Instance = EbxEdits.ToGuid(p_Reference.instance)

	if s_Instance == nil then
		return nil
	end

	local s_Partition = EbxEdits.ToGuid(p_Reference.partition)
	local s_Found = nil

	if s_Partition ~= nil and Key(s_Partition) ~= ZERO_GUID then
		s_Found = ResourceManager:FindInstanceByGuid(s_Partition, s_Instance)
	end

	return s_Found or ResourceManager:SearchForInstanceByGuid(s_Instance)
end

local function IsCopyOf(p_Member, p_Guid, p_Copies)
	local s_Guid = Key(p_Member.instanceGuid)
	local s_Copy = p_Copies and p_Copies[Key(p_Guid)]

	return s_Guid == Key(p_Guid) or (s_Copy ~= nil and Key(s_Copy.instanceGuid) == s_Guid)
end

local function ElementIndex(p_Array, p_Step, p_Copies)
	if type(p_Step) == 'number' then
		return p_Step <= #p_Array and p_Step or nil
	end

	for i = 1, #p_Array do
		local s_Member = p_Array[i]

		if s_Member ~= nil and s_Member.instanceGuid ~= nil and IsCopyOf(s_Member, p_Step.guid, p_Copies) then
			return i
		end
	end

	return nil
end

local function StepText(p_Step)
	return type(p_Step) == 'table' and ('{' .. tostring(p_Step.guid) .. '}') or tostring(p_Step)
end

local function IsAxis(p_Type, p_Step)
	for _, l_Axis in ipairs(VECTOR_AXES[p_Type.name]) do
		if l_Axis == p_Step then
			return true
		end
	end

	return false
end

-- Resolve from a value of type p_Type: a typed container, or a new struct (owner false) that is not in any partition.
local function ResolveFrom(p_Value, p_Type, p_Path, p_Copies)
	if type(p_Path) ~= 'table' or #p_Path == 0 then
		return nil, 'empty field path'
	end

	local s_Owner = p_Value
	local s_IsContainer = EbxEdits.IsA(p_Type, 'DataContainer')
	local s_Parents = {}
	local s_Holder = nil
	local s_Key = nil
	local s_Value = p_Value
	local s_Type = p_Type
	local s_OwnerStep = 1

	for i, l_Step in ipairs(p_Path) do
		if s_Type.array then
			if type(l_Step) ~= 'number' and type(l_Step) ~= 'table' then
				return nil, StepText(s_Key) .. ' is an array: name an element'
			end

			local s_Index = ElementIndex(s_Value, l_Step, p_Copies)

			if s_Index == nil then
				return nil, 'no element ' .. StepText(l_Step) .. ' in ' .. StepText(s_Key)
			end

			s_Holder = s_Value
			s_Key = s_Index
			s_Type = s_Type.elementType
		elseif VECTOR_AXES[s_Type.name] ~= nil then
			if i ~= #p_Path or not IsAxis(s_Type, l_Step) then
				return nil, StepText(l_Step) .. ' is not an axis of ' .. s_Type.name
			end

			return { owner = s_Owner, isContainer = s_IsContainer, parents = s_Parents, holder = s_Holder, key = s_Key, typeInfo = s_Type,
				axis = l_Step, value = s_Value[l_Step], tail = { table.unpack(p_Path, s_OwnerStep) } }
		else
			if type(l_Step) ~= 'string' then
				return nil, StepText(l_Step) .. ' is not a field name'
			end

			if s_Value == nil then
				return nil, StepText(s_Key) .. ' is empty'
			end

			if s_Holder ~= nil and EbxEdits.IsA(s_Type, 'DataContainer') then
				-- A reference: the fields below belong to the container it points at.
				if s_Value.isLazyLoaded then
					return nil, StepText(s_Key) .. ' is not loaded yet'
				end

				s_Owner = Typed(p_Copies and p_Copies[Key(s_Value.instanceGuid)] or s_Value)
				s_IsContainer = true
				s_OwnerStep = i
				s_Parents = {}
				s_Value = s_Owner
				s_Type = s_Owner.typeInfo
			elseif IsScalar(s_Type) then
				return nil, StepText(s_Key) .. ' has no fields'
			elseif s_Holder ~= nil then
				table.insert(s_Parents, { holder = s_Holder, key = s_Key, child = s_Value })
			end

			local s_Field = FieldInfo(s_Type, l_Step)

			if s_Field == nil or s_Field.typeInfo == nil then
				return nil, tostring(s_Type.name) .. ' has no field ' .. l_Step
			end

			s_Holder = s_Value
			s_Key = l_Step
			s_Type = s_Field.typeInfo
		end

		s_Value = s_Holder[s_Key]
	end

	return { owner = s_Owner, isContainer = s_IsContainer, parents = s_Parents, holder = s_Holder, key = s_Key, typeInfo = s_Type, value = s_Value,
		tail = { table.unpack(p_Path, s_OwnerStep) } }
end

---Walks p_Path from p_Container down to its leaf. Inline structs on the way are copies when read, so the target
---lists them (parents) for Write to put back into their owner, the container that holds the leaf.
---@return table|nil target { owner, parents, holder, key, typeInfo, axis, value, tail (the path from owner) }, string|nil why
function EbxEdits.Resolve(p_Container, p_Path, p_Copies)
	return ResolveFrom(Typed(p_Container), p_Container.typeInfo, p_Path, p_Copies)
end

local TRANSFORM_COLUMNS = { 'left', 'up', 'forward', 'trans' }

---The JSON form of p_Value in the type of a resolved target: numbers, booleans, strings, { x, y, z[, w] }, a reference
---{ partition, instance } (zero guids for null), a struct as { FieldName = value } or a list. Raises when a struct or
---array has a field without a JSON form.
function EbxEdits.Encode(p_Target, p_Value)
	local s_Value = p_Value

	if p_Target.axis ~= nil then
		return s_Value
	end

	local s_Type = p_Target.typeInfo

	if s_Type.array then
		local s_List = {}

		for i = 1, #s_Value do
			s_List[i] = EbxEdits.Encode({ typeInfo = s_Type.elementType }, s_Value[i])
		end

		return s_List
	end

	if EbxEdits.IsA(s_Type, 'DataContainer') then
		if s_Value == nil then
			return { partition = ZERO_GUID, instance = ZERO_GUID }
		end

		return EbxEdits.Reference(s_Value)
	end

	if s_Value == nil then
		return nil
	end

	local s_Axes = s_Type.name == 'LinearTransform' and TRANSFORM_COLUMNS or VECTOR_AXES[s_Type.name]

	if s_Axes ~= nil then
		local s_Parts = {}

		for _, l_Axis in ipairs(s_Axes) do
			local s_Part = s_Value[l_Axis]
			s_Parts[l_Axis] = type(s_Part) == 'number' and s_Part or { x = s_Part.x, y = s_Part.y, z = s_Part.z }
		end

		return s_Parts
	end

	if s_Type.enum then
		return tonumber(s_Value)
	end

	if s_Type.name == 'Guid' then
		return tostring(s_Value)
	end

	if IsScalar(s_Type) then
		return s_Value
	end

	local s_Struct = {}

	for l_Name, l_Field in pairs(FieldInfos(s_Type)) do
		s_Struct[l_Field.name] = EbxEdits.Encode({ typeInfo = l_Field.typeInfo }, s_Value[l_Name])
	end

	if next(s_Struct) == nil then
		error(s_Type.name .. ' fields are not editable', 0)
	end

	return s_Struct
end

---True when two JSON values of one field are the same. Numbers compare with a small tolerance, because the engine
---stores most of them as Float32. Whole ones can be ids, also as the floats that JSON makes of them, and compare exactly.
---References compare by instance, because an imported one can have no partition guid.
function EbxEdits.SameValue(p_A, p_B)
	if type(p_A) == 'number' and type(p_B) == 'number' then
		if math.tointeger(p_A) ~= nil and math.tointeger(p_B) ~= nil then
			return p_A == p_B
		end

		return math.abs(p_A - p_B) <= 1e-5 * math.max(1, math.abs(p_A), math.abs(p_B))
	end

	if type(p_A) ~= 'table' or type(p_B) ~= 'table' then
		return p_A == p_B
	end

	if p_A.instance ~= nil or p_B.instance ~= nil then
		return tostring(p_A.instance):lower() == tostring(p_B.instance):lower()
	end

	for l_Key, l_Value in pairs(p_A) do
		if not EbxEdits.SameValue(l_Value, p_B[l_Key]) then
			return false
		end
	end

	for l_Key in pairs(p_B) do
		if p_A[l_Key] == nil then
			return false
		end
	end

	return true
end

-- Defined below, because it coerces the fields of the new element.
local NewElement

---The engine value for a resolved target, or why p_Value does not fit. A wrong value in a typed field takes the realm
---down natively, so nothing that does not fit is assigned. A null reference is nil without a why.
---@return any value, string|nil why
function EbxEdits.Coerce(p_Target, p_Value, p_Copies)
	local s_Type = p_Target.typeInfo
	local s_Name = s_Type.name
	local s_Value = p_Value

	if type(s_Value) == 'string' and (p_Target.axis ~= nil or FLOAT_TYPES[s_Name] or INT_RANGES[s_Name] or s_Type.enum) then
		s_Value = tonumber(s_Value)
	end

	if p_Target.axis ~= nil or FLOAT_TYPES[s_Name] then
		if not IsFinite(s_Value) then
			return nil, "'" .. tostring(p_Value) .. "' is not a finite number"
		end

		return s_Value
	end

	if s_Type.enum then
		if not IsFinite(s_Value) or s_Value % 1 ~= 0 then
			return nil, "'" .. tostring(p_Value) .. "' is not a value of " .. s_Name
		end

		return math.tointeger(s_Value)
	end

	local s_Range = INT_RANGES[s_Name]

	if s_Range ~= nil then
		if not IsFinite(s_Value) or s_Value % 1 ~= 0 or s_Value < s_Range[1] or s_Value > s_Range[2] then
			return nil, "'" .. tostring(p_Value) .. "' is not a " .. s_Name .. ' (' .. s_Range[1] .. ' to ' .. s_Range[2] .. ')'
		end

		return math.tointeger(s_Value) or s_Value
	end

	if s_Name == 'Boolean' then
		if type(s_Value) ~= 'boolean' then
			return nil, "'" .. tostring(p_Value) .. "' is not true or false"
		end

		return s_Value
	end

	if s_Name == 'CString' then
		if type(s_Value) ~= 'string' then
			return nil, 'expected text'
		end

		return s_Value
	end

	if s_Name == 'Guid' then
		local s_Guid = EbxEdits.ToGuid(s_Value)

		if s_Guid == nil then
			return nil, "'" .. tostring(p_Value) .. "' is not a guid"
		end

		return s_Guid
	end

	if s_Name == 'LinearTransform' then
		local s_Columns = {}

		for i, l_Column in ipairs(TRANSFORM_COLUMNS) do
			local s_Column = type(s_Value) == 'table' and s_Value[l_Column]
			local s_Axes = type(s_Column) == 'table' and { tonumber(s_Column.x), tonumber(s_Column.y), tonumber(s_Column.z) } or {}

			if not (IsFinite(s_Axes[1]) and IsFinite(s_Axes[2]) and IsFinite(s_Axes[3])) then
				return nil, 'expected a LinearTransform { left, up, forward, trans }'
			end

			s_Columns[i] = Vec3(s_Axes[1], s_Axes[2], s_Axes[3])
		end

		return LinearTransform(table.unpack(s_Columns))
	end

	local s_Axes = VECTOR_AXES[s_Name]

	if s_Axes ~= nil then
		if type(s_Value) ~= 'table' then
			return nil, 'expected a ' .. s_Name
		end

		local s_Parts = {}

		for i, l_Axis in ipairs(s_Axes) do
			s_Parts[i] = tonumber(s_Value[l_Axis])

			if not IsFinite(s_Parts[i]) then
				return nil, l_Axis .. " '" .. tostring(s_Value[l_Axis]) .. "' is not a finite number"
			end
		end

		return _G[s_Name](table.unpack(s_Parts))
	end

	if EbxEdits.IsA(s_Type, 'DataContainer') then
		if EbxEdits.IsNullReference(s_Value) then
			return nil
		end

		if type(s_Value) ~= 'table' or s_Value.instance == nil and s_Value.type == nil then
			return nil, 'expected a reference'
		end

		local s_Target, s_Why

		if s_Value.type ~= nil then
			s_Target, s_Why = NewElement(nil, nil, nil, s_Value, p_Copies)

			if s_Target ~= nil then
				table.insert(pinned, { container = s_Target })
			end
		else
			s_Target, s_Why = EbxEdits.Find(s_Value, p_Copies), 'instance ' .. tostring(s_Value.instance) .. ' is not loaded'
		end

		if s_Target == nil then
			return nil, s_Why
		end

		if not s_Target:Is(s_Name) then
			return nil, 'a ' .. tostring(s_Target.typeInfo.name) .. ' cannot go in a ' .. s_Name .. ' field'
		end

		return Typed(s_Target)
	end

	local s_Constructor = _G[s_Name]

	if s_Type.array or IsScalar(s_Type) or s_Constructor == nil or type(s_Value) ~= 'table' then
		return nil, s_Name .. ' fields are not editable'
	end

	local s_Struct = s_Constructor()

	for l_Name, l_Value in pairs(s_Value) do
		local s_FieldName = VextName(l_Name)
		local s_Field = FieldInfo(s_Type, s_FieldName)

		if s_Field == nil then
			return nil, s_Name .. ' has no field ' .. l_Name
		end

		if s_Field.typeInfo.array then
			for _, l_Element in ipairs(l_Value) do
				local s_Element, s_Why = EbxEdits.Coerce({ typeInfo = s_Field.typeInfo.elementType }, l_Element, p_Copies)

				if s_Why ~= nil then
					return nil, l_Name .. ': ' .. s_Why
				end

				s_Struct[s_FieldName]:add(s_Element)
			end
		else
			local s_FieldValue, s_Why = EbxEdits.Coerce({ typeInfo = s_Field.typeInfo }, l_Value, p_Copies)

			if s_Why ~= nil then
				return nil, l_Name .. ': ' .. s_Why
			end

			s_Struct[s_FieldName] = s_FieldValue
		end
	end

	return s_Struct
end

-- Puts the inline structs on the way to a target back into their owner.
local function WriteParents(p_Target)
	for i = #p_Target.parents, 1, -1 do
		local s_Parent = p_Target.parents[i]
		s_Parent.holder[s_Parent.key] = s_Parent.child
	end
end

local function Assign(p_Target, p_Value)
	if p_Target.isContainer then
		p_Target.owner:MakeWritable()
	end

	local s_Value = p_Value

	if p_Target.axis ~= nil then
		local s_Parts = {}

		for i, l_Axis in ipairs(VECTOR_AXES[p_Target.typeInfo.name]) do
			s_Parts[i] = l_Axis == p_Target.axis and p_Value or p_Target.holder[p_Target.key][l_Axis]
		end

		s_Value = _G[p_Target.typeInfo.name](table.unpack(s_Parts))
	end

	p_Target.holder[p_Target.key] = s_Value
	WriteParents(p_Target)
end

-- Makes a whole array the list p_List. An element that stays is not assigned again, because an untouched one can hold a
-- lazy-loaded reference, which cannot be assigned.
local function AssignArray(p_Target, p_List, p_Copies)
	local s_Element = { typeInfo = p_Target.typeInfo.elementType }
	local s_Current = EbxEdits.Encode(p_Target, p_Target.value)
	local s_Plan = {}
	local s_Next = 1

	for _, l_Value in ipairs(p_List) do
		local s_Found = s_Next

		while s_Found <= #s_Current and not EbxEdits.SameValue(s_Current[s_Found], l_Value) do
			s_Found = s_Found + 1
		end

		if s_Found <= #s_Current then
			table.insert(s_Plan, { erase = s_Found - s_Next })
			s_Next = s_Found + 1
		else
			local s_New, s_Why = EbxEdits.Coerce(s_Element, l_Value, p_Copies)

			if s_New == nil then
				return nil, s_Why or 'an empty reference cannot be added to a list'
			end

			table.insert(s_Plan, { erase = 0, new = s_New })
		end
	end

	local s_Array = p_Target.value

	for i, l_Step in ipairs(s_Plan) do
		for _ = 1, l_Step.erase do
			s_Array:erase(i)
		end

		if l_Step.new ~= nil then
			s_Array:insert(i, l_Step.new)
		end
	end

	for i = #s_Array, #s_Plan + 1, -1 do
		s_Array:erase(i)
	end

	WriteParents(p_Target)

	return true
end

local function Set(p_Target, p_Value, p_Copies)
	if p_Target.typeInfo.array then
		return AssignArray(p_Target, p_Value, p_Copies)
	end

	local s_Value, s_Why = EbxEdits.Coerce(p_Target, p_Value, p_Copies)

	if s_Why ~= nil then
		return nil, s_Why
	end

	Assign(p_Target, s_Value)

	return true
end

---Sets a flag and remembers the shipped value once, for RestoreFlags.
function EbxEdits.RaiseFlag(p_Container, p_Field, p_Value)
	local s_Container = Typed(p_Container)

	if s_Container[p_Field] == p_Value then
		return
	end

	local s_Key = Key(s_Container.instanceGuid) .. ' ' .. p_Field

	if raisedFlags[s_Key] == nil then
		raisedFlags[s_Key] = { partition = Key(s_Container.partitionGuid), instance = Key(s_Container.instanceGuid),
			field = p_Field, original = s_Container[p_Field] }
	end

	s_Container:MakeWritable()
	s_Container[p_Field] = p_Value
	raisedFlags[s_Key].written = p_Value
end

---Puts back the flags RaiseFlag changed that still have the value it wrote.
function EbxEdits.RestoreFlags()
	for _, l_Flag in pairs(raisedFlags) do
		local s_Container = EbxEdits.Find(l_Flag)

		if s_Container ~= nil then
			s_Container = Typed(s_Container)

			if s_Container[l_Flag.field] == l_Flag.written then
				s_Container:MakeWritable()
				s_Container[l_Flag.field] = l_Flag.original
			end
		end
	end

	raisedFlags = {}
end

---'<source guid>_<source id>_<target guid>_<target id>', guids in upper case, for an element of the connection array
---p_Field. A connection is a struct with no instance guid, so a remove names it by its ends. WebUI
---BlueprintConnections.connectionKey builds the same string.
function EbxEdits.ConnectionKey(p_Connection, p_Field)
	local s_SourceId, s_TargetId

	if p_Field == 'eventConnections' then
		s_SourceId = p_Connection.sourceEvent.id
		s_TargetId = p_Connection.targetEvent.id
	else
		s_SourceId = p_Connection.sourceFieldId
		s_TargetId = p_Connection.targetFieldId
	end

	-- A link can be without a source, and the other end of a wire of the level can be gone.
	local function EndKey(p_End)
		return p_End ~= nil and Key(p_End.instanceGuid) or ZERO_GUID
	end

	return EndKey(p_Connection.source) .. '_' .. tostring(s_SourceId) .. '_' ..
		EndKey(p_Connection.target) .. '_' .. tostring(s_TargetId)
end

---True when two JSON values (records) are equal.
function EbxEdits.Equal(p_A, p_B)
	if type(p_A) ~= 'table' or type(p_B) ~= 'table' then
		return p_A == p_B
	end

	for l_Key, l_Value in pairs(p_A) do
		if not EbxEdits.Equal(l_Value, p_B[l_Key]) then
			return false
		end
	end

	for l_Key, _ in pairs(p_B) do
		if p_A[l_Key] == nil then
			return false
		end
	end

	return true
end

local function StepKey(p_Step)
	-- A decoded JSON number is a float: 1.0 must print as 1, as the WebUI writes it.
	return type(p_Step) == 'table' and Key(p_Step.guid) or tostring(math.tointeger(p_Step) or p_Step)
end

---The key of a record in a map of records: the path's steps joined with '.' ({ guid } steps as the guid in upper case),
---then '#add:<element guid>' or '#remove:<key>'. WebUI StructuralOverrides.recordId builds the same string.
function EbxEdits.Id(p_Record)
	local s_Steps = {}

	for _, l_Step in ipairs(p_Record.path) do
		table.insert(s_Steps, StepKey(l_Step))
	end

	local s_Id = table.concat(s_Steps, '.')

	if p_Record.op == 'add' then
		return s_Id .. '#add:' .. Key(p_Record.element.guid)
	elseif p_Record.op == 'remove' then
		return s_Id .. '#remove:' .. Key(p_Record.key)
	end

	return s_Id
end

-- Component adds first, because a wire or a set may name a component an add makes, then other adds, removes and sets.
local OP_RANK = { add = 1, remove = 2, set = 3 }

local function Rank(p_Record)
	if p_Record.op == 'add' and p_Record.path[#p_Record.path] == 'components' then
		return 0
	end

	return OP_RANK[p_Record.op] or 4
end

-- True when p_Set, which has a table as its value, sets a list or a new record in place of what p_Record changes. What is
-- behind a reference that the list still has stays.
local function IsReplaced(p_Record, p_Set)
	local s_Path, s_Value = p_Record.path, p_Set.value
	local s_Depth = #p_Set.path

	if #s_Path <= s_Depth then
		return false
	end

	for i = 1, s_Depth do
		if StepKey(s_Path[i]) ~= StepKey(p_Set.path[i]) then
			return false
		end
	end

	if next(s_Value) ~= nil and #s_Value == 0 then
		return s_Value.type ~= nil and s_Value.guid ~= nil
	end

	local s_Step = s_Path[s_Depth + 1]

	if type(s_Step) == 'table' and #s_Path > s_Depth + 1 then
		for _, l_Element in ipairs(s_Value) do
			if Key(l_Element.instance) == Key(s_Step.guid) then
				return false
			end
		end
	end

	return true
end

---The records of a map (id -> record) as a list in the order they apply, each group by id. A set below an element that
---a remove in the map takes out, or below a list or a new record that another one sets, is left out: it stays in the
---map, so that undoing the other brings the value back.
function EbxEdits.Ordered(p_Records)
	local s_Removed, s_TableSets = {}, {}

	for _, l_Record in pairs(p_Records) do
		if l_Record.op == 'remove' then
			s_Removed[Key(l_Record.key)] = true
		elseif l_Record.op == 'set' and type(l_Record.value) == 'table' then
			table.insert(s_TableSets, l_Record)
		end
	end

	local s_Ids = {}

	for l_Id, l_Record in pairs(p_Records) do
		local s_IsLeftOut = false

		for _, l_Step in ipairs(l_Record.op == 'set' and l_Record.path or {}) do
			s_IsLeftOut = s_IsLeftOut or (type(l_Step) == 'table' and s_Removed[Key(l_Step.guid)] == true)
		end

		for _, l_Set in ipairs(s_TableSets) do
			s_IsLeftOut = s_IsLeftOut or IsReplaced(l_Record, l_Set)
		end

		if not s_IsLeftOut then
			table.insert(s_Ids, l_Id)
		end
	end

	table.sort(s_Ids, function(a, b)
		local s_A, s_B = Rank(p_Records[a]), Rank(p_Records[b])

		if s_A ~= s_B then
			return s_A < s_B
		end

		return a < b
	end)

	local s_List = {}

	for _, l_Id in ipairs(s_Ids) do
		table.insert(s_List, p_Records[l_Id])
	end

	return s_List
end

---The element of an add record that builds p_Connection again, an element of the connection array p_Field, or nil
---when p_Field is not a connection array.
function EbxEdits.ConnectionElement(p_Connection, p_Field)
	if CONNECTION_FIELDS[p_Field] == nil then
		return nil
	end

	local function End(p_End)
		return { value = { partition = Key(p_End.partitionGuid), instance = Key(p_End.instanceGuid) } }
	end

	local s_Fields = { source = End(p_Connection.source), target = End(p_Connection.target) }

	if p_Field == 'eventConnections' then
		s_Fields['sourceEvent.id'] = { value = p_Connection.sourceEvent.id }
		s_Fields['targetEvent.id'] = { value = p_Connection.targetEvent.id }
		s_Fields.targetType = { value = tonumber(p_Connection.targetType) }
	else
		s_Fields.sourceFieldId = { value = p_Connection.sourceFieldId }
		s_Fields.targetFieldId = { value = p_Connection.targetFieldId }
	end

	return { type = CONNECTION_FIELDS[p_Field], fields = s_Fields }
end

-- The key with each end replaced by its copy, for a connection a clone rewired.
local function CopyKey(p_Key, p_Copies)
	local s_Source, s_SourceId, s_Target, s_TargetId = tostring(p_Key):match('^([^_]+)_([^_]+)_([^_]+)_([^_]+)$')

	if s_Source == nil or p_Copies == nil then
		return Key(p_Key)
	end

	local s_SourceCopy = p_Copies[Key(s_Source)]
	local s_TargetCopy = p_Copies[Key(s_Target)]

	return Key(s_SourceCopy and s_SourceCopy.instanceGuid or s_Source) .. '_' .. s_SourceId .. '_' ..
		Key(s_TargetCopy and s_TargetCopy.instanceGuid or s_Target) .. '_' .. s_TargetId
end

-- The highest indexInBlueprint among the owner, the array's members and their components.
local function MaxIndexInBlueprint(p_Owner, p_Array)
	local s_Max = nil

	local function Visit(p_Container, p_Depth)
		if p_Container == nil or p_Depth > 8 or not p_Container:Is('GameObjectData') then
			return
		end

		local s_Data = GameObjectData(p_Container)

		if s_Data.indexInBlueprint < 65535 and (s_Max == nil or s_Data.indexInBlueprint > s_Max) then
			s_Max = s_Data.indexInBlueprint
		end

		if p_Container:Is('ComponentData') then
			local s_Components = ComponentData(p_Container).components

			for i = 1, #s_Components do
				Visit(s_Components[i], p_Depth + 1)
			end
		end
	end

	Visit(p_Owner, 0)

	for i = 1, #p_Array do
		Visit(p_Array[i], 1)
	end

	return s_Max
end

---The path of a field name such as 'sourceEvent.id'.
function EbxEdits.FieldPath(p_Name)
	local s_Path = {}

	for l_Step in p_Name:gmatch('[^%.]+') do
		table.insert(s_Path, l_Step)
	end

	return s_Path
end

-- Sets p_Fields (name -> { value }) on p_New of type p_TypeInfo. A dotted name sets a field of an inline struct, as
-- 'sourceEvent.id'.
local function AssignFields(p_New, p_TypeInfo, p_Fields, p_Copies)
	for l_Name, l_Field in pairs(p_Fields or {}) do
		local s_Target, s_Why = ResolveFrom(p_New, p_TypeInfo, EbxEdits.FieldPath(l_Name), p_Copies)

		if s_Target == nil then
			return nil, s_Why
		end

		local s_Done, s_SetWhy = Set(s_Target, l_Field.value, p_Copies)

		if not s_Done then
			return nil, l_Name .. ': ' .. s_SetWhy
		end
	end

	return p_New
end

-- A copy of p_Root with guid p_Guid and p_Edits (paths from the copy) written into a copy of their paths.
---@return DataContainer|nil copy, table|string copies (ClonePath), or why
local function CopyWithEdits(p_Root, p_Guid, p_Edits)
	local s_Copy, s_Copies, s_Failed = EbxEdits.ClonePath(p_Root, p_Edits, p_Guid)
	local s_Index, s_Why = next(s_Failed)

	if s_Index ~= nil then
		return nil, 'edit ' .. s_Index .. ': ' .. tostring(s_Why)
	end

	for _, l_Copy in pairs(s_Copies) do
		Pin(l_Copy, p_Root)
	end

	return s_Copy, s_Copies
end

local function CopyElement(p_Root, p_Element)
	local s_Guid = EbxEdits.ToGuid(p_Element.guid)

	if s_Guid == nil then
		return nil, 'the new element has no guid'
	end

	return CopyWithEdits(p_Root, s_Guid, p_Element.edits or {})
end

function NewElement(p_Owner, p_Array, p_Field, p_Element, p_Copies)
	if p_Element.source ~= nil then
		local s_Source = EbxEdits.Find(p_Element.source, p_Copies)

		if s_Source == nil then
			return nil, 'the source ' .. tostring(p_Element.source.instance) .. ' is not loaded'
		end

		local s_Copy, s_Why = CopyElement(s_Source, p_Element)

		if s_Copy == nil then
			return nil, s_Why
		end

		return AssignFields(s_Copy, s_Copy.typeInfo, p_Element.fields, p_Copies)
	end

	local s_TypeName = tostring(p_Element.type)
	local s_Connection = CONNECTION_FIELDS[p_Field]

	if s_Connection ~= nil and s_Connection ~= s_TypeName then
		return nil, 'a ' .. s_TypeName .. ' cannot go in ' .. p_Field
	end

	local s_Constructor = _G[s_TypeName]

	if s_Constructor == nil then
		return nil, 'unknown type ' .. s_TypeName
	end

	local s_New

	-- A struct element (a connection, a shader parameter) has no guid: the record's guid only names the add.
	if s_Connection ~= nil or not EbxEdits.IsA(s_Constructor.typeInfo, 'DataContainer') then
		s_New = s_Constructor()
	else
		local s_Guid = EbxEdits.ToGuid(p_Element.guid)

		if s_Guid == nil then
			return nil, 'the new ' .. s_TypeName .. ' has no guid'
		end

		s_New = s_Constructor(s_Guid)

		-- A stock entity data carries its position in the blueprint's entity list, a constructed one 65535.
		if p_Owner ~= nil and s_New:Is('GameObjectData') then
			local s_Max = MaxIndexInBlueprint(p_Owner, p_Array)

			if s_Max ~= nil then
				s_New.indexInBlueprint = s_Max + 1
			end
		end
	end

	if s_TypeName == 'EventConnection' then
		s_New.targetType = EventConnectionTargetType.EventConnectionTargetType_ClientAndServer
	end

	if p_Element.edits ~= nil and #p_Element.edits > 0 then
		local s_Why
		s_New, s_Why = CopyElement(s_New, p_Element)

		if s_New == nil then
			return nil, s_Why
		end
	end

	return AssignFields(s_New, s_Constructor.typeInfo, p_Element.fields, p_Copies)
end

---The server names a Synced Sequence by its data when it starts it. A client finds it only when a link or an event goes to it
---and it says that it takes events. So each one in the game does, and is the target of a link without a source.
function EbxEdits.LinkSyncedSequence(p_Owner, p_Container)
	if not p_Container:Is('SyncedSequenceEntityData') then
		return
	end

	EbxEdits.RaiseFlag(p_Container, 'isEventConnectionTarget', Realm.Realm_ClientAndServer)

	for i, l_Link in ipairs(p_Owner.linkConnections) do
		if l_Link.target ~= nil and l_Link.target.instanceGuid == p_Container.instanceGuid then
			-- After a restart of the round the level has the object again, as a new container.
			l_Link.target = p_Container
			p_Owner.linkConnections[i] = l_Link
			return
		end
	end

	local s_Link = LinkConnection()
	s_Link.target = p_Container
	p_Owner.linkConnections:add(s_Link)
end

-- New ends must be registered as receivers, a wire to the owner's descriptor needs its interface bridge
-- (FullEntityBus) and a networked event needs a network id for its bus (ServerEntityFactory, ClientEntityFactory).
local function MarkConnection(p_Owner, p_Connection, p_TypeName)
	if p_Connection.target:Is('GameObjectData') then
		EbxEdits.RaiseFlag(p_Connection.target, TARGET_FLAGS[p_TypeName], Realm.Realm_ClientAndServer)
	end

	if p_Connection.source ~= nil then
		EbxEdits.LinkSyncedSequence(p_Owner, p_Connection.source)
	end

	local s_Descriptor = p_Owner:Is('Blueprint') and Blueprint(p_Owner).descriptor or nil

	if s_Descriptor ~= nil and (Key(p_Connection.source.instanceGuid) == Key(s_Descriptor.instanceGuid) or
		Key(p_Connection.target.instanceGuid) == Key(s_Descriptor.instanceGuid)) then
		EbxEdits.RaiseFlag(p_Owner, 'interfaceHasConnections', true)
	end

	if p_TypeName == 'EventConnection' and NETWORKED_TARGET_TYPES[p_Connection.targetType] then
		EbxEdits.RaiseFlag(p_Owner, 'needNetworkId', true)
	end
end

---Adds p_New to the partition of p_Owner. A partition that stays loaded for the next level still has the element of the
---last one.
function EbxEdits.AddToPartition(p_New, p_Owner)
	local s_Partition = p_Owner.partitionGuid and ResourceManager:FindDatabasePartition(p_Owner.partitionGuid)

	if s_Partition == nil then
		return
	end

	local s_Last = s_Partition:FindInstance(p_New.instanceGuid)

	if s_Last ~= nil then
		s_Partition:RemoveInstance(s_Last)
	end

	s_Partition:AddInstance(p_New)
end

---A game mode can have another one inside, such as the size of a Conquest. The inner one finds what both have. It loads
---later, so its compartment has the higher number.
---@return DataContainer|nil container that p_Value refers to and that only the game mode has, of the innermost one
function EbxEdits.FindInGameMode(p_Value)
	if type(p_Value) ~= 'table' then
		return nil
	elseif p_Value.instance ~= nil then
		local s_Container = not EbxEdits.IsNullReference(p_Value) and EbxEdits.Find(p_Value) or nil
		local s_Partition = s_Container ~= nil and s_Container.partition or nil

		return s_Partition ~= nil and s_Partition.compartment > ResourceCompartment.ResourceCompartment_Game and
			s_Partition.compartment < ResourceCompartment.ResourceCompartment_Dynamic_ClientOnly_Begin_ and s_Container or nil
	end

	local s_Found = nil

	for _, l_Value in pairs(p_Value) do
		local s_Container = EbxEdits.FindInGameMode(l_Value)

		if s_Container ~= nil and (s_Found == nil or s_Container.partition.compartment > s_Found.partition.compartment) then
			s_Found = s_Container
		end
	end

	return s_Found
end

---Puts a new blueprint into the partition of something that it needs and that only the game mode has, if there is one.
---The objects of a blueprint get their collision from the part of the level that has the blueprint, and the server stops
---without it. The game mode finds what the level has too.
---@param p_Needed table the references of the blueprint, as values or records
---@return DataContainer the blueprint to use
function EbxEdits.JoinGameMode(p_New, p_Needed)
	local s_Owner = EbxEdits.FindInGameMode(p_Needed)

	if s_Owner == nil then
		return p_New
	end

	-- In a listen server the server part put its own there for both.
	local s_Shared = SharedUtils:IsListenServer() and SharedUtils:IsClientModule() and
		s_Owner.partition:FindInstance(p_New.instanceGuid)

	if s_Shared then
		return EbxEdits.Typed(s_Shared)
	end

	EbxEdits.AddToPartition(p_New, s_Owner)
	return p_New
end

local function Add(p_Target, p_Record, p_Copies)
	if not p_Target.typeInfo.array then
		return nil, StepText(p_Target.key) .. ' is not an array'
	end

	local s_New, s_Why = NewElement(p_Target.owner, p_Target.value, p_Target.key, p_Record.element or {}, p_Copies)

	if s_New == nil then
		return nil, s_Why
	end

	-- An array read before its owner was made writable stays read-only.
	p_Target.owner:MakeWritable()
	local s_Array = p_Target.holder[p_Target.key]

	if p_Record.index ~= nil and p_Record.index <= #s_Array then
		s_Array:insert(p_Record.index, s_New)
	else
		s_Array:add(s_New)
	end

	local s_Connection = CONNECTION_FIELDS[p_Target.key]

	if s_Connection ~= nil then
		MarkConnection(p_Target.owner, s_New, s_Connection)
	elseif EbxEdits.IsA(p_Target.typeInfo.elementType, 'DataContainer') then
		Pin(s_New, p_Target.owner)

		-- Later records name the new element.
		if p_Copies ~= nil then
			p_Copies[Key(s_New.instanceGuid)] = s_New
		else
			EbxEdits.AddToPartition(s_New, p_Target.owner)
		end
	end

	return { index = p_Record.index ~= nil and math.min(p_Record.index, #s_Array) or #s_Array, element = s_New }
end

-- Erases one element in place: rebuilding the array would assign every other element again, and an untouched
-- element can hold a lazy-loaded end that cannot be assigned.
local function Remove(p_Target, p_Record, p_Copies)
	if not p_Target.typeInfo.array then
		return nil, StepText(p_Target.key) .. ' is not an array'
	end

	p_Target.owner:MakeWritable()
	local s_Array = p_Target.holder[p_Target.key]

	local s_Connection = CONNECTION_FIELDS[p_Target.key] ~= nil
	local s_Wanted = s_Connection and CopyKey(p_Record.key, p_Copies) or nil

	for i = 1, #s_Array do
		local s_Member = s_Array[i]
		local s_Matches

		if s_Connection then
			s_Matches = EbxEdits.ConnectionKey(s_Member, p_Target.key) == s_Wanted
		else
			s_Matches = s_Member ~= nil and IsCopyOf(s_Member, p_Record.key, p_Copies)
		end

		if s_Matches then
			local s_Element = s_Connection and s_Member:Clone() or Typed(s_Member)
			s_Array:erase(i)
			return { index = i, element = s_Element }
		end
	end

	return nil, 'no element ' .. tostring(p_Record.key) .. ' in ' .. StepText(p_Target.key)
end

---How many ComponentData are in a components array and below them.
function EbxEdits.ComponentCount(p_Components)
	local s_Count = 0

	for i = 1, #p_Components do
		local s_Member = p_Components[i]

		if s_Member ~= nil and s_Member:Is('ComponentData') then
			s_Count = s_Count + 1 + EbxEdits.ComponentCount(Typed(s_Member).components)
		end
	end

	return s_Count
end

---Sets p_Entity's runtimeComponentCount to the ComponentData in its components tree. The engine sizes an entity's
---component collection by that count, so a component added or removed without it overruns the collection or leaves
---empty slots the entity reads as components. Stock data holds the same count (measured on the M1A2: 153).
function EbxEdits.CountComponents(p_Entity)
	local s_Entity = Writable(p_Entity)
	local s_Count = EbxEdits.ComponentCount(s_Entity.components)
	s_Entity.runtimeComponentCount = s_Count > 127 and s_Count - 256 or s_Count
end

local function CountComponentsAlong(p_Container, p_Path, p_Copies)
	for i = 0, #p_Path - 1 do
		local s_Data = p_Container

		if i > 0 then
			local s_Step = EbxEdits.Resolve(p_Container, { table.unpack(p_Path, 1, i) }, p_Copies)
			s_Data = s_Step and s_Step.value
		end

		if type(s_Data) == 'userdata' and s_Data.typeInfo ~= nil and EbxEdits.IsA(s_Data.typeInfo, 'GameEntityData') then
			EbxEdits.CountComponents(s_Data)
		end
	end
end

local function HasReference(p_Value)
	if type(p_Value) ~= 'table' then
		return false
	elseif p_Value.instance ~= nil then
		return not EbxEdits.IsNullReference(p_Value)
	end

	for _, l_Value in pairs(p_Value) do
		if HasReference(l_Value) then
			return true
		end
	end

	return false
end

local function IsInside(p_Path, p_Outer)
	for i, l_Step in ipairs(p_Outer) do
		if p_Path[i] ~= l_Step then
			return false
		end
	end

	return true
end

---Sets the part at p_Path (from step p_First on) of a JSON value. Its structs have the names of the shipped data.
function EbxEdits.SetPart(p_Value, p_Path, p_First, p_Part)
	for i = p_First, #p_Path do
		local s_Key = p_Path[i]

		for l_Name in pairs(type(s_Key) == 'string' and p_Value or {}) do
			if type(l_Name) == 'string' and l_Name:lower() == s_Key:lower() then
				s_Key = l_Name
			end
		end

		if type(s_Key) == 'table' or type(p_Value) ~= 'table' then
			return
		elseif i == #p_Path then
			p_Value[s_Key] = p_Part
		else
			p_Value = p_Value[s_Key]
		end
	end
end

local function PartitionKey(p_Container)
	return p_Container.partitionGuid ~= nil and Key(p_Container.partitionGuid) or nil
end

-- Remembers p_Before, the value of a target before p_Record changed it, when the record put a reference there.
local function RememberReference(p_Target, p_Record, p_Before)
	editCompartments = nil

	local s_Owner = Key(p_Target.owner.instanceGuid)
	local s_Edits = referenceEdits[s_Owner] or {}
	local s_Before = p_Before

	for i = #s_Edits, 1, -1 do
		local s_Edit = s_Edits[i]

		if IsInside(s_Edit.path, p_Target.tail) then
			if #s_Edit.path == #p_Target.tail then
				s_Before = s_Edit.value
			else
				EbxEdits.SetPart(s_Before, s_Edit.path, #p_Target.tail + 1, s_Edit.value)
			end

			table.remove(s_Edits, i)
		end
	end

	if HasReference(p_Record.value) then
		table.insert(s_Edits, { partition = PartitionKey(p_Target.owner), path = p_Target.tail, value = s_Before })
	end

	referenceEdits[s_Owner] = #s_Edits > 0 and s_Edits or nil
end

-- A copy of a record holds the same references as its source, so they go back to the same values.
local function CopyReferenceEdits(p_Source, p_Copy)
	editCompartments = nil

	for _, l_Edit in ipairs(referenceEdits[Key(p_Source.instanceGuid)] or {}) do
		local s_Copy = Key(p_Copy.instanceGuid)
		referenceEdits[s_Copy] = referenceEdits[s_Copy] or {}
		table.insert(referenceEdits[s_Copy], { partition = PartitionKey(p_Source), path = l_Edit.path, value = l_Edit.value })
	end
end

-- A spawner of another group reaches a spawn point through the interface of its group. The server stops when such a group
-- has nothing but spawn points, unless this flag keeps the group.
local function KeepSpawnPoints(p_Owner)
	if not p_Owner:Is('PrefabBlueprint') or PrefabBlueprint(p_Owner).descriptor == nil then
		return
	end

	for _, l_Member in pairs(PrefabBlueprint(p_Owner).objects) do
		if l_Member ~= nil and l_Member:Is('AlternateSpawnEntityData') then
			return EbxEdits.RaiseFlag(p_Owner, 'alwaysCreateEntityBusServer', true)
		end
	end
end

---Writes one set, add or remove record into p_Container (the record's target or its copy) in place.
---@return table|nil done { index, element } for add and remove, true for set; string|nil why
function EbxEdits.Write(p_Container, p_Record, p_Copies)
	local s_Ok, s_Done, s_Why = pcall(function()
		local s_Target, s_Why = EbxEdits.Resolve(p_Container, p_Record.path, p_Copies)

		if s_Target == nil then
			return nil, s_Why
		end

		if p_Record.op == 'add' or p_Record.op == 'remove' then
			local s_Done, s_OpWhy = (p_Record.op == 'add' and Add or Remove)(s_Target, p_Record, p_Copies)

			if s_Done ~= nil and s_Target.key == 'components' then
				CountComponentsAlong(p_Container, p_Record.path, p_Copies)
			end

			KeepSpawnPoints(s_Target.owner)

			return s_Done, s_OpWhy
		elseif p_Record.op ~= 'set' then
			return nil, 'unknown op ' .. tostring(p_Record.op)
		end

		-- A struct or array read before its owner was made writable stays read-only.
		s_Target.owner:MakeWritable()
		s_Target = EbxEdits.Resolve(p_Container, p_Record.path, p_Copies)

		-- RememberReference changes nothing for a value without a reference in a record that never held a written one.
		local s_CanHold = type(p_Record.value) == 'table' and
			(HasReference(p_Record.value) or referenceEdits[Key(s_Target.owner.instanceGuid)] ~= nil)
		local s_Before = nil

		-- Some structs can be written but have no JSON form as a whole.
		if s_CanHold then
			s_CanHold, s_Before = pcall(EbxEdits.Encode, s_Target, s_Target.value)
		end

		local s_Done, s_SetWhy = Set(s_Target, p_Record.value, p_Copies)

		if s_Done ~= nil and s_CanHold then
			RememberReference(s_Target, p_Record, s_Before)
		end

		KeepSpawnPoints(s_Target.owner)

		return s_Done, s_SetWhy
	end)

	if not s_Ok then
		return nil, tostring(s_Done)
	end

	return s_Done, s_Why
end

-- Sets a value of a list for WithValues, and puts the record that sets the old one before those in p_Before.
local function SetFor(p_Record, p_Before)
	local s_Container = EbxEdits.Find(p_Record.target)
	local s_Target = s_Container ~= nil and EbxEdits.Resolve(s_Container, p_Record.path) or nil

	if s_Target == nil then
		return nil, 'instance ' .. tostring(p_Record.target.instance) .. ' is not loaded'
	end

	table.insert(p_Before, 1, { op = 'set', target = p_Record.target, path = p_Record.path,
		value = EbxEdits.Encode(s_Target, s_Target.value) })

	return EbxEdits.Write(s_Container, p_Record)
end

-- Makes the copies of p_Records and calls p_Function while the targets of its set records have the values of these.
local function WithValues(p_Records, p_Function)
	local s_Before = {}
	local s_Why = nil

	for _, l_Record in ipairs(p_Records) do
		local s_Done, s_RecordWhy

		if l_Record.op == 'duplicate' then
			s_Done, s_RecordWhy = EbxEdits.Duplicate(l_Record)
		else
			s_Done, s_RecordWhy = SetFor(l_Record, s_Before)
		end

		if s_Done == nil then
			s_Why = s_RecordWhy
			break
		end
	end

	local s_Result = nil

	if s_Why == nil then
		s_Result, s_Why = p_Function()
	end

	for _, l_Record in ipairs(s_Before) do
		EbxEdits.Write(EbxEdits.Find(l_Record.target), l_Record)
	end

	return s_Result, s_Why
end

---The copy a duplicate record makes, added to the target's partition so that both realms find it by guid.
---@return DataContainer|nil copy, string|nil why
function EbxEdits.Duplicate(p_Record)
	local s_Guid = EbxEdits.ToGuid(p_Record.guid)

	if s_Guid == nil then
		return nil, "'" .. tostring(p_Record.guid) .. "' is not a guid"
	end

	local s_Existing = EbxEdits.Find({ partition = p_Record.target.partition, instance = p_Record.guid })

	if s_Existing ~= nil then
		return Typed(s_Existing)
	end

	if p_Record.type ~= nil then
		local s_Constructor = _G[tostring(p_Record.type)]
		local s_Partition = ResourceManager:FindDatabasePartition(Guid(p_Record.target.partition))

		if s_Constructor == nil or not EbxEdits.IsA(s_Constructor.typeInfo, 'DataContainer') then
			return nil, 'unknown type ' .. tostring(p_Record.type)
		elseif s_Partition == nil then
			return nil, 'the partition ' .. tostring(p_Record.target.partition) .. ' is not loaded'
		end

		local s_New = s_Constructor(s_Guid)

		for _, l_Edit in ipairs(p_Record.edits or {}) do
			local s_Done, s_Why = EbxEdits.Write(s_New, l_Edit)

			if s_Done == nil then
				return nil, s_Why
			end
		end

		s_Partition:AddInstance(s_New)
		Pin(s_New, { partitionGuid = s_Partition.guid })

		return s_New
	end

	local s_Source = EbxEdits.Find(p_Record.target)

	if s_Source == nil then
		return nil, 'instance ' .. tostring(p_Record.target.instance) .. ' is not loaded'
	end

	if s_Source:Is('Blueprint') and not p_Record.register then
		return nil, 'a copy of a blueprint needs network ids'
	end

	local s_Partition = ResourceManager:FindDatabasePartition(s_Source.partitionGuid)

	if s_Partition == nil then
		return nil, 'the partition of ' .. tostring(p_Record.target.instance) .. ' is not loaded'
	end

	if p_Record.edits ~= nil then
		local s_Copies = nil
		local s_Clone, s_Why = WithValues(p_Record.with or {}, function()
			local s_Copy, s_Made = CopyWithEdits(s_Source, s_Guid, p_Record.edits)
			s_Copies = s_Made

			return s_Copy, s_Copy == nil and s_Made or nil
		end)

		if s_Clone == nil then
			return nil, s_Why
		end

		for _, l_Copy in pairs(s_Copies) do
			s_Partition:AddInstance(l_Copy)
		end

		return s_Clone
	end

	local s_Copy = s_Source:Clone(s_Guid)
	s_Partition:AddInstance(s_Copy)
	Pin(s_Copy, s_Source)
	CopyReferenceEdits(s_Source, s_Copy)

	return Typed(s_Copy)
end

---Makes the copy of a duplicate record, or writes any other record into its target in place.
---@return any|nil done, string|nil why
function EbxEdits.Apply(p_Record)
	if p_Record.op == 'duplicate' then
		return EbxEdits.Duplicate(p_Record)
	end

	local s_Container = EbxEdits.Find(p_Record.target)

	if s_Container == nil then
		return nil, 'instance ' .. tostring(p_Record.target.instance) .. ' is not loaded'
	end

	return EbxEdits.Write(s_Container, p_Record)
end

local MEMBER_FIELDS = { 'object', 'objects', 'components', 'descriptor' }

-- The path from p_Container down to the member with instance guid p_Guid, through the fields that hold a blueprint's
-- entities and components, or nil.
local function MemberPath(p_Container, p_Guid, p_Depth)
	if p_Container == nil or p_Depth > 16 or p_Container.isLazyLoaded then
		return nil
	end

	if Key(p_Container.instanceGuid) == p_Guid then
		return {}
	end

	local s_Typed = Typed(p_Container)

	for _, l_Name in ipairs(MEMBER_FIELDS) do
		local s_Field = FieldInfo(s_Typed.typeInfo, l_Name)
		local s_Value = s_Field ~= nil and s_Typed[l_Name] or nil

		if s_Value ~= nil and s_Field.typeInfo.array then
			for i = 1, #s_Value do
				local s_Rest = s_Value[i] ~= nil and MemberPath(s_Value[i], p_Guid, p_Depth + 1)

				if s_Rest then
					return { l_Name, { guid = Key(s_Value[i].instanceGuid) }, table.unpack(s_Rest) }
				end
			end
		elseif s_Value ~= nil then
			local s_Rest = MemberPath(s_Value, p_Guid, p_Depth + 1)

			if s_Rest then
				return { l_Name, table.unpack(s_Rest) }
			end
		end
	end

	return nil
end

local function WithCollectorPaused(p_Function)
	if not collectgarbage('isrunning') then
		return p_Function()
	end

	collectgarbage('stop')
	local s_Results = table.pack(pcall(p_Function))
	collectgarbage('restart')

	if not s_Results[1] then
		error(s_Results[2], 0)
	end

	return table.unpack(s_Results, 2, s_Results.n)
end

---The guid ClonePath gives the copy of a container below a root that is copied as p_RootGuid.
function EbxEdits.CopyGuid(p_RootGuid, p_Guid)
	return EbxEdits.DeriveGuid(Key(p_RootGuid) .. '/' .. Key(p_Guid))
end

---The containers that the listed fields of p_Container lead to, and the same fields of those, in a fixed order.
---@param p_Fields string[] VEXT names of references or arrays of references
---@return DataContainer[]|nil containers, string|nil why, Guid|nil partition the one that has to load first
function EbxEdits.Follow(p_Container, p_Fields)
	local s_Found = {}
	local s_Seen = { [Key(p_Container.instanceGuid)] = true }
	local s_Next = p_Container
	local s_Index = 0

	while s_Next ~= nil do
		local s_Typed = Typed(s_Next)

		for _, l_Name in ipairs(p_Fields) do
			local s_Field = FieldInfo(s_Typed.typeInfo, l_Name)
			local s_Value = s_Field ~= nil and s_Typed[l_Name] or nil
			local s_IsArray = s_Field ~= nil and s_Field.typeInfo.array

			for i = 1, s_Value ~= nil and (s_IsArray and #s_Value or 1) or 0 do
				local s_Member = s_Value

				if s_IsArray then
					s_Member = s_Value[i]
				end

				if s_Member ~= nil and not s_Seen[Key(s_Member.instanceGuid)] then
					if s_Member.isLazyLoaded then
						local s_Partition = s_Member.partitionGuid
						s_Member = ResourceManager:FindInstanceByGuid(s_Partition, s_Member.instanceGuid)

						if s_Member == nil then
							return nil, l_Name .. ' is not loaded yet', s_Partition
						end
					end

					s_Seen[Key(s_Member.instanceGuid)] = true
					table.insert(s_Found, s_Member)
				end
			end
		end

		s_Index = s_Index + 1
		s_Next = s_Found[s_Index]
	end

	return s_Found
end

---The records of p_Root's partition that its references lead to, without p_Root. An asset has a resource of its own and
---stays shared.
---@return DataContainer[]
function EbxEdits.Members(p_Root)
	local s_Partition = Key(p_Root.partitionGuid)
	local s_Seen = { [Key(p_Root.instanceGuid)] = true }
	local s_Found = {}
	local s_Next = p_Root
	local s_Index = 0

	while s_Next ~= nil do
		EbxEdits.References(s_Next, function(_, p_Container)
			local s_Guid = Key(p_Container.instanceGuid)

			if not s_Seen[s_Guid] then
				s_Seen[s_Guid] = true

				if not p_Container.isLazyLoaded and PartitionKey(p_Container) == s_Partition and not p_Container:Is('Asset') then
					table.insert(s_Found, p_Container)
				end
			end
		end)

		s_Index = s_Index + 1
		s_Next = s_Found[s_Index]
	end

	return s_Found
end

---The partition of a reference in a value that is not loaded yet.
---@param p_Held table<string, boolean>|nil partitions that count as not loaded
---@return string|nil
function EbxEdits.MissingPartition(p_Value, p_Held)
	if type(p_Value) ~= 'table' then
		return nil
	end

	if p_Value.partition then
		local s_Partition = p_Value.partition:lower()
		local s_IsMissing = p_Held ~= nil and p_Held[s_Partition] or ResourceManager:FindDatabasePartition(Guid(s_Partition)) == nil

		return s_IsMissing and not EbxEdits.IsNullReference(p_Value) and s_Partition or nil
	end

	for _, l_Value in pairs(p_Value) do
		local s_Missing = EbxEdits.MissingPartition(l_Value, p_Held)

		if s_Missing ~= nil then
			return s_Missing
		end
	end
end

---The partition that has to load before a duplicate record can copy all that its edits follow, with the values that it needs.
---@return Guid|string|nil
function EbxEdits.NeededPartition(p_Record)
	local s_Missing = EbxEdits.MissingPartition(p_Record.with)

	if s_Missing ~= nil then
		return s_Missing
	end

	local s_Source = p_Record.op == 'duplicate' and p_Record.edits ~= nil and EbxEdits.Find(p_Record.target) or nil

	for _, l_Edit in ipairs(s_Source ~= nil and p_Record.edits or {}) do
		local s_Target = type(l_Edit.follow) == 'table' and EbxEdits.Resolve(s_Source, l_Edit.path) or nil

		if s_Target ~= nil and s_Target.value ~= nil then
			local _, _, s_Partition = EbxEdits.Follow(s_Target.value, l_Edit.follow)

			if s_Partition ~= nil then
				return s_Partition
			end
		end
	end
end

-- How many steps of a record's path lead to containers that ClonePath copies.
local function CopiedSteps(p_Record)
	return p_Record.op == 'copy' and #p_Record.path or #p_Record.path - 1
end

---Why a reference in a blueprint of the project cannot have this value, or nil. With Both the server names the reference by
---a network id, which it only has in the data of a level. The game of each player ends without it.
---@return string|nil why
function EbxEdits.StreamProblem(p_Field, p_Value)
	if p_Field == 'streamRealm' and p_Value == StreamRealm.StreamRealm_Both then
		return 'Stream Realm can\'t be Both in a prefab or on a placed object.'
	end

	return nil
end

---A copy of p_Root (instance guid p_RootGuid) and of every container a record's path passes through, with the
---records written into the copies. A connection add also copies the members its ends name, because their receiver
---flags belong to this copy. References and connection ends in the copies that name a copied original point at its
---copy. Containers off the paths stay shared with the stock ones. A lazy-loaded container on a path cannot be copied.
---Every other copy's guid derives from p_RootGuid and its original's, so all realms give a copy the same guid.
---The Lua collector is paused for the walk: a collection inside a reflective EBX walk kills the realm.
---@return DataContainer|nil clone, table copies (original instance guid in upper case -> copy, and every container an
---add made by its own guid), table failed (record index -> why)
function EbxEdits.ClonePath(p_Root, p_Records, p_RootGuid)
	return WithCollectorPaused(function()
		local s_Copies = {}
		local s_IsCopy = {}

		local function Copy(p_Container, p_Guid)
			local s_Guid = p_Guid or Guid(EbxEdits.CopyGuid(p_RootGuid, p_Container.instanceGuid))
			local s_Copy = Typed(Typed(p_Container):Clone(s_Guid))
			s_Copy:MakeWritable()
			s_Copies[Key(p_Container.instanceGuid)] = s_Copy
			s_IsCopy[Key(s_Copy.instanceGuid)] = true
			CopyReferenceEdits(p_Container, s_Copy)
			return s_Copy
		end

		local s_Clone = Copy(p_Root, p_RootGuid)

		-- Copies every container the first p_Count steps of p_Path land on, and points its holder at the copy.
		local function CopyAlong(p_Path, p_Count)
			for i = 1, p_Count do
				local s_Prefix = { table.unpack(p_Path, 1, i) }
				local s_Target, s_Why = EbxEdits.Resolve(s_Clone, s_Prefix, s_Copies)

				if s_Target == nil then
					return nil, s_Why
				end

				local s_Value = s_Target.value

				if s_Value ~= nil and EbxEdits.IsA(s_Target.typeInfo, 'DataContainer') and not s_IsCopy[Key(s_Value.instanceGuid)] then
					if s_Value.isLazyLoaded then
						return nil, StepText(s_Prefix[i]) .. ' is not loaded yet'
					end

					if s_Copies[Key(s_Value.instanceGuid)] == nil then
						Copy(s_Value)
					end

					local s_Done, s_WriteWhy = EbxEdits.Write(s_Clone, { op = 'set', path = s_Prefix,
						value = { partition = tostring(s_Value.partitionGuid), instance = tostring(s_Value.instanceGuid) } }, s_Copies)

					if not s_Done then
						return nil, s_WriteWhy
					end
				end
			end

			return true
		end

		-- Copies the members of the root and points every reference between them at the copies.
		local function CopyMembers()
			local s_Originals = EbxEdits.Members(p_Root)

			for _, l_Member in ipairs(s_Originals) do
				if s_Copies[Key(l_Member.instanceGuid)] == nil then
					Copy(l_Member)
				end
			end

			for _, l_Copy in pairs(s_Copies) do
				EbxEdits.References(l_Copy, function(p_Path, p_Container, p_Holder)
					local s_Copy = s_Copies[Key(p_Container.instanceGuid)]

					if s_Copy == nil or CONNECTION_FIELDS[p_Path[1]] ~= nil then
						return
					elseif #p_Path == 1 or #p_Path == 2 and type(p_Path[2]) == 'number' then
						p_Holder[p_Path[#p_Path]] = s_Copy
					else
						-- An inline struct is a copy when it is read.
						EbxEdits.Write(l_Copy, { op = 'set', path = p_Path, value = EbxEdits.Reference(p_Container) }, s_Copies)
					end
				end)
			end

			return true
		end

		-- Copies what the followed fields below the end of a record's path lead to.
		local function CopyFollowed(p_Record)
			local s_Members, s_Why = EbxEdits.Follow(EbxEdits.Resolve(p_Root, p_Record.path).value, p_Record.follow)

			if s_Members == nil then
				return nil, s_Why
			end

			for _, l_Member in ipairs(s_Members) do
				if s_Copies[Key(l_Member.instanceGuid)] == nil then
					Copy(l_Member)
				end
			end

			for _, l_Copy in pairs(s_Copies) do
				for _, l_Name in ipairs(p_Record.follow) do
					local s_Field = FieldInfo(l_Copy.typeInfo, l_Name)
					local s_Value = s_Field ~= nil and l_Copy[l_Name] or nil

					if s_Value ~= nil and s_Field.typeInfo.array then
						for i = 1, #s_Value do
							local s_Member = s_Value[i]

							if s_Member ~= nil and s_Copies[Key(s_Member.instanceGuid)] ~= nil then
								s_Value[i] = s_Copies[Key(s_Member.instanceGuid)]
							end
						end
					elseif s_Value ~= nil and s_Copies[Key(s_Value.instanceGuid)] ~= nil then
						l_Copy[l_Name] = s_Copies[Key(s_Value.instanceGuid)]
					end
				end
			end

			return true
		end

		local s_Added = {}

		local function IsBelowAdded(p_Path)
			for _, l_Step in ipairs(p_Path) do
				if type(l_Step) == 'table' and s_Added[Key(l_Step.guid)] then
					return true
				end
			end

			return false
		end

		local s_Failed = {}
		local s_BelowAdded = {}

		for i, l_Record in ipairs(p_Records) do
			local s_Ok, s_Why = true, nil

			if l_Record.op == 'add' then
				s_Added[Key(l_Record.element.guid)] = true
			end

			if IsBelowAdded(l_Record.path) then
				-- The element of an earlier record is there only when that record is written.
				s_BelowAdded[i] = true
			else
				s_Ok, s_Why = CopyAlong(l_Record.path, CopiedSteps(l_Record))
			end

			if s_Ok and l_Record.follow == 'partition' then
				s_Ok, s_Why = CopyMembers()
			elseif s_Ok and l_Record.follow ~= nil then
				s_Ok, s_Why = CopyFollowed(l_Record)
			end

			if s_Ok and l_Record.op == 'set' then
				s_Why = EbxEdits.StreamProblem(l_Record.path[#l_Record.path], l_Record.value)
				s_Ok = s_Why == nil
			end

			if s_Ok and l_Record.op == 'add' and CONNECTION_FIELDS[l_Record.path[#l_Record.path]] ~= nil then
				for _, l_End in ipairs({ 'source', 'target' }) do
					local s_End = l_Record.element.fields[l_End]
					local s_Path = s_End and MemberPath(s_Clone, Key(s_End.value.instance), 0)

					if s_Path ~= nil and #s_Path > 0 then
						s_Ok, s_Why = CopyAlong(s_Path, #s_Path)
					end
				end
			end

			if not s_Ok then
				s_Failed[i] = s_Why
			end
		end

		for _, l_Copy in pairs(s_Copies) do
			for l_Field, _ in pairs(CONNECTION_FIELDS) do
				local s_Array = FieldInfo(l_Copy.typeInfo, l_Field) ~= nil and l_Copy[l_Field] or nil

				for i = 1, s_Array and #s_Array or 0 do
					local s_Connection = s_Array[i]
					local s_Source = s_Connection.source and s_Copies[Key(s_Connection.source.instanceGuid)]
					local s_Target = s_Connection.target and s_Copies[Key(s_Connection.target.instanceGuid)]

					if s_Source ~= nil or s_Target ~= nil then
						s_Connection.source = s_Source or s_Connection.source
						s_Connection.target = s_Target or s_Connection.target
						s_Array[i] = s_Connection
					end
				end
			end
		end

		for i, l_Record in ipairs(p_Records) do
			if s_Failed[i] == nil and l_Record.op ~= 'copy' then
				local s_Done, s_Why = true, nil

				if s_BelowAdded[i] then
					s_Done, s_Why = CopyAlong(l_Record.path, CopiedSteps(l_Record))
				end

				if s_Done then
					s_Done, s_Why = EbxEdits.Write(s_Clone, l_Record, s_Copies)
				end

				if not s_Done then
					s_Failed[i] = s_Why
				end
			end
		end

		-- RestoreFlags must not take the flags of a copy, because a restart of a round can keep the copy with its wires.
		for _, l_Copy in pairs(s_Copies) do
			s_IsCopy[Key(l_Copy.instanceGuid)] = true
		end

		for l_Key, l_Flag in pairs(raisedFlags) do
			if s_IsCopy[l_Flag.instance] then
				raisedFlags[l_Key] = nil
			end
		end

		return s_Clone, s_Copies, s_Failed
	end)
end

-- Objects without a place in the world that the server sends to clients on their own. Clients make the others, such as a
-- sequence or a component, with the object that holds them.
local SENT = {
	AnimatedTransformEntityData = true, GunMasterKillCounterEntityData = true, RoundOverEntityData = true,
	SyncAnimationsEntityData = true, SyncedBoolEntityData = true, SyncedFloatEntityData = true, SyncedIntEntityData = true,
	SyncedSequenceEntityData = true, SyncedTransformEntityData = true,
}

---True when a container is sent between the realms by a network id, so that a copy of it must be registered.
function EbxEdits.NeedsNetworkId(p_TypeInfo)
	return EbxEdits.IsA(p_TypeInfo, 'Blueprint') or EbxEdits.IsA(p_TypeInfo, 'GameEntityData') or
		EbxEdits.IsA(p_TypeInfo, 'ReferenceObjectData') or EbxEdits.IsA(p_TypeInfo, 'UnlockAssetBase') or SENT[p_TypeInfo.name] == true
end

---Puts a container into the registry of its kind.
---@param p_Registry RegistryContainer
function EbxEdits.AddToRegistry(p_Registry, p_Container)
	if p_Container:Is('Blueprint') then
		p_Registry.blueprintRegistry:add(Typed(p_Container))
	elseif p_Container:Is('ReferenceObjectData') then
		p_Registry.referenceObjectRegistry:add(Typed(p_Container))
	elseif p_Container:Is('GameObjectData') then
		p_Registry.entityRegistry:add(Typed(p_Container))
	elseif p_Container:Is('UnlockAssetBase') then
		p_Registry.assetRegistry:add(Typed(p_Container))
	end
end

---The copies of the duplicate records and the new objects of the add records with register set, in record order. Every
---realm must give them network ids (ResourceManager:AddRegistry) at the same point, and before an id of them arrives.
---@return RegistryContainer registry, table missing the records whose copy or object does not exist
function EbxEdits.RegistryOf(p_Records)
	return WithCollectorPaused(function()
		local s_Registry = RegistryContainer()
		local s_Added = {}
		local s_Missing = {}

		local function Add(p_Copy)
			if s_Added[Key(p_Copy.instanceGuid)] then
				return
			end

			s_Added[Key(p_Copy.instanceGuid)] = true
			EbxEdits.AddToRegistry(s_Registry, p_Copy)
		end

		for _, l_Record in ipairs(p_Records) do
			if l_Record.register then
				local s_Copy = EbxEdits.Find({ partition = l_Record.target.partition,
					instance = l_Record.op == 'add' and l_Record.element.guid or l_Record.guid })

				if s_Copy == nil then
					table.insert(s_Missing, l_Record)
				else
					Add(s_Copy)

					for _, l_Edit in ipairs(l_Record.edits or {}) do
						for i = 1, CopiedSteps(l_Edit) do
							local s_Target = EbxEdits.Resolve(s_Copy, { table.unpack(l_Edit.path, 1, i) })

							if s_Target ~= nil and s_Target.value ~= nil and EbxEdits.IsA(s_Target.typeInfo, 'DataContainer') then
								Add(s_Target.value)
							end
						end

						if l_Edit.follow == 'partition' then
							local s_Members = EbxEdits.Members(s_Copy)
							-- A realm that makes the copy later can walk other references first.
							table.sort(s_Members, function(a, b) return Key(a.instanceGuid) < Key(b.instanceGuid) end)

							for _, l_Member in ipairs(s_Members) do
								Add(l_Member)
							end
						elseif l_Edit.follow ~= nil then
							for _, l_Member in ipairs(EbxEdits.Follow(EbxEdits.Resolve(s_Copy, l_Edit.path).value, l_Edit.follow)) do
								Add(l_Member)
							end
						end
					end
				end
			end
		end

		return s_Registry, s_Missing
	end)
end

---The container that stands in for p_Container after Replace, or p_Container.
function EbxEdits.Current(p_Container)
	local s_Entry = replaced[Key(p_Container.instanceGuid)]
	return s_Entry and s_Entry.current or Typed(p_Container)
end

---The shipped container p_Container replaced, or p_Container.
function EbxEdits.Original(p_Container)
	local s_Entry = replaced[Key(p_Container.instanceGuid)]
	return s_Entry and s_Entry.original or Typed(p_Container)
end

---Swaps a mutated copy of the current container into its partition and repoints every reference to it. The
---container entities were built from is never written, which keeps their later spawns alive. A blueprint's root
---object is refused when the blueprint is networked: replacing it under live vehicles kills the client.
---@param p_Mutate function(copy) -> true | false, why
---@return DataContainer|nil copy, string|nil why
function EbxEdits.Replace(p_Container, p_Mutate)
	local s_Key = Key(p_Container.instanceGuid)
	local s_Entry = replaced[s_Key]
	local s_Current = s_Entry and s_Entry.current or Typed(p_Container)
	local s_Partition = s_Entry and s_Entry.partition or ResourceManager:FindDatabasePartition(p_Container.partitionGuid)

	if s_Partition == nil then
		return nil, 'the partition of ' .. s_Key .. ' is not loaded'
	end

	local s_Primary = s_Partition.primaryInstance

	if s_Primary ~= nil and s_Primary:Is('Blueprint') and Blueprint(s_Primary).needNetworkId and
		(Key(s_Primary.instanceGuid) == s_Key or Key(Blueprint(s_Primary).object.instanceGuid) == s_Key) then
		return nil, 'the blueprint and root object of a networked blueprint cannot be replaced under live entities'
	end

	local s_Copy = Typed(s_Current:Clone(MathUtils:RandomGuid()))
	s_Copy:MakeWritable()

	local s_Ok, s_Done, s_Why = pcall(p_Mutate, s_Copy)

	if not s_Ok or not s_Done then
		return nil, tostring(s_Ok and s_Why or s_Done)
	end

	s_Partition:ReplaceInstance(s_Current, s_Copy, true)

	-- The partition now points at a Lua-owned copy, and the engine may still hold the one before it.
	Pin(s_Current, p_Container)
	Pin(s_Copy, p_Container)
	replaced[s_Key] = { original = s_Entry and s_Entry.original or s_Current, current = s_Copy, partition = s_Partition,
		partitionGuid = Key(s_Partition.guid) }

	return s_Copy
end

---Puts every replaced container's original back, while the partitions still exist.
function EbxEdits.RestoreReplaced()
	for _, l_Entry in pairs(replaced) do
		l_Entry.partition:ReplaceInstance(l_Entry.current, l_Entry.original, true)
	end

	replaced = {}
end

-- True when a JSON value names a record of p_Compartment.
local function PointsInto(p_Value, p_Compartment)
	if type(p_Value) ~= 'table' then
		return false
	elseif p_Value.instance ~= nil then
		local s_Container = not EbxEdits.IsNullReference(p_Value) and EbxEdits.Find(p_Value) or nil
		local s_Partition = s_Container ~= nil and s_Container.partition or nil

		return s_Partition ~= nil and s_Partition.compartment == p_Compartment
	end

	for _, l_Value in pairs(p_Value) do
		if PointsInto(l_Value, p_Compartment) then
			return true
		end
	end

	return false
end

-- A JSON value without its references to records of p_Compartment.
local function WithoutCompartment(p_Value, p_Compartment)
	if type(p_Value) ~= 'table' then
		return p_Value
	elseif p_Value.instance ~= nil then
		return PointsInto(p_Value, p_Compartment) and { partition = ZERO_GUID, instance = ZERO_GUID } or p_Value
	end

	local s_Result = {}

	for l_Key, l_Value in pairs(p_Value) do
		if type(l_Key) ~= 'number' then
			s_Result[l_Key] = WithoutCompartment(l_Value, p_Compartment)
		end
	end

	for _, l_Value in ipairs(p_Value) do
		if type(l_Value) ~= 'table' or l_Value.instance == nil or not PointsInto(l_Value, p_Compartment) then
			table.insert(s_Result, WithoutCompartment(l_Value, p_Compartment))
		end
	end

	return s_Result
end

Events:Subscribe('Engine:Update', function()
	editCompartments = nil
end)

-- By the instance guid of each owner that is loaded: its compartment (owner), and a set of those that its remembered
-- references are in.
local function EditCompartments()
	local s_Result = {}

	for l_Instance, l_Edits in pairs(referenceEdits) do
		local s_Owner = EbxEdits.Find({ partition = l_Edits[1].partition, instance = l_Instance })
		local s_Partition = s_Owner ~= nil and s_Owner.partition or nil

		if s_Partition ~= nil then
			local s_Compartments = { owner = s_Partition.compartment }
			s_Result[l_Instance] = s_Compartments

			for _, l_Edit in ipairs(l_Edits) do
				local s_Ok, s_Why = pcall(function()
					local s_Target = EbxEdits.Resolve(s_Owner, l_Edit.path)

					if s_Target ~= nil then
						VisitReferences(s_Target.holder, s_Target.key, s_Target.typeInfo, {}, '', function(_, p_Container)
							local s_Referenced = not p_Container.isLazyLoaded and p_Container.partition or nil

							if s_Referenced ~= nil then
								s_Compartments[s_Referenced.compartment] = true
							end
						end)
					end
				end)

				if not s_Ok then
					print('Could not read ' .. json.encode(l_Edit.path) .. ' of ' .. l_Instance .. ': ' .. tostring(s_Why))
				end
			end
		end
	end

	return s_Result
end

-- Puts the old values back into the fields that Write pointed at records of p_Compartment. True when Lua touched one of
-- those records, so that their handles must be collected before they go.
local function RevertReferences(p_Compartment)
	local s_Touched = false
	local s_Compartments = editCompartments or EditCompartments()

	for l_Instance, l_Edits in pairs(referenceEdits) do
		if s_Compartments[l_Instance] == nil then
			referenceEdits[l_Instance] = nil
		elseif s_Compartments[l_Instance].owner == p_Compartment then
			referenceEdits[l_Instance] = nil
			s_Touched = true
		elseif s_Compartments[l_Instance][p_Compartment] then
			local s_Owner = EbxEdits.Find({ partition = l_Edits[1].partition, instance = l_Instance })

			for i = #l_Edits, 1, -1 do
				local s_Edit = l_Edits[i]
				local s_Ok, s_Done, s_Why = pcall(function()
					local s_Target = EbxEdits.Resolve(s_Owner, s_Edit.path)
					local s_Value = s_Target ~= nil and EbxEdits.Encode(s_Target, s_Target.value) or nil

					if not PointsInto(s_Value, p_Compartment) then
						return true
					end

					s_Touched = true
					s_Target.owner:MakeWritable()
					-- The old value can also point into p_Compartment, when the scripts before a reload wrote it.
					local s_Done, s_Why = Set(EbxEdits.Resolve(s_Owner, s_Edit.path), WithoutCompartment(s_Edit.value, p_Compartment))

					if not s_Done then
						-- A shipped reference that never loaded cannot be assigned.
						Set(EbxEdits.Resolve(s_Owner, s_Edit.path), WithoutCompartment(s_Value, p_Compartment))
					end

					return s_Done, s_Why
				end)

				if not s_Ok or not s_Done then
					print('Could not put back ' .. json.encode(s_Edit.path) .. ' of ' .. l_Instance .. ': ' .. tostring(s_Ok and s_Why or s_Done))
				end
			end
		end
	end

	-- The clears of the level come in different frames. A value that went back can name a record of another weapon.
	local s_Keep = not s_Touched and p_Compartment >= ResourceCompartment.ResourceCompartment_Dynamic_ClientOnly_Begin_
	editCompartments = s_Keep and s_Compartments or nil

	return s_Touched
end

---Remembers the references of a copy of ClonePath that was made before the scripts were reloaded, so that
---RevertReferences takes them out. Their old values are not known any more, so they become null.
function EbxEdits.RememberCopy(p_Copy)
	editCompartments = nil

	WithCollectorPaused(function()
		local s_Compartment = p_Copy.partition.compartment
		local s_Owners = EbxEdits.Members(p_Copy)
		table.insert(s_Owners, p_Copy)

		for _, l_Owner in ipairs(s_Owners) do
			local s_Edits = {}

			EbxEdits.References(l_Owner, function(p_Path, p_Container)
				local s_Partition = not p_Container.isLazyLoaded and p_Container.partition or nil

				if s_Partition ~= nil and s_Partition.compartment > s_Compartment then
					table.insert(s_Edits, { partition = PartitionKey(l_Owner), path = p_Path, value = EbxEdits.NULL_REFERENCE })
				end
			end)

			-- A record that the copy shares with the level can have its old values already.
			if #s_Edits > 0 and referenceEdits[Key(l_Owner.instanceGuid)] == nil then
				referenceEdits[Key(l_Owner.instanceGuid)] = s_Edits
			end
		end
	end)
end

Events:Subscribe('Level:Destroy', function()
	EbxEdits.RestoreReplaced()
	pinned = {}
end)

-- Fires before the compartment's partitions are destroyed, so the originals can still go back.
Events:Subscribe('ResourceManager:ClearCompartment', function(p_Compartment)
	local s_Reverted = RevertReferences(p_Compartment)
	local s_Kept = {}

	for _, l_Pin in ipairs(pinned) do
		if l_Pin.compartment ~= p_Compartment then
			table.insert(s_Kept, l_Pin)
		end
	end

	local s_Dropped = s_Reverted or #s_Kept < #pinned
	pinned = s_Kept

	for l_Key, l_Entry in pairs(replaced) do
		if l_Entry.partition.compartment == p_Compartment then
			l_Entry.partition:ReplaceInstance(l_Entry.current, l_Entry.original, true)
			replaced[l_Key] = nil
			s_Dropped = true
		end
	end

	if s_Dropped then
		collectgarbage('collect')
	end
end)

-- A new load of a partition brings its shipped containers and flags back.
Events:Subscribe('Partition:Loaded', function(p_Partition)
	editCompartments = nil
	local s_Guid = Key(p_Partition.guid)

	for l_Key, l_Entry in pairs(replaced) do
		if l_Entry.partitionGuid == s_Guid then
			replaced[l_Key] = nil
		end
	end

	for l_Key, l_Flag in pairs(raisedFlags) do
		if l_Flag.partition == s_Guid then
			raisedFlags[l_Key] = nil
		end
	end

	for l_Instance, l_Edits in pairs(referenceEdits) do
		if l_Edits[1].partition == s_Guid then
			referenceEdits[l_Instance] = nil
		end
	end
end)

return EbxEdits
