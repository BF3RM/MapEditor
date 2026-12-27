-- The type of VU with this name. The class below hides it.
local EngineEntity = GameEntity

---@class GameEntity
GameEntity = class 'GameEntity'
GameEntity.Engine = EngineEntity

local m_Logger = Logger("GameEntity", false)

function GameEntity:__init(arg)
	---@type Entity
	self.entity = arg.entity
	self.indexInBlueprint = arg.indexInBlueprint
	self.instanceId = arg.instanceId
	self.typeName = arg.typeName
	self.isSpatial = arg.isSpatial or false
	self.transform = arg.transform -- local transform
	self.aabb = arg.aabb
	self.initiatorRef = arg.initiatorRef
	-- True only for entities the EDITOR created via CreateEntitiesFromBlueprint. Entities that
	-- came with the level must never be Destroy()ed — that crashes the game — so this flag is what
	-- makes it safe to actually free the ones we own (see GameObject:Destroy).
	self.isEditorSpawned = arg.isEditorSpawned or false

	self.entity:RegisterDestroyCallback(self, self.OnDestroyed)
end

function GameEntity:__gc()
	self.entity = nil
end

local function _HasPartBox(p_Entity)
	if not p_Entity:Is('GameEntity') then
		return false
	end

	for _, l_Component in pairs(EngineEntity(p_Entity).components) do
		if l_Component.localBoundingBox ~= nil then
			return true
		end
	end

	return false
end

---Gives the box of an entity the size that it has with p_Place. In the box of a scaled entity, that of the collision has no
---scale, that of the model has it only when p_BoxPlace does not, and those of the parts have the square of what is left of
---the scale without that of the left axis.
local function _CorrectScale(p_Entity, p_Min, p_Max, p_Place, p_BoxPlace)
	local s_Left, s_Up, s_Forward = p_Place.left.magnitude, p_Place.up.magnitude, p_Place.forward.magnitude

	if math.min(s_Left, s_Up, s_Forward) < 0.001 or
		math.max(math.abs(s_Left - 1), math.abs(s_Up - 1), math.abs(s_Forward - 1)) < 0.001 then
		return
	end

	local s_HasPartBox = _HasPartBox(p_Entity)

	local function Correct(p_Axis, p_Scale, p_BoxScale)
		local s_Missing = p_Scale / p_BoxScale
		local s_OnModel = SharedUtils:IsClientModule() and s_Missing or 1
		local s_OnParts = s_HasPartBox and (p_Scale / s_Left) ^ 2 or 1
		local s_Least, s_Most = math.min(1, s_OnModel, s_OnParts), math.max(1, s_OnModel, s_OnParts)

		p_Min[p_Axis] = p_Min[p_Axis] * s_Missing / (p_Min[p_Axis] < 0 and s_Most or s_Least)
		p_Max[p_Axis] = p_Max[p_Axis] * s_Missing / (p_Max[p_Axis] > 0 and s_Most or s_Least)
	end

	Correct('x', s_Left, p_BoxPlace.left.magnitude)
	Correct('y', s_Up, p_BoxPlace.up.magnitude)
	Correct('z', s_Forward, p_BoxPlace.forward.magnitude)
end

---Keeps the place and the box of a spatial entity, both local to its object.
---@param p_Entity SpatialEntity
---@param p_ParentTransform LinearTransform
function GameEntity:SetSpatial(p_Entity, p_ParentTransform)
	local s_Box = p_Entity.aabb
	local s_Min, s_Max = SanitizeVec3(s_Box.min:Clone()), SanitizeVec3(s_Box.max:Clone())
	local s_Place, s_BoxPlace = p_Entity.transform, p_Entity.aabbTransform

	_CorrectScale(p_Entity, s_Min, s_Max, s_Place, s_BoxPlace)

	self.isSpatial = true
	self.transform = ToLocal(s_Place, p_ParentTransform)
	self.aabb = AABB { min = s_Min, max = s_Max, transform = ToLocal(s_BoxPlace, p_ParentTransform) }
end

function GameEntity:OnDestroyed()
	self.entity = nil
	GameObjectManager:OnEntityDestroyed(self)
end

function GameEntity:GetGameEntityTransferData()
	local s_GameEntityTransferData = {
		indexInBlueprint = self.indexInBlueprint,
		instanceId = self.instanceId,
		typeName = self.typeName,
		isSpatial = self.isSpatial,
		transform = self.transform
	}

	if self.initiatorRef ~= nil then
		s_GameEntityTransferData.initiatorRef = self.initiatorRef:GetTable()
	end

	if self.aabb ~= nil then
		s_GameEntityTransferData.aabb = self.aabb:GetTable()
	end

	return s_GameEntityTransferData
end

