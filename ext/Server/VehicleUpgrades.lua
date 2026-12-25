---@class VehicleUpgrades
---The upgrades of a vehicle: which ones players can choose, own ones, what they change, and seats and guns that need one.
---
---The table of a vehicle (HudData.Customization) has groups, and a player chooses one unlock of each. An
---UnlockComponentData, here a switch, turns the parts below it on for a player who has its unlock, or off when it is
---inverted. It also gives the values of the unlock to other parts of the vehicle, over the connections of the blueprint. In
---a helicopter the switches of both seats turn on a third one that does the work.
---
---The game shares a table between vehicles. A vehicle whose upgrades change gets a table of its own, and the players
---choose for it alone.
---
---The note '@upgrades' of the vehicle lists the upgrades that the author took out of the table: { unlock, group, index }.
---group and index are its place in the table, from 1. Every player has an unlock with AutoAvailable, without choosing it.
VehicleUpgrades = class 'VehicleUpgrades'

local AssetFactory = require '__shared/Modules/AssetFactory'
local EbxEdits = require '__shared/EbxEdits'

local NOTE = 'upgrades'
local TABLE = 'HudData.Customization'

-- One message of a client has the choices of all tables of a level and one of the soldier. The game disconnects a player
-- who sends more than 37.
local CHOICES = 36

local LAND_TABLE = 'Gameplay/Vehicles/MBTCustomization'
local AIR_TABLE = 'Gameplay/Vehicles/JETCustomization'

-- The numbers of a vehicle that an upgrade can multiply.
local TARGETS = {
	VehicleEntityData = { 'ArmorMultiplier', 'RegenerationDelayMultiplier', 'RegenerationRateMultiplier', 'LockingTimeMultiplier' },
	SpottingTargetComponentData = { 'ActiveSpottedTimeMultiplier', 'PassiveSpottedTimeMultiplier' },
	WeaponComponentData = { 'ReloadTimeMultiplier', 'DamageMultiplier', 'ExplosionDamageMultiplier',
		'OverheatDropPerSecondMultiplier', 'LockTimeMultiplier', 'LockingAcceptanceAngleMultiplier' },
}

-- What an upgrade turns on without parts of its own.
local FLAGS = { CameraComponentData = { 'AlternateViewEnabled' }, VehicleEntityData = { 'UseLowAltitudeHeatSignature' } }

-- What sits between the switches of two seats and the one that both turn on.
local BETWEEN = { OrEntityData = true, SyncedBoolEntityData = true, BoolToEventEntityData = true }

---The game saves the hash of a name in a signed number.
local function m_Id(p_Hash)
	return math.tointeger(p_Hash) & 0xFFFFFFFF
end

local function m_NameId(p_Name)
	return m_Id(AssetFactory.NameHash(p_Name))
end

local FIELDS = {}

for _, l_Fields in ipairs({ TARGETS, FLAGS }) do
	for _, l_Names in pairs(l_Fields) do
		for _, l_Name in ipairs(l_Names) do
			FIELDS[m_NameId(l_Name)] = l_Name
		end
	end
end

local ACTIVATE = m_NameId('Activate')
local IS_UNLOCKED = m_NameId('IsUnlocked')

function VehicleUpgrades:__init()
	GameplayEdits:AddOp('upgrades', function(...) return self:Describe(...) end, true)
	GameplayEdits:AddOp('chooseUpgrade', function(...) return self:SetChoice(...) end)
	GameplayEdits:AddOp('turnOffUpgrades', function(...) return self:TurnOff(...) end)
	GameplayEdits:AddOp('firstUpgrade', function(...) return self:PutFirst(...) end)
	GameplayEdits:AddOp('changeUpgrade', function(...) return self:Change(...) end)
	GameplayEdits:AddOp('needUpgrade', function(...) return self:Need(...) end)
	GameplayEdits:AddOp('createUpgrade', function(...) return self:Create(...) end)
	GameplayEdits:AddOp('removeUpgrade', function(...) return self:Remove(...) end)
	GameplayEdits:AddOp('upgradeMenu', function(...) return self:SetMenu(...) end)
	GameplayEdits:AddOp('otherUpgrades', function(...) return self:Others(...) end, true)
end

-- Stops the handler. GameplayEdits takes back what it did and shows the reason.
local function m_Check(p_Result, p_Error)
	if p_Result == nil then
		error({ reason = p_Error or 'The upgrades could not be changed.' }, 0)
	end

	return p_Result
end

-- Runs a handler body whose steps stop at the first failure.
local function m_Run(p_Body)
	local s_Ok, s_Result = pcall(p_Body)

	if s_Ok then
		return s_Result or {}
	elseif type(s_Result) == 'table' and s_Result.reason ~= nil then
		return nil, s_Result.reason
	end

	error(s_Result, 0)
end

-- ---------------------------------------------------------------------------------------------
-- What a vehicle has

local function m_Guid(p_Reference)
	return tostring(p_Reference.instance):lower()
end

local function m_Entity(p_Vehicle)
	return VehicleEntityData(m_Check(VehicleRecords:Blueprint(p_Vehicle)).object)
end

---The record that the vehicle has now in place of one that an earlier edit named.
local function m_Current(p_Vehicle, p_Reference)
	local s_Copy = GameplayEdits:OwnedCopyOf(m_Guid(p_Vehicle), m_Guid(p_Reference))

	return s_Copy ~= nil and GameplayEdits:CopyReference(s_Copy) or p_Reference
end

---Whether the author's edits made a record without a source. A switch like that holds a part that the vehicle had before.
local function m_IsMade(p_Reference)
	local s_Copy = GameplayEdits.m_Copies[GameplayEdits:OriginalOf(p_Reference).instance]

	return s_Copy ~= nil and s_Copy.source == nil
end

---The upgrades that are not in the table. A copied vehicle has those of its source until its own change.
local function m_Notes(p_Vehicle)
	local s_Vehicle = p_Vehicle

	while s_Vehicle ~= nil do
		local s_Notes = GameplayEdits:NoteValue(s_Vehicle, NOTE)
		local s_Copy = GameplayEdits.m_Copies[m_Guid(s_Vehicle)]

		if s_Notes ~= nil then
			for _, l_Note in ipairs(s_Notes) do
				l_Note.unlock = m_Current(p_Vehicle, m_Current(s_Vehicle, l_Note.unlock))
			end

			return s_Notes
		end

		s_Vehicle = s_Copy ~= nil and { partition = s_Copy.sourcePartition, instance = s_Copy.source } or nil
	end

	return {}
end

---The groups of the vehicle's table: { target, name, unlocks }.
local function m_Groups(p_Vehicle)
	local s_Table = m_Entity(p_Vehicle).hudData.customization
	local s_Groups = {}

	if s_Table == nil then
		return s_Groups
	end

	for _, l_Part in ipairs(VehicleCustomizationAsset(s_Table).customization.unlockParts) do
		local s_Group = { target = EbxEdits.Reference(l_Part), name = l_Part.uiCategorySid, unlocks = {} }

		for _, l_Unlock in ipairs(l_Part.selectableUnlocks) do
			table.insert(s_Group.unlocks, EbxEdits.Reference(l_Unlock))
		end

		table.insert(s_Groups, s_Group)
	end

	return s_Groups
end

---The entry that stands for no upgrade, such as NoStance or NoGunnerPassive.
local function m_IsNothing(p_Unlock)
	return UnlockAssetBase(EbxEdits.Find(p_Unlock)).name:lastSegment():match('^No%u%l+') ~= nil and
		EbxEdits.Find(p_Unlock).typeInfo.name == 'UnlockAsset'
