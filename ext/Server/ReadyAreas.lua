-- The prefabs of the ready-made objects that act on players in an area or near them, and of fog (PrefabBuilder).
local ReadyAreas = {}

local Id = require('__shared/Modules/AssetFactory').NameHash
local GamePartitions = require 'GamePartitions'
local ModePrefabs = require 'ModePrefabs'
local PrefabBuilder = require 'PrefabBuilder'
local Transforms = require 'Transforms'

local Append, Event, Output = PrefabBuilder.Append, PrefabBuilder.Event, PrefabBuilder.Output

local GEOMETRY = Id('Geometry')

-- AreaTriggerInclude by the setting of a trigger.
local INCLUDE = { all = 'ATAll', players = 'ATPlayers', bots = 'ATAI', foot = 'ATPlayersNotInVehicle' }

-- ---------------------------------------------------------------------------------------------
-- Shapes

---A box that stands on the place of its object.
local function Box(p_Map, p_Object)
	local s_Values = p_Object.v
	local s_Transform = p_Map:At(p_Object)
	s_Transform.trans.y = s_Transform.trans.y + s_Values.h / 2

	return p_Map:Add(p_Object.id .. ' box', {
		['$type'] = 'OBBData', Transform = s_Transform, HalfExtents = { x = s_Values.w / 2, y = s_Values.h / 2, z = s_Values.d / 2 }
	})
end

---The corners of an area in this prefab, or nil for another shape.
function ReadyAreas.Corners(p_Map, p_Object)
	if p_Object.v.shape ~= 'corners' or #(p_Object.points or {}) < 3 then
		return nil
	end

	local s_Corners = {}

	for l_Index, l_Point in ipairs(p_Object.points) do
		s_Corners[l_Index] = p_Map:At({ x = l_Point.x, y = p_Object.y, z = l_Point.z, rot = 0 }).trans
	end

	return s_Corners
end

local function Geometry(p_Map, p_Object)
	if p_Object.v.shape == 'circle' then
		return p_Map:Add(p_Object.id .. ' sphere', { ['$type'] = 'SphereData', Position = p_Map:At(p_Object).trans, Radius = p_Object.v.radius })
	end

	local s_Corners = ReadyAreas.Corners(p_Map, p_Object)

	if s_Corners == nil then
		return Box(p_Map, p_Object)
	end

	local s_Normals = {}

	for i = 1, #s_Corners do
		s_Normals[i] = { x = 0, y = 1, z = 0 }
	end

	return p_Map:Add(p_Object.id .. ' area', {
		['$type'] = 'VolumeVectorShapeData', Points = s_Corners, Normals = s_Normals, Height = p_Object.v.h, IsClosed = true
	})
end

-- ---------------------------------------------------------------------------------------------
-- Areas

function ReadyAreas.Trigger(p_Map, p_Object)
	local s_Values = p_Object.v
	local s_Area = p_Map:Add(p_Object.id, {
		['$type'] = 'GeometryTriggerEntityData', Transform = p_Map:At(p_Object), GeometryTransform = Transforms.New(0, 0, 0, 0),
		Enabled = s_Values.enabled, RunOnce = s_Values.often == 'once', TriggerOnLeaveOnDeath = true, ResetOnEnable = true,
		Include = INCLUDE[s_Values.who] or INCLUDE.players
	})
	p_Map:Link(s_Area, GEOMETRY, Geometry(p_Map, p_Object))
	local s_Team = ModePrefabs.TeamOf(p_Object)

	for l_Output, l_Event in pairs({ enter = 'OnEnter', leave = 'OnLeave' }) do
		if s_Team == ModePrefabs.NEUTRAL or not PrefabBuilder.HasOutput(p_Object, l_Output) then
			p_Map:OutputOf(p_Object, l_Output, s_Area, l_Event)
		else
			local s_Filter = p_Map:Add(p_Object.id .. ' ' .. l_Output, { ['$type'] = 'TeamFilterEntityData', Realm = 'Realm_Server', Team = s_Team })
			p_Map:Connect(Output(s_Area, l_Event), s_Filter, Id('In'))
			p_Map:OutputOf(p_Object, l_Output, s_Filter, 'OnTriggeredByMatchingTeam')
		end
	end

	p_Map:EnableActions(p_Object, s_Area)
