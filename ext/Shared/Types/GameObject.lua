---@class GameObject
GameObject = class 'GameObject'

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

-- VALUE-compares two LinearTransform-shaped values (same style as m_ValuesEqual further down,
-- which does the same job for override leaves).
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

				if s_AxisA ~= s_AxisB then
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
	self.isSelectable = arg.isSelectable ~= false -- can it be picked in the viewport?
	-- Placed but deliberately NOT instantiated: some gameplay prefabs (capture points) fault
	-- natively inside CreateEntitiesFromBlueprint, so the editor represents them with a marker and
	-- persists the real blueprint reference for the level loader. See GH #394.
	self.isPlaceholder = arg.isPlaceholder or false

	self:RegisterUserModifiableField("name", arg.name)
	self:RegisterUserModifiableField("parentData", arg.parentData)
	self:RegisterUserModifiableField("timeStamp", arg.timeStamp)
	self:RegisterUserModifiableField("transform", arg.transform)
	self:RegisterUserModifiableField("localTransform", arg.localTransform)
	self:RegisterUserModifiableField("variation", arg.variation)
	self:RegisterUserModifiableField("isDeleted", arg.isDeleted)
	self:RegisterUserModifiableField("isEnabled", arg.isEnabled)
	self:RegisterUserModifiableField("isSelectable", self.isSelectable)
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

function GameObject:Disable(p_AutoModified)
	if self.children ~= nil then
		for _, l_ChildGameObject in pairs(self.children) do
			l_ChildGameObject:Disable(true)
		end
	end

	if self.gameEntities ~= nil then
		for _, l_GameEntity in pairs(self.gameEntities) do
			if l_GameEntity ~= nil then
				l_GameEntity:Disable()
			end
		end
	end

	self:SetField("isEnabled", false, p_AutoModified)
end

function GameObject:Enable(p_AutoModified)
	if self.children ~= nil then
		for _, l_ChildGameObject in pairs(self.children) do
			l_ChildGameObject:Enable(true)
		end
	end

	-- A deleted object of the level is only disabled: it stays that way when the object it belongs to is enabled.
	if self.gameEntities ~= nil and not self.isDeleted then
		for _, l_GameEntity in pairs(self.gameEntities) do
			if l_GameEntity ~= nil then
				l_GameEntity:Enable()
			end
		end
	end

	self:SetField("isEnabled", true, p_AutoModified)
end

-- Whether a click in the viewport can select this object and its children. Editor only: it changes
-- nothing in the level, and the object can still be selected in the Scene Instances tree.
function GameObject:SetSelectable(p_Selectable, p_AutoModified)
	for _, l_ChildGameObject in pairs(self.children or {}) do
		l_ChildGameObject:SetSelectable(p_Selectable, true)
	end

	self:SetField("isSelectable", p_Selectable, p_AutoModified)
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

	if self.gameEntities ~= nil then
		for _, l_GameEntity in pairs(self.gameEntities) do
			if l_GameEntity ~= nil then
				l_GameEntity:Disable()
			end
		end
	end

	self:SetField("isDeleted", true, p_AutoModified)
end

function GameObject:MarkAsUndeleted(p_AutoModified)
	if self.origin == GameObjectOriginType.Custom or self.origin == GameObjectOriginType.CustomChild then
		m_Logger:Error("Cant undelete a non-vanilla object, use spawn instead")
		return
	end

	if self.children ~= nil then
		for _, l_ChildGameObject in pairs(self.children) do
			-- A part that was deleted on its own before is not part of this undo.
			if not l_ChildGameObject.userModifiedFields.isDeleted then
				l_ChildGameObject:MarkAsUndeleted(true)
			end
		end
	end

	if self.gameEntities ~= nil and self.isEnabled ~= false then
		for _, l_GameEntity in pairs(self.gameEntities) do
			if l_GameEntity ~= nil then
				l_GameEntity:Enable()
			end
		end
	end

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
-- Log what each realm decides to do with each entity on delete. Off: it answered its question
-- (the server frees 184 component entities and leaks only the ServerVehicleEntity; the client
-- destroys nothing), and it fires per delete.
local DESTROY_PLAN_DIAG = false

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
	-- TEMP: what does each realm decide to do with each entity on delete? The CLIENT dies on
	-- delete while the server lives, and client Lua output is unreadable from the host, so the
	-- decision is relayed to the server log.
	if self.gameEntities ~= nil then
		local s_Destroy, s_Disable, s_Types = 0, 0, ''

		for _, l_GE in pairs(self.gameEntities) do
			if l_GE ~= nil then
				if l_GE.isEditorSpawned and not MustNotDestroy(l_GE) then
					s_Destroy = s_Destroy + 1

					if s_Destroy <= 4 then
						s_Types = s_Types .. ' D:' .. tostring(l_GE.typeName)
					end
				else
					s_Disable = s_Disable + 1
				end
			end
		end

		local s_Line = 'DESTROY-PLAN ' .. (SharedUtils:IsClientModule() and 'CLIENT' or 'SERVER') ..
			' obj=' .. tostring(self.guid):sub(-6) .. ' destroy=' .. s_Destroy ..
			' disable=' .. s_Disable .. s_Types

		if DESTROY_PLAN_DIAG then
			if SharedUtils:IsClientModule() then
				NetEvents:SendLocal('MapEditor:AabbDiag', s_Line)
			else
				m_Logger:Error(s_Line)
			end
		end
	end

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