end

local function m_TypeOf(p_Reference)
	local s_Container = EbxEdits.Find(p_Reference)

	return s_Container ~= nil and s_Container.typeInfo.name or nil
end

local function m_Wires(p_Op, p_Vehicle, p_Field)
	if p_Field == 'PropertyConnections' then
		return VehicleSeats:Wires(p_Op, p_Vehicle)
	end

	return m_Check(p_Op:Get(p_Vehicle, p_Field))
end

---@return table state { vehicle, slots, seats, switches (guid -> switch), order (switches), wires (guid of the source -> connections) }
local function m_Read(p_Op, p_Vehicle)
	local s_Slots, s_Seats = VehicleSeats:Read(p_Vehicle)
	m_Check(s_Slots, s_Seats)

	local s_State = { vehicle = p_Vehicle, slots = s_Slots, seats = s_Seats, switches = {}, order = {}, wires = {} }

	for _, l_Slot in ipairs(s_Slots) do
		if l_Slot.type == 'UnlockComponentData' then
			local s_Data = UnlockComponentData(EbxEdits.Find(l_Slot.target))
			local s_Switch = { slot = l_Slot, target = l_Slot.target, isInverted = s_Data.invertUnlockTest,
				unlock = s_Data.unlockAsset ~= nil and EbxEdits.Reference(s_Data.unlockAsset) or nil }
			s_State.switches[m_Guid(l_Slot.target)] = s_Switch
			table.insert(s_State.order, s_Switch)
		end
	end

	for _, l_Field in ipairs({ 'PropertyConnections', 'EventConnections' }) do
		for _, l_Wire in ipairs(m_Wires(p_Op, p_Vehicle, l_Field)) do
			local s_From = m_Guid(l_Wire.Source)
			s_State.wires[s_From] = s_State.wires[s_From] or {}
			table.insert(s_State.wires[s_From], l_Wire)
		end
	end

	return s_State
end

---The switches of an upgrade, and those that they turn on.
---@return table[] switches, table<table, boolean> isTurnedOn the switches that another one turns on
local function m_SwitchesOf(p_State, p_Unlock)
	local s_Switches = {}
	local s_IsTurnedOn = {}

	local function Follow(p_From)
		for _, l_Wire in ipairs(p_State.wires[p_From] or {}) do
			local s_To = m_Guid(l_Wire.Target)
			local s_Switch = p_State.switches[s_To]

			if s_Switch ~= nil and l_Wire.TargetEvent ~= nil and m_Id(l_Wire.TargetEvent.Id) == ACTIVATE then
				if not s_IsTurnedOn[s_Switch] then
					s_IsTurnedOn[s_Switch] = true
					table.insert(s_Switches, s_Switch)
				end
			elseif BETWEEN[m_TypeOf(l_Wire.Target)] then
				Follow(s_To)
			end
		end
	end

	for _, l_Switch in ipairs(p_State.order) do
		if l_Switch.unlock ~= nil and EbxEdits.SameValue(l_Switch.unlock, p_Unlock) then
			table.insert(s_Switches, l_Switch)
			Follow(m_Guid(l_Switch.target))
		end
	end

	return s_Switches, s_IsTurnedOn
end

-- ---------------------------------------------------------------------------------------------
-- What an upgrade does

---The numbers of an unlock that a switch gives to parts of the vehicle, and what else it turns on.
local function m_AddWired(p_Op, p_State, p_Switch, p_Effects)
	local s_Wires = p_State.wires[m_Guid(p_Switch.target)] or {}
	local s_Values = m_TypeOf(p_Switch.unlock) == 'ValueUnlockAsset' and p_Op:Get(p_Switch.unlock, 'UnlockValues') or {}
	local s_Outputs = {}

	for i, l_Pair in ipairs(s_Values) do
		s_Outputs[m_NameId(p_Op:Get(l_Pair, 'Id') .. i)] = { index = i - 1, value = p_Op:Get(l_Pair, 'UnlockedValue'),
			stock = not m_IsMade(l_Pair) and p_Op:Get(GameplayEdits:OriginalOf(l_Pair), 'UnlockedValue') or nil }
	end

	for _, l_Wire in ipairs(s_Wires) do
		local s_Field = l_Wire.TargetFieldId ~= nil and FIELDS[m_Id(l_Wire.TargetFieldId)]
		local s_Output = s_Field and s_Outputs[m_Id(l_Wire.SourceFieldId)]

		if s_Output then
			table.insert(p_Effects, { kind = 'value', unlock = p_Switch.unlock, index = s_Output.index, value = s_Output.value,
				stock = s_Output.stock, target = l_Wire.Target, field = s_Field })
		elseif s_Field and m_Id(l_Wire.SourceFieldId) == IS_UNLOCKED then
			table.insert(p_Effects, { kind = 'turnsOn', target = l_Wire.Target, field = s_Field })
		end
	end
end

---Whether p_Slot is below p_Above or the same.
local function m_IsIn(p_Slots, p_Slot, p_Above)
	while p_Slot ~= nil and p_Slot ~= p_Above do
		p_Slot = p_Slots[p_Slot.parent]
	end

	return p_Slot ~= nil
end

---What the author sees of the parts below a switch.
local SHOWN = { WeaponComponentData = 'gun', JammingComponentData = 'jammer', RadarSweepComponentData = 'scan', CameraComponentData = 'view',
	PlayerEntryComponentData = 'seat', SoldierEntryComponentData = 'seat' }

local function m_AddParts(p_State, p_Switch, p_Effects)
	for _, l_Slot in ipairs(p_State.slots) do
		if SHOWN[l_Slot.type] ~= nil and m_IsIn(p_State.slots, l_Slot, p_Switch.slot) then
			table.insert(p_Effects, { kind = SHOWN[l_Slot.type], target = l_Slot.target, isReplaced = p_Switch.isInverted or nil })
		end
	end
end

local function m_Effects(p_Op, p_State, p_Unlock)
	local s_Effects = {}

	for _, l_Switch in ipairs((m_SwitchesOf(p_State, p_Unlock))) do
		if not l_Switch.isInverted then
			m_AddWired(p_Op, p_State, l_Switch, s_Effects)
		end

		m_AddParts(p_State, l_Switch, s_Effects)
	end

	return s_Effects
end

-- ---------------------------------------------------------------------------------------------
-- Questions

---How many choices the message of a player has in this level, without that of the soldier.
---@param p_Added DataContainer|nil the blueprint of one more vehicle
local function m_CountChoices(p_Added)
	local s_Seen = {}
	local s_Count = 0
	local s_Vehicles = { p_Added }

	for _, l_Place in ipairs(VehicleRecords:Places()) do
		table.insert(s_Vehicles, EbxEdits.Find(l_Place.vehicle))
	end

	for _, l_Vehicle in ipairs(s_Vehicles) do
		local s_Table = VehicleEntityData(VehicleBlueprint(l_Vehicle).object).hudData.customization
		local s_Guid = s_Table ~= nil and tostring(s_Table.instanceGuid)

		if s_Guid and not s_Seen[s_Guid] then
			s_Seen[s_Guid] = true
			s_Count = s_Count + #VehicleCustomizationAsset(s_Table).customization.unlockParts
		end
	end

	return s_Count
end

