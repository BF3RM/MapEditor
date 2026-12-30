---@class GameplayCatalog
--- Loaded weapons, ammunition and vehicles for the gameplay editors, and the reply transport every
--- gameplay op uses (ext/Client/Gameplay.lua gives it to the WebUI).
---
--- Rows come from the blueprints and projectile data InstanceParser indexes on Partition:Loaded, so only assets
--- loaded in the current level appear and nothing is scanned at startup, and from the project's own records
--- (GameplayEdits.m_Duplicates). Requests run one per Engine:Update,
--- outside the network callback, with the Lua collector paused like the PartitionSerializer walks.
GameplayCatalog = class 'GameplayCatalog'

local m_Logger = Logger("GameplayCatalog", false)

local EbxEdits = require '__shared/EbxEdits'

local GameplayAsset = require 'GameplayAsset'

local MAX_COMPONENT_DEPTH = 12

local m_RootTypes = {
	weapon = 'SoldierWeaponBlueprint',
	ammo = 'ProjectileBlueprint',
	vehicle = 'VehicleBlueprint',
}

function GameplayCatalog:__init()
	m_Logger:Write("Initializing GameplayCatalog")
	self.m_Requests = {}
	-- True from Level:Destroy to Level:Loaded. The engine frees and loads partitions over several frames then, so requests
	-- wait.
	self.m_IsLevelChanging = false

	NetEvents:Subscribe('GameplayCatalog:Request', self, self.OnRequest)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
end

--============================ Reply transport ============================--

local function m_Send(p_Player, p_Id, p_Result)
	local s_Ok, s_Data = pcall(json.encode, p_Result)

	-- The editor waits for every answer without a time limit.
	if not s_Ok then
		m_Logger:Error('Could not encode a gameplay answer: ' .. tostring(s_Data))
		s_Data = json.encode({ error = 'The server couldn\'t send this answer: ' .. tostring(s_Data) })
	end

	local s_Reply = { id = p_Id, data = s_Data }

	if p_Player == nil then
		NetEvents:BroadcastLocal('MapEditorClient:GameplayReply', s_Reply)
	else
		NetEvents:SendToLocal('MapEditorClient:GameplayReply', p_Player, s_Reply)
	end
end

--- Answer request p_Id of p_Player. p_Result may be { error = 'text' }.
function GameplayCatalog:Reply(p_Player, p_Id, p_Result)
	m_Send(p_Player, p_Id, p_Result)
end

--- Unrequested update (GameplayPush in the WebUI). p_Player nil sends it to every player.
function GameplayCatalog:Push(p_Player, p_Result)
	m_Send(p_Player, 0, p_Result)
end

--- Push to one player, unless he left.
function GameplayCatalog:PushTo(p_PlayerName, p_Result)
	local s_Player = PlayerManager:GetPlayerByName(p_PlayerName)

	if s_Player ~= nil then
		self:Push(s_Player, p_Result)
	end
end

--============================ Requests ============================--

