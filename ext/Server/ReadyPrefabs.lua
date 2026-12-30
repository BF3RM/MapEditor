-- Prefabs with the ready-made objects of a project, for a map of the game and for the modes of a new map (NewMapModes).
--
-- Rime reads the partitions of the game that they are made from (GamePartitions). So the functions here run in a coroutine.
local ReadyPrefabs = {}

local Id = require('__shared/Modules/AssetFactory').NameHash
local GamePartitions = require 'GamePartitions'
local ModeBorders = require 'ModeBorders'
local ModeEdits = require 'ModeEdits'
local ModePrefabs = require 'ModePrefabs'
local PrefabBuilder = require 'PrefabBuilder'
local ReadyAreas = require 'ReadyAreas'
local ReadyProps = require 'ReadyProps'
local ReadySpawns = require 'ReadySpawns'
local RushRules = require 'RushRules'
local Transforms = require 'Transforms'

local Float, Int, Output, Text = PrefabBuilder.Float, PrefabBuilder.Int, PrefabBuilder.Output, PrefabBuilder.Text
local TeamOf, Whole = ModePrefabs.TeamOf, ModeEdits.Whole

local VEHICLES = Id('Vehicles')

-- ---------------------------------------------------------------------------------------------
-- What belongs to a flag or base

---The enabled spawns of a flag or base, or without p_Parent those that have none.
function ReadyPrefabs.SpawnsOf(p_Map, p_Parent)
	local s_Spawns = {}

	for _, l_Object in ipairs(p_Map.build.ready) do
		if l_Object.type == 'spawn' and l_Object.parent == p_Parent and l_Object.v.enabled then
			table.insert(s_Spawns, l_Object)
		end
	end

	return s_Spawns
end

---A vehicle that both teams can take, with the values of the neutral vehicles in the levels of the game. The client crashes on a
---vehicle that a plain ReferenceObjectData made.
local function VehicleSpawn()
	local s_Still = Transforms.New(0, 0, 0, 0)

	return {
		['$type'] = 'VehicleSpawnReferenceObjectData', AirdropTransform = s_Still, AirDropCarrierTransform = s_Still,
		ControllableInput = s_Still, ControllableTransform = s_Still, Team = ModePrefabs.NEUTRAL, Enabled = true, AutoSpawn = true,
		InitialAutoSpawn = true, SpawnDelay = 30, MaxCountSimultaneously = 1, SpawnAreaRadius = 2.5, SpawnProtectionRadius = 20,
		SpawnProtectionFriendlyKilledTime = 30, SpawnProtectionCheckAllTeams = true, ClearBangersOnSpawn = true,
		TakeControlOnTransformChange = true, ReturnControlOnIdle = true, OnlySendEventForHumanPlayers = true, UseAsSpawnPoint = true,
		TimeUntilAbandoned = 10, TimeUntilAbandonedIsDestroyed = 10, BotBailOutDelay = 0.5, RespawnRange = 15, KeepAliveRadius = 20,
		AffectedByImpulse = true
	}
end

---A vehicle or gun.
local function Vehicle(p_Map, p_Object)
	local s_Values = p_Object.v
	local s_Vehicle = VehicleSpawn()
	s_Vehicle.Team = TeamOf(p_Object)
	s_Vehicle.LockedTeam = s_Vehicle.Team ~= ModePrefabs.NEUTRAL
	s_Vehicle.BlueprintTransform, s_Vehicle.Blueprint = p_Map:At(p_Object), p_Map:Asset(p_Object.asset)
	s_Vehicle.SpawnDelay, s_Vehicle.InitialSpawnDelay = s_Values.delay, s_Values.first

	if p_Object.type == 'vehicle' then
		s_Vehicle.MaxCount, s_Vehicle.MaxCountSimultaneously = Whole(s_Values.round), Whole(s_Values.same)
		s_Vehicle.TimeUntilAbandoned = s_Values.empty
		s_Vehicle.KeepAliveRadius, s_Vehicle.SpawnProtectionRadius = s_Values.near, s_Values.enemy
	end

	local s_Spawner = p_Map:Add(p_Object.id, s_Vehicle)
	p_Map:OutputOf(p_Object, 'entered', s_Spawner, 'OnPlayerEnter')
	p_Map:ActionOf(p_Object, 'spawn', s_Spawner, 'Spawn')
	p_Map:EnableActions(p_Object, s_Spawner)

	return s_Spawner
