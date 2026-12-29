---@class NetworkedPrefabs
---The prefabs of the project, and the placed objects with their own blueprint (GameObject:SetOverrides), that have an object
---that the server sends to the players on its own, such as a map marker. The server names it by the network ids of its data,
---of its blueprint and of the reference that places the blueprint, so each client needs all of them before the server makes
---the object. RegisteredCopies gives them the ids: one record for each version of a prefab, one for each place of such a
---version, and one for each version of a placed object. A networked prefab of the game has ids, but the reference that
---places it needs one too when the prefab has property wires, because a wired Transform counts from it.
NetworkedPrefabs = class 'NetworkedPrefabs'

local EbxEdits = require '__shared/EbxEdits'

-- In seconds, because an object moves many times while an author drags it.
local SEND_MOVES_AFTER = 1

function NetworkedPrefabs:__init()
	self:Reset()

	Events:Subscribe('Level:Destroy', self, self.Reset)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
end

function NetworkedPrefabs:Reset()
	-- Guid of a reference -> { reference, record, object, prefab }, the last two are guids. A placed object with its own blueprint
	-- has { reference, record, object, edits, clone, copies } instead, the last two as from EbxEdits.ClonePath.
	self.m_Places = {}
	-- Guid of an object -> the places of its own blueprints, the oldest first
	self.m_Versions = {}
	-- Guid of an object -> the one of these places that has its current records
	self.m_Current = {}
	-- Guid of an object -> the place that it was last made with
	self.m_PlacedAs = {}
	-- What the server sent for these places: { gameEntity, place }, until the object is there too.
	self.m_Received = {}
	-- Server: guid of a prefab or a reference -> why it has no network id
	self.m_Refused = {}
	-- Server: the records whose objects moved, and the seconds until the clients that join later get them
	self.m_IsMoved = {}
	self.m_SendIn = nil
end

local function Upper(p_Guid)
	return tostring(p_Guid):upper()
end

local function m_ReferenceGuid(p_Object, p_Prefab)
	return EbxEdits.DeriveGuid(Upper(p_Object) .. '/' .. Upper(p_Prefab))
end

-- ---------------------------------------------------------------------------------------------
-- Records of RegisteredCopies

---@return boolean|nil ok, string|nil why
function NetworkedPrefabs:Make(p_Record)
	if p_Record.op == 'prefab' then
		return AssetFactory:Materialize(p_Record.recipe)
	elseif p_Record.op == 'object' then
		return self:MakeObject(p_Record)
	end

	local s_Prefab = p_Record.blueprint and EbxEdits.Find(p_Record.blueprint) or AssetFactory:GetBuilt(p_Record.prefab)

	if s_Prefab == nil then
		return nil, 'The prefab is missing.'
	end

	if self.m_Places[p_Record.guid] == nil then
		local s_Reference = RegisteredCopies:FindHeld(p_Record.guid) or ReferenceObjectData(Guid(p_Record.guid))
		s_Reference.blueprint = s_Prefab
		s_Reference.blueprintTransform = AssetFactory.TableToTransform(p_Record.transform)
		self.m_Places[p_Record.guid] = { reference = s_Reference, record = p_Record, object = p_Record.object, prefab = p_Record.prefab }
	end

	return true
end

---Makes the own blueprint of a placed object as EbxEdits.ClonePath does. The server has it already.
---@return boolean|nil ok, string|nil why
function NetworkedPrefabs:MakeObject(p_Record)
	-- After a reload of the scripts the server makes each blueprint again, as a new record.
	if self.m_Places[p_Record.guid] ~= nil or RegisteredCopies:FindHeld(p_Record.guid) ~= nil then
		return true
	end

	local s_Blueprint = EbxEdits.Find(p_Record.blueprint)

	if s_Blueprint == nil then
		return nil, 'The blueprint of an object is missing.'
	end

	local s_Clone, s_Copies = EbxEdits.ClonePath(s_Blueprint, p_Record.edits, Guid(p_Record.object))

	if s_Clone == nil then
		return nil, 'The blueprint of an object can\'t be copied.'
	end

	self:AddObject(p_Record, s_Clone, s_Copies)

	-- The object can be there before this record, without what the server sends.
	local s_GameObject = GameObjectManager:GetGameObject(p_Record.object)

	if s_GameObject ~= nil and EbxEdits.SameValue(s_GameObject:RecordList(), p_Record.edits) then
		s_GameObject:SetOverrides(nil, true)
	end

	return true
