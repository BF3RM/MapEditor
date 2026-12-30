-- The spawn protection of ready-made objects and the cameras of the spawn screen, in prefabs of the project (PrefabBuilder).
local ReadySpawns = {}

local Id = require('__shared/Modules/AssetFactory').NameHash
local GamePartitions = require 'GamePartitions'
local ModeEdits = require 'ModeEdits'
local ModePrefabs = require 'ModePrefabs'
local PrefabBuilder = require 'PrefabBuilder'
local Transforms = require 'Transforms'

-- In place of a team, for a camera that both teams share.
ReadySpawns.BOTH = 'both'

-- ---------------------------------------------------------------------------------------------
-- Cameras

---The place of a camera, whose arrow points into the picture. A camera of the game looks along its back.
function ReadySpawns.ViewPlace(p_Camera)
	return { x = p_Camera.x, y = p_Camera.y, z = p_Camera.z, rot = p_Camera.rot + 180 }
end

---The ready-made camera that a team sees on the spawn screen, or nil. The last one counts.
function ReadySpawns.CameraFor(p_Objects, p_Team)
	for i = #p_Objects, 1, -1 do
		local s_Use = p_Objects[i].type == 'camera' and p_Objects[i].v.use

		if s_Use and s_Use ~= 'link' and (p_Team == ReadySpawns.BOTH or s_Use == p_Team) then
			return p_Objects[i]
		end
	end
end

---A camera behind and above a place, which it looks at along its back.
local function Overview()
	local s_Sin, s_Cos = math.sin(math.rad(35)), math.cos(math.rad(35))

	return {
		right = { x = -1, y = 0, z = 0 }, up = { x = 0, y = s_Cos, z = s_Sin }, forward = { x = 0, y = s_Sin, z = -s_Cos },
		trans = { x = 0, y = 70 * s_Sin, z = -70 * s_Cos }
	}
end

---The view of a team on the spawn screen: that of its ready-made camera, or else one over a place.
---@param p_At table|nil the place, the middle of this prefab without it
function ReadySpawns.View(p_Map, p_Team, p_At)
	local s_Camera = ReadySpawns.CameraFor(p_Map.build.ready, p_Team)

	if s_Camera ~= nil then
		return p_Map:At(ReadySpawns.ViewPlace(s_Camera))
	end

	return p_At == nil and Overview() or Transforms.ToWorld(Overview(), p_Map:At(p_At))
end

---Gives a camera the angle of the ready-made one of a team, if there is one.
function ReadySpawns.SetAngle(p_Map, p_Camera, p_Team)
	local s_Camera = ReadySpawns.CameraFor(p_Map.build.ready, p_Team)

	if s_Camera ~= nil then
		p_Camera.Fov = s_Camera.v.fov
	end
end

---Each team sees a flag through a camera of its own, which has the name of the flag for that team.
function ReadySpawns.SetFlagAngles(p_Map, p_Letter)
	for _, l_Wire in ipairs(GamePartitions.Root(p_Letter).PropertyConnections or {}) do
		local s_Camera = p_Letter.Instances[GamePartitions.IdOf(l_Wire.Target)]

		if l_Wire.TargetFieldId == Id('NameId') and GamePartitions.Is(s_Camera, GamePartitions.CAMERAS) then
			ReadySpawns.SetAngle(p_Map, s_Camera, l_Wire.SourceFieldId == ModePrefabs.FLAG_NAMES.us and 'us' or 'ru')
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- Spawn protection

---What has the spawn protection of a flag or base: itself, or else the score rule.
function ReadySpawns.ProtectionFor(p_Map, p_Object)
	if p_Object ~= nil and p_Object.v.protect then
		return p_Object
	end

	local s_Ready = p_Map.build.ready

	for i = #s_Ready, 1, -1 do
		if s_Ready[i].type == 'score' and s_Ready[i].v.protect then
			return s_Ready[i]
		end
	end
end

