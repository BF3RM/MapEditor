-- Loads a mod that Rime built, a level project (from ext/Server/BuildLevel.lua) or a Blender asset,
-- with the level and mode it was built for. Data without a map loads with every level, as a project of weapons does.
-- The mod's ext/Shared/__init__.lua calls Start with the build's data.
-- MapEditor requires the same file for Test Build and calls Start and Stop itself.
-- The placed objects are ReferenceObjectData in WorldPartData from the project's own bundle. The changes to the
-- level's own objects are applied to their ReferenceObjectData while the level loads.
-- Bundles of other levels that placed objects come from load before the level bundle and add their registry, as
-- MapEditor's ProjectDependencies does. The bundle data.shaderBundle has the edited shaders. It loads after the level, because
-- the game takes a shader from the last bundle that has it. The client applies material overrides. The edits of
-- stock containers (EbxEdits records: field writes, array adds and removes, duplicates) are written in place, on both
-- realms, when their partition loads with the level or at Level:LoadResources when it is already loaded, before any
-- entity exists. Level and subworld owners get theirs just before the level creates its buses. An object with its own
-- records (instance edits) gets a copy of its blueprint path with them written in, at the same point.
-- A mod with a level of its own (data.level) adds it to the game's list of levels, see AddLevel.
-- An asset build has no level objects. data.asset is the runtime record of its Rime build with the saved placement. Its
-- blueprint is created on both realms at the saved placement, or three metres behind the first soldier on foot, which
-- the server sends to the clients. The client event <superbundle>:Input with an input name and a number sets the
-- asset's animation conditions.
-- Stop removes the handlers. It does not revert a level that already loaded with the project: field writes stay until
-- their partition loads again, array edits and the flags they raised go back at the next level load.
local ProjectLevel = {}

-- The priority of the hook that adds the bundles of the project to those of the level.
ProjectLevel.BUNDLES_PRIORITY = 100

local EbxEdits = require '__shared/EbxEdits'

-- MapEditor's client replaces this global with a class of its own after it loads this file.
local UIManager = UIManager

-- The build's data, and what of it is in effect in the current game mode (SelectProject).
local project
local data
local map
local mode
local dependencies
local levelName
local inserted = false

-- The primary LevelData stays loaded across a restart of the same level and keeps the patch, so it is patched
-- once per load of its partition.
local levelGuids
local patched = false

-- What points into the game mode's bundle (vehicles) has a bundle of its own that loads with that one, and its world
-- parts join the mode's SubWorldData, so it unloads with what it points at: data.subWorld = { name, bundle, blueprints }.
-- That subworld loads again at a restart of the same level, so it is patched at each of its loads.
local subWorldGuids
local subWorldInserted = false
local subWorldPatched = false

-- Event subscriptions and the bundle hook of the running project, for Stop.
local subscriptions = {}
local waterHook
local bundleHook

-- Static models whose copied mesh carries edited materials, by the instance guid of their StaticModelEntityData.
local materials = {}

-- The project's records (EbxEdits) of stock containers by lowercase partition guid of their target, in record order.
local edits = {}

-- The asset build's placement, whether the level is ready to create it and the bus that holds its entities.
local assetPosition
local assetReady = false
local assetBus

local function Find(p_Reference)
	return ResourceManager:FindInstanceByGuid(Guid(p_Reference.PartitionGuid), Guid(p_Reference.InstanceGuid))
end

local function Writable(p_Instance)
	p_Instance = EbxEdits.Typed(p_Instance)
	p_Instance:MakeWritable()
	return p_Instance
end

local function Transform(v)
	return LinearTransform(Vec3(v[1], v[2], v[3]), Vec3(v[4], v[5], v[6]), Vec3(v[7], v[8], v[9]), Vec3(v[10], v[11], v[12]))
end

---@param p_Name string|nil see VariationName in BuildLevel.lua
local function SetVariation(p_Reference, p_Name)
	if not p_Name then return end
	if p_Name == '' then
		p_Reference.objectVariation = nil
		return
	end
	local variation = ResourceManager:SearchForDataContainer(p_Name)
	if variation then
		p_Reference.objectVariation = ObjectVariation(variation)
	else
		print('Could not find the variation ' .. p_Name)
	end
end

-- The unlock identifiers with an entry of this mod in the client's menu.
local menuIdentifiers = {}
-- The names of those entries by identifier.
local menuNames = {}

-- The bundles of other weapons with first person models of attachments: the bundle of a weapon -> a list of names. Every
-- held weapon loads its own bundle, and only the files that it shows.
local attachmentBundles = {}
local attachmentHook

local WEAPON_BUNDLE = '_SoldierWeaponBundle'

