-- Client side of the objects that are not in the level (ext/Server/ProjectObjects.lua): passes the requests of the Content
-- Browser on, and gives it the blueprints that can be placed.

---The blueprint of a partition as the page knows it, or nil when the level does not have it.
local function BlueprintOf(p_Partition)
	return InstanceParser.m_Blueprints[InstanceParser:GetPrimaryInstance(p_Partition:upper()) or '']
end

-- { id, item, place }
Events:Subscribe('MapEditor:GetObject', function(p_Request)
	local s_Request = json.decode(p_Request)
	NetEvents:SendLocal('ProjectObjects:Get', s_Request.id, s_Request.item, s_Request.place)
end)

-- { id, transform } of an object that still loads
Events:Subscribe('MapEditor:PlaceWhenLoaded', function(p_Args)
	local s_Args = json.decode(p_Args)
	NetEvents:SendLocal('ProjectObjects:PlaceWhenLoaded', s_Args.id, s_Args.transform)
end)

NetEvents:Subscribe('ProjectObjects:Loaded', function(p_Partitions)
	InstanceParser:ReadPartitions(p_Partitions)
	InstanceParser:FillVariations()
end)

NetEvents:Subscribe('ProjectObjects:Place', function(p_Partition, p_Transform)
	local s_Blueprint = BlueprintOf(p_Partition)

	if s_Blueprint == nil then
		return
	end

	ClientTransactionManager:OnSendCommandsToServer(json.encode({ {
		type = CommandActionType.SpawnGameObjectCommand,
		gameObjectTransferData = {
			guid = tostring(GenerateGuid()):upper(),
			name = s_Blueprint.name,
			blueprintCtrRef = CtrRef(s_Blueprint):GetTable(),
			parentData = GameObjectParentData(GameObjectParentData:GetRootParentData()):GetTable(),
			transform = p_Transform,
			variation = InstanceParser:GetDefaultVariation(s_Blueprint.instanceGuid) or 0,
			isDeleted = false,
			isEnabled = true,
		},
	} }))
end)

NetEvents:Subscribe('ProjectObjects:Reply', function(p_Request, p_Partition, p_Error)
	WebUpdater:Reply(p_Request, { error = p_Error, blueprint = BlueprintOf(p_Partition) })
end)

-- { id, partition, instance } of a blueprint. The answer is { meshes }, the instances of the meshes that get the variation of
-- an object.
Events:Subscribe('MapEditor:VariedMeshes', function(p_Request)
	local s_Request = json.decode(p_Request)
	local s_Blueprint = ResourceManager:FindInstanceByGuid(Guid(s_Request.partition), Guid(s_Request.instance))
	local s_Meshes = {}

	for l_Mesh, _ in pairs(s_Blueprint and ObjectVariations.MeshesOf(s_Blueprint) or {}) do
		table.insert(s_Meshes, l_Mesh)
	end

	WebUpdater:Reply(s_Request.id, { meshes = s_Meshes })
end)

NetEvents:Subscribe('ProjectObjects:Large', function(p_Partition, p_Bytes)
	WebUpdater:AddUpdate('LargeObject', { id = p_Partition, bytes = p_Bytes })
end)

NetEvents:Subscribe('ProjectObjects:Offer', function(p_Partitions)
	local s_Blueprints = {}

	for _, l_Partition in ipairs(p_Partitions) do
		table.insert(s_Blueprints, BlueprintOf(l_Partition))
	end

	WebUpdater:AddUpdate('RegisterBlueprints', json.encode(s_Blueprints))
end)

Events:Subscribe('StagedBundles:LoadedLate', function()
	InstanceParser:FillVariations()
end)
