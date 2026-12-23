---@class DataContainerExt
---@overload fun():DataContainerExt
DataContainerExt = class "DataContainerExt"

local m_Logger = Logger("DataContainerExt", false)
require "__shared/Util/StringExtensions"

local m_CopiedObjects = nil

-- Type name -> the result of getFieldGroups and getFields. Callers must not change it.
local m_FieldGroups = {}
local m_Fields = {}

-- Run a reflective walk of EBX with the Lua collector PAUSED.
--
-- Walking a blueprint's fields (typeInfo -> arrays -> struct elements -> their fields) while the
-- collector is running kills the realm: the native side ends up asking Lua for a 0x8d39bd12-byte
-- allocation ("Your game has run out of memory", exit 8) or faults at an ASCII address (exit 0).
-- Measured 2026-12-11, no client, no spawn, nothing but DeepCopy of Vehicles/BMP2/BMP2's edited
-- path in a loop: dead after 12-53 copies on 4 of 4 boots; with the collector stopped for the
-- copy, 300 of 300 on 2 of 2. The same walk in a bare mod (vu-devenv repros/clone-alias, no
-- MapEditor) survives the default collector because its tiny heap almost never collects mid-walk,
-- and dies on the first copy once the collector is made as busy as it is in MapEditor's heap --
-- with no Clone() at all, only reads of the stock blueprint. So this is not MapEditor's data; it
-- is a collection landing inside the walk. Every vehicle edit, on both realms, went through here.
--
-- Nested walks run inside the outer pause; an error restarts the collector and is re-raised.
-- Global (WithLuaCollectorPaused) because the PartitionSerializer's walks need the same guard.
local function m_WithCollectorPaused(p_Fn)
	if not collectgarbage('isrunning') then
		return p_Fn()
	end

	collectgarbage('stop')
	local s_Results = table.pack(pcall(p_Fn))
	collectgarbage('restart')

	if not s_Results[1] then
		m_CopiedObjects = nil
		error(s_Results[2], 0)
	end

	return table.unpack(s_Results, 2, s_Results.n)
end

WithLuaCollectorPaused = m_WithCollectorPaused

function DataContainerExt:ShallowCopy(p_Instance, p_Guid)
	p_Guid = p_Guid or GenerateGuid()

	if p_Instance == nil then
		m_Logger:Error('Parameter p_Instance was nil.')
		return
	end

	if p_Instance.isLazyLoaded then
		m_Logger:Error('The instance is being lazy loaded, thus it can\'t be prepared for editing. Instance type: "' .. p_Instance.typeInfo.name)-- maybe add callstack
		return _G[p_Instance.typeInfo.name](p_Instance)
	end

	if p_Instance.isReadOnly == nil then
		-- If .isReadOnly is nil it means that its not a DataContainer, it's a Structure. We return it casted
		m_Logger:Write('The instance '..p_Instance.typeInfo.name.." is not a DataContainer, it's a Structure")
		return _G[p_Instance.typeInfo.name](p_Instance)
	end

	if p_Instance.instanceGuid == nil then
		m_Logger:Error('Instance.instanceGuid is nil. Instance type: ' .. p_Instance.typeInfo.name)
		return nil
	end

	local s_Clone = p_Instance:Clone(p_Guid)

	-- Remember that this guid is a RUNTIME clone. "No partition guid" cannot tell (VEXT reports the
	-- zero guid for any container reached through another one, stock or not), and the overlay
	-- serializer, trusting it, walked a BMP2 clone's whole stock graph down into SoundGraphData --
	-- a type whose field reads kill the server (PartitionSerializer:_IsRuntimeDc).
	g_RuntimeCloneGuids = g_RuntimeCloneGuids or {}
	pcall(function() g_RuntimeCloneGuids[tostring(s_Clone.instanceGuid):upper()] = true end)

	local s_CastedClone = _G[s_Clone.typeInfo.name](s_Clone)

	if s_CastedClone ~= nil and s_CastedClone.typeInfo.name ~= s_Clone.typeInfo.name then
		m_Logger:Error('PrepareInstanceForEdit() - Failed to prepare instance of type ' .. s_Clone.typeInfo.name)
		return nil
	end

	-- NOTE: if something is crashing this print can be useful to track it. Check if the latest output is this print and what instance it is
	-- m_Logger:Write('Cloned instance '..p_Instance.typeInfo.name..", instance guid: "..tostring(p_Instance.instanceGuid))

	return s_CastedClone
