---@class WeaponAttachments
---The attachments of a weapon: which ones players can pick, new ones, where they sit and what they change.
---
---An attachment is an unlock in a list of the weapon's customization table. What it does is found by that unlock: the
---SocketData whose objects it shows, the WeaponModifierData entry and the GunSwayModifierData of the weapon's sway. A
---switched off attachment is only out of the list, so the rest of it stays.
---
---The note '@attachments' of the weapon lists the attachments this file made, switched off or placed: { unlock, part, name,
---custom, allowed, otherModel, index, moved, places, menu, isBlank, files, reticle, lens }. index is the place in the list with the
---switched off ones in it. An attachment that is in no list has no part. places has { allowed, transforms } by held model,
---for the models the weapon does not have now. A held model's key is the guid of its first person mesh. menu is what the deployment screen shows, as WeaponLoadouts has it
---for weapons. isBlank marks one that does not come from an attachment of the game. files is the blueprint name of the
---game's weapon whose bundle has the first person model, for a model of another weapon. reticle is the picture of
---setReticle: { file, color }. lens makes a sight magnify only inside its lens, see ScopeLens.
WeaponAttachments = class 'WeaponAttachments'

local AssetFactory = require '__shared/Modules/AssetFactory'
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

-- The list of each type in the customization table. The game's menu, the saved choice and the deployment message know the
-- lists by their position. The third one of a shotgun has ammunition, and its barrels are in the second.
local LISTS = { Sight = 1, Accessory = 2, Barrel = 3, Ammunition = 3, Camouflage = 4 }

-- What the game puts into a list for no attachment.
local EMPTY = {
	{ partition = '6d3830f2-3528-11e0-b502-b15f9292c9b8', instance = 'a1ad1762-c856-f5d7-66b5-5e485460d3df' },
	{ partition = '57ce9fb1-3528-11e0-b502-b15f9292c9b8', instance = 'c6f8e97b-a579-263f-c9f6-38397f7706a0' },
	{ partition = '619781b1-3528-11e0-b502-b15f9292c9b8', instance = 'bbb62e4a-4f15-29f6-0c5c-bab1609b0636' },
	{ partition = '1667d6af-7996-11e1-9f39-9e1ce599c097', instance = '90da90c5-2ed3-4cac-a01e-8e5e75145945' },
}

-- NoSecondaryRail, DefaultCamo and 12gBuckshot, which stands for the shells of a shotgun, and those of EMPTY.
local IS_EMPTY = {
	['cbcb9523-d315-4974-842e-03f8be3998a9'] = true,
	['7de14177-6868-59b2-06b5-3c9aa2610eec'] = true,
	['f2d71573-79f6-47ff-adc4-305c24adf81f'] = true,
}

for _, l_Unlock in ipairs(EMPTY) do
	IS_EMPTY[l_Unlock.instance] = true
end

function WeaponAttachments:__init()
	GameplayEdits:AddOp('otherAttachments', function(...) return self:Others(...) end, true)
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
	GameplayEdits:AddOp('aimAttachment', function(...) return self:Aim(...) end)
	GameplayEdits:AddOp('importReticle', function(...) return self:ImportReticle(...) end, true)
	GameplayEdits:AddOp('setReticle', function(...) return self:SetReticle(...) end)
	GameplayEdits:AddOp('removeReticle', function(...) return self:RemoveReticle(...) end)
	GameplayEdits:AddOp('setScopeLens', function(...) return self:SetScopeLens(...) end)
	GameplayEdits:AddOp('firstAttachment', function(...) return self:PutFirst(...) end)
	GameplayEdits:AddOp('extraAttachment', function(...) return self:SetExtra(...) end)
	GameplayEdits:AddOp('attachmentMenu', function(...) return self:SetMenu(...) end)
end

local function m_Same(p_A, p_B)
	return p_A ~= nil and EbxEdits.SameValue(p_A, p_B)
end

local function m_IsEmpty(p_Reference)
	return p_Reference == nil or EbxEdits.IsNullReference(p_Reference)
end

-- Whether the author changed a record, or one that it is a copy of.
local function m_IsAuthored(p_Record)
	return #GameplayEdits:EffectiveChanges(p_Record.instance, {}) > 0
end

-- Stops the handler. GameplayEdits takes back what it did and shows the reason.
local function m_Check(p_Result, p_Error)
	if p_Result == nil then
		error({ reason = p_Error or 'The weapon data couldn\'t be changed.' }, 0)
	end

	return p_Result
end

local m_Run = GameplayOp.RunSteps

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

---The objects that sockets show, as a list of { object, socket }.
local function m_ObjectsOf(p_Op, p_Sockets)
	local s_Objects = {}

	for _, l_Socket in ipairs(p_Sockets) do
		for _, l_Object in ipairs(m_Check(p_Op:Get(l_Socket, 'AvailableObjects'))) do
			table.insert(s_Objects, { object = l_Object, socket = l_Socket })
		end
	end

	return s_Objects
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
	local s_Before = m_Check(p_Op:Get(s_Object, 'Transform'))
	local s_Followers = {}

	for l_Instance, l_Copy in pairs(GameplayEdits.m_Copies) do
		if l_Copy.source == s_Object.instance and not GameplayEdits:IsOverridden(l_Instance, 'Transform') then
			table.insert(s_Followers, GameplayEdits:CopyReference(l_Instance))
		end
	end

	m_Check(p_Op:Set(s_Object, 'Transform', p_Transform))

	-- Another attachment or weapon that was made from this one stays as it is.
	for _, l_Follower in ipairs(s_Followers) do
		m_Check(p_Op:Set(l_Follower, 'Transform', s_Before))
	end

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
---reference makes GameplayRecords walk the weapon's records again.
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

local function m_IndexOf(p_Unlocks, p_Unlock)
	for i, l_Unlock in ipairs(p_Unlocks) do
		if m_Same(l_Unlock, p_Unlock) then
			return i
		end
	end
end

---The list that has the unlock or that it was taken out of. None has the attachment that comes with a variant of a pistol.
---@return table|nil list
local function m_FindList(p_Lists, p_Unlock, p_Note)
	for _, l_List in ipairs(p_Lists) do
		if m_IndexOf(l_List.unlocks, p_Unlock) ~= nil or (p_Note ~= nil and m_Same(l_List.part, p_Note.part)) then
			return l_List
		end
	end
end

local function m_ListOf(p_Lists, p_Unlock, p_Note)
	return m_Check(m_FindList(p_Lists, p_Unlock, p_Note), 'This weapon doesn\'t have that attachment.')
end

---The note of an attachment, added when it has none. The list it is in becomes the weapon's own.
local function m_EnsureNote(p_Op, p_Weapon, p_Lists, p_Notes, p_Unlock)
	local s_Note = m_NoteOf(p_Notes, p_Unlock)

	if s_Note == nil then
		local s_List = m_FindList(p_Lists, p_Unlock)

		if s_List ~= nil and not s_List.isOwn then
			s_List.part = m_Check(p_Op:Own(p_Weapon, s_List.part))
			s_List.isOwn = true
		end

		s_Note = { unlock = p_Unlock, part = s_List and s_List.part, allowed = true, index = 0 }
		table.insert(p_Notes, s_Note)
	end

	return s_Note
end

local function m_SwitchOff(p_Lists, p_Notes, p_Note)
	local s_List = m_ListOf(p_Lists, p_Note.unlock, p_Note)
	local s_Index = m_Check(m_IndexOf(s_List.unlocks, p_Note.unlock)) - 1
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

local function m_NewObject(p_Op, p_Weapon, p_Data, p_Model)
	local s_Type = p_Model.place ~= nil and 'WeaponRegularSocketObjectData' or 'WeaponSkinnedSocketObjectData'
	local s_Object = m_Check(p_Op:New(s_Type, p_Data.partition, nil, p_Weapon.instance))

	for _, l_Field in ipairs({ 'Asset1p', 'Asset1pzoom', 'Asset3p' }) do
		m_Check(p_Op:Set(s_Object, l_Field, { partition = p_Model.partition, instance = p_Model.instance }))
	end

	return s_Object
end

---Gives an unlock the socket objects of others. p_Objects is a list of { object, socket, shared, transform }. A shared
---object stays the same record, such as a rail that several sights stand on. They all follow the bone of the first socket.
---@return table|nil socket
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

	return s_Socket
end

-- The root joint of every weapon. Rigid objects are placed relative to it.
local WEAPON_ROOT = 'Wep_Root'

---Gives an unlock a socket with one object.
---@param p_Bone string|nil the root of the weapon when nil
local function m_AddObject(p_Op, p_Weapon, p_Data, p_Unlock, p_Object, p_Bone)
	local s_Socket = m_Check(p_Op:New('SocketData', p_Data.partition, nil, p_Weapon.instance))
	m_Check(p_Op:Set(s_Socket, 'BoneName', p_Bone or WEAPON_ROOT))
	m_Check(p_Op:Set(s_Socket, 'UnlockAsset', p_Unlock))
	m_Check(p_Op:Set(s_Socket, 'AvailableObjects', { p_Object }))
	m_Check(p_Op:Insert(p_Data, 'Sockets', s_Socket))