end

---@param p_Copies table<string, DataContainer>
local function m_SetNeedsNetworkId(p_Copies)
	for _, l_Copy in pairs(p_Copies) do
		if l_Copy:Is('Blueprint') then
			l_Copy.needNetworkId = true
		end
	end
end

function NetworkedPrefabs:AddObject(p_Record, p_Clone, p_Copies)
	m_SetNeedsNetworkId(p_Copies)

	local s_Reference = ReferenceObjectData(Guid(p_Record.guid))
	s_Reference.blueprint = p_Clone
	s_Reference.blueprintTransform = AssetFactory.TableToTransform(p_Record.transform)
	local s_Place = { reference = s_Reference, record = p_Record, object = p_Record.object, edits = p_Record.edits, clone = p_Clone,
		copies = p_Copies }

	self.m_Places[p_Record.guid] = s_Place
	self.m_Versions[p_Record.object] = self.m_Versions[p_Record.object] or {}
	table.insert(self.m_Versions[p_Record.object], s_Place)

	return s_Place
end

---@return DataContainer[] containers that a record made, in the order of their network ids
function NetworkedPrefabs:ContainersOf(p_Record)
	if p_Record.op == 'object' then
		local s_Place = self.m_Places[p_Record.guid]
		local s_Containers = { s_Place.reference }
		local s_Guids = {}

		for l_Guid in pairs(s_Place.copies) do
			table.insert(s_Guids, l_Guid)
		end

		table.sort(s_Guids)

		for _, l_Guid in ipairs(s_Guids) do
			table.insert(s_Containers, s_Place.copies[l_Guid])
		end

		return s_Containers
	elseif p_Record.op == 'reference' then
		return { self.m_Places[p_Record.guid].reference }
	elseif p_Record.op ~= 'prefab' then
		return {}
	end

	local s_Prefab = AssetFactory:GetBuilt(p_Record.guid)
	local s_Containers = { s_Prefab }

	for _, l_Member in ipairs(s_Prefab.objects) do
		table.insert(s_Containers, l_Member)
	end

	return s_Containers
end

---The place of an object whose own blueprint has network ids and was made with these records, or nil.
function NetworkedPrefabs:FindObject(p_Object, p_Edits)
	local s_Versions = self.m_Versions[Upper(p_Object)] or {}

	for i = #s_Versions, 1, -1 do
		if EbxEdits.SameValue(s_Versions[i].edits, p_Edits) then
			return s_Versions[i]
		end
	end

	return nil
end

---@param p_Place table|nil the place with the current records of an object, nil when its own blueprint is not networked
function NetworkedPrefabs:SetCurrent(p_Object, p_Place)
	self.m_Current[Upper(p_Object)] = p_Place
end

---The place of an object with this blueprint, or nil when the blueprint is not networked.
function NetworkedPrefabs:PlaceOf(p_Object, p_Blueprint)
	-- An own blueprint has the guid of its object.
	if Upper(p_Blueprint.instanceGuid) == Upper(p_Object) then
		return self.m_Current[Upper(p_Object)]
	end

	return self.m_Places[m_ReferenceGuid(p_Object, p_Blueprint.instanceGuid)]
end

---Remembers that an object is made again now.
---@return ReferenceObjectData|nil reference that places it, nil when it is not networked
function NetworkedPrefabs:Place(p_Object, p_Blueprint)
	local s_Place = self:PlaceOf(p_Object, p_Blueprint)
	self.m_PlacedAs[Upper(p_Object)] = s_Place

	return s_Place and s_Place.reference
end

-- ---------------------------------------------------------------------------------------------
-- Server

