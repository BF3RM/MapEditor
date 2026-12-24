---@class AssetParts
---The parts of a placed asset. A part is an object of its own below the asset, unless a wire of the asset ends at it
---(AssetFactory:OwnKeys). The spawn of an asset carries only the local changes of its parts. Every realm takes the other
---parts from the recipe.
---
---The guid of a part is the guid of its asset with an offset from the key of the member. So a part keeps its guid when the
---asset gets a new version, and a copy of the asset has copies of its parts (GameObjectTransferData.copy).
AssetParts = class 'AssetParts'

local EbxEdits = require '__shared/EbxEdits'

local STATE_FIELDS = { 'name', 'variation', 'isEnabled' }
local GUID_GROUPS = '^(%x+)%-(%x+)%-(%x+)%-(%x+)%-(%x+)$'

function AssetParts:__init()
	-- asset name and member key -> offset
	self.m_Offsets = {}
	self:Reset()

	Events:Subscribe('Level:Destroy', self, self.Reset)
end

function AssetParts:Reset()
	-- Version guid (upper) -> the recipes, by name, that this version of an asset was used with.
	self.m_RecipesOfVersion = {}
	-- Version guid (upper) -> offset of each part that is an object of its own -> its key
	self.m_OwnOffsets = {}
end

local function Upper(p_Guid)
	return tostring(p_Guid):upper()
end

local function AsTransform(p_Transform)
	return type(p_Transform) == 'table' and AssetFactory.TableToTransform(p_Transform) or p_Transform
end

---The guid of the part at an offset (OffsetIn) from an object. The first group is the same in both. It tells who made the object.
local function PartAt(p_Guid, p_Offset)
	local s_First, s_A2, s_A3, s_A4, s_A5 = Upper(p_Guid):match(GUID_GROUPS)
	local _, s_B2, s_B3, s_B4, s_B5 = Upper(p_Offset):match(GUID_GROUPS)

	return string.format('%s-%04X-%04X-%04X-%012X', s_First, tonumber(s_A2, 16) ~ tonumber(s_B2, 16),
		tonumber(s_A3, 16) ~ tonumber(s_B3, 16), tonumber(s_A4, 16) ~ tonumber(s_B4, 16),
		tonumber(s_A5, 16) ~ tonumber(s_B5, 16))
end

local function OffsetIn(p_Guid, p_PartGuid)
	return '00000000' .. PartAt(p_Guid, p_PartGuid):sub(9)
end

---The guid of the part that the member p_Key of an asset makes in the placed asset p_Guid.
function AssetParts:PartGuid(p_Guid, p_AssetName, p_Key)
	local s_Path = p_AssetName .. '/' .. Upper(p_Key)

	if self.m_Offsets[s_Path] == nil then
		self.m_Offsets[s_Path] = EbxEdits.DeriveGuid('mapeditor-asset-part/' .. s_Path)
	end

	return PartAt(p_Guid, self.m_Offsets[s_Path])
end

---Whether p_Guid is a part of a stock blueprint that p_OwnerGuid placed, at any depth. GenerateChildGuid puts the same
---small number into three groups of the guid, and the offset of an asset's member does not.
local function IsInside(p_Guid, p_OwnerGuid)
	local s_Second, s_Third, s_Fourth = OffsetIn(p_OwnerGuid, p_Guid):match('^%x+%-(%x+)%-(%x+)%-(%x+)')

	return s_Second == s_Third and s_Third == s_Fourth and Upper(p_Guid):sub(1, 8) == Upper(p_OwnerGuid):sub(1, 8)
end

local function ReferenceTo(p_Recipe)
	return { instanceGuid = Upper(p_Recipe.guid), partitionGuid = AssetFactory.PartitionGuidOf(p_Recipe.name),
		name = ASSET_NAME_PREFIX .. p_Recipe.name, typeName = 'SpatialPrefabBlueprint' }
end

local function BlueprintOf(p_Member, p_Recipes)
	local s_Asset = p_Member.blueprint.asset

	if s_Asset == nil then
		return p_Member.blueprint
	end

	return p_Recipes[s_Asset] and ReferenceTo(p_Recipes[s_Asset])
end

