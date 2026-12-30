-- What ready-made objects change in the game's own data: borders, score rules, deployment cameras, stations, and the flags and
-- bases of a map of the game. The changes are EbxEdits records by game mode, which go into the mod with the build.
--
-- Rime reads the partitions of the map and of the game's prefabs (GamePartitions). So the functions here run in a coroutine.
local ModeRules = {}

local Id = require('__shared/Modules/AssetFactory').NameHash
local DeploymentRules = require 'DeploymentRules'
local GamePartitions = require 'GamePartitions'
local ModeBorders = require 'ModeBorders'
local ModeEdits = require 'ModeEdits'
local ModePrefabs = require 'ModePrefabs'
local NewMapModes = require 'NewMapModes'
local RushRules = require 'RushRules'

local Each, Root, Whole = GamePartitions.Each, GamePartitions.Root, ModeEdits.Whole

local FLAG_VALUE = Id('AreaValue')

local function Has(p_List, p_Value)
	for _, l_Value in ipairs(p_List) do
		if l_Value == p_Value then
			return true
		end
	end

	return false
end

---The objects of a game mode.
function ModeRules.OfMode(p_Objects, p_Mode)
	local s_Objects = {}

	for _, l_Object in ipairs(p_Objects) do
		if Has(l_Object.modes, p_Mode) then
			table.insert(s_Objects, l_Object)
		end
	end

	return s_Objects
end

---The objects of a type in a game mode.
function ModeRules.Select(p_Objects, p_Type, p_Mode)
	local s_Objects = {}

	for _, l_Object in ipairs(ModeRules.OfMode(p_Objects, p_Mode)) do
		if l_Object.type == p_Type then
			table.insert(s_Objects, l_Object)
		end
	end

	return s_Objects
end

local Select = ModeRules.Select

-- ---------------------------------------------------------------------------------------------
-- Borders

---A level has one flight height, so the lowest of its borders counts. 0 keeps the one of the level.
---@param p_Level table the level's data: { partition, instance }
local function SetHeight(p_Edits, p_Level, p_Borders)
	local s_Lowest = nil

	for _, l_Border in ipairs(p_Borders) do
		if l_Border.v.height > 0 then
			s_Lowest = math.min(s_Lowest or math.huge, l_Border.v.height)
		end
	end

	if s_Lowest ~= nil then
		p_Edits:Set(p_Level, { 'maxVehicleHeight' }, s_Lowest)
	end
end

---Sets the time to return in the combat areas of one prefab.
local function SetReturnTime(p_Edits, p_Border, p_Partition)
	for l_Id, l_Area in Each(p_Partition, 'CombatAreaTriggerEntityData') do
		if p_Border.v.team == 'any' or not l_Area.IsTeamSpecific or l_Area.Team == (p_Border.v.team == 'us' and 'Team1' or 'Team2') then
			p_Edits:Set(ModeEdits.RefIn(p_Partition, l_Id), { 'timeToReturn' }, Whole(p_Border.v.time))
		end
	end
end

---Sets it in the logic of a mode and in the prefabs that it refers to. All areas of a mode can have one logic, so p_Borders
---remembers the prefabs that are done.
local function SetReturnTimes(p_Partitions, p_Edits, p_Borders, p_Border, p_Logic)
	local s_Key = p_Border.id .. ' ' .. p_Logic.PartitionGuid

	if p_Borders.hasTime[s_Key] then
		return
	end

	p_Borders.hasTime[s_Key] = true
	SetReturnTime(p_Edits, p_Border, p_Logic)
	local s_Blueprints = GamePartitions.Blueprints(p_Logic)
	p_Partitions:Load(s_Blueprints)

	for _, l_Blueprint in ipairs(s_Blueprints) do
		local s_Partition = p_Partitions:Open(l_Blueprint)

		if Each(s_Partition, 'CombatAreaTriggerEntityData')() ~= nil then
			SetReturnTimes(p_Partitions, p_Edits, p_Borders, p_Border, s_Partition)
		end
	end
end

