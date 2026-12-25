---Finds the links that end the game at level load.
---
---The game reads some links as one object and all others as a list. A link that goes into a group (a blueprint with an
---interface) goes on to every wire that starts at that input of the group, also into a group inside the group. A link that
---leaves a group goes on to every wire that starts at that output. The game ends when a link that it reads as one object
---gets two of them in this way. Two wires that start directly at such a link are safe, because the game uses one of them.
local SingleLinks = {}

local EbxEdits = require '__shared/EbxEdits'

-- The links that the game reads as one object, by the type that has them. Types that derive from it have them too.
local FIELDS = {
	AnimatedPointCloudEntityData = { 'TargetEntity' },
	AnimatedTransformEntityData = { 'EntitySpace', 'ExternalAnimatable' },
	AnimationEnumerationChoiceEntityData = { 'Enumeration' },
	AntEventEntityData = { 'Character', 'AntAnimatableComponent' },
	AntTrackData = { 'Animatable', 'StartLocator' },
	AreaProximityEntityData = { 'Geometry' },
	AreaTriggerEntityData = { 'ObjectToFollow' },
	ArtilleryStrikeEntityData = { 'Soldier' },
	BlueprintBundleLoaderEntityData = { 'SelectorEntity' },
	CameraEntityData = { 'Target' },
	CannedScenarioEntityData = { 'WarpAnimation' },
	CharacterAnimationEntityData = { 'EntitySpace', 'SoldierSpawn', 'WarpAnimationComponent' },
	CharacterAnimationSpaceEntityData = { 'EntitySpace', 'SoldierSpawn', 'WarpAnimationComponent' },
	CharacterSpawnReferenceObjectData = { 'Vehicle' },
	CharacterStateTriggerEntityData = { 'PlayerToCheck', 'NewPosition', 'NewVehiclePositionOnCharacterMove' },
	CombatActionTriggerEntityData = { 'Geometry' },
	CoverPrepareFireEntityData = { 'Character' },
	FollowWaypointsEntityData = { 'Waypoints', 'Follower' },
	LookAtTriggerEntityData = { 'ObjectToFollow' },
	MapMarkerEntityData = { 'Spawner', 'StaticModel' },
	ModelAnimationEntityData = { 'SkinnedModel' },
	PlayerCameraEntityData = { 'Target' },
	SpawnReferenceObjectData = { 'SelectorEntity' },
	StateEventGateEntityData = { 'PlayerToCheck' },
	SyncAnimationsEntityData = { 'Sequencer' },
	TargetCameraEntityData = { 'Target' },
	UnderFireTriggerEntityData = { 'ObjectToFollow' },
	VehicleEntityData = { 'SpawnState' },
	VehicleSpawnReferenceObjectData = { 'AirDropCarrier' },
	VehicleStateTriggerEntityData = { 'VehicleToCheck' },
	WaypointTriggerEntityData = { 'Spawn', 'Waypoint' },
	WeaponLagEntityData = { 'Soldier' },
	WeaponStateEntityData = { 'SoldierSpawn' },
}

-- A record changes where links go when its path goes through one of these lists or ends at one of these fields.
local LISTS = { linkConnections = true, inputLinks = true, outputLinks = true }
local FIELDS_OF_GROUP = { descriptor = true, blueprint = true }

-- For wires that go around in a circle.
local MAX_STEPS = 64

-- Field id -> { { type, name }, ... }
local m_Fields = {}

for l_Type, l_Names in pairs(FIELDS) do
	for _, l_Name in ipairs(l_Names) do
		local s_Id = MathUtils:FNVHash(l_Name)
		m_Fields[s_Id] = m_Fields[s_Id] or {}
		table.insert(m_Fields[s_Id], { type = l_Type, name = l_Name })
	end
end

local function m_Key(p_Container)
	return tostring(p_Container.instanceGuid):lower()
end

local function m_NameIn(p_TypeInfo, p_Id)
	for _, l_Field in ipairs(m_Fields[p_Id] or {}) do
		if EbxEdits.IsA(p_TypeInfo, l_Field.type) then
			return l_Field.name
		end
	end

	return nil
end