---The networked prefabs that a spawn places: { object, prefab, transform }, itself and the parts below it. One of the game
---also has blueprint.
local function m_PlacesOf(p_Data)
	local s_Places = {}

	local function Add(p_Part)
		local s_Name = AssetParts:AssetOf(p_Part)
		local s_Recipe = s_Name and AssetFactory:GetRecipe(s_Name)
		local s_Prefab, s_Blueprint

		if p_Part.isDeleted then
			return
		elseif s_Recipe then
			s_Prefab = AssetFactory:Materialize(s_Recipe)
		else
			s_Prefab = CtrRef(p_Part.blueprintCtrRef):Get()

			if s_Prefab == nil or not s_Prefab.needNetworkId or Placeholders:IsPlaceholderBlueprint(s_Prefab.name) or
				not GameObjectManager.HasWiredPlaces(s_Prefab) then
				return
			end

			s_Blueprint = EbxEdits.Reference(s_Prefab)
		end

		if s_Prefab and s_Prefab.needNetworkId then
			table.insert(s_Places, { object = Upper(p_Part.guid), prefab = Upper(s_Prefab.instanceGuid), blueprint = s_Blueprint,
				transform = AssetFactory.TransformToTable(AssetParts.AsTransform(p_Part.transform)) })
		end
	end

	Add(p_Data)

	for _, l_Part in ipairs(AssetParts:SpawnsOf(p_Data)) do
		Add(l_Part)
	end

	return s_Places
end

---Gives what a command places its network ids.
---@return boolean isWaiting true until every client has them
function NetworkedPrefabs:HoldsSpawn(p_Command)
	if p_Command.type ~= CommandActionType.SpawnGameObjectCommand and
		p_Command.type ~= CommandActionType.UndeleteGameObjectCommand then
		return false
	end

	local s_Places = m_PlacesOf(p_Command.gameObjectTransferData)

	if #s_Places == 0 then
		return false
	end

	for _, l_Place in ipairs(s_Places) do
		local s_Guid = m_ReferenceGuid(l_Place.object, l_Place.prefab)
		local s_Ok, s_Why = true, nil

		if l_Place.blueprint == nil and not RegisteredCopies:Has(l_Place.prefab) then
			s_Ok, s_Why = RegisteredCopies:Make({ { op = 'prefab', guid = l_Place.prefab,
				recipe = AssetFactory:RecipeOfBuilt(l_Place.prefab) } })
		end

		if s_Ok and not RegisteredCopies:Has(s_Guid) then
			s_Ok, s_Why = RegisteredCopies:Make({ { op = 'reference', guid = s_Guid, object = l_Place.object, prefab = l_Place.prefab,
				blueprint = l_Place.blueprint, transform = l_Place.transform } })
		end

		self.m_Refused[s_Guid] = s_Why
	end

	local s_Refusal, s_IsFinal = RegisteredCopies:Refusal(true)

	return s_Refusal ~= nil and not s_IsFinal
end

---Gives the own blueprint of a placed object its network ids, if it needs them.
---@param p_Object GameObject
---@param p_Edits table[] the records that it was made with
---@return table|nil place, string|nil why it cannot have them
function NetworkedPrefabs:RegisterObject(p_Object, p_Clone, p_Copies, p_Edits)
	local s_IsNetworked = false

	for _, l_Edit in ipairs(p_Edits) do
		s_IsNetworked = s_IsNetworked or l_Edit.op == 'add' and GraphTypes:IsNetworked(l_Edit.element.type)
	end

	if not s_IsNetworked then
		return nil
	end

	local s_Record = { op = 'object', guid = Upper(MathUtils:RandomGuid()), object = Upper(p_Object.guid),
		blueprint = EbxEdits.Reference(p_Object.blueprintCtrRef:Get()), edits = p_Edits,
		transform = AssetFactory.TransformToTable(p_Object.transform) }

	local s_Place = self:AddObject(s_Record, p_Clone, p_Copies)
	local s_Ok, s_Why = RegisteredCopies:Make({ s_Record })

	if not s_Ok then
		self.m_Places[s_Record.guid] = nil
		table.remove(self.m_Versions[s_Record.object])

		return nil, s_Why
	end

	return s_Place
