---@class SoundGraph
-- What a sound plays, and copies of it with other recordings. A sound is a graph: events and parameters of the engine go through
-- nodes to the samplers, which play recordings. A port of a node has the number of the value that it reads or writes, and each
-- value has one node that writes it.
--
-- The sound is in the JSON form in which Rime reads and writes partitions. Rime reads it (GamePartitions), so Report and Copy run
-- in a coroutine.
local SoundGraph = {}
SoundGraph.__index = SoundGraph

local AssetFactory = require '__shared/Modules/AssetFactory'
local EbxEdits = require '__shared/EbxEdits'
local GamePartitions = require 'GamePartitions'
local PrefabBuilder = require 'PrefabBuilder'

local Keys, Ref, RefTo = GamePartitions.Keys, PrefabBuilder.Ref, PrefabBuilder.RefTo

local DISTANCE, RANDOM = 'Distance', 'random'
local FIRE, SHOT_FIRED, FIRST_PERSON = 'Fire', 'ShotFired', 'IsFirstPerson'

-- Parameters that tell separate actions apart. Any other choice stays inside one layer.
local ACTION_PARAMETERS = { ActionType = true, IsShortReload = true }

-- The names that the engine sends to sounds, by their hash.
local NAMES = {}

for _, l_Name in ipairs({ FIRE, SHOT_FIRED, 'FireStopped', 'Reload', 'ReloadEnd', 'Bolt', 'Action', 'Melee', 'LockOn', 'Deactivated', 'Start',
	'Stop', 'ActionType', 'IsShortReload', FIRST_PERSON, 'FireLogicType', 'ZoomLevel', 'OverheatLevel', 'LockAmount', 'DetonatorActive' }) do
	NAMES[AssetFactory.NameHash(l_Name) & 0xFFFFFFFF] = l_Name
end

local function Fail(...)
	error({ problem = string.format(...) }, 0)
end

local function Constant(p_Value)
	return { UnconnectedValue = p_Value, ValueIndex = 0, IsConnected = false }
end

-- ---------------------------------------------------------------------------------------------
-- What a value of the graph depends on:
--   events, values   sets of names. values has the parameters, DISTANCE for the distance to the listener, and RANDOM.
--   near, far        the distances between which it is heard
--   whenStopped, firstPerson
--   middle           the number that it has in the middle, with every parameter at zero

---A copy with other fields.
local function With(p_Source, p_Fields)
	local s_Source = AssetFactory.ShallowCopy(p_Source)

	for l_Key, l_Value in pairs(p_Fields) do
		s_Source[l_Key] = l_Value
	end

	return s_Source
end

local function Source(p_Fields)
	return With({ events = {}, values = {}, near = 0, far = math.huge, whenStopped = false, middle = 0 }, p_Fields or {})
end

local function Union(p_A, p_B)
	local s_Both = {}

	for _, l_Set in ipairs({ p_A, p_B }) do
		for l_Name, _ in pairs(l_Set) do
			s_Both[l_Name] = true
		end
	end

	return s_Both
end

-- ---------------------------------------------------------------------------------------------
-- The writers of values, by the type of the node

local WRITERS = {}

function WRITERS.ReceiveEntry(self, p_Node)
	self:Writes(p_Node.Out, function()
		local s_Received = self:Instance(p_Node.Source)

		if s_Received == nil then
			return Source()
		end

		local s_Names = { [self.NameOf(s_Received)] = true }

		return Source(s_Received['$type'] == 'AudioGraphEvent' and { events = s_Names } or { values = s_Names })
	end)
end

function WRITERS.MixerReceiveEntry(self, p_Node)
	self:Writes(p_Node.Out, function() return Source({ values = { surroundings = true } }) end)
end

function WRITERS.PhysicsNodeData(self, p_Node)
	self:Writes(p_Node.Distance, function() return Source({ values = { [DISTANCE] = true } }) end)
end

function WRITERS.NumberGeneratorNodeData(self, p_Node)
	self:Writes(p_Node.Y, function() return Source({ values = { [RANDOM] = true }, middle = (p_Node.Min + p_Node.Max) / 2 }) end)
end

