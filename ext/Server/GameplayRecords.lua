---@class GameplayRecords
---The records that each loaded weapon and each vehicle of the level uses, found by following the references from its
---unlock or its blueprint. GameplayOp:Own copies records along them, and the catalog lists what uses a record.
---
---Records and graphs hold guids only, because a container handle must not outlive its compartment. Reading the records of
---all weapons takes seconds, so it runs in slices after the level loads, and a request that needs them waits for IsReady.
---A record is read again after a reference in it changed.
GameplayRecords = class 'GameplayRecords'

local EbxEdits = require '__shared/EbxEdits'

local GameplayAsset = require 'GameplayAsset'

-- Records with a resource of their own or that belong to another asset. The walk lists them and goes no further.
local LEAVES = { 'MeshAsset', 'TextureBaseAsset', 'SoundAsset', 'AntPackageAsset', 'SurfaceShaderBaseAsset', 'MaterialGrid',
	'UnlockAssetBase', 'EntityVoiceOverInfo' }

-- The blueprints a weapon can have for itself.
local OWN_BLUEPRINTS = { ProjectileBlueprint = true, EffectBlueprint = true }

-- How long one server update may read records, and how long while a request waits for them.
local SLICE_NS = 8000000
local WANTED_SLICE_NS = 20000000

function GameplayRecords:__init()
	self:RegisterVars()

	Events:Subscribe('Level:Loaded', self, self.QueueWeapons)
	Events:Subscribe('Level:Loaded', self, self.QueueVehicles)
	Events:Subscribe('Level:Destroy', self, self.RegisterVars)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
end

function GameplayRecords:RegisterVars()
	-- Unlock guid -> graph.
	self.m_Graphs = {}
	-- Guid -> { partition, type, blueprint, object, isLeaf, references }.
	self.m_Records = {}
	-- Guid -> the guids of the records that refer to it, as a set.
	self.m_Referrers = {}
	-- Guids of the records to read.
	self.m_Unread = {}
	-- True while a request waits for the records.
	self.m_IsWanted = false
	-- Unlock guid -> its blueprint's guid.
	self.m_Weapons = {}
	-- Type name -> true for the types in LEAVES and the blueprints a weapon does not have for itself.
	self.m_Leaves = self.m_Leaves or {}
end

local function m_Guid(p_Container)
	return tostring(p_Container.instanceGuid):lower()
end

-- ---------------------------------------------------------------------------------------------
-- Walk

local function m_IsLeaf(p_Container)
	if p_Container:Is('Blueprint') then
		return OWN_BLUEPRINTS[p_Container.typeInfo.name] == nil
	end

	-- The numbers of a vehicle's upgrade are records below its unlock.
	if p_Container:Is('ValueUnlockAsset') then
		return false
	end

	for _, l_Type in ipairs(LEAVES) do
		if p_Container:Is(l_Type) then
			return true
		end
	end

	return false
end

---Remembers a loaded record.
---@return string guid
function GameplayRecords:Record(p_Container)
	local s_Guid = m_Guid(p_Container)

	if self.m_Records[s_Guid] == nil then
		local s_Type = p_Container.typeInfo.name
		local s_Object = p_Container:Is('ObjectBlueprint') and ObjectBlueprint(p_Container).object or nil

		if self.m_Leaves[s_Type] == nil then
			self.m_Leaves[s_Type] = m_IsLeaf(p_Container)
		end

		self.m_Records[s_Guid] = { partition = tostring(p_Container.partitionGuid):lower(), type = s_Type,
			blueprint = p_Container:Is('Blueprint'), object = s_Object and m_Guid(s_Object),
			-- A vehicle can have its wreck for itself.
			isLeaf = self.m_Leaves[s_Type] and not (s_Object ~= nil and s_Object:Is('BangerEntityData')) }

		if not self.m_Records[s_Guid].isLeaf then
			table.insert(self.m_Unread, s_Guid)
		end
	end

	return s_Guid
end