function ReadySpawns.ProtectSpawn(p_Spawn, p_Protection)
	local s_Values = p_Protection.v
	p_Spawn.SpawnProtectionRadius = s_Values.enemy
	p_Spawn.SpawnProtectionFriendlyKilledCount = ModeEdits.Whole(s_Values.deaths)
	p_Spawn.SpawnProtectionFriendlyKilledTime = s_Values.deathTime
	p_Spawn.SpawnProtectionCheckAllTeams = s_Values.allTeams
end

---@param p_Partition table a copy of a prefab
function ReadySpawns.ProtectSpawns(p_Partition, p_Protection)
	for _, l_Spawn in GamePartitions.Each(p_Partition, 'CharacterSpawnReferenceObjectData') do
		ReadySpawns.ProtectSpawn(l_Spawn, p_Protection)
	end
end

local function SetAngles(p_Map, p_Partition, p_Team)
	for _, l_Camera in GamePartitions.Each(p_Partition, GamePartitions.CAMERAS) do
		local s_Team = ModePrefabs.RUSH_CAMERAS[l_Camera.NameId] or p_Team

		if s_Team ~= nil then
			ReadySpawns.SetAngle(p_Map, l_Camera, s_Team)
		end
	end
end

---Makes the copy of the level's spawner that has the spawn protection of a base. RushRules chose its identifier.
function ReadySpawns.ProtectedRushSpawner(p_Map, p_Base)
	local s_Spawner = p_Base.rush.spawner
	local s_Copy = PrefabBuilder.Moved(p_Map:Open(s_Spawner.name), s_Spawner.partition, p_Map.blueprint.Name .. '_spawn_' .. p_Base.id)
	table.insert(p_Map.build.partitions, s_Copy)
	ReadySpawns.ProtectSpawns(s_Copy, p_Base)
	SetAngles(p_Map, s_Copy)
end

---Makes a copy of a prefab refer to a copy of another one.
---@return string the id of the object that refers to it
function ReadySpawns.UseCopy(p_Outer, p_Original, p_Copy)
	for l_Id, l_Object in GamePartitions.Each(p_Outer, GamePartitions.OBJECTS) do
		if type(l_Object.Blueprint) == 'table' and l_Object.Blueprint.PartitionGuid == p_Original.PartitionGuid then
			l_Object.Blueprint = PrefabBuilder.RefTo(p_Copy)

			return l_Id
		end
	end

	error(p_Outer.Name .. ' has no object of ' .. p_Original.Name)
end

---Places a prefab that has spawns and their cameras. Spawn protection and the angle of a camera have no field, so it is a copy
---when a ready-made object sets them.
---@param p_Team string the team of the prefab, or BOTH
---@param p_Options table|nil { set, at, spawner }: the base that uses it, its place, and the name of the prefab inside it that has
---its spawner, if it does not have that itself
function ReadySpawns.Prefab(p_Map, p_Name, p_Asset, p_Team, p_Options)
	local s_Options = p_Options or {}
	local s_Protection = ReadySpawns.ProtectionFor(p_Map, s_Options.set)
	local s_At = s_Options.at or p_Map.origin

	if s_Protection == nil and ReadySpawns.CameraFor(p_Map.build.ready, p_Team) == nil then
		return p_Map:Prefab(p_Name, p_Asset, s_At)
	end

	local function CopyOf(p_CopyName, p_Partition)
		return p_Map:Copy(p_CopyName .. ' settings', 'spawn_' .. p_CopyName:gsub(' ', '_'), p_Partition)
	end

	local s_Copy = CopyOf(p_Name, p_Map:Open(p_Asset))

	if s_Protection ~= nil and s_Options.spawner ~= nil then
		local s_Spawner = p_Map:Open(s_Options.spawner)
		local s_SpawnerCopy = CopyOf(p_Name .. ' spawner', s_Spawner)
		ReadySpawns.ProtectSpawns(s_SpawnerCopy, s_Protection)
		ReadySpawns.UseCopy(s_Copy, s_Spawner, s_SpawnerCopy)
	elseif s_Protection ~= nil then
		ReadySpawns.ProtectSpawns(s_Copy, s_Protection)
	end

	SetAngles(p_Map, s_Copy, p_Team)

	return p_Map:Reference(p_Name, s_Copy, p_Map:At(s_At))
end

return ReadySpawns
