---@class MapBorder
---The borders of the loaded game mode, how long a player can stay outside, and how high aircraft can fly.
---
---A border is the outline of a shape (VolumeVectorShapeData). The game tests a trigger (CombatAreaTriggerEntityData) with
---the shapes that its links lead to. The links go through the interfaces of the mode's prefabs, so Triggers follows them.
---The server reads the corners at each test, and a change works at once.
---
---A trigger can have a second border for vehicles of some spawns, such as aircraft (SurroundingGeometryEntityData).
---
---The minimap shows the outside of a border with a picture (UICombatAreaEntityData), which Rime draws again for new corners.
MapBorder = class 'MapBorder'

local AssetFactory = require '__shared/Modules/AssetFactory'
local EbxEdits = require '__shared/EbxEdits'
local FlightHeight = require '__shared/Modules/FlightHeight'
local BuildLevel = require 'BuildLevel'

local GEOMETRY = AssetFactory.NameHash('Geometry')
local SURROUNDING = AssetFactory.NameHash('SurroundingGeometries')
local PICTURE = AssetFactory.NameHash('VisualRepresentation')

-- The interface fields of the Rush prefabs of the game with the borders of each stage, for the attackers and defenders.
local STAGES = {
	[-364345660] = 1, [214003652] = 1, [-216942297] = 2, [77721383] = 2, [-1223928058] = 3, [-1508233082] = 3,
	[-363018399] = 4, [-79647519] = 4, [1955227456] = 5, [-737120704] = 5,
}

local TEAMS = { [TeamId.Team1] = 1, [TeamId.Team2] = 2 }

function MapBorder:__init()
	self.m_Triggers = nil

	GameplayEdits:AddOp('mapBorders', function() return self:Read() end, true)
	GameplayEdits:AddOp('buildMapBorder', function(_, ...) return self:BuildPicture(...) end, true)
	GameplayEdits:AddOp('setMapBorder', function(...) return self:Set(...) end)
	GameplayEdits:AddOp('setReturnTime', function(...) return self:SetReturnTime(...) end)
	GameplayEdits:AddOp('setFlightHeight', function(...) return self:SetFlightHeight(...) end)

	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

function MapBorder:OnLevelDestroy()
	self.m_Triggers = nil
end

-- ---------------------------------------------------------------------------------------------
-- The triggers of the level

local function m_Id(p_Container)
	return tostring(p_Container.instanceGuid):lower()
end

---The ends of the links of a blueprint, by the guid of the source and the field.
local function m_LinksOf(p_Blueprint)
	local s_Links = {}

	for _, l_Link in ipairs(p_Blueprint.linkConnections) do
		if l_Link.source ~= nil and l_Link.target ~= nil then
			local s_Key = m_Id(l_Link.source) .. l_Link.sourceFieldId
			s_Links[s_Key] = s_Links[s_Key] or {}
			table.insert(s_Links[s_Key], { object = l_Link.target, field = l_Link.targetFieldId })
		end
	end

	return s_Links
end

---What a field of an object is linked to: { object }, or { field } for a field of the blueprint's interface.
local function m_Ends(p_Links, p_Object, p_Field)
	local s_Ends = {}

	for _, l_End in ipairs(p_Links[m_Id(p_Object) .. p_Field] or {}) do
		table.insert(s_Ends, l_End.object:Is('InterfaceDescriptorData') and { field = l_End.field } or { object = l_End.object })
	end

	return s_Ends
end

---The ends of a blueprint that a placed object of p_Links has. The fields of its interface go on to their ends there.
local function m_Outside(p_Ends, p_Links, p_Object, p_Stage)
	local s_Ends = {}

	for _, l_End in ipairs(p_Ends) do
		if l_End.object ~= nil then
			table.insert(s_Ends, l_End)
		else
			p_Stage.stage = p_Stage.stage or STAGES[l_End.field]

			for _, l_Outer in ipairs(m_Ends(p_Links, p_Object, l_End.field)) do
				table.insert(s_Ends, l_Outer)
			end
		end
	end

	return s_Ends
end

