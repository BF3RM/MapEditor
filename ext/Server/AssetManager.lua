---@class AssetManager
---Server side of editor-authored blueprint ASSETS (see ext/Shared/Modules/AssetFactory.lua for what an
---asset is and why it is a recipe).
---
---Owns: the asset library in mod.db (table `assets`, one row per asset holding its current recipe and
---the guids of every earlier version, and table `asset_versions` with the recipes of the last versions),
---every edit (each a new immutable version), publishing recipes to the clients (on change and on join),
---and moving live instances onto a new version.
---
---Edits are ops, applied as one batch = one version:
---  addMember    { member = { typeName, blueprint, transform?, fields?, label?, key?, realm? }, index? }
---  removeMember { key }
---  moveMember   { key, index }                        (component order; not on a variant)
---  setField     { key, field, type, value, ref? }     (a member's initial value)
---  clearField   { key, field }                        (not on a variant: use revertOverride)
---  setTransform { key, transform }
---  setMember    { key, member }                       (place, name, hidden state, edits and changed parts of a member)
---  connect      { connection = { kind, source, sourceField, target, targetField, targetType? } }
---  disconnect   { id }
---  revertOverride { index }                           (variants: drop one recorded override)
---  goBack       { version, from? }                    (everything as it was in a version of asset_versions. With from, only
---                                                     when the asset still is as it was in that version)
---On a VARIANT (recipe.base set) the ops are not applied to a member list; they are RECORDED as the
---variant's overrides over its base (AssetFactory:Effective), so the base can change under them.
AssetManager = class 'AssetManager'

local EbxEdits = require '__shared/EbxEdits'

local m_Logger = Logger("AssetManager", true)
local SaveConverter = require "SaveConverter"

local TABLE = "assets"
local VERSIONS_TABLE = "asset_versions"
local OLD_PREFABS_TABLE = "old_prefabs"
local KEPT_VERSIONS = 50

function AssetManager:__init()
	self.m_TableReady = false
	NetEvents:Subscribe('AssetManager:Create', self, self.OnNetCreate)
	NetEvents:Subscribe('AssetManager:Edit', self, self.OnNetEdit)
	NetEvents:Subscribe('AssetManager:Delete', self, self.OnNetDelete)
	NetEvents:Subscribe('AssetManager:Restore', self, self.OnNetRestore)
	NetEvents:Subscribe('AssetManager:CreateVariant', self, self.OnNetCreateVariant)
	NetEvents:Subscribe('AssetManager:CreateFromSelection', self, self.OnNetCreateFromSelection)
	NetEvents:Subscribe('AssetManager:List', self, self.OnNetList)
	NetEvents:Subscribe('AssetManager:ListVersions', self, self.OnNetListVersions)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
end

-- ---------------------------------------------------------------------------------------------
-- Storage

function AssetManager:CreateTable()
	if self.m_TableReady then
		return true
	end

	pcall(function() SQL:Open() end)

	if not SQL:Query('CREATE TABLE IF NOT EXISTS ' .. TABLE .. ' (id INTEGER PRIMARY KEY AUTOINCREMENT, ' ..
		'name TEXT UNIQUE, version INTEGER, timestamp INTEGER, data TEXT);') then
		m_Logger:Error('Failed to create the asset table: ' .. tostring(SQL:Error()))
		return false
	end

	local s_Check = SQL:Query("SELECT name FROM sqlite_master WHERE type='table' AND name='" .. TABLE .. "'")

	if not s_Check or s_Check[1] == nil then
		m_Logger:Error('Asset table still missing after CREATE (' .. tostring(SQL:Error()) .. ')')
		return false
	end

	if not SQL:Query('CREATE TABLE IF NOT EXISTS ' .. VERSIONS_TABLE .. ' (name TEXT, version INTEGER, timestamp INTEGER, ' ..
		'author TEXT, change TEXT, data TEXT, PRIMARY KEY (name, version));') then
		m_Logger:Error('Failed to create the table of asset versions: ' .. tostring(SQL:Error()))
		return false
	end

	-- A library from before the table has only the current versions.
	SQL:Query('INSERT OR IGNORE INTO ' .. VERSIONS_TABLE ..
		" SELECT name, version, timestamp, '', '', data FROM " .. TABLE)

	self.m_TableReady = true

	return true
end

function AssetManager:LoadAll()
	if not self:CreateTable() then
		return {}
	end

	local s_Rows = SQL:Query('SELECT name, data FROM ' .. TABLE .. ' ORDER BY id')
	local s_Out = {}

	for _, l_Row in pairs(s_Rows or {}) do
		local s_Ok, s_Recipe = pcall(function() return json.decode(l_Row.data) end)

		if s_Ok and type(s_Recipe) == 'table' and s_Recipe.guid ~= nil then
			s_Out[#s_Out + 1] = s_Recipe
		else
			m_Logger:Error('Asset ' .. tostring(l_Row.name) .. ' has unreadable data')
		end
	end

	return s_Out
end

function AssetManager:Store(p_Recipe)
	if not self:CreateTable() then
		return false
	end

	if not SQL:Query('INSERT OR REPLACE INTO ' .. TABLE .. ' (name, version, timestamp, data) VALUES (?, ?, ?, ?)',
		p_Recipe.name, p_Recipe.version, SharedUtils:GetTimeMS(), json.encode(p_Recipe)) then
		m_Logger:Error('Failed to store asset ' .. tostring(p_Recipe.name) .. ': ' .. tostring(SQL:Error()))
		return false
	end

	return true
end

---Keeps the version that Store wrote, so that an author can go back to it.
---@param p_Author string|nil
---@param p_Change string|nil what the author did
function AssetManager:KeepVersion(p_Recipe, p_Author, p_Change)
	if not SQL:Query('INSERT OR IGNORE INTO ' .. VERSIONS_TABLE .. ' SELECT name, version, timestamp, ?, ?, data FROM ' ..
		TABLE .. ' WHERE name = ?', p_Author or '', p_Change or '', p_Recipe.name) then
		m_Logger:Error('Failed to keep version ' .. p_Recipe.version .. ' of ' .. p_Recipe.name .. ': ' .. tostring(SQL:Error()))
	end

	SQL:Query('DELETE FROM ' .. VERSIONS_TABLE .. ' WHERE name = ? AND version <= ?', p_Recipe.name,
		p_Recipe.version - KEPT_VERSIONS)
end

---The kept versions of an asset, newest first: { version, timestamp, author, change }.
function AssetManager:VersionsOf(p_Name)
	if not self:CreateTable() then
		return {}
	end

	return SQL:Query('SELECT version, timestamp, author, change FROM ' .. VERSIONS_TABLE ..
		' WHERE name = ? ORDER BY version DESC', p_Name) or {}
end

---@return table|nil prefab { name, version, data }
local function DecodePrefab(p_Row)
	local s_Ok, s_Data = pcall(function() return json.decode(p_Row.data) end)
	local s_Prefab = { name = p_Row.name, version = p_Row.version, data = s_Ok and s_Data or nil }

	if not SaveConverter.IsPrefab(s_Prefab) then
		m_Logger:Error('Prefab ' .. tostring(p_Row.name) .. ' of an older release has unreadable data')
		return nil
	end

	return s_Prefab
end

---Makes an asset of each prefab in the library of the older releases. The prefabs stay in a table of their own, for the
---projects that were saved with them (OldPrefab).
---@return table[] recipes
function AssetManager:ConvertPrefabs()
	local s_Rows = SQL:Query('SELECT name, version, data FROM prefabs ORDER BY id') or {}
	local s_Recipes = {}

	if #s_Rows == 0 then
		return s_Recipes
	end

	local s_Ok, s_Err = DataBaseManager:Transaction(function()
		if not SQL:Query('CREATE TABLE IF NOT EXISTS ' .. OLD_PREFABS_TABLE .. ' (name TEXT PRIMARY KEY, version INTEGER, data TEXT)') or
			not SQL:Query('INSERT OR REPLACE INTO ' .. OLD_PREFABS_TABLE .. ' SELECT name, version, data FROM prefabs') or
			not SQL:Query('DROP TABLE prefabs') then
			return false, tostring(SQL:Error())
		end

		for _, l_Row in ipairs(s_Rows) do
			local s_Prefab = DecodePrefab(l_Row)
			local s_Recipe = s_Prefab and SaveConverter.RecipeOfPrefab(s_Prefab, {})

			if s_Recipe ~= nil and AssetFactory:GetRecipe(s_Recipe.name) == nil then
				if not self:Store(s_Recipe) then
					return false, 'database write failed'
				end

				self:KeepVersion(s_Recipe, nil, 'From the prefab library')
				AssetFactory:SetRecipe(s_Recipe)
				s_Recipes[#s_Recipes + 1] = s_Recipe
			end
		end

		return true
	end)

	if not s_Ok then
		for _, l_Recipe in ipairs(s_Recipes) do
			AssetFactory:RemoveRecipe(l_Recipe.name)
		end

		m_Logger:Error('The prefab library could not be converted: ' .. tostring(s_Err))
		return {}
	end

	m_Logger:Write('Converted ' .. #s_Recipes .. ' prefab(s) of an older release')

	return s_Recipes
end

---A prefab of the library of the older releases: { name, version, data }, or nil.
function AssetManager:OldPrefab(p_Name)
	local s_Row = (SQL:Query('SELECT name, version, data FROM ' .. OLD_PREFABS_TABLE .. ' WHERE name = ?', p_Name) or {})[1]

	return s_Row and DecodePrefab(s_Row)
end

---Load the library into the factory (both realms build from it: the server here, clients from the
---publish on join). Called at Level:Loaded, so it is in place before a project load spawns anything.
function AssetManager:OnLevelLoaded()
	local s_Recipes = self:LoadAll()

	for _, l_Recipe in ipairs(s_Recipes) do
		AssetFactory:SetRecipe(l_Recipe)
	end

	for _, l_Recipe in ipairs(self:ConvertPrefabs()) do
		table.insert(s_Recipes, l_Recipe)
	end

	local s_Failed = 0

	for _, l_Recipe in ipairs(s_Recipes) do
		local s_BP, s_Err = AssetFactory:Materialize(l_Recipe)

		if s_BP == nil then
			s_Failed = s_Failed + 1
			m_Logger:Error('Asset ' .. tostring(l_Recipe.name) .. ' can\'t be made in this level: ' .. tostring(s_Err))
		end
	end

	m_Logger:Write('Asset library: ' .. #s_Recipes .. ' asset(s), ' .. s_Failed .. ' failed to build')
end

-- ---------------------------------------------------------------------------------------------
-- Publishing

---The default values of every type of component in the recipes, as the inspector shows an instance.
local function ComponentTypes(p_Recipes)
	local s_Types = {}

	WithLuaCollectorPaused(function()
		for _, l_Recipe in ipairs(p_Recipes) do
			for _, l_Member in ipairs(AssetFactory:Effective(l_Recipe) or {}) do
				local s_Type = l_Member.typeName

				if l_Member.blueprint == nil and s_Types[s_Type] == nil and GraphTypes:Problem('prefab', s_Type) == nil then
					s_Types[s_Type] = PartitionSerializer:_SerializeInstance(AssetFactory:NewComponent(s_Type))
				end
			end
		end
	end)

	return s_Types
end

---p_Full: the recipes are the whole library, so a receiver drops every recipe not in it.
function AssetManager:PayloadFor(p_Recipes, p_Removed, p_Full)
	return json.encode({ recipes = p_Recipes or {}, removed = p_Removed or {}, full = p_Full or nil,
		types = ComponentTypes(p_Recipes or {}) })
end

---Every current recipe, dependencies first (so a client building them in order never meets an
---unknown nested asset).
function AssetManager:LibraryInOrder()
	local s_Out, s_Done = {}, {}

	local function Visit(p_Name, p_Depth)
		if s_Done[p_Name] or p_Depth > 16 then
			return
		end

		local s_Recipe = AssetFactory:GetRecipe(p_Name)

		if s_Recipe == nil then
			return
		end

		s_Done[p_Name] = true

		for l_Dep, _ in pairs(AssetFactory:Dependencies(s_Recipe)) do
			Visit(l_Dep, p_Depth + 1)
		end

		s_Out[#s_Out + 1] = s_Recipe
	end

	local s_Names = {}

	for l_Name, _ in pairs(AssetFactory.m_Recipes) do
		s_Names[#s_Names + 1] = l_Name
	end

	table.sort(s_Names)

	for _, l_Name in ipairs(s_Names) do
		Visit(l_Name, 0)
	end

	return s_Out
end

function AssetManager:Publish(p_Recipes, p_Removed)
	NetEvents:Broadcast('MapEditor:Assets', self:PayloadFor(p_Recipes, p_Removed))
end

---Join: the whole library, before the transaction sync replays the spawns that need it.
function AssetManager:SendLibraryTo(p_Player)
	if p_Player == nil then
		return 0
	end

	local s_Recipes = self:LibraryInOrder()
	NetEvents:SendTo('MapEditor:Assets', p_Player, self:PayloadFor(s_Recipes, nil, true))
	m_Logger:Write('Sent ' .. #s_Recipes .. ' asset(s) to ' .. tostring(p_Player.name) .. ' on join')

	return #s_Recipes
end

-- ---------------------------------------------------------------------------------------------
-- Operations

local function NewRecipe(p_Name)
	return {
		name = p_Name,
		version = 1,
		guid = tostring(GenerateGuid()):upper(),
		members = {},
		connections = {},
		history = {},
	}
end

local function ValidName(p_Name)
	return type(p_Name) == 'string' and p_Name ~= '' and #p_Name <= 64 and p_Name:match('^[%w _%-%.]+$') ~= nil
end

---Commit `p_Recipe` (already a new version) after proving it builds on this realm. On failure the
---previous recipe is restored and nothing is stored or published.
---@return boolean ok, string|nil err
function AssetManager:Commit(p_Recipe, p_Previous, p_Author, p_Change)
	AssetFactory:SetRecipe(p_Recipe)
	local s_BP, s_Err = AssetFactory:Materialize(p_Recipe)

	if s_BP == nil then
		if p_Previous ~= nil then
			AssetFactory:SetRecipe(p_Previous)
		else
			AssetFactory:RemoveRecipe(p_Recipe.name)
		end

		return false, s_Err
	end

	local s_IsStored = DataBaseManager:Transaction(function()
		if not self:Store(p_Recipe) then
			return false
		end

		if p_Previous == nil then
			-- A deleted asset of this name keeps its versions for Restore.
			SQL:Query('DELETE FROM ' .. VERSIONS_TABLE .. ' WHERE name = ?', p_Recipe.name)
		end

		self:KeepVersion(p_Recipe, p_Author, p_Change)

		return true
	end)

	if not s_IsStored then
		if p_Previous ~= nil then
			AssetFactory:SetRecipe(p_Previous)
		else
			AssetFactory:RemoveRecipe(p_Recipe.name)
		end

		return false, 'database write failed'
	end

	return true
end

---A new version of `p_Recipe` (a deep copy with a fresh guid and the old one in its history).
local function NextVersion(p_Recipe)
	local s_Next = AssetFactory.DeepCopyTable(p_Recipe)

	s_Next.history = s_Next.history or {}
	s_Next.history[#s_Next.history + 1] = p_Recipe.guid
	s_Next.version = (p_Recipe.version or 0) + 1
	s_Next.guid = tostring(GenerateGuid()):upper()

	return s_Next
end

---Create an empty asset (a new GameObject from nothing), or one with the given initial members, on which p_Ops run.
---@return boolean ok, table|string recipe or error
function AssetManager:Create(p_Name, p_Members, p_Connections, p_Author, p_Ops)
	if not ValidName(p_Name) then
		return false, 'Use only letters, digits, spaces, _, - and . in the name of a prefab, 64 at most.'
	end

	if AssetFactory:GetRecipe(p_Name) ~= nil then
		return false, 'prefab ' .. p_Name .. ' already exists'
	end

	local s_Recipe = NewRecipe(p_Name)

	if p_Members ~= nil or p_Connections ~= nil then
		local s_Ops = {}

		for _, l_Member in ipairs(p_Members or {}) do
			s_Ops[#s_Ops + 1] = { op = 'addMember', member = l_Member }
		end

		for _, l_Connection in ipairs(p_Connections or {}) do
			s_Ops[#s_Ops + 1] = { op = 'connect', connection = l_Connection }
		end

		for _, l_Op in ipairs(p_Ops or {}) do
			s_Ops[#s_Ops + 1] = l_Op
		end

		local s_Ok, s_Err = self:ApplyOps(s_Recipe, s_Ops)

		if not s_Ok then
			return false, s_Err
		end
	end

	local s_Ok, s_Err = self:Commit(s_Recipe, nil, p_Author, 'Create')

	if not s_Ok then
		return false, s_Err
	end

	BlueprintLayouts:ClearPrefab(p_Name)
	self:Publish({ s_Recipe })
	m_Logger:Write('Created asset ' .. p_Name .. ' (' .. #(s_Recipe.members or {}) .. ' members) ' .. s_Recipe.guid)

	return true, s_Recipe
end

---A variant of `p_Base`: no members of its own, only overrides recorded over the base.
function AssetManager:CreateVariant(p_Name, p_Base, p_Author)
	if not ValidName(p_Name) then
		return false, 'Use only letters, digits, spaces, _, - and . in the name of a prefab, 64 at most.'
	end

	if AssetFactory:GetRecipe(p_Name) ~= nil then
		return false, 'prefab ' .. p_Name .. ' already exists'
	end

	if AssetFactory:GetRecipe(p_Base) == nil then
		return false, 'no such base prefab: ' .. tostring(p_Base)
	end

	local s_Recipe = NewRecipe(p_Name)
	s_Recipe.members = nil
	s_Recipe.connections = nil
	s_Recipe.base = p_Base
	s_Recipe.ops = {}

	local s_Ok, s_Err = self:Commit(s_Recipe, nil, p_Author, 'Create')

	if not s_Ok then
		return false, s_Err
	end

	BlueprintLayouts:ClearPrefab(p_Name)
	self:Publish({ s_Recipe })
	BlueprintLayouts:CopyPrefab(p_Base, p_Name)

	return true, s_Recipe
end

local function FindMember(p_Members, p_Key)
	for i, l_Member in ipairs(p_Members or {}) do
		if tostring(l_Member.key):upper() == tostring(p_Key):upper() then
			return i, l_Member
		end
	end
end

---The members and connections the recipe builds with: its own lists, or base + ops for a variant.
local function EffectiveLists(p_Recipe)
	if p_Recipe.base == nil then
		return p_Recipe.members or {}, p_Recipe.connections or {}
	end

	local s_Members, s_Connections = AssetFactory:Effective(p_Recipe)

	return s_Members or {}, s_Connections or {}
end

local function HasConnection(p_Connections, p_Id)
	for _, l_Connection in ipairs(p_Connections) do
		if tostring(l_Connection.id):upper() == tostring(p_Id):upper() then
			return true
		end
	end

	return false
end

---Why a member cannot have its Stream Realm, or nil.
local function StreamProblem(p_Member)
	local s_Leaf = (p_Member.fields or {}).streamRealm

	return s_Leaf and EbxEdits.StreamProblem('streamRealm', s_Leaf.value)
end

---Why an author cannot give a field of a member this value, or nil. A saved prefab can have it (AssetManager:LeftOutValues).
---@param p_Leaf table { value, ref }
local function ValueProblem(p_Field, p_Leaf)
	return EbxEdits.StreamProblem(p_Field, p_Leaf.value) or
		AssetFactory.IsLost(p_Leaf) and 'This level does not have what ' .. tostring(p_Field) .. ' refers to.' or nil
end

---Normalize a member definition coming from a client/harness: a key, a type, a blueprint reference
---for references, plain tables only.
local function NormalizeMember(p_Member)
	if type(p_Member) ~= 'table' then
		return nil, 'member must be a table'
	end

	local s_Member = AssetFactory.DeepCopyTable(p_Member)
	s_Member.key = tostring(s_Member.key or GenerateGuid()):upper()
	s_Member.typeName = tostring(s_Member.typeName or 'ReferenceObjectData')

	if _G[s_Member.typeName] == nil then
		return nil, 'unknown type ' .. s_Member.typeName
	end

	for l_Name, l_Leaf in pairs(s_Member.fields or {}) do
		local s_Problem = ValueProblem(l_Name, l_Leaf)

		if s_Problem ~= nil then
			return nil, s_Problem
		end
	end

	return s_Member
end

---The recipe that an asset had in a kept version, or nil.
function AssetManager:KeptVersion(p_Name, p_Version)
	local s_Rows = SQL:Query('SELECT data FROM ' .. VERSIONS_TABLE .. ' WHERE name = ? AND version = ?', p_Name,
		tonumber(p_Version))

	return s_Rows and s_Rows[1] and json.decode(s_Rows[1].data) or nil
end

local function HasSameContent(p_A, p_B)
	for _, l_List in ipairs({ 'members', 'connections', 'ops' }) do
		if not EbxEdits.SameValue(p_A[l_List] or {}, p_B[l_List] or {}) then
			return false
		end
	end

	return true
end

---Gives `p_Recipe` the content that it had in a kept version.
---@param p_From number|nil the version whose content it must have now, so that an undo leaves the work of other authors
---@return string|nil err
function AssetManager:GoBack(p_Recipe, p_Version, p_From)
	local s_Name = 'Version ' .. tostring(p_Version):gsub('%.0$', '') .. ' of ' .. p_Recipe.name
	local s_Old = self:KeptVersion(p_Recipe.name, p_Version)

	if s_Old == nil then
		return s_Name .. ' isn\'t in the library any more. It keeps the last ' .. KEPT_VERSIONS .. ' versions.'
	end

	local s_From = p_From and self:KeptVersion(p_Recipe.name, p_From)

	if p_From ~= nil and (s_From == nil or not HasSameContent(p_Recipe, s_From)) then
		return p_Recipe.name .. ' was changed by someone else since. To get the old version back, choose it in the list of versions.'
	end

	for l_Name, _ in pairs(AssetFactory:Dependencies(s_Old)) do
		if AssetFactory:GetRecipe(l_Name) == nil then
			return s_Name .. ' needs ' .. l_Name .. ', which was deleted.'
		end

		if AssetFactory:DependsOn(l_Name, p_Recipe.name) then
			return s_Name .. ' holds ' .. l_Name .. ', which now holds ' .. p_Recipe.name .. '.'
		end
	end

	p_Recipe.members, p_Recipe.connections, p_Recipe.ops = s_Old.members, s_Old.connections, s_Old.ops
end

---Apply ops to `p_Recipe` IN PLACE (the caller hands a fresh version). Variants record them.
---@return boolean ok, string|nil err
function AssetManager:ApplyOps(p_Recipe, p_Ops)
	local s_IsVariant = p_Recipe.base ~= nil

	for i, l_Op in ipairs(p_Ops or {}) do
		local s_Kind = l_Op.op
		local s_Err = nil

		if s_Kind == 'addMember' then
			local s_Member, s_MErr = NormalizeMember(l_Op.member)

			if s_Member == nil then
				s_Err = s_MErr
			elseif FindMember((EffectiveLists(p_Recipe)), s_Member.key) ~= nil then
				-- A redo replayed after a refused undo must not add the member a second time.
				s_Err = 'member ' .. s_Member.key .. ' already exists'
			elseif s_Member.blueprint ~= nil and s_Member.blueprint.asset ~= nil and
				(s_Member.blueprint.asset == p_Recipe.name or AssetFactory:DependsOn(s_Member.blueprint.asset, p_Recipe.name)) then
				s_Err = 'nesting ' .. s_Member.blueprint.asset .. ' into ' .. p_Recipe.name .. ' would be a cycle'
			elseif s_IsVariant then
				p_Recipe.ops[#p_Recipe.ops + 1] = { op = 'add', member = s_Member }
			else
				local s_Index = tonumber(l_Op.index)

				if s_Index ~= nil and s_Index >= 1 and s_Index <= #p_Recipe.members + 1 then
					table.insert(p_Recipe.members, s_Index, s_Member)
				else
					p_Recipe.members[#p_Recipe.members + 1] = s_Member
				end
			end
		elseif s_Kind == 'removeMember' then
			if s_IsVariant then
				p_Recipe.ops[#p_Recipe.ops + 1] = { op = 'remove', key = tostring(l_Op.key):upper() }
			else
				local s_Index = FindMember(p_Recipe.members, l_Op.key)

				if s_Index == nil then
					s_Err = 'no member ' .. tostring(l_Op.key)
				else
					table.remove(p_Recipe.members, s_Index)

					-- Connections to it go with it.
					for c = #p_Recipe.connections, 1, -1 do
						local s_C = p_Recipe.connections[c]

						if tostring(s_C.source):upper() == tostring(l_Op.key):upper() or
							tostring(s_C.target):upper() == tostring(l_Op.key):upper() then
							table.remove(p_Recipe.connections, c)
						end
					end
				end
			end
		elseif s_Kind == 'moveMember' then
			if s_IsVariant then
				s_Err = 'a variant can\'t reorder its base members'
			else
				local s_From, s_Member = FindMember(p_Recipe.members, l_Op.key)
				local s_To = tonumber(l_Op.index)

				if s_From == nil or s_To == nil or s_To < 1 or s_To > #p_Recipe.members then
					s_Err = 'bad move of ' .. tostring(l_Op.key) .. ' to ' .. tostring(l_Op.index)
				else
					table.remove(p_Recipe.members, s_From)
					table.insert(p_Recipe.members, s_To, s_Member)
				end
			end
		elseif s_Kind == 'setField' or s_Kind == 'clearField' then
			s_Err = s_Kind == 'setField' and ValueProblem(l_Op.field, l_Op) or nil

			if s_Err ~= nil then
				-- Refused below.
			elseif s_IsVariant then
				if s_Kind == 'clearField' then
					s_Err = 'use revertOverride on a variant'
				else
					p_Recipe.ops[#p_Recipe.ops + 1] = { op = 'set', key = tostring(l_Op.key):upper(), field = l_Op.field,
						type = l_Op.type, value = l_Op.value, ref = l_Op.ref }
				end
			else
				local _, s_Member = FindMember(p_Recipe.members, l_Op.key)

				if s_Member == nil then
					s_Err = 'no member ' .. tostring(l_Op.key)
				else
					s_Member.fields = s_Member.fields or {}

					if s_Kind == 'clearField' then
						s_Member.fields[l_Op.field] = nil
					else
						s_Member.fields[l_Op.field] = { type = l_Op.type, value = l_Op.value, ref = l_Op.ref }
					end
				end
			end
		elseif s_Kind == 'setTransform' then
			if s_IsVariant then
				p_Recipe.ops[#p_Recipe.ops + 1] = { op = 'transform', key = tostring(l_Op.key):upper(), transform = l_Op.transform }
			else
				local _, s_Member = FindMember(p_Recipe.members, l_Op.key)

				if s_Member == nil then
					s_Err = 'no member ' .. tostring(l_Op.key)
				else
					s_Member.transform = l_Op.transform
				end
			end
		elseif s_Kind == 'setMember' then
			local _, s_Member = FindMember((EffectiveLists(p_Recipe)), l_Op.key)

			if s_Member == nil or type(l_Op.member) ~= 'table' then
				s_Err = 'no member ' .. tostring(l_Op.key)
			elseif s_IsVariant then
				p_Recipe.ops[#p_Recipe.ops + 1] = { op = 'member', key = tostring(l_Op.key):upper(), member = l_Op.member }
			else
				AssetFactory.SetMemberState(s_Member, l_Op.member)
			end
		elseif s_Kind == 'connect' then
			local s_C = AssetFactory.DeepCopyTable(l_Op.connection or {})

			if s_C.kind ~= 'property' and s_C.kind ~= 'link' and s_C.kind ~= 'event' then
				s_Err = 'a connection kind is property, link or event'
			elseif s_C.source == nil or s_C.target == nil or s_C.sourceField == nil or s_C.targetField == nil then
				s_Err = 'a connection needs source, sourceField, target and targetField'
			else
				s_C.id = tostring(s_C.id or GenerateGuid()):upper()
				s_C.source = tostring(s_C.source):upper()
				s_C.target = tostring(s_C.target):upper()

				local s_Members, s_Connections = EffectiveLists(p_Recipe)

				if HasConnection(s_Connections, s_C.id) then
					s_Err = 'connection ' .. s_C.id .. ' already exists'
				elseif FindMember(s_Members, s_C.source) == nil or FindMember(s_Members, s_C.target) == nil then
					s_Err = 'a connection needs both ends to be members of ' .. p_Recipe.name
				elseif s_IsVariant then
					p_Recipe.ops[#p_Recipe.ops + 1] = { op = 'connect', connection = s_C }
				else
					p_Recipe.connections[#p_Recipe.connections + 1] = s_C
				end
			end
		elseif s_Kind == 'disconnect' then
			if s_IsVariant then
				p_Recipe.ops[#p_Recipe.ops + 1] = { op = 'disconnect', id = tostring(l_Op.id):upper() }
			else
				local s_Found = false

				for c = #p_Recipe.connections, 1, -1 do
					if tostring(p_Recipe.connections[c].id):upper() == tostring(l_Op.id):upper() then
						table.remove(p_Recipe.connections, c)
						s_Found = true
					end
				end

				if not s_Found then
					s_Err = 'no connection ' .. tostring(l_Op.id)
				end
			end
		elseif s_Kind == 'revertOverride' then
			local s_Index = tonumber(l_Op.index)

			if not s_IsVariant then
				s_Err = 'only a variant has overrides to revert'
			elseif s_Index == nil or p_Recipe.ops[s_Index] == nil then
				s_Err = 'no override #' .. tostring(l_Op.index)
			else
				table.remove(p_Recipe.ops, s_Index)
			end
		elseif s_Kind == 'goBack' then
			s_Err = self:GoBack(p_Recipe, l_Op.version, l_Op.from)

			if s_Err ~= nil then
				return false, s_Err
			end
		else
			s_Err = 'unknown op ' .. tostring(s_Kind)
		end

		if s_Err ~= nil then
			return false, 'op ' .. i .. ' (' .. tostring(s_Kind) .. '): ' .. s_Err
		end
	end

	return true
end

---Edit an asset: one batch of ops = one new version. Dependents (variants of it, assets nesting it)
---get a new version too, and every live instance of a changed asset is moved onto its new version.
---`p_Change` says what the author did, for the list of versions.
---@return boolean ok, table|string recipe or error, table|nil changed asset names, string|nil note for the author
function AssetManager:Edit(p_Name, p_Ops, p_Sender, p_Change)
	local s_Current = AssetFactory:GetRecipe(p_Name)

	if s_Current == nil then
		return false, 'no such prefab: ' .. tostring(p_Name)
	end

	local s_Previous = AssetFactory.ShallowCopy(AssetFactory.m_Recipes)
	local s_Next = NextVersion(s_Current)
	local s_Ok, s_Err = self:ApplyOps(s_Next, p_Ops)

	if not s_Ok then
		return false, s_Err
	end

	s_Ok, s_Err = self:Commit(s_Next, s_Current, p_Sender, p_Change)

	if not s_Ok then
		return false, s_Err
	end

	AssetParts:KeepRecipes(s_Previous)

	local s_Changed = { s_Next }
	local s_ChangedNames = { [p_Name] = true }

	-- Dependents, transitively: their containers reference the OLD version's containers, so each
	-- needs a new version built against the new one. Their own data does not change -- this is
	-- the "tracks its source" half of nesting and variants.
	local s_Progress = true
	local s_Guard = 0

	while s_Progress and s_Guard < 32 do
		s_Progress = false
		s_Guard = s_Guard + 1

		for l_Name, l_Recipe in pairs(AssetFactory.m_Recipes) do
			if not s_ChangedNames[l_Name] then
				for l_Dep, _ in pairs(AssetFactory:Dependencies(l_Recipe)) do
					if s_ChangedNames[l_Dep] then
						local s_DepNext = NextVersion(l_Recipe)
						local s_DepOk, s_DepErr = self:Commit(s_DepNext, l_Recipe, p_Sender, 'New version of ' .. l_Dep)

						if s_DepOk then
							s_Changed[#s_Changed + 1] = s_DepNext
						else
							m_Logger:Error('Dependent asset ' .. l_Name .. ' no longer builds after ' .. p_Name ..
								' changed: ' .. tostring(s_DepErr) .. ' (kept at its previous version)')
						end

						s_ChangedNames[l_Name] = true
						s_Progress = true
						break
					end
				end
			end
		end
	end

	self:Publish(s_Changed)
	local s_Moved, s_Note = self:RespawnInstances(s_ChangedNames, p_Sender)

	m_Logger:Write('Asset ' .. p_Name .. ' -> v' .. s_Next.version .. ' (' .. #s_Changed .. ' asset(s) changed, ' ..
		s_Moved .. ' instance(s) respawned)')

	return true, s_Next, s_ChangedNames, s_Note
end

---Is this live object an instance (a spawned ROOT) of one of the named assets, on an old version?
function AssetManager:IsStaleInstance(p_GO, p_Names)
	if p_GO == nil or p_GO.isDeleted or p_GO.blueprintCtrRef == nil then
		return false
	end

	if p_GO.origin ~= GameObjectOriginType.Custom then
		return false
	end

	local s_Name = AssetFactory:AssetNameOf(p_GO.blueprintCtrRef.instanceGuid)

	if s_Name == nil or not p_Names[s_Name] then
		return false
	end

	local s_Recipe = AssetFactory:GetRecipe(s_Name)

	return s_Recipe ~= nil and tostring(p_GO.blueprintCtrRef.instanceGuid):upper() ~= tostring(s_Recipe.guid):upper()
end

---The parts of a kind of report of AssetParts:Update in all placed prefabs, for example "A, B in 2 placed prefabs", or nil.
local function PartsIn(p_Reports, p_Kind)
	local s_Names, s_IsNamed, s_Count = {}, {}, 0

	for _, l_Report in ipairs(p_Reports) do
		for _, l_Name in ipairs(l_Report[p_Kind]) do
			local s_Name = l_Name:gsub('.*/', '')

			if not s_IsNamed[s_Name] then
				s_IsNamed[s_Name] = true
				table.insert(s_Names, s_Name)
			end
		end

		if #l_Report[p_Kind] > 0 then
			s_Count = s_Count + 1
		end
	end

	if s_Count == 0 then
		return nil
	end

	return table.concat(s_Names, ', ') .. ' in ' .. s_Count .. ' placed prefab' .. (s_Count == 1 and '' or 's')
end

---What an edit did to local changes that it could not keep as they were, for the author, or nil.
local function NoteOf(p_Reports)
	local s_Unwired, s_Removed = PartsIn(p_Reports, 'unwired'), PartsIn(p_Reports, 'removed')
	local s_Notes = {}

	if s_Unwired ~= nil then
		s_Notes[#s_Notes + 1] = 'The wire doesn\'t reach ' .. s_Unwired ..
			', because of local changes. The changes stay. Reset the part in the panel Prefab to connect it.'
	end

	if s_Removed ~= nil then
		s_Notes[#s_Notes + 1] = 'The new version doesn\'t have ' .. s_Removed .. ', which had local changes.'
	end

	return #s_Notes > 0 and table.concat(s_Notes, ' ') or nil
end

---Respawn (same editor guid, transform, overrides, parent) every live instance of the named assets that is
---not on the current version, with the local changes of its parts. An instance inside another one comes with that one.
---Ordinary commands, so every realm and every late joiner gets the same result through the usual sync.
---@return integer count, string|nil note for the author
function AssetManager:RespawnInstances(p_Names, p_Sender)
	local s_Spawns, s_Reports = {}, {}

	local function IsInStaleInstance(p_GO)
		local s_Parent = p_GO.parentData.guid and GameObjectManager:GetGameObject(p_GO.parentData.guid)

		return s_Parent ~= nil and (self:IsStaleInstance(s_Parent, p_Names) or IsInStaleInstance(s_Parent))
	end

	for _, l_GO in pairs(GameObjectManager.m_GameObjects) do
		if self:IsStaleInstance(l_GO, p_Names) and not IsInStaleInstance(l_GO) then
			local s_Data = l_GO:GetGameObjectTransferData()

			s_Data.gameEntities = nil
			s_Data.isDeleted = false
			s_Data.parts = GameObjectManager:GetChangedParts(l_GO)

			s_Reports[#s_Reports + 1] = AssetParts:Update(s_Data)

			s_Spawns[#s_Spawns + 1] = {
				type = CommandActionType.SpawnGameObjectCommand,
				sender = p_Sender or 'asset',
				gameObjectTransferData = s_Data,
			}
		end
	end

	ServerTransactionManager:QueueCommands(s_Spawns)

	return #s_Spawns, NoteOf(s_Reports)
end

---Live instances (roots) of an asset, any version.
function AssetManager:InstancesOf(p_Name)
	local s_Out = {}

	for _, l_GO in pairs(GameObjectManager.m_GameObjects) do
		if l_GO ~= nil and not l_GO.isDeleted and l_GO.origin == GameObjectOriginType.Custom and
			l_GO.blueprintCtrRef ~= nil and AssetFactory:AssetNameOf(l_GO.blueprintCtrRef.instanceGuid) == p_Name then
			s_Out[#s_Out + 1] = l_GO
		end
	end

	return s_Out
end

function AssetManager:Delete(p_Name)
	if AssetFactory:GetRecipe(p_Name) == nil then
		return false, 'no such prefab: ' .. tostring(p_Name)
	end

	if #self:InstancesOf(p_Name) > 0 then
		return false, 'prefab ' .. p_Name .. ' is still used in the level. Delete its uses first.'
	end

	if self:AssetsUsedBy(LeftOutObjects:Kept())[p_Name] then
		return false, 'This project still has a use of the prefab ' .. p_Name .. ' that didn\'t load. Remove it in the Output Log first.'
	end

	for l_Name, l_Recipe in pairs(AssetFactory.m_Recipes) do
		if l_Name ~= p_Name and AssetFactory:Dependencies(l_Recipe)[p_Name] then
			return false, 'prefab ' .. l_Name .. ' uses ' .. p_Name
		end
	end

	if not SQL:Query('DELETE FROM ' .. TABLE .. ' WHERE name = ?', p_Name) then
		return false, 'database delete failed'
	end

	-- Its built containers stay pinned until the level ends: entities built from them may still be
	-- tearing down. Only the recipe goes, so it can no longer be spawned or listed.
	AssetFactory:RemoveRecipe(p_Name)
	self:Publish({}, { p_Name })

	return true
end

---Brings back a deleted asset with its versions, for the undo of a delete.
---@return boolean ok, table|string recipe or error
function AssetManager:Restore(p_Name)
	if AssetFactory:GetRecipe(p_Name) ~= nil then
		return false, 'prefab ' .. p_Name .. ' already exists'
	end

	local s_Rows = SQL:Query('SELECT data FROM ' .. VERSIONS_TABLE .. ' WHERE name = ? ORDER BY version DESC LIMIT 1', p_Name)
	local s_Recipe = s_Rows and s_Rows[1] and json.decode(s_Rows[1].data)

	if not s_Recipe then
		return false, tostring(p_Name) .. ' isn\'t in the library any more'
	end

	AssetFactory:SetRecipe(s_Recipe)
	local s_BP, s_Err = AssetFactory:Materialize(s_Recipe)

	if s_BP == nil or not self:Store(s_Recipe) then
		AssetFactory:RemoveRecipe(p_Name)

		return false, s_Err or 'database write failed'
	end

	self:Publish({ s_Recipe })

	return true, s_Recipe
end

---Spawn an instance of an asset (the ordinary spawn command, so every realm builds it).
---@return boolean ok, string guid|err
function AssetManager:Place(p_Name, p_Transform, p_Sender, p_ParentData, p_Guid)
	local s_Recipe = AssetFactory:GetRecipe(p_Name)

	if s_Recipe == nil then
		return false, 'no such prefab: ' .. tostring(p_Name)
	end

	if type(p_Transform) == 'table' then
		p_Transform = AssetFactory.TableToTransform(p_Transform)
	end

	local s_Guid = tostring(p_Guid or GenerateCustomGuid()):upper()

	ServerTransactionManager:QueueCommands({ {
		type = CommandActionType.SpawnGameObjectCommand,
		sender = p_Sender or 'asset',
		gameObjectTransferData = {
			guid = s_Guid,
			name = ASSET_NAME_PREFIX .. p_Name,
			blueprintCtrRef = {
				typeName = 'SpatialPrefabBlueprint',
				name = ASSET_NAME_PREFIX .. p_Name,
				partitionGuid = AssetFactory.PartitionGuidOf(p_Name),
				instanceGuid = tostring(s_Recipe.guid),
			},
			parentData = p_ParentData or GameObjectParentData:GetRootParentData(),
			transform = p_Transform or LinearTransform(),
			variation = 0,
			isDeleted = false,
			isEnabled = true,
		},
	} })

	return true, s_Guid
end

---Group placed objects under a NEW root: an asset whose members are references to each object's
---blueprint (an asset instance becomes a nested asset), at its transform relative to the first object
---(the pivot). The objects stay.
---@return boolean ok, table recipe | string error
function AssetManager:CreateFromSelection(p_Name, p_Guids, p_Author)
	local s_Members, s_Err = AssetParts:MembersOf(p_Guids)

	if s_Members == nil then
		return false, s_Err
	end

	return self:Create(p_Name, s_Members, nil, p_Author)
end

-- ---------------------------------------------------------------------------------------------
-- Project save / load / bake

---Every asset a set of live objects needs: those they are instances of, plus everything those nest or
---derive from, transitively. Names.
function AssetManager:AssetsUsedBy(p_GameObjects)
	local s_Out = {}

	local function Add(p_Name, p_Depth)
		if p_Name == nil or s_Out[p_Name] or p_Depth > 16 then
			return
		end

		local s_Recipe = AssetFactory:GetRecipe(p_Name)

		if s_Recipe == nil then
			return
		end

		s_Out[p_Name] = true

		for l_Dep, _ in pairs(AssetFactory:Dependencies(s_Recipe)) do
			Add(l_Dep, p_Depth + 1)
		end
	end

	for _, l_GO in pairs(p_GameObjects) do
		if l_GO ~= nil and not l_GO.isDeleted and l_GO.blueprintCtrRef ~= nil then
			Add(AssetFactory:AssetNameOf(l_GO.blueprintCtrRef.instanceGuid), 0)
		end
	end

	return s_Out
end

---Adds the guids of the new records in the value of a field.
local function AddRecordGuids(p_Value, p_Guids)
	if type(p_Value) ~= 'table' then
		return
	end

	if p_Value.type ~= nil and p_Value.guid ~= nil then
		p_Guids[tostring(p_Value.guid):upper()] = true
	end

	for _, l_Value in pairs(p_Value) do
		AddRecordGuids(l_Value, p_Guids)
	end
end

---An asset's CURRENT version as a standalone partition (PartitionSerializer's JSON shape): the
---blueprint, its members, their connections. References to stock blueprints keep their own partition;
---a nested asset is a reference into that asset's partition. `$guid` is the asset's partition guid
---and `$primaryInstance` the version guid, which is what the project's objects name -- so the
---generator's blueprint-wide path (empty object guid) repoints every placed instance at the baked
---copy and registers it (LevelLoaderGen ebx_json.build_override_partitions).
function AssetManager:SerializeAsset(p_Recipe)
	local s_BP, s_Err = AssetFactory:Materialize(p_Recipe)

	if s_BP == nil then
		return nil, s_Err
	end

	local s_Version = tostring(p_Recipe.guid):upper()
	local s_RefMap = {}
	local s_RecordGuids = {}
	local s_Members = AssetFactory:Effective(p_Recipe) or {}

	for _, l_Member in ipairs(s_Members) do
		local s_Ref = l_Member.blueprint
		AddRecordGuids(l_Member.fields, s_RecordGuids)

		if type(s_Ref) == 'table' and s_Ref.asset ~= nil then
			local s_Nested = AssetFactory:GetRecipe(s_Ref.asset)

			if s_Nested ~= nil then
				s_RefMap[tostring(s_Nested.guid):upper()] = {
					instanceGuid = tostring(s_Nested.guid):upper(),
					partitionGuid = AssetFactory.PartitionGuidOf(s_Nested.name),
				}
			end
		elseif type(s_Ref) == 'table' and s_Ref.instanceGuid ~= nil and s_Ref.partitionGuid ~= nil then
			-- VEXT reports no partition guid for a container reached through another one; the
			-- recipe knows it.
			s_RefMap[tostring(s_Ref.instanceGuid):upper()] = {
				instanceGuid = tostring(s_Ref.instanceGuid):upper(),
				partitionGuid = tostring(s_Ref.partitionGuid):upper(),
			}
		end
	end

	local s_PrevMap, s_PrevFilter = PartitionSerializer.m_RefMap, PartitionSerializer.m_RuntimeFilter

	PartitionSerializer.m_RefMap = s_RefMap
	PartitionSerializer.m_RuntimeFilter = function(p_Guid)
		return s_RecordGuids[p_Guid] or AssetFactory:OwnerVersionOf(p_Guid) == s_Version
	end

	local s_Ok, s_Partition = pcall(function()
		return PartitionSerializer:SerializeCloneSubtree(s_BP, 'MapEditorAssets/' .. tostring(p_Recipe.name))
	end)

	PartitionSerializer.m_RefMap, PartitionSerializer.m_RuntimeFilter = s_PrevMap, s_PrevFilter

	if not s_Ok or s_Partition == nil then
		return nil, tostring(s_Partition)
	end

	s_Partition['$guid'] = AssetFactory.PartitionGuidOf(p_Recipe.name)
	s_Partition['$primaryInstance'] = s_Version

	return s_Partition
end

---The current version of the asset that p_Name names (ASSET_NAME_PREFIX and its name) as a partition, or nil.
function AssetManager:PartitionOf(p_Name)
	local s_Name = tostring(p_Name)
	local s_Recipe = s_Name:sub(1, #ASSET_NAME_PREFIX) == ASSET_NAME_PREFIX and
		AssetFactory:GetRecipe(s_Name:sub(#ASSET_NAME_PREFIX + 1))

	return s_Recipe and (self:SerializeAsset(s_Recipe)) or nil
end

---Save: the recipe of every asset the project uses (so the project loads on a box whose library does
---not have them) and each one's baked partition (project_ebx, empty object guid). A recipe or partition
---that cannot be written fails the save. An asset that does not serialize keeps its editable recipe and
---has no partition, which BuildLevel reports as a missing bake. An asset of LeftOutObjects has none either, because the
---build leaves its uses out.
---@return boolean ok, string|nil error, string[] assets without a bake
function AssetManager:SaveIntoProject(p_HeaderId)
	local s_Names = {}

	for l_Name, _ in pairs(self:AssetsUsedBy(LeftOutObjects:WithLevel())) do
		s_Names[#s_Names + 1] = l_Name
	end

	table.sort(s_Names)

	local s_Assets = {}

	for _, l_Name in ipairs(s_Names) do
		s_Assets[#s_Assets + 1] = { name = l_Name, recipe = AssetFactory:GetRecipe(l_Name) }
	end

	local s_Ok, s_Err = DataBaseManager:SaveProjectAssets(p_HeaderId, s_Assets)

	if not s_Ok then
		return false, s_Err, {}
	end

	local s_Unbaked = {}
	local s_IsInLevel = self:AssetsUsedBy(GameObjectManager.m_GameObjects)

	for _, l_Asset in ipairs(s_Assets) do
		local s_Partition, s_BakeErr = nil, nil
		local s_Json = nil

		if s_IsInLevel[l_Asset.name] then
			s_Partition, s_BakeErr = self:SerializeAsset(l_Asset.recipe)
		end

		if s_Partition ~= nil then
			local s_JsonOk, s_Encoded = pcall(function() return json.encode(s_Partition) end)
			s_Json = s_JsonOk and s_Encoded or nil
			s_BakeErr = s_JsonOk and s_BakeErr or tostring(s_Encoded)
		end

		if not s_IsInLevel[l_Asset.name] then
			m_Logger:Write('Stored asset ' .. l_Asset.name .. ' without a bake: the level could not load its uses')
		elseif s_Json == nil then
			m_Logger:Error('Could not bake asset ' .. l_Asset.name .. ': ' .. tostring(s_BakeErr))
			s_Unbaked[#s_Unbaked + 1] = l_Asset.name
		elseif not DataBaseManager:SaveProjectEbx(p_HeaderId, '', 'MapEditorAssets/' .. l_Asset.name, s_Json) then
			return false, 'Couldn\'t store the bake of prefab ' .. l_Asset.name .. ' with the project', {}
		end
	end

	if #s_Assets > 0 then
		m_Logger:Write('Stored ' .. #s_Assets .. ' asset(s) with project ' .. tostring(p_HeaderId))
	end

	return true, nil, s_Unbaked
end

---Load: before the project's objects spawn, make sure every asset it saved is known. An asset the
---library lacks is imported as saved (same guids, so the saved objects resolve). One the library has
---is NOT overwritten: the library's current version is what instances follow; the saved version's guid
---is added to its history so the saved objects still resolve to it. Clients get the whole library.
---@param p_Assets table[]|nil the project's { name, recipe } (ProjectManager:ExportProject's "assets")
---@return string[] problems one per saved asset that could not be restored or does not build
function AssetManager:RestoreFromProject(p_Assets)
	local s_Problems = {}
	local s_Imported = {}
	local s_SavedRecipes = AssetFactory.ShallowCopy(AssetFactory.m_Recipes)

	for _, l_Asset in ipairs(p_Assets or {}) do
		local s_Saved = l_Asset.recipe

		if type(s_Saved) ~= 'table' or s_Saved.guid == nil then
			s_Problems[#s_Problems + 1] = 'Prefab ' .. tostring(l_Asset.name) .. ': the saved recipe is unreadable'
		else
			local s_Current = AssetFactory:GetRecipe(s_Saved.name)
			s_SavedRecipes[s_Saved.name] = s_Saved

			if s_Current == nil then
				AssetFactory:SetRecipe(s_Saved)
				s_Imported[#s_Imported + 1] = s_Saved

				if not self:Store(s_Saved) then
					s_Problems[#s_Problems + 1] = 'Prefab ' .. tostring(s_Saved.name) .. ' couldn\'t be added to the library'
				end

				self:KeepVersion(s_Saved, nil, 'From a project')
			elseif tostring(s_Current.guid):upper() ~= tostring(s_Saved.guid):upper() then
				local s_Known = false

				for _, l_Old in ipairs(s_Current.history or {}) do
					if tostring(l_Old):upper() == tostring(s_Saved.guid):upper() then
						s_Known = true
					end
				end

				if not s_Known then
					s_Current.history = s_Current.history or {}
					s_Current.history[#s_Current.history + 1] = tostring(s_Saved.guid):upper()
					AssetFactory:SetRecipe(s_Current)

					if not self:Store(s_Current) then
						s_Problems[#s_Problems + 1] = 'Prefab ' .. tostring(s_Current.name) .. ': its library entry couldn\'t be updated'
					end
				end
			end
		end
	end

	AssetParts:KeepRecipes(s_SavedRecipes)

	for _, l_Recipe in ipairs(s_Imported) do
		local s_BP, s_Err = AssetFactory:Materialize(l_Recipe)

		if s_BP == nil then
			s_Problems[#s_Problems + 1] = 'Imported prefab ' .. tostring(l_Recipe.name) .. ' doesn\'t build: ' .. tostring(s_Err)
		end
	end

	NetEvents:Broadcast('MapEditor:Assets', self:PayloadFor(self:LibraryInOrder(), nil, true))

	return s_Problems
end

---What AssetFactory:BuildMember leaves out of the prefabs of a project, as lines for the Output Log.
---@param p_Assets table[]|nil as saved
---@return string[]
function AssetManager:LeftOutValues(p_Assets)
	local s_Lines = {}

	for _, l_Asset in ipairs(p_Assets or {}) do
		local s_Recipe = AssetFactory:GetRecipe(l_Asset.name)

		for _, l_Member in ipairs(s_Recipe and AssetFactory:Effective(s_Recipe) or {}) do
			local s_Problem = StreamProblem(l_Member)

			if s_Problem ~= nil then
				table.insert(s_Lines, ('%s in the prefab %s is shown without its Stream Realm. %s'):format(
					l_Member.label or l_Member.key, s_Recipe.name, s_Problem))
			end

			for l_Name, l_Leaf in pairs(l_Member.fields or {}) do
				if AssetFactory.IsLost(l_Leaf) then
					table.insert(s_Lines, ('%s in the prefab %s is shown without its %s, because this level does not have it.'):format(
						l_Member.label or l_Member.key, s_Recipe.name, l_Name))
				end
			end
		end
	end

	return s_Lines
end

-- ---------------------------------------------------------------------------------------------
-- NetEvents from the WebUI (MessageActions)

---@param p_History table|nil the history entry of the author, which takes the step back when it was refused
function AssetManager:Reply(p_Player, p_Ok, p_Result, p_History)
	if p_Player ~= nil then
		NetEvents:SendToLocal('MapEditorClient:AssetResult', p_Player, json.encode({ ok = p_Ok, result = p_Result,
			history = p_History }))
	end

	if not p_Ok then
		m_Logger:Error(tostring(p_Result))
	end
end

---Only a player whose editor finished joining may change the library: the same gate as editor commands.
function AssetManager:Authorize(p_Player)
	if p_Player ~= nil and ServerTransactionManager:IsPlayerReady(p_Player) then
		return true
	end

	self:Reply(p_Player, false, 'Wait until the editor has loaded.')

	return false
end

function AssetManager:OnNetCreate(p_Player, p_Json)
	if not self:Authorize(p_Player) then
		return
	end

	local s_Args = json.decode(p_Json or '{}') or {}
	local s_Ok, s_Result = self:Create(s_Args.name, s_Args.members, s_Args.connections, p_Player.name, s_Args.ops)

	if s_Ok and s_Args.from ~= nil then
		BlueprintLayouts:CopyPrefab(s_Args.from, s_Args.name)
	end

	self:Reply(p_Player, s_Ok, s_Ok and { name = s_Result.name } or s_Result)
end

function AssetManager:OnNetEdit(p_Player, p_Json)
	if not self:Authorize(p_Player) then
		return
	end

	local s_Args = json.decode(p_Json or '{}') or {}
	local s_Ok, s_Result, _, s_Note = self:Edit(s_Args.name, s_Args.ops, p_Player.name, s_Args.change)

	-- What belongs to the edit, such as the delete of an object that became a member, runs only with it.
	if s_Ok and s_Args.commands ~= nil then
		ServerTransactionManager:OnInvokeCommands(p_Player, json.encode(s_Args.commands))
	end

	self:Reply(p_Player, s_Ok, s_Ok and { name = s_Result.name, version = s_Result.version, note = s_Note } or s_Result,
		s_Args.history)
end

function AssetManager:OnNetDelete(p_Player, p_Name)
	if not self:Authorize(p_Player) then
		return
	end

	local s_Ok, s_Result = self:Delete(p_Name)
	self:Reply(p_Player, s_Ok, s_Ok and { deleted = p_Name } or s_Result)
end

function AssetManager:OnNetRestore(p_Player, p_Name)
	if not self:Authorize(p_Player) then
		return
	end

	local s_Ok, s_Result = self:Restore(p_Name)
	self:Reply(p_Player, s_Ok, s_Ok and { name = p_Name } or s_Result)
end

function AssetManager:OnNetCreateVariant(p_Player, p_Json)
	if not self:Authorize(p_Player) then
		return
	end

	local s_Args = json.decode(p_Json or '{}') or {}
	local s_Ok, s_Result = self:CreateVariant(s_Args.name, s_Args.base, p_Player.name)
	self:Reply(p_Player, s_Ok, s_Ok and { name = s_Result.name } or s_Result)
end

function AssetManager:OnNetCreateFromSelection(p_Player, p_Json)
	if not self:Authorize(p_Player) then
		return
	end

	local s_Args = json.decode(p_Json or '{}') or {}
	-- The editor of the player replaces the objects itself, so that its History has the step.
	local s_Ok, s_Error = self:CreateFromSelection(s_Args.name, s_Args.guids, p_Player.name)
	self:Reply(p_Player, s_Ok, s_Ok and { name = s_Args.name } or s_Error)
end

function AssetManager:OnNetList(p_Player)
	NetEvents:SendTo('MapEditor:Assets', p_Player, self:PayloadFor(self:LibraryInOrder(), nil, true))
end

function AssetManager:OnNetListVersions(p_Player, p_Name)
	NetEvents:SendToLocal('MapEditorClient:AssetVersions', p_Player, json.encode({ name = p_Name, versions = self:VersionsOf(p_Name) }))
end

AssetManager = AssetManager()

return AssetManager