---The parts that a recipe gives a placed asset, outer ones first. place is relative to the parent.
---@param p_Recipes table<string, table> the recipes by name
function AssetParts:Expand(p_Guid, p_Recipe, p_Recipes, p_Out)
	local s_Out = p_Out or { list = {}, byGuid = {} }
	local s_Members, s_Connections = AssetFactory:Effective(p_Recipe, 0, p_Recipes)
	local s_OwnKeys = AssetFactory:OwnKeys(s_Members or {}, s_Connections or {})

	local function Add(p_Part)
		table.insert(s_Out.list, p_Part)
		s_Out.byGuid[p_Part.guid] = p_Part
	end

	for _, l_Member in ipairs(s_Members or {}) do
		local s_Blueprint = l_Member.typeName == 'ReferenceObjectData' and l_Member.blueprint and
			BlueprintOf(l_Member, p_Recipes)

		if s_Blueprint then
			local s_Guid = self:PartGuid(p_Guid, p_Recipe.name, l_Member.key)

			Add({
				guid = s_Guid,
				parent = Upper(p_Guid),
				isOwn = s_OwnKeys[Upper(l_Member.key)] == true,
				place = AsTransform(l_Member.transform) or LinearTransform(),
				blueprint = s_Blueprint,
				name = l_Member.label or s_Blueprint.name,
				variation = l_Member.variation or 0,
				isEnabled = l_Member.isEnabled ~= false,
				overrides = l_Member.overrides or {}
			})

			if l_Member.blueprint.asset ~= nil then
				self:Expand(s_Guid, p_Recipes[l_Member.blueprint.asset], p_Recipes, s_Out)
			end

			for _, l_Change in ipairs(l_Member.parts or {}) do
				local s_PartGuid = PartAt(s_Guid, l_Change.offset)
				local s_Part = s_Out.byGuid[s_PartGuid]

				if s_Part ~= nil then
					self:Apply(s_Part, l_Change)
				elseif l_Change.blueprint ~= nil or l_Change.isDeleted then
					Add(self:Apply({ guid = s_PartGuid, parent = PartAt(s_Guid, l_Change.parent),
						anchor = PartAt(s_Guid, l_Change.anchor), blueprint = l_Change.blueprint, isOwn = true,
						isInBlueprint = true, isEnabled = true, overrides = {} }, l_Change))
				end
			end
		end
	end

	return s_Out
end

---The state of a live or saved part, as Difference compares it.
local function PartState(p_Part, p_AnchorTransform, p_IsHidden)
	local s_State = {
		name = p_Part.name,
		variation = p_Part.variation,
		isEnabled = p_Part.isEnabled,
		overrides = p_Part.overrides,
		place = ToLocal(AsTransform(p_Part.transform), p_AnchorTransform)
	}

	-- The parts of a hidden asset are hidden with it.
	if p_IsHidden then
		s_State.isEnabled = nil
	end

	return s_State
end

---The changes that turn the part p_From into p_To, or nil without any. Both hold place, name, variation, isEnabled and
---overrides. A record that p_To does not have is false.
local function Difference(p_From, p_To)
	local s_Change = {}

	for _, l_Field in ipairs(STATE_FIELDS) do
		if p_To[l_Field] ~= nil and p_To[l_Field] ~= p_From[l_Field] then
			s_Change[l_Field] = p_To[l_Field]
		end
	end

	if p_From.isDeleted then
		s_Change.isDeleted = false
	end

	if not GameObject.IsSameTransform(p_From.place, p_To.place) then
		s_Change.place = p_To.place
	end

	local s_Records = {}
	local s_To = GameObject.CanonicalOverrides(p_To.overrides or {})
	local s_From = GameObject.CanonicalOverrides(p_From.overrides or {})

	for l_Id, l_Record in pairs(s_To) do
		if s_From[l_Id] == nil or not EbxEdits.SameValue(s_From[l_Id].value, l_Record.value) then
			s_Records[l_Id] = l_Record
		end
	end

	for l_Id, _ in pairs(s_From) do
		if s_To[l_Id] == nil then
			s_Records[l_Id] = false
		end
	end

	if next(s_Records) ~= nil then
		s_Change.overrides = s_Records
	end

	return next(s_Change) ~= nil and s_Change or nil
