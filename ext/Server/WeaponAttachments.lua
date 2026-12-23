---@class WeaponAttachments
---The attachments of a weapon: which ones players can pick, new ones, where they sit and what they change.
---
---An attachment is an unlock in a list of the weapon's customization table. What it does is found by that unlock: the
---SocketData whose objects it shows, the WeaponModifierData entry and the GunSwayModifierData of the weapon's sway. A
---switched off attachment is only out of the list, so the rest of it stays.
---
---The note '@attachments' of the weapon lists the attachments this file made, switched off or placed: { unlock, part, name,
---custom, allowed, otherModel, index, moved, places }. index is the place in the list with the switched off ones in it.
---places has { allowed, transforms } by held model, for the models the weapon does not have now. A held model's key is the
---guid of its first person mesh.
WeaponAttachments = class 'WeaponAttachments'

local EbxEdits = require '__shared/EbxEdits'

local NOTE = 'attachments'

local STANCES = { 'StandNoZoomModifier', 'StandZoomModifier', 'CrouchNoZoomModifier', 'CrouchZoomModifier', 'ProneNoZoomModifier',
	'ProneZoomModifier' }

-- The fields of a sway modifier's stance. The game multiplies the weapon's value by each, so 1 changes nothing.
local SWAY_FACTORS = { 'DispersionMod.MinAngleModifier', 'DispersionMod.MaxAngleModifier', 'DispersionMod.IncreasePerShotModifier',
	'DispersionMod.DecreasePerSecondModifier', 'RecoilMagnitudeMod', 'RecoilAngleMod', 'LagYawMod', 'LagPitchMod' }

-- The modifier types the game applies to a weapon (WeaponHelper::setupUnlockedWeapon).
local MODIFIERS = {
	WeaponFiringDataModifier = true,
	WeaponFiringEffectsModifier = true,
	WeaponSoundModifier = true,
	WeaponShotModifier = true,
	WeaponProjectileModifier = true,
	WeaponAimingSimulationModifier = true,
	WeaponAnimationConfigurationModifier = true,
	WeaponAnimTypeModifier = true,
	WeaponAnimatedFireTypeModifier = true,
	WeaponMagazineModifier = true,
	WeaponZoomModifier = true,
	WeaponClassModifier = true,
	WeaponDeployTimeModifier = true,
	WeaponMiscModifier = true,
}

function WeaponAttachments:__init()
	GameplayEdits:AddOp('allowAttachment', function(...) return self:Allow(...) end)
	GameplayEdits:AddOp('turnOffAttachments', function(...) return self:TurnOff(...) end)
	GameplayEdits:AddOp('leaveAttachmentsOff', function(...) return self:LeaveOff(...) end)
	GameplayEdits:AddOp('createAttachment', function(...) return self:Create(...) end)
	GameplayEdits:AddOp('renameAttachment', function(...) return self:Rename(...) end)
	GameplayEdits:AddOp('removeAttachment', function(...) return self:Remove(...) end)
	GameplayEdits:AddOp('placeAttachment', function(...) return self:Place(...) end)
	GameplayEdits:AddOp('setAttachmentModel', function(...) return self:SetModel(...) end)
	GameplayEdits:AddOp('changeAttachment', function(...) return self:Change(...) end)
	GameplayEdits:AddOp('useWeaponAmmunition', function(...) return self:UseWeaponAmmunition(...) end)
	GameplayEdits:AddOp('zoomAttachment', function(...) return self:Zoom(...) end)
end

local function m_Same(p_A, p_B)
	return p_A ~= nil and EbxEdits.SameValue(p_A, p_B)
end

local function m_IsEmpty(p_Reference)
	return p_Reference == nil or EbxEdits.IsNullReference(p_Reference)
end

-- Stops the handler. GameplayEdits takes back what it did and shows the reason.
local function m_Check(p_Result, p_Error)
	if p_Result == nil then
		error({ reason = p_Error or 'The weapon data could not be changed.' }, 0)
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
-- The weapon's records

---The weapon's own SoldierWeaponData.
local function m_Data(p_Op, p_Weapon)
	return m_Check(p_Op:Own(p_Weapon, m_Check(GameplayEdits:WeaponData(p_Weapon))))
end

local function m_ModelKey(p_Op, p_Data)
	return m_Check(p_Op:Get(p_Data, 'WeaponStates[0].Mesh1p')).instance
end

---The sway records of the weapon's firing function and of those that attachments put in its place.
local function m_Sways(p_Op, p_Weapon, p_Data)
	local s_Firings = { m_Check(p_Op:Get(p_Data, 'WeaponFiring')) }

	for _, l_Entry in ipairs(m_Check(p_Op:Get(p_Data, 'WeaponModifierData'))) do
		for _, l_Modifier in ipairs(l_Entry.Modifiers) do
			local s_Firing = p_Op:Get(l_Modifier, 'WeaponFiring')

			if not m_IsEmpty(s_Firing) then
				table.insert(s_Firings, s_Firing)
			end
		end
	end

	local s_Sways = {}
	local s_Seen = {}

	for _, l_Firing in ipairs(s_Firings) do
		local s_Sway = p_Op:Get(l_Firing, 'WeaponSway')

		if not m_IsEmpty(s_Sway) and not s_Seen[s_Sway.instance] then
			s_Seen[s_Sway.instance] = true
			table.insert(s_Sways, s_Sway)
		end
	end

	return s_Sways
end

---The modifiers of a sway record that belong to an unlock: { modifier, index = zero-based } each.
local function m_SwayModifiers(p_Op, p_Sway, p_Unlock)
	local s_Modifiers = {}

	for i, l_Modifier in ipairs(m_Check(p_Op:Get(p_Sway, 'Modifiers'))) do
		if m_Same(m_Check(p_Op:Get(l_Modifier, 'UnlockAsset')), p_Unlock) then
			table.insert(s_Modifiers, { modifier = l_Modifier, index = i - 1 })
		end
	end

	return s_Modifiers