---The areas of a sub-world: { area, border, source, target, pictures }. border is nil for an area that keeps its corners. source,
---target and pictures are references to the logic of the mode, the shape of the area and what shows the area on the minimap.
local function AreasOf(p_World, p_Borders)
	local s_Links = p_World.root.LinkConnections
	local s_Areas = {}

	for _, l_Link in ipairs(s_Links) do
		local s_Area = ModePrefabs.AREAS[l_Link.SourceFieldId]

		if s_Area ~= nil and type(l_Link.Target) == 'table' then
			local s_Pictures = {}

			for _, l_End in ipairs(s_Links) do
				if l_End.SourceFieldId == s_Area.picture and type(l_End.Target) == 'table' and
					GamePartitions.IdOf(l_End.Source) == GamePartitions.IdOf(l_Link.Source) then
					table.insert(s_Pictures, l_End.Target)
				end
			end

			table.insert(s_Areas, {
				area = s_Area, border = p_Borders:For(s_Area), source = l_Link.Source, target = l_Link.Target, pictures = s_Pictures
			})
		end
	end

	return s_Areas
end

---Loads the shapes of the areas, and what a border changes with them.
local function LoadAreas(p_Partitions, p_Areas)
	local s_Wanted = {}

	for _, l_Area in ipairs(p_Areas) do
		table.insert(s_Wanted, l_Area.target)

		if l_Area.border ~= nil then
			table.move(l_Area.pictures, 1, #l_Area.pictures, #s_Wanted + 1, s_Wanted)

			if type(l_Area.source) == 'table' then
				table.insert(s_Wanted, l_Area.source)
			end
		end
	end

	p_Partitions:Load(s_Wanted)
end

---Gives an area the corners and the time of its border.
local function SetArea(p_Partitions, p_Edits, p_Borders, p_Area, p_Shape)
	local s_Corners = ModeBorders.Corners(p_Area.border.points)
	local s_Points = {}

	for l_Index, l_Corner in ipairs(s_Corners) do
		s_Points[l_Index] = { x = l_Corner[1], y = p_Shape.Points[1].y, z = l_Corner[2] }
	end

	p_Edits:Set(ModeEdits.Ref(p_Area.target), { 'points' }, s_Points)

	for _, l_Picture in ipairs(p_Area.pictures) do
		if GamePartitions.Is(p_Partitions:Find(l_Picture), 'UICombatAreaEntityData') then
			p_Edits:Set(ModeEdits.Ref(l_Picture), { 'asset' }, p_Borders:Picture(s_Corners))
		end
	end

	local s_Logic = p_Partitions:Find(p_Area.source)

	if GamePartitions.Is(s_Logic, GamePartitions.OBJECTS) and type(s_Logic.Blueprint) == 'table' then
		SetReturnTimes(p_Partitions, p_Edits, p_Borders, p_Area.border, p_Partitions:Open(s_Logic.Blueprint))
	end
end

---Gives the combat areas of a sub-world the corners of the borders, and the bases what they need to know of them.
local function SetAreas(p_Partitions, p_Edits, p_World, p_Borders, p_Bases)
	local s_Areas = AreasOf(p_World, p_Borders)
	LoadAreas(p_Partitions, s_Areas)

	for _, l_Area in ipairs(s_Areas) do
		local s_Shape = p_Partitions:Find(l_Area.target)

		if GamePartitions.Is(s_Shape, GamePartitions.SHAPES) then
			if l_Area.border ~= nil then
				SetArea(p_Partitions, p_Edits, p_Borders, l_Area, s_Shape)
			end

			for _, l_Base in ipairs(p_Bases) do
				if l_Base.v.enemies and l_Base.v.team ~= l_Area.area.team and
					(l_Area.area.stage == nil or RushRules.StageOf(l_Base) == l_Area.area.stage) then
					l_Base.opponentArea = ModeBorders.Corners(l_Area.border and l_Area.border.points or s_Shape.Points)
				end
			end
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Score

local function SetKills(p_Partitions, p_Edits, p_Mode, p_Score)
	if not ModePrefabs.IsDeathmatch(p_Mode) then
		return
	end

	local s_IsSquad = ModePrefabs.IsSquad(p_Mode)
	local s_Setup = s_IsSquad and 'full_squaddeathmatch_novehicles' or 'full_teamdeathmatch'
	local s_Partition = p_Partitions:Open(ModePrefabs.SETUPS .. s_Setup)

	for l_Id, _ in Each(s_Partition, 'KillCounterEntityData') do
		p_Edits:Set(ModeEdits.RefIn(s_Partition, l_Id), { 'maxKillCount' }, Whole(s_IsSquad and p_Score.v.kills2 or p_Score.v.kills))
	end
end

---Sets the tickets in a sub-world of the mode.
local function SetTickets(p_Partitions, p_Edits, p_Mode, p_Score, p_World)
	if p_Mode:lower():find('conquest', 1, true) then
		p_Edits:SetValue(p_World, ModePrefabs.TICKETS_US, 'Int32 ' .. Whole(p_Score.v.us))
		p_Edits:SetValue(p_World, ModePrefabs.TICKETS_RU, 'Int32 ' .. Whole(p_Score.v.ru))
	elseif ModePrefabs.IsRush(p_Mode) then
		local s_Lives = Whole(ModePrefabs.IsSquad(p_Mode) and p_Score.v.lives2 or p_Score.v.lives)

		if p_Edits:SetValue(p_World, ModePrefabs.TICKETS_ATTACKERS, 'Int32 ' .. s_Lives) then
			return
		end

		-- Some maps of the game, such as Grand Bazaar, have a prefab for Rush without that field.
		local s_Rush = p_Partitions:Open('gameplay/gamemodes/rush')

		for l_Id, l_Counter in Each(s_Rush, 'LifeCounterEntityData') do
			if l_Counter.Attacker then
				p_Edits:Set(ModeEdits.RefIn(s_Rush, l_Id), { 'startingLifeCount' }, s_Lives)
			end
		end
	end
end

---Makes the map's own flags count as much as they do together with the ready-made ones.
local function CountFlags(p_Edits, p_World, p_Flags)
	local s_Count = 0

	for _, l_Wire in ipairs(p_World.root.PropertyConnections) do
		if l_Wire.TargetFieldId == FLAG_VALUE then
			s_Count = s_Count + 1
		end
	end

	if s_Count == 0 then
		return
	end

	for _, l_Flag in ipairs(p_Flags) do
		l_Flag.stockFlags = (l_Flag.stockFlags or 0) + s_Count
	end

	p_Edits:SetValue(p_World, FLAG_VALUE, 'Int32 ' .. ModePrefabs.FlagValue(s_Count + #p_Flags))
end

-- ---------------------------------------------------------------------------------------------
-- Spawn protection

local function ProtectSpawnsIn(p_Edits, p_Score, p_Partition)
	for l_Id, _ in Each(p_Partition, 'CharacterSpawnReferenceObjectData') do
		p_Edits:ProtectSpawn(ModeEdits.RefIn(p_Partition, l_Id), p_Score.v)
	end
end

---Sets the protection in these partitions and in the prefabs that they refer to.
---@param p_Seen table<string, boolean> the guids of those that have it
local function ProtectSpawns(p_Partitions, p_Edits, p_Score, p_Found, p_Seen)
	local s_Blueprints = {}

	for _, l_Partition in ipairs(p_Found) do
		if not p_Seen[l_Partition.PartitionGuid] and GamePartitions.Is(Root(l_Partition), GamePartitions.PREFABS) then
			p_Seen[l_Partition.PartitionGuid] = true
			ProtectSpawnsIn(p_Edits, p_Score, l_Partition)

			for _, l_Blueprint in ipairs(GamePartitions.Blueprints(l_Partition)) do
				table.insert(s_Blueprints, l_Blueprint)
			end
		end
	end

	if #s_Blueprints == 0 then
		return
	end

	p_Partitions:Load(s_Blueprints)
	local s_Next = {}

	for l_Index, l_Blueprint in ipairs(s_Blueprints) do
		s_Next[l_Index] = p_Partitions:Open(l_Blueprint)
	end

	ProtectSpawns(p_Partitions, p_Edits, p_Score, s_Next, p_Seen)
end

-- ---------------------------------------------------------------------------------------------
-- The modes

---The sub-worlds that a level loads only in some game modes, this one among them. A level can also name some that the game
---does not have on PC.
local function AddSubWorlds(p_Partitions, p_Partition, p_Mode, p_Worlds)
	local s_Names = {}

	for _, l_Reference in Each(p_Partition, 'SubWorldReferenceObjectData') do
		local s_Settings = l_Reference.IsWin32SubLevel and p_Partition.Instances[GamePartitions.IdOf(l_Reference.InclusionSettings)]

		for _, l_Setting in ipairs(s_Settings and s_Settings.Settings or {}) do
			local s_IsForMode = false

			for _, l_Option in ipairs(p_Partition.Instances[l_Setting.InstanceGuid].EnabledOptions) do
				s_IsForMode = s_IsForMode or l_Option:lower() == p_Mode:lower()
			end

			if s_IsForMode then
				table.insert(s_Names, l_Reference.BundleName)
				break
			end
		end
	end

	p_Partitions:Load(s_Names)

	for _, l_Name in ipairs(s_Names) do
		local s_World = p_Partitions:Open(l_Name)
		table.insert(p_Worlds, ModeEdits.World(s_World))
		AddSubWorlds(p_Partitions, s_World, p_Mode, p_Worlds)
	end
end

---Loads the world parts of the sub-worlds and their prefabs.
local function LoadPrefabs(p_Partitions, p_Worlds)
	local s_Layers, s_Blueprints = {}, {}

	for _, l_World in ipairs(p_Worlds) do
		for _, l_Reference in Each(l_World.partition, 'WorldPartReferenceObjectData') do
			table.insert(s_Layers, l_Reference.Blueprint)
		end
	end

	p_Partitions:Load(s_Layers)

	for _, l_Layer in ipairs(s_Layers) do
		for _, l_Blueprint in ipairs(GamePartitions.Blueprints(p_Partitions:Open(l_Layer))) do
			table.insert(s_Blueprints, l_Blueprint)
		end
	end

	p_Partitions:Load(s_Blueprints)
end

---The modes of the objects, each once.
local function ModesOf(p_Objects)
	local s_Modes = {}

	for _, l_Object in ipairs(p_Objects) do
		for _, l_Mode in ipairs(l_Object.modes) do
			if not Has(s_Modes, l_Mode) then
				table.insert(s_Modes, l_Mode)
			end
		end
	end

	return s_Modes
end

---The changes of one mode of a map of the game.
---@param p_Objects table[] the ready-made objects of the mode. Flags and bases get what ReadyPrefabs has to know of the map.
local function ChangeMode(p_Partitions, p_Edits, p_Mode, p_Level, p_Rules, p_Objects, p_Pictures)
	local s_Scores = Select(p_Rules, 'score', p_Mode)
	local s_Score = s_Scores[#s_Scores]
	local s_Cameras, s_Borders = Select(p_Rules, 'camera', p_Mode), Select(p_Rules, 'border', p_Mode)
	local s_Flags, s_Bases = Select(p_Objects, 'flag', p_Mode), Select(p_Objects, 'base', p_Mode)
	local s_IsRush, s_IsSquad = ModePrefabs.IsRush(p_Mode), ModePrefabs.IsSquad(p_Mode)
	local s_Stations = Select(p_Objects, 'station', p_Mode)

	if s_Score == nil and #s_Cameras + #s_Borders + #s_Flags + #s_Bases + #s_Stations == 0 then
		return
	end

	for _, l_Base in ipairs(s_IsRush and s_Bases or {}) do
		l_Base.rush = { hasSpawner = false, needsIcon = false }
	end

	SetHeight(p_Edits, ModeEdits.RefIn(p_Level, p_Level.PrimaryInstanceGuid), s_Borders)
	s_Borders = ModeBorders.New(s_Borders, p_Pictures)

	local s_Worlds = {}
	AddSubWorlds(p_Partitions, p_Level, p_Mode, s_Worlds)

	if #s_Cameras > 0 then
		LoadPrefabs(p_Partitions, s_Worlds)
		DeploymentRules.Apply(p_Partitions, p_Edits, p_Mode, s_Cameras, s_Worlds)
	end

	if s_Score ~= nil then
		SetKills(p_Partitions, p_Edits, p_Mode, s_Score)

		if s_Score.v.protect then
			local s_Partitions = {}

			for l_Index, l_World in ipairs(s_Worlds) do
				s_Partitions[l_Index] = l_World.partition
			end

			ProtectSpawns(p_Partitions, p_Edits, s_Score, s_Partitions, {})
		end
	end

	for _, l_World in ipairs(s_Worlds) do
		if s_Score ~= nil then
			SetTickets(p_Partitions, p_Edits, p_Mode, s_Score, l_World)
		end

		if #s_Stations > 0 then
			RushRules.Stage(p_Partitions, p_Edits, l_World, p_Objects, s_IsSquad, s_Borders)
		end

		if #s_Flags > 0 then
			CountFlags(p_Edits, l_World, s_Flags)
		end

		if #s_Borders.objects > 0 or #s_Bases > 0 then
			SetAreas(p_Partitions, p_Edits, l_World, s_Borders, s_Bases)
		end

		for _, l_Base in ipairs(s_IsRush and s_Bases or {}) do
			RushRules.LinkBase(p_Partitions, p_Edits, l_World, l_Base, p_Objects)
		end
	end
end

---The changes of a map of the game.
---@param p_Partitions GamePartitions
---@param p_Request table { level, mode, rules, objects, name, center, size }. level is the name of the map. rules has the borders,
---score rules and deployment cameras of all modes, objects the others of the open mode. name is for the pictures of the borders,
---center ({ x, z }) and size are those of the minimap.
---@return table<string, table[]> rules the records by mode in lower case, table[] borders the pictures that Rime has to make
function ModeRules.OfLevel(p_Partitions, p_Request)
	local s_Level = p_Partitions:Open(p_Request.level)
	local s_Pictures = ModeBorders.Pictures(p_Request.name, p_Request.name, p_Request.center, p_Request.size)
	local s_Modes = ModesOf(p_Request.rules)
	local s_Rules = {}

	if not Has(s_Modes, p_Request.mode) then
		table.insert(s_Modes, p_Request.mode)
	end

	for _, l_Mode in ipairs(s_Modes) do
		local s_Edits = ModeEdits.New()
		ChangeMode(p_Partitions, s_Edits, l_Mode, s_Level, p_Request.rules, l_Mode == p_Request.mode and p_Request.objects or {}, s_Pictures)

		if #s_Edits.records > 0 then
			s_Rules[l_Mode:lower()] = s_Edits.records
		end
	end

	return s_Rules, s_Pictures.requests
end

---The changes of a new map. Its modes share the prefabs of the game, and NewMapModes puts all other settings into the map itself.
---@param p_Level table the level's data: { partition, instance }
---@param p_Objects table[] all ready-made objects
---@return table<string, table[]> rules as those of OfLevel
function ModeRules.OfNewMap(p_Partitions, p_Level, p_Objects)
	local s_Rules = {}

	for _, l_Mode in ipairs(ModesOf(p_Objects)) do
		local s_Edits = ModeEdits.New()
		local s_Borders = Select(p_Objects, 'border', l_Mode)
		local s_Stations = RushRules.Stations(ModeRules.OfMode(p_Objects, l_Mode))
		SetHeight(s_Edits, p_Level, s_Borders)

		if #s_Stations > 0 then
			RushRules.StationSettings(s_Edits, p_Partitions:Open(ModePrefabs.SETUPS .. 'full_rush_level_v3'), s_Stations)
		end

		for _, l_Score in ipairs(Select(p_Objects, 'score', l_Mode)) do
			SetKills(p_Partitions, s_Edits, l_Mode, l_Score)

			-- The flags of the map use this prefab of the game. The ready-made ones have a copy.
			if l_Score.v.protect and l_Mode:find('^Conquest') then
				ProtectSpawnsIn(s_Edits, l_Score, p_Partitions:Open(ModePrefabs.COMPONENTS .. 'capturepointprefabflagpole'))
			end
		end

		for _, l_Border in ipairs(s_Borders) do
			SetReturnTime(s_Edits, l_Border, p_Partitions:Open(NewMapModes.AreaPrefab(l_Mode)))
		end

		if #s_Edits.records > 0 then
			s_Rules[l_Mode:lower()] = s_Edits.records
		end
	end

	return s_Rules
end

return ModeRules
