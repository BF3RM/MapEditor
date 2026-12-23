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
---REPLACED, never written: EbxEdits.Replace copies the current chassis, takes this layer's earlier
---parts out of the copy, appends the parts and repoints the blueprint at it. Writing a container
---that live entities were built from breaks every later spawn of that vehicle; replacing it does not
---(docs/vehicle-edit-crash.md, "SOLVED: modify by replacement"). Each apply replaces the layer's
---earlier parts, so re-applying is idempotent, and other replacements of the same chassis (Apply to
---Blueprint, gameplay edits) stay. An empty layer takes the parts off. Vehicles already standing
---keep the chassis they were built from: the server respawns the editor's instances after an apply
---(VehiclePartManager), level vehicles pick the parts up when they next spawn.
---
---A part is the add record PartRecord makes, written into the chassis copy by EbxEdits (which pins what it makes until
---the level goes); a build carries the same records (Records). The walk runs under WithLuaCollectorPaused (a collection
---landing inside a reflective EBX walk kills the realm).
---
---Layer entry, plain JSON (the same on every realm):
---  { name, partitionGuid, instanceGuid, version,
---    parts = { { key, label?, typeName?, source? = {partitionGuid, instanceGuid},
---                transform? = {left,up,forward,trans}, edits? = { <EbxEdits records from the part> } } } }
---A part is either a COPY of a stock component (`source`: any component container of any loaded
---vehicle, its references kept) or a NEW container of `typeName`. Its `edits` are written into a copy of their
---paths (EbxEdits.ClonePath), so editing a copied wing's lift never writes the stock helicopter's WingPhysicsData.
VehicleParts = class 'VehicleParts'

local EbxEdits = require '__shared/EbxEdits'

---@type Logger
local m_Logger = Logger('VehicleParts', true)

local function Cast(p_DC)
	local s_Typed = p_DC

	pcall(function() s_Typed = _G[p_DC.typeInfo.name](p_DC) end)

	return s_Typed
end

local function TypeName(p_DC)
	local s_Name = nil

	pcall(function() s_Name = p_DC.typeInfo.name end)

	return s_Name
end

local function Upper(p_Guid)
	return tostring(p_Guid):upper()
end

function VehicleParts:__init()
	---[BPGUID] = layer entry (see the header)
	self.m_Layer = {}
	---[BPGUID] = layer version applied on this realm
	self.m_Applied = {}
	---guid (upper) of every part built this level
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

---The vehicle blueprint of a layer entry and the EbxEdits path from it to its chassis's components, or nil and why.
function VehicleParts:ChassisPath(p_Entry)
	local s_Bp, s_Object, s_Why = self:FindVehicle(p_Entry)

	if s_Bp == nil then
		return nil, s_Why
	end

	local _, s_Chassis = FindChassis(s_Object)

	if s_Chassis == nil then
		return nil, 'no ChassisComponentData under ' .. tostring(p_Entry.name)
	end

	return s_Bp, { 'object', 'components', { guid = Upper(s_Chassis.instanceGuid) }, 'components' }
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
	return EbxEdits.DeriveGuid('vehicle-part/' .. Upper(p_Entry.instanceGuid) .. '/' ..
		tostring(p_Entry.version or 0) .. '/' .. tostring(p_Seed))
end

---The add record of one part on its chassis's components: a copy of its source component or a new container of its
---type, with its own edits (records whose paths start at the part).
function VehicleParts:PartRecord(p_Entry, p_Part)
	local s_Element = { guid = Upper(self:PartGuid(p_Entry, p_Part.key)), fields = { excluded = { value = false } },
		edits = p_Part.edits or {} }

	if p_Part.source ~= nil then
		s_Element.source = { partition = tostring(p_Part.source.partitionGuid), instance = tostring(p_Part.source.instanceGuid) }
	else
		s_Element.type = p_Part.typeName
	end

	if p_Part.transform ~= nil then
		s_Element.fields.transform = { value = p_Part.transform }
	end

	return { op = 'add', label = tostring(p_Entry.name) .. ': ' .. tostring(p_Part.label or p_Part.key),
		path = { 'components' }, element = s_Element }
end

