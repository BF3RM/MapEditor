---@class GameObject
GameObject = class 'GameObject'

local EbxEdits = require '__shared/EbxEdits'
local SingleLinks = require '__shared/Modules/SingleLinks'

local m_Logger = Logger("GameObject", false)

-- Rebuild an edited vehicle from the shared blueprint so the edit shows on it immediately, rather
-- than only on the next spawn. See the block in SetOverrides for why the alternatives do not work.
-- Unverified end to end -- leave false until the disabled-entity collision question is answered.

-- Where an unfreeable entity goes when its object is deleted. Far below any playable geometry, so
-- the collider we are not allowed to free cannot be collided with.
local EXILE_Y = -10000.0
local m_TraceableField_Suffix = "_original_value"

local m_TransformComponents = { "trans", "left", "up", "forward" }
local m_VectorAxes = { "x", "y", "z" }

-- VALUE-compares two LinearTransform-shaped values.
--
-- Why: LinearTransform is VEXT userdata, so `==` on it is an IDENTITY compare, and SetTransform
-- always hands SetField a FRESHLY constructed LinearTransform. That made the dirty check below
-- always true for transforms, so moving a vanilla object and then undoing the move still saved it
-- as user-modified (GH #376). Same story for localTransform.
--
-- Returns (isComparable, isEqual). isComparable is false for anything that isn't
-- LinearTransform-shaped, so SetField can keep its original identity compare for every other field
-- type. The probing runs inside a pcall because indexing an absent field on VEXT userdata throws
-- rather than returning nil.
local function m_TransformsEqual(p_A, p_B)
	local s_Ok, s_Comparable, s_Equal = pcall(function()
		for _, l_Component in ipairs(m_TransformComponents) do
			local s_VecA = p_A[l_Component]
			local s_VecB = p_B[l_Component]

			if s_VecA == nil or s_VecB == nil then
				return false, false -- not a LinearTransform: not comparable
			end

			for _, l_Axis in ipairs(m_VectorAxes) do
				local s_AxisA = s_VecA[l_Axis]
				local s_AxisB = s_VecB[l_Axis]

				if type(s_AxisA) ~= "number" or type(s_AxisB) ~= "number" then
					return false, false -- not a LinearTransform: not comparable
				end

				-- Within 1 mm: the transform the editor composes for a nested object (parent times local) and saves
				-- differs from the engine's by up to ~0.4 mm, which marked every reloaded nested object as moved.
				if math.abs(s_AxisA - s_AxisB) > 0.001 then
					return true, false
				end
			end
		end

		return true, true
	end)

	if not s_Ok then
		return false, false
	end

	return s_Comparable, s_Equal
end

function GameObject.IsSameTransform(p_A, p_B)
	local _, s_IsEqual = m_TransformsEqual(p_A, p_B)

	return s_IsEqual
end

function GameObject:__init(arg)
	---@type Guid
	self.guid = arg.guid
	self.creatorName = arg.creatorName -- never gets sent to js
	---@type CtrRef
	self.blueprintCtrRef = arg.blueprintCtrRef
	self.timeStamp = arg.timeStamp
	self.origin = arg.origin        -- never gets sent to js
	self.gameEntities = arg.gameEntities or {}
	self.children = arg.children or {} -- never gets sent to js
	---@type Realm|integer
	self.realm = arg.realm
	self.isUserModified = true
	self.userModifiedFields = {}
	---@type CtrRef
	self.originalRef = arg.originalRef -- never gets sent to js
	self.localTransform = arg.localTransform
	self.overrides = arg.overrides or {}
	self.internalBlueprint = nil
	self.name = arg.name
	---@type GameObjectParentData
	self.parentData = arg.parentData
	self.transform = arg.transform -- world transform
	self.variation = arg.variation
	self.isDeleted = arg.isDeleted --> only vanilla objects, dont appear in the browser anymore. entities get disabled, because we cannot destroy them
	self.isEnabled = arg.isEnabled
	-- Placed but deliberately NOT instantiated: some gameplay prefabs (capture points) fault
	-- natively inside CreateEntitiesFromBlueprint, so the editor represents them with a marker and
	-- persists the real blueprint reference for the level loader. See GH #394.
	self.isPlaceholder = arg.isPlaceholder or false
	-- The game made it, as a soldier with its weapons or a vehicle. It goes when the game destroys it.
	self.isMadeInPlay = arg.isMadeInPlay or false

	self:RegisterUserModifiableField("name", arg.name)
	self:RegisterUserModifiableField("parentData", arg.parentData)
	self:RegisterUserModifiableField("timeStamp", arg.timeStamp)
	self:RegisterUserModifiableField("transform", arg.transform)
	self:RegisterUserModifiableField("localTransform", arg.localTransform)
	self:RegisterUserModifiableField("variation", arg.variation)
	self:RegisterUserModifiableField("isDeleted", arg.isDeleted)
	self:RegisterUserModifiableField("isEnabled", arg.isEnabled)
	self:RegisterUserModifiableField("overrides", self.overrides)
end

function GameObject:RegisterUserModifiableField(p_FieldName, p_DefaultValue)
	self[p_FieldName] = p_DefaultValue
	self[p_FieldName .. m_TraceableField_Suffix] = p_DefaultValue
end

function GameObject:SetField(p_FieldName, p_NewValue, p_AutoModified)
	self[p_FieldName] = p_NewValue
	local originalValue = self[p_FieldName .. m_TraceableField_Suffix]
	local newValue = self[p_FieldName]

	if not p_AutoModified then
		-- A part that the author changes becomes an object of its own under the prefab, which a save keeps. The members of
		-- a copied group of a new map stay parts of it.
		if self.origin == GameObjectOriginType.CustomChild and self.originalRef.partitionGuid ~= nil and
			not GameObjectManager:IsOfNewMap(self.originalRef.partitionGuid) then
			self.origin = GameObjectOriginType.Custom
		end

		local s_Comparable, s_Equal = m_TransformsEqual(newValue, originalValue)

		if s_Comparable then
			-- Transforms: compare by VALUE (see m_TransformsEqual).
			self.userModifiedFields[p_FieldName] = not s_Equal
		else
			-- Everything else keeps the original comparison unchanged.
			self.userModifiedFields[p_FieldName] = newValue ~= originalValue
		end
	end
end

function GameObject:IsUserModified()
	if self.origin == GameObjectOriginType.Custom or self.origin == GameObjectOriginType.CustomChild then
		return true
	end

	for l_FieldName, l_IsUserModified in pairs(self.userModifiedFields) do
		if l_IsUserModified == true then
			m_Logger:Write("GameObject: " .. self.name .. " has modified field: " .. l_FieldName .. " - original value: " .. tostring(self[l_FieldName .. m_TraceableField_Suffix]) .. " | new value: " .. tostring(self[l_FieldName]))
			return true
		end
	end

	return false
end

function GameObject:EnableEntities(p_IsEnabled)
	if GameObjectManager:IsModeObject(self) then
		self:EnableSpawns(p_IsEnabled)
		return
	end

	for _, l_GameEntity in pairs(self.gameEntities or {}) do
		if p_IsEnabled then
			l_GameEntity:Enable()
		else
			l_GameEntity:Disable()
		end
	end
end

-- The game reads this field of a spawn each time a player spawns.
function GameObject:EnableSpawns(p_IsEnabled)
	local s_Blueprint = self.blueprintCtrRef:Get()

	if s_Blueprint == nil or not s_Blueprint:Is('PrefabBlueprint') then
		return
	end

	for _, l_Member in pairs(PrefabBlueprint(s_Blueprint).objects) do
		if l_Member ~= nil and l_Member:Is('AlternateSpawnEntityData') then
			local s_Spawn = AlternateSpawnEntityData(l_Member)
			s_Spawn:MakeWritable()
			s_Spawn.enabled = p_IsEnabled
		end
	end
end

function GameObject:Disable(p_AutoModified)
	if self.children ~= nil then
		for _, l_ChildGameObject in pairs(self.children) do
			l_ChildGameObject:Disable(true)
		end
	end

	self:EnableEntities(false)

	self:SetField("isEnabled", false, p_AutoModified)
end

function GameObject:Enable(p_AutoModified)
	if self.children ~= nil then
		for _, l_ChildGameObject in pairs(self.children) do
			l_ChildGameObject:Enable(true)
		end
	end

	self:EnableEntities(true)

	self:SetField("isEnabled", true, p_AutoModified)
end

function GameObject:MarkAsDeleted(p_AutoModified)
	if self.origin == GameObjectOriginType.Custom or self.origin == GameObjectOriginType.CustomChild then
		m_Logger:Error("Cant delete a non-vanilla object, use destroy instead")
		return
	end

	if self.children ~= nil then
		for _, l_ChildGameObject in pairs(self.children) do
			l_ChildGameObject:MarkAsDeleted(true)
		end
	end

	self:EnableEntities(false)

	self:SetField("isDeleted", true, p_AutoModified)
end

function GameObject:MarkAsUndeleted(p_AutoModified)
	if self.origin == GameObjectOriginType.Custom or self.origin == GameObjectOriginType.CustomChild then
		m_Logger:Error("Cant undelete a non-vanilla object, use spawn instead")
		return
	end

	if self.children ~= nil then
		for _, l_ChildGameObject in pairs(self.children) do
			l_ChildGameObject:MarkAsUndeleted(true)
		end
	end

	self:EnableEntities(true)

	self:SetField("isDeleted", false, p_AutoModified)
end

-- Free a vehicle's entities one frame later instead of leaking them?
--
-- Inline Destroy is a native crash; never destroying leaks an entity bus per deleted vehicle,
-- which is what ran the game out of memory. Deferring is the hypothesis that the fault is about
-- freeing an entity the CURRENT frame still holds. Measured by tools/e2e/delete_crash_e2e.py --
-- if that starts dying again, this is why.
-- MEASURED FALSE: deferring by a full second still killed the server on delete
-- (tools/e2e/delete_crash_e2e.py --arm clean). So the fault is not about freeing an entity the
-- current frame still holds -- a vehicle's entities cannot be freed from Lua at all. The leak has
-- to be bounded by REUSING them instead, which is what the recycle pool below does.
local DEFER_VEHICLE_DESTROY = false
local VEHICLE_DESTROY_DELAY = 1.0

-- Entities that must never be Destroy()ed, even though the editor created them.
--
-- Freeing a networked VEHICLE entity takes the SERVER down with a native access violation: no Lua
-- error, no stack, the log simply stops. Measured 2026-08-26 -- spawn a BMP2, press delete, server
-- gone ~2s later, with no edit anywhere in the run (tools/e2e/delete_crash_e2e.py --arm clean).
--
-- The pcall around Destroy() below cannot help here and never could: it catches Lua errors, and
-- this fault is native, so it walks straight through it.
--
-- Disable is exactly what the vanilla path already does for entities we are not allowed to free,
-- so vehicles just join that side of the same fork. It leaks the entity bus, which is the price of
-- not crashing; the object still disappears, which is what delete has to mean to the user.
--- Was this entity built from a container the editor constructed at runtime (an added component)?
--- See EBXManager:IsRuntimeGuid and the runtime branch in Destroy for why such entities get their
--- own teardown (their parent entity frees them).
local function IsRuntimeEntity(p_GameEntity)
	local s_DataGuid = nil

	pcall(function()
		if p_GameEntity.initiatorRef ~= nil then
			s_DataGuid = p_GameEntity.initiatorRef.instanceGuid
		elseif p_GameEntity.entity ~= nil and p_GameEntity.entity.data ~= nil then
			s_DataGuid = p_GameEntity.entity.data.instanceGuid
		end
	end)

	return s_DataGuid ~= nil and EBXManager ~= nil and EBXManager:IsRuntimeGuid(s_DataGuid)
end

local function DataGuidOf(p_GameEntity)
	local s_DataGuid = nil

	pcall(function()
		if p_GameEntity.entity ~= nil and p_GameEntity.entity.data ~= nil then
			s_DataGuid = tostring(p_GameEntity.entity.data.instanceGuid):upper()
		end
	end)

	return s_DataGuid
end

--- The data guids that entities of THIS object list as their own `components`.
---
--- An entity built from one of those is owned by the entity whose data lists it, and that owner's
--- teardown frees it. Destroying it here as well is a double free: measured 2026-12-16 on a stock
--- OilBarrel (ServerBangerEntity carrying [PartComponentData, RandomDelayEntityData]), delete killed
--- the server 4 of 4 boots (execute fault eip=0) while leaving either the banger or the RandomDelay
--- alone survived 3 of 3. It is the same rule the runtime-added component branch below measured on
--- 2026-12-09; this generalises it from "components the editor added" to "components, full stop".
local function CollectComponents(p_Components, p_Owned, p_Depth)
	if p_Components == nil or p_Depth > 8 then
		return
	end

	for i = 1, #p_Components do
		local s_Component = p_Components[i]

		if s_Component ~= nil then
			p_Owned[tostring(s_Component.instanceGuid):upper()] = true

			-- A component's own components (a part's children) belong to the same owner.
			if s_Component:Is('ComponentData') then
				CollectComponents(ComponentData(s_Component).components, p_Owned, p_Depth + 1)
			end
		end
	end
