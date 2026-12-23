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

NetEvents:Subscribe('ProjectObjects:Reply', function(p_Request, p_Partition, p_Error)
	WebUpdater:Reply(p_Request, { error = p_Error, blueprint = BlueprintOf(p_Partition) })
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