function GameObject:SetTransform(p_LinearTransform, p_UpdateCollision, p_AutoModified)
	if self.children ~= nil then
		for _, l_ChildGameObject in pairs(self.children) do
			if l_ChildGameObject == nil then
				m_Logger:Error("l_ChildGameObject is nil?")
				return false
			end

			-- We calculate the offset to get where the child gameobject should be
			local s_Offset = ToLocal(l_ChildGameObject.transform, self.transform)
			l_ChildGameObject.localTransform = s_Offset
			local s_LinearTransform = ToWorld(s_Offset, p_LinearTransform)

			local s_Response = l_ChildGameObject:SetTransform(s_LinearTransform, p_UpdateCollision, true)

			if not s_Response then
				return false
			end
		end
	end

	if self.gameEntities ~= nil then
		for _, l_GameEntity in pairs(self.gameEntities) do
			if l_GameEntity == nil then
				m_Logger:Error("EditorEntity is nil?")
				return false
			end

			-- The drag PREVIEW is a ghost that follows the cursor: it is re-transformed constantly
			-- while dragging, and it must not be cycled through the physics enable/disable that a
			-- real vehicle move needs (EditorEntity:SetTransform). Firing Disable/Stop/Enable/Start
			-- on a just-created preview vehicle, every update, is both pointless and the kind of
			-- thing that takes the realm down mid-drag.
			-- Nor must a deleted object of the level: its entities are only disabled, and the Enable of the cycle
			-- would bring it back when the object it belongs to is moved.
			local s_CycleAllowed = self.isEnabled and not self.isDeleted and self.guid ~= PREVIEW_GUID

			local s_Response = l_GameEntity:SetTransform(p_LinearTransform, p_UpdateCollision, s_CycleAllowed)

			if not s_Response then
				return false
			end
		end
	end

	self:SetField("transform", LinearTransform(p_LinearTransform), p_AutoModified)

	if self.parentData.guid ~= EMPTY_GUID then
		local s_Parent = GameObjectManager:GetGameObject(self.parentData.guid)

		if s_Parent ~= nil then
			-- Objects are created without a localTransform. Without an original value to compare with, moving
			-- one back (undo) still counted as a change and was saved.
			local s_Original = "localTransform" .. m_TraceableField_Suffix

			if self[s_Original] == nil then
				self[s_Original] = ToLocal(self["transform" .. m_TraceableField_Suffix], s_Parent["transform" .. m_TraceableField_Suffix])
			end

			local s_LocalTransform = ToLocal(self.transform, s_Parent.transform)
			self:SetField("localTransform", s_LocalTransform, p_AutoModified)
		else
			m_Logger:Write("Could not find parent")
		end
	end

	return true
end

function GameObject:GetGameObjectTransferData()
	local s_GameObjectTransferData = {
		guid = tostring(self.guid),
		name = self.name,
		blueprintCtrRef = self.blueprintCtrRef:GetTable(),
		parentData = self.parentData:GetTable(),
		transform = self.transform,
		localTransform = self.localTransform,
		variation = self.variation,
		isEnabled = self.isEnabled,
		isSelectable = self.isSelectable,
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
			and GameObjectManager:GetBlueprintOverrides(self.blueprintCtrRef.instanceGuid) or nil,
		isPlaceholder = self.isPlaceholder,
		originalRef = self.originalRef:GetTable(),
		-- Editor prefab membership (PrefabManager): { name, instanceId, member, version } or nil.
		prefab = self.prefab,
		-- entities have to be set externally
	}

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

-- Vector axes, and the vectors of a transform. Other keys are the page's own (_rotation, _scale).
local m_ValueKeys = { "x", "y", "z", "w", "left", "up", "forward", "trans" }

local function m_ValuesEqual(a, b)
	if a == b then
		return true
	end

	if type(a) == "table" and type(b) == "table" then
		for _, l_Key in ipairs(m_ValueKeys) do
			if not m_ValuesEqual(a[l_Key], b[l_Key]) then
				return false
			end
		end

		return true
	end

	return false
end

-- True when this edit sets the field back to its base value (a Revert, or manually matching the
-- base) — such an override is a no-op and must NOT be tracked, or a "base -> base" row lingers in
-- the Overrides panel and rides back in the transfer data on reselect.
local function m_IsRevertToBase(p_Field)
	local s_Leaf = p_Field

	-- An enum is a leaf too: its type is not printable, but its value is a number instead of the next node.
	while type(s_Leaf) == "table" and type(s_Leaf.value) == "table" and not isPrintable(s_Leaf.type) and s_Leaf.ref ~= true do
		s_Leaf = s_Leaf.value
	end

	if type(s_Leaf) ~= "table" or s_Leaf.oldValue == nil then
		return false
	end

	if s_Leaf.ref == true then
		return type(s_Leaf.value) == "table" and type(s_Leaf.oldValue) == "table" and
			tostring(s_Leaf.value.instanceGuid):upper() == tostring(s_Leaf.oldValue.instanceGuid):upper()
	end

	return m_ValuesEqual(s_Leaf.value, s_Leaf.oldValue)
end

--- The STRUCTURAL node of an override chain (the add/remove op it ends in), or nil for a value
--- chain. A chain arrives wrapped (`{field='object', value={field='components', op='add', ...}}`),
--- so EBXManager:IsArrayOp on the top node answers for the wrapper, never for the op: the
--- structural branches below tested the wrapper and therefore never fired (measured 2026-12-09:
--- no "re-cloning" line ever logged on a second add, no revert ever dropped its override).
---@param p_Field table override chain node
---@return table|nil
local function m_StructuralLeaf(p_Field)
	return EBXManager:StructuralLeaf(p_Field)
end