function WRITERS.LfoNodeData(self, p_Node)
	self:Writes(p_Node.Out, function() return Source({ middle = (p_Node.Min + p_Node.Max) / 2 }) end)
end

function WRITERS.WaveSwitcherNodeData(self, p_Node)
	if p_Node.Wave.IsConnected then
		self.switchers[p_Node.Wave.ValueIndex] = p_Node
	end
end

---A group fades in where the one before it fades out.
function WRITERS.MultiCrossfaderNodeData(self, p_Node)
	local s_Begin = 0

	for _, l_Reference in ipairs(p_Node.CrossfaderGroups or {}) do
		local s_Group, s_Near = self:Instance(l_Reference), s_Begin
		s_Begin = s_Group.FadeBegin

		self:Writes(s_Group.Start, function()
			local s_Start = self:Of(p_Node.Start)

			if not self:Of(p_Node.Control).values[DISTANCE] then
				return s_Start
			end

			return With(s_Start, { near = math.max(s_Start.near, s_Near), far = math.min(s_Start.far, s_Group.FadeEnd) })
		end)
		self:Writes(s_Group.Stop, function() return With(self:Of(p_Node.Stop), { whenStopped = true }) end)
		self:Writes(s_Group.Amplitude, function() return self:Of(p_Node.Control) end)
	end
end

function WRITERS.SwitcherNodeData(self, p_Node)
	for _, l_Reference in ipairs(p_Node.Outputs or {}) do
		local s_Case = self:Instance(l_Reference)
		self:Writes(s_Case.CaseTrigger, function() return self:Chosen(p_Node.Trigger, p_Node.Value, s_Case.CaseValue) end)
	end
end

function WRITERS.DeMuxNodeData(self, p_Node)
	for l_Index, l_Reference in ipairs(p_Node.Outputs or {}) do
		self:Writes(self:Instance(l_Reference).Trigger, function() return self:Chosen(p_Node.Trigger, p_Node.Value, l_Index - 1) end)
	end
end

function WRITERS.LogicalExpressionNodeData(self, p_Node)
	self:Writes(p_Node.Trigger, function() return self:Any(self:PortsOf(p_Node.Inputs, 'Trigger')) end)
end

function WRITERS.ValueSelectorNodeData(self, p_Node)
	self:Writes(p_Node.Out, function()
		local s_Ports = self:PortsOf(p_Node.Inputs, 'Input')
		table.insert(s_Ports, p_Node.Value)

		return self:Any(s_Ports)
	end)
end

function WRITERS.SimpleTransformNodeData(self, p_Node)
	self:Writes(p_Node.Z, function()
		local s_X, s_Y, s_Middle = self:Of(p_Node.X).middle, self:Of(p_Node.Y).middle, 0

		if p_Node.Operation == 'SimpleTransformOperation_Add' then
			s_Middle = s_X + s_Y
		elseif p_Node.Operation == 'SimpleTransformOperation_Multiply' then
			s_Middle = s_X * s_Y
		end

		return With(self:Any({ p_Node.X, p_Node.Y }), { middle = s_Middle })
	end)
end

function WRITERS.ScaleClampNodeData(self, p_Node)
	self:Writes(p_Node.Out, function()
		local function Middle(p_Field) return self:Of(p_Node[p_Field]).middle end

		local s_Part = (Middle('In') - Middle('InMin')) / (Middle('InMax') - Middle('InMin'))
		s_Part = math.max(0, math.min(1, s_Part))

		return With(self:Of(p_Node.In), { middle = Middle('OutMin') + (Middle('OutMax') - Middle('OutMin')) * s_Part })
	end)
end

function WRITERS.ConditionGroup(self, p_Node)
	self:Writes(p_Node.True, function() return self:Any({ p_Node.X, p_Node.Y }) end)
end

-- Nodes that pass on what one of their ports has: { the port that writes, the port that it depends on }.
local PASSES = {
	SimpleValueSelectorNodeData = { { 'Out', 'Index' } },
	ParameterFilterLinearNodeData = { { 'Out', 'In' } },
	EventGateNodeData = { { 'Out', 'In' } },
	AdsrNodeData = { { 'Value', 'Trigger' }, { 'Finished', 'Release' } },
	TimerNodeData = { { 'Tick', 'Start' } },
	SamplerNodeData = { { 'Finished', 'Trigger' } }
}

