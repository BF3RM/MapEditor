---@class EBXManager
EBXManager = class 'EBXManager'

local m_Logger = Logger("EBXManager", false)

function EBXManager:__init(p_Realm)
	m_Logger:Write("Initializing EBXManager: " .. tostring(p_Realm))
	self.m_Realm = p_Realm
end

function EBXManager:OnLevelDestroy()
	-- Containers constructed in Lua and added to an array (ApplyArrayOp) are Lua-owned: the array
	-- holds no reference the collector respects, so they are pinned here for the level's lifetime.
	self.m_Pinned = {}
	self.m_RuntimeGuids = {}
	self.m_StockGuids = {}
end

--- Was the container with this instance guid constructed at runtime by an add op?
---
--- Entities built from such a container are freed by their PARENT entity's teardown, and must not
--- be Destroy()ed or sent Disable/Stop by GameObject:Destroy (see the runtime branch there).
--- Measured 2026-12-09 on a LoadingPallet (docs/VERIFICATION.md): Destroy() of the runtime
--- entity through the engine alone is fine and the engine stops listing it; Destroy() of it AND
--- of the object's root entity, in either order, kills the dedicated server (an execute fault at
--- 0x69746E45, "Enti", or eip = 0); left alone, the root's teardown frees it and the engine's
--- live list is back to the stock count. Firing Disable/Stop at it is a separate hazard: a
--- CompareBoolEntity dies on either event even when it is a STOCK gamemode entity.
function EBXManager:IsRuntimeGuid(p_Guid)
	if p_Guid == nil or self.m_RuntimeGuids == nil then
		return false
	end

	return self.m_RuntimeGuids[tostring(p_Guid):upper()] == true
end

