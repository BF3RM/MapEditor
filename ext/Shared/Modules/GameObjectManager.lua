---@class GameObjectManager
---@overload fun(p_Realm):GameObjectManager
GameObjectManager = class 'GameObjectManager'

---@type Logger
local m_Logger = Logger("GameObjectManager", false)

local ProjectLevel = require '__shared/ProjectLevel'

-- Adoption of prefabs whose owning blueprint has not arrived yet: how often to retry, how long to
-- wait before announcing them where they are, and the most that may be held at once.
local ADOPT_EVERY_FRAMES = 30
local ADOPT_GIVE_UP_FRAMES = 900
local ADOPT_MAX_HELD = 512


---@param p_Realm Realm
function GameObjectManager:__init(p_Realm)
	m_Logger:Write("Initializing GameObjectManager: " .. tostring(p_Realm))
	self.m_Realm = p_Realm
	self:RegisterVars()
	self:RegisterEvents()
end

function GameObjectManager:RegisterEvents()
	-- Drain the deferred "GameObjectReady" queue for load-injected objects a few per frame, so
	-- registering thousands of injected objects into the editor/WebUI tree doesn't block the frame
	-- (the objects already rendered NATIVELY with the level; this only makes them editable/appear
	-- in the tree, and doing it all at once on a huge save froze/crashed the client).
	Events:Subscribe("Engine:Update", self, self.OnInjectedReadyPump)
	-- Coalesce re-instantiation requests (see OnReinstantiatePump).
	Events:Subscribe("Engine:Update", self, self.OnReinstantiatePump)
	-- Apply saved overrides to load-injected objects a few per frame (see OnPendingOverridesPump).
	Events:Subscribe("Engine:Update", self, self.OnPendingOverridesPump)
end

-- How many deferred injected objects to register into the editor/tree per frame.
local INJ_READY_PER_TICK = 25

--- Drain the deferred injected-object ready queue a few per frame (spread the editor/tree
--- registration so a huge save doesn't freeze the client all at once).
--- Note the blueprint that owns an object we could not otherwise place, so it can be adopted later.
---
--- A ReferenceObjectData lives in the partition of the blueprint that declares it, so that
--- partition's primary instance is the owner. For the level's own structure that owner is a
--- LevelData -- a real root. For a vehicle's logical prefabs (Tank1pFX, TeamRadioVehicleVO,
--- DefaultRemoteGunHUD) it is the VEHICLE blueprint, and the vehicle is networked, so the client
--- has not received it yet. Those are the ones that used to pile up beside the level's world
--- groups, one set per vehicle.
---
--- Nothing is withheld from the tree on the strength of this. Two earlier attempts held objects
--- back until their owner appeared and both collapsed the tree (3272 objects -> 22, then -> 10):
--- this path is the NORMAL one for genuine roots, and no cheap test separates them reliably --
--- LevelData only indexes levels, so every subworld/worldpart-owned root looked adoptable too.
--- Objects are announced immediately as before; adoption moves the node afterwards.
function GameObjectManager:HoldForOwner(p_GameObject, p_Parent)
	if p_Parent == nil then
		return
	end

	self.m_PendingParented = self.m_PendingParented or {}

	if #self.m_PendingParented >= ADOPT_MAX_HELD then
		return
	end

	-- A reference that the editor added is not in the parsed files, only in the partition.
	local s_Owner = InstanceParser:GetOwner(p_Parent.instanceGuid) or InstanceParser:GetPrimaryInstance(p_Parent.partitionGuid)

	if s_Owner == nil then
		return
	end

	-- Owned by a level: nothing to adopt it to.
	if InstanceParser:GetLevelData(tostring(s_Owner)) ~= nil then
		return
	end

	local s_Blueprint = ResourceManager:SearchForInstanceByGuid(Guid(s_Owner))
	p_GameObject.isMadeInPlay = p_GameObject.isMadeInPlay or s_Blueprint ~= nil and
		(s_Blueprint:Is('VehicleBlueprint') or s_Blueprint:Is('SoldierBlueprint'))

	p_GameObject.pendingParentPrimary = tostring(s_Owner)
	p_GameObject.pendingParentPlace = p_Parent:Is('ReferenceObjectData') and
		ReferenceObjectData(p_Parent).blueprintTransform:Clone() or LinearTransform()
	table.insert(self.m_PendingParented, p_GameObject)
end

local function HasPartOf(p_GameObject, p_Reference)
	for _, l_Child in pairs(p_GameObject.children) do
		if l_Child.originalRef ~= nil and tostring(l_Child.originalRef.instanceGuid) == tostring(p_Reference.instanceGuid) then
			return true
		end
	end

	return false
end

---The owner of a held object, of the objects with the owning blueprint. A reference makes one part in each of them. The
---parts of vehicles have no place, so the place only decides between several owners without the part.
local function OwnerOf(p_GameObject, p_Candidates)
	local s_Owner, s_OwnerDistance = nil, math.huge

	for _, l_Candidate in ipairs(p_Candidates) do
		local s_Place = p_GameObject.pendingParentPlace * l_Candidate.transform
		local s_Distance = s_Place.trans:Distance(p_GameObject.transform.trans)

		if l_Candidate ~= p_GameObject and s_Distance < s_OwnerDistance and
			not HasPartOf(l_Candidate, p_GameObject.originalRef) then
			s_Owner, s_OwnerDistance = l_Candidate, s_Distance
		end
	end

	return s_Owner
end

--- Announce held objects once the blueprint that owns them exists on this realm.
function GameObjectManager:AdoptPendingParented()
	local s_Queue = self.m_PendingParented

	if s_Queue == nil or #s_Queue == 0 then
		self.m_AdoptTicks = 0
		return
	end

	self.m_AdoptTicks = (self.m_AdoptTicks or 0) + 1

	if self.m_AdoptTicks % ADOPT_EVERY_FRAMES ~= 0 then
		return
	end

	local s_GiveUp = self.m_AdoptTicks > ADOPT_GIVE_UP_FRAMES
	local s_Remaining = {}

	-- One pass over the objects, listed by blueprint, instead of a scan per held object.
	local s_ByBlueprint = {}

    for _, l_Candidate in pairs(self.m_GameObjects) do
		if l_Candidate.blueprintCtrRef ~= nil then
			local s_Blueprint = tostring(l_Candidate.blueprintCtrRef.instanceGuid)
			s_ByBlueprint[s_Blueprint] = s_ByBlueprint[s_Blueprint] or {}
			table.insert(s_ByBlueprint[s_Blueprint], l_Candidate)
		end
	end

	for _, l_Object in ipairs(s_Queue) do
		local s_Parent = OwnerOf(l_Object, s_ByBlueprint[l_Object.pendingParentPrimary] or {})

		if self:GetGameObject(l_Object.guid) ~= l_Object then
			-- The game destroyed it before its owner arrived.
			l_Object.pendingParentPrimary = nil
		elseif s_Parent ~= nil then
			l_Object.pendingParentPrimary = nil

			-- Re-parent WITHOUT ResolveChildObject: that assigns a fresh guid and re-keys
			-- m_GameObjects, which is right while an object is being created and destructive
			-- afterwards. Measured: doing it here collapsed the tree to twelve objects.
			l_Object.parentData = GameObjectParentData {
				guid = s_Parent.guid,
				typeName = s_Parent.blueprintCtrRef.typeName,
				primaryInstanceGuid = s_Parent.blueprintCtrRef.instanceGuid,
				partitionGuid = s_Parent.blueprintCtrRef.partitionGuid
			}

			table.insert(s_Parent.children, l_Object)

			-- MOVE the node: the tree ignores a node id it already holds, so re-announcing alone
			-- does nothing. Remove it first, then announce it again -- it comes back under its
			-- new parent, carrying its own subtree (CreateCommandActionResultsRecursively walks
			-- children), which is why this cannot strand descendants.
			if SharedUtils:IsClientModule() then
				pcall(function()
					ClientTransactionManager:AddResponse({ {
						sender = l_Object.creatorName,
						type = CARType.DeletedGameObject,
						gameObjectTransferData = l_Object:GetGameObjectTransferData(),
					} })
				end)
			end

			Events:DispatchLocal('GameObjectManager:GameObjectReady', l_Object)
		elseif s_GiveUp then
			-- Out of patience: announce it where it is, so a held object never goes missing
			-- because its owner never arrived.
			l_Object.pendingParentPrimary = nil
			Events:DispatchLocal('GameObjectManager:GameObjectReady', l_Object)
		else
			table.insert(s_Remaining, l_Object)
		end
	end

	self.m_PendingParented = s_Remaining
end

function GameObjectManager:OnInjectedReadyPump()
	-- Guarded: this pump also drains the WebUI registration queue, and a throw in adoption would
	-- take that down with it -- the tree would come up nearly empty rather than merely unparented.
	local s_Ok, s_Err = pcall(function() self:AdoptPendingParented() end)

	if not s_Ok then
		m_Logger:Error('AdoptPendingParented threw, releasing the queue: ' .. tostring(s_Err))

		for _, l_Object in ipairs(self.m_PendingParented or {}) do
			l_Object.pendingParentPrimary = nil
			pcall(function() Events:DispatchLocal('GameObjectManager:GameObjectReady', l_Object) end)
		end

		self.m_PendingParented = {}
	end

	local s_Queue = self.m_PendingInjectedReady
	if s_Queue == nil then
		return
	end

	local s_Total = #s_Queue
	if s_Total == 0 then
		return
	end

	local s_Idx = self.m_InjectedReadyIdx or 1
	local s_Done = 0
	while s_Idx <= s_Total and s_Done < INJ_READY_PER_TICK do
		local s_GameObject = s_Queue[s_Idx]
		-- Skip if it was deleted between queueing and now.
		if s_GameObject ~= nil and self.m_GameObjects[tostring(s_GameObject.guid)] ~= nil then
			Events:DispatchLocal("GameObjectManager:GameObjectReady", s_GameObject)
		end
		s_Idx = s_Idx + 1
		s_Done = s_Done + 1
	end

	if s_Idx > s_Total then
		self.m_PendingInjectedReady = {}
		self.m_InjectedReadyIdx = 1
	else
		self.m_InjectedReadyIdx = s_Idx
	end
end

-- Debounce window for re-instantiating an edited object. Dragging a slider fires an EBX edit per
-- tick; each one used to delete+respawn immediately (71 respawns in seconds froze the client), so
-- coalesce them and rebuild once the edits stop. The DATA is written to the clone immediately —
-- only the (expensive) respawn waits.
local REINSTANTIATE_DEBOUNCE = 0.2

-- How many load-injected objects may have their saved overrides applied per frame. Each one is a
-- clone plus a queued respawn, so this is deliberately small: loading a project is allowed to take
-- a while, but it must not take the client down.
local OVERRIDES_PER_TICK = 1

-- How many objects may be re-instantiated in a single frame. Each one is a DeepClone plus a full
-- delete/respawn of that object's entities, so this is the expensive path; spreading it keeps a
-- bulk edit from spiking a frame badly enough to take the client down.
local REINSTANTIATE_PER_TICK = 2

-- parentRepresentative is deliberately NOT set on spawns, except for blueprints with wired places (m_Placements). See GH #202.
--
-- #202 asks for a unique ReferenceObjectData per spawn, handed to
-- EntityCreationParams.parentRepresentative, so entities from the same blueprint stop sharing
-- per-instance data. That was implemented and then removed again, because it kills the client:
-- spawning a VehicleBlueprint (Vehicles/BMP2/BMP2) terminates the client PROCESS outright — no
-- server error, no "left the server", no crash dump. Vehicle spawning worked before it and works
-- again without it.
--
-- It is not one bad field. A bare ReferenceObjectData with nothing assigned does it too. The representative of a vehicle
-- needs the same network id on every client, and one that is made here has none. With RegisteredCopies it has one, as the
-- new places of VehicleRecords and those of NetworkedPrefabs do.
--
-- Nothing was proven lost by removing it. The commit that added it said plainly that it was NOT
-- verified to fix anything — #296/#364 could not be reproduced with it in place — so it was a
-- documented-correct change with no demonstrated benefit and a hard client crash attached.
--
-- If someone re-attempts this: a synthetic ROD whose `.blueprint` points at the very blueprint
-- being spawned says "this entity is represented by a reference to itself", which is not what a
-- representative means. The real representative of a level object is the ROD that references it
-- in its parent — for a vanilla-derived object that is already tracked as `originalRef`, and for a
-- vehicle it would be its spawn point. Reproduce #296/#364 FIRST, then verify a fix against them
-- and against spawning a vehicle.

--- Issue a strictly increasing creation timestamp.
--- The timestamp is what orders objects in the Scene Instances list and in the save file
--- (ProjectManager sorts by it). SharedUtils:GetTimeMS() only has millisecond resolution, so bulk
--- operations — Copy/Paste, Duplicate, a project load — stamp many objects identically, and a
--- non-stable sort then shuffles those siblings differently on every reload. Bumping by one
--- whenever the clock hasn't advanced keeps values unique and in creation order; the tiny forward
--- drift is irrelevant because this is only ever used as an ordering key.
function GameObjectManager:NextTimeStamp()
	local s_Now = SharedUtils:GetTimeMS()

	if self.m_LastTimeStamp == nil or s_Now > self.m_LastTimeStamp then
		self.m_LastTimeStamp = s_Now
	else
		self.m_LastTimeStamp = self.m_LastTimeStamp + 1
	end

	return self.m_LastTimeStamp