end

---Writes a change (Difference) into a part.
function AssetParts:Apply(p_Part, p_Change)
	for _, l_Field in ipairs(STATE_FIELDS) do
		if p_Change[l_Field] ~= nil then
			p_Part[l_Field] = p_Change[l_Field]
		end
	end

	if p_Change.isDeleted ~= nil then
		p_Part.isDeleted = p_Change.isDeleted
	end

	p_Part.place = AsTransform(p_Change.place) or p_Part.place

	if p_Change.overrides ~= nil then
		p_Part.overrides = GameObject.CanonicalOverrides(p_Part.overrides)

		for l_Id, l_Record in pairs(p_Change.overrides) do
			p_Part.overrides[l_Id] = l_Record or nil
		end
	end

	return p_Part
end

---The transfer data of a part at p_Transform.
local function TransferOf(p_Part, p_ParentBlueprint, p_Transform)
	return {
		guid = p_Part.guid,
		name = p_Part.name,
		blueprintCtrRef = p_Part.blueprint,
		parentData = {
			guid = p_Part.parent,
			typeName = p_ParentBlueprint.typeName,
			primaryInstanceGuid = p_ParentBlueprint.instanceGuid,
			partitionGuid = p_ParentBlueprint.partitionGuid
		},
		transform = p_Transform,
		variation = p_Part.variation,
		isEnabled = p_Part.isEnabled,
		isDeleted = p_Part.isDeleted == true,
		overrides = p_Part.overrides,
		origin = GameObjectOriginType.Custom
	}
end

---The name of the asset that a transfer data places, or nil.
function AssetParts:AssetOf(p_Data)
	return p_Data.blueprintCtrRef ~= nil and AssetFactory:AssetNameOf(p_Data.blueprintCtrRef.instanceGuid) or nil
end

---How many objects a transfer data makes: itself and the parts of its asset.
function AssetParts:CountObjects(p_Data)
	local s_Name = p_Data and self:AssetOf(p_Data)
	local s_Recipe = s_Name and AssetFactory:GetRecipe(s_Name)

	return s_Recipe and 1 + #self:Expand(p_Data.guid, s_Recipe, AssetFactory.m_Recipes).list or 1
end

---Remembers the recipes that the current version of each asset is used with, before one of them changes.
---@param p_Recipes table<string, table> a copy of the recipes by name, which nobody changes any more
function AssetParts:KeepRecipes(p_Recipes)
	for _, l_Recipe in pairs(p_Recipes) do
		self.m_RecipesOfVersion[Upper(l_Recipe.guid)] = p_Recipes
	end
end

---The transfer data of a placed object with a new guid. Its parts get the guids that go with it.
function AssetParts:Renew(p_Data, p_Guid)
	local s_Old = p_Data.guid
	p_Data.guid = Upper(p_Guid)

	for _, l_Part in ipairs(p_Data.parts or {}) do
		l_Part.guid = PartAt(p_Guid, OffsetIn(s_Old, l_Part.guid))
		l_Part.parentData.guid = PartAt(p_Guid, OffsetIn(s_Old, l_Part.parentData.guid))
	end

	return p_Data
end