---The loaded records that a record refers to: { to, field }.
function GameplayRecords:ReferencesOf(p_Guid)
	local s_Record = self.m_Records[p_Guid]

	if s_Record.references == nil then
		local s_Container = EbxEdits.Find({ partition = s_Record.partition, instance = p_Guid })
		s_Record.references = {}

		if s_Container ~= nil then
			EbxEdits.References(s_Container, function(_, p_Value, _, p_Field)
				-- The number of an own seat pose is in no partition. No page shows it.
				if not p_Value.isLazyLoaded and p_Value.partitionGuid ~= nil then
					local s_To = self:Record(p_Value)
					table.insert(s_Record.references, { to = s_To, field = p_Field })
					self.m_Referrers[s_To] = self.m_Referrers[s_To] or {}
					self.m_Referrers[s_To][p_Guid] = true
				end
			end)
		end
	end

	return s_Record.references
end

---What a weapon or a vehicle uses: { nodes (guid -> { partition, type, blueprint, object }), order (guids from the root
---outward), into (guid -> list of { from, field }), blueprint }.
---@param p_Item table { partition, instance } of the root: the unlock of a weapon, the blueprint of a vehicle
---@return table|nil graph, string|nil error
function GameplayRecords:Graph(p_Item)
	local s_Key = tostring(p_Item and p_Item.instance):lower()

	if self.m_Graphs[s_Key] ~= nil then
		return self.m_Graphs[s_Key]
	end

	local s_Root = p_Item ~= nil and EbxEdits.Find(p_Item) or nil
	local s_Blueprint, s_Error = s_Key, nil

	if s_Root == nil or not s_Root:Is('VehicleBlueprint') then
		s_Root, s_Error = GameplayEdits:FindUnlock(p_Item or {})

		if s_Root == nil then
			return nil, s_Error
		end

		s_Blueprint = m_Guid(s_Root.weapon)
	end

	local s_Graph = { nodes = { [s_Key] = self.m_Records[self:Record(s_Root)] }, order = { s_Key }, into = {},
		blueprint = s_Blueprint }

	WithLuaCollectorPaused(function()
		local s_Next = 1

		while s_Graph.order[s_Next] ~= nil do
			local s_From = s_Graph.order[s_Next]

			if s_From == s_Key or s_From == s_Blueprint or not self.m_Records[s_From].isLeaf then
				for _, l_Reference in ipairs(self:ReferencesOf(s_From)) do
					local s_To = l_Reference.to

					if s_Graph.nodes[s_To] == nil then
						s_Graph.nodes[s_To] = self.m_Records[s_To]
						table.insert(s_Graph.order, s_To)
					end

					s_Graph.into[s_To] = s_Graph.into[s_To] or {}
					table.insert(s_Graph.into[s_To], { from = s_From, field = l_Reference.field })
				end
			end

			s_Next = s_Next + 1
		end
	end)

	self.m_Graphs[s_Key] = s_Graph

	return s_Graph
end

---A reference in this record changed.
function GameplayRecords:Forget(p_Instance)
	local s_Record = self.m_Records[p_Instance]

	if s_Record ~= nil and s_Record.references ~= nil then
		for _, l_Reference in ipairs(s_Record.references) do
			self.m_Referrers[l_Reference.to][p_Instance] = nil
		end

		s_Record.references = nil
		table.insert(self.m_Unread, p_Instance)
	end

	for l_Key, l_Graph in pairs(self.m_Graphs) do
		if l_Graph.nodes[p_Instance] ~= nil then
			self.m_Graphs[l_Key] = nil
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- All weapons

---Puts the weapons that are not known yet in line to be read.
function GameplayRecords:QueueWeapons()
	for _, l_Target in ipairs(self:Unlocks()) do
		if self.m_Weapons[l_Target.instance] == nil then
			local s_Unlock = GameplayEdits:FindUnlock(l_Target)

			if s_Unlock ~= nil then
				local s_Guid = self:Record(s_Unlock)
				local s_Blueprint = self:Record(s_Unlock.weapon)

				self.m_Weapons[s_Guid] = s_Blueprint
				table.insert(self.m_Unread, s_Guid)
				table.insert(self.m_Unread, s_Blueprint)
			end
		end
	end