end

--- Clones the passed instance, as well as all children and grandchildren that match the Guids in @p_DeepCopiedChildrenGuids
--- @p_DeepCopiedChildrenGuids: object. Keys are guid of original as string, value is custom guid as Guid
--- { instanceGuidString = customGuid, instanceGuidString2 = customGuid2, ...}
--- For it to work correctly you should pass all Guids that lead to the DataContainers that you want to modify
function DataContainerExt:DeepCopy(p_Instance, p_DeepCopiedChildrenGuids, p_CurrentDepth)
	p_DeepCopiedChildrenGuids = p_DeepCopiedChildrenGuids or {}
	p_CurrentDepth = p_CurrentDepth or 0

	if p_CurrentDepth == 0 and collectgarbage('isrunning') then
		return m_WithCollectorPaused(function()
			return self:DeepCopy(p_Instance, p_DeepCopiedChildrenGuids, 0)
		end)
	end

	if p_Instance == nil then
		m_Logger:Error("Instance is nil")
		return
	end

	if m_CopiedObjects == nil then
		m_CopiedObjects = {}
	end

	local s_Clone = _G[p_Instance.typeInfo.name](p_Instance)
	p_Instance = _G[p_Instance.typeInfo.name](p_Instance)

	-- Shallow copy p_Instance if it's a DataContainer, ignore if it's a structure
	if p_Instance.instanceGuid ~= nil then
		if p_Instance.isLazyLoaded then
			-- Report this at ERROR level: it is the exact point a clone silently degrades into
			-- "returned the original", which the caller then treats as a failed clone and answers
			-- by editing the SHARED blueprint instead. Naming the container that bailed is the
			-- difference between "a clone failed somewhere" and knowing what to preload.
			m_Logger:Error("LAZY-BAIL: " .. tostring(p_Instance.typeInfo.name) ..
				" guid=" .. tostring(p_Instance.instanceGuid) ..
				" is lazy-loaded; cloning returns the ORIGINAL from here down.")
			return p_Instance
		end

		if m_CopiedObjects[tostring(p_Instance.instanceGuid)] ~= nil then
			return m_CopiedObjects[tostring(p_Instance.instanceGuid)]
		end

		-- Use custom guid if available
		if p_DeepCopiedChildrenGuids[tostring(p_Instance.instanceGuid)] then
			m_Logger:Write('Found custom guid: '..tostring(p_DeepCopiedChildrenGuids[tostring(p_Instance.instanceGuid)])..", original instanceGuid "..tostring(p_Instance.instanceGuid))

			s_Clone = self:ShallowCopy(p_Instance, p_DeepCopiedChildrenGuids[tostring(p_Instance.instanceGuid)])

			if s_Clone == nil then
				m_Logger:Write('Cloning returned nil')
			end

			m_CopiedObjects[tostring(p_Instance.instanceGuid)] = s_Clone
		end
	end

	self:_deepCopyFields(s_Clone, p_DeepCopiedChildrenGuids, p_CurrentDepth)

	if p_CurrentDepth == 0 then
		local s_Copies = m_CopiedObjects
		m_CopiedObjects = nil
		return s_Clone, s_Copies
	end

	return s_Clone
end


function DataContainerExt:_deepCopyFields(p_Clone, p_DeepCopiedChildrenGuids, p_CurrentDepth)
	-- A struct is not cast, because the cast can be a copy and connection endpoints must change in the array itself.
	if p_Clone.instanceGuid ~= nil then
		p_Clone = _G[p_Clone.typeInfo.name](p_Clone)
	end

	local s_TypeInfo = p_Clone.typeInfo

	-- We look for fields that are DCs to clone them
	local s_Fields = getFields(s_TypeInfo)

	for _, l_Field in pairs(s_Fields) do
		if l_Field.typeInfo ~= nil then
			local s_Name = firstToLower(l_Field.name)

			if l_Field.typeInfo.array then
				local s_Array = p_Clone[s_Name]
				-- A nil elementType makes indexing .name throw and kills the whole copy, which the caller
				-- then answers by editing the SHARED blueprint. Leave such members shared instead.
				local s_ElementType = l_Field.typeInfo.elementType

				if s_Array ~= nil and s_ElementType ~= nil then
					for i = #s_Array, 1, -1 do
						local s_Member = s_Array[i]

						if s_Member ~= nil and not isPrintable(s_ElementType.name) and not s_ElementType.enum then
							self:_deepCopyStructOrDC(p_Clone, s_Name, i, p_DeepCopiedChildrenGuids, p_CurrentDepth)
						end
					end
				end
				-- It's an object or structure
			elseif not isPrintable(l_Field.typeInfo.name) and not l_Field.typeInfo.enum then
				self:_deepCopyStructOrDC(p_Clone, s_Name, nil, p_DeepCopiedChildrenGuids, p_CurrentDepth)
			end
		else
			m_Logger:Write("typeInfo nil ?")
		end
	end