end

---Places the vehicles and guns of a flag or base.
---@return table[] { object, spawner } of each
function ReadyPrefabs.Vehicles(p_Map, p_Parent)
	local s_Vehicles = {}

	for _, l_Object in ipairs(p_Map.build.ready) do
		if l_Object.parent == p_Parent and (l_Object.type == 'vehicle' or l_Object.type == 'gun') then
			table.insert(s_Vehicles, { object = l_Object, spawner = Vehicle(p_Map, l_Object) })
		end
	end

	return s_Vehicles
end

---Places them and links them to the flag or base.
function ReadyPrefabs.LinkVehicles(p_Map, p_Parent, p_Owner)
	for _, l_Vehicle in ipairs(ReadyPrefabs.Vehicles(p_Map, p_Parent)) do
		p_Map:Link(p_Owner, VEHICLES, l_Vehicle.spawner)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Flags

---Gives a flag what the prefabs of the game take from outside.
function ReadyPrefabs.FlagSettings(p_Group, p_Flag, p_Letter, p_Value, p_Radius)
	p_Group:Set(p_Flag, Id('AreaValue'), Int(p_Value))
	p_Group:Set(p_Flag, Id('CaptureRadius'), Float(p_Radius))
	p_Group:Set(p_Flag, Id('LocationTextSid'), Text(p_Letter))

	for _, l_Team in ipairs({ 'us', 'ru' }) do
		p_Group:Set(p_Flag, ModePrefabs.FLAG_NAMES[l_Team], Text(('ID_H_%s_%s'):format(l_Team:upper(), p_Letter)))
		p_Group:Set(p_Flag, ModePrefabs.FLAG_VIEWS[p_Letter][l_Team], Transforms.Text(ReadySpawns.View(p_Group, l_Team)))
	end
end

---Some letter prefabs pass on when the flag is taken, but not when it is lost.
---@param p_Flag string the id of the flag in the copy of the letter prefab
local function PassLost(p_Letter, p_Flag)
	local s_Id, s_Interface = GamePartitions.Each(p_Letter, 'InterfaceDescriptorData')()

	for _, l_Event in ipairs(s_Interface.OutputEvents or {}) do
		if l_Event.Id == Id('OnLost') then
			return
		end
	end

	PrefabBuilder.Append(s_Interface, 'OutputEvents', { Id = Id('OnLost') })
	PrefabBuilder.Append(p_Letter.Instances[p_Letter.PrimaryInstanceGuid], 'EventConnections', PrefabBuilder.Event(
		Output(PrefabBuilder.Ref(p_Letter.PartitionGuid, p_Flag), 'OnLost'), PrefabBuilder.Ref(p_Letter.PartitionGuid, s_Id), Id('OnLost')))
end

---Places a flag of its own, with the settings that the prefabs of the game do not take from outside.
local function CustomFlag(p_Map, p_Object)
	local s_Values = p_Object.v

	-- The letter prefab refers to one common pole. Changing the pole itself would change the flags of the game.
	local s_Original = p_Map:Open(ModePrefabs.COMPONENTS .. 'capturepointprefabflagpole')
	local s_Copy = p_Map:Copy('pole', 'flag_pole', s_Original)
	local s_Protection = ReadySpawns.ProtectionFor(p_Map, p_Object)

	if s_Protection ~= nil then
		ReadySpawns.ProtectSpawns(s_Copy, s_Protection)
	end

	local _, s_Capture = GamePartitions.Each(s_Copy, 'CapturePointEntityData')()
	s_Capture.TimeToGetControl, s_Capture.TimeToLoseControl = Whole(s_Values.take), Whole(s_Values.lose)
	s_Capture.MinNrToTakeControl, s_Capture.MaxCaptureMultiplier = Whole(s_Values.need), Whole(s_Values.count)
	s_Capture.AddedMultiplierPerPlayer = s_Values.extra / 100
	s_Capture.DisableIfEnemyInside = not s_Values.empty
	s_Capture.HideRadius = s_Values.icon

	-- From the pole outwards, a copy of each prefab that refers to the copy before it.
	for _, l_Name in ipairs({ 'logic', 'letter' }) do
		local s_Outer = p_Map:Open(l_Name == 'logic' and ModePrefabs.COMPONENTS .. 'capturepointprefab_generic_xp' or
			ModePrefabs.LetterPrefab(s_Values.letter))
		local s_OuterCopy = p_Map:Copy(l_Name, 'flag_' .. l_Name, s_Outer)
		local s_Flag = ReadySpawns.UseCopy(s_OuterCopy, s_Original, s_Copy)

		if l_Name == 'letter' then
			PassLost(s_OuterCopy, s_Flag)
			ReadySpawns.SetFlagAngles(p_Map, s_OuterCopy)
		end

		s_Original, s_Copy = s_Outer, s_OuterCopy
	end

	return p_Map:Reference('flag', s_Copy, p_Map:At(p_Map.origin))