---The combat area triggers in a blueprint: { data, geometry, surrounding, pictures, stage }.
local function m_TriggersIn(p_Blueprint, p_Known)
	local s_Id = m_Id(p_Blueprint)

	if p_Known[s_Id] ~= nil then
		return p_Known[s_Id]
	end

	local s_Triggers = {}
	p_Known[s_Id] = s_Triggers
	local s_Links = nil

	local function AddFrom(p_Objects)
		for _, l_Object in ipairs(p_Objects) do
			if l_Object ~= nil and l_Object:Is('CombatAreaTriggerEntityData') then
				s_Links = s_Links or m_LinksOf(p_Blueprint)
				local s_Surrounding = {}

				for _, l_End in ipairs(m_Ends(s_Links, l_Object, SURROUNDING)) do
					if l_End.object ~= nil then
						for _, l_Geometry in ipairs(m_Ends(s_Links, l_End.object, GEOMETRY)) do
							table.insert(s_Surrounding, l_Geometry)
						end
					end
				end

				table.insert(s_Triggers, { data = l_Object, geometry = m_Ends(s_Links, l_Object, GEOMETRY),
					surrounding = s_Surrounding, pictures = m_Ends(s_Links, l_Object, PICTURE) })
			elseif l_Object ~= nil and l_Object:Is('ReferenceObjectData') then
				local s_Inner = ReferenceObjectData(l_Object).blueprint

				if s_Inner ~= nil and s_Inner:Is('WorldPartData') then
					AddFrom(WorldPartData(s_Inner).objects)
				elseif s_Inner ~= nil and s_Inner:Is('PrefabBlueprint') then
					for _, l_Trigger in ipairs(m_TriggersIn(EbxEdits.Typed(s_Inner), p_Known)) do
						s_Links = s_Links or m_LinksOf(p_Blueprint)
						local s_Trigger = { data = l_Trigger.data, stage = l_Trigger.stage }
						s_Trigger.geometry = m_Outside(l_Trigger.geometry, s_Links, l_Object, s_Trigger)
						s_Trigger.surrounding = m_Outside(l_Trigger.surrounding, s_Links, l_Object, s_Trigger)
						s_Trigger.pictures = m_Outside(l_Trigger.pictures, s_Links, l_Object, s_Trigger)
						table.insert(s_Triggers, s_Trigger)
					end
				end
			end
		end
	end

	AddFrom(p_Blueprint.objects)

	return s_Triggers
end

---The triggers of the loaded mode that have a border.
function MapBorder:Triggers()
	if self.m_Triggers ~= nil then
		return self.m_Triggers
	end

	self.m_Triggers = {}
	local s_Worlds = { FlightHeight.Level() }
	local s_Known = {}

	-- The list grows while the inner levels are found.
	for _, l_World in ipairs(s_Worlds) do
		for _, l_SubWorld in ipairs(BuildLevel.SubWorldsIn(l_World)) do
			table.insert(s_Worlds, l_SubWorld)
		end

		for _, l_Trigger in ipairs(m_TriggersIn(l_World, s_Known)) do
			if #l_Trigger.geometry > 0 then
				table.insert(self.m_Triggers, l_Trigger)
			end
		end
	end

	return self.m_Triggers
end

-- ---------------------------------------------------------------------------------------------
-- What the page shows

---The triggers that the game uses now, by the guid of their data.
local function m_Active()
	local s_Active = {}

	for _, l_Entity in ipairs(EntitiesOfType('ServerCombatAreaTriggerEntity')) do
		if GameEntity.Engine(l_Entity).isSpawned then
			s_Active[m_Id(l_Entity.data)] = true
		end
	end

	return s_Active
end

---Whether players spawn at a place, or fight for it, and which team.
local PLACES = {
	{ entity = 'ServerCapturePointEntity', kind = 'flag' },
	{ entity = 'ServerCharacterSpawnEntity', kind = 'spawn' },
	{ entity = 'ServerAlternateSpawnEntity', kind = 'spawn' },
	{ entity = 'ServerVehicleSpawnEntity', kind = 'vehicle' },
}

local function m_Places()
	local s_Places = {}

	for _, l_Kind in ipairs(PLACES) do
		for _, l_Entity in ipairs(EntitiesOfType(l_Kind.entity)) do
			local s_Data = EbxEdits.Typed(l_Entity.data)
			local s_Position = SpatialEntity(l_Entity).transform.trans
			table.insert(s_Places, { kind = l_Kind.kind, x = s_Position.x, y = s_Position.y, z = s_Position.z,
				team = TEAMS[s_Data.team] })
		end
	end

	return s_Places
end

---The borders with their corners, one for each team, stage and shape. The two triggers of a Deathmatch share one shape.
function MapBorder:Read()
	local s_Areas = {}
	local s_ById = {}
	local s_Active = m_Active()
	local s_Time = nil

	local function Add(p_Trigger, p_End, p_IsAircraft)
		local s_Shape = p_End.object

		if s_Shape == nil or not s_Shape:Is('VolumeVectorShapeData') then
			return
		end

		local s_Data = CombatAreaTriggerEntityData(p_Trigger.data)
		local s_Team = s_Data.isTeamSpecific and TEAMS[s_Data.team] or nil
		local s_Id = table.concat({ m_Id(s_Shape), s_Team or 0, p_Trigger.stage or 0, p_IsAircraft and 'aircraft' or '' }, '/')
		local s_IsActive = s_Active[m_Id(s_Data)] == true

		if s_ById[s_Id] == nil then
			local s_Points = {}

			for i, l_Point in ipairs(VolumeVectorShapeData(s_Shape).points) do
				s_Points[i] = { x = l_Point.x, z = l_Point.z }
			end

			s_ById[s_Id] = { id = s_Id, shape = EbxEdits.Reference(s_Shape), points = s_Points, team = s_Team, stage = p_Trigger.stage,
				isAircraft = p_IsAircraft, pictures = {} }
			table.insert(s_Areas, s_ById[s_Id])
		end

		for _, l_End in ipairs(p_IsAircraft and {} or p_Trigger.pictures) do
			if l_End.object ~= nil and l_End.object:Is('UICombatAreaEntityData') then
				table.insert(s_ById[s_Id].pictures, EbxEdits.Reference(l_End.object))
			end
		end

		s_ById[s_Id].isActive = s_ById[s_Id].isActive or s_IsActive

		if s_Time == nil or s_IsActive then
			s_Time = s_Data.timeToReturn
		end
	end

	for _, l_Trigger in ipairs(self:Triggers()) do
		for _, l_End in ipairs(l_Trigger.geometry) do
			Add(l_Trigger, l_End, false)
		end

		for _, l_End in ipairs(l_Trigger.surrounding) do
			Add(l_Trigger, l_End, true)
		end
	end

	table.sort(s_Areas, function(a, b)
		if a.stage ~= b.stage then
			return a.stage < b.stage
		elseif a.team ~= b.team then
			return a.team < b.team
		end

		return not a.isAircraft and b.isAircraft
	end)

	return { areas = s_Areas, places = m_Places(), returnTime = s_Time, flightHeight = FlightHeight.Level().maxVehicleHeight,
		isRush = s_Areas[1] ~= nil and s_Areas[1].stage ~= nil }
