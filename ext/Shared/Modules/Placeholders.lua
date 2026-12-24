---@class Placeholders
---Objects placed as markers rather than instantiated (GH #393, #394).
---
---Spawning these blueprints faults NATIVELY: the client dies ~3s later with no Lua error, no JS error and no
---crash dump — the log simply stops (GH #393). Established by controlled tests: an ordinary
---SpatialPrefabBlueprint spawns fine, a LogicPrefabBlueprint spawns fine, and CapturePointPrefab
---dies whether networked or not, so it is neither prefab type nor replication.
---
---These objects don't need to work in the editor. They need to be placeable and saveable so the
---level loader emits a real one at generation time, which is what the placeholder path gives us.
Placeholders = class 'Placeholders'

---@type Logger
local m_Logger = Logger("Placeholders", false)

-- The blueprint of a start position of a new map, in lower case.
Placeholders.START_POSITION = '^levels/editormap/%w+/.*_spawn_%d+$'

-- Deliberately a conservative PATH match rather than an inferred rule: the principled candidate
-- ("carries an InterfaceDescriptorData with connections") over-matches today, since logic prefabs
-- have connections and spawn fine. Extend this list as more offenders are found; a false positive
-- costs a live preview, a false negative costs the client.
local PLACEHOLDER_NAME_PATTERNS = {
	-- UNANCHORED on purpose. These were '^gameplay/level_setups/' and '^weapons/', which match
	-- base-game paths only: map-pack content is prefixed ("XP5/Gameplay/Level_Setups/...",
	-- "XP5/Weapons/..."), so every DLC copy of a blueprint known to fault sailed straight past the
	-- guard and was instantiated anyway.
	'gameplay/level_setups/',  -- capture points, gamemode components (verified: CapturePointPrefab_HQ)
	'weapons/',                -- SoldierWeaponBlueprint (verified: Weapons/SV98/SV98)

	-- Gamemode flags kill the SERVER when instantiated. Found by sweeping the blueprint catalog
	-- one spawn at a time (tools/e2e/spawn_sweep_e2e.py): XP5/Gameplay/GameModes/Flags/
	-- FlagConquestRussia took the server down, and nothing in the old list came close to matching
	-- it. This is the same class as level_setups -- gameplay logic that expects a running gamemode
	-- around it -- and it is why "I spawned some random stuff and it crashed" was so easy to hit.
	'gameplay/gamemodes/',

	-- Conquest flags, wherever they live. FlagConquestRussia killed the server from TWO different
	-- paths -- XP5/Gameplay/GameModes/Flags/ and Objects/FlagpoleMobile_01/ -- so this matches the
	-- blueprint itself rather than a directory. A flag expects a gamemode's capture-point logic
	-- around it; instantiated on its own it takes the server with it.
	'flagconquest',

	-- The small flags differ from FlagConquestRussia in numbers and references only: the same entities, animation included.
	'flagsmallconquest',

	-- Back to Karkand keeps the capture points and bases of Capture the Flag outside of level_setups. The capture points
	-- have the logic of CapturePointPrefab_HQ, the bases and the ProgressReturn logic place a FlagConquest.
	'gameplay/capturepointprefab_',
	'gameplay/ctf_[ru][us]_base',
	'gameplay/ctf_flag_team%d_progressreturn',

	-- The bases, flags, spawns and Rush stations of a new map. A copy becomes part of its game mode when the level loads again.
	'^levels/editormap/%w+/base_',
	'^levels/editormap/%w+/flag_',
	Placeholders.START_POSITION,
	'^levels/editormap/%w+/.*_station_%a$',
}

function Placeholders:__init()
	-- Instance ids for synthetic placeholder entities. Kept far above real engine instance ids so it
	-- can never collide with one (the WebUI keys its entity map by this).
	self.m_PlaceholderInstanceId = 2000000000
end

---@param p_Name string blueprint name
---@return boolean
function Placeholders:IsPlaceholderBlueprint(p_Name)
	if p_Name == nil then
		return false
	end

	local s_Lower = tostring(p_Name):lower()

	for _, l_Pattern in ipairs(PLACEHOLDER_NAME_PATTERNS) do
		if string.find(s_Lower, l_Pattern) ~= nil then
			return true
		end
	end

	return false
end

--- Place an object WITHOUT instantiating it: build the GameObject by hand, give it one synthetic
--- spatial entity so it stays visible and clickable, and register it exactly like a real spawn.
--- Everything the level loader needs (blueprintCtrRef, transform, variation, overrides) is carried
--- and saved, so the generated level contains the genuine prefab.
function Placeholders:SpawnPlaceholder(p_GameObjectGuid, p_SenderName, p_BlueprintPartitionGuid,
									   p_BlueprintInstanceGuid, p_ParentData, p_LinearTransform,
									   p_Variation, p_Overrides, p_TimeStamp, p_Blueprint, p_ObjectBlueprint)
	local s_Guid = Guid(tostring(p_GameObjectGuid))

	-- parentData arrives as a PLAIN table: it is JSON from the WebUI command, and
	-- GameObjectParentData:GetRootParentData() returns a raw table too. GetGameObjectTransferData
	-- calls parentData:GetTable(), so it has to be wrapped or that throws (and the throw happens
	-- inside the GameObjectReady handler, where it is swallowed — the object then exists in Lua but
	-- never reaches the WebUI). Wrapping an existing instance is harmless, so this is unconditional.
	local s_ParentData = GameObjectParentData(p_ParentData or GameObjectParentData:GetRootParentData())

	---@type GameObject
	local s_GameObject = GameObject {
		guid = s_Guid,
		name = p_ObjectBlueprint.name,
		parentData = s_ParentData,
		transform = LinearTransform(p_LinearTransform):Clone(),
		variation = p_Variation or 0,
		origin = GameObjectOriginType.Custom,
		timeStamp = p_TimeStamp or GameObjectManager:NextTimeStamp(),
		isDeleted = false,
		isEnabled = true,
		gameEntities = {},
		children = {},
		realm = Realm.Realm_ClientAndServer,
		originalRef = CtrRef({}),
		overrides = p_Overrides,
		creatorName = p_SenderName,
		isPlaceholder = true,
	}

	s_GameObject.blueprintCtrRef = CtrRef {
		typeName = p_Blueprint.typeInfo.name,
		name = p_ObjectBlueprint.name,
		partitionGuid = tostring(p_BlueprintPartitionGuid),
		instanceGuid = tostring(p_BlueprintInstanceGuid),
	}

	self:Mark(s_GameObject)
	GameObjectManager:EnterInPrefab(s_GameObject)
	GameObjectManager:AddGameObjectToTable(s_GameObject)

	if SharedUtils:IsClientModule() then
		Symbols:Add(s_GameObject, p_ObjectBlueprint)
	end

	m_Logger:Write('Placed (not instantiated) ' .. tostring(p_ObjectBlueprint.name))

	Events:DispatchLocal("GameObjectManager:GameObjectReady", s_GameObject)

	return true
end

---Whether an object is a start position of a new map.
function Placeholders:IsStartPosition(p_GameObject)
	return tostring(p_GameObject.name):lower():find(self.START_POSITION) ~= nil
end

--- Gives an object without a visible entity one synthetic spatial entity, so that the WebUI has a box for it.
function Placeholders:Mark(p_GameObject)
	local s_Stub = PlaceholderEntity {
		instanceId = self:NextPlaceholderInstanceId(),
		typeName = p_GameObject.blueprintCtrRef.typeName,
	}
	p_GameObject.gameEntities[s_Stub.instanceId] = s_Stub
end

function Placeholders:NextPlaceholderInstanceId()
	self.m_PlaceholderInstanceId = self.m_PlaceholderInstanceId + 1
	return self.m_PlaceholderInstanceId
end

Placeholders = Placeholders()

return Placeholders