end

---True until every client has the network ids of an own blueprint. A client that could not make them would lose the game, so
---the object also waits for that client to leave.
function NetworkedPrefabs:IsWaitingFor(p_Object, p_Clone)
	return self:PlaceOf(p_Object, p_Clone) ~= nil and RegisteredCopies:Refusal(true) ~= nil
end

---Keeps the place of an object for the clients that join later. A client takes the place of some types, such as a capture
---point, from the reference.
function NetworkedPrefabs:OnMoved(p_Object, p_Transform)
	local s_Place = self.m_PlacedAs[Upper(p_Object)]
	local s_Transform = AssetFactory.TransformToTable(p_Transform)

	if s_Place ~= nil and not EbxEdits.SameValue(s_Place.record.transform, s_Transform) then
		s_Place.record.transform = s_Transform
		self.m_IsMoved[s_Place.record] = true
		self.m_SendIn = SEND_MOVES_AFTER
	end
end

---Why a spawn cannot place its networked prefabs, or nil.
---@return string|nil why
function NetworkedPrefabs:Problem(p_Data)
	local s_Places = m_PlacesOf(p_Data)

	for _, l_Place in ipairs(s_Places) do
		local s_Why = self.m_Refused[m_ReferenceGuid(l_Place.object, l_Place.prefab)]

		if s_Why ~= nil then
			return s_Why
		end
	end

	return #s_Places > 0 and RegisteredCopies:Refusal(true) or nil
end

-- ---------------------------------------------------------------------------------------------
-- Client

---Takes an entity that the server sent, if it is in a prefab of the project or in an object with its own blueprint.
---@param p_GameEntity GameEntity
---@param p_Bus EntityBus|nil
---@return boolean isTaken
function NetworkedPrefabs:Take(p_GameEntity, p_Bus)
	local s_Reference = p_Bus and p_Bus.parentRepresentative
	local s_Place = s_Reference and self.m_Places[Upper(s_Reference.instanceGuid)]

	if s_Place == nil then
		return false
	end

	-- Now, because the server can move it before its object is there. In a listen server the game made it with the reference of
	-- the server part, which can be at another place than the one here.
	if p_GameEntity.entity:Is('SpatialEntity') then
		p_GameEntity:SetSpatial(SpatialEntity(p_GameEntity.entity), ReferenceObjectData(s_Reference).blueprintTransform)
	end

	table.insert(self.m_Received, { gameEntity = p_GameEntity, place = s_Place })

	return true
end

function NetworkedPrefabs:OnEngineUpdate(p_DeltaTime)
	if SharedUtils:IsServerModule() then
		-- One entry for all that was placed since the last frame.
		RegisteredCopies:Flush()
	end

	if self.m_SendIn ~= nil then
		self.m_SendIn = self.m_SendIn - p_DeltaTime

		if self.m_SendIn <= 0 then
			RegisteredCopies:SendChanged(self.m_IsMoved)
			self.m_IsMoved = {}
			self.m_SendIn = nil
		end
	end

	self:GiveReceived()
end

---Gives each object what the server sent for it.
function NetworkedPrefabs:GiveReceived()
	if #self.m_Received == 0 then
		return
	end

	local s_Waiting = {}

	for _, l_Received in ipairs(self.m_Received) do
		local s_GameObject = GameObjectManager:GetGameObject(l_Received.place.object)

		if l_Received.gameEntity.entity == nil then
			-- The server took it back.
		elseif s_GameObject ~= nil and self.m_PlacedAs[l_Received.place.object] == l_Received.place then
			GameObjectManager:AddReceivedEntity(s_GameObject, l_Received.gameEntity)
		else
			table.insert(s_Waiting, l_Received)
		end
	end

	self.m_Received = s_Waiting
end

NetworkedPrefabs = NetworkedPrefabs()

return NetworkedPrefabs
