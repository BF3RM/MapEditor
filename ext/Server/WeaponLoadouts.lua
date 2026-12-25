---@class WeaponLoadouts
---Weapons in the kits of the open level, and the name and pictures of new weapons in the deployment screen.
---
---A kit has one CustomizationUnlockParts for each slot. Its SelectableUnlocks are the choices of the player. They hold
---the unlock of the weapon itself, because every peer has registered that one.
---
---The menu text of a new weapon is the note 'menu' of the weapon: { name, description, picture, image }, all optional.
---The game shows the description of gadgets and grenades only. The values in its information panel come from the weapon.
---picture is the unlock of the weapon whose pictures it shows. image is a file of the author, { name, handle }, and is
---used in the built mod in place of picture. The handle names the copy in the store of AssetCompiler.
WeaponLoadouts = class 'WeaponLoadouts'

local EbxEdits = require '__shared/EbxEdits'

local CHOICES = 'SelectableUnlocks'

-- By the index in the weapon table of a kit. The menu shows the choices of 4 and then those of 2 as one list, and saves
-- the player's gadget by its position there. In the slots after 5 it has no list, and the
-- player gets the first choice.
local SLOTS = {
	[0] = 'Primary',
	[1] = 'Secondary',
	[2] = 'Gadget 1',
	[4] = 'Gadget 1, first choices',
	[5] = 'Gadget 2',
	[6] = 'Grenade',
	[7] = 'Knife',
}

function WeaponLoadouts:__init()
	self.m_SentMenu = json.encode({ menu = {}, lenses = {} })

	GameplayEdits:AddOp('loadouts', function() return self:List() end, true)
	GameplayEdits:AddOp('assignWeapon', function(...) return self:Assign(...) end)
	GameplayEdits:AddOp('unassignWeapon', function(...) return self:Unassign(...) end)
	GameplayEdits:AddOp('weaponMenu', function(...) return self:SetMenu(...) end)
end

-- 'us' and 'assault' for the kit USAssault, and for USAssault_xp4 of the Aftermath maps. nil for the kits of Gun Master
-- (_gm) and Scavenger (_xp4_scv), where the mode gives out the weapons.
local function m_Role(p_Kit)
	return p_Kit.name:lastSegment():lower():gsub('_xp4$', ''):match('^([ur][su])(%a+)$')
end

---The client puts the name of the deployment screen in place of the asset name, by the identifier.
---@return string name, integer|nil identifier
local function m_Name(p_Unlock)
	local s_Entry = GameplayEdits:EntryOf(tostring(p_Unlock.instanceGuid):lower())

	if s_Entry ~= nil and s_Entry.name ~= nil then
		return s_Entry.name
	end

	return (Asset(p_Unlock).name:lastSegment():gsub('^U_', '')), UnlockAssetBase(p_Unlock).identifier
end

local function m_Choices(p_Part)
	local s_Choices = {}

	for _, l_Unlock in pairs(p_Part.selectableUnlocks) do
		if l_Unlock ~= nil then
			local s_Choice = EbxEdits.Reference(l_Unlock)
			s_Choice.name, s_Choice.identifier = m_Name(l_Unlock)
			table.insert(s_Choices, s_Choice)
		end
	end

	return s_Choices
end

local function m_Slots(p_Kit)
	local s_Slots = {}
	local s_Parts = p_Kit.weaponTable and CustomizationTable(p_Kit.weaponTable).unlockParts or {}

	for i = 1, #s_Parts do
		if SLOTS[i - 1] ~= nil then
			local s_Part = CustomizationUnlockParts(s_Parts[i])
			table.insert(s_Slots, { index = i - 1, label = SLOTS[i - 1], part = EbxEdits.Reference(s_Part), choices = m_Choices(s_Part),
				inMenu = i <= 6 })
		end
	end

	return s_Slots
end