--- The highest indexInBlueprint among the array's owner, its members and their nested components
--- (nil when none of them carries one, e.g. an array that is not of GameObjectData).
function EBXManager:MaxIndexInBlueprint(p_Instance, p_Array)
	local s_Max = nil

	local function Visit(p_DC, p_Depth)
		if p_DC == nil or p_Depth > 8 then
			return
		end

		pcall(function()
			local s_Typed = _G[p_DC.typeInfo.name](p_DC)
			local s_Index = s_Typed.indexInBlueprint

			if type(s_Index) == 'number' and s_Index < 65535 and (s_Max == nil or s_Index > s_Max) then
				s_Max = s_Index
			end

			local s_Children = s_Typed.components

			if s_Children ~= nil then
				for i = 1, #s_Children do
					Visit(s_Children[i], p_Depth + 1)
				end
			end
		end)
	end

	Visit(p_Instance, 0)

	local s_Count = 0
	pcall(function() s_Count = #p_Array end)

	for i = 1, s_Count do
		Visit(p_Array[i], 1)
	end

	return s_Max
end

--- The highest position (from 0) in `components` that the physics of this entity data names:
--- physicsPartInfos and partLinks count the components instead of pointing at them. nil without one.
function EBXManager:LastPhysicsComponent(p_Instance)
	local s_Last = nil
	local s_Count = 0

	pcall(function() s_Count = #p_Instance.components end)

	local function Visit(p_ArrayName, p_Names)
		local s_Array = nil
		local s_Length = 0

		-- most types with components have neither array
		pcall(function()
			s_Array = p_Instance[p_ArrayName]
			s_Length = #s_Array
		end)

		for i = 1, s_Length do
			local s_Element = s_Array[i]
			pcall(function() s_Element = _G[s_Element.typeInfo.name](s_Element) end)

			for _, l_Name in ipairs(p_Names) do
				local s_Position = nil
				pcall(function() s_Position = s_Element[l_Name] end)

				-- a number past the end names no component
				if type(s_Position) == 'number' and s_Position < s_Count and (s_Last == nil or s_Position > s_Last) then
					s_Last = s_Position
				end
			end
		end
	end

	Visit('physicsPartInfos', { 'partComponentIndex' })
	Visit('partLinks', { 'partComponentIndex1', 'partComponentIndex2' })

	return s_Last
end

--- An edited container is copied under a new guid, but a remove names the stock one.
function EBXManager:RememberStockGuid(p_CloneGuid, p_StockGuid)
	self.m_StockGuids = self.m_StockGuids or {}
	self.m_StockGuids[tostring(p_CloneGuid)] = tostring(p_StockGuid)
end

--- Does this edit reach a container that p_Copy still shares with the blueprint? A copy has only the containers
--- on the way to the edits it was made for; to write into another one is to change every object of this kind.
---@param p_Copy DataContainer the object's own copy of its blueprint
---@param p_Field table override chain node
---@return boolean
function EBXManager:LeavesCopy(p_Copy, p_Field)
	local s_Found = {}
	self:CollectPathContainers(p_Copy, p_Field, s_Found)
	s_Found[tostring(p_Copy.instanceGuid)] = nil

	for l_Guid, _ in pairs(s_Found) do
		if (self.m_StockGuids or {})[l_Guid] == nil and not self:IsRuntimeGuid(l_Guid) then
			return true
		end
	end

	return false
end

--- Is this override node a STRUCTURAL edit (add/remove an array element) rather than a value?
---
--- Node shape: { field = 'components', op = 'add', typeName = 'SpotLightEntityData',
---               key = '<guid of the new element>', fields = { radius = { type = 'Float32', value = 5 }, ... } }
---         or: { field = 'components', op = 'remove', guid = '<instanceGuid of the element>' }
--- The override path such a node records is '<path>.<field>#add:<key>' / '#remove:<guid>', so each
--- op is its own entry and survives save/load like a value override does.
function EBXManager:IsArrayOp(p_Field)
	return type(p_Field) == 'table' and (p_Field.op == 'add' or p_Field.op == 'remove')
end

--- The STRUCTURAL node of an override chain (the add/remove op it ends in), or nil for a value
--- chain. A chain arrives wrapped (`{field='object', value={field='components', op='add', ...}}`),
--- so IsArrayOp on the top node answers for the wrapper, never for the op.
---@param p_Field table override chain node
---@return table|nil
function EBXManager:StructuralLeaf(p_Field)
	local s_Node = p_Field
	local s_Guard = 0

	while type(s_Node) == 'table' and s_Guard < 64 do
		if self:IsArrayOp(s_Node) then
			return s_Node
		end

		s_Node = s_Node.value
		s_Guard = s_Guard + 1
	end

	return nil
end

--- Apply an add/remove to the array `p_Instance[p_Field.field]`. p_Instance is already writable and
--- cast (SetField did that). Returns the override path, or nil (logged) when refused.
---
--- The VEXT array wrapper exposes add() and clear() (both used by LevelInjector/Patches); there is
--- no remove(), so a removal rebuilds the array: read every member, clear, add back all but one.
--- Members are re-added through their TYPED wrapper -- a raw DataContainer is silently dropped.
function EBXManager:ApplyArrayOp(p_Instance, p_Field, p_Path)
	local s_FieldName = tostring(p_Field.field)
	local s_Array = nil
	local s_Ok, s_Err = pcall(function() s_Array = p_Instance[s_FieldName] end)

	if not s_Ok or s_Array == nil then
		m_Logger:Error("ApplyArrayOp: no array '" .. s_FieldName .. "' on " ..
			tostring(p_Instance.typeInfo and p_Instance.typeInfo.name) .. " (" .. tostring(s_Err) .. ")")
		return nil
	end

	if p_Field.op == 'add' then
		local s_TypeName = tostring(p_Field.typeName)
		local s_Ctor = _G[s_TypeName]

		if type(s_Ctor) ~= 'table' and type(s_Ctor) ~= 'function' and type(s_Ctor) ~= 'userdata' then
			m_Logger:Error("ApplyArrayOp: unknown type '" .. s_TypeName .. "'")
			return nil
		end

		-- Only types measured to survive a full add / edit / remove / delete cycle may be built at
		-- runtime (ME_CONFIG.COMPONENT_ADD_ALLOWED); the measured failure is not the build but the
		-- later teardown of an entity built from a runtime container (docs/VERIFICATION.md).
		if ME_CONFIG.COMPONENT_ADD_UNRESTRICTED ~= true and
			not (ME_CONFIG.COMPONENT_ADD_ALLOWED or {})[s_TypeName] then
			m_Logger:Error("ApplyArrayOp: refusing to add a " .. s_TypeName .. ": not in " ..
				"ME_CONFIG.COMPONENT_ADD_ALLOWED (only types measured to survive teardown are built at runtime)")
			return nil
		end

		local s_Key = tostring(p_Field.key or GenerateGuid())
		local s_New = nil
		local s_CtorOk, s_CtorErr = pcall(function() s_New = s_Ctor(Guid(s_Key)) end)

		if not s_CtorOk or s_New == nil then
			-- Not every type takes a guid; fall back to the no-arg constructor.
			s_CtorOk, s_CtorErr = pcall(function() s_New = s_Ctor() end)
		end

		if not s_CtorOk or s_New == nil then
			m_Logger:Error("ApplyArrayOp: could not construct a " .. s_TypeName .. ": " .. tostring(s_CtorErr))
			return nil
		end

		-- The container is NOT registered in a partition on purpose. DatabasePartition:AddInstance
		-- works at runtime (the container then reports the partition and ResourceManager finds it)
		-- and was measured to change nothing about the teardown deaths, so it buys only a second
		-- owner to keep consistent (docs/VERIFICATION.md, 2026-12-09).

		-- A constructed GameObjectData carries indexInBlueprint = 65535 (uint16 "unset"); every
		-- stock entity data in a blueprint carries its position in the blueprint's entity list
		-- (root object 0, components 1, 2, ...). Give the new one the next free index. Measured to
		-- be neither the cause of nor the cure for the teardown deaths; kept because it is what a
		-- stock component carries and the bake emits it.
		if ME_CONFIG.COMPONENT_ADD_INDEX ~= false then
			local s_Max = self:MaxIndexInBlueprint(p_Instance, s_Array)

			if s_Max ~= nil then
				pcall(function() s_New.indexInBlueprint = s_Max + 1 end)
			end
		end

		-- Enum-typed members of the new type (realm, isEventConnectionTarget, ...): written as numbers
		-- below, because SetField's value path has no printable spelling for an enum leaf.
		local s_EnumFields = {}

		pcall(function()
			for _, l_Info in ipairs(getFields(s_New.typeInfo)) do
				if l_Info.typeInfo ~= nil and l_Info.typeInfo.enum then
					s_EnumFields[firstToLower(l_Info.name)] = true
				end
			end
		end)

		-- The realm the engine builds this component's entity in. The constructor leaves
		-- Realm_Server, which makes the SERVER build an entity for a client-only type (a
		-- SpotLightEntityData with realm Server killed the dedicated server on the add, measured).
		-- The chain may carry `fields.realm`; otherwise the per-type default from Config is used,
		-- the same on both realms because it is a constant, not a lookup into loaded data.
		if s_EnumFields.realm and (p_Field.fields == nil or p_Field.fields.realm == nil) then
			local s_Defaults = ME_CONFIG.COMPONENT_ADD_DEFAULT_REALM or {}
			local s_Realm = s_Defaults[s_TypeName]

			if s_Realm == nil then
				s_Realm = s_Defaults['*'] or Realm.Realm_ClientAndServer
			end

			pcall(function() s_New.realm = s_Realm end)
		end

		-- Initial field values, each written through the normal value path (type checks included).
		for l_Name, l_Leaf in pairs(p_Field.fields or {}) do
			local s_LeafField = { field = l_Name, type = l_Leaf.type, value = l_Leaf.value, ref = l_Leaf.ref }

			if s_EnumFields[tostring(l_Name)] then
				local s_Number = tonumber(l_Leaf.value)
				local s_EnumOk = s_Number ~= nil and pcall(function() s_New[l_Name] = s_Number end)

				if not s_EnumOk then
					m_Logger:Error("ApplyArrayOp: enum value for '" .. tostring(l_Name) .. "' on the new " ..
						s_TypeName .. " was refused (" .. tostring(l_Leaf.value) .. "); the component is NOT added")
					return nil
				end
			elseif self:SetField(s_New, s_LeafField, '') == nil then
				m_Logger:Error("ApplyArrayOp: initial value for '" .. tostring(l_Name) .. "' on the new " ..
					s_TypeName .. " was refused; the component is NOT added")
				return nil
			end
		end

		local s_AddOk, s_AddErr = pcall(function() s_Array:add(s_New) end)

		if not s_AddOk then
			m_Logger:Error("ApplyArrayOp: add() refused the new " .. s_TypeName .. ": " .. tostring(s_AddErr))
			return nil
		end

		self.m_Pinned = self.m_Pinned or {}
		self.m_Pinned[#self.m_Pinned + 1] = s_New
		self.m_RuntimeGuids = self.m_RuntimeGuids or {}
		self.m_RuntimeGuids[s_Key:upper()] = true

		return p_Path .. '.' .. s_FieldName .. '#add:' .. s_Key
	end

	-- remove
	local s_Target = tostring(p_Field.guid)
	local s_Kept = {}
	local s_Removed = false
	local s_Count = 0
	local s_LastPhysics = s_FieldName == 'components' and self:LastPhysicsComponent(p_Instance) or nil

	pcall(function() s_Count = #s_Array end)

	for i = 1, s_Count do
		local s_Member = s_Array[i]

		if s_Member ~= nil then
			local s_Guid = nil
			pcall(function() s_Guid = tostring(s_Member.instanceGuid) end)

			local s_IsTarget = s_Guid ~= nil and (s_Guid == s_Target or (self.m_StockGuids or {})[s_Guid] == s_Target)

			if s_IsTarget and not s_Removed then
				if s_LastPhysics ~= nil and i - 1 <= s_LastPhysics then
					m_Logger:Error("ApplyArrayOp: not removing component " .. i .. ": the physics of this model counts " ..
						"its parts by position up to component " .. (s_LastPhysics + 1))
					return nil
				end

				s_Removed = true
			else
				local s_Typed = s_Member
				pcall(function() s_Typed = _G[s_Member.typeInfo.name](s_Member) end)
				s_Kept[#s_Kept + 1] = s_Typed
			end
		end
	end

	if not s_Removed then
		m_Logger:Error("ApplyArrayOp: no element " .. s_Target .. " in '" .. s_FieldName .. "' to remove")
		return nil
	end

	local s_RebuildOk, s_RebuildErr = pcall(function()
		s_Array:clear()

		for _, l_Member in ipairs(s_Kept) do
			s_Array:add(l_Member)
		end
	end)

	if not s_RebuildOk then
		m_Logger:Error("ApplyArrayOp: rebuilding '" .. s_FieldName .. "' failed: " .. tostring(s_RebuildErr))
		return nil
	end

	return p_Path .. '.' .. s_FieldName .. '#remove:' .. s_Target
end

function EBXManager:SetFields(p_Overrides)
	for _, v in pairs(p_Overrides) do
		m_Logger:Write(_)
		m_Logger:Write(v)
		self:SetField(v.field, v.reference, v.type)
	end
end

--- Collect the DataContainers an override chain passes THROUGH, root first.
---
--- Mirrors SetField's descent without writing anything. Used to clone only the path an edit
--- touches instead of the whole blueprint: DataContainerExt:DeepCopy takes a
--- {originalGuid -> newGuid} map and copies a child ONLY if it is listed, so every container from
--- the root down to the edited one has to be in that map or the copy is unreachable — an unlisted
--- child is neither copied nor descended into.
---@param p_Instance DataContainer
---@param p_Field table override chain node
---@param p_Out table accumulator, guid string -> true
function EBXManager:CollectPathContainers(p_Instance, p_Field, p_Out)
	if p_Instance == nil or p_Field == nil then
		return
	end

	local s_Guid = nil
	pcall(function() s_Guid = tostring(p_Instance.instanceGuid) end)

	if s_Guid ~= nil and s_Guid ~= "nil" then
		p_Out[s_Guid] = true
	end

	-- A reference assignment terminates here just like a printable leaf: its `value` is a
	-- {partitionGuid, instanceGuid} descriptor, not another node to descend into. So does an
	-- array op: the container that OWNS the array is the last one that has to be cloned.
	if isPrintable(p_Field.type) or p_Field.ref == true or type(p_Field.value) ~= 'table' or self:IsArrayOp(p_Field) then
		return
	end

	local s_Casted = p_Instance
	pcall(function() s_Casted = _G[p_Instance.typeInfo.name](p_Instance) end)

	local s_Next = nil
	pcall(function() s_Next = s_Casted[p_Field.field] end)

	if s_Next == nil then
		return
	end

	self:CollectPathContainers(s_Next, p_Field.value, p_Out)
end

--- Assign one field on a VEXT usertype, catching the binding's throw.
---
--- `instance[name] = value` on a field the type does not have (or with a value the binding cannot
--- convert) does not return false -- sol raises "cannot set (new_index) into this object", and
--- that is a Lua error thrown out of whatever command is running, which aborts the rest of the
--- command batch on that realm. Measured with a Boolean written to a field name that exists on
--- ReferenceObjectData but not on StaticModelEntityData. A refused write must be a return value.
---@return boolean ok, string|nil err
local function m_Assign(p_Instance, p_FieldName, p_Value)
	return pcall(function()
		p_Instance[p_FieldName] = p_Value
	end)
end

function EBXManager:SetField(p_Instance, p_Field, p_Path)
	-- Guard a malformed override chain: a non-printable node whose nested `.value` is nil (e.g.
	-- the edited path runs through a null/unresolved reference, as in some VisualEnvironment
	-- sub-objects). Recursing into it would index a nil field and throw an UNHANDLED error that
	-- aborts the command AND spams — the server must never die on a bad edit. Skip the field.
	if p_Field == nil then
		m_Logger:Error("SetField: nil field at path '" .. tostring(p_Path) ..
			"' — malformed override chain (edited path runs through a nil value); skipping.")
		return p_Path or ''
	end

	m_Logger:Write(tostring(p_Path) .. "/" .. tostring(p_Field.field))

	if p_Instance ~= nil then
		if p_Instance.instanceGuid ~= nil then
			p_Instance:MakeWritable()
			p_Instance = _G[p_Instance.typeInfo.name](p_Instance)
		end

		-- Structural edit: add/remove an element of the array this node names.
		if self:IsArrayOp(p_Field) then
			-- A revert node is consumed by GameObject:SetOverrides (it drops the recorded op and
			-- re-clones). One reaching this point has nothing to apply; report its path, touch nothing.
			if p_Field.revert == true then
				local s_Suffix = p_Field.op == 'add' and ('#add:' .. tostring(p_Field.key)) or ('#remove:' .. tostring(p_Field.guid))
				return p_Path .. '.' .. tostring(p_Field.field) .. s_Suffix
			end

			return self:ApplyArrayOp(p_Instance, p_Field, p_Path)
		end

		-- Reference assignment -------------------------------------------------------------
		--
		-- A terminal, exactly like a printable leaf. The edit grammar otherwise has no verb but
		-- "assign a scalar": every descriptor recurses on the field name until isPrintable() is
		-- true, so there was no shape that could say "point this field at that instance" and the
		-- inspector could browse a reference but never change one.
		--
		-- `value` is { partitionGuid, instanceGuid }; a nil/absent value clears the reference.
		-- Resolution mirrors PartitionSerializer's fallback: try partition+instance first, then a
		-- global search by instance guid, because Frostbite leaves partitionGuid ZERO for imported
		-- references and resolves those globally at load.
		if p_Field.ref == true then
			local s_Target = nil
			local s_Val = p_Field.value

			if type(s_Val) == 'table' and s_Val.instanceGuid ~= nil then
				local s_Part = s_Val.partitionGuid

				if s_Part ~= nil and tostring(s_Part) ~= '00000000-0000-0000-0000-000000000000' then
					pcall(function()
						s_Target = ResourceManager:FindInstanceByGuid(Guid(tostring(s_Part)), Guid(tostring(s_Val.instanceGuid)))
					end)
				end

				if s_Target == nil then
					pcall(function()
						s_Target = ResourceManager:SearchForInstanceByGuid(Guid(tostring(s_Val.instanceGuid)))
					end)
				end

				-- Refuse a target whose type the field cannot hold.
				--
				-- This is a HARD requirement, not validation politeness: assigning a
				-- type-mismatched DataContainer kills the client process outright — no Lua error,
				-- nothing catchable, the same native failure mode as GH #202's parentRepresentative.
				-- pcall does not help. Verified by driving the reference picker with an
				-- ObjectBlueprint into a field that wanted something else.
				--
				-- p_Field.type is the field's DECLARED type as the inspector knows it. Walk the
				-- target's inheritance chain so a subclass is still accepted; if the declared type
				-- is unknown (older callers omit it) the assignment is refused rather than
				-- attempted, because the failure is unrecoverable.
				if s_Target ~= nil then
					local s_Want = p_Field.type

					if s_Want == nil or s_Want == '' then
						m_Logger:Error("SetField: refusing reference assignment to '" ..
							tostring(p_Field.field) .. "': no declared field type to check against, " ..
							"and a mismatched reference takes the client down.")
						-- nil, NOT a path: GameObject:SetOverride records an override for any path it gets back,
						-- which would persist an edit that was refused and never applied.
						return nil
					end

					-- Walk the inheritance chain, BOUNDED.
					--
					-- typeInfo.super does not reliably terminate: at the root it keeps returning a
					-- non-nil typeInfo rather than nil, so an unbounded `while s_Info ~= nil` loop
					-- never ends for a type that does NOT match. That hangs the game — no crash, no
					-- dump, the editor simply disappears — and it only ever terminated before
					-- because a MATCHING type breaks out early. Every mismatched reference hung,
					-- which is precisely the case this guard exists to handle.
					--
					-- Bounded by depth and by self-reference; on exhaustion the type is treated as
					-- NOT matching, so the refusal path runs rather than a blind assignment.
					local s_Ok = false
					local s_Info = nil
					pcall(function() s_Info = s_Target.typeInfo end)

					local s_Depth = 0

					while s_Info ~= nil and s_Depth < 32 do
						local s_Name = nil
						pcall(function() s_Name = s_Info.name end)

						if s_Name == s_Want then
							s_Ok = true
							break
						end

						local s_Super = nil
						pcall(function() s_Super = s_Info.super end)

						-- The chain is done when super stops moving, not only when it is nil.
						if s_Super == nil or s_Super == s_Info then
							break
						end

						s_Info = s_Super
						s_Depth = s_Depth + 1
					end

					if not s_Ok then
						local s_Got = 'unknown'
						pcall(function() s_Got = tostring(s_Target.typeInfo.name) end)
						m_Logger:Error("SetField: refusing to point '" .. tostring(p_Field.field) ..
							"' at a " .. s_Got .. "; the field takes a " .. tostring(s_Want) ..
							" and a mismatched reference crashes the client.")
						-- nil, NOT a path: GameObject:SetOverride records an override for any path it gets back,
						-- which would persist an edit that was refused and never applied.
						return nil
					end
				end

				-- Refuse to write a reference we could not resolve: assigning nil here would
				-- silently NULL the field instead of reporting that the target is unavailable.
				if s_Target == nil then
					m_Logger:Error("SetField: could not resolve reference target " ..
						tostring(s_Val.partitionGuid) .. "/" .. tostring(s_Val.instanceGuid) ..
						" for '" .. tostring(p_Field.field) .. "'; leaving the field unchanged.")
					-- nil, NOT a path: GameObject:SetOverride records an override for any path it gets back,
					-- which would persist an edit that was refused and never applied.
					return nil
				end
			end

			-- Assign the TYPED wrapper, not the raw DataContainer. A raw container is silently
			-- rejected — the field reads back nil afterwards with no error — the same way every
			-- other write in this file casts via _G[typeInfo.name] before touching a field.
			local s_Assign = s_Target

			if s_Target ~= nil then
				pcall(function() s_Assign = _G[s_Target.typeInfo.name](s_Target) end)
			end

			local s_AssignOk, s_AssignErr = m_Assign(p_Instance, p_Field.field, s_Assign)

			if not s_AssignOk then
				m_Logger:Error("Refusing reference write to '" .. tostring(p_Field.field) .. "' on " ..
					tostring(p_Instance.typeInfo and p_Instance.typeInfo.name) .. ": " .. tostring(s_AssignErr))
				return nil
			end

			return p_Path .. '.' .. p_Field.field
		end

		if isPrintable(p_Field.type) then -- Set value directly
			-- ParseType returns nil when the value cannot be represented in the field's type --
			-- e.g. "abc" typed into a float. Assigning that nil to a typed engine field takes the
			-- realm down, so refuse the write and report failure instead. Callers treat a nil
			-- return as "this override did not apply" and keep it rather than discarding it.
			local s_Value = ParseType(p_Field.type, p_Field.value)

			if s_Value == nil then
				m_Logger:Error("Refusing to write " .. tostring(p_Field.field) .. ": '" ..
					tostring(p_Field.value) .. "' is not a valid " .. tostring(p_Field.type))
				return nil
			end

			local s_AssignOk, s_AssignErr = m_Assign(p_Instance, p_Field.field, s_Value)

			if not s_AssignOk then
				-- Typically "no such field on this type": the inspector's field name did not match
				-- the engine type's binding (or the type has no such member at all).
				m_Logger:Error("Refusing to write '" .. tostring(p_Field.field) .. "' on " ..
					tostring(p_Instance.typeInfo and p_Instance.typeInfo.name) .. ": " .. tostring(s_AssignErr))
				return nil
			end

			return p_Path .. '.' .. p_Field.field
		elseif p_Field.value ~= nil and type(p_Field.value) ~= 'table' then
			-- An enum: its type is the name of the enum, and its value a number instead of the next node.
			local s_Enum = tonumber(p_Field.value)

			if s_Enum == nil then
				m_Logger:Error("Refusing to write enum " .. tostring(p_Field.field) ..
					": '" .. tostring(p_Field.value) .. "' is not a number")
				return nil
			end

			local s_AssignOk, s_AssignErr = m_Assign(p_Instance, p_Field.field, s_Enum)

			if not s_AssignOk then
				m_Logger:Error("Refusing to write enum '" .. tostring(p_Field.field) .. "': " .. tostring(s_AssignErr))
				return nil
			end

			return p_Path .. '.' .. p_Field.field
		else
			local s_TypeInfo = p_Instance.typeInfo

			if s_TypeInfo then
				if s_TypeInfo.array then -- Go to the array index
					return self:SetField(p_Instance[p_Field.field], p_Field.value, p_Path .. '.' .. p_Field.field)
				else
					return self:SetField(p_Instance[p_Field.field], p_Field.value, p_Path .. '.' .. p_Field.field)
				end
			else-- It's not a primitive value and it's not an array, so it's either an instance or a struct. Either way, process that bitch.
				return self:SetField(p_Instance[p_Field.field], p_Field.value, p_Path .. '.' .. p_Field.field)
			end
		end
	else
		m_Logger:Error("No instance passed: " .. p_Field.field)
	end
end

-- The LIVE serializer emits VEXT engine type-names (Float32/Uint32/Int64/CString/…)
-- while the old webx JSON used pipeline names (Single/Int32/UInt32/String). Handle BOTH:
-- otherwise ParseType returns nil for a modern type-name, and assigning nil to a typed
-- engine field throws ("expected number, received nil") — which aborted the whole edit
-- in GameObject:SetOverride before Disable/Enable, so nothing ever applied.
local s_NumericTypes = {
	Single = true, Double = true,
	Float8 = true, Float16 = true, Float32 = true, Float64 = true,
	Int8 = true, Int16 = true, Int32 = true, Int64 = true,
	Uint8 = true, Uint16 = true, Uint32 = true, Uint64 = true,
	UInt16 = true, UInt32 = true, UInt64 = true,
	SByte = true, Byte = true, Enum = true,
}
local s_StringTypes = { String = true, CString = true }

--- Coerce a WebUI value into the field's type.
---
--- Returns nil when the value cannot be represented -- that is the "invalid input" signal, and
--- EVERY caller must check it before assigning. Writing nil into a typed engine field kills the
--- realm, which is what a bad value in a numeric box used to do: tonumber("abc") is nil, and it
--- went straight into the field.
function ParseType(p_Type, p_Val)
	if p_Type == "Boolean" then
		return p_Val == true or p_Val == "true"
	end

	if s_NumericTypes[p_Type] then
		-- nil for anything non-numeric, including "", "abc" and NaN/inf spellings.
		return tonumber(p_Val)
	end

	if s_StringTypes[p_Type] then
		return tostring(p_Val)
	end

	-- Vectors: one bad component used to reach the constructor as nil and throw there. Validate
	-- every component first and report the whole value as invalid instead.
	if p_Type == "Vec2" or p_Type == "Vec3" or p_Type == "Vec4" then
		if type(p_Val) ~= "table" then
			return nil
		end

		local s_Keys = { "x", "y" }

		if p_Type ~= "Vec2" then s_Keys[#s_Keys + 1] = "z" end
		if p_Type == "Vec4" then s_Keys[#s_Keys + 1] = "w" end

		local s_Parts = {}

		for i, l_Key in ipairs(s_Keys) do
			s_Parts[i] = tonumber(p_Val[l_Key])

			if s_Parts[i] == nil then
				return nil
			end
		end

		if p_Type == "Vec2" then return Vec2(s_Parts[1], s_Parts[2]) end
		if p_Type == "Vec3" then return Vec3(s_Parts[1], s_Parts[2], s_Parts[3]) end
		return Vec4(s_Parts[1], s_Parts[2], s_Parts[3], s_Parts[4])
	end

	-- A transform arrives as a plain table too, and a typed field does not take one.
	if p_Type == "LinearTransform" and type(p_Val) == "table" then
		local s_Vectors = {}

		for i, l_Key in ipairs({ "left", "up", "forward", "trans" }) do
			s_Vectors[i] = ParseType("Vec3", p_Val[l_Key])

			if s_Vectors[i] == nil then
				return nil
			end
		end

		return LinearTransform(s_Vectors[1], s_Vectors[2], s_Vectors[3], s_Vectors[4])
	end

	if p_Type == "Guid" then
		-- A malformed guid string throws inside the constructor.
		local s_Ok, s_Guid = pcall(Guid, tostring(p_Val))
		return s_Ok and s_Guid or nil
	end

	-- Fallback: an unlisted enum/number spelling -> number; otherwise the raw value.
	-- A nil from here means "not representable"; call sites refuse the write rather than assigning
	-- it, since assigning nil to a typed engine field takes the realm down.
	local s_Number = tonumber(p_Val)
	if s_Number ~= nil then
		return s_Number
	end

	return p_Val
end

EBXManager = EBXManager()

return EBXManager
