---@class MessageActions
---@overload fun():MessageActions
MessageActions = class 'MessageActions'

---@type Logger
local m_Logger = Logger("MessageActions", false)

function MessageActions:__init()
	m_Logger:Write("Initializing MessageActions")
	self:RegisterVars()
end

function MessageActions:RegisterVars()
	m_Logger:Write("Initialized vars")

	self.MoveObjectMessage = self.MoveObject
	self.SetViewModeMessage = self.SetViewMode
	self.SetScreenToWorldPositionMessage = self.SetScreenToWorldPosition
	self.PreviewSpawnMessage = self.PreviewSpawn
	self.PreviewDestroyMessage = self.PreviewDestroy
	self.GetProjectsMessage = self.GetProjects
	self.TeleportMouseMessage = self.TeleportMouse
	self.RequestSaveProjectMessage = self.RequestSaveProject
	self.RequestSaveAndLoadProjectMessage = self.RequestSaveAndLoadProject
	self.RequestLoadProjectMessage = self.RequestLoadProject
	self.RequestDeleteProjectMessage = self.RequestDeleteProject
	self.RequestProjectDataMessage = self.RequestProjectData
	self.RequestImportProjectMessage = self.RequestImportProject
	self.RequestBootProjectMessage = self.RequestBootProject
	-- Editor prefabs (server-side PrefabManager). Payloads: name, guids[], transform, instanceId.
	self.SavePrefabMessage = self.SavePrefab
	self.ListPrefabsMessage = self.ListPrefabs
	self.AddDependencyMessage = self.AddDependency
	self.RemoveDependencyMessage = self.RemoveDependency
	self.ListDependenciesMessage = self.ListDependencies
	self.PlacePrefabMessage = self.PlacePrefab
	self.UpdatePrefabMessage = self.UpdatePrefab
	self.RevertPrefabMessage = self.RevertPrefab
	self.DeletePrefabMessage = self.DeletePrefab
	self.GetPrefabMessage = self.GetPrefab
	self.ApplyPrefabMemberMessage = self.ApplyPrefabMember
	self.ResetPrefabMemberMessage = self.ResetPrefabMember
	self.AddPrefabMembersMessage = self.AddPrefabMembers
	self.RemovePrefabMembersMessage = self.RemovePrefabMembers
	-- Editor-authored blueprint assets (server-side AssetManager). Each message is forwarded as one
	-- JSON payload; the server replies with MapEditorClient:AssetResult and publishes MapEditor:Assets.
	self.CreateAssetMessage = self.CreateAsset
	self.EditAssetMessage = self.EditAsset
	self.DeleteAssetMessage = self.DeleteAsset
	self.CreateAssetVariantMessage = self.CreateAssetVariant
	self.CreateAssetFromSelectionMessage = self.CreateAssetFromSelection
	self.PlaceAssetMessage = self.PlaceAsset
	self.ListAssetsMessage = self.ListAssets
	self.ReparentToAssetMessage = self.ReparentToAsset
	self.UnparentFromAssetMessage = self.UnparentFromAsset
	-- Vehicle parts (server-side VehiclePartManager): { vehicle, ops } / { vehicle }, answered with
	-- MapEditorClient:VehiclePartResult.
	self.VehiclePartEditMessage = self.VehiclePartEdit
	self.VehiclePartDescribeMessage = self.VehiclePartDescribe
end

---{ vehicle = blueprint name or guid, ops = [...] } (VehiclePartManager:Edit)
function MessageActions:VehiclePartEdit(p_Message)
	NetEvents:SendLocal('VehiclePartManager:Edit', json.encode({ vehicle = p_Message.vehicle, ops = p_Message.ops }))
	return CARResponseType.Success
end

