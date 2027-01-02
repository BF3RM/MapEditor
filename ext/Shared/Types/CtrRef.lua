---@class CtrRef
CtrRef = class 'CtrRef'

local m_Logger = Logger("CtrRef", false)

function CtrRef:__init(arg)
	---@type string
	self.typeName = arg.typeName
	---@type string
	self.name = arg.name
	---@type Guid
	self.partitionGuid = arg.partitionGuid
	---@type Guid
	self.instanceGuid = arg.instanceGuid
end

function CtrRef:GetTable()
	return {
		typeName = self.typeName,
		name = self.name,
		partitionGuid = tostring(self.partitionGuid),
		instanceGuid = tostring(self.instanceGuid)
	}
end

function CtrRef:Get()
	local s_Instance = ResourceManager:FindInstanceByGuid(Guid(self.partitionGuid), Guid(self.instanceGuid))

	-- An asset of the editor is built at runtime. The game does not find it by its guid.
	if s_Instance == nil and AssetFactory:IsAssetGuid(self.instanceGuid) then
		s_Instance = AssetFactory:Resolve(self.instanceGuid)
	end

	if s_Instance then
		s_Instance = _G[s_Instance.typeInfo.name](s_Instance)
		return s_Instance
	end

	return nil
end

return CtrRef