---Why the level cannot have the upgrades of one more vehicle, or nil.
---@param p_Added DataContainer|nil its blueprint
---@return string|nil
function VehicleUpgrades:RefusalFor(p_Added)
	local s_Count = m_CountChoices(p_Added)

	if s_Count > CHOICES then
		return ('A player can choose %d upgrades in one level, and the vehicles here would need %d. ' ..
			'Remove a vehicle with its own upgrades first.'):format(CHOICES, s_Count)
	end

	return nil
end

---{ vehicle }: { groups = { { name } }, upgrades = { { unlock, name, identifier, group (from 1), choice ('on', 'off' or
---'always'), isNothing, isNew, menu, effects } }, choices, limit }. The upgrades of a group are in the order of the menu, and the
---first one is what players start with.
function VehicleUpgrades:Describe(p_Op, p_Args)
	return m_Run(function()
		local s_State = m_Read(p_Op, p_Args.vehicle)
		local s_Reply = { groups = {}, upgrades = {}, choices = m_CountChoices(), limit = CHOICES }

		local function Add(p_Unlock, p_Group, p_IsInTable)
			local s_Data = UnlockAssetBase(EbxEdits.Find(p_Unlock))
			local s_Entry = GameplayEdits:EntryOf(m_Guid(p_Unlock))
			local s_IsNothing = m_IsNothing(p_Unlock)
			local s_Menu = GameplayEdits:NoteValue(p_Unlock, 'menu') or {}

			table.insert(s_Reply.upgrades, { unlock = p_Unlock, group = p_Group, isNothing = s_IsNothing,
				choice = s_Data.autoAvailable and 'always' or p_IsInTable and 'on' or 'off',
				name = s_Menu.name or s_Entry ~= nil and s_Entry.name or s_Data.name:lastSegment(), identifier = s_Data.identifier,
				isNew = s_Entry ~= nil and s_Entry.name ~= nil, menu = s_Menu,
				effects = s_IsNothing and {} or m_Effects(p_Op, s_State, p_Unlock) })
		end

		for i, l_Group in ipairs(m_Groups(p_Args.vehicle)) do
			table.insert(s_Reply.groups, { name = l_Group.name })

			for _, l_Unlock in ipairs(l_Group.unlocks) do
				Add(l_Unlock, i, true)
			end
		end

		for _, l_Note in ipairs(m_Notes(p_Args.vehicle)) do
			Add(l_Note.unlock, l_Note.group, false)
		end

		return s_Reply
	end)
end

-- ---------------------------------------------------------------------------------------------
-- The choice of the players

---The menu finds an upgrade by the hash of its name, and so do saved choices.
local function m_NameUnlock(p_Op, p_Unlock, p_Name)
	local s_Name = 'Vehicles/' .. p_Unlock.instance:sub(1, 8) .. '/' .. p_Name

	for l_Field, l_Value in pairs({ Name = s_Name, DebugUnlockId = p_Name, Identifier = GameplayEdits.HashString(s_Name) }) do
		m_Check(p_Op:Set(p_Unlock, l_Field, l_Value))
	end
end

---The vehicle's own unlock. One that the author made for the source of the vehicle becomes a new upgrade here too.
local function m_OwnUnlock(p_Op, p_Vehicle, p_Unlock)
	local s_Own = m_Check(p_Op:Own(p_Vehicle, p_Unlock))
	local s_Entry = GameplayEdits:EntryOf(m_Guid(p_Unlock))

	if s_Own.instance ~= m_Guid(p_Unlock) and s_Entry ~= nil and s_Entry.name ~= nil then
		local s_Menu = GameplayEdits:NoteValue(p_Unlock, 'menu')
		GameplayEdits:EntryOf(s_Own.instance).name = s_Entry.name
		m_NameUnlock(p_Op, s_Own, s_Entry.name)

		if s_Menu ~= nil then
			m_Check(p_Op:Note(s_Own, 'menu', s_Menu))
		end
	end
end

---The vehicle's own table. Players find their saved choices by the last part of its name. The upgrades in it are the vehicle's
---own too, because a player also has those that he chose for a vehicle with the table of the game.
local function m_OwnTable(p_Op, p_Vehicle)
	local s_Table = m_Entity(p_Vehicle).hudData.customization
	local s_Own = m_Check(p_Op:Own(p_Vehicle, EbxEdits.Reference(s_Table)))
	local s_Name = 'Gameplay/Vehicles/Upgrades' .. m_Guid(p_Vehicle):sub(1, 8)

	if m_Check(p_Op:Get(s_Own, 'Name')) ~= s_Name then
		m_Check(p_Op:Set(s_Own, 'Name', s_Name))

		for _, l_Group in ipairs(m_Groups(p_Vehicle)) do
			for _, l_Unlock in ipairs(l_Group.unlocks) do
				if not m_IsNothing(l_Unlock) then
					m_OwnUnlock(p_Op, p_Vehicle, l_Unlock)
				end
			end
		end

		-- Some that are not in the table have no effect yet, so nothing of the vehicle leads to them.
		for _, l_Note in ipairs(m_Notes(p_Vehicle)) do
			if p_Op:Own(p_Vehicle, l_Note.unlock) ~= nil then
				m_OwnUnlock(p_Op, p_Vehicle, l_Note.unlock)
			end
		end
	end

	local s_Refusal = VehicleUpgrades:RefusalFor()

	if s_Refusal ~= nil then
		m_Check(nil, s_Refusal)
	end
end

---The first step of every change. The records of the vehicle are its own after it.
---@return table|nil unlock the one of p_Args as the vehicle has it now
local function m_Begin(p_Op, p_Args)
	if m_Entity(p_Args.vehicle).hudData.customization ~= nil then
		m_OwnTable(p_Op, p_Args.vehicle)
	end

	return p_Args.unlock ~= nil and m_Current(p_Args.vehicle, p_Args.unlock) or nil
end

local function m_IndexOf(p_List, p_Unlock)
	for i, l_Unlock in ipairs(p_List) do
		if EbxEdits.SameValue(l_Unlock.unlock or l_Unlock, p_Unlock) then
			return i
		end
	end

	return nil
end

---@return integer|nil group, integer|nil index both from 1
local function m_PlaceOf(p_Groups, p_Unlock)
	for i, l_Group in ipairs(p_Groups) do
		local s_Index = m_IndexOf(l_Group.unlocks, p_Unlock)

		if s_Index ~= nil then
			return i, s_Index
		end
	end

	return nil
end

local function m_SetGroup(p_Op, p_Vehicle, p_Group, p_Unlocks)
	m_Check(p_Op:Set(m_Groups(p_Vehicle)[p_Group].target, 'SelectableUnlocks', p_Unlocks))
end

local function m_TakeOut(p_Op, p_Vehicle, p_Unlock)
	local s_Notes = m_Notes(p_Vehicle)

	if m_IndexOf(s_Notes, p_Unlock) ~= nil then
		return
	end

	local s_Groups = m_Groups(p_Vehicle)
	local s_Group, s_Index = m_PlaceOf(s_Groups, p_Unlock)
	m_Check(s_Group, 'This vehicle does not have this upgrade any more.')
	table.remove(s_Groups[s_Group].unlocks, s_Index)
	table.insert(s_Notes, { unlock = p_Unlock, group = s_Group, index = s_Index })
	m_SetGroup(p_Op, p_Vehicle, s_Group, s_Groups[s_Group].unlocks)
	m_Check(p_Op:Note(p_Vehicle, NOTE, s_Notes))
end

