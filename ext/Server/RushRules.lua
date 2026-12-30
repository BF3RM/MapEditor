-- Stations and bases of Rush on a map of the game, and the stages that the map does not have.
local RushRules = {}

local Id = require('__shared/Modules/AssetFactory').NameHash
local EbxEdits = require '__shared/EbxEdits'
local GamePartitions = require 'GamePartitions'
local ModeEdits = require 'ModeEdits'
local ModePrefabs = require 'ModePrefabs'
local Transforms = require 'Transforms'

local STAGES = ModePrefabs.STAGES

-- By output of a station, the event of the game.
local STATION_EVENTS = { armed = 'CrateArmed', defused = 'CrateDisarmed', destroyed = 'CrateDestroyed' }

-- By field of a station, the setting for its seconds.
local STATION_TIMES = { [ModePrefabs.ARM_TIME] = 'arm', [ModePrefabs.DEFUSE_TIME] = 'defuse' }

local function IdOfTarget(p_Wire)
	return GamePartitions.IdOf(p_Wire.Target)
end

function RushRules.StageOf(p_Object)
	return math.tointeger(tonumber(p_Object.v.stage))
end

---The output of the Rush logic that is on while the stage of a base is played.
function RushRules.ActiveField(p_Base)
	return STAGES[RushRules.StageOf(p_Base)].active[p_Base.v.team]
end

---What the logic needs of the stations of a mode.
---@param p_Objects table[] the ready-made objects of the mode
---@return table[] stations { field, object }, where field is that of the logic for their place
function RushRules.Stations(p_Objects)
	local s_Stations = {}

	for _, l_Object in ipairs(p_Objects) do
		if l_Object.type == 'station' then
			table.insert(s_Stations, { field = STAGES[RushRules.StageOf(l_Object)].stations[l_Object.v.letter], object = l_Object })
		end
	end

	return s_Stations
end

---@param p_Stations table[] of Stations
---@return number the highest stage with a station, 0 without stations
function RushRules.LastStage(p_Stations)
	local s_Last = 0

	for _, l_Station in ipairs(p_Stations) do
		s_Last = math.max(s_Last, RushRules.StageOf(l_Station.object))
	end

	return s_Last
end

---What is missing of the two teams: p_None without both, else p_One with the name of the team.
local function MissingTeams(p_Missing, p_Us, p_Ru, p_None, p_One)
	if not p_Us and not p_Ru then
		table.insert(p_Missing, p_None)
	elseif not p_Us or not p_Ru then
		table.insert(p_Missing, p_One:format(p_Us and 'RU' or 'US'))
	end
end

---What is wrong with the stations of a mode, and what its added stages do not have. The editor shows it while the author works, and a
---build stops at the first problem.
---@param p_Objects table[] the ready-made objects of the mode, with its borders
---@param p_Stages number the stages that the map has without them
---@param p_IsNewMap boolean|nil a new map brings bases and borders for each stage
---@return table[] problems { object, text, isTaken }. isTaken is for a station that needs another stage or letter.
function RushRules.Problems(p_Objects, p_IsSquad, p_Stages, p_IsNewMap)
	local s_Problems = {}
	-- Stations by stage and letter, the others by stage and team.
	local s_Stations, s_Bases, s_Borders = {}, {}, {}
	local s_Last = 0

	for _, l_Object in ipairs(p_Objects) do
		if l_Object.type == 'base' then
			s_Bases[l_Object.v.stage .. l_Object.v.team] = true
		elseif l_Object.type == 'border' then
			s_Borders[l_Object.v.stage .. l_Object.v.team] = true
		elseif l_Object.type == 'station' then
			local s_Key = l_Object.v.stage .. ' ' .. l_Object.v.letter

			if p_IsSquad and l_Object.v.letter == 'B' then
				table.insert(s_Problems, { object = l_Object, text = 'Squad Rush uses only A.', isTaken = true })
			elseif s_Stations[s_Key] then
				table.insert(s_Problems, { object = l_Object, text = 'Another station uses ' .. s_Key .. '.', isTaken = true })
			end

			s_Stations[s_Key] = l_Object
			s_Last = math.max(s_Last, RushRules.StageOf(l_Object))
		end
	end

	for l_Stage = p_Stages + 1, s_Last do
		local s_A, s_B = s_Stations[l_Stage .. ' A'], s_Stations[l_Stage .. ' B']
		local s_Missing = {}

		if s_A == nil and s_B == nil then
			table.insert(s_Missing, 'a station')
		elseif s_A == nil then
			table.insert(s_Missing, 'station A')
		elseif s_B == nil and not p_IsSquad then
			table.insert(s_Missing, 'station B')
		end

		if not p_IsNewMap then
			MissingTeams(s_Missing, s_Bases[l_Stage .. 'us'], s_Bases[l_Stage .. 'ru'],
				'a base with spawns for each team', 'a %s base with spawns')

			if not s_Borders[l_Stage .. 'any'] then
				MissingTeams(s_Missing, s_Borders[l_Stage .. 'us'], s_Borders[l_Stage .. 'ru'],
					'a border for each team', 'a border for %s')
			end
		end

		if #s_Missing > 0 then
			local s_End = table.remove(s_Missing)
			local s_Others = #s_Missing > 0 and table.concat(s_Missing, ', ') .. ' and ' or ''
			table.insert(s_Problems, { object = s_A or s_B, text = 'Stage ' .. l_Stage .. ' needs ' .. s_Others .. s_End .. '.' })
		end
	end

	return s_Problems