end

---The sockets whose objects an unlock shows.
local function m_Sockets(p_Op, p_Data, p_Unlock)
	local s_Sockets = {}

	for _, l_Socket in ipairs(m_Check(p_Op:Get(p_Data, 'Sockets'))) do
		if m_Same(m_Check(p_Op:Get(l_Socket, 'UnlockAsset')), p_Unlock) then
			table.insert(s_Sockets, l_Socket)
		end
	end

	return s_Sockets
end

---How many sockets of the weapon's attachments show each object, by the guid of the object, and what the sockets of each
---attachment show, by the guid of its unlock.
---@param p_Unlocks table all attachments of the weapon
---@return table<string, integer> uses, table<string, table[]> objects lists of { object, socket }
local function m_ObjectUses(p_Op, p_Data, p_Unlocks)
	local s_IsChoice = {}
	local s_Uses = {}
	local s_Objects = {}

	for _, l_Unlock in ipairs(p_Unlocks) do
		s_IsChoice[l_Unlock.instance] = true
	end

	for _, l_Socket in ipairs(m_Check(p_Op:Get(p_Data, 'Sockets'))) do
		local s_Unlock = m_Check(p_Op:Get(l_Socket, 'UnlockAsset')).instance

		for _, l_Object in ipairs(s_IsChoice[s_Unlock] and m_Check(p_Op:Get(l_Socket, 'AvailableObjects')) or {}) do
			s_Uses[l_Object.instance] = (s_Uses[l_Object.instance] or 0) + 1
			s_Objects[s_Unlock] = s_Objects[s_Unlock] or {}
			table.insert(s_Objects[s_Unlock], { object = l_Object, socket = l_Socket })
		end
	end

	return s_Uses, s_Objects
end

---The rigid socket objects that only one attachment shows, by the guid of its unlock. Every attachment with a model has a
---list. Skinned objects follow the weapon's bones and have no position. An object of several attachments, such as the
---mount of the sights, is in no list. Place gives the attachment a copy of it.
---@param p_Unlocks table all attachments of the weapon
local function m_ObjectsByUnlock(p_Op, p_Data, p_Unlocks)
	local s_Uses, s_Objects = m_ObjectUses(p_Op, p_Data, p_Unlocks)
	local s_Rigid = {}

	for l_Unlock, l_Objects in pairs(s_Objects) do
		s_Rigid[l_Unlock] = {}

		for _, l_Item in ipairs(l_Objects) do
			local s_Transform = s_Uses[l_Item.object.instance] == 1 and p_Op:Get(l_Item.object, 'Transform') or nil

			if s_Transform ~= nil then
				table.insert(s_Rigid[l_Unlock], { object = l_Item.object, transform = s_Transform })
			end
		end
	end

	return s_Rigid
end

---Writes where a socket object sits, on the held weapon and on the dropped one. The bones a socket can have are at the
---origin of the dropped weapon's pose, so both transforms are the same.
local function m_SetTransform(p_Op, p_Weapon, p_Data, p_Object, p_Transform)
	local s_Object = m_Check(p_Op:Own(p_Weapon, p_Object))
	m_Check(p_Op:Set(s_Object, 'Transform', p_Transform))

	for i = 0, #m_Check(p_Op:Get(p_Data, 'WeaponStates')) - 1 do
		local s_Field = 'WeaponStates[' .. i .. '].Mesh3pRigidMeshSocketObjectTransforms'
		local s_Index = p_Op:Find(p_Data, s_Field, { SocketObject = s_Object })
		local s_Entry = { SocketObject = s_Object, Transform = p_Transform }

		if s_Index ~= nil then
			m_Check(p_Op:Set(p_Data, s_Field .. '[' .. s_Index .. '].Transform', p_Transform))
		elseif not m_IsEmpty(m_Check(p_Op:Get(s_Object, 'Asset3p'))) then
			m_Check(p_Op:Insert(p_Data, s_Field, s_Entry))
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- The note

local function m_Notes(p_Op, p_Weapon)
	return p_Op:Get(p_Weapon, '@' .. NOTE) or {}
end

local function m_NoteOf(p_Notes, p_Unlock)
	for i, l_Note in ipairs(p_Notes) do
		if m_Same(l_Note.unlock, p_Unlock) then
			return l_Note, i
		end
	end
end

local function m_SaveNotes(p_Op, p_Weapon, p_Notes)
	m_Check(p_Op:Note(p_Weapon, NOTE, p_Notes))
end

---The switched off attachments of a part, in the order of the list.
local function m_Off(p_Notes, p_Part)
	local s_Off = {}

	for _, l_Note in ipairs(p_Notes) do
		if not l_Note.allowed and m_Same(l_Note.part, p_Part) then
			table.insert(s_Off, l_Note)
		end
	end

	table.sort(s_Off, function(p_A, p_B) return p_A.index < p_B.index end)

	return s_Off
end

---The weapon's lists of attachments. An op changes them here and m_SaveLists writes them, since every write of a
---reference makes WeaponRecords walk the weapon's records again.
local function m_Lists(p_Op, p_Data)
	local s_Customization = m_Check(p_Op:Get(p_Data, 'Customization'))
	local s_Lists = {}

	-- Grenades, knives and gadgets have no customization.
	if m_IsEmpty(s_Customization) then
		return s_Lists
	end

	local s_Table = m_Check(p_Op:Get(s_Customization, 'Customization'))

	for _, l_Part in ipairs(m_Check(p_Op:Get(s_Table, 'UnlockParts'))) do
		table.insert(s_Lists, { part = l_Part, unlocks = m_Check(p_Op:Get(l_Part, 'SelectableUnlocks')) })
	end

	return s_Lists
end

