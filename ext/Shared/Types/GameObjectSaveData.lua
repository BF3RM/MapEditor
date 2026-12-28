---@class GameObjectSaveData
GameObjectSaveData = class 'GameObjectSaveData'

local m_Logger = Logger("GameObjectSaveData", false)

function GameObjectSaveData:__init(p_GameObject)
	self.guid = p_GameObject.guid
	self.name = p_GameObject.name
	self.blueprintCtrRef = p_GameObject.blueprintCtrRef
	self.transform = p_GameObject.transform
	self.timeStamp = p_GameObject.timeStamp
	self.origin = p_GameObject.origin
	self.original = p_GameObject.original
	self.localTransform = p_GameObject.localTransform

	-- Only save if they aren't the default value
	if p_GameObject.isDeleted then
		self.isDeleted = true
	end

	if p_GameObject.parentData and p_GameObject.parentData.typeName ~= "custom_root" then
		self.parentData = p_GameObject.parentData
	end

	if p_GameObject.variation ~= 0 then
		self.variation = p_GameObject.variation
	end

	if not p_GameObject.isEnabled then
		self.isEnabled = false
	end

	if p_GameObject.isSelectable == false then
		self.isSelectable = false
	end

	if p_GameObject.originalRef and p_GameObject.originalRef.instanceGuid and p_GameObject.originalRef.partitionGuid then
		self.originalRef = p_GameObject.originalRef
	end

	if p_GameObject.overrides and next(p_GameObject.overrides) then
		self.overrides = p_GameObject.overrides
	end

	-- Every part of a placed prefab is saved, changed or not. Say which ones the author changed, so that a load
	-- does it again after the prefab has built them.
	if p_GameObject.origin == GameObjectOriginType.CustomChild then
		local s_Changed = {}

		for _, l_Field in ipairs({ 'transform', 'name', 'isEnabled', 'isSelectable' }) do
			if p_GameObject.userModifiedFields[l_Field] then
				table.insert(s_Changed, l_Field)
			end
		end

		if #s_Changed > 0 then
			self.changedFields = s_Changed
		end
	end

	if type(p_GameObject.prefab) == 'table' then
		self.prefab = p_GameObject.prefab
	end
end

function GameObjectSaveData:GetAsTable()
	local s_Out = {
		guid = tostring(self.guid),
		name = self.name,
		blueprintCtrRef = self.blueprintCtrRef:GetTable(),
		transform = self.transform,
		variation = self.variation,
		localTransform = self.localTransform,
		isDeleted = self.isDeleted,
		isEnabled = self.isEnabled,
		isSelectable = self.isSelectable,
		origin = self.origin,
		timeStamp = self.timeStamp
	}

	if self.parentData then
		s_Out.parentData = self.parentData:GetTable()
	end

	if self.originalRef then
		s_Out.originalRef = self.originalRef:GetTable()
	end

	if self.overrides then
		s_Out.overrides = self.overrides
	end

	if self.changedFields then
		s_Out.changedFields = self.changedFields
	end

	if self.prefab then
		s_Out.prefab = self.prefab
	end

	return s_Out
end

return GameObjectSaveData
