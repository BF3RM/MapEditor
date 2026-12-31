-- Run by test_release.py in an unpacked release: lua release_overlap_test.lua complete|missing
local function noop() end
Logger = function() return { Write = noop, Warning = noop, Error = noop } end
Hooks, Events = { Install = noop }, { Subscribe = noop, Dispatch = noop }
ResourceCompartment = { ResourceCompartment_Game = 3 }
SharedUtils = { IsClientModule = function() return false end }
ResourceManager = { MountSuperBundle = noop, UnmountSuperBundle = noop, AlwaysClearGameCompartment = noop }
TerrainEdits = { OnForeignContent = noop }
function class()
	local c = {}
	c.__index = c
	return setmetatable(c, { __call = function()
		local o = setmetatable({}, c)
		if o.__init then o:__init() end
		return o
	end })
end
table.insert(package.searchers, function(name) return loadfile((name:gsub('^__shared/', 'ext/Shared/')) .. '.lua') end)
dofile('ext/Shared/Config.lua')
dofile('ext/Shared/BundleManager/BundleManager.lua')
dofile('ext/Shared/ContentPacks/ContentPacks.lua')

local function mount(level) return { superBundle = level, bundles = { level } } end
local function name(level) return 'levels/' .. level .. '/' .. level end

-- What the editor answers, and what a level load that skips the question does.
local function try(map, packs, ...)
	local mounts = {}
	for _, level in ipairs({ ... }) do table.insert(mounts, mount(name(level))) end
	BundleManager.m_Manifest = BundleManager:Normalize({ packs = packs, mounts = mounts })
	SharedUtils.GetLevelName = function() return 'Levels/' .. map .. '/' .. map end
	SharedUtils.GetCurrentGameMode = function() return 'ConquestLarge0' end
	local text = ContentPacks:CheckCopies(map, 'ConquestLarge0', BundleManager.m_Manifest)
	local loaded = {}
	for _, bundle in ipairs(ContentPacks:GetBundles({ name(map:lower()) }, 3) or {}) do loaded[bundle:lower()] = true end
	ContentPacks:OnLevelDestroy()
	return text, loaded
end

if arg[1] == 'missing' then
	for _, map in ipairs({ 'MP_001', 'XP2_Office', 'MyLevel' }) do
		local text, loaded = try(map, {}, 'xp1_001')
		assert(text:find('missing or out of date', 1, true) and not loaded[name('xp1_001')], map)
	end
	assert(try('MP_001', {}) == nil)
	return
end

-- Every bundle the editor offers is in the table.
local table_ = dofile('ext/Shared/BundleManager/DestructionPhysics.lua')
for _, bundles in pairs(BundleManager:Catalog()) do
	for _, bundle in ipairs(bundles) do assert(table_[bundle], bundle .. ' is not in the table: run tools/bundle_catalog/generate.py') end
end

local text, loaded = try('XP5_003', {}, 'mp_001')
assert(text:find('levels/mp_001/mp_001', 1, true) and not text:find('prepare_editor', 1, true) and not loaded[name('mp_001')])
text, loaded = try('XP5_003', {}, 'xp1_001')
assert(text == nil and loaded[name('xp1_001')])
text, loaded = try('XP5_003', {}, 'xp1_001', 'xp1_002')
assert(text:find('levels/xp1_002/xp1_002', 1, true) and loaded[name('xp1_001')] and not loaded[name('xp1_002')])
-- A custom level is in no list: only its sources are compared.
text, loaded = try('MyLevel', {}, 'mp_001')
assert(text == nil and loaded[name('mp_001')])
-- The RealityMod pack loads its own sets on all its levels.
for _, map in ipairs({ 'XP1_001', 'XP1_002', 'XP1_004', 'XP3_Alborz', 'XP3_Desert', 'XP3_Shield', 'XP3_Valley', 'XP4_Parl', 'XP5_001', 'XP5_002', 'XP5_004' }) do
	assert(try(map, { 'RealityMod' }) == nil, map)
end
text, loaded = try('XP5_001', { 'RealityMod' })
assert(loaded[name('coop_006')] and loaded[name('mp_013')])
-- Out of date: a source, or the running level, that the table does not have.
ContentPacks.m_Destruction.bundles[name('xp1_001')] = nil
assert(try('MP_001', {}, 'xp1_001'):find('out of date', 1, true))
assert(try('XP1_001', {}, 'xp2_office'):find('out of date', 1, true))
