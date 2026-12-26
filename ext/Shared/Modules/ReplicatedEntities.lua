---@class ReplicatedEntities
---An object's spatial entities sent from the server to the client so it can draw a selection outline.
---
---Only the server ever sees a networked vehicle's entities: the client's own entity bus for one
---comes back EMPTY (measured: server 3, client 0) and the replicated entities never reach its
---hooks either. A lone vehicle had zero entities on the client after 60s, so clicking it outlined
---nothing while mis-filed scenery outlined a neighbour.
ReplicatedEntities = class 'ReplicatedEntities'

-- Most entity boxes replicated for one object's outline.
local MAX_OUTLINE_ENTITIES = 32

-- How far from its object a spatial entity may sit and still be considered part of that object's
-- silhouette, in metres. Generous next to a vehicle (~10m) and nowhere near the stray
-- origin-parked entities this exists to reject (20m+ on the measured cases).
local MAX_OUTLINE_OFFSET = 25.0

---Vec3/LinearTransform do not survive a NetEvent, so flatten to plain numbers.
local function PlainVec3(p_Vec)
	if p_Vec == nil then
		return nil
	end

	return { x = p_Vec.x, y = p_Vec.y, z = p_Vec.z }
end

local function PlainTransform(p_Transform)
	if p_Transform == nil then
		return nil
	end

	return {
		left = PlainVec3(p_Transform.left),
		up = PlainVec3(p_Transform.up),
		forward = PlainVec3(p_Transform.forward),
		trans = PlainVec3(p_Transform.trans),
	}
end

function ReplicatedEntities:__init()
	self.m_ReplicaRetries = {}

	if SharedUtils:IsClientModule() then
		NetEvents:Subscribe('MapEditor:ReplicatedEntities', self, self.OnReplicatedEntities)
	else
		NetEvents:Subscribe('MapEditor:RequestBoxes', self, self.OnRequestBoxes)
	end
end