---Puts the saved parts of each placed asset into its parts, where Update finds them.
---@param p_Objects table[] saved objects
---@return table[] objects those that are no part of a placed asset
function AssetParts:GatherSaved(p_Objects)
	local s_ByGuid = {}

	for _, l_Object in ipairs(p_Objects) do
		s_ByGuid[Upper(l_Object.guid)] = l_Object
	end

	local function ParentOf(p_Object)
		return p_Object.parentData and s_ByGuid[Upper(p_Object.parentData.guid)]
	end

	local function RootOf(p_Object)
		local s_Root = nil

		while p_Object ~= nil do
			if p_Object.origin == GameObjectOriginType.Custom and self:AssetOf(p_Object) ~= nil then
				s_Root = p_Object
			end

			p_Object = ParentOf(p_Object)
		end

		return s_Root
	end

	local s_KeysOfVersion = {}

	local function KeyOf(p_Object, p_Parent, p_Asset)
		local s_Version = Upper(p_Parent.blueprintCtrRef.instanceGuid)
		s_KeysOfVersion[s_Version] = s_KeysOfVersion[s_Version] or self:KeysInVersion(p_Asset, s_Version)

		return s_KeysOfVersion[s_Version][Upper(p_Object.originalRef.instanceGuid)]
	end

	-- The first projects with assets have the parts under guids by their order. The reference tells the member.
	local s_Guids = {}

	local function GuidOf(p_Object)
		local s_Guid = Upper(p_Object.guid)
		local s_Parent = ParentOf(p_Object)

		if s_Guids[s_Guid] == nil then
			local s_Asset = s_Parent and self:AssetOf(s_Parent)
			local s_Key = s_Asset and p_Object.originalRef and KeyOf(p_Object, s_Parent, s_Asset)

			if s_Parent == nil then
				s_Guids[s_Guid] = s_Guid
			elseif s_Key then
				s_Guids[s_Guid] = self:PartGuid(GuidOf(s_Parent), s_Asset, s_Key)
			else
				s_Guids[s_Guid] = PartAt(GuidOf(s_Parent), OffsetIn(s_Parent.guid, s_Guid))
			end
		end

		return s_Guids[s_Guid]
	end

	local s_Out = {}

	for _, l_Object in ipairs(p_Objects) do
		local s_Root = RootOf(l_Object)

		if s_Root == nil or s_Root == l_Object then
			table.insert(s_Out, l_Object)
		elseif l_Object.origin == GameObjectOriginType.Custom or l_Object.isDeleted then
			local s_Part = AssetFactory.ShallowCopy(l_Object)
			s_Part.guid = GuidOf(l_Object)
			s_Part.parentData = AssetFactory.ShallowCopy(l_Object.parentData)
			s_Part.parentData.guid = GuidOf(ParentOf(l_Object))
			s_Part.isEnabled = l_Object.isEnabled ~= false
			s_Part.variation = l_Object.variation or 0

			s_Root.parts = s_Root.parts or {}
			table.insert(s_Root.parts, s_Part)
		end
	end

	return s_Out
end

---The keys of the members of a version of an asset, by the guids that the members have in it.
---@return table<string, string>
function AssetParts:KeysInVersion(p_AssetName, p_Version)
	local s_Recipes = self.m_RecipesOfVersion[Upper(p_Version)] or AssetFactory.m_Recipes
	local s_Keys = {}

	for _, l_Member in ipairs(s_Recipes[p_AssetName] and AssetFactory:Effective(s_Recipes[p_AssetName], 0, s_Recipes) or {}) do
		s_Keys[Upper(AssetFactory.MemberGuid(p_Version, l_Member.key))] = l_Member.key
	end

	return s_Keys
end