end

function DataContainerExt:_deepCopyStructOrDC(p_Clone, p_FieldName, p_FieldIndex, p_DeepCopiedChildrenGuids, p_CurrentDepth)
	local s_FieldInstance = p_Clone[p_FieldName]

	-- For DCs that are in an array
	if p_FieldIndex then
		s_FieldInstance = s_FieldInstance[p_FieldIndex]
	end

	if s_FieldInstance == nil then
		return
	end

	if s_FieldInstance.instanceGuid == nil then -- Structure
		self:_deepCopyFields(s_FieldInstance, p_DeepCopiedChildrenGuids, p_CurrentDepth)
	else -- DataContainer
		self:_deepCopyDC(p_Clone, p_FieldName, p_FieldIndex, p_DeepCopiedChildrenGuids, p_CurrentDepth)
	end
end

function DataContainerExt:_deepCopyDC(p_Clone, p_FieldName, p_FieldIndex, p_DeepCopiedChildrenGuids, p_CurrentDepth)
	local s_FieldInstance = p_Clone[p_FieldName]

	-- For DCs that are in an array
	if p_FieldIndex then
		s_FieldInstance = s_FieldInstance[p_FieldIndex]
	end

	-- Filter DataContainer
	if s_FieldInstance.typeInfo.name ~= "DataContainer" then
		-- Only clone field if it was specified in the path array.
		if p_DeepCopiedChildrenGuids[tostring(s_FieldInstance.instanceGuid)] then
			if p_FieldIndex then
				p_Clone[p_FieldName][p_FieldIndex] = self:DeepCopy(s_FieldInstance, p_DeepCopiedChildrenGuids, p_CurrentDepth + 1)
			else
				p_Clone[p_FieldName] = self:DeepCopy(s_FieldInstance, p_DeepCopiedChildrenGuids, p_CurrentDepth + 1)
			end
		end
	end
end

--- Fields grouped by the type that DECLARES them, base-most group first.
---
--- getFields() is built on top of this, so the two can never disagree about order or membership:
--- the inspector wants to show a header per declaring type, and deriving that from a SECOND walk
--- would be a second chance to drift from the walk that produced the fields.
---
--- A type that declares no fields of its own contributes no group -- an empty header in the
--- inspector is noise, and the flattened field list is identical either way.
---@param p_TypeInfo TypeInfo
---@param p_Depth number|nil recursion guard, see below
---@return table { { name = <declaring type name>, fields = { <FieldInformation>, ... } }, ... }
function getFieldGroups(p_TypeInfo, p_Depth)
	local s_Groups = {}

	if p_TypeInfo == nil then
		return s_Groups
	end

	if p_Depth == nil and m_FieldGroups[p_TypeInfo.name] ~= nil then
		return m_FieldGroups[p_TypeInfo.name]
	end

	local s_Depth = p_Depth or 0

	-- BOUNDED, unlike the walk this replaces. typeInfo.super does not reliably terminate: at the
	-- root it can keep handing back a non-nil typeInfo rather than nil (see EBXManager:SetField,
	-- where an unbounded version of exactly this loop hung the game with no crash and no dump).
	-- The "stop above DataContainer" test below is the only reason the old recursion terminated,
	-- which is fine for a DataContainer chain and nothing else -- structs go through here too.
	if s_Depth < 32 and p_TypeInfo.super ~= nil and p_TypeInfo.super ~= p_TypeInfo then
		if p_TypeInfo.super.name ~= "DataContainer" then
			for _, l_Group in ipairs(getFieldGroups(p_TypeInfo.super, s_Depth + 1)) do
				table.insert(s_Groups, l_Group)
			end
		end
	end

	local s_Own = {}

	if p_TypeInfo.fields ~= nil then
		-- ipairs, NOT pairs: fields must come out in DECLARATION order.
		--
		-- The groups were already base-most first, but pairs() iterates a Lua table in whatever
		-- order it likes, so the fields WITHIN each type came out scrambled -- correct grouping,
		-- arbitrary contents, which still reads as "the ordering is wrong". typeInfo.fields is a
		-- sequence, so ipairs walks it in the order the type declares.
		for _, l_Field in ipairs(p_TypeInfo.fields) do
			table.insert(s_Own, l_Field)
		end
	end

	if #s_Own > 0 then
		table.insert(s_Groups, { name = p_TypeInfo.name, fields = s_Own })
	end

	if p_Depth == nil then
		m_FieldGroups[p_TypeInfo.name] = s_Groups
	end

	return s_Groups
