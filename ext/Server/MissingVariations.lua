---@class MissingVariations
---The objects of the project whose variation the level does not have (ObjectVariations). They have another one until an author
---chooses, and the project keeps the one that they should have. Every author sees the list, and a build refuses while an object
---of the mod is in it. A choice is an ordinary command on the objects, so nothing about it is kept here.
MissingVariations = class 'MissingVariations'

-- In seconds.
local CHECK_TIME = 0.5

function MissingVariations:__init()
	self:Reset()

	Events:Subscribe('Level:Destroy', self, self.Reset)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
end

function MissingVariations:Reset()
	self.m_Elapsed = 0
	-- The last change of an object and the number of databases of variations that the last check knew.
	self.m_Checked = nil
	-- How many databases of variations _UseVariationsThatCame knew.
	self.m_UsedDatabases = nil
	-- What the authors have, as JSON.
	self.m_Groups = nil
end

local function _BlueprintOf(p_Reference)
	return ResourceManager:FindInstanceByGuid(Guid(tostring(p_Reference.partitionGuid)), Guid(tostring(p_Reference.instanceGuid)))
end

---The mesh that an author gave the object in place of that of its blueprint.
---@return string|nil instance
local function _ModelOf(p_Object)
	local s_Record = (p_Object.overrides or {})['object.mesh']

	return s_Record and tostring(Guid(s_Record.value.instance))
end

local function _IsPlaced(p_Object)
	return p_Object.origin == GameObjectOriginType.Custom and not p_Object.isDeleted
end

---@return string|nil
local function _NameOf(p_Variation)
	local s_Name = InstanceParser.m_ObjectVariations[p_Variation]

	return s_Name and s_Name:lastSegment()
end

---@return boolean
local function _IsMissing(p_Blueprint, p_Variation, p_Counts, p_Model)
	local _, s_IsMissing = ObjectVariations.Shown(p_Blueprint, p_Variation, p_Counts, p_Model)

	return s_IsMissing
end

-- 'Car: variation Red is not in this level.'
local function _TextOf(p_Group)
	local s_Variation = p_Group.variation == 0 and 'the default variation' or
		p_Group.variationName and 'variation ' .. p_Group.variationName or 'a variation without a name'

	return p_Group.name .. ': ' .. s_Variation .. ' is not in this level.'
end

---The objects without their variation, those with the same blueprint and variation together.
---@param p_Objects table game objects or saved objects
---@param p_Records table[] the objects of other levels that a save has (ProjectObjects:ExportForProject). A variation of
---another bundle does not count, because it is only in this session.
---@return table[] groups { key, name, blueprint, hasOtherModel, variation, variationName, variations, guids, members, text }.
---blueprint is { partition, instance }, variations are those that the level has, and members the parts of prefabs, as
---{ prefab, key }.
function MissingVariations:Find(p_Objects, p_Records)
	local s_Groups, s_ByKey = {}, {}
	local s_Bundles = {}

	for _, l_Record in ipairs(p_Records) do
		s_Bundles[l_Record.bundle.name] = true
	end

	local function IsInMod(p_Database)
		local s_Bundle = p_Database:match('^(object_%x+)/')

		return s_Bundle == nil or s_Bundles[s_Bundle] == true
	end

	local function GroupOf(p_Reference, p_Object)
		-- A variation from a saved project is a float.
		local s_Variation = math.tointeger(p_Object.variation or 0)
		local s_Model = _ModelOf(p_Object)
		local s_Key = tostring(p_Reference.instanceGuid):upper() .. '/' .. s_Variation

		if s_Model ~= nil then
			s_Key = s_Key .. '/' .. s_Model
		end

		if s_ByKey[s_Key] == nil then
			local s_Blueprint = _BlueprintOf(p_Reference)
			s_ByKey[s_Key] = false

			if s_Blueprint ~= nil and _IsMissing(s_Blueprint, s_Variation, IsInMod, s_Model) then
				local s_Variations = {}

				for _, l_Variation in ipairs(ObjectVariations.Of(s_Blueprint, IsInMod, s_Model)) do
					table.insert(s_Variations, { hash = l_Variation, name = _NameOf(l_Variation) })
				end

				local s_Group = {
					key = s_Key,
					name = Blueprint(s_Blueprint).name:lastSegment(),
					blueprint = { partition = tostring(p_Reference.partitionGuid), instance = tostring(p_Reference.instanceGuid) },
					hasOtherModel = s_Model ~= nil,
					variation = s_Variation,
					variationName = _NameOf(s_Variation),
					variations = s_Variations,
					guids = {},
					members = {}
				}
				s_Group.text = _TextOf(s_Group)
				s_ByKey[s_Key] = s_Group
				table.insert(s_Groups, s_Group)
			end
		end

		return s_ByKey[s_Key] or nil
	end

	for _, l_Object in pairs(p_Objects) do
		if _IsPlaced(l_Object) and l_Object.isEnabled ~= false and
			l_Object.blueprintCtrRef ~= nil and not AssetFactory:IsAssetGuid(l_Object.blueprintCtrRef.instanceGuid) then
			-- A part with the variation of its prefab is in members.
			local s_Part = l_Object.parentData ~= nil and AssetParts:OwnMemberOf(l_Object) or nil
			local s_IsMember = s_Part ~= nil and s_Part.variation == (l_Object.variation or 0) and
				_ModelOf(s_Part) == _ModelOf(l_Object)
			local s_Group = not s_IsMember and GroupOf(l_Object.blueprintCtrRef, l_Object) or nil

			if s_Group ~= nil then
				table.insert(s_Group.guids, tostring(l_Object.guid):upper())
			end
		end
	end

	for l_Name, _ in pairs(AssetManager:AssetsUsedBy(p_Objects)) do
		for _, l_Member in ipairs(AssetFactory:Effective(AssetFactory:GetRecipe(l_Name)) or {}) do
			local s_Reference = l_Member.blueprint
			local s_Group = s_Reference ~= nil and s_Reference.partitionGuid ~= nil and
				not AssetFactory:IsAssetGuid(s_Reference.instanceGuid) and l_Member.isEnabled ~= false and
				GroupOf(s_Reference, l_Member) or nil

			if s_Group ~= nil then
				table.insert(s_Group.members, { prefab = l_Name, key = l_Member.key })
			end
		end
	end

	for _, l_Group in ipairs(s_Groups) do
		table.sort(l_Group.guids)
		table.sort(l_Group.members, function(a, b) return a.prefab .. a.key < b.prefab .. b.key end)
	end

	table.sort(s_Groups, function(a, b) return a.name .. a.key < b.name .. b.key end)

	return s_Groups