---Moves the transfer data of a placed asset to the current version. Its parts become the local changes only: the parts that
---differ from the version that it was placed with, and the objects that the asset does not have. Each change stays on top of
---the new version.
---@param p_Data table transfer data with parts
---@return table report unwired: the changed parts at which a wire ends now, which are objects of their own and do not get
---the wire. removed: the changed parts that the asset does not have any more. Names of the parts.
function AssetParts:Update(p_Data)
	local s_Report = { unwired = {}, removed = {} }
	local s_Name = self:AssetOf(p_Data)
	local s_Recipe = s_Name and AssetFactory:GetRecipe(s_Name)

	if s_Recipe == nil then
		return s_Report
	end

	local s_Root = Upper(p_Data.guid)
	local s_Version = Upper(p_Data.blueprintCtrRef.instanceGuid)
	local s_IsCurrent = s_Version == Upper(s_Recipe.guid)
	local s_OldRecipes = not s_IsCurrent and self.m_RecipesOfVersion[s_Version] or AssetFactory.m_Recipes
	local s_New = self:Expand(s_Root, s_Recipe, AssetFactory.m_Recipes)
	local s_Old = s_OldRecipes == AssetFactory.m_Recipes and s_New or self:Expand(s_Root, s_OldRecipes[s_Name], s_OldRecipes)

	local s_Given = {}

	for _, l_Part in ipairs(p_Data.parts or {}) do
		s_Given[Upper(l_Part.guid)] = l_Part
	end

	local s_RootTransform = AsTransform(p_Data.transform)
	local s_WorldBefore = { [s_Root] = s_RootTransform }
	local s_World = { [s_Root] = s_RootTransform }
	-- The parts that the placed asset has in the new version, by guid.
	local s_Now = { [s_Root] = { blueprint = p_Data.blueprintCtrRef } }

	local function WorldBefore(p_Guid)
		if s_WorldBefore[p_Guid] == nil then
			local s_Part = s_Given[p_Guid]
			local s_OldPart = s_Old.byGuid[p_Guid]

			if s_Part ~= nil then
				s_WorldBefore[p_Guid] = AsTransform(s_Part.transform)
			elseif s_OldPart ~= nil then
				s_WorldBefore[p_Guid] = ToWorld(s_OldPart.place, WorldBefore(s_OldPart.anchor or s_OldPart.parent) or s_RootTransform)
			end
		end

		return s_WorldBefore[p_Guid]
	end

	local function World(p_Guid)
		if s_World[p_Guid] == nil then
			local s_Part = s_Now[p_Guid]
			s_World[p_Guid] = ToWorld(s_Part.place, World(s_Part.anchor or s_Part.parent))
		end

		return s_World[p_Guid]
	end

	local s_Out = {}

	for _, l_Part in ipairs(s_New.list) do
		local s_Anchor = l_Part.anchor or l_Part.parent
		local s_Part = s_Given[l_Part.guid]
		local s_OldPart = s_Old.byGuid[l_Part.guid]

		if s_Now[s_Anchor] ~= nil then
			local s_Merged = l_Part
			local s_Change = nil

			if s_Part ~= nil and s_Part.isDeleted then
				if not l_Part.isDeleted then
					s_Change = { isDeleted = true }
				end
			elseif s_Part ~= nil then
				s_Change = Difference(s_OldPart or l_Part, PartState(s_Part, WorldBefore(s_Anchor), p_Data.isEnabled == false))
			end

			if s_Change ~= nil then
				s_Merged = self:Apply(AssetFactory.ShallowCopy(l_Part), s_Change)
			end

			if not s_Merged.isDeleted then
				s_Now[l_Part.guid] = s_Merged
			end

			if s_Change ~= nil then
				local s_Transfer = TransferOf(s_Merged, (s_Now[l_Part.parent] or {}).blueprint or {},
					ToWorld(s_Merged.place, World(s_Anchor)))
				s_Transfer.timeStamp = s_Part.timeStamp
				table.insert(s_Out, s_Transfer)

				if not l_Part.isOwn and not s_Merged.isDeleted and s_OldPart ~= nil and s_OldPart.isOwn then
					table.insert(s_Report.unwired, s_Merged.name)
				end
			end
		end
	end

	-- The objects below the asset that are not in the recipe: what the author put there, and changed parts of a stock
	-- blueprint. Their parent can be an unchanged part of that blueprint, which the data does not hold.
	for _, l_Part in ipairs(p_Data.parts or {}) do
		local s_Guid = Upper(l_Part.guid)

		if s_New.byGuid[s_Guid] == nil then
			local s_OldPart = s_Old.byGuid[s_Guid]

			if s_OldPart ~= nil then
				if not s_OldPart.isInBlueprint and not l_Part.isDeleted and
					Difference(s_OldPart, PartState(l_Part, WorldBefore(s_OldPart.parent), p_Data.isEnabled == false)) ~= nil then
					table.insert(s_Report.removed, l_Part.name)
				end
			else
				local s_Anchor = self:AnchorOf(l_Part, s_Now, s_Given, s_Old)

				if s_Anchor ~= nil then
					l_Part.transform = ToWorld(ToLocal(AsTransform(l_Part.transform), WorldBefore(s_Anchor)), World(s_Anchor))
					s_World[s_Guid] = l_Part.transform
					s_Now[s_Guid] = l_Part
					table.insert(s_Out, l_Part)
				end
			end
		end
	end

	p_Data.overrides = AssetFactory:CurrentRecords(p_Data.overrides, s_Version)
	p_Data.blueprintCtrRef = ReferenceTo(s_Recipe)
	p_Data.parts = s_Out

	return s_Report