end

local function OwnedComponentGuids(p_GameEntities)
	local s_Owned = {}

	for _, l_GE in pairs(p_GameEntities or {}) do
		local s_Data = nil
		pcall(function() s_Data = l_GE.entity ~= nil and l_GE.entity.data or nil end)

		-- `components` is declared on GameEntityData (BangerEntityData, StaticModelEntityData, ...)
		-- and on ComponentData.
		if s_Data ~= nil then
			if s_Data:Is('GameEntityData') then
				CollectComponents(GameEntityData(s_Data).components, s_Owned, 0)
			elseif s_Data:Is('ComponentData') then
				CollectComponents(ComponentData(s_Data).components, s_Owned, 0)
			end
		end
	end

	return s_Owned
end

--- Whether the entity of a parent made this object from its `components`, as a vehicle makes its logic. The engine keeps
--- a list of such entities, and the parent's entity uses and frees them. Destroying them here killed the server when the
--- level ended after the delete of a vehicle.
local function IsMadeByParentEntity(p_GameObject)
	local s_Parent = GameObjectManager:GetGameObject(p_GameObject.parentData.guid)

	return s_Parent ~= nil and (IsMadeByParentEntity(s_Parent) or
		OwnedComponentGuids(s_Parent.gameEntities)[tostring(p_GameObject.originalRef.instanceGuid):upper()] == true)