end

---Starts the damage of an area some seconds after it is enabled. Enabling alone does not start it.
function ReadyAreas.StartDamage(p_Map, p_Object, p_Damage, p_After, p_IsEnabled)
	local s_Wait = p_Map:Add(p_Object.id .. ' damage delay', {
		['$type'] = 'DelayEntityData', Realm = 'Realm_Server', Delay = p_After, AutoStart = p_IsEnabled, RemoveDuplicateEvents = true
	})
	p_Map:Connect(Output(s_Wait, 'Out'), p_Damage, Id('DamageArea'))
	p_Map:Connect(Output(p_Damage, 'OnEnabled'), s_Wait, Id('Restart'))
end

function ReadyAreas.Damage(p_Map, p_Object)
	local s_Values = p_Object.v
	local s_Damage = p_Map:Add(p_Object.id, {
		['$type'] = 'DamageAreaTriggerEntityData', Transform = p_Map:At(p_Object), Enabled = s_Values.enabled, DamageCharacters = true,
		DamageVehicles = s_Values.vehicles, DamageTime = -1, DamagePerSecond = s_Values.kill and 100000 or s_Values.dps
	})
	p_Map:Link(s_Damage, GEOMETRY, Geometry(p_Map, p_Object))
	ReadyAreas.StartDamage(p_Map, p_Object, s_Damage, s_Values.after, s_Values.enabled)
	p_Map:EnableActions(p_Object, s_Damage)
end

function ReadyAreas.Switch(p_Map, p_Object)
	local s_Values = p_Object.v
	local s_Switch = p_Map:Add(p_Object.id, {
		['$type'] = 'GameInteractionEntityData', Transform = p_Map:At(p_Object), Enabled = s_Values.enabled, UseWithinRadius = s_Values.radius,
		UseWithinAngle = 360, InputAction = 'EIAInteract', TeamId = ModePrefabs.TeamOf(p_Object), HoldToInteractTime = s_Values.hold,
		DelayBetweenUses = 0.1, MaxUses = s_Values.often == 'once' and 1 or 0, InteractionSid = s_Values.label,
		InteractingSid = s_Values.label, TestIfOccluded = true
	})
	p_Map:OutputOf(p_Object, 'use', s_Switch, 'OnInteraction')
	p_Map:EnableActions(p_Object, s_Switch)
end

---The metro gates have no input. Their trigger starts the tracks that move them. This gives them the inputs of the wire door.
local function AddDoorInputs(p_Door, p_Interface)
	local s_Self = PrefabBuilder.Ref(p_Door.PartitionGuid, p_Interface)
	local s_Blueprint = GamePartitions.Root(p_Door)
	local s_Events = {}

	Append(p_Door.Instances[p_Interface], 'InputEvents', { Id = Id('Activate') })
	Append(p_Door.Instances[p_Interface], 'InputEvents', { Id = Id('Deactivate') })

	for _, l_Track in ipairs(s_Blueprint.EventConnections or {}) do
		table.insert(s_Events, l_Track)

		if l_Track.SourceEvent.Id == Id('OnEnter') then
			l_Track.Source, l_Track.SourceEvent, l_Track.TargetType = s_Self, { Id = Id('Activate') }, PrefabBuilder.TO_BOTH
			table.insert(s_Events, Event(Output(s_Self, 'Deactivate'), l_Track.Target, Id('PlayFirstFrame'), PrefabBuilder.TO_BOTH))
		end
	end

	s_Blueprint.EventConnections = s_Events
end

