---@class GameplayEdits
---Project edits of gameplay records (weapons, firing, ammunition, vehicles) made from the dedicated
---gameplay editors, and of the entities of a level (kind 'level') made from the Blueprint tab.
---
---The server validates every edit against the loaded instance and keeps the stock value and the author.
---Each op replies with its steps, the states of the fields and copies before and after it. The WebUI
---History undoes and redoes the op by sending those steps back (the 'set' op), and the server refuses a
---step another author overtook. How an edit reaches the running game depends on its owner:
---
--- * Weapon, firing and ammunition data is written in place on the server and on every client
---   (ext/Client/Gameplay.lua applies the broadcast records), so the next shot uses it.
--- * A copied record (a new weapon, a record that one weapon got for itself) follows the record it was made from, field
---   by field, until it has a change of its own there. The stock value of such a change is the inherited one.
--- * A record that the author made from another one (GameplayOp:Copy) keeps the values of that moment (KeepValues).
--- * Vehicle data is written in place too. When the vehicles that stand in the level cannot take a value, new ones take
---   their places (VehicleRecords). A new vehicle is a copy with all records of the source's partition.
--- * Entities of a level are drafts for the build only: most read their data once, when they are created.
---
---Requests arrive from the WebUI through ext/Client/Gameplay.lua. Replies and pushes go back through
---GameplayCatalog:Reply and GameplayCatalog:Push.
---Other files add ops with AddOp. A handler gets a GameplayOp, and what it does through it is one undo step.
---The level connection ops (levelConnections, editLevelConnection, setLevelConnection) go on to LevelConnections.
GameplayEdits = class 'GameplayEdits'

local EbxEdits = require '__shared/EbxEdits'
local ProjectLevel = require '__shared/ProjectLevel'
local FlightHeight = require '__shared/Modules/FlightHeight'
local GameplayAsset = require 'GameplayAsset'

local m_Logger = Logger('GameplayEdits', false)

GameplayEdits.REMOVED_ERROR = 'This was removed. Redo brings it back.'

-- The two records of a shot's round, which only change together.
local ROUND_FIELDS = { ['Shot.Projectile'] = 'Shot.ProjectileData', ['Shot.ProjectileData'] = 'Shot.Projectile' }

-- The last name in the own fields of a copy that follows nothing. The first record of its entry makes the copy, and the
-- others are the values that it keeps.
local ALL_FIELDS = '*'

function GameplayEdits:__init()
	self:RegisterVars()
	self:RegisterOps()
	-- Calls that wait for the weapon records, in order.
	self.m_Waiting = {}

	NetEvents:Subscribe('GameplayEdits:Request', self, self.OnRequest)
	NetEvents:Subscribe('GameplayEdits:Sync', self, self.OnSync)
	NetEvents:Subscribe('GameplayEdits:ClientResult', self, self.OnClientResult)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
end

function GameplayEdits:RegisterVars()
	-- Change id -> change. A change is gear-shell's GameplayChange plus `draft` (only the build has it), `partitionGuid`
	-- (the real owning partition) and `type`, `enum`, `ref` of the leaf.
	self.m_Changes = {}
	-- Change ids in the order they were first made, which is also the apply order of the records.
	self.m_Order = {}
	-- Guid of a record -> its changes in that order, without notes, see ChangesOf. nil after every change of the two above.
	self.m_ChangesByRecord = nil
	-- The copied and new records, in the order they were made: { partition, instance, source, type, label, author, seq,
	-- records, copies }. records are the EbxEdits records that make it. copies has { instance, source, sourcePartition, own }
	-- for every container they make, the entry's own instance first. own lists the fields that never follow the source,
	-- because the copy has a value of its own there from the start, see ALL_FIELDS. source is nil for a record made from nothing. owner
	-- is the unlock of the weapon or the blueprint of the vehicle that the record belongs to. A new weapon also has name and
	-- parts (the guids by role). A new vehicle and a record that belongs to a vehicle have vehicle, the reference to its
	-- blueprint.
	self.m_Duplicates = {}
	-- Guid of a copied container -> { entry, source, sourcePartition, own (set) }, for the entries above.
	self.m_Copies = {}
	-- The same for copies whose op was undone. They stay in memory, and a redo brings the fields up to date that
	-- changed in the source meanwhile: fields (set).
	self.m_Undone = {}
	-- EbxEdits records that wait for Flush.
	self.m_Pending = {}
	-- True when the state of a vehicle changed since the last Flush.
	self.m_HasVehicleChanges = false
	-- Why records of m_Duplicates could not be made in this level.
	self.m_CopyErrors = {}
end

-- ---------------------------------------------------------------------------------------------
-- Helpers

local function m_Copy(p_Table)
	if p_Table == nil then
		return nil
	end

	local s_Copy = {}

	for l_Key, l_Value in pairs(p_Table) do
		s_Copy[l_Key] = l_Value
	end

	return s_Copy
end

local function m_FieldKey(p_Partition, p_Instance, p_Field)
	return tostring(p_Partition):lower() .. '/' .. tostring(p_Instance):lower() .. '/' .. tostring(p_Field)
end

local function m_Describe(p_Value)
	if type(p_Value) == 'table' then
		if p_Value.instance ~= nil then
			return tostring(p_Value.instance)
		end

		return json.encode(p_Value)
	end

	return tostring(p_Value)
end

local m_Equal = EbxEdits.SameValue

local m_Paths = {}

---A field path in EBX names, the way the partition JSON shows them ('FireLogic.RateOfFire',
---'FireLogic.FireLogicTypeArray[1]', 'Shot.InitialSpeed.z', zero-based indices), as an EbxEdits path:
---VEXT names, 1-based indices.
---@return table|nil path, string|nil error
local function m_ParseField(p_Field)
	if type(p_Field) ~= 'string' or p_Field == '' then
		return nil, 'no field path'
	end

	if m_Paths[p_Field] ~= nil then
		return m_Paths[p_Field]
	end

	local s_Path = {}

	for l_Segment in (p_Field .. '.'):gmatch('([^%.]*)%.') do
		local s_Name, s_Indices = l_Segment:match('^([%a_][%w_]*)(.*)$')

		if s_Name == nil then
			return nil, "'" .. p_Field .. "' isn't a field path"
		end

		table.insert(s_Path, firstToLower(s_Name))

		local s_Rest = s_Indices:gsub('%[(%d+)%]', function(p_Index)
			table.insert(s_Path, tonumber(p_Index) + 1)
			return ''
		end)

		if s_Rest ~= '' then
			return nil, "'" .. p_Field .. "' isn't a field path"
		end
	end

	m_Paths[p_Field] = s_Path

	return s_Path
end

GameplayEdits.PathOf = m_ParseField

---The field that m_ParseField gives p_Path for.
local function m_FieldOf(p_Path)
	local s_Field = ''

	for _, l_Step in ipairs(p_Path) do
		if type(l_Step) == 'number' then
			s_Field = s_Field .. '[' .. math.tointeger(l_Step) - 1 .. ']'
		else
			s_Field = s_Field .. (s_Field ~= '' and '.' or '') .. l_Step:sub(1, 1):upper() .. l_Step:sub(2)
		end
	end

	return s_Field
end