end

---Gives the note of an attachment what comes with the model of another one: the own picture of its reticle and its lens.
local function m_CopySight(p_Note, p_Notes, p_Unlock)
	local s_Source = m_NoteOf(p_Notes, p_Unlock) or {}

	p_Note.reticle = s_Source.reticle
	p_Note.lens = s_Source.lens
end

---The objects of attachments as m_AddSocket takes them, by the guid of the unlock.
---@param p_Unlocks table[] all of the weapon that count for what is shared
local function m_AllObjects(p_Op, p_Data, p_Unlocks)
	local s_Uses, s_ByUnlock = m_ObjectUses(p_Op, p_Data, p_Unlocks)

	for _, l_Objects in pairs(s_ByUnlock) do
		for _, l_Item in ipairs(l_Objects) do
			l_Item.shared = s_Uses[l_Item.object.instance] > 1
		end
	end

	return s_ByUnlock
end

-- AI_Torch and AI_GuardLight show the light of the weapon's own attachment.
local function m_IsForBots(p_Name)
	return p_Name:match('/AI_') ~= nil
end

---The unlocks with a model on the weapon and those in its lists. The game's pistols have a suppressor, a laser and a light
---that no list has. The players get them as weapons of their own.
local function m_Shown(p_Op, p_Data, p_Notes)
	local s_Unlocks = m_Unlocks(m_Lists(p_Op, p_Data), p_Notes)

	for _, l_Socket in ipairs(m_Check(p_Op:Get(p_Data, 'Sockets'))) do
		local s_Unlock = m_Check(p_Op:Get(l_Socket, 'UnlockAsset'))

		if not m_IsEmpty(s_Unlock) and m_IndexOf(s_Unlocks, s_Unlock) == nil and
			not m_IsForBots(m_Check(p_Op:Get(s_Unlock, 'Name'))) then
			table.insert(s_Unlocks, s_Unlock)
		end
	end

	return s_Unlocks
end

local function m_ObjectsToCopy(p_Op, p_Data, p_Notes, p_Unlock)
	return m_AllObjects(p_Op, p_Data, m_Shown(p_Op, p_Data, p_Notes))[tostring(p_Unlock.instance):lower()] or {}
end

---Gives an attachment copies of modifiers.
local function m_CopyModifiers(p_Op, p_Weapon, p_Data, p_Unlock, p_Modifiers)
	local s_Copies = {}

	for _, l_Modifier in ipairs(p_Modifiers) do
		table.insert(s_Copies, m_Check(p_Op:Copy(l_Modifier, nil, p_Weapon.instance)))
	end

	if #s_Copies == 0 then
		return
	end

	m_AddEntry(p_Op, p_Data, p_Unlock, s_Copies)

	for _, l_Modifier in ipairs(s_Copies) do
		local s_Type = p_Op:Type(l_Modifier)
		m_KeepLaunchers(p_Op, p_Weapon, p_Data, s_Type)

		if s_Type == 'WeaponSoundModifier' then
			m_Check(WeaponSounds:Keep(p_Op, p_Weapon, l_Modifier, 'Sound'))
		end
	end
end

---Gives an attachment copies of sway modifiers in one sway record of the weapon.
---@param p_Modifiers table[] as m_SwayModifiers gives them
local function m_CopySway(p_Op, p_Weapon, p_Sway, p_Unlock, p_Modifiers)
	for _, l_Found in ipairs(p_Modifiers) do
		local s_Modifier = m_Check(p_Op:Copy(l_Found.modifier, nil, p_Weapon.instance))
		m_Check(p_Op:Set(s_Modifier, 'UnlockAsset', p_Unlock))
		m_Check(p_Op:Insert(m_Check(p_Op:Own(p_Weapon, p_Sway)), 'Modifiers', s_Modifier))
	end
end

---The modifiers of an attachment in the order of the weapon's entries.
local function m_ModifiersOf(p_Op, p_Data, p_Unlock)
	local s_Modifiers = {}

	for _, l_Entry in ipairs(m_Check(p_Op:Get(p_Data, 'WeaponModifierData'))) do
		if m_Same(l_Entry.UnlockAsset, p_Unlock) then
			for _, l_Modifier in ipairs(l_Entry.Modifiers) do
				table.insert(s_Modifiers, l_Modifier)
			end
		end
	end

	return s_Modifiers
end

-- ---------------------------------------------------------------------------------------------
-- Lists

---@param p_Unlocks table all of a third list
---@return boolean hasAmmunition true for ammunition in place of barrels, such as the slugs of a shotgun
local function m_HasAmmunition(p_Unlocks)
	return #p_Unlocks > 0 and m_IndexOf(p_Unlocks, EMPTY[LISTS.Barrel]) == nil
end

---Gives a weapon the lists it does not have. Pistols of the game have none or three, and the game's screens read the third
---one of every weapon with a table.
local function m_AddLists(p_Op, p_Weapon, p_Data)
	local s_Count = #m_Lists(p_Op, p_Data)

	if s_Count >= #EMPTY then
		return
	end

	local function New(p_Type)
		return m_Check(p_Op:New(p_Type, p_Data.partition, nil, p_Weapon.instance))
	end

	local s_Customization = m_Check(p_Op:Get(p_Data, 'Customization'))

	if m_IsEmpty(s_Customization) then
		s_Customization = New('SoldierWeaponCustomizationAsset')
		m_Check(p_Op:Set(s_Customization, 'Customization', New('CustomizationTable')))
		m_Check(p_Op:Set(p_Data, 'Customization', s_Customization))
	end

	local s_Table = m_Check(p_Op:Own(p_Weapon, m_Check(p_Op:Get(s_Customization, 'Customization'))))
	local s_Parts = m_Check(p_Op:Get(s_Table, 'UnlockParts'))

	for i = s_Count + 1, #EMPTY do
		s_Parts[i] = New('CustomizationUnlockParts')
		m_Check(p_Op:Set(s_Parts[i], 'SelectableUnlocks', { EMPTY[i] }))
	end

	m_Check(p_Op:Set(s_Table, 'UnlockParts', s_Parts))
end

---The weapon's own list for a type, made when the weapon has none. An empty list gets the choice for no attachment first,
---so that nobody has to use the new one.
---@return table list, integer index
local function m_ListFor(p_Op, p_Weapon, p_Data, p_Notes, p_Type)
	local s_Index = m_Check(LISTS[p_Type], 'Choose a type for the attachment.')
	m_AddLists(p_Op, p_Weapon, p_Data)

	local s_Lists = m_Lists(p_Op, p_Data)
	local s_List = s_Lists[s_Index]

	if p_Type == 'Barrel' and m_HasAmmunition(m_Unlocks({ s_List }, m_Off(p_Notes, s_List.part))) then
		s_Index = LISTS.Accessory
		s_List = s_Lists[s_Index]
	end

	s_List.part = m_Check(p_Op:Own(p_Weapon, s_List.part))

	if #s_List.unlocks == 0 then
		local s_Note = nil

		for _, l_Off in ipairs(m_Off(p_Notes, s_List.part)) do
			if IS_EMPTY[l_Off.unlock.instance] then
				s_Note = l_Off
				break
			end
		end

		if s_Note ~= nil then
			m_SwitchOn(s_Lists, p_Notes, s_Note)
		else
			s_List.unlocks, s_List.changed = { EMPTY[s_Index] }, true
		end

		m_SaveLists(p_Op, s_Lists)
	end

	return s_List, s_Index
end

-- ---------------------------------------------------------------------------------------------
-- Attachments of other weapons

---Splits what an attachment shows into its own model and the parts of the weapon that come with it: a mount that several
---attachments stand on, and the moving parts beside a rigid model, such as the magazine with the suppressor of the PP-2000.
---The light of the M1911 is shared as a whole, because another attachment is a light and a suppressor.
---@param p_Objects table[] of m_AllObjects
---@return table[] model, table[] parts
local function m_Split(p_Op, p_Objects)
	local s_Model, s_Parts = {}, {}
	local s_IsRigid, s_HasOwn = false, false

	for _, l_Item in ipairs(p_Objects) do
		l_Item.transform = p_Op:Get(l_Item.object, 'Transform')
		l_Item.mesh = m_Check(p_Op:Get(l_Item.object, 'Asset1p'))
		s_HasOwn = s_HasOwn or not l_Item.shared
		s_IsRigid = s_IsRigid or (not l_Item.shared and l_Item.transform ~= nil)
	end

	for _, l_Item in ipairs(p_Objects) do
		local s_IsPart = (s_HasOwn and l_Item.shared) or (s_IsRigid and l_Item.transform == nil)
		table.insert(s_IsPart and s_Parts or s_Model, l_Item)
	end

	return s_Model, s_Parts
end

local m_Matrix, m_Values = AssetFactory.TableToTransform, AssetFactory.TransformToTable