local function OnLoadWeapon(hook, bundles, compartment)
	local added = {}
	for _, bundle in ipairs(bundles) do
		for _, other in ipairs(attachmentBundles[bundle:lower()] or {}) do
			table.insert(added, other)
		end
	end
	if #added > 0 then
		table.move(added, 1, #added, #bundles + 1, bundles)
		hook:Pass(bundles, compartment)
	end
end

local function SetAttachmentBundles(p_Entries)
	attachmentBundles = {}
	local added = {}
	for _, entry in ipairs(p_Entries) do
		if entry.files then
			local weapon = (entry.files.weapon .. WEAPON_BUNDLE):lower()
			local other = entry.files.from .. WEAPON_BUNDLE
			if not added[weapon .. other] then
				added[weapon .. other] = true
				attachmentBundles[weapon] = attachmentBundles[weapon] or {}
				table.insert(attachmentBundles[weapon], other)
			end
		end
	end
	if next(attachmentBundles) and not attachmentHook then
		attachmentHook = Hooks:Install('ResourceManager:LoadBundles', 100, OnLoadWeapon)
	elseif not next(attachmentBundles) and attachmentHook then
		attachmentHook:Uninstall()
		attachmentHook = nil
	end
end

---The bundles that a weapon needs besides its own, by the name of its bundle.
function ProjectLevel.AttachmentBundles(p_Bundle)
	return attachmentBundles[p_Bundle:lower()] or {}
end

-- The game's description of an unlock in the deployment screen, below p_Asset (UI/UIMetadata).
local function FindItemDescription(p_Asset, p_Identifier)
	for _, item in pairs(p_Asset.items) do
		for _, identifier in pairs(UIItemDescription(item).itemIds) do
			if identifier == p_Identifier then
				return EbxEdits.Typed(item)
			end
		end
	end
	for _, child in pairs(p_Asset.children) do
		local found = FindItemDescription(UIItemDescriptionAsset(child), p_Identifier)
		if found then
			return found
		end
	end
end

---What the menus say about weapons, vehicles and upgrades of vehicles, by their MenuIdentifier: the names in the language of
---the player's game, and true for each item that the deployment screen shows a description of. Client only.
function ProjectLevel.MenuTexts()
	local names, described = {}, {}
	local function Add(p_Asset)
		for _, item in pairs(p_Asset.items) do
			local description = item:Is('UIWeaponDescription') and UIWeaponDescription(item) or
				item:Is('UIVehicleDescription') and UIVehicleDescription(item) or
				item:Is('UIVehicleUnlockDescription') and UIVehicleUnlockDescription(item)
			if description then
				local name = UIManager:GetLocalizedText(description.name)
				for _, identifier in pairs(description.itemIds) do
					if name and name ~= '' and not names[identifier] then
						names[identifier] = name
					end
				end
			elseif item:Is('UIKitItemDescription') then
				for _, identifier in pairs(UIKitItemDescription(item).itemIds) do
					described[identifier] = true
				end
			end
		end
		for _, child in pairs(p_Asset.children) do
			Add(UIItemDescriptionAsset(child))
		end
	end
	local metadata = ResourceManager:SearchForDataContainer('UI/UIMetadata')
	if metadata then Add(UIItemDescriptionAsset(metadata)) end
	return names, described
end

-- Puts a weapon's own magazine, rate and fire modes into the texts of its source. Those are written like
-- '30 [5.45x39mm WP]' and '650', or are keys of a localized text. Their number leaves out the round in the chamber.
local function SetPanel(p_Entry, p_Panel)
	local ammo = UIManager:GetLocalizedText(p_Entry.ammo) or p_Entry.ammo
	local shown = tonumber(ammo:match('^%d+'))
	local isShown = shown and (p_Panel.magazine == shown or p_Panel.magazine == shown + 1)
	local magazine = p_Panel.magazine > 0 and string.format('%.0f', isShown and shown or p_Panel.magazine) or ''
	if p_Panel.ammunition then
		p_Entry.ammo = magazine .. ' [' .. p_Panel.ammunition .. ']'
	elseif p_Panel.otherProjectile then
		p_Entry.ammo = magazine
	elseif shown and not isShown then
		p_Entry.ammo = magazine .. ammo:gsub('^%d+', '')
	end
	-- The game's word is a judgement of the whole weapon, so there is none for another projectile.
	if p_Panel.otherProjectile then
		p_Entry.range = ''
	end

	local isBolt = p_Entry.rateOfFire == 'ID_P_FRATE_BOLT' or p_Entry.rateOfFire == 'ID_P_FRATE_PUMP'
	if p_Panel.automatic or p_Panel.burst then
		p_Entry.rateOfFire = string.format('%.0f', p_Panel.rate)
	elseif p_Panel.bolt then
		-- Some of the game's weapons with a bolt have another text here, such as the M26.
		if tonumber(p_Entry.rateOfFire) then p_Entry.rateOfFire = 'ID_P_FRATE_BOLT' end
	elseif isBolt or tonumber(p_Entry.rateOfFire) then
		p_Entry.rateOfFire = 'ID_P_FRATE_SEMI'
	end

	p_Entry.fireModeSingle = p_Panel.single or p_Panel.bolt
	p_Entry.fireModeBurst = p_Panel.burst
	p_Entry.fireModeAuto = p_Panel.automatic
end

-- The number by which the game finds the name and the pictures of a weapon, an attachment or a vehicle.
local function MenuIdentifier(p_Item)
	if p_Item:Is('VehicleBlueprint') then
		return VehicleEntityData(VehicleBlueprint(p_Item).object).hudData.vehicleItemHash
	end
	return UnlockAssetBase(p_Item).identifier
end

---@param p_Spawner string the guid of the spawner of a new place for vehicles
---@return string guid of the prefab that holds it until the level loads again
function ProjectLevel.PlacePrefab(p_Spawner)
	return EbxEdits.CopyGuid(p_Spawner, p_Spawner):lower()
end

---Gives new weapons, attachments and vehicles their name and pictures in the deployment screen and the kill feed, in place of the
---earlier list. Client only. The rest of an entry, such as the category, comes from the game's record it was made from.
---@param p_Weapons table[] unlock, source and picture (references to unlocks or vehicles, picture optional), name, description,
---texture (the image in the bundle data.menuBundle, the same name with _small and _unlock is its icon and its large image)
---panel (the values for the information panel: magazine, otherProjectile, ammunition (name, optional), rate, single, burst, automatic, bolt)
---and files (for an attachment with a model of another weapon: the blueprint names of the weapon and of the other one, from)
function ProjectLevel.SetWeaponMenu(p_Weapons)
	for _, identifier in ipairs(menuIdentifiers) do
		UIManager:RemoveItemDescription(identifier)
	end
	menuIdentifiers = {}
	menuNames = {}
	SetAttachmentBundles(p_Weapons)
	if #p_Weapons == 0 then return end

	local metadata = UIItemDescriptionAsset(ResourceManager:SearchForDataContainer('UI/UIMetadata'))
	local function DescriptionOf(p_Unlock)
		local unlock = EbxEdits.Find(p_Unlock)
		return unlock and FindItemDescription(metadata, MenuIdentifier(unlock))
	end

	for _, weapon in ipairs(p_Weapons) do
		local unlock = EbxEdits.Find(weapon.unlock)
		local source = DescriptionOf(weapon.source)
		if not unlock or not source then
			print('Could not name ' .. weapon.name .. ' in the menu: ' .. (unlock and 'the game has no entry for its source' or
				'it is not loaded'))
		else
			local entry = EbxEdits.Typed(source:Clone())
			-- The menu translates a text unless it starts with a question mark.
			entry.name = '?' .. weapon.name
			if weapon.description then
				entry.description = '?' .. weapon.description
			end
			if weapon.panel and entry:Is('UIWeaponDescription') then
				SetPanel(entry, weapon.panel)
			end
			local picture = weapon.picture and DescriptionOf(weapon.picture)
			if entry:Is('UIVehicleDescription') then
				entry.texturePath = weapon.texture or picture and picture.texturePath or entry.texturePath
			elseif weapon.texture then
				entry.texturePath = weapon.texture
				entry.iconTexturePath = weapon.texture .. '_small'
				entry.unlockTexturePath = weapon.texture .. '_unlock'
			elseif picture then
				entry.texturePath = picture.texturePath
				entry.iconTexturePath = picture.iconTexturePath
				entry.unlockTexturePath = picture.unlockTexturePath
			end
			local identifier = MenuIdentifier(unlock)
			if UIManager:AddItemDescription(identifier, entry) then
				table.insert(menuIdentifiers, identifier)
				menuNames[identifier] = entry.name
			else
				print('Could not name ' .. weapon.name .. ' in the menu: another item has its identifier')
			end
		end
	end
end

-- The game disconnects a player who sends more than 37 choices, and one of them is that of the soldier.
local MAX_VEHICLE_CHOICES = 36

-- The upgrade tables that SetUpgradeTables gave the teams, as strings of their guids.
local addedTables = {}

-- The name of a table that VehicleUpgrades.lua made for one vehicle.
local OWN_TABLE = '^Gameplay/Vehicles/Upgrades%x+$'

-- The deployment screen shows an own table under the name of its vehicle.
local function NameTable(p_Table, p_Vehicle)
	local identifier = MenuIdentifier(p_Vehicle)
	local metadata = ResourceManager:SearchForDataContainer('UI/UIMetadata')
	local description = metadata and FindItemDescription(UIItemDescriptionAsset(metadata), identifier)
	p_Table:MakeWritable()
	p_Table.nameSid = menuNames[identifier] or description and description.name or p_Table.nameSid
end

local function EachEntity(p_Type, p_Visit)
	local iterator = EntityManager:GetIterator(p_Type)
	local entity = iterator:Next()
	while entity do
		p_Visit(entity)
		entity = iterator:Next()
	end
end

---The deployment screen and the message of a deploying player go through the upgrade tables of his team. This gives every
---team also those of the vehicles that only the project has, in place of the earlier ones. Client only.
---@param p_IsLeaving boolean|nil only takes the earlier ones away
function ProjectLevel.SetUpgradeTables(p_IsLeaving)
	local tables, isUsed, choices = {}, {}, 0
	if not p_IsLeaving then
		EachEntity('ClientVehicleSpawnEntity', function(p_Entity)
			local vehicle = VehicleSpawnReferenceObjectData(p_Entity.data).blueprint
			local customization = vehicle and VehicleEntityData(VehicleBlueprint(vehicle).object).hudData.customization
			local guid = customization and tostring(customization.instanceGuid)
			if guid and not isUsed[guid] then
				isUsed[guid] = true
				customization = VeniceVehicleCustomizationAsset(customization)
				if customization.name:match(OWN_TABLE) then
					NameTable(customization, vehicle)
				end
				choices = choices + #customization.customization.unlockParts
				if choices <= MAX_VEHICLE_CHOICES then
					table.insert(tables, customization)
				else
					print('Players cannot choose the upgrades of ' .. customization.nameSid .. ': a level can have ' ..
						MAX_VEHICLE_CHOICES .. ' choices')
				end
			end
		end)
	end

	local isAdded = {}
	EachEntity('ClientTeamEntity', function(p_Entity)
		local team = TeamEntityData(p_Entity.data).team
		if not team then return end
		team = TeamData(team)
		local has = {}
		for index = #team.vehicleCustomization, 1, -1 do
			local guid = tostring(team.vehicleCustomization[index].instanceGuid)
			if addedTables[guid] then
				team:MakeWritable()
				team.vehicleCustomization:erase(index)
			else
				has[guid] = true
			end
		end
		for _, customization in ipairs(tables) do
			local guid = tostring(customization.instanceGuid)
			if not has[guid] then
				team:MakeWritable()
				team.vehicleCustomization:add(customization)
				isAdded[guid] = true
			end
		end
	end)
	addedTables = isAdded
end

---A client gets the spawn points of the vehicles after the level, but before its player gets a team. Client only.
function ProjectLevel.OnTeamChange(p_Player)
	local player = PlayerManager:GetLocalPlayer()
	if player and player.id == p_Player.id then
		ProjectLevel.SetUpgradeTables()
	end
end

local scopeLenses = {}

---Whether this vu.exe can draw the lens of a sight. A missing function raises an error. Client only.
function ProjectLevel.CanDrawLens()
	return (pcall(function() return ClientUtils.SetScopeLens end))
end

---Makes sights magnify only inside their lens, in place of the earlier list. Client only. An older vu.exe has no such lens,
---so the sights keep the usual zoom.
---@param p_Lenses table[] weapon and sight (the ids of the SoldierWeaponData and of the unlock), center and eye (in the
---space of the bone that carries the sight), radius and exitPupil
function ProjectLevel.SetScopeLenses(p_Lenses)
	if not ProjectLevel.CanDrawLens() then return end

	local isSet = {}
	for _, lens in ipairs(p_Lenses) do
		isSet[lens.weapon .. lens.sight] = true
		ClientUtils:SetScopeLens(Guid(lens.weapon), Guid(lens.sight), Vec3(lens.center.x, lens.center.y, lens.center.z),
			Vec3(lens.eye.x, lens.eye.y, lens.eye.z), lens.radius, lens.exitPupil)
	end
	for _, lens in ipairs(scopeLenses) do
		if not isSet[lens.weapon .. lens.sight] then
			ClientUtils:RemoveScopeLens(Guid(lens.weapon), Guid(lens.sight))
		end
	end
	scopeLenses = p_Lenses
end

-- The kits that a choice goes into. The Aftermath maps have kits of their own. Gun Master (_gm) and Scavenger
-- (_xp4_scv) give out their weapons themselves and stay as they are.
local KITS = { 'gameplay/kits/%s%s', 'gameplay/kits/%s%s_xp4' }

-- What SetLoadouts changed, oldest first: { part, weapon, replaces, index }, references by guid.
local loadoutChanges = {}

local function ChoiceIndex(p_Choices, p_Reference)
	for index = 1, p_Reference and #p_Choices or 0 do
		local choice = p_Choices[index]
		if choice and tostring(choice.instanceGuid):lower() == p_Reference.instance:lower() then
			return index
		end
	end
end

local function ChangeSlot(p_Part, p_Choice, p_Weapon)
	local choices = p_Part.selectableUnlocks
	local index = ChoiceIndex(choices, p_Choice.replaces)
	if ChoiceIndex(choices, p_Choice.weapon) or not index and not p_Weapon then return end
	p_Part:MakeWritable()
	choices = p_Part.selectableUnlocks
	if index then
		choices:erase(index)
	end
	if p_Weapon then
		choices:insert(index or #choices + 1, p_Weapon)
	end
	table.insert(loadoutChanges, {
		part = { partition = tostring(p_Part.partitionGuid), instance = tostring(p_Part.instanceGuid) },
		weapon = p_Choice.weapon,
		replaces = index and p_Choice.replaces,
		index = index
	})
end

local function RevertLoadouts()
	for i = #loadoutChanges, 1, -1 do
		local change = loadoutChanges[i]
		local part = EbxEdits.Find(change.part)
		if part then
			part = CustomizationUnlockParts(part)
			part:MakeWritable()
			local choices = part.selectableUnlocks
			local index = ChoiceIndex(choices, change.weapon)
			if index then
				choices:erase(index)
			end
			local replaced = change.replaces and EbxEdits.Find(change.replaces)
			if replaced then
				choices:insert(math.min(index or change.index, #choices + 1), EbxEdits.Typed(replaced))
			end
		end
	end
	loadoutChanges = {}
end

---Changes the choices of the loaded kits, in place of the earlier list. Everything else in a slot stays, so the
---weapons of several mods can be in one slot. Each peer needs the same choices.
---@param p_Choices table[] team ('us' or 'ru'), class ('assault'), slot (index in the weapon table of the kit, from 0),
---weapon (its unlock, nil to take a weapon out), name (of the weapon, for the log) and replaces (the unlock it takes the
---place of, nil to add one). A weapon whose place is not in the slot is added.
function ProjectLevel.SetLoadouts(p_Choices)
	RevertLoadouts()
	for _, choice in ipairs(p_Choices) do
		local weapon = choice.weapon and EbxEdits.Find(choice.weapon)
		weapon = weapon and EbxEdits.Typed(weapon)
		for _, name in ipairs(KITS) do
			local kit = ResourceManager:SearchForDataContainer(name:format(choice.team, choice.class))
			local slots = kit and SoldierCustomizationAsset(kit).weaponTable
			local part = slots and CustomizationTable(slots).unlockParts[choice.slot + 1]
			if part and choice.weapon and not weapon then
				print('Could not put ' .. (choice.name or choice.weapon.instance) .. ' into the ' .. choice.class ..
					' class: this level does not have it')
			elseif part then
				ChangeSlot(CustomizationUnlockParts(part), choice, weapon)
			end
		end
	end
end

-- Impact effects and sounds that belong to one projectile. A hit shows what the level's material grid has in the row of the
-- projectile's physics material and the column of the surface's, and many projectiles share a material. So such a
-- projectile gets a physics material that nothing uses, with a copy of the row and the column of its own material, and
-- the copy names the other effects and sounds. Its physics property, which gives damage and penetration, stays the same.
local MATERIALS = 'Materials/MaterialContainer'

-- The projectiles with a material of their own: { projectile = reference, stock = index of its shipped pair }.
local impactProjectiles = {}
-- The index of the shipped pair by that of the pair that took its place. A copy of a projectile starts with the pair
-- the projectile has at that time.
local shippedPairs = {}
-- The number of rows the grid was loaded with, while it has more.
local gridRows = nil

local function ImpactGrid()
	local level = ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName())
	local grid = level and LevelData(level).runtimeMaterialGrid
	return grid and MaterialGridData(grid)
end

local function MaterialNames()
	return MaterialContainerAsset(ResourceManager:SearchForDataContainer(MATERIALS)).materialNames
end

local function PairIndex(p_Pair)
	return p_Pair.flagsAndIndex & 0xFFFFFF
end

-- The indices are signed bytes that the engine reads as unsigned.
local function MaterialOf(p_Pair)
	return p_Pair.physicsMaterialIndex & 0xFF
end

-- The index of each pair that FindPair found, by material and property.
local foundPairs = {}

local function FindPair(p_Grid, p_Material, p_Property)
	local function Matches(p_Pair)
		return p_Pair and MaterialOf(p_Pair) == p_Material and p_Pair.physicsPropertyIndex == p_Property
	end

	local key = p_Material .. '/' .. p_Property
	local known = foundPairs[key] and p_Grid.materialPairs[foundPairs[key]]
	if Matches(known) then
		return known
	end
	for index, pair in ipairs(p_Grid.materialPairs) do
		if Matches(pair) then
			foundPairs[key] = index
			return pair
		end
	end
end

-- The physics materials that nothing in the level uses, in the order they are given out. Their data is that of the
-- default material. An index above 127 does not fit in a pair.
local function UnusedMaterials(p_Grid)
	local names = MaterialNames()
	local placeholders, others = {}, {}
	for index = 1, 127 do
		if p_Grid.materialIndexMap[index + 1] == 0 then
			table.insert(names[index + 1] == 'Default' and placeholders or others, index)
		end
	end
	return table.move(others, 1, #others, #placeholders + 1, placeholders)
end

local function CopyCell(p_Cell)
	local copy = MaterialRelationPropertyPair()
	for _, property in ipairs(p_Cell.physicsMaterialProperties) do
		copy.physicsMaterialProperties:add(property)
	end
	for _, property in ipairs(p_Cell.physicsPropertyProperties) do
		copy.physicsPropertyProperties:add(property)
	end
	return copy
end

-- The relation of a type in a cell, with its position there.
local function Relation(p_Cell, p_Type)
	for index, property in ipairs(p_Cell.physicsMaterialProperties) do
		if property:Is(p_Type) then
			return EbxEdits.Typed(property), index
		end
	end
end

-- False when an edit wrote another pair after SetImpacts.
local function HasOwnPair(p_Projectile)
	local pair = p_Projectile.materialPair
	return pair ~= nil and shippedPairs[PairIndex(MaterialContainerPair(pair))] ~= nil
end

local function RevertImpacts()
	local grid = gridRows and ImpactGrid()
	if grid then
		for _, entry in ipairs(impactProjectiles) do
			local projectile = EbxEdits.Find(entry.projectile)
			projectile = projectile and ProjectileEntityData(projectile)
			if projectile and HasOwnPair(projectile) then
				projectile.materialPair = grid.materialPairs[entry.stock + 1]
			end
		end
		for index = 1, #grid.materialIndexMap do
			if grid.materialIndexMap[index] >= gridRows then
				grid.materialIndexMap[index] = 0
			end
		end
		while #grid.interactionGrid > gridRows do
			grid.interactionGrid:erase(#grid.interactionGrid)
			grid.materialProperties:erase(#grid.materialProperties)
		end
		for row = 1, gridRows do
			local items = grid.interactionGrid[row].items
			while #items > gridRows do
				items:erase(#items)
			end
		end
	end
	impactProjectiles = {}
	gridRows = nil
end

-- Adds the row and the column of a material that starts as p_Source, a zero-based row, and returns its row.
local function AddImpactMaterial(p_Grid, p_Source)
	local rows = p_Grid.interactionGrid
	local count = #rows
	for row = 1, count do
		local items = rows[row].items
		items:add(CopyCell(items[p_Source + 1]))
	end
	local added = MaterialInteractionGridRow()
	for column = 1, count + 1 do
		added.items:add(CopyCell(rows[p_Source + 1].items[column]))
	end
	rows:add(added)
	p_Grid.materialProperties:add(CopyCell(p_Grid.materialProperties[p_Source + 1]))
	return count
end

local function SetRelation(p_Cell, p_Relation, p_Index)
	if p_Index then
		p_Cell.physicsMaterialProperties[p_Index] = p_Relation
	else
		p_Cell.physicsMaterialProperties:add(p_Relation)
	end
end

local function SetCellEffect(p_Cell, p_Effect)
	local relation, index = Relation(p_Cell, 'MaterialRelationEffectData')
	local own = relation and MaterialRelationEffectData(relation:Clone()) or MaterialRelationEffectData()
	own.impactEffects:clear()
	if p_Effect then
		own.impactEffects:add(EffectBlueprint(p_Effect))
	end
	SetRelation(p_Cell, own, index)
end

local function SetCellSound(p_Cell, p_Sound)
	local relation, index = Relation(p_Cell, 'MaterialRelationSoundData')
	local own = relation and MaterialRelationSoundData(relation:Clone()) or MaterialRelationSoundData()
	own.impactSound = SoundAsset(p_Sound)
	SetRelation(p_Cell, own, index)
end

---Gives projectiles their own impact effects and sounds, in place of the earlier list. Both realms need the same list,
---because the server sends the material of some hits to the clients.
---@param p_List table[] projectile (a reference) and impacts, a list of { surface = physics material index, effect = a
---reference, empty for no effect, sound = a reference }. A surface keeps the game's effect or sound without one.
---@return boolean complete false when a projectile, an effect or a sound is not here yet
function ProjectLevel.SetImpacts(p_List)
	-- In a listen server the server part does it for both.
	if SharedUtils:IsListenServer() and SharedUtils:IsClientModule() then return true end

	RevertImpacts()
	local grid = #p_List > 0 and ImpactGrid()
	if not grid then return #p_List == 0 end

	grid:MakeWritable()
	gridRows = #grid.interactionGrid

	local unused = UnusedMaterials(grid)
	local complete = true
	for position, entry in ipairs(p_List) do
		local material = unused[position]
		local projectile = EbxEdits.Find(entry.projectile)
		if not material then
			print('Too many projectiles have impacts of their own')
			break
		elseif not projectile then
			complete = false
		else
			projectile = ProjectileEntityData(projectile)
			projectile:MakeWritable()
			local current = PairIndex(MaterialContainerPair(projectile.materialPair or grid.defaultMaterial))
			local stock = shippedPairs[current] or current
			local stockPair = grid.materialPairs[stock + 1]
			local row = AddImpactMaterial(grid, grid.materialIndexMap[MaterialOf(stockPair) + 1])
			for _, impact in ipairs(entry.impacts) do
				local column = grid.materialIndexMap[math.tointeger(impact.surface) + 1]
				local cell = grid.interactionGrid[row + 1].items[column + 1]
				if impact.effect then
					local effect = EbxEdits.Find(impact.effect)
					complete = complete and (effect ~= nil or EbxEdits.IsNullReference(impact.effect))
					SetCellEffect(cell, effect)
				end
				if impact.sound then
					local sound = EbxEdits.Find(impact.sound)
					complete = complete and sound ~= nil
					if sound then SetCellSound(cell, sound) end
				end
			end
			grid.materialIndexMap[material + 1] = row
			local pair = FindPair(grid, material, stockPair.physicsPropertyIndex)
			projectile.materialPair = pair
			shippedPairs[PairIndex(pair)] = stock
			table.insert(impactProjectiles, { projectile = entry.projectile, stock = stock })
		end
	end
	return complete
end

---False when a projectile lost its own impacts to an edit of its material. SetImpacts gives them back.
function ProjectLevel.HasImpacts()
	for _, entry in ipairs(impactProjectiles) do
		local projectile = EbxEdits.Find(entry.projectile)
		if projectile and not HasOwnPair(ProjectileEntityData(projectile)) then
			return false
		end
	end
	return true
end

---The number of projectiles that can have impacts of their own in this level.
function ProjectLevel.ImpactRoom()
	local grid = ImpactGrid()
	return grid and #UnusedMaterials(grid) + #impactProjectiles or 0
end

---The effects a projectile shows now, for every surface with an effect or a sound relation: { index, name, effects }.
function ProjectLevel.ImpactEffects(p_Projectile)
	local grid = ImpactGrid()
	local names = MaterialNames()
	local pair = ProjectileEntityData(p_Projectile).materialPair or grid.defaultMaterial
	local cells = grid.interactionGrid[grid.materialIndexMap[MaterialOf(MaterialContainerPair(pair)) + 1] + 1].items
	local surfaces = {}
	for index = 1, #grid.materialIndexMap do
		local column = grid.materialIndexMap[index]
		local isUsed = (column > 0 or index == 1) and column < (gridRows or #cells)
		local relation = isUsed and Relation(cells[column + 1], 'MaterialRelationEffectData')
		if relation or isUsed and Relation(cells[column + 1], 'MaterialRelationSoundData') then
			local effects = {}
			for _, effect in ipairs(relation and relation.impactEffects or {}) do
				table.insert(effects, effect)
			end
			table.insert(surfaces, { index = index - 1, name = names[index], effects = effects })
		end
	end
	return surfaces
end

---The names of the physics material and property of a material index of the terrain, such as "Stone" and "NoCraters".
function ProjectLevel.TerrainMaterial(p_Index)
	local names = MaterialNames()
	local pair = ImpactGrid().materialPairs[(p_Index & 0xFFFFFF) + 1]
	return names[MaterialOf(pair) + 1], names[(pair.physicsPropertyIndex & 0xFF) + 1]
end

---What a hit, an explosion or a crash of one material does to a physics property. nil when the level has no relation, so
---the damage of a hit counts as it is.
---@param p_Pair MaterialContainerPair|nil the material of the projectile, the explosion or the ground
---@param p_Property integer an index from 0 to 255
---@return MaterialRelationDamageData|nil
function ProjectLevel.DamageOf(p_Pair, p_Property)
	local grid = ImpactGrid()
	if not grid then return end
	local pair = MaterialContainerPair(p_Pair or grid.defaultMaterial)
	local row = grid.materialIndexMap[(pair.physicsPropertyIndex & 0xFF) + 1]
	local column = grid.materialIndexMap[p_Property + 1]
	for _, relation in ipairs(grid.interactionGrid[row + 1].items[column + 1].physicsPropertyProperties) do
		if relation:Is('MaterialRelationDamageData') then return MaterialRelationDamageData(relation) end
	end
end

---False for the armor of a vehicle of another map that this level has no damage for. Weapons do nothing to it.
---@param p_Property integer an index from 0 to 255
function ProjectLevel.KnowsArmor(p_Property)
	local grid = ImpactGrid()
	return not grid or grid.materialIndexMap[p_Property + 1] ~= 0
end

-- The physics property of the belly of a soldier. The head takes more, the legs a little less.
local BODY_PROPERTY = 66

---What a direct hit of a projectile on a soldier's body does: { factor, threshold }, see DamageOf.
function ProjectLevel.BodyHit(p_Projectile)
	local damage = ProjectLevel.DamageOf(ProjectileEntityData(p_Projectile).materialPair, BODY_PROPERTY)
	return damage and { factor = damage.damageProtectionMultiplier, threshold = damage.damageProtectionThreshold }
end

-- The numbers that SetSeatNumbers made, by guid: { enumeration, original = what the seat had }. A copy of a seat brings the
-- number of its source. An enumeration lives as long as this handle.
local ownNumbers = {}
-- The seats that have one.
local numberedSeats = {}

-- The bundles with the poses of the running mod while they load, by the operation.
local seatPoseLoad

---The numbers for the pose of a soldier in a seat that no vehicle of the level uses. The package of a number comes with every
---vehicle that uses it.
---@param p_Numbers table[] { number, package }, the best one first
---@return integer[]
function ProjectLevel.FreeSeatNumbers(p_Numbers)
	local free = {}
	for _, entry in ipairs(p_Numbers) do
		if not entry.package or not ResourceManager:SearchForDataContainer(entry.package) then
			-- A decoded JSON has only floats.
			table.insert(free, math.tointeger(entry.number))
		end
	end
	return free
end

local function StockEnumeration(p_Seat)
	local enumeration = p_Seat.antEntryEnumeration
	local own = enumeration and ownNumbers[tostring(enumeration.instanceGuid)]
	if own then
		return own.original and EbxEdits.Find(own.original)
	end
	return enumeration
end

---The number that a seat has in the game, also while SetSeatNumbers gives it another one.
---@param p_Seat EntryComponentData
function ProjectLevel.StockSeatNumber(p_Seat)
	local enumeration = StockEnumeration(p_Seat)
	if enumeration then
		return AntEnumeration(enumeration).value
	end
	return p_Seat:Is('PlayerEntryComponentData') and PlayerEntryComponentData(p_Seat).antEntryId or 0
end

---Gives seats the numbers of their own poses, in place of the earlier list. The server and all clients need the same list.
---The game reads the number when a soldier takes the seat.
---@param p_List table[] seats, references to their EntryComponentData, and number
---@return boolean complete false while a seat of the list does not exist
function ProjectLevel.SetSeatNumbers(p_List)
	if #numberedSeats == 0 then
		-- Those of the last level.
		ownNumbers = {}
	end
	for _, reference in ipairs(numberedSeats) do
		local seat = EbxEdits.Find(reference)
		if seat then
			seat = Writable(seat)
			seat.antEntryEnumeration = StockEnumeration(seat)
		end
	end
	numberedSeats = {}

	local complete = true
	for _, pose in ipairs(p_List) do
		for _, reference in ipairs(pose.seats) do
			local seat = EbxEdits.Find(reference)
			if seat then
				seat = Writable(seat)
				local original = StockEnumeration(seat)
				local guid = MathUtils:RandomGuid()
				local enumeration = AntEnumeration(guid)
				enumeration.value = math.tointeger(pose.number)
				ownNumbers[tostring(guid)] = { enumeration = enumeration, original = original and EbxEdits.Reference(original) }
				seat.antEntryEnumeration = enumeration
				table.insert(numberedSeats, reference)
			else
				complete = false
			end
		end
	end
	return complete
end

-- The poses of the mod for soldiers in seats: { seats, bundle, isOpen, numbers }. The server and all clients have the same
-- vehicles, so each finds the same numbers. A pose has a bundle for each number.
local function UseSeatPoses(p_Poses)
	local taken, list, bundles = {}, {}, {}
	for _, pose in ipairs(p_Poses) do
		local number
		for _, free in ipairs(ProjectLevel.FreeSeatNumbers(pose.numbers)) do
			local key = tostring(pose.isOpen) .. free
			if not number and not taken[key] then
				number = free
				taken[key] = true
			end
		end
		if number then
			table.insert(list, { seats = pose.seats, number = number })
			table.insert(bundles, pose.bundle .. '_' .. number)
		else
			print('The vehicles of this level leave no number for the pose ' .. pose.name .. ', so the seat has the pose of the game')
		end
	end
	if not ProjectLevel.SetSeatNumbers(list) then
		print('Could not find every seat with an own pose')
	end
	if #bundles > 0 then
		seatPoseLoad = ResourceManager:BeginLoadData(ResourceCompartment.ResourceCompartment_Game, bundles)
	end
end

Events:Subscribe('Engine:Update', function()
	if seatPoseLoad and ResourceManager:PollBundleOperation(seatPoseLoad) then
		if not ResourceManager:EndLoadData(seatPoseLoad) then
			print('Could not load the poses of the seats')
		end
		seatPoseLoad = nil
	end
end)

-- What water can look like: the surface shader with which a level of the game draws its water, and the level. clarity is how
-- many meters deep the ground can be seen. Without it the water looks the same at each depth.
ProjectLevel.WATER_LOOKS = {
	sea = { surface = 'Levels/MP_017/Terrain/Shaders/Sea_Shader', source = 'Win32/Levels/MP_017/MP_017', clarity = 0.5 },
	clear = { surface = 'Levels/XP1_004/Shaders/Wake_Water_01', source = 'Win32/Levels/XP1_004/XP1_004', clarity = 3 },
	lake = { surface = 'Levels/XP5_001/Terrain/Shaders/Water_Lake_01', source = 'Win32/Levels/XP5_001/XP5_001', clarity = 5 },
	river = { surface = 'Levels/MP_007/Terrain/MP_007_River', source = 'Win32/Levels/MP_007/MP_007' },
	calm = { surface = 'Levels/MP_Subway/Terrain/Shader/Water', source = 'Win32/Levels/MP_Subway/MP_Subway' },
	muddy = { surface = 'Levels/XP1_002/Shaders/Water', source = 'Win32/Levels/XP1_002/XP1_002', clarity = 3 },
	icy = { surface = 'Levels/MP_WhitePeak/Terrain/Shaders/MP_WhitePeak_Water_01', source = 'Win32/Levels/XP3_Alborz/XP3_Alborz', clarity = 3 }
}

-- The entities of the level's own water, the names of their collision resources, and the entities of ShowWater.
local levelWater = {}
local levelWaterResources = {}
local shownWater = {}

---Also hides the puddles and fountains of the level.
---@return VisualTerrainSettings|nil settings the game makes them with its first terrain
local function SetLevelWaterDrawn(p_IsDrawn)
	local settings = SharedUtils:IsClientModule() and ResourceManager:GetSettings('VisualTerrainSettings')
	if not settings then return end

	settings = VisualTerrainSettings(settings)
	settings.drawWaterEnable = p_IsDrawn
	return settings
end

---The terrain of the running level reads its settings again when another entity for it comes.
function ProjectLevel.ApplyTerrainSettings(p_Settings)
	local terrain = EntityManager:GetIterator('VisualTerrainEntity'):Next()
	if not terrain then return end

	local terrainData = VisualTerrainEntityData(terrain.data:Clone())
	terrainData.settings = p_Settings
	EntityManager:CreateEntity(terrainData, LinearTransform()):Destroy()
end

---Keeps an entity of the level's own water, so that ShowWater can take it away.
function ProjectLevel.AddLevelWater(p_Data, p_Entity)
	if p_Data.partition.name:sub(1, 6) == 'water_' then return end

	local asset = WaterEntityData(p_Data).asset
	table.insert(levelWater, p_Entity)
	table.insert(levelWaterResources, asset and asset.name:lower())
end

---The names of the collision resources of the level's own water.
function ProjectLevel.LevelWater()
	return levelWaterResources
end

---Changes the level to the water of a bundle that Rime made: { name, hidesLevel }. What it had before goes away. The
---collision of the bundle has the level's own water too, unless hidesLevel is true.
---@return boolean whether the level has the bundle
function ProjectLevel.ShowWater(p_Water)
	local root = ResourceManager:SearchForDataContainer(p_Water.name)
	if not root then return false end

	-- The game keeps the last water that it got, so the old one goes after that.
	local old = shownWater
	shownWater = {}
	local isClient = SharedUtils:IsClientModule()
	for _, object in ipairs(SubWorldData(root).objects) do
		if isClient or object:Is('WaterEntityData') then
			local entity = EntityManager:CreateEntity(object, LinearTransform())
			entity:Init(isClient and Realm.Realm_Client or Realm.Realm_Server, true)
			table.insert(shownWater, entity)
		end
	end
	for _, list in ipairs({ old, levelWater }) do
		for _, entity in ipairs(list) do
			entity:Destroy()
		end
	end
	levelWater = {}

	local settings = SetLevelWaterDrawn(not p_Water.hidesLevel)
	if settings then
		ProjectLevel.ApplyTerrainSettings(settings)
	end

	return true
end

Events:Subscribe('Level:Destroy', function()
	levelWater = {}
	levelWaterResources = {}
	shownWater = {}
	SetLevelWaterDrawn(true)
end)

local function OnShowWater()
	if levelName and data.water and not ProjectLevel.ShowWater(data.water) then
		print('Could not find the water')
	end
end

-- Release the level's containers before the engine clears their compartment.
local function OnLevelDestroy()
	ProjectLevel.SetImpacts({})
	ProjectLevel.SetSeatNumbers({})
	if seatPoseLoad then
		ResourceManager:CancelBundleOperation(seatPoseLoad)
		seatPoseLoad = nil
	end
	if SharedUtils:IsClientModule() then
		ProjectLevel.SetWeaponMenu({})
		ProjectLevel.SetScopeLenses({})
		ProjectLevel.SetUpgradeTables(true)
	end
	levelName = nil
	assetPosition = nil
	assetReady = false
	assetBus = nil
end

-- The array edits this file wrote into containers that stay loaded, oldest first: { partition, target, path, op, key,
-- index, removed }. Kept across Stop and level restarts, so that the next load can revert them before it applies the
-- records again. A removed element is kept as data (a reference or a connection's fields), never as a handle: a
-- handle on a container whose compartment was cleared asserts when it is collected.
local arrayEdits = {}

-- Writes one record into its loaded target and remembers an add or remove for RevertArrayEdits.
local function ApplyRecord(p_Container, p_Record)
	local done, message = EbxEdits.Write(p_Container, p_Record)
	if not done then
		print('Could not apply the edit ' .. tostring(p_Record.label) .. ': ' .. tostring(message))
		return
	end
	if p_Record.op == 'add' then
		-- A connection has no guid of its own, also when its record has one. Another struct has only its place.
		local field = p_Record.path[#p_Record.path]
		local key = EbxEdits.IsA(done.element.typeInfo, 'DataContainer') and p_Record.element.guid or
			EbxEdits.ConnectionElement(done.element, field) and EbxEdits.ConnectionKey(done.element, field) or nil
		table.insert(arrayEdits, { partition = tostring(p_Container.partitionGuid):upper(), target = p_Record.target,
			path = p_Record.path, op = 'add', key = key, index = done.index })
	elseif p_Record.op == 'remove' then
		local removed = EbxEdits.ConnectionElement(done.element, p_Record.path[#p_Record.path]) or
			{ partition = tostring(done.element.partitionGuid), instance = tostring(done.element.instanceGuid) }
		table.insert(arrayEdits, { partition = tostring(p_Container.partitionGuid):upper(), target = p_Record.target,
			path = p_Record.path, op = 'remove', index = done.index, removed = removed })
	end
end

-- Puts the arrays and flags of containers that stayed loaded back to shipped, newest edit first.
local function RevertArrayEdits()
	for i = #arrayEdits, 1, -1 do
		local edit = arrayEdits[i]
		local container = EbxEdits.Find(edit.target)
		local done, message = container ~= nil, 'the container is gone'
		if container and edit.op == 'add' and not edit.key then
			local target
			target, message = EbxEdits.Resolve(container, edit.path)
			done = target ~= nil and edit.index <= #target.value
			if done then
				target.owner:MakeWritable()
				target.value:erase(edit.index)
			end
		elseif container and edit.op == 'add' then
			done, message = EbxEdits.Write(container, { op = 'remove', path = edit.path, key = edit.key })
		elseif container and edit.removed.fields then
			done, message = EbxEdits.Write(container, { op = 'add', path = edit.path, index = edit.index, element = edit.removed })
		elseif container then
			local target
			target, message = EbxEdits.Resolve(container, edit.path)
			local element = target and EbxEdits.Find(edit.removed)
			done = element ~= nil
			if element then
				target.owner:MakeWritable()
				target.value:insert(math.min(edit.index, #target.value + 1), EbxEdits.Typed(element))
			elseif target then
				message = 'the removed element ' .. edit.removed.instance .. ' is gone'
			end
		end
		if not done then
			print('Could not revert an edit of ' .. tostring(edit.target.instance) .. ': ' .. tostring(message))
		end
	end
	arrayEdits = {}
	EbxEdits.RestoreFlags()
end

-- Records whose value or element names an instance of a partition that is not loaded yet, such as a copy that the
-- duplicate record of its source partition makes, by the lowercase guid of that partition.
local waiting = {}

-- The records of a partition wait together while one of its copies needs a partition that is not loaded yet: the
-- waiting partitions as a set, and as a list by the partition they need. All by lowercase guid.
local held = {}
local heldBy = {}

local function Hold(p_PartitionGuid, p_Records)
	held[p_PartitionGuid] = nil
	for _, record in ipairs(p_Records) do
		local needed = EbxEdits.NeededPartition(record)
		if needed then
			needed = tostring(needed):lower()
			held[p_PartitionGuid] = true
			heldBy[needed] = heldBy[needed] or {}
			table.insert(heldBy[needed], p_PartitionGuid)
			return true
		end
	end
	return false
end

local function ApplyOrWait(p_Container, p_Record)
	local missing = EbxEdits.MissingPartition(p_Record.value, held) or
		EbxEdits.MissingPartition(p_Record.element and p_Record.element.fields, held)
	if missing then
		waiting[missing] = waiting[missing] or {}
		table.insert(waiting[missing], p_Record)
	else
		ApplyRecord(p_Container, p_Record)
	end
end

local function ApplyDuplicates(p_Records)
	for _, record in ipairs(p_Records) do
		if record.op == 'duplicate' then
			local copy, message = EbxEdits.Duplicate(record)
			if not copy then
				print('Could not apply the edit ' .. tostring(record.label) .. ': ' .. tostring(message))
			end
		end
	end
end

-- The arrays of level and subworld owners wait for the level's buses (ApplyLevelRecords), because the level reads
-- them once when it creates its buses.
local function ApplyEdits(p_Partition, p_Records)
	for _, record in ipairs(p_Records) do
		if record.op ~= 'duplicate' then
			local container = p_Partition:FindInstance(Guid(record.target.instance))
			if not container then
				print('Could not find ' .. record.target.instance .. ' for the edit ' .. tostring(record.label))
			elseif not container:Is('SubWorldData') then
				ApplyOrWait(container, record)
			end
		end
	end
end

-- Gives each end of a connection that names a placed object ({ object = id }) the reference that the build made for it. One
-- with mode = true loads with the game mode.
local function FindPlacedEnds(p_Element)
	for _, field in pairs(p_Element.fields) do
		if type(field.value) == 'table' and field.value.object then
			local world = field.value.mode and data.world.mode or data.world
			field.value = { partition = world.partition, instance = world.objects[field.value.object] }
		end
	end
end

local function ApplyLevelRecords()
	for _, records in pairs(edits) do
		for _, record in ipairs(records) do
			local container = record.op ~= 'duplicate' and EbxEdits.Find(record.target)
			if container and container:Is('SubWorldData') then
				if record.op == 'add' then
					FindPlacedEnds(record.element)
				end
				ApplyRecord(container, record)
			end
		end
	end
end

-- Sets data to what the project has for a level and game mode. Returns if there is anything.
local function SelectProject(p_Name, p_GameMode)
	data = project
	if map and p_Name:gsub('.*/', ''):lower() ~= map then return false end

	if mode and p_GameMode:lower() ~= mode then
		local rules = project.rules
		if not rules or not rules[p_GameMode:lower()] then return false end

		-- Borders, score rules and deployment cameras. The main bundle has the pictures of the borders. All else belongs to the
		-- mode of the project.
		data = { superbundle = project.superbundle, bundle = project.bundle, rules = rules, vanilla = {}, objects = {} }
	end

	dependencies = data.dependencies or { superBundles = {}, before = {}, after = {}, registries = {} }
	return true
end

-- The full detail of the models and textures of each expansion pack. The game mounts one of these superbundles only for the
-- levels of the same pack (Level::loadLevelResources), and a project can place objects of every pack.
function ProjectLevel.MountExpansionChunks()
	local auxiliary = 1 -- fb::MediaHint
	for pack = 1, 5 do
		ResourceManager:MountSuperBundle('Xp' .. pack .. 'Chunks', auxiliary, true)
	end
end

-- data.light is the record of the light that was baked for the level: { level, superbundle, bundle, strength }.
local function HasLight()
	return data.light ~= nil and levelName == data.light.level
end

-- Writes the records of the partitions that are loaded already. They do not load again. Their copies come first, because the
-- records of any of them may name one.
local function ApplyLoadedPartitions()
	local loaded = {}
	for partitionGuid, records in pairs(edits) do
		local partition = ResourceManager:FindDatabasePartition(Guid(partitionGuid))
		if partition and not Hold(partitionGuid, records) then
			ApplyDuplicates(records)
			loaded[partition] = records
		end
	end
	for partition, records in pairs(loaded) do
		ApplyEdits(partition, records)
	end
end

-- Lists the edits of the project and those that ready-made objects need in this game mode, by partition.
local function ListEdits(p_GameMode)
	local rules = data.rules
	edits = {}
	for _, records in ipairs({ data.edits or {}, rules and rules[p_GameMode:lower()] or {} }) do
		for _, record in ipairs(records) do
			local partitionGuid = record.target.partition:lower()
			edits[partitionGuid] = edits[partitionGuid] or {}
			table.insert(edits[partitionGuid], record)
		end
	end
end

local function OnLoadResources(name, gameMode)
	RevertArrayEdits()
	waiting = {}
	held = {}
	heldBy = {}
	inserted = false
	subWorldInserted = false
	levelName = nil
	if SelectProject(name, gameMode) then
		levelName = name:lower()
		ListEdits(gameMode)
		for _, superBundle in ipairs(dependencies.superBundles) do
			ResourceManager:MountSuperBundle(superBundle)
		end
		ProjectLevel.MountExpansionChunks()
		-- A project that only changes level objects has no bundle of its own.
		if data.superbundle then
			ResourceManager:MountSuperBundle(data.superbundle)
		end
		if HasLight() then
			ResourceManager:MountSuperBundle(data.light.superbundle)
		end
		ApplyLoadedPartitions()
	elseif SharedUtils:IsServerModule() then
		print('Built for ' .. data.map .. (data.mode and ' ' .. data.mode or '') .. ', so it does nothing on this level')
	end
end

-- Load the project's bundle with the level bundle that holds its references, in the same compartment. The dependency
-- bundles go directly before the level bundle, or after it when it is their main bundle, unless the list already has
-- them. The project's bundle comes last, after everything it references. The bundles of the project's terrain and light
-- go first, before the level bundle: they have resources with stock names, and the first bundle that carries a name wins.
local function OnLoadBundles(hook, bundles, compartment)
	if not levelName then return end
	-- The menu finds textures only in the compartment of the interface, which loads after the level.
	if data.menuBundle and compartment == ResourceCompartment.ResourceCompartment_Frontend then
		for _, bundle in ipairs(bundles) do
			if bundle:lower() == 'ui/flow/bundle/ingamebundlemp' then
				table.insert(bundles, data.menuBundle)
				hook:Pass(bundles, compartment)
				return
			end
		end
	end
	if data.subWorld then
		for _, bundle in ipairs(bundles) do
			if bundle:lower() == data.subWorld.name:lower() then
				table.insert(bundles, data.subWorld.bundle)
				subWorldInserted = true
				hook:Pass(bundles, compartment)
				return
			end
		end
	end
	if inserted then return end
	for i, bundle in ipairs(bundles) do
		if bundle:lower() == levelName then
			local listed = {}
			for _, other in ipairs(bundles) do
				listed[other:lower()] = true
			end
			local position = i
			local function Insert(p_Bundle)
				if not listed[p_Bundle:lower()] then
					table.insert(bundles, position, p_Bundle)
					position = position + 1
					listed[p_Bundle:lower()] = true
				end
			end
			if data.terrainBundle then
				Insert(data.terrainBundle)
			end
			if HasLight() then
				Insert(data.light.bundle)
			end
			for _, dependency in ipairs(dependencies.before) do
				Insert(dependency)
			end
			position = position + 1
			for _, dependency in ipairs(dependencies.after) do
				Insert(dependency)
			end
			-- In a listen server both parts of the mod get this list, so it can be in it already.
			if data.bundle then
				Insert(data.bundle)
			end
			if data.shaderBundle then
				-- At the end, so that of several mods with the same shader the one whose handler runs last wins.
				position = #bundles + 1
				Insert(data.shaderBundle)
			end
			inserted = true
			hook:Pass(bundles, compartment)
			return
		end
	end
end

local function ApplyPartition(p_Partition, p_PartitionGuid)
	local records = edits[p_PartitionGuid]
	if records then
		if Hold(p_PartitionGuid, records) then return end
		ApplyDuplicates(records)
		ApplyEdits(p_Partition, records)
	end
	local late = waiting[p_PartitionGuid]
	waiting[p_PartitionGuid] = nil
	for _, record in ipairs(late or {}) do
		ApplyOrWait(EbxEdits.Find(record.target), record)
	end
end

local function OnPartitionLoaded(partition)
	if not levelName or partition.primaryInstance == nil then return end
	local partitionGuid = tostring(partition.guid):lower()
	ApplyPartition(partition, partitionGuid)
	local ready = heldBy[partitionGuid]
	heldBy[partitionGuid] = nil
	for _, guid in ipairs(ready or {}) do
		ApplyPartition(ResourceManager:FindDatabasePartition(Guid(guid)), guid)
	end
	local primary = partition.primaryInstance
	if primary.typeInfo.name == 'LevelData' and LevelData(primary).name:lower() == levelName then
		levelGuids = { partition = primary.partitionGuid, instance = primary.instanceGuid }
		patched = false
	elseif data.subWorld and primary:Is('SubWorldData') and SubWorldData(primary).name:lower() == data.subWorld.name:lower() then
		subWorldGuids = { partition = primary.partitionGuid, instance = primary.instanceGuid }
		subWorldPatched = false
	end
end

-- The registry of the level or the subworld whose partition is in p_Compartment, so that a copy and its source
-- unload together. A blueprint from another level's bundle has none, and its copy joins the level's registry.
local function RegistryOf(p_Level, p_Compartment)
	local worlds = { p_Level }
	-- The list grows, because a subworld can have more of them.
	for _, world in ipairs(worlds) do
		if ResourceManager:FindDatabasePartition(world.partitionGuid).compartment == p_Compartment then
			return Writable(world.registryContainer)
		end
		for _, object in pairs(world.objects) do
			if object and object:Is('SubWorldReferenceObjectData') then
				local blueprint = SubWorldReferenceObjectData(object).blueprint
				if blueprint and not blueprint.isLazyLoaded then
					table.insert(worlds, SubWorldData(blueprint))
				end
			end
		end
	end
	return Writable(p_Level.registryContainer)
end

-- The index of each instance in the lists of the registries, by lowercase guid. Made once for each list and load.
local registryIndices = {}

-- A restart keeps the level's own registry with the copies of the last load. A new copy takes the place of the old one,
-- so that a client that joins later has the same network ids.
local function AddToRegistry(p_Registry, p_List, p_Copy)
	local list = p_Registry[p_List]
	local key = tostring(p_Registry.partitionGuid) .. p_List
	local indices = registryIndices[key]
	if not indices then
		indices = {}
		for index, instance in pairs(list) do
			if instance then
				indices[tostring(instance.instanceGuid):lower()] = index
			end
		end
		registryIndices[key] = indices
	end
	local index = indices[tostring(p_Copy.instanceGuid):lower()]
	if index then
		list[index] = p_Copy
	else
		list:add(p_Copy)
	end
end

local function KeepMaterials(p_Blueprint, p_Object)
	if p_Object.materials and p_Blueprint:Is('ObjectBlueprint') then
		materials[tostring(ObjectBlueprint(p_Blueprint).object.instanceGuid)] = true
	end
end

-- Points p_Reference at a copy of its blueprint with the object's own records (EbxEdits.ClonePath) written in. The
-- copies go into the blueprint's partition and registry. A networked blueprint's copied entity data joins the entity
-- registry, in source guid order, so both realms give them the same network ids. A record with register adds an object that
-- needs them, so the copies become networked.
local function CloneBlueprint(p_Reference, p_Object, p_Level)
	local blueprint = p_Reference.blueprint
	if not blueprint then
		print('Could not apply the edits of ' .. p_Object.guid .. ': its reference has no blueprint')
		return
	end
	blueprint = Blueprint(blueprint)
	if tostring(blueprint.instanceGuid):upper() == p_Object.guid:upper() then
		KeepMaterials(blueprint, p_Object)
		return
	end
	local clone, copies, failed = EbxEdits.ClonePath(blueprint, p_Object.edits, Guid(p_Object.guid))
	for index, message in pairs(failed) do
		print('Could not apply the edit ' .. tostring(p_Object.edits[index].label) .. ': ' .. tostring(message))
	end
	-- The variation of a ReferenceObjectData inside the copy (an object nested in a blueprint placed more than once).
	for _, nested in ipairs(p_Object.variations or {}) do
		local target, message = EbxEdits.Resolve(clone, nested.path, copies)
		if target then
			SetVariation(ReferenceObjectData(target.value), nested.variation)
		else
			print('Could not set the variation of ' .. p_Object.guid .. ': ' .. tostring(message))
		end
	end
	local registry = RegistryOf(p_Level, ResourceManager:FindDatabasePartition(blueprint.partitionGuid).compartment)
	local sources = {}
	local added = false
	for _, record in ipairs(p_Object.edits) do
		added = added or record.register
	end
	-- A path into a nested blueprint copies it too: a networked one needs its entity data registered as well.
	local networked = blueprint.needNetworkId or added
	for source, copy in pairs(copies) do
		table.insert(sources, source)
		networked = networked or (copy:Is('Blueprint') and Blueprint(copy).needNetworkId)
		if added and copy:Is('Blueprint') then
			Blueprint(copy).needNetworkId = true
		end
	end
	table.sort(sources)
	for _, source in ipairs(sources) do
		local copy = copies[source]
		EbxEdits.AddToPartition(copy, blueprint)
		if networked and copy:Is('GameObjectData') then
			AddToRegistry(registry, 'entityRegistry', copy)
			if added and copy:Is('ReferenceObjectData') then
				AddToRegistry(registry, 'referenceObjectRegistry', copy)
			end
		end
	end
	p_Reference.blueprint = clone
	AddToRegistry(registry, 'blueprintRegistry', clone)
	KeepMaterials(clone, p_Object)
end

-- What the scripts knew of the copies before they were reloaded.
local function RememberCopies()
	for _, objects in ipairs({ data.vanilla, data.objects }) do
		for _, object in ipairs(objects) do
			local copy = object.edits and object.guid and ResourceManager:SearchForInstanceByGuid(Guid(object.guid))
			if copy then
				EbxEdits.RememberCopy(copy)
				KeepMaterials(Blueprint(copy), object)
			end
		end
	end
	for _, record in ipairs(data.edits or {}) do
		local copy = record.op == 'duplicate' and EbxEdits.Find({ partition = record.target.partition, instance = record.guid })
		if copy then
			EbxEdits.RememberCopy(copy)
		end
	end
end

-- The game cannot follow a link to an object that is not there.
local function RemoveLinks(p_Owner, p_Reference)
	local keys = {}
	for _, link in ipairs(PrefabBlueprint(p_Owner).linkConnections) do
		if link.target and link.target.instanceGuid == p_Reference.instanceGuid then
			table.insert(keys, EbxEdits.ConnectionKey(link, 'linkConnections'))
		end
	end
	for _, key in ipairs(keys) do
		ApplyRecord(p_Owner, { op = 'remove', label = key, target = EbxEdits.Reference(p_Owner), path = { 'linkConnections' }, key = key })
	end
end

-- A sub-world gives the place of a Rush station to the prefab of the mode as a value. The id of that value is the hash of
-- the guid of the station's own reference.
local function SetStationPlace(p_Owner, p_Reference)
	local id = MathUtils:FNVHash(tostring(p_Reference.instanceGuid):lower())
	for _, connection in ipairs(PrefabBlueprint(p_Owner).propertyConnections) do
		if connection.sourceFieldId == id then
			local prefab = ReferenceObjectData(connection.target)
			local place = p_Reference.blueprintTransform * prefab.blueprintTransform:Inverse()
			local columns = {}
			for _, column in ipairs({ place.left, place.up, place.forward, place.trans }) do
				table.insert(columns, string.format('(%f,%f,%f)', column.x, column.y, column.z))
			end
			local fields = Writable(PrefabBlueprint(p_Owner).descriptor).fields
			for index, field in ipairs(fields) do
				if field.id == id then
					field.value = 'LinearTransform (' .. table.concat(columns, ',') .. ')'
					fields[index] = field
				end
			end
		end
	end
end

local function FindLevelObject(p_Change)
	local reference
	if p_Change.partition then
		reference = ResourceManager:FindInstanceByGuid(Guid(p_Change.partition), Guid(p_Change.instance))
	else
		reference = ResourceManager:SearchForInstanceByGuid(Guid(p_Change.instance))
	end
	if not reference then
		print('Could not find the level object ' .. p_Change.instance)
	end
	return reference and Writable(reference)
end

-- Adds a copy of a group of the level, with members of its own. A build has no edits for a group without members.
local function AddCopy(p_Change, p_Level)
	for _, record in ipairs(p_Change.new) do
		ApplyRecord(EbxEdits.Find(record.target), record)
	end
	local reference = FindLevelObject(p_Change)
	if not reference then return end
	local registry = RegistryOf(p_Level, ResourceManager:FindDatabasePartition(reference.partitionGuid).compartment)
	AddToRegistry(registry, 'referenceObjectRegistry', reference)
	if p_Change.edits then
		CloneBlueprint(reference, p_Change, p_Level)
	end
	local group = PrefabBlueprint(reference.blueprint)
	for _, member in pairs(group.objects) do
		if member:Is('ReferenceObjectData') and ReferenceObjectData(member).excluded then
			RemoveLinks(group, member)
		end
	end
end

local function ChangeLevelObject(p_Change)
	local reference = FindLevelObject(p_Change)
	if not reference then return end
	reference.excluded = p_Change.excluded
	if p_Change.transform then
		reference.blueprintTransform = Transform(p_Change.transform)
	end
	if p_Change.owner then
		local owner = EbxEdits.Find(p_Change.owner)
		SetStationPlace(owner, reference)
		if p_Change.excluded then
			RemoveLinks(owner, reference)
		end
	end
	if p_Change.variation and not p_Change.inMode then
		SetVariation(reference, p_Change.variation)
	end
end

-- Adds a ReferenceObjectData to the level or its game mode with p_Record, an add record. Returns it, or nil.
local function AddReference(p_Record, p_Level)
	local world = EbxEdits.Find(p_Record.target)
	-- Without it the object belongs to another game mode of the map.
	if not world then return end
	ApplyRecord(world, p_Record)
	local reference = EbxEdits.Find({ partition = p_Record.target.partition, instance = p_Record.element.guid })
	if not reference then return end
	reference = Writable(reference)
	reference.indexInBlueprint = #SubWorldData(world).objects - 1
	AddToRegistry(RegistryOf(p_Level, ResourceManager:FindDatabasePartition(reference.partitionGuid).compartment),
		'referenceObjectRegistry', reference)
	return reference
end

local function ChangeLevelObjects(p_Level)
	for _, place in ipairs(data.vehiclePlaces or {}) do
		AddReference(place, p_Level)
	end
	local changes = {}
	for _, change in ipairs(data.vanilla) do
		-- Without the partition the object belongs to another game mode of the map.
		if mode or not change.partition or ResourceManager:FindDatabasePartition(Guid(change.partition)) then
			table.insert(changes, change)
		end
	end
	-- The copies of groups come first, because they start as the groups that the level has. The edits come last, because
	-- they make a copy of a group with the members that it has then.
	for _, change in ipairs(changes) do
		if change.new then
			AddCopy(change, p_Level)
		end
	end
	for _, change in ipairs(changes) do
		ChangeLevelObject(change)
	end
	for _, change in ipairs(changes) do
		local reference
		if change.inMode then
			reference = AddReference(change.inMode, p_Level)
			if reference and change.variation then
				SetVariation(reference, change.variation)
			end
		elseif change.edits then
			reference = FindLevelObject(change)
		end
		if reference and change.edits then
			CloneBlueprint(reference, change, p_Level)
		end
	end
end

-- Gives the placed objects of a world of the project their variations and edits.
local function ChangePlacedObjects(p_World, p_Level)
	for _, object in ipairs(data.objects) do
		local instance = p_World.objects[object.id]
		if instance and (object.variation ~= '' or object.edits) then
			local reference = Find({ PartitionGuid = p_World.partition, InstanceGuid = instance })
			if not reference then
				print('Could not find the project object ' .. object.id)
			else
				reference = Writable(reference)
				if object.variation ~= '' then
					SetVariation(reference, object.variation)
				end
				if object.edits then
					CloneBlueprint(reference, object, p_Level)
				end
			end
		end
	end
end

-- Adds world parts of the project (p_Added, nil without placed objects) and blueprints to p_World (the LevelData, or the
-- mode's SubWorldData) and its registry.
local function Patch(p_World, p_Added, p_Blueprints, p_Level)
	p_World:MakeWritable()
	local registry = RegistryContainer(p_World.registryContainer)
	registry:MakeWritable()

	local function Register(reference)
		local blueprint = Find(reference)
		if blueprint then
			registry.blueprintRegistry:add(Blueprint(blueprint))
			-- The server names an object in a networked prefab by its data and by the references above it.
			if blueprint:Is('PrefabBlueprint') and Blueprint(blueprint).needNetworkId then
				for _, member in ipairs(PrefabBlueprint(blueprint).objects) do
					EbxEdits.AddToRegistry(registry, member)
				end
			elseif blueprint:Is('ObjectBlueprint') and Blueprint(blueprint).needNetworkId then
				EbxEdits.AddToRegistry(registry, ObjectBlueprint(blueprint).object)
			end
		else
			print('Could not find the project blueprint ' .. reference.InstanceGuid)
		end
	end

	for _, reference in ipairs(p_Blueprints) do
		Register(reference)
	end

	-- Indices above the world's own objects.
	local base = 0
	for _, object in pairs(p_World.objects) do
		if object and object:Is('WorldPartReferenceObjectData') then
			local blueprint = WorldPartReferenceObjectData(object).blueprint
			if blueprint and blueprint:Is('WorldPartData') then
				local objects = WorldPartData(blueprint).objects
				local last = #objects > 0 and objects[#objects]
				if last and last:Is('ReferenceObjectData') then
					base = math.max(base, ReferenceObjectData(last).indexInBlueprint)
				end
			end
		end
	end

	if not p_Added then return end
	for _, guid in ipairs(p_Added.parts) do
		local part = ResourceManager:FindInstanceByGuid(Guid(p_Added.partition), Guid(guid))
		if not part then
			print('Could not find the project world part ' .. guid)
		else
			part = WorldPartData(part)
			for i = 1, #part.objects do
				local object = Writable(part.objects[i])
				object.indexInBlueprint = base + i
				registry.referenceObjectRegistry:add(object)
			end
			registry.blueprintRegistry:add(part)

			base = base + #part.objects
			local reference = WorldPartReferenceObjectData()
			reference.blueprint = part
			reference.isEventConnectionTarget = Realm.Realm_None
			reference.isPropertyConnectionTarget = Realm.Realm_None
			reference.excluded = false
			reference.indexInBlueprint = #p_World.objects
			p_World.objects:add(reference)
			registry.referenceObjectRegistry:add(reference)
		end
	end

	ChangePlacedObjects(p_Added, p_Level)
end

local function PatchSubWorld(p_Level)
	local world = subWorldInserted and subWorldGuids and
		ResourceManager:FindInstanceByGuid(subWorldGuids.partition, subWorldGuids.instance)
	if not world then
		print('Could not find the SubWorldData ' .. data.subWorld.name)
		return
	end
	Patch(SubWorldData(world), data.world and data.world.mode, data.subWorld.blueprints, p_Level)
	subWorldPatched = true
end

-- Both realms announce this just before registerEntityResources and the level's root bus (ServerLevel, ClientLevel),
-- when the level and its subworlds are loaded.
local function OnLoadingInfo(info)
	if info ~= 'Registering entity resources' or not levelName or data.asset then return end
	-- A restart of the same level loads no bundle of the level: its LevelData keeps the patch of the last load.
	if not inserted and not patched then
		print('The level loaded without ' .. levelName .. ', so the project is not applied')
		return
	end
	local level = levelGuids and ResourceManager:FindInstanceByGuid(levelGuids.partition, levelGuids.instance)
	if not level then
		print('Could not find the LevelData of ' .. levelName)
		return
	end
	level = LevelData(level)
	registryIndices = {}
	if not patched then
		if data.blueprints then
			Patch(level, data.world, data.blueprints, level)
		elseif data.world then
			-- The bundles of a new map have its placed objects and register its blueprints.
			ChangePlacedObjects(data.world, level)
		end
		patched = true
	end
	if data.subWorld and not subWorldPatched then
		PatchSubWorld(level)
	end
	-- The mode's subworld loads again at that restart, with stock objects.
	ChangeLevelObjects(level)
end

local function PrintNotApplied(p_Records, p_Missing)
	for _, record in ipairs(p_Records) do
		print('Could not apply the edit ' .. tostring(record.label) .. ': the partition ' .. p_Missing .. ' is not loaded')
	end
end

-- The copies of the project. A script that makes one of them by itself finds its physics only when the copies have a
-- compartment of their own.
local copies = nil

local function RegisterCopies()
	for _, record in ipairs(data.edits or {}) do
		if record.op == 'duplicate' or record.register then
			copies = ResourceManager:AllocateDynamicCompartment('ProjectCopies', ResourceCompartment.ResourceCompartment_Game, false)
			break
		end
	end
	if not copies then return end
	local registry, missing = EbxEdits.RegistryOf(data.edits)
	ResourceManager:AddRegistry(registry, copies)
	for _, record in ipairs(missing) do
		print((record.label or record.guid) .. ' is missing: this level does not have what it was made from')
	end
end

local function UseWeapons()
	if not data.weaponMenu then return end
	if SharedUtils:IsClientModule() then
		ProjectLevel.SetWeaponMenu(data.weaponMenu)
		ProjectLevel.SetScopeLenses(data.scopeLenses)
	end
	ProjectLevel.SetLoadouts(data.loadouts)
	if not ProjectLevel.SetImpacts(data.impacts) then
		print('Could not give every projectile its own impacts')
	end
end

-- The blueprint of an asset build, and its object when that is a loose one.
local function FindAsset()
	local reference = data.asset.blueprint
	local blueprint = ResourceManager:FindInstanceByGuid(Guid(reference.partition), Guid(reference.instance))
	local object = blueprint and blueprint:Is('ObjectBlueprint') and ObjectBlueprint(blueprint).object
	return blueprint, object and object:Is('BangerEntityData') and object or nil
end

-- The server sends a loose object to the clients, which find its data by the network ids.
local function RegisterLooseAsset()
	local blueprint, loose = FindAsset()
	if not loose then return end
	local registry = RegistryContainer()
	EbxEdits.AddToRegistry(registry, blueprint)
	EbxEdits.AddToRegistry(registry, loose)
	ResourceManager:AddRegistry(registry, ResourceCompartment.ResourceCompartment_Game)
end

local function OnRegisterEntityResources()
	if not levelName then return end
	if data.asset then RegisterLooseAsset() end
	for missing, partitions in pairs(heldBy) do
		for _, guid in ipairs(partitions) do
			PrintNotApplied(edits[guid], missing)
		end
	end
	for missing, records in pairs(waiting) do
		PrintNotApplied(records, missing)
	end
	for _, registry in ipairs(dependencies.registries) do
		local subWorld = ResourceManager:SearchForDataContainer(registry)
		if subWorld then
			ResourceManager:AddRegistry(SubWorldData(subWorld).registryContainer, ResourceCompartment.ResourceCompartment_Game)
		else
			print('Could not find the SubWorldData of the dependency ' .. registry)
		end
	end
	RegisterCopies()
	UseSeatPoses(data.seatPoses or {})
	UseWeapons()
end

local function OnClientLevelLoaded()
	if not levelName then return end

	-- The game takes the strength back at the end of the level.
	if HasLight() then
		LightGrid:SetStrength(data.light.strength, data.light.strength, data.light.strength)
	end

	if next(materials) == nil then return end
	local iterator = EntityManager:GetIterator('ClientStaticModelEntity')
	local entity = iterator:Next()
	while entity do
		if entity.data and materials[tostring(entity.data.instanceGuid)] and not ClientUtils:ApplyMaterialOverrides(entity) then
			print('Could not apply the material overrides of ' .. tostring(entity.data.instanceGuid))
		end
		entity = iterator:Next()
	end
end

local function OnAssetLevelLoaded()
	if not levelName then return end
	-- A restart of the same level loads no bundle, and the asset's bundle stays loaded with the level's.
	local blueprint = data.asset.blueprint
	assetReady = ResourceManager:FindInstanceByGuid(Guid(blueprint.partition), Guid(blueprint.instance)) ~= nil
	local placement = data.asset.placement
	assetPosition = placement and Vec3(placement[1], placement[2], placement[3])
	if assetReady and SharedUtils:IsClientModule() and not assetPosition then
		NetEvents:SendLocal(data.superbundle .. ':Position')
	end
end

local function OnAssetUpdate()
	if not assetReady then return end
	local server = SharedUtils:IsServerModule()
	if server and not assetPosition then
		for _, player in pairs(PlayerManager:GetPlayers()) do
			if player.soldier and not player.attachedControllable then
				local origin = player.soldier.worldTransform
				assetPosition = origin.trans - origin.forward * 3.0
				NetEvents:BroadcastLocal(data.superbundle .. ':Position', assetPosition)
				break
			end
		end
	end
	if not assetPosition then return end
	assetReady = false
	local blueprint, loose = FindAsset()
	if not blueprint then
		print('Could not find the blueprint of ' .. data.superbundle)
		return
	end
	if loose and not server then return end
	local transform = LinearTransform()
	transform.trans = assetPosition
	local params = EntityCreationParams()
	params.transform = transform
	params.networked = loose ~= nil
	assetBus = EntityManager:CreateEntitiesFromBlueprint(blueprint, params)
	if not assetBus then
		print('Could not create ' .. data.superbundle)
		return
	end
	for _, entity in pairs(assetBus.entities) do
		entity:Init(server and Realm.Realm_Server or Realm.Realm_Client, true)
	end
end

local function OnAssetInput(p_Name, p_Value)
	local animation = data.asset.animation
	if not assetBus or type(animation) ~= 'table' then return end
	for _, rule in ipairs(animation.conditions) do
		if rule.input == p_Name then
			local active = rule.op == '>' and p_Value > rule.value or rule.op == '<' and p_Value < rule.value
			for _, entity in pairs(assetBus.entities) do
				EntityManager:SetAnimationBool(entity, rule.index, active)
			end
		end
	end
end

local function SubscribeAsset()
	local positionEvent = data.superbundle .. ':Position'
	table.insert(subscriptions, Events:Subscribe('Level:Loaded', OnAssetLevelLoaded))
	table.insert(subscriptions, Events:Subscribe('Engine:Update', OnAssetUpdate))
	if SharedUtils:IsServerModule() then
		table.insert(subscriptions, NetEvents:Subscribe(positionEvent, function(p_Player)
			if assetPosition then NetEvents:SendToLocal(positionEvent, p_Player, assetPosition) end
		end))
	else
		table.insert(subscriptions, NetEvents:Subscribe(positionEvent, function(p_Position)
			assetPosition = p_Position
		end))
		table.insert(subscriptions, Events:Subscribe(data.superbundle .. ':Input', OnAssetInput))
	end
end

-- The levels of AddLevel, by name.
local ownLevels = {}

-- The level that a new map has the picture and the music of its loading screen from.
local LOADING_LEVEL = 'Levels/MP_012/MP_012'

-- An entry stays in the list when the scripts start again.
local function ListLevels(p_Report)
	local report = LevelReportingAsset(p_Report)
	local listed = {}
	for _, built in ipairs(report.builtLevels) do
		if not built.isLazyLoaded then
			listed[built.levelName] = built
		end
	end

	for name, level in pairs(ownLevels) do
		local entry = listed[name]
		if entry then
			entry:MakeWritable()
		else
			entry = LevelDescriptionAsset(MathUtils:RandomGuid())
			entry.name = name .. '/Description_Win32'
			entry.levelName = name
			entry.description.isMultiplayer = true
			local modes = LevelDescriptionInclusionCategory()
			modes.category = 'GameMode'
			for _, gameMode in ipairs(level.modes) do
				modes.mode:add(gameMode)
			end
			entry.categories:add(modes)
			-- The client makes the HUD, and with it UI:DrawHud, only for a level with this component.
			local component = UILevelDescriptionComponent()
			-- A server has not loaded the entries of the other levels here.
			if SharedUtils:IsClientModule() then
				for _, other in ipairs(listed[LOADING_LEVEL].description.components) do
					if other:Is('UILevelDescriptionComponent') then
						other = UILevelDescriptionComponent(other)
						component.mpLoadingAssetPath = other.mpLoadingAssetPath
						component.loadingImagePath = other.loadingImagePath
						component.loadingMusicPath = other.loadingMusicPath
						component.hintAsset = other.hintAsset
					end
				end
			end
			entry.description.components:add(component)
			report:MakeWritable()
			report.builtLevels:add(entry)
		end
		entry.description.name = level.title
	end
end

---Adds a level to the game's list of levels: { name = 'Levels/NAME/NAME', title, modes }. The server reads the list once,
---when it starts, for the maps that mapList.add takes. The client shows the title on the loading screen.
function ProjectLevel.AddLevel(p_Level)
	ownLevels[p_Level.name] = p_Level
	local report = ResourceManager:LookupDataContainer(ResourceCompartment.ResourceCompartment_Static, 'LevelListReport')
	if report then
		ListLevels(report)
	end
end

Events:Subscribe('Partition:Loaded', function(partition)
	if next(ownLevels) and partition.name:lower() == 'levellistreport' then
		ListLevels(partition.primaryInstance)
	end
end)

---Applies p_Data (the decoded project JSON) to every later load of its level and mode.
function ProjectLevel.Start(p_Data)
	ProjectLevel.Stop()

	if p_Data.level then
		ProjectLevel.AddLevel(p_Data.level)
	end

	project = p_Data
	data = p_Data
	map = data.map and data.map:lower()
	mode = data.mode and data.mode:lower()

	materials = {}

	bundleHook = Hooks:Install('ResourceManager:LoadBundles', ProjectLevel.BUNDLES_PRIORITY, OnLoadBundles)
	subscriptions = {
		Events:Subscribe('Level:Destroy', OnLevelDestroy),
		Events:Subscribe('Level:LoadResources', OnLoadResources),
		Events:Subscribe('Partition:Loaded', OnPartitionLoaded),
		Events:Subscribe('Level:LoadingInfo', OnLoadingInfo),
		Events:Subscribe('Level:RegisterEntityResources', OnRegisterEntityResources)
	}

	if data.water then
		waterHook = Hooks:Install('EntityFactory:Create', 100, function(p_Hook, p_Data)
			if data.water and p_Data:Is('WaterEntityData') then
				ProjectLevel.AddLevelWater(p_Data, p_Hook:Call())
			end
		end)
		table.insert(subscriptions, Events:Subscribe('Level:Loaded', OnShowWater))
	end

	if SharedUtils:IsClientModule() then
		table.insert(subscriptions, Events:Subscribe('Level:Loaded', OnClientLevelLoaded))
		table.insert(subscriptions, Events:Subscribe('Player:TeamChange', ProjectLevel.OnTeamChange))
	end
	-- MapEditor beside this mod lists the weapon or vehicle.
	if data.gameplayAsset and SharedUtils:IsServerModule() then
		table.insert(subscriptions, Events:Subscribe('MapEditor:ListAssets', function()
			Events:Dispatch('MapEditor:GameplayAsset', data.gameplayAsset)
		end))
	end
	if data.asset then
		SubscribeAsset()
	end
end

---Removes the handlers. The running level keeps its loaded objects and shaders.
function ProjectLevel.Stop()
	if waterHook then
		waterHook:Uninstall()
		waterHook = nil
	end
	for _, subscription in ipairs(subscriptions) do
		subscription:Unsubscribe()
	end
	subscriptions = {}
	if bundleHook then
		bundleHook:Uninstall()
		bundleHook = nil
	end

	if SharedUtils:IsClientModule() then
		ProjectLevel.SetWeaponMenu({})
		ProjectLevel.SetScopeLenses({})
	end
	ProjectLevel.SetImpacts({})
	ProjectLevel.SetSeatNumbers({})

	project = nil
	data = nil
	levelName = nil
	inserted = false
	levelGuids = nil
	patched = false
	subWorldGuids = nil
	subWorldInserted = false
	subWorldPatched = false
	materials = {}
	edits = {}
	waiting = {}
	held = {}
	heldBy = {}
	assetPosition = nil
	assetReady = false
	assetBus = nil
end

-- Also after Stop, because the level keeps the copies then. Before levelGone, because this clears a compartment too.
Events:Subscribe('Level:Destroy', function()
	if copies then
		ResourceManager:DestroyDynamicCompartment(copies)
		copies = nil
	end
end)

-- The arrays go back to shipped at the first compartment that the level clears after its entities are gone, because an
-- element can name a record of a compartment that goes before the array does. The client clears the compartments of
-- weapons while entities still exist.
local levelGone = false

Events:Subscribe('Level:Destroy', function()
	levelGone = true
end)

Events:Subscribe('ResourceManager:ClearCompartment', function(p_Compartment)
	if levelGone and p_Compartment < ResourceCompartment.ResourceCompartment_Dynamic_ClientOnly_Begin_ then
		levelGone = false
		RevertArrayEdits()
	end
end)

-- The edits of an earlier load go back to shipped on every load, also after Stop, as after Test Build. A running
-- project does this in OnLoadResources, before it applies its records again.
Events:Subscribe('Level:LoadResources', function()
	levelGone = false
	if not data then
		RevertArrayEdits()
	end
end)

-- The scripts can reload in a running level. Its data keeps the changes, but the new scripts do not know them and make them
-- again.
Events:Subscribe('Extension:Unloading', function()
	OnLevelDestroy()
	RevertLoadouts()
	RevertArrayEdits()
end)

Events:Subscribe('Extension:Loaded', function()
	local level = data and SharedUtils:GetLevelName()
	-- A client that joins loads the scripts in the loading screen, before the level of the server.
	if level and level ~= 'Levels/Web_Loading/Web_Loading' and SelectProject(level, SharedUtils:GetCurrentGameMode()) then
		local primary = ResourceManager:SearchForDataContainer(level)
		levelName = level:lower()
		levelGuids = { partition = primary.partitionGuid, instance = primary.instanceGuid }
		patched = true
		ListEdits(SharedUtils:GetCurrentGameMode())
		ApplyLoadedPartitions()
		ApplyLevelRecords()
		UseSeatPoses(data.seatPoses or {})
		UseWeapons()
		RememberCopies()
		if SharedUtils:IsClientModule() then
			ProjectLevel.SetUpgradeTables()
			OnClientLevelLoaded()
		end
	end
end)

-- The game counts points and statistics by categories of vehicles, which it reads once, when the server starts. A new
-- vehicle counts as the one that it was made from.
Events:Subscribe('Partition:Loaded', function(p_Partition)
	if not (data and data.statistics) or p_Partition.name:lower() ~= 'persistence/statcategories/vehiclecategories' then return end
	for _, instance in pairs(p_Partition.instances) do
		if instance:Is('StatsCategoryVehicleData') then
			local category = StatsCategoryVehicleData(instance)
			local members = {}
			for _, member in ipairs(category.objectInstanceGuids) do
				members[tostring(member):lower()] = true
			end
			category:MakeWritable()
			for _, vehicle in ipairs(data.statistics) do
				if members[vehicle.source] then category.objectInstanceGuids:add(Guid(vehicle.copy)) end
			end
		end
	end
end)

-- Also after Stop, because the level keeps the choices then. A kit can stay loaded longer than the weapons in it.
Events:Subscribe('Level:Destroy', RevertLoadouts)

Events:Subscribe('Level:LoadingInfo', function(p_Info)
	if p_Info == 'Registering entity resources' and levelName then
		ApplyLevelRecords()
	end
end)

-- A new load of a partition brings its shipped arrays back, so nothing is left to revert.
Events:Subscribe('Partition:Loaded', function(p_Partition)
	local partitionGuid = tostring(p_Partition.guid):upper()
	for i = #arrayEdits, 1, -1 do
		if arrayEdits[i].partition == partitionGuid then
			table.remove(arrayEdits, i)
		end
	end
end)

return ProjectLevel