end

--- Queue a re-instantiation for an edited object, restarting the debounce timer if one is already
--- pending. Fired from OnReinstantiatePump once the edits settle.
function GameObjectManager:RequestReinstantiate(p_Guid, p_CloneDC)
	local s_Pending = self.m_PendingReinstantiate[tostring(p_Guid)]
	local s_Timer = REINSTANTIATE_DEBOUNCE

	-- A light is cheap to build, so it follows a slider while the author drags it.
	if s_Pending ~= nil and p_CloneDC:Is('VisualEnvironmentBlueprint') then
		s_Timer = s_Pending.timer
	end

	self.m_PendingReinstantiate[tostring(p_Guid)] = { dc = p_CloneDC, timer = s_Timer }
end

--- Fire re-instantiations whose debounce window elapsed.
function GameObjectManager:OnReinstantiatePump(p_Delta)
	if self.m_PendingReinstantiate == nil or next(self.m_PendingReinstantiate) == nil then
		return
	end

	local s_Due = nil

	for l_Guid, l_Entry in pairs(self.m_PendingReinstantiate) do
		l_Entry.timer = l_Entry.timer - (p_Delta or 0.016)

		if l_Entry.timer <= 0 and not (SharedUtils:IsServerModule() and NetworkedPrefabs:IsWaitingFor(l_Guid, l_Entry.dc)) then
			s_Due = s_Due or {}
			s_Due[l_Guid] = l_Entry.dc
		end
	end

	if s_Due == nil then
		return
	end

	-- Rebuild at most REINSTANTIATE_PER_TICK per frame. Firing every due object at once is fine
	-- for one edit and fatal in bulk: recolouring a map's lights queued a dozen objects whose
	-- debounce expired together, so a single frame did a dozen full delete+respawn cycles and
	-- pushed a dozen GameObjectReady batches at the WebUI. The client died at ~96 objects, with
	-- flat memory and flat handle counts beforehand — a burst, not a leak. Anything not taken this
	-- tick simply stays pending with its timer already expired, so it goes next frame.
	-- Same shape as INJ_READY_PER_TICK above, which exists for exactly this reason.
	local s_Done = 0

	for l_Guid, l_Dc in pairs(s_Due) do
		if s_Done >= REINSTANTIATE_PER_TICK then
			break
		end

		-- Remove before rebuilding: the respawn re-enters this manager, and a fresh edit arriving
		-- mid-rebuild should queue a NEW request rather than be dropped.
		self.m_PendingReinstantiate[l_Guid] = nil
		self:ReinstantiateFromClone(l_Guid, l_Dc)
		s_Done = s_Done + 1
	end
end

--- Apply saved overrides to load-injected objects, a few per frame.
function GameObjectManager:OnPendingOverridesPump(p_DeltaTime)
	self.m_PumpClock = (self.m_PumpClock or 0) + (p_DeltaTime or 0.016)

	local s_Queue = self.m_PendingOverrides

	if s_Queue == nil or #s_Queue == 0 then
		return
	end

	local s_Idx = self.m_PendingOverridesIdx or 1
	local s_Done = 0

	while s_Idx <= #s_Queue and s_Done < OVERRIDES_PER_TICK do
		-- A FRESH spawn waits ME_CONFIG.SPAWN_OVERRIDES_SETTLE seconds before its overrides are
		-- applied (the queue is in spawn order, so the head is the oldest: stop at the first entry
		-- not yet due). Applying them a frame after the spawn meant the entities the engine had JUST
		-- built were torn down ~0.2 s later (SetOverrides -> clone -> debounced delete + respawn),
		-- and in the CLIENT realm that killed the game: spawning a static that carries overrides
		-- (a Duplicate/Paste of an edited object, a prefab placement with an edited member) took the
		-- client process down within 1-3 spawns, while the same edit sent AFTER the spawn had
		-- settled survived every round (measured 2026-12-10, /tmp bisect of client_prefab_e2e.py).
		local s_Due = self.m_PendingOverridesDue and self.m_PendingOverridesDue[s_Queue[s_Idx]]

		if s_Due ~= nil and s_Due > self.m_PumpClock then
			break
		end

		if self.m_PendingOverridesDue then
			self.m_PendingOverridesDue[s_Queue[s_Idx]] = nil
		end

		local s_GameObject = self.m_GameObjects[s_Queue[s_Idx]]

		-- Skip anything deleted or already re-instantiated between queueing and now.
		if s_GameObject ~= nil and not s_GameObject.isCloneRespawn and (s_GameObject:HasOverrides() or
			(s_GameObject.blueprintCtrRef ~= nil and BlueprintRecords:BlueprintHasLayer(s_GameObject.blueprintCtrRef.instanceGuid))) then
			pcall(function() s_GameObject:SetOverrides() end)
		end

		s_Idx = s_Idx + 1
		s_Done = s_Done + 1
	end

	if s_Idx > #s_Queue then
		self.m_PendingOverrides = {}
		self.m_PendingOverridesIdx = 1
	else
		self.m_PendingOverridesIdx = s_Idx
	end
end

function GameObjectManager:RegisterVars()
	--- Blueprints this session has made WRITABLE, keyed by instance guid.
	---
	--- Calling MakeWritable on a live vehicle blueprint breaks every later spawn of it -- measured
	--- with a probe that made the containers writable and wrote NOTHING. The damage is confined to
	--- that blueprint (touching LAV25 leaves BMP2 spawning fine), so we can name exactly which ones
	--- are poisoned and refuse those instead of crashing the client.
	self.m_WritableBlueprints = {}

	---@type table<string, GameObject>
	self.m_GameObjects = {}
	self.m_PendingCustomBlueprintGuids = {} -- this table contains all user spawned blueprints that await resolving
	self.m_PendingBlueprint = {}

	-- Which GameObject owns the entities being created RIGHT NOW. A stack, not a single value,
	-- because blueprints nest: a child blueprint pushes its own object and pops back to the parent.
	--
	-- This exists because m_PendingBlueprint is keyed by PARTITION, and two vehicles spawned from
	-- the same blueprint share one partition -- so that slot is a single cell they fight over.
	self.m_BlueprintStack = {}

	-- entity instanceId -> the GameObject it is currently filed under, so a mis-filed entity can be
	-- taken back by the object whose entity bus actually contains it.
	self.m_EntityOwners = {}

	-- [M1] Per-instance blueprint clones, keyed by editor GameObject guid:
	--   { dc = <cloned DataContainer>, originalRef = <blueprintCtrRef table> }
	-- Lives on the MANAGER (not the GameObject) so it survives the delete+respawn that
	-- re-instantiation performs — the rebuilt GameObject re-adopts its clone from here.
	self.m_InstanceClones = {}

	-- [M1] Debounced re-instantiation requests: guid -> { dc, timer } (see OnReinstantiatePump).
	self.m_PendingReinstantiate = {}

	-- Last timestamp handed out by NextTimeStamp (keeps creation stamps strictly increasing).
	self.m_LastTimeStamp = 0

	-- Guids whose saved overrides still need applying after a load-time spawn (see the queue site
	-- in ResolveRootObject). Drained a few per frame by OnPendingOverridesPump.
	self.m_PendingOverrides = {}
	self.m_PendingOverridesIdx = 1
	-- guid -> pump-clock time before which its overrides are not applied (SPAWN_OVERRIDES_SETTLE).
	self.m_PendingOverridesDue = {}

	-- VANILLA GameObjects that a clone respawn replaced at their own guid (keyed by that guid). Apply
	-- rebuilds every instance of the blueprint, the level's own included: the vanilla object is marked
	-- deleted (entities disabled, never destroyed) and a Custom incarnation built from the clone takes
	-- its place in m_GameObjects. Kept so that, once the layer is empty again and the instance has no
	-- overrides of its own, RestoreReplacedVanilla can put the level's object back untracked instead
	-- of leaving a tracked custom object that is stock in every way but its bookkeeping.
	self.m_ReplacedVanilla = {}

	-- { blueprintGuid, record, taken } while one of OUR CreateEntitiesFromBlueprint calls is in flight
	-- (CreateSpawnEntities). The generic EntityFactory:Create hook fires for every entity the engine makes
	-- and carries no indication of who asked for it, so this window is the only way to tell entities we
	-- own from the level's own geometry — and that distinction is what makes destroying them safe.
	self.m_CurrentSpawn = nil

	-- Object guid -> the reference that places a blueprint with wired places. The entities of a deleted object still
	-- use theirs, so each stays until the level ends.
	self.m_Placements = {}

	self.m_ProcessedEntities = {}
	self.m_PendingEntities = {}
	self.m_VanillaGameObjectGuids = {}

	--- key: child (ReferenceObjectData) guid, value: parent GameObject guid
	self.m_ReferenceObjectDatas = {}

	-- Load-injected GameObjects awaiting their (spread-over-frames) GameObjectReady dispatch.
	self.m_PendingInjectedReady = {}
	self.m_InjectedReadyIdx = 1
end

function GameObjectManager:OnLevelDestroy()
	-- A reload gives clean containers back, so nothing stays poisoned across levels.
	self.m_WritableBlueprints = {}

	self:RegisterVars()
end

---@param p_GameObjectGuid string|Guid
function GameObjectManager:GetGameObject(p_GameObjectGuid)
	return self.m_GameObjects[tostring(p_GameObjectGuid)]
end

---Whether only the client makes the object: some trees, and the pieces that a broken object leaves.
---@param p_Object DataContainer|nil
---@return boolean
local function IsClientSideOnly(p_Object)
	if p_Object == nil then
		return false
	end

	if p_Object:Is('DebrisClusterData') then
		return DebrisClusterData(p_Object).clientSideOnly
	end

	return p_Object:Is('VegetationTreeEntityData') and VegetationTreeEntityData(p_Object).clientSideOnly
end

---@param p_Blueprint DataContainer
---@param p_IsMade boolean
---@return boolean
local function HasNoEntity(p_Blueprint, p_IsMade)
	-- A new asset has no objects, and one that holds only lights has no entity on the server.
	if p_Blueprint:Is('PrefabBlueprint') then
		return p_IsMade
	end

	if SharedUtils:IsClientModule() then
		-- The server sends the entities of a networked blueprint.
		return p_IsMade and Blueprint(p_Blueprint).needNetworkId
	end

	-- Both are object blueprints too.
	if p_Blueprint:Is('VisualEnvironmentBlueprint') or p_Blueprint:Is('EffectBlueprint') then
		return true
	end

	return p_Blueprint:Is('ObjectBlueprint') and IsClientSideOnly(ObjectBlueprint(p_Blueprint).object)
end

