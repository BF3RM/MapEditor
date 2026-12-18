-- Places one authored asset from its own superbundle in the level it was built for.
-- VU's authoring server replaces the argument of json.decode below with the asset's JSON when it packages the mod.
local data = json.decode(ASSET_DATA)
local level = data.level:lower()
local mode = data.mode and data.mode:lower()
local positionEvent = data.superbundle .. ':Position'
local server = SharedUtils:IsServerModule()
local mounted = false
local inserted = false
local ready = false
local position
local bus

Events:Subscribe('Level:LoadResources', function(name, gameMode)
	inserted = false
	mounted = name:lower() == level and (not mode or gameMode:lower() == mode)
	if mounted then ResourceManager:MountSuperBundle(data.superbundle) end
end)

-- Load the asset with the level bundle that holds its references, in the same compartment.
Hooks:Install('ResourceManager:LoadBundles', 100, function(hook, bundles, compartment)
	if not mounted or inserted then return end
	for i, bundle in ipairs(bundles) do
		if bundle:lower() == level then
			table.insert(bundles, i + 1, data.bundle)
			inserted = true
			hook:Pass(bundles, compartment)
			return
		end
	end
end)

if server then
	NetEvents:Subscribe(positionEvent, function(player)
		if position then NetEvents:SendToLocal(positionEvent, player, position) end
	end)
else
	NetEvents:Subscribe(positionEvent, function(value)
		position = value
	end)
end

Events:Subscribe('Level:Loaded', function()
	if mounted and not inserted then print('The level loaded without ' .. data.level .. ', so the asset is not placed') end
	ready = inserted
	position = data.placement and Vec3(data.placement[1], data.placement[2], data.placement[3])
	if ready and not server and not position then NetEvents:SendLocal(positionEvent) end
end)

Events:Subscribe('Level:Destroy', function()
	mounted = false
	inserted = false
	ready = false
	position = nil
	bus = nil
end)

Events:Subscribe('Engine:Update', function()
	if not ready then return end
	if server and not position then
		for _, player in pairs(PlayerManager:GetPlayers()) do
			if player.soldier then
				local origin = player.soldier.worldTransform
				position = origin.trans - origin.forward * 3.0
				NetEvents:BroadcastLocal(positionEvent, position)
				break
			end
		end
	end
	if not position then return end
	ready = false
	local blueprint = ResourceManager:FindInstanceByGuid(Guid(data.partition), Guid(data.instance))
	if not blueprint then
		print('Could not find the blueprint of ' .. data.superbundle)
		return
	end
	local transform = LinearTransform()
	transform.trans = position
	bus = EntityManager:CreateEntitiesFromBlueprint(blueprint, transform)
	if not bus then
		print('Could not create ' .. data.superbundle)
		return
	end
	for _, entity in pairs(bus.entities) do
		entity:Init(server and Realm.Realm_Server or Realm.Realm_Client, true)
	end
end)

if server then return end
Events:Subscribe(data.superbundle .. ':Input', function(name, value)
	if not bus then return end
	for _, rule in ipairs(data.conditions) do
		if rule.input == name then
			local active = rule.op == '>' and value > rule.value or rule.op == '<' and value < rule.value
			for _, entity in pairs(bus.entities) do
				EntityManager:SetAnimationBool(entity, rule.index, active)
			end
		end
	end
end)
