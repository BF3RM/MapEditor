-- From the editor root, run vu-devenv/tools/lua54 tools/test_content_inference.lua.
local function noop() end
Logger = function() return { Write = noop, Warning = noop, Error = noop } end
Hooks, Events = { Install = noop }, { Subscribe = noop, Dispatch = noop }
ResourceCompartment = { ResourceCompartment_Game = 3 }
ME_CONFIG = { CONTENT_PACKS = { "RealityMod" } }
function class()
	local c = {}
	c.__index = c
	return setmetatable(c, { __call = function()
		local obj = setmetatable({}, c)
		if obj.__init and c.OnVisualTerrainLoad then obj:__init() end
		return obj
	end })
end
package.preload['__shared/ContentPacks/RealityMod/Common'] = function()
	return dofile('ext/Shared/ContentPacks/RealityMod/Common.lua')
end
package.preload.BlueprintBundles = function()
	return {
		['objects/barrier'] = {'levels/sp_tank/desertfort'},
		['objects/native'] = {'levels/sp_tank/desertfort', 'levels/xp1_002/cq_l'}
	}
end
package.preload['__shared/BundleManager/Catalog'] = function()
	return dofile('ext/Shared/BundleManager/Catalog.lua')
end
local bundles = dofile('ext/Shared/BundleManager/BundleManager.lua')
package.preload['__shared/ContentPacks/RealityMod/Modes'] = function()
	return dofile('ext/Shared/ContentPacks/RealityMod/Modes.lua')
end
local packs = dofile('ext/Shared/ContentPacks/ContentPacks.lua')
local function infer(bundles)
	return packs:InferManifest({ mapName = 'Levels/XP1_004/XP1_004', requiredBundles = bundles })