end

--- Every field of a type INCLUDING inherited ones, base-most declaration first.
function getFields(p_TypeInfo)
	local s_Fields = {}

	if p_TypeInfo == nil then
		return s_Fields
	end

	if m_Fields[p_TypeInfo.name] ~= nil then
		return m_Fields[p_TypeInfo.name]
	end

	for _, l_Group in ipairs(getFieldGroups(p_TypeInfo)) do
		for _, l_Field in ipairs(l_Group.fields) do
			table.insert(s_Fields, l_Field)
		end
	end

	m_Fields[p_TypeInfo.name] = s_Fields

	return s_Fields
end

function isPrintable(p_Type)
	if p_Type == "CString" or
	p_Type == "Single" or
	p_Type == "Float8" or
	p_Type == "Float16" or
	p_Type == "Float32" or
	p_Type == "Float64" or
	p_Type == "Int8" or
	p_Type == "Int16" or
	p_Type == "Int32" or
	p_Type == "Int64" or
	p_Type == "Uint8" or
	p_Type == "Uint16" or
	p_Type == "Uint32" or
	p_Type == "Uint64" or
	p_Type == "LinearTransform" or
	p_Type == "Vec2" or
	p_Type == "Vec3" or
	p_Type == "Vec4" or
	p_Type == "Boolean" or
	p_Type == "Guid" or
	p_Type == "SByte" then
		return true
	end

	return false
end

--- Field name as VEXT exposes it in Lua.
---
--- VEXT lowercases the leading ACRONYM RUN, not just the first character:
---     Name -> name,  FLIRValue -> flirValue,  MPMode -> mpMode,  ID -> id
---
--- This used to be `gsub("^%L", string.lower)`, which lowercases only character 1 and so produced
--- `fLIRValue` / `mPMode` -- names that do not exist. Reading them returned nil, so the deep-copy
--- walkers below skipped those fields entirely and left their sub-containers SHARED with the
--- original: a per-instance edit under any acronym-named field silently leaked to every instance.
--- Values were unaffected (the copy itself is a native :Clone()); only traversal was.
---
--- Note the parentheses: gsub returns (string, count), and returning both would pass a stray
--- integer to anything calling this inline.
function firstToLower(p_String)
	if p_String == nil or p_String == '' then
		return p_String
	end

	local s_Run = p_String:match('^%u+')

	if s_Run == nil then
		return p_String
	end

	if #s_Run == 1 then
		return (p_String:sub(1, 1):lower() .. p_String:sub(2))
	end

	if #s_Run == #p_String then
		return p_String:lower()
	end

	-- The last capital of the run starts the next word: FLIR|Value, MP|Mode.
	return (s_Run:sub(1, #s_Run - 1):lower() .. p_String:sub(#s_Run))
end

function GenerateGuid()
	return Guid(h()..h()..h()..h().."-"..h()..h().."-"..h()..h().."-"..h()..h().."-"..h()..h()..h()..h()..h()..h(), "D")
end

function h()
	local s_Vars = {"A","B","C","D","E","F","0","1","2","3","4","5","6","7","8","9"}
	return s_Vars[math.floor(MathUtils:GetRandomInt(1,16))]..s_Vars[math.floor(MathUtils:GetRandomInt(1,16))]
end

-- Singleton.
if g_DataContainerExt == nil then
	g_DataContainerExt = DataContainerExt()
end

return g_DataContainerExt
