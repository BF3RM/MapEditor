-- Gives the cameras that the spawn screen of a map of the game shows the views of the ready-made ones, in one game mode.
--
-- The spawn screen shows the camera whose NameId is the LocationNameSid of the selected spawn. Most prefabs take both from one
-- field, so the camera has to stay, and the place of the prefab gets another view.
local DeploymentRules = {}

local Id = require('__shared/Modules/AssetFactory').NameHash
local GamePartitions = require 'GamePartitions'
local ModeEdits = require 'ModeEdits'
local ModePrefabs = require 'ModePrefabs'
local ReadySpawns = require 'ReadySpawns'
local Transforms = require 'Transforms'

local CameraFor = ReadySpawns.CameraFor
local Each, Root, SourceFieldOf = GamePartitions.Each, GamePartitions.Root, GamePartitions.SourceFieldOf

-- The fields for the camera of modes in which both teams share one: Team Deathmatch, Squad Deathmatch and Domination.
local SHARED_VIEWS = { [-953859148] = true, [2102295583] = true, [1448394917] = true }

-- The team of the camera of a base, by the field of its prefab for the name.
local BASE_NAMES = { [1118964826] = 'us', [-463771815] = 'ru' }

-- The field for that name in the prefab that the oldest maps have for the bases of both teams, and the teams by the field of the
-- sub-world for it.
local BASE_NAME = 5862152
local PLACE_NAMES = { [-1927063530] = 'us', [2022973621] = 'ru' }

local function TeamOfSpawn(p_Spawn)
	return p_Spawn.Team == 'Team1' and 'us' or 'ru'
end

local function ViewTransform(p_View)
	local s_Place = ReadySpawns.ViewPlace(p_View)

	return Transforms.New(s_Place.x, s_Place.y, s_Place.z, s_Place.rot)
end

local function SetAngle(p_Edits, p_Partition, p_Camera, p_View)
	p_Edits:Set(ModeEdits.RefIn(p_Partition, p_Camera), { 'fov' }, p_View.v.fov)
end

local function HasFixedFlag(p_Prefab)
	for _, l_Flag in Each(p_Prefab, 'CapturePointEntityData') do
		if l_Flag.CapturableType == 'CTUnableToChangeTeam' then
			return true
		end
	end

	return false
end

---The team that sees a camera when it deploys, or nil for another camera, such as that of a flag.
local function TeamOf(p_World, p_Place, p_Prefab, p_Camera, p_View)
	local s_Blueprint = Root(p_Prefab)
	local s_Camera = p_Prefab.Instances[p_Camera]

	if SHARED_VIEWS[p_View] then
		return ReadySpawns.BOTH
	end

	local s_Team = ModePrefabs.RUSH_CAMERAS[s_Camera.NameId] or BASE_NAMES[SourceFieldOf(s_Blueprint, p_Camera, Id('NameId'))]

	if s_Team ~= nil or not HasFixedFlag(p_Prefab) then
		return s_Team
	end

	local _, s_Spawn = Each(p_Prefab, 'CharacterSpawnReferenceObjectData')()

	if s_Spawn ~= nil and s_Spawn.Team ~= 'TeamNeutral' then
		return TeamOfSpawn(s_Spawn)
	end

	s_Team = PLACE_NAMES[SourceFieldOf(p_World.root, p_Place, BASE_NAME)]

	if s_Team == nil then
		error({ problem = 'No team for the camera of ' .. p_Prefab.Name .. '.' }, 0)
	end

	return s_Team
end

---Wake Island has the spawns and cameras of its bases outside a prefab.
local function LayerCameras(p_Edits, p_Cameras, p_Layer, p_Frame)
	for l_Id, l_Camera in Each(p_Layer, GamePartitions.CAMERAS) do
		if l_Camera.NameId:find('_HQ_', 1, true) then
			local s_View = nil

			for _, l_Spawn in Each(p_Layer, 'CharacterSpawnReferenceObjectData') do
				if l_Spawn.LocationNameSid == l_Camera.NameId then
					s_View = CameraFor(p_Cameras, TeamOfSpawn(l_Spawn))
					break
				end
			end

			if s_View ~= nil then
				local s_Local = Transforms.ToLocal(ViewTransform(s_View), p_Frame)
				p_Edits:Set(ModeEdits.RefIn(p_Layer, l_Id), { 'transform' },
					{ left = s_Local.right, up = s_Local.up, forward = s_Local.forward, trans = s_Local.trans })
				SetAngle(p_Edits, p_Layer, l_Id, s_View)
			end
		end
	end