end

---Stops the build when Problems finds one. Its parameters are those of Problems.
function RushRules.Check(...)
	local s_Problem = RushRules.Problems(...)[1]

	if s_Problem ~= nil then
		error({ problem = s_Problem.text }, 0)
	end
end

---The outputs of a station that have a connection, with the event that passes each of them on.
local function ConnectedOutputs(p_Station)
	local s_Outputs, s_IsListed = {}, {}

	for _, l_Link in ipairs(p_Station.links or {}) do
		if not s_IsListed[l_Link.output] then
			s_IsListed[l_Link.output] = true
			table.insert(s_Outputs, { output = l_Link.output, event = Id(p_Station.id .. ' ' .. l_Link.output) })
		end
	end

	return s_Outputs
end

---Gives the stations their own times and outputs in the logic of Rush, which has one pair of times for all stations.
function RushRules.StationSettings(p_Edits, p_Logic, p_Stations)
	local s_Logic = ModeEdits.World(p_Logic)
	local s_Wires = s_Logic.root.PropertyConnections
	local s_Target = s_Logic.target

	for _, l_Station in ipairs(p_Stations) do
		local s_Crate, s_Object = nil, l_Station.object

		for _, l_Wire in ipairs(s_Wires) do
			if l_Wire.SourceFieldId == l_Station.field and l_Wire.TargetFieldId == Id('BlueprintTransform') then
				s_Crate = l_Wire.Target
			end
		end

		for l_Index, l_Wire in ipairs(s_Wires) do
			if IdOfTarget(l_Wire) == s_Crate.InstanceGuid then
				local s_Time = STATION_TIMES[l_Wire.TargetFieldId]

				if l_Wire.TargetFieldId == Id('Excluded') then
					p_Edits:SetField(s_Logic, l_Wire.SourceFieldId, 'Boolean False')
				elseif s_Time ~= nil then
					local s_Input = Id(('%d/%s'):format(l_Station.field, s_Time))
					p_Edits:AddField(s_Target, s_Input, ('Float32 %.9g'):format(s_Object.v[s_Time]))
					p_Edits:Set(s_Target, { 'propertyConnections', l_Index, 'sourceFieldId' }, s_Input)
				end
			end
		end

		for _, l_Output in ipairs(ConnectedOutputs(s_Object)) do
			p_Edits:Add(s_Target, { 'descriptor', 'outputEvents' }, 'DynamicEvent', { id = l_Output.event })
			p_Edits:WireEvent(s_Target, ModeEdits.Ref(s_Crate), Id(STATION_EVENTS[l_Output.output]),
				ModeEdits.Ref(s_Logic.root.Descriptor), l_Output.event)
		end
	end
end

---Connects the logic with the areas and bases of a stage that the level does not have.
---@param p_Objects table[] the ready-made objects of the mode
local function AddStage(p_Edits, p_World, p_Logic, p_Stage, p_Objects, p_Borders)
	local s_Stage = STAGES[p_Stage]
	local s_Corners, s_Bases = {}, {}

	for _, l_Team in ipairs({ 'us', 'ru' }) do
		local s_Border = p_Borders:For({ team = l_Team, stage = p_Stage })

		for _, l_Object in ipairs(p_Objects) do
			if l_Object.type == 'base' and l_Object.v.team == l_Team and RushRules.StageOf(l_Object) == p_Stage then
				s_Bases[l_Team] = s_Bases[l_Team] or l_Object
			end
		end

		s_Corners[l_Team] = p_Borders.Corners(s_Border.points)
	end

	for _, l_Team in ipairs({ 'us', 'ru' }) do
		local s_Base, s_Area = s_Bases[l_Team], s_Stage.areas[l_Team]
		s_Base.rush.hasSpawner = true
		s_Base.rush.area = { field = s_Area, corners = s_Corners[l_Team], picture = p_Borders:Picture(s_Corners[l_Team]) }

		if s_Base.v.enemies then
			s_Base.opponentArea = s_Corners[l_Team == 'us' and 'ru' or 'us']
		end

		-- Some levels still have spawners of a stage that they do not play. Nothing switches them on now.
		local s_Active = RushRules.ActiveField(s_Base)

		for l_Index, l_Wire in ipairs(p_World.root.PropertyConnections) do
			if l_Wire.SourceFieldId == s_Active then
				p_Edits:Set(p_World.target, { 'propertyConnections', l_Index, 'targetFieldId' }, 0)
			end
		end

		p_Edits:Wire(p_World.target, p_Logic, s_Active, ModeEdits.READY, Id(s_Base.id .. ' active'))

		-- The screen of a player who joins stays black until a camera of the spawn screen tells the logic.
		p_Edits:WireEvent(p_World.target, ModeEdits.READY, Id(s_Base.id .. ' view'), p_Logic, ModePrefabs.FADE_IN, ModeEdits.CLIENT)

		p_Edits:WireLink(p_World.target, p_Logic, s_Area, ModeEdits.READY, s_Area)
		p_Edits:WireLink(p_World.target, p_Logic, s_Stage.pictures[l_Team], ModeEdits.READY, s_Stage.pictures[l_Team])
	end

	return s_Bases.us