--- The dot-path EBXManager:SetField would have returned for this override chain, derived without
--- touching a blueprint. Placeholders have none, so the path has to be computed rather than
--- produced as a side effect of writing the value.
---@param p_Field table override chain node
---@return string
local function m_OverridePath(p_Field)
	local s_Path = ''
	local s_Node = p_Field

	while type(s_Node) == 'table' and s_Node.field ~= nil do
		s_Path = s_Path .. '.' .. tostring(s_Node.field)

		-- A structural node ends the chain and is keyed by its op (same form as EBXManager:ApplyArrayOp).
		if s_Node.op == 'add' then
			return s_Path .. '#add:' .. tostring(s_Node.key)
		elseif s_Node.op == 'remove' then
			return s_Path .. '#remove:' .. tostring(s_Node.guid)
		end

		s_Node = s_Node.value
	end

	return s_Path
end

--- Adopt an overrides map that came from OUTSIDE the ext (a spawn's transfer data: the WebUI's
--- Duplicate/Paste, a prefab placement, a project load), re-keyed by the canonical path the ext
--- records under ('.object.a.b', '.object.x#add:<key>').
---
--- The WebUI keys its own map without the leading dot ('object.a.b'), and for an object whose
--- transfer data the ext never refreshes in the WebUI -- a networked vehicle -- that local key is
--- what a Duplicate sends. Adopted verbatim, the next SetOverrides recorded the same chain AGAIN
--- under the dotted key, so the copy carried every override twice (measured 2026-12-10 in the
--- client realm: a BMP2 with one component add duplicated into an object with both
--- 'object.components#add:K' and '.object.components#add:K'), and every later replay/save saw two.
---@param p_Overrides table|nil
---@return table|nil
function GameObject.CanonicalOverrides(p_Overrides)
	if type(p_Overrides) ~= 'table' then
		return p_Overrides
	end

	local s_Out = {}

	for l_Key, l_Field in pairs(p_Overrides) do
		local s_Path = type(l_Field) == 'table' and m_OverridePath(l_Field) or ''

		if s_Path == '' then
			-- Not a chain (nothing to derive a path from): keep it as it came.
			s_Path = tostring(l_Key)
		end

		s_Out[s_Path] = l_Field
	end

	return s_Out
end

--- The blueprint LAYER's structural ops for this object's blueprint (an add/remove that was Applied
--- to Blueprint), path -> a shallow copy of the recorded chain flagged `layer = 'blueprint'`, so
--- SetOverride applies it like any other chain but never records it as an instance override.
--- Empty when the blueprint has none.
local function m_LayerOps(p_GameObject)
	if p_GameObject.blueprintCtrRef == nil or GameObjectManager == nil or
		GameObjectManager.GetBlueprintLayerOps == nil then
		return {}
	end

	return GameObjectManager:GetBlueprintLayerOps(p_GameObject.blueprintCtrRef.instanceGuid)
end

--- The layer's ops with the object's own chains on top, keyed by path. An own chain whose path the
--- layer already provides is left out: a duplicate spawned before Apply carries the same
--- `#add:<key>` the layer now applies to every instance, and replaying both would add the
--- component twice.
local function m_WithLayer(p_LayerOps, p_Own)
	local s_Merged = {}

	for l_Path, l_Field in pairs(p_LayerOps) do
		s_Merged[l_Path] = l_Field
	end

	for _, l_Field in pairs(p_Own or {}) do
		local s_Path = m_OverridePath(l_Field)

		if p_LayerOps[s_Path] == nil then
			s_Merged[s_Path] = l_Field
		end
	end

	return s_Merged
end