function ReadyAreas.Door(p_Map, p_Object)
	local s_Values = p_Object.v
	local s_IsWire = s_Values.door == 'wire'
	local s_Copy = p_Map:Copy(p_Object.id .. ' door', 'door_' .. p_Object.id, p_Map:Open(p_Object.asset))
	local s_Blueprint = GamePartitions.Root(s_Copy)
	s_Blueprint.InterfaceHasConnections, s_Blueprint.NeedNetworkId = true, true
	s_Blueprint.AlwaysCreateEntityBusClient, s_Blueprint.AlwaysCreateEntityBusServer = true, true

	for _, l_Trigger in GamePartitions.Each(s_Copy, 'GeometryTriggerEntityData') do
		l_Trigger.Enabled = false
	end

	if not s_IsWire then
		AddDoorInputs(s_Copy, (GamePartitions.Each(s_Copy, 'InterfaceDescriptorData')()))
	end

	-- The wire door extends from its hinge along Z. The arrow marks the way through its middle.
	local s_Frame = p_Map:At(p_Object)

	if s_IsWire then
		s_Frame = Transforms.ToWorld(Transforms.New(-0.65, 0, 0, 90), s_Frame)
	end

	local s_Door = p_Map:Reference(p_Object.id, s_Copy, s_Frame)
	local s_State = p_Map:Sync(p_Object, false, { 'open', 'close' }, s_Door, { 'Activate', 'Deactivate' }, PrefabBuilder.TO_BOTH)
	p_Map:OutputOf(p_Object, 'open', s_State, 'OnTrue')

	if s_Values.opens == 'near' then
		local s_Area = p_Map:Add(p_Object.id .. ' near', {
			['$type'] = 'GeometryTriggerEntityData', Transform = p_Map:At(p_Object), Enabled = true, Include = INCLUDE.players,
			Radius = s_Values.radius, TriggerOnLeaveOnDeath = true
		})
		p_Map:Connect(Output(s_Area, 'OnEnter'), s_State, Id('SetTrue'))
	end

	if s_Values.close > 0 then
		p_Map:Connect(p_Map:After(p_Object.id .. ' close', Output(s_State, 'OnTrue'), s_Values.close), s_State, Id('SetFalse'))
	end
end

function ReadyAreas.Zone(p_Map, p_Object)
	local s_Area = p_Map:Add(p_Object.id, {
		['$type'] = 'SoundAreaEntityData', Sound = p_Map:Asset(p_Object.asset), FadeWidth = p_Object.v.fade, ProximityMultiplier = 1,
		FadeCurve = 'FadeCurveType_SineAmplitude'
	})
	local s_Reverb = p_Map:Add(p_Object.id .. ' room', {
		['$type'] = 'IrReverbEntityData', ImpulseResponse = p_Map:Asset(ModePrefabs.ROOM), Gain = p_Object.v.gain
	})
	p_Map:Link(s_Area, GEOMETRY, Box(p_Map, p_Object))
	p_Map:Feed(s_Area, Id('Proximity'), s_Reverb, Id('Volume'))
end

-- ---------------------------------------------------------------------------------------------
-- Fog

local function Curve(p_X, p_Y, p_Z, p_W)
	return { x = p_X, y = p_Y, z = p_Z, w = p_W }
end

-- What the looks change of the fog below.
local LOOKS = {
	dust = {
		Curve = Curve(0, 0, 0.12, 0), FogColorCurve = Curve(0, -0.8, 1.7, 0), FogColor = { x = 0.75, y = 0.36, z = 0.09 }
	},
	smoke = {
		FogGradientEnable = false, FogColorCurve = Curve(0, -0.65, 1.6, 0), FogColor = { x = 0.028, y = 0.029, z = 0.030 }
	},
	dark = {
		FogGradientEnable = false, FogColorCurve = Curve(0, 0, 1, 0), FogColor = { x = 0.001, y = 0.002, z = 0.005 }
	}
}