end

-- ---------------------------------------------------------------------------------------------
-- Changes

local function m_Prepare(p_Op)
	p_Op.m_Args.kind, p_Op.m_Args.path = 'map', 'map'
end

---@return UIMinimapData|nil
local function m_Minimap()
	for _, l_Component in ipairs(FlightHeight.Level().levelDescription.components) do
		if l_Component:Is('UILevelDescriptionComponent') then
			return UILevelDescriptionComponent(l_Component).minimapData
		end
	end
end

---Has Rime draw the picture for new corners, and loads it for every player. The page then sends it with setMapBorder, so
---that both are one step.
---@param p_Args table { build, points }
function MapBorder:BuildPicture(p_Args, p_Player)
	local s_Name = p_Player.name
	local s_Minimap = m_Minimap()

	if BuildTest:IsActive() then
		return nil, BuildTest.RUNNING_ERROR
	elseif s_Minimap == nil then
		return nil, 'This level has no minimap.'
	end

	local s_Item = ProjectObjects:BorderItem(p_Args.points, s_Minimap)

	ProjectObjects:Load(p_Player, s_Item, function(p_Error)
		local s_Picture = nil

		if p_Error == nil then
			s_Picture = EbxEdits.Reference(ResourceManager:FindDatabasePartition(Guid(s_Item.id)).primaryInstance)
		end

		GameplayCatalog:PushTo(s_Name, { event = 'mapBorderBuilt', id = p_Args.build, picture = s_Picture, error = p_Error })
	end)

	return {}
end

---@param p_Args table { shapes = { reference, ... }, points = { { x, z }, ... }, pictures = { reference, ... }, picture }
function MapBorder:Set(p_Op, p_Args)
	if #p_Args.points < 3 then
		return nil, 'A border needs three corners.'
	end

	m_Prepare(p_Op)

	for _, l_Picture in ipairs(p_Args.pictures) do
		local s_Change, s_Error = p_Op:Set(l_Picture, 'Asset', p_Args.picture)

		if s_Change == nil then
			return nil, s_Error
		end
	end

	for _, l_Shape in ipairs(p_Args.shapes) do
		local s_Height = VolumeVectorShapeData(EbxEdits.Find(l_Shape)).points[1].y
		local s_Points = {}

		for i, l_Point in ipairs(p_Args.points) do
			s_Points[i] = { x = l_Point.x, y = s_Height, z = l_Point.z }
		end

		local s_Change, s_Error = p_Op:Set(l_Shape, 'Points', s_Points)

		if s_Change == nil then
			return nil, s_Error
		end
	end

	return {}
end

---Changes the triggers that have the time that the page shows, also those of later stages. A Deathmatch also has one with a
---short time for small maps, which keeps it.
function MapBorder:SetReturnTime(p_Op, p_Args)
	m_Prepare(p_Op)
	local s_Shown = self:Read().returnTime
	local s_Done = {}

	for _, l_Trigger in ipairs(self:Triggers()) do
		local s_Id = m_Id(l_Trigger.data)

		if not s_Done[s_Id] and CombatAreaTriggerEntityData(l_Trigger.data).timeToReturn == s_Shown then
			s_Done[s_Id] = true
			local s_Change, s_Error = p_Op:Set(EbxEdits.Reference(l_Trigger.data), 'TimeToReturn', math.tointeger(p_Args.seconds))

			if s_Change == nil then
				return nil, s_Error
			end
		end
	end

	return {}
end

function MapBorder:SetFlightHeight(p_Op, p_Args)
	m_Prepare(p_Op)

	return p_Op:Set(EbxEdits.Reference(FlightHeight.Level()), 'MaxVehicleHeight', p_Args.height)
end

MapBorder = MapBorder()

return MapBorder