end

---Every edit, also of a weapon, asks which vehicles of the level use the record (VehicleRecords:BeforeWrite).
function GameplayRecords:QueueVehicles()
	for _, l_Entity in ipairs(EntitiesOfType('ServerVehicleSpawnEntity')) do
		local s_Vehicle = VehicleSpawnReferenceObjectData(l_Entity.data).blueprint

		if s_Vehicle ~= nil then
			table.insert(self.m_Unread, 1, self:Record(s_Vehicle))
		end
	end
end

---@param p_Until integer|nil SharedUtils:GetTimeNS at which to stop, never when nil
function GameplayRecords:ReadQueued(p_Until)
	while #self.m_Unread > 0 and (p_Until == nil or SharedUtils:GetTimeNS() < p_Until) do
		self:ReferencesOf(table.remove(self.m_Unread))
	end
end

function GameplayRecords:OnEngineUpdate()
	if #self.m_Unread > 0 then
		self:ReadQueued(SharedUtils:GetTimeNS() + (self.m_IsWanted and WANTED_SLICE_NS or SLICE_NS))
	end
end

---True when the records of all weapons are read. Uses reads the missing ones at once, and a client can time out
---meanwhile.
function GameplayRecords:IsReady()
	self:QueueWeapons()
	self.m_IsWanted = #self.m_Unread > 0

	return not self.m_IsWanted
end

-- ---------------------------------------------------------------------------------------------
-- Questions

---Every weapon unlock of the level whose weapon is loaded, the project's own included.
---@return table[] unlocks { partition, instance }
function GameplayRecords:Unlocks()
	local s_Unlocks = {}

	for l_Instance, l_Partition in pairs(InstanceParser.m_WeaponUnlocks) do
		table.insert(s_Unlocks, { partition = l_Partition, instance = l_Instance })
	end

	for _, l_Entry in ipairs(GameplayEdits.m_Duplicates) do
		if l_Entry.type == 'SoldierWeaponUnlockAsset' then
			table.insert(s_Unlocks, { partition = l_Entry.partition, instance = l_Entry.instance })
		end
	end

	for _, l_Mod in pairs(GameplayAsset.installed) do
		if l_Mod.parts then
			table.insert(s_Unlocks, { partition = l_Mod.partition, instance = l_Mod.instance })
		end
	end

	return s_Unlocks
end

---The records that lead to a record, with itself, as a set. Only what was read counts. A leaf is where another asset
---starts, so the way back ends there.
function GameplayRecords:UsersOf(p_Instance)
	local s_Seen = { [p_Instance] = true }
	local s_Queue = { p_Instance }

	while #s_Queue > 0 do
		for l_From in pairs(self.m_Referrers[table.remove(s_Queue)] or {}) do
			if not s_Seen[l_From] then
				s_Seen[l_From] = true

				if not self.m_Records[l_From].isLeaf then
					table.insert(s_Queue, l_From)
				end
			end
		end
	end

	return s_Seen
end

---True when everything below a blueprint was read, so UsersOf knows whether it uses a record.
function GameplayRecords:IsRead(p_Blueprint)
	return #self.m_Unread == 0 and self.m_Records[p_Blueprint] ~= nil and self.m_Records[p_Blueprint].references ~= nil
end

---The unlocks of the weapons that use a record, one for each blueprint: { unlock, blueprint }.
function GameplayRecords:Uses(p_Instance)
	self:QueueWeapons()
	WithLuaCollectorPaused(function()
		self:ReadQueued()
	end)

	local s_Users = self:UsersOf(p_Instance)
	local s_Uses = {}
	local s_Blueprints = {}

	for _, l_Unlock in ipairs(self:Unlocks()) do
		local s_Blueprint = self.m_Weapons[l_Unlock.instance]

		if s_Blueprint ~= nil and (s_Users[l_Unlock.instance] or s_Users[s_Blueprint]) and not s_Blueprints[s_Blueprint] then
			s_Blueprints[s_Blueprint] = true
			table.insert(s_Uses, { unlock = l_Unlock, blueprint = s_Blueprint })
		end
	end

	return s_Uses
