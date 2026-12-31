-- The level of a new map: the settings of a level of the game, flat ground and light. The objects of that level are not in it.
local NewMapLevel = {}

local EbxEdits = require '__shared/EbxEdits'
local GamePartitions = require 'GamePartitions'
local PrefabBuilder = require 'PrefabBuilder'

local Ref, RefTo = PrefabBuilder.Ref, PrefabBuilder.RefTo

-- The level of the game that gives a new map the materials of its ground and what every level has, for Rime.
NewMapLevel.TEMPLATE = {
	level = 'levels/mp_012/mp_012',
	terrain = 'levels/mp_012/terrain/mp_012',
	-- The game asks a level for these by their names.
	partitions = {
		'systems/terrain/grey50percentrgb', 'systems/terrain/grey50percentdxt1', 'systems/terrain/noisetexture2d',
		'systems/decalvolume/projectionidlookup'
	},
	superbundles = { 'win32/globals', 'win32/weapons' },
	-- The game leaves the weapons to the bundle of each level.
	prefixes = { 'animations/antanimations/', 'weapon_shaderstateassets/' },
	bundles = {
		'Settings_Win32', 'GameConfigLight_Win32', 'UiPlaying', 'UiEndOfRound', 'UiPreEndOfRound', 'UiLoadingMp', 'UiLoadingSp', 'Loading_Music'
	}
}

local INCLUSION = 'levellayerinclusion'

-- The day of Kharg Island. The sky and its sun are turned, so that the sun stands beside the line between the two bases.
local LIGHT = 'levels/mp_018/lighting/ve_mp018_night'
local SKY_TURN = 90
-- The only light in the shade without Enlighten, black on Kharg Island. A wall in the shade gets 5.5 % of the sun, day maps of the
-- game with Enlighten have 4 to 7 %.
local SKY_COLOR, GROUND_COLOR = { x = 0.095, y = 0.095, z = 0.11 }, { x = 0.105, y = 0.08, z = 0.06 }

-- In meters. Rime makes this much ground behind each side of the map, and the ground is not smaller than TERRAIN_SIZE.
local MARGIN, TERRAIN_SIZE = 64, 1024

---The side of the square that the minimap shows, in meters. It has some ground around the map, because the game repeats the last
---texels outside of it.
function NewMapLevel.MinimapSize(p_Request)
	return math.max(p_Request.width, p_Request.length) + 2 * MARGIN
end

---The side of the ground that Rime makes.
local function TerrainSize(p_Request)
	local s_Size = TERRAIN_SIZE

	while s_Size < NewMapLevel.MinimapSize(p_Request) do
		s_Size = s_Size * 2
	end

	return s_Size
end

---The only instance of a type.
local function Only(p_Partition, p_Type)
	local _, s_Instance = GamePartitions.Each(p_Partition, p_Type)()

	return s_Instance
end