---@param p_Player Player
---@param p_Json string { id, op, ...args }
function GameplayCatalog:OnRequest(p_Player, p_Json)
	local s_Ok, s_Message = pcall(json.decode, p_Json)

	if not s_Ok or type(s_Message) ~= 'table' or s_Message.id == nil then
		m_Logger:Error("Bad gameplay request: " .. tostring(p_Json))
		return
	end

	self.m_Requests[#self.m_Requests + 1] = { player = p_Player.name, message = s_Message }
end

function GameplayCatalog:OnLevelDestroy()
	self.m_Requests = {}
	self.m_WeaponClasses = nil
	self.m_IsLevelChanging = true
end

function GameplayCatalog:OnLevelLoaded()
	self.m_IsLevelChanging = false
end

--- The first request that can be answered now. A question about uses waits for the weapon records.
function GameplayCatalog:_NextRequest()
	if self.m_IsLevelChanging then
		return nil
	end

	for i, l_Request in ipairs(self.m_Requests) do
		if l_Request.message.op ~= 'uses' or GameplayRecords:IsReady() then
			return table.remove(self.m_Requests, i)
		end
	end

	return nil
end

function GameplayCatalog:OnEngineUpdate()
	local s_Request = self:_NextRequest()
	local s_Player = s_Request ~= nil and PlayerManager:GetPlayerByName(s_Request.player) or nil

	if s_Player == nil then
		return
	end

	local s_Message = s_Request.message

	local s_Handled, s_Result = pcall(function()
		return WithLuaCollectorPaused(function()
			return self:_Serve(s_Message)
		end)
	end)

	if not s_Handled then
		m_Logger:Error("Gameplay request failed: " .. tostring(s_Result))
		s_Result = { error = 'The server couldn\'t read this asset: ' .. tostring(s_Result) }
	end

	self:Reply(s_Player, s_Message.id, s_Result)
end

function GameplayCatalog:_Serve(p_Message)
	if p_Message.op == 'catalog' then
		return self:List(p_Message.kind)
	elseif p_Message.op == 'asset' then
		return self:Asset(p_Message.kind, p_Message.path, p_Message.partition, p_Message.instance, p_Message.variant)
	elseif p_Message.op == 'uses' then
		return self:Uses(p_Message.partition, p_Message.instance)
	elseif p_Message.op == 'newInstance' then
		return GraphObjects:NewInstance(p_Message.type)
	elseif p_Message.op == 'examples' then
		return GraphObjects:Examples(p_Message.type)
	elseif p_Message.op == 'loadedObjects' then
		return GraphObjects:Loaded(p_Message.type)
	end

	return { error = 'Unknown gameplay op: ' .. tostring(p_Message.op) }
end

--============================ Reading helpers ============================--

local function m_HasField(p_Value, p_FieldName)
	for _, l_Field in ipairs(getFields(p_Value.typeInfo)) do
		if l_Field.name == p_FieldName then
			return l_Field
		end
	end

	return nil
end

--- Member name of an enum field, or nil when the type has no such field or the enum is unknown.
local function m_EnumName(p_Value, p_FieldName)
	local s_Field = m_HasField(p_Value, p_FieldName)

	if s_Field == nil then
		return nil
	end

	local s_Number = p_Value[firstToLower(p_FieldName)]
	local s_Enum = _G[s_Field.typeInfo.name]

	if type(s_Enum) ~= 'table' then
		return nil
	end

	for l_Name, l_Value in pairs(s_Enum) do
		if l_Value == s_Number and type(l_Name) == 'string' then
			return l_Name
		end
	end

	return nil
end

local function m_PartitionOf(p_Dc)
	local s_Partition = nil
	pcall(function() s_Partition = p_Dc.partition end)

	return s_Partition
end

local function m_PartitionName(p_Partition)
	local s_Name = nil
	pcall(function() s_Name = p_Partition.name end)

	return s_Name ~= nil and tostring(s_Name):lower() or ''
end

--- GameplayLink for a referenced container, or nil when the reference is empty.
local function m_Link(p_Role, p_Dc, p_Kind)
	if p_Dc == nil then
		return nil
	end

	local s_Partition = m_PartitionOf(p_Dc)
	local s_Path = m_PartitionName(s_Partition)
	local s_Name = s_Path:lastSegment()

	if p_Dc:Is('Asset') then
		s_Name = Asset(p_Dc).name:lastSegment()
	end

	return {
		role = p_Role,
		kind = p_Kind,
		name = s_Name,
		path = s_Path,
		partition = s_Partition ~= nil and tostring(s_Partition.guid) or '',
		instance = tostring(p_Dc.instanceGuid):lower(),
		type = p_Dc.typeInfo.name,
	}
end

local function m_AddLink(p_Links, p_Role, p_Dc, p_Kind)
	local s_Link = m_Link(p_Role, p_Dc, p_Kind)

	if s_Link ~= nil then
		p_Links[#p_Links + 1] = s_Link
	end
end

--- The game's own groups of weapons, for its statistics: 'Assault rifles', 'Launchers', 'Explosives'. By unlock guid.
--- Gadgets such as the ammo bag are in none.
local function m_ReadWeaponClasses()
	local s_Classes = {}

	local function Read(p_Category, p_Depth, p_Class)
		local s_Category = StatsCategoryBaseData(p_Category)

		if s_Category:Is('StatsCategoryGuidData') then
			for _, l_Unlock in ipairs(StatsCategoryGuidData(s_Category).objectInstanceGuids) do
				s_Classes[tostring(l_Unlock):lower()] = p_Class
			end
		end

		-- All weapons / Handheld weapons / Pistols, or All weapons / Explosives. Below are groups for each team.
		local s_Class = (p_Depth == 1 or p_Depth == 2) and s_Category.nodeName or p_Class

		for _, l_Child in ipairs(s_Category.baseSubCategories) do
			Read(l_Child, p_Depth + 1, s_Class)
		end
	end

	local s_Settings = ResourceManager:GetSettings('PersistenceSettings')
	local s_Trees = s_Settings ~= nil and PersistenceSettings(s_Settings).statCategoryTreeCollection or nil

	for _, l_Tree in ipairs(s_Trees ~= nil and StatCategoryTreeCollection(s_Trees).categoryTrees or {}) do
		if l_Tree:Is('StatCategoriesWeaponTree') then
			for _, l_Category in ipairs(StatCategoriesBaseTree(l_Tree).rootBaseCategories) do
				Read(l_Category, 0, nil)
			end
		end
	end

	return s_Classes
end

--- The group of a weapon by its unlock. A project weapon is in the group of the weapon it was made from.
function GameplayCatalog:_WeaponClass(p_Unlock)
	if self.m_WeaponClasses == nil then
		self.m_WeaponClasses = m_ReadWeaponClasses()
	end

	local s_Unlock = GameplayEdits:OriginalOf({ partition = p_Unlock.partition, instance = tostring(p_Unlock.instance):lower() })

	return self.m_WeaponClasses[s_Unlock.instance]
end

local function m_Category(p_Kind, p_Data)
	if p_Data == nil then
		return nil
	end

	if p_Kind == 'ammo' then
		return (p_Data.typeInfo.name:gsub('EntityData$', ''))
	elseif p_Kind == 'vehicle' and p_Data:Is('VehicleEntityData') then
		local s_Icon = m_EnumName(VehicleEntityData(p_Data).hudData, 'MinimapIcon')
		return s_Icon and s_Icon:gsub('^UIHudIcon_', '') or nil
	end

	return nil
end

--- The path of a project record. It is not a partition name, because the record lives in its source's partition.
local function m_ProjectPath(p_Entry)
	if p_Entry.parts ~= nil then
		return 'project/weapons/' .. p_Entry.name:lower()
	elseif p_Entry.type == 'VehicleBlueprint' then
		return 'project/vehicles/' .. p_Entry.name:lower()
	end

	return 'project/ammunition/' .. (p_Entry.name or 'copy'):lower() .. '-' .. p_Entry.instance:sub(1, 8)
end

--- The modifiers that an attachment has on a weapon.
local function m_ModifiersOf(p_Data, p_Attachment)
	local s_Modifiers = {}

	for _, l_Entry in ipairs(SoldierWeaponData(p_Data).weaponModifierData) do
		if l_Entry.unlockAsset ~= nil and l_Entry.unlockAsset.instanceGuid == p_Attachment.instanceGuid then
			for _, l_Modifier in ipairs(l_Entry.modifiers) do
				table.insert(s_Modifiers, l_Modifier)
			end
		end
	end

	return s_Modifiers
end

--- The unlocks of each weapon blueprint that the deployment screen shows as weapons, by the blueprint's guid:
--- { variants, shared }. The first of variants is the weapon alone. Each other one has the attachment in its Extra, such as
--- U_M9_Silenced. Neither the unlock for the other team, such as U_M9_RU, nor a launcher below a rifle is in the list.
--- shared is the unlock with the notes about the weapon itself: the first by name, as in projects from before the variants.
local function m_ReadVariants()
	local s_ByBlueprint = {}

	for _, l_Target in ipairs(GameplayRecords:Unlocks()) do
		local s_Unlock = GameplayEdits:FindUnlock(l_Target)

		if s_Unlock ~= nil then
			local s_Blueprint = tostring(s_Unlock.weapon.instanceGuid):lower()
			s_ByBlueprint[s_Blueprint] = s_ByBlueprint[s_Blueprint] or {}
			table.insert(s_ByBlueprint[s_Blueprint], { name = s_Unlock.name:lastSegment():gsub('^U_', ''), asset = s_Unlock.name,
				unlock = l_Target, identifier = s_Unlock.identifier, extra = s_Unlock.extra and EbxEdits.Reference(s_Unlock.extra) })
		end
	end

	local s_Weapons = {}

	for l_Blueprint, l_Unlocks in pairs(s_ByBlueprint) do
		table.sort(l_Unlocks, function(a, b) return a.asset < b.asset end)

		local s_Base, s_Others = nil, {}

		for _, l_Unlock in ipairs(#l_Unlocks > 1 and l_Unlocks or {}) do
			-- The author can change Extra, and the weapon stays the same one.
			local s_Extra = GameplayEdits:StockValue(l_Unlock.unlock, 'Extra')

			if s_Extra == nil or EbxEdits.IsNullReference(s_Extra) then
				s_Base = s_Base or l_Unlock
			else
				local s_Unlock = GameplayEdits:FindUnlock(l_Unlock.unlock)

				-- The weapon has the launcher itself among its attachments.
				if #m_ModifiersOf(SoldierWeaponBlueprint(s_Unlock.weapon).object, s_Unlock) == 0 then
					table.insert(s_Others, l_Unlock)
				end
			end
		end

		s_Base = s_Base or table.remove(s_Others, 1) or l_Unlocks[1]
		s_Weapons[l_Blueprint] = { variants = { s_Base, table.unpack(s_Others) }, shared = l_Unlocks[1].unlock }
	end

	return s_Weapons
end

--- The firing settings of a variant: those of its attachment, or the weapon's own.
---@param p_Variant table|nil an entry of variants in m_ReadVariants
local function m_FiringOf(p_Data, p_Variant)
	local s_Extra = p_Variant ~= nil and p_Variant.extra ~= nil and EbxEdits.Find(p_Variant.extra) or nil

	for _, l_Modifier in ipairs(s_Extra ~= nil and m_ModifiersOf(p_Data, s_Extra) or {}) do
		if l_Modifier:Is('WeaponFiringDataModifier') and WeaponFiringDataModifier(l_Modifier).weaponFiring ~= nil then
			return WeaponFiringDataModifier(l_Modifier).weaponFiring
		end
	end

	return SoldierWeaponData(p_Data).weaponFiring
end

local function m_FireMode(p_Data, p_Variant)
	local s_Firing = m_FiringOf(p_Data, p_Variant)
	local s_Primary = s_Firing ~= nil and WeaponFiringData(s_Firing).primaryFire or nil

	return s_Primary ~= nil and m_EnumName(FiringFunctionData(s_Primary).fireLogic, 'FireLogicType') or nil
end

--- The path of the document of a root container.
function GameplayCatalog:Path(p_Root)
	local s_Entry = GameplayEdits:EntryOf(tostring(p_Root.instanceGuid):lower())

	return s_Entry ~= nil and m_ProjectPath(s_Entry) or m_PartitionName(m_PartitionOf(p_Root))
end

--- Catalog row for a root container (a blueprint, or projectile data without one).
---@param p_Weapons table|nil m_ReadVariants, for a list
---@param p_Variant string|nil the guid of the unlock of a variant, the weapon alone when nil
---@return table row, DataContainer|nil data, table|nil variant an entry of variants in m_ReadVariants
function GameplayCatalog:_Row(p_Kind, p_Root, p_Weapons, p_Variant)
	local s_Root = EbxEdits.Typed(p_Root)
	local s_Partition = m_PartitionOf(s_Root)
	local s_Data = s_Root

	if s_Root:Is('ObjectBlueprint') then
		s_Data = ObjectBlueprint(s_Root).object
		s_Data = s_Data ~= nil and EbxEdits.Typed(s_Data) or nil
	end

	local s_Guid = tostring(s_Root.instanceGuid):lower()
	local s_Entry = GameplayEdits:EntryOf(s_Guid)
	local s_Name = (s_Root:Is('Blueprint') and Blueprint(s_Root).name or m_PartitionName(s_Partition)):lastSegment()

	if s_Entry ~= nil then
		s_Name = s_Entry.name or s_Name
	end

	local s_Row = {
		kind = p_Kind,
		origin = s_Entry ~= nil and 'project' or 'game',
		name = s_Name,
		path = self:Path(s_Root),
		partition = s_Partition ~= nil and tostring(s_Partition.guid) or '',
		instance = tostring(s_Root.instanceGuid),
		type = s_Root.typeInfo.name,
	}

	local s_Source = s_Entry ~= nil and GameplayEdits.m_Copies[s_Guid]
	s_Source = s_Source and s_Source.source and EbxEdits.Find({ partition = s_Source.sourcePartition, instance = s_Source.source })

	local s_Weapons = p_Kind == 'weapon' and (p_Weapons or m_ReadVariants()) or nil

	if s_Source then
		local s_SourceUnlock = s_Entry.parts ~= nil and GameplayEdits.m_Copies[s_Entry.instance].source or nil
		local s_SourceRow = self:_Row(p_Kind, s_Source, s_Weapons, s_SourceUnlock)
		s_Row.source = { name = s_SourceRow.name, path = s_SourceRow.path, partition = s_SourceRow.partition,
			instance = s_SourceRow.instance, variant = s_SourceRow.variant, unlock = s_SourceRow.unlock,
			identifier = s_SourceRow.identifier }
	end

	local s_Variant = nil

	if p_Kind == 'weapon' then
		local s_Weapon = s_Weapons[s_Guid]
		s_Variant = s_Weapon and s_Weapon.variants[1]

		if s_Weapon ~= nil then
			for i = 2, #s_Weapon.variants do
				if s_Weapon.variants[i].unlock.instance == p_Variant then
					s_Variant = s_Weapon.variants[i]
					s_Row.name = s_Variant.name
					s_Row.variant = p_Variant
				end
			end

			s_Row.unlock = s_Variant.unlock
			s_Row.sharedUnlock = s_Weapon.shared
			s_Row.identifier = s_Variant.identifier
			s_Row.category = self:_WeaponClass(s_Variant.unlock)
			s_Row.variants = #s_Weapon.variants > 1 and s_Weapon.variants or nil
		end

		local s_FireModeOk, s_FireMode = pcall(m_FireMode, s_Data, s_Variant)
		s_Row.fireMode = s_FireModeOk and s_FireMode or nil
	else
		-- A category that cannot be read leaves the row without one instead of failing the list.
		local s_CategoryOk, s_Category = pcall(m_Category, p_Kind, s_Data)
		s_Row.category = s_CategoryOk and s_Category or nil
		s_Row.identifier = p_Kind == 'vehicle' and s_Data ~= nil and VehicleEntityData(s_Data).hudData.vehicleItemHash or nil
	end

	if s_Data ~= nil then
		s_Row.data = tostring(s_Data.instanceGuid):lower()
		s_Row.dataType = s_Data.typeInfo.name

		local s_DataPartition = m_PartitionOf(s_Data)

		if s_DataPartition ~= nil and tostring(s_DataPartition.guid) ~= s_Row.partition then
			s_Row.dataPartition = tostring(s_DataPartition.guid)
		end
	end

	local s_Mod = GameplayAsset.installed[s_Guid] or s_Row.unlock and GameplayAsset.installed[s_Row.unlock.instance]
	if s_Mod then
		s_Row.name = s_Mod.name
		s_Row.isMod = true
		s_Row.path = 'mods/' .. s_Mod.instance
	end

	return s_Row, s_Data, s_Variant
end

--============================ catalog ============================--

local function m_IsRootOf(p_Kind, p_Root)
	if p_Root:Is(m_RootTypes[p_Kind]) then
		return true
	end

	return p_Kind == 'ammo' and p_Root:Is('ProjectileEntityData')
end

--- A weapon has a row for each of its variants.
function GameplayCatalog:List(p_Kind)
	local s_RootType = m_RootTypes[p_Kind]

	if s_RootType == nil then
		return { error = 'Unknown gameplay kind: ' .. tostring(p_Kind) }
	end

	local s_Rows = {}
	local s_Missing = 0
	local s_Weapons = p_Kind == 'weapon' and m_ReadVariants() or nil
	-- Projectile data that a blueprint row shows.
	local s_Shown = {}

	local function Add(p_Root)
		local s_Row = self:_Row(p_Kind, p_Root, s_Weapons)
		s_Rows[#s_Rows + 1] = s_Row
		s_Shown[s_Row.data or ''] = true

		for i = 2, #(s_Row.variants or {}) do
			s_Rows[#s_Rows + 1] = self:_Row(p_Kind, p_Root, s_Weapons, s_Row.variants[i].unlock.instance)
		end
	end

	for _, l_Blueprint in pairs(InstanceParser.m_Blueprints) do
		if l_Blueprint.typeName == s_RootType then
			local s_Instance = ResourceManager:FindInstanceByGuid(Guid(l_Blueprint.partitionGuid), Guid(l_Blueprint.instanceGuid))

			if s_Instance == nil then
				s_Missing = s_Missing + 1
			else
				Add(s_Instance)
			end
		end
	end

	-- An entry of the project or an installed mod.
	local function AddItem(p_Item)
		local s_Parts = p_Item.parts or { partition = p_Item.partition, blueprint = p_Item.instance }
		local s_Instance = EbxEdits.Find({ partition = s_Parts.partition, instance = s_Parts.blueprint })

		if s_Instance and m_IsRootOf(p_Kind, s_Instance) then
			Add(s_Instance)
		end
	end

	-- A record that a weapon got for itself is part of that weapon and has no row.
	for _, l_Entry in ipairs(GameplayEdits.m_Duplicates) do
		if l_Entry.owner == nil then
			AddItem(l_Entry)
		end
	end

	for _, l_Mod in pairs(GameplayAsset.installed) do
		AddItem(l_Mod)
	end

	if p_Kind == 'ammo' then
		for l_Instance, l_Partition in pairs(InstanceParser.m_Projectiles) do
			local s_Instance = not s_Shown[l_Instance] and EbxEdits.Find({ partition = l_Partition, instance = l_Instance })

			if s_Instance then
				Add(s_Instance)
			end
		end
	end

	table.sort(s_Rows, function(a, b)
		if a.path ~= b.path then
			return a.path < b.path
		elseif (a.variant == nil) ~= (b.variant == nil) then
			return a.variant == nil
		end

		return a.name < b.name
	end)

	local s_Coverage = 'Assets loaded in the current level: ' .. #s_Rows .. '.'

	if s_Missing > 0 then
		s_Coverage = s_Coverage .. ' ' .. s_Missing .. ' indexed blueprints are no longer loaded.'
	end

	return { rows = s_Rows, coverage = s_Coverage }
end

--============================ asset ============================--

local function m_FindRoot(p_Path, p_Partition, p_Instance)
	local s_Root = nil

	if type(p_Partition) == 'string' and p_Partition ~= '' and type(p_Instance) == 'string' and p_Instance ~= '' then
		s_Root = ResourceManager:FindInstanceByGuid(Guid(p_Partition), Guid(p_Instance))

		-- What another project made can still be in memory.
		if tostring(p_Path):find('^project/') and GameplayEdits:EntryOf(p_Instance:lower()) == nil then
			s_Root = nil
		end
	elseif type(p_Partition) == 'string' and p_Partition ~= '' then
		local s_Partition = ResourceManager:FindDatabasePartition(Guid(p_Partition))

		if s_Partition ~= nil then
			s_Root = s_Partition.primaryInstance
		end
	end

	for _, l_Entry in ipairs(s_Root == nil and GameplayEdits.m_Duplicates or {}) do
		if l_Entry.owner == nil and m_ProjectPath(l_Entry) == p_Path then
			local s_Parts = l_Entry.parts or { partition = l_Entry.partition, blueprint = l_Entry.instance }

			return EbxEdits.Find({ partition = s_Parts.partition, instance = s_Parts.blueprint })
		end
	end

	if s_Root == nil and type(p_Path) == 'string' and p_Path ~= '' then
		s_Root = ResourceManager:SearchForDataContainer(p_Path)
	end

	return s_Root
end

--- Firing, Primary fire, Ammunition and Projectile data links of a WeaponFiringData.
local function m_AddFiringLinks(p_Links, p_Firing, p_Suffix)
	if p_Firing == nil or not p_Firing:Is('WeaponFiringData') then
		return
	end

	local s_Firing = WeaponFiringData(p_Firing)
	m_AddLink(p_Links, 'Firing' .. p_Suffix, s_Firing)

	local s_Primary = s_Firing.primaryFire

	if s_Primary == nil then
		return
	end

	s_Primary = FiringFunctionData(s_Primary)
	m_AddLink(p_Links, 'Primary fire' .. p_Suffix, s_Primary)

	local s_Shot = s_Primary.shot
	m_AddLink(p_Links, 'Ammunition' .. p_Suffix, s_Shot.projectile or s_Shot.projectileData, 'ammo')
	m_AddLink(p_Links, 'Projectile data' .. p_Suffix, s_Shot.projectileData)
end

local function m_AddWeaponLinks(p_Links, p_Data, p_Variant)
	if not p_Data:Is('SoldierWeaponData') then
		return
	end

	local s_Data = SoldierWeaponData(p_Data)
	m_AddFiringLinks(p_Links, m_FiringOf(s_Data, p_Variant), '')
	m_AddLink(p_Links, 'Customization', s_Data.customization)
	m_AddLink(p_Links, 'Animation', s_Data.animationData)

	local s_States = s_Data.weaponStates

	for i = 1, #s_States do
		local s_Suffix = #s_States > 1 and (' (state ' .. i .. ')') or ''
		local s_State = s_States[i]
		m_AddLink(p_Links, '1p mesh' .. s_Suffix, s_State.mesh1p)
		m_AddLink(p_Links, '3p mesh' .. s_Suffix, s_State.mesh3p)
		m_AddLink(p_Links, 'Zoom 1p mesh' .. s_Suffix, s_State.meshZoom1p)
	end
end

local function m_AddAmmoLinks(p_Links, p_Data)
	if not p_Data:Is('ProjectileEntityData') then
		return
	end

	m_AddLink(p_Links, 'Explosion', ProjectileEntityData(p_Data).explosion)

	-- Only some projectile types own these fields: ask the type before reading.
	if m_HasField(p_Data, 'DudExplosion') then
		m_AddLink(p_Links, 'Dud explosion', p_Data.dudExplosion)
	end

	if m_HasField(p_Data, 'Mesh') then
		m_AddLink(p_Links, 'Mesh', p_Data.mesh)
	end
end

--- Every WeaponComponentData under the vehicle's components, depth-first in authored order.
local function m_CollectVehicleWeapons(p_Dc, p_Depth, p_Out)
	if p_Dc == nil or p_Depth > MAX_COMPONENT_DEPTH then
		return
	end

	local s_Dc = EbxEdits.Typed(p_Dc)

	if s_Dc:Is('WeaponComponentData') then
		p_Out[#p_Out + 1] = WeaponComponentData(s_Dc)
	end

	local s_Children = nil

	if s_Dc:Is('ComponentData') then
		s_Children = ComponentData(s_Dc).components
	elseif s_Dc:Is('GameEntityData') then
		s_Children = GameEntityData(s_Dc).components
	end

	if s_Children ~= nil then
		for i = 1, #s_Children do
			m_CollectVehicleWeapons(s_Children[i], p_Depth + 1, p_Out)
		end
	end
end

local function m_AddVehicleLinks(p_Links, p_Data)
	if not p_Data:Is('VehicleEntityData') then
		return
	end

	local s_Data = VehicleEntityData(p_Data)
	m_AddLink(p_Links, 'Mesh', s_Data.mesh)
	m_AddLink(p_Links, 'Cockpit mesh', s_Data.cockpitMesh)
	m_AddLink(p_Links, 'Explosion', s_Data.explosion)

	local s_Weapons = {}
	local s_Components = s_Data.components

	for i = 1, #s_Components do
		m_CollectVehicleWeapons(s_Components[i], 0, s_Weapons)
	end

	for i, l_Weapon in ipairs(s_Weapons) do
		local s_Suffix = ' ' .. i
		m_AddLink(p_Links, 'Weapon' .. s_Suffix, l_Weapon)
		m_AddFiringLinks(p_Links, l_Weapon.weaponFiring, s_Suffix)
	end
end

---@param p_Variant string|nil the guid of the unlock of a weapon's variant
function GameplayCatalog:Asset(p_Kind, p_Path, p_Partition, p_Instance, p_Variant)
	if m_RootTypes[p_Kind] == nil then
		return { error = 'Unknown gameplay kind: ' .. tostring(p_Kind) }
	end

	local s_Root = m_FindRoot(p_Path, p_Partition, p_Instance)

	if s_Root == nil then
		return { error = 'This asset isn\'t loaded in the current level: ' .. tostring(p_Path) }
	end

	if not m_IsRootOf(p_Kind, s_Root) then
		return { error = tostring(p_Path) .. ' is a ' .. s_Root.typeInfo.name .. ', not a ' .. p_Kind .. ' asset.' }
	end

	local s_Row, s_Data, s_Variant = self:_Row(p_Kind, s_Root, nil, p_Variant)
	local s_Links = {}

	if s_Data ~= nil then
		if tostring(s_Data.instanceGuid) ~= tostring(s_Root.instanceGuid) then
			m_AddLink(s_Links, 'Data', s_Data)
		end

		if p_Kind == 'weapon' then
			m_AddWeaponLinks(s_Links, s_Data, s_Variant)
		elseif p_Kind == 'ammo' then
			m_AddAmmoLinks(s_Links, s_Data)
		else
			m_AddVehicleLinks(s_Links, s_Data)
		end
	end

	return { row = s_Row, links = s_Links }
end

--============================ uses ============================--

local function m_Guid(p_Dc)
	return p_Dc ~= nil and tostring(p_Dc.instanceGuid):lower() or nil
end

--- Does any FiringFunctionData in the blueprint's partition shoot one of p_Targets?
local function m_PartitionShoots(p_PartitionGuid, p_Targets)
	local s_Partition = ResourceManager:FindDatabasePartition(Guid(p_PartitionGuid))

	if s_Partition == nil then
		return false
	end

	for _, l_Instance in ipairs(s_Partition:GetInstancesByType({ 'FiringFunctionData' })) do
		local s_Shot = FiringFunctionData(l_Instance).shot

		if p_Targets[m_Guid(s_Shot.projectile)] or p_Targets[m_Guid(s_Shot.projectileData)] then
			return true
		end
	end

	return false
end

--- Whether the records of a variant lead to p_Instance. Of the modifiers it has only those of its own attachment, which can
--- replace records of the weapon.
local function m_VariantUses(p_Data, p_Variant, p_Instance)
	local s_Extra = p_Variant.extra ~= nil and EbxEdits.Find(p_Variant.extra) or nil
	local s_Own, s_Replaced = {}, {}

	for _, l_Modifier in ipairs(s_Extra ~= nil and m_ModifiersOf(p_Data, s_Extra) or {}) do
		s_Own[m_Guid(l_Modifier)] = true

		if l_Modifier:Is('WeaponFiringDataModifier') and WeaponFiringDataModifier(l_Modifier).weaponFiring ~= nil then
			s_Replaced['WeaponFiring'] = true
		elseif l_Modifier:Is('WeaponProjectileModifier') and WeaponProjectileModifier(l_Modifier).projectileData ~= nil then
			s_Replaced['Shot.ProjectileData'] = true
		elseif l_Modifier:Is('WeaponAimingSimulationModifier') and WeaponAimingSimulationModifier(l_Modifier).aimingController ~= nil then
			s_Replaced['AimingController'] = true
		end
	end

	return GameplayRecords:Leads(m_Guid(p_Data), p_Instance, function(p_From, p_Reference)
		return s_Own[p_From] or s_Own[p_Reference.to]
			or s_Replaced[p_Reference.field] == nil and not p_Reference.field:find('^WeaponModifierData')
	end)
end

--- The weapons whose records lead to p_Instance, attachments included. A weapon with variants is there once for each
--- variant that uses the record.
function GameplayCatalog:_WeaponUses(p_Instance, p_Uses)
	local s_Weapons = m_ReadVariants()

	for _, l_Use in ipairs(GameplayRecords:Uses(p_Instance)) do
		if p_Uses[l_Use.blueprint] == nil then
			local s_Blueprint = SoldierWeaponUnlockAsset(EbxEdits.Find(l_Use.unlock)).weapon
			local s_Variants = {}

			for _, l_Variant in ipairs(s_Weapons[l_Use.blueprint] ~= nil and s_Weapons[l_Use.blueprint].variants or {}) do
				if m_VariantUses(EbxEdits.Typed(SoldierWeaponBlueprint(s_Blueprint).object), l_Variant, p_Instance) then
					table.insert(s_Variants, l_Variant.unlock.instance)
				end
			end

			-- An attachment that players choose can use it too.
			for i = 1, math.max(#s_Variants, 1) do
				local s_Row = self:_Row('weapon', s_Blueprint, s_Weapons, s_Variants[i])

				p_Uses[l_Use.blueprint .. (i > 1 and s_Variants[i] or '')] = { role = 'Weapon', kind = 'weapon', name = s_Row.name,
					path = s_Row.path, partition = s_Row.partition, instance = s_Row.instance, type = s_Row.type,
					identifier = s_Row.identifier, variant = s_Row.variant }
			end
		end
	end
end

local function m_SortedUses(p_Uses)
	local s_Uses = {}

	for _, l_Use in pairs(p_Uses) do
		s_Uses[#s_Uses + 1] = l_Use
	end

	table.sort(s_Uses, function(a, b)
		if a.path ~= b.path then
			return a.path < b.path
		end

		return a.name < b.name
	end)

	return s_Uses
end

function GameplayCatalog:_AmmoUses(p_Root)
	local s_Targets = { [m_Guid(p_Root)] = true }

	if p_Root:Is('ObjectBlueprint') then
		local s_Data = ObjectBlueprint(p_Root).object

		if s_Data ~= nil then
			s_Targets[m_Guid(s_Data)] = true
		end
	end

	local s_Uses = {}
	local s_Vehicles = 0

	for l_Guid in pairs(s_Targets) do
		self:_WeaponUses(l_Guid, s_Uses)
	end

	for _, l_Blueprint in pairs(InstanceParser.m_Blueprints) do
		if l_Blueprint.typeName == 'VehicleBlueprint' then
			s_Vehicles = s_Vehicles + 1

			if m_PartitionShoots(l_Blueprint.partitionGuid, s_Targets) then
				local s_Blueprint = ResourceManager:FindInstanceByGuid(Guid(l_Blueprint.partitionGuid), Guid(l_Blueprint.instanceGuid))
				s_Uses[l_Blueprint.instanceGuid] = m_Link('Vehicle', s_Blueprint, 'vehicle')
			end
		end
	end

	return {
		uses = m_SortedUses(s_Uses),
		complete = false,
		coverage = 'Only loaded weapons and ' .. s_Vehicles ..
			' loaded vehicles are searched. Some guns of vehicles may be missing.',
	}
end

function GameplayCatalog:_VehicleUses(p_Root)
	local s_Guid = tostring(p_Root.instanceGuid):lower()
	local s_Uses = {}

	for l_Guid, l_GameObject in pairs(GameObjectManager.m_GameObjects) do
		local s_Ref = l_GameObject.blueprintCtrRef

		if not l_GameObject.isDeleted and s_Ref ~= nil and tostring(s_Ref.instanceGuid):lower() == s_Guid then
			s_Uses[#s_Uses + 1] = {
				role = 'Placement',
				name = tostring(l_GameObject.name),
				path = '',
				partition = '',
				instance = tostring(l_Guid),
				type = 'GameObject',
			}
		end
	end

	table.sort(s_Uses, function(a, b) return a.name < b.name end)

	return {
		uses = s_Uses,
		complete = false,
		coverage = 'Level objects placed with this blueprint in the current level and project. ' ..
			'Spawns created by game logic at runtime aren\'t listed.',
	}
end

function GameplayCatalog:Uses(p_Partition, p_Instance)
	local s_Root = nil

	if type(p_Partition) == 'string' and type(p_Instance) == 'string' then
		s_Root = ResourceManager:FindInstanceByGuid(Guid(p_Partition), Guid(p_Instance))
	end

	if s_Root == nil then
		return { error = 'This asset isn\'t loaded in the current level.' }
	end

	s_Root = EbxEdits.Typed(s_Root)

	if s_Root:Is('ProjectileBlueprint') or s_Root:Is('ProjectileEntityData') then
		return self:_AmmoUses(s_Root)
	elseif s_Root:Is('VehicleBlueprint') then
		return self:_VehicleUses(s_Root)
	end

	local s_Uses = {}
	self:_WeaponUses(m_Guid(s_Root), s_Uses)

	return {
		uses = m_SortedUses(s_Uses),
		complete = false,
		coverage = 'Only loaded weapons are searched, not vehicles.',
	}
end

GameplayCatalog = GameplayCatalog()

return GameplayCatalog