---The fog of a zone, with the curves and colors of its look.
local function FogLook(p_Object)
	local s_Values = p_Object.v
	local s_Glow = s_Values.glowColor
	local s_Fog = {
		['$type'] = 'FogComponentData', IndexInBlueprint = 0, Transform = Transforms.New(0, 0, 0, 0), Realm = 'Realm_Client', Enable = true,
		FogDistanceMultiplier = 1, FogGradientEnable = true, Start = s_Values.from, End = s_Values.to,
		Curve = Curve(0.477, -1.269, 1.281, -0.021), FogColorEnable = true, FogColorStart = s_Values.from, FogColorEnd = s_Values.to,
		FogColorCurve = Curve(0.204, 0.044, 0.112, 0.006), FogColor = { x = 0.227, y = 0.422, z = 0.548 },
		TransparencyFadeEnd = 1000, TransparencyFadeClamp = 1, HeightFogEnable = true, HeightFogAltitude = p_Object.y,
		HeightFogDepth = s_Values.h, HeightFogVisibilityRange = s_Values.view, HeightFogStrength = s_Values.haze,
		ForwardLightScatteringStrength = s_Values.glow, ForwardLightScatteringColor = { x = s_Glow[1], y = s_Glow[2], z = s_Glow[3] },
		ForwardLightScatteringPhaseG = 0.8, ForwardLightScatteringPresence = 1, ForwardLightScatteringExtinction = 15,
		ForwardLightScatteringSmoothness = 1, ForwardLightScatteringMaxBlurLength = 0.25,
		ParticleFogEnable = s_Values.particles, IsEventConnectionTarget = PrefabBuilder.NOBODY,
		IsPropertyConnectionTarget = PrefabBuilder.NOBODY
	}

	for l_Field, l_Value in pairs(LOOKS[s_Values.look] or {}) do
		s_Fog[l_Field] = l_Value
	end

	return s_Fog
end

---Places a box that has its own fog. The fog gets thicker over the distance to the edge that the zone sets.
function ReadyAreas.Fog(p_Map, p_Object)
	local s_Name = p_Object.id
	local s_Partition = p_Map:Key(s_Name .. ' environment')
	local s_Fog, s_State, s_Look = p_Map:Key(s_Name .. ' fog'), p_Map:Key(s_Name .. ' state'), p_Map:Key(s_Name .. ' look')

	table.insert(p_Map.build.partitions, PrefabBuilder.Partition(s_Partition, s_Look, {
		[s_Look] = {
			['$type'] = 'VisualEnvironmentBlueprint', Name = p_Map.blueprint.Name .. '/' .. s_Name .. '_fog',
			Object = PrefabBuilder.Ref(s_Partition, s_State)
		},
		[s_State] = {
			['$type'] = 'VisualEnvironmentEntityData', IndexInBlueprint = 0, Transform = Transforms.New(0, 0, 0, 0), Enabled = true,
			RuntimeComponentCount = 1, Components = { PrefabBuilder.Ref(s_Partition, s_Fog) }, IsEventConnectionTarget = PrefabBuilder.CLIENT,
			IsPropertyConnectionTarget = PrefabBuilder.CLIENT
		},
		[s_Fog] = FogLook(p_Object)
	}))

	-- Above the environments of the game. Where zones overlap, the one that was added last wins.
	local s_Reference = p_Map:Add(s_Name, {
		['$type'] = 'VisualEnvironmentReferenceObjectData', Blueprint = PrefabBuilder.Ref(s_Partition, s_Look),
		BlueprintTransform = p_Map:At(p_Object), Priority = 6000 + #p_Map.ids
	})
	local s_Area = p_Map:Add(s_Name .. ' distance', {
		['$type'] = 'AreaProximityEntityData', Realm = 'Realm_Client', AutoStart = true, UpdatePass = 'UpdatePass_PostFrame',
		ProximityDistance = p_Object.v.fade
	})
	p_Map:Link(s_Area, GEOMETRY, Box(p_Map, p_Object))
	p_Map:Feed(s_Area, Id('Out'), s_Reference, Id('Visibility'))
end

return ReadyAreas
