---@class GameObjectTransferData
GameObjectTransferData = class 'GameObjectTransferData'

local m_Logger = Logger("GameObjectTransferData", false)

function GameObjectTransferData:__init(arg)
	self.guid = arg.guid
	self.name = arg.name
	self.blueprintCtrRef = arg.blueprintCtrRef
	self.parentData = arg.parentData
	self.transform = arg.transform
	self.variation = arg.variation
	self.gameEntities = arg.gameEntities
	self.isDeleted = arg.isDeleted
	self.isEnabled = arg.isEnabled
	self.realm = arg.realm
	self.creatorName = arg.creatorName
	self.origin = arg.origin
	self.isUserModified = arg.isUserModified
	self.overrides = arg.overrides
	---Applied (blueprint-layer) overrides for this object's blueprint: shared by every instance.
	self.blueprintOverrides = arg.blueprintOverrides
	self.originalRef = arg.originalRef
	self.isMadeInPlay = arg.isMadeInPlay
	---Editor prefab membership { name, instanceId, member, version } (PrefabManager), or nil.
	self.prefab = arg.prefab
end

function GameObjectTransferData:GetGameObject()
	local s_GameObject = GameObject{
		guid = self.guid,
		name = self.name,
		blueprintCtrRef = CtrRef(self.blueprintCtrRef),
		parentData = GameObjectParentData(self.parentData),
		transform = self.transform,
		variation = self.variation,
		isEnabled = self.isEnabled,
		isDeleted = self.isDeleted,
		creatorName = self.creatorName,
		origin = self.origin,
		realm = self.realm,
		isUserModified = self.isUserModified,
		overrides = self.overrides,
		blueprintOverrides = self.blueprintOverrides,
		originalRef = CtrRef(self.originalRef),
		isMadeInPlay = self.isMadeInPlay
	}
	s_GameObject.prefab = self.prefab

	return s_GameObject
end

return GameObjectTransferData