for l_Type, l_Ports in pairs(PASSES) do
	WRITERS[l_Type] = function(self, p_Node)
		for _, l_Pair in ipairs(l_Ports) do
			self:Writes(p_Node[l_Pair[1]], function() return self:Of(p_Node[l_Pair[2]]) end)
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Reading a graph

---@param p_Partition table of a sound
function SoundGraph.New(p_Partition)
	local s_Patch = GamePartitions.Root(p_Partition)

	if s_Patch['$type'] ~= 'SoundPatchAsset' then
		Fail('%s is a %s, which has no parts to change.', p_Partition.Name, s_Patch['$type'])
	end

	local self = setmetatable({ partition = p_Partition, writers = {}, sources = {}, switchers = {} }, SoundGraph)
	self.graph = self:Instance(s_Patch.Graph)

	for _, l_Instance in pairs(p_Partition.Instances) do
		local s_Writer = WRITERS[l_Instance['$type']]

		if s_Writer ~= nil then
			s_Writer(self, l_Instance)
		end
	end

	return self
end

---The instance of this sound that a reference names, or nil.
function SoundGraph:Instance(p_Reference)
	return self.partition.Instances[GamePartitions.IdOf(p_Reference)]
end

function SoundGraph.NameOf(p_Received)
	return NAMES[p_Received.NameHash] or string.format('%d', p_Received.NameHash)
end

---The copy of a partition does not have its empty lists (PrefabBuilder.Moved).
function SoundGraph:PortsOf(p_References, p_Field)
	local s_Ports = {}

	for _, l_Reference in ipairs(p_References or {}) do
		table.insert(s_Ports, self:Instance(l_Reference)[p_Field])
	end

	return s_Ports
end

function SoundGraph:Writes(p_Port, p_Source)
	if p_Port.IsConnected then
		self.writers[p_Port.ValueIndex] = p_Source
	end
end

---What a port depends on.
function SoundGraph:Of(p_Port)
	if not p_Port.IsConnected then
		return Source({ middle = p_Port.UnconnectedValue })
	end

	local s_Index = p_Port.ValueIndex

	if self.sources[s_Index] == nil then
		-- A graph can feed a value back into itself, which adds nothing to what it depends on.
		self.sources[s_Index] = Source()

		if self.writers[s_Index] ~= nil then
			self.sources[s_Index] = self.writers[s_Index]()
		end
	end

	return self.sources[s_Index]
end

function SoundGraph:Any(p_Ports)
	local s_All = self:Of(p_Ports[1])

	for i = 2, #p_Ports do
		local s_Next = self:Of(p_Ports[i])
		s_All = With(s_All, { events = Union(s_All.events, s_Next.events), values = Union(s_All.values, s_Next.values) })
	end

	return s_All
end

---A trigger that passes when a value has this number.
function SoundGraph:Chosen(p_Trigger, p_Value, p_Number)
	local s_Source = self:Of(p_Trigger)

	return self:Of(p_Value).values[FIRST_PERSON] and With(s_Source, { firstPerson = p_Number ~= 0 }) or s_Source
end

---The port of an event or parameter that the graph receives, or nil.
function SoundGraph:Received(p_Name)
	for _, l_Entry in GamePartitions.Each(self.partition, 'ReceiveEntry') do
		local s_Received = self:Instance(l_Entry.Source)

		if l_Entry.Out.IsConnected and s_Received ~= nil and self.NameOf(s_Received) == p_Name then
			return l_Entry.Out
		end
	end
end