---What each attachment of m_Shown shows, in the order of the weapon's lists.
---@return table[] attachments { unlock (its guid), model, parts }, the last two as m_Split gives them
local function m_ShownModels(p_Op, p_Data, p_Notes)
	local s_Unlocks = m_Shown(p_Op, p_Data, p_Notes)
	local s_Objects = m_AllObjects(p_Op, p_Data, s_Unlocks)
	local s_Attachments = {}

	for _, l_Unlock in ipairs(s_Unlocks) do
		local s_Model, s_Parts = m_Split(p_Op, s_Objects[l_Unlock.instance] or {})
		table.insert(s_Attachments, { unlock = l_Unlock.instance, model = s_Model, parts = s_Parts })
	end

	return s_Attachments
end

-- In metres. All sights of a weapon sit closer together, and so do all barrels.
local GUIDE_DISTANCE = 0.1

---The attachment that shows where something of another weapon belongs on this one: both weapons have one with the same
---model. Of several it is the one that sits closest on the other weapon, the attachment itself if this weapon has it.
---@param p_Theirs table[] m_ShownModels of the other weapon, the first one wins when several sit at the same distance
---@param p_Place table where the attachment sits on the other weapon
---@return table|nil guide { move (the matrix from a place there to the one here), unlock (its guid on this weapon),
---theirUnlock, parts, socket }
local function m_Guide(p_Op, p_Data, p_Notes, p_Theirs, p_Place)
	local s_Ours = {}

	for _, l_Attachment in ipairs(m_ShownModels(p_Op, p_Data, p_Notes)) do
		local s_Note = m_NoteOf(p_Notes, { instance = l_Attachment.unlock })

		if s_Note == nil or not s_Note.otherModel then
			for _, l_Item in ipairs(l_Attachment.model) do
				if l_Item.transform ~= nil and not m_IsEmpty(l_Item.mesh) and s_Ours[l_Item.mesh.instance] == nil then
					s_Ours[l_Item.mesh.instance] = { unlock = l_Attachment.unlock, item = l_Item, parts = l_Attachment.parts }
				end
			end
		end
	end

	local s_Guide, s_Closest = nil, GUIDE_DISTANCE
	local s_Place = m_Matrix(p_Place).trans

	for _, l_Attachment in ipairs(p_Theirs) do
		for _, l_Item in ipairs(l_Attachment.model) do
			local s_Same = l_Item.transform ~= nil and not m_IsEmpty(l_Item.mesh) and s_Ours[l_Item.mesh.instance]
			local s_Distance = s_Same and m_Matrix(l_Item.transform).trans:Distance(s_Place) or math.huge

			if s_Distance < s_Closest then
				s_Closest = s_Distance
				s_Guide = { move = m_Matrix(l_Item.transform):Inverse() * m_Matrix(s_Same.item.transform), unlock = s_Same.unlock,
					theirUnlock = l_Attachment.unlock, parts = s_Same.parts, socket = s_Same.item.socket }
			end
		end
	end

	return s_Guide
end

---Where a model from Blender starts on a weapon: beside the weapon's own attachments as on the weapon that Blender made it
---for. Without an attachment that both weapons have, it gets the place that it has in Blender.
---@param p_Model table an entry of WeaponModels
---@return table transform, string bone
local function m_StartOf(p_Op, p_Weapon, p_Data, p_Notes, p_Model)
	local s_Maker = nil

	for _, l_Change in pairs(GameplayEdits.m_Changes) do
		if l_Change.field == '@received' and l_Change.value.models[p_Model.key] ~= nil then
			if m_Same(l_Change, p_Weapon) then
				return p_Model.place, WEAPON_ROOT
			end

			s_Maker = { partition = l_Change.partition, instance = l_Change.instance }
		end
	end

	local s_MakerData = s_Maker ~= nil and GameplayEdits:WeaponData(s_Maker) or nil
	local s_Guide = nil

	if s_MakerData ~= nil then
		local s_Theirs = m_ShownModels(p_Op, s_MakerData, m_Notes(p_Op, s_Maker))
		s_Guide = m_Guide(p_Op, p_Data, p_Notes, s_Theirs, p_Model.place)
	end

	if s_Guide == nil then
		return p_Model.place, WEAPON_ROOT
	end

	return m_Values(m_Matrix(p_Model.place) * s_Guide.move), m_Check(p_Op:Get(s_Guide.socket, 'BoneName'))
end

---Gives an unlock a model from Blender, which every view shows. One without a place has parts on joints of the weapon.
---@param p_Model table an entry of WeaponModels with the use 'Attachment'
---@param p_Transform table|nil where it sits on the root of the weapon, see m_StartOf when nil
local function m_AddModel(p_Op, p_Weapon, p_Data, p_Notes, p_Unlock, p_Model, p_Transform)
	local s_Transform, s_Bone = p_Transform, WEAPON_ROOT

	if p_Model.place ~= nil and s_Transform == nil then
		s_Transform, s_Bone = m_StartOf(p_Op, p_Weapon, p_Data, p_Notes, p_Model)
	end

	local s_Object = m_NewObject(p_Op, p_Weapon, p_Data, p_Model)
	m_AddObject(p_Op, p_Weapon, p_Data, p_Unlock, s_Object, s_Bone)

	if s_Transform ~= nil then
		m_SetTransform(p_Op, p_Weapon, p_Data, s_Object, s_Transform)
	end
end

---Gives an attachment a model.
---@param p_Model table|nil the unlock of another attachment of the weapon, or { imported = the id of a model from
---Blender, transform = where it sits, or nil for a start position }
---@return string|nil files for the note
local function m_GiveModel(p_Op, p_Weapon, p_Data, p_Notes, p_Unlock, p_Model)
	if p_Model == nil then
		return nil
	elseif p_Model.imported ~= nil then
		m_AddModel(p_Op, p_Weapon, p_Data, p_Notes, p_Unlock, m_Check(WeaponModels:Find(p_Model.imported),
			'The project doesn\'t have this model.'), p_Model.transform)
		return nil
	end

	m_AddSocket(p_Op, p_Weapon, p_Data, p_Unlock, m_ObjectsToCopy(p_Op, p_Data, p_Notes, p_Model))

	local s_Note = m_NoteOf(p_Notes, p_Model)

	return s_Note and s_Note.files
end

-- What belongs to the weapon that an attachment was made for. The other weapon keeps its own round and launch speed.
local WEAPON_MODIFIERS = { WeaponFiringDataModifier = true, WeaponProjectileModifier = true, WeaponShotModifier = true }

local AIM = 'WeaponAnimationConfigurationModifier'
local AIM_FIELD = 'AnimationConfiguration'
local AIM_OFFSETS = { 'WeaponZoomedOffsetX', 'WeaponZoomedOffsetY', 'WeaponZoomedOffsetZ' }

---How the weapon is held for aiming with an attachment, nil without a value of its own.
local function m_AimOf(p_Op, p_Data, p_Unlock)
	for _, l_Modifier in ipairs(m_ModifiersOf(p_Op, p_Data, p_Unlock)) do
		if p_Op:Type(l_Modifier) == AIM then
			return m_Check(p_Op:Get(l_Modifier, AIM_FIELD))
		end
	end
end

---Aims through a sight of another weapon as this weapon does through the guide, with the difference that the two sights
---have on the other weapon.
local function m_CopyAim(p_Op, p_Weapon, p_Data, p_FromData, p_Unlock, p_Source, p_Guide)
	local s_Aim = m_AimOf(p_Op, p_FromData, p_Source)
	local s_Ours = m_AimOf(p_Op, p_Data, { instance = p_Guide.unlock })
	local s_Theirs = m_AimOf(p_Op, p_FromData, { instance = p_Guide.theirUnlock })

	if s_Aim == nil or s_Ours == nil or s_Theirs == nil then
		return
	end

	local s_Offsets = m_Check(p_Op:Copy(s_Ours.WeaponOffsetModuleData, nil, p_Weapon.instance))

	for _, l_Field in ipairs(AIM_OFFSETS) do
		local s_Difference = m_Check(p_Op:Get(s_Aim.WeaponOffsetModuleData, l_Field)) -
			m_Check(p_Op:Get(s_Theirs.WeaponOffsetModuleData, l_Field))

		if s_Difference ~= 0 then
			m_Check(p_Op:Set(s_Offsets, l_Field, m_Check(p_Op:Get(s_Offsets, l_Field)) + s_Difference))
		end
	end

	s_Aim.WeaponOffsetModuleData = s_Offsets
	s_Aim.WeaponSpeedModuleData = s_Ours.WeaponSpeedModuleData

	m_Check(WeaponAttachments:Change(p_Op, { weapon = p_Weapon, unlock = p_Unlock, modifier = AIM,
		values = { [AIM_FIELD] = s_Aim } }))
end

-- Above the grip, where the game's revolver has its sight. For weapons that have no sight to go by.
local SIGHT_PLACE = Vec3(0, 0.06, 0.1)

local function m_BlueprintName(p_Op, p_Weapon)
	return m_Check(p_Op:Get(m_Check(p_Op:Get(p_Weapon, 'Weapon')), 'Name'))
end