---The vehicle blueprint of a layer entry and its parts as records on the blueprint (for a build), or nil and why.
function VehicleParts:Records(p_Entry)
	local s_Bp, s_Path = self:ChassisPath(p_Entry)

	if s_Bp == nil then
		return nil, s_Path
	end

	local s_Target = { partition = tostring(s_Bp.partitionGuid), instance = tostring(s_Bp.instanceGuid) }
	local s_Records = {}

	for _, l_Part in ipairs(p_Entry.parts or {}) do
		local s_Record = self:PartRecord(p_Entry, l_Part)
		s_Record.path = s_Path
		s_Record.target = s_Target
		table.insert(s_Records, s_Record)
	end

	return s_Bp, s_Records
end

-- Takes the parts this layer built out of a chassis copy.
function VehicleParts:RemoveOurParts(p_Chassis)
	for i = #p_Chassis.components, 1, -1 do
		local s_C = p_Chassis.components[i]

		if s_C ~= nil and self.m_Owned[Upper(s_C.instanceGuid)] then
			p_Chassis.components:erase(i)
		end
	end
end

---Swap a chassis carrying the entry's parts into the vehicle's partition (this realm only).
---@return boolean ok, string|nil err, table|nil info
function VehicleParts:Apply(p_BpGuid)
	local s_Key = Upper(p_BpGuid)
	local s_Entry = self.m_Layer[s_Key]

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

		if self.m_Applied[s_Key] == s_Entry.version and self:CarriesOurParts(s_Current) then
			return true, nil, { already = true }
		end

		local s_Partition = ResourceManager:FindDatabasePartition(Guid(tostring(s_Entry.partitionGuid)))

		if s_Partition == nil then
			return false, 'vehicle partition not found'
		end

		local s_Built = {}
		local s_Chassis, s_ReplaceErr = EbxEdits.Replace(s_Current, function(p_Chassis)
			self:RemoveOurParts(p_Chassis)

			for _, l_Part in ipairs(s_Entry.parts) do
				local s_Record = self:PartRecord(s_Entry, l_Part)
				local s_Done, s_PartErr = EbxEdits.Write(p_Chassis, s_Record)

				if not s_Done then
					return false, s_Record.label .. ': ' .. tostring(s_PartErr)
				end

				local s_DC = s_Done.element
				self.m_Owned[Upper(s_DC.instanceGuid)] = true

				if ME_CONFIG.VEHICLE_PART_ADD_INSTANCE ~= false then
					s_Partition:AddInstance(s_DC)
				end

				s_Built[#s_Built + 1] = TypeName(s_DC) .. ':' .. tostring(s_DC.instanceGuid)
			end

			return true
		end)

		if s_Chassis == nil then
			return false, s_ReplaceErr
		end

		EbxEdits.CountComponents(s_Object)
		self.m_Applied[s_Key] = s_Entry.version

		m_Logger:Write((SharedUtils:IsClientModule() and 'CLIENT' or 'SERVER') .. ' applied ' .. #s_Built ..
			' part(s) to ' .. tostring(s_Entry.name) .. ' v' .. tostring(s_Entry.version))

		return true, nil, { parts = s_Built }
	end)
end

---Take this layer's parts off the chassis (this realm). Fine when nothing was applied.
function VehicleParts:Revert(p_BpGuid)
	local s_Key = Upper(p_BpGuid)
	local s_Entry = self.m_Layer[s_Key]

	if self.m_Applied[s_Key] == nil or s_Entry == nil then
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

		local s_Chassis, s_Err = EbxEdits.Replace(s_Current, function(p_Chassis)
			self:RemoveOurParts(p_Chassis)
			return true
		end)

		if s_Chassis == nil then
			return false, s_Err
		end

		EbxEdits.CountComponents(s_Object)
		self.m_Applied[s_Key] = nil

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

	s_Out.applied = self.m_Applied[Upper(p_BpGuid)]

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
				self.m_Applied[l_Key] = nil
			end
		end

		return
	end

	local s_Guid = Upper(p_Partition.guid)

	for l_Key, l_Entry in pairs(self.m_Layer) do
		if Upper(l_Entry.partitionGuid) == s_Guid then
			self.m_Applied[l_Key] = nil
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