end

local function Flag(p_Map, p_Object)
	p_Map:Group(p_Object.id, p_Object, function(p_Group)
		local s_Values = p_Object.v
		local s_Flag = CustomFlag(p_Group, p_Object)
		ReadyPrefabs.FlagSettings(p_Group, s_Flag, s_Values.letter, s_Values.value * ModePrefabs.FlagValue(p_Map.build.flags), s_Values.radius)
		ReadyPrefabs.LinkVehicles(p_Group, p_Object.id, s_Flag)
		p_Group:OutputOf(p_Object, 'taken', s_Flag, 'OnCaptured')
		p_Group:OutputOf(p_Object, 'lost', s_Flag, 'OnLost')

		if p_Map:HasInput(p_Object) then
			local s_Enabled = p_Group:Add('enabled', { ['$type'] = 'SyncedBoolEntityData', In = true })
			p_Group:ActionOf(p_Object, 'on', s_Enabled, 'SetTrue')
			p_Group:ActionOf(p_Object, 'off', s_Enabled, 'SetFalse')
			p_Group:Feed(s_Enabled, Id('Out'), s_Flag, Id('Enabled'))
		end

		p_Group:Set(s_Flag, Id('InitialOwnerTeam'), Int(ModePrefabs.TEAM_NUMBERS[TeamOf(p_Object)]))
		local s_Corners = ReadyAreas.Corners(p_Group, p_Object)

		if s_Corners ~= nil then
			p_Group:Link(s_Flag, Id('Geometry'), p_Group:Shape('area', ModeBorders.Corners(s_Corners)))
		end

		for _, l_Spawn in ipairs(ReadyPrefabs.SpawnsOf(p_Map, p_Object.id)) do
			local s_Links = {}

			for _, l_Team in ipairs({ 'us', 'ru' }) do
				if l_Spawn.v.team == l_Team or TeamOf(l_Spawn) == ModePrefabs.NEUTRAL then
					table.insert(s_Links, { s_Flag, ModePrefabs.FLAG_SPAWNS[l_Team] })
				end
			end

			p_Group:Spawns(l_Spawn.id, { l_Spawn }, s_Links, TeamOf(l_Spawn))
		end
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Bases

---Places a base.
---@param p_Team string 'us' or 'ru'
---@param p_Object table|nil the ready-made base, nil for one that a new map starts with
function ReadyPrefabs.Base(p_Map, p_Name, p_Team, p_At, p_Spawns, p_Object)
	p_Map:Group(p_Name, p_At, function(p_Group)
		local s_Base = ReadySpawns.Prefab(p_Group, 'base', ('%scapturepointprefab_hq_%s_xp'):format(ModePrefabs.COMPONENTS, p_Team), p_Team,
			{ set = p_Object })
		p_Group:Set(s_Base, ModePrefabs.BASE_VIEW, Transforms.Text(ReadySpawns.View(p_Group, p_Team)))

		if p_Object ~= nil then
			-- The camera name also goes to the letter box. Bases use the game's headquarters prefix.
			p_Group:Set(s_Base, ModePrefabs.BASE_CAMERA, Text(('_ID_H_%s_HQ_%s'):format(p_Team:upper(), p_Name)))

			if (p_Object.name or '') ~= '' and p_Object.name ~= p_Team:upper() .. ' base' then
				p_Group:Set(s_Base, ModePrefabs.BASE_TEXT, Text(p_Object.name))
			end
		end

		ReadyPrefabs.LinkVehicles(p_Group, p_Name, s_Base)
		p_Group:Spawns('spawn', p_Spawns, { { s_Base, ModePrefabs.BASE_SPAWNS } }, ModePrefabs.TEAMS[p_Team])
	end)
end

---The part of a shape on the side of a line that x and z point to.
---@param p_Edge number how far the line is from the middle of the map in that direction
local function Clip(p_Shape, p_X, p_Z, p_Edge)
	local s_Points = {}

	for l_Index, l_A in ipairs(p_Shape) do
		local s_B = p_Shape[l_Index % #p_Shape + 1]
		local s_From = l_A[1] * p_X + l_A[2] * p_Z - p_Edge
		local s_To = s_B[1] * p_X + s_B[2] * p_Z - p_Edge

		if s_From >= 0 then
			table.insert(s_Points, l_A)
		end

		if s_From * s_To < 0 then
			local s_Fraction = s_From / (s_From - s_To)
			table.insert(s_Points, { l_A[1] + (s_B[1] - l_A[1]) * s_Fraction, l_A[2] + (s_B[2] - l_A[2]) * s_Fraction })
		end
	end

	return s_Points
end

---The field that tells whether the stage of a base is played. Its gate and its protection use the same one.
local function StageField(p_Map, p_Base)
	local s_Field = Id(p_Base.id .. ' active')

	for _, l_Field in ipairs(p_Map.interface.Fields or {}) do
		if l_Field.Id == s_Field then
			return s_Field
		end
	end

	p_Map:AddField(s_Field, 'Boolean False')

	return s_Field
end

---Keeps the enemy out of a base with a combat area of its own, which has a hole around the base.
---@param p_Corners number[][] the enemy's combat area
---@param p_Logic table|nil the prefab of Rush that knows the stage. Without it a field of the interface has to tell it.
function ReadyPrefabs.Protect(p_Map, p_Base, p_Corners, p_Logic)
	local s_Name, s_IsRush = p_Base.id .. ' protection', p_Map.build.isRush
	local s_Area = p_Map:Add(s_Name, {
		['$type'] = 'CombatAreaTriggerEntityData', Transform = p_Map:At(p_Base), Team = ModePrefabs.TEAMS[p_Base.v.team == 'us' and 'ru' or 'us'],
		IsTeamSpecific = true, Enabled = not s_IsRush, TimeToReturn = Whole(p_Base.v.time), SpawnHeight = 50, MaxRandomSpawnHeight = 100,
		IsAiAllowedOutside = true
	})

	-- Geometry links are a union. Each edge of the base keeps the part outside it, then passes the rest on.
	local s_Inside, s_Sides = p_Corners, 16

	for i = 0, s_Sides - 1 do
		if #s_Inside < 3 then
			break
		end

		local s_Turn = i * 2 * math.pi / s_Sides
		local s_Sin, s_Cos = math.sin(s_Turn), math.cos(s_Turn)
		local s_Edge = p_Base.x * s_Cos + p_Base.z * s_Sin + p_Base.v.radius
		local s_Outside = Clip(s_Inside, s_Cos, s_Sin, s_Edge)

		if #s_Outside >= 3 then
			p_Map:Link(s_Area, Id('Geometry'), p_Map:Shape(s_Name .. ' ' .. i, s_Outside))
		end

		s_Inside = Clip(s_Inside, -s_Cos, -s_Sin, -s_Edge)
	end

	if not s_IsRush then
		return
	end

	local s_Active = p_Map:Add(s_Name .. ' active', { ['$type'] = 'BoolToEventEntityData', Realm = 'Realm_Server', InitalEvent = true })
	p_Map:Feed(p_Logic or p_Map:Self(), p_Logic and RushRules.ActiveField(p_Base) or StageField(p_Map, p_Base), s_Active, Id('Value'))
	p_Map:Connect(Output(s_Active, 'OnTrue'), s_Area, Id('Enable'), PrefabBuilder.TO_NETWORKED)
	p_Map:Connect(Output(s_Active, 'OnFalse'), s_Area, Id('Disable'), PrefabBuilder.TO_NETWORKED)
end

-- ---------------------------------------------------------------------------------------------
-- Bases in the Rush of a map of the game

---Gives the spawns of a base an input link, and each vehicle and gun one. The level's own spawner of the stage uses them
---through these.
local function RushBase(p_Map, p_Base)
	p_Map:UseInterface()
	p_Map:AddPort('InputLinks', Id(p_Base.id))
	p_Map:Spawns(p_Base.id, ReadyPrefabs.SpawnsOf(p_Map, p_Base.id), { { p_Map:Self(), Id(p_Base.id) } }, TeamOf(p_Base))

	for _, l_Vehicle in ipairs(ReadyPrefabs.Vehicles(p_Map, p_Base.id)) do
		p_Map:AddPort('InputLinks', Id(l_Vehicle.object.id))
		p_Map:Link(p_Map:Self(), Id(l_Vehicle.object.id), l_Vehicle.spawner)
	end
end

local function StageArea(p_Map, p_Base)
	local s_Area = p_Base.rush.area
	local s_Picture = ModePrefabs.AREAS[s_Area.field].picture
	p_Map:AddPort('InputLinks', s_Area.field)
	p_Map:AddPort('InputLinks', s_Picture)
	p_Map:Link(p_Map:Self(), s_Area.field, p_Map:Shape(p_Base.id .. ' area', s_Area.corners))
	p_Map:Link(p_Map:Self(), s_Picture, p_Map:Add(p_Base.id .. ' picture', {
		['$type'] = 'UICombatAreaEntityData', Asset = PrefabBuilder.Ref(s_Area.picture.partition, s_Area.picture.instance)
	}))
end

---@param p_Name string the name that its camera has too
local function StageSpawner(p_Map, p_Base, p_Name, p_Active)
	local s_Places = ReadyPrefabs.SpawnsOf(p_Map, p_Base.id)

	if #s_Places == 0 then
		error({ problem = ('Add spawns to %s.'):format(p_Base.name or 'the base') }, 0)
	end

	local s_Spawn = {
		['$type'] = 'CharacterSpawnReferenceObjectData', Team = TeamOf(p_Base), LockedTeam = true, BlueprintTransform = p_Map:At(p_Base),
		LocationNameSid = p_Name, LocationTextSid = p_Base.v.team == 'us' and 'Attacker deployment' or 'Defender Deployment',
		ClearBangersOnSpawn = true, OnlySendEventForHumanPlayers = true, TryToSpawnOutOfSight = true, AffectMinimapPosition = true
	}
	local s_Protection = ReadySpawns.ProtectionFor(p_Map, p_Base)

	if s_Protection ~= nil then
		ReadySpawns.ProtectSpawn(s_Spawn, s_Protection)
	end

	local s_Spawner = p_Map:Add(p_Base.id .. ' spawn', s_Spawn)
	p_Map:Feed(p_Active, Id('Out'), s_Spawner, Id('Enabled'))
	p_Map:Spawns(p_Base.id, s_Places, { { s_Spawner, ModePrefabs.BASE_SPAWNS } }, TeamOf(p_Base))
	ReadyPrefabs.LinkVehicles(p_Map, p_Base.id, s_Spawner)
end

local function StageView(p_Map, p_Base, p_Name, p_Active)
	local s_View = { ['$type'] = 'CameraEntityData', NameId = p_Name, Transform = ReadySpawns.View(p_Map, p_Base.v.team, p_Base), Priority = 2 }
	ReadySpawns.SetAngle(p_Map, s_View, p_Base.v.team)

	local s_Camera = p_Map:Add(p_Base.id .. ' view', s_View)
	p_Map:Feed(p_Active, Id('Out'), s_Camera, Id('Enabled'))
	p_Map:AddPort('OutputEvents', Id(p_Base.id .. ' view'))
	p_Map:Connect(Output(s_Camera, 'OnTakeControl'), p_Map:Self(), Id(p_Base.id .. ' view'), PrefabBuilder.TO_CLIENT)
end

---The icon that shows one team where the attackers spawn.
local function DeploymentIcon(p_Map, p_Base, p_Viewer, p_Icon)
	local s_At = p_Map:At(p_Base)
	s_At.trans.y = s_At.trans.y + ModePrefabs.ICON_HEIGHT

	return p_Map:Add(p_Base.id .. ' icon ' .. p_Viewer, {
		['$type'] = 'MapMarkerEntityData', Transform = s_At, Sid = 'ID_H_OBJ_UI_RUSH_ATTACKER_DEPLOYMENT', HudIcon = p_Icon, IsVisible = true,
		VisibleForTeam = ModePrefabs.TEAMS[p_Viewer], OwnerTeam = ModePrefabs.TEAMS.us, HideRadius = 50, IsFocusPoint = true, FocusPointRadius = 80
	})
end

---Gives a stage that the level does not have the area, the spawner and the view of one team.
local function AddedRushBase(p_Map, p_Base)
	p_Map:UseInterface()
	StageArea(p_Map, p_Base)

	local s_Active = p_Map:Add(p_Base.id .. ' gate', { ['$type'] = 'SyncedBoolEntityData' })
	p_Map:Feed(p_Map:Self(), StageField(p_Map, p_Base), s_Active, Id('In'))

	local s_Name = p_Base.v.team == 'us' and 'AttackerSpawn' or 'DefenderSpawn'
	StageSpawner(p_Map, p_Base, s_Name, s_Active)
	StageView(p_Map, p_Base, s_Name, s_Active)

	if p_Base.rush.needsIcon then
		p_Map:Feed(s_Active, Id('Out'), DeploymentIcon(p_Map, p_Base, 'us', 'UIHudIcon_FriendlyBase'), Id('Enabled'))
		p_Map:Feed(s_Active, Id('Out'), DeploymentIcon(p_Map, p_Base, 'ru', 'UIHudIcon_EnemyBase'), Id('Enabled'))
	end
end

-- ---------------------------------------------------------------------------------------------
-- Small objects

local function Spawn(p_Map, p_Object)
	p_Map:Add(p_Object.id, {
		['$type'] = 'AlternateSpawnEntityData', Transform = p_Map:At(p_Object), Enabled = p_Object.v.enabled, Priority = 1, Team = TeamOf(p_Object)
	})
end

local function Ladder(p_Map, p_Object)
	p_Map:Prefab(p_Object.id, p_Object.asset, p_Object)
end

local function Sound(p_Map, p_Object)
	local s_Sound = p_Map:Add(p_Object.id, {
		['$type'] = 'SoundEntityData', Transform = p_Map:At(p_Object), PlayOnCreation = p_Object.v.auto, Sound = p_Map:Asset(p_Object.asset)
	})

	if p_Map:HasInput(p_Object) then
		p_Map:Sync(p_Object, p_Object.v.auto, { 'start', 'stop' }, s_Sound, { 'Start', 'Stop' })
	end
end

local function Fire(p_Map, p_Object)
	local s_Values = p_Object.v
	local s_Effect = p_Map:Add(p_Object.id, {
		['$type'] = 'EffectReferenceObjectData', BlueprintTransform = p_Map:At(p_Object), AutoStart = s_Values.auto,
		Blueprint = p_Map:Asset(p_Object.asset)
	})
	local s_State = p_Map:HasInput(p_Object) and p_Map:Sync(p_Object, s_Values.auto, { 'start', 'stop' }, s_Effect, { 'Start', 'Stop' })

	-- Smoke and sand do not burn.
	if not s_Values.hurts or s_Values.effect ~= 'fire' and s_Values.effect ~= 'area' then
		return
	end

	local s_Damage = p_Map:Add(p_Object.id .. ' damage', {
		['$type'] = 'DamageAreaTriggerEntityData', Transform = p_Map:At(p_Object), Enabled = s_Values.auto, DamageCharacters = true,
		DamagePerSecond = 20, DamageTime = 2
	})
	p_Map:Link(s_Damage, Id('Geometry'), p_Map:Add(p_Object.id .. ' box', {
		['$type'] = 'OBBData', Transform = p_Map:At(p_Object), HalfExtents = { x = 2, y = 2, z = 2 }
	}))
	ReadyAreas.StartDamage(p_Map, p_Object, s_Damage, 2, s_Values.auto)

	if s_State then
		p_Map:Connect(Output(s_State, 'OnTrue'), s_Damage, Id('Enable'))
		p_Map:Connect(Output(s_State, 'OnFalse'), s_Damage, Id('Disable'))
	end
end

local function Lamp(p_Map, p_Object)
	local s_Values = p_Object.v
	local s_Color = s_Values.color
	local s_Light = {
		['$type'] = 'PointLightEntityData', Transform = p_Map:At(p_Object), Color = { x = s_Color[1], y = s_Color[2], z = s_Color[3] },
		Intensity = s_Values.bright, Radius = s_Values.radius, Visible = s_Values.enabled, SpecularEnable = true
	}

	if s_Values.kind == 'spot' then
		s_Light['$type'] = 'SpotLightEntityData'
		s_Light.ConeInnerAngle, s_Light.ConeOuterAngle, s_Light.FrustumFov = s_Values.angle / 2, s_Values.angle, s_Values.angle
		s_Light.FrustumAspect, s_Light.CastShadowsEnable = 1, s_Values.shadow
	end

	local s_Lamp = p_Map:Add(p_Object.id, s_Light)

	if p_Map:HasInput(p_Object) then
		p_Map:Sync(p_Object, s_Values.enabled, { 'on', 'off' }, s_Lamp, { 'Enable', 'Disable' })
	end
end

-- ---------------------------------------------------------------------------------------------
-- All objects

local PLACE = {
	flag = Flag, spawn = Spawn, vehicle = Vehicle, gun = Vehicle, ladder = Ladder, sound = Sound, fire = Fire, lamp = Lamp,
	trigger = ReadyAreas.Trigger, damage = ReadyAreas.Damage, switch = ReadyAreas.Switch, door = ReadyAreas.Door, zone = ReadyAreas.Zone,
	fog = ReadyAreas.Fog, camera = ReadyProps.Camera, target = ReadyProps.Target, explosive = ReadyProps.Explosive, pickup = ReadyProps.Pickup
}

---Places the ready-made objects of the build.
function ReadyPrefabs.Place(p_Map)
	local s_Build = p_Map.build

	for _, l_Object in ipairs(s_Build.ready) do
		if l_Object.type == 'base' then
			-- The stages of Rush and the flags of Capture the Flag use the spawns and vehicles of the bases themselves.
			if not s_Build.isRush and not s_Build.isCaptureTheFlag then
				ReadyPrefabs.Base(p_Map, l_Object.id, l_Object.v.team, l_Object, ReadyPrefabs.SpawnsOf(p_Map, l_Object.id), l_Object)
			end
		-- A flag or base brings what belongs to it, and the logic of Deathmatch has links to all spawns.
		elseif PLACE[l_Object.type] ~= nil and l_Object.parent == nil and not (l_Object.type == 'spawn' and s_Build.hasSpawnLinks) then
			PLACE[l_Object.type](p_Map, l_Object)
		end
	end
end

---Asks for the assets of the objects in one request.
function ReadyPrefabs.Load(p_Game, p_Objects)
	local s_Names = {}

	for _, l_Object in ipairs(p_Objects) do
		table.insert(s_Names, l_Object.asset)
	end

	p_Game:Load(s_Names)
end

---How many of the objects are flags.
function ReadyPrefabs.FlagsOf(p_Objects)
	local s_Count = 0

	for _, l_Object in ipairs(p_Objects) do
		s_Count = s_Count + (l_Object.type == 'flag' and 1 or 0)
	end

	return s_Count
end

---One prefab with all objects, for a map of the game.
---@param p_Game GamePartitions
---@param p_Name string the name of the bundle for it. Those of the partitions begin with it.
---@param p_Objects table[] as ModeRules.OfLevel left them
---@return table[] partitions the last one is the prefab. It places all others.
function ReadyPrefabs.OfLevel(p_Game, p_Name, p_Objects)
	ReadyPrefabs.Load(p_Game, p_Objects)
	local s_Build = {
		game = p_Game, seed = p_Name .. '/ready', name = p_Name, ready = p_Objects, partitions = {}, flags = ReadyPrefabs.FlagsOf(p_Objects)
	}
	local s_StockFlags = 0

	for _, l_Object in ipairs(p_Objects) do
		s_StockFlags = math.max(s_StockFlags, l_Object.stockFlags or 0)
		s_Build.isRush = s_Build.isRush or l_Object.rush ~= nil
	end

	s_Build.flags = s_Build.flags + s_StockFlags

	PrefabBuilder.SubWorld(s_Build, 0):Group('ready', PrefabBuilder.MIDDLE, function(p_Group)
		ReadyPrefabs.Place(p_Group)

		for _, l_Object in ipairs(p_Objects) do
			if l_Object.type == 'station' then
				p_Group:UseInterface()
				p_Group:StationOutputs(l_Object)
			elseif l_Object.type == 'base' then
				if l_Object.rush ~= nil and l_Object.rush.spawner ~= nil then
					ReadySpawns.ProtectedRushSpawner(p_Group, l_Object)
				end

				if l_Object.rush ~= nil and l_Object.rush.area ~= nil then
					AddedRushBase(p_Group, l_Object)
				elseif l_Object.rush ~= nil then
					RushBase(p_Group, l_Object)
				end

				if l_Object.opponentArea ~= nil then
					ReadyPrefabs.Protect(p_Group, l_Object, l_Object.opponentArea)
				end
			end
		end

		p_Group:Connections()
	end)

	return s_Build.partitions
end

return ReadyPrefabs