---Gives an attachment the model and the changes of one of another weapon.
---@return string|nil files for the note
local function m_CopyFrom(p_Op, p_Weapon, p_Data, p_Notes, p_Unlock, p_Type, p_From, p_Source)
	local s_FromData = m_Check(GameplayEdits:WeaponData(p_From))
	local s_FromNotes = m_Notes(p_Op, p_From)
	local s_Theirs = m_ShownModels(p_Op, s_FromData, s_FromNotes)
	local s_Model = {}
	local s_Place = nil

	-- Other attachments can sit at the same place, so its own model goes first.
	for i, l_Attachment in ipairs(s_Theirs) do
		if l_Attachment.unlock == p_Source.instance then
			s_Model = l_Attachment.model
			table.insert(s_Theirs, 1, table.remove(s_Theirs, i))
			break
		end
	end

	for _, l_Item in ipairs(s_Model) do
		s_Place = s_Place or l_Item.transform
	end

	local s_Guide = s_Place and m_Guide(p_Op, p_Data, p_Notes, s_Theirs, s_Place)
	local s_Move = LinearTransform()

	if s_Guide ~= nil then
		s_Move = s_Guide.move
	elseif s_Place ~= nil and p_Type == 'Sight' then
		s_Move.trans = SIGHT_PLACE - m_Matrix(s_Place).trans
	end

	for _, l_Item in ipairs(s_Model) do
		l_Item.socket = s_Guide and s_Guide.socket or l_Item.socket
		l_Item.transform = l_Item.transform and m_Values(m_Matrix(l_Item.transform) * s_Move)
	end

	if s_Guide ~= nil then
		table.move(s_Guide.parts, 1, #s_Guide.parts, #s_Model + 1, s_Model)
	end

	local s_Socket = m_AddSocket(p_Op, p_Weapon, p_Data, p_Unlock, s_Model)

	-- A bone of the other weapon, such as the cover of the M249, can be anywhere on this one.
	if s_Socket ~= nil and s_Guide == nil and s_Place ~= nil then
		m_Check(p_Op:Set(s_Socket, 'BoneName', WEAPON_ROOT))
	end

	local s_Modifiers = {}
	local s_Fire = nil

	for _, l_Modifier in ipairs(m_ModifiersOf(p_Op, s_FromData, p_Source)) do
		local s_Type = p_Op:Type(l_Modifier)

		if s_Type == 'WeaponFiringDataModifier' then
			s_Fire = m_Check(p_Op:Get(m_Check(p_Op:Get(l_Modifier, 'WeaponFiring')), 'PrimaryFire'))
		end

		if s_Type ~= AIM and (not WEAPON_MODIFIERS[s_Type] or m_IsAuthored(l_Modifier)) then
			table.insert(s_Modifiers, l_Modifier)
		end
	end

	m_CopyModifiers(p_Op, p_Weapon, p_Data, p_Unlock, s_Modifiers)

	-- The suppressor of a pistol has its sound in firing settings of its own.
	if s_Fire ~= nil then
		m_Check(WeaponAttachments:Change(p_Op, { weapon = p_Weapon, unlock = p_Unlock, modifier = 'WeaponSoundModifier',
			values = { Sound = m_Check(p_Op:Get(s_Fire, 'Sound')) } }))
		m_Check(WeaponAttachments:Change(p_Op, { weapon = p_Weapon, unlock = p_Unlock, modifier = 'WeaponFiringEffectsModifier',
			values = { FireEffects1p = m_Check(p_Op:Get(s_Fire, 'FireEffects1p')), FireEffects3p = m_Check(p_Op:Get(s_Fire, 'FireEffects3p')) } }))
	end

	if s_Guide ~= nil then
		m_CopyAim(p_Op, p_Weapon, p_Data, s_FromData, p_Unlock, p_Source, s_Guide)
	end

	local s_Factors = m_SwayModifiers(p_Op, m_Sways(p_Op, p_From, s_FromData)[1], p_Source)

	for _, l_Sway in ipairs(m_Sways(p_Op, p_Weapon, p_Data)) do
		m_CopySway(p_Op, p_Weapon, l_Sway, p_Unlock, s_Factors)
	end

	for _, l_Item in ipairs(s_Model) do
		if not m_IsEmpty(l_Item.mesh) and WeaponModels:Find(l_Item.mesh.instance) ~= nil then
			return nil
		end
	end

	local s_Note = m_NoteOf(s_FromNotes, p_Source)
	local s_Files = s_Note and s_Note.files or m_BlueprintName(p_Op, p_From)

	return s_Files ~= m_BlueprintName(p_Op, p_Weapon) and s_Files or nil
end

-- By the end of the asset name in lower case. The game has these in the list of sights, of accessories or of barrels.
local TYPE_BY_NAME = {
	silencer = 'Barrel',
	suppressor = 'Barrel',
	heavybarrel = 'Barrel',
	heavy_barrel = 'Barrel',
	pointer = 'Accessory',
	laser = 'Accessory',
	light = 'Accessory',
	mag = 'Accessory',
}

---The type of an attachment by the list it is in.
local function m_TypeOf(p_Lists, p_Note, p_Notes)
	local s_List = m_ListOf(p_Lists, p_Note.unlock, p_Note)

	if s_List == p_Lists[LISTS.Barrel] then
		return m_HasAmmunition(m_Unlocks({ s_List }, m_Off(p_Notes, s_List.part))) and 'Ammunition' or 'Barrel'
	end

	for l_Type, l_Index in pairs(LISTS) do
		if s_List == p_Lists[l_Index] then
			return l_Type
		end
	end
end

---The type of an attachment of the game for another weapon, nil for ammunition and launchers.
---@param p_Index integer|nil the list it is in
local function m_GameType(p_Name, p_Index)
	for l_End, l_Type in pairs(TYPE_BY_NAME) do
		if p_Name:endsWith(l_End) then
			return l_Type
		end
	end

	return p_Index ~= nil and (p_Index == LISTS.Sight and 'Sight' or 'Accessory') or nil
end

---The attachments of one weapon of the game that other weapons can have. It reads the records themselves, because this goes
---through all weapons.
---@return table[] attachments { unlock, asset, type, model (guid of the first person mesh or nil) }
local function m_GameAttachments(p_Unlock)
	local s_Data = SoldierWeaponData(SoldierWeaponBlueprint(p_Unlock.weapon).object)
	local s_Found, s_ByUnlock = {}, {}

	local function Add(p_Attachment, p_Index)
		local s_Guid = p_Attachment ~= nil and tostring(p_Attachment.instanceGuid):lower()

		if s_Guid and s_ByUnlock[s_Guid] == nil and not IS_EMPTY[s_Guid] then
			local s_Name = Asset(p_Attachment).name
			s_ByUnlock[s_Guid] = { unlock = EbxEdits.Reference(p_Attachment), asset = s_Name, meshes = {},
				type = not m_IsForBots(s_Name) and m_GameType(s_Name:lower(), p_Index) or nil }

			if s_ByUnlock[s_Guid].type ~= nil then
				table.insert(s_Found, s_ByUnlock[s_Guid])
			end
		end

		return s_ByUnlock[s_Guid]
	end

	local s_Table = s_Data.customization and SoldierWeaponCustomizationAsset(s_Data.customization).customization

	for i, l_Part in pairs(s_Table and CustomizationTable(s_Table).unlockParts or {}) do
		local s_Attachments, s_Unlocks = {}, {}

		for _, l_Attachment in pairs(CustomizationUnlockParts(l_Part).selectableUnlocks) do
			table.insert(s_Attachments, l_Attachment)
			table.insert(s_Unlocks, EbxEdits.Reference(l_Attachment))
		end

		if i < LISTS.Barrel or (i == LISTS.Barrel and not m_HasAmmunition(s_Unlocks)) then
			for _, l_Attachment in ipairs(s_Attachments) do
				Add(l_Attachment, i)
			end
		end
	end

	-- A mesh that several attachments show is a mount or another part of the weapon.
	local s_Uses = {}

	for _, l_Socket in pairs(s_Data.sockets) do
		local s_Entry = Add(SocketData(l_Socket).unlockAsset)

		for _, l_Object in pairs(s_Entry and s_Entry.type and SocketData(l_Socket).availableObjects or {}) do
			local s_Mesh = EbxEdits.Typed(l_Object).asset1p

			if s_Mesh ~= nil and s_Mesh:Is('MeshAsset') then
				local s_Guid = tostring(s_Mesh.instanceGuid):lower()
				table.insert(s_Entry.meshes, s_Guid)
				s_Uses[s_Guid] = (s_Uses[s_Guid] or 0) + 1
			end
		end
	end

	for _, l_Entry in ipairs(s_Found) do
		for _, l_Mesh in ipairs(l_Entry.meshes) do
			l_Entry.model = l_Entry.model or (s_Uses[l_Mesh] == 1 and l_Mesh or nil)
		end
	end

	return s_Found
end

---The attachments of all other weapons of the level and the project. An attachment of the game is listed once for all
---weapons that have it with the same model.
---@param p_Args table { weapon }
---@return table|nil result { attachments = { { unlock, weapon, type, name (of the project's) or asset,
---weapons = { { name, identifier } } } } }
function WeaponAttachments:Others(p_Op, p_Args)
	return m_Run(function()
		local s_Attachments = {}
		local s_Game = {}

		for _, l_Unlock in ipairs(GameplayRecords:Unlocks()) do
			if GameplayEdits:EntryOf(l_Unlock.instance) == nil then
				local s_Unlock = GameplayEdits:FindUnlock(l_Unlock)

				if s_Unlock ~= nil then
					table.insert(s_Game, { reference = l_Unlock, unlock = s_Unlock, name = GameplayRecords:WeaponName(l_Unlock),
						identifier = s_Unlock.identifier })
				end
			elseif not m_Same(l_Unlock, p_Args.weapon) then
				local s_Notes = m_Notes(p_Op, l_Unlock)
				local s_Lists = #s_Notes > 0 and m_Lists(p_Op, m_Check(GameplayEdits:WeaponData(l_Unlock))) or {}

				for _, l_Note in ipairs(s_Notes) do
					if l_Note.custom then
						table.insert(s_Attachments, { unlock = l_Note.unlock, weapon = l_Unlock, name = l_Note.name,
							type = m_TypeOf(s_Lists, l_Note, s_Notes), weapons = { { name = GameplayRecords:WeaponName(l_Unlock) } } })
					end
				end
			end
		end

		-- Of the variants of a weapon, the one without an attachment gives the name.
		table.sort(s_Game, function(p_A, p_B)
			if p_A.name ~= p_B.name then
				return p_A.name < p_B.name
			elseif (p_A.unlock.extra == nil) ~= (p_B.unlock.extra == nil) then
				return p_A.unlock.extra == nil
			end

			return p_A.unlock.name < p_B.unlock.name
		end)

		local s_Seen, s_ByModel = {}, {}

		for _, l_Weapon in ipairs(s_Game) do
			local s_Name = { name = l_Weapon.name, identifier = l_Weapon.identifier }

			for _, l_Attachment in ipairs(not s_Seen[l_Weapon.name] and m_GameAttachments(l_Weapon.unlock) or {}) do
				local s_Key = l_Attachment.model or l_Attachment.asset:match('[^_]*$'):lower()

				if s_ByModel[s_Key] ~= nil then
					table.insert(s_ByModel[s_Key].weapons, s_Name)
				else
					s_ByModel[s_Key] = { unlock = l_Attachment.unlock, weapon = l_Weapon.reference, type = l_Attachment.type,
						asset = l_Attachment.asset, weapons = { s_Name } }
					table.insert(s_Attachments, s_ByModel[s_Key])
				end
			end

			s_Seen[l_Weapon.name] = true
		end

		return { attachments = s_Attachments }
	end)
end

-- ---------------------------------------------------------------------------------------------
-- New attachments

---Names the unlock of an attachment. The menu finds an attachment by the hash of its name, and so do saved choices.
local function m_NameUnlock(p_Op, p_Weapon, p_Unlock, p_Name)
	local s_Name = m_Check(p_Op:Get(p_Weapon, 'Name')) .. '/' .. p_Name
	m_Check(p_Op:Set(p_Unlock, 'Name', s_Name))
	m_Check(p_Op:Set(p_Unlock, 'DebugUnlockId', p_Name))
	m_Check(p_Op:Set(p_Unlock, 'Identifier', GameplayEdits.HashString(s_Name)))
end

---@param p_Args table { weapon, name, type (a key of LISTS) } and one of these: copyOf (unlock), with from (the unlock of
---the other weapon that has it) when it is not one of this weapon, or model (see m_GiveModel)
function WeaponAttachments:Create(p_Op, p_Args)
	return m_Run(function()
		local s_Weapon = p_Args.weapon
		local s_Data = m_Data(p_Op, s_Weapon)
		local s_Notes = m_Notes(p_Op, s_Weapon)
		m_CheckName(s_Notes, p_Args.name)

		local s_List, s_Index = m_ListFor(p_Op, s_Weapon, s_Data, s_Notes, p_Args.type)
		local s_Unlock = m_Check(p_Op:Copy(p_Args.copyOf or EMPTY[s_Index], 'New attachment ' .. p_Args.name, s_Weapon.instance))
		m_NameUnlock(p_Op, s_Weapon, s_Unlock, p_Args.name)

		local s_Note = { unlock = s_Unlock, part = s_List.part, name = p_Args.name, custom = true, allowed = true,
			index = #s_List.unlocks + #m_Off(s_Notes, s_List.part) }

		if p_Args.from ~= nil then
			s_Note.files = m_CopyFrom(p_Op, s_Weapon, s_Data, s_Notes, s_Unlock, p_Args.type,
				p_Args.from, p_Args.copyOf)
		elseif p_Args.copyOf ~= nil then
			s_Note.files = m_GiveModel(p_Op, s_Weapon, s_Data, s_Notes, s_Unlock, p_Args.copyOf)
			m_CopyModifiers(p_Op, s_Weapon, s_Data, s_Unlock, m_ModifiersOf(p_Op, s_Data, p_Args.copyOf))

			for _, l_Sway in ipairs(m_Sways(p_Op, s_Weapon, s_Data)) do
				m_CopySway(p_Op, s_Weapon, l_Sway, s_Unlock, m_SwayModifiers(p_Op, l_Sway, p_Args.copyOf))
			end
		else
			s_Note.menu = p_Args.model ~= nil and p_Args.model.instance ~= nil and { picture = p_Args.model } or nil
			s_Note.files = m_GiveModel(p_Op, s_Weapon, s_Data, s_Notes, s_Unlock, p_Args.model)
		end

		local s_SourceNotes = p_Args.from and m_Notes(p_Op, p_Args.from) or s_Notes
		s_Note.isBlank = p_Args.copyOf == nil or (m_NoteOf(s_SourceNotes, p_Args.copyOf) or {}).isBlank
		m_CopySight(s_Note, s_SourceNotes, p_Args.copyOf or p_Args.model)

		m_Check(p_Op:Insert(s_List.part, 'SelectableUnlocks', s_Unlock))
		table.insert(s_Notes, s_Note)
		m_SaveNotes(p_Op, s_Weapon, s_Notes)

		return { unlock = s_Unlock }
	end)
end

---Gives a new weapon the attachments that were made, switched off or moved on the weapon it is a copy of.
---@param p_Weapon table the unlock of the new weapon
---@param p_Source table the unlock of the other one
---@return table|nil result, string|nil error
function WeaponAttachments:CopyNotes(p_Op, p_Weapon, p_Source)
	return m_Run(function()
		local s_Notes = m_Notes(p_Op, p_Source)
		local s_Own = {}

		if #s_Notes == 0 then
			return
		end

		local function Own(p_Target)
			s_Own[p_Target.instance] = m_Check(p_Op:Own(p_Weapon, p_Target))
		end

		for _, l_Note in ipairs(s_Notes) do
			if l_Note.part ~= nil then
				Own(l_Note.part)
			end

			-- Zoom gives the attachment its own aiming record again.
			l_Note.aiming = nil

			if l_Note.custom then
				-- No record refers to a switched off attachment that has no model and changes nothing.
				if m_Check(GameplayRecords:Graph(p_Weapon)).nodes[l_Note.unlock.instance] ~= nil then
					Own(l_Note.unlock)
				else
					s_Own[l_Note.unlock.instance] = m_Check(p_Op:Copy(l_Note.unlock, nil, p_Weapon.instance))
				end

				m_NameUnlock(p_Op, p_Weapon, s_Own[l_Note.unlock.instance], l_Note.name)
			end
		end

		for _, l_Item in ipairs(m_ObjectsOf(p_Op, m_Check(p_Op:Get(m_Data(p_Op, p_Weapon), 'Sockets')))) do
			if GameplayEdits:EntryOf(l_Item.object.instance) ~= nil then
				Own(l_Item.object)
			end
		end

		m_SaveNotes(p_Op, p_Weapon, (GameplayEdits.MapReferences(s_Notes, s_Own)))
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

---Takes a rigid object out of the dropped weapon's list.
local function m_RemoveTransforms(p_Op, p_Data, p_Object)
	for i = 0, #m_Check(p_Op:Get(p_Data, 'WeaponStates')) - 1 do
		local s_Field = 'WeaponStates[' .. i .. '].Mesh3pRigidMeshSocketObjectTransforms'
		local s_Index = p_Op:Find(p_Data, s_Field, { SocketObject = p_Object })

		if s_Index ~= nil then
			m_Check(p_Op:Remove(p_Data, s_Field, s_Index))
		end
	end
end

---Takes the sockets of an attachment made for this weapon off it. The dropped weapon's list keeps the objects that other
---sockets use.
local function m_RemoveSockets(p_Op, p_Data, p_Unlock)
	for _, l_Socket in ipairs(m_Sockets(p_Op, p_Data, p_Unlock)) do
		for _, l_Object in ipairs(m_Check(p_Op:Get(l_Socket, 'AvailableObjects'))) do
			if GameplayEdits:EntryOf(l_Object.instance) ~= nil and not m_IsShared(p_Op, p_Data, l_Object, l_Socket) then
				m_RemoveTransforms(p_Op, p_Data, l_Object)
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

	for _, l_Item in ipairs(m_ObjectsOf(p_Op, m_Sockets(p_Op, p_Data, p_Unlock))) do
		if l_Item.object.instance == s_Instance then
			return l_Item.object
		elseif GameplayEdits:IsCopyOf(l_Item.object.instance, s_Instance) then
			s_Copy = l_Item.object
		end
	end

	return m_Check(s_Copy, 'The attachment doesn\'t show this object.')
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

---Shows another model: of another attachment of the weapon, where that one has it, of Blender, or none.
---@param p_Args table { weapon, unlock, model (see m_GiveModel) }
function WeaponAttachments:SetModel(p_Op, p_Args)
	return m_Run(function()
		if p_Args.model ~= nil and m_Same(p_Args.model, p_Args.unlock) then
			return
		end

		local s_Data = m_Data(p_Op, p_Args.weapon)
		local s_Notes = m_Notes(p_Op, p_Args.weapon)
		local s_Note = m_CustomNote(s_Notes, p_Args.unlock)

		m_RemoveSockets(p_Op, s_Data, p_Args.unlock)
		s_Note.files = m_GiveModel(p_Op, p_Args.weapon, s_Data, s_Notes, p_Args.unlock, p_Args.model)
		m_CopySight(s_Note, s_Notes, p_Args.model)
		m_SaveNotes(p_Op, p_Args.weapon, s_Notes)
	end)
end

-- The fields of a firing function that these modifiers replace as a whole.
local FIRE_FIELDS = {
	WeaponSoundModifier = { 'Sound' },
	WeaponFiringEffectsModifier = { 'FireEffects1p', 'FireEffects3p' },
}

---Gives a new modifier the values that the weapon has without it.
---@param p_Firing table|nil the firing settings that the attachment brings
local function m_StartAsWeapon(p_Op, p_Weapon, p_Data, p_Modifier, p_Type, p_Firing)
	if p_Type == 'WeaponAnimationConfigurationModifier' then
		m_Check(p_Op:Set(p_Modifier, 'AnimationConfiguration', m_Check(p_Op:Get(p_Data, 'WeaponStates[0].AnimationConfiguration'))))
	elseif FIRE_FIELDS[p_Type] ~= nil then
		local s_Primary = m_Check(p_Op:Get(p_Firing or m_Check(p_Op:Get(p_Data, 'WeaponFiring')), 'PrimaryFire'))

		for _, l_Field in ipairs(FIRE_FIELDS[p_Type]) do
			m_Check(p_Op:Set(p_Modifier, l_Field, m_Check(p_Op:Get(s_Primary, l_Field))))
		end
	end

	if p_Type == 'WeaponSoundModifier' then
		m_Check(WeaponSounds:Keep(p_Op, p_Weapon, p_Modifier, 'Sound'))
	end
end

---The attachment's modifier of a type that this weapon alone uses, made when p_Create is set.
local function m_Modifier(p_Op, p_Weapon, p_Data, p_Unlock, p_Type, p_Create)
	local s_EntryIndex = nil
	local s_Firing = nil

	for i, l_Entry in ipairs(m_Check(p_Op:Get(p_Data, 'WeaponModifierData'))) do
		if m_Same(l_Entry.UnlockAsset, p_Unlock) then
			s_EntryIndex = i - 1

			for j, l_Modifier in ipairs(l_Entry.Modifiers) do
				local s_Type = m_Check(p_Op:Type(l_Modifier))

				if s_Type == p_Type then
					return m_Check(p_Op:Own(p_Weapon, l_Modifier)), s_EntryIndex, j - 1
				elseif s_Type == 'WeaponFiringDataModifier' then
					s_Firing = m_Check(p_Op:Get(l_Modifier, 'WeaponFiring'))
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
	m_StartAsWeapon(p_Op, p_Weapon, p_Data, s_Modifier, p_Type, s_Firing)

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

---Sets fields of one modifier of the attachment, or removes the modifier without values. An empty table makes one with the
---values of the weapon where these are the fields of m_StartAsWeapon.
---GunSwayModifierData takes factors, which go into every stance.
---@param p_Args table { weapon, unlock, modifier (type), values = { [field] = value } or nil, start = { [field] = value }
---or nil, which only a new modifier gets }
function WeaponAttachments:Change(p_Op, p_Args)
	return m_Run(function()
		local s_Data = m_Data(p_Op, p_Args.weapon)
		local s_HasValues = type(p_Args.values) == 'table'

		if p_Args.modifier == 'GunSwayModifierData' then
			if not s_HasValues then
				self:RemoveSway(p_Op, p_Args.weapon, s_Data, p_Args.unlock)
				return
			end

			m_SetSwayFactors(p_Op, p_Args.weapon, s_Data, p_Args.unlock, p_Args.values)
			return
		end

		if not MODIFIERS[p_Args.modifier] then
			m_Check(nil, 'Attachments can\'t change this value.')
		end

		local s_Modifier, s_Entry, s_Index = m_Modifier(p_Op, p_Args.weapon, s_Data, p_Args.unlock, p_Args.modifier, s_HasValues)

		if s_HasValues then
			-- m_Modifier gives no place for a new one.
			for l_Field, l_Value in pairs(s_Entry == nil and p_Args.start or {}) do
				if p_Args.values[l_Field] == nil then
					m_Check(p_Op:Set(s_Modifier, l_Field, l_Value))
				end
			end

			m_Check(p_Op:SetAll(s_Modifier, p_Args.values))
		elseif s_Modifier ~= nil then
			m_Check(p_Op:Remove(s_Data, 'WeaponModifierData[' .. s_Entry .. '].Modifiers', s_Index))
		end
	end)
end

-- The modifiers that replace the projectile or the launch speed of the weapon. A WeaponFiringDataModifier stays: it
-- belongs to a kind of ammunition that the player chooses, such as slugs.
local AMMUNITION_MODIFIERS = { WeaponProjectileModifier = true, WeaponShotModifier = true }

---Makes the weapon fire its own ammunition with these attachments on. What the author set in an attachment stays.
---@param p_Args table { weapon, unlocks }
function WeaponAttachments:UseWeaponAmmunition(p_Op, p_Args)
	return m_Run(function()
		local s_Data = m_Data(p_Op, p_Args.weapon)

		for i, l_Entry in ipairs(m_Check(p_Op:Get(s_Data, 'WeaponModifierData'))) do
			if m_IndexOf(p_Args.unlocks, l_Entry.UnlockAsset) ~= nil then
				local s_Kept = {}

				for _, l_Modifier in ipairs(l_Entry.Modifiers) do
					if not AMMUNITION_MODIFIERS[p_Op:Type(l_Modifier)] or m_IsAuthored(l_Modifier) then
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

---True when the modifier of another attachment names p_Record in the same field.
local function m_IsNamedByOthers(p_Op, p_Data, p_Modifier, p_Field, p_Record)
	local s_Type = p_Op:Type(p_Modifier)

	for _, l_Entry in ipairs(m_Check(p_Op:Get(p_Data, 'WeaponModifierData'))) do
		for _, l_Modifier in ipairs(l_Entry.Modifiers) do
			if p_Op:Type(l_Modifier) == s_Type and not m_Same(l_Modifier, p_Modifier)
				and m_Same(p_Op:Get(l_Modifier, p_Field), p_Record) then
				return true
			end
		end
	end

	return false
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

		if not m_Same(s_Note.aiming, s_Aiming) or m_IsNamedByOthers(p_Op, s_Data, s_Modifier, 'AimingController', s_Aiming) then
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
-- Sights. A sight stays on its rail. The WeaponOffsetData of the attachment moves the weapon so that the eye looks
-- through it. The reticle is a flat picture in front of the sight, which shows only while the soldier aims.

---The WeaponOffsetData that only this attachment uses.
local function m_OwnOffsets(p_Op, p_Weapon, p_Data, p_Unlock)
	local s_Field = AIM_FIELD .. '.WeaponOffsetModuleData'
	local s_Modifier = m_Modifier(p_Op, p_Weapon, p_Data, p_Unlock, AIM, true)
	local s_Offsets = m_Check(p_Op:Get(s_Modifier, s_Field))

	if GameplayEdits:EntryOf(s_Offsets.instance) == nil or m_IsNamedByOthers(p_Op, p_Data, s_Modifier, s_Field, s_Offsets) then
		s_Offsets = m_Check(p_Op:Copy(s_Offsets, nil, p_Weapon.instance))
		m_Check(p_Op:Set(s_Modifier, s_Field, s_Offsets))
	end

	return s_Offsets
end

---The object with the reticle: the one that has a model for aiming only.
---@return table|nil object, table|nil socket
local function m_Reticle(p_Op, p_Data, p_Unlock)
	for _, l_Item in ipairs(m_ObjectsOf(p_Op, m_Sockets(p_Op, p_Data, p_Unlock))) do
		if m_IsEmpty(p_Op:Get(l_Item.object, 'Asset1p')) and not m_IsEmpty(p_Op:Get(l_Item.object, 'Asset1pzoom')) then
			return l_Item.object, l_Item.socket
		end
	end
end

---The object of a sight of the game that has another model for aiming, and that model of the game. The reticle of a scope
---is a part of it.
---@return table|nil object, table|nil model
local function m_AimingModel(p_Op, p_Data, p_Unlock)
	for _, l_Item in ipairs(m_ObjectsOf(p_Op, m_Sockets(p_Op, p_Data, p_Unlock))) do
		local s_Hip = GameplayEdits:GameValue(l_Item.object, 'Asset1p')
		local s_Aiming = GameplayEdits:GameValue(l_Item.object, 'Asset1pzoom')

		if not m_IsEmpty(s_Hip) and not m_IsEmpty(s_Aiming) and not m_Same(s_Hip, s_Aiming) then
			return l_Item.object, s_Aiming
		end
	end
end

---Shows another aiming model. A real scope that keeps its model from the hip gets it back with the usual zoom.
local function m_SetAimingModel(p_Op, p_Weapon, p_Note, p_Object, p_Model)
	if p_Note.lens ~= nil and p_Note.lens.aimingModel ~= nil then
		p_Note.lens.aimingModel = p_Model
	else
		m_Check(p_Op:Set(m_Check(p_Op:Own(p_Weapon, p_Object)), 'Asset1pzoom', p_Model))
	end
end

---Sets how the weapon is held while aiming with the attachment.
---@param p_Args table { weapon, unlock, offset = { x, y, z } (see WeaponSight.ts), reticle = the new transform of the
---reticle or nil, eye = where the soldier then looks from, in the space of the weapon }
function WeaponAttachments:Aim(p_Op, p_Args)
	return m_Run(function()
		local s_Data = m_Data(p_Op, p_Args.weapon)
		local s_Offsets = m_OwnOffsets(p_Op, p_Args.weapon, s_Data, p_Args.unlock)

		for i, l_Axis in ipairs({ 'x', 'y', 'z' }) do
			m_Check(p_Op:Set(s_Offsets, AIM_OFFSETS[i], p_Args.offset[l_Axis]))
		end

		if p_Args.reticle ~= nil then
			m_SeparateObjects(p_Op, p_Args.weapon, s_Data, m_Notes(p_Op, p_Args.weapon), p_Args.unlock)
			local s_Reticle = m_Reticle(p_Op, s_Data, p_Args.unlock)
			m_SetTransform(p_Op, p_Args.weapon, s_Data, s_Reticle, p_Args.reticle)
		end

		local s_Notes = m_Notes(p_Op, p_Args.weapon)
		local s_Note = m_NoteOf(s_Notes, p_Args.unlock)

		if s_Note ~= nil and s_Note.lens ~= nil then
			s_Note.lens.eye = m_Check(ScopeLens:EyeInModel(p_Args.weapon, p_Args.unlock, p_Args.eye))
			m_SaveNotes(p_Op, p_Args.weapon, s_Notes)
		end

		return { copied = p_Op.m_Copied }
	end)
end

---Starts to make a reticle from a picture. The push 'reticleBuilt' brings { id = build, model (for setReticle) or error }.
---@param p_Args table { build, weapon, unlock, file (a name in images, or { name, handle } of an earlier reticle),
---color = { r, g, b } }
---@return table|nil result { file = { name, handle } }
function WeaponAttachments:ImportReticle(p_Op, p_Args, p_Player)
	return m_Run(function()
		local s_File = p_Args.file

		if type(s_File) == 'string' then
			s_File = { name = s_File, handle = m_Check(AuthorFiles:Store('images', s_File)) }
		end

		-- The header of a PNG file has its size.
		local s_Data = AssetCompiler:Read(s_File.handle)
		m_Check(s_Data:sub(2, 4) == 'PNG' or nil, s_File.name .. ' isn\'t a PNG picture.')
		local s_Width, s_Height = string.unpack('>I4I4', s_Data, 17)
		local s_X = s_Width / s_Height / 2

		local s_Document = AssetCompiler:JsonWith(json.encode({
			id = 'reticle/' .. p_Args.unlock.instance,
			name = 'reticles/' .. p_Args.unlock.instance,
			parts = { {
				id = 'reticle',
				positions = { s_X, 0.5, 0, -s_X, 0.5, 0, -s_X, -0.5, 0, s_X, -0.5, 0 },
				normals = { 0, 0, -1, 0, 0, -1, 0, 0, -1, 0, 0, -1 },
				uv = { 0, 0, 1, 0, 1, 1, 0, 1 },
				indices = { 0, 2, 1, 0, 3, 2 },
				slots = { 0, 0 },
			} },
		}), { materials = '[{"id":"reticle","name":"Reticle","color":' .. json.encode(p_Args.color) ..
			',"texture":"data:image/png;base64,' .. AssetCompiler:ReadBase64(s_File.handle) .. '"}]' })

		local _, s_AimingModel = m_AimingModel(p_Op, m_Check(GameplayEdits:WeaponData(p_Args.weapon)), p_Args.unlock)
		local s_Player = p_Player.name
		m_Check(WeaponModels:Import(s_Document, 'Reticle', function(p_Model, p_Error)
			GameplayCatalog:PushTo(s_Player, { event = 'reticleBuilt', id = p_Args.build, model = p_Model and p_Model.id,
				error = p_Error })
		end, nil, nil, nil, s_AimingModel and s_AimingModel.partition))

		return { file = s_File }
	end)
end

---Gives the attachment a reticle in place of the one it has.
---@param p_Args table { weapon, unlock, model (of 'reticleBuilt'), transform, file, color }
function WeaponAttachments:SetReticle(p_Op, p_Args)
	return m_Run(function()
		local s_Weapon = p_Args.weapon
		local s_Data = m_Data(p_Op, s_Weapon)
		local s_Notes = m_Notes(p_Op, s_Weapon)
		local s_Model = m_Check(WeaponModels:Find(p_Args.model), 'The project doesn\'t have this reticle.')
		m_SeparateObjects(p_Op, s_Weapon, s_Data, s_Notes, p_Args.unlock)

		local s_Object = m_Reticle(p_Op, s_Data, p_Args.unlock)

		if s_Object == nil then
			s_Object = m_Check(p_Op:New('WeaponRegularSocketObjectData', s_Data.partition, nil, s_Weapon.instance))
			m_AddObject(p_Op, s_Weapon, s_Data, p_Args.unlock, s_Object)
		end

		s_Object = m_Check(p_Op:Own(s_Weapon, s_Object))
		m_Check(p_Op:Set(s_Object, 'Asset1pzoom', { partition = s_Model.partition, instance = s_Model.instance }))
		m_SetTransform(p_Op, s_Weapon, s_Data, s_Object, p_Args.transform)

		local s_Note = m_EnsureNote(p_Op, s_Weapon, m_Lists(p_Op, s_Data), s_Notes, p_Args.unlock)
		s_Note.reticle = { file = p_Args.file, color = p_Args.color }

		if s_Note.lens ~= nil then
			s_Note.lens.reticle = p_Args.isOfLens
		end

		local s_Sight = m_AimingModel(p_Op, s_Data, p_Args.unlock)

		if s_Sight ~= nil and s_Model.scope ~= nil and not p_Args.isOfLens then
			m_SetAimingModel(p_Op, s_Weapon, s_Note, s_Sight, s_Model.scope)
		end

		m_SaveNotes(p_Op, s_Weapon, s_Notes)

		return { copied = p_Op.m_Copied }
	end)
end

---Shows the model from the hip while aiming too, or the aiming model again.
---@param p_AimingModel table|nil the aiming model to show again
---@return table|nil aimingModel the replaced one
local function m_KeepHipModel(p_Op, p_Weapon, p_Data, p_Unlock, p_AimingModel)
	for _, l_Item in ipairs(m_ObjectsOf(p_Op, m_Sockets(p_Op, p_Data, p_Unlock))) do
		local s_Hip = p_Op:Get(l_Item.object, 'Asset1p')
		local s_Aiming = p_Op:Get(l_Item.object, 'Asset1pzoom')

		if not m_IsEmpty(s_Hip) and not m_IsEmpty(s_Aiming) and m_Same(s_Hip, s_Aiming) == (p_AimingModel ~= nil) then
			m_Check(p_Op:Set(m_Check(p_Op:Own(p_Weapon, l_Item.object)), 'Asset1pzoom', p_AimingModel or s_Hip))

			return s_Aiming
		end
	end
end

---Takes away the object with the reticle.
local function m_RemoveReticle(p_Op, p_Weapon, p_Data, p_Unlock)
	local s_Object, s_Socket = m_Reticle(p_Op, p_Data, p_Unlock)

	if s_Object == nil then
		return
	elseif #m_Check(p_Op:Get(s_Socket, 'AvailableObjects')) > 1 then
		s_Socket = m_Check(p_Op:Own(p_Weapon, s_Socket))
		m_Check(p_Op:Remove(s_Socket, 'AvailableObjects', m_Check(p_Op:Find(s_Socket, 'AvailableObjects', s_Object))))
	else
		m_Check(p_Op:Remove(p_Data, 'Sockets', m_Check(p_Op:Find(p_Data, 'Sockets', s_Socket))))
	end
end

---Gives the attachment the reticle back that it has in the game, or none.
---@param p_Args table { weapon, unlock, position = where a reticle of the game sits }
function WeaponAttachments:RemoveReticle(p_Op, p_Args)
	return m_Run(function()
		local s_Weapon = p_Args.weapon
		local s_Data = m_Data(p_Op, s_Weapon)
		local s_Notes = m_Notes(p_Op, s_Weapon)
		local s_Note = m_Check(m_NoteOf(s_Notes, p_Args.unlock))
		m_SeparateObjects(p_Op, s_Weapon, s_Data, s_Notes, p_Args.unlock)

		local s_Object = m_Check(m_Reticle(p_Op, s_Data, p_Args.unlock))
		local s_Model = GameplayEdits:GameValue(s_Object, 'Asset1pzoom')

		if m_IsEmpty(s_Model) then
			m_RemoveReticle(p_Op, s_Weapon, s_Data, p_Args.unlock)
		else
			local s_Game = GameplayEdits:GameValue(s_Object, 'Transform')

			m_Check(p_Op:Set(m_Check(p_Op:Own(s_Weapon, s_Object)), 'Asset1pzoom', s_Model))
			m_SetTransform(p_Op, s_Weapon, s_Data, s_Object,
				{ left = s_Game.left, up = s_Game.up, forward = s_Game.forward, trans = p_Args.position })
		end

		local s_Sight, s_AimingModel = m_AimingModel(p_Op, s_Data, p_Args.unlock)

		if s_Sight ~= nil then
			m_SetAimingModel(p_Op, s_Weapon, s_Note, s_Sight, s_AimingModel)
		end

		s_Note.reticle = nil
		m_SaveNotes(p_Op, s_Weapon, s_Notes)

		return { copied = p_Op.m_Copied }
	end)
end

---Makes a sight magnify only inside its lens, changes the lens, or gives the usual zoom back.
---@param p_Args table { weapon, unlock, lens = { eye, center, radius, exitPupil } (see ScopeLens) or nil for the usual zoom,
---keepsHipModel, reticle = { model, transform, file, color } for a sight that needs one }
function WeaponAttachments:SetScopeLens(p_Op, p_Args)
	return m_Run(function()
		local s_Weapon = p_Args.weapon
		local s_Data = m_Data(p_Op, s_Weapon)
		local s_Notes = m_Notes(p_Op, s_Weapon)
		local s_Note = m_EnsureNote(p_Op, s_Weapon, m_Lists(p_Op, s_Data), s_Notes, p_Args.unlock)
		local s_Lens, s_Before = p_Args.lens, s_Note.lens or {}

		if s_Lens ~= nil then
			s_Lens.reticle = s_Before.reticle
			s_Lens.aimingModel = s_Before.aimingModel

			if p_Args.keepsHipModel and s_Lens.aimingModel == nil then
				m_SeparateObjects(p_Op, s_Weapon, s_Data, s_Notes, p_Args.unlock)
				s_Lens.aimingModel = m_KeepHipModel(p_Op, s_Weapon, s_Data, p_Args.unlock)
			end
		else
			if s_Before.aimingModel ~= nil then
				m_KeepHipModel(p_Op, s_Weapon, s_Data, p_Args.unlock, s_Before.aimingModel)
			end

			if s_Before.reticle then
				m_RemoveReticle(p_Op, s_Weapon, s_Data, p_Args.unlock)
				s_Note.reticle = nil
			end
		end

		s_Note.lens = s_Lens
		m_SaveNotes(p_Op, s_Weapon, s_Notes)

		if p_Args.reticle ~= nil then
			local s_Reticle = p_Args.reticle
			local s_Ok, s_Error = self:SetReticle(p_Op, { weapon = s_Weapon, unlock = p_Args.unlock, model = s_Reticle.model,
				transform = s_Reticle.transform, file = s_Reticle.file, color = s_Reticle.color, isOfLens = true })
			m_Check(s_Ok, s_Error)
		end

		return { copied = p_Op.m_Copied }
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Deployment screen

---Puts an attachment first in its list. A player who never chose one of this type gets the first that he has unlocked.
---@param p_Args table { weapon, unlock }
function WeaponAttachments:PutFirst(p_Op, p_Args)
	return m_Run(function()
		local s_Lists = m_Lists(p_Op, m_Data(p_Op, p_Args.weapon))
		local s_List = m_ListOf(s_Lists, p_Args.unlock)

		s_List.part = m_Check(p_Op:Own(p_Args.weapon, s_List.part))
		table.insert(s_List.unlocks, 1, table.remove(s_List.unlocks, m_IndexOf(s_List.unlocks, p_Args.unlock)))
		s_List.changed = true
		m_SaveLists(p_Op, s_Lists)
	end)
end

---Gives every player the attachment with the weapon, also in the slots where the game has no choice of attachments.
---@param p_Args table { weapon, unlock or nil }
function WeaponAttachments:SetExtra(p_Op, p_Args)
	return m_Run(function()
		m_Data(p_Op, p_Args.weapon)
		m_Check(p_Op:Set(p_Args.weapon, 'Extra', p_Args.unlock or EbxEdits.NULL_REFERENCE))
	end)
end

---@param p_Args table { weapon, unlock, description, picture, image }, see WeaponLoadouts:SetMenu. picture is the unlock of
---another attachment.
function WeaponAttachments:SetMenu(p_Op, p_Args)
	return m_Run(function()
		local s_Notes = m_Notes(p_Op, p_Args.weapon)
		m_CustomNote(s_Notes, p_Args.unlock).menu = m_Check(WeaponLoadouts:MenuNote(p_Args))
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

-- ---------------------------------------------------------------------------------------------
-- Models from Blender

---@param p_Model table an entry of WeaponModels
---@return boolean shows whether the attachment has this version of the model
function WeaponAttachments:Shows(p_Op, p_Weapon, p_Unlock, p_Model)
	local s_Sockets = m_Sockets(p_Op, m_Check(GameplayEdits:WeaponData(p_Weapon)), p_Unlock)

	for _, l_Item in ipairs(m_ObjectsOf(p_Op, s_Sockets)) do
		if m_Same(p_Op:Get(l_Item.object, 'Asset1p'), p_Model) then
			return true
		end
	end

	return false
end

---Switches on the attachments with this model that wait for a place on another held model. Both came in one file, so
---Blender shows where they sit on it.
---@return table|nil result, string|nil error
function WeaponAttachments:KeepOn(p_Op, p_Weapon, p_Model)
	return m_Run(function()
		for _, l_Note in ipairs(m_Notes(p_Op, p_Weapon)) do
			if l_Note.otherModel and self:Shows(p_Op, p_Weapon, l_Note.unlock, p_Model) then
				local s_Ok, s_Error = self:Place(p_Op, { weapon = p_Weapon, unlock = l_Note.unlock, objects = {} })
				m_Check(s_Ok, s_Error)
			end
		end
	end)
end

---A new version of an attachment's model came in for a weapon. Call it before the references to the earlier versions
---change. An attachment that is still where Blender had it follows its place there, all others stay where they are. An
---object becomes one of the other type when the model gets its first part on a joint or loses the last.
---@param p_Model table the new version, an entry of WeaponModels
---@return table|nil result, string|nil error
function WeaponAttachments:NewVersion(p_Op, p_Model, p_Weapon)
	return m_Run(function()
		local s_Uses, s_New = {}, {}
		local s_Data = m_Data(p_Op, p_Weapon)

		for _, l_Item in ipairs(m_ObjectsOf(p_Op, m_Check(p_Op:Get(s_Data, 'Sockets')))) do
			local s_Mesh = p_Op:Get(l_Item.object, 'Asset1p')
			local s_Old = not m_IsEmpty(s_Mesh) and WeaponModels:Find(s_Mesh.instance) or nil

			if s_Old ~= nil and s_Old.key == p_Model.key then
				table.insert(s_Uses, { object = l_Item.object, socket = l_Item.socket, model = s_Old })
			end
		end

		for _, l_Use in ipairs(s_Uses) do
			if (l_Use.model.place == nil) ~= (p_Model.place == nil) then
				m_RemoveTransforms(p_Op, s_Data, l_Use.object)
				s_New[l_Use.object.instance] = m_NewObject(p_Op, p_Weapon, s_Data, p_Model)
			elseif p_Model.place ~= nil and m_Same(m_Check(p_Op:Get(l_Use.object, 'Transform')), l_Use.model.place) then
				m_SetTransform(p_Op, p_Weapon, s_Data, l_Use.object, p_Model.place)
			end
		end

		if next(s_New) == nil then
			return
		end

		m_Check(p_Op:Repoint(p_Weapon, s_New))
		m_SaveNotes(p_Op, p_Weapon, (GameplayEdits.MapReferences(m_Notes(p_Op, p_Weapon), s_New)))

		for _, l_Use in ipairs(s_Uses) do
			local s_Object = s_New[l_Use.object.instance]

			if s_Object ~= nil and p_Model.place ~= nil then
				local s_Transform, s_Bone = m_StartOf(p_Op, p_Weapon, s_Data, m_Notes(p_Op, p_Weapon), p_Model)
				m_Check(p_Op:Set(m_Check(p_Op:Own(p_Weapon, l_Use.socket)), 'BoneName', s_Bone))
				m_SetTransform(p_Op, p_Weapon, s_Data, s_Object, s_Transform)
			end
		end
	end)
end

WeaponAttachments = WeaponAttachments()

return WeaponAttachments
