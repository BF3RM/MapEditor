-- Nothing is written into the terrain of a level that is being destroyed. Run from the repo root: lua5.4 <this file>
function class()
	local s_Class = {}
	s_Class.__index, s_Class.static = s_Class, s_Class
	return setmetatable(s_Class, { __call = function(_, ...)
		local s_Instance = setmetatable({}, s_Class)
		if s_Instance.__init then s_Instance:__init(...) end
		return s_Instance
	end })
end

local s_Noop = setmetatable({}, { __index = function() return function() end end })
Logger, Events, NetEvents = function() return s_Noop end, s_Noop, s_Noop
SharedUtils = { IsClientModule = function() return true end, IsServerModule = function() return false end }
UpdatePass = { UpdatePass_PreSim = 1 }

local s_Reverts, s_Next = 0, 0
TerrainEditing = {
	ApplyHeightEdit = function() s_Next = s_Next + 1 return s_Next end,
	RevertEdit = function() s_Reverts = s_Reverts + 1 return true end,
	RevertAll = function() s_Reverts = s_Reverts + 1 end,
	GetTerrainInfo = function() return { minX = 0, maxX = 100, minZ = 0, maxZ = 100 } end
}
dofile('ext/Shared/Modules/TerrainEdits.lua')
-- The heights do not answer, so the probe waits.
getmetatable(TerrainEdits).__index.SampleHeight = function() return 10, 'terrain' end

local function Prepare()
	TerrainEdits:StartProbe()
	assert(TerrainEdits.m_Probe ~= nil, 'a probe is running')
	assert(TerrainEdits:PreviewDab({ id = 'STROKE', op = 'raise' }, { 1, 1, 5, 1 }, 1), 'a preview is on the ground')
	s_Reverts = 0
end

Prepare()
TerrainEdits:OnLevelDestroy()
assert(s_Reverts == 0, s_Reverts .. ' edits were reverted while the level is destroyed')
assert(TerrainEdits.m_Probe == nil and next(TerrainEdits.m_Previews) == nil, 'they are forgotten')

Prepare()
TerrainEdits:CarryIntoNextLevel({})
s_Reverts = 0
TerrainEdits:OnLevelDestroy()
assert(s_Reverts == 0 and next(TerrainEdits.m_Previews) == nil, 'also with a layer that goes on into the next level')
print('terrain_destroy_test: ok')