end

---The fields that a prefab gives to its objects, as keys.
local function SourceFields(p_Prefab)
	local s_Fields = {}

	for _, l_Wire in ipairs(GamePartitions.Root(p_Prefab).PropertyConnections) do
		s_Fields[l_Wire.SourceFieldId] = true
	end

	return s_Fields
end

---The icon that shows where the attackers of an added stage spawn. The older logic of Rush has the icons of all stages, and
---the newer one leaves them to the spawner of each stage.
local function DeploymentIcons(p_Edits, p_World, p_Layer, p_Place, p_Logic, p_Stage, p_Base)
	local s_HasField = SourceFields(p_Logic)

	for _, l_Field in ipairs(STAGES[p_Stage].icons) do
		if s_HasField[l_Field] then
			p_Edits:PlaceTransform(p_World, p_Layer, p_Place, l_Field,
				Transforms.New(p_Base.x, p_Base.y + ModePrefabs.ICON_HEIGHT, p_Base.z, p_Base.rot))
		else
			p_Base.rush.needsIcon = true
		end
	end
end

---Whether a prefab is the logic of Rush. Other prefabs can use a stage number too, but only this one has the stations of all
---stages.
local function IsRushLogic(p_Prefab)
	if not GamePartitions.Is(GamePartitions.Root(p_Prefab), GamePartitions.PREFABS) then
		return false
	end

	local s_HasField = SourceFields(p_Prefab)

	for _, l_Stage in ipairs(STAGES) do
		if not s_HasField[l_Stage.stations.A] then
			return false
		end
	end

	return true
end

---Puts a station at its place.
local function PlaceStation(p_Edits, p_World, p_Layer, p_Place, p_Station)
	local s_Object = p_Station.object
	local s_At = Transforms.New(s_Object.x, s_Object.y, s_Object.z, s_Object.rot)
	local s_Source = GamePartitions.SourceFieldOf(p_World.root, p_Place, p_Station.field)
	local s_Uses = 0

	for _, l_Wire in ipairs(p_World.root.PropertyConnections) do
		if l_Wire.SourceFieldId == s_Source then
			s_Uses = s_Uses + 1
		end
	end

	-- Rush reads the places of the stations from the original fields when it creates the stage.
	if s_Uses == 1 then
		local s_Local = Transforms.ToLocal(s_At, p_Layer.Instances[p_Place].BlueprintTransform)
		p_Edits:SetField(p_World, s_Source, Transforms.Text(s_Local))
	else
		p_Edits:PlaceTransform(p_World, p_Layer, p_Place, p_Station.field, s_At)
	end
end