local function m_SaveLists(p_Op, p_Lists)
	for _, l_List in ipairs(p_Lists) do
		if l_List.changed then
			m_Check(p_Op:Set(l_List.part, 'SelectableUnlocks', l_List.unlocks))
		end
	end
end

local function m_IndexOf(p_List, p_Unlock)
	for i, l_Unlock in ipairs(p_List.unlocks) do
		if m_Same(l_Unlock, p_Unlock) then
			return i
		end
	end
end

---The list that has the unlock or that it was taken out of.
local function m_ListOf(p_Lists, p_Unlock, p_Note)
	for _, l_List in ipairs(p_Lists) do
		if m_IndexOf(l_List, p_Unlock) ~= nil or (p_Note ~= nil and m_Same(l_List.part, p_Note.part)) then
			return l_List
		end
	end

	m_Check(nil, 'This weapon does not have that attachment.')
end

---The note of an attachment, added when it has none. The list it is in becomes the weapon's own.
local function m_EnsureNote(p_Op, p_Weapon, p_Lists, p_Notes, p_Unlock)
	local s_Note = m_NoteOf(p_Notes, p_Unlock)

	if s_Note == nil then
		local s_List = m_ListOf(p_Lists, p_Unlock)

		if not s_List.isOwn then
			s_List.part = m_Check(p_Op:Own(p_Weapon, s_List.part))
			s_List.isOwn = true
		end

		s_Note = { unlock = p_Unlock, part = s_List.part, allowed = true, index = 0 }
		table.insert(p_Notes, s_Note)
	end

	return s_Note
end

local function m_SwitchOff(p_Lists, p_Notes, p_Note)
	local s_List = m_ListOf(p_Lists, p_Note.unlock, p_Note)
	local s_Index = m_Check(m_IndexOf(s_List, p_Note.unlock)) - 1
	table.remove(s_List.unlocks, s_Index + 1)
	s_List.changed = true

	for _, l_Off in ipairs(m_Off(p_Notes, s_List.part)) do
		if l_Off.index <= s_Index then
			s_Index = s_Index + 1
		end
	end

	p_Note.index, p_Note.allowed, p_Note.otherModel = s_Index, false, nil
end