end
assert(infer({['levels/sp_bank/sp_bank'] = true}).packs[1] == 'RealityMod')
assert(infer({'Levels/SP_Tank/DesertFort'}).packs[1] == 'RealityMod')
assert(infer({['Levels/SP_Bank/SP_Bank'] = false}) == nil)
assert(infer({['Levels/XP1_004/XP1_004'] = true, ['gameconfigurations/game'] = true}) == nil)
assert(infer({'Levels/NotInstalled/Unknown'}) == nil)
assert(packs:InferManifest({mapName='MP_001', requiredBundles={'Levels/MP_001/Conquest_Large'}}) == nil)
assert(infer(nil) == nil)
GameObjectOriginType = { Custom = 2 }
local h = { mapName = 'XP1_002', requiredBundles = {'Levels/XP1_002/CQ_L'} }
local object = { origin = 2, blueprintCtrRef = { name = 'Levels/SP_Tank/Props/Barrier' } }
assert(packs:InferManifest(h, {object}) == nil)
object.blueprintCtrRef.name = 'Objects/Native'
assert(packs:InferManifest(h, {object}) == nil)
object.blueprintCtrRef.name = 'Objects/Barrier'
assert(packs:InferManifest(h, {object}).packs[1] == 'RealityMod')
local scoped = bundles:Normalize(packs:InferManifest(h, {object}))
assert(table.concat(scoped.packBundles, ',') == 'levels/sp_tank/desertfort,levels/sp_tank/sp_tank')
bundles.m_Manifest = scoped
local config = packs:Configs()[1]
assert(#config.bundles[3] == 2 and #config.registries[3] == 1)
assert(#config.bundles[4] == 0)
bundles.m_Manifest = bundles:Normalize({packs={'RealityMod'}})
assert(bundles:Encode(scoped) ~= bundles:Encode(bundles.m_Manifest))
assert(#packs:Configs()[1].bundles[3] == 5)
-- An object the prepared bundle lacks: keep that bundle when the level or a manual mount already has the
-- object, use whole levels only when nothing else brings it.
do
	local slice = 'mapeditor/mapeditor_slice/xp1_002'
	packs.m_Projects = { levels = { ['xp1_002/'] = { bundle = slice, roots = { root = true } } } }
	local prepared = { origin = 2, blueprintCtrRef = { name = 'Objects/Barrier', partitionGuid = 'ROOT' } }
	local added = { origin = 2, blueprintCtrRef = { name = 'Objects/Native', partitionGuid = 'new' } }
	local header = { mapName = h.mapName, requiredBundles = h.requiredBundles }
	local function providers()
		return table.concat(packs:InferManifest(header, {prepared, added}).packBundles, ',')
	end
	assert(providers() == slice)
	added.blueprintCtrRef.name = 'Objects/Barrier'
	assert(providers() == 'levels/sp_tank/desertfort,levels/sp_tank/sp_tank')
	header.bundleManifest = { mounts = {{ superBundle = 'Levels/SP_Tank/SP_Tank', bundles = {'Levels/SP_Tank/DesertFort'} }} }
	assert(providers() == slice)
	header.bundleManifest.mounts = {}
	assert(providers() == 'levels/sp_tank/desertfort,levels/sp_tank/sp_tank')
	packs.m_Projects = {}
end
print('PASS: a prepared bundle is kept when an added object is already loaded')
object.origin = 1
assert(packs:InferManifest(h, {object}) == nil)
print('PASS: content pack inference from bundle flags and lists, native and unknown bundles ignored')
local manager = dofile('ext/Server/ProjectManager.lua')
object.origin = 2
manager:SelectProjectHeader({header=h, data={object}})
assert(manager.m_CurrentProjectHeader.bundleManifest.packs[1]=='RealityMod')
h.bundleManifest={packs={}}
manager:SelectProjectHeader({header=h, data={object}})
assert(#manager.m_CurrentProjectHeader.bundleManifest.packs==0)

-- Optional arguments are real RM exports. Run prepare_editor.py first.
if #arg > 0 then
	local decode = dofile('tools/e2e/server/decode_json.lua')
	package.loaded.BlueprintBundles = dofile('ext/Server/BlueprintBundles.lua')
	packs.m_Projects = dofile(os.getenv('PROJECT_CONTENT') or 'ext/Shared/ProjectContent.lua')
	local native, prepared = 0, 0
	table.insert(package.searchers, function(name)
		return loadfile(name:gsub('^__shared/', 'ext/Shared/') .. '.lua')
	end)
	for _, path in ipairs(arg) do
		local file = assert(io.open(path))
		local save = decode(file:read('a'))
		file:close()
		local manifest = save.header.bundleManifest or packs:InferManifest(save.header, save.data)
		local key = (save.header.mapName .. '/' .. save.header.gameModeName):lower()
		local entry = assert(packs.m_Projects.levels[key], path)
		assert(manifest and bundles:Normalize(manifest).resolveProject, path)
		if entry.bundle == '' then
			assert(#manifest.packs == 0, path)
			native = native + 1
		else
			assert(manifest.packs[1] == 'RealityMod', path)
			bundles.m_Manifest = bundles:Normalize(manifest)
			assert(#bundles.m_Manifest.packBundles == 1 and bundles.m_Manifest.packBundles[1] == entry.bundle, path)
			SharedUtils = {
				GetLevelName = function() return save.header.mapName end,
				GetCurrentGameMode = function() return save.header.gameModeName end
			}
			ResourceManager = {MountSuperBundle = noop, UnmountSuperBundle = noop}
			TerrainEdits = {OnForeignContent = noop}
			bundles.OnGameBundles = noop
			local extra = {}
			for _, mount in ipairs(bundles.m_Manifest.mounts) do
				for _, name in ipairs(mount.bundles) do
					table.insert(extra, name)
				end
			end
			local prefix = #extra > 0 and table.concat(extra, ',') .. ',' or ''
			local expected = table.concat({entry.main, entry.bundle, 'next'}, ',')
			local mounted = packs:GetBundles({entry.main, 'next'}, 3)
			assert(table.concat(mounted, ',') == prefix .. expected, path)
			packs:OnLevelDestroy()
			for alias, layout in pairs(packs.m_LayoutModes) do
				local level, mode = alias:match('^([^/]+)/(.+)$')
				if level == save.header.mapName:lower() and layout == save.header.gameModeName then
					SharedUtils.GetCurrentGameMode = function() return mode end
					local variant = packs:GetBundles({'gameplay', entry.main, 'next'}, 3)
					assert(table.concat(variant, ',') == prefix .. 'gameplay,' .. expected, alias)
					packs:OnLevelDestroy()
				end
			end
			prepared = prepared + 1
		end
	end
	print('PASS: ' .. prepared .. ' compact project bundles, ' .. native .. ' native maps')
end

for key, layout in pairs(packs.m_LayoutModes) do
	local level, mode = key:match('^([^/]+)/(.+)$')
	assert(packs:LayoutMode('Levels/' .. level .. '/' .. level, mode) == layout)
	assert(packs:RuntimeMode(level, layout, mode) == mode)
	assert(packs:RuntimeMode(level, layout, 'unrelated') == layout)
	assert(packs:LayoutMode('unknown', mode) == mode)
end
assert(packs:RuntimeMode('XP1_002', 'ConquestLarge0', 'AdvanceAndSecureStd') == 'AdvanceAndSecureStd')
assert(packs:RuntimeMode('XP2_Factory', 'Domination0', 'AdvanceAndSecureStd', 'XP1_002') == 'SkirmishStd')
assert(packs:RuntimeMode('XP2_Factory', 'Domination0', 'ConquestLarge0', 'XP1_002') == 'Domination0')

packs:OnMapGameModePaths({XP1_002_AdvanceAndSecureStd = 'v1', XP4_FD_TrainingStd = 'v2'})
assert(packs:RuntimeMode('XP4_FD', 'ConquestLarge0', nil, nil) == 'TrainingStd')
assert(packs:RuntimeMode('XP4_FD', 'ConquestLarge0', 'ConquestLarge0', 'XP4_FD') == 'TrainingStd')
assert(packs:RuntimeMode('XP4_FD', 'ConquestLarge0', 'AdvanceAndSecureStd', 'XP1_002') == 'TrainingStd')
assert(packs:RuntimeMode('XP1_002', 'ConquestLarge0', 'TrainingStd', 'XP4_FD') == 'AdvanceAndSecureStd')
assert(packs:RuntimeMode('XP2_Factory', 'Domination0', 'AdvanceAndSecureStd', 'XP1_002') == nil)

-- A prepared slice and a manual mount must both be available for this load.
local main, extra = 'levels/local/local', 'levels/foreign/foreign'
local slice = 'mapeditor/mapeditor_slice/local'
packs.m_Projects = {mount='mapeditor/mapeditor_slice', levels={
    ['local/testmode']={main=main, bundle=slice}
}}
packs.m_ProjectMounted = nil
packs.m_Refs = {}
packs.m_Destruction = {mount='physics', bundles={}}
SharedUtils = {GetLevelName=function() return main end, GetCurrentGameMode=function() return 'TestMode' end}
local mounted = {}
ResourceManager = {
    MountSuperBundle=function(_, name) mounted[name] = (mounted[name] or 0) + 1 end,
    UnmountSuperBundle=function(_, name) mounted[name] = mounted[name] - 1 end
}
TerrainEdits = {OnForeignContent=noop}
bundles.OnGameBundles = noop
bundles.m_Manifest = bundles:Normalize({packs={'RealityMod'}, packBundles={slice},
    mounts={{superBundle=extra, bundles={extra}}}})
local result = packs:GetBundles({main}, 3)
assert(mounted[extra] == 1 and mounted[packs.m_Projects.mount] == 1)
assert(#result == 3 and table.concat(result, ','):find(main .. ',' .. slice, 1, true))
packs:OnLevelDestroy()
assert(mounted[extra] == 0 and mounted[packs.m_Projects.mount] == 1)
print('PASS: prepared project mounts and releases the extra superbundle independently')

-- Native ownership, an earlier extra and a later extra can all overlap.
local second = 'levels/other/other'
packs.m_Destruction = {mount='physics', bundles={
    [main]={physics={'garage'}},
    [extra]={mount='copies',clone='copy1',physics={'garage','house'}},
    [second]={mount='copies',clone='copy2',physics={'house','fence'}}
}}
bundles.m_Manifest = bundles:Normalize({mounts={
    {superBundle=extra,bundles={extra}},
    {superBundle=second,bundles={second}}
}})
local substitutions
bundles.OnGameBundles = function(_, _, map) substitutions = map end
result = packs:GetBundles({main}, 3)
assert(table.concat(result, ',') == 'house,copy1,fence,copy2,' .. main)
assert(substitutions[extra]=='copy1' and substitutions[second]=='copy2')
assert(mounted.copies==1 and mounted.physics==1)
packs:OnLevelDestroy()
result = packs:GetBundles({'unrelated'}, 3)
assert(table.concat(result, ',') == extra .. ',fence,copy2,unrelated')
assert(mounted.copies==1 and mounted.physics==1)
print('PASS: shared destruction physics loaded once across native and manual bundles')

-- A prepared provider can supply a breakable absent from the base level.
packs.m_Destruction.bundles[main] = nil
packs.m_Destruction.bundles[slice] = {physics={'house'}}
bundles.m_Manifest = bundles:Normalize({packs={'RealityMod'}, packBundles={slice},
    mounts={{superBundle=extra, bundles={extra}}}})
result = packs:GetBundles({main}, 3)
assert(table.concat(result, ',') == 'garage,copy1,' .. main .. ',' .. slice)
assert(substitutions[extra] == 'copy1')
packs:OnLevelDestroy()
local native = {'gameplay', main, 'next'}
result = packs:GetBundles(native, 3)
assert(table.concat(native, ',') == 'gameplay,' .. main .. ',next')
assert(table.concat(result, ',') == 'garage,copy1,gameplay,' .. main .. ',' .. slice .. ',next')
packs:OnLevelDestroy()
print('PASS: a prepared provider claims its own destruction physics before manual mounts')

-- An expansion level without a prepared copy: loaded as it is, or refused. Never two copies of one resource.
do
	local xpA, xpB, base = 'levels/xp5_001/xp5_001', 'levels/xp3_desert/xp3_desert', 'levels/mp_001/mp_001'
	local main = 'levels/mp_003/mp_003'
	packs.m_Destruction = {mount='physics', bundles={
		[main]={physics={'garage'}},
		[xpA]={missing='xp5_001', physics={'garage','house'}},
		[xpB]={missing='xp3_desert', physics={'house'}},
		[base]={mount='copies', clone='copy', physics={'house','fence'}}
	}}
	local function load(own, ...)
		local mounts = {}
		for _, name in ipairs({...}) do table.insert(mounts, {superBundle=name, bundles={name}}) end
		bundles.m_Manifest = bundles:Normalize({mounts=mounts})
		SharedUtils.GetLevelName = function() return own end
		local error = packs:CheckCopies(own, 'TestMode', bundles.m_Manifest)
		local list = table.concat(packs:GetBundles({own}, 3) or {own}, ',')
		packs:OnLevelDestroy()
		return list, error
	end
	-- nothing shared: the game's own bundle
	local list, error = load(main, xpB)
	assert(list == xpB .. ',' .. main and error == nil)
	-- shared with the level: left out, and refused with the command to run
	list, error = load(main, xpA)
	assert(list == main and error:find('prepare_editor.py --expansions xp5_001 ', 1, true))
	-- shared with a base game source: that one has a copy, whatever the order
	list, error = load('levels/other/other', base, xpB)
	assert(list == 'fence,copy,' .. xpB .. ',levels/other/other' and error == nil)
	-- shared by two expansion levels: the second is refused; on its own level too
	list, error = load('levels/other/other', xpA, xpB)
	assert(list == xpA .. ',levels/other/other' and error:find('--expansions xp3_desert ', 1, true))
	list, error = load(xpA, xpB)
	assert(list == xpA and error)
	-- a pack's own set is what RealityMod runs: loaded, and what it brings counts for the mounts after it
	packs.m_Common.RealityMod = {bundles={[3]={xpA}}}
	local _, refused = packs:ClaimPhysics({main}, {xpA}, {xpB})
	assert(refused[xpA] == nil and refused[xpB] == 'shared')
	-- with the copy it loads
	packs.m_Destruction.bundles[xpB] = {mount='copyB', clone='copyB/level', physics={'house'}}
	list, error = load(xpA, xpB)
	assert(list == 'copyB/level,' .. xpA and error == nil and mounted.copyB == 1)
end
print('PASS: an expansion level without a prepared copy is loaded only when nothing overlaps')