-- `self.entity` staying non-nil does NOT mean the entity is still usable: the engine can destroy
-- the underlying EntityBusPeer while our Lua handle lives on, and firing an event at that handle
-- throws "tried accessing an invalid or destroyed EntityBusPeer". These run during every
-- refresh (Disable/Enable is the override re-read path) and during transforms, so one stale
-- handle in a group used to abort the whole operation mid-way -- leaving the object half
-- refreshed. The server log was carrying 24+ of these per session.
--
-- pcall so a dead handle skips that entity instead of killing the operation, and drop the handle
-- once it is known dead so we stop retrying it every refresh.
local function _fire(p_GameEntity, p_Events)
	if p_GameEntity.entity == nil then
		return
	end

	-- Some entity types die on these events. FireEvent("Disable") or ("Stop") on a
	-- CompareBoolEntity kills the dedicated server -- a STOCK gamemode one included, so this is
	-- not about who built the entity (measured 2026-12-09 with mapeditor.probe fire, twice for
	-- Disable, once for Stop; Destroy() on the same entity is fine; a BoolEntity survives all
	-- three; docs/VERIFICATION.md). Every Disable/Stop the editor fires at an entity it did not
	-- build comes through here (GameObject:Disable, MarkAsDeleted, the Disable/Enable refresh,
	-- Destroy's no-Destroy fallback), so the denylist is checked here, once. A denied type is
	-- skipped on Enable/Start as well: nothing was disabled, so there is nothing to re-enable, and
	-- those two events are unmeasured on it. Everything else is fired exactly as before.
	if p_GameEntity:IsEventDenied() then
		return
	end

	for _, l_Event in ipairs(p_Events) do
		if ME_CONFIG.DEV_EVENT_TRACE == true then
			-- One line per event BEFORE it is fired, so a native death names the entity type and
			-- event it followed (the line before the +seh exception in the server log).
			local s_TypeName = nil
			pcall(function() s_TypeName = p_GameEntity.entity.typeInfo.name end)
			print('[MapEditor] EVENT-TRACE ' .. tostring(s_TypeName or p_GameEntity.typeName) .. ' ' ..
				tostring(l_Event) .. ' id=' .. tostring(p_GameEntity.instanceId))
		end

		local s_Ok = pcall(function() p_GameEntity.entity:FireEvent(l_Event) end)

		if not s_Ok then
			-- Destroyed out from under us: forget it rather than throwing on every later refresh.
			p_GameEntity.entity = nil
			return
		end
	end
end

--- Is this an entity type that Disable/Stop must never be fired at (ME_CONFIG.EVENT_DENIED_ENTITY_TYPES)?
---
--- The type is read off the LIVE entity (entity.typeInfo.name), not off self.typeName: the wrapper's
--- name comes from the create hook and is the same thing for entities the hook saw, but a wrapper
--- built around a found entity (DevHarness) may not carry one. A dead handle throws on typeInfo;
--- that reads as "not denied" and _fire's own pcall then drops the handle as before.
function GameEntity:IsEventDenied()
	if self.entity == nil then
		return false
	end

	local s_TypeName = nil
	pcall(function() s_TypeName = self.entity.typeInfo.name end)

	if s_TypeName == nil then
		s_TypeName = self.typeName
	end

	s_TypeName = s_TypeName ~= nil and tostring(s_TypeName) or nil

	-- 1. Measured deaths, by type.
	local s_Denied = ME_CONFIG.EVENT_DENIED_ENTITY_TYPES

	if type(s_Denied) == 'table' and s_TypeName ~= nil and s_Denied[s_TypeName] == true then
		return true
	end

	-- 2. The rule for everything not measured: a SPATIAL entity (meshes, physics, lights, triggers --
	-- what hiding an object is about, and what the editor has disabled for years) is fired at as
	-- before; a LOGIC entity (not spatial) is fired at only when its type is on the measured-safe
	-- list. The denylist above was found to be open-ended: with CompareBoolEntity denied, disabling
	-- the Conquest gamemode object died on the next type (CompareFloatEntity, event trace), and a
	-- gamemode prefab holds a dozen logic types nobody has fired these events at. Measuring them
	-- one death per boot is possible (DEV_EVENT_TRACE) but never complete for every level and
	-- gamemode, so unmeasured logic types are skipped instead of guessed at.
	if ME_CONFIG.EVENT_SKIP_UNMEASURED_LOGIC == true then
		local s_Spatial = false
		pcall(function() s_Spatial = self.entity:Is('SpatialEntity') end)

		if s_Spatial then
			return false
		end

		local s_Safe = ME_CONFIG.EVENT_SAFE_LOGIC_ENTITY_TYPES

		return not (type(s_Safe) == 'table' and s_TypeName ~= nil and s_Safe[s_TypeName] == true)
	end

	return false
end

-- Disable unspawns a ServerVehicleEntity, which unregisters it from its spawner, and the spawner then auto-spawns a
-- replacement. So Disable cancels the spawner's auto-spawn, and Enable gives the vehicle back to the spawner, which
-- restores it. The vehicle then respawns after it is destroyed, as a stock one does.
function GameEntity:Disable()
	if self.typeName == 'ServerVehicleEntity' and self.spawner == nil and self.entity ~= nil then
		pcall(function() self.spawner = ControllableEntity(self.entity).owner end)

		if self.spawner ~= nil then
			self.spawner:FireEvent("CancelAutoSpawn")
		end
	end

	_fire(self, { "Disable", "Stop" })
end

function GameEntity:Enable()
	if self.spawner ~= nil then
		local s_Ok, s_Error = pcall(function() SpawnEntity(self.spawner):AddControllable(self.entity) end)

		if not s_Ok then
			m_Logger:Error("Could not give the vehicle back to its spawner: " .. tostring(s_Error))
		end

		self.spawner = nil
	end

	_fire(self, { "Enable", "Start" })
end

function GameEntity:Destroy()
	-- Its instanceId can already belong to an entity of another object.
	if self.entity == nil then
		return
	end

	-- Read self.entity only after establishing it exists: the log line below used to dereference
	-- it first, so a nil entity threw before the guard on the next line could do anything.
	if self.entity ~= nil then
		-- Reading typeInfo alone throws if the EntityBusPeer is already destroyed -- the same
		-- dead-handle case Enable/Disable guard against. Four of these fired during a single
		-- re-instantiate ("entity Destroy failed ... invalid or destroyed EntityBusPeer"), each
		-- aborting one entity's teardown partway.
		local s_TypeOk, s_TypeName = pcall(function() return self.entity.typeInfo.name end)

		if not s_TypeOk then
			self.entity = nil
			GameObjectManager.m_PendingEntities[self.instanceId] = nil
			GameObjectManager.m_ProcessedEntities[self.instanceId] = nil
			return
		end

		m_Logger:Write("Destroying entity: " .. tostring(s_TypeName))

		-- Not every entity type exposes Destroy. Calling it blind throws "attempt to call a nil
		-- value (method 'Destroy')", which GameObject:Destroy catches and downgrades to "disabling
		-- instead" — so the object survived, but the level-destroy path logged an error per entity
		-- on every project load. Disabling is the correct outcome for these; reach it deliberately
		-- instead of via an exception.
		if self.entity.Destroy ~= nil then
			self.entity:Destroy()
		elseif self.entity.FireEvent ~= nil and not self:IsEventDenied() then
			self.entity:FireEvent("Disable")
		end
	end

	GameObjectManager.m_PendingEntities[self.instanceId] = nil
	-- Also forget it as PROCESSED. That table is otherwise append-only, and the create hook skips
	-- any entity whose instanceId it has already seen — so once entities are genuinely destroyed
	-- (rather than just disabled) a recycled instanceId would make the hook silently drop the new
	-- entity, leaving an object that renders but can't be tracked or selected.
	GameObjectManager.m_ProcessedEntities[self.instanceId] = nil
end

function GameEntity:SetTransform(p_LinearTransform, p_UpdateCollision, p_Enabled)
	-- TODO: update self.transform
	local s_Entity = self.entity

	if s_Entity == nil then
		return true
	end

	if not self.isSpatial then
		return true
	end

	s_Entity = SpatialEntity(s_Entity)

	if s_Entity ~= nil then
		if s_Entity.typeInfo.name == "ServerVehicleEntity" then
			-- Take the vehicle out of the physics step before writing its transform.
			--
			-- A live vehicle is simulated every tick, so a bare write is overwritten again before
			-- anything renders -- which is why dragging a parked vanilla vehicle moved the gizmo
			-- and the outline while the vehicle itself stayed put. Disabling first is the same move
			-- the delete path relies on to exile a hull it is not allowed to free, and that one
			-- demonstrably moves a vehicle.
			--
			-- Only cycle it if it was actually enabled: the exile path calls in with p_Enabled
			-- false precisely because the entity is already disabled and must stay that way.
			if p_Enabled then
				self:Disable()
			end

			s_Entity.transform = LinearTransform(p_LinearTransform)

			if p_Enabled then
				self:Enable()
			end
		else
			s_Entity.transform = ToWorld(self.transform, LinearTransform(p_LinearTransform):Clone())
			-- Spatial entities only (guarded above), so a CompareBoolEntity never reaches this
			-- cycle; the denylist is still honoured so the rule has one exception list, not two.
			if p_UpdateCollision and p_Enabled and not self:IsEventDenied() then
				s_Entity:FireEvent("Disable")
				s_Entity:FireEvent("Stop")
				s_Entity:FireEvent("Enable")
				s_Entity:FireEvent("Start")

				--self:UpdateOffsets(p_Guid, s_Entity.instanceId, LinearTransform(p_LinearTransform))
			end
		end
	else
		m_Logger:Write("Entity is nil after casting it to SpatialEntity??")
	end

	return true
end

return GameEntity