---The text for a link that the game reads as one object, or nil for a list.
local function m_Single(p_Container, p_Id)
	local s_TypeInfo = p_Container.typeInfo
	local s_Type = s_TypeInfo.name:gsub('Data$', '')
	local s_Name = m_NameIn(s_TypeInfo, p_Id)

	if s_Name ~= nil then
		return s_Name .. ' of ' .. s_Type
	end

	-- Its links have the names of the parameters of the voice over.
	if EbxEdits.IsA(s_TypeInfo, 'VoiceOverEventEntityData') then
		return s_Type
	end

	-- The links of its tracks can have other names.
	if EbxEdits.IsA(s_TypeInfo, 'SequenceEntityData') then
		for _, l_Track in ipairs(EbxEdits.Typed(p_Container).customSequenceTracks) do
			for _, l_Link in ipairs(CustomSequenceTrackData(l_Track).outputLinkMap) do
				s_Name = l_Link.sequenceLinkID == p_Id and m_NameIn(l_Track.typeInfo, l_Link.trackLinkID)

				if s_Name then
					return s_Name .. ' of ' .. s_Type
				end
			end
		end
	end

	return nil
end

local function m_Ids(p_Links)
	local s_Ids = {}

	for _, l_Link in ipairs(p_Links) do
		s_Ids[l_Link.id] = true
	end

	return s_Ids
end

---The groups that were read for one check. wires has the links of a blueprint where they differ from its data, and
---blueprints those of the references whose blueprint the author changed, both by instance guid in lower case.
local Reader = {}
Reader.__index = Reader

---What a wire can go through in a blueprint.
function Reader:Read(p_Blueprint)
	local s_Key = m_Key(p_Blueprint)

	if self.groups[s_Key] ~= nil then
		return self.groups[s_Key]
	end

	local s_Blueprint = EbxEdits.Typed(p_Blueprint)
	local s_Interface = s_Blueprint.descriptor
	local s_Group = {
		name = s_Blueprint.name:match('[^/]*$'),
		object = s_Blueprint:Is('ObjectBlueprint') and s_Blueprint.object or nil,
		interface = s_Interface and m_Key(s_Interface),
		inputs = m_Ids(s_Interface and s_Interface.inputLinks or {}),
		outputs = m_Ids(s_Interface and s_Interface.outputLinks or {}),
		-- { source, id, wires }, one for each link that has wires, and the same by source and id.
		links = {},
		bySource = {},
	}
	self.groups[s_Key] = s_Group

	for _, l_Wire in ipairs(self.wires[s_Key] or s_Blueprint.linkConnections) do
		if l_Wire.source ~= nil then
			local s_Source = m_Key(l_Wire.source) .. l_Wire.sourceFieldId
			local s_Link = s_Group.bySource[s_Source]

			if s_Link == nil then
				s_Link = { source = l_Wire.source, id = l_Wire.sourceFieldId, wires = {} }
				s_Group.bySource[s_Source] = s_Link
				table.insert(s_Group.links, s_Link)
			end

			table.insert(s_Link.wires, { target = l_Wire.target, id = l_Wire.targetFieldId })
		end
	end

	return s_Group
end

---The group that a reference places, or nil.
function Reader:Below(p_Container)
	if not p_Container:Is('ReferenceObjectData') or p_Container.isLazyLoaded then
		return nil
	end

	local s_Blueprint = self.blueprints[m_Key(p_Container)] or ReferenceObjectData(p_Container).blueprint

	-- A SubWorldReferenceObjectData names its subworld by bundle.
	if s_Blueprint == nil and p_Container:Is('SubWorldReferenceObjectData') then
		s_Blueprint = ResourceManager:SearchForDataContainer(SubWorldReferenceObjectData(p_Container).bundleName)
	end

	if s_Blueprint == nil or s_Blueprint.isLazyLoaded then
		return nil
	end

	return self:Read(s_Blueprint)
end