--- What a copy of a blueprint has to copy to hold these edits: guid of the original -> guid of the copy,
--- for every container on the way to an edited field.
local function m_PathGuids(p_Shared, p_RootGuid, p_Overrides)
	local s_PathGuids = { [tostring(p_Shared.instanceGuid)] = Guid(tostring(p_RootGuid)) }

	for _, l_Field in pairs(p_Overrides) do
		local s_Found = {}
		pcall(function() EBXManager:CollectPathContainers(p_Shared, l_Field, s_Found) end)

		for l_Guid, _ in pairs(s_Found) do
			-- Child guids are minted per realm and never leave this blueprint, so they do
			-- not need to agree across realms the way the ROOT guid does (GH #391).
			if s_PathGuids[l_Guid] == nil then
				s_PathGuids[l_Guid] = GenerateGuid()
				EBXManager:RememberStockGuid(s_PathGuids[l_Guid], l_Guid)
			end
		end
	end

	return s_PathGuids
end

--- Apply in a DEFINED order: structural adds first, then value edits, then removes, each group
--- by key. `overrides` is a map and pairs() order is arbitrary, but a value edit names an array
--- element by its position: an add in the same map must have created that element already
--- (components.3.radius after components#add:...), and a remove must not have moved the others yet.
local function m_InOrder(p_Overrides)
	local s_Ordered = {}

	for l_Key, l_Field in pairs(p_Overrides) do
		local s_Rank = 1
		local s_Op = m_StructuralLeaf(l_Field)

		if s_Op ~= nil then
			s_Rank = s_Op.op == 'add' and 0 or 2
		end

		s_Ordered[#s_Ordered + 1] = { rank = s_Rank, key = tostring(l_Key), field = l_Field }
	end

	table.sort(s_Ordered, function(a, b)
		if a.rank ~= b.rank then
			return a.rank < b.rank
		end

		return a.key < b.key
	end)

	return s_Ordered
end

--- p_ForceReclone: rebuild from a fresh clone even with nothing to apply (the caller dropped this
--- object's clone because the blueprint LAYER changed under it; see GameObjectManager:RebuildInstancesOf).
function GameObject:SetOverrides(p_Overrides, p_ForceReclone)
	-- Component add/remove on a NETWORKED blueprint (a vehicle) is refused, the way a type outside
	-- COMPONENT_ADD_ALLOWED is refused: dropped with a logged error, nothing recorded. A networked
	-- entity cannot be built from anything produced at runtime (docs/bake-pipeline.md section 11),
	-- so the add never reached either realm (measured 2026-12-10, client realm: BoolEntityData on a
	-- BMP2 -> server entity count 184 -> 184, nothing on the client), while the recorded op still
	-- travelled with the object -- and duplicating that BMP2 exited the dedicated server silently
	-- (exit 0, no error line; tools/e2e/client_component_e2e.py --vehicle). A structural REVERT is
	-- let through so an op recorded before this rule can still be removed.
	if p_Overrides ~= nil and VehiclePreview ~= nil and VehiclePreview:IsNetworkedBlueprint(self) then
		local s_Kept, s_Dropped = {}, 0

		for l_Key, l_Field in pairs(p_Overrides) do
			local s_Op = EBXManager:StructuralLeaf(l_Field)

			if s_Op ~= nil and s_Op.revert ~= true then
				s_Dropped = s_Dropped + 1

				if self.overrides ~= nil then
					self.overrides[m_OverridePath(l_Field)] = nil
					self.overrides[l_Key] = nil
				end
			else
				s_Kept[l_Key] = l_Field
			end
		end

		if s_Dropped > 0 then
			m_Logger:Error("Refused " .. s_Dropped .. " component add/remove on '" .. tostring(self.name) ..
				"': a networked blueprint (vehicle) cannot build runtime components")
			p_Overrides = s_Kept

			if next(s_Kept) == nil then
				return false, 'structural edit refused on a networked blueprint'
			end
		end
	end

	-- A PLACEHOLDER has no engine entities and no instantiated blueprint by design (GH #394): the
	-- blueprint faults natively if handed to CreateEntitiesFromBlueprint, which is the whole reason
	-- it is a marker. Record the override so it still saves and bakes, but do not try to clone or
	-- re-instantiate — that produced "No instance passed" and "Spawning from clone failed: nil"
	-- on every edit, which read as failures when the object was behaving exactly as intended.
	if self.isPlaceholder then
		for _, l_Field in pairs(p_Overrides) do
			local s_Path = m_OverridePath(l_Field)

			if m_IsRevertToBase(l_Field) then
				self.overrides[s_Path] = nil
			else
				self.overrides[s_Path] = l_Field
			end
		end

		self:SetField('overrides', self.overrides)

		return true, ''
	end

	-- A structural REVERT: the recorded add/remove node sent back with `revert = true` (the WebUI's
	-- undo of an add, or the Overrides panel reverting one). A value edit reverts by re-sending the
	-- base value; an array op has no base value to send, so this is its only way back. Nothing is
	-- applied from such a node: the recorded override is dropped and, when a clone has been built,
	-- the object is re-cloned and every remaining override replayed (same reasoning as the
	-- structural branch below -- the clone that was built from must not be mutated in place).
	-- With nothing left, the object is rebuilt from a fresh, untouched clone and is vanilla again.
	local s_ForceReclone = p_ForceReclone == true

	-- The blueprint layer (structural ops Applied to Blueprint) is part of every clone built for an
	-- instance of this blueprint: it goes in whenever a clone is (re)built below, under the object's
	-- own overrides, and is never recorded on the instance (GameObject:SetOverride skips flagged
	-- nodes). It is NOT applied to a clone that already has it -- a structural op on a built clone
	-- is the measured death -- which is why it is merged only on the three (re)clone paths.
	local s_LayerOps = m_LayerOps(self)
	local s_HasLayer = next(s_LayerOps) ~= nil

	do
		local s_Kept = {}
		local s_Dropped = 0

		for _, l_Field in pairs(p_Overrides or {}) do
			local s_Op = m_StructuralLeaf(l_Field)

			if s_Op ~= nil and s_Op.revert == true then
				local s_Path = m_OverridePath(l_Field)

				if self.overrides ~= nil and self.overrides[s_Path] ~= nil then
					self.overrides[s_Path] = nil
					s_Dropped = s_Dropped + 1
				else
					m_Logger:Warning("Structural revert of '" .. s_Path .. "' on '" .. tostring(self.name) ..
						"': no such override recorded; ignoring")
				end
			else
				s_Kept[#s_Kept + 1] = l_Field
			end
		end

		if s_Dropped > 0 then
			p_Overrides = s_Kept

			if self.isPlaceholder then
				self:SetField('overrides', self.overrides)

				if next(p_Overrides) == nil then
					return true, ''
				end
			elseif self.internalBlueprint ~= nil or GameObjectManager:GetInstanceClone(self.guid) ~= nil then
				local s_Merged = m_WithLayer(s_LayerOps, self.overrides)

				for _, l_Field in pairs(p_Overrides) do
					local s_Path = m_OverridePath(l_Field)

					if s_LayerOps[s_Path] == nil then
						s_Merged[s_Path] = l_Field
					end
				end

				m_Logger:Warning("Structural revert on '" .. tostring(self.name) .. "': re-cloning and replaying " ..
					tostring(GetLength(s_Merged)) .. " override(s)")

				self.internalBlueprint = nil
				self.overrides = {}
				GameObjectManager:DropInstanceCloneDC(self.guid)
				p_Overrides = s_Merged

				if next(p_Overrides) == nil then
					-- Nothing left to replay. Still go through the clone path below with an EMPTY set:
					-- a fresh root-only clone, nothing applied, re-instantiated from that clone. The
					-- first version of this rebuilt from the SHARED blueprint instead
					-- (RequestReinstantiate with the registered root) and the dedicated server exited
					-- silently on it, no minidump (2026-12-09, server_component_revert.py, first revert
					-- of a BoolEntityData add). Everything measured alive so far respawns from a clone,
					-- so the revert does too.
					s_ForceReclone = true
				end
			elseif next(p_Overrides) == nil then
				self:SetField('overrides', self.overrides)

				return true, ''
			end
		end
	end

	-- A STRUCTURAL edit (add/remove an array element) never mutates a clone that entities have
	-- already been built from. Measured: the first add of a BoolEntityData to a LoadingPallet
	-- builds fine (entities 2 -> 3); a second add on the same object -- any type, BoolEntityData
	-- again included -- kills the dedicated server on the rebuild (eip = 0, callers vu.com+0x156C8C
	-- / +0x6E1BF0, the same frames as the light that died the same way one step earlier). The
	-- first add changed a FRESH clone; the second changed a clone the engine had built from, then
	-- rebuilt. Value edits survive that (they change no layout), structural ones do not. So: drop
	-- the built clone, and replay every override this object carries plus the new ones onto a
	-- fresh copy, in order (adds, values, removes). The clone path below does the rest.
	-- The same goes for an edit of a part that the copy still shares with the blueprint (EBXManager:LeavesCopy):
	-- it needs a copy that has that part too.
	local s_Copy = GameObjectManager:GetInstanceClone(self.guid)
	local s_LeavesCopy = false

	if s_Copy ~= nil then
		for _, l_Field in pairs(p_Overrides or {}) do
			s_LeavesCopy = s_LeavesCopy or EBXManager:LeavesCopy(s_Copy, l_Field)
		end
	end

	if not self.isPlaceholder and (s_LeavesCopy or self.isCloneRespawn and self.internalBlueprint ~= nil) then
		local s_Structural = s_LeavesCopy

		for _, l_Field in pairs(p_Overrides or {}) do
			if m_StructuralLeaf(l_Field) ~= nil then
				s_Structural = true
				break
			end
		end

		-- A value edit names an array element by its position in the STOCK array (the inspector keeps
		-- showing a removed element, struck through). A built clone that lost an element has the later
		-- ones at other positions, so the edit has to be replayed with the removes after it.
		if not s_Structural and p_Overrides ~= nil and next(p_Overrides) ~= nil then
			for _, l_Field in pairs(m_WithLayer(s_LayerOps, self.overrides)) do
				local s_Op = m_StructuralLeaf(l_Field)

				if s_Op ~= nil and s_Op.op == 'remove' then
					s_Structural = true
					break
				end
			end
		end

		if s_Structural then
			local s_Merged = m_WithLayer(s_LayerOps, self.overrides)

			for _, l_Field in pairs(p_Overrides) do
				local s_Path = m_OverridePath(l_Field)

				if s_LayerOps[s_Path] == nil then
					s_Merged[s_Path] = l_Field
				end
			end

			-- Warning, not Write: a re-clone is a notable event and this logger is class-gated.
			m_Logger:Warning((s_LeavesCopy and "Edit of another part" or "Structural edit") .. " on a built clone of '" .. tostring(self.name) ..
				"': re-cloning and replaying " .. tostring(GetLength(s_Merged)) .. " override(s)")

			self.internalBlueprint = nil
			self.overrides = {}
			GameObjectManager:DropInstanceCloneDC(self.guid)
			p_Overrides = s_Merged
		end
	end

	-- A FRESH clone is about to be built (no clone yet, or the one it had was dropped): the blueprint
	-- layer goes in under this object's own chains. This is how an instance spawned from the shared
	-- blueprint -- a new spawn, a project load, every instance rebuilt after Apply -- comes to carry
	-- a component that was Applied to Blueprint, without the SHARED container ever being written:
	-- both ways of writing it (in place, or replacing the root object) are measured client killers.
	-- An own override the layer now provides is dropped from the instance (it would be saved and
	-- replayed on top of the layer on the next load -- the component twice).
	local s_NeedsLayer = s_HasLayer and self.internalBlueprint == nil and
		GameObjectManager:GetInstanceClone(self.guid) == nil

	if s_NeedsLayer then
		for l_Path, _ in pairs(s_LayerOps) do
			if self.overrides ~= nil and self.overrides[l_Path] ~= nil then
				m_Logger:Write("'" .. tostring(self.name) .. "': instance override " .. l_Path ..
					" is now provided by the blueprint layer; dropping the instance copy")
				self.overrides[l_Path] = nil
			end
		end

		p_Overrides = m_WithLayer(s_LayerOps, p_Overrides)
	end

	-- Per-instance clone-on-first-edit (Unity prefab semantics). The FIRST EBX edit to an
	-- instance deep-clones its blueprint so the change isolates to THIS instance; sibling
	-- instances keep reading the shared prefab until they're edited too. The clone is
	-- registered on the GameObjectManager keyed by this object's editor-guid, so it SURVIVES
	-- the delete+respawn below (which recreates the GameObject and would otherwise reset
	-- internalBlueprint to the shared original — that's the "only the first edit sticks, every
	-- later one hits the original blueprint" bug). On respawn the create hook re-adopts the
	-- registered clone as internalBlueprint, so edits accumulate on the SAME clone.
	if not self.internalBlueprint then
		local s_Registered = GameObjectManager:GetInstanceClone(self.guid)

		if s_Registered ~= nil then
			self.internalBlueprint = s_Registered
		else
			local s_Shared = self.blueprintCtrRef:Get()
			-- DETERMINISTIC clone guid, derived from the editor guid (which is identical on both
			-- realms) rather than GenerateGuid(), which is random and therefore minted a DIFFERENT
			-- guid per realm — the concrete reason a networked spawn couldn't be resolved by the
			-- peer. With both realms holding a clone under the same guid, replication has a guid
			-- each side can resolve locally. GH #391 (G2).
			-- Copy only the path this edit touches, not the whole blueprint. DeepClone is DEEP:
			-- editing one light's colour copied ~236 containers including the entire render chain
			-- (StaticModelEntityData / CompositeMeshAsset / MeshLodGroup / RigidMeshAsset), each
			-- under a fresh guid. That is both the allocation cost behind bulk-edit failures and
			-- why a baked object referenced meshes the level had never seen.
			--
			-- DataContainerExt:DeepCopy already does exactly this and had no callers: it copies a
			-- child only if its guid is in the map, and does not descend into unlisted ones — so
			-- every container from the root down to the edited one must be listed, which is what
			-- CollectPathContainers gathers. Unlisted children stay SHARED with the stock
			-- blueprint, which is correct: they are unmodified and already registered.
			local s_PathGuids = m_PathGuids(s_Shared, self.guid, p_Overrides)

			-- Always clone ONLY the edited path.
			--
			-- d3d3200 routed needNetworkId blueprints through a full DeepClone, believing a
			-- vehicle's entity build needed to own its whole graph. Measured on Vehicles/BMP2/BMP2:
			-- that full clone copies 8,304 DataContainers before the engine dies -- 4,369
			-- SoundWaveVariation and 3,053 voice-over nodes, about 90% of it audio and dialogue
			-- data, to change one float on vehicleConfig. It is the same cost problem 2ad600f was
			-- written to solve (a light copying ~236 containers), two orders of magnitude worse.
			--
			-- The reason path-only appeared to crash the F18 -- the whole reason that heuristic was
			-- added -- was almost certainly the nil-elementType throw fixed in c3337f9: the copy
			-- threw, the caller read that as "clone failed", and fell back to editing the SHARED
			-- blueprint, which is what actually crashed. With that guard in place the cheap copy
			-- should serve both.
			local s_Ok, s_Clone = pcall(function()
				return g_DataContainerExt:DeepCopy(s_Shared, s_PathGuids)
			end)

			if s_Ok and s_Clone ~= nil and (s_Shared == nil or s_Clone.instanceGuid ~= s_Shared.instanceGuid) then
				self.internalBlueprint = s_Clone
				-- Pass the vanilla ROD along too: the respawn below rebuilds this GameObject as
				-- Custom and would otherwise drop it, leaving the baked level unable to exclude
				-- the original.
				local s_VanillaRef = nil

				if self.originalRef ~= nil then
					pcall(function() s_VanillaRef = self.originalRef:GetTable() end)
				end

				GameObjectManager:RegisterInstanceClone(self.guid, s_Clone, self.blueprintCtrRef:GetTable(), s_VanillaRef)
			else
				-- DIAGNOSTIC (logging only, no behaviour change): the comment below says
				-- "lazy-load / error" without distinguishing them, so report which it actually was.
				-- DeepClone/DeepCopy RETURN THE ORIGINAL when they bail on a lazy container, so a
				-- clone whose guid matches the source is a bail, not a throw -- and that is the
				-- case the success test above rejects.
				local s_Why = 'unknown'

				if not s_Ok then
					s_Why = 'threw: ' .. tostring(s_Clone)
				elseif s_Clone == nil then
					s_Why = 'returned nil'
				elseif s_Shared ~= nil and tostring(s_Clone.instanceGuid) == tostring(s_Shared.instanceGuid) then
					s_Why = 'returned the ORIGINAL (same guid) -- a bail, typically lazy-loaded'
				end

				local s_RootLazy, s_RootReadOnly = nil, nil
				pcall(function() s_RootLazy = s_Shared.isLazyLoaded end)
				pcall(function() s_RootReadOnly = s_Shared.isReadOnly end)

				m_Logger:Error("CLONE-DIAG '" .. tostring(self.name) .. "': " .. s_Why ..
					" | rootLazy=" .. tostring(s_RootLazy) ..
					" rootReadOnly=" .. tostring(s_RootReadOnly))

				-- Clone bailed (lazy-load / error). Fall back to editing the SHARED blueprint
				-- (old behavior: the edit leaks to all instances, but that beats doing nothing).
				-- No respawn needed here — Disable/Enable re-reads the shared DC we just wrote.
				-- LOUD, deliberately. This silently turned a per-instance edit into one that
				-- changes every instance of the blueprint, including ones spawned later, and the
				-- only way to notice was to trip over the side effects afterwards. A fallback that
				-- changes the MEANING of the user's action has to announce itself.
				m_Logger:Error("SHARED-EDIT FALLBACK: per-instance clone failed for '" ..
					tostring(self.name) .. "' (" .. tostring(s_Why) ..
					") -- this edit now affects ALL instances of this blueprint, including ones " ..
					"spawned later, and 'apply to blueprint' was never pressed")

				-- Surface it in the editor too; a server log nobody is tailing is not a warning.
				if SharedUtils:IsClientModule() then
					pcall(function()
						WebUI:ExecuteJS('if(window.editor&&window.editor.vext&&window.editor.vext.' ..
							'ShowMessage){window.editor.vext.ShowMessage(' ..
							'"Per-instance edit failed - this change affects ALL instances of ' ..
							tostring(self.name):gsub('"', '') .. '");}')
					end)
				end
				self.internalBlueprint = s_Shared
			end
		end
	end

	-- Track whether ANY field actually wrote. SetOverride returns no path when EBXManager:SetField
	-- could not descend the chain -- a malformed path, a nil node partway down, a refused
	-- reference. That must abort the re-instantiation below, because the CLONE is built from the
	-- SAME chain (CollectPathContainers walks it to decide which containers to copy): a chain that
	-- dead-ends yields a half-built clone, and handing that to CreateEntitiesFromBlueprint is a
	-- NATIVE crash that pcall cannot catch. Measured: one bad chain
	-- (`No instance passed: vehicleConfig`) took the whole dedicated server down a fraction of a
	-- second later.
	--
	-- This is the same protection the placeholder branch above already applies for the same two
	-- symptoms ("No instance passed" + "Spawning from clone failed: nil") -- generalised from
	-- "this object type can't be instantiated" to "this edit never landed, so there is nothing to
	-- rebuild from".
	-- Nothing to do, and not an error. SetOverrides gets called with an empty set on some paths
	-- (a re-instantiate after Apply has cleared the instance's overrides, for one), and reporting
	-- that as "no field applied" put an alarming line in the log describing a non-event.
	if (p_Overrides == nil or next(p_Overrides) == nil) and not s_ForceReclone then
		return true, ''
	end

	local s_AnyApplied = false

	for _, l_Entry in ipairs(m_InOrder(p_Overrides)) do
		local s_Ok, s_Path = self:SetOverride(l_Entry.field)

		if s_Ok and s_Path ~= nil and s_Path ~= '' then
			s_AnyApplied = true
		end
	end

	if not s_AnyApplied and not s_ForceReclone then
		-- Name the paths that failed. This used to say only that SOMETHING did not apply, which
		-- left "my edit does nothing" with no way to find out why -- reported from the field
		-- exactly that way. EBXManager logs the specific refusal per field; this ties them to the
		-- object and the chain the user actually touched.
		local s_Paths = {}

		for _, l_Field in pairs(p_Overrides) do
			s_Paths[#s_Paths + 1] = tostring(m_OverridePath(l_Field))
		end

		m_Logger:Error("SetOverrides: no field applied for '" .. tostring(self.name) ..
			"' (" .. table.concat(s_Paths, ', ') .. ") -- refusing to re-instantiate. Rebuilding " ..
			"from a chain that never resolved produces a half-built clone, which crashes the realm " ..
			"natively. The edit was NOT recorded; see the EBXManager line above for the field that " ..
			"could not be resolved.")

		self:SetField('overrides', self.overrides)

		return false, ''
	end

	self:SetField('overrides', self.overrides) -- Assigning to itself just to trigger the modified field.

	-- Make the edit visible on THIS instance. A per-instance clone needs a real respawn (the
	-- live entities were built from the shared DC and won't re-read the clone).
	--
	-- CLIENT-SIDE ONLY: the clone is a runtime DataContainer whose guid was minted locally
	-- (GenerateGuid) and is NOT registered in ResourceManager. Each realm deep-clones
	-- independently, so a networked / server-side spawn would replicate a blueprint guid the
	-- peer can't resolve → native crash (the server went down on the very first edit doing
	-- exactly this). So the client re-spawns the instance locally (non-networked) to render the
	-- change; the server just keeps the edit in its own clone + self.overrides for save/export.
	-- The shared-fallback path (clone bailed) keeps the cheap Disable/Enable on every realm.
	local s_Clone = GameObjectManager:GetInstanceClone(self.guid)

	-- Networked gameplay blueprints (vehicles) are REFRESHED, never rebuilt from their clone.
	--
	-- Measured in isolation, with no editor, WebUI or client involved -- a standalone mod that
	-- spawns Vehicles/BMP2/BMP2 directly (Admin/Mods/MakeWritableRepro):
	--
	--   write the SHARED blueprint, then spawn a fresh one   -> ok, entity bus returned
	--   spawn from a runtime CLONE (edited or not)           -> returns NIL, nothing spawned
	--   spawn from a clone a second time                     -> returns nil again, realm fine
	--   REGISTER the clone (ResourceManager:AddRegistry),
	--     root only or root + copied children, then spawn    -> CRASH, no Lua error, realm gone
	--
	-- So the rebuild cannot work for these, in either direction: an unregistered runtime clone is
	-- unresolvable and builds nothing, and making it resolvable is what kills the realm. That is
	-- the answer to the open question left in the comment below about whether replication expects
	-- the guid in ResourceManager -- it does, and putting it there faults.
	--
	-- Refreshing re-reads the DataContainer instead, which is safe and visibly applies the edit.
	--
	-- The trade, stated plainly: values the live entities read as they RUN take effect at once
	-- (a gravityModifier change flies the vehicle), while anything consumed only when an entity is
	-- BUILT waits for a level reload or a bake -- where injection happens at load time, which is
	-- the window in which custom blueprints are supported at all.
	--
	-- Static geometry is untouched and keeps rebuilding: bulk_edit_e2e stays 40/40.
	local s_PreferRefresh = false

	pcall(function()
		local s_SharedBp = self.blueprintCtrRef ~= nil and self.blueprintCtrRef:Get() or nil
		s_PreferRefresh = s_SharedBp ~= nil and s_SharedBp.needNetworkId == true
	end)

	-- Rebuilding a networked blueprint is only possible when a baked SHELL is available to act as
	-- the spawn root (docs/bake-pipeline.md §10); from a bare runtime clone the engine builds
	-- nothing. With a pool we rebuild and the edit shows immediately; without one we fall back to
	-- refreshing, where live-read fields still apply and build-time-only fields wait for a reload
	-- or a bake.
	if s_Clone ~= nil and s_PreferRefresh and not ShellPool:IsReady() then
		m_Logger:Write("Refreshing '" .. tostring(self.name) .. "' instead of rebuilding it: a " ..
			"networked blueprint cannot be rebuilt from anything produced at runtime.")

		-- A refresh alone shows nothing for these: the live entity reads the SHARED container while
		-- the edit lives in this instance's clone. Mirror the edit onto the shared blueprint so it
		-- is visible, temporarily -- VehiclePreview undoes it as soon as another object is
		-- previewed, the object is deleted, the level ends, or Apply runs. The saved data is
		-- untouched: the override stays per-instance and still bakes per-instance.
		if not VehiclePreview:Show(self) then
			self:Disable(true)
			self:Enable(true)
		end

	elseif s_Clone ~= nil then
		-- Re-instantiate on BOTH realms.
		--
		-- Each realm deep-clones independently and spawns its own copy NON-networked. The reason a
		-- NETWORKED spawn crashed the peer is specific and fixable: DeepClone is handed
		-- GenerateGuid(), which is RANDOM, so the two realms' clones carry DIFFERENT instance
		-- guids and neither side can resolve the other's. The server-side spawn itself is fine
		-- (verified).
		--
		-- NEXT STEP toward keeping real networking: derive the clone guid deterministically from
		-- the editor guid (identical on both realms) instead of GenerateGuid(), so both sides hold
		-- a clone under the SAME guid. Then a networked spawn may resolve locally on each peer.
		-- Unverified: whether replication resolves that guid per-peer or expects it in
		-- ResourceManager, which a runtime DC is not in. Probe before relying on it. GH #391.
		--
		-- Doing it on both realms is what keeps them consistent. Client-only re-instantiation
		-- left the client previewing a change the server had never applied, which silently
		-- desynced exactly the objects where it matters (capture points, vehicle spawners) —
		-- GH #391 (G2).
		--
		-- Trade-off, stated plainly: while edited, a needNetworkId object is running as a
		-- non-networked local copy on each realm. Both sides SHOW the same thing, but the engine
		-- is not replicating that entity's state until the level reloads and the override is
		-- re-applied from the save. Consistent-and-unreplicated beats desynced.
		GameObjectManager:RequestReinstantiate(self.guid, s_Clone)
	else
		self:Disable(true)
		self:Enable(true)
	end

	return true
end

--- A copy of this object's blueprint with its edits in it, for the level build only. The live object is
--- built from one already, except where nothing can be built: a placeholder, or an object whose edits still
--- wait for their turn. Those edits would be saved without a blueprint that has them, and the built level
--- would get the object unedited.
---@return DataContainer|nil copy, string|nil error
function GameObject:CopyBlueprintWithOverrides()
	local s_Shared = self.blueprintCtrRef:Get()

	if s_Shared == nil then
		return nil, 'its blueprint is not loaded'
	end

	local s_Overrides = m_WithLayer(m_LayerOps(self), self.overrides)

	local s_Ok, s_Copy = pcall(function()
		return g_DataContainerExt:DeepCopy(s_Shared, m_PathGuids(s_Shared, self.guid, s_Overrides))
	end)

	if not s_Ok or s_Copy == nil or tostring(s_Copy.instanceGuid) == tostring(s_Shared.instanceGuid) then
		return nil, 'its blueprint cannot be copied: ' .. tostring(s_Copy)
	end

	for _, l_Entry in ipairs(m_InOrder(s_Overrides)) do
		local s_Path = EBXManager:SetField(s_Copy, l_Entry.field, '')

		if s_Path == nil or s_Path == '' then
			return nil, 'the edit ' .. l_Entry.key .. ' does not fit its blueprint'
		end
	end

	return s_Copy
end

-- Compares an override leaf's new value against the base value it captured (oldValue). Handles
-- scalars and vector tables (x/y/z/w).

-- Applies a single edited field to this instance's (already-resolved) internalBlueprint and
-- records it in self.overrides. The live re-instantiation is driven once by SetOverrides after
-- the whole field loop, NOT per field.
function GameObject:SetOverride(p_Field)
	-- Never let a nil overrides table lose an edit. The constructor defaults it to {}, but any
	-- code path that assigns it from an optional source can put nil back (that was the bug at
	-- GameObjectManager's custom-spawn adoption). Indexing nil here throws, and a throw means the
	-- user's edit is silently dropped -- so self-heal rather than fail.
	if self.overrides == nil then
		self.overrides = {}
	end

	local s_Path = EBXManager:SetField(self.internalBlueprint, p_Field, '')

	-- A blueprint-LAYER op (see m_LayerOps) is applied to this instance's clone like any other
	-- chain, but it belongs to every instance of the blueprint, not to this object: never recorded
	-- here, so it is neither saved per instance nor shown as an instance override.
	if s_Path and p_Field.layer == 'blueprint' then
		return s_Path ~= '', s_Path
	end

	if s_Path then
		local s_Op = m_StructuralLeaf(p_Field)

		if m_IsRevertToBase(p_Field) or (s_Op ~= nil and s_Op.revert == true) then
			self.overrides[s_Path] = nil -- reverted to base: stop tracking it
		else
			self.overrides[s_Path] = p_Field
		end
	end

	return s_Path ~= '', s_Path
end

function GameObject:HasOverrides()
	if self.overrides then
		return GetLength(self.overrides) > 0
	end

	return false
end

return GameObject