end

---The nearest object above a part that p_Known has: its parent, or the part of the asset whose blueprint holds it.
---Nil when that part went away.
function AssetParts:AnchorOf(p_Part, p_Known, p_Given, p_Old)
	local s_Parent = Upper(p_Part.parentData.guid)

	if p_Known[s_Parent] ~= nil then
		return s_Parent
	end

	if p_Given[s_Parent] ~= nil or p_Old.byGuid[s_Parent] ~= nil then
		return nil
	end

	for l_Guid, _ in pairs(p_Known) do
		if IsInside(s_Parent, l_Guid) then
			return l_Guid
		end
	end

	return nil
end

---Every object that the spawn of a placed asset makes below it, or takes away from it, outer ones first.
---@param p_Data table transfer data. parts holds the local changes
---@return table[] parts
function AssetParts:SpawnsOf(p_Data)
	local s_Name = self:AssetOf(p_Data)

	if s_Name == nil then
		return p_Data.parts or {}
	end

	local s_Changes = {}

	for _, l_Part in ipairs(p_Data.parts or {}) do
		s_Changes[Upper(l_Part.guid)] = l_Part
	end

	local s_Root = Upper(p_Data.guid)
	local s_World = { [s_Root] = AsTransform(p_Data.transform) }
	local s_Enabled = { [s_Root] = p_Data.isEnabled ~= false }
	local s_Blueprints = { [s_Root] = p_Data.blueprintCtrRef }
	local s_Out = {}
	local s_Done = {}

	for _, l_Part in ipairs(self:Expand(s_Root, AssetFactory:GetRecipe(s_Name), AssetFactory.m_Recipes).list) do
		local s_Anchor = l_Part.anchor or l_Part.parent
		local s_Change = s_Changes[l_Part.guid]
		local s_IsDeleted = l_Part.isDeleted

		if s_Change ~= nil then
			s_IsDeleted = s_Change.isDeleted
			s_Done[l_Part.guid] = true
		end

		if s_World[s_Anchor] ~= nil then
			local s_Transform = s_Change ~= nil and AsTransform(s_Change.transform) or ToWorld(l_Part.place, s_World[s_Anchor])

			if not s_IsDeleted then
				s_World[l_Part.guid] = s_Transform
				s_Blueprints[l_Part.guid] = l_Part.blueprint
				s_Enabled[l_Part.guid] = s_Enabled[s_Anchor] and (s_Change or l_Part).isEnabled ~= false
			end

			if s_Change ~= nil then
				s_Change.isEnabled = s_Enabled[l_Part.guid]
				table.insert(s_Out, s_Change)
			elseif l_Part.isOwn and (l_Part.isInBlueprint or not s_IsDeleted) then
				local s_Transfer = TransferOf(l_Part, s_Blueprints[l_Part.parent] or {}, s_Transform)
				s_Transfer.isEnabled = s_Enabled[l_Part.guid]
				table.insert(s_Out, s_Transfer)
			end
		end
	end

	for _, l_Part in ipairs(p_Data.parts or {}) do
		if not s_Done[Upper(l_Part.guid)] then
			table.insert(s_Out, l_Part)
		end
	end

	return s_Out
end

local function OwnOffsets(p_Recipe)
	local s_Version = Upper(p_Recipe.guid)
	local s_Offsets = AssetParts.m_OwnOffsets[s_Version]

	if s_Offsets == nil then
		local s_Members, s_Connections = AssetFactory:Effective(p_Recipe)
		s_Offsets = {}

		for l_Key, _ in pairs(AssetFactory:OwnKeys(s_Members or {}, s_Connections or {})) do
			s_Offsets[AssetParts:PartGuid(EMPTY_GUID, p_Recipe.name, l_Key)] = l_Key
		end

		AssetParts.m_OwnOffsets[s_Version] = s_Offsets
	end

	return s_Offsets
end

---Whether the object is a part of a placed asset that is an object of its own.
function AssetParts:IsOwnPart(p_GameObject)
	return self:OwnMemberOf(p_GameObject) ~= nil
