-- Run from the MapEditor root with Lua 5.4.
function class()
	return setmetatable({}, { __call = function(t, ...)
		local instance = setmetatable({}, { __index = t })
		instance:__init(...)
		return instance
	end })
end
function Logger() return { Write = function() end } end
function Set(v) return v end
SharedUtils = { IsClientModule = function() return false end }
Realm = { Realm_Server = 1 }
function PrefabBlueprint(v) return v end

local parser = dofile('ext/Shared/Modules/InstanceParser.lua')
local function load(name)
	local primary = {
		typeInfo = { name = 'PrefabBlueprint' },
		instanceGuid = name .. '-root',
		name = name,
		Is = function(_, kind) return kind == 'Blueprint' end
	}
	local child = {
		typeInfo = { name = 'ReferenceObjectData', super = { name = 'GameObjectData' } },
		instanceGuid = 'shared',
		Is = function() return false end
	}
	child.partition = { guid = name, primaryInstance = primary, instances = { child } }
	parser:OnPartitionLoaded(child.partition)
	return child
end

for _, order in ipairs({ {'house','house_nongroupable_autogen'}, {'house_nongroupable_autogen','house'} }) do
	parser:RegisterVars()
	local a = load(order[1])
	assert(parser:GetPartition('shared') == order[1])
	local b = load(order[2])
	load(order[1])
	assert(parser:GetPartition('shared') == nil)
	assert(parser:GetPartition('shared', a.partition.guid) == order[1])
	assert(parser:GetPartition('shared', b.partition.guid) == order[2])
	assert(parser:GetPartition('shared', 'unrelated') == nil)
end
print('PASS duplicate prefab child GUIDs resolve to their owning partitions in both load orders')