end

---@param p_Seen table<string, boolean> the cameras that have their angle. Several places share the camera of one prefab.
local function PrefabCameras(p_Edits, p_Cameras, p_World, p_Layer, p_Place, p_Prefab, p_Seen)
	for _, l_Wire in ipairs(Root(p_Prefab).PropertyConnections) do
		local s_Camera = GamePartitions.IdOf(l_Wire.Target)

		if l_Wire.TargetFieldId == Id('Transform') and GamePartitions.Is(p_Prefab.Instances[s_Camera], GamePartitions.CAMERAS) then
			local s_Team = TeamOf(p_World, p_Place, p_Prefab, s_Camera, l_Wire.SourceFieldId)
			local s_View = s_Team ~= nil and CameraFor(p_Cameras, s_Team)

			if s_View then
				p_Edits:PlaceTransform(p_World, p_Layer, p_Place, l_Wire.SourceFieldId, ViewTransform(s_View))

				if not p_Seen[s_Camera] then
					p_Seen[s_Camera] = true
					SetAngle(p_Edits, p_Prefab, s_Camera, s_View)
				end
			end
		end
	end
end

---A jet of Air Superiority spawns with its team, and its prefab has a camera without a field for its transform. The prefab
---gets that field, because its places have other angles and heights.
local function JetCamera(p_Edits, p_Cameras, p_World, p_Layer, p_Place, p_Prefab, p_Seen)
	local s_Id, s_Camera = Each(p_Prefab, GamePartitions.CAMERAS)()

	if s_Id == nil then
		return
	end

	local _, s_Spawn = Each(p_Prefab, 'CharacterSpawnReferenceObjectData')()
	local s_View = CameraFor(p_Cameras, TeamOfSpawn(s_Spawn))

	if s_View == nil then
		return
	end

	local s_Field = Id('DeployView')

	if not p_Seen[s_Id] then
		p_Seen[s_Id] = true
		local s_Target = ModeEdits.RefIn(p_Prefab, p_Prefab.PrimaryInstanceGuid)
		p_Edits:AddField(s_Target, s_Field, Transforms.Text(s_Camera.Transform))
		p_Edits:Wire(s_Target, ModeEdits.Ref(Root(p_Prefab).Descriptor), s_Field, ModeEdits.RefIn(p_Prefab, s_Id), Id('Transform'))
		SetAngle(p_Edits, p_Prefab, s_Id, s_View)
	end

	p_Edits:PlaceTransform(p_World, p_Layer, p_Place, s_Field, ViewTransform(s_View))
end

---@param p_Partitions GamePartitions
---@param p_Edits ModeEdits
---@param p_Cameras table[] the ready-made deployment cameras of the mode
---@param p_Worlds table[] its sub-worlds (ModeEdits.World)
function DeploymentRules.Apply(p_Partitions, p_Edits, p_Mode, p_Cameras, p_Worlds)
	local s_Seen = {}

	for _, l_World in ipairs(p_Worlds) do
		for _, l_Reference in Each(l_World.partition, 'WorldPartReferenceObjectData') do
			local s_Layer = p_Partitions:Open(l_Reference.Blueprint)
			LayerCameras(p_Edits, p_Cameras, s_Layer, l_Reference.BlueprintTransform)

			for l_Id, l_Place in Each(s_Layer, GamePartitions.OBJECTS) do
				local s_Prefab = type(l_Place.Blueprint) == 'table' and p_Partitions:Open(l_Place.Blueprint)

				if s_Prefab and GamePartitions.Is(Root(s_Prefab), GamePartitions.PREFABS) then
					local s_Cameras = p_Mode == 'AirSuperiority0' and JetCamera or PrefabCameras
					s_Cameras(p_Edits, p_Cameras, l_World, s_Layer, l_Id, s_Prefab, s_Seen)
				end
			end
		end
	end
end

return DeploymentRules