end

local function MustNotDestroy(p_GameEntity)
	if IsRuntimeEntity(p_GameEntity) then
		return true
	end

	local s_TypeName = p_GameEntity.typeName

	if type(s_TypeName) ~= 'string' then
		return false
	end

	-- Server/Client/plain variants all exist depending on realm.
	return s_TypeName:find('Vehicle') ~= nil
end

function GameObject:Destroy() -- this will effectively destroy all entities and childentities. the gameobject becomes useless and needs to be dereferenced
	if self.origin == GameObjectOriginType.Vanilla or self.origin == GameObjectOriginType.NoHavok then
		m_Logger:Error("Cant destroy vanilla object, use disable instead")
		return
	end

	if IsMadeByParentEntity(self) then
		self:Disable(true)
		return
	end

	if self.children ~= nil then
		for _, l_ChildGameObject in pairs(self.children) do
			l_ChildGameObject:Destroy()
		end
	end

	-- Free the entities we created; only DISABLE anything else.
	--
	-- Destroying an entity that came with the level CRASHES the game, which is why this used to
	-- disable everything unconditionally. But disabling alone leaks a whole entity bus per call,
	-- and per-instance EBX editing now re-instantiates on every (debounced) edit, so that leak
	-- fires constantly. isEditorSpawned is set only for entities built by our own
	-- CreateEntitiesFromBlueprint calls (see the create hook), so it's the safe discriminator.
	--
	-- This distinction matters more than it looks: a VANILLA object is re-registered as Custom
	-- after its first EBX edit, so from the second edit on we're destroying an object whose
	-- original entities came from level data. Those stay untagged and keep being disabled; only
	-- the ones our respawn created get destroyed.
	if self.gameEntities ~= nil then
		local s_OwnedComponents = OwnedComponentGuids(self.gameEntities)

		for _, l_GameEntity in pairs(self.gameEntities) do
			if l_GameEntity ~= nil then
				if ME_CONFIG.DEV_DESTROY_TRACE == true then
					print('[MapEditor] DESTROY-TRACE obj=' .. tostring(self.guid):sub(-6) .. ' entity=' ..
						tostring(l_GameEntity.typeName) .. ' editorSpawned=' .. tostring(l_GameEntity.isEditorSpawned) ..
						' runtimeData=' .. tostring(IsRuntimeEntity(l_GameEntity)) .. ' mode=' ..
						tostring(ME_CONFIG.COMPONENT_ADD_TEARDOWN))
				end

				local s_Skip = type(ME_CONFIG.DEV_DESTROY_SKIP) == 'string' and
					(',' .. ME_CONFIG.DEV_DESTROY_SKIP .. ','):find(',' .. tostring(l_GameEntity.typeName) .. ',', 1, true) ~= nil

				if s_Skip then
					-- Dev bisect only (DEV_DESTROY_SKIP): leave this type to whatever else frees it.
					print('[MapEditor] DESTROY-TRACE skip ' .. tostring(l_GameEntity.typeName))
				elseif l_GameEntity.isEditorSpawned and ME_CONFIG.DESTROY_OWNED_COMPONENTS ~= true and
					s_OwnedComponents[DataGuidOf(l_GameEntity) or ''] then
					-- A component of another entity of this object: its owner frees it (OwnedComponentGuids).
				elseif l_GameEntity.isEditorSpawned and IsRuntimeEntity(l_GameEntity) then
					-- Built from a container the editor constructed at runtime (an added component,
					-- living in the root entity data's `components`). The ROOT entity's teardown
					-- frees it: measured 2026-12-09 on the dedicated server, the engine's live list
					-- drops it after the root is destroyed with nothing done to it here, while
					-- destroying it here as well (either order) or firing Disable/Stop at it killed
					-- the server every time (docs/VERIFICATION.md). So the default is to leave it to
					-- its parent; the knob exists so the other two modes can be re-measured.
					local s_Mode = ME_CONFIG.COMPONENT_ADD_TEARDOWN

					if s_Mode == 'destroy' then
						local s_Ok, s_Err = pcall(function() l_GameEntity:Destroy() end)

						if not s_Ok then
							print("[MapEditor] runtime entity Destroy failed (" .. tostring(s_Err) .. "); disabling instead")
							pcall(function() l_GameEntity:Disable() end)
						end
					elseif s_Mode ~= 'leave' then
						pcall(function() l_GameEntity:Disable() end)
					end
				elseif l_GameEntity.isEditorSpawned and MustNotDestroy(l_GameEntity) and DEFER_VEHICLE_DESTROY then
					-- Disable now, free on a LATER frame.
					--
					-- Freeing a vehicle entity inline is the native access violation that took the
					-- server down (see MustNotDestroy). Never freeing it is the other half of that
					-- trade, and it is what exhausted the game's memory when spawning freely --
					-- every deleted vehicle left its entity bus behind. This tries the middle
					-- ground: the entity is disabled immediately, and the free is attempted once
					-- the frame that was using it is over.
					local s_Entity = l_GameEntity

					pcall(function() s_Entity:Disable() end)

					Timer:Simple(VEHICLE_DESTROY_DELAY, function()
						pcall(function() s_Entity:Destroy() end)
					end)
				elseif l_GameEntity.isEditorSpawned and not MustNotDestroy(l_GameEntity) then
					local s_Ok, s_Err = pcall(function() l_GameEntity:Destroy() end)

					if not s_Ok then
						-- Never let a failed destroy take the object down; fall back to the old behaviour.
						print("[MapEditor] entity Destroy failed (" .. tostring(s_Err) .. "); disabling instead")
						pcall(function() l_GameEntity:Disable() end)
					end
				elseif l_GameEntity.isEditorSpawned then
					-- Ours, but unfreeable (a vehicle): disable it, then move it out of the world.
					--
					-- Disabled is INVISIBLE, not intangible. Measured: delete a BMP2, spawn another
					-- on the same spot, and the new one settles 2.91m higher -- perched on the hull
					-- of the one that was "deleted". So a delete left an invisible wall exactly
					-- where the user removed a vehicle.
					--
					-- The entity cannot be freed (that is the native crash this whole branch exists
					-- to avoid), so exile it instead: far below the map, where its collider can
					-- occupy nothing anyone will drive into.
					l_GameEntity:Disable()

					pcall(function()
						local s_Exile = LinearTransform()
						s_Exile.trans = Vec3(0.0, EXILE_Y, 0.0)
						l_GameEntity:SetTransform(s_Exile, false, false)
					end)
				else
					l_GameEntity:Disable()
				end
			end
		end
	end

end

---A wire can have moved the entity in its object since it was made, and a sequence that has ended does not move it again.
---@param p_GameEntity GameEntity
---@param p_ParentTransform LinearTransform where the object is now
local function KeepWiredPlace(p_GameEntity, p_ParentTransform)
	local s_Entity = p_GameEntity.entity

	if s_Entity ~= nil and p_GameEntity.isSpatial and
		GameObjectData(s_Entity.data).isPropertyConnectionTarget ~= Realm.Realm_None then
		p_GameEntity:SetSpatial(SpatialEntity(s_Entity), p_ParentTransform)
	end
end

---@param p_IsInPlacement boolean|nil it is in an object whose reference moved too
function GameObject:SetTransform(p_LinearTransform, p_UpdateCollision, p_AutoModified, p_IsInPlacement)
	local s_HasPlacement = GameObjectManager:MovePlacement(self.guid, p_LinearTransform) or p_IsInPlacement or
		not p_AutoModified and GameObjectManager:MoveLevelReference(self, p_LinearTransform)

	if self.children ~= nil then
		for _, l_ChildGameObject in pairs(self.children) do
			if l_ChildGameObject == nil then
				m_Logger:Error("l_ChildGameObject is nil?")
				return false
			end

			l_ChildGameObject.localTransform = l_ChildGameObject.localTransform or
				ToLocal(l_ChildGameObject.transform, self.transform)
			local s_LinearTransform = ToWorld(l_ChildGameObject.localTransform, p_LinearTransform)

			local s_Response = l_ChildGameObject:SetTransform(s_LinearTransform, p_UpdateCollision, true, s_HasPlacement)

			if not s_Response then
				return false
			end
		end
	end

	if self.gameEntities ~= nil then
		for _, l_GameEntity in pairs(self.gameEntities) do
			if l_GameEntity == nil then
				m_Logger:Error("GameEntity is nil?")
				return false
			end

			if s_HasPlacement then
				KeepWiredPlace(l_GameEntity, self.transform)
			end

			-- The drag PREVIEW is a ghost that follows the cursor: it is re-transformed constantly
			-- while dragging, and it must not be cycled through the physics enable/disable that a
			-- real vehicle move needs (GameEntity:SetTransform). Firing Disable/Stop/Enable/Start
			-- on a just-created preview vehicle, every update, is both pointless and the kind of
			-- thing that takes the realm down mid-drag.
			local s_CycleAllowed = self.isEnabled and self.guid ~= PREVIEW_GUID

			local s_Response = l_GameEntity:SetTransform(p_LinearTransform, p_UpdateCollision, s_CycleAllowed)

			if not s_Response then
				return false
			end
		end
	end

	self:SetField("transform", LinearTransform(p_LinearTransform):Clone(), p_AutoModified)

	-- An object that moves with its parent stays at the same place in it.
	if self.parentData.guid ~= EMPTY_GUID and not p_AutoModified then
		local s_Parent = GameObjectManager:GetGameObject(self.parentData.guid)

		if s_Parent ~= nil then
			local s_LocalTransform = ToLocal(self.transform, s_Parent.transform)
			self:SetField("localTransform", s_LocalTransform, p_AutoModified)
		else
			m_Logger:Write("Could not find parent")
		end
	end

	return true
end

function GameObject:GetGameObjectData()
	return {
		guid = tostring(self.guid),
		name = self.name,
		blueprintCtrRef = self.blueprintCtrRef:GetTable(),
		parentData = self.parentData:GetTable(),
		transform = self.transform,
		localTransform = self.localTransform,
		variation = self.variation,
		isEnabled = self.isEnabled,
		isDeleted = self.isDeleted,
		creatorName = self.creatorName,
		timeStamp = self.timeStamp,
		origin = self.origin,
		realm = self.realm,
		isUserModified = self.isUserModified,
		overrides = self.overrides,
		-- The BLUEPRINT layer, sent alongside this instance's personal overrides so the inspector
		-- can show both and tell them apart. Without this the applied value simply vanished from
		-- the UI after apply, which reads as "my change was reverted" and makes a second apply look
		-- like it did nothing.
		blueprintOverrides = (GameObjectManager ~= nil and self.blueprintCtrRef ~= nil)
			and BlueprintRecords:GetBlueprintOverrides(self.blueprintCtrRef.instanceGuid) or nil,
		isPlaceholder = self.isPlaceholder,
		isMadeInPlay = self.isMadeInPlay,
		originalRef = self.originalRef:GetTable(),
	}
end

function GameObject:GetGameObjectTransferData()
	local s_GameObjectTransferData = self:GetGameObjectData()
	local s_GameEntityTransferDatas = {}

	for _, l_GameEntity in pairs(self.gameEntities) do
		table.insert(s_GameEntityTransferDatas, l_GameEntity:GetGameEntityTransferData())
	end

	s_GameObjectTransferData.gameEntities = s_GameEntityTransferDatas

	return s_GameObjectTransferData
end

function GameObject:GetEntities()
	local s_Entities = {}

	for _, l_GameEntity in pairs(self.gameEntities) do
		table.insert(s_Entities, l_GameEntity.entity)
	end

	return s_Entities
end

---The material slot step of a record that edits a mesh material on the object's own mesh, or nil.
function GameObject.MaterialSlot(p_Record)
	local s_Path = p_Record.path or {}

	if s_Path[1] == 'object' and s_Path[2] == 'mesh' and s_Path[3] == 'materials' and s_Path[5] == 'shader' then
		return s_Path[4]
	end

	return nil
end

---A record map that came from outside the ext (a spawn's transfer data: Duplicate, Paste, a prefab placement, a
---project load), keyed by EbxEdits.Id.
function GameObject.CanonicalOverrides(p_Overrides)
	local s_Out = {}

	for _, l_Record in pairs(p_Overrides or {}) do
		s_Out[EbxEdits.Id(l_Record)] = l_Record
	end

	return s_Out
end

---The edits (SetOverrides) that make an object with the records p_Old have the records p_New.
---@return table[] edits
function GameObject.EditsBetween(p_Old, p_New)
	local s_Edits = {}

	for l_Id in pairs(p_Old or {}) do
		if (p_New or {})[l_Id] == nil then
			table.insert(s_Edits, { id = l_Id })
		end
	end

	for l_Id, l_Record in pairs(p_New or {}) do
		table.insert(s_Edits, { id = l_Id, record = l_Record })
	end

	return s_Edits
end

---The records an instance of a blueprint is built with: the blueprint's layer (its shared add and remove records, by
---id), then the instance's own records (by id), each in EbxEdits.Ordered order. The build makes the same list for the
---objects it places (BuildLevel). The second list holds each entry's own id, or false for a layer record.
---@return table[] records, (string|boolean)[] ids
function GameObject.RecordsWithLayer(p_Layer, p_Records)
	local s_List = EbxEdits.Ordered(p_Layer)
	local s_Ids = {}

	for _ in ipairs(s_List) do
		table.insert(s_Ids, false)
	end

	for _, l_Record in ipairs(EbxEdits.Ordered(p_Records)) do
		table.insert(s_List, l_Record)
		table.insert(s_Ids, EbxEdits.Id(l_Record))
	end

	return s_List, s_Ids