---{ vehicle } -> its chassis components and current parts (the picker's data)
function MessageActions:VehiclePartDescribe(p_Message)
	NetEvents:SendLocal('VehiclePartManager:Describe', json.encode({ vehicle = p_Message.vehicle }))
	return CARResponseType.Success
end

---{ name, members?, connections?, transform? }
function MessageActions:CreateAsset(p_Message)
	NetEvents:SendLocal('AssetManager:Create', json.encode(p_Message))
	return CARResponseType.Success
end

---{ name, ops = [...] }
function MessageActions:EditAsset(p_Message)
	NetEvents:SendLocal('AssetManager:Edit', json.encode(p_Message))
	return CARResponseType.Success
end

---{ name }
function MessageActions:DeleteAsset(p_Message)
	NetEvents:SendLocal('AssetManager:Delete', p_Message.name)
	return CARResponseType.Success
end

---{ name, base }
function MessageActions:CreateAssetVariant(p_Message)
	NetEvents:SendLocal('AssetManager:CreateVariant', json.encode(p_Message))
	return CARResponseType.Success
end

---{ name, guids = [...], replace = true }
function MessageActions:CreateAssetFromSelection(p_Message)
	NetEvents:SendLocal('AssetManager:CreateFromSelection', json.encode(p_Message))
	return CARResponseType.Success
end

---{ name, transform }
function MessageActions:PlaceAsset(p_Message)
	NetEvents:SendLocal('AssetManager:Place', json.encode(p_Message))
	return CARResponseType.Success
end

---{ guids = [...], parent = <asset instance guid> }
function MessageActions:ReparentToAsset(p_Message)
	NetEvents:SendLocal('AssetManager:Reparent', json.encode(p_Message))
	return CARResponseType.Success
end

---{ guid = <child object of an asset instance> }
function MessageActions:UnparentFromAsset(p_Message)
	NetEvents:SendLocal('AssetManager:Unparent', tostring(p_Message.guid))
	return CARResponseType.Success
end

function MessageActions:ListAssets(p_Message)
	NetEvents:SendLocal('AssetManager:List')
	return CARResponseType.Success
end

function MessageActions:SavePrefab(p_Message)
	NetEvents:SendLocal('PrefabManager:Save', p_Message.name, p_Message.guids or {}, p_Message.moveFromUses == true)
	return CARResponseType.Success
end

function MessageActions:AddDependency(p_Message)
	NetEvents:SendLocal('ProjectDependencies:Add', p_Message.item)
	return CARResponseType.Success
end

function MessageActions:RemoveDependency(p_Message)
	NetEvents:SendLocal('ProjectDependencies:Remove', p_Message.id)
	return CARResponseType.Success
end

function MessageActions:ListDependencies()
	NetEvents:SendLocal('ProjectDependencies:Request')
	return CARResponseType.Success
end

function MessageActions:ListPrefabs(p_Message)
	NetEvents:SendLocal('PrefabManager:List')
	return CARResponseType.Success
end

function MessageActions:PlacePrefab(p_Message)
	-- transform arrives as the WebUI's {left,up,forward,trans} table; the server rebuilds it.
	NetEvents:SendLocal('PrefabManager:Place', p_Message.name, p_Message.transform)
	return CARResponseType.Success
end

function MessageActions:UpdatePrefab(p_Message)
	NetEvents:SendLocal('PrefabManager:Update', p_Message.instanceId, p_Message.baseVersion, p_Message.updateUses or {})
	return CARResponseType.Success
end

function MessageActions:RevertPrefab(p_Message)
	NetEvents:SendLocal('PrefabManager:Revert', p_Message.instanceId)
	return CARResponseType.Success
end

function MessageActions:DeletePrefab(p_Message)
	NetEvents:SendLocal('PrefabManager:Delete', p_Message.name)
	return CARResponseType.Success
end

function MessageActions:GetPrefab(p_Message)
	NetEvents:SendLocal('PrefabManager:Get', p_Message.name)
	return CARResponseType.Success
end

function MessageActions:ApplyPrefabMember(p_Message)
	NetEvents:SendLocal('PrefabManager:ApplyMember', p_Message.instanceId, p_Message.member, p_Message.updateUses or {})
	return CARResponseType.Success
end

function MessageActions:ResetPrefabMember(p_Message)
	NetEvents:SendLocal('PrefabManager:ResetMember', p_Message.instanceId, p_Message.member)
	return CARResponseType.Success
end

function MessageActions:AddPrefabMembers(p_Message)
	NetEvents:SendLocal('PrefabManager:AddMembers', p_Message.instanceId, p_Message.guids or {})
	return CARResponseType.Success
end

function MessageActions:RemovePrefabMembers(p_Message)
	NetEvents:SendLocal('PrefabManager:RemoveMembers', p_Message.instanceId, p_Message.guids or {})
	return CARResponseType.Success
end

---@param p_Message IMessage
---@return integer
function MessageActions:GetProjects(p_Message)
	-- The server subscribes 'ProjectManager:RequestProjectHeaders' (ProjectManager.lua); 'GetProjectHeaders' had no
	-- subscriber, so opening the project window never refreshed the project list.
	NetEvents:SendLocal('ProjectManager:RequestProjectHeaders')
	return CARResponseType.Success
end

---@param p_Message IMessage
---@return integer
function MessageActions:RequestLoadProject(p_Message)
	m_Logger:Write("Load requested: " .. p_Message.projectId)
	NetEvents:SendLocal("ProjectManager:RequestProjectLoad", p_Message.projectId)
	return CARResponseType.Success
end

---Arm (projectId) or disarm (-1) the project the next server start loads with its first level.
---@param p_Message IMessage
---@return integer
function MessageActions:RequestBootProject(p_Message)
	NetEvents:SendLocal("ProjectManager:RequestBootProject", tonumber(p_Message.projectId) or -1)
	return CARResponseType.Success
end

---@param p_Message IMessage
---@return integer
function MessageActions:RequestImportProject(p_Message)
	m_Logger:Write("Importing requested")
	NetEvents:SendLocal("ProjectManager:RequestProjectImport", p_Message.projectDataJSON)
	return CARResponseType.Success
end

---@param p_Message IMessage
---@return integer
function MessageActions:RequestDeleteProject(p_Message)
	m_Logger:Write("Delete requested: " .. p_Message.projectId)
	NetEvents:SendLocal("ProjectManager:RequestProjectDelete", p_Message.projectId)
	return CARResponseType.Success
end

---@param p_Message IMessage
---@return integer
function MessageActions:RequestProjectData(p_Message)
	m_Logger:Write("Project Data requested: " .. p_Message.projectId)
	NetEvents:SendLocal("ProjectManager:RequestProjectData", p_Message.projectId)
	return CARResponseType.Success
end

---@param p_Message IMessage
---@return integer
function MessageActions:MoveObject(p_Message)
	local s_GameObjectTransferData = p_Message.gameObjectTransferData

	if s_GameObjectTransferData == nil then
		m_Logger:Error("gameObjectTransferData has to be set on MoveObject.")
		return CARResponseType.Failure
	end

	local s_Result = GameObjectManager:SetTransform(s_GameObjectTransferData.guid, s_GameObjectTransferData.transform, false)

	if s_Result == true then
		return CARResponseType.Success
	else
		return CARResponseType.Failure
	end
end

---@param p_Message IMessage
---@return integer
function MessageActions:RequestSaveProject(p_Message)
	local s_ProjectHeaderData = DecodeParams(json.decode(p_Message.projectHeaderJSON))

	if s_ProjectHeaderData then
		NetEvents:SendLocal("ProjectManager:RequestProjectSave", s_ProjectHeaderData)
		return CARResponseType.Success
	else
		return CARResponseType.Failure
	end
end

---@param p_Message IMessage
---@return integer
function MessageActions:RequestSaveAndLoadProject(p_Message)
	local s_ProjectHeaderData = DecodeParams(json.decode(p_Message.projectHeaderJSON))

	if s_ProjectHeaderData then
		NetEvents:SendLocal("ProjectManager:RequestProjectSaveAndLoad", s_ProjectHeaderData)
		return CARResponseType.Success
	else
		return CARResponseType.Failure
	end
end

---@param p_Message IMessage
---@return integer
function MessageActions:SetViewMode(p_Message)
	local s_WorldRenderSettings = ResourceManager:GetSettings("WorldRenderSettings")

	if s_WorldRenderSettings ~= nil then
		s_WorldRenderSettings = WorldRenderSettings(s_WorldRenderSettings)
		s_WorldRenderSettings.viewMode = p_Message.viewMode
		return CARResponseType.Success
	else
		m_Logger:Error("Failed to get WorldRenderSettings")
		return CARResponseType.Failure
	end
end

---@param p_Message IMessage
---@return integer
function MessageActions:SetScreenToWorldPosition(p_Message)
	Editor:SetPendingRaycast(RaycastType.Mouse, p_Message.direction)
	return CARResponseType.Success
end

---@param p_Message IMessage
---@param p_Arguments table
---@return integer
function MessageActions:PreviewSpawn(p_Message, p_Arguments)
	local s_GameObjectTransferData = p_Message.gameObjectTransferData

	if s_GameObjectTransferData == nil then
		m_Logger:Error("gameObjectTransferData must be set on PreviewSpawn")
		return CARResponseType.Failure
	end

	local s_Result = GameObjectManager:InvokeBlueprintSpawn(s_GameObjectTransferData.guid,
															"previewSpawn",
															s_GameObjectTransferData.blueprintCtrRef.partitionGuid,
															s_GameObjectTransferData.blueprintCtrRef.instanceGuid,
															nil,
															s_GameObjectTransferData.transform,
															s_GameObjectTransferData.variation,
															true, s_GameObjectTransferData.overrides
	)

	if s_Result == false then
		return CARResponseType.Failure
	else
		return CARResponseType.Success
	end
end

---@param p_Message IMessage
---@param p_UpdatePass number
---@return integer
function MessageActions:PreviewDestroy(p_Message, p_UpdatePass)
	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return CARResponseType.Queue
	end

	local s_GameObjectTransferData = p_Message.gameObjectTransferData

	if s_GameObjectTransferData == nil then
		m_Logger:Error("gameObjectTransferData must be set on PreviewDestroy")
		return CARResponseType.Failure
	end

	-- Return success if it's already deleted
	if GameObjectManager:GetGameObject(s_GameObjectTransferData.guid) == nil then
		return CARResponseType.Success
	end

	local s_Result = GameObjectManager:DeleteGameObject(s_GameObjectTransferData.guid)

	if s_Result == false then
		return CARResponseType.Failure
	else
		return CARResponseType.Success
	end
end

---@param p_Message IMessage
---@return integer
function MessageActions:TeleportMouse(p_Message)
	m_Logger:Write(p_Message)
	local s_NewCoords = p_Message.coordinates

	if p_Message.direction == "right" then
		s_NewCoords.x = ClientUtils:GetWindowSize().x - 5;
	end

	if p_Message.direction == "left" then
		s_NewCoords.x = 5;
	end

	InputManager:SetCursorPosition(s_NewCoords.x, s_NewCoords.y)
	return CARResponseType.Success
end

MessageActions = MessageActions()

return MessageActions