---Puts the stations into the Rush of a sub-world, and adds the stages that it does not have.
---@param p_Objects table[] the ready-made objects of the mode, without its borders
---@param p_Borders ModeBorders
function RushRules.Stage(p_Partitions, p_Edits, p_World, p_Objects, p_IsSquad, p_Borders)
	local s_Stations = RushRules.Stations(p_Objects)
	local s_Last = RushRules.LastStage(s_Stations)

	for _, l_Wire in ipairs(p_World.root.PropertyConnections) do
		local s_Place = l_Wire.TargetFieldId == Id('BaseCount') and p_Partitions:Find(l_Wire.Target)
		local s_Logic = s_Place and GamePartitions.OBJECTS[s_Place['$type']] and p_Partitions:Open(s_Place.Blueprint)

		if s_Logic and IsRushLogic(s_Logic) then
			local s_Layer, s_Id = p_Partitions:Open(l_Wire.Target), l_Wire.Target.InstanceGuid
			local s_Target = ModeEdits.Ref(l_Wire.Target)
			local s_Count = nil

			for _, l_Field in ipairs(p_World.fields) do
				if l_Field.Id == l_Wire.SourceFieldId then
					s_Count = math.tointeger(tonumber(l_Field.Value:match('^Int32 (%d+)$')))
				end
			end

			local s_WithBorders = table.move(p_Borders.objects, 1, #p_Borders.objects, #p_Objects + 1, { table.unpack(p_Objects) })
			RushRules.Check(s_WithBorders, p_IsSquad, s_Count)

			for l_Stage = s_Count + 1, s_Last do
				local s_Base = AddStage(p_Edits, p_World, s_Target, l_Stage, p_Objects, p_Borders)
				DeploymentIcons(p_Edits, p_World, s_Layer, s_Id, s_Logic, l_Stage, s_Base)
			end

			if s_Last > s_Count then
				p_Edits:SetField(p_World, l_Wire.SourceFieldId, 'Int32 ' .. s_Last)
			end

			RushRules.StationSettings(p_Edits, s_Logic, s_Stations)

			for _, l_Station in ipairs(s_Stations) do
				PlaceStation(p_Edits, p_World, s_Layer, s_Id, l_Station)

				for _, l_Output in ipairs(ConnectedOutputs(l_Station.object)) do
					p_Edits:WireEvent(p_World.target, s_Target, l_Output.event, ModeEdits.READY, l_Output.event)
				end
			end
		end
	end
end

---The wire of a sub-world that switches on the spawner of a base, or nil.
local function SpawnerWire(p_Partitions, p_World, p_Base)
	local s_Active = RushRules.ActiveField(p_Base)
	local s_Enabled = ModePrefabs.SPAWNER[p_Base.v.team].enabled
	local s_IsGate = {}

	-- Some stages connect the active field directly. Others switch on vehicles as well as a spawner.
	for _, l_Wire in ipairs(p_World.root.PropertyConnections) do
		if l_Wire.SourceFieldId == s_Active then
			if l_Wire.TargetFieldId == s_Enabled then
				return l_Wire
			elseif l_Wire.TargetFieldId == Id('In') or l_Wire.TargetFieldId == Id('In1') then
				s_IsGate[IdOfTarget(l_Wire)] = true
			end
		end
	end

	for _, l_Wire in ipairs(p_World.root.PropertyConnections) do
		if s_IsGate[GamePartitions.IdOf(l_Wire.Source)] and (l_Wire.TargetFieldId == s_Enabled or l_Wire.TargetFieldId == Id('Enabled') and
			GamePartitions.Is(p_Partitions:Find(l_Wire.Target), 'CharacterSpawnReferenceObjectData')) then
			return l_Wire
		end
	end
end

---Links a base to the spawner of its stage, and its protection to what tells that the stage is played.
function RushRules.LinkBase(p_Partitions, p_Edits, p_World, p_Base, p_Objects)
	local s_Wire = not p_Base.rush.hasSpawner and SpawnerWire(p_Partitions, p_World, p_Base)

	if not s_Wire then
		return
	end

	p_Base.rush.hasSpawner = true
	local s_Spawner = ModeEdits.Ref(s_Wire.Target)
	local s_Spawns = ModePrefabs.BASE_SPAWNS
	local s_Fields = ModePrefabs.SPAWNER[p_Base.v.team]

	if s_Wire.TargetFieldId == s_Fields.enabled then
		s_Spawns = s_Fields.spawns

		if p_Base.v.protect then
			-- The other spawns of the game use the same prefab, so the base gets a copy of it (ReadySpawns).
			local s_Blueprint = p_Partitions:Find(s_Wire.Target).Blueprint
			local s_Copy = EbxEdits.DeriveGuid(p_Base.id .. '/stage spawner'):lower()
			p_Base.rush.spawner = { name = GamePartitions.Root(p_Partitions:Open(s_Blueprint)).Name, partition = s_Copy }
			p_Edits:Set(s_Spawner, { 'blueprint' }, { partition = s_Copy, instance = s_Blueprint.InstanceGuid })
		end
	elseif p_Base.v.protect then
		p_Edits:ProtectSpawn(s_Spawner, p_Base.v)
	end

	p_Edits:WireLink(p_World.target, s_Spawner, s_Spawns, ModeEdits.READY, Id(p_Base.id))

	for _, l_Object in ipairs(p_Objects) do
		if l_Object.parent == p_Base.id and (l_Object.type == 'vehicle' or l_Object.type == 'gun') then
			p_Edits:WireLink(p_World.target, s_Spawner, Id('Vehicles'), ModeEdits.READY, Id(l_Object.id))
		end
	end

	if p_Base.v.enemies then
		p_Edits:Wire(p_World.target, ModeEdits.Ref(s_Wire.Source), s_Wire.SourceFieldId, ModeEdits.READY, Id(p_Base.id .. ' active'))
	end
end

return RushRules