---The kits of every team in this level and mode, with the choices of each slot. everyLevel tells that a built mod changes
---this class on every level.
function WeaponLoadouts:List()
	local s_Kits = {}
	local s_ByGuid = {}
	local s_Iterator = EntityManager:GetIterator('ServerTeamEntity')
	local s_Entity = s_Iterator:Next()

	while s_Entity ~= nil do
		local s_TeamData = TeamEntityData(s_Entity.data)
		local s_Team = s_TeamData.team and TeamData(s_TeamData.team)

		for i = 1, s_Team and #s_Team.soldierCustomization or 0 do
			local s_Kit = SoldierCustomizationAsset(s_Team.soldierCustomization[i])
			local s_Guid = tostring(s_Kit.instanceGuid)

			if s_ByGuid[s_Guid] == nil then
				s_ByGuid[s_Guid] = { name = s_Kit.name:lastSegment(), everyLevel = m_Role(s_Kit) ~= nil, teams = {},
					slots = m_Slots(s_Kit) }
				table.insert(s_Kits, s_ByGuid[s_Guid])
			end

			table.insert(s_ByGuid[s_Guid].teams, tonumber(s_TeamData.id))
		end

		s_Entity = s_Iterator:Next()
	end

	for _, l_Kit in ipairs(s_Kits) do
		table.sort(l_Kit.teams)
	end

	return { level = SharedUtils:GetLevelName():lastSegment(), mode = SharedUtils:GetCurrentGameMode(), kits = s_Kits }
end

---The ids of the teams whose kits have one of the weapons that a build adds.
---@param p_Choices table[] of WeaponLoadouts:Choices
---@return table<integer, boolean>
function WeaponLoadouts:TeamsWith(p_Choices)
	local s_Added = {}
	local s_Teams = {}

	for _, l_Choice in ipairs(p_Choices) do
		if l_Choice.weapon ~= nil then
			s_Added[l_Choice.weapon.instance:lower()] = true
		end
	end

	for _, l_Kit in ipairs(self:List().kits) do
		for _, l_Slot in ipairs(l_Kit.slots) do
			for _, l_Weapon in ipairs(l_Slot.choices) do
				if s_Added[l_Weapon.instance:lower()] then
					for _, l_Team in ipairs(l_Kit.teams) do
						s_Teams[l_Team] = true
					end
				end
			end
		end
	end

	return s_Teams
end

