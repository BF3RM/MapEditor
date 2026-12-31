-- Read-only inspection of the running game for the WebUI: the draw of a selected static model and the
-- animation controllers of a player. Engine results are passed on unchanged.

local draw

local function reply(kind, data)
	WebUpdater:AddUpdate('LiveInspection', { kind = kind, data = data })
end

local function staticModels(gameObject)
	local models = {}
	for _, gameEntity in pairs(gameObject.gameEntities) do
		if gameEntity.typeName == 'ClientStaticModelEntity' and gameEntity.entity ~= nil then
			models[#models + 1] = gameEntity
		end
	end
	table.sort(models, function(a, b) return (a.indexInBlueprint or 0) < (b.indexInBlueprint or 0) end)
	return models
end

local function findModel(guid, instanceId)
	local gameObject = GameObjectManager:GetGameObject(guid)
	if gameObject == nil then return nil, 'missing' end
	for _, gameEntity in ipairs(staticModels(gameObject)) do
		if gameEntity.instanceId == instanceId then return gameEntity.entity end
	end
	return nil, 'stale'
end

local function slots(entity)
	local result = {}
	local data = entity.data and StaticModelEntityData(entity.data)
	local mesh = data and data.mesh and MeshAsset(data.mesh)
	if mesh == nil then return result end
	for i = 1, #mesh.materials do
		local shader = mesh.materials[i].shader.shader
		-- A material's private surface is held under the surface it was made from in the level's databases.
		local name = shader and (PrivateSurfaces.Original(shader.name) or shader.name)
		-- MeshSubset.materialIndex counts from zero.
		result[#result + 1] = {index = i - 1, shader = name or json.null}
	end
	return result
end

local function describe(guid)
	local gameObject = GameObjectManager:GetGameObject(guid)
	if gameObject == nil then
		return {guid = guid, status = 'missing', entityTypes = {}, models = {}}
	end

	local types = {}
	for _, gameEntity in pairs(gameObject.gameEntities) do
		if gameEntity.entity ~= nil then types[#types + 1] = gameEntity.typeName end
	end
	table.sort(types)

	local models = {}
	for _, gameEntity in ipairs(staticModels(gameObject)) do
		local ref = gameEntity.initiatorRef
		models[#models + 1] = {
			instanceId = gameEntity.instanceId,
			indexInBlueprint = gameEntity.indexInBlueprint,
			data = ref and {partition = tostring(ref.partitionGuid), instance = tostring(ref.instanceGuid)} or json.null,
			slots = slots(gameEntity.entity)
		}
	end

	return {
		guid = guid,
		name = gameObject.name,
		status = #models > 0 and 'ok' or 'noStaticModel',
		entityTypes = types,
		models = models
	}
end

local function cancelDraw()
	if draw then ClientUtils:CancelDrawInspection() end
	draw = nil
end

local function pollDraw()
	if draw == nil then return end

	local result = ClientUtils:GetDrawInspection(draw.id)
	if result == nil then return end

	local request = draw.request
	draw = nil
	reply('draw', {request = request, status = result.status, result = result})
end

Events:Subscribe('MapEditor:LiveModels', function(message)
	local result = {}
	for _, guid in ipairs(json.decode(message)) do
		result[#result + 1] = describe(guid)
	end
	reply('models', result)
end)

-- { id, guid } of an object. The answer is { names }, each texture parameter of its entities once.
Events:Subscribe('MapEditor:TextureParameters', function(message)
	local request = json.decode(message)
	local gameObject = GameObjectManager:GetGameObject(request.guid)
	local seen, names = {}, {}

	for _, gameEntity in pairs(gameObject and gameObject.gameEntities or {}) do
		local entity = FindClientEntity(gameEntity)
		for _, name in ipairs(entity and ClientUtils:GetTextureParameters(entity) or {}) do
			if not seen[name] then
				seen[name] = true
				names[#names + 1] = name
			end
		end
	end

	table.sort(names)
	WebUpdater:Reply(request.id, { names = names })
end)

Events:Subscribe('MapEditor:LiveDraw', function(message)
	cancelDraw()
	local target = json.decode(message)
	local entity, status = findModel(target.guid, target.instanceId)
	if entity == nil then
		reply('draw', {request = target.request, status = status})
		return
	end

	-- The binding has no overload that takes a nil pass.
	local id
	if target.pass ~= nil then
		id = ClientUtils:InspectDraw(entity, target.slot, target.pass)
	else
		id = ClientUtils:InspectDraw(entity, target.slot)
	end
	if id == nil then
		reply('draw', {request = target.request, status = 'unsupported'})
		return
	end
	draw = {id = id, request = target.request}
end)

Events:Subscribe('Engine:Update', pollDraw)

Events:Subscribe('MapEditor:LiveDrawCancel', cancelDraw)

Events:Subscribe('MapEditor:LivePlayers', function()
	local localPlayer = PlayerManager:GetLocalPlayer()
	local result = {}
	for _, player in ipairs(PlayerManager:GetPlayers()) do
		result[#result + 1] = {
			id = player.id,
			name = player.name,
			['local'] = localPlayer ~= nil and player.id == localPlayer.id,
			soldier = player.soldier ~= nil
		}
	end
	reply('players', result)
end)

local function subjects(player)
	local result = {}
	local soldier = player and player.soldier
	local weapon = soldier and soldier.weaponsComponent.currentWeapon
	if weapon and weapon.name ~= '' then result.weapon = weapon.name end
	local vehicle = player and player.attachedControllable
	local data = vehicle and vehicle.data
	if data and data.partition then result.vehicle = data.partition.name end
	return result
end

Events:Subscribe('MapEditor:LiveAnimation', function(message)
	local playerId = json.decode(message).playerId
	local localPlayer = PlayerManager:GetLocalPlayer()
	if playerId == nil and localPlayer then playerId = localPlayer.id end
	local player = playerId and PlayerManager:GetPlayerById(playerId)
	reply('animation', {
		playerId = playerId or json.null,
		['local'] = localPlayer ~= nil and playerId == localPlayer.id,
		subjects = subjects(player),
		tickrate = SharedUtils:GetTickrate(),
		snapshot = playerId and PlayerManager:GetAnimationSnapshot(playerId) or {status = 'noPlayer'}
	})
end)

Events:Subscribe('Level:Destroy', function()
	cancelDraw()
	reply('level', 0)
end)