---Follows a wire to its end.
---@return integer|nil output the output of p_Group through which it leaves
---@return table|nil fork the { group, count } where it goes on to several objects
function Reader:Follow(p_Group, p_Wire, p_Step)
	if p_Wire.target == nil or p_Wire.id == 0 or p_Step > MAX_STEPS then
		return nil
	end

	local s_Target = m_Key(p_Wire.target)

	if s_Target == p_Group.interface then
		return p_Group.outputs[p_Wire.id] and p_Wire.id
	end

	local s_Below = self:Below(p_Wire.target)

	if s_Below == nil or not s_Below.inputs[p_Wire.id] then
		return nil
	end

	local s_Output, s_Fork = self:Pass(s_Below, s_Below, s_Below.interface, p_Wire.id, p_Step)

	if s_Output ~= nil then
		return self:Pass(p_Group, s_Below, s_Target, s_Output, p_Step)
	end

	return nil, s_Fork
end

---Goes on with the wires that start at an end of p_Through.
function Reader:Pass(p_Group, p_Through, p_Source, p_Id, p_Step)
	local s_Link = p_Group.bySource[p_Source .. p_Id]

	if s_Link == nil then
		return nil
	elseif #s_Link.wires > 1 then
		return nil, { group = p_Through, count = #s_Link.wires }
	end

	return self:Follow(p_Group, s_Link.wires[1], p_Step + 1)
end

---The links of a group that the game reads as one object and that leave the group, by output, and what is wrong with
---the links of the group.
---@return table<integer, string> exits
---@return string|nil problem
function Reader:Check(p_Group)
	if p_Group.exits ~= nil then
		return p_Group.exits, p_Group.problem
	end

	p_Group.exits = {}

	local function Add(p_Single, p_Output, p_Fork)
		if p_Output ~= nil then
			p_Group.exits[p_Output] = p_Single
		elseif p_Fork ~= nil then
			p_Group.problem = ('The link %s cannot go through %s, because %d wires start there and it takes only one object. ' ..
				'Remove one of them.'):format(p_Single, p_Fork.group.name, p_Fork.count)
		end
	end

	for _, l_Link in ipairs(p_Group.links) do
		local s_Single = m_Single(l_Link.source, l_Link.id)

		if s_Single ~= nil then
			-- The game uses only one of these wires, but not always that which was made first.
			for _, l_Wire in ipairs(l_Link.wires) do
				Add(s_Single, self:Follow(p_Group, l_Wire, 0))
			end
		else
			local s_Below = self:Below(l_Link.source)
			s_Single = s_Below and self:Check(s_Below)[l_Link.id]

			if s_Single then
				Add(s_Single, self:Pass(p_Group, s_Below, m_Key(l_Link.source), l_Link.id, 0))
			end
		end
	end

	-- The links of the object of an ObjectBlueprint leave it without a wire.
	if p_Group.object ~= nil then
		for l_Id in pairs(m_Fields) do
			if p_Group.bySource[m_Key(p_Group.object) .. l_Id] == nil then
				p_Group.exits[l_Id] = p_Group.exits[l_Id] or m_Single(p_Group.object, l_Id)
			end
		end
	end

	return p_Group.exits, p_Group.problem
end

---Why the game would end with the links of one of p_Containers, or nil. Only those that are blueprints have links.
---@param p_Containers table<any, DataContainer>
---@param p_Wires table<string, table[]>|nil the links of blueprints that are not as in their data
---@param p_Blueprints table<string, DataContainer>|nil the blueprints of references that are not as in their data
---@return string|nil
function SingleLinks.Problem(p_Containers, p_Wires, p_Blueprints)
	local s_Reader = setmetatable({ groups = {}, wires = p_Wires or {}, blueprints = p_Blueprints or {} }, Reader)

	return WithLuaCollectorPaused(function()
		for _, l_Container in pairs(p_Containers) do
			if l_Container:Is('Blueprint') then
				local _, s_Problem = s_Reader:Check(s_Reader:Read(l_Container))

				if s_Problem ~= nil then
					return s_Problem
				end
			end
		end

		return nil
	end)
end

---Whether a list of EbxEdits records changes where links go.
function SingleLinks.IsChangedBy(p_Records)
	for _, l_Record in ipairs(p_Records) do
		if FIELDS_OF_GROUP[l_Record.path[#l_Record.path]] then
			return true
		end

		for _, l_Step in ipairs(l_Record.path) do
			if LISTS[l_Step] then
				return true
			end
		end
	end

	return false
end

return SingleLinks