end

---The records that this object is built with, the shared ones of its blueprint first.
---@return table[] list
function GameObject:RecordList()
	return (GameObject.RecordsWithLayer(BlueprintRecords:GetBlueprintLayerOps(self.blueprintCtrRef.instanceGuid), self.overrides or {}))
end

--- Makes this object's records (self.overrides, EbxEdits records by id) take p_Edits ({ id, record, expect }, a nil
--- record drops the id) and builds the object again from a fresh copy of its blueprint path with the blueprint's
--- shared structural records and its own records written in (EbxEdits.ClonePath, the copy ProjectLevel makes at load).
--- A built clone is never changed: a second structural edit on a clone the engine built from killed the server.
--- The server refuses the whole set when an expect is not what the object holds (another edit overtook the step) or a
--- new record does not apply. Clients run what the server accepted.
--- p_ForceReclone: build again with nothing changed (the blueprint's shared records changed under it).
---@return boolean ok, string|nil why
function GameObject:SetOverrides(p_Edits, p_ForceReclone)
	if self.blueprintCtrRef.typeName == 'WorldPartData' or self.blueprintCtrRef.typeName == 'SubWorldData' then
		return false, 'It only groups other objects. Change them one by one.'
	end

	local s_Records = {}

	for l_Id, l_Record in pairs(self.overrides or {}) do
		s_Records[l_Id] = l_Record
	end

	local s_New = {}
	-- The records that can give a link one target more.
	local s_Links = {}
	local s_Networked = VehiclePreview:IsNetworkedBlueprint(self)

	for _, l_Edit in ipairs(p_Edits or {}) do
		local s_Record = l_Edit.record

		if not SharedUtils:IsClientModule() and not EbxEdits.SameValue(s_Records[l_Edit.id], l_Edit.expect) then
			return false, 'This change was already undone or replaced.'
		end

		local s_TypeProblem = s_Record ~= nil and s_Record.op == 'add' and EBXManager:TypeProblem(s_Record.element.type)

		if s_TypeProblem then
			return false, s_TypeProblem
		end

		local s_Old = s_Records[l_Edit.id]
		table.insert(s_Links, s_Record or s_Old ~= nil and s_Old.op ~= 'add' and s_Old or nil)
		s_Records[l_Edit.id] = s_Record

		if s_Record ~= nil then
			s_New[l_Edit.id] = true
		end
	end

	for l_Id, l_Record in pairs(s_Records) do
		local s_Problem = l_Record.op == 'set' and EbxEdits.StreamProblem(l_Record.path[#l_Record.path], l_Record.value)

		if s_Problem and s_New[l_Id] then
			return false, s_Problem
		elseif s_Problem then
			s_Records[l_Id] = nil

			if SharedUtils:IsServerModule() then
				LeftOutObjects:Tell(('%s is shown without the Stream Realm of a part. %s'):format(self.name:lastSegment(), s_Problem))
			end
		end
	end

	if not SharedUtils:IsClientModule() and SingleLinks.IsChangedBy(s_Links) then
		local s_Problem = LevelLinks:Problem(self, s_Records)

		if s_Problem ~= nil then
			return false, s_Problem
		end
	end

	if s_Networked and not SharedUtils:IsClientModule() then
		local s_Problem = VehicleNeeds:ProblemOfObject(self, s_Records)

		if s_Problem ~= nil then
			return false, s_Problem
		end
	end

	-- A placeholder has no entities by design (its blueprint faults when instantiated), and a networked entity cannot be
	-- built from a runtime copy (docs/bake-pipeline.md section 11): their records are kept for the save and the build.
	if self.isPlaceholder or s_Networked or GameObjectManager:IsModeObject(self) then
		self.overrides = s_Records
		self:SetField('overrides', self.overrides)

		if s_Networked and not VehiclePreview:Show(self) then
			self:Disable(true)
			self:Enable(true)
		end

		return true
	end

	local s_Layer = BlueprintRecords:GetBlueprintLayerOps(self.blueprintCtrRef.instanceGuid)

	if next(s_Records) == nil and next(s_Layer) == nil and not p_ForceReclone and
		GameObjectManager:GetInstanceClone(self.guid) == nil then
		self.overrides = s_Records
		self:SetField('overrides', self.overrides)

		return true
	end

	local s_List, s_Ids = GameObject.RecordsWithLayer(s_Layer, s_Records)

	local s_Shared = self.blueprintCtrRef:Get()
	local s_Place = NetworkedPrefabs:FindObject(self.guid, s_List)
	local s_Ok, s_Clone, s_Copies, s_Failed

	if s_Place ~= nil then
		s_Ok, s_Clone, s_Copies, s_Failed = true, s_Place.clone, s_Place.copies, {}
	else
		s_Ok, s_Clone, s_Copies, s_Failed = pcall(EbxEdits.ClonePath, s_Shared, s_List, Guid(tostring(self.guid)))
	end

	if not s_Ok or s_Clone == nil then
		m_Logger:Error("Could not copy the blueprint of '" .. tostring(self.name) .. "': " .. tostring(s_Clone))
		return false, 'the blueprint of this object can\'t be copied'
	end

	for i, l_Record in ipairs(s_List) do
		local s_Why = s_Failed[i]

		if s_Why == nil and s_Ids[i] and s_New[s_Ids[i]] and l_Record.op == 'add' then
			s_Why = EBXManager:RefuseAdd(l_Record, s_Copies)
		end

		if s_Why ~= nil then
			local s_Id = s_Ids[i] or EbxEdits.Id(l_Record)

			if s_Ids[i] and s_New[s_Ids[i]] then
				m_Logger:Error("Refusing '" .. s_Id .. "' on '" .. tostring(self.name) .. "': " .. tostring(s_Why))
				return false, s_Why
			end

			-- A saved record that no longer applies must not stop the others from loading.
			m_Logger:Warning("Dropping '" .. s_Id .. "' from '" .. tostring(self.name) .. "': " .. tostring(s_Why))

			if s_Ids[i] then
				s_Records[s_Ids[i]] = nil

				if SharedUtils:IsServerModule() then
					LeftOutObjects:Tell(('%s is shown without a change of its %s, because %s. The next save removes the change.'):format(
						tostring(self.name):lastSegment(), l_Record.label or s_Id, s_Why))
				end
			end
		end
	end

	-- Only a project that was saved with such links comes here. It keeps the records, and its build refuses them.
	local s_Problem = SingleLinks.Problem(s_Copies)

	if s_Problem ~= nil then
		m_Logger:Error("'" .. tostring(self.name) .. "' is shown without its changes. " .. s_Problem)
		self.overrides = s_Records
		self:SetField('overrides', self.overrides)

		return true
	end

	for _, l_Record in ipairs(s_List) do
		if l_Record.op == 'add' and l_Record.element.guid ~= nil then
			EBXManager:MarkRuntime(l_Record.element.guid)
		end
	end

	if SharedUtils:IsServerModule() and s_Place == nil then
		local s_Why
		s_Place, s_Why = NetworkedPrefabs:RegisterObject(self, s_Clone, s_Copies, s_List)

		if s_Why ~= nil then
			return false, s_Why
		end
	end

	NetworkedPrefabs:SetCurrent(self.guid, s_Place)

	-- The respawn rebuilds this object as Custom: pass the level's ReferenceObjectData along, so the build still
	-- excludes the vanilla object it replaces.
	local s_VanillaRef = nil

	if self.originalRef ~= nil then
		pcall(function() s_VanillaRef = self.originalRef:GetTable() end)
	end

	EbxEdits.JoinGameMode(s_Clone, { EbxEdits.Reference(s_Shared), s_List })
	self.internalBlueprint = s_Clone
	self.overrides = s_Records
	GameObjectManager:RegisterInstanceClone(self.guid, s_Clone, s_Copies, self.blueprintCtrRef:GetTable(), s_VanillaRef)
	self:SetField('overrides', self.overrides)
	GameObjectManager:RequestReinstantiate(self.guid, s_Clone)

	return true
end

function GameObject:HasOverrides()
	if self.overrides then
		return GetLength(self.overrides) > 0
	end

	return false
end

return GameObject