---Puts an upgrade back into the table, at its old place.
local function m_PutBack(p_Op, p_Vehicle, p_Unlock)
	local s_Notes = m_Notes(p_Vehicle)
	local s_Index = m_IndexOf(s_Notes, p_Unlock)

	if s_Index == nil then
		return
	end

	local s_Note = table.remove(s_Notes, s_Index)
	local s_Unlocks = m_Groups(p_Vehicle)[s_Note.group].unlocks
	table.insert(s_Unlocks, math.min(math.tointeger(s_Note.index), #s_Unlocks + 1), s_Note.unlock)
	m_Check(p_Op:Note(p_Vehicle, NOTE, #s_Notes > 0 and s_Notes or nil))
	m_SetGroup(p_Op, p_Vehicle, s_Note.group, s_Unlocks)
end

---Whether every player has the upgrade without choosing it.
local function m_SetAuto(p_Op, p_Unlock, p_IsAuto)
	if p_Op:Get(p_Unlock, 'AutoAvailable') ~= p_IsAuto then
		m_Check(p_Op:Set(p_Unlock, 'AutoAvailable', p_IsAuto))
	end
end

---Gives a player upgrades of a vehicle in place of all others that he has: the first one of each group, or the one with
---one of these identifiers. The author can also try one that is not allowed.
---@param p_Identifiers integer[]
---@return UnlockAssetBase[] unlocks what he had
function VehicleUpgrades:Give(p_Player, p_Vehicle, p_Identifiers)
	local s_IsWanted = {}
	local s_Unlocks = {}

	for _, l_Identifier in ipairs(p_Identifiers) do
		s_IsWanted[math.tointeger(l_Identifier)] = true
	end

	local function Add(p_Group, p_Unlock)
		local s_Unlock = EbxEdits.Typed(EbxEdits.Find(p_Unlock))

		if s_Unlocks[p_Group] == nil or s_IsWanted[s_Unlock.identifier] then
			s_Unlocks[p_Group] = s_Unlock
		end
	end

	for i, l_Group in ipairs(m_Groups(p_Vehicle)) do
		for _, l_Unlock in ipairs(l_Group.unlocks) do
			Add(i, l_Unlock)
		end
	end

	for _, l_Note in ipairs(m_Notes(p_Vehicle)) do
		Add(l_Note.group, l_Note.unlock)
	end

	-- A group can have nothing to choose.
	local s_List = {}

	for _, l_Unlock in pairs(s_Unlocks) do
		table.insert(s_List, l_Unlock)
	end

	return self:Select(p_Player, s_List)
end

---@param p_Unlocks UnlockAssetBase[]
---@return UnlockAssetBase[] unlocks what the player had
function VehicleUpgrades:Select(p_Player, p_Unlocks)
	local s_Previous = {}

	for _, l_Unlock in pairs(p_Player.selectedUnlocks) do
		table.insert(s_Previous, l_Unlock)
	end

	-- Without any unlock the game would also give the soldier a new loadout.
	if #p_Unlocks > 0 then
		p_Player:SelectUnlockAssets(SoldierCustomizationAsset(p_Player.customization), {}, p_Unlocks)
	end

	return s_Previous
end

---{ vehicle, unlock, choice }: 'on' when players can choose an upgrade, 'always' when every player has it, or 'off'.
function VehicleUpgrades:SetChoice(p_Op, p_Args)
	return m_Run(function()
		local s_Unlock = m_Begin(p_Op, p_Args)
		m_SetAuto(p_Op, s_Unlock, p_Args.choice == 'always')

		if p_Args.choice == 'on' then
			m_PutBack(p_Op, p_Args.vehicle, s_Unlock)
		else
			m_TakeOut(p_Op, p_Args.vehicle, s_Unlock)
		end
	end)
end

---{ vehicle }: takes every upgrade out of the table, also those that every player has.
function VehicleUpgrades:TurnOff(p_Op, p_Args)
	return m_Run(function()
		m_Begin(p_Op, p_Args)

		for _, l_Group in ipairs(m_Groups(p_Args.vehicle)) do
			for _, l_Unlock in ipairs(l_Group.unlocks) do
				if not m_IsNothing(l_Unlock) then
					m_TakeOut(p_Op, p_Args.vehicle, l_Unlock)
				end
			end
		end

		for _, l_Note in ipairs(m_Notes(p_Args.vehicle)) do
			m_SetAuto(p_Op, l_Note.unlock, false)
		end
	end)
end

---{ vehicle, unlock }: what players start with in its group.
function VehicleUpgrades:PutFirst(p_Op, p_Args)
	return m_Run(function()
		local s_Unlock = m_Begin(p_Op, p_Args)
		local s_Groups = m_Groups(p_Args.vehicle)
		local s_Group, s_Index = m_PlaceOf(s_Groups, s_Unlock)
		m_Check(s_Group, 'Allow this upgrade first.')

		local s_Unlocks = s_Groups[s_Group].unlocks
		table.insert(s_Unlocks, 1, table.remove(s_Unlocks, s_Index))
		m_SetGroup(p_Op, p_Args.vehicle, s_Group, s_Unlocks)
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Parts of the vehicle

---Adds an entry of GameplayEdits as a record that belongs to the vehicle.
---@return table record { partition, instance }
local function m_Add(p_Op, p_Vehicle, p_Entry, p_Error)
	m_Check(p_Entry, p_Error).vehicle = { partition = p_Vehicle.partition, instance = m_Guid(p_Vehicle) }

	local s_Record = m_Check(p_Op:Add(p_Entry))

	return { partition = s_Record.partition, instance = s_Record.instance }
end

local function m_New(p_Op, p_Vehicle, p_Type, p_Partition, p_Values)
	local s_Record = m_Add(p_Op, p_Vehicle, GameplayEdits:NewEntry(p_Type, p_Partition, nil, m_Guid(p_Vehicle), p_Op.m_Author))

	for l_Field, l_Value in pairs(p_Values) do
		m_Check(p_Op:Set(s_Record, l_Field, l_Value))
	end

	return s_Record
end

local function m_ChildrenOf(p_Slots, p_Above)
	local s_Children = {}

	for _, l_Slot in ipairs(p_Slots) do
		if p_Slots[l_Slot.parent] == p_Above then
			table.insert(s_Children, l_Slot)
		end
	end

	return s_Children
end

---Puts a part in the place of another one.
local function m_Replace(p_Op, p_Vehicle, p_Slots, p_Slot, p_New)
	local s_Above = m_Check(p_Op:Own(p_Vehicle, p_Slots[p_Slot.parent].target))
	local s_Index = m_Check(p_Op:Find(s_Above, 'Components', p_Slot.target))
	m_Check(p_Op:Set(s_Above, ('Components[%d]'):format(s_Index), p_New))
	m_Check(VehicleSeats:Count(p_Op, p_Vehicle))
end

---The part of a seat or of a gun that a switch can hold: with all that the seat controls, or with the weapon choice.
---@return table slot, table[] slots
local function m_PartFor(p_Vehicle, p_Part)
	local s_Slot, s_Slots, s_Seats = VehicleSeats:Find(p_Vehicle, p_Part)
	m_Check(s_Slot, s_Slots)

	if s_Slot == s_Seats[1] then
		m_Check(nil, 'The first seat drives the vehicle, so it cannot need an upgrade.')
	end

	local s_Above = s_Slots[s_Slot.parent]

	if SHOWN[s_Slot.type] ~= 'seat' then
		local s_IsChoice = s_Above.type == 'StanceFilterComponentData' and #m_ChildrenOf(s_Slots, s_Above) == 1

		return s_IsChoice and s_Above or s_Slot, s_Slots
	end

	-- Without a turret of its own the seat is directly in the vehicle, or in a part with other seats.
	local s_IsAlone = s_Above.type == 'ChildComponentData' or s_Above.type == 'PartComponentData'

	for _, l_Seat in ipairs(s_Seats) do
		s_IsAlone = s_IsAlone and (l_Seat == s_Slot or not m_IsIn(s_Slots, l_Seat, s_Above))
	end

	return s_IsAlone and s_Above or s_Slot, s_Slots
end

---{ vehicle, part, unlock, isInverted }: a seat or a gun that works only with an upgrade, or only without it. When unlock
---is nil it works for everybody.
function VehicleUpgrades:Need(p_Op, p_Args)
	return m_Run(function()
		local s_Vehicle = p_Args.vehicle
		local s_Unlock = m_Begin(p_Op, p_Args)
		local s_Slot, s_Slots = m_PartFor(s_Vehicle, m_Current(s_Vehicle, p_Args.part))
		local s_Above = s_Slots[s_Slot.parent]
		local s_IsHeld = s_Above.type == 'UnlockComponentData' and #m_ChildrenOf(s_Slots, s_Above) == 1

		if s_Above.type == 'UnlockComponentData' and not s_IsHeld then
			m_Check(nil, 'Other parts come with the same upgrade, so this one cannot change alone.')
		end

		if s_Unlock == nil then
			if s_IsHeld then
				m_Replace(p_Op, s_Vehicle, s_Slots, s_Above, s_Slot.target)
			end

			return
		end

		local s_Values = { UnlockAsset = s_Unlock, InvertUnlockTest = p_Args.isInverted == true }

		if s_IsHeld then
			local s_Switch = m_Check(p_Op:Own(s_Vehicle, s_Above.target))

			for l_Field, l_Value in pairs(s_Values) do
				m_Check(p_Op:Set(s_Switch, l_Field, l_Value))
			end
		else
			s_Values.Components = { s_Slot.target }
			m_Replace(p_Op, s_Vehicle, s_Slots, s_Slot, m_New(p_Op, s_Vehicle, 'UnlockComponentData', p_Args.vehicle.partition, s_Values))
		end
	end)
end

-- ---------------------------------------------------------------------------------------------
-- What an upgrade changes

local function m_SetWires(p_Op, p_Vehicle, p_Field, p_Change)
	local s_Wires = m_Wires(p_Op, p_Vehicle, p_Field)
	s_Wires = p_Change(s_Wires) or s_Wires

	if p_Field == 'PropertyConnections' then
		m_Check(VehicleSeats:SetWires(p_Op, p_Vehicle, s_Wires))
	else
		m_Check(p_Op:Set(p_Vehicle, p_Field, s_Wires))
	end
end

---A switch that gives values to the vehicle for the player who has the upgrade, in any seat.
local function m_ValueSwitch(p_Op, p_Vehicle, p_Unlock)
	local s_State = m_Read(p_Op, p_Vehicle)
	local s_Switches, s_IsTurnedOn = m_SwitchesOf(s_State, p_Unlock)

	for _, l_Switch in ipairs(s_Switches) do
		if not l_Switch.isInverted and not s_IsTurnedOn[l_Switch] then
			return m_Check(p_Op:Own(p_Vehicle, l_Switch.target))
		end
	end

	local s_Switch = m_New(p_Op, p_Vehicle, 'UnlockComponentData', p_Vehicle.partition,
		{ UnlockAsset = p_Unlock, UnlockableFromAllEntries = true })
	m_Check(VehicleSeats:SetPart(p_Op, p_Vehicle, s_State.slots[1].target, s_Switch))

	return s_Switch
end

local function m_AddValue(p_Op, p_Vehicle, p_Unlock, p_Args)
	local s_Unlock = m_Check(p_Op:Own(p_Vehicle, p_Unlock))
	local s_Switch = m_ValueSwitch(p_Op, p_Vehicle, s_Unlock)
	local s_Pairs = m_Check(p_Op:Get(s_Unlock, 'UnlockValues'))

	table.insert(s_Pairs, m_New(p_Op, p_Vehicle, 'FloatUnlockValuePair', s_Unlock.partition,
		{ Id = p_Args.field, DefaultValue = 1, UnlockedValue = p_Args.value }))
	m_Check(p_Op:Set(s_Unlock, 'UnlockValues', s_Pairs))

	local s_Target = m_Check(p_Op:Own(p_Vehicle, p_Args.target))

	m_SetWires(p_Op, p_Vehicle, 'PropertyConnections', function(p_Wires)
		table.insert(p_Wires, { Source = s_Switch, Target = s_Target, SourceFieldId = AssetFactory.NameHash(p_Args.field .. #s_Pairs),
			TargetFieldId = AssetFactory.NameHash(p_Args.field) })
	end)
end

---The outputs of the later values are named after their places, so they change with them.
local function m_RemoveValue(p_Op, p_Vehicle, p_Unlock, p_Index)
	local s_Unlock = m_Check(p_Op:Own(p_Vehicle, p_Unlock))
	local s_Pairs = m_Check(p_Op:Get(s_Unlock, 'UnlockValues'))
	local s_New = {}

	for i, l_Pair in ipairs(s_Pairs) do
		local s_Id = p_Op:Get(l_Pair, 'Id')
		s_New[m_NameId(s_Id .. i)] = i ~= p_Index and AssetFactory.NameHash(s_Id .. (i < p_Index and i or i - 1))
	end

	local s_State = m_Read(p_Op, p_Vehicle)

	m_SetWires(p_Op, p_Vehicle, 'PropertyConnections', function(p_Wires)
		local s_Kept = {}

		for _, l_Wire in ipairs(p_Wires) do
			local s_Switch = s_State.switches[m_Guid(l_Wire.Source)]
			local s_Output = nil

			if s_Switch ~= nil and s_Switch.unlock ~= nil and EbxEdits.SameValue(s_Switch.unlock, s_Unlock) then
				s_Output = s_New[m_Id(l_Wire.SourceFieldId)]
			end

			if s_Output ~= false then
				l_Wire.SourceFieldId = s_Output or l_Wire.SourceFieldId
				table.insert(s_Kept, l_Wire)
			end
		end

		return s_Kept
	end)

	table.remove(s_Pairs, p_Index)
	m_Check(p_Op:Set(s_Unlock, 'UnlockValues', s_Pairs))
end

---{ vehicle, unlock, index, value }: a number of an upgrade, by its place in the unlock from 0, or away without value.
---{ vehicle, unlock, target, field, value }: one more number. target is a part of the vehicle with the field in TARGETS.
function VehicleUpgrades:Change(p_Op, p_Args)
	return m_Run(function()
		local s_Unlock = m_Begin(p_Op, p_Args)

		if p_Args.target ~= nil then
			m_AddValue(p_Op, p_Args.vehicle, s_Unlock, p_Args)
		elseif p_Args.value == nil then
			m_RemoveValue(p_Op, p_Args.vehicle, s_Unlock, math.tointeger(p_Args.index) + 1)
		else
			local s_Pair = m_Check(p_Op:Get(s_Unlock, ('UnlockValues[%d]'):format(p_Args.index)))
			m_Check(p_Op:Set(m_Check(p_Op:Own(p_Args.vehicle, s_Pair)), 'UnlockedValue', p_Args.value))
		end
	end)
end

-- ---------------------------------------------------------------------------------------------
-- New upgrades

local function m_CheckName(p_Vehicle, p_Name)
	local s_Name = type(p_Name) == 'string' and p_Name:match('^%s*(.-)%s*$') or ''

	if s_Name == '' then
		m_Check(nil, 'Give the upgrade a name.')
	end

	local function Check(p_Unlock)
		local s_Entry = GameplayEdits:EntryOf(m_Guid(p_Unlock))

		if s_Entry ~= nil and s_Entry.name ~= nil and s_Entry.name:lower() == s_Name:lower() then
			m_Check(nil, 'This vehicle already has an upgrade called ' .. s_Entry.name .. '.')
		end
	end

	for _, l_Group in ipairs(m_Groups(p_Vehicle)) do
		for _, l_Unlock in ipairs(l_Group.unlocks) do
			Check(l_Unlock)
		end
	end

	for _, l_Note in ipairs(m_Notes(p_Vehicle)) do
		Check(l_Note.unlock)
	end

	return s_Name
end

---Gives a vehicle without upgrades a table with the groups of a tank or a jet and nothing in them.
local function m_GiveTable(p_Op, p_Vehicle)
	local s_Kind = VehicleHandling.KindOf(m_Check(VehicleRecords:Blueprint(p_Vehicle)))
	local s_Name = (s_Kind == 'jet' or s_Kind == 'rotor') and AIR_TABLE or LAND_TABLE
	local s_Source = m_Check(ResourceManager:SearchForDataContainer(s_Name), 'This level has no upgrades that this vehicle can have.')

	local function Copy(p_Target)
		return m_Check(VehicleSeats:CopyRecord(p_Op, p_Vehicle, p_Target))
	end

	local s_Asset = Copy(EbxEdits.Reference(s_Source))
	local s_Table = Copy(m_Check(p_Op:Get(s_Asset, 'Customization')))
	local s_Parts = m_Check(p_Op:Get(s_Table, 'UnlockParts'))

	for i, l_Part in ipairs(s_Parts) do
		local s_Nothing = {}

		for _, l_Unlock in ipairs(m_Check(p_Op:Get(l_Part, 'SelectableUnlocks'))) do
			if m_IsNothing(l_Unlock) then
				table.insert(s_Nothing, l_Unlock)
			end
		end

		s_Parts[i] = Copy(l_Part)
		m_Check(p_Op:Set(s_Parts[i], 'SelectableUnlocks', s_Nothing))
	end

	m_Check(p_Op:Set(s_Table, 'UnlockParts', s_Parts))
	m_Check(p_Op:Set(s_Asset, 'Customization', s_Table))
	m_Check(p_Op:Set(EbxEdits.Reference(m_Entity(p_Vehicle)), TABLE, s_Asset))
	m_OwnTable(p_Op, p_Vehicle)
end

---A copy of an unlock with its own name.
---@param p_Values table|nil the unlock whose numbers it gets
local function m_NewUnlock(p_Op, p_Vehicle, p_Source, p_Values, p_Name)
	local s_Entry, s_Error = GameplayEdits:CopyEntry(p_Source, p_Name, m_Guid(p_Vehicle), p_Op.m_Author)
	GameplayEdits:KeepValues(m_Check(s_Entry, s_Error))

	local s_Unlock = m_Add(p_Op, p_Vehicle, s_Entry)
	local s_Pairs = {}

	for _, l_Pair in ipairs(p_Values ~= nil and m_Check(p_Op:Get(p_Values, 'UnlockValues')) or {}) do
		table.insert(s_Pairs, m_Check(VehicleSeats:CopyRecord(p_Op, p_Vehicle, l_Pair)))
	end

	m_NameUnlock(p_Op, s_Unlock, p_Name)
	m_Check(p_Op:Set(s_Unlock, 'AutoAvailable', false))
	m_Check(p_Op:Set(s_Unlock, 'UnlockValues', s_Pairs))

	return s_Unlock
end

---Whether a switch only turns on others that do the work.
local function m_IsRelay(p_State, p_Switch, p_IsTurnedOn)
	return next(p_IsTurnedOn) ~= nil and not p_IsTurnedOn[p_Switch] and #m_ChildrenOf(p_State.slots, p_Switch.slot) == 0
end

---Copies a switch with what is below it for another unlock. The model keeps its parts for the old upgrade, because the game
---draws each part once.
---@param p_Copies table<string, table> gets guid -> copy
local function m_CopySwitch(p_Op, p_Vehicle, p_State, p_Switch, p_IsTurnedOn, p_Unlock, p_Copies)
	local s_Copy = m_Check(VehicleSeats:CopyPart(p_Op, p_Vehicle, p_Switch.target, p_Copies))
	m_Check(p_Op:Set(s_Copy, 'UnlockAsset', p_Unlock))

	if p_IsTurnedOn[p_Switch] then
		m_Check(p_Op:Set(s_Copy, 'UnlockableFromAllEntries', true))
	end

	for _, l_Slot in ipairs(p_State.slots) do
		if p_Copies[l_Slot.target.instance] ~= nil and #l_Slot.numbers > 0 then
			m_Check(VehicleSeats:Hide(p_Op, p_Vehicle, p_Copies[l_Slot.drawn.instance], true))
		end
	end

	return s_Copy
end

---Gives a new unlock what an upgrade of the same vehicle does.
local function m_CopyUpgrade(p_Op, p_Vehicle, p_From, p_Unlock)
	local s_State = m_Read(p_Op, p_Vehicle)
	local s_Switches, s_IsTurnedOn = m_SwitchesOf(s_State, p_From)

	for _, l_Switch in ipairs(s_Switches) do
		if l_Switch.isInverted then
			-- What the old upgrade takes the place of goes away with the new one too.
			m_Replace(p_Op, p_Vehicle, s_State.slots, l_Switch.slot, m_New(p_Op, p_Vehicle, 'UnlockComponentData', p_Vehicle.partition,
				{ UnlockAsset = p_Unlock, InvertUnlockTest = true, Components = { l_Switch.target } }))
		elseif not m_IsRelay(s_State, l_Switch, s_IsTurnedOn) then
			local s_Copies = {}
			local s_Copy = m_CopySwitch(p_Op, p_Vehicle, s_State, l_Switch, s_IsTurnedOn, p_Unlock, s_Copies)
			m_Check(VehicleSeats:SetPart(p_Op, p_Vehicle, s_State.slots[l_Switch.slot.parent].target, s_Copy))
			m_Check(VehicleSeats:Connect(p_Op, p_Vehicle, s_Copies))
			m_Check(VehicleKick:Copy(p_Op, p_Vehicle, s_Copies))

			-- The choice of the player turns it on, and no event does.
			m_SetWires(p_Op, p_Vehicle, 'EventConnections', function(p_Wires)
				for i = #p_Wires, 1, -1 do
					if EbxEdits.SameValue(p_Wires[i].Target, s_Copy) then
						table.remove(p_Wires, i)
					end
				end
			end)
		end
	end
end

---Puts the unlock of an upgrade into a group of the table, before the entry for nothing.
local function m_PutInto(p_Op, p_Vehicle, p_Group, p_Unlock)
	local s_Unlocks = m_Check(m_Groups(p_Vehicle)[p_Group], 'This vehicle does not have this group.').unlocks
	local s_Last = s_Unlocks[#s_Unlocks]
	table.insert(s_Unlocks, s_Last ~= nil and m_IsNothing(s_Last) and #s_Unlocks or #s_Unlocks + 1, p_Unlock)
	m_SetGroup(p_Op, p_Vehicle, p_Group, s_Unlocks)
end

---The unlock of the game whose picture a new upgrade of a group gets.
local function m_PictureFor(p_Vehicle, p_Group)
	local s_Table = ResourceManager:SearchForDataContainer(LAND_TABLE)

	for _, l_Unlock in ipairs(m_Groups(p_Vehicle)[p_Group].unlocks) do
		if not m_IsNothing(l_Unlock) then
			return GameplayEdits:OriginalOf(l_Unlock)
		end
	end

	local s_Parts = VehicleCustomizationAsset(m_Check(s_Table, 'This level has no upgrades.')).customization.unlockParts

	return EbxEdits.Reference(s_Parts[(p_Group - 1) % #s_Parts + 1].selectableUnlocks[1])
end

---{ vehicle, name, group (from 1), copyOf (an unlock, or nil for one that does nothing yet), from (another vehicle that has it) }
---@return table|nil result { unlock }, string|nil error
function VehicleUpgrades:Create(p_Op, p_Args)
	return m_Run(function()
		local s_Vehicle = p_Args.vehicle
		local s_Name = m_CheckName(s_Vehicle, p_Args.name)

		m_Begin(p_Op, p_Args)

		if m_Entity(s_Vehicle).hudData.customization == nil then
			m_GiveTable(p_Op, s_Vehicle)
		end

		local s_Group = math.tointeger(p_Args.group)
		local s_From = p_Args.from or s_Vehicle
		local s_CopyOf = p_Args.copyOf ~= nil and m_Current(s_From, p_Args.copyOf) or nil
		local s_Values = s_CopyOf

		if s_CopyOf ~= nil then
			-- In a helicopter the numbers are in the switch that both seats turn on.
			local s_Switches, s_IsTurnedOn = m_SwitchesOf(m_Read(p_Op, s_From), s_CopyOf)

			for _, l_Switch in ipairs(s_Switches) do
				s_Values = s_IsTurnedOn[l_Switch] and l_Switch.unlock or s_Values
			end
		end

		local s_Unlock = m_NewUnlock(p_Op, s_Vehicle, s_CopyOf or m_PictureFor(s_Vehicle, s_Group), s_Values, s_Name)
		m_PutInto(p_Op, s_Vehicle, s_Group, s_Unlock)

		if s_CopyOf ~= nil and p_Args.from ~= nil then
			self:TakeOver(p_Op, s_Vehicle, s_From, s_CopyOf, s_Unlock)
		elseif s_CopyOf ~= nil then
			m_CopyUpgrade(p_Op, s_Vehicle, s_CopyOf, s_Unlock)
		end

		return { unlock = s_Unlock, identifier = p_Op:Get(s_Unlock, 'Identifier') }
	end)
end

function VehicleUpgrades:RemoveSwitches(p_Op, p_Vehicle, p_Unlock)
	local s_State = m_Read(p_Op, p_Vehicle)

	for _, l_Switch in ipairs(s_State.order) do
		if l_Switch.unlock ~= nil and EbxEdits.SameValue(l_Switch.unlock, p_Unlock) then
			local s_Children = m_ChildrenOf(s_State.slots, l_Switch.slot)

			if #s_Children == 1 and m_IsMade(l_Switch.target) then
				m_Replace(p_Op, p_Vehicle, s_State.slots, l_Switch.slot, s_Children[1].target)
			else
				m_Check(VehicleSeats:SetPart(p_Op, p_Vehicle, s_State.slots[l_Switch.slot.parent].target, nil, l_Switch.target))
			end

			-- One of its switches can be below another one.
			return self:RemoveSwitches(p_Op, p_Vehicle, p_Unlock)
		end
	end

	m_Check(VehicleKick:Clean(p_Op, p_Vehicle))
end

---{ vehicle, unlock }: takes a new upgrade away with its guns. Seats and guns that the vehicle had before work for everybody.
function VehicleUpgrades:Remove(p_Op, p_Args)
	return m_Run(function()
		local s_Vehicle, s_Unlock = p_Args.vehicle, m_Begin(p_Op, p_Args)
		local s_Entry = GameplayEdits:EntryOf(m_Guid(s_Unlock))

		if s_Entry == nil or s_Entry.name == nil then
			m_Check(nil, 'This upgrade belongs to the game. Take the tick away to forbid it.')
		end

		self:RemoveSwitches(p_Op, s_Vehicle, s_Unlock)

		local s_Notes = m_Notes(s_Vehicle)
		local s_Note = m_IndexOf(s_Notes, s_Unlock)

		if s_Note ~= nil then
			table.remove(s_Notes, s_Note)
			m_Check(p_Op:Note(s_Vehicle, NOTE, #s_Notes > 0 and s_Notes or nil))
			return
		end

		local s_Groups = m_Groups(s_Vehicle)
		local s_Group, s_Index = m_PlaceOf(s_Groups, s_Unlock)
		table.remove(s_Groups[s_Group].unlocks, s_Index)
		m_SetGroup(p_Op, s_Vehicle, s_Group, s_Groups[s_Group].unlocks)
	end)
end

---{ vehicle, unlock, name, description, picture, image }, as WeaponLoadouts:MenuNote takes them.
function VehicleUpgrades:SetMenu(p_Op, p_Args)
	return m_Run(function()
		local s_Unlock = m_Begin(p_Op, p_Args)
		local s_Entry = GameplayEdits:EntryOf(m_Guid(s_Unlock))

		if s_Entry == nil or s_Entry.name == nil then
			m_Check(nil, 'Only a new upgrade can have its own name and picture.')
		end

		local s_Menu = m_Check(WeaponLoadouts:MenuNote(p_Args))
		m_Check(p_Op:Note(s_Unlock, 'menu', next(s_Menu) ~= nil and s_Menu or nil))
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Upgrades of other vehicles

-- What a taken upgrade needs besides its parts, such as the time after which an effect stops.
local HELPERS = { DelayEntityData = true, BoolToEventEntityData = true }

---Why another vehicle cannot have an upgrade, or nil.
local function m_WhyNot(p_State, p_Switches)
	for _, l_Switch in ipairs(p_Switches) do
		if l_Switch.isInverted then
			return 'It takes the place of a part that only its vehicle has.'
		end

		for _, l_Other in ipairs(p_State.order) do
			if l_Other ~= l_Switch and m_IsIn(p_State.slots, l_Other.slot, l_Switch.slot) then
				return 'It belongs to the body of its vehicle.'
			end
		end
	end

	return #p_Switches == 0 and 'Its vehicle does not use it.' or nil
end

local function m_FirstBelow(p_State, p_Type, p_Above)
	for _, l_Slot in ipairs(p_State.slots) do
		if l_Slot.type == p_Type and (p_Above == nil or m_IsIn(p_State.slots, l_Slot, p_Above)) then
			return l_Slot.target
		end
	end

	return nil
end

---The first gun of the driver that works without an upgrade, or his first gun.
local function m_MainGun(p_State)
	local s_Holder = p_State.slots[p_State.seats[1].parent]

	for _, l_Slot in ipairs(p_State.slots) do
		if l_Slot.type == 'WeaponComponentData' and m_IsIn(p_State.slots, l_Slot, s_Holder) then
			local s_Above = p_State.slots[l_Slot.parent]

			while s_Above ~= s_Holder and s_Above.type ~= 'UnlockComponentData' do
				s_Above = p_State.slots[s_Above.parent]
			end

			if s_Above == s_Holder then
				return l_Slot.target
			end
		end
	end

	return m_FirstBelow(p_State, 'WeaponComponentData', s_Holder)
end

---The part of the vehicle that does the work of one of another vehicle, or nil.
local function m_Counterpart(p_Op, p_Vehicle, p_State, p_Target)
	local s_Type = m_TypeOf(p_Target)
	local s_Holder = p_State.slots[p_State.seats[1].parent]

	if s_Type == 'VehicleEntityData' then
		return EbxEdits.Reference(m_Entity(p_Vehicle))
	elseif s_Type == 'SpottingTargetComponentData' then
		return m_FirstBelow(p_State, s_Type)
	elseif s_Type == 'WeaponComponentData' then
		return m_MainGun(p_State)
	elseif s_Type == 'CameraComponentData' then
		local s_Camera = m_FirstBelow(p_State, s_Type, s_Holder)

		if s_Camera ~= nil then
			m_Check(VehicleSeats:SetZoom(p_Op, { vehicle = p_Vehicle, camera = s_Camera, isOn = true }))
			m_Check(VehicleSeats:SetZoom(p_Op, { vehicle = p_Vehicle, camera = s_Camera, isOn = false }))
		end

		return s_Camera
	end
end

---Gives the vehicle the connections of the copied parts. An end outside of them becomes the counterpart in this vehicle.
local function m_TakeWires(p_Op, p_Vehicle, p_State, p_From, p_Copies)
	local s_Entity = EbxEdits.Reference(m_Entity(p_Vehicle))

	-- A helper is a part of the upgrade when both of its sides are.
	for _, l_Wire in ipairs(m_Check(p_Op:Get(p_From, 'EventConnections'))) do
		if p_Copies[l_Wire.Source.instance] ~= nil and p_Copies[l_Wire.Target.instance] == nil and HELPERS[m_TypeOf(l_Wire.Target)] then
			local s_Copy = m_Check(VehicleSeats:CopyRecord(p_Op, p_Vehicle, l_Wire.Target))
			p_Copies[l_Wire.Target.instance] = s_Copy
			m_Check(p_Op:Insert(s_Entity, 'Components', s_Copy))
		end
	end

	for _, l_Field in ipairs({ 'PropertyConnections', 'EventConnections' }) do
		local s_New = {}

		for _, l_Wire in ipairs(m_Wires(p_Op, p_From, l_Field)) do
			local s_Source, s_Target = p_Copies[l_Wire.Source.instance], p_Copies[l_Wire.Target.instance]

			if s_Source ~= nil then
				s_Target = s_Target or m_Counterpart(p_Op, p_Vehicle, p_State, l_Wire.Target)
			end

			if s_Source ~= nil and s_Target ~= nil then
				l_Wire.Source, l_Wire.Target = s_Source, m_Check(p_Op:Own(p_Vehicle, s_Target))
				table.insert(s_New, l_Wire)
			end
		end

		m_SetWires(p_Op, p_Vehicle, l_Field, function(p_Wires)
			table.move(s_New, 1, #s_New, #p_Wires + 1, p_Wires)
		end)
	end
end

local function m_ToValue(p_Transform)
	local s_Value = {}

	for _, l_Side in ipairs({ 'left', 'up', 'forward', 'trans' }) do
		s_Value[l_Side] = { x = p_Transform[l_Side].x, y = p_Transform[l_Side].y, z = p_Transform[l_Side].z }
	end

	return s_Value
end

---Gives a new unlock what an upgrade of another vehicle does. Its guns shoot where the main gun of the driver does.
function VehicleUpgrades:TakeOver(p_Op, p_Vehicle, p_From, p_CopyOf, p_Unlock)
	local s_Source, s_State = m_Read(p_Op, p_From), m_Read(p_Op, p_Vehicle)
	local s_Switches, s_IsTurnedOn = m_SwitchesOf(s_Source, p_CopyOf)
	local s_Why = m_WhyNot(s_Source, s_Switches)

	if s_Why ~= nil then
		m_Check(nil, s_Why)
	end

	local s_Seat = s_State.seats[1]
	local s_Holder = s_State.slots[s_Seat.parent]

	for _, l_Switch in ipairs(s_Switches) do
		local s_Filter = m_FirstBelow(s_Source, 'StanceFilterComponentData', l_Switch.slot)
		local s_Gun = s_Filter ~= nil and m_FirstBelow(s_Source, 'WeaponComponentData', l_Switch.slot) or nil

		if s_Gun ~= nil then
			local s_New = m_Check(VehicleSeats:AddGun(p_Op, { vehicle = p_Vehicle, seat = s_Seat.target, from = s_Gun, isChoice = true,
				gun = m_MainGun(s_State) }))
			local s_Slot, s_Slots = m_PartFor(p_Vehicle, s_New.gun)
			local s_Copy = m_Check(VehicleSeats:CopyRecord(p_Op, p_Vehicle, l_Switch.target))

			for l_Field, l_Value in pairs({ UnlockAsset = p_Unlock, Transform = m_ToValue(LinearTransform()), Components = { s_Slot.target } }) do
				m_Check(p_Op:Set(s_Copy, l_Field, l_Value))
			end

			m_Replace(p_Op, p_Vehicle, s_Slots, s_Slot, s_Copy)
		elseif not m_IsRelay(s_Source, l_Switch, s_IsTurnedOn) then
			local s_Copies = {}
			local s_Copy = m_CopySwitch(p_Op, p_Vehicle, s_Source, l_Switch, s_IsTurnedOn, p_Unlock, s_Copies)
			m_Check(p_Op:Set(s_Copy, 'Transform', m_ToValue(l_Switch.slot.world * s_Holder.world:Inverse())))
			m_Check(VehicleSeats:SetPart(p_Op, p_Vehicle, s_Holder.target, s_Copy))
			m_TakeWires(p_Op, p_Vehicle, s_State, p_From, s_Copies)
		end
	end
end

---{ vehicle }: { upgrades = { { unlock, name, identifier, group (its name), vehicle (with name and identifier), why } } }, the upgrades of the
---other vehicles of this level. why tells that this vehicle cannot have it.
function VehicleUpgrades:Others(p_Op, p_Args)
	return m_Run(function()
		local s_Upgrades = {}
		local s_Seen = {}

		for _, l_Group in ipairs(m_Groups(p_Args.vehicle)) do
			for _, l_Unlock in ipairs(l_Group.unlocks) do
				s_Seen[m_Guid(l_Unlock)] = true
			end
		end

		for _, l_Row in ipairs(GameplayCatalog:List('vehicle').rows) do
			local s_Vehicle = { partition = l_Row.partition, instance = l_Row.instance, name = l_Row.name, identifier = l_Row.identifier }
			local s_Groups = m_Groups(s_Vehicle)
			local s_State = #s_Groups > 0 and m_Read(p_Op, s_Vehicle)

			for _, l_Group in ipairs(s_Groups) do
				for _, l_Unlock in ipairs(l_Group.unlocks) do
					local s_Data = UnlockAssetBase(EbxEdits.Find(l_Unlock))

					if not s_Seen[m_Guid(l_Unlock)] and not m_IsNothing(l_Unlock) then
						s_Seen[m_Guid(l_Unlock)] = true
						table.insert(s_Upgrades, { unlock = l_Unlock, name = s_Data.name:lastSegment(), identifier = s_Data.identifier,
							group = l_Group.name, vehicle = s_Vehicle,
							why = m_WhyNot(s_State, (m_SwitchesOf(s_State, l_Unlock))) })
					end
				end
			end
		end

		return { upgrades = s_Upgrades }
	end)
end

VehicleUpgrades = VehicleUpgrades()

return VehicleUpgrades
