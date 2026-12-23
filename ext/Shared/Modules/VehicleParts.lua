---@class VehicleParts
---Vehicle PARTS: extra components (a mesh, wings, an engine, a seat, a weapon, ...) added to a VEHICLE
---blueprint's chassis, so every vehicle spawned from that blueprint carries them -- a dirt bike with
---wings. The same mechanism serves any component type a stock vehicle carries under its chassis
---(tools/vehicle_component_survey.py lists them per vehicle).
---
---Why the blueprint and not one instance: a vehicle is a NETWORKED blueprint, and the engine builds a
---networked entity only from a resource it can name on the wire (docs/vehicle-edit-crash.md, "Why
---per-instance vehicle edits are not possible"). So a part belongs to the vehicle TYPE, exactly like
---Apply to Blueprint. Every realm builds the same containers from the same plain-data layer, with
---the same instance guids (derived from the blueprint guid, the layer version and the part key).
---
---How it reaches the engine: the chassis (VehicleEntityData.components[i], a ChassisComponentData) is
---REPLACED, never written: a clone of the STOCK chassis gets the parts appended to its `components`
---and `DatabasePartition:ReplaceInstance(current, clone, true)` repoints the blueprint at it. Writing
---a container that live entities were built from breaks every later spawn of that vehicle; replacing
---it does not (docs/vehicle-edit-crash.md, "SOLVED: modify by replacement"). Each apply rebuilds from
---the stock chassis, so the layer is the whole truth and re-applying is idempotent; an empty layer
---puts the stock chassis back. Vehicles already standing keep the chassis they were built from: the
---server respawns the editor's instances after an apply (VehiclePartManager), level vehicles pick the
---parts up when they next spawn.
---
---Every clone is PINNED for the lifetime of the mod: the partition references Lua-owned containers,
---and a collected one leaves the partition pointing at freed memory (VehiclePreview's
---m_ReplacementClones measured exactly that death). Every clone/copy runs under
---WithLuaCollectorPaused (a collection landing inside a reflective EBX walk kills the realm).
---
---Layer entry, plain JSON (the same on every realm):
---  { name, partitionGuid, instanceGuid, version,
---    parts = { { key, label?, typeName?, source? = {partitionGuid, instanceGuid},
---                transform? = {left,up,forward,trans}, edits? = { <override chain rooted at the part> } } } }
---A part is either a COPY of a stock component (`source`: any component container of any loaded
---vehicle, its references kept) or a NEW container of `typeName`. `edits` are the inspector's override
---chains, applied to the part; a chain that descends through a reference to a container the part does
---not own clones that container first (copy on write), so editing a copied wing's lift never writes the
---stock helicopter's WingPhysicsData.
VehicleParts = class 'VehicleParts'

---@type Logger
local m_Logger = Logger('VehicleParts', true)

local ZERO_GUID = '00000000-0000-0000-0000-000000000000'

---Everything ever swapped into a partition, and the stock containers it replaced. Never released: see
---the header. One chassis clone + its parts per apply.
local m_Pinned = {}

local function Pin(p_DC)
	if p_DC ~= nil then
		m_Pinned[#m_Pinned + 1] = p_DC
	end

	return p_DC
end

local function Cast(p_DC)
	local s_Typed = p_DC

	pcall(function() s_Typed = _G[p_DC.typeInfo.name](p_DC) end)

	return s_Typed
end

local function IsContainer(p_Value)
	if p_Value == nil or type(p_Value) ~= 'userdata' then
		return false
	end

	local s_Ok, s_IsDC = pcall(function() return p_Value.isReadOnly ~= nil and p_Value.instanceGuid ~= nil end)

	return s_Ok and s_IsDC == true
end

local function TypeName(p_DC)
	local s_Name = nil

	pcall(function() s_Name = p_DC.typeInfo.name end)

	return s_Name
end

local function TableToTransform(p_T)
	if p_T == nil then
		return nil
	end

	local function V(p_V, p_X, p_Y, p_Z)
		p_V = p_V or {}
		return Vec3(tonumber(p_V.x) or p_X, tonumber(p_V.y) or p_Y, tonumber(p_V.z) or p_Z)
	end

	return LinearTransform(V(p_T.left or p_T.right, 1, 0, 0), V(p_T.up, 0, 1, 0), V(p_T.forward, 0, 0, 1),
		V(p_T.trans, 0, 0, 0))
end

local function Upper(p_Guid)
	return tostring(p_Guid):upper()
end

function VehicleParts:__init()
	---[BPGUID] = layer entry (see the header)
	self.m_Layer = {}
	---[BPGUID] = { stock = chassis container, index = i in VehicleEntityData.components,
	---             applied = guid our clone was built with (the engine then shows it under the STOCK
	---             guid, see CarriesOurParts), version = layer version applied }
	self.m_State = {}
	---guid (upper) of every container a part owns (the part itself and its copy-on-write clones)
	self.m_Owned = {}

	Events:Subscribe('Partition:Loaded', self, self.OnPartitionLoaded)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)

	if SharedUtils:IsClientModule() then
		NetEvents:Subscribe('MapEditor:VehicleParts', self, self.OnLayerFromServer)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Layer

function VehicleParts:GetEntry(p_BpGuid)
	return self.m_Layer[Upper(p_BpGuid)]
end

function VehicleParts:Entries()
	return self.m_Layer
end

---Replace one blueprint's entry and apply it on this realm. nil/empty parts = back to stock.
---@return boolean ok, string|nil err, table|nil info
function VehicleParts:SetEntry(p_Entry)
	if p_Entry == nil or p_Entry.instanceGuid == nil then
		return false, 'no blueprint'
	end

	local s_Key = Upper(p_Entry.instanceGuid)

	-- Numbers that crossed JSON (a NetEvent, a project row) arrive as floats: 1.0, not 1. The version
	-- seeds every part guid (PartGuid), so "1.0" vs "1" would give the same part two guids across
	-- realms and across a save/load.
	p_Entry.version = math.tointeger(tonumber(p_Entry.version) or 0) or p_Entry.version

	if p_Entry.parts == nil or #p_Entry.parts == 0 then
		local s_Ok, s_Err = self:Revert(s_Key)
		self.m_Layer[s_Key] = nil
		return s_Ok, s_Err, { parts = 0 }
	end

	self.m_Layer[s_Key] = p_Entry

	return self:Apply(s_Key)
end

---Replace the whole layer (a project load, a client's full sync). Entries no longer present go back
---to stock; the rest are (re)applied.
function VehicleParts:SetLayer(p_Layer)
	local s_Results = {}

	for l_Key, _ in pairs(self.m_Layer) do
		if p_Layer == nil or p_Layer[l_Key] == nil then
			self:Revert(l_Key)
			self.m_Layer[l_Key] = nil
		end
	end

	for l_Key, l_Entry in pairs(p_Layer or {}) do
		local s_Ok, s_Err = self:SetEntry(l_Entry)
		s_Results[l_Key] = s_Ok and 'ok' or tostring(s_Err)
	end

	return s_Results
end

-- ---------------------------------------------------------------------------------------------
-- Engine

---The vehicle blueprint and its root VehicleEntityData, or nil + why.
function VehicleParts:FindVehicle(p_Entry)
	local s_Bp = nil

	pcall(function()
		s_Bp = ResourceManager:FindInstanceByGuid(Guid(tostring(p_Entry.partitionGuid)), Guid(tostring(p_Entry.instanceGuid)))
	end)

	if s_Bp == nil then
		pcall(function() s_Bp = ResourceManager:SearchForInstanceByGuid(Guid(tostring(p_Entry.instanceGuid))) end)
	end

	if s_Bp == nil then
		return nil, nil, 'blueprint not loaded'
	end

	s_Bp = Cast(s_Bp)

	local s_Object = nil
	pcall(function() s_Object = Cast(s_Bp.object) end)

	if s_Object == nil or TypeName(s_Object) ~= 'VehicleEntityData' then
		return nil, nil, 'not a vehicle blueprint (' .. tostring(TypeName(s_Object)) .. ')'
	end

	return s_Bp, s_Object, nil
end

---Index of the chassis in VehicleEntityData.components, and the container there now.
local function FindChassis(p_Object)
	local s_Count = 0
	pcall(function() s_Count = #p_Object.components end)

	for i = 1, s_Count do
		local s_C = p_Object.components[i]

		if s_C ~= nil and TypeName(s_C) == 'ChassisComponentData' then
			return i, Cast(s_C)
		end
	end

	return nil, nil
end

---Is this chassis one we swapped in? Recognised by CONTENT (it carries a part this layer built), not
---by guid: ReplaceInstance(old, new, true) gives the new container the OLD guid (measured 2026-12-16:
---after a swap the slot holds our clone, parts and all, under the stock chassis guid). A guid test
---took our own clone for stock, so the next edit cloned it and stacked every part a second time.
function VehicleParts:CarriesOurParts(p_Chassis)
	if p_Chassis == nil then
		return false
	end

	for i = 1, #p_Chassis.components do
		local s_C = p_Chassis.components[i]

		if s_C ~= nil and self.m_Owned[Upper(s_C.instanceGuid)] then
			return true
		end
	end

	return false
end

function VehicleParts:PartGuid(p_Entry, p_Seed)
	return AssetFactory.DeriveGuid('vehicle-part/' .. Upper(p_Entry.instanceGuid) .. '/' ..
		tostring(p_Entry.version or 0) .. '/' .. tostring(p_Seed))
end

---Find a container anywhere loaded: partition + instance first, then a global search.
local function FindContainer(p_Ref)
	if p_Ref == nil or p_Ref.instanceGuid == nil then
		return nil
	end

	local s_DC = nil

	if p_Ref.partitionGuid ~= nil and tostring(p_Ref.partitionGuid) ~= ZERO_GUID then
		pcall(function() s_DC = ResourceManager:FindInstanceByGuid(Guid(tostring(p_Ref.partitionGuid)), Guid(tostring(p_Ref.instanceGuid))) end)
	end

	if s_DC == nil then
		pcall(function() s_DC = ResourceManager:SearchForInstanceByGuid(Guid(tostring(p_Ref.instanceGuid))) end)
	end

	return s_DC
end

---Apply one override chain to a part container, cloning (copy on write) every container the chain
---descends into that the part does not own yet. Leaves are written by EBXManager:SetField (types,
---enums, references, refusals). Returns true or false + why.
function VehicleParts:ApplyEdit(p_Entry, p_Part, p_Container, p_Chain, p_Path)
	local s_Node = p_Chain
	local s_Current = p_Container
	local s_Path = p_Path or ''

	for _ = 1, 32 do
		if s_Node == nil then
			return false, 'malformed chain at ' .. s_Path
		end

		local s_Leaf = s_Node.value == nil or type(s_Node.value) ~= 'table' or s_Node.ref == true or
			EBXManager:IsArrayOp(s_Node) or s_Node.type ~= nil and isPrintable ~= nil and isPrintable(s_Node.type)

		if s_Leaf then
			local s_Written = EBXManager:SetField(s_Current, s_Node, s_Path)

			if s_Written == nil then
				return false, 'refused: ' .. s_Path .. '.' .. tostring(s_Node.field)
			end

			return true
		end

		local s_Next = nil
		pcall(function() s_Next = s_Current[s_Node.field] end)

		if s_Next == nil then
			return false, 'no field ' .. tostring(s_Node.field) .. ' at ' .. s_Path
		end

		s_Path = s_Path .. '.' .. tostring(s_Node.field)

		if IsContainer(s_Next) and not self.m_Owned[Upper(s_Next.instanceGuid)] then
			-- Copy on write: the part must never write a container someone else references.
			local s_Guid = self:PartGuid(p_Entry, tostring(p_Part.key) .. s_Path)
			local s_Copy = Pin(Cast(s_Next:Clone(Guid(s_Guid))))
			s_Copy:MakeWritable()

			local s_Ok, s_Err = pcall(function() s_Current[s_Node.field] = s_Copy end)

			if not s_Ok then
				return false, 'could not repoint ' .. s_Path .. ': ' .. tostring(s_Err)
			end

			self.m_Owned[Upper(s_Guid)] = true
			s_Next = s_Copy
		elseif IsContainer(s_Next) then
			s_Next = Cast(s_Next)
			s_Next:MakeWritable()
		end

		s_Current = s_Next
		s_Node = s_Node.value
	end

	return false, 'chain deeper than 32'
end

---Build one part's container.
function VehicleParts:BuildPart(p_Entry, p_Part)
	local s_Guid = self:PartGuid(p_Entry, p_Part.key)
	local s_DC = nil

	if p_Part.source ~= nil then
		local s_Source = FindContainer(p_Part.source)

		if s_Source == nil then
			return nil, 'source ' .. tostring(p_Part.source.instanceGuid) .. ' is not loaded'
		end

		s_DC = Cast(s_Source:Clone(Guid(s_Guid)))
	else
		local s_Ctor = _G[tostring(p_Part.typeName)]

		if s_Ctor == nil then
			return nil, 'unknown type ' .. tostring(p_Part.typeName)
		end

		local s_Ok, s_New = pcall(function() return s_Ctor(Guid(s_Guid)) end)

		if not s_Ok or s_New == nil then
			return nil, 'could not construct a ' .. tostring(p_Part.typeName) .. ': ' .. tostring(s_New)
		end

		s_DC = s_New
	end

	Pin(s_DC)
	s_DC:MakeWritable()
	self.m_Owned[Upper(s_Guid)] = true

	-- A chassis holds components; ask the type before writing a ComponentData field (a field the type
	-- lacks raises from the native binding, which can take the server down even under pcall).
	local s_IsComponent = s_DC:Is('ComponentData')

	if p_Part.transform ~= nil then
		if not s_IsComponent then
			return nil, TypeName(s_DC) .. ' is not a component (no transform)'
		end

		ComponentData(s_DC).transform = TableToTransform(p_Part.transform)
	end

	-- Visible and active unless an edit says otherwise.
	if s_IsComponent then
		ComponentData(s_DC).excluded = false
	end

	for i, l_Chain in ipairs(p_Part.edits or {}) do
		local s_Ok, s_Err = self:ApplyEdit(p_Entry, p_Part, s_DC, l_Chain, '')

		if not s_Ok then
			return nil, 'edit ' .. i .. ': ' .. tostring(s_Err)
		end
	end

	return s_DC, nil
end

---Swap a chassis carrying the entry's parts into the vehicle's partition (this realm only).
---@return boolean ok, string|nil err, table|nil info
function VehicleParts:Apply(p_BpGuid)
	local s_Entry = self.m_Layer[Upper(p_BpGuid)]

	if s_Entry == nil then
		return false, 'no parts for ' .. tostring(p_BpGuid)
	end

	return WithLuaCollectorPaused(function()
		local s_Bp, s_Object, s_Err = self:FindVehicle(s_Entry)

		if s_Bp == nil then
			return false, s_Err
		end

		local s_Index, s_Current = FindChassis(s_Object)

		if s_Index == nil then
			return false, 'vehicle has no ChassisComponentData'
		end

		local s_State = self.m_State[Upper(p_BpGuid)]

		-- The current chassis is ours only when it is the one we last swapped in; anything else (first
		-- apply, a reloaded partition) IS the stock chassis.
		local s_Ours = s_State ~= nil and s_State.applied ~= nil and self:CarriesOurParts(s_Current)

		if not s_Ours then
			s_State = { stock = Pin(s_Current), index = s_Index }
			self.m_State[Upper(p_BpGuid)] = s_State
		end

		if s_Ours and s_State.version == s_Entry.version then
			return true, nil, { already = true, chassis = s_State.applied }
		end

		local s_Partition = nil
		pcall(function() s_Partition = ResourceManager:FindDatabasePartition(Guid(tostring(s_Entry.partitionGuid))) end)

		if s_Partition == nil then
			return false, 'vehicle partition not found'
		end

		local s_ChassisGuid = self:PartGuid(s_Entry, 'chassis')
		local s_Chassis = Pin(Cast(s_State.stock:Clone(Guid(s_ChassisGuid))))
		s_Chassis:MakeWritable()

		local s_Built = {}

		for _, l_Part in ipairs(s_Entry.parts) do
			local s_DC, s_PartErr = self:BuildPart(s_Entry, l_Part)

			if s_DC == nil then
				return false, 'part ' .. tostring(l_Part.label or l_Part.key) .. ': ' .. tostring(s_PartErr)
			end

			local s_AddOk, s_AddErr = pcall(function() s_Chassis.components:add(s_DC) end)

			if not s_AddOk then
				return false, 'chassis refused a ' .. tostring(TypeName(s_DC)) .. ': ' .. tostring(s_AddErr)
			end

			if ME_CONFIG.VEHICLE_PART_ADD_INSTANCE ~= false then
				pcall(function() s_Partition:AddInstance(s_DC) end)
			end

			s_Built[#s_Built + 1] = TypeName(s_DC) .. ':' .. tostring(s_DC.instanceGuid)
		end

		local s_Ok, s_SwapErr = pcall(function() s_Partition:ReplaceInstance(s_Current, s_Chassis, true) end)

		if not s_Ok then
			return false, 'ReplaceInstance failed: ' .. tostring(s_SwapErr)
		end

		s_State.applied = Upper(s_ChassisGuid)
		s_State.version = s_Entry.version

		m_Logger:Write((SharedUtils:IsClientModule() and 'CLIENT' or 'SERVER') .. ' applied ' .. #s_Built ..
			' part(s) to ' .. tostring(s_Entry.name) .. ' v' .. tostring(s_Entry.version))

		return true, nil, { chassis = s_State.applied, parts = s_Built }
	end)
end

---Put the stock chassis back (this realm). Fine when nothing was applied.
function VehicleParts:Revert(p_BpGuid)
	local s_State = self.m_State[Upper(p_BpGuid)]
	local s_Entry = self.m_Layer[Upper(p_BpGuid)]

	if s_State == nil or s_State.applied == nil or s_Entry == nil then
		return true, nil
	end

	return WithLuaCollectorPaused(function()
		local s_Bp, s_Object = self:FindVehicle(s_Entry)

		if s_Bp == nil then
			return true, nil -- not loaded: nothing to put back
		end

		local s_Index, s_Current = FindChassis(s_Object)

		if s_Index == nil or not self:CarriesOurParts(s_Current) then
			return true, nil
		end

		local s_Partition = ResourceManager:FindDatabasePartition(Guid(tostring(s_Entry.partitionGuid)))
		local s_Ok, s_Err = pcall(function() s_Partition:ReplaceInstance(s_Current, s_State.stock, true) end)

		if not s_Ok then
			return false, 'ReplaceInstance (revert) failed: ' .. tostring(s_Err)
		end

		s_State.applied = nil
		s_State.version = nil

		return true, nil
	end)
end

---What the engine holds now: the chassis guid and its component types, for probes and tests.
function VehicleParts:Describe(p_BpGuid)
	local s_Entry = self.m_Layer[Upper(p_BpGuid)] or { instanceGuid = p_BpGuid }
	local s_Bp, s_Object, s_Err = self:FindVehicle(s_Entry)

	if s_Bp == nil then
		return { error = s_Err }
	end

	local s_Index, s_Chassis = FindChassis(s_Object)
	local s_Out = { chassisIndex = s_Index, chassis = s_Chassis and tostring(s_Chassis.instanceGuid), components = {} }

	if s_Chassis ~= nil then
		for i = 1, #s_Chassis.components do
			local s_C = s_Chassis.components[i]
			s_Out.components[#s_Out.components + 1] = tostring(TypeName(s_C)) .. ':' .. tostring(s_C.instanceGuid)
		end
	end

	s_Out.applied = self.m_State[Upper(p_BpGuid)] and self.m_State[Upper(p_BpGuid)].applied

	return s_Out
end

-- ---------------------------------------------------------------------------------------------
-- Events

---A vehicle partition (re)loaded: the containers it holds are fresh stock, so forget the old state
---and apply the layer now -- at load, before anything is built from it.
function VehicleParts:OnPartitionLoaded(p_Partition)
	if p_Partition == nil or next(self.m_Layer) == nil then
		return
	end

	-- Bisect knob (2026-12-16): a level reload wedged the server right after this apply ran inside
	-- Partition:Loaded. false = forget the state here and leave the apply to Level:Loaded.
	if ME_CONFIG.VEHICLE_PART_APPLY_AT_PARTITION_LOAD == false then
		local s_Guid = Upper(p_Partition.guid)

		for l_Key, l_Entry in pairs(self.m_Layer) do
			if Upper(l_Entry.partitionGuid) == s_Guid then
				self.m_State[l_Key] = nil
			end
		end

		return
	end

	local s_Guid = Upper(p_Partition.guid)

	for l_Key, l_Entry in pairs(self.m_Layer) do
		if Upper(l_Entry.partitionGuid) == s_Guid then
			self.m_State[l_Key] = nil
			local s_Ok, s_Err = self:Apply(l_Key)

			if not s_Ok then
				m_Logger:Error('load-time apply of ' .. tostring(l_Entry.name) .. ' failed: ' .. tostring(s_Err))
			end
		end
	end
end

---Anything in the layer that is not applied yet (its partition was already loaded when the layer
---arrived, or it loaded in a way Partition:Loaded did not report) is applied now.
function VehicleParts:OnLevelLoaded()
	for l_Key, _ in pairs(self.m_Layer) do
		local s_Ok, s_Err = self:Apply(l_Key)

		if not s_Ok and s_Err ~= 'blueprint not loaded' then
			m_Logger:Error('apply after level load failed for ' .. tostring(l_Key) .. ': ' .. tostring(s_Err))
		end
	end
end

---Client: the server's layer, whole ({ version, entries = {[BPGUID] = entry} }) or one entry.
function VehicleParts:OnLayerFromServer(p_Payload)
	local s_Payload = type(p_Payload) == 'string' and json.decode(p_Payload) or p_Payload

	if s_Payload == nil then
		return
	end

	local s_Results

	if s_Payload.entries ~= nil then
		s_Results = self:SetLayer(s_Payload.entries)
	elseif s_Payload.entry ~= nil then
		local s_Ok, s_Err = self:SetEntry(s_Payload.entry)
		s_Results = { [Upper(s_Payload.entry.instanceGuid)] = s_Ok and 'ok' or tostring(s_Err) }
	end

	-- The server waits for this before it respawns instances: a ghost of a vehicle built from a stock
	-- chassis on one realm and a parted one on the other must not happen.
	NetEvents:SendLocal('MapEditor:VehiclePartsAck', json.encode({ seq = s_Payload.seq, results = s_Results }))
end

VehicleParts = VehicleParts()

return VehicleParts