end

---True when the records from p_From outward contain p_Instance.
---@param p_Follows function (from, reference) -> boolean, false for a reference that does not count
function GameplayRecords:Leads(p_From, p_Instance, p_Follows)
	local s_Seen = { [p_From] = true }
	local s_Queue = { p_From }

	while #s_Queue > 0 do
		local s_From = table.remove(s_Queue)

		for _, l_Reference in ipairs(self:ReferencesOf(s_From)) do
			if not s_Seen[l_Reference.to] and p_Follows(s_From, l_Reference) then
				if l_Reference.to == p_Instance then
					return true
				end

				s_Seen[l_Reference.to] = true

				if not self.m_Records[l_Reference.to].isLeaf then
					table.insert(s_Queue, l_Reference.to)
				end
			end
		end
	end

	return s_Seen[p_Instance] == true
end

---The weapons besides p_Weapon that use a record. A project weapon made from p_Weapon follows its values and does not
---count.
function GameplayRecords:OtherUses(p_Weapon, p_Instance)
	local s_Graph = self.m_Graphs[p_Weapon]
	local s_Others = {}

	for _, l_Use in ipairs(self:Uses(p_Instance)) do
		if l_Use.blueprint ~= s_Graph.blueprint and not GameplayEdits:IsCopyOf(l_Use.blueprint, s_Graph.blueprint) then
			table.insert(s_Others, l_Use)
		end
	end

	return s_Others
end

---True when an edit of the record changes this weapon or vehicle only.
---@param p_Item string the guid of its root
function GameplayRecords:IsOwn(p_Item, p_Instance)
	local s_Entry = GameplayEdits:EntryOf(p_Instance)

	if s_Entry ~= nil and (s_Entry.instance == p_Item or s_Entry.owner == p_Item) then
		return true
	end

	-- A project item never writes a shipped record: its source uses that record too.
	if s_Entry == nil and GameplayEdits:EntryOf(p_Item) ~= nil then
		return false
	end

	local s_Root = self.m_Records[p_Item]

	-- Nothing outside of a vehicle's partition uses the records in it.
	if s_Root.type == 'VehicleBlueprint' then
		return s_Entry == nil and self.m_Records[p_Instance].partition == s_Root.partition
	end

	return #self:OtherUses(p_Item, p_Instance) == 0
end

---The name of a weapon by its unlock.
function GameplayRecords:WeaponName(p_Unlock)
	local s_Entry = GameplayEdits:EntryOf(tostring(p_Unlock.instance):lower())

	if s_Entry ~= nil then
		return s_Entry.name
	end

	local s_Unlock = EbxEdits.Find(p_Unlock)

	return s_Unlock and Blueprint(SoldierWeaponUnlockAsset(s_Unlock).weapon).name:lastSegment() or tostring(p_Unlock.instance)
end

---How to call a record in a message: its name, or its partition's name and its type.
function GameplayRecords:Name(p_Target)
	local s_Container = EbxEdits.Find(p_Target)

	if s_Container == nil then
		return 'the record ' .. tostring(p_Target.instance)
	end

	if s_Container:Is('Asset') and Asset(s_Container).name ~= '' then
		return Asset(s_Container).name:lastSegment()
	end

	local s_Partition = ResourceManager:FindDatabasePartition(s_Container.partitionGuid)

	return (s_Partition and s_Partition.name:lastSegment() .. ' ' or '') .. s_Container.typeInfo.name
end

---The other weapons that use a record, as text.
function GameplayRecords:SharedWith(p_Weapon, p_Instance)
	local s_Names = {}

	for _, l_Use in ipairs(self:OtherUses(p_Weapon, p_Instance)) do
		table.insert(s_Names, self:WeaponName(l_Use.unlock))
	end

	table.sort(s_Names)

	if #s_Names > 4 then
		return table.concat(s_Names, ', ', 1, 3) .. ' and ' .. (#s_Names - 3) .. ' more weapons'
	end

	return table.concat(s_Names, ', ')
end

GameplayRecords = GameplayRecords()

return GameplayRecords