---@param p_GameObjectGuid string|Guid
---@param p_SenderName string
---@param p_BlueprintPartitionGuid string|Guid
---@param p_BlueprintInstanceGuid string|Guid
---@param p_ParentData table?
---@param p_LinearTransform LinearTransform
---@param p_Variation integer
---@param p_IsPreviewSpawn boolean
---@param p_Overrides table
---@param p_TimeStamp number
function GameObjectManager:InvokeBlueprintSpawn(p_GameObjectGuid, p_SenderName, p_BlueprintPartitionGuid, p_BlueprintInstanceGuid, p_ParentData, p_LinearTransform, p_Variation, p_IsPreviewSpawn, p_Overrides, p_TimeStamp)
	if p_BlueprintPartitionGuid == nil or
		p_BlueprintInstanceGuid == nil or
		p_LinearTransform == nil then
		m_Logger:Error('InvokeBlueprintSpawn: One or more parameters are nil.')

		return false
	end

	p_Variation = p_Variation or 0

	local s_Blueprint = nil

	-- An editor-authored asset (AssetFactory) lives in no engine partition: resolve it by guid. Any
	-- version's guid spawns the CURRENT version, so an instance always follows its asset.
	if AssetFactory:IsAssetGuid(p_BlueprintInstanceGuid) then
		local s_AssetErr, s_CurrentGuid
		s_Blueprint, s_AssetErr, s_CurrentGuid = AssetFactory:Resolve(p_BlueprintInstanceGuid, 0, p_IsPreviewSpawn)

		if s_Blueprint == nil then
			m_Logger:Error("Couldn't build asset " .. tostring(AssetFactory:AssetNameOf(p_BlueprintInstanceGuid)) ..
				": " .. tostring(s_AssetErr))
			return false
		end

		p_Overrides = AssetFactory:CurrentRecords(p_Overrides, p_BlueprintInstanceGuid)
		p_BlueprintInstanceGuid = s_CurrentGuid
		p_BlueprintPartitionGuid = AssetFactory.PartitionGuidOf(AssetFactory:AssetNameOf(s_CurrentGuid))
	else
		s_Blueprint = ResourceManager:FindInstanceByGuid(Guid(tostring(p_BlueprintPartitionGuid)), Guid(tostring(p_BlueprintInstanceGuid)))
	end

	if s_Blueprint == nil then
		m_Logger:Error("Couldn't find the specified instance: Partition: " .. tostring(p_BlueprintPartitionGuid) .. " | Instance: " .. tostring(p_BlueprintInstanceGuid))
		return false
	end

	local s_ObjectBlueprint = _G[s_Blueprint.typeInfo.name](s_Blueprint)

	-- Some gameplay prefabs cannot be instantiated at all without killing the client (GH #393).
	-- Place a marker instead and keep the real blueprint reference for the level loader (GH #394).
	if Placeholders:IsPlaceholderBlueprint(s_ObjectBlueprint.name) then
		if p_IsPreviewSpawn then
			-- No drag-preview ghost for these: building the entities is precisely what kills the
			-- client, so there is nothing safe to show. MessageActions:PreviewSpawn treats false as
			-- "no preview" and carries on, which is the correct degradation here.
			return false
		end

		return Placeholders:SpawnPlaceholder(p_GameObjectGuid, p_SenderName, p_BlueprintPartitionGuid,
			p_BlueprintInstanceGuid, p_ParentData, p_LinearTransform, p_Variation, p_Overrides,
			p_TimeStamp, s_Blueprint, s_ObjectBlueprint)
	end

	-- Refuse rather than crash.
	--
	-- Once a blueprint has been made writable this level, building entities from it kills the
	-- client -- reliably, on the next spawn or the one after. Apply-to-Blueprint does exactly that,
	-- which is why "I pressed apply, then spawned another BMP and crashed" was the original report.
	-- A refusal the user can read beats a dead session.
	local s_SpawnBpGuid = tostring(p_BlueprintInstanceGuid)

	if self.m_WritableBlueprints[s_SpawnBpGuid] ~= nil then
		m_Logger:Error("Refusing to spawn '" .. tostring(self.m_WritableBlueprints[s_SpawnBpGuid]) ..
			"': this blueprint was modified in place (Apply to Blueprint) earlier this session, and " ..
			"spawning it again crashes the client. Reload the level to spawn it again -- the edit " ..
			"itself is saved and bakes correctly.")
		return false
	end

	local s_Record

	if p_IsPreviewSpawn == false then
		s_Record = { customGuid = p_GameObjectGuid, creatorName = p_SenderName, parentData = p_ParentData, overrides = p_Overrides, timeStamp = p_TimeStamp }
	else
		local s_PreviewSpawnParentData = GameObjectParentData {
			guid = EMPTY_GUID, -- Root
			typeName = "previewSpawn",
		}
		m_Logger:Write("Added s_PreviewSpawnParentData: " .. tostring(s_PreviewSpawnParentData.guid))
		m_Logger:WriteTable(s_PreviewSpawnParentData)
		s_Record = { customGuid = p_GameObjectGuid, creatorName = p_SenderName, parentData = s_PreviewSpawnParentData, overrides = p_Overrides, timeStamp = p_TimeStamp }
	end

	local s_Params = EntityCreationParams()
	s_Params.transform = p_LinearTransform
	s_Params.variationNameHash = p_Variation
	s_Params.networked = s_ObjectBlueprint.needNetworkId

	local s_EntityBus, s_IsMade = self:CreateSpawnEntities(s_Blueprint, s_Params, s_Record)

	if s_EntityBus == nil and not HasNoEntity(s_Blueprint, s_IsMade) then
		m_Logger:Error("Spawning failed")
		return false
	end

	return true
end

---Spawns an object from its transfer data in place of the object that has its guid. After a load that is the level's own
---object or the prefab's own part, which the project changed.
---@param p_SenderName string
---@param p_TransferData table
---@return boolean
function GameObjectManager:SpawnInPlace(p_SenderName, p_TransferData)
	local s_Guid = tostring(p_TransferData.guid):upper()
	local s_Existing = self:GetGameObject(s_Guid)

	if s_Existing ~= nil and s_Existing.isDeleted ~= true then
		self:DeleteGameObject(s_Guid)
	end

	local s_IsSpawned = self:InvokeBlueprintSpawn(s_Guid, p_SenderName, p_TransferData.blueprintCtrRef.partitionGuid,
		p_TransferData.blueprintCtrRef.instanceGuid, p_TransferData.parentData, p_TransferData.transform,
		p_TransferData.variation, false, p_TransferData.overrides, p_TransferData.timeStamp)

	if s_IsSpawned then
		self:RestoreNameAndState(p_TransferData, s_Existing)
	elseif s_Existing ~= nil and SharedUtils:IsClientModule() then
		ClientTransactionManager:AddResponse({ {
			type = CARType.DeletedGameObject,
			gameObjectTransferData = { guid = s_Guid },
		} })
	end

	return s_IsSpawned
end

---A spawned object has the name of its blueprint and is enabled. This gives it the name and the state that it had.
---@param p_TransferData table
---@param p_Replaced GameObject|nil the object in whose place it is. The editor still shows that one.
function GameObjectManager:RestoreNameAndState(p_TransferData, p_Replaced)
	local s_GameObject = self:GetGameObject(tostring(p_TransferData.guid):upper())

	-- A spawn that failed leaves no object.
	if s_GameObject == nil then
		return
	end

	local s_Results = {}

	local function AddResult(p_Type)
		table.insert(s_Results, {
			type = p_Type,
			gameObjectTransferData = { guid = s_GameObject.guid, origin = s_GameObject.origin, name = s_GameObject.name,
				transform = s_GameObject.transform, variation = s_GameObject.variation },
		})
	end

	if p_TransferData.name ~= nil and p_TransferData.name ~= s_GameObject.name then
		s_GameObject:SetField('name', p_TransferData.name)
		AddResult(CARType.SetObjectName)
	elseif p_Replaced ~= nil and p_Replaced.name ~= s_GameObject.name then
		AddResult(CARType.SetObjectName)
	end

	if p_Replaced ~= nil and not GameObject.IsSameTransform(p_Replaced.transform, s_GameObject.transform) then
		AddResult(CARType.SetTransform)
	end

	if p_Replaced ~= nil and p_Replaced.variation ~= s_GameObject.variation then
		AddResult(CARType.SetVariation)
	end

	if p_TransferData.isEnabled == false then
		s_GameObject:Disable()
		AddResult(CARType.DisabledGameObject)
	elseif p_Replaced ~= nil and p_Replaced.isEnabled == false then
		AddResult(CARType.EnabledGameObject)
	end

	if #s_Results > 0 and SharedUtils:IsClientModule() then
		ClientTransactionManager:AddResponse(s_Results)
	end
end

-- The prefab's own part, which the author deleted. It stays in the list of its prefab.
local function IsDeletedPart(p_GameObject)
	return p_GameObject.isDeleted == true and p_GameObject.originalRef.instanceGuid ~= nil and
		(p_GameObject.origin == GameObjectOriginType.Custom or p_GameObject.origin == GameObjectOriginType.CustomChild)
end

---The parts that the author deleted from the prefabs that he placed.
---@return GameObject[]
function GameObjectManager:GetDeletedParts()
	local s_Parts = {}

	for _, l_GameObject in pairs(self.m_GameObjects) do
		for _, l_Child in ipairs(l_GameObject.children) do
			if IsDeletedPart(l_Child) then
				table.insert(s_Parts, l_Child)
			end
		end
	end

	return s_Parts
end

---The changed parts of a prefab that the author placed: each is an object of its own under the prefab, or deleted
---(isDeleted). The outer ones come first.
---@param p_GameObject GameObject
---@return table[] transferDatas
function GameObjectManager:GetChangedParts(p_GameObject)
	local s_Parts = {}

	local function Collect(p_Parent)
		for _, l_Child in ipairs(p_Parent.children) do
			local s_IsChanged = l_Child.origin == GameObjectOriginType.Custom and not l_Child.isDeleted

			if s_IsChanged or IsDeletedPart(l_Child) then
				table.insert(s_Parts, l_Child:GetGameObjectTransferData())
			end

			Collect(l_Child)
		end
	end

	if p_GameObject.origin == GameObjectOriginType.Custom then
		Collect(p_GameObject)
	end

	return s_Parts
end

---Takes the parts that the prefab still has out of it, so that a delete of the prefab leaves them alone. The parts that its
---blueprint makes stay in it.
---@param p_GameObject GameObject
---@param p_Parts table[]
---@return table<string, GameObject> taken by guid
function GameObjectManager:TakeOutParts(p_GameObject, p_Parts)
	local s_IsWanted = {}
	local s_Taken = {}

	for _, l_Part in ipairs(p_Parts) do
		s_IsWanted[tostring(l_Part.guid):upper()] = not l_Part.isDeleted
	end

	local function TakeOut(p_Parent)
		local s_Children = {}

		for _, l_Child in ipairs(p_Parent.children) do
			TakeOut(l_Child)

			local s_Guid = tostring(l_Child.guid):upper()
			local s_Member = s_IsWanted[s_Guid] and not l_Child.isDeleted and
				l_Child.origin == GameObjectOriginType.Custom and AssetParts:OwnMemberOf(l_Child)

			if s_Member then
				l_Child.originalRef = CtrRef(s_Member)
				s_Taken[s_Guid] = l_Child
			else
				table.insert(s_Children, l_Child)
			end
		end

		p_Parent.children = s_Children
	end

	if next(s_IsWanted) ~= nil then
		TakeOut(p_GameObject)
	end

	return s_Taken
end

---Makes a placed prefab again and gives it its parts. A part that is already as it has to be keeps its entities.
---@param p_SenderName string
---@param p_Guid string|Guid
---@param p_Parts table[]
---@param p_Spawn fun(): boolean deletes the placed prefab, if there is one, and makes it
function GameObjectManager:SpawnWithParts(p_SenderName, p_Guid, p_Parts, p_Spawn)
	local s_Existing = self:GetGameObject(tostring(p_Guid):upper())
	local s_Taken = s_Existing ~= nil and self:TakeOutParts(s_Existing, p_Parts) or {}

	if not p_Spawn() then
		for l_Guid, _ in pairs(s_Taken) do
			self:DeleteGameObject(l_Guid)
		end

		return false
	end

	self:SpawnChangedParts(p_SenderName, p_Parts, s_Taken)

	return true
end

---Puts changed parts (GetChangedParts) in the places of the prefab's own parts, after the prefab was built.
---@param p_SenderName string
---@param p_Parts table[]
---@param p_Taken table<string, GameObject> (TakeOutParts)
function GameObjectManager:SpawnChangedParts(p_SenderName, p_Parts, p_Taken)
	for _, l_Part in ipairs(p_Parts) do
		local s_Taken = p_Taken[tostring(l_Part.guid):upper()]
		local s_Parent = s_Taken and self:GetGameObject(l_Part.parentData.guid)

		if s_Taken ~= nil and s_Parent == nil then
			-- The part that it was in failed to spawn.
			self:DeleteGameObject(s_Taken.guid)
		elseif s_Taken ~= nil and AssetParts:IsSame(s_Taken, l_Part) then
			s_Taken.parentData = GameObjectParentData(l_Part.parentData)
			table.insert(s_Parent.children, s_Taken)
		elseif l_Part.isDeleted then
			if self:GetGameObject(l_Part.guid) ~= nil then
				self:DeleteGameObject(l_Part.guid)
			else
				-- A part that is an object of its own is not made. The prefab remembers that the author deleted it.
				local s_Deleted = GameObjectTransferData(l_Part)
				s_Deleted.originalRef = {}
				self:EnterInPrefab(s_Deleted:GetGameObject())
			end

			if SharedUtils:IsClientModule() then
				ClientTransactionManager:AddResponse({ {
					type = CARType.DeletedGameObject,
					gameObjectTransferData = l_Part,
				} })
			end
		else
			self:SpawnInPlace(p_SenderName, l_Part)
		end
	end
end

---Whether a wire can give a part of the blueprint its place: a property wire in a prefab or in one inside it, or a wire to
---a Transform in an object. A component counts from its object, and a vehicle drives away from its place, so they do not
---need it.
---@param p_Blueprint DataContainer
---@return boolean
function GameObjectManager.HasWiredPlaces(p_Blueprint)
	if p_Blueprint:Is('ObjectBlueprint') and not p_Blueprint:Is('VehicleBlueprint') then
		local s_Transform = AssetFactory.NameHash('Transform')

		for _, l_Wire in ipairs(ObjectBlueprint(p_Blueprint).propertyConnections) do
			if l_Wire.targetFieldId == s_Transform and l_Wire.target ~= nil and not l_Wire.target:Is('ComponentData') then
				return true
			end
		end
	end

	if not p_Blueprint:Is('PrefabBlueprint') then
		return false
	end

	local s_Prefab = PrefabBlueprint(p_Blueprint)

	if #s_Prefab.propertyConnections > 0 then
		return true
	end

	for _, l_Member in pairs(s_Prefab.objects) do
		local s_Child = l_Member ~= nil and l_Member:Is('ReferenceObjectData') and ReferenceObjectData(l_Member).blueprint or nil

		if s_Child ~= nil and GameObjectManager.HasWiredPlaces(s_Child) then
			return true
		end
	end

	return false
end

---Moves the reference that places a blueprint with wired places. A wired Transform is a place in the blueprint and counts from it.
---@param p_Guid string|Guid
---@param p_Transform LinearTransform
---@return boolean isPlaced false for another object
function GameObjectManager:MovePlacement(p_Guid, p_Transform)
	local s_Placement = self.m_Placements[tostring(p_Guid):upper()]

	if s_Placement == nil then
		return false
	end

	s_Placement.blueprintTransform = p_Transform

	if SharedUtils:IsServerModule() then
		NetworkedPrefabs:OnMoved(p_Guid, p_Transform)
	end

	return true
end

---Moves the level's own reference to an object with wired places, as a build does. The next load of the level brings the old
---place back.
---@param p_GameObject GameObject
---@param p_Transform LinearTransform
---@return boolean isMoved false for an object without wired places, and for one whose reference places other objects too
function GameObjectManager:MoveLevelReference(p_GameObject, p_Transform)
	if p_GameObject.origin ~= GameObjectOriginType.Vanilla or p_GameObject.originalRef.instanceGuid == nil then
		return false
	end

	local s_Blueprint, s_Reference = p_GameObject.blueprintCtrRef:Get(), p_GameObject.originalRef:Get()

	if s_Blueprint == nil or s_Reference == nil or not self.HasWiredPlaces(s_Blueprint) or not self:PlacesOnce(s_Reference) then
		return false
	end

	local s_Parent = self:GetGameObject(p_GameObject.parentData.guid)
	s_Reference:MakeWritable()
	s_Reference.blueprintTransform = s_Parent and ToLocal(p_Transform, s_Parent.transform) or p_Transform

	return true
end

---Runs CreateEntitiesFromBlueprint for one editor spawn. While it runs, the creation hook takes p_Record for
---p_Blueprint from m_CurrentSpawn. A spawn started inside the call has its own record, and this one is current
---again after it. A record the hook did not take waits in m_PendingCustomBlueprintGuids.
---@return EntityBus|nil, boolean isMade the engine made the blueprint, with or without entities
function GameObjectManager:CreateSpawnEntities(p_Blueprint, p_Params, p_Record)
	-- The object keeps the variation that it should have, also when the level does not have that one.
	p_Record.variation = p_Params.variationNameHash
	p_Params.variationNameHash, p_Record.isVariationMissing = ObjectVariations.Shown(p_Blueprint, p_Record.variation)

	local s_Guid = tostring(p_Record.customGuid):upper()
	local s_Registered = NetworkedPrefabs:Place(s_Guid, p_Blueprint)

	-- A client finds the reference in what the server sends about a networked blueprint only by its network id (GH #202).
	if s_Registered ~= nil or not p_Params.networked and p_Params.parentRepresentative == nil and
		GameObjectManager.HasWiredPlaces(p_Blueprint) then
		self.m_Placements[s_Guid] = s_Registered or self.m_Placements[s_Guid] or ReferenceObjectData()
		self:MovePlacement(s_Guid, p_Params.transform)
		p_Params.parentRepresentative = self.m_Placements[s_Guid]
		p_Record.hasPlacement = true
	end

	local s_Spawn = { blueprintGuid = tostring(p_Blueprint.instanceGuid), record = p_Record }
	local s_PreviousSpawn = self.m_CurrentSpawn

	self.m_CurrentSpawn = s_Spawn
	local s_Ok, s_EntityBus = pcall(function()
		return EntityManager:CreateEntitiesFromBlueprint(p_Blueprint, p_Params)
	end)
	self.m_CurrentSpawn = s_PreviousSpawn

	-- What the server sent before this spawn has to move with the object, and the next command can already move it.
	NetworkedPrefabs:GiveReceived()

	if not s_Ok then
		m_Logger:Error("CreateEntitiesFromBlueprint threw: " .. tostring(s_EntityBus))
		return nil, false
	end

	if s_EntityBus ~= nil and not s_Spawn.taken then
		self.m_PendingCustomBlueprintGuids[s_Spawn.blueprintGuid] = p_Record
	end

	return s_EntityBus, s_Spawn.taken == true
end

---@param p_HookCtx HookContext
---@param p_Blueprint DataContainer
---@param p_Transform LinearTransform
---@param p_Variation integer
---@param p_Parent DataContainer|nil
function GameObjectManager:OnEntityCreateFromBlueprint(p_HookCtx, p_Blueprint, p_Transform, p_Variation, p_Parent)
	local s_PendingCustomBlueprintInfo = self:TakeSpawnRecord(p_Blueprint)

	if SharedUtils:IsServerModule() and s_PendingCustomBlueprintInfo and Guid(s_PendingCustomBlueprintInfo.customGuid) == PREVIEW_GUID then
		m_Logger:Error('Tried to spawn the preview object on server, something went wrong.')
		p_HookCtx:Return()
	end

	-- We dont load vanilla objects if the flag is active
	if ME_CONFIG.LOAD_VANILLA == false and s_PendingCustomBlueprintInfo == nil then
		return
	end

	if s_PendingCustomBlueprintInfo and s_PendingCustomBlueprintInfo.hasPlacement then
		p_Parent = nil
	end

	local s_GameObject = self:CreateBlueprintGameObject(p_Blueprint, p_Transform, p_Variation, p_Parent, s_PendingCustomBlueprintInfo)

	---^^^^ This is parent to children / top to bottom ^^^^

	-- Entities created inside this call belong to THIS object. Attribution keyed on the blueprint
	-- hook is trustworthy -- it was instrumented over three-spawn runs and never once named the
	-- wrong object -- whereas the partition-keyed slot below is stale as soon as a second instance
	-- of the same blueprint exists.
	table.insert(self.m_BlueprintStack, s_GameObject)

	---@type EntityBus|nil
	local s_EntityBus = p_HookCtx:Call()

	table.remove(self.m_BlueprintStack)

	if s_EntityBus == nil then
		return
	end

	self:AdoptBlueprintEntities(s_GameObject, s_EntityBus, p_Transform, s_PendingCustomBlueprintInfo)

	if SharedUtils:IsClientModule() then
		Symbols:Add(s_GameObject, p_Blueprint)
	elseif s_GameObject.isMadeInPlay and p_Blueprint:Is('VehicleBlueprint') then
		ServerGameObjectManager:OnMadeInPlay(s_GameObject)
	end
end

---The editor spawn record for p_Blueprint, or nil for a vanilla object. The spawn in flight is matched by
---blueprint guid, so a nested blueprint never takes its parent's record. Otherwise the record of a spawn whose
---hook did not run inside its own creation call.
---@param p_Blueprint DataContainer
---@return table|nil
function GameObjectManager:TakeSpawnRecord(p_Blueprint)
	local s_BlueprintGuid = tostring(p_Blueprint.instanceGuid)
	local s_Spawn = self.m_CurrentSpawn

	if s_Spawn ~= nil and not s_Spawn.taken and s_Spawn.blueprintGuid == s_BlueprintGuid then
		s_Spawn.taken = true
		return s_Spawn.record
	end

	local s_Record = self.m_PendingCustomBlueprintGuids[s_BlueprintGuid]
	self.m_PendingCustomBlueprintGuids[s_BlueprintGuid] = nil

	return s_Record
end

---The reference of the level that places a blueprint, for an object that the game made without telling it. Without it a save
---cannot say which object of the level it changes (GH #336). The world part, sub world or prefab that is being built holds it.
---@return DataContainer|nil
function GameObjectManager:FindReference(p_Blueprint, p_Transform)
	local s_Owner = self.m_BlueprintStack[#self.m_BlueprintStack]

	if s_Owner == nil or s_Owner.origin ~= GameObjectOriginType.Vanilla or s_Owner.blueprintCtrRef.partitionGuid == nil then
		return nil
	end

	local s_OwnerBlueprint = s_Owner.blueprintCtrRef:Get()

	if s_OwnerBlueprint == nil or not s_OwnerBlueprint:Is('PrefabBlueprint') then
		return nil
	end

	for _, l_Member in pairs(PrefabBlueprint(s_OwnerBlueprint).objects) do
		-- A reference whose object was made is no longer in m_ReferenceObjectDatas.
		if l_Member ~= nil and l_Member:Is('ReferenceObjectData') and self.m_ReferenceObjectDatas[tostring(l_Member.instanceGuid)] ~= nil then
			local s_Reference = ReferenceObjectData(l_Member)

			if s_Reference.blueprint ~= nil and s_Reference.blueprint.instanceGuid == p_Blueprint.instanceGuid and
				GameObject.IsSameTransform(ToWorld(s_Reference.blueprintTransform, s_Owner.transform), p_Transform) then
				return l_Member
			end
		end
	end

	return nil
end

---Creates the GameObject for a blueprint being built and resolves its owner (root or parent object).
---@return GameObject
function GameObjectManager:CreateBlueprintGameObject(p_Blueprint, p_Transform, p_Variation, p_Parent, p_PendingInfo)
	if p_Parent == nil and p_PendingInfo == nil then
		p_Parent = self:FindReference(p_Blueprint, p_Transform)
	end

	if p_Parent ~= nil and p_Parent.instanceGuid == HAVOK_GUID then
		m_Logger:Write("Loading havok WorldPartData")
	end

	local s_BlueprintInstanceGuid = tostring(p_Blueprint.instanceGuid)
	-- InstanceParser knows what the bundles brought. ProjectLevel adds copies of groups later.
	local s_BlueprintPartitionGuid = InstanceParser:GetPartition(p_Blueprint.instanceGuid) or p_Blueprint.partitionGuid

	local s_ParentInstanceGuid

	if p_Parent ~= nil then
		s_ParentInstanceGuid = tostring(p_Parent.instanceGuid)
	end

	local s_Blueprint = _G[p_Blueprint.typeInfo.name](p_Blueprint) -- do we need that? for the name?
	-- NOTE: baked static geometry (StaticModelEntityData / StaticModelGroupEntityData /
	-- DebrisClusterData) is NO LONGER skipped. Dropping it broke NoHavok (whose whole point is to
	-- make those statics individually editable). The reason it was skipped — registering thousands
	-- at once froze the client — is a SYNC problem, not a size problem: fixed by routing bulk
	-- level-load registration through the async per-frame pump (see the dispatch below +
	-- OnInjectedReadyPump), so any object count spreads over frames without blocking.

	---@type CtrRef
	local s_OriginalRef = CtrRef({})
	local s_Variation = p_Variation

	if p_Parent ~= nil then
		s_OriginalRef = CtrRef {
			typeName = p_Parent.typeInfo.name,
			instanceGuid = s_ParentInstanceGuid,
			partitionGuid = InstanceParser:GetPartition(s_ParentInstanceGuid) or p_Parent.partitionGuid
		}

		-- Overwrite variation if ReferenceObjectData has it
		local s_ROD = ReferenceObjectData(p_Parent)

		if s_ROD.objectVariation then
			s_Variation = ObjectVariation(s_ROD.objectVariation).nameHash
		end
	end

	local s_TimeStamp
	if p_PendingInfo then
		s_TimeStamp = p_PendingInfo.timeStamp
		s_Variation = p_PendingInfo.variation
	end
	if not s_TimeStamp then
		s_TimeStamp = self:NextTimeStamp()
	end

	---@type GameObject
	local s_GameObject = GameObject {
		guid = GenerateTempGuid(), -- we set a tempGuid, it will later be set to a vanilla or custom guid
		name = s_Blueprint.name,
		parentData = GameObjectParentData {},
		transform = p_Transform,
		variation = s_Variation,
		origin = GameObjectOriginType.Vanilla,
		timeStamp = s_TimeStamp,
		isDeleted = false,
		isEnabled = true,
		gameEntities = {},
		children = {},
		realm = Realm.Realm_ClientAndServer,
		originalRef = s_OriginalRef,
		isMadeInPlay = p_PendingInfo == nil and p_Parent ~= nil and p_Parent:Is('SpawnReferenceObjectData'),
	}

	if p_PendingInfo ~= nil then
		s_GameObject.creatorName = p_PendingInfo.creatorName
		s_GameObject.isVariationMissing = p_PendingInfo.isVariationMissing

		-- Adopt overrides ONLY if the spawn actually carried some. A plain spawn carries none, and
		-- assigning that nil replaced the constructor's `arg.overrides or {}` with nil -- after
		-- which the FIRST edit to that object threw
		--     GameObject.lua:567: attempt to index a nil value (field 'overrides')
		-- inside SetOverride, so the edit was never recorded, and the subsequent Apply correctly
		-- reported "nothing to apply". Reported from the field as "changes to vehicles do nothing,
		-- and I can't change gravity after the first time" -- level objects (which keep their {})
		-- worked while spawned ones silently refused every edit.
		--
		if p_PendingInfo.overrides ~= nil then
			-- Re-keyed: the WebUI's keys lack the leading dot (GameObject.CanonicalOverrides).
			s_GameObject.overrides = GameObject.CanonicalOverrides(p_PendingInfo.overrides)
		end
	end

	s_GameObject.blueprintCtrRef = CtrRef {
		typeName = p_Blueprint.typeInfo.name,
		name = s_Blueprint.name,
		partitionGuid = s_BlueprintPartitionGuid,
		instanceGuid = s_BlueprintInstanceGuid
	}


	if self.m_GameObjects[tostring(s_GameObject.guid)] ~= nil then
		m_Logger:Warning("GameObject with guid already existed, overwriting: " .. tostring(s_GameObject.guid))
	end

	self.m_GameObjects[tostring(s_GameObject.guid)] = s_GameObject

	--- Resolve the parent
	if p_Parent ~= nil then
		local s_ReferenceObjectData = self.m_ReferenceObjectDatas[tostring(p_Parent.instanceGuid)]
		local s_ParentGameObjectGuid
		local s_ParentGameObject

		if s_ReferenceObjectData ~= nil then
			s_ParentGameObjectGuid = s_ReferenceObjectData.parentGuid
			s_ParentGameObject = self.m_GameObjects[tostring(s_ParentGameObjectGuid)]
		end
		-- Root object
		if s_ReferenceObjectData == nil or s_ParentGameObjectGuid == nil or s_ParentGameObject == nil then
			-- An unknown ROD does not mean no parent. A vehicle's sub-blueprints carry a parent
			-- the editor never registered a ReferenceObjectData for, and they are built INSIDE
			-- the vehicle's own CreateFromBlueprint call -- so the blueprint stack, pushed around
			-- p_HookCtx:Call(), names the blueprint enclosing this one. Prefer that over calling
			-- it a root, which is what put one DefaultTankHUD / Tank1pFX / TeamRadioVehicleVO per
			-- vehicle at the top of the tree next to the level's world groups.
			local s_StackParent = self.m_BlueprintStack[#self.m_BlueprintStack]

			if s_StackParent ~= nil and s_StackParent ~= s_GameObject and
				p_PendingInfo == nil then
				self:ResolveChildObject(s_GameObject, s_StackParent)
			else
				if p_PendingInfo == nil then
					self:HoldForOwner(s_GameObject, p_Parent)
				end

				self:ResolveRootObject(s_GameObject, p_PendingInfo)
			end
		else
			-- Child object
			m_Logger:Write("ResolveChildObject")
			m_Logger:Write("Child: " .. s_GameObject.name)
			m_Logger:Write("Parent: " .. s_ParentGameObject.name)
			self:ResolveChildObject(s_GameObject, s_ParentGameObject)

			-- A spawner makes the next one too.
			if not s_GameObject.isMadeInPlay then
				self.m_ReferenceObjectDatas[tostring(p_Parent.instanceGuid)] = nil
			end
		end
	else
		-- No parent ReferenceObjectData -- but that does not mean no parent.
		--
		-- A vehicle's own sub-blueprints (DefaultTankHUD, Tank1pFX, LandVehicle_DamageState_FX,
		-- DisabledInputBehavior_Tank, TeamRadioVehicleVO, ...) are built INSIDE the vehicle's
		-- CreateFromBlueprint call and arrive with p_Parent nil, so they used to land at the top
		-- of the tree, one copy per vehicle on the map, sitting next to the level's world groups.
		--
		-- We already know what is being built: the blueprint stack is pushed around
		-- p_HookCtx:Call(), so while a nested blueprint resolves, the top of the stack is the
		-- blueprint that encloses it. That is the parent. The stack is empty for genuine
		-- top-level objects, which keeps them roots.
		local s_StackParent = self.m_BlueprintStack[#self.m_BlueprintStack]

		if p_PendingInfo == nil and s_StackParent ~= nil and
			s_StackParent ~= s_GameObject then
			self:ResolveChildObject(s_GameObject, s_StackParent)
		elseif p_PendingInfo == nil then
			m_Logger:Write('Found vanilla object without parent. Name: ' .. tostring(s_Blueprint.name) .. ', Guid: ' .. tostring(s_Blueprint.instanceGuid)) -- TODO: do we need to add these objects?
			-- Ignore, these are usually weapons and soldier entities, which we dont support (at least for now)
			s_GameObject.isMadeInPlay = true
			self:ResolveRootObject(s_GameObject, p_PendingInfo)
		else
			-- Custom object, parent is root
			m_Logger:Write('Found custom object without parent')
			self:ResolveRootObject(s_GameObject, p_PendingInfo)
		end
	end

	--- Save ReferenceObjectDatas that the blueprint might have, to resolve parents of descendants.
	--For prefabs:
	if s_Blueprint:Is('PrefabBlueprint') then
		for _, l_Member in pairs(s_Blueprint.objects) do
			-- A Frostbite object array can hold NULL entries; pairs yields them as nil and the
			-- :Is() below then dies with "attempt to index a nil value". This runs inside the
			-- entity-creation hook during level load, so one null member used to take the whole
			-- server down mid-map. RealityMod's reworked levels contain them.
			if l_Member ~= nil and l_Member:Is('ReferenceObjectData') then
				self.m_ReferenceObjectDatas[tostring(l_Member.instanceGuid)] = { parentGuid = s_GameObject.guid, typeName = l_Member.typeInfo.name }
			end
		end
	end

	-- For blueprints:
	if s_Blueprint:Is('ObjectBlueprint') and s_Blueprint.object ~= nil then
		if s_Blueprint.object:Is('ReferenceObjectData') then
			self.m_ReferenceObjectDatas[tostring(s_Blueprint.object.instanceGuid)] = { parentGuid = s_GameObject.guid, typeName = s_Blueprint.object.typeInfo.name }
		end
	end

	if s_BlueprintPartitionGuid then
		self.m_PendingBlueprint[s_BlueprintPartitionGuid] = s_GameObject
	end

	return s_GameObject
end

---Files the entities of a built blueprint under p_GameObject and announces the object.
function GameObjectManager:AdoptBlueprintEntities(p_GameObject, p_EntityBus, p_Transform, p_PendingInfo)
	---vvvv This is children to parent / bottom to top vvvv

	-- Custom object have to be manually initialized.
	if p_GameObject.origin == GameObjectOriginType.Custom or p_GameObject.origin == GameObjectOriginType.CustomChild then
		for _, l_Entity in pairs(p_EntityBus.entities) do
			-- TODO: find out if the blueprint is client or server only and init in correct realm, maybe Realm_ClientAndServer otherwise.
			l_Entity:Init(self.m_Realm, true)
		end
	end

	for l_Index, l_Entity in pairs(p_EntityBus.entities) do
		local s_InstanceId = l_Entity.instanceId

		if self.m_ProcessedEntities[s_InstanceId] then
			-- Already claimed -- but by WHOM. The per-entity hook attributes late-arriving entities
			-- through a PARTITION-keyed slot, and every instance of one blueprint shares a
			-- partition, so a second BMP2's entities get filed under the first one. That claim also
			-- sets m_ProcessedEntities, so this loop used to skip them unconditionally and the real
			-- owner was left with no entities -- no entities means no AABB, which means clicking the
			-- vehicle draws no selection outline while the PREVIOUS vehicle draws two.
			--
			-- Several parts of a level can share one bus. Only the first blueprint that
			-- lists the entity can correct a guess made by OnEntityCreate.
			local s_Owner = self.m_EntityOwners[s_InstanceId]

			if s_Owner == nil then
				goto continue
			end

			local s_ClaimedEntity = s_Owner.gameEntities[s_InstanceId]

			if s_Owner == p_GameObject then
				s_ClaimedEntity.indexInBlueprint = l_Index
				goto continue
			end

			if s_ClaimedEntity.indexInBlueprint ~= nil or self:IsDescendantOf(s_Owner, p_GameObject) then
				goto continue
			end

			s_Owner.gameEntities[s_InstanceId] = nil
			self.m_ProcessedEntities[s_InstanceId] = nil
		end

		local s_GameEntity = p_GameObject.gameEntities[s_InstanceId]

		if s_GameEntity ~= nil then
			goto continue
		end

		s_GameEntity = self.m_PendingEntities[s_InstanceId]
		if s_GameEntity == nil then
			---@type GameEntity
			s_GameEntity = GameEntity {
				entity = l_Entity,
				instanceId = s_InstanceId,
				typeName = l_Entity.typeInfo.name,
				-- Pending info present == this spawn was requested by the editor, so the entity is
				-- ours to free later. Level-load entities arrive with no pending info and stay
				-- untagged, which keeps them on the Disable-only path.
				isEditorSpawned = p_PendingInfo ~= nil,
			}
		else
			m_Logger:Write('Processing an entity that was pending')
		end

		s_GameEntity.indexInBlueprint = l_Index

		if s_GameEntity.aabb == nil and s_GameEntity.typeName ~= "OccluderVolumeEntity" and l_Entity:Is("SpatialEntity") then
			s_GameEntity:SetSpatial(SpatialEntity(l_Entity), p_Transform)
		end

		if s_GameEntity.initiatorRef == nil and s_GameEntity.entity.data then
			s_GameEntity.initiatorRef = CtrRef {
				typeName = s_GameEntity.entity.data.typeInfo.name,
				instanceGuid = tostring(s_GameEntity.entity.data.instanceGuid),
				partitionGuid = InstanceParser:GetPartition(s_GameEntity.entity.data.instanceGuid)
			}
		end

		p_GameObject.gameEntities[s_InstanceId] = s_GameEntity
		self.m_EntityOwners[s_InstanceId] = p_GameObject
		self.m_PendingEntities[s_InstanceId] = nil
		self.m_ProcessedEntities[s_InstanceId] = true

		::continue::
	end

	if SharedUtils:IsClientModule() and Placeholders:IsStartPosition(p_GameObject) then
		Placeholders:Mark(p_GameObject)
	end

	--- If its a root object all children are now resolved so we update WebUI.
	if p_GameObject.parentData.guid == nil then
		-- Keep unclaimed parent links until their children arrive. Level destruction clears them.
		if p_GameObject.guid ~= PREVIEW_GUID then
			-- Defer editor/WebUI-tree registration over frames (OnInjectedReadyPump) for ALL bulk
			-- level-load root objects — injected saves AND vanilla/NoHavok statics alike — so
			-- registering thousands at once never blocks the frame (the freeze the baked-static
			-- skip used to dodge by dropping them). The object is already in m_GameObjects
			-- (selectable via the engine raycast) and rendered natively; this only makes it appear
			-- and become tree-editable a few frames later. User spawns go through the immediate
			-- pending-custom path below, so interactive placement still feels instant.
			-- An object waiting for its owner is announced by AdoptPendingParented instead, so it
			-- enters the tree already parented. The tree cannot move a node it already holds
			-- (onSpawnedGameObject returns early on a known id), so arriving in the right place
			-- the first time is the only thing that works.
			if p_GameObject.pendingParentPrimary == nil then
				table.insert(self.m_PendingInjectedReady, p_GameObject)
			end
		end
	end

	--- If its a root custom object we call ready event.
	if p_PendingInfo ~= nil then
		-- [M1] Is this the respawn of a per-instance clone (ReinstantiateFromClone)? If a clone is
		-- registered for this editor-guid, adopt it as internalBlueprint and RESTORE the original
		-- blueprintCtrRef — the clone spawned as p_Blueprint, so the ctrRef computed above points at
		-- the clone's unregistered guid/partition, which would break the inspector fetch and the
		-- object's identity. Must run BEFORE the dispatch below (so the WebUI receives the correct reference). The
		-- overrides are already baked into the clone, so flag isCloneRespawn to skip the re-apply
		-- further down (re-applying would re-clone + respawn endlessly).
		local s_CloneEntry = self.m_InstanceClones[tostring(p_GameObject.guid)]

		if s_CloneEntry ~= nil then
			p_GameObject.internalBlueprint = s_CloneEntry.dc
			p_GameObject.blueprintCtrRef = CtrRef(s_CloneEntry.originalRef)
			p_GameObject.isCloneRespawn = true

			-- Keep pointing at the vanilla ROD we replaced, so the save can still tell the level
			-- generator to exclude it.
			if s_CloneEntry.vanillaRef ~= nil then
				p_GameObject.originalRef = CtrRef(s_CloneEntry.vanillaRef)
			end
		end

		if p_GameObject.guid ~= PREVIEW_GUID then
			-- A networked vehicle's entities exist only on the server as far as the editor can see, so
			-- hand the client the boxes it needs to draw a selection outline.
			if not SharedUtils:IsClientModule() then
				ReplicatedEntities:ReplicateSpatialEntities(p_GameObject)
			end

			Events:DispatchLocal("GameObjectManager:GameObjectReady", p_GameObject)
		end
	end

	if p_GameObject.guid == PREVIEW_GUID then -- Set collision to 0,0,0 so we don't hit the same object over and over
		p_GameObject:SetTransform(LinearTransform(), true)
		p_GameObject:SetTransform(p_Transform, false)
	end

	-- Re-apply saved overrides on a fresh spawn (e.g. load-injected objects). Skip clone
	-- respawns: their overrides are already baked into the adopted clone, and re-applying would
	-- clone-and-respawn again forever.
	--
	-- QUEUED, not applied inline: SetOverrides clones the blueprint AND schedules a delete/respawn,
	-- so a project with many overridden objects fired that many clone+respawn cycles during level
	-- load. Loading a save with 321 recoloured lights killed the client outright — the save could
	-- be written but never reopened. Spreading them over frames is the same treatment the injected
	-- -ready queue above already gets, and for the same reason.
	-- Also queued when the BLUEPRINT LAYER carries structural ops: such an instance needs a clone
	-- with the layer applied even when it has no overrides of its own (SetOverrides builds it).
	if not p_GameObject.isCloneRespawn and (p_GameObject:HasOverrides() or
		(p_GameObject.blueprintCtrRef ~= nil and BlueprintRecords:BlueprintHasLayer(p_GameObject.blueprintCtrRef.instanceGuid))) then
		self.m_PendingOverrides[#self.m_PendingOverrides + 1] = tostring(p_GameObject.guid)
		self.m_PendingOverridesDue = self.m_PendingOverridesDue or {}
		self.m_PendingOverridesDue[tostring(p_GameObject.guid)] =
			(self.m_PumpClock or 0) + (ME_CONFIG.SPAWN_OVERRIDES_SETTLE or 0)
	end
end

function GameObjectManager:ResolveRootObject(p_GameObject, p_PendingInfo)
	self.m_GameObjects[tostring(p_GameObject.guid)] = nil -- Remove temp guid from array

	if p_PendingInfo then                              -- We spawned this custom entitybus
		p_GameObject.parentData = GameObjectParentData {
			guid = p_PendingInfo.parentData.guid,
			typeName = p_PendingInfo.parentData.typeName,
			primaryInstanceGuid = p_PendingInfo.parentData.primaryInstanceGuid,
			partitionGuid = p_PendingInfo.parentData.partitionGuid
		}
		p_GameObject.guid = Guid(p_PendingInfo.customGuid)
		p_GameObject.origin = GameObjectOriginType.Custom
	else
		if string.find(p_GameObject.blueprintCtrRef.name:lower(), "nohavok") then
			local s_BundleName = p_GameObject.blueprintCtrRef.name:gsub('NoHavok_', '')
			p_GameObject.origin = GameObjectOriginType.NoHavok
			-- No parent data, add the bundle name as an offset and use a predefined havok guid
			p_GameObject.guid = self:GetNoHavokGuid(HAVOK_GUID, s_BundleName .. '/' .. p_GameObject.name, p_GameObject.transform.trans)
		else
			-- This is a vanilla root object
			p_GameObject.guid = self:GetLevelObjectGuid(p_GameObject)
			p_GameObject.origin = GameObjectOriginType.Vanilla

			self.m_VanillaGameObjectGuids[tostring(p_GameObject.guid)] = p_GameObject.guid
		end
	end

	-- A clone respawn taking a VANILLA object's place (ReinstantiateFromClone marked the level's object
	-- deleted and spawned the clone under its guid): keep that object so a later revert of everything
	-- that made this instance unique can put it back (RestoreReplacedVanilla).
	local s_Existing = self.m_GameObjects[tostring(p_GameObject.guid)]

	if s_Existing ~= nil and s_Existing ~= p_GameObject and p_GameObject.origin == GameObjectOriginType.Custom and
		(s_Existing.origin == GameObjectOriginType.Vanilla or s_Existing.origin == GameObjectOriginType.NoHavok) then
		self.m_ReplacedVanilla[tostring(p_GameObject.guid)] = s_Existing
		-- The save names the level's own reference by this, so that a build does not place the object twice.
		p_GameObject.originalRef = s_Existing.originalRef
	end

	if p_PendingInfo then
		self:EnterInPrefab(p_GameObject)
	end

	self.m_GameObjects[tostring(p_GameObject.guid)] = p_GameObject
end

---Files an object under the placed prefab it belongs to, so that it moves and goes with the prefab. A changed part takes
---the place of the prefab's own part and its reference, which a build leaves out.
function GameObjectManager:EnterInPrefab(p_GameObject)
	local s_Parent = self:GetGameObject(p_GameObject.parentData.guid)

	if s_Parent == nil or (s_Parent.origin ~= GameObjectOriginType.Custom and s_Parent.origin ~= GameObjectOriginType.CustomChild) then
		return
	end

	for l_Index, l_Child in ipairs(s_Parent.children) do
		if l_Child.guid == p_GameObject.guid then
			p_GameObject.originalRef = l_Child.originalRef
			s_Parent.children[l_Index] = p_GameObject
			return
		end
	end

	local s_Member = AssetParts:OwnMemberOf(p_GameObject)

	if s_Member ~= nil then
		p_GameObject.originalRef = CtrRef(s_Member)
	end

	table.insert(s_Parent.children, p_GameObject)
end

function GameObjectManager:ResolveChildObject(p_GameObject, p_ParentGameObject)
	-- This is a child of either a custom gameObject or a vanilla gameObject, find the parent!
	p_GameObject.parentData = GameObjectParentData {
		guid = p_ParentGameObject.guid,
		typeName = p_ParentGameObject.blueprintCtrRef.typeName,
		primaryInstanceGuid = p_ParentGameObject.blueprintCtrRef.instanceGuid,
		partitionGuid = p_ParentGameObject.blueprintCtrRef.partitionGuid
	}

	if p_GameObject.originalRef.partitionGuid == nil then
		p_GameObject.originalRef.partitionGuid = p_ParentGameObject.blueprintCtrRef.partitionGuid -- TODO: Confirm that this is correct
	end

	p_GameObject.origin = p_ParentGameObject.origin
	p_GameObject.isMadeInPlay = p_GameObject.isMadeInPlay or p_ParentGameObject.isMadeInPlay
	self.m_GameObjects[tostring(p_GameObject.guid)] = nil -- Remove temp guid from array

	if p_GameObject.origin == GameObjectOriginType.Vanilla then
		p_GameObject.guid = self:GetLevelObjectGuid(p_GameObject)
		self.m_VanillaGameObjectGuids[tostring(p_GameObject.guid)] = p_GameObject.guid
	elseif p_GameObject.origin == GameObjectOriginType.NoHavok then
		p_GameObject.guid = self:GetNoHavokGuid(p_GameObject.parentData.guid, p_GameObject.name, p_GameObject.transform.trans)

	else
		local s_Asset = AssetParts:AssetOf(p_ParentGameObject)
		local s_Key = s_Asset and AssetFactory:MemberKeyOf(p_GameObject.originalRef.instanceGuid)
		local s_CustomGuid

		if s_Key then
			-- A part of an asset keeps its guid when the asset changes.
			s_CustomGuid = Guid(AssetParts:PartGuid(p_ParentGameObject.guid, s_Asset, s_Key))
			p_GameObject.name = AssetFactory:MemberNameOf(p_GameObject.originalRef.instanceGuid) or p_GameObject.name
			p_GameObject.variation = AssetFactory:MemberVariationOf(p_GameObject.originalRef.instanceGuid)
		else
			local i = 1

			repeat
				s_CustomGuid = GenerateChildGuid(p_GameObject.parentData.guid, i)
				i = i + 1
			until self.m_GameObjects[tostring(s_CustomGuid)] == nil
		end

		p_GameObject.guid = s_CustomGuid
		p_GameObject.origin = GameObjectOriginType.CustomChild

	end

	self.m_GameObjects[tostring(p_GameObject.guid)] = p_GameObject
	table.insert(p_ParentGameObject.children, p_GameObject)
end

function GameObjectManager:UpdateGameObjectRealm(p_Guid, p_Realm)
	local s_GameObject = self.m_GameObjects[tostring(p_Guid)]

	if s_GameObject == nil then
		m_Logger:Error('Tried to update realm of a gameobject that doesn\'t exist')
		return
	end

	s_GameObject.realm = p_Realm
end

function GameObjectManager:GetVanillaGameObjectsGuids()
	return self.m_VanillaGameObjectGuids
end

function GameObjectManager:AddGameObjectToTable(p_GameObject)
	local s_GuidAsString = tostring(p_GameObject.guid)

	if self.m_GameObjects[s_GuidAsString] ~= nil then
		m_Logger:Warning("GameObject with the same guid already exists: " .. s_GuidAsString)
	end

	self.m_GameObjects[s_GuidAsString] = p_GameObject -- add gameObject to our array of gameObjects now that it is finalized
end

---Whether the running level is that of a new map (MapProject).
function GameObjectManager:IsNewMap()
	return tostring(SharedUtils:GetLevelName()):find('EditorMap', 1, true) ~= nil
end

---Whether a partition is one of the running new map: its groups, such as a flag with its spawns, and its light.
---@param p_PartitionGuid Guid|string
function GameObjectManager:IsOfNewMap(p_PartitionGuid)
	local s_Partition = ResourceManager:FindDatabasePartition(Guid(tostring(p_PartitionGuid)))

	return s_Partition ~= nil and s_Partition.name:lower():find('^levels/editormap/') ~= nil
end

---A ReferenceObjectData in the level's own data (its LevelData, a SubWorldData or a WorldPartData) places one object, and
---so does one in a group of a new map. One inside another blueprint is shared by every placement of that blueprint.
---@param p_Reference DataContainer
function GameObjectManager:PlacesOnce(p_Reference)
	local s_Partition = ResourceManager:FindDatabasePartition(p_Reference.partitionGuid)
	local s_Primary = s_Partition and s_Partition.primaryInstance

	return s_Primary ~= nil and (s_Primary:Is('SubWorldData') or s_Primary:Is('WorldPartData') or
		self:IsOfNewMap(p_Reference.partitionGuid))
end

---The guid of an object that came with the level. A project puts the changes of a new map's own objects into the data of the
---level, so there the place does not identify an object, but the reference that places it does.
function GameObjectManager:GetLevelObjectGuid(p_GameObject)
	if not self:IsNewMap() then
		return self:GetVanillaGuid(p_GameObject.name, p_GameObject.transform.trans)
	end

	local s_Reference = p_GameObject.originalRef

	if s_Reference.partitionGuid and self:IsOfNewMap(s_Reference.partitionGuid) and
		self.m_GameObjects[tostring(s_Reference.instanceGuid):upper()] == nil then
		return Guid(tostring(s_Reference.instanceGuid))
	end

	return self:GetVanillaGuid(p_GameObject.name .. tostring(s_Reference.instanceGuid), p_GameObject.parentData.guid)
end

---Whether an object belongs to a game mode of a new map. Its entities are game logic, and all flags of a client go when one
---of them stops. So a running level keeps them, and the next load does without the object (MapProject:UseChanges).
function GameObjectManager:IsModeObject(p_GameObject)
	while p_GameObject ~= nil and self:IsNewMap() do
		if p_GameObject.blueprintCtrRef.typeName == 'SubWorldData' then
			return p_GameObject.origin == GameObjectOriginType.Vanilla
		end

		p_GameObject = p_GameObject.parentData and self.m_GameObjects[tostring(p_GameObject.parentData.guid)]
	end

	return false
end

function GameObjectManager:GetVanillaGuid(p_Name, p_Transform)
	local s_VanillaGuid = GenerateVanillaGuid(p_Name, p_Transform, 0)
	local s_Increment = 1

	while self.m_GameObjects[tostring(s_VanillaGuid)] ~= nil do
		s_VanillaGuid = GenerateVanillaGuid(p_Name, p_Transform, s_Increment)
		s_Increment = s_Increment + 1
	end

	return s_VanillaGuid
end

function GameObjectManager:GetNoHavokGuid(p_ParentGuid, p_Name, p_Transform)
	local s_NewGuid = GenerateNoHavokGuid(p_ParentGuid, p_Name, p_Transform, 0)
	local s_Increment = 1

	while self.m_GameObjects[tostring(s_NewGuid)] ~= nil do
		s_NewGuid = GenerateNoHavokGuid(p_ParentGuid, p_Name, p_Transform, s_Increment)
		s_Increment = s_Increment + 1
	end

	return s_NewGuid
end

---Put a replaced VANILLA object back (see m_ReplacedVanilla). The Custom incarnation at the guid goes
---the way a user delete goes (entities destroyed, descendants untracked, clone dropped); the level's
---own object -- marked deleted by ReinstantiateFromClone, its entities disabled and still alive -- is
---re-registered under its guid, re-owns its entities and is undeleted (Enable through GameEntity, so
---the Disable/Stop guard applies). It is then exactly what it was before Apply: Vanilla origin, no
---clone, not user-modified, counted by nothing.
---@return boolean restored
function GameObjectManager:RestoreReplacedVanilla(p_Guid)
	local s_Guid = tostring(p_Guid)
	local s_Vanilla = self.m_ReplacedVanilla[s_Guid]
	local s_Custom = self.m_GameObjects[s_Guid]

	if s_Vanilla == nil or s_Custom == nil or s_Custom == s_Vanilla then
		return false
	end

	self:DeleteGameObject(s_Guid, false)
	self.m_VanillaGameObjectGuids[s_Guid] = s_Vanilla.guid

	-- Not p_AutoModified: isDeleted goes back to its original value and the field compares equal, so
	-- the object is no longer user-modified and the save leaves it alone.
	local s_Ok, s_Err = pcall(function() s_Vanilla:MarkAsUndeleted() end)

	if not s_Ok then
		m_Logger:Error("RestoreReplacedVanilla: undelete of '" .. tostring(s_Vanilla.name) .. "' threw: " .. tostring(s_Err))
	end

	m_Logger:Warning("RestoreReplacedVanilla: '" .. tostring(s_Vanilla.name) .. "' (" .. s_Guid ..
		") is the level's own object again")

	Events:DispatchLocal("GameObjectManager:GameObjectReady", s_Vanilla)

	return true
end

---Is p_Object p_Ancestor itself, or nested somewhere beneath it?
function GameObjectManager:IsDescendantOf(p_Object, p_Ancestor)
	local s_Node = p_Object
	local s_Depth = 0

	-- Depth-capped: a malformed parent chain must not hang the entity loop.
	while s_Node ~= nil and s_Depth < 32 do
		if s_Node == p_Ancestor then
			return true
		end

		local s_ParentGuid = s_Node.parentData ~= nil and s_Node.parentData.guid or nil

		if s_ParentGuid == nil then
			return false
		end

		s_Node = self.m_GameObjects[tostring(s_ParentGuid)]
		s_Depth = s_Depth + 1
	end

	return false
end

---Untrack every descendant GameObject of a custom object that is going away, and tell the WebUI.
---
---GameObject:Destroy disables/frees child ENTITIES but never removes the child GameObjects from
---m_GameObjects, so each deleted vehicle left its 14 sub-blueprint objects (DefaultTankHUD,
---Tank1pFX, ArmorSwitcher, ...) tracked forever: measured 84 orphans after deleting 6 vehicles.
---They count as user-modified, so they were written into every later project save as well.
---@return string[] the untracked guids
function GameObjectManager:UntrackDescendants(p_GameObject)
	local s_Stale = {}

	local function s_Collect(p_Object)
		if p_Object == nil or p_Object.children == nil then
			return
		end

		for _, l_Child in pairs(p_Object.children) do
			s_Collect(l_Child)
			s_Stale[#s_Stale + 1] = tostring(l_Child.guid)
		end
	end

	s_Collect(p_GameObject)

	if #s_Stale == 0 then
		return s_Stale
	end

	local s_Removals = {}

	for _, l_Guid in ipairs(s_Stale) do
		local s_Child = self.m_GameObjects[l_Guid]

		if s_Child ~= nil then
			self:ForgetEntitiesOf(s_Child)
		end

		self.m_GameObjects[l_Guid] = nil
		self.m_InstanceClones[l_Guid] = nil
		self.m_PendingReinstantiate[l_Guid] = nil
		s_Removals[#s_Removals + 1] = {
			type = CARType.DeletedGameObject,
			gameObjectTransferData = { guid = l_Guid },
		}
	end

	if ClientTransactionManager ~= nil then
		ClientTransactionManager:AddResponse(s_Removals)
	end

	p_GameObject.children = {}

	return s_Stale
end

---@param p_Guid string|Guid
---@param p_KeepClone boolean|nil true when the caller respawns the same editor object right after
---(ReinstantiateFromClone, SetVariation): the per-instance clone must survive the delete. A USER
---delete drops it, or m_InstanceClones grows by one entry per deleted edited object.
function GameObjectManager:DeleteGameObject(p_Guid, p_KeepClone)
	local s_GameObject = self.m_GameObjects[tostring(p_Guid)]

	if s_GameObject == nil then
		m_Logger:Error("GameObject not found: " .. p_Guid)
		return false
	end

	if s_GameObject.isDeleted == true then
		m_Logger:Error("GameObject was already marked as deleted: " .. p_Guid)
		return true
	end

	if s_GameObject.origin == GameObjectOriginType.Vanilla or s_GameObject.origin == GameObjectOriginType.NoHavok then
		s_GameObject:MarkAsDeleted()
	else
		s_GameObject:Destroy()
		s_GameObject.isDeleted = true
		self:UntrackDescendants(s_GameObject)
		self.m_GameObjects[tostring(p_Guid)] = nil

		if not p_KeepClone then
			self.m_InstanceClones[tostring(p_Guid)] = nil
			self.m_PendingReinstantiate[tostring(p_Guid)] = nil

			-- An edited level object goes back to the level's own object, which is deleted since the edit replaced it.
			-- The save and a late join take the deletion from there.
			self.m_GameObjects[tostring(p_Guid)] = self.m_ReplacedVanilla[tostring(p_Guid)]
			self.m_ReplacedVanilla[tostring(p_Guid)] = nil
		end

		-- m_EntityOwners / m_ProcessedEntities / m_PendingEntities were written per entity and NEVER
		-- pruned, so every entity the editor ever saw kept an entry -- and m_EntityOwners holds a
		-- strong reference to the GameObject, which kept the whole object alive after deletion too.
		-- Spawning freely for a couple of minutes was enough to exhaust the game's memory
		-- ("Your game has run out of memory", exit code 8). A vanilla object stays tracked with its
		-- disabled entities for undo, so its entries stay as well.
		self:ForgetEntitiesOf(s_GameObject)
	end

	return true
end

---Deletes every object that the editor made. The new scripts make them again after a reload (ProjectManager:RestoreKept).
function GameObjectManager:DeleteCustomObjects()
	local s_Guids = {}

	for l_Guid, l_GameObject in pairs(self.m_GameObjects) do
		if l_GameObject.origin == GameObjectOriginType.Custom then
			table.insert(s_Guids, l_Guid)
		end
	end

	for _, l_Guid in ipairs(s_Guids) do
		-- It can be gone with its parent.
		if self.m_GameObjects[l_Guid] ~= nil then
			self:DeleteGameObject(l_Guid)
		end
	end
end

local function HasLiveEntity(p_GameObject)
	for _, l_GameEntity in pairs(p_GameObject.gameEntities) do
		if l_GameEntity.entity ~= nil then
			return true
		end
	end

	for _, l_Child in pairs(p_GameObject.children) do
		if HasLiveEntity(l_Child) then
			return true
		end
	end

	return false
end

---Forgets a destroyed entity, because a new one can get its instanceId. Takes out an object that the game made, when the
---game destroyed the last entity of it.
---@param p_GameEntity GameEntity
function GameObjectManager:OnEntityDestroyed(p_GameEntity)
	local s_InstanceId = p_GameEntity.instanceId
	local s_GameObject = self.m_EntityOwners[s_InstanceId]
	local s_Destroyed = nil

	if self.m_PendingEntities[s_InstanceId] == p_GameEntity then
		self.m_PendingEntities[s_InstanceId] = nil
	end

	if s_GameObject ~= nil and s_GameObject.gameEntities[s_InstanceId] == p_GameEntity then
		self.m_EntityOwners[s_InstanceId] = nil
		self.m_ProcessedEntities[s_InstanceId] = nil
	end

	while s_GameObject ~= nil and s_GameObject.isMadeInPlay and s_GameObject.origin == GameObjectOriginType.Vanilla and
		not HasLiveEntity(s_GameObject) do
		s_Destroyed = s_GameObject
		s_GameObject = self:GetGameObject(s_GameObject.parentData.guid)
	end

	if s_Destroyed ~= nil then
		self:TakeOut(s_Destroyed)
	end
end

---Takes out an object that the game destroyed. The object above it stays.
function GameObjectManager:TakeOut(p_GameObject)
	local s_Guid = tostring(p_GameObject.guid)
	local s_Parent = self:GetGameObject(p_GameObject.parentData.guid)

	self:UntrackDescendants(p_GameObject)
	self:ForgetEntitiesOf(p_GameObject)
	self.m_GameObjects[s_Guid] = nil
	self.m_VanillaGameObjectGuids[s_Guid] = nil

	for l_Index, l_Child in ipairs(s_Parent ~= nil and s_Parent.children or {}) do
		if l_Child == p_GameObject then
			table.remove(s_Parent.children, l_Index)
			break
		end
	end

	if ClientTransactionManager ~= nil then
		ClientTransactionManager:AddResponse({ {
			type = CARType.DeletedGameObject,
			gameObjectTransferData = { guid = s_Guid },
		} })
	else
		ServerGameObjectManager:OnDestroyed(s_Guid)
	end
end

---Drop every per-entity bookkeeping entry belonging to an object, and its children.
---
---These tables are keyed by entity instanceId with no lifetime of their own, so without this they
---grow for the whole level and pin their GameObjects in memory.
function GameObjectManager:ForgetEntitiesOf(p_GameObject)
	if p_GameObject == nil then
		return 0
	end

	local s_Dropped = 0

	if p_GameObject.gameEntities ~= nil then
		for l_InstanceId, _ in pairs(p_GameObject.gameEntities) do
			-- The instanceId of a destroyed entity can belong to an entity of another object now.
			if self.m_EntityOwners[l_InstanceId] == p_GameObject then
				self.m_EntityOwners[l_InstanceId] = nil
				self.m_ProcessedEntities[l_InstanceId] = nil
				self.m_PendingEntities[l_InstanceId] = nil
				s_Dropped = s_Dropped + 1
			end
		end
	end

	if p_GameObject.children ~= nil then
		for _, l_Child in pairs(p_GameObject.children) do
			s_Dropped = s_Dropped + self:ForgetEntitiesOf(l_Child)
		end
	end

	return s_Dropped
end

function GameObjectManager:UndeleteGameObject(p_Guid)
	local s_GameObject = self.m_GameObjects[tostring(p_Guid)]

	if s_GameObject == nil then
		m_Logger:Error("GameObject not found: " .. p_Guid)
		return false
	end

	if s_GameObject.isDeleted == false then
		m_Logger:Error("GameObject was not marked as deleted before undeleting: " .. p_Guid)
		return false
	end
	if s_GameObject.origin ~= GameObjectOriginType.Vanilla and s_GameObject.origin ~= GameObjectOriginType.NoHavok then
		m_Logger:Error("GameObject was not a vanilla object " .. p_Guid)
		return false
	end

	s_GameObject:MarkAsUndeleted()

	return true
end

function GameObjectManager:EnableGameObject(p_Guid)
	local s_GameObject = self.m_GameObjects[tostring(p_Guid)]

	if s_GameObject == nil then
		m_Logger:Error("Failed to find and enable blueprint: " .. p_Guid)
		return false
	end

	s_GameObject:Enable()

	return true
end

function GameObjectManager:DisableGameObject(p_Guid)
	local s_GameObject = self.m_GameObjects[tostring(p_Guid)]

	if s_GameObject == nil then
		m_Logger:Error("Failed to find and disable blueprint: " .. p_Guid)
		return false
	end

	s_GameObject:Disable()

	return true
end

function GameObjectManager:SetTransform(p_Guid, p_LinearTransform, p_UpdateCollision)
	local s_GameObject = self.m_GameObjects[tostring(p_Guid)]

	if s_GameObject == nil then
		m_Logger:Error('Object with id ' .. tostring(p_Guid) .. ' does not exist')
		return false
	end

	return s_GameObject:SetTransform(p_LinearTransform, p_UpdateCollision)
end

function GameObjectManager:SetObjectName(p_Guid, p_Name)
	local s_GameObject = self.m_GameObjects[tostring(p_Guid)]

	if s_GameObject == nil then
		m_Logger:Write("SetObjectName: no object " .. tostring(p_Guid))
		return false
	end

	-- a traceable field: a renamed vanilla object counts as user-modified and is saved with its name
	s_GameObject:SetField("name", p_Name)

	return true
end

---Whether an object is an effect that the author placed and that plays. An effect that was turned or scaled stops, also
---after Stop and Start. One that is made again plays (GH #289). Only the client has effects.
function GameObjectManager:IsPlacedEffect(p_Guid)
	local s_GameObject = self.m_GameObjects[tostring(p_Guid)]

	return SharedUtils:IsClientModule() and s_GameObject ~= nil and s_GameObject.origin == GameObjectOriginType.Custom and
		s_GameObject.isEnabled and s_GameObject.blueprintCtrRef.typeName == 'EffectBlueprint'
end

function GameObjectManager:SetVariation(p_Guid, p_Variation)
	return self:Respawn(p_Guid, p_Variation)
end

---Makes the entities of an object again.
---@param p_Variation number|nil the new variation, or nil to keep the one it has
function GameObjectManager:Respawn(p_Guid, p_Variation)
	local s_GameObject = self.m_GameObjects[tostring(p_Guid)]

	if s_GameObject == nil then
		m_Logger:Error('Object with id ' .. tostring(p_Guid) .. ' does not exist')
		return false
	end

	local s_Clone = self:GetInstanceClone(p_Guid)

	if s_Clone ~= nil then
		return self:ReinstantiateFromClone(p_Guid, s_Clone, p_Variation)
	end

	local s_TransferData = s_GameObject:GetGameObjectTransferData()
	s_TransferData.variation = p_Variation or s_TransferData.variation

	local s_Parts = self:GetChangedParts(s_GameObject)

	self:SpawnWithParts("server", p_Guid, s_Parts, function()
		self:DeleteGameObject(p_Guid, true)

		return self:SpawnInPlace("server", s_TransferData)
	end)

	return true
end

-- [M1] Register a per-instance blueprint clone for an editor GameObject. p_Copies is the map
-- DataContainerExt:DeepCopy returned with it (original guid -> copy). p_OriginalRefTable is
-- the object's ORIGINAL blueprintCtrRef (as a table) — the create hook restores it after a
-- clone respawn, since the clone's own guid isn't registered in InstanceParser/ResourceManager.
function GameObjectManager:RegisterInstanceClone(p_Guid, p_CloneDC, p_Copies, p_OriginalRefTable, p_VanillaRef)
	-- vanillaRef is the LEVEL's ReferenceObjectData this instance came from, not the blueprint.
	-- Editing a vanilla object's EBX re-registers it as Custom, and the respawn built a fresh
	-- GameObject with an empty originalRef — so the save no longer said which vanilla ROD to
	-- exclude, the baked level kept the original AND added ours, and you saw the untouched
	-- vanilla object sitting exactly where the edited one should be.
	local s_Existing = self.m_InstanceClones[tostring(p_Guid)]

	self.m_InstanceClones[tostring(p_Guid)] = {
		dc = p_CloneDC,
		copies = p_Copies,
		originalRef = p_OriginalRefTable,
		vanillaRef = p_VanillaRef or (s_Existing ~= nil and s_Existing.vanillaRef or nil),
		-- The server part of a listen server can take the clone out later (ReinstantiateFromClone).
		wasInPartition = p_CloneDC.partition ~= nil,
	}
end

-- Forget an object's clone CONTAINER but keep the entry's identity (originalRef, vanillaRef), so the
-- next SetOverrides makes a fresh clone from the shared blueprint and the save still knows which
-- vanilla ROD this object replaced. Used before replaying overrides onto a fresh clone.
function GameObjectManager:DropInstanceCloneDC(p_Guid)
	local s_Entry = self.m_InstanceClones[tostring(p_Guid)]

	if s_Entry ~= nil then
		s_Entry.dc = nil
		s_Entry.copies = nil
	end

	self.m_PendingReinstantiate[tostring(p_Guid)] = nil
end

-- Returns the cloned DataContainer for an editor GameObject, or nil if the instance hasn't been
-- made unique yet (still sharing the prefab blueprint).
function GameObjectManager:GetInstanceClone(p_Guid)
	local s_Entry = self.m_InstanceClones[tostring(p_Guid)]

	if s_Entry ~= nil then
		return s_Entry.dc
	end

	return nil
end

-- Re-instantiate an object's live entities from a per-instance clone DC, preserving its editor
-- identity (guid/transform/parent/variation/overrides). Mirrors SetVariation's proven
-- delete+respawn model but spawns from the clone directly (an unregistered runtime DC that
-- FindInstanceByGuid can't resolve). p_Variation is the new variation, or nil to keep the one it has.
function GameObjectManager:ReinstantiateFromClone(p_Guid, p_CloneDC, p_Variation)
	local s_GameObject = self.m_GameObjects[tostring(p_Guid)]

	if s_GameObject == nil then
		m_Logger:Error('ReinstantiateFromClone: object ' .. tostring(p_Guid) .. ' does not exist')
		return false
	end

	-- In a listen server the server part can already have replaced this clone in the partition, and its objects get their
	-- collision from there. The client part gets the same change next, which makes the object again.
	if self.m_InstanceClones[tostring(p_Guid)].wasInPartition and p_CloneDC.partition == nil then
		s_GameObject.variation = p_Variation or s_GameObject.variation
		return true
	end

	local s_TransferData = s_GameObject:GetGameObjectTransferData()
	s_TransferData.variation = p_Variation or s_TransferData.variation
	local s_Parts = self:GetChangedParts(s_GameObject)

	self:SpawnWithParts("server", p_Guid, s_Parts, function()
		-- Respawning a prefab creates fresh child GameObjects with new guids; the delete untracks the
		-- current incarnation's descendants (UntrackDescendants) and tells the WebUI to drop them, and
		-- KEEPS the per-instance clone, which is what the respawn below builds from.
		self:DeleteGameObject(p_Guid, true)

		local s_IsSpawned = self:InvokeBlueprintSpawnFromClone(p_Guid, "server", p_CloneDC, s_TransferData.parentData, s_TransferData.transform, s_TransferData.variation, s_TransferData.overrides, s_TransferData.timeStamp)
		self:RestoreNameAndState(s_TransferData)

		return s_IsSpawned
	end)

	return true
end

-- Like InvokeBlueprintSpawn, but spawns from a runtime clone DataContainer instead of resolving
-- a registered blueprint by guid. Pending is keyed on the clone's (unique) instanceGuid, since
-- the create hook fires with the clone as p_Blueprint.
function GameObjectManager:InvokeBlueprintSpawnFromClone(p_GameObjectGuid, p_SenderName, p_CloneDC, p_ParentData, p_LinearTransform, p_Variation, p_Overrides, p_TimeStamp)
	if p_CloneDC == nil or p_LinearTransform == nil then
		m_Logger:Error('InvokeBlueprintSpawnFromClone: clone or transform is nil.')
		return false
	end

	p_Variation = p_Variation or 0

	local s_ObjectBlueprint = _G[p_CloneDC.typeInfo.name](p_CloneDC)

	local s_Record = { customGuid = p_GameObjectGuid, creatorName = p_SenderName, parentData = p_ParentData, overrides = p_Overrides, timeStamp = p_TimeStamp }

	local s_Params = EntityCreationParams()
	s_Params.transform = p_LinearTransform
	s_Params.variationNameHash = p_Variation
	-- NON-networked: the clone DC isn't registered in ResourceManager, so replicating it would
	-- hand the peer a blueprint guid it can't resolve. Each realm renders its own clone locally.
	-- Now that both realms clone under the SAME (deterministic) instance guid, the peer can
	-- resolve what we replicate, so honour the blueprint's needNetworkId instead of forcing false.
	-- Vehicles MUST be spawned networked. Verified standalone (Admin/Mods/MakeWritableRepro):
	-- CreateEntitiesFromBlueprint on Vehicles/BMP2/BMP2 with networked = false kills the realm on
	-- the FIRST spawn, while the identical call with networked = true succeeds. A leftover
	-- diagnostic pinned this to false, which meant every post-edit respawn of a vehicle was doing
	-- the fatal thing.
	s_Params.networked = s_ObjectBlueprint.needNetworkId == true

	-- The level's own reference to a light holds its priority. GH #202 is about references made at runtime.
	local s_VanillaRef = self.m_InstanceClones[tostring(p_GameObjectGuid)].vanillaRef

	if s_VanillaRef ~= nil and s_VanillaRef.typeName == 'VisualEnvironmentReferenceObjectData' then
		s_Params.parentRepresentative = CtrRef(s_VanillaRef):Get()
	end

	-- While suspended, a networked object that re-enters SetOverrides is refreshed by Disable/Enable (VehiclePreview:Show).
	VehiclePreview:Suspend()

	local s_EntityBus, s_IsMade = self:CreateSpawnEntities(p_CloneDC, s_Params, s_Record)
	VehiclePreview:Resume()

	if s_EntityBus == nil then
		if HasNoEntity(p_CloneDC, s_IsMade) then
			return true
		end

		m_Logger:Error("Spawning from clone failed")

		return false
	end

	if SharedUtils:IsClientModule() and not s_Params.networked and (p_Variation or 0) == 0 then
		for _, l_Override in pairs(p_Overrides or {}) do
			if GameObject.MaterialSlot(l_Override) then
				-- GetEntity finds nothing for a blueprint's root object, so match the bus's entities by data.
				local s_ObjectGuid = tostring(s_ObjectBlueprint.object.instanceGuid)
				local s_Entity = nil
				for _, l_Entity in pairs(s_EntityBus.entities) do
					if l_Entity.data ~= nil and tostring(l_Entity.data.instanceGuid) == s_ObjectGuid then
						s_Entity = l_Entity
						break
					end
				end
				if s_Entity == nil or not ClientUtils:ApplyMaterialOverrides(s_Entity) then
					m_Logger:Warning('Could not apply material overrides to ' .. tostring(p_GameObjectGuid))
				end
				break
			end
		end
	end

	return true
end

---Files an entity that the server sent for an editor object. The server also destroys it.
---@param p_GameObject GameObject
---@param p_GameEntity GameEntity
function GameObjectManager:AddReceivedEntity(p_GameObject, p_GameEntity)
	if not p_GameObject.isEnabled then
		p_GameEntity:Disable()
	end

	p_GameObject.gameEntities[p_GameEntity.instanceId] = p_GameEntity
	self.m_EntityOwners[p_GameEntity.instanceId] = p_GameObject
end

function GameObjectManager:OnEntityCreate(p_Hook, p_EntityData, p_Transform)
	local s_Entity = p_Hook:Call()

	if not s_Entity then
		return
	end

	if p_EntityData:Is('VehicleEntityData') then
		VehicleBuses:Add(p_EntityData, s_Entity.bus)
	elseif p_EntityData:Is('WaterEntityData') then
		ProjectLevel.AddLevelWater(p_EntityData, s_Entity)
	end

	local s_InstanceId = s_Entity.instanceId
	---@type GameEntity|nil
	local s_GameEntity = self.m_PendingEntities[s_InstanceId]

	if s_GameEntity ~= nil then
		m_Logger:Write('Entity already pending its processing')
		return
	end

	local s_TypeName = s_Entity.typeInfo.name
	---@type GameEntity
	s_GameEntity = GameEntity {
		entity = s_Entity,
		instanceId = s_InstanceId,
		typeName = s_TypeName,
		-- Created while one of our own spawns was in flight, so it's ours to free later.
		-- Everything the level creates on its own falls outside the window and stays untagged.
		isEditorSpawned = self.m_CurrentSpawn ~= nil,
	}
	local s_DataGuid = tostring(p_EntityData.instanceGuid)
	local s_PartitionGuid = InstanceParser:GetPartition(s_DataGuid)
	s_GameEntity.initiatorRef = CtrRef {
		typeName = p_EntityData.typeInfo.name,
		instanceGuid = s_DataGuid,
		partitionGuid = s_PartitionGuid
	}

	if SharedUtils:IsClientModule() and self.m_CurrentSpawn == nil and NetworkedPrefabs:Take(s_GameEntity, s_Entity.bus) then
		return
	end

	-- Prefer the object whose blueprint is being built right now; fall back to the partition slot
	-- for entities that arrive outside any blueprint creation (level load).
	--
	-- Getting this wrong is not a cosmetic miss: this hook marks the entity in m_ProcessedEntities,
	-- and the authoritative entity-bus loop skips anything already processed. So a wrong guess here
	-- is permanent -- the correct owner never gets the entity, and an object with no entities has
	-- no AABB and therefore no selection outline.
	local s_PendingGameObject = self.m_BlueprintStack[#self.m_BlueprintStack]

	if s_PendingGameObject == nil then
		s_PendingGameObject = self.m_PendingBlueprint[s_PartitionGuid]
	end

	-- Never file a late-arriving entity onto an editor-spawned object through the PARTITION slot.
	-- That slot holds one object per partition, so it is stale the moment a blueprint has two
	-- instances -- and worse, it keeps pointing at a user-spawned object while the level streams,
	-- so the FIRST vehicle spawned quietly absorbed ~200 level entities. Their boxes are scattered
	-- across the map, which is why clicking that vehicle outlined a completely different one.
	--
	-- Objects the editor spawned do not need this path: statics get their entities from the entity
	-- bus, and vehicles get their boxes replicated from the server (the client never sees a
	-- networked vehicle's entities at all). Level objects still rely on the slot, so they keep it.
	if s_PendingGameObject ~= nil and self.m_BlueprintStack[#self.m_BlueprintStack] == nil and
		(s_PendingGameObject.origin == GameObjectOriginType.Custom or
			s_PendingGameObject.origin == GameObjectOriginType.CustomChild) then
		return
	end

	if s_PendingGameObject then
		if s_TypeName ~= "OccluderVolumeEntity" and s_Entity:Is("SpatialEntity") then
			s_GameEntity:SetSpatial(SpatialEntity(s_Entity), s_PendingGameObject.transform)
		end

		-- Set custom objects' entities enabled by default, or disabled when the project disabled the object. This can't
		-- be done in CreateEntitiesFromBlueprint, for some reason it doesn't work
		if (s_PendingGameObject.origin == GameObjectOriginType.Custom or s_PendingGameObject.origin == GameObjectOriginType.CustomChild) and
			(s_Entity:Is('GameEntity') or s_Entity:Is('EffectEntity')) and
			s_TypeName ~= "ServerVehicleEntity" then
			-- Small delay before firing an event, otherwise it may crash
			Timer:Simple(0.2, function()
				if s_PendingGameObject.isEnabled then
					s_GameEntity:Enable()
				else
					s_GameEntity:Disable()
				end
			end)
		end

		s_PendingGameObject.gameEntities[s_InstanceId] = s_GameEntity
		self.m_EntityOwners[s_InstanceId] = s_PendingGameObject
		self.m_PendingEntities[s_InstanceId] = nil
		self.m_ProcessedEntities[s_InstanceId] = true


		-- No GameObjectReady re-dispatch here, deliberately.
		--
		-- It was added so a vehicle's entity data would reach the WebUI, but it fired on EVERY late
		-- attach, including level objects streaming in. Each dispatch makes the UI tear down and
		-- rebuild that object's spatial children, and inspector_sweep_e2e caught the result: 199
		-- "Entity with id ... already exists" errors across a 40-blueprint sweep.
		--
		-- It is redundant now anyway: a vehicle's boxes arrive through OnReplicatedEntities, which
		-- dispatches once, for the one object that actually changed.
	else
		self.m_PendingEntities[s_InstanceId] = s_GameEntity

		m_Logger:Write('Couldnt find entity\'s pending GO, saving')
	end
end

if SharedUtils:IsClientModule() then
	GameObjectManager = GameObjectManager(Realm.Realm_Client)
else
	GameObjectManager = GameObjectManager(Realm.Realm_Server)
end

return GameObjectManager