---The parts of the sound: recordings that start together on the same action. A list of
---  id         names the layer. A copy of the sound keeps it.
---  sampler    the node that plays it
---  start      what its start depends on
---  switcher   the node that has its recording as number value, when the parameter picks it
---  picks      what picks one of several recordings: parameters, or RANDOM
---  waves      references
function SoundGraph:Layers()
	local s_Layers, s_Seen = {}, {}

	for _, l_Node in ipairs(self.graph.Nodes) do
		local s_Id, s_Sampler = GamePartitions.IdOf(l_Node), self:Instance(l_Node)

		-- A sampler that nothing starts never plays.
		if GamePartitions.Is(s_Sampler, 'SamplerNodeData') and s_Sampler.Trigger.IsConnected then
			local s_Start, s_Switcher = self:Of(s_Sampler.Trigger), self.switchers[s_Sampler.ExternalWave.ValueIndex]

			if not s_Sampler.ExternalWave.IsConnected then
				if GamePartitions.IdOf(s_Sampler.Wave) ~= nil then
					table.insert(s_Layers, { id = s_Id, sampler = s_Sampler, start = s_Start, picks = {}, waves = { s_Sampler.Wave } })
				end
			elseif s_Switcher ~= nil and s_Switcher.Waves ~= nil and #s_Switcher.Waves > 0 then
				local s_Picks = s_Switcher.IsRandom and { RANDOM } or Keys(self:Of(s_Switcher.Index).values)

				if #s_Picks ~= 1 or not ACTION_PARAMETERS[s_Picks[1]] then
					table.insert(s_Layers, { id = s_Id, sampler = s_Sampler, start = s_Start, picks = s_Picks, waves = s_Switcher.Waves })
				elseif not s_Seen[s_Switcher] then
					s_Seen[s_Switcher] = true

					for l_Index, l_Wave in ipairs(s_Switcher.Waves) do
						table.insert(s_Layers, { id = s_Id .. ':' .. l_Index - 1, sampler = s_Sampler, start = s_Start, switcher = s_Switcher,
							parameter = s_Picks[1], value = l_Index - 1, picks = {}, waves = { l_Wave } })
					end
				end
			end
		end
	end

	return s_Layers
end

-- ---------------------------------------------------------------------------------------------
-- Recordings of the game

local function VariationOf(p_Wave)
	return p_Wave.Instances[GamePartitions.Root(p_Wave).Variations[1].InstanceGuid]
end

local function OpenWave(p_Game, p_Wanted)
	local s_Wave = p_Game:Open(p_Wanted)

	if GamePartitions.Root(s_Wave)['$type'] ~= 'SoundWaveAsset' then
		Fail('%s is not a recording.', s_Wave.Name)
	end

	return s_Wave
end