---{ weapon = its unlock, part = the slot's part in List, replace = the choice it takes the place of, or nil }
function WeaponLoadouts:Assign(p_Op, p_Args)
	local s_Unlock, s_Error = GameplayEdits:FindUnlock(p_Args.weapon)

	if s_Unlock == nil then
		return nil, s_Error
	end

	local s_Weapon = EbxEdits.Reference(s_Unlock)

	if p_Op:Find(p_Args.part, CHOICES, s_Weapon) ~= nil then
		return nil, 'This weapon is already a choice in that slot.'
	end

	local s_Choices, s_ReadError = p_Op:Get(p_Args.part, CHOICES)

	if s_Choices == nil then
		return nil, s_ReadError
	end

	local s_Position = #s_Choices + 1

	if p_Args.replace ~= nil then
		local s_Index = p_Op:Find(p_Args.part, CHOICES, p_Args.replace)

		if s_Index == nil then
			return nil, 'The weapon to replace is no longer in that slot.'
		end

		s_Position = s_Index + 1
	end

	s_Choices[s_Position] = s_Weapon

	return p_Op:Set(p_Args.part, CHOICES, s_Choices)
end

---{ weapon, part }
function WeaponLoadouts:Unassign(p_Op, p_Args)
	local s_Index = p_Op:Find(p_Args.part, CHOICES, p_Args.weapon)

	if s_Index == nil then
		return nil, 'This weapon is not a choice in that slot.'
	end

	return p_Op:Remove(p_Args.part, CHOICES, s_Index)
end

---The menu text and pictures to save: { name, description, picture, image }. image is the name of a file in images
---(AuthorFiles), or the image that was saved before.
---@return table|nil menu, string|nil error
function WeaponLoadouts:MenuNote(p_Args)
	local s_Image = p_Args.image

	if type(s_Image) == 'string' then
		local s_Handle, s_StoreError = AuthorFiles:Store('images', s_Image)

		if s_Handle == nil then
			return nil, s_StoreError
		end

		s_Image = { name = s_Image, handle = s_Handle }
	end

	return {
		name = p_Args.name ~= '' and p_Args.name or nil,
		description = p_Args.description ~= '' and p_Args.description or nil,
		picture = p_Args.picture,
		image = s_Image,
	}
end

---{ weapon, name, description, picture, image }. Without a field the menu shows the name of the weapon in the project, and
---the description and pictures of its source.
function WeaponLoadouts:SetMenu(p_Op, p_Args)
	local s_Entry = GameplayEdits:EntryOf(tostring(p_Args.weapon.instance):lower())

	if s_Entry == nil or s_Entry.parts == nil then
		return nil, 'Only a new weapon can have its own name and pictures. Duplicate this weapon first.'
	end

	local s_Menu, s_Error = self:MenuNote(p_Args)

	if s_Menu == nil then
		return nil, s_Error
	end

	return p_Op:Note(p_Args.weapon, 'menu', next(s_Menu) ~= nil and s_Menu or nil)
end

local function m_PrimaryFire(p_Unlock)
	local s_Weapon = SoldierWeaponData(SoldierWeaponBlueprint(p_Unlock.weapon).object)

	return FiringFunctionData(WeaponFiringData(s_Weapon.weaponFiring).primaryFire)
end

---The name of the author's own ammunition, or nil for the game's. A weapon's private copy of either has no name.
local function m_AmmunitionName(p_Projectile)
	local s_Copy = GameplayEdits.m_Copies[p_Projectile]

	while s_Copy ~= nil and s_Copy.entry.name == nil do
		s_Copy = GameplayEdits.m_Copies[s_Copy.source]
	end

	return s_Copy and s_Copy.entry.name
end

---The values for the information panel of the menu, or nil while the weapon is not loaded.
local function m_Panel(p_Weapon, p_Stock)
	local s_Unlock, s_Source = GameplayEdits:FindUnlock(p_Weapon), GameplayEdits:FindUnlock(p_Stock)

	if s_Unlock == nil or s_Source == nil then
		return nil
	end

	local s_Fire = m_PrimaryFire(s_Unlock)
	local s_Projectile, s_StockProjectile = s_Fire.shot.projectileData, m_PrimaryFire(s_Source).shot.projectileData
	local s_IsOther, s_Name = false, nil

	if s_Projectile ~= nil and s_StockProjectile ~= nil then
		local s_Id, s_StockId = tostring(s_Projectile.instanceGuid):lower(), tostring(s_StockProjectile.instanceGuid):lower()
		s_IsOther = s_Id ~= s_StockId and not GameplayEdits:IsCopyOf(s_Id, s_StockId)
		s_Name = m_AmmunitionName(s_Id)
	end

	local s_Modes = { [s_Fire.fireLogic.fireLogicType] = true }

	for _, l_Mode in ipairs(s_Fire.fireLogic.fireLogicTypeArray) do
		s_Modes[l_Mode] = true
	end

	local s_Burst = s_Modes[FireLogicType.fltBurstFire] == true
	local s_Automatic = s_Modes[FireLogicType.fltAutomaticFire] == true

	return {
		magazine = s_Fire.ammo.magazineCapacity,
		otherProjectile = s_IsOther,
		ammunition = s_Name,
		-- The game shows the rate of automatic fire also for a weapon with a faster burst, such as the AN-94.
		rate = (s_Burst and not s_Automatic) and s_Fire.fireLogic.rateOfFireForBurst or s_Fire.fireLogic.rateOfFire,
		burst = s_Burst,
		automatic = s_Automatic,
		bolt = s_Modes[FireLogicType.fltSingleFireWithBoltAction] == true,
		single = s_Modes[FireLogicType.fltSingleFire] == true or s_Modes[FireLogicType.fltHoldAndRelease] == true or
			s_Modes[FireLogicType.fltDetonatedFiring] == true,
	}
end

---The menu entries of all new weapons, attachments and vehicles, for ProjectLevel.SetWeaponMenu, and the images that the build has
---to make for them, each the texture name of an entry and a file in the store.
---@param p_Records table[] of GameplayEdits:ExportForProject
---@return table[] menu, table[] images
function WeaponLoadouts:Menu(p_Records)
	local s_Copies = {}
	local s_Texts = {}

	for _, l_Record in ipairs(p_Records) do
		if l_Record.kind == 'duplicate' then
			s_Copies[l_Record.instanceGuid:lower()] = l_Record
		elseif l_Record.scope == 'note' and l_Record.field == '@menu' then
			s_Texts[l_Record.instanceGuid:lower()] = l_Record.value
		end
	end

	local s_Menu = {}
	local s_Images = {}
	local s_Taken = {}

	---@param p_Text table what the author set, see MenuNote
	local function Add(p_Unlock, p_Name, p_Text)
		-- A copy of something new shows what the game's record at the start has.
		local s_Source = p_Unlock

		while s_Copies[s_Source.instance:lower()] ~= nil do
			local s_Copy = s_Copies[s_Source.instance:lower()]
			s_Source = { partition = s_Copy.partitionGuid, instance = s_Copy.sourceInstanceGuid }
		end

		local s_Texture = nil

		if p_Text.image ~= nil then
			-- The menu's script takes only a path that starts with exactly 'UI/Art/' as an image.
			s_Texture = 'UI/Art/WeaponImages/' .. p_Text.image.handle

			-- Several can have the same image.
			if not s_Taken[s_Texture] then
				s_Taken[s_Texture] = true
				table.insert(s_Images, { name = s_Texture, file = p_Text.image.handle,
					label = 'The picture ' .. p_Text.image.name .. ' of ' .. p_Name })
			end
		end

		local s_Entry = { unlock = p_Unlock, source = s_Source, name = p_Text.name or p_Name, description = p_Text.description,
			picture = p_Text.picture, texture = s_Texture }
		table.insert(s_Menu, s_Entry)

		return s_Entry
	end

	for _, l_Record in ipairs(p_Records) do
		local s_Unlock = { partition = l_Record.partitionGuid, instance = l_Record.instanceGuid }

		if l_Record.kind == 'duplicate' and l_Record.parts ~= nil then
			local s_Entry = Add(s_Unlock, l_Record.name, s_Texts[l_Record.instanceGuid:lower()] or {})
			s_Entry.panel = m_Panel(s_Unlock, s_Entry.source)
		elseif l_Record.kind == 'duplicate' and l_Record.name ~= nil and
			(l_Record.type == 'VehicleBlueprint' or l_Record.type == 'ValueUnlockAsset') then
			Add(s_Unlock, l_Record.name, s_Texts[l_Record.instanceGuid:lower()] or {})
		elseif l_Record.scope == 'note' and l_Record.field == '@attachments' then
			local s_Weapon = GameplayEdits:FindUnlock(s_Unlock)

			for _, l_Note in ipairs(l_Record.value) do
				if l_Note.custom then
					local s_Entry = Add(l_Note.unlock, l_Note.name, l_Note.menu or {})

					-- The first person model is in the bundle of another weapon.
					if s_Weapon ~= nil and l_Note.files ~= nil then
						s_Entry.files = { weapon = Blueprint(s_Weapon.weapon).name, from = l_Note.files }
					end

					-- One that does not come from an attachment of the game has no text of the game that fits.
					if l_Note.isBlank and s_Entry.description == nil then
						s_Entry.description = ''
					end
				end
			end
		end
	end

	return s_Menu, s_Images
end

-- The class and slot of a list of choices, or nil for another list and for the kits of Gun Master and Scavenger.
local function m_SlotOf(p_Record)
	if p_Record.field ~= CHOICES or p_Record.scope == 'note' then
		return nil
	end

	local s_Partition = ResourceManager:FindDatabasePartition(Guid(p_Record.partitionGuid))
	local s_Kit = s_Partition and s_Partition.primaryInstance

	if s_Kit == nil or not s_Kit:Is('SoldierCustomizationAsset') then
		return nil
	end

	s_Kit = SoldierCustomizationAsset(s_Kit)
	local s_Team, s_Class = m_Role(s_Kit)

	for _, l_Slot in ipairs(s_Team and m_Slots(s_Kit) or {}) do
		if l_Slot.part.instance == p_Record.instanceGuid:lower() then
			return { team = s_Team, class = s_Class, slot = l_Slot.index }
		end
	end
end

local function m_Set(p_List)
	local s_Set = {}

	for _, l_Item in ipairs(p_List) do
		s_Set[l_Item.instance:lower()] = true
	end

	return s_Set
end

-- What was added to, replaced in and taken out of p_Stock: { weapon, replaces }, one of them can be nil.
local function m_ListChanges(p_Stock, p_Value)
	local s_InStock, s_InValue = m_Set(p_Stock), m_Set(p_Value)
	local s_Changes = {}
	local s_Old, s_New = 1, 1

	while p_Stock[s_Old] ~= nil or p_Value[s_New] ~= nil do
		local s_Removed, s_Added = p_Stock[s_Old], p_Value[s_New]
		s_Removed = s_Removed and not s_InValue[s_Removed.instance:lower()] and s_Removed or nil
		s_Added = s_Added and not s_InStock[s_Added.instance:lower()] and s_Added or nil

		if s_Removed ~= nil or s_Added ~= nil then
			table.insert(s_Changes, { weapon = s_Added, replaces = s_Removed })
			s_Old = s_Old + (s_Removed and 1 or 0)
			s_New = s_New + (s_Added and 1 or 0)
		else
			s_Old, s_New = s_Old + 1, s_New + 1
		end
	end

	return s_Changes
end

---The choices of the project for ProjectLevel.SetLoadouts. The editor keeps the whole list of a slot of one kit. A mod
---gets only what differs from the game's list, by class and slot, so it works with the kits of every level and beside
---other mods.
---@param p_Records table[] of GameplayEdits:ExportForProject
---@return table[] choices, table[] the other records
function WeaponLoadouts:Choices(p_Records)
	local s_Choices, s_Others = {}, {}

	for _, l_Record in ipairs(p_Records) do
		local s_Slot = m_SlotOf(l_Record)

		if s_Slot == nil or l_Record.stock == nil then
			table.insert(s_Others, l_Record)
		else
			for _, l_Change in ipairs(m_ListChanges(l_Record.stock, l_Record.value)) do
				local s_Unlock = l_Change.weapon and GameplayEdits:FindUnlock(l_Change.weapon)
				table.insert(s_Choices, { team = s_Slot.team, class = s_Slot.class, slot = s_Slot.slot,
					weapon = l_Change.weapon, name = s_Unlock and m_Name(s_Unlock), replaces = l_Change.replaces })
			end
		end
	end

	return s_Choices, s_Others
end

---Sends the menu entries and the lenses of the sights to every client, also to one that joins later. They change with the
---weapons, their values and the notes.
---@param p_Records table[] of GameplayEdits:CopiesAndNotes
function WeaponLoadouts:SendMenu(p_Records)
	local s_Menu = self:Menu(p_Records)

	-- Only a built mod has the textures.
	for _, l_Entry in ipairs(s_Menu) do
		l_Entry.texture = nil
	end

	local s_Json = json.encode({ menu = s_Menu, lenses = ScopeLens:Lenses(p_Records) })

	if s_Json ~= self.m_SentMenu then
		self.m_SentMenu = s_Json
		NetEvents:BroadcastRetainedLocal('WeaponLoadouts:Menu', s_Json)
	end
end

WeaponLoadouts = WeaponLoadouts()

return WeaponLoadouts
