---@class PartitionSerializer
--- Server-side EBX partition serializer.
---
--- Walks a loaded Frostbite DatabasePartition via the VEXT reflection API (TypeInfo / FieldInformation)
--- and produces the exact JSON shape the WebUI inspector expects (see WebUI/src/script/types/ebx/*.ts).
--- This replaces the static webx dependency (https://webx.powback.com/Games/Venice/<name>.json) with
--- live data from the running game.
---
--- Target shape (webx-compatible):
---   { "$guid", "$name", "$primaryInstance",
---     "$instances": [ { "$guid", "$type", "$baseClass", "$fields": { "<Field>": <field>, ... } } ] }
--- plus two keys webx never had, because a JSON object cannot carry field order (see _FieldOrder):
---   "$fieldOrder"  : [ "<Field>", ... ]                 declaration order, base-most type first
---   "$fieldGroups" : [ { "$type": "EntityData", "$count": 7 }, ... ]   slices of $fieldOrder
--- where <field> is one of:
---   primitive : { "$type": "Single", "$value": 1.0 }
---   struct    : { "$type": "SomeStruct", "$value": { "<SubField>": <field>, ... } }
---   vec3      : { "$type": "Vec3", "$value": { "x": <field>, "y": <field>, "z": <field> } }
---   transform : { "$type": "LinearTransform", "$value": { "right": <vec3 field>, "up", "forward", "trans" } }
---   enum      : { "$type": "EnumName", "$enum": true, "$value": 3, "$enumValue": "Name" }
---   reference : { "$type": "DcType", "$ref": true, "$value": { "$instanceGuid", "$partitionGuid" } } | null
---   array     : { "$type": "<elementType>", "$array": true, "$value": [ ... ] }
---
--- Reflection helpers getFields(), isPrintable(), firstToLower() are globals from
--- __shared/Util/DataContainerExt (loaded on both realms).
PartitionSerializer = class 'PartitionSerializer'

local m_Logger = Logger("PartitionSerializer", false)

-- Cap struct recursion so a malformed / self-similar struct can never loop forever.
-- References (DataContainers) are NEVER recursed (emitted as pointers), so real EBX depth is small.
local MAX_DEPTH = 24

-- Serialized JSON is streamed to the requesting client in fixed-size string chunks. A single NetEvent
-- with a whole partition string can exceed the reliable-channel size limit (same lesson as LevelInjector).
local CHUNK_SIZE = 8000
-- Chunk-messages flushed per Engine:Update tick, so a big partition never hitches the server.
local MSGS_PER_TICK = 10

-- LinearTransform fields are emitted unread when ME_CONFIG.SERIALIZE_TRANSFORMS is false (default
-- true; see Config.lua for why the 2026-12-10 heap-corruption attribution was withdrawn).
local function m_IsUnreadableType(p_TypeName)
	if p_TypeName == "LinearTransform" and ME_CONFIG.SERIALIZE_TRANSFORMS ~= true then
		return true
	end

	-- Dev: further types to leave unread, comma-separated (bisecting the same heap corruption).
	local s_Extra = ME_CONFIG.DEV_SER_SKIP_TYPES

	return type(s_Extra) == 'string' and string.find(',' .. s_Extra .. ',', ',' .. tostring(p_TypeName) .. ',', 1, true) ~= nil
end

-- ME_CONFIG.DEV_SER_TRACE: one log line BEFORE each native field read of the serializer, so a native
-- death names the type and field it followed (the server log flushes per line).
local function m_Trace(p_Where, p_Type, p_Field)
	if ME_CONFIG.DEV_SER_TRACE == true then
		print('[SER-TRACE] ' .. p_Where .. ' ' .. tostring(p_Type) .. '.' .. tostring(p_Field))
	end
end

function PartitionSerializer:__init()
	m_Logger:Write("Initializing PartitionSerializer")
	-- partitionGuidLower -> partition name (lowercase), STRINGS only. Never an engine handle: a cached
	-- handle outlives its partition whenever a level unloads bundles under it, and every read of a
	-- freed handle (even `.guid`, even inside pcall) is a native access violation that takes the
	-- server down. Partitions are resolved live through the engine on every lookup.
	self.m_Partitions = {}
	-- The level the cached handles belong to (see OnLoadResources).
	self.m_CacheLevel = nil
	-- FIFO of outgoing responses, each { player, msgs = {...}, idx }. A list, not one slot: a
	-- single slot meant a new request discarded whatever was still being sent.
	self.m_SendQueue = {}
	-- Requests received over the network, served one per Engine:Update (see OnRequestPartitionData).
	self.m_Requests = {}
	self:RegisterEvents()
end

function PartitionSerializer:RegisterEvents()
	-- Cache every partition as it loads so we can serialize it on demand later.
	Events:Subscribe('Partition:Loaded', self, self.OnPartitionLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Level:LoadResources', self, self.OnLoadResources)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)

	-- WebUI (via client Lua) asks for a partition's live data.
	-- Payload: a JSON string { requestId, guid, name }.
	NetEvents:Subscribe('MapEditor:RequestPartitionData', self, self.OnRequestPartitionData)
end

---@param p_Partition DatabasePartition
function PartitionSerializer:OnPartitionLoaded(p_Partition)
	if p_Partition == nil or p_Partition.guid == nil then
		return
	end

	local s_Name = nil
	pcall(function() s_Name = p_Partition.name end)
	self.m_Partitions[tostring(p_Partition.guid):lower()] = s_Name ~= nil and tostring(s_Name):lower() or ''
end

---A DIFFERENT level is starting to load: the cached names belong to the old one.
---
---Why the cache holds names and not partition handles: a cached handle outlives its partition, and
---reading a freed one is a native fault, not a Lua error, so pcall does not catch it. It happened
---twice, both exit 5 with an access violation in veniceext reading `p_Partition.guid`:
--- * a map change (RealityMod's XP1_004 save loaded from MP_001), then selecting an object: the
---   inspector missed the cache and walked every stale handle in the name lookup;
--- * a project reload of the SAME level with a content mod's bundles in the Game compartment
---   (RMBundles): the level's own partitions stay mounted, but the mod's are unloaded and loaded
---   again, so their handles went stale even though the level never changed. A partition request
---   from the client arrived mid-reload (with a vehicle spawned beforehand, reliably), and the
---   lookup's liveness probe read `.guid` from a freed handle.
---Dropping the map here only keeps names of partitions that no longer exist from piling up.
---@param p_LevelName string
function PartitionSerializer:OnLoadResources(p_LevelName)
	local s_Level = tostring(p_LevelName)

	if self.m_CacheLevel ~= nil and self.m_CacheLevel ~= s_Level then
		m_Logger:Write("Level changed (" .. self.m_CacheLevel .. " -> " .. s_Level .. "): dropping cached partitions")
		self.m_Partitions = {}
	end

	self.m_CacheLevel = s_Level
end

function PartitionSerializer:OnLevelDestroy()
	-- Do NOT drop the cached partition handles here.
	--
	-- Loading a project restarts the level, and on a restart the partitions stay MOUNTED so
	-- Partition:Loaded never re-fires (the same behaviour LevelInjector documents). Clearing on
	-- destroy therefore emptied this cache permanently: every inspector lookup afterwards returned
	-- "Partition not loaded on server" until the server was fully restarted, which is exactly what
	-- made the inspector go blank for every object after a project load (GH #390).
	--
	-- The cache holds names, not handles, so nothing in it can be stale in a dangerous way:
	-- _ResolvePartition asks the engine for the live partition on every lookup.
	self.m_SendQueue = {}
	self.m_Requests = {}
	-- Requests that arrive while the next level loads wait for it (OnEngineUpdate): served now, they
	-- would look for partitions that are not there yet and answer "not loaded".
	self.m_LevelLoading = true
end

function PartitionSerializer:OnLevelLoaded()
	self.m_LevelLoading = false
end

--============================ Public API ============================--

--- Serialize a partition to the WebUI EBX table. Returns nil on failure.
---@param p_GuidOrName string partition GUID (preferred) or the name the caller knows
---@param p_Name string|nil optional display name to echo into "$name"
---@param p_MissHandled boolean|nil the caller has a fallback for a miss (logged as info, not an error)
---@return table|nil
function PartitionSerializer:SerializePartition(p_GuidOrName, p_Name, p_MissHandled)
	local s_Partition = self:_ResolvePartition(p_GuidOrName)

	if s_Partition == nil then
		if p_MissHandled then
			m_Logger:Write("Partition not cached, trying the instance fallback: " .. tostring(p_GuidOrName))
		else
			m_Logger:Error("Partition not found / not loaded: " .. tostring(p_GuidOrName))
		end

		return nil
	end

	local s_Result = {
		["$guid"] = tostring(s_Partition.guid),
		["$name"] = p_Name or self:_PartitionName(s_Partition, p_GuidOrName),
		["$primaryInstance"] = "",
		["$instances"] = {},
	}

	local s_Ok, s_Primary = pcall(function() return s_Partition.primaryInstance end)
	if s_Ok and s_Primary ~= nil and s_Primary.instanceGuid ~= nil then
		s_Result["$primaryInstance"] = tostring(s_Primary.instanceGuid)
	end

	local s_InstancesOk, s_Instances = pcall(function() return s_Partition.instances end)
	if not s_InstancesOk or s_Instances == nil then
		m_Logger:Error("Failed to read partition.instances for " .. tostring(p_GuidOrName))
		return s_Result
	end

	for _, l_Instance in ipairs(s_Instances) do
		local s_InstOk, s_InstTable = pcall(function() return self:_SerializeInstance(l_Instance) end)

		if s_InstOk and s_InstTable ~= nil then
			table.insert(s_Result["$instances"], s_InstTable)
		elseif not s_InstOk then
			m_Logger:Write("Skipped an instance (serialize error): " .. tostring(s_InstTable))
		end
	end

	return s_Result
end

--============================ Runtime clone subtree ============================--

local ZERO_GUID = "00000000-0000-0000-0000-000000000000"

--- True when a DataContainer is a RUNTIME object rather than a member of a loaded partition.
---
--- The per-instance blueprint clones (GameObject:SetOverrides -> DeepClone) are created at runtime
--- and belong to no partition, which is exactly what makes them un-bakeable today: they exist only
--- in this process. That also makes them easy to tell apart from the stock content they reference —
--- a clone's own members have no partition guid, while everything it points at that came with the
--- game still does, and must stay an external reference rather than being copied into our bundle.
---@param p_Dc DataContainer
---@return boolean
function PartitionSerializer:_IsRuntimeDc(p_Dc)
	if p_Dc == nil then
		return false
	end

	-- By identity, not by partition guid. VEXT reports the zero guid for EVERY container reached
	-- through another container, stock ones included, so the old test ("no partition guid ->
	-- runtime") made the overlay of a BMP2 clone descend through the vehicle's entire stock graph
	-- -- track wheels, unlocks, and down into SoundGraphData, whose field reads exit the dedicated
	-- server silently (measured 2026-12-10, tools/e2e/server/server_clone_gc.py --serialize with
	-- ME_CONFIG.DEV_SER_TRACE: the last line before each death was a sound/unlock container deep in
	-- the stock graph). A container is runtime when the editor made it: a clone
	-- (DataContainerExt:ShallowCopy records it) or an added component (EBXManager).
	local s_Guid = nil
	pcall(function() s_Guid = tostring(p_Dc.instanceGuid):upper() end)

	return s_Guid ~= nil and self:_IsRuntimeGuid(s_Guid)
end

---@param p_Guid string upper case instance guid
---@return boolean
function PartitionSerializer:_IsRuntimeGuid(p_Guid)
	-- An editor-authored asset is serialized with a filter that names exactly ITS containers
	-- (AssetManager:SerializeAsset): another asset it nests is a reference to that asset's own
	-- partition, not part of this one.
	if self.m_RuntimeFilter ~= nil then
		return self.m_RuntimeFilter(p_Guid) == true
	end

	if g_RuntimeCloneGuids ~= nil and g_RuntimeCloneGuids[p_Guid] then
		return true
	end

	return EBXManager ~= nil and EBXManager:IsRuntimeGuid(p_Guid)
end

--- The sound types the inspector needs for the volume, radius and fade of a sound. Every field of them was read on
--- the server, for every sound of a level, without a crash.
local READABLE_SOUND_TYPES = {
	SoundEntityData = true,
	SoundPatchConfigurationAsset = true,
	SoundPatchAsset = true,
	SoundGraphData = true,
	SoundGraphPluginRef = true
}

--- Container types whose field reads are known to kill the realm. Never read into them; the
--- same guard DataContainerExt applies.
local function m_UnsafeType(p_TypeName)
	if READABLE_SOUND_TYPES[p_TypeName] then
		return false
	end

	local s_Lower = tostring(p_TypeName):lower()
	return string.match(s_Lower, "voice") ~= nil or string.match(s_Lower, "sound") ~= nil
end

--- Collect every runtime DataContainer reachable from p_Root (inclusive), following only fields
--- that are themselves runtime — references into real partitions are endpoints, not edges.
---@param p_Root DataContainer
---@return table[] list of DataContainers, root first
function PartitionSerializer:_CollectRuntimeSubtree(p_Root)
	local s_Collected = {}
	local s_Seen = {}
	local s_Queue = { p_Root }

	while #s_Queue > 0 do
		local s_Dc = table.remove(s_Queue, 1)
		local s_Guid = nil
		pcall(function() s_Guid = tostring(s_Dc.instanceGuid) end)

		if s_Guid ~= nil and not s_Seen[s_Guid] then
			s_Seen[s_Guid] = true
			s_Collected[#s_Collected + 1] = s_Dc

			for _, l_Child in ipairs(self:_ChildDataContainers(s_Dc)) do
				if self:_IsRuntimeDc(l_Child) then
					s_Queue[#s_Queue + 1] = l_Child
				end
			end
		end
	end

	return s_Collected
end

--- Every DataContainer referenced by p_Dc's fields, INCLUDING ones reachable only through inline
--- structs. Mirrors the recursion in _SerializeFields: that walk descends into structs, so a walk
--- that only looked at top-level fields would miss containers the serialized output still
--- references — dangling pointers in the emitted partition (observed: 5 of 371 refs on a real
--- WallLamp clone).
---@param p_Dc DataContainer
---@return table[]
function PartitionSerializer:_ChildDataContainers(p_Dc)
	local s_Children = {}
	self:_CollectFieldDataContainers(p_Dc, s_Children, 0)
	return s_Children
end

--- Append every DataContainer referenced by p_Value's fields into p_Out, recursing through inline
--- structs but NEVER through DataContainers (those are the graph edges the caller follows itself).
---@param p_Value table instance or inline struct
---@param p_Out table[] accumulator
---@param p_Depth number
function PartitionSerializer:_CollectFieldDataContainers(p_Value, p_Out, p_Depth)
	if p_Value == nil or p_Depth > MAX_DEPTH then
		return
	end

	local s_TypeInfo = nil
	pcall(function() s_TypeInfo = p_Value.typeInfo end)

	if s_TypeInfo == nil then
		return
	end

	local s_Casted = p_Value
	pcall(function() s_Casted = _G[s_TypeInfo.name](p_Value) end)

	for _, l_Field in ipairs(getFields(s_TypeInfo)) do
		if l_Field.typeInfo == nil or l_Field.typeInfo.enum or isPrintable(l_Field.typeInfo.name) then
			goto continue
		end

		local s_Ok, s_FieldValue = pcall(function() return s_Casted[firstToLower(l_Field.name)] end)

		if not s_Ok or s_FieldValue == nil then
			goto continue
		end

		if l_Field.typeInfo.array then
			local s_Len = 0
			pcall(function() s_Len = #s_FieldValue end)

			for i = 1, s_Len do
				local s_Member = nil
				pcall(function() s_Member = s_FieldValue[i] end)

				if s_Member ~= nil then
					self:_TakeDataContainerOrRecurse(s_Member, p_Out, p_Depth)
				end
			end
		else
			self:_TakeDataContainerOrRecurse(s_FieldValue, p_Out, p_Depth)
		end

		::continue::
	end
end

--- A DataContainer is an edge (collect it, stop); anything else with fields is an inline struct
--- whose own fields may still reference containers (descend).
function PartitionSerializer:_TakeDataContainerOrRecurse(p_Value, p_Out, p_Depth)
	local s_IsDc = false
	pcall(function() s_IsDc = (p_Value.instanceGuid ~= nil) end)

	if s_IsDc then
		p_Out[#p_Out + 1] = p_Value
		return
	end

	self:_CollectFieldDataContainers(p_Value, p_Out, p_Depth + 1)
end

--- Partition guid of a referenced container, as a string. A runtime container (a clone member)
--- has none, and tostring(nil) would put the literal text "nil" in the JSON — emit the zero guid
--- instead, which is what "belongs to no partition" means everywhere else in this file.
--- The {instanceGuid, partitionGuid} a reference should be written as.
---
--- With a copy-on-write overlay in flight (m_RefMap), a reference to a container we did NOT copy is
--- redirected to the STOCK original instead of the clone. That is what keeps the mesh chain
--- pointing at content the level already has loaded and registered.
---@param p_Value DataContainer
---@return table
function PartitionSerializer:_RefTarget(p_Value)
	local s_Guid = nil
	pcall(function() s_Guid = tostring(p_Value.instanceGuid) end)

	if s_Guid ~= nil and self.m_RefMap ~= nil and self.m_RefMap[s_Guid] ~= nil then
		local s_Mapped = self.m_RefMap[s_Guid]

		return {
			["$instanceGuid"] = s_Mapped.instanceGuid,
			["$partitionGuid"] = s_Mapped.partitionGuid,
		}
	end

	return {
		["$instanceGuid"] = s_Guid,
		["$partitionGuid"] = self:_RefPartitionGuid(p_Value),
	}
end

---@param p_Value DataContainer
---@return string
function PartitionSerializer:_RefPartitionGuid(p_Value)
	local s_Guid = nil
	pcall(function() s_Guid = p_Value.partitionGuid end)

	-- VEXT reports no partitionGuid for a container reached THROUGH another container (a blueprint's
	-- Mesh, PhysicsData, components). Its partition still knows: without this a clone's references
	-- to the stock mesh were written as local, the generator could not resolve them, and the baked
	-- object had no mesh or physics (the server ran it; a client never finished loading the level).
	if s_Guid == nil or tostring(s_Guid) == "" or tostring(s_Guid) == "nil" or tostring(s_Guid) == ZERO_GUID then
		pcall(function()
			if p_Value.partition ~= nil then
				s_Guid = p_Value.partition.guid
			end
		end)
	end

	if s_Guid == nil then
		return ZERO_GUID
	end

	local s_Str = tostring(s_Guid)

	if s_Str == "" or s_Str == "nil" then
		return ZERO_GUID
	end

	return s_Str
end

--- Serialize a runtime clone (and its runtime members) as a standalone partition table, in the
--- same shape SerializePartition produces. This is what makes a per-instance EBX override
--- bakeable: the level generator can compile it as a real partition and point the object's
--- ReferenceObjectData at it instead of the stock blueprint (GH #396).
---@param p_Root DataContainer the cloned blueprint
---@param p_Name string partition name to embed
---@return table|nil
function PartitionSerializer:SerializeCloneSubtree(p_Root, p_Name)
	if p_Root == nil then
		return nil
	end

	local s_RootGuid = nil
	pcall(function() s_RootGuid = tostring(p_Root.instanceGuid) end)

	if s_RootGuid == nil then
		m_Logger:Error("SerializeCloneSubtree: root has no instanceGuid")
		return nil
	end

	local s_Members = self:_CollectRuntimeSubtree(p_Root)

	local s_Result = {
		["$guid"] = s_RootGuid, -- the generator remaps this to a fresh partition guid
		["$name"] = p_Name or ("CustomBlueprints/" .. s_RootGuid),
		["$primaryInstance"] = s_RootGuid,
		["$instances"] = {},
	}

	for _, l_Dc in ipairs(s_Members) do
		local s_Ok, s_Table = pcall(function() return self:_SerializeInstance(l_Dc) end)

		if s_Ok and s_Table ~= nil then
			table.insert(s_Result["$instances"], s_Table)
		elseif not s_Ok then
			m_Logger:Write("SerializeCloneSubtree: skipped a member: " .. tostring(s_Table))
		end
	end

	return s_Result
end

--============================ Copy-on-write overlay partition ============================--

--- Serialize ONLY what an override actually changed, referencing stock content for the rest.
---
--- SerializeCloneSubtree emits the whole clone, and DeepClone is deep — editing one light's colour
--- on a wall lamp copies 239 containers including the entire render chain
--- (StaticModelEntityData / CompositeMeshAsset / MeshLodGroup / RigidMeshAsset / MeshMaterial).
--- Every copy gets a NEW instance guid, so the baked object references mesh assets the level has
--- never seen: absent from the mesh-variation index, resources not in our bundle. The object is
--- placed, correctly referenced, and draws nothing.
---
--- So don't copy what didn't change. The clone is structurally identical to the blueprint it came
--- from, so the two can be walked in lockstep to pair every cloned container with its stock
--- counterpart. Containers whose values actually differ are emitted; everything else is left as an
--- EXTERNAL reference to the stock container, which is already registered and already renders.
--- Dirtiness propagates upward because a parent pointing at a modified child must itself be a copy.
---
---@param p_CloneRoot DataContainer the per-instance clone
---@param p_OriginalRoot DataContainer the shared blueprint it was cloned from
---@param p_Name string partition name
---@return table|nil partition, number emitted, number total
function PartitionSerializer:SerializeOverlayPartition(p_CloneRoot, p_OriginalRoot, p_Name, p_OriginalPartitionGuid)
	if p_CloneRoot == nil or p_OriginalRoot == nil then
		return nil, 0, 0
	end

	local s_Pairs, s_Order, s_Parents = self:_PairSubtree(p_CloneRoot, p_OriginalRoot)
	local s_Dirty = self:_ComputeDirty(s_Pairs, s_Order, s_Parents)

	-- Clean containers become pointers at the stock originals. Dirty ones keep their clone guid and
	-- resolve to this partition (their partitionGuid is empty, which the generator rewrites).
	local s_RefMap = {}

	for _, l_Guid in ipairs(s_Order) do
		if not s_Dirty[l_Guid] then
			local s_Entry = s_Pairs[l_Guid]
			-- VEXT does not report partitionGuid on a container reached THROUGH another container,
			-- so the child's own value comes back as the zero guid — which would make the reference
			-- look local and defeat the whole point. Every clean node came from the original
			-- blueprint, so that blueprint's partition is the correct home for all of them.
			local s_Pg = self:_RefPartitionGuid(s_Entry.original)

			if (s_Pg == ZERO_GUID or s_Pg == "") and p_OriginalPartitionGuid ~= nil then
				s_Pg = tostring(p_OriginalPartitionGuid)
			end

			s_RefMap[l_Guid] = {
				instanceGuid = tostring(s_Entry.original.instanceGuid),
				partitionGuid = s_Pg,
			}
		end
	end

	self.m_RefMap = s_RefMap

	local s_Result = {
		["$guid"] = tostring(p_CloneRoot.instanceGuid),
		["$name"] = p_Name,
		["$primaryInstance"] = tostring(p_CloneRoot.instanceGuid),
		["$instances"] = {},
	}

	local s_Emitted = 0

	for _, l_Guid in ipairs(s_Order) do
		if s_Dirty[l_Guid] then
			local s_Ok, s_Table = pcall(function()
				return self:_SerializeInstance(s_Pairs[l_Guid].clone)
			end)

			if s_Ok and s_Table ~= nil then
				table.insert(s_Result["$instances"], s_Table)
				s_Emitted = s_Emitted + 1
			end
		end
	end

	self.m_RefMap = nil

	return s_Result, s_Emitted, #s_Order
end

--- Walk clone and original in lockstep, pairing containers by structural position.
--- Guids are never compared — the clone's are new by construction.
---@return table pairs guidLower -> { clone, original, parents = {guid...} }, table order
function PartitionSerializer:_PairSubtree(p_CloneRoot, p_OriginalRoot)
	local s_Pairs = {}
	local s_Order = {}
	local s_Parents = {}
	local s_Queue = { { clone = p_CloneRoot, original = p_OriginalRoot } }

	while #s_Queue > 0 do
		local s_Item = table.remove(s_Queue, 1)
		local s_Guid = nil
		pcall(function() s_Guid = tostring(s_Item.clone.instanceGuid) end)

		-- Parent links are tracked in their OWN table, never by pre-creating the pair entry: doing
		-- that makes the "already visited" test below fire on a node's first dequeue, so it is
		-- never descended into and the whole subtree collapses to the root.
		if s_Guid ~= nil and s_Pairs[s_Guid] == nil then
			s_Pairs[s_Guid] = { clone = s_Item.clone, original = s_Item.original }
			s_Order[#s_Order + 1] = s_Guid

			-- Descend where both sides have a container, and into runtime-added members that have
			-- no original (paired with nil). A container with no original, or whose array lengths
			-- differ from the original's, is dirty by construction: _ValuesDiffer compares field
			-- values and sees neither.
			local s_Children, s_Structural = self:_PairedChildren(s_Item.clone, s_Item.original)
			s_Pairs[s_Guid].forceDirty = s_Structural or s_Item.original == nil

			for _, l_Child in ipairs(s_Children) do
				if self:_IsRuntimeDc(l_Child.clone) then
					local s_ChildGuid = nil
					pcall(function() s_ChildGuid = tostring(l_Child.clone.instanceGuid) end)

					if s_ChildGuid ~= nil then
						s_Parents[s_ChildGuid] = s_Parents[s_ChildGuid] or {}
						table.insert(s_Parents[s_ChildGuid], s_Guid)
					end

					s_Queue[#s_Queue + 1] = l_Child
				end
			end
		end
	end

	return s_Pairs, s_Order, s_Parents
end

--- Does the clone's reference point somewhere else than the original's: at nothing, or at another
--- container of the game? A container that the editor copied is the same reference with a new guid.
function PartitionSerializer:_IsRepointed(p_Clone, p_Original)
	if p_Clone == nil or p_Original == nil then
		return p_Clone ~= p_Original
	end

	local s_CloneGuid, s_OriginalGuid = nil, nil
	pcall(function() s_CloneGuid = p_Clone.instanceGuid end)
	pcall(function() s_OriginalGuid = p_Original.instanceGuid end)

	if s_CloneGuid == nil or s_OriginalGuid == nil or self:_IsRuntimeDc(p_Clone) then
		return false
	end

	return tostring(s_CloneGuid) ~= tostring(s_OriginalGuid)
end

--- Child DataContainers of both sides, paired by field name and array index.
---@return table[] { {clone=, original=}, ... }
---@return table children {clone, original|nil}[], boolean structuralChange (an array length or a reference differs)
function PartitionSerializer:_PairedChildren(p_Clone, p_Original)
	local s_Children = {}
	local s_StructuralChange = false

	local s_TypeInfo = nil
	pcall(function() s_TypeInfo = p_Clone.typeInfo end)

	if s_TypeInfo == nil or p_Original == nil or m_UnsafeType(s_TypeInfo.name) then
		return s_Children, s_StructuralChange
	end

	local s_CloneCast, s_OrigCast = p_Clone, p_Original
	pcall(function() s_CloneCast = _G[s_TypeInfo.name](p_Clone) end)
	pcall(function() s_OrigCast = _G[s_TypeInfo.name](p_Original) end)

	for _, l_Field in ipairs(getFields(s_TypeInfo)) do
		if l_Field.typeInfo == nil or l_Field.typeInfo.enum or isPrintable(l_Field.typeInfo.name) then
			goto continue
		end

		local s_Name = firstToLower(l_Field.name)
		local s_CloneVal, s_OrigVal
		m_Trace('pair', s_TypeInfo.name, s_Name)

		local s_Ok = pcall(function()
			s_CloneVal = s_CloneCast[s_Name]
			s_OrigVal = s_OrigCast[s_Name]
		end)

		if not s_Ok then
			goto continue
		end

		-- A reference that was cleared or points at another container of the game. _ValuesDiffer leaves
		-- references out, so without this the built level kept the old one.
		if not l_Field.typeInfo.array and self:_IsRepointed(s_CloneVal, s_OrigVal) then
			s_StructuralChange = true
		end

		if s_CloneVal == nil or s_OrigVal == nil then
			goto continue
		end

		if l_Field.typeInfo.array then
			local s_LenC, s_LenO = 0, 0
			pcall(function() s_LenC = #s_CloneVal end)
			pcall(function() s_LenO = #s_OrigVal end)

			-- Pair by index up to the shorter length. A clone array LONGER than the original holds
			-- runtime-added members (the "add component" op): those have no original, are paired
			-- with nil and emitted as new containers. Any length difference (add or remove) makes
			-- the OWNER structurally different, which `_ValuesDiffer` cannot see on its own, so it
			-- is flagged here and `_ComputeDirty` seeds it. Before this, an array of a different
			-- length paired nothing, and a runtime-added component silently never reached the
			-- overlay -- the bake would have dropped it.
			local s_Min = math.min(s_LenC, s_LenO)

			if s_LenC ~= s_LenO then
				s_StructuralChange = true
			end

			for i = 1, s_LenC do
				local s_C, s_O
				pcall(function() s_C = s_CloneVal[i] end)

				if i <= s_Min then
					pcall(function() s_O = s_OrigVal[i] end)
				end

				local s_CloneIsDc = false
				pcall(function() s_CloneIsDc = s_C ~= nil and s_C.instanceGuid ~= nil end)

				local s_OrigIsDc = false
				pcall(function() s_OrigIsDc = s_O ~= nil and s_O.instanceGuid ~= nil end)

				if s_CloneIsDc and s_OrigIsDc then
					if self:_IsRepointed(s_C, s_O) then
						s_StructuralChange = true
					end

					s_Children[#s_Children + 1] = { clone = s_C, original = s_O }
				elseif s_CloneIsDc and i > s_Min then
					s_Children[#s_Children + 1] = { clone = s_C, original = nil }
				end
			end
		else
			local s_BothDc = false
			pcall(function()
				s_BothDc = s_CloneVal.instanceGuid ~= nil and s_OrigVal.instanceGuid ~= nil
			end)

			if s_BothDc then
				s_Children[#s_Children + 1] = { clone = s_CloneVal, original = s_OrigVal }
			end
		end

		::continue::
	end

	return s_Children, s_StructuralChange
end

--- Mark containers whose own values differ from their original, then propagate to ancestors.
---@return table dirty guidLower -> true
function PartitionSerializer:_ComputeDirty(p_Pairs, p_Order, p_Parents)
	local s_Dirty = {}

	for _, l_Guid in ipairs(p_Order) do
		local s_Entry = p_Pairs[l_Guid]

		if s_Entry.forceDirty or s_Entry.original == nil or self:_ValuesDiffer(s_Entry.clone, s_Entry.original) then
			s_Dirty[l_Guid] = true
		end
	end

	-- The root is always emitted: the ReferenceObjectData has to point at a blueprint that is ours.
	if p_Order[1] ~= nil then
		s_Dirty[p_Order[1]] = true
	end

	-- A parent that references a modified child must itself be a copy, or nothing would point at
	-- the new child. Repeat until stable — the graph is small and shallow.
	local s_Changed = true

	while s_Changed do
		s_Changed = false

		for _, l_Guid in ipairs(p_Order) do
			if s_Dirty[l_Guid] then
				for _, l_Parent in ipairs(p_Parents[l_Guid] or {}) do
					if not s_Dirty[l_Parent] then
						s_Dirty[l_Parent] = true
						s_Changed = true
					end
				end
			end
		end
	end

	return s_Dirty
end

--- Compares two encoded fields (_EncodeField). A reference to a container the editor made is a structural
--- edge handled by the pairing, and its guid always differs on a clone, so it counts as the same.
function PartitionSerializer:_SameField(p_Clone, p_Original)
	if type(p_Clone) ~= 'table' or type(p_Original) ~= 'table' then
		return p_Clone == p_Original or (p_Clone ~= p_Clone and p_Original ~= p_Original) -- NaN
	end

	local s_Guid = p_Clone["$instanceGuid"]

	if s_Guid ~= nil then
		return s_Guid == p_Original["$instanceGuid"] or self:_IsRuntimeGuid(tostring(s_Guid):upper())
	end

	for l_Key, l_Value in pairs(p_Clone) do
		if not self:_SameField(l_Value, p_Original[l_Key]) then
			return false
		end
	end

	for l_Key, _ in pairs(p_Original) do
		if p_Clone[l_Key] == nil then
			return false
		end
	end

	return true
end

--- True when two paired containers differ in any field: a value, a struct or an array, or a reference
--- that names something else than the original does.
function PartitionSerializer:_ValuesDiffer(p_Clone, p_Original)
	local s_TypeInfo = nil
	pcall(function() s_TypeInfo = p_Clone.typeInfo end)

	if s_TypeInfo == nil then
		return true
	end

	local s_OrigType = nil
	pcall(function() s_OrigType = p_Original.typeInfo end)

	if s_OrigType == nil or s_OrigType.name ~= s_TypeInfo.name then
		return true
	end

	if m_UnsafeType(s_TypeInfo.name) then
		return false
	end

	local s_CloneCast, s_OrigCast = p_Clone, p_Original
	pcall(function() s_CloneCast = _G[s_TypeInfo.name](p_Clone) end)
	pcall(function() s_OrigCast = _G[s_TypeInfo.name](p_Original) end)

	for _, l_Field in ipairs(getFields(s_TypeInfo)) do
		if l_Field.typeInfo == nil or l_Field.name == "MaterialPairs" then
			goto continue
		end

		-- The fields the serializer leaves unread cannot be compared (a transform edit on a component is
		-- not seen as a difference then).
		if m_IsUnreadableType(l_Field.typeInfo.name) or (l_Field.typeInfo.array and
			l_Field.typeInfo.elementType ~= nil and m_IsUnreadableType(l_Field.typeInfo.elementType.name)) then
			goto continue
		end

		local s_Name = firstToLower(l_Field.name)
		local s_A, s_B
		m_Trace('diff', s_TypeInfo.name, s_Name)

		pcall(function() s_A = self:_EncodeField(l_Field.typeInfo, s_CloneCast[s_Name], 0) end)
		pcall(function() s_B = self:_EncodeField(l_Field.typeInfo, s_OrigCast[s_Name], 0) end)

		if not self:_SameField(s_A, s_B) then
			return true
		end

		::continue::
	end

	return false
end

--============================ Instance / field walking ============================--

---@param p_Instance Instance|DataContainer
---@return table|nil
function PartitionSerializer:_SerializeInstance(p_Instance)
	if p_Instance == nil or p_Instance.typeInfo == nil then
		return nil
	end

	local s_TypeInfo = p_Instance.typeInfo
	local s_Casted = _G[s_TypeInfo.name](p_Instance)

	local s_BaseClass = "DataContainer"
	if s_TypeInfo.super ~= nil and s_TypeInfo.super.name ~= nil then
		s_BaseClass = s_TypeInfo.super.name
	end

	local s_Fields = self:_SerializeFields(s_Casted, s_TypeInfo, 0)

	-- Ordering is best-effort: if the type chain misbehaves the inspector falls back to its old
	-- flat list, which is worse to read but still complete. Losing the whole instance over a
	-- cosmetic detail would not be a trade worth making.
	local s_OrderOk, s_Order, s_Groups = pcall(function()
		return self:_FieldOrder(s_TypeInfo, s_Fields)
	end)

	-- Say so when it fails. Degrading to the flat list is the right behaviour, but doing it
	-- SILENTLY meant the inspector simply looked unordered with no indication why -- reported as
	-- "the ordering is still not right" when in fact no ordering was being sent at all. Reported
	-- once per type so a bad chain does not flood a partition stream.
	if not s_OrderOk then
		self.m_OrderFailures = self.m_OrderFailures or {}

		if not self.m_OrderFailures[s_TypeInfo.name] then
			self.m_OrderFailures[s_TypeInfo.name] = true
			m_Logger:Error("FIELD-ORDER failed for '" .. tostring(s_TypeInfo.name) ..
				"': " .. tostring(s_Order) .. " -- inspector falls back to a flat list")
		end
	end

	return {
		["$guid"] = tostring(p_Instance.instanceGuid),
		["$type"] = s_TypeInfo.name,
		["$baseClass"] = s_BaseClass,
		["$fields"] = s_Fields,
		["$fieldOrder"] = s_OrderOk and s_Order or nil,
		["$fieldGroups"] = s_OrderOk and s_Groups or nil,
	}
end

--- Declaration order for an instance's fields, grouped by the type that declares them.
---
--- The inspector shows fields in inheritance order (base-most type first) under a header per
--- declaring type. It can derive NEITHER from `$fields`: that is a JSON object built from a Lua
--- hash table, so its key order is whatever `pairs` happened to produce -- which is exactly why the
--- inspector's field list read as arbitrary.
---
--- Encoded as a flat name list plus per-type COUNTS, rather than nesting the names inside the
--- groups, because a partition is streamed to the client in 8KB chunks a few per tick (see
--- _QueueChunked) and a third copy of every field name is bandwidth for nothing. sum(counts) ==
--- #order, and the WebUI slices one from the other.
---
--- Only names actually present in p_Fields are listed, so a field the serializer skipped
--- (MaterialPairs, a nil typeInfo, an entire "sound"/"voice" type) can never show up as a header
--- with nothing underneath it.
---@param p_TypeInfo TypeInfo
---@param p_Fields table the emitted { FieldName -> field } map
---@return table order, table groups
function PartitionSerializer:_FieldOrder(p_TypeInfo, p_Fields)
	local s_Chain = getFieldGroups(p_TypeInfo)

	-- A derived type may redeclare an inherited field name. Only ONE entry survives in $fields (the
	-- map is keyed by name), so listing the name once per declaration would render the row twice.
	-- Keep the LAST declaration, since that is the one whose read produced the emitted value.
	local s_LastGroup = {}

	for l_G, l_Group in ipairs(s_Chain) do
		for _, l_Field in ipairs(l_Group.fields) do
			if l_Field.name ~= nil then
				s_LastGroup[l_Field.name] = l_G
			end
		end
	end

	local s_Order = {}
	local s_Groups = {}

	for l_G, l_Group in ipairs(s_Chain) do
		local s_Count = 0

		for _, l_Field in ipairs(l_Group.fields) do
			local s_Name = l_Field.name

			if s_Name ~= nil and p_Fields[s_Name] ~= nil and s_LastGroup[s_Name] == l_G then
				s_Order[#s_Order + 1] = s_Name
				s_Count = s_Count + 1
			end
		end

		if s_Count > 0 then
			s_Groups[#s_Groups + 1] = { ["$type"] = l_Group.name, ["$count"] = s_Count }
		end
	end

	return s_Order, s_Groups
end

--- Build the { FieldName = <field> } map for an instance or struct.
---@param p_Casted table casted instance/struct
---@param p_TypeInfo TypeInfo
---@param p_Depth number
---@return table
function PartitionSerializer:_SerializeFields(p_Casted, p_TypeInfo, p_Depth)
	local s_Fields = {}

	if p_Depth > MAX_DEPTH or p_TypeInfo == nil then
		return s_Fields
	end

	-- Skip container types known to crash on field reads (mirrors DataContainerExt guards).
	if m_UnsafeType(p_TypeInfo.name) then
		return s_Fields
	end

	for _, l_Field in ipairs(getFields(p_TypeInfo)) do
		if l_Field.typeInfo == nil or l_Field.name == "MaterialPairs" then
			goto continue
		end

		local s_MemberName = firstToLower(l_Field.name)
		m_Trace('field', p_TypeInfo.name, s_MemberName)

		-- Left unread when ME_CONFIG.SERIALIZE_TRANSFORMS is false (or listed in DEV_SER_SKIP_TYPES).
		-- WITHDRAWN 2026-12-11: this was added on the claim that reading a LinearTransform here
		-- corrupts the heap. The deaths behind that claim were 1-3 samples; a controlled repro
		-- (vu-devenv repros/lt-heap) and 30/30 x2 runs of this loop with the read on did not die.
		if m_IsUnreadableType(l_Field.typeInfo.name) or
			(l_Field.typeInfo.array and l_Field.typeInfo.elementType ~= nil and
			m_IsUnreadableType(l_Field.typeInfo.elementType.name)) then
			s_Fields[l_Field.name] = { ["$type"] = l_Field.typeInfo.name, ["$ref"] = true, ["$unread"] = true }
			goto continue
		end


		local s_Ok, s_Value = pcall(function() return p_Casted[s_MemberName] end)
		if not s_Ok then
			s_Value = nil
		end

		local s_FieldOk, s_FieldTable = pcall(function()
			return self:_EncodeField(l_Field.typeInfo, s_Value, p_Depth)
		end)

		if s_FieldOk and s_FieldTable ~= nil then
			s_Fields[l_Field.name] = s_FieldTable
		else
			-- Emit a null reference placeholder so the field still appears in the inspector.
			s_Fields[l_Field.name] = { ["$type"] = l_Field.typeInfo.name, ["$ref"] = true }
		end

		::continue::
	end

	return s_Fields
end

--- Encode one field into its WebUI field table given the field's declared TypeInfo and raw value.
---@param p_TypeInfo TypeInfo declared field type
---@param p_Value any raw value read from the instance
---@param p_Depth number
---@return table
function PartitionSerializer:_EncodeField(p_TypeInfo, p_Value, p_Depth)
	-- Array ------------------------------------------------------------------
	if p_TypeInfo.array then
		return self:_EncodeArray(p_TypeInfo, p_Value, p_Depth)
	end

	-- Enum -------------------------------------------------------------------
	if p_TypeInfo.enum then
		local s_Field = { ["$type"] = p_TypeInfo.name, ["$enum"] = true }
		local s_Num = self:_ToNumber(p_Value)
		s_Field["$value"] = s_Num
		local s_EnumName = self:_ReverseEnum(p_TypeInfo.name, s_Num)
		if s_EnumName ~= nil then
			s_Field["$enumValue"] = s_EnumName
		end
		return s_Field
	end

	-- Primitive / known value struct (Vec2/3/4, LinearTransform, Guid, ...) ---
	if isPrintable(p_TypeInfo.name) then
		return {
			["$type"] = p_TypeInfo.name,
			["$value"] = self:_EncodePrimitive(p_TypeInfo.name, p_Value),
		}
	end

	-- nil object -> null reference ------------------------------------------
	if p_Value == nil then
		-- $value omitted == JSON null on the WebUI side (parseValue: !$value -> null).
		return { ["$type"] = p_TypeInfo.name, ["$ref"] = true }
	end

	-- DataContainer reference (has an instanceGuid) -> pointer, never inlined -
	local s_IsRef = false
	pcall(function() s_IsRef = (p_Value.instanceGuid ~= nil) end)

	if s_IsRef then
		return {
			["$type"] = p_TypeInfo.name,
			["$ref"] = true,
			["$value"] = self:_RefTarget(p_Value),
		}
	end

	-- Inline struct ----------------------------------------------------------
	local s_StructTypeInfo = p_TypeInfo
	pcall(function() s_StructTypeInfo = p_Value.typeInfo or p_TypeInfo end)

	local s_Casted = p_Value
	pcall(function() s_Casted = _G[s_StructTypeInfo.name](p_Value) end)

	return {
		["$type"] = p_TypeInfo.name,
		["$value"] = self:_SerializeFields(s_Casted, s_StructTypeInfo, p_Depth + 1),
	}
end

---@param p_TypeInfo TypeInfo array field type (has .elementType)
function PartitionSerializer:_EncodeArray(p_TypeInfo, p_Value, p_Depth)
	local s_ElementType = p_TypeInfo.elementType
	local s_Field = {
		["$type"] = s_ElementType ~= nil and s_ElementType.name or "DataContainer",
		["$array"] = true,
	}

	local s_Values = {}
	local s_IsRef = false

	if p_Value ~= nil and s_ElementType ~= nil then
		local s_Len = 0
		pcall(function() s_Len = #p_Value end)

		for i = 1, s_Len do
			local s_Member = nil
			pcall(function() s_Member = p_Value[i] end)

			if s_Member == nil then
				goto continue
			end

			if isPrintable(s_ElementType.name) then
				s_Values[#s_Values + 1] = self:_EncodePrimitive(s_ElementType.name, s_Member)
			elseif s_ElementType.enum then
				s_Values[#s_Values + 1] = self:_ToNumber(s_Member)
			else
				local s_MemberIsRef = false
				pcall(function() s_MemberIsRef = (s_Member.instanceGuid ~= nil) end)

				if s_MemberIsRef then
					s_IsRef = true
					s_Values[#s_Values + 1] = self:_RefTarget(s_Member)
				else
					-- Inline struct element: emit its field-map (parseValue wraps it back into a Field).
					local s_MemberType = s_ElementType
					pcall(function() s_MemberType = s_Member.typeInfo or s_ElementType end)
					local s_Casted = s_Member
					pcall(function() s_Casted = _G[s_MemberType.name](s_Member) end)
					s_Values[#s_Values + 1] = self:_SerializeFields(s_Casted, s_MemberType, p_Depth + 1)
				end
			end

			::continue::
		end
	end

	if s_IsRef then
		s_Field["$ref"] = true
	end

	s_Field["$value"] = s_Values
	return s_Field
end

--============================ Value helpers ============================--

--- Return the WebUI "$value" payload for a primitive/known-struct type.
--- Scalars -> raw number/bool/string. Vec* / LinearTransform -> nested field structs.
function PartitionSerializer:_EncodePrimitive(p_TypeName, p_Value)
	if p_TypeName == "Boolean" then
		return p_Value == true
	end

	if p_TypeName == "CString" then
		if p_Value == nil then return "" end
		return tostring(p_Value)
	end

	if p_TypeName == "Guid" then
		if p_Value == nil then return nil end
		return tostring(p_Value)
	end

	if p_TypeName == "Vec2" then
		return {
			x = self:_Scalar(p_Value, "x"),
			y = self:_Scalar(p_Value, "y"),
		}
	end

	if p_TypeName == "Vec3" then
		return {
			x = self:_Scalar(p_Value, "x"),
			y = self:_Scalar(p_Value, "y"),
			z = self:_Scalar(p_Value, "z"),
		}
	end

	if p_TypeName == "Vec4" then
		return {
			x = self:_Scalar(p_Value, "x"),
			y = self:_Scalar(p_Value, "y"),
			z = self:_Scalar(p_Value, "z"),
			w = self:_Scalar(p_Value, "w"),
		}
	end

	if p_TypeName == "LinearTransform" then
		-- WebUI LinearTransform.fromJSON reads .right/.up/.forward/.trans, each a Vec3 field.
		-- VEXT exposes the columns as .left/.up/.forward/.trans (right == left column).
		return {
			right = self:_Vec3Field(p_Value, "left"),
			up = self:_Vec3Field(p_Value, "up"),
			forward = self:_Vec3Field(p_Value, "forward"),
			trans = self:_Vec3Field(p_Value, "trans"),
		}
	end

	-- Numeric primitives (Single / Float* / Int* / Uint* / SByte, etc.)
	return self:_ToNumber(p_Value)
end

--- { "$type": "Single", "$value": <number> } for one component of a vector.
function PartitionSerializer:_Scalar(p_Vec, p_Component)
	local s_Val = 0
	pcall(function() s_Val = p_Vec[p_Component] end)
	return { ["$type"] = "Single", ["$value"] = self:_ToNumber(s_Val) }
end

--- { "$type": "Vec3", "$value": { x,y,z } } for one column of a LinearTransform.
function PartitionSerializer:_Vec3Field(p_Transform, p_Column)
	local s_Vec = nil
	pcall(function() s_Vec = p_Transform[p_Column] end)
	return {
		["$type"] = "Vec3",
		["$value"] = {
			x = self:_Scalar(s_Vec, "x"),
			y = self:_Scalar(s_Vec, "y"),
			z = self:_Scalar(s_Vec, "z"),
		},
	}
end

function PartitionSerializer:_ToNumber(p_Value)
	if type(p_Value) == "number" then
		return p_Value
	end
	local s_Num = tonumber(p_Value)
	if s_Num ~= nil then
		return s_Num
	end
	s_Num = tonumber(tostring(p_Value))
	return s_Num or 0
end

--- Best-effort enum value -> member name via the global enum table (e.g. _G["Realm"]).
function PartitionSerializer:_ReverseEnum(p_EnumType, p_Value)
	local s_Table = _G[p_EnumType]
	if type(s_Table) ~= "table" then
		return nil
	end

	for k, v in pairs(s_Table) do
		if v == p_Value and type(k) == "string" then
			return k
		end
	end

	return nil
end

--============================ Partition lookup ============================--

function PartitionSerializer:_ResolvePartition(p_GuidOrName)
	if p_GuidOrName == nil then
		return nil
	end

	local s_Key = tostring(p_GuidOrName):lower()
	local s_Guid = nil

	-- The WebUI sends FBPartition.guid; anything else is a partition name, mapped to its guid through
	-- the names recorded at Partition:Loaded.
	if s_Key:match('^%x%x%x%x%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$') then
		s_Guid = s_Key
	else
		for l_Guid, l_Name in pairs(self.m_Partitions) do
			if l_Name == s_Key then
				s_Guid = l_Guid
				break
			end
		end
	end

	if s_Guid == nil then
		return nil
	end

	-- Ask the engine every time: a live lookup never hands back a freed partition, and it also finds
	-- partitions that stayed mounted across a reload (Partition:Loaded does not re-fire for those).
	-- Guid() is only ever called on a guid-shaped string: on a name it raises from inside the native
	-- binding, which is not safe to pcall.
	local s_Live = nil
	pcall(function() s_Live = ResourceManager:FindDatabasePartition(Guid(s_Guid:upper())) end)

	if s_Live == nil then
		-- Gone with the bundle that carried it: forget it rather than look again.
		self.m_Partitions[s_Guid] = nil
	end

	return s_Live
end

function PartitionSerializer:_PartitionName(p_Partition, p_Fallback)
	local s_Name = nil
	pcall(function() s_Name = p_Partition.name end)
	if s_Name ~= nil and s_Name ~= "" then
		return tostring(s_Name)
	end
	return tostring(p_Fallback)
end

--- Resolve a SINGLE referenced instance when its partition isn't in the Partition:Loaded cache
--- (lazy/streamed blueprint partitions). The reference carries the instance guid and the instance
--- is loaded in memory, so find it via ResourceManager (by partition+instance guid, else a global
--- search by instance guid) and serialize a one-instance partition keyed by that guid — enough for
--- the WebUI to resolve the reference (type + fields) instead of showing "not loaded".
---@param p_PartitionGuid string|nil
---@param p_InstanceGuid string
---@param p_Name string|nil
---@return table|nil
function PartitionSerializer:_SerializeInstanceFallback(p_PartitionGuid, p_InstanceGuid, p_Name)
	if p_InstanceGuid == nil then
		return nil
	end

	local s_Instance = nil

	-- SEPARATE pcalls: a throw in FindInstanceByGuid (e.g. the partition guid is bogus, which it is
	-- for a zero/imported reference) must not skip the global SearchForInstanceByGuid below.
	if p_PartitionGuid ~= nil and tostring(p_PartitionGuid) ~= tostring(p_InstanceGuid) then
		pcall(function()
			s_Instance = ResourceManager:FindInstanceByGuid(Guid(tostring(p_PartitionGuid)), Guid(tostring(p_InstanceGuid)))
		end)
	end
	if s_Instance == nil then
		pcall(function()
			s_Instance = ResourceManager:SearchForInstanceByGuid(Guid(tostring(p_InstanceGuid)))
		end)
	end

	if s_Instance == nil then
		m_Logger:Error("Instance fallback: couldn't resolve " .. tostring(p_PartitionGuid) .. "/" .. tostring(p_InstanceGuid))
		return nil
	end

	local s_Ok, s_InstTable = pcall(function() return self:_SerializeInstance(s_Instance) end)

	if not s_Ok or s_InstTable == nil then
		m_Logger:Error("Instance fallback: serialize failed for " .. tostring(p_InstanceGuid))
		return nil
	end

	return {
		["$guid"] = tostring(p_PartitionGuid or ""),
		["$name"] = p_Name or tostring(p_PartitionGuid or ""),
		["$primaryInstance"] = tostring(p_InstanceGuid),
		["$instances"] = { s_InstTable },
	}
end

--- An asset made in the editor is in no partition of the engine: its partition is what AssetFactory built.
---@param p_PartitionGuid string
---@param p_Name string|nil
---@return table|nil nil when the guid is not the partition of an asset
function PartitionSerializer:_SerializeAsset(p_PartitionGuid, p_Name)
	local s_Recipe = AssetFactory:RecipeOfPartition(p_PartitionGuid)
	local s_Blueprint = s_Recipe ~= nil and AssetFactory:Materialize(s_Recipe) or nil

	if s_Blueprint == nil then
		return nil
	end

	-- The blueprint and its members.
	local s_Containers = AssetFactory.m_Pinned[tostring(s_Recipe.guid):upper()]
	self.m_RefMap = {}

	for _, l_Container in ipairs(s_Containers) do
		local s_InstanceGuid = tostring(l_Container.instanceGuid)
		self.m_RefMap[s_InstanceGuid] = { instanceGuid = s_InstanceGuid, partitionGuid = tostring(p_PartitionGuid) }
	end

	local s_Result = {
		["$guid"] = tostring(p_PartitionGuid),
		["$name"] = p_Name or s_Recipe.name,
		["$primaryInstance"] = tostring(s_Blueprint.instanceGuid),
		["$instances"] = {},
	}

	for _, l_Container in ipairs(s_Containers) do
		local s_Ok, s_Table = pcall(function() return self:_SerializeInstance(l_Container) end)

		if s_Ok and s_Table ~= nil then
			table.insert(s_Result["$instances"], s_Table)
		end
	end

	self.m_RefMap = nil

	return s_Result
end

--============================ Transport (NetEvent, chunked) ============================--

--- Client requested a partition. Payload is a JSON string { requestId, guid, name }.
---
--- The handler only QUEUES the request; the serialization runs on the next Engine:Update
--- (_ServeRequest), one request a tick, outside the network callback.
---
--- History, corrected: this was introduced as THE fix for "duplicate an edited vehicle -> the server
--- runs out of memory" (it moved the request away from the duplicate's spawn and 4/4 runs survived).
--- The real cause was found later the same day: reading a LinearTransform field off a
--- DataContainer corrupts the native heap (see m_IsUnreadableType in _SerializeFields), and
--- the corruption surfaced at whatever touched the heap next. Moving the request changed only WHEN
--- that happened. The queue is kept because it is harmless and keeps engine reads out of a network
--- callback.
---@param p_Player Player
---@param p_RequestJson string
function PartitionSerializer:OnRequestPartitionData(p_Player, p_RequestJson)
	self.m_Requests[#self.m_Requests + 1] = { player = p_Player, json = p_RequestJson }
end

--- Serve one queued request (from OnEngineUpdate).
function PartitionSerializer:_ServeRequest(p_Player, p_RequestJson)
	local s_Ok, s_Request = pcall(function() return json.decode(p_RequestJson) end)

	if not s_Ok or type(s_Request) ~= "table" then
		m_Logger:Error("Bad partition request payload")
		return
	end

	local s_RequestId = s_Request.requestId
	local s_Key = s_Request.guid or s_Request.name

	m_Logger:Write("Partition requested: " .. tostring(s_Key) .. " (req " .. tostring(s_RequestId) .. ")")

	-- A request with an instance hint is the inspector resolving a reference whose partition may
	-- not be cached (or is keyed by the instance guid itself, ReferenceProperty.resolveGlobally): a
	-- miss is expected there and handled by the fallback below, which logs its own error if it
	-- fails too. Logging the miss as an error made every such lookup look like a failure.
	local s_Partition = self:_SerializeAsset(s_Key, s_Request.name) or
		self:SerializePartition(s_Key, s_Request.name, s_Request.instance ~= nil)

	-- Fallback for references whose PARTITION isn't in the Partition:Loaded cache (blueprint
	-- partitions that loaded lazily or before we subscribed — e.g. VehicleSpawnReferenceObjectData
	-- blueprints). The reference still carries the target instance guid, and the instance IS loaded
	-- in memory, so resolve just that instance via ResourceManager and serialize a one-instance
	-- partition. Without this the WebUI showed those references as "not loaded" forever.
	if s_Partition == nil and s_Request.instance ~= nil then
		s_Partition = self:_SerializeInstanceFallback(s_Request.guid, s_Request.instance, s_Request.name)
	end

	if s_Partition == nil then
		NetEvents:SendToLocal("MapEditorClient:PartitionDataError", p_Player, {
			requestId = s_RequestId,
			message = "Partition not loaded on server: " .. tostring(s_Key),
		})
		return
	end

	local s_EncOk, s_Json = pcall(function() return json.encode(s_Partition) end)

	if not s_EncOk or s_Json == nil then
		NetEvents:SendToLocal("MapEditorClient:PartitionDataError", p_Player, {
			requestId = s_RequestId,
			message = "Failed to encode partition: " .. tostring(s_Key),
		})
		return
	end

	self:_QueueChunked(p_Player, s_RequestId, s_Json)
end

--- Split the JSON string into chunk-messages, flushed a few per frame (see OnEngineUpdate).
function PartitionSerializer:_QueueChunked(p_Player, p_RequestId, p_Json)
	local s_Total = #p_Json
	local s_Count = math.max(1, math.ceil(s_Total / CHUNK_SIZE))

	local s_Msgs = {}
	s_Msgs[#s_Msgs + 1] = {
		e = "MapEditorClient:PartitionDataBegin",
		p = { requestId = p_RequestId, chunks = s_Count },
	}

	local s_Index = 0
	for i = 1, s_Total, CHUNK_SIZE do
		s_Index = s_Index + 1
		s_Msgs[#s_Msgs + 1] = {
			e = "MapEditorClient:PartitionDataChunk",
			p = { requestId = p_RequestId, index = s_Index, data = string.sub(p_Json, i, i + CHUNK_SIZE - 1) },
		}
	end

	s_Msgs[#s_Msgs + 1] = {
		e = "MapEditorClient:PartitionDataEnd",
		p = { requestId = p_RequestId },
	}

	-- Queue this response BEHIND any still in flight, never over the top of it.
	--
	-- This used to be a single slot ("one request at a time is fine for the inspector"), so a new
	-- request silently discarded whatever was mid-send. That is fine for one fetch at a time and
	-- wrong for real use: selecting an object fires a fetch per reference it renders, each one
	-- wiping the last, and the client then sat out its 15s timeout for every dropped response.
	-- Measured on a 40-object sweep: 8 partitions failed with "Partition request timed out", and
	-- they were invisible because FBPartition swallowed the rejection and presented an empty
	-- partition instead.
	self.m_SendQueue[#self.m_SendQueue + 1] = { player = p_Player, msgs = s_Msgs, idx = 1 }
end

function PartitionSerializer:OnEngineUpdate()
	-- One request a tick: a selection fires several (one per reference the inspector renders), and
	-- each can be a large partition. None while a level loads: the client's inspector keeps asking
	-- through a reload, and the partitions it names are not back yet (see OnLevelDestroy).
	local s_Request = nil

	if not self.m_LevelLoading then
		s_Request = table.remove(self.m_Requests, 1)
	end

	if s_Request ~= nil then
		local s_Ok, s_Err = pcall(function() self:_ServeRequest(s_Request.player, s_Request.json) end)

		if not s_Ok then
			m_Logger:Error("Partition request failed: " .. tostring(s_Err))
		end
	end

	local s_Sent = 0

	-- Drain the head of the queue; when a response is fully sent, move on to the next one in the
	-- same tick if there is budget left.
	while s_Sent < MSGS_PER_TICK do
		local s_Q = self.m_SendQueue[1]

		if s_Q == nil then
			return
		end

		while s_Q.idx <= #s_Q.msgs and s_Sent < MSGS_PER_TICK do
			local s_M = s_Q.msgs[s_Q.idx]
			NetEvents:SendToLocal(s_M.e, s_Q.player, s_M.p)
			s_Q.idx = s_Q.idx + 1
			s_Sent = s_Sent + 1
		end

		if s_Q.idx > #s_Q.msgs then
			table.remove(self.m_SendQueue, 1)
		end
	end
end

-- Every entry point that walks EBX by reflection runs with the Lua collector paused. A collection
-- landing inside such a walk kills the realm (0x8d39bd12-byte allocation, exit 8 / ASCII faults);
-- see WithLuaCollectorPaused in Util/DataContainerExt.lua. DeepCopy was the edit's walk; this is
-- the inspector's: an edited BMP2 selected right after the edit (soak_e2e v:bmp2:edit+sel+dup)
-- still died in cycle 1 with only DeepCopy guarded (2026-12-11).
for _, l_Name in ipairs({ 'SerializePartition', 'SerializeCloneSubtree', 'SerializeOverlayPartition',
		'_SerializeInstanceFallback', '_ServeRequest' }) do
	local s_Inner = PartitionSerializer[l_Name]

	PartitionSerializer[l_Name] = function(...)
		local s_Args = table.pack(...)

		return WithLuaCollectorPaused(function()
			return s_Inner(table.unpack(s_Args, 1, s_Args.n))
		end)
	end
end

PartitionSerializer = PartitionSerializer()

return PartitionSerializer
