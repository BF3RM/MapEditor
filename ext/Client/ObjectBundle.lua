-- Objects of the game that the level does not have, for the pictures and previews of this client only. Rime makes one
-- bundle for a group of them (ext/Server/ObjectBundles.lua). It loads into a compartment of its own and goes away when
-- it is closed, so the server and the other players never have it.
local ObjectBundle = {}
ObjectBundle.__index = ObjectBundle

local bundles = {}
local count = 0

-- Loads catalog items. done runs once with an error, or with nil when Source has them, unless the bundle is closed first.
-- An urgent bundle comes before those that wait.
function ObjectBundle.Open(items, done, urgent)
	count = count + 1
	local bundle = setmetatable({id = count, done = done}, ObjectBundle)
	bundles[count] = bundle
	NetEvents:SendLocal('ObjectBundles:Get', count, items, urgent)
	return bundle
end

-- What DocumentPreview needs to show an item, or nil when the bundle does not have it.
function ObjectBundle:Source(item)
	local blueprint = ResourceManager:LookupDataContainer(self.compartment, item.name)
	return blueprint and {loaded = blueprint, compartment = self.compartment, variations = self.variations}
end

-- Destroy every entity that uses the bundle first, and keep no reference to its data.
function ObjectBundle:Close()
	self.closed = true
	self.done = nil
	if not self.compartment then
		NetEvents:SendLocal('ObjectBundles:Cancel', self.id)
		bundles[self.id] = nil
	end
end

local function finish(bundle, message)
	local done = bundle.done
	bundle.done = nil
	if done then done(message) end
end

local function load(bundle, name, toc, sb)
	bundle.name = name
	bundle.superbundle = ResourceManager:StagePreviewBundle(toc, sb)
	if not bundle.superbundle then
		bundles[bundle.id] = nil
		finish(bundle, 'The files could not be stored')
		return
	end
	ResourceManager:MountSuperBundle(bundle.superbundle)
	bundle.compartment = ResourceManager:AllocatePreviewCompartment(name, ResourceCompartment.ResourceCompartment_Game)
	bundle.loading = ResourceManager:BeginLoadData(bundle.compartment, {name})
end

-- The variation of each mesh by its guid: 0, or the first one of a mesh that only has others.
local function readVariations(bundle)
	local variations = {}
	local database = ResourceManager:LookupDataContainer(bundle.compartment, bundle.name .. '/meshvariationdb_win32')
	for _, entry in ipairs(database and MeshVariationDatabase(database).entries or {}) do
		local data = MeshVariationDatabaseEntry(entry)
		if data.mesh then
			local mesh = tostring(data.mesh.instanceGuid)
			variations[mesh] = math.min(variations[mesh] or data.variationAssetNameHash, data.variationAssetNameHash)
		end
	end
	return variations
end

local function beginClear(bundle)
	-- Lua references to the data must be finalized while the data still exists.
	collectgarbage('collect')
	bundle.clearing = ResourceManager:BeginClear(bundle.compartment)
end

local function finishClear(bundle)
	ResourceManager:EndClear(bundle.clearing)
	ResourceManager:DestroyDynamicCompartment(bundle.compartment)
	ResourceManager:UnmountSuperBundle(bundle.superbundle)
	ResourceManager:RemovePreviewBundle(bundle.superbundle)
	bundles[bundle.id] = nil
end

local function update(bundle)
	if bundle.loading then
		-- done can create entities at once.
		if bundle.done and StagedBundles:IsLoading() or not ResourceManager:PollBundleOperation(bundle.loading) then return end
		local loaded = ResourceManager:EndLoadData(bundle.loading)
		bundle.loading = nil
		if loaded then bundle.variations = readVariations(bundle) end
		finish(bundle, not loaded and 'The files could not be loaded' or nil)
	elseif bundle.clearing then
		if ResourceManager:PollBundleOperation(bundle.clearing) then finishClear(bundle) end
	elseif bundle.closed then
		beginClear(bundle)
	end
end

NetEvents:Subscribe('ObjectBundles:Reply', function(id, message, name, toc, sb)
	local bundle = bundles[id]
	if not bundle then return end
	if message then
		bundles[id] = nil
		finish(bundle, message)
	else
		load(bundle, name, toc, sb)
	end
end)

Events:Subscribe('Engine:Update', function()
	for _, bundle in pairs(bundles) do
		if bundle.compartment then update(bundle) end
	end
end)

-- The compartments are children of the level's Game compartment, and nothing else clears them. The unloaded message comes
-- after the level destroyed its entities and before it clears the Game compartment. Engine:Update keeps running while the
-- level unloads.
Events:Subscribe('Level:Destroy', function()
	for id, bundle in pairs(bundles) do
		bundle.closed, bundle.done = true, nil
		if not bundle.compartment then
			bundles[id] = nil
		elseif bundle.loading then
			ResourceManager:CancelBundleOperation(bundle.loading)
		end
	end
end)

Events:Subscribe('Engine:Message', function(message)
	if message.type ~= MessageType.ClientLevelUnloadedMessage then return end
	for _, bundle in pairs(bundles) do
		if not bundle.loading and not bundle.clearing then beginClear(bundle) end
	end
end)

return ObjectBundle