---What the page shows of a sound: { name, partition, instance, layers }.
---@param p_Game GamePartitions
---@param p_Sound string the partition of the sound
function SoundGraph.Report(p_Game, p_Sound)
	local s_Sound = p_Game:Open(p_Sound)
	local s_Found, s_Waves, s_Layers = SoundGraph.New(s_Sound):Layers(), {}, {}

	for _, l_Layer in ipairs(s_Found) do
		table.move(l_Layer.waves, 1, #l_Layer.waves, #s_Waves + 1, s_Waves)
	end

	p_Game:Load(s_Waves)

	for _, l_Layer in ipairs(s_Found) do
		local s_Start = l_Layer.start
		local s_Layer = {
			id = l_Layer.id, events = Keys(s_Start.events), whenStopped = s_Start.whenStopped, near = s_Start.near,
			far = s_Start.far ~= math.huge and s_Start.far or nil, firstPerson = s_Start.firstPerson, parameter = l_Layer.parameter,
			value = l_Layer.value, loops = l_Layer.sampler.Loop ~= 'LtNone', picks = l_Layer.picks, waves = {},
			channels = GamePartitions.Root(OpenWave(p_Game, l_Layer.waves[1])).ChannelCount
		}

		for _, l_Reference in ipairs(l_Layer.waves) do
			local s_Wave, s_Seconds = OpenWave(p_Game, l_Reference), 0

			for _, l_Segment in ipairs(VariationOf(s_Wave).Segments) do
				s_Seconds = s_Seconds + l_Segment.SegmentLength
			end

			table.insert(s_Layer.waves, { name = GamePartitions.Root(s_Wave).Name, partition = s_Wave.PartitionGuid, seconds = s_Seconds })
		end

		table.insert(s_Layers, s_Layer)
	end

	return { name = GamePartitions.Root(s_Sound).Name, partition = s_Sound.PartitionGuid, instance = s_Sound.PrimaryInstanceGuid, layers = s_Layers }
end

-- ---------------------------------------------------------------------------------------------
-- Changing a graph

---Plays a recording at its own pitch. A gun can play all recordings faster or slower than they are, and an engine does so with
---its revs, which stays.
function SoundGraph:OwnPitch(p_Sampler)
	local s_Pitch = self:Of(p_Sampler.Pitch).middle

	return self:Received(FIRE) ~= nil and s_Pitch > 0 and 1 / s_Pitch or 1
end

---Whether the layer goes on as long as an engine runs or a horn is pressed, so that a recording without a loop repeats as a
---whole. In a sound that receives the shots, one recording is one shot.
function SoundGraph:GoesOn(p_Layer)
	for l_Event, _ in pairs(p_Layer.start.events) do
		if l_Event ~= 'Start' and l_Event ~= FIRE then
			return false
		end
	end

	return not p_Layer.start.whenStopped and self:Received(SHOT_FIRED) == nil
end

---@param p_Wave table a reference
---@param p_Loops boolean whether the recording repeats a part
---@param p_IsOwn boolean whether it is one of the author
function SoundGraph:Play(p_Layer, p_Wave, p_Loops, p_IsOwn)
	if p_Layer.switcher ~= nil then
		p_Layer.switcher.Waves[p_Layer.value + 1] = p_Wave
		return
	end

	local s_Sampler, s_Start = p_Layer.sampler, p_Layer.start
	s_Sampler.BasePitch = self:OwnPitch(s_Sampler)
	s_Sampler.Wave = p_Wave

	for _, l_Port in ipairs({ 'ExternalWave', 'Variation', 'Offset', 'Step', 'EnableStep' }) do
		s_Sampler[l_Port] = Constant(0)
	end

	s_Sampler.ShuffleSegments = false

	if s_Sampler.Loop == 'LtNone' then
		return
	end

	if p_Loops or self:GoesOn(p_Layer) then
		-- With LtRelease, a long loop goes on for seconds after the release. The game's own loops are short.
		if s_Sampler.Loop == 'LtRelease' and (p_IsOwn or not p_Loops) then
			s_Sampler.Loop = 'LtInstantRelease'
		end

		return
	end

	-- An automatic weapon starts a loop with the trigger. A single recording has to start with every shot.
	s_Sampler.Loop = 'LtNone'
	s_Sampler.Release = Constant(0)
	local s_Shot, s_FirstPerson = self:Received(SHOT_FIRED), self:Received(FIRST_PERSON)

	if s_Start.whenStopped or s_Start.events[SHOT_FIRED] or not s_Start.events[FIRE] or s_Shot == nil then
		return
	end

	-- Other views hear every shot too, so the volume does what the trigger did for them.
	if s_Start.firstPerson and s_FirstPerson ~= nil then
		s_Sampler.Amplitude = { UnconnectedValue = s_Sampler.Amplitude.UnconnectedValue, ValueIndex = s_FirstPerson.ValueIndex, IsConnected = true }
	end

	s_Sampler.Trigger = s_Shot
end

---A port for a value that the graph does not have yet.
function SoundGraph:NewValue()
	local s_Index = self.graph.ValueCount
	self.graph.ValueCount = s_Index + 1

	return { UnconnectedValue = 0, ValueIndex = s_Index, IsConnected = true }
end

function SoundGraph:Add(p_Instance, p_Name)
	local s_Id = EbxEdits.DeriveGuid(self.partition.PartitionGuid .. '/' .. p_Name):lower()
	self.partition.Instances[s_Id] = p_Instance

	return Ref(self.partition.PartitionGuid, s_Id)
end

---Adds a node before a sampler. The engine updates the nodes in the order of the graph.
function SoundGraph:AddNode(p_Sampler, p_Node, p_Name)
	for l_Index, l_Node in ipairs(self.graph.Nodes) do
		if self:Instance(l_Node) == p_Sampler then
			table.insert(self.graph.Nodes, l_Index, self:Add(p_Node, p_Name))
			return
		end
	end
end

---Starts these layers of one sampler only for the players who do not hold the weapon.
function SoundGraph:PlayForOthers(p_Layers)
	local s_FirstPerson = self:Received(FIRST_PERSON)

	if s_FirstPerson == nil then
		Fail('This sound is the same for all players. It cannot have a part for other players only.')
	end

	local s_Id, s_Sampler, s_Switcher, s_Silent = p_Layers[1].id, p_Layers[1].sampler, p_Layers[1].switcher, s_FirstPerson

	if s_Switcher ~= nil then
		local s_IsSilent, s_Values = {}, {}

		for _, l_Layer in ipairs(p_Layers) do
			s_IsSilent[l_Layer.value] = true
		end

		for i = 0, #s_Switcher.Waves - 1 do
			table.insert(s_Values, s_IsSilent[i] and 1 or 0)
		end

		-- The switcher plays its default wave for an index without a wave, and the selector takes its last value.
		table.insert(s_Values, s_IsSilent[s_Switcher.DefaultIndex] and 1 or 0)

		local s_Chosen = self:NewValue()
		self:AddNode(s_Sampler, { ['$type'] = 'SimpleValueSelectorNodeData', Index = s_Switcher.Index, OutValues = s_Values, Out = s_Chosen }, s_Id .. '/selector')

		s_Silent = self:NewValue()
		self:AddNode(s_Sampler, { ['$type'] = 'SimpleTransformNodeData', X = s_Chosen, Y = s_FirstPerson, Z = s_Silent,
			Operation = 'SimpleTransformOperation_Multiply' }, s_Id .. '/silent')
	end

	-- Without another default, the case would start for every value.
	local s_Start = self:NewValue()
	local s_Case = self:Add({ ['$type'] = 'SwitcherEntry', CaseTrigger = s_Start, CaseValue = 0 }, s_Id .. '/others')
	self:AddNode(s_Sampler, { ['$type'] = 'SwitcherNodeData', Trigger = s_Sampler.Trigger, Value = s_Silent, DefaultCaseValue = -1,
		Outputs = { s_Case } }, s_Id .. '/switcher')
	s_Sampler.Trigger = s_Start
end

-- ---------------------------------------------------------------------------------------------
-- Copies

---The name and the identifiers of something new that follows from p_Key.
local function NewAsset(p_Key, p_End)
	local s_Id = EbxEdits.DeriveGuid(p_Key):lower()

	return { name = 'Sound/Authored/' .. s_Id:gsub('-', '') .. p_End, partition = s_Id, instance = EbxEdits.DeriveGuid(p_Key .. '/root'):lower() }
end

---A copy of a sound with some layers changed. The same recordings in the same layers give the same copy.
---@param p_Game GamePartitions
---@param p_Request table { base = the partition of the sound, layers = { layer, recordings = stored files | wave = a partition of
---the game, or neither for silence }, heardByOthers = ids of the layers that the player who holds the weapon does not hear }
---@param p_Recordings table<string, table> by stored file: { hash, loops } of Rime's report
---@return table made { sound = { name, partition, instance }, partitions, waves, uses } for build_sound
function SoundGraph.Copy(p_Game, p_Request, p_Recordings)
	local s_Base = p_Game:Open(p_Request.base)
	local s_Key, s_Changes = { s_Base.PartitionGuid }, { table.unpack(p_Request.layers) }
	table.sort(s_Changes, function(a, b) return a.layer < b.layer end)

	for _, l_Change in ipairs(s_Changes) do
		table.insert(s_Key, l_Change.layer .. '=' .. (l_Change.wave or ''))

		for _, l_File in ipairs(l_Change.recordings or {}) do
			table.insert(s_Key, p_Recordings[l_File].hash)
		end
	end

	local s_Others = { table.unpack(p_Request.heardByOthers or {}) }
	table.sort(s_Others)
	table.move(s_Others, 1, #s_Others, #s_Key + 1, s_Key)

	-- MapEditor tells records apart by their instance identifier, so the patch gets its own. The other instances keep theirs,
	-- so the layers of the copy have those of the base.
	local s_Sound = NewAsset('sound/' .. table.concat(s_Key, '/'), '')
	local s_Partition = PrefabBuilder.Moved(s_Base, s_Sound.partition, s_Sound.name)
	local s_Instances = s_Partition.Instances
	s_Instances[s_Sound.instance], s_Instances[s_Base.PrimaryInstanceGuid] = s_Instances[s_Base.PrimaryInstanceGuid], nil
	s_Partition.PrimaryInstanceGuid = s_Sound.instance

	local s_Graph = SoundGraph.New(s_Partition)

	local s_Made = { sound = s_Sound, partitions = { s_Partition }, waves = {}, uses = { s_Base.PartitionGuid } }
	local s_Layers, s_HasWave = {}, {}

	for _, l_Layer in ipairs(s_Graph:Layers()) do
		s_Layers[l_Layer.id] = l_Layer
	end

	local function Layer(p_Id)
		return s_Layers[p_Id] or Fail('The sound %s has no part %s.', GamePartitions.Root(s_Base).Name, p_Id)
	end

	local s_Recordings = {}

	for _, l_Change in ipairs(s_Changes) do
		table.insert(s_Recordings, Layer(l_Change.layer).waves[1])

		if l_Change.wave ~= nil then
			table.insert(s_Recordings, l_Change.wave)
		end
	end

	p_Game:Load(s_Recordings)

	for _, l_Change in ipairs(s_Changes) do
		local s_Layer = Layer(l_Change.layer)
		local s_Old = OpenWave(p_Game, s_Layer.waves[1])

		if l_Change.wave ~= nil then
			local s_Wave = OpenWave(p_Game, l_Change.wave)
			local s_Channels, s_OldChannels = GamePartitions.Root(s_Wave).ChannelCount, GamePartitions.Root(s_Old).ChannelCount

			if s_Channels ~= s_OldChannels then
				Fail('%s has %d channels and the replaced recording has %d.', GamePartitions.Root(s_Wave).Name, s_Channels, s_OldChannels)
			end

			s_Graph:Play(s_Layer, RefTo(s_Wave), #VariationOf(s_Wave).Segments > 1, false)
			table.insert(s_Made.uses, s_Wave.PartitionGuid)
		elseif l_Change.recordings == nil and s_Layer.switcher == nil then
			s_Layer.sampler.Trigger = Constant(0)
		else
			-- The sampler reads the channel count of the wave that its parameter picks, so an emptied layer needs one that is silent.
			local s_Files = l_Change.recordings or {}
			-- The other choices of a switcher need the loop of the sampler, so a recording without one ends in silence that repeats.
			local s_KeepsLooping = s_Layer.switcher ~= nil and s_Layer.sampler.Loop ~= 'LtNone'
			local s_WaveKey = { 'wave', s_Old.PartitionGuid, tostring(s_KeepsLooping) }

			for _, l_File in ipairs(s_Files) do
				table.insert(s_WaveKey, p_Recordings[l_File].hash)
			end

			local s_Wave = NewAsset(table.concat(s_WaveKey, '/'), '_Wave')

			-- Several layers can play the same.
			if not s_HasWave[s_Wave.partition] then
				s_HasWave[s_Wave.partition] = true
				table.insert(s_Made.waves, { name = s_Wave.name, id = s_Wave.partition, instance = s_Wave.instance, replaces = s_Old.PartitionGuid,
					keepsLooping = s_KeepsLooping, recordings = l_Change.recordings })
			end

			s_Graph:Play(s_Layer, Ref(s_Wave.partition, s_Wave.instance), #s_Files > 0 and p_Recordings[s_Files[1]].loops, true)
		end
	end

	-- The layers for others by the sampler that plays them.
	local s_Samplers, s_BySampler = {}, {}

	for _, l_Id in ipairs(s_Others) do
		local s_Layer = Layer(l_Id)

		if s_BySampler[s_Layer.sampler] == nil then
			s_BySampler[s_Layer.sampler] = {}
			table.insert(s_Samplers, s_BySampler[s_Layer.sampler])
		end

		table.insert(s_BySampler[s_Layer.sampler], s_Layer)
	end

	for _, l_Layers in ipairs(s_Samplers) do
		s_Graph:PlayForOthers(l_Layers)
	end

	return s_Made
end

return SoundGraph