function ReplicatedEntities:ReplicateSpatialEntities(p_GameObject, p_Player)
	if p_GameObject == nil or p_GameObject.guid == nil then
		return
	end

	-- Origin gating belongs to the BROADCAST path only.
	--
	-- Unsolicited (p_Player == nil) this is called for every spawn, so it stays limited to objects
	-- the user actually placed: level-injected objects are Custom too and there are thousands of
	-- them, and broadcasting all of those during load is a lot of traffic for nothing.
	--
	-- A targeted reply (p_Player ~= nil) is different: the client asked for THIS object because it
	-- has nothing to draw it with. Vanilla objects are exactly the ones that need it -- the client's
	-- blueprint hook never fires, so it holds no entities of its own for them -- and refusing them
	-- here is why selecting a vanilla LAV outlined nothing while the server sat on its 14 entities.
	if p_Player == nil then
		if p_GameObject.origin ~= GameObjectOriginType.Custom and
			p_GameObject.origin ~= GameObjectOriginType.CustomChild then
			return
		end
	end

	-- A deleted object is not worth re-measuring, and its entities are exactly the ones most
	-- likely to be mid-teardown.
	if p_GameObject.isDeleted then
		return
	end

	local s_Entities = {}

	for _, l_GameEntity in pairs(p_GameObject.gameEntities or {}) do
		-- Bound the payload. An outline needs a handful of boxes, not every entity a big prefab
		-- carries, and each one measured here allocates (SpatialEntity, Clone, ToLocal) before
		-- being JSON-encoded.
		if #s_Entities >= MAX_OUTLINE_ENTITIES then
			break
		end

		if l_GameEntity ~= nil and l_GameEntity.isSpatial and l_GameEntity.aabb ~= nil then
			local s_Transform = l_GameEntity.transform
			local s_Aabb = l_GameEntity.aabb

			-- Only RE-MEASURE something the editor spawned.
			--
			-- The fresh read exists because a spawn-time box is captured in the create hook,
			-- before the engine has placed the entity: a vehicle spawned at x=60 sent a box that
			-- drew at x=30. That is a property of spawning, and it does not apply to a vanilla
			-- object, which the level placed before anyone asked about it -- its stored box is
			-- already correct.
			--
			-- And the read is not free: SpatialEntity() on a live vanilla BMP2, whose entities the
			-- server steps every physics tick, takes the server down when called from this
			-- NetEvent handler ("crashes when I select BMP2"). The pcall below does NOT cover
			-- that -- a native fault is not a Lua error, as deleting vehicle entities established
			-- earlier on this branch. So for anything we did not spawn, trust what was captured
			-- at create time and touch nothing live.
			-- And since 2026-12-10 not even for objects we spawned, unless ME_CONFIG.LIVE_BOX_MEASURE:
			-- this reads LinearTransform properties (transform, aabbTransform) off a live entity a
			-- few times a second while a vehicle is selected, and reading LinearTransforms from Lua
			-- is what corrupted the server's heap (PartitionSerializer: m_IsUnreadableType). With the
			-- serializer fixed, a soak that only spawned, edited, SELECTED and duplicated a BMP2 still
			-- died by cycle 6, while the same traffic without the selection lived 41 cycles.
			local s_MayMeasure = ME_CONFIG.LIVE_BOX_MEASURE == true and
				(p_GameObject.origin == GameObjectOriginType.Custom or
				p_GameObject.origin == GameObjectOriginType.CustomChild)

			local s_Alive = false

			-- Is the handle still usable? This runs a few times a second while a vehicle is
			-- selected, and a vehicle blowing up frees its entities underneath us. Reading a cheap
			-- property first turns a dead handle into a catchable Lua error here, instead of
			-- whatever SpatialEntity() would do to a freed one.
			if s_MayMeasure and l_GameEntity.entity ~= nil then
				s_Alive = pcall(function() return l_GameEntity.entity.typeInfo.name end)
			end

			if s_Alive then
				local s_Ok, s_Fresh = pcall(function()
					local s_Spatial = SpatialEntity(l_GameEntity.entity)

					return {
						transform = ToLocal(s_Spatial.transform, p_GameObject.transform),
						aabb = AABB {
							min = SanitizeVec3(s_Spatial.aabb.min:Clone()),
							max = SanitizeVec3(s_Spatial.aabb.max:Clone()),
							transform = ToLocal(s_Spatial.aabbTransform, p_GameObject.transform),
						},
					}
				end)

				if s_Ok and s_Fresh ~= nil then
					s_Transform, s_Aabb = s_Fresh.transform, s_Fresh.aabb
				end
			end

			-- Skip entities that are not anywhere near their object. A vehicle carries a
			-- ServerTargetEntity that sits at the WORLD ORIGIN: measured on vehicles at x=20 and
			-- x=40, its box came through at local -20 and -40, i.e. world 0 both times, while the
			-- ServerVehicleEntity's own box was exactly right. So the outline was correct AND there
			-- was a second stray box parked at 0,0,0 -- which is what a user sees as "the outline
			-- is on the wrong vehicle".
			--
			-- A silhouette box belongs to the thing it outlines; anything tens of metres away is
			-- not part of it, whatever it is called.
			local s_Offset = s_Aabb.transform ~= nil and s_Aabb.transform.trans or nil
			local s_TooFar = false

			if s_Offset ~= nil then
				local s_DistSq = s_Offset.x * s_Offset.x + s_Offset.y * s_Offset.y +
					s_Offset.z * s_Offset.z

				s_TooFar = s_DistSq > (MAX_OUTLINE_OFFSET * MAX_OUTLINE_OFFSET)
			end

			if s_TooFar then
				goto skip
			end

			-- Read only until it is known, for the reason above. It is 0 before the vehicle has one.
			if l_GameEntity.typeName == 'ServerVehicleEntity' and l_GameEntity.networkId == nil then
				pcall(function()
					local s_NetworkId = l_GameEntity.entity.bus.networkId
					l_GameEntity.networkId = s_NetworkId ~= 0 and s_NetworkId or nil
				end)
			end

			table.insert(s_Entities, {
				instanceId = l_GameEntity.instanceId,
				networkId = l_GameEntity.networkId,
				typeName = l_GameEntity.typeName,
				indexInBlueprint = l_GameEntity.indexInBlueprint,
				transform = PlainTransform(s_Transform),
				aabb = {
					min = PlainVec3(s_Aabb.min),
					max = PlainVec3(s_Aabb.max),
					transform = PlainTransform(s_Aabb.transform),
				},
			})

			::skip::
		end
	end

	if #s_Entities == 0 then
		return
	end

	local s_Payload = json.encode({
		guid = tostring(p_GameObject.guid),
		entities = s_Entities,
	})

	if p_Player ~= nil then
		NetEvents:SendTo('MapEditor:ReplicatedEntities', p_Player, s_Payload)
	else
		NetEvents:Broadcast('MapEditor:ReplicatedEntities', s_Payload)
	end
