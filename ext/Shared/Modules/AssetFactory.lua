---@class AssetFactory
---Editor-authored blueprint ASSETS: a recipe (plain data) turned into real engine containers, the
---same way on every realm.
---
---The blueprint holds the components and the members at which a wire ends. The other members are objects of their own
---below the placed asset (AssetParts), so that an author can change, hide and delete them, and so that an asset can hold
---what the engine cannot build from a runtime blueprint.
---
---What an asset is: a SpatialPrefabBlueprint built at runtime from a recipe -- an ordered list of
---members (each either an entity data of some type with initial field values, or a
---ReferenceObjectData pointing at a stock blueprint or at ANOTHER asset), plus the connections
---(property / link / event) wired between members. It is the Frostbite equivalent of a Unity
---GameObject with its components and children, saved as a prefab asset:
---  * an EMPTY asset is a prefab with no members -- a transform and a name;
---  * a member entity data is a component (light, logic, spawner, ...);
---  * a member ROD to another asset is a NESTED prefab (the hierarchy below it is that asset's);
---  * a VARIANT is a recipe with `base = <asset>` plus ops over the base's effective recipe, so a
---    change to the base reaches the variant the next time it is resolved (it tracks its source).
---
---Why recipe + materialize, not "serialize the container": a client cannot be sent a container, and
---the server cannot build one for it. Every realm builds the same containers from the same recipe,
---with the same instance guids (derived deterministically from the version guid and the member key),
---so a spawn command naming the asset's blueprint guid resolves to equivalent data everywhere. This is
---the mechanism the blueprint LAYER (component add Applied to Blueprint) already relies on.
---
---Versions are IMMUTABLE: every edit of an asset is a new version with a new blueprint guid. Instances
---are respawned onto the new version (server side, AssetManager). Nothing ever writes a container that
---entities have already been built from -- writing a blueprint after building from it is the hazard
---GameObjectManager:InvokeBlueprintSpawn refuses for stock blueprints (m_WritableBlueprints).
---
---Recipe (version) shape, all plain JSON:
---  { name, version, guid, base = nil | name, ops = nil | {...} (variants only),
---    members = { { key, typeName, label?, blueprint? = {instanceGuid, partitionGuid, name} | {asset = name},
---                  transform? = {left,up,forward,trans}, variation?, fields? = {name = {type, value}},
---                  realm?, isEnabled?, overrides? = {EbxEdits records by id},
---                  parts? = {changes of the parts of the member, AssetParts:MemberOf} }, ... },
---    connections = { { kind = 'property'|'link'|'event', source = key, sourceField = name|int,
---                      target = key, targetField = name|int, targetType? = int (event) }, ... },
---    history = { <guid of every earlier version> } }
AssetFactory = class 'AssetFactory'

local EbxEdits = require "__shared/EbxEdits"
local SingleLinks = require "__shared/Modules/SingleLinks"
local m_Logger = Logger("AssetFactory", false)

-- Assets live in no engine partition (DatabasePartition cannot be constructed from Lua). Each asset is
-- still FILED under a partition guid of its own (AssetFactory.PartitionGuidOf: derived from its name, so
-- every realm and every save agree): InstanceParser and blueprintCtrRefs carry it, AssetFactory:Resolve
-- answers for it before ResourceManager is ever asked, and the bake emits the asset as a partition with
-- that guid.
ASSET_NAME_PREFIX = 'MapEditor/Assets/'

local MAX_NESTING = 8

-- ---------------------------------------------------------------------------------------------
-- Deterministic ids

---Frostbite's name hash (fb::hashQuick: h = h * 33 ^ c from 5381, signed int32). Field and event ids
---in connections are this hash of the field/event name; verified against Venice-EBX
---(Geometry 838548383, OnCaptured 2099208964, CaptureRadius 1043301209).
function AssetFactory.NameHash(p_Name)
	local s_Hash = 5381

	for i = 1, #p_Name do
		s_Hash = ((s_Hash * 33) ~ p_Name:byte(i)) & 0xFFFFFFFF
	end

	if s_Hash >= 0x80000000 then
		s_Hash = s_Hash - 0x100000000
	end

	return s_Hash
end

---The partition guid an asset is filed (and baked) under.
function AssetFactory.PartitionGuidOf(p_Name)
	return EbxEdits.DeriveGuid('mapeditor-asset-partition/' .. tostring(p_Name))
end

---The instance guid of member `p_Key` in the version whose blueprint guid is `p_VersionGuid`.
function AssetFactory.MemberGuid(p_VersionGuid, p_Key)
	return EbxEdits.DeriveGuid(tostring(p_VersionGuid):upper() .. '/' .. tostring(p_Key):upper())
end

local function TableToTransform(p_T)
	if type(p_T) ~= 'table' or p_T.left == nil then
		return LinearTransform()
	end

	return LinearTransform(
		Vec3(p_T.left.x, p_T.left.y, p_T.left.z),
		Vec3(p_T.up.x, p_T.up.y, p_T.up.z),
		Vec3(p_T.forward.x, p_T.forward.y, p_T.forward.z),
		Vec3(p_T.trans.x, p_T.trans.y, p_T.trans.z))
end

AssetFactory.TableToTransform = TableToTransform

local function DeepCopyTable(p_Table)
	if type(p_Table) ~= 'table' then
		return p_Table
	end

	local s_Out = {}

	for l_Key, l_Value in pairs(p_Table) do
		s_Out[l_Key] = DeepCopyTable(l_Value)
	end

	return s_Out
end

AssetFactory.DeepCopyTable = DeepCopyTable

function AssetFactory.ShallowCopy(p_Table)
	local s_Out = {}

	for l_Key, l_Value in pairs(p_Table) do
		s_Out[l_Key] = l_Value
	end

	return s_Out
end

local function Vec3Table(p_Vec)
	return { x = p_Vec.x, y = p_Vec.y, z = p_Vec.z }
end

AssetFactory.Vec3Table = Vec3Table

function AssetFactory.TransformToTable(p_LT)
	return { left = Vec3Table(p_LT.left), up = Vec3Table(p_LT.up), forward = Vec3Table(p_LT.forward), trans = Vec3Table(p_LT.trans) }
end

-- ---------------------------------------------------------------------------------------------
-- State

function AssetFactory:__init()
	self:Reset()

	if SharedUtils:IsClientModule() then
		NetEvents:Subscribe('MapEditor:Assets', self, self.OnAssets)
	end

	Events:Subscribe('Level:Destroy', self, self.Reset)
end

function AssetFactory:Reset()
	-- name -> recipe of the CURRENT version (what Materialize builds)
	self.m_Recipes = {}
	-- version guid (upper) -> { name, version } for every version ever seen (history included), so a
	-- save naming an old version still resolves to its asset.
	self.m_VersionOwner = {}
	-- version guid (upper) -> materialized blueprint (pinned: Lua owns constructed containers)
	self.m_Built = {}
	-- version guid (upper) -> every container built for it (members included), pinned
	self.m_Pinned = {}
	-- member instance guid (upper) -> true (containers the factory built)
	self.m_MemberGuids = {}
	-- member instance guid (upper) -> the member's recipe key
	self.m_MemberKeys = {}
	-- member instance guid (upper) -> the name that the author gave the member
	self.m_MemberNames = {}
	-- The variation (variation) that the recipe has for it. The level can lack that one (ObjectVariations).
	self.m_MemberVariations = {}
end

-- ---------------------------------------------------------------------------------------------
-- Recipes

---Register (or replace) the current recipe of an asset. Does not build anything.
function AssetFactory:SetRecipe(p_Recipe)
	if type(p_Recipe) ~= 'table' or p_Recipe.name == nil or p_Recipe.guid == nil then
		return false
	end

	self.m_Recipes[p_Recipe.name] = p_Recipe
	self.m_VersionOwner[tostring(p_Recipe.guid):upper()] = { name = p_Recipe.name, version = p_Recipe.version }

	for _, l_Guid in ipairs(p_Recipe.history or {}) do
		self.m_VersionOwner[tostring(l_Guid):upper()] = { name = p_Recipe.name }
	end

	return true
end

function AssetFactory:RemoveRecipe(p_Name)
	self.m_Recipes[p_Name] = nil
end

function AssetFactory:GetRecipe(p_Name)
	return self.m_Recipes[p_Name]
end

---Is this blueprint guid an asset (any version)?
function AssetFactory:IsAssetGuid(p_Guid)
	return p_Guid ~= nil and self.m_VersionOwner[tostring(p_Guid):upper()] ~= nil
end

function AssetFactory:AssetNameOf(p_Guid)
	local s_Owner = p_Guid ~= nil and self.m_VersionOwner[tostring(p_Guid):upper()] or nil

	return s_Owner ~= nil and s_Owner.name or nil
end

---Gives a member the place, name, variation, hidden state, edits and changed parts of another one.
function AssetFactory.SetMemberState(p_Member, p_State)
	for _, l_Field in ipairs({ 'transform', 'label', 'variation', 'isEnabled', 'overrides', 'parts' }) do
		p_Member[l_Field] = DeepCopyTable(p_State[l_Field])
	end
end

---The member list after resolving `base` + `ops` (variants), recursively. Plain data, a fresh copy.
---@param p_Recipes table<string, table>|nil where the bases are, when these are not the current recipes
---@return table|nil members, table|nil connections, string|nil err
function AssetFactory:Effective(p_Recipe, p_Depth, p_Recipes)
	p_Depth = p_Depth or 0

	if p_Depth > MAX_NESTING then
		return nil, nil, 'variant chain deeper than ' .. MAX_NESTING .. ' (a cycle?)'
	end

	if p_Recipe.base == nil then
		return DeepCopyTable(p_Recipe.members or {}), DeepCopyTable(p_Recipe.connections or {})
	end

	local s_Base = (p_Recipes or self.m_Recipes)[p_Recipe.base]

	if s_Base == nil then
		return nil, nil, 'variant base ' .. tostring(p_Recipe.base) .. ' isn\'t a known prefab'
	end

	local s_Members, s_Connections, s_Err = self:Effective(s_Base, p_Depth + 1, p_Recipes)

	if s_Members == nil then
		return nil, nil, s_Err
	end

	local function Find(p_Key)
		for i, l_Member in ipairs(s_Members) do
			if tostring(l_Member.key):upper() == tostring(p_Key):upper() then
				return i, l_Member
			end
		end
	end

	-- Ops over the base, in order. Every op names members by KEY, and a key that the base no longer
	-- has is skipped (logged), never an error: the base changed under the variant, which is exactly
	-- what tracking a source means -- the override of a member that is gone goes with it.
	for _, l_Op in ipairs(p_Recipe.ops or {}) do
		if l_Op.op == 'add' and type(l_Op.member) == 'table' then
			s_Members[#s_Members + 1] = DeepCopyTable(l_Op.member)
		elseif l_Op.op == 'remove' then
			local i = Find(l_Op.key)

			if i ~= nil then
				table.remove(s_Members, i)
			end
		elseif l_Op.op == 'set' then
			local _, s_Member = Find(l_Op.key)

			if s_Member ~= nil then
				s_Member.fields = s_Member.fields or {}
				s_Member.fields[l_Op.field] = { type = l_Op.type, value = l_Op.value, ref = l_Op.ref }
			end
		elseif l_Op.op == 'transform' then
			local _, s_Member = Find(l_Op.key)

			if s_Member ~= nil then
				s_Member.transform = DeepCopyTable(l_Op.transform)
			end
		elseif l_Op.op == 'member' then
			local _, s_Member = Find(l_Op.key)

			if s_Member ~= nil then
				AssetFactory.SetMemberState(s_Member, l_Op.member)
			end
		elseif l_Op.op == 'connect' and type(l_Op.connection) == 'table' then
			s_Connections[#s_Connections + 1] = DeepCopyTable(l_Op.connection)
		elseif l_Op.op == 'disconnect' then
			for i = #s_Connections, 1, -1 do
				if s_Connections[i].id ~= nil and s_Connections[i].id == l_Op.id then
					table.remove(s_Connections, i)
				end
			end
		end
	end

	-- A connection whose endpoint the variant (or a base change) removed is dropped: a connection to a
	-- member that does not exist would be built with a nil endpoint.
	local s_Keys = {}

	for _, l_Member in ipairs(s_Members) do
		s_Keys[tostring(l_Member.key):upper()] = true
	end

	for i = #s_Connections, 1, -1 do
		local s_C = s_Connections[i]

		if not s_Keys[tostring(s_C.source):upper()] or not s_Keys[tostring(s_C.target):upper()] then
			table.remove(s_Connections, i)
		end
	end

	return s_Members, s_Connections
end

---The keys (upper) of the members that are objects of their own below the placed asset. The blueprint holds the others.
function AssetFactory:OwnKeys(p_Members, p_Connections)
	local s_Own = {}

	for _, l_Member in ipairs(p_Members) do
		if l_Member.typeName == 'ReferenceObjectData' and l_Member.blueprint ~= nil and next(l_Member.fields or {}) == nil then
			s_Own[tostring(l_Member.key):upper()] = true
		end
	end

	for _, l_Connection in ipairs(p_Connections) do
		s_Own[tostring(l_Connection.source):upper()] = nil
		s_Own[tostring(l_Connection.target):upper()] = nil
	end

	return s_Own
end

---Why a reference cannot be in the blueprint, or nil. The engine stops when it builds a vehicle or the logic of a game mode
---from a runtime blueprint (docs/bake-pipeline.md section 11, Placeholders). A reference cannot hold edits of its blueprint.
function AssetFactory:BuildRefusal(p_Member)
	if p_Member.blueprint.asset ~= nil then
		return 'A prefab has no inputs and outputs, so a wire can\'t end at ' .. tostring(p_Member.label or p_Member.blueprint.asset) .. '.'
	end

	local s_Blueprint, s_Err = self:ResolveMemberBlueprint(p_Member.blueprint, 0)

	if s_Blueprint == nil then
		return s_Err
	end

	local s_Name = tostring(p_Member.label or s_Blueprint.name)

	if s_Blueprint:Is('VehicleBlueprint') then
		return 'A wire can\'t end at the vehicle ' .. s_Name .. '.'
	elseif Placeholders:IsPlaceholderBlueprint(s_Blueprint.name) then
		return 'A wire can\'t end at ' .. s_Name .. ', because it belongs to a game mode.'
	elseif p_Member.isEnabled == false or next(p_Member.overrides or {}) ~= nil or next(p_Member.parts or {}) ~= nil then
		return 'A wire can\'t end at ' .. s_Name .. ', because the prefab hides it or changes its values. Reset it first.'
	end

	return nil
end

---Assets this recipe references (bases and nested members), by name.
function AssetFactory:Dependencies(p_Recipe)
	local s_Out = {}

	if p_Recipe.base ~= nil then
		s_Out[p_Recipe.base] = true
	end

	local s_Members = self:Effective(p_Recipe) or {}

	for _, l_Member in ipairs(s_Members) do
		if type(l_Member.blueprint) == 'table' and l_Member.blueprint.asset ~= nil then
			s_Out[l_Member.blueprint.asset] = true
		end
	end

	return s_Out
end

---Does asset `p_Name` depend (transitively) on asset `p_On`? Used to refuse cycles.
function AssetFactory:DependsOn(p_Name, p_On, p_Seen)
	p_Seen = p_Seen or {}

	if p_Seen[p_Name] then
		return false
	end

	p_Seen[p_Name] = true
	local s_Recipe = self.m_Recipes[p_Name]

	if s_Recipe == nil then
		return false
	end

	for l_Dep, _ in pairs(self:Dependencies(s_Recipe)) do
		if l_Dep == p_On or self:DependsOn(l_Dep, p_On, p_Seen) then
			return true
		end
	end

	return false
end

-- ---------------------------------------------------------------------------------------------
-- Materialization

local function Cast(p_DC)
	return _G[p_DC.typeInfo.name](p_DC)
end

local function IsLoose(p_Blueprint)
	local s_Object = p_Blueprint:Is('ObjectBlueprint') and ObjectBlueprint(p_Blueprint).object
	return s_Object and s_Object:Is('BangerEntityData')
end

local function EnumFieldsOf(p_DC)
	local s_Out = {}

	pcall(function()
		for _, l_Info in ipairs(getFields(p_DC.typeInfo)) do
			if l_Info.typeInfo ~= nil and l_Info.typeInfo.enum then
				s_Out[firstToLower(l_Info.name)] = true
			end
		end
	end)

	return s_Out
end

---Construct a container of a type under a guid. ME_CONFIG.ASSET_BUILD (measurement knob):
---'ctor' (the type's guid constructor) or 'clone' (DataContainer:Clone of a constructed template,
---the way DataContainerExt makes the per-instance clones whose entities are torn down safely).
function AssetFactory:Construct(p_Ctor, p_Guid)
	if ME_CONFIG.ASSET_BUILD == 'clone' then
		local s_Template = p_Ctor()
		local s_Clone = s_Template:Clone(Guid(p_Guid))
		return _G[s_Clone.typeInfo.name](s_Clone)
	end

	return p_Ctor(Guid(p_Guid))
end

---Resolve a member's blueprint reference to a container on THIS realm.
function AssetFactory:ResolveMemberBlueprint(p_Ref, p_Depth, p_IsPreview)
	if type(p_Ref) ~= 'table' then
		return nil, 'member has no blueprint'
	end

	if p_Ref.asset ~= nil then
		local s_Recipe = self.m_Recipes[p_Ref.asset]

		if s_Recipe == nil then
			return nil, 'nested prefab ' .. tostring(p_Ref.asset) .. ' is unknown'
		end

		return self:Materialize(s_Recipe, p_Depth + 1, p_IsPreview)
	end

	local s_DC = nil

	if p_Ref.instanceGuid ~= nil and self:IsAssetGuid(p_Ref.instanceGuid) then
		return self:Resolve(p_Ref.instanceGuid, p_Depth + 1)
	end

	if p_Ref.partitionGuid ~= nil and p_Ref.instanceGuid ~= nil then
		pcall(function()
			s_DC = ResourceManager:FindInstanceByGuid(Guid(tostring(p_Ref.partitionGuid)), Guid(tostring(p_Ref.instanceGuid)))
		end)
	end

	if s_DC == nil and p_Ref.instanceGuid ~= nil then
		pcall(function() s_DC = ResourceManager:SearchForInstanceByGuid(Guid(tostring(p_Ref.instanceGuid))) end)
	end

	if s_DC == nil and p_Ref.name ~= nil then
		pcall(function() s_DC = ResourceManager:SearchForDataContainer(tostring(p_Ref.name)) end)
	end

	if s_DC == nil then
		return nil, 'This level and game mode don\'t have ' .. tostring(p_Ref.name or p_Ref.instanceGuid) ..
			'. Another map, game mode or mod may have it.'
	end

	if not s_DC:Is('Blueprint') then
		return nil, tostring(p_Ref.name or p_Ref.instanceGuid) .. ' is a ' .. s_DC.typeInfo.name .. ', not a Blueprint'
	end

	return Cast(s_DC)
end

---A component as a new member of this type starts, for the inspector.
function AssetFactory:NewComponent(p_TypeName)
	local s_New = _G[p_TypeName]()

	if EnumFieldsOf(s_New).realm then
		s_New.realm = GraphTypes:Realm(p_TypeName)
	end

	return s_New
end

-- The value of a field, with a reference in the form of EbxEdits.
local function ReferenceOf(p_Leaf)
	local s_Value = p_Leaf.value

	if p_Leaf.ref and type(s_Value) == 'table' then
		return { partition = s_Value.partitionGuid, instance = s_Value.instanceGuid }
	end

	return s_Value
end

---If a field of a member refers to something that the level does not have, such as a file that is gone.
---@param p_Leaf table an entry of the member's fields
function AssetFactory.IsLost(p_Leaf)
	local s_Value = ReferenceOf(p_Leaf)

	return type(s_Value) == 'table' and s_Value.instance ~= nil and s_Value.type == nil and
		not EbxEdits.IsNullReference(s_Value) and EbxEdits.Find(s_Value) == nil
end

---Build one member container. Returns the typed container or nil, err.
function AssetFactory:BuildMember(p_VersionGuid, p_Member, p_Index, p_Pins, p_Depth, p_IsPreview)
	local s_TypeName = tostring(p_Member.typeName or 'ReferenceObjectData')
	local s_Ctor = _G[s_TypeName]

	if s_Ctor == nil then
		return nil, 'unknown type ' .. s_TypeName
	end

	local s_Guid = AssetFactory.MemberGuid(p_VersionGuid, p_Member.key)
	local s_New = nil
	local s_Ok, s_Err = pcall(function() s_New = self:Construct(s_Ctor, s_Guid) end)

	if not s_Ok or s_New == nil then
		return nil, 'could not construct a ' .. s_TypeName .. ': ' .. tostring(s_Err)
	end

	p_Pins[#p_Pins + 1] = s_New

	local s_IsReference = s_New:Is('ReferenceObjectData')

	local s_Problem = not s_IsReference and GraphTypes:Problem('prefab', s_TypeName)

	if s_Problem then
		return nil, s_Problem
	end

	if not s_IsReference and not s_New:Is('GameObjectData') then
		return nil, s_TypeName .. ' isn\'t a GameObjectData; a prefab member must be one'
	end

	-- A spawner takes its place from the reference that places its blueprint, and the clients need network ids for both.
	-- A prefab that the editor places has neither, so the clients stop when the first vehicle comes.
	if s_New:Is('SpawnReferenceObjectData') then
		return nil, 'Prefabs can\'t have spawners. Add a place for the vehicle in the vehicle editor.'
	end

	-- Stock members of a prefab carry their position in the blueprint (0 is the blueprint, members
	-- from 1); the constructor leaves 65535.
	-- ASSET_MEMBER_INDEX: 'position' (1, 2, ...), 'none' (constructor's 65535), or a number base.
	local s_IndexMode = ME_CONFIG.ASSET_MEMBER_INDEX or 'position'

	if s_IndexMode == 'position' then
		pcall(function() s_New.indexInBlueprint = p_Index end)
	elseif tonumber(s_IndexMode) ~= nil then
		pcall(function() s_New.indexInBlueprint = tonumber(s_IndexMode) + p_Index end)
	end

	local s_Enums = EnumFieldsOf(s_New)

	if s_IsReference then
		local s_Blueprint, s_BpErr = self:ResolveMemberBlueprint(p_Member.blueprint, p_Depth, p_IsPreview)

		if s_Blueprint == nil then
			return nil, s_BpErr
		end

		s_New.blueprint = s_Blueprint
		s_New.blueprintTransform = TableToTransform(p_Member.transform)

		-- Not a connection target unless a connection says so (set by Materialize). The game sends a loose object to the
		-- clients only with Client here, which is also what an object without a prefab has.
		s_New.isEventConnectionTarget = Realm.Realm_None
		s_New.isPropertyConnectionTarget = IsLoose(s_Blueprint) and Realm.Realm_Client or Realm.Realm_None
		s_New.excluded = false

		-- The editor has the hash, and objectVariation is a reference.
		local s_Shown = ObjectVariations.Shown(s_Blueprint, p_Member.variation or 0)
		local s_Variation = InstanceParser:FindVariation(s_Shown)

		if s_Variation then
			s_New.objectVariation = ObjectVariation(s_Variation)
		end
	else
		-- The realm the entity is built in (the same per-type constants as a runtime component add).
		if s_Enums.realm then
			pcall(function() s_New.realm = p_Member.realm or GraphTypes:Realm(s_TypeName) end)
		end

		if p_Member.transform ~= nil then
			local s_TOk = pcall(function() s_New.transform = TableToTransform(p_Member.transform) end)

			if not s_TOk then
				m_Logger:Warning('member ' .. tostring(p_Member.key) .. ' (' .. s_TypeName .. ') has no transform field')
			end
		end
	end

	for l_Name, l_Leaf in pairs(p_Member.fields or {}) do
		if EbxEdits.StreamProblem(l_Name, l_Leaf.value) ~= nil or self.IsLost(l_Leaf) then
			-- Only a prefab that was saved with it comes here (AssetManager:LeftOutValues).
		elseif s_Enums[tostring(l_Name)] then
			local s_Number = tonumber(l_Leaf.value)

			if s_Number == nil or not pcall(function() s_New[l_Name] = s_Number end) then
				return nil, 'enum value for ' .. tostring(l_Name) .. ' refused (' .. tostring(l_Leaf.value) .. ')'
			end
		else
			local s_Value = ReferenceOf(l_Leaf)
			local s_Done, s_Why = EbxEdits.Write(s_New, { op = 'set', path = EbxEdits.FieldPath(l_Name), value = s_Value })

			if not s_Done then
				return nil, 'initial value for ' .. tostring(l_Name) .. ' refused: ' .. tostring(s_Why)
			end
		end
	end

	self:RememberMember(p_VersionGuid, p_Member)

	return s_New
end

function AssetFactory:RememberMember(p_VersionGuid, p_Member)
	local s_Guid = AssetFactory.MemberGuid(p_VersionGuid, p_Member.key):upper()

	self.m_MemberGuids[s_Guid] = tostring(p_VersionGuid):upper()
	self.m_MemberKeys[s_Guid] = tostring(p_Member.key):upper()
	self.m_MemberNames[s_Guid] = p_Member.label
	self.m_MemberVariations[s_Guid] = p_Member.variation or 0
end

local function FieldId(p_Value)
	if type(p_Value) == 'number' then
		return math.tointeger(p_Value) or p_Value
	end

	if tonumber(p_Value) ~= nil then
		return math.tointeger(tonumber(p_Value))
	end

	return AssetFactory.NameHash(tostring(p_Value))
end

---The members that a build puts into the blueprint. A preview also has the parts that are objects of their own, except
---those that the engine cannot build.
function AssetFactory:BuiltMembers(p_Members, p_Connections, p_IsPreview)
	local s_Own = self:OwnKeys(p_Members, p_Connections)
	local s_Built = {}

	for _, l_Member in ipairs(p_Members) do
		local s_IsInPreview = p_IsPreview and l_Member.isEnabled ~= false

		if not s_Own[tostring(l_Member.key):upper()] or
			s_IsInPreview and (l_Member.blueprint.asset ~= nil or self:BuildRefusal(l_Member) == nil) then
			table.insert(s_Built, l_Member)
		end
	end

	return s_Built
end

---Whether the server sends a member, or an object somewhere below it, to the players. It names that object by the blueprints
---above it, so all of them need network ids.
local function IsNetworked(p_Member)
	if not p_Member:Is('ReferenceObjectData') then
		return GraphTypes:IsNetworked(p_Member.typeInfo.name)
	end

	local s_Blueprint = ReferenceObjectData(p_Member).blueprint

	if s_Blueprint == nil then
		return false
	elseif Blueprint(s_Blueprint).needNetworkId then
		return true
	elseif s_Blueprint:Is('PrefabBlueprint') then
		for _, l_Member in ipairs(PrefabBlueprint(s_Blueprint).objects) do
			if IsNetworked(l_Member) then
				return true
			end
		end
	end

	return false
end

---Build the blueprint of the recipe's CURRENT version on this realm (cached per version guid). A networked one needs the
---ids of NetworkedPrefabs.
---@return DataContainer|nil blueprint, string|nil err
function AssetFactory:Materialize(p_Recipe, p_Depth, p_IsPreview)
	p_Depth = p_Depth or 0

	if p_Depth > MAX_NESTING then
		return nil, 'prefab nesting deeper than ' .. MAX_NESTING .. ' (a cycle?)'
	end

	local s_VersionGuid = tostring(p_Recipe.guid):upper()

	if p_IsPreview then
		s_VersionGuid = EbxEdits.DeriveGuid(s_VersionGuid .. '/preview')
	end

	local s_Cached = self.m_Built[s_VersionGuid]

	if s_Cached ~= nil then
		return s_Cached
	end

	local s_Members, s_Connections, s_Err = self:Effective(p_Recipe)

	if s_Members == nil then
		return nil, s_Err
	end

	local s_Registered = not p_IsPreview and RegisteredCopies:FindHeld(s_VersionGuid)

	if s_Registered then
		for _, l_Member in ipairs(self:BuiltMembers(s_Members, s_Connections)) do
			self:RememberMember(s_VersionGuid, l_Member)
		end

		self.m_Built[s_VersionGuid] = s_Registered
		self:RegisterWithParser(p_Recipe)

		return s_Registered
	end

	local s_Pins = {}
	local s_Blueprint = self:Construct(SpatialPrefabBlueprint, s_VersionGuid)
	s_Pins[#s_Pins + 1] = s_Blueprint

	s_Blueprint.name = ASSET_NAME_PREFIX .. tostring(p_Recipe.name)
	s_Blueprint.needNetworkId = false

	local s_ByKey = {}

	for i, l_Member in ipairs(self:BuiltMembers(s_Members, s_Connections, p_IsPreview)) do
		local s_IsReference = l_Member.typeName == 'ReferenceObjectData' and type(l_Member.blueprint) == 'table'
		local s_Refusal = s_IsReference and not p_IsPreview and self:BuildRefusal(l_Member)

		if s_Refusal then
			return nil, s_Refusal
		end

		local s_DC, s_MemberErr = self:BuildMember(s_VersionGuid, l_Member, i, s_Pins, p_Depth, p_IsPreview)

		if s_DC == nil then
			return nil, 'Part ' .. tostring(l_Member.label or l_Member.key) .. ': ' .. tostring(s_MemberErr)
		end

		s_ByKey[tostring(l_Member.key):upper()] = s_DC
		s_Blueprint.needNetworkId = s_Blueprint.needNetworkId or IsNetworked(s_DC)

		local s_AddOk, s_AddErr = pcall(function() s_Blueprint.objects:add(s_DC) end)

		if not s_AddOk then
			return nil, 'objects:add refused member ' .. tostring(l_Member.key) .. ': ' .. tostring(s_AddErr)
		end
	end

	for i, l_C in ipairs(s_Connections) do
		local s_Source = s_ByKey[tostring(l_C.source):upper()]
		local s_Target = s_ByKey[tostring(l_C.target):upper()]

		if s_Source == nil or s_Target == nil then
			return nil, 'connection ' .. i .. ' names a member the prefab doesn\'t have'
		end

		local s_Ok, s_ConnErr = pcall(function()
			if l_C.kind == 'event' then
				local s_Conn = EventConnection()
				local s_SourceEvent = EventSpec()
				local s_TargetEvent = EventSpec()

				s_SourceEvent.id = FieldId(l_C.sourceField)
				s_TargetEvent.id = FieldId(l_C.targetField)
				s_Conn.source = s_Source
				s_Conn.target = s_Target
				s_Conn.sourceEvent = s_SourceEvent
				s_Conn.targetEvent = s_TargetEvent
				s_Conn.targetType = tonumber(l_C.targetType) or EventConnectionTargetType.EventConnectionTargetType_ClientAndServer
				s_Blueprint.eventConnections:add(s_Conn)

				if s_Target:Is('GameObjectData') then
					GameObjectData(s_Target).isEventConnectionTarget = Realm.Realm_ClientAndServer
				end
			else
				local s_Conn = l_C.kind == 'link' and LinkConnection() or PropertyConnection()

				s_Conn.source = s_Source
				s_Conn.target = s_Target
				s_Conn.sourceFieldId = FieldId(l_C.sourceField)
				s_Conn.targetFieldId = FieldId(l_C.targetField)

				if l_C.kind == 'link' then
					s_Blueprint.linkConnections:add(s_Conn)
				else
					s_Blueprint.propertyConnections:add(s_Conn)

					if s_Target:Is('GameObjectData') then
						GameObjectData(s_Target).isPropertyConnectionTarget = Realm.Realm_ClientAndServer
					end
				end
			end
		end)

		if not s_Ok then
			return nil, 'connection ' .. i .. ' (' .. tostring(l_C.kind) .. ') refused: ' .. tostring(s_ConnErr)
		end

		EbxEdits.LinkSyncedSequence(s_Blueprint, s_Source)
	end

	local s_Problem = SingleLinks.Problem({ s_Blueprint })

	if s_Problem ~= nil then
		return nil, s_Problem
	end

	if #s_Connections > 0 then
		s_Blueprint.interfaceHasConnections = ME_CONFIG.ASSET_INTERFACE_HAS_CONNECTIONS ~= false
	end

	local s_Needed = {}

	for _, l_Member in ipairs(s_Blueprint.objects) do
		if l_Member:Is('ReferenceObjectData') then
			table.insert(s_Needed, EbxEdits.Reference(ReferenceObjectData(l_Member).blueprint))
		end
	end

	s_Blueprint = EbxEdits.JoinGameMode(s_Blueprint, s_Needed)
	self:Anchor(s_VersionGuid, s_Blueprint, s_Pins)

	self.m_Built[s_VersionGuid] = s_Blueprint
	self.m_Pinned[s_VersionGuid] = s_Pins

	if not p_IsPreview then
		self:RegisterWithParser(p_Recipe)
	end

	return s_Blueprint
end

---The blueprint of a version that this realm has built, or nil.
function AssetFactory:GetBuilt(p_VersionGuid)
	return self.m_Built[tostring(p_VersionGuid):upper()]
end

---What another realm needs to build the blueprint of the current version of an asset, without the other assets.
function AssetFactory:RecipeOfBuilt(p_VersionGuid)
	local s_Recipe = self.m_Recipes[self:AssetNameOf(p_VersionGuid)]
	local s_Members, s_Connections = self:Effective(s_Recipe)

	return { name = s_Recipe.name, guid = s_Recipe.guid, members = self:BuiltMembers(s_Members, s_Connections),
		connections = s_Connections }
end

---Give the built containers an ENGINE-side owner in addition to the Lua pins (measurement knobs,
---ME_CONFIG.ASSET_ANCHOR): 'none' | 'holder' (every container added to a never-spawned holder
---blueprint's objects array) | 'descriptor' (give the blueprint an InterfaceDescriptorData).
function AssetFactory:Anchor(p_VersionGuid, p_Blueprint, p_Pins)
	local s_Mode = ME_CONFIG.ASSET_ANCHOR or 'none'

	for l_Mode in tostring(s_Mode):gmatch('[^,]+') do
		local s_Ok, s_Err = pcall(function()
			if l_Mode == 'holder' then
				self.m_Holder = self.m_Holder or SpatialPrefabBlueprint(Guid(EbxEdits.DeriveGuid('mapeditor-asset-holder')))

				for _, l_DC in ipairs(p_Pins) do
					if l_DC ~= p_Blueprint and l_DC:Is('GameObjectData') then
						self.m_Holder.objects:add(_G[l_DC.typeInfo.name](l_DC))
					end
				end
			elseif l_Mode == 'descriptor' then
				local s_DescGuid = EbxEdits.DeriveGuid(p_VersionGuid .. '/descriptor')
				local s_Descriptor = InterfaceDescriptorData(Guid(s_DescGuid))
				p_Pins[#p_Pins + 1] = s_Descriptor
				self.m_MemberGuids[s_DescGuid:upper()] = tostring(p_VersionGuid):upper()
				SpatialPrefabBlueprint(p_Blueprint).descriptor = s_Descriptor
			end
		end)

		if not s_Ok then
			m_Logger:Error('Anchor ' .. l_Mode .. ' failed: ' .. tostring(s_Err))
		end
	end
end

---File the asset with InstanceParser so the hook names its partition and the browser lists it.
function AssetFactory:RegisterWithParser(p_Recipe)
	local s_Guid = tostring(p_Recipe.guid):upper()

	InstanceParser.m_BlueprintInstances[s_Guid] = AssetFactory.PartitionGuidOf(p_Recipe.name)
	InstanceParser.m_Blueprints[s_Guid] = {
		instanceGuid = s_Guid,
		partitionGuid = AssetFactory.PartitionGuidOf(p_Recipe.name),
		name = ASSET_NAME_PREFIX .. tostring(p_Recipe.name),
		typeName = 'SpatialPrefabBlueprint',
		variations = {},
		isAsset = true,
	}

	for _, l_Old in ipairs(p_Recipe.history or {}) do
		-- An old version is no longer listed (the browser shows the asset once).
		InstanceParser.m_Blueprints[tostring(l_Old):upper()] = nil
	end
end

---The blueprint to spawn for a blueprint guid naming ANY version of an asset: the CURRENT version
---(instances follow their asset). nil for a guid that is not an asset.
---@return DataContainer|nil, string|nil err, string|nil currentGuid
function AssetFactory:Resolve(p_Guid, p_Depth, p_IsPreview)
	local s_Name = self:AssetNameOf(p_Guid)

	if s_Name == nil then
		return nil, 'not an asset guid'
	end

	local s_Recipe = self.m_Recipes[s_Name]

	if s_Recipe == nil then
		return nil, 'prefab ' .. s_Name .. ' has no recipe on this realm'
	end

	local s_BP, s_Err = self:Materialize(s_Recipe, p_Depth, p_IsPreview)

	return s_BP, s_Err, tostring(s_Recipe.guid):upper()
end

---The records of an instance that was placed with the version p_Guid. Their paths name the members of that version, so
---this gives them the members of the current one.
function AssetFactory:CurrentRecords(p_Records, p_Guid)
	if next(p_Records or {}) == nil then
		return {}
	end

	local s_Recipe = self.m_Recipes[self:AssetNameOf(p_Guid)]
	local s_Guids = {}

	for _, l_Member in ipairs(self:Effective(s_Recipe) or {}) do
		s_Guids[AssetFactory.MemberGuid(p_Guid, l_Member.key):upper()] = AssetFactory.MemberGuid(s_Recipe.guid, l_Member.key):upper()
	end

	local s_Out = {}

	for _, l_Record in pairs(DeepCopyTable(p_Records)) do
		for _, l_Step in ipairs(l_Record.path) do
			if type(l_Step) == 'table' then
				l_Step.guid = s_Guids[tostring(l_Step.guid):upper()] or l_Step.guid
			end
		end

		l_Record.id = EbxEdits.Id(l_Record)
		s_Out[l_Record.id] = l_Record
	end

	return s_Out
end

---Did the factory build the container with this guid (a member of some asset)?
function AssetFactory:IsMemberGuid(p_Guid)
	return p_Guid ~= nil and self.m_MemberGuids[tostring(p_Guid):upper()] ~= nil
end

---The recipe key of the member whose container has this guid (the ROD a child object was built from).
function AssetFactory:MemberKeyOf(p_Guid)
	return p_Guid ~= nil and self.m_MemberKeys[tostring(p_Guid):upper()] or nil
end

function AssetFactory:MemberNameOf(p_Guid)
	return p_Guid ~= nil and self.m_MemberNames[tostring(p_Guid):upper()] or nil
end

function AssetFactory:MemberVariationOf(p_Guid)
	return self.m_MemberVariations[tostring(p_Guid):upper()]
end

---The version guid whose build made the container with this guid (the blueprint itself, a member, or
---its descriptor), or nil.
function AssetFactory:OwnerVersionOf(p_Guid)
	if p_Guid == nil then
		return nil
	end

	local s_Guid = tostring(p_Guid):upper()

	if self.m_Built[s_Guid] ~= nil then
		return s_Guid
	end

	return self.m_MemberGuids[s_Guid]
end

---Client: the server's asset library (or one changed asset). Payload: json { recipes = { ... } }.
function AssetFactory:OnAssets(p_Payload)
	-- The level that is loading does not have the objects of the assets yet. The library comes again with ClientReady.
	if not ClientTransactionManager.m_IsPlayerReady then
		return
	end

	local s_Ok, s_Data = pcall(function() return json.decode(p_Payload) end)

	if not s_Ok or type(s_Data) ~= 'table' then
		return
	end

	if s_Data.full then
		self.m_Recipes = {}
	end

	for _, l_Name in ipairs(s_Data.removed or {}) do
		self:RemoveRecipe(l_Name)
	end

	for _, l_Recipe in ipairs(s_Data.recipes or {}) do
		self:SetRecipe(l_Recipe)
	end

	-- Build eagerly, in dependency order (Materialize recurses into nested assets itself). A build
	-- failure here is logged, and the spawn that needs it is refused with the same error later.
	for _, l_Recipe in ipairs(s_Data.recipes or {}) do
		local s_BP, s_Err = self:Materialize(l_Recipe)

		if s_BP == nil then
			m_Logger:Error('client could not build asset ' .. tostring(l_Recipe.name) .. ': ' .. tostring(s_Err))
		else
			-- The build can be older than the recipe (RecipeOfBuilt has no history).
			self:RegisterWithParser(l_Recipe)
		end
	end

	if WebUpdater ~= nil then
		WebUpdater:AddUpdate('SetAssets', self:WebPayload(s_Data))
	end
end

function AssetFactory:WebPayload(p_Data)
	local s_Changed = {}
	local s_Out = {}

	for _, l_Name in ipairs(p_Data.removed or {}) do
		s_Changed[l_Name] = true
	end

	for _, l_Recipe in ipairs(p_Data.recipes or {}) do
		s_Changed[l_Recipe.name] = true
	end

	local function Affected(p_Recipe)
		for _ = 0, MAX_NESTING do
			if s_Changed[p_Recipe.name] or s_Changed[p_Recipe.base] then
				return true
			end

			p_Recipe = self.m_Recipes[p_Recipe.base]

			if p_Recipe == nil then
				return false
			end
		end

		return false
	end

	for _, l_Recipe in pairs(self.m_Recipes) do
		if Affected(l_Recipe) then
			local s_Copy = {}

			for l_Key, l_Value in pairs(l_Recipe) do
				s_Copy[l_Key] = l_Value
			end

			s_Copy.partitionGuid = AssetFactory.PartitionGuidOf(l_Recipe.name)

			if l_Recipe.base ~= nil then
				local s_Members, s_Connections, s_Err = self:Effective(l_Recipe)

				if s_Members ~= nil then
					s_Copy.effective = { members = s_Members, connections = s_Connections }
				else
					s_Copy.effectiveError = s_Err
				end
			end

			s_Out[#s_Out + 1] = s_Copy
		end
	end

	return { full = p_Data.full, recipes = s_Out, removed = p_Data.removed or {}, types = p_Data.types }
end

AssetFactory = AssetFactory()

return AssetFactory