end

---The reference that the part has in its asset, when the part is an object of its own.
---@return table|nil reference
function AssetParts:OwnMemberOf(p_GameObject)
	local s_Parent = p_GameObject.parentData.guid and GameObjectManager:GetGameObject(p_GameObject.parentData.guid)
	local s_Name = s_Parent and s_Parent.origin == GameObjectOriginType.Custom and self:AssetOf(s_Parent)
	local s_Recipe = s_Name and AssetFactory:GetRecipe(s_Name)

	if not s_Recipe then
		return nil
	end

	local s_Key = OwnOffsets(s_Recipe)[OffsetIn(s_Parent.guid, p_GameObject.guid)]

	return s_Key and { typeName = 'ReferenceObjectData', instanceGuid = AssetFactory.MemberGuid(s_Recipe.guid, s_Key),
		partitionGuid = AssetFactory.PartitionGuidOf(s_Name) }
end

---A placed object as a member of an asset, with its hidden state, its edits and the changes of its parts.
---@param p_Transform LinearTransform the place of the asset
function AssetParts:MemberOf(p_GameObject, p_Transform)
	local s_Data = p_GameObject:GetGameObjectTransferData()
	s_Data.parts = GameObjectManager:GetChangedParts(p_GameObject)

	self:Update(s_Data)

	local s_Asset = self:AssetOf(s_Data)
	local s_Reference = s_Data.blueprintCtrRef
	local s_Member = {
		typeName = 'ReferenceObjectData',
		label = p_GameObject.name,
		blueprint = s_Asset and { asset = s_Asset } or { instanceGuid = tostring(s_Reference.instanceGuid),
			partitionGuid = tostring(s_Reference.partitionGuid), name = s_Reference.name, typeName = s_Reference.typeName },
		transform = AssetFactory.TransformToTable(ToLocal(p_GameObject.transform, p_Transform)),
		variation = p_GameObject.variation or 0
	}

	if p_GameObject.isEnabled == false then
		s_Member.isEnabled = false
	end

	if p_GameObject:HasOverrides() then
		s_Member.overrides = AssetFactory.DeepCopyTable(s_Data.overrides)
	end

	local s_Root = Upper(p_GameObject.guid)
	local s_Recipe = s_Asset and self:Expand(s_Root, AssetFactory:GetRecipe(s_Asset), AssetFactory.m_Recipes) or
		{ list = {}, byGuid = {} }
	local s_Known = { [s_Root] = true }

	for _, l_Part in ipairs(s_Recipe.list) do
		s_Known[l_Part.guid] = true
	end

	for _, l_Part in ipairs(s_Data.parts) do
		local s_Guid = Upper(l_Part.guid)
		local s_Own = s_Recipe.byGuid[s_Guid]
		local s_Anchor = s_Own and (s_Own.anchor or s_Own.parent) or self:AnchorOf(l_Part, s_Known, {}, s_Recipe) or s_Root
		local s_AnchorObject = GameObjectManager:GetGameObject(s_Anchor) or p_GameObject
		local s_State = PartState(l_Part, s_AnchorObject.transform, p_GameObject.isEnabled == false)
		local s_Change = nil

		if l_Part.isDeleted then
			s_Change = { isDeleted = true, place = s_State.place, name = l_Part.name, blueprint = l_Part.blueprintCtrRef }
		elseif s_Own ~= nil then
			s_Change = Difference(s_Own, s_State)
		else
			s_Change = s_State
			s_Change.blueprint = l_Part.blueprintCtrRef
			s_Known[s_Guid] = true
		end

		if s_Change ~= nil then
			s_Change.offset = OffsetIn(s_Root, s_Guid)
			s_Change.parent = OffsetIn(s_Root, l_Part.parentData.guid)
			s_Change.anchor = OffsetIn(s_Root, s_Anchor)
			s_Change.place = s_Change.place and AssetFactory.TransformToTable(s_Change.place)

			s_Member.parts = s_Member.parts or {}
			table.insert(s_Member.parts, AssetFactory.DeepCopyTable(s_Change))
		end
	end

	return s_Member
end

AssetParts = AssetParts()

return AssetParts