---How field p_A relates to field p_B of the same record: 'same', 'above' (p_B is a part of it), 'below' or nil.
local function m_Relation(p_A, p_B)
	local s_A, s_B = m_ParseField(p_A), m_ParseField(p_B)

	for i = 1, math.min(#s_A, #s_B) do
		if s_A[i] ~= s_B[i] then
			return nil
		end
	end

	return #s_A == #s_B and 'same' or #s_A < #s_B and 'above' or 'below'
end

---The JSON form of a value, or nil and why it has none.
local function m_Encode(p_Target, p_Value)
	local s_Ok, s_Encoded = pcall(EbxEdits.Encode, p_Target, p_Value)

	if not s_Ok then
		return nil, tostring(s_Encoded)
	end

	return s_Encoded
end

---Sets the part of a list, struct or vector value that p_Field names below p_Above, a field that contains it.
local function m_SetPart(p_Value, p_Above, p_Field, p_Part)
	EbxEdits.SetPart(p_Value, m_ParseField(p_Field), #m_ParseField(p_Above) + 1, p_Part)
end

local function m_Find(p_Partition, p_Instance)
	return EbxEdits.Find({ partition = p_Partition, instance = p_Instance })
end

local CONNECTIONS = { PropertyConnections = true, LinkConnections = true, EventConnections = true }

local function m_PrimaryOf(p_Partition)
	local s_Primary = nil

	local s_Guid = EbxEdits.ToGuid(p_Partition)

	if s_Guid == nil then
		return nil
	end

	pcall(function()
		local s_Db = ResourceManager:FindDatabasePartition(s_Guid)
		s_Primary = s_Db.primaryInstance
		s_Primary = EbxEdits.Typed(s_Primary)
	end)

	return s_Primary
end

---The unmodified container for an instance, also after EbxEdits.Replace swapped another in.
function GameplayEdits:BaseContainer(p_Partition, p_Instance)
	local s_Container = m_Find(p_Partition, p_Instance)

	return s_Container and EbxEdits.Original(s_Container)
end

---Resolve a field target on the loaded data.
---@return table|nil resolved { container, target, path, partitionGuid }, string|nil error
function GameplayEdits:ResolveTarget(p_Partition, p_Instance, p_Field)
	if p_Instance == nil or p_Field == nil then
		return nil, 'missing instance or field'
	end

	local s_Container = self:BaseContainer(p_Partition, p_Instance)

	if s_Container == nil then
		return nil, 'instance ' .. tostring(p_Instance) .. ' isn\'t loaded'
	end

	-- A vehicle that is made again has new connections. FlightHeight gives the game a new height.
	if s_Container:Is('Blueprint') and not (s_Container:Is('VehicleBlueprint') and CONNECTIONS[p_Field:match('^%a+')]) and
		not (s_Container:Is('LevelData') and p_Field == 'MaxVehicleHeight') then
		return nil, 'blueprint fields aren\'t editable here: edit the data it points at'
	end

	local s_Path, s_PathError = m_ParseField(p_Field)

	if s_Path == nil then
		return nil, s_PathError
	end

	local s_Target, s_Error = EbxEdits.Resolve(s_Container, s_Path)

	if s_Target == nil then
		return nil, s_Error
	end

	-- A shipped container that EbxEdits.Replace swapped out is in no partition any more.
	local s_PartitionGuid = s_Container.partitionGuid or p_Partition

	return {
		container = s_Container,
		target = s_Target,
		path = s_Path,
		partitionGuid = tostring(s_PartitionGuid):lower(),
	}
end

---Why a field of a level entity cannot be edited, or nil. A placed object keeps its edits on its GameObject, and data
---behind a reference has other users.
function GameplayEdits:LevelProblem(p_Resolved)
	local s_Primary = m_PrimaryOf(p_Resolved.partitionGuid)

	if s_Primary == nil or not (s_Primary:Is('SubWorldData') or s_Primary:Is('WorldPartData')) then
		return 'only the entities of a level, a subworld or a layer can be edited here'
	end

	if p_Resolved.container:Is('ReferenceObjectData') then
		return 'Select this object in the level to edit it.'
	end

	if tostring(p_Resolved.target.owner.instanceGuid) ~= tostring(p_Resolved.container.instanceGuid) then
		return 'the field belongs to another object'
	end

	if p_Resolved.target.typeInfo.name == 'LinearTransform' then
		return 'Objects of the level can\'t be moved here.'
	end

	return nil
end

-- What the Map window calls its fields.
local MAP_LABELS = { Points = 'The border', Asset = 'The border', TimeToReturn = 'The time to return',
	MaxVehicleHeight = 'The flight height' }

local function m_Label(p_Change)
	if p_Change.kind == 'map' then
		return MAP_LABELS[p_Change.field] or 'The minimap'
	end

	local s_Name = tostring(p_Change.path or ''):match('([^/]+)$') or tostring(p_Change.instance)

	return s_Name .. ': ' .. tostring(p_Change.field)
end

---Refresh `live` and `note` from the change's state.
local function m_RefreshState(p_Change)
	if p_Change.missing then
		p_Change.live = false
		p_Change.note = 'Not loaded in this level'
	elseif p_Change.conflict ~= nil then
		p_Change.live = false
		p_Change.note = p_Change.conflict
	elseif p_Change.kind == 'level' then
		p_Change.live = false
		p_Change.note = 'Runs in game after a build'
	else
		p_Change.live = p_Change.clientError == nil
		p_Change.note = p_Change.clientError
	end
end

-- ---------------------------------------------------------------------------------------------
-- Engine state

---@param p_Exchange table|nil from VehicleRecords:TakeExchange
function GameplayEdits:Broadcast(p_Ops, p_Player, p_Exchange)
	local s_Message = json.encode({ records = p_Ops, exchange = p_Exchange })

	if p_Player ~= nil then
		NetEvents:SendToLocal('GameplayEdits:Apply', p_Player, s_Message)
	else
		NetEvents:BroadcastLocal('GameplayEdits:Apply', s_Message)
	end
end

---The EbxEdits set record of a field.
local function m_FieldRecord(p_Target, p_Field, p_Value, p_Id)
	return { op = 'set', id = p_Id, target = { partition = p_Target.partition, instance = p_Target.instance },
		path = m_ParseField(p_Field), value = p_Value }
end

---The EbxEdits set record of a change with p_Value.
local function m_SetRecord(p_Change, p_Value)
	return m_FieldRecord(p_Change, p_Change.field, p_Value, p_Change.id)
end

---Sends what the server wrote since the last call to every client.
function GameplayEdits:Flush()
	-- The copies of one step are one entry, because a level has room for few.
	RegisteredCopies:Flush()

	if self.m_HasVehicleChanges then
		self.m_HasVehicleChanges = false
		RegisteredCopies:SetValues(self:LiveRecords(true))
	end

	local s_Exchange = VehicleRecords:TakeExchange()

	if #self.m_Pending > 0 or s_Exchange ~= nil then
		self:Broadcast(self.m_Pending, nil, s_Exchange)
		self.m_Pending = {}
	end

	VehicleRecords:ChangePlaces()
	FlightHeight.Apply()
end

---Write a live value on the server and, at the next Flush, on every client.
---@return boolean ok, string|nil error
function GameplayEdits:WriteLive(p_Target, p_Field, p_Value, p_Id)
	local s_Container = m_Find(p_Target.partition, p_Target.instance)

	if s_Container == nil then
		return false, 'instance ' .. tostring(p_Target.instance) .. ' isn\'t loaded'
	end

	VehicleRecords:BeforeWrite(s_Container, m_ParseField(p_Field))

	local s_Record = m_FieldRecord(p_Target, p_Field, p_Value, p_Id)

	if not VehicleRecords:Hold(s_Container, s_Record) then
		local s_Done, s_Error = EbxEdits.Write(s_Container, s_Record)

		if not s_Done then
			return false, s_Error
		end
	end

	local s_Entry = self:EntryOf(p_Target.instance)
	self.m_HasVehicleChanges = self.m_HasVehicleChanges or s_Entry ~= nil and s_Entry.vehicle ~= nil

	table.insert(self.m_Pending, s_Record)

	if type(p_Value) == 'table' then
		GameplayRecords:Forget(p_Target.instance)
	end

	return true
end

---The value a field has now.
---@return any value, string|nil error
function GameplayEdits:CurrentValue(p_Target, p_Field)
	local s_Container = m_Find(p_Target.partition, p_Target.instance)
	local s_Path, s_Error = m_ParseField(p_Field)

	if s_Container == nil then
		return nil, 'instance ' .. tostring(p_Target.instance) .. ' isn\'t loaded'
	elseif s_Path == nil then
		return nil, s_Error
	end

	local s_Held = VehicleRecords:HeldValue(p_Target.instance, s_Path)

	if s_Held ~= nil then
		return AssetFactory.DeepCopyTable(s_Held)
	end

	local s_Resolved, s_ResolveError = EbxEdits.Resolve(s_Container, s_Path)

	if s_Resolved == nil then
		return nil, s_ResolveError
	end

	return m_Encode(s_Resolved, s_Resolved.value)
end

---The SoldierWeaponData of a weapon.
---@param p_Weapon table the weapon's unlock
---@return table|nil data, string|nil error
function GameplayEdits:WeaponData(p_Weapon)
	local s_Blueprint, s_Error = self:CurrentValue(p_Weapon, 'Weapon')

	if s_Blueprint == nil then
		return nil, s_Error
	end

	return self:CurrentValue(s_Blueprint, 'Object')
end

---A value with the references to the records in p_Map pointed at others.
---@param p_Map table<string, table> guid -> the new reference
---@return any value, boolean changed
function GameplayEdits.MapReferences(p_Value, p_Map)
	if type(p_Value) ~= 'table' then
		return p_Value, false
	elseif p_Value.instance ~= nil then
		local s_New = p_Map[tostring(p_Value.instance):lower()]
		return s_New or p_Value, s_New ~= nil
	end

	local s_Mapped, s_Changed = {}, false

	for l_Key, l_Value in pairs(p_Value) do
		local s_Value, s_ValueChanged = GameplayEdits.MapReferences(l_Value, p_Map)
		s_Mapped[l_Key] = s_Value
		s_Changed = s_Changed or s_ValueChanged
	end

	return s_Mapped, s_Changed
end

---The records of an entry without the writes that a later write to the same field replaces. A copy of a copy takes over the
---writes of its source, so their number would grow with every version of an effect.
---@param p_Records table[] EbxEdits records
---@return table[]
function GameplayEdits.LastWrites(p_Records)
	local s_Written = {}
	local s_Kept = {}

	for i = #p_Records, 1, -1 do
		local s_Record = p_Records[i]
		local s_IsReplaced = false

		if s_Record.op == 'set' then
			local s_Field = tostring(s_Record.target.instance):lower()

			for _, l_Step in ipairs(s_Record.path) do
				s_Field = s_Field .. '/' .. tostring(type(l_Step) == 'table' and l_Step.guid or l_Step)
				s_IsReplaced = s_IsReplaced or s_Written[s_Field] == true
			end

			s_Written[s_Field] = true
		else
			-- It can depend on the writes before it.
			s_Written = {}
		end

		if not s_IsReplaced then
			table.insert(s_Kept, 1, s_Record)
		end
	end

	return s_Kept
end

-- ---------------------------------------------------------------------------------------------
-- Copies that follow their source

---The changes of one record in the order they were made. The list is shared: do not change it.
function GameplayEdits:ChangesOf(p_Instance)
	if self.m_ChangesByRecord == nil then
		self.m_ChangesByRecord = {}

		for _, l_Id in ipairs(self.m_Order) do
			local s_Change = self.m_Changes[l_Id]

			if s_Change.scope ~= 'note' then
				local s_Changes = self.m_ChangesByRecord[s_Change.instance] or {}
				self.m_ChangesByRecord[s_Change.instance] = s_Changes
				table.insert(s_Changes, s_Change)
			end
		end
	end

	return self.m_ChangesByRecord[p_Instance] or {}
end

---The value of a field without the project's change of it.
---@return any value, string|nil error
function GameplayEdits:StockValue(p_Target, p_Field)
	for _, l_Change in ipairs(self:ChangesOf(p_Target.instance)) do
		if l_Change.field == p_Field then
			return l_Change.stock
		end
	end

	return self:CurrentValue(p_Target, p_Field)
end

---The value that a field has in the game. For a copy it is that of the record that it was made from, and StockValue gives
---that of the copy.
---@return any value, string|nil error
function GameplayEdits:GameValue(p_Target, p_Field)
	return self:StockValue(self:OriginalOf(p_Target), p_Field)
end

---True when a copy never follows its source in a field.
---@param p_Copy table an entry of m_Copies
local function m_HasOwnField(p_Copy, p_Field)
	return p_Copy.own[ALL_FIELDS] or p_Copy.own[m_ParseField(p_Field)[1]] or false
end

---True when one of p_Changes decides a field. A change inside an array keeps the whole array, because the source's
---elements can be at other places.
local function m_IsChanged(p_Changes, p_Field, p_IsArray)
	for _, l_Change in ipairs(p_Changes) do
		local s_Relation = m_Relation(l_Change.field, p_Field)

		if s_Relation == 'same' or s_Relation == 'above' or s_Relation == 'below' and p_IsArray then
			return true
		end
	end

	return false
end

---True when a copy does not take its source's value of a field.
function GameplayEdits:IsOverridden(p_Instance, p_Field, p_IsArray)
	return m_HasOwnField(self.m_Copies[p_Instance], p_Field) or m_IsChanged(self:ChangesOf(p_Instance), p_Field, p_IsArray)
end

---True when a copy keeps the values it was made with.
---@param p_Copy table one of the copies of an entry
function GameplayEdits.KeepsValues(p_Copy)
	return p_Copy.own[#p_Copy.own] == ALL_FIELDS
end

---The records that make the copies of an entry, and the set records with the values that these keep (ALL_FIELDS).
---@return table[] making, table[] kept
local function m_SplitRecords(p_Entry)
	if not GameplayEdits.KeepsValues(p_Entry.copies[1]) then
		return p_Entry.records, {}
	end

	return { p_Entry.records[1] }, table.move(p_Entry.records, 2, #p_Entry.records, 1, {})
end

---The values that a copy keeps, in the form of changes.
function GameplayEdits:KeptValues(p_Instance)
	local s_Copy = self.m_Copies[p_Instance]
	local s_Values = {}

	if s_Copy == nil then
		return s_Values
	end

	local _, s_Kept = m_SplitRecords(s_Copy.entry)

	for _, l_Record in ipairs(s_Kept) do
		if l_Record.target.instance == p_Instance then
			local s_Value = l_Record.value

			table.insert(s_Values, { label = s_Copy.entry.label, partition = l_Record.target.partition, instance = p_Instance,
				field = m_FieldOf(l_Record.path), value = s_Value, seq = s_Copy.entry.seq,
				array = type(s_Value) == 'table' and (next(s_Value) == nil or s_Value[1] ~= nil) or nil })
		end
	end

	return s_Values
end

---The values that a copy keeps and that no change replaces.
function GameplayEdits:KeptWithoutChange(p_Instance)
	local s_Changes = self:ChangesOf(p_Instance)
	local s_Values = {}

	for _, l_Value in ipairs(self:KeptValues(p_Instance)) do
		if not m_IsChanged(s_Changes, l_Value.field, l_Value.array) then
			table.insert(s_Values, l_Value)
		end
	end

	return s_Values
end

---Those of all copies.
function GameplayEdits:AllKeptValues()
	local s_Values = {}

	for l_Instance in pairs(self.m_Copies) do
		local s_Kept = self:KeptWithoutChange(l_Instance)
		table.move(s_Kept, 1, #s_Kept, #s_Values + 1, s_Values)
	end

	return s_Values
end

---The changes that decide a record's values: those of its sources that it follows or the values that it keeps, then its
---own.
---@param p_Memo table guid -> list, shared by the calls for several records
function GameplayEdits:EffectiveChanges(p_Instance, p_Memo)
	if p_Memo[p_Instance] ~= nil then
		return p_Memo[p_Instance]
	end

	local s_Copy = self.m_Copies[p_Instance]
	local s_Own = self:ChangesOf(p_Instance)
	local s_Changes = self:KeptValues(p_Instance)

	for _, l_Change in ipairs(s_Copy ~= nil and s_Copy.source ~= nil and self:EffectiveChanges(s_Copy.source, p_Memo) or {}) do
		if not m_HasOwnField(s_Copy, l_Change.field) then
			table.insert(s_Changes, l_Change)
		end
	end

	for i = #s_Changes, 1, -1 do
		if m_IsChanged(s_Own, s_Changes[i].field, s_Changes[i].array) then
			table.remove(s_Changes, i)
		end
	end

	for _, l_Change in ipairs(s_Own) do
		table.insert(s_Changes, l_Change)
	end

	p_Memo[p_Instance] = s_Changes

	return s_Changes
end

---The changes that each copy follows, in the order to write them: { target, change, value, seq }. The copy's own changes
---inside a value are in it.
function GameplayEdits:InheritedChanges()
	local s_Inherited = {}
	local s_Memo = {}

	for _, l_Entry in ipairs(self.m_Duplicates) do
		for _, l_Copy in ipairs(l_Entry.copies) do
			local s_Seq = l_Entry.seq or 0
			local s_OwnChanges = self:ChangesOf(l_Copy.instance)

			for _, l_Change in ipairs(self:EffectiveChanges(l_Copy.instance, s_Memo)) do
				if l_Change.instance ~= l_Copy.instance then
					local s_Value = AssetFactory.DeepCopyTable(l_Change.value)

					for _, l_Own in ipairs(s_OwnChanges) do
						if m_Relation(l_Own.field, l_Change.field) == 'below' then
							m_SetPart(s_Value, l_Change.field, l_Own.field, l_Own.value)
						end
					end

					-- The build runs records by seq. The value can point at a copy that is newer than this one, and a copy of
					-- a copy follows an older part after a newer whole.
					s_Seq = math.max(s_Seq, l_Change.seq or 0)
					table.insert(s_Inherited, { target = { partition = l_Copy.sourcePartition, instance = l_Copy.instance },
						change = l_Change, value = s_Value, seq = s_Seq })
				end
			end
		end
	end

	return s_Inherited
end

---The array that a field of a copy is part of, when the source changed it or the copy keeps it, or nil.
function GameplayEdits:InheritedArray(p_Instance, p_Field)
	local s_Copy = self.m_Copies[p_Instance]

	if s_Copy == nil or s_Copy.source == nil then
		return nil
	end

	for _, l_Change in ipairs(s_Copy.own[ALL_FIELDS] and self:KeptValues(p_Instance) or self:EffectiveChanges(s_Copy.source, {})) do
		if l_Change.array and m_Relation(l_Change.field, p_Field) == 'above' then
			return l_Change.field
		end
	end

	return nil
end

---What a field has without p_Change: the source's value for a copy, the shipped one otherwise. The field is the whole
---array when the source changed it and p_Change was the copy's last own change in it.
---@return string field, any value
function GameplayEdits:InheritedState(p_Change)
	local s_Copy = self.m_Copies[p_Change.instance]

	if s_Copy == nil or s_Copy.source == nil or m_HasOwnField(s_Copy, p_Change.field) then
		return p_Change.field, p_Change.stock
	end

	local s_Field = p_Change.field
	local s_Array = self:InheritedArray(p_Change.instance, s_Field)

	if s_Array ~= nil then
		for _, l_Change in ipairs(self:ChangesOf(p_Change.instance)) do
			if l_Change.id ~= p_Change.id and m_Relation(s_Array, l_Change.field) == 'above' then
				return p_Change.field, p_Change.stock
			end
		end

		s_Field = s_Array
	end

	local s_Value = self:CurrentValue({ partition = s_Copy.sourcePartition, instance = s_Copy.source }, s_Field)

	if s_Value == nil then
		return p_Change.field, p_Change.stock
	end

	return s_Field, s_Value
end

---Brings the stock value of a copy's change up to the source's value.
function GameplayEdits:RefreshStock(p_Change)
	local s_Field, s_Value = self:InheritedState(p_Change)

	if s_Field == p_Change.field then
		p_Change.stock = s_Value
	end
end

---Writes the source's value of a field into a copy, and the copy's own changes inside it again.
function GameplayEdits:Inherit(p_Instance, p_Field)
	local s_Copy = self.m_Copies[p_Instance]
	local s_Value = self:CurrentValue({ partition = s_Copy.sourcePartition, instance = s_Copy.source }, p_Field)

	if s_Value == nil then
		return
	end

	local s_Target = { partition = s_Copy.sourcePartition, instance = p_Instance }
	local s_Ok, s_Error = self:WriteLive(s_Target, p_Field, s_Value)

	if not s_Ok then
		m_Logger:Error(s_Copy.entry.label .. ' could not follow ' .. p_Field .. ' of its source: ' .. tostring(s_Error))
		return
	end

	for _, l_Change in ipairs(self:ChangesOf(p_Instance)) do
		if m_Relation(l_Change.field, p_Field) == 'below' then
			self:RefreshStock(l_Change)
			self:WriteLive(s_Target, l_Change.field, l_Change.value, l_Change.id)
		end
	end

	self:Propagate(p_Instance, p_Field)
end

local function m_IsArrayField(p_Target, p_Field)
	local s_Container = m_Find(p_Target.partition, p_Target.instance)
	local s_Resolved = s_Container and EbxEdits.Resolve(s_Container, m_ParseField(p_Field))

	return s_Resolved ~= nil and s_Resolved.axis == nil and s_Resolved.typeInfo.array
end

---The copies that take the value of a field from this record.
---@param p_Target table { partition, instance }
---@return table[] copies { partition, instance }
function GameplayEdits:FollowersOf(p_Target, p_Field)
	local s_Instance = tostring(p_Target.instance):lower()
	local s_IsArray = m_IsArrayField(p_Target, p_Field)
	local s_Followers = {}

	for l_Instance, l_Copy in pairs(self.m_Copies) do
		if l_Copy.source == s_Instance and not self:IsOverridden(l_Instance, p_Field, s_IsArray) then
			table.insert(s_Followers, self:CopyReference(l_Instance))
		end
	end

	return s_Followers
end

---A field of a record changed: writes it into every copy that follows it.
function GameplayEdits:Propagate(p_Instance, p_Field)
	local s_IsArray = nil

	for l_Instance, l_Copy in pairs(self.m_Copies) do
		if l_Copy.source == p_Instance then
			if s_IsArray == nil then
				s_IsArray = m_IsArrayField({ partition = l_Copy.sourcePartition, instance = p_Instance }, p_Field)
			end

			if not self:IsOverridden(l_Instance, p_Field, s_IsArray) then
				self:Inherit(l_Instance, p_Field)
			else
				for _, l_Change in ipairs(self:ChangesOf(l_Instance)) do
					if m_Relation(l_Change.field, p_Field) ~= nil then
						self:RefreshStock(l_Change)
					end
				end
			end
		end
	end

	for _, l_Copy in pairs(self.m_Undone) do
		if l_Copy.source == p_Instance then
			l_Copy.fields[p_Field] = true
		end
	end
end

---Make `p_State` (a change, or nil for none) the state of field `p_Id` and bring the game in line.
---@return boolean ok, string|nil error
function GameplayEdits:SetState(p_Id, p_State)
	local s_Old = self.m_Changes[p_Id]
	local s_Info = p_State or s_Old

	if s_Info == nil then
		return true
	end

	local s_IsLive = not s_Info.draft and not s_Info.missing and s_Info.scope ~= 'note'
	local s_Field = s_Info.field
	self.m_HasVehicleChanges = self.m_HasVehicleChanges or s_Info.kind == 'vehicle'

	-- A change in conflict wrote nothing, so without it the field keeps the loaded value.
	local s_Conflict = p_State ~= nil and p_State.conflict ~= nil and p_State or p_State == nil and s_Old.conflict ~= nil and s_Old or nil

	if s_IsLive then
		local s_Value = nil

		if s_Conflict ~= nil then
			s_Value = s_Conflict.loaded
		elseif p_State ~= nil then
			s_Value = p_State.value
		else
			s_Field, s_Value = self:InheritedState(s_Info)
		end

		if s_Conflict == nil or not m_Equal(self:CurrentValue(s_Info, s_Field), s_Value) then
			local s_Ok, s_Error = self:WriteLive(s_Info, s_Field, s_Value, p_Id)

			if not s_Ok then
				return false, s_Error
			end
		end
	end

	self.m_Changes[p_Id] = p_State
	self.m_ChangesByRecord = nil

	if p_State ~= nil then
		m_RefreshState(p_State)

		if s_Old == nil then
			table.insert(self.m_Order, p_Id)
		end
	elseif s_Old ~= nil then
		for i, l_Id in ipairs(self.m_Order) do
			if l_Id == p_Id then
				table.remove(self.m_Order, i)
				break
			end
		end
	end

	if s_IsLive then
		if p_State ~= nil then
			self:RefreshStock(p_State)
		end

		self:Propagate(s_Info.instance, s_Field)
	end

	return true
end

-- ---------------------------------------------------------------------------------------------
-- Operations
--
-- A step is { id, before, after } for a field, with the change before and after it (nil for none), or { duplicate }
-- for a copy that the op makes.

---The list, struct or vector with a change that p_Field is a part of, and its value. An edit of the part changes that.
function GameplayEdits:HoldingValue(p_Target, p_Field)
	for _, l_Change in ipairs(self:ChangesOf(p_Target.instance)) do
		if m_Relation(l_Change.field, p_Field) == 'above' then
			return l_Change.field, AssetFactory.DeepCopyTable(l_Change.value)
		end
	end

	-- The wires of a vehicle always change as a whole.
	local s_Array = self:InheritedArray(p_Target.instance, p_Field) or p_Field:match('^(%a+Connections)%[')

	if s_Array ~= nil then
		return s_Array, self:CurrentValue(p_Target, s_Array)
	end

	return nil
end

---p_Value as EbxEdits.Encode gives it, after a check that it fits the field.
---@return any value, string|nil error
local function m_Normalize(p_Target, p_Value)
	if not (p_Target.axis == nil and p_Target.typeInfo.array) then
		local s_Value, s_Error = EbxEdits.Coerce(p_Target, p_Value)

		if s_Error ~= nil then
			return nil, s_Error
		end

		-- A new record stays a description, because every write makes it again.
		if s_Value ~= nil and type(p_Value) == 'table' and p_Value.type ~= nil then
			return p_Value
		end

		return m_Encode(p_Target, s_Value)
	end

	if type(p_Value) ~= 'table' or p_Value.instance ~= nil then
		return nil, 'expected a list'
	end

	local s_Current, s_CurrentError = m_Encode(p_Target, p_Target.value)

	if s_Current == nil then
		return nil, s_CurrentError
	end

	local s_List = {}

	for i, l_Element in ipairs(p_Value) do
		-- An element that is there already can hold a reference that is not loaded, so it is not looked up.
		for _, l_Current in ipairs(s_Current) do
			if m_Equal(l_Current, l_Element) then
				s_List[i] = l_Current
				break
			end
		end

		if s_List[i] == nil then
			local s_Element, s_Error = m_Normalize({ typeInfo = p_Target.typeInfo.elementType }, l_Element)

			if s_Element == nil then
				return nil, 'element ' .. i .. ': ' .. tostring(s_Error)
			elseif EbxEdits.IsNullReference(s_Element) then
				return nil, 'an empty reference can\'t be added to a list'
			end

			s_List[i] = s_Element
		end
	end

	return s_List
end

local EDIT_SCOPES = { shared = true, weapon = true, vehicle = true, private = true, placement = true }

---@param p_Args table partition, instance, field, value, scope, kind, path and extra (fields for the change)
---@return table|nil steps, string|nil error
function GameplayEdits:Edit(p_Args, p_Author)
	local s_Scope = p_Args.kind == 'level' and 'placement' or p_Args.scope or 'shared'

	if not EDIT_SCOPES[s_Scope] then
		return nil, "unknown scope '" .. tostring(s_Scope) .. "'"
	end

	local s_Resolved, s_Error = self:ResolveTarget(p_Args.partition, p_Args.instance, p_Args.field)

	if s_Resolved == nil then
		return nil, s_Error
	end

	local s_Problem = p_Args.kind == 'level' and self:LevelProblem(s_Resolved) or nil

	if s_Problem ~= nil then
		return nil, s_Problem
	end

	local s_Target = s_Resolved.target
	local s_Value, s_ValueError = m_Normalize(s_Target, p_Args.value)

	if s_Value == nil then
		return nil, s_ValueError
	end

	local s_Owner = { partition = tostring(p_Args.partition):lower(), instance = tostring(p_Args.instance):lower() }
	local s_Holding, s_Whole = self:HoldingValue(s_Owner, p_Args.field)

	if s_Whole ~= nil then
		m_SetPart(s_Whole, s_Holding, p_Args.field, s_Value)

		local s_Args = m_Copy(p_Args)
		s_Args.field = s_Holding
		s_Args.value = s_Whole

		return self:Edit(s_Args, p_Author)
	end

	local s_Id = m_FieldKey(p_Args.partition, p_Args.instance, p_Args.field)
	local s_Old = self.m_Changes[s_Id]
	local s_New = m_Copy(s_Old)
	local s_Steps = {}

	if s_New == nil then
		local s_Type = s_Target.typeInfo
		local s_IsArray = s_Target.axis == nil and s_Type.array

		s_New = {
			id = s_Id,
			kind = p_Args.kind,
			path = p_Args.path,
			partition = s_Owner.partition,
			instance = s_Owner.instance,
			field = p_Args.field,
			partitionGuid = s_Resolved.partitionGuid,
			stock = m_Encode(s_Target, s_Target.value),
			type = s_Target.axis ~= nil and 'Float32' or s_Type.name,
			array = s_IsArray or nil,
			enum = s_Type.enum == true or nil,
			ref = EbxEdits.IsA(s_Type, 'DataContainer') or nil,
			draft = p_Args.kind == 'level',
		}
		s_New.label = m_Label(s_New)

		-- This change takes over the changes of its parts.
		for _, l_Change in ipairs(self:ChangesOf(s_Owner.instance)) do
			if m_Relation(l_Change.field, p_Args.field) == 'below' then
				m_SetPart(s_New.stock, p_Args.field, l_Change.field, l_Change.stock)
				table.insert(s_Steps, { id = l_Change.id, before = l_Change, after = nil })
			end
		end

		self:RefreshStock(s_New)
	end

	s_New.value = s_Value
	s_New.scope = s_Scope
	s_New.author = p_Author
	s_New.seq = ProjectManager:NextEditSeq()
	-- What the author chose stays a change when it is pointed at a copy later.
	s_New.redirect = p_Args.extra ~= nil and p_Args.extra.redirect and (s_Old == nil or s_Old.redirect) or nil

	-- The saved stock value is not the one in the game now.
	if s_New.conflict ~= nil then
		s_New.stock = s_New.loaded
	end

	s_New.conflict = nil
	s_New.held = nil
	s_New.loaded = nil
	s_New.missing = nil
	s_New.clientError = nil
	s_New.clientErrorPlayer = nil

	-- Setting a field back to its stock value removes the change.
	if m_Equal(s_New.value, s_New.stock) then
		s_New = nil
	end

	if s_New ~= nil or s_Old ~= nil then
		table.insert(s_Steps, { id = s_Id, before = s_Old, after = s_New })
	end

	return s_Steps
end

function GameplayEdits:Reset(p_Change)
	local s_Old = self.m_Changes[p_Change]

	if s_Old == nil then
		return nil, 'no change ' .. tostring(p_Change)
	end

	local s_Steps = { { id = s_Old.id, before = s_Old, after = nil } }
	local s_Other = ROUND_FIELDS[s_Old.field] and
		self.m_Changes[s_Old.id:sub(1, -#s_Old.field - 1) .. ROUND_FIELDS[s_Old.field]]

	if s_Other then
		table.insert(s_Steps, { id = s_Other.id, before = s_Other, after = nil })
	end

	return s_Steps
end

---Points a list that was reset at the copies that its weapon has of the records in it. The change of the list took over
---the changes that did this, and the weapon's own values are in the copies.
---@return boolean|nil ok, string|nil error
function GameplayEdits:UseOwnCopies(p_Op, p_Change)
	local s_Entry = self:EntryOf(p_Change.instance)

	if s_Entry == nil then
		return true
	end

	p_Op.m_Args.kind, p_Op.m_Args.path, p_Op.m_Args.scope = p_Change.kind, p_Change.path, p_Change.scope

	local function Visit(p_Value, p_Field)
		if type(p_Value) ~= 'table' then
			return true
		elseif p_Value.instance ~= nil then
			local s_Own = self:OwnedCopyOf(s_Entry.owner or s_Entry.instance, p_Value.instance)

			if s_Own == nil then
				return true
			end

			return p_Op:Set(p_Change, p_Field, self:CopyReference(s_Own), { redirect = true })
		end

		for l_Key, l_Value in pairs(p_Value) do
			local s_Part = type(l_Key) == 'number' and p_Field .. '[' .. math.tointeger(l_Key) - 1 .. ']' or p_Field .. '.' .. l_Key
			local s_Ok, s_Error = Visit(l_Value, s_Part)

			if not s_Ok then
				return nil, s_Error
			end
		end

		return true
	end

	local s_Ok, s_Error = Visit(p_Op:Get(p_Change, p_Change.field), p_Change.field)

	return s_Ok and true or nil, s_Error
end

-- ---------------------------------------------------------------------------------------------
-- Copied and new records

---The entry of m_Duplicates that made a record, or nil for a shipped one.
function GameplayEdits:EntryOf(p_Instance)
	local s_Copy = self.m_Copies[p_Instance]

	return s_Copy and s_Copy.entry
end

---The copy that a weapon (its unlock) uses in place of p_Source, or nil.
function GameplayEdits:OwnedCopyOf(p_Weapon, p_Source)
	for l_Instance, l_Copy in pairs(self.m_Copies) do
		local s_Entry = l_Copy.entry

		if l_Copy.source == p_Source and (s_Entry.instance == p_Weapon or s_Entry.owner == p_Weapon and s_Entry.isReplacement) then
			return l_Instance
		end
	end

	return nil
end

---A copy as a reference. The records of one entry can be in several partitions.
function GameplayEdits:CopyReference(p_Instance)
	return { partition = self.m_Copies[p_Instance].sourcePartition, instance = p_Instance }
end

---True when a record was made from p_Source, directly or through other copies.
function GameplayEdits:IsCopyOf(p_Instance, p_Source)
	local s_Copy = self.m_Copies[p_Instance]

	while s_Copy ~= nil and s_Copy.source ~= nil do
		if s_Copy.source == p_Source then
			return true
		end

		s_Copy = self.m_Copies[s_Copy.source]
	end

	return false
end

---The game's record that a copy was made from, directly or through other copies. A record that is no copy is its own.
---@param p_Record table { partition, instance }
function GameplayEdits:OriginalOf(p_Record)
	local s_Record = p_Record
	local s_Copy = self.m_Copies[s_Record.instance]

	while s_Copy ~= nil and s_Copy.source ~= nil do
		s_Record = { partition = s_Copy.sourcePartition, instance = s_Copy.source }
		s_Copy = self.m_Copies[s_Record.instance]
	end

	return s_Record
end

---The document that shows a copy: that of the weapon or the vehicle it belongs to, or of the round.
---@return table args kind, path and scope for a GameplayOp
function GameplayEdits:DocumentOf(p_Instance)
	local s_Entry = self:EntryOf(p_Instance)

	if s_Entry.vehicle ~= nil then
		return { kind = 'vehicle', path = GameplayCatalog:Path(EbxEdits.Find(s_Entry.vehicle)), scope = 'vehicle' }
	end

	local s_Weapon = s_Entry.parts ~= nil and s_Entry.instance or s_Entry.owner

	if s_Weapon == nil then
		return { kind = 'ammo', path = GameplayCatalog:Path({ instanceGuid = s_Entry.instance }), scope = 'shared' }
	end

	local s_Owner = self:EntryOf(s_Weapon)
	local s_Partition = s_Owner and s_Owner.partition or InstanceParser.m_WeaponUnlocks[s_Weapon]

	return { kind = 'weapon', path = WeaponReceive:DocumentPath({ partition = s_Partition, instance = s_Weapon }), scope = 'weapon' }
end

local function m_NewGuid()
	return tostring(GenerateGuid()):lower()
end

local function m_CopyOf(p_Instance, p_Container, p_Own)
	return { instance = p_Instance, source = tostring(p_Container.instanceGuid):lower(),
		sourcePartition = tostring(p_Container.partitionGuid):lower(), own = p_Own }
end

---An entry for a copy of a loaded record. A copied blueprint brings a copy of its object, because the two are one
---thing to the network.
---@param p_IsReplacement boolean|nil the owner uses the copy in place of the source
---@return table|nil entry, string|nil error
function GameplayEdits:CopyEntry(p_Target, p_Name, p_Owner, p_Author, p_IsReplacement)
	local s_Source = m_Find(p_Target.partition, p_Target.instance)

	if s_Source == nil or s_Source.isLazyLoaded then
		return nil, 'instance ' .. tostring(p_Target.instance) .. ' isn\'t loaded'
	end

	s_Source = EbxEdits.Typed(s_Source)

	local s_Partition = tostring(s_Source.partitionGuid):lower()
	local s_Type = s_Source.typeInfo.name

	if s_Type == 'SoldierWeaponBlueprint' or s_Type == 'SoldierWeaponUnlockAsset' then
		return nil, 'a weapon is copied as a whole with createWeapon'
	elseif s_Type == 'VehicleBlueprint' then
		return nil, 'a vehicle is copied as a whole with createVehicle'
	end

	local s_Guid = m_NewGuid()
	local s_Record = { op = 'duplicate', target = { partition = s_Partition, instance = tostring(s_Source.instanceGuid):lower() },
		guid = s_Guid, register = EbxEdits.NeedsNetworkId(s_Source.typeInfo) or nil }
	local s_Copies = { m_CopyOf(s_Guid, s_Source, {}) }

	if s_Source:Is('ObjectBlueprint') and s_Source.object ~= nil then
		s_Record.edits = { { op = 'copy', path = { 'object' } } }
		s_Copies[1].own = { 'object' }
		s_Copies[2] = m_CopyOf(EbxEdits.CopyGuid(s_Guid, s_Source.object.instanceGuid):lower(), s_Source.object, {})
	end

	return {
		partition = s_Partition,
		instance = s_Guid,
		source = s_Record.target.instance,
		type = s_Type,
		name = p_Name,
		label = p_Name or 'Copy of ' .. GameplayRecords:Name(p_Target) .. ' (' .. s_Type .. ')',
		owner = p_Owner,
		isReplacement = p_IsReplacement,
		author = p_Author,
		seq = ProjectManager:NextEditSeq(),
		records = { s_Record },
		copies = s_Copies,
	}
end

---An entry for a new record of a type, with the type's default values.
---@return table|nil entry, string|nil error
function GameplayEdits:NewEntry(p_Type, p_Partition, p_Name, p_Owner, p_Author)
	local s_Constructor = _G[tostring(p_Type)]

	if s_Constructor == nil or s_Constructor.typeInfo == nil then
		return nil, 'unknown type ' .. tostring(p_Type)
	end

	local s_Partition = tostring(p_Partition):lower()
	local s_Guid = m_NewGuid()

	return {
		partition = s_Partition,
		instance = s_Guid,
		type = p_Type,
		name = p_Name,
		label = p_Name or 'New ' .. p_Type,
		owner = p_Owner,
		author = p_Author,
		seq = ProjectManager:NextEditSeq(),
		records = { { op = 'duplicate', type = p_Type, target = { partition = s_Partition }, guid = s_Guid,
			register = EbxEdits.NeedsNetworkId(s_Constructor.typeInfo) or nil } },
		copies = { { instance = s_Guid, own = {} } },
	}
end

---Makes the copies of an entry keep the values that they have from their source now.
function GameplayEdits:KeepValues(p_Entry)
	local s_Memo = {}

	for _, l_Copy in ipairs(p_Entry.copies) do
		local s_Source = { partition = l_Copy.sourcePartition, instance = l_Copy.source }
		local s_Own = Set(l_Copy.own)
		local s_Changes = self:ChangesOf(l_Copy.instance)

		for _, l_Change in ipairs(l_Copy.source ~= nil and self:EffectiveChanges(l_Copy.source, s_Memo) or {}) do
			local s_Path = m_ParseField(l_Change.field)
			local s_IsLive = l_Change.conflict == nil and not l_Change.draft
			-- With a change inside the array the copy has the elements of its own array.
			local s_IsOwnArray = l_Change.array and m_IsChanged(s_Changes, l_Change.field, true) and not m_IsChanged(s_Changes, l_Change.field)

			if s_IsLive and not s_IsOwnArray and not s_Own[s_Path[1]] then
				table.insert(p_Entry.records, { op = 'set', target = { partition = l_Copy.sourcePartition, instance = l_Copy.instance },
					path = s_Path, value = l_Change.missing and l_Change.value or self:CurrentValue(s_Source, l_Change.field) })
			end
		end

		table.insert(l_Copy.own, ALL_FIELDS)
	end
end

-- The fields a new weapon's records follow from the unlock to the primary fire.
local SOURCE_REFERENCES = { Weapon = true, WeaponFiring = true, PrimaryFire = true }

-- The hash that the shipped unlocks have of their names as Identifier.
function GameplayEdits.HashString(p_String)
	local s_Hash = 5381

	for i = 1, #p_String do
		s_Hash = ((s_Hash * 33) ~ p_String:byte(i)) & 0xFFFFFFFF
	end

	return s_Hash
end

---With a launcher in the gadget slot the game gives the player another unlock of the same weapon there
---(SoldierWeaponMultiUnlock). Adds copies of these unlocks that give the new weapon.
---@param p_Entry table the entry of the new weapon
---@param p_Unlock SoldierWeaponUnlockAsset the source
local function m_AddLauncherUnlocks(p_Entry, p_Unlock)
	if p_Unlock.unlockUserData == nil or not p_Unlock.unlockUserData:Is('SoldierWeaponMultiUnlock') then
		return
	end

	local s_MultiUnlock = SoldierWeaponMultiUnlock(p_Unlock.unlockUserData)
	local s_Multi = m_CopyOf(m_NewGuid(), s_MultiUnlock, { 'unlockAssetPairs' })
	local s_MultiTarget = { partition = s_Multi.sourcePartition, instance = s_Multi.instance }

	local function Record(p_Record)
		table.insert(p_Entry.records, p_Record)
	end

	Record({ op = 'duplicate', target = { partition = s_Multi.sourcePartition, instance = s_Multi.source }, guid = s_Multi.instance })
	table.insert(p_Entry.copies, s_Multi)

	for i, l_Pair in ipairs(s_MultiUnlock.unlockAssetPairs) do
		local s_Result = l_Pair.result
		local s_IsLoaded = s_Result ~= nil and not s_Result.isLazyLoaded and s_Result:Is('SoldierWeaponUnlockAsset')
		local s_Blueprint = s_IsLoaded and SoldierWeaponUnlockAsset(s_Result).weapon or nil

		if s_Blueprint ~= nil and s_Blueprint.instanceGuid == p_Unlock.weapon.instanceGuid then
			local s_Copy = m_CopyOf(m_NewGuid(), s_Result, { 'weapon' })
			local s_Target = { partition = s_Copy.sourcePartition, instance = s_Copy.instance }

			Record({ op = 'duplicate', target = { partition = s_Copy.sourcePartition, instance = s_Copy.source },
				guid = s_Copy.instance, register = true })
			Record({ op = 'set', target = s_Target, path = { 'weapon' },
				value = { partition = p_Entry.parts.partition, instance = p_Entry.parts.blueprint } })
			Record({ op = 'set', target = s_MultiTarget, path = { 'unlockAssetPairs', i, 'result' }, value = s_Target })
			table.insert(p_Entry.copies, s_Copy)
		end
	end

	Record({ op = 'set', target = { partition = p_Entry.partition, instance = p_Entry.instance }, path = { 'unlockUserData' },
		value = s_MultiTarget })
	table.insert(p_Entry.copies[1].own, 'unlockUserData')
end

---An entry for a new weapon: a copy of a weapon unlock, its blueprint, weapon data, firing data and primary fire. The
---rest stays shared with the source until GameplayOp:Own copies it. The blueprint keeps its name, because the client
---loads the first person bundle by that name.
---@return table|nil entry, string|nil error
function GameplayEdits:WeaponEntry(p_Args, p_Author)
	local s_Name = type(p_Args.name) == 'string' and p_Args.name:match('^%s*(.-)%s*$') or ''

	if s_Name == '' then
		return nil, 'Give the weapon a name.'
	end

	for _, l_Entry in ipairs(self.m_Duplicates) do
		if l_Entry.parts ~= nil and l_Entry.name:lower() == s_Name:lower() then
			return nil, 'There is already a weapon called ' .. l_Entry.name .. '.'
		end
	end

	local s_Unlock, s_Error = self:FindUnlock(p_Args)

	if s_Unlock == nil then
		return nil, s_Error
	end

	local s_Blueprint = SoldierWeaponBlueprint(s_Unlock.weapon)
	local s_Weapon = SoldierWeaponData(s_Blueprint.object)
	local s_Firing = s_Weapon.weaponFiring

	if s_Firing == nil or WeaponFiringData(s_Firing).primaryFire == nil then
		return nil, s_Unlock.name .. ' doesn\'t fire, so you can\'t make a new weapon from it'
	end

	s_Firing = WeaponFiringData(s_Firing)

	local s_UnlockTarget = EbxEdits.Reference(s_Unlock)
	local s_BlueprintTarget = EbxEdits.Reference(s_Blueprint)
	local s_UnlockGuid = m_NewGuid()
	local s_BlueprintGuid = m_NewGuid()
	local s_Copy = { partition = s_UnlockTarget.partition, instance = s_UnlockGuid }

	local function Part(p_Container)
		return EbxEdits.CopyGuid(s_BlueprintGuid, p_Container.instanceGuid):lower()
	end

	local s_Copies = {
		m_CopyOf(s_UnlockGuid, s_Unlock, { 'weapon', 'name', 'identifier', 'weaponIdentifier' }),
		m_CopyOf(s_BlueprintGuid, s_Blueprint, { 'object' }),
		m_CopyOf(Part(s_Weapon), s_Weapon, { 'weaponFiring', 'soldierWeaponBlueprint', 'damageGiverName' }),
		m_CopyOf(Part(s_Firing), s_Firing, { 'primaryFire' }),
		m_CopyOf(Part(s_Firing.primaryFire), s_Firing.primaryFire, {}),
	}

	for _, l_Copy in ipairs(s_Copies) do
		for _, l_Change in ipairs(self:ChangesOf(l_Copy.source)) do
			if SOURCE_REFERENCES[l_Change.field] then
				return nil, l_Change.label .. ' points at another record. Reset it before duplicating the weapon.'
			end
		end
	end

	-- Server scripts and RCON get this name with a kill and a reload. Gun Master counts a knife kill by it.
	local s_GiverName = s_Weapon.damageGiverName
	local s_Last = s_GiverName:match('[^/]*$'):lower()

	if s_Last ~= 'knife' and s_Last ~= 'melee' then
		s_GiverName = s_Name
	end

	-- The menu and the pickup prompt find a weapon by the hash of its unlock's name, saved choices by WeaponIdentifier.
	local s_AssetName = 'Weapons/' .. s_UnlockGuid .. '/U_' .. s_Name:gsub('[^%w_]', '')

	local s_Entry = {
		partition = s_UnlockTarget.partition,
		instance = s_UnlockGuid,
		source = s_UnlockTarget.instance,
		type = s_Unlock.typeInfo.name,
		name = s_Name,
		label = 'New weapon ' .. s_Name,
		author = p_Author,
		seq = ProjectManager:NextEditSeq(),
		parts = {
			partition = s_BlueprintTarget.partition,
			blueprint = s_BlueprintGuid,
			weapon = s_Copies[3].instance,
			firing = s_Copies[4].instance,
			primaryFire = s_Copies[5].instance,
		},
		records = {
			{ op = 'duplicate', target = s_BlueprintTarget, guid = s_BlueprintGuid, register = true, edits = {
				{ op = 'copy', path = { 'object', 'weaponFiring', 'primaryFire' } },
				{ op = 'set', path = { 'object', 'soldierWeaponBlueprint' }, value = s_BlueprintTarget },
				{ op = 'set', path = { 'object', 'damageGiverName' }, value = s_GiverName },
			} },
			{ op = 'duplicate', target = s_UnlockTarget, guid = s_UnlockGuid, register = true },
			{ op = 'set', target = s_Copy, path = { 'weapon' },
				value = { partition = s_BlueprintTarget.partition, instance = s_BlueprintGuid } },
			{ op = 'set', target = s_Copy, path = { 'name' }, value = s_AssetName },
			{ op = 'set', target = s_Copy, path = { 'identifier' }, value = self.HashString(s_AssetName) },
			{ op = 'set', target = s_Copy, path = { 'weaponIdentifier' }, value = self.HashString(s_UnlockGuid) },
		},
		copies = s_Copies,
	}

	m_AddLauncherUnlocks(s_Entry, s_Unlock)

	return s_Entry
end

-- Adds the instances that a value leads to.
local function m_AddReferences(p_Value, p_Instances)
	if type(p_Value) ~= 'table' then
		return
	end

	if p_Value.instance ~= nil then
		p_Instances[tostring(p_Value.instance):lower()] = true
	end

	for _, l_Value in pairs(p_Value) do
		m_AddReferences(l_Value, p_Instances)
	end
end

---An entry for a new vehicle: a copy of the blueprint with every record of its partition. Records of other partitions stay
---shared with the source until GameplayOp:Own copies them.
---@return table|nil entry, string|nil error
function GameplayEdits:VehicleEntry(p_Vehicle, p_Name, p_Author)
	local s_Name = type(p_Name) == 'string' and p_Name:match('^%s*(.-)%s*$') or ''

	if s_Name == '' then
		return nil, 'Give the vehicle a name.'
	end

	for _, l_Entry in ipairs(self.m_Duplicates) do
		if l_Entry.type == 'VehicleBlueprint' and l_Entry.name:lower() == s_Name:lower() then
			return nil, 'There is already a vehicle called ' .. l_Entry.name .. '.'
		end
	end

	local s_Source, s_Error = VehicleRecords:Blueprint(p_Vehicle)

	if s_Source == nil then
		return nil, s_Error
	end

	local s_Target = EbxEdits.Reference(s_Source)
	local s_Guid = m_NewGuid()
	local s_Members = EbxEdits.Members(s_Source)
	local s_IsMember = {}
	local s_Copies = { m_CopyOf(s_Guid, s_Source, { 'name' }) }

	for _, l_Member in ipairs(s_Members) do
		s_IsMember[tostring(l_Member.instanceGuid)] = true
		-- The object is the second copy, as in CopyEntry.
		table.insert(s_Copies, l_Member.instanceGuid == s_Source.object.instanceGuid and 2 or #s_Copies + 1,
			m_CopyOf(EbxEdits.CopyGuid(s_Guid, l_Member.instanceGuid):lower(), l_Member, {}))
	end

	-- What the project gave the fields of the source that lead to its records. Some of these are parts that the author
	-- added, and the copies of a level are made before its changes.
	local s_With = {}
	local s_Memo = {}

	-- The fields that lead to other records of the vehicle lead to their copies.
	for _, l_Copy in ipairs(s_Copies) do
		local s_IsOwn = Set(l_Copy.own)

		EbxEdits.References(m_Find(l_Copy.sourcePartition, l_Copy.source), function(p_Path, p_Container)
			if s_IsMember[tostring(p_Container.instanceGuid)] and not s_IsOwn[p_Path[1]] then
				s_IsOwn[p_Path[1]] = true
				table.insert(l_Copy.own, p_Path[1])
			end
		end)

		for _, l_Change in ipairs(self:EffectiveChanges(l_Copy.source, s_Memo)) do
			local s_Path = m_ParseField(l_Change.field)

			-- The copy has its own wires, so the records that they lead to go on receiving them when the source loses its wires.
			if (s_Path[1] == 'isEventConnectionTarget' or s_Path[1] == 'isPropertyConnectionTarget') and not s_IsOwn[s_Path[1]] then
				s_IsOwn[s_Path[1]] = true
				table.insert(l_Copy.own, s_Path[1])
			end

			if s_IsOwn[s_Path[1]] and l_Change.conflict == nil and not l_Change.draft and not l_Change.missing then
				table.insert(s_With, { op = 'set', target = { partition = l_Copy.sourcePartition, instance = l_Copy.source },
					path = s_Path, value = AssetFactory.DeepCopyTable(l_Change.value) })
			end
		end
	end

	local s_IsNeeded = {}

	for _, l_Record in ipairs(s_With) do
		m_AddReferences(l_Record, s_IsNeeded)
	end

	-- A level can make the records that these values lead to after this copy. A newer one can be a copy of an older one.
	for i = #self.m_Duplicates, 1, -1 do
		if s_IsNeeded[self.m_Duplicates[i].instance] then
			local s_Record = self.m_Duplicates[i].records[1]
			table.insert(s_With, 1, AssetFactory.DeepCopyTable(s_Record))
			m_AddReferences(s_Record.target, s_IsNeeded)
		end
	end

	return {
		partition = s_Target.partition,
		instance = s_Guid,
		source = s_Target.instance,
		type = 'VehicleBlueprint',
		name = s_Name,
		label = 'New vehicle ' .. s_Name,
		vehicle = { partition = s_Target.partition, instance = s_Guid },
		author = p_Author,
		seq = ProjectManager:NextEditSeq(),
		records = { { op = 'duplicate', target = s_Target, guid = s_Guid, register = true, with = s_With, edits = {
			{ op = 'copy', path = {}, follow = 'partition' },
			{ op = 'set', path = { 'name' }, value = 'Vehicles/' .. s_Guid .. '/' .. s_Name:gsub('[^%w_]', '') },
			-- The kill feed finds its name and picture by this number (ProjectLevel.SetWeaponMenu).
			{ op = 'set', path = { 'object', 'hudData', 'vehicleItemHash' }, value = tonumber(s_Guid:sub(1, 8), 16) },
		} } },
		copies = s_Copies,
	}
end

---@return any value a copy of what NoteStep saved
function GameplayEdits:NoteValue(p_Weapon, p_Key)
	local s_Note = self.m_Changes[m_FieldKey(p_Weapon.partition, p_Weapon.instance, '@' .. p_Key)]

	return s_Note ~= nil and AssetFactory.DeepCopyTable(s_Note.value) or nil
end

---The note of a record, or of the closest record that it was copied from.
---@return any|nil value as NoteValue, table|nil holder the record that has it
function GameplayEdits:InheritedNote(p_Record, p_Key)
	local s_Record = p_Record

	while s_Record ~= nil do
		local s_Value = self:NoteValue(s_Record, p_Key)

		if s_Value ~= nil then
			return s_Value, s_Record
		end

		s_Record = VehicleParts:SourceOf(s_Record)
	end
end

---The note '@impacts' of a projectile, or that of the record it follows.
---@param p_Projectile table { partition, instance }
function GameplayEdits:ImpactsOf(p_Projectile)
	local s_Projectile = p_Projectile

	while s_Projectile ~= nil do
		local s_Impacts = self:NoteValue(s_Projectile, 'impacts')
		local s_Copy = self.m_Copies[s_Projectile.instance]

		if s_Impacts ~= nil or s_Copy == nil or s_Copy.source == nil or s_Copy.own[ALL_FIELDS] then
			return s_Impacts
		end

		s_Projectile = { partition = s_Copy.sourcePartition, instance = s_Copy.source }
	end
end

---A step that saves a value with a weapon, or removes it when p_Value is nil.
function GameplayEdits:NoteStep(p_Weapon, p_Key, p_Value, p_Args, p_Author)
	local s_Field = '@' .. p_Key
	local s_Id = m_FieldKey(p_Weapon.partition, p_Weapon.instance, s_Field)
	local s_New = nil

	if p_Value ~= nil then
		s_New = { id = s_Id, kind = p_Args.kind, path = p_Args.path, partition = tostring(p_Weapon.partition):lower(),
			instance = tostring(p_Weapon.instance):lower(), field = s_Field, scope = 'note', value = p_Value, author = p_Author,
			seq = ProjectManager:NextEditSeq() }
		s_New.label = m_Label(s_New)
	end

	return { id = s_Id, before = self.m_Changes[s_Id], after = s_New }
end

-- ---------------------------------------------------------------------------------------------
-- Equip

---@return SoldierWeaponUnlockAsset|nil unlock, string|nil error
function GameplayEdits:FindUnlock(p_Args)
	local s_Unlock = m_Find(p_Args.partition, p_Args.instance)

	if s_Unlock == nil or not s_Unlock:Is('SoldierWeaponUnlockAsset') then
		return nil, 'instance ' .. tostring(p_Args.instance) .. ' isn\'t a loaded weapon unlock'
	end

	s_Unlock = SoldierWeaponUnlockAsset(s_Unlock)

	if s_Unlock.weapon == nil or s_Unlock.weapon.isLazyLoaded then
		return nil, 'the weapon of ' .. s_Unlock.name .. ' isn\'t loaded in this level'
	end

	return s_Unlock
end

---The unlock and the attachment unlocks of a weapon that every client can receive.
---@param p_Args table partition and instance of the unlock, attachments (list of { partition, instance }) or nil
---@return SoldierWeaponUnlockAsset|nil unlock, UnlockAssetBase[]|string attachments, or why not
function GameplayEdits:FindWeapon(p_Args)
	local s_Unlock, s_Error = self:FindUnlock(p_Args)

	if s_Unlock == nil then
		return nil, s_Error
	end

	local s_Attachments = {}

	for _, l_Attachment in ipairs(p_Args.attachments or {}) do
		local s_Attachment = m_Find(l_Attachment.partition, l_Attachment.instance)

		if s_Attachment == nil or not s_Attachment:Is('UnlockAssetBase') then
			return nil, 'instance ' .. tostring(l_Attachment.instance) .. ' isn\'t a loaded attachment'
		end

		table.insert(s_Attachments, EbxEdits.Typed(s_Attachment))
	end

	local s_Refusal = RegisteredCopies:Refusal()

	if s_Refusal ~= nil then
		return nil, s_Refusal
	end

	return s_Unlock, s_Attachments
end

---Give the player's soldier a weapon, by its unlock.
---@return table|nil result, string|nil error
function GameplayEdits:Equip(p_Args, p_Player)
	local s_Unlock, s_Attachments = self:FindWeapon(p_Args)

	if s_Unlock == nil then
		return nil, s_Attachments
	end

	if p_Player.soldier == nil then
		return nil, 'Spawn a soldier first.'
	end

	p_Player.soldier.weaponsComponent:EquipWeapon(p_Args.slot or WeaponSlot.WeaponSlot_0, s_Unlock, s_Attachments)

	return {}
end

-- ---------------------------------------------------------------------------------------------
-- Steps

-- Records that need network ids go through RegisteredCopies.
local function m_IsRegistered(p_Entry)
	return p_Entry.records[1].register == true
end

---Makes the records of an entry, without the changes that its copies follow.
---@return boolean ok, string|nil error
function GameplayEdits:MakeCopies(p_Entry)
	if m_IsRegistered(p_Entry) then
		return RegisteredCopies:Make((m_SplitRecords(p_Entry)))
	end

	local s_Copy, s_Error = EbxEdits.Duplicate(p_Entry.records[1])

	if s_Copy == nil then
		return false, s_Error
	end

	table.insert(self.m_Pending, p_Entry.records[1])

	return true
end

function GameplayEdits:TrackCopies(p_Entry)
	table.insert(self.m_Duplicates, p_Entry)
	self.m_HasVehicleChanges = self.m_HasVehicleChanges or p_Entry.vehicle ~= nil

	for _, l_Copy in ipairs(p_Entry.copies) do
		self.m_Copies[l_Copy.instance] = { entry = p_Entry, source = l_Copy.source, sourcePartition = l_Copy.sourcePartition,
			own = Set(l_Copy.own) }
	end
end

function GameplayEdits:AddDuplicate(p_Entry)
	local s_Ok, s_Error = self:MakeCopies(p_Entry)

	if not s_Ok then
		return false, s_Error
	end

	self:TrackCopies(p_Entry)
	self:FollowSources(p_Entry)
	self:WriteKept(p_Entry)

	return true
end

---A redo in another level copies the source with the changes that it got after the copy. Takes these out of the copy.
---@param p_Copy table one of the copies of an entry
function GameplayEdits:DropLaterChanges(p_Copy)
	local s_Kept = self:KeptValues(p_Copy.instance)

	for _, l_Change in ipairs(self:EffectiveChanges(p_Copy.source, {})) do
		local s_IsLive = l_Change.conflict == nil and not l_Change.missing and not l_Change.draft

		if s_IsLive and l_Change.stock ~= nil and not m_IsChanged(s_Kept, l_Change.field, l_Change.array) then
			self:WriteLive({ partition = p_Copy.sourcePartition, instance = p_Copy.instance }, l_Change.field, l_Change.stock)
		end
	end
end

---Writes the values that the copies of an entry keep. One that has a change now can be of a sound that the project does not
---have any more.
function GameplayEdits:WriteKept(p_Entry)
	for _, l_Copy in ipairs(p_Entry.copies) do
		for _, l_Kept in ipairs(self:KeptWithoutChange(l_Copy.instance)) do
			local s_Ok, s_Error = self:WriteLive(l_Kept, l_Kept.field, l_Kept.value)

			if s_Ok then
				self:Propagate(l_Kept.instance, l_Kept.field)
			else
				m_Logger:Error(p_Entry.label .. ' could not keep ' .. l_Kept.field .. ': ' .. tostring(s_Error))
			end
		end
	end
end

---Writes the changes that the new copies of an entry follow.
function GameplayEdits:FollowSources(p_Entry)
	-- A client that joins later makes the copy from the shipped source, and an undone copy missed the edits since.
	local s_Memo = {}

	for _, l_Copy in ipairs(p_Entry.copies) do
		local s_Undone = self.m_Undone[l_Copy.instance]
		local s_Fields = s_Undone ~= nil and s_Undone.fields or {}
		self.m_Undone[l_Copy.instance] = nil

		for _, l_Change in ipairs(l_Copy.source ~= nil and self:EffectiveChanges(l_Copy.source, s_Memo) or {}) do
			s_Fields[l_Change.field] = true
		end

		for l_Field in pairs(s_Fields) do
			if not m_HasOwnField(self.m_Copies[l_Copy.instance], l_Field) then
				self:Inherit(l_Copy.instance, l_Field)
			end
		end

		if l_Copy.source ~= nil and self.KeepsValues(l_Copy) then
			self:DropLaterChanges(l_Copy)
		end
	end
end

function GameplayEdits:RemoveDuplicate(p_Record)
	for i, l_Record in ipairs(self.m_Duplicates) do
		if l_Record.instance == p_Record.instance then
			-- The copy stays in memory unreferenced: removing an instance from a partition is not safe.
			table.remove(self.m_Duplicates, i)
			self.m_HasVehicleChanges = self.m_HasVehicleChanges or l_Record.vehicle ~= nil

			for _, l_Copy in ipairs(l_Record.copies) do
				self.m_Undone[l_Copy.instance] = { source = l_Copy.source, fields = {},
					isItem = l_Record.name ~= nil and l_Copy.instance == l_Record.instance }
				self.m_Copies[l_Copy.instance] = nil
			end

			return
		end
	end
end

---True when a value is or contains a reference to one of p_Guids (set).
local function m_PointsAt(p_Value, p_Guids)
	if type(p_Value) ~= 'table' then
		return false
	end

	if p_Value.instance ~= nil then
		return p_Guids[p_Value.instance] == true
	end

	for _, l_Value in pairs(p_Value) do
		if m_PointsAt(l_Value, p_Guids) then
			return true
		end
	end

	return false
end

---Why a step cannot be run, or nil. `p_Expected` names the state the field must be in now: 'after'
---for undo, 'before' for redo. Fields of the same op (`p_OwnIds`) may use the op's own copy.
function GameplayEdits:StepConflict(p_Step, p_Expected, p_OwnIds)
	if p_Step.duplicate ~= nil then
		local s_Guids = {}

		for _, l_Copy in ipairs(p_Step.duplicate.copies) do
			s_Guids[l_Copy.instance] = true
		end

		for _, l_Copy in pairs(EffectEdits:Copies(p_Step.duplicate)) do
			s_Guids[l_Copy.instance] = true
		end

		for l_Id, l_Change in pairs(self.m_Changes) do
			if not p_OwnIds[l_Id] and (s_Guids[l_Change.instance] or m_PointsAt(l_Change.value, s_Guids)) then
				return l_Change.label .. ' uses the copy'
			end
		end

		for _, l_Entry in ipairs(self.m_Duplicates) do
			for _, l_Copy in ipairs(l_Entry.copies) do
				if s_Guids[l_Copy.source] and not p_OwnIds[l_Entry.instance] then
					return l_Entry.label .. ' is a copy of it'
				end
			end

			if not p_OwnIds[l_Entry.instance] and m_PointsAt(l_Entry.records, s_Guids) then
				return l_Entry.label .. ' uses the copy'
			end
		end

		return nil
	end

	local s_Current = self.m_Changes[p_Step.id]
	local s_Expected = p_Step[p_Expected]
	local s_State = p_Step.before or p_Step.after

	if s_State ~= nil and s_State.scope ~= 'note' then
		-- One op never leaves changes of a whole value and of its part side by side.
		for _, l_Change in ipairs(self:ChangesOf(s_State.instance)) do
			if not p_OwnIds[l_Change.id] and m_Relation(l_Change.field, s_State.field) ~= nil then
				return l_Change.label .. ' was changed later by ' .. tostring(l_Change.author)
			end
		end

		local s_List = s_Expected == nil and self:InheritedArray(s_State.instance, s_State.field) or nil

		if s_List ~= nil then
			return s_State.label .. ': the record now follows ' .. s_List .. ' of its source'
		end
	end

	if s_Current == nil and s_Expected == nil then
		return nil
	end

	if s_Current ~= nil and s_Expected ~= nil and m_Equal(s_Current.value, s_Expected.value) then
		return nil
	end

	local s_Who = s_Current ~= nil and s_Current.author or 'someone'
	local s_What = (s_Current or s_Expected).label

	return s_What .. ' was changed later by ' .. tostring(s_Who)
end

function GameplayEdits:OpConflict(p_Steps, p_Expected)
	local s_OwnIds = {}

	for _, l_Step in ipairs(p_Steps) do
		s_OwnIds[l_Step.id or l_Step.duplicate.instance] = true
	end

	for _, l_Step in ipairs(p_Steps) do
		local s_Conflict = self:StepConflict(l_Step, p_Expected, s_OwnIds)

		if s_Conflict ~= nil then
			return s_Conflict
		end
	end

	return nil
end

---Bring every step to its `p_Side` ('after' to do, 'before' to undo). Stops at the first failure and
---puts the steps already done back.
---@return boolean ok, string|nil error
function GameplayEdits:Run(p_Steps, p_Side)
	local s_Steps = {}

	for i = 1, #p_Steps do
		s_Steps[i] = p_Steps[p_Side == 'after' and i or #p_Steps - i + 1]
	end

	local s_Done = {}

	for _, l_Step in ipairs(s_Steps) do
		local s_Ok, s_Error = true, nil

		if l_Step.duplicate ~= nil then
			if p_Side == 'after' then
				s_Ok, s_Error = self:AddDuplicate(l_Step.duplicate)
			else
				self:RemoveDuplicate(l_Step.duplicate)
			end
		else
			s_Ok, s_Error = self:SetState(l_Step.id, m_Copy(l_Step[p_Side]))
		end

		if not s_Ok then
			local s_Back = p_Side == 'after' and 'before' or 'after'

			for i = #s_Done, 1, -1 do
				local s_Step = s_Done[i]

				if s_Step.duplicate ~= nil then
					if s_Back == 'before' then self:RemoveDuplicate(s_Step.duplicate) end
				else
					self:SetState(s_Step.id, m_Copy(s_Step[s_Back]))
				end
			end

			return false, s_Error
		end

		table.insert(s_Done, l_Step)
	end

	return true
end

local function m_IsStateOf(p_Id, p_State)
	return p_State == nil or m_FieldKey(p_State.partition, p_State.instance, p_State.field) == p_Id
end

---Run the steps of an op the WebUI History holds again: to `after` for redo, to `before` with p_Undo.
---@return string|nil error
function GameplayEdits:Set(p_Steps, p_Undo)
	if type(p_Steps) ~= 'table' then
		return 'no steps'
	end

	-- The states come back from a client: each must be the state of its own field.
	for _, l_Step in ipairs(p_Steps) do
		if l_Step.duplicate == nil and not (m_IsStateOf(l_Step.id, l_Step.before) and m_IsStateOf(l_Step.id, l_Step.after)) then
			return 'a step doesn\'t match its field'
		end
	end

	local s_Conflict = self:OpConflict(p_Steps, p_Undo and 'after' or 'before')

	if s_Conflict ~= nil then
		return s_Conflict
	end

	local s_Ok, s_Error = self:Run(p_Steps, p_Undo and 'before' or 'after')

	return not s_Ok and s_Error or nil
end

function GameplayEdits:Read(p_Targets)
	local s_Values = {}

	for _, l_Target in ipairs(p_Targets or {}) do
		local s_Id = m_FieldKey(l_Target.partition, l_Target.instance, l_Target.field)
		local s_Change = self.m_Changes[s_Id]
		local s_Entry = { id = s_Id, live = s_Change ~= nil and s_Change.live or nil }
		local s_Container = m_Find(l_Target.partition, l_Target.instance)
		local s_Path, s_Error = m_ParseField(l_Target.field)
		local s_Resolved = nil

		if s_Container == nil then
			s_Error = 'instance ' .. tostring(l_Target.instance) .. ' isn\'t loaded'
		elseif s_Path ~= nil then
			s_Resolved, s_Error = EbxEdits.Resolve(s_Container, s_Path)
		end

		if s_Resolved ~= nil then
			s_Entry.value, s_Entry.error = m_Encode(s_Resolved, s_Resolved.value)
			s_Entry.type = s_Resolved.axis ~= nil and 'Float32' or s_Resolved.typeInfo.name
			s_Entry.stock = s_Change ~= nil and s_Change.stock or s_Entry.value
		else
			s_Entry.error = s_Error
		end

		table.insert(s_Values, s_Entry)
	end

	return { values = s_Values }
end

function GameplayEdits:Changes()
	local s_Changes = {}
	local s_IsChanged = {}

	for _, l_Id in ipairs(self.m_Order) do
		local s_Change = self.m_Changes[l_Id]
		table.insert(s_Changes, s_Change)
		s_IsChanged[s_Change.instance] = true
	end

	local function HasChangedSource(p_Copy)
		while p_Copy ~= nil and p_Copy.source ~= nil do
			if s_IsChanged[p_Copy.source] then
				return true
			end

			p_Copy = self.m_Copies[p_Copy.source]
		end

		return false
	end

	local s_Sources = {}

	for l_Instance, l_Copy in pairs(self.m_Copies) do
		-- A vehicle has hundreds of records. The editor needs the source of those that can follow a change.
		if l_Copy.source ~= nil and not l_Copy.own[ALL_FIELDS] and
			(l_Copy.entry.type ~= 'VehicleBlueprint' or HasChangedSource(l_Copy)) then
			s_Sources[l_Instance] = { partition = l_Copy.sourcePartition, instance = l_Copy.source }
		end
	end

	-- The new weapons and vehicles whose creation was undone.
	local s_Removed = {}

	for l_Instance, l_Copy in pairs(self.m_Undone) do
		if l_Copy.isItem then
			table.insert(s_Removed, l_Instance)
		end
	end

	return { changes = s_Changes, sources = s_Sources, removed = s_Removed, missingFiles = StagedBundles:MissingProblem() }
end

function GameplayEdits:PushChanges()
	local s_Payload = self:Changes()
	s_Payload.event = 'changes'
	GameplayCatalog:Push(nil, s_Payload)

	local s_Records = self:CopiesAndNotes()
	WeaponLoadouts:SendMenu(s_Records)
	WeaponEffects:SendImpacts(s_Records)
	SeatPoses:Send(s_Records)
	WeaponSounds:SendMarks(s_Records)
end

-- ---------------------------------------------------------------------------------------------
-- Network

-- The ops that change no gameplay data.
local READ_OPS = { changes = true, read = true, equip = true }

---Adds an op for the WebUI (Gameplay.ts request). It is one undo step.
---@param p_Handler fun(p_Op: GameplayOp, p_Args: table, p_Player: Player): table|nil, string|nil result, error
---@param p_IsRead boolean|nil the op changes nothing that a build has, so it also runs during a Test Build
function GameplayEdits:AddOp(p_Name, p_Handler, p_IsRead)
	self.m_Ops[p_Name] = p_Handler
	READ_OPS[p_Name] = p_IsRead
end

function GameplayEdits:RegisterOps()
	self.m_Ops = {}

	self:AddOp('assetCopy', function(_, p_Args, p_Player) return GameplayAsset.Copy(p_Args, p_Player) end)

	-- One field, or several in edits. With scope 'weapon' only p_Args.weapon gets the value, with scope 'vehicle' only
	-- p_Args.vehicle.
	self:AddOp('edit', function(p_Op, p_Args)
		local s_Change = nil

		for _, l_Edit in ipairs(p_Args.edits or { p_Args }) do
			local s_Target, s_Error = l_Edit, nil

			if p_Args.scope == 'weapon' or p_Args.scope == 'vehicle' then
				local s_Item = p_Args[p_Args.scope]

				if s_Item == nil then
					return nil, 'this ' .. p_Args.scope .. ' can\'t be edited by itself: this level doesn\'t have it'
				end

				s_Target, s_Error = p_Op:Own(s_Item, l_Edit)

				if s_Target == nil then
					return nil, s_Error
				end
			end

			s_Change, s_Error = p_Op:Set(s_Target, l_Edit.field, l_Edit.value)

			if s_Change == nil then
				return nil, s_Error
			end
		end

		return { change = s_Change ~= nil and s_Change.id ~= nil and s_Change or nil, copied = p_Op.m_Copied }
	end)

	self:AddOp('reset', function(p_Op, p_Args)
		-- One change of a round takes the other one with it.
		local s_IsDone = {}

		for _, l_Change in ipairs(p_Args.changes or { p_Args.change }) do
			if s_IsDone[l_Change] then
				goto continue
			end

			local s_Steps, s_Error = self:Reset(l_Change)

			if s_Steps == nil then
				return nil, s_Error
			end

			for _, l_Step in ipairs(s_Steps) do
				s_IsDone[l_Step.id] = true
			end

			local s_Ok, s_RunError = p_Op:Run(s_Steps)

			if s_Ok and s_Steps[1].before.array then
				s_Ok, s_RunError = self:UseOwnCopies(p_Op, s_Steps[1].before)
			end

			if not s_Ok then
				return nil, s_RunError
			end

			::continue::
		end

		return true
	end)

	-- With assign, a reference field that is pointed at the copy.
	self:AddOp('duplicate', function(p_Op, p_Args)
		local s_Copy, s_Error = p_Op:Copy(p_Args)

		if s_Copy ~= nil and p_Args.assign ~= nil then
			p_Args.scope = 'private'

			local s_Change, s_AssignError = p_Op:Set(p_Args.assign, p_Args.assign.field, { partition = s_Copy.partition,
				instance = s_Copy.instance })

			return s_Change and { change = s_Change, instance = s_Copy.instance }, s_AssignError
		end

		return s_Copy, s_Error
	end)

	self:AddOp('createWeapon', function(p_Op, p_Args)
		local s_Weapon, s_Error = p_Op:Add(self:WeaponEntry(p_Args, p_Op.m_Author))

		if s_Weapon == nil then
			return nil, s_Error
		end

		local s_Parts = self:EntryOf(s_Weapon.instance).parts
		local s_Blueprint = m_Find(s_Parts.partition, s_Parts.blueprint)
		local s_Row = GameplayCatalog:_Row('weapon', s_Blueprint)

		-- The changes belong to the document of the new weapon. The modifiers of a launcher belong to its copied unlock.
		local s_Linked, s_LinkError = self:UseOwnCopies(p_Op, { kind = s_Row.kind, path = s_Row.path, scope = 'weapon',
			partition = s_Parts.partition, instance = s_Parts.weapon, field = 'WeaponModifierData' })

		if not s_Linked then
			return nil, s_LinkError
		end

		local s_SharedUnlock = GameplayCatalog:_Row('weapon', self:FindUnlock(p_Args).weapon).sharedUnlock
		local s_Copied, s_CopyError = WeaponAttachments:CopyNotes(p_Op, s_Weapon, s_SharedUnlock)

		if not s_Copied then
			return nil, s_CopyError
		end

		local s_Own = {}

		for _, l_Entry in ipairs(self.m_Duplicates) do
			if l_Entry.owner == s_Weapon.instance and l_Entry.source ~= nil then
				s_Own[l_Entry.source] = { partition = l_Entry.partition, instance = l_Entry.instance }
			end
		end

		-- The text and picture of the menu, the hidden parts of the model, the motions that follow another one and what came
		-- from Blender are in no record. The new weapon has a name.
		for _, l_Key in ipairs({ 'menu', 'parts', 'motionLinks', 'received' }) do
			local s_Note = self.MapReferences(p_Op:Get(s_SharedUnlock, '@' .. l_Key) or {}, s_Own)
			s_Note.name = nil

			if next(s_Note) ~= nil then
				local s_Noted, s_NoteError = p_Op:Note(s_Weapon, l_Key, s_Note)

				if not s_Noted then
					return nil, s_NoteError
				end
			end
		end

		return { instance = s_Weapon.instance, row = s_Row }
	end)
end

---An error without Lua's file, line and stack trace.
local function m_FirstLine(p_Error)
	return (tostring(p_Error):match('^[^\n]*'):gsub('^%[string "[^"]*"%]:%d+: ', ''))
end

---Run one request of a player.
---@return table|nil result, string|nil error
function GameplayEdits:Request(p_Player, p_Args)
	if p_Player == nil or not ServerTransactionManager:IsPlayerReady(p_Player) then
		return nil, 'Wait until the editor has loaded.'
	end

	if not READ_OPS[p_Args.op] and BuildTest:IsActive() then
		return nil, BuildTest.RUNNING_ERROR
	end

	if p_Args.op == 'equip' then
		return self:Equip(p_Args, p_Player)
	elseif p_Args.op == 'changes' then
		return self:Changes()
	elseif p_Args.op == 'read' then
		return self:Read(p_Args.targets)
	elseif p_Args.op == 'set' then
		local s_Error = self:Set(p_Args.steps, p_Args.undo == true)

		if s_Error == nil then
			s_Error = self:VehicleProblem()

			if s_Error ~= nil then
				self:Run(p_Args.steps, p_Args.undo and 'after' or 'before')
				self:HoldVehicles()
			end
		end

		self:Flush()

		return s_Error == nil and {} or nil, s_Error
	end

	local s_Handler = self.m_Ops[p_Args.op]

	if s_Handler == nil then
		return nil, "unknown gameplay op '" .. tostring(p_Args.op) .. "'"
	end

	local s_Op = GameplayOp(p_Player.name, p_Args)
	-- One pause of the collector for all walks of the op, because every restart runs a collection step of 10 to 30 ms.
	local s_Ok, s_Result, s_Error = pcall(WithLuaCollectorPaused, function() return s_Handler(s_Op, p_Args, p_Player) end)

	if not s_Ok then
		m_Logger:Error(tostring(p_Args.op) .. ' failed: ' .. tostring(s_Result))
		s_Result, s_Error = nil, tostring(s_Result)
	end

	local s_Problem = s_Result and self:VehicleProblem() or nil

	if not s_Result or s_Problem ~= nil then
		s_Op:Revert()
		self:HoldVehicles()
		self:Flush()

		return nil, m_FirstLine(s_Problem or s_Error or 'The server couldn\'t do this.')
	end

	self:Flush()

	local s_Reply = type(s_Result) == 'table' and m_Copy(s_Result) or {}
	s_Reply.steps = s_Op.m_Steps

	return s_Reply
end

function GameplayEdits:OnRequest(p_Player, p_Json)
	local s_Args = json.decode(p_Json or '{}') or {}

	if s_Args.op == 'levelConnections' or s_Args.op == 'editLevelConnection' or s_Args.op == 'setLevelConnection' then
		LevelConnections:OnRequest(p_Player, s_Args)
		return
	end

	-- A change for one weapon asks which other weapons use the record. Later changes stay behind it.
	if READ_OPS[s_Args.op] or (#self.m_Waiting == 0 and s_Args.weapon == nil) then
		self:Serve(p_Player, s_Args)
		return
	end

	local s_Name = p_Player.name

	self:WhenReady(function()
		local s_Player = PlayerManager:GetPlayerByName(s_Name)

		if s_Player ~= nil then
			self:Serve(s_Player, s_Args)
		end
	end)
end

---Calls p_Call when Request can run an op for one weapon without a long stop of the server, in most cases at once. A
---call that still waits when the level goes away is dropped.
---@param p_Call fun()
function GameplayEdits:WhenReady(p_Call)
	if #self.m_Waiting == 0 and GameplayRecords:IsReady() then
		p_Call()
	else
		table.insert(self.m_Waiting, p_Call)
	end
end

function GameplayEdits:OnEngineUpdate()
	while #self.m_Waiting > 0 and GameplayRecords:IsReady() do
		table.remove(self.m_Waiting, 1)()
	end
end

---Runs a request, answers it and sends the changes to every editor.
function GameplayEdits:Serve(p_Player, p_Args)
	local s_Result, s_Error = self:Request(p_Player, p_Args)

	if s_Error ~= nil then
		m_Logger:Warning(tostring(p_Args.op) .. ' refused: ' .. tostring(s_Error))
		GameplayCatalog:Reply(p_Player, p_Args.id, { error = s_Error })
		return
	end

	if not READ_OPS[p_Args.op] then
		BuildTest:Changed()
		-- Before the answer: the editor shows the values of a waiting edit until then.
		self:PushChanges()
	end

	GameplayCatalog:Reply(p_Player, p_Args.id, s_Result)
end

---Tells the editors which copies this level does not have.
function GameplayEdits:PushCopyErrors(p_Player)
	if #self.m_CopyErrors > 0 then
		GameplayCatalog:Push(p_Player, { event = 'copyErrors', errors = self.m_CopyErrors })
	end
end

---The records that bring a client from the shipped data to the state of the project, copies first.
---@param p_OfVehicles boolean those of the vehicles, or all others
function GameplayEdits:LiveRecords(p_OfVehicles)
	local s_Records = {}

	local function IsWanted(p_Instance)
		local s_Entry = self:EntryOf(p_Instance)

		return (s_Entry ~= nil and s_Entry.vehicle ~= nil) == p_OfVehicles
	end

	for _, l_Entry in ipairs(self.m_Duplicates) do
		if not m_IsRegistered(l_Entry) and IsWanted(l_Entry.instance) then
			table.insert(s_Records, l_Entry.records[1])
		end
	end

	for _, l_Kept in ipairs(self:AllKeptValues()) do
		if IsWanted(l_Kept.instance) then
			table.insert(s_Records, m_FieldRecord(l_Kept, l_Kept.field, l_Kept.value))
		end
	end

	for _, l_Inherited in ipairs(self:InheritedChanges()) do
		local s_IsLive = l_Inherited.change.conflict == nil and not l_Inherited.change.missing and not l_Inherited.change.draft

		if s_IsLive and IsWanted(l_Inherited.target.instance) then
			table.insert(s_Records, m_FieldRecord(l_Inherited.target, l_Inherited.change.field, l_Inherited.value))
		end
	end

	for _, l_Id in ipairs(self.m_Order) do
		local s_Change = self.m_Changes[l_Id]
		-- Only the server has a note.
		local s_IsLive = s_Change.scope ~= 'note' and not s_Change.draft and
			not s_Change.missing and s_Change.conflict == nil

		if s_IsLive and (s_Change.kind == 'vehicle') == p_OfVehicles then
			table.insert(s_Records, m_SetRecord(s_Change, s_Change.value))
		end
	end

	return s_Records
end

---A client finished loading the level: give it every live edit, copies first. It has those of the vehicles already
---(RegisteredCopies:SetValues), but not the exchange that came while it was loading or that its old scripts got.
function GameplayEdits:OnSync(p_Player)
	local s_Cleared = false

	-- Edits broadcast while this client was still loading failed there. This sync covers them.
	for _, l_Change in pairs(self.m_Changes) do
		if l_Change.clientErrorPlayer == p_Player.name then
			l_Change.clientError = nil
			l_Change.clientErrorPlayer = nil
			m_RefreshState(l_Change)
			s_Cleared = true
		end
	end

	self:Broadcast(self:LiveRecords(false), p_Player, VehicleRecords:OpenExchange())
	self:PushCopyErrors(p_Player)

	if s_Cleared then
		self:PushChanges()
	end
end

function GameplayEdits:OnClientResult(p_Player, p_Json)
	for _, l_Error in ipairs(json.decode(p_Json or '[]') or {}) do
		local s_Change = l_Error.id ~= nil and self.m_Changes[l_Error.id] or nil

		m_Logger:Warning(tostring(p_Player.name) .. ' could not apply ' .. tostring(l_Error.id) .. ': ' .. tostring(l_Error.error))

		if s_Change ~= nil then
			s_Change.clientError = 'Not applied for ' .. tostring(p_Player.name) .. ': ' .. tostring(l_Error.error)
			s_Change.clientErrorPlayer = p_Player.name
			m_RefreshState(s_Change)
		end
	end

	self:PushChanges()
end

-- ---------------------------------------------------------------------------------------------
-- Level and project lifecycle

---Check a change against the loaded data and write it if the loaded value is still its stock.
---@return boolean ok, string|nil problem
function GameplayEdits:Reconcile(p_Change)
	p_Change.missing = nil
	p_Change.conflict = nil
	p_Change.loaded = nil
	p_Change.held = nil
	p_Change.clientError = nil
	p_Change.clientErrorPlayer = nil

	if p_Change.scope == 'note' then
		return true
	end

	local s_Resolved, s_Error = self:ResolveTarget(p_Change.partitionGuid or p_Change.partition, p_Change.instance, p_Change.field)

	if s_Resolved == nil then
		p_Change.missing = true
		m_RefreshState(p_Change)
		return false, p_Change.label .. ': ' .. tostring(s_Error)
	end

	local s_Current = m_Encode(s_Resolved.target, s_Resolved.target.value)

	if p_Change.stock == nil then
		p_Change.stock = s_Current
	end

	local s_Problem = nil
	local s_IsCopy = self.m_Copies[p_Change.instance] ~= nil

	if s_IsCopy then
		self:RefreshStock(p_Change)
	end

	if m_Equal(s_Current, p_Change.value) then
		-- In place already, for example after a round restart that kept the partitions. A client that joins later needs it.
		self.m_HasVehicleChanges = self.m_HasVehicleChanges or p_Change.kind == 'vehicle' and not p_Change.draft
	elseif s_IsCopy or m_Equal(s_Current, p_Change.stock) then
		-- The project made a copy, so no other data can have changed it.
		if not p_Change.draft then
			local s_Ok, s_WriteError = self:WriteLive(p_Change, p_Change.field, p_Change.value, p_Change.id)

			if not s_Ok then
				p_Change.conflict = 'Couldn\'t apply: ' .. tostring(s_WriteError)
				s_Problem = p_Change.label .. ': ' .. tostring(s_WriteError)
			end
		end
	else
		p_Change.conflict = 'Changed since save: loaded ' .. m_Describe(s_Current) .. ', saved stock ' ..
			m_Describe(p_Change.stock) .. '. Edit to keep it.'
		s_Problem = p_Change.label .. ': ' .. p_Change.conflict
	end

	if p_Change.conflict ~= nil then
		p_Change.loaded = s_Current
	elseif not p_Change.draft then
		self:Propagate(p_Change.instance, p_Change.field)
	end

	m_RefreshState(p_Change)

	return s_Problem == nil, s_Problem
end

---Makes the records of every entry in a new level, those with network ids together.
---@return string[] errors one for each weapon or vehicle, because its parts fail with it
function GameplayEdits:MakeAllCopies()
	local s_Registered = {}
	local s_Lists = {}
	local s_Errors = {}
	local s_HasFailed = {}

	local function Fail(p_Entry, p_Why)
		local s_Item = self:EntryOf(p_Entry.owner) or p_Entry

		if s_HasFailed[s_Item.instance] then
			return
		end

		s_HasFailed[s_Item.instance] = true
		local s_Source = s_Item.records[1].target
		local s_IsAbsent = s_Source.instance ~= nil and EbxEdits.Find(s_Source) == nil

		if s_IsAbsent then
			p_Why = 'this level doesn\'t have what it was made from'
			m_Logger:Warning(s_Item.label .. ': ' .. p_Why)
		else
			m_Logger:Error(p_Entry.label .. ': ' .. p_Why)
		end

		table.insert(s_Errors, s_Item.label .. ': ' .. p_Why)
	end

	for _, l_Entry in ipairs(self.m_Duplicates) do
		if m_IsRegistered(l_Entry) then
			table.insert(s_Registered, l_Entry)
			table.insert(s_Lists, (m_SplitRecords(l_Entry)))
		end
	end

	local s_Failed = RegisteredCopies:Add(s_Lists)

	for i, l_Entry in ipairs(s_Registered) do
		if s_Failed[i] ~= nil then
			Fail(l_Entry, s_Failed[i])
		end
	end

	for _, l_Entry in ipairs(self.m_Duplicates) do
		if not m_IsRegistered(l_Entry) then
			local s_Ok, s_Error = self:MakeCopies(l_Entry)

			if not s_Ok then
				Fail(l_Entry, tostring(s_Error))
			end
		end
	end

	return s_Errors
end

---The entries whose copies this level has.
function GameplayEdits:MadeEntries()
	local s_Entries = {}

	for _, l_Entry in ipairs(self.m_Duplicates) do
		if EbxEdits.Find(l_Entry) ~= nil then
			table.insert(s_Entries, l_Entry)
		end
	end

	return s_Entries
end

function GameplayEdits:OnLevelLoaded()
	local s_Errors = self:MakeAllCopies()

	for _, l_Entry in ipairs(self:MadeEntries()) do
		self:WriteKept(l_Entry)
	end

	-- The clients still load. Each gets them with its sync.
	self.m_CopyErrors = s_Errors

	for _, l_Id in ipairs(self.m_Order) do
		self:Reconcile(self.m_Changes[l_Id])
	end

	self:HoldVehicles()
	self:Flush()
	self:PushChanges()
end

function GameplayEdits:OnLevelDestroy()
	self.m_Waiting = {}
end

---The blueprints of the vehicles that the project changes or adds.
---@return DataContainer[]
function GameplayEdits:Vehicles()
	local s_Vehicles, s_IsThere = {}, {}

	local function Add(p_Vehicle)
		local s_Guid = p_Vehicle ~= nil and tostring(p_Vehicle.instanceGuid) or nil

		if s_Guid ~= nil and not s_IsThere[s_Guid] and p_Vehicle:Is('VehicleBlueprint') then
			s_IsThere[s_Guid] = true
			table.insert(s_Vehicles, VehicleBlueprint(p_Vehicle))
		end
	end

	for _, l_Entry in ipairs(self.m_Duplicates) do
		Add(l_Entry.vehicle ~= nil and EbxEdits.Find(l_Entry.vehicle) or nil)
	end

	for _, l_Change in pairs(self.m_Changes) do
		Add(l_Change.kind == 'vehicle' and self.m_Copies[l_Change.instance] == nil and m_PrimaryOf(l_Change.partitionGuid) or nil)
	end

	return s_Vehicles
end

---Takes changes of a vehicle out of the game. The project keeps them.
---@param p_Changes table[] in the order of m_Order
function GameplayEdits:HoldChanges(p_Changes, p_Vehicle, p_Problem)
	for i = #p_Changes, 1, -1 do
		local s_State = m_Copy(p_Changes[i])
		s_State.held = { vehicle = p_Vehicle.name, problem = p_Problem }
		s_State.conflict = 'Not used: ' .. p_Problem
		s_State.loaded = s_State.stock
		self:SetState(s_State.id, s_State)
	end
end

---After a load: a vehicle of an older project can lack something without which the game ends. It then has none of its changes.
function GameplayEdits:HoldVehicles()
	for _, l_Vehicle in ipairs(self:Vehicles()) do
		local s_Problem = VehicleNeeds:Problem(l_Vehicle)

		if s_Problem ~= nil then
			local s_IsOfVehicle, s_Changes = {}, {}

			for _, l_Record in ipairs(VehicleRecords:Tree(EbxEdits.Reference(l_Vehicle)) or {}) do
				s_IsOfVehicle[l_Record.instance] = true
			end

			for _, l_Id in ipairs(self.m_Order) do
				local s_Change = self.m_Changes[l_Id]

				if s_Change.kind == 'vehicle' and s_Change.scope ~= 'note' and s_Change.conflict == nil and s_IsOfVehicle[s_Change.instance] then
					table.insert(s_Changes, s_Change)
				end
			end

			self:HoldChanges(s_Changes, l_Vehicle, s_Problem)
			VehicleNeeds:Tell(l_Vehicle, s_Problem)
		end
	end
end

---Uses the changes of HoldVehicles when their vehicles now have what they need.
function GameplayEdits:ApplyHeld()
	local s_Held = {}

	for _, l_Id in ipairs(self.m_Order) do
		local s_Change = self.m_Changes[l_Id]

		if s_Change.held ~= nil then
			s_Held[s_Change.held.vehicle] = s_Held[s_Change.held.vehicle] or {}
			table.insert(s_Held[s_Change.held.vehicle], s_Change)
			self:Reconcile(s_Change)
		end
	end

	for _, l_Vehicle in ipairs(next(s_Held) ~= nil and self:Vehicles() or {}) do
		local s_Changes = s_Held[l_Vehicle.name]
		local s_Problem = s_Changes ~= nil and VehicleNeeds:Problem(l_Vehicle) or nil

		if s_Problem ~= nil then
			self:HoldChanges(s_Changes, l_Vehicle, s_Problem)
		end
	end
end

---@return table[] { vehicle, problem }
function GameplayEdits:HeldVehicles()
	local s_Vehicles, s_IsThere = {}, {}

	for _, l_Id in ipairs(self.m_Order) do
		local s_Held = self.m_Changes[l_Id].held

		if s_Held ~= nil and not s_IsThere[s_Held.vehicle] then
			s_IsThere[s_Held.vehicle] = true
			table.insert(s_Vehicles, s_Held)
		end
	end

	return s_Vehicles
end

---Why the vehicles of the project cannot stay as the last writes left them, or nil.
---@return string|nil
function GameplayEdits:VehicleProblem()
	if not self.m_HasVehicleChanges then
		return nil
	end

	local s_Ok, s_Result = pcall(WithLuaCollectorPaused, function()
		-- The author can have added what the held changes need.
		self:ApplyHeld()

		for _, l_Vehicle in ipairs(self:Vehicles()) do
			local s_Problem = VehicleNeeds:Problem(l_Vehicle)

			if s_Problem ~= nil then
				return s_Problem
			end
		end
	end)

	if not s_Ok then
		m_Logger:Error('Could not check the vehicles: ' .. tostring(s_Result))
		return m_FirstLine(s_Result)
	end

	return s_Result
end

-- The records of the copies and new records for the project save.
function GameplayEdits:CopyRecords()
	local s_Records = {}

	for _, l_Entry in ipairs(self.m_Duplicates) do
		table.insert(s_Records, {
			kind = 'duplicate',
			label = l_Entry.label,
			partitionGuid = l_Entry.partition,
			instanceGuid = l_Entry.instance,
			sourceInstanceGuid = l_Entry.source,
			type = l_Entry.type,
			author = l_Entry.author,
			seq = l_Entry.seq,
			name = l_Entry.name,
			owner = l_Entry.owner,
			isReplacement = l_Entry.isReplacement,
			parts = l_Entry.parts,
			vehicle = l_Entry.vehicle,
			isOfGraph = l_Entry.isOfGraph,
			records = l_Entry.records,
			copies = l_Entry.copies,
		})
	end

	return s_Records
end

-- The records of the changes for the project save, or only those of the notes.
function GameplayEdits:ChangeRecords(p_NotesOnly)
	local s_Records = {}

	for _, l_Id in ipairs(self.m_Order) do
		local s_Change = self.m_Changes[l_Id]

		if not p_NotesOnly or s_Change.scope == 'note' then
			local s_Value = s_Change.value

			if s_Change.ref then
				s_Value = { partitionGuid = s_Value.partition, instanceGuid = s_Value.instance }
			end

			table.insert(s_Records, {
				kind = s_Change.kind,
				label = s_Change.label,
				partitionGuid = s_Change.partitionGuid,
				instanceGuid = s_Change.instance,
				path = s_Change.scope ~= 'note' and m_ParseField(s_Change.field) or nil,
				type = s_Change.type,
				array = s_Change.array,
				redirect = s_Change.redirect,
				enum = s_Change.enum,
				ref = s_Change.ref,
				value = s_Value,
				id = s_Change.id,
				document = s_Change.path,
				partition = s_Change.partition,
				field = s_Change.field,
				stock = s_Change.stock,
				scope = s_Change.scope,
				author = s_Change.author,
				seq = s_Change.seq,
			})
		end
	end

	return s_Records
end

---The part of ExportForProject that the menu, the hit effects and the marks need after every edit: the copies and the notes.
function GameplayEdits:CopiesAndNotes()
	local s_Records = self:CopyRecords()
	local s_Notes = self:ChangeRecords(true)

	return table.move(s_Notes, 1, #s_Notes, #s_Records + 1, s_Records)
end

---The partitions of all records that the project's edits change, copy or name in a value: { [guid in lower case] = true }.
function GameplayEdits:UsedPartitions()
	local s_Partitions = {}

	local function m_Add(p_Value)
		if type(p_Value) ~= 'table' then
			return
		elseif type(p_Value.partition) == 'string' then
			s_Partitions[p_Value.partition:lower()] = true
		end

		for _, l_Value in pairs(p_Value) do
			m_Add(l_Value)
		end
	end

	for _, l_Copy in pairs(self.m_Copies) do
		-- A new place comes from no record.
		if l_Copy.sourcePartition ~= nil then
			s_Partitions[l_Copy.sourcePartition:lower()] = true
		end
	end

	for _, l_Change in pairs(self.m_Changes) do
		m_Add({ partition = l_Change.partition, value = l_Change.value })
	end

	return s_Partitions
end

---Effective edits for the project save, copies first. The record shape is the one BuildLevel applies.
function GameplayEdits:ExportForProject()
	-- For the build only: a copied effect keeps its own values. They come before the records of the copies.
	local s_Records = EffectEdits:SourceValues()

	for _, l_Record in ipairs(self:CopyRecords()) do
		table.insert(s_Records, l_Record)
	end

	-- For the build only: the values that the copies follow. They come before every own change of a copy.
	for _, l_Inherited in ipairs(self:InheritedChanges()) do
		table.insert(s_Records, {
			kind = 'inherited',
			label = l_Inherited.change.label,
			partitionGuid = l_Inherited.target.partition,
			instanceGuid = l_Inherited.target.instance,
			path = m_ParseField(l_Inherited.change.field),
			value = l_Inherited.value,
			seq = l_Inherited.seq,
		})
	end

	for _, l_Record in ipairs(self:ChangeRecords()) do
		table.insert(s_Records, l_Record)
	end

	return s_Records
end

---Replace the project's edits with saved records.
---@return number count, table|nil errors
function GameplayEdits:RestoreFromProject(p_Records)
	for i = #self.m_Order, 1, -1 do
		local s_Id = self.m_Order[i]
		local s_Ok, s_Error = self:SetState(s_Id, nil)

		if not s_Ok then
			m_Logger:Warning('Could not revert ' .. s_Id .. ': ' .. tostring(s_Error))
			self.m_Changes[s_Id] = nil
			table.remove(self.m_Order, i)
			self.m_ChangesByRecord = nil
		end
	end

	for i = #self.m_Duplicates, 1, -1 do
		self:RemoveDuplicate(self.m_Duplicates[i])
	end

	-- A redo cannot bring back what the project before had.
	for _, l_Copy in pairs(self.m_Undone) do
		l_Copy.isItem = false
	end

	self.m_Changes = {}
	self.m_Order = {}
	self.m_ChangesByRecord = nil
	self.m_Duplicates = {}
	self.m_Copies = {}

	local s_Count = 0
	local s_Errors = {}

	for _, l_Record in ipairs(p_Records or {}) do
		if l_Record.kind == 'duplicate' then
			local s_Instance = tostring(l_Record.instanceGuid):lower()
			local s_Source = l_Record.sourceInstanceGuid and tostring(l_Record.sourceInstanceGuid):lower()

			self:TrackCopies({
				partition = l_Record.partitionGuid,
				instance = s_Instance,
				source = s_Source,
				type = l_Record.type,
				label = l_Record.label,
				author = l_Record.author,
				seq = l_Record.seq,
				name = l_Record.name,
				owner = l_Record.owner,
				isReplacement = l_Record.isReplacement,
				parts = l_Record.parts,
				vehicle = l_Record.vehicle,
				isOfGraph = l_Record.isOfGraph,
				-- Saves from before entries had records and copies.
				records = l_Record.records and self.LastWrites(l_Record.records) or { { op = 'duplicate', target = { partition = l_Record.partitionGuid, instance = s_Source },
					guid = s_Instance } },
				copies = l_Record.copies or { { instance = s_Instance, source = s_Source, sourcePartition = l_Record.partitionGuid,
					own = {} } },
			})
		end
	end

	-- An entry that fails stays in the project, so that the next save does not lose it.
	self.m_CopyErrors = self:MakeAllCopies()
	table.move(self.m_CopyErrors, 1, #self.m_CopyErrors, 1, s_Errors)

	local s_Made = self:MadeEntries()

	for _, l_Entry in ipairs(s_Made) do
		self:FollowSources(l_Entry)
	end

	for _, l_Record in ipairs(p_Records or {}) do
		if l_Record.kind == 'inherited' or l_Record.kind == 'duplicate' then
			-- The inherited ones follow from the other records.
		elseif l_Record.field ~= nil then
			local s_Value = l_Record.value

			if l_Record.ref and type(s_Value) == 'table' then
				s_Value = { partition = s_Value.partitionGuid, instance = s_Value.instanceGuid }
			end

			local s_Change = {
				id = l_Record.id or m_FieldKey(l_Record.partition or l_Record.partitionGuid, l_Record.instanceGuid, l_Record.field),
				kind = l_Record.kind,
				path = l_Record.document,
				partition = tostring(l_Record.partition or l_Record.partitionGuid):lower(),
				instance = tostring(l_Record.instanceGuid):lower(),
				field = l_Record.field,
				partitionGuid = l_Record.partitionGuid,
				stock = l_Record.stock,
				value = s_Value,
				type = l_Record.type,
				enum = l_Record.enum,
				ref = l_Record.ref,
				array = l_Record.array,
				redirect = l_Record.redirect,
				draft = l_Record.kind == 'level',
				scope = l_Record.scope or 'shared',
				author = l_Record.author,
				label = l_Record.label,
				seq = l_Record.seq,
			}
			s_Change.label = s_Change.label or m_Label(s_Change)

			self.m_Changes[s_Change.id] = s_Change
			table.insert(self.m_Order, s_Change.id)
			self.m_ChangesByRecord = nil
		else
			table.insert(s_Errors, tostring(l_Record.label or l_Record.kind) .. ': record without a field')
		end
	end

	for _, l_Entry in ipairs(s_Made) do
		self:WriteKept(l_Entry)
	end

	for _, l_Id in ipairs(self.m_Order) do
		local s_Ok, s_Problem = self:Reconcile(self.m_Changes[l_Id])

		if s_Ok then
			s_Count = s_Count + 1
		else
			table.insert(s_Errors, s_Problem)
		end
	end

	-- In saves from before copies kept their values, every copy follows its source.
	for _, l_Entry in ipairs(self.m_Duplicates) do
		if l_Entry.source ~= nil and l_Entry.parts == nil and not l_Entry.isReplacement and l_Entry.type ~= 'EffectBlueprint' and
			l_Entry.type ~= 'VehicleBlueprint'
			and not self.KeepsValues(l_Entry.copies[1]) then
			for _, l_Copy in ipairs(l_Entry.copies) do
				local s_Target = self:CopyReference(l_Copy.instance)
				local s_Impacts = self:ImpactsOf(s_Target)
				local s_Step = self:NoteStep(s_Target, 'impacts', s_Impacts, s_Impacts and self:DocumentOf(l_Copy.instance), l_Entry.author)
				self:SetState(s_Step.id, s_Step.after)
				self.m_Copies[l_Copy.instance].own[ALL_FIELDS] = true
			end

			self:KeepValues(l_Entry)
		end
	end

	self:HoldVehicles()
	self:Flush()
	self:PushChanges()
	self:PushCopyErrors()
	GameplayCatalog:Push(nil, { event = 'projectRestored' })

	return s_Count, #s_Errors > 0 and s_Errors or nil
end

GameplayEdits = GameplayEdits()

return GameplayEdits