---@param p_Game GamePartitions
---@param p_Request table { id, level, title, width, length }. The identifiers derive from id.
---@param p_SubWorlds table[] { name, mode } of each game mode. The bundle of the level that has the mode ends with name.
---@param p_Placed table|nil the partition of PlacedObjects
---@param p_World table|nil what PlacedObjects gives with it
---@return table[] partitions
---@return string[] pictures the names of the textures in it, which Rime makes. The minimap that the author loads takes their place.
function NewMapLevel.Build(p_Game, p_Request, p_SubWorlds, p_Placed, p_World)
	local s_Folder = 'Levels/' .. p_Request.level
	local s_TerrainName = s_Folder .. '/Terrain/' .. p_Request.level
	p_Game:Load({ NewMapLevel.TEMPLATE.level, LIGHT, INCLUSION })

	local function Key(p_Name)
		return EbxEdits.DeriveGuid(p_Request.id .. '/level/' .. p_Name):lower()
	end

	local s_Partitions = {}

	---Adds a partition with an asset.
	---@param p_Others table|nil its other instances by their identifiers
	local function Asset(p_Name, p_Asset, p_Others)
		local s_Instances = p_Others or {}
		s_Instances[Key(p_Name .. ' asset')] = p_Asset
		local s_Partition = PrefabBuilder.Partition(Key(p_Name), Key(p_Name .. ' asset'), s_Instances)
		table.insert(s_Partitions, s_Partition)

		return s_Partition
	end

	local s_Pictures = {}

	local function Picture(p_Name)
		local s_Picture = Asset(p_Name, { ['$type'] = 'TextureAsset', Name = s_Folder .. '/Minimap/' .. p_Name })
		table.insert(s_Pictures, s_Picture.Name)

		return RefTo(s_Picture)
	end

	local function DistanceField(p_Name)
		return RefTo(Asset(p_Name .. ' field', {
			['$type'] = 'UIDistanceFieldAsset', Name = s_Folder .. '/Minimap/' .. p_Name .. '_field', DistanceFieldTexture = Picture(p_Name)
		}))
	end

	local s_Terrain = Asset('terrain', { ['$type'] = 'TerrainData', Name = s_TerrainName })
	Asset('terrain tree', { ['$type'] = 'TerrainStreamingTreeAsset', Name = s_TerrainName .. '.StreamingTree' })
	Asset('terrain decals', { ['$type'] = 'TerrainDecalsData', Name = s_TerrainName .. '.Decals' })
	local s_Ground = Asset('ground', {
		['$type'] = 'WorldPartData', Name = s_Folder .. '/' .. p_Request.level .. '/Ground', Enabled = true, Objects = { Ref(Key('ground'), Key('terrain entity')) }
	}, {
		[Key('terrain entity')] = { ['$type'] = 'TerrainEntityData', Enabled = true, Visible = true, TerrainAsset = RefTo(s_Terrain) }
	})

	local s_Light = PrefabBuilder.Moved(p_Game:Open(LIGHT), Key('light'), s_Folder .. '/Lighting/VE_' .. p_Request.level)
	table.insert(s_Partitions, s_Light)
	local s_Sun, s_Sky = Only(s_Light, 'OutdoorLightComponentData'), Only(s_Light, 'SkyComponentData')
	s_Sun.SunRotationX, s_Sun.SkyColor, s_Sun.GroundColor = s_Sun.SunRotationX + SKY_TURN, SKY_COLOR, GROUND_COLOR
	s_Sky.PanoramicRotation = s_Sky.PanoramicRotation + SKY_TURN / 360

	local s_Level = PrefabBuilder.Moved(p_Game:Open(NewMapLevel.TEMPLATE.level), Key('level'), s_Folder .. '/' .. p_Request.level)
	table.insert(s_Partitions, s_Level)
	local s_Data = GamePartitions.Root(s_Level)
	s_Data.LevelDescription.Name = p_Request.title
	s_Data.WorldSizeXZ = math.max(s_Data.WorldSizeXZ, TerrainSize(p_Request))
	s_Data.EnlightenShaderDatabase = nil
	s_Data.PropertyConnections, s_Data.LinkConnections, s_Data.EventConnections, s_Data.Objects = nil, nil, nil, {}

	local s_Minimap = Only(s_Level, 'UILevelDescriptionComponent').MinimapData
	s_Minimap.WorldCenter, s_Minimap.WorldSize = { x = 0, y = 0 }, NewMapLevel.MinimapSize(p_Request)
	s_Minimap.DetailTexture, s_Minimap.DetailTextureTint = Picture('photo'), { x = 0, y = 0, z = 0, w = 0 }
	s_Minimap.Detail.DistanceField, s_Minimap.Vegetation.DistanceField = DistanceField('houses'), DistanceField('roads')

	---@return table the reference to it
	local function Add(p_Name, p_Instance)
		s_Level.Instances[Key(p_Name)] = p_Instance

		return Ref(s_Level.PartitionGuid, Key(p_Name))
	end

	local function AddObject(p_Name, p_Object)
		p_Object.IndexInBlueprint = #s_Data.Objects
		table.insert(s_Data.Objects, Add(p_Name, p_Object))
	end

	-- Rime fills it.
	s_Data.RegistryContainer = Add('registry', { ['$type'] = 'RegistryContainer' })

	local s_Parts = {}

	local function AddPart(p_Name, p_Partition, p_Id)
		AddObject(p_Name, { ['$type'] = 'WorldPartReferenceObjectData', Blueprint = Ref(p_Partition.PartitionGuid, p_Id) })
		table.insert(s_Parts, { partition = p_Partition, objects = p_Partition.Instances[p_Id].Objects })
	end

	AddPart('ground reference', s_Ground, s_Ground.PrimaryInstanceGuid)
	AddObject('light reference', { ['$type'] = 'VisualEnvironmentReferenceObjectData', Blueprint = RefTo(s_Light), Priority = 2001 })

	if p_Placed ~= nil then
		for _, l_Id in ipairs(p_World.parts) do
			AddPart(p_Placed.Instances[l_Id].Name .. ' reference', p_Placed, l_Id)
		end
	end

	local s_Criterion = GamePartitions.Root(p_Game:Open(INCLUSION)).Criteria[1]

	for _, l_SubWorld in ipairs(p_SubWorlds) do
		local s_Setting = Add(l_SubWorld.mode .. ' setting',
			{ ['$type'] = 'SubWorldInclusionSetting', Criterion = s_Criterion, EnabledOptions = { l_SubWorld.mode } })

		AddObject(l_SubWorld.mode, {
			['$type'] = 'SubWorldReferenceObjectData', BundleName = s_Folder .. '/' .. l_SubWorld.name, AutoLoad = true,
			StreamRealm = 'StreamRealm_Both',
			InclusionSettings = Add(l_SubWorld.mode .. ' settings', { ['$type'] = 'SubWorldInclusionSettings', Settings = { s_Setting } })
		})
	end

	-- The objects of the parts are numbered after those of the level.
	local s_Index = #s_Data.Objects

	for _, l_Part in ipairs(s_Parts) do
		for _, l_Object in ipairs(l_Part.objects) do
			l_Part.partition.Instances[l_Object.InstanceGuid].IndexInBlueprint = s_Index
			s_Index = s_Index + 1
		end
	end

	PrefabBuilder.KeepReached(s_Level)

	return s_Partitions, s_Pictures
end

return NewMapLevel