end

---Why a build cannot have the saved objects as they are.
---@param p_Objects table[]
---@param p_Records table[] the objects of other levels in the save
---@return string[]
function MissingVariations:Problems(p_Objects, p_Records)
	local s_Problems = {}

	for _, l_Group in ipairs(self:Find(p_Objects, p_Records)) do
		table.insert(s_Problems, l_Group.text .. ' Fix it in the Output Log.')
	end

	return s_Problems
end

-- Makes the objects again whose variation came with a bundle after they did.
local function _UseVariationsThatCame(p_Objects)
	local s_Commands = {}

	for _, l_Object in ipairs(p_Objects) do
		if l_Object.isVariationMissing then
			local s_Guid = tostring(l_Object.guid)
			local s_Blueprint = GameObjectManager:GetInstanceClone(s_Guid) or _BlueprintOf(l_Object.blueprintCtrRef)

			if s_Blueprint ~= nil and not _IsMissing(s_Blueprint, l_Object.variation) then
				l_Object.isVariationMissing = false
				table.insert(s_Commands, { type = CommandActionType.SetVariationCommand, sender = 'MissingVariations', guid = s_Guid,
					gameObjectTransferData = { guid = s_Guid, variation = l_Object.variation } })
			end
		end
	end

	ServerTransactionManager:QueueCommands(s_Commands)
end

function MissingVariations:OnEngineUpdate(p_DeltaTime)
	self.m_Elapsed = self.m_Elapsed + p_DeltaTime

	if self.m_Elapsed < CHECK_TIME then
		return
	end

	self.m_Elapsed = 0

	-- Every player has a bundle once nobody waits for it.
	if ProjectManager:IsLoading() or BuildTest:IsActive() or ProjectObjects:IsGetting() then
		return
	end

	InstanceParser:ReadVariations()

	local s_State = ServerTransactionManager.m_LastChange .. '/' .. InstanceParser.m_ReadDatabases

	if s_State == self.m_Checked then
		return
	end

	self.m_Checked = s_State

	-- Most objects are those of the level.
	local s_Placed = {}

	for _, l_Object in pairs(GameObjectManager.m_GameObjects) do
		if _IsPlaced(l_Object) then
			table.insert(s_Placed, l_Object)
		end
	end

	if self.m_UsedDatabases ~= InstanceParser.m_ReadDatabases then
		self.m_UsedDatabases = InstanceParser.m_ReadDatabases
		_UseVariationsThatCame(s_Placed)
	end

	local s_InProject = LeftOutObjects:Kept()
	table.move(s_Placed, 1, #s_Placed, #s_InProject + 1, s_InProject)

	local s_Groups = json.encode(self:Find(s_Placed, ProjectObjects:ExportForProject(s_InProject)))

	if s_Groups ~= self.m_Groups then
		self.m_Groups = s_Groups

		local s_Author = PlayerManager:GetPlayerByName(ServerTransactionManager.m_LastSender or '')
		NetEvents:BroadcastLocal('MissingVariations:Groups', s_Groups, s_Author and s_Author.name)
	end
end

function MissingVariations:SendTo(p_Player)
	if self.m_Groups ~= nil then
		NetEvents:SendToLocal('MissingVariations:Groups', p_Player, self.m_Groups)
	end
end

MissingVariations = MissingVariations()

return MissingVariations