local function m_SwitchOn(p_Lists, p_Notes, p_Note)
	local s_List = m_ListOf(p_Lists, p_Note.unlock, p_Note)
	local s_Index = p_Note.index

	for _, l_Off in ipairs(m_Off(p_Notes, s_List.part)) do
		if l_Off.index < p_Note.index then
			s_Index = s_Index - 1
		end
	end

	table.insert(s_List.unlocks, math.min(math.tointeger(s_Index), #s_List.unlocks) + 1, p_Note.unlock)
	s_List.changed = true
	p_Note.allowed, p_Note.otherModel = true, nil
end

-- ---------------------------------------------------------------------------------------------
-- Ops. p_Args.weapon is the weapon's unlock and p_Args.unlock the attachment's.

---@param p_Args table { weapon, unlock, allowed }
function WeaponAttachments:Allow(p_Op, p_Args)
	return m_Run(function()
		local s_Data = m_Data(p_Op, p_Args.weapon)
		local s_Notes = m_Notes(p_Op, p_Args.weapon)
		local s_Lists = m_Lists(p_Op, s_Data)
		local s_Note = m_EnsureNote(p_Op, p_Args.weapon, s_Lists, s_Notes, p_Args.unlock)

		if s_Note.allowed == (p_Args.allowed == true) then
			return
		elseif p_Args.allowed == true then
			m_SwitchOn(s_Lists, s_Notes, s_Note)
		else
			m_SwitchOff(s_Lists, s_Notes, s_Note)
		end

		m_SaveLists(p_Op, s_Lists)
		m_SaveNotes(p_Op, p_Args.weapon, s_Notes)
	end)
end

---Switches all attachments off.
---@param p_Args table { weapon }
function WeaponAttachments:TurnOff(p_Op, p_Args)
	return m_Run(function()
		local s_Data = m_Data(p_Op, p_Args.weapon)
		local s_Notes = m_Notes(p_Op, p_Args.weapon)
		local s_Lists = m_Lists(p_Op, s_Data)

		for _, l_List in ipairs(s_Lists) do
			while #l_List.unlocks > 0 do
				local s_Note = m_EnsureNote(p_Op, p_Args.weapon, s_Lists, s_Notes, l_List.unlocks[1])
				m_SwitchOff(s_Lists, s_Notes, s_Note)
			end
		end

		m_SaveLists(p_Op, s_Lists)
		m_SaveNotes(p_Op, p_Args.weapon, s_Notes)
	end)
end

---Settles the attachments that another held model switched off: they stay off until the author switches them on.
---@param p_Args table { weapon }
function WeaponAttachments:LeaveOff(p_Op, p_Args)
	return m_Run(function()
		local s_Notes = m_Notes(p_Op, p_Args.weapon)

		for _, l_Note in ipairs(s_Notes) do
			l_Note.otherModel = nil
		end

		m_SaveNotes(p_Op, p_Args.weapon, s_Notes)
	end)
end

local function m_CheckName(p_Notes, p_Name, p_Unlock)
	if type(p_Name) ~= 'string' or p_Name:match('%S') == nil then
		m_Check(nil, 'Give the attachment a name.')
	end

	for _, l_Note in ipairs(p_Notes) do
		if l_Note.name ~= nil and l_Note.name:lower() == p_Name:lower() and not m_Same(l_Note.unlock, p_Unlock) then
			m_Check(nil, 'This weapon already has an attachment with that name.')
		end
	end
end

---The unlocks of all attachments, the switched off ones included.
local function m_Unlocks(p_Lists, p_Notes)
	local s_Unlocks = {}

	for _, l_List in ipairs(p_Lists) do
		for _, l_Unlock in ipairs(l_List.unlocks) do
			table.insert(s_Unlocks, l_Unlock)
		end
	end

	for _, l_Note in ipairs(p_Notes) do
		if not l_Note.allowed then
			table.insert(s_Unlocks, l_Note.unlock)
		end
	end

	return s_Unlocks
end

---True for the entry of a launcher below the barrel. It names a weapon unlock (SoldierWeaponMultiUnlock).
local function m_IsLauncher(p_Op, p_Entry)
	return not m_IsEmpty(p_Entry.UnlockAsset) and p_Op:Type(p_Entry.UnlockAsset) == 'SoldierWeaponUnlockAsset'
end

---Adds the entry of an attachment. The later of two entries wins, and with the launcher in hand the attachments of the
---weapon count too. So the entries of the launchers stay behind it.
local function m_AddEntry(p_Op, p_Data, p_Unlock, p_Modifiers)
	local s_Index = nil

	for i, l_Entry in ipairs(m_Check(p_Op:Get(p_Data, 'WeaponModifierData'))) do
		if m_IsLauncher(p_Op, l_Entry) then
			s_Index = i - 1
			break
		end
	end

	m_Check(p_Op:Insert(p_Data, 'WeaponModifierData', { UnlockAsset = p_Unlock, Modifiers = p_Modifiers }, s_Index))
end

-- What a launcher fires without the modifier: field -> field of its primary fire. The game's launchers have their own
-- projectile, but no magazine, because no attachment of the game changes it.
local LAUNCHER_VALUES = {
	WeaponMagazineModifier = { MagazineCapacity = 'Ammo.MagazineCapacity', NumberOfMagazines = 'Ammo.NumberOfMagazines' },
	WeaponShotModifier = { InitialSpeed = 'Shot.InitialSpeed', NumberOfBulletsPerShell = 'Shot.NumberOfBulletsPerShell' },
}

---Gives each launcher its own values in a modifier of a type that an attachment changes.
local function m_KeepLaunchers(p_Op, p_Weapon, p_Data, p_Type)
	if LAUNCHER_VALUES[p_Type] == nil then
		return
	end

	local s_Entries = m_Check(p_Op:Get(p_Data, 'WeaponModifierData'))
	local s_IsChanged = false

	for _, l_Entry in ipairs(s_Entries) do
		local s_Firing = nil
		local s_HasOwn = not m_IsLauncher(p_Op, l_Entry)

		for _, l_Modifier in ipairs(s_HasOwn and {} or l_Entry.Modifiers) do
			local s_Type = p_Op:Type(l_Modifier)
			s_HasOwn = s_HasOwn or s_Type == p_Type

			if s_Type == 'WeaponFiringDataModifier' then
				s_Firing = p_Op:Get(l_Modifier, 'WeaponFiring')
			end
		end

		if not s_HasOwn and not m_IsEmpty(s_Firing) then
			local s_Primary = m_Check(p_Op:Get(s_Firing, 'PrimaryFire'))
			local s_New = m_Check(p_Op:New(p_Type, p_Data.partition, nil, p_Weapon.instance))

			for l_Field, l_Source in pairs(LAUNCHER_VALUES[p_Type]) do
				m_Check(p_Op:Set(s_New, l_Field, m_Check(p_Op:Get(s_Primary, l_Source))))
			end

			table.insert(l_Entry.Modifiers, s_New)
			s_IsChanged = true
		end
	end

	if s_IsChanged then
		m_Check(p_Op:Set(p_Data, 'WeaponModifierData', s_Entries))
	end
end

---Gives an unlock the socket objects of others. p_Objects is a list of { object, socket, shared }. A shared object stays
---the same record, such as a rail that several sights stand on.
local function m_AddSocket(p_Op, p_Weapon, p_Data, p_Unlock, p_Objects)
	if #p_Objects == 0 then
		return
	end

	local s_Socket = m_Check(p_Op:Copy(p_Objects[1].socket, nil, p_Weapon.instance))
	local s_Objects = {}
	local s_Placed = {}

	for _, l_Item in ipairs(p_Objects) do
		local s_Object = l_Item.object

		if not l_Item.shared then
			s_Object = m_Check(p_Op:Copy(l_Item.object, nil, p_Weapon.instance))

			local s_Transform = l_Item.transform or p_Op:Get(l_Item.object, 'Transform')

			if s_Transform ~= nil then
				table.insert(s_Placed, { object = s_Object, transform = s_Transform })
			end
		end

		table.insert(s_Objects, s_Object)
	end

	m_Check(p_Op:Set(s_Socket, 'UnlockAsset', p_Unlock))
	m_Check(p_Op:Set(s_Socket, 'AvailableObjects', s_Objects))
	m_Check(p_Op:Insert(p_Data, 'Sockets', s_Socket))

	for _, l_Item in ipairs(s_Placed) do
		m_SetTransform(p_Op, p_Weapon, p_Data, l_Item.object, l_Item.transform)
	end
end

---The objects of an unlock as m_AddSocket takes them.
local function m_ObjectsToCopy(p_Op, p_Data, p_Notes, p_Unlock)
	local s_Uses, s_ByUnlock = m_ObjectUses(p_Op, p_Data, m_Unlocks(m_Lists(p_Op, p_Data), p_Notes))
	local s_Objects = s_ByUnlock[tostring(p_Unlock.instance):lower()] or {}

	for _, l_Item in ipairs(s_Objects) do
		l_Item.shared = s_Uses[l_Item.object.instance] > 1
	end

	return s_Objects
end

---@param p_Args table { weapon, name, part, copyOf (unlock) or model (unlock whose model it gets, or nil) }
function WeaponAttachments:Create(p_Op, p_Args)
	return m_Run(function()
		local s_Weapon = p_Args.weapon
		local s_Data = m_Data(p_Op, s_Weapon)
		local s_Notes = m_Notes(p_Op, s_Weapon)
		m_CheckName(s_Notes, p_Args.name)

		local s_Part = m_Check(p_Op:Own(s_Weapon, p_Args.part))
		local s_Count = #m_Check(p_Op:Get(s_Part, 'SelectableUnlocks'))
		local s_Source = p_Args.copyOf or m_Check(p_Op:Get(s_Part, 'SelectableUnlocks'))[1]
		m_Check(s_Source, 'This group has no attachment to start from.')

		local s_Name = m_Check(p_Op:Get(s_Weapon, 'Name')) .. '/' .. p_Args.name
		local s_Unlock = m_Check(p_Op:Copy(s_Source, 'New attachment ' .. p_Args.name, s_Weapon.instance))
		m_Check(p_Op:Set(s_Unlock, 'Name', s_Name))
		m_Check(p_Op:Set(s_Unlock, 'DebugUnlockId', p_Args.name))
		m_Check(p_Op:Set(s_Unlock, 'Identifier', GameplayEdits.HashString(s_Name)))

		if p_Args.copyOf ~= nil then
			m_AddSocket(p_Op, s_Weapon, s_Data, s_Unlock, m_ObjectsToCopy(p_Op, s_Data, s_Notes, p_Args.copyOf))

			local s_Modifiers = {}

			for _, l_Entry in ipairs(m_Check(p_Op:Get(s_Data, 'WeaponModifierData'))) do
				if m_Same(l_Entry.UnlockAsset, p_Args.copyOf) then
					for _, l_Modifier in ipairs(l_Entry.Modifiers) do
						table.insert(s_Modifiers, m_Check(p_Op:Copy(l_Modifier, nil, s_Weapon.instance)))
					end
				end
			end

			if #s_Modifiers > 0 then
				m_AddEntry(p_Op, s_Data, s_Unlock, s_Modifiers)

				for _, l_Modifier in ipairs(s_Modifiers) do
					m_KeepLaunchers(p_Op, s_Weapon, s_Data, p_Op:Type(l_Modifier))
				end
			end

			for _, l_Sway in ipairs(m_Sways(p_Op, s_Weapon, s_Data)) do
				for _, l_Found in ipairs(m_SwayModifiers(p_Op, l_Sway, p_Args.copyOf)) do
					local s_Modifier = m_Check(p_Op:Copy(l_Found.modifier, nil, s_Weapon.instance))
					m_Check(p_Op:Set(s_Modifier, 'UnlockAsset', s_Unlock))
					m_Check(p_Op:Insert(m_Check(p_Op:Own(s_Weapon, l_Sway)), 'Modifiers', s_Modifier))
				end
			end
		elseif p_Args.model ~= nil then
			m_AddSocket(p_Op, s_Weapon, s_Data, s_Unlock, m_ObjectsToCopy(p_Op, s_Data, s_Notes, p_Args.model))
		end

		m_Check(p_Op:Insert(s_Part, 'SelectableUnlocks', s_Unlock))
		table.insert(s_Notes, { unlock = s_Unlock, part = s_Part, name = p_Args.name, custom = true, allowed = true,
			index = s_Count + #m_Off(s_Notes, s_Part) })
		m_SaveNotes(p_Op, s_Weapon, s_Notes)

		return { unlock = s_Unlock }
	end)
end

local function m_CustomNote(p_Notes, p_Unlock)
	local s_Note, s_Index = m_NoteOf(p_Notes, p_Unlock)

	if s_Note == nil or not s_Note.custom then
		m_Check(nil, 'Only an attachment that was made for this weapon can be renamed or removed.')
	end

	return s_Note, s_Index
end

---@param p_Args table { weapon, unlock, name }
function WeaponAttachments:Rename(p_Op, p_Args)
	return m_Run(function()
		local s_Notes = m_Notes(p_Op, p_Args.weapon)
		local s_Note = m_CustomNote(s_Notes, p_Args.unlock)
		m_CheckName(s_Notes, p_Args.name, p_Args.unlock)
		s_Note.name = p_Args.name
		m_SaveNotes(p_Op, p_Args.weapon, s_Notes)
	end)
end

---Another socket than p_Socket shows the object too.
local function m_IsShared(p_Op, p_Data, p_Object, p_Socket)
	for _, l_Socket in ipairs(m_Check(p_Op:Get(p_Data, 'Sockets'))) do
		if not m_Same(l_Socket, p_Socket) and p_Op:Find(l_Socket, 'AvailableObjects', p_Object) ~= nil then
			return true
		end
	end

	return false
end

---Takes the sockets of an attachment made for this weapon off it. The dropped weapon's list keeps the objects that other
---sockets use.
local function m_RemoveSockets(p_Op, p_Data, p_Unlock)
	for _, l_Socket in ipairs(m_Sockets(p_Op, p_Data, p_Unlock)) do
		for _, l_Object in ipairs(m_Check(p_Op:Get(l_Socket, 'AvailableObjects'))) do
			if GameplayEdits:EntryOf(l_Object.instance) ~= nil and not m_IsShared(p_Op, p_Data, l_Object, l_Socket) then
				for i = 0, #m_Check(p_Op:Get(p_Data, 'WeaponStates')) - 1 do
					local s_Field = 'WeaponStates[' .. i .. '].Mesh3pRigidMeshSocketObjectTransforms'
					local s_Index = p_Op:Find(p_Data, s_Field, { SocketObject = l_Object })

					if s_Index ~= nil then
						m_Check(p_Op:Remove(p_Data, s_Field, s_Index))
					end
				end
			end
		end

		m_Check(p_Op:Remove(p_Data, 'Sockets', m_Check(p_Op:Find(p_Data, 'Sockets', l_Socket))))
	end
end

---@param p_Args table { weapon, unlock }
function WeaponAttachments:Remove(p_Op, p_Args)
	return m_Run(function()
		local s_Data = m_Data(p_Op, p_Args.weapon)
		local s_Notes = m_Notes(p_Op, p_Args.weapon)
		local s_Note, s_NoteIndex = m_CustomNote(s_Notes, p_Args.unlock)

		if s_Note.allowed then
			local s_Lists = m_Lists(p_Op, s_Data)
			m_SwitchOff(s_Lists, s_Notes, s_Note)
			m_SaveLists(p_Op, s_Lists)
		end

		m_RemoveSockets(p_Op, s_Data, p_Args.unlock)

		local s_Entry = p_Op:Find(s_Data, 'WeaponModifierData', { UnlockAsset = p_Args.unlock })

		if s_Entry ~= nil then
			m_Check(p_Op:Remove(s_Data, 'WeaponModifierData', s_Entry))
		end

		self:RemoveSway(p_Op, p_Args.weapon, s_Data, p_Args.unlock)
		table.remove(s_Notes, s_NoteIndex)

		for _, l_Off in ipairs(m_Off(s_Notes, s_Note.part)) do
			if l_Off.index > s_Note.index then
				l_Off.index = l_Off.index - 1
			end
		end

		m_SaveNotes(p_Op, p_Args.weapon, s_Notes)
	end)
end

---Remembers the transforms on the models the weapon had before, which moving the attachment here would lose.
local function m_KeepPlaces(p_Op, p_Data, p_Unlocks, p_Note)
	if p_Note.moved then
		return
	end

	p_Note.moved = true

	if p_Note.places == nil then
		return
	end

	local s_Objects = m_ObjectsByUnlock(p_Op, p_Data, p_Unlocks)[p_Note.unlock.instance]

	for _, l_Place in pairs(p_Note.places) do
		l_Place.transforms = l_Place.transforms or s_Objects
	end
end

---Gives the attachment its own copy of every rigid object that other attachments show too, such as the mount of a sight.
local function m_SeparateObjects(p_Op, p_Weapon, p_Data, p_Notes, p_Unlock)
	local s_Copies = {}

	for _, l_Item in ipairs(m_ObjectsToCopy(p_Op, p_Data, p_Notes, p_Unlock)) do
		local s_Transform = l_Item.shared and p_Op:Get(l_Item.object, 'Transform') or nil

		if s_Transform ~= nil then
			local s_Copy = s_Copies[l_Item.object.instance] or m_Check(p_Op:Copy(l_Item.object, nil, p_Weapon.instance))
			s_Copies[l_Item.object.instance] = s_Copy

			local s_Socket = m_Check(p_Op:Own(p_Weapon, l_Item.socket))
			local s_Index = m_Check(p_Op:Find(s_Socket, 'AvailableObjects', l_Item.object))
			m_Check(p_Op:Set(s_Socket, 'AvailableObjects[' .. s_Index .. ']', s_Copy))
			m_SetTransform(p_Op, p_Weapon, p_Data, s_Copy, s_Transform)
		end
	end
end

---The object that the attachment has in place of p_Object. The caller can still name the one that others show too.
local function m_OwnObject(p_Op, p_Data, p_Unlock, p_Object)
	local s_Instance = tostring(p_Object.instance):lower()
	local s_Copy = nil

	for _, l_Socket in ipairs(m_Sockets(p_Op, p_Data, p_Unlock)) do
		for _, l_Object in ipairs(m_Check(p_Op:Get(l_Socket, 'AvailableObjects'))) do
			if l_Object.instance == s_Instance then
				return l_Object
			elseif GameplayEdits:IsCopyOf(l_Object.instance, s_Instance) then
				s_Copy = l_Object
			end
		end
	end

	return m_Check(s_Copy, 'The attachment does not show this object.')
end

---Moves the attachment. An attachment that was off because of another model is switched on, also without objects, which
---means that it stays where it is.
---@param p_Args table { weapon, unlock, objects = { { object, transform } } }
function WeaponAttachments:Place(p_Op, p_Args)
	return m_Run(function()
		local s_Data = m_Data(p_Op, p_Args.weapon)
		local s_Notes = m_Notes(p_Op, p_Args.weapon)
		local s_Lists = m_Lists(p_Op, s_Data)
		local s_Note = m_EnsureNote(p_Op, p_Args.weapon, s_Lists, s_Notes, p_Args.unlock)

		if #p_Args.objects > 0 then
			m_SeparateObjects(p_Op, p_Args.weapon, s_Data, s_Notes, p_Args.unlock)
			m_KeepPlaces(p_Op, s_Data, m_Unlocks(s_Lists, s_Notes), s_Note)
		end

		for _, l_Item in ipairs(p_Args.objects) do
			m_SetTransform(p_Op, p_Args.weapon, s_Data, m_OwnObject(p_Op, s_Data, p_Args.unlock, l_Item.object), l_Item.transform)
		end

		if s_Note.otherModel then
			m_SwitchOn(s_Lists, s_Notes, s_Note)
			m_SaveLists(p_Op, s_Lists)
		end

		m_SaveNotes(p_Op, p_Args.weapon, s_Notes)

		return { copied = p_Op.m_Copied }
	end)
end

---Shows the model of another attachment of the weapon where that one has it, or no model.
---@param p_Args table { weapon, unlock, model (unlock) or nil }
function WeaponAttachments:SetModel(p_Op, p_Args)
	return m_Run(function()
		local s_Data = m_Data(p_Op, p_Args.weapon)
		local s_Notes = m_Notes(p_Op, p_Args.weapon)
		m_CustomNote(s_Notes, p_Args.unlock)

		local s_Objects = p_Args.model ~= nil and m_ObjectsToCopy(p_Op, s_Data, s_Notes, p_Args.model) or {}
		m_RemoveSockets(p_Op, s_Data, p_Args.unlock)
		m_AddSocket(p_Op, p_Args.weapon, s_Data, p_Args.unlock, s_Objects)
	end)
end

---The attachment's modifier of a type that this weapon alone uses, made when p_Create is set.
local function m_Modifier(p_Op, p_Weapon, p_Data, p_Unlock, p_Type, p_Create)
	local s_EntryIndex = nil

	for i, l_Entry in ipairs(m_Check(p_Op:Get(p_Data, 'WeaponModifierData'))) do
		if m_Same(l_Entry.UnlockAsset, p_Unlock) then
			s_EntryIndex = i - 1

			for j, l_Modifier in ipairs(l_Entry.Modifiers) do
				if m_Check(p_Op:Type(l_Modifier)) == p_Type then
					return m_Check(p_Op:Own(p_Weapon, l_Modifier)), s_EntryIndex, j - 1
				end
			end
		end
	end

	if not p_Create then
		return nil
	end

	local s_Modifier = m_Check(p_Op:New(p_Type, p_Data.partition, nil, p_Weapon.instance))

	if s_EntryIndex ~= nil then
		m_Check(p_Op:Insert(p_Data, 'WeaponModifierData[' .. s_EntryIndex .. '].Modifiers', s_Modifier))
	else
		m_AddEntry(p_Op, p_Data, p_Unlock, { s_Modifier })
	end

	m_KeepLaunchers(p_Op, p_Weapon, p_Data, p_Type)

	return s_Modifier
end

---Sets factors in every stance of the attachment's sway modifiers. Each sway of the weapon has one, made here if needed.
---@param p_Values table field of a stance -> factor
local function m_SetSwayFactors(p_Op, p_Weapon, p_Data, p_Unlock, p_Values)
	for _, l_Sway in ipairs(m_Sways(p_Op, p_Weapon, p_Data)) do
		local s_Found = nil

		for _, l_Found in ipairs(m_SwayModifiers(p_Op, l_Sway, p_Unlock)) do
			s_Found = m_Check(p_Op:Own(p_Weapon, l_Found.modifier))
		end

		for l_Factor, l_Value in pairs(s_Found ~= nil and p_Values or {}) do
			for _, l_Stance in ipairs(STANCES) do
				m_Check(p_Op:Set(s_Found, l_Stance .. '.' .. l_Factor, l_Value))
			end
		end

		if s_Found == nil then
			local s_Sway = m_Check(p_Op:Own(p_Weapon, l_Sway))
			s_Found = m_Check(p_Op:New('GunSwayModifierData', s_Sway.partition, nil, p_Weapon.instance))
			m_Check(p_Op:Set(s_Found, 'UnlockAsset', p_Unlock))

			for _, l_Stance in ipairs(STANCES) do
				local s_Factors = m_Check(p_Op:Get(s_Found, l_Stance))

				for _, l_Factor in ipairs(SWAY_FACTORS) do
					local s_Group, s_Name = l_Factor:match('^(%w+)%.(%w+)$')
					local s_Holder = s_Group and s_Factors[s_Group] or s_Factors
					s_Holder[s_Name or l_Factor] = p_Values[l_Factor] or 1
				end

				-- One write for the stance. A write for each factor takes seconds.
				m_Check(p_Op:Set(s_Found, l_Stance, s_Factors))
			end

			m_Check(p_Op:Insert(s_Sway, 'Modifiers', s_Found))
		end
	end
end

function WeaponAttachments:RemoveSway(p_Op, p_Weapon, p_Data, p_Unlock)
	for _, l_Sway in ipairs(m_Sways(p_Op, p_Weapon, p_Data)) do
		local s_Found = m_SwayModifiers(p_Op, l_Sway, p_Unlock)[1]

		if s_Found ~= nil then
			m_Check(p_Op:Remove(m_Check(p_Op:Own(p_Weapon, l_Sway)), 'Modifiers', s_Found.index))
		end
	end
end

---Sets fields of one modifier of the attachment, or removes the modifier without values.
---GunSwayModifierData takes factors, which go into every stance.
---@param p_Args table { weapon, unlock, modifier (type), values = { [field] = value } or nil, start = { [field] = value }
---or nil, which only a new modifier gets }
function WeaponAttachments:Change(p_Op, p_Args)
	return m_Run(function()
		local s_Data = m_Data(p_Op, p_Args.weapon)
		local s_HasValues = type(p_Args.values) == 'table' and next(p_Args.values) ~= nil

		if p_Args.modifier == 'GunSwayModifierData' then
			if not s_HasValues then
				self:RemoveSway(p_Op, p_Args.weapon, s_Data, p_Args.unlock)
				return
			end

			m_SetSwayFactors(p_Op, p_Args.weapon, s_Data, p_Args.unlock, p_Args.values)
			return
		end

		if not MODIFIERS[p_Args.modifier] then
			m_Check(nil, 'An attachment cannot change that.')
		end

		local s_Modifier, s_Entry, s_Index = m_Modifier(p_Op, p_Args.weapon, s_Data, p_Args.unlock, p_Args.modifier, s_HasValues)

		if s_HasValues then
			-- m_Modifier gives no place for a new one.
			for l_Field, l_Value in pairs(s_Entry == nil and p_Args.start or {}) do
				if p_Args.values[l_Field] == nil then
					m_Check(p_Op:Set(s_Modifier, l_Field, l_Value))
				end
			end

			for l_Field, l_Value in pairs(p_Args.values) do
				m_Check(p_Op:Set(s_Modifier, l_Field, l_Value))
			end
		elseif s_Modifier ~= nil then
			m_Check(p_Op:Remove(s_Data, 'WeaponModifierData[' .. s_Entry .. '].Modifiers', s_Index))
		end
	end)
end

-- The modifiers that replace the projectile or the launch speed of the weapon. A WeaponFiringDataModifier stays: it
-- belongs to a kind of ammunition that the player chooses, such as slugs.
local AMMUNITION_MODIFIERS = { WeaponProjectileModifier = true, WeaponShotModifier = true }

---Makes the weapon fire its own ammunition with these attachments on.
---@param p_Args table { weapon, unlocks }
function WeaponAttachments:UseWeaponAmmunition(p_Op, p_Args)
	return m_Run(function()
		local s_Data = m_Data(p_Op, p_Args.weapon)

		for i, l_Entry in ipairs(m_Check(p_Op:Get(s_Data, 'WeaponModifierData'))) do
			if m_IndexOf(p_Args, l_Entry.UnlockAsset) ~= nil then
				local s_Kept = {}

				for _, l_Modifier in ipairs(l_Entry.Modifiers) do
					if not AMMUNITION_MODIFIERS[p_Op:Type(l_Modifier)] then
						table.insert(s_Kept, l_Modifier)
					end
				end

				if #s_Kept < #l_Entry.Modifiers then
					m_Check(p_Op:Set(s_Data, 'WeaponModifierData[' .. (i - 1) .. '].Modifiers', s_Kept))
				end
			end
		end
	end)
end

---Sets the world field of view while aiming with the attachment. Sights share their aiming records, so the attachment
---gets its own.
---@param p_Args table { weapon, unlock, fieldOfView }
function WeaponAttachments:Zoom(p_Op, p_Args)
	return m_Run(function()
		local s_Data = m_Data(p_Op, p_Args.weapon)
		local s_Notes = m_Notes(p_Op, p_Args.weapon)
		local s_Note = m_EnsureNote(p_Op, p_Args.weapon, m_Lists(p_Op, s_Data), s_Notes, p_Args.unlock)
		local s_Modifier = m_Modifier(p_Op, p_Args.weapon, s_Data, p_Args.unlock, 'WeaponAimingSimulationModifier', true)
		local s_Aiming = m_Check(p_Op:Get(s_Modifier, 'AimingController'))

		if m_IsEmpty(s_Aiming) then
			s_Aiming = m_Check(p_Op:Get(s_Data, 'AimingController'))
		end

		if not m_Same(s_Note.aiming, s_Aiming) then
			s_Aiming = m_Check(p_Op:Copy(s_Aiming, nil, p_Args.weapon.instance))

			local s_Levels = m_Check(p_Op:Get(s_Aiming, 'ZoomLevels'))
			local s_Level = m_Check(p_Op:Copy(m_Check(s_Levels[#s_Levels], 'The aiming settings have no zoom level.'), nil,
				p_Args.weapon.instance))
			m_Check(p_Op:Set(s_Aiming, 'ZoomLevels[' .. (#s_Levels - 1) .. ']', s_Level))
			m_Check(p_Op:Set(s_Modifier, 'AimingController', s_Aiming))
			s_Note.aiming = s_Aiming
		end

		local s_Levels = m_Check(p_Op:Get(s_Aiming, 'ZoomLevels'))
		m_Check(p_Op:Set(s_Levels[#s_Levels], 'FieldOfView', p_Args.fieldOfView))
		m_SaveNotes(p_Op, p_Args.weapon, s_Notes)
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Held model

---Switches the attachments over to another held model. Call it in the op that sets the model, before the change: it
---reads the old model from the weapon. Attachments without a visible model stay on. The others come back as the author
---left them on that model, or are switched off until the author places them.
---@param p_Weapon table the weapon's unlock
---@param p_Model string the guid of the new first person mesh
---@return table|nil result, string|nil error
function WeaponAttachments:ModelChanges(p_Op, p_Weapon, p_Model)
	return m_Run(function()
		local s_Data = m_Data(p_Op, p_Weapon)
		local s_Old = m_ModelKey(p_Op, s_Data)
		local s_New = tostring(p_Model):lower()

		if s_Old == s_New then
			return
		end

		local s_Notes = m_Notes(p_Op, p_Weapon)
		local s_Lists = m_Lists(p_Op, s_Data)
		local s_Unlocks = m_Unlocks(s_Lists, s_Notes)
		local s_ObjectsByUnlock = m_ObjectsByUnlock(p_Op, s_Data, s_Unlocks)

		for _, l_Unlock in ipairs(s_Unlocks) do
			local s_Objects = s_ObjectsByUnlock[l_Unlock.instance]

			if s_Objects ~= nil then
				local s_Note = m_EnsureNote(p_Op, p_Weapon, s_Lists, s_Notes, l_Unlock)
				s_Note.places = s_Note.places or {}

				if not s_Note.otherModel then
					s_Note.places[s_Old] = { allowed = s_Note.allowed, transforms = s_Note.moved and s_Objects or nil }
				end

				local s_Place = s_Note.places[s_New]

				for _, l_Item in ipairs(s_Place and s_Place.transforms or {}) do
					m_SetTransform(p_Op, p_Weapon, s_Data, l_Item.object, l_Item.transform)
				end

				local s_Allowed = s_Place ~= nil and s_Place.allowed

				if s_Allowed and not s_Note.allowed then
					m_SwitchOn(s_Lists, s_Notes, s_Note)
				elseif not s_Allowed and s_Note.allowed then
					m_SwitchOff(s_Lists, s_Notes, s_Note)
				end

				s_Note.otherModel = s_Place == nil or nil
				s_Note.places[s_New] = nil
			end
		end

		m_SaveLists(p_Op, s_Lists)
		m_SaveNotes(p_Op, p_Weapon, s_Notes)
	end)
end

---A new version of a held model came in: the places the author left on the earlier versions count for it.
---@param p_Note table the note of a weapon, which this changes
---@param p_Old table the guids of the first person meshes of the earlier versions, as keys
---@param p_New string the guid of the new one
---@return boolean changed
function WeaponAttachments:ModelReplaced(p_Note, p_Old, p_New)
	local s_Changed = false

	for _, l_Attachment in ipairs(p_Note) do
		for l_Model, l_Place in pairs(l_Attachment.places or {}) do
			if p_Old[l_Model] then
				l_Attachment.places[l_Model] = nil
				l_Attachment.places[p_New] = l_Place
				s_Changed = true
				break
			end
		end
	end

	return s_Changed
end

WeaponAttachments = WeaponAttachments()

return WeaponAttachments