end

---Server: a client is asking for up-to-date boxes for the objects it has selected.
---
---Only the selected ones, and only while they are selected: a vehicle under physics needs its box
---re-sent to stay on it, but doing that for every spawned object all the time is a lot of traffic
---for boxes nobody is looking at.
function ReplicatedEntities:OnRequestBoxes(p_Player, p_Payload)
	local s_Ok, s_Guids = pcall(function() return json.decode(p_Payload) end)

	if not s_Ok or type(s_Guids) ~= 'table' then
		return
	end

	for _, l_Guid in ipairs(s_Guids) do
		local s_GameObject = GameObjectManager:GetGameObject(l_Guid)

		if s_GameObject ~= nil then
			self:ReplicateSpatialEntities(s_GameObject, p_Player)
		end
	end
end

---Client: adopt the spatial entities the server just sent, then refresh the WebUI.
function ReplicatedEntities:OnReplicatedEntities(p_Payload)
	local s_Ok, s_Data = pcall(function() return json.decode(p_Payload) end)

	if not s_Ok or type(s_Data) ~= 'table' or s_Data.guid == nil then
		return
	end

	local s_GameObject = GameObjectManager:GetGameObject(s_Data.guid)

	if s_GameObject == nil then
		-- The server finishes its spawn before the client registers its own GameObject, so this
		-- payload routinely arrives early. Dropping it lost the vehicle's only source of AABB data
		-- on this realm; retry briefly instead.
		local s_Attempt = (self.m_ReplicaRetries[tostring(s_Data.guid)] or 0) + 1

		self.m_ReplicaRetries[tostring(s_Data.guid)] = s_Attempt

		if s_Attempt <= 20 then
			Timer:Simple(0.5, function() self:OnReplicatedEntities(p_Payload) end)
		end

		return
	end

	self.m_ReplicaRetries[tostring(s_Data.guid)] = nil

	local s_Added = 0

	for _, l_Entity in pairs(s_Data.entities or {}) do
		local s_Existing = s_GameObject.gameEntities[l_Entity.instanceId]

		if s_Existing == nil then
			-- Never clobber an entity the client genuinely owns; this only fills a gap.
			s_GameObject.gameEntities[l_Entity.instanceId] = ReplicatedSpatialEntity {
				instanceId = l_Entity.instanceId,
				networkId = l_Entity.networkId,
				typeName = l_Entity.typeName,
				indexInBlueprint = l_Entity.indexInBlueprint,
				transform = l_Entity.transform,
				aabb = l_Entity.aabb,
			}
			s_Added = s_Added + 1
		elseif s_Existing.isReplicated then
			-- A refresh: the vehicle drives away under physics and the box has to follow it. Only
			-- ever update our OWN stub -- a real GameEntity is the client's and is left alone.
			s_Existing:Update(l_Entity.transform, l_Entity.aabb)
			s_Existing.networkId = l_Entity.networkId
		end
	end

	if s_Added > 0 then
		Events:DispatchLocal('GameObjectManager:GameObjectReady', s_GameObject)
	end
end

ReplicatedEntities = ReplicatedEntities()

return ReplicatedEntities
