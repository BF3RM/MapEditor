---@class LevelLinks
---Checks all links of the level and of its objects together with the changes of the project (SingleLinks). The running level
---does not have all of them: changes of its connections and of networked objects come only with the build.
LevelLinks = class 'LevelLinks'

local BuildLevel = require 'BuildLevel'
local EbxEdits = require '__shared/EbxEdits'
local SingleLinks = require '__shared/Modules/SingleLinks'

-- The blueprint of an object with its records, or nil when they change no links.
local function m_Changed(p_Object, p_Records)
	local s_Records = GameObject.RecordsWithLayer(BlueprintRecords:GetBlueprintLayerOps(p_Object.blueprintCtrRef.instanceGuid), p_Records)
	local s_Blueprint = SingleLinks.IsChangedBy(s_Records) and p_Object.blueprintCtrRef:Get()

	if not s_Blueprint then
		return nil
	end

	local s_Clone, s_Copies = EbxEdits.ClonePath(s_Blueprint, s_Records, Guid(EbxEdits.DeriveGuid('links/' .. tostring(p_Object.guid))))

	return s_Clone, SingleLinks.Problem(s_Copies)
end

---The links of a LevelData or SubWorldData with the author's edits of them.
---@param p_Placed fun(id: string): DataContainer|nil the blueprint of a placed object
local function m_Wires(p_Owner, p_Edits, p_Placed)
	local s_Wires = {}

	for i, l_Wire in ipairs(p_Owner.linkConnections) do
		s_Wires[i] = l_Wire
	end

	local function End(p_End)
		if p_End.partitionGuid ~= '' then
			return EbxEdits.Find({ partition = p_End.partitionGuid, instance = p_End.instanceGuid }), true
		end

		local s_Blueprint = p_Placed(p_End.instanceGuid:upper())

		if s_Blueprint == nil then
			return nil, false
		end

		-- A placed object has no container before the build.
		local s_Reference = ReferenceObjectData(Guid(p_End.instanceGuid:upper()))
		s_Reference.blueprint = s_Blueprint

		return s_Reference, true
	end

	for _, l_Edit in ipairs(p_Edits) do
		if l_Edit.kind == 'link' then
			local s_Wire = {}

			if l_Edit.after ~= nil then
				local s_Source, s_HasSource = End(l_Edit.after.source)
				local s_Target, s_HasTarget = End(l_Edit.after.target)

				-- A deleted object keeps its wires, and the build leaves them out.
				if s_HasSource and s_HasTarget then
					s_Wire = { source = s_Source, sourceFieldId = math.tointeger(l_Edit.after.source.id),
						target = s_Target, targetFieldId = math.tointeger(l_Edit.after.target.id) }
				end
			end

			s_Wires[l_Edit.index > 0 and l_Edit.index or #s_Wires + 1] = s_Wire
		end
	end

	return s_Wires
end

local function m_Problem(p_Object, p_Records, p_Owner)
	local s_Placed, s_Blueprints, s_Wires = {}, {}, {}
	local s_HasLayers = next(BlueprintRecords.m_BlueprintOverrides) ~= nil

	for l_Guid, l_Object in pairs(GameObjectManager.m_GameObjects) do
		local s_Records = l_Object == p_Object and p_Records or l_Object.overrides or {}

		-- A disabled object counts: the game follows a link into its group all the same.
		if not l_Object.isDeleted and (s_HasLayers or next(s_Records) ~= nil) and l_Object.blueprintCtrRef ~= nil then
			local s_Blueprint, s_Problem = m_Changed(l_Object, s_Records)

			if s_Problem ~= nil then
				return tostring(l_Object.name) .. ': ' .. s_Problem
			end

			s_Placed[l_Guid:upper()] = s_Blueprint

			if l_Object.originalRef ~= nil and l_Object.originalRef.instanceGuid ~= nil then
				s_Blueprints[tostring(l_Object.originalRef.instanceGuid):lower()] = s_Blueprint
			end
		end
	end

	local function Placed(p_Id)
		local s_Object = GameObjectManager:GetGameObject(p_Id)

		return s_Object and not s_Object.isDeleted and (s_Placed[p_Id] or s_Object.blueprintCtrRef:Get()) or nil
	end

	local s_Owners = LevelConnections:ExportForProject()

	if p_Owner ~= nil then
		table.insert(s_Owners, 1, p_Owner)
	end

	for _, l_Owner in ipairs(s_Owners) do
		local s_Key = l_Owner.instanceGuid:lower()
		local s_Owner = s_Wires[s_Key] == nil and
			EbxEdits.Find({ partition = l_Owner.partitionGuid, instance = l_Owner.instanceGuid })

		if s_Owner then
			s_Wires[s_Key] = m_Wires(EbxEdits.Typed(s_Owner), l_Owner.edits, Placed)
		end
	end

	if next(s_Wires) == nil and next(s_Blueprints) == nil then
		return nil
	end

	local s_Worlds = { LevelData(ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName())) }

	for _, l_World in ipairs(s_Worlds) do
		for _, l_SubWorld in ipairs(BuildLevel.SubWorldsIn(l_World)) do
			table.insert(s_Worlds, l_SubWorld)
		end
	end

	return SingleLinks.Problem(s_Worlds, s_Wires, s_Blueprints)
end

---Why the game would end at the load of the built level, or nil.
---@param p_Object GameObject|nil the object that gets p_Records, id -> record, in place of its own
---@param p_Owner table|nil the edits of the connections of one owner in place of those it has (LevelConnections)
---@return string|nil
function LevelLinks:Problem(p_Object, p_Records, p_Owner)
	return WithLuaCollectorPaused(function() return m_Problem(p_Object, p_Records, p_Owner) end)
end

LevelLinks = LevelLinks()

return LevelLinks
