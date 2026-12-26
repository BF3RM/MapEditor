-- Offline unit test of the asset RECIPE logic (no game): ids, variants, dependencies, edit ops.
--
--     ~/Projects/vu-devenv/tools/lua54 tools/e2e/server/asset_recipe_test.lua
--
-- Loads ext/Shared/Modules/AssetFactory.lua and ext/Server/AssetManager.lua against minimal stubs of
-- the VEXT globals they touch at load time, then drives the pure parts: NameHash (checked against
-- Venice-EBX's resolved ids), DeriveGuid/MemberGuid determinism, AssetFactory:Effective for variants
-- (add / remove / set / transform / connect / disconnect, a removed endpoint dropping its connection,
-- a base change reaching the variant), Dependencies/DependsOn (cycle refusal), AssetManager:ApplyOps.
-- Engine building (Materialize) is NOT covered here: that is measured on the server (server_asset.py).

local ROOT = (arg and arg[0] or ''):match('^(.*)/tools/e2e/server/') or '.'

-- ---- stubs ----------------------------------------------------------------------------------------
function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	setmetatable(s_Class, { __call = function(p_Self, ...)
		local s_Obj = setmetatable({}, p_Self)
		if s_Obj.__init then s_Obj:__init(...) end
		return s_Obj
	end })
	return s_Class
end

Logger = class('Logger')
function Logger:__init(p_Name) self.className = p_Name end
function Logger:Write() end
function Logger:Warning() end
function Logger:Error(p_Message) LAST_ERROR = p_Message end

local function NoOp() end
Events = { Subscribe = NoOp }
NetEvents = { Subscribe = NoOp, Broadcast = NoOp, SendTo = NoOp, SendToLocal = NoOp }
SharedUtils = { IsClientModule = function() return false end, GetTimeMS = function() return 0 end }
ME_CONFIG = {}
InstanceParser = { m_BlueprintInstances = {}, m_Blueprints = {} }
-- type constructors exist as globals in VEXT; NormalizeMember only checks that the name is one
for _, l_Type in ipairs({ 'BoolEntityData', 'DelayEntityData', 'ReferenceObjectData', 'PointLightEntityData' }) do
	_G[l_Type] = function() return {} end
end

local s_Counter = 0
function GenerateGuid()
	s_Counter = s_Counter + 1
	return string.format('00000000-0000-0000-0000-%012X', s_Counter)
end

package.preload['__shared/EbxEdits'] = function() return dofile(ROOT .. '/ext/Shared/EbxEdits.lua') end
package.preload['__shared/Modules/SingleLinks'] = function() return { Problem = function() end } end
package.preload['SaveConverter'] = function() return dofile(ROOT .. '/ext/Server/SaveConverter.lua') end

dofile(ROOT .. '/ext/Shared/Modules/AssetFactory.lua')
dofile(ROOT .. '/ext/Server/AssetManager.lua')

-- ---- harness --------------------------------------------------------------------------------------
local s_Passed, s_Failed = 0, 0

local function Check(p_Name, p_Ok, p_Detail)
	if p_Ok then
		s_Passed = s_Passed + 1
		print('  PASS ' .. p_Name)
	else
		s_Failed = s_Failed + 1
		print('  FAIL ' .. p_Name .. (p_Detail and (' -- ' .. tostring(p_Detail)) or ''))
	end
end

local function Keys(p_Members)
	local s_Out = {}
	for _, l_M in ipairs(p_Members) do s_Out[#s_Out + 1] = l_M.key end
	return table.concat(s_Out, ',')
end

-- ---- ids ------------------------------------------------------------------------------------------
Check('NameHash Geometry', AssetFactory.NameHash('Geometry') == 838548383)
Check('NameHash OnCaptured', AssetFactory.NameHash('OnCaptured') == 2099208964)
Check('NameHash CaptureRadius', AssetFactory.NameHash('CaptureRadius') == 1043301209)
Check('NameHash AlternativeSpawnPoints (negative)', AssetFactory.NameHash('AlternativeSpawnPoints') == -2001390482)

local g1 = AssetFactory.MemberGuid('AAAA0000-0000-0000-0000-000000000001', 'P1')
local g2 = AssetFactory.MemberGuid('AAAA0000-0000-0000-0000-000000000001', 'P2')
Check('MemberGuid deterministic', g1 == AssetFactory.MemberGuid('aaaa0000-0000-0000-0000-000000000001', 'p1'))
Check('MemberGuid shape', g1:match('^%x%x%x%x%x%x%x%x%-%x%x%x%x%-5%x%x%x%-[89AB]%x%x%x%-%x%x%x%x%x%x%x%x%x%x%x%x$') ~= nil, g1)
local s_Same = 0
for i = 1, 36 do if g1:sub(i, i) == g2:sub(i, i) then s_Same = s_Same + 1 end end
Check('MemberGuid avalanche (keys differing in one char share few positions)', s_Same < 16, g1 .. ' ' .. g2)

local s_Seen, s_Collide = {}, false
for i = 1, 20000 do
	local g = require('__shared/EbxEdits').DeriveGuid('v/' .. i)
	if s_Seen[g] then s_Collide = true end
	s_Seen[g] = true
end
Check('DeriveGuid: no collision in 20000 seeds', not s_Collide)

-- ---- variants -------------------------------------------------------------------------------------
local Base = { name = 'Base', guid = 'B1', members = {
	{ key = 'A', typeName = 'BoolEntityData' },
	{ key = 'B', typeName = 'DelayEntityData', fields = { delay = { type = 'Float32', value = 1 } } },
	{ key = 'C', typeName = 'ReferenceObjectData', blueprint = { name = 'Objects/X' } },
}, connections = { { id = 'K1', kind = 'event', source = 'A', sourceField = 'OnTrue', target = 'B', targetField = 'In' } } }
AssetFactory:SetRecipe(Base)

local Variant = { name = 'Var', guid = 'V1', base = 'Base', ops = {
	{ op = 'set', key = 'B', field = 'delay', type = 'Float32', value = 5 },
	{ op = 'add', member = { key = 'D', typeName = 'PointLightEntityData' } },
	{ op = 'remove', key = 'A' },
} }
AssetFactory:SetRecipe(Variant)

local m, c = AssetFactory:Effective(Variant)
Check('variant members', Keys(m) == 'B,C,D', Keys(m))
Check('variant set overrides base value', m[1].fields.delay.value == 5)
Check('variant: connection to a removed member is dropped', #c == 0, #c)
Check('base untouched by variant', Base.members[2].fields.delay.value == 1 and #Base.members == 3)

-- the base changes under the variant: a new member reaches the variant, an override on a member
-- the base removed is skipped rather than an error
Base.members[#Base.members + 1] = { key = 'E', typeName = 'BoolEntityData' }
table.remove(Base.members, 2)    -- B gone from the base
m, c = AssetFactory:Effective(Variant)
Check('variant tracks its base (new member E, B gone with its override)', Keys(m) == 'C,E,D', Keys(m))

local Var2 = { name = 'Var2', guid = 'V2', base = 'Var', ops = { { op = 'transform', key = 'C', transform = { trans = { x = 1 } } } } }
AssetFactory:SetRecipe(Var2)
m = AssetFactory:Effective(Var2)
Check('variant of a variant', Keys(m) == 'C,E,D' and m[1].transform.trans.x == 1, Keys(m))

-- ---- dependencies / cycles ------------------------------------------------------------------------
local Nest = { name = 'Nest', guid = 'N1', members = { { key = 'N', typeName = 'ReferenceObjectData', blueprint = { asset = 'Var2' } } }, connections = {} }
AssetFactory:SetRecipe(Nest)
Check('Dependencies of a nesting asset', AssetFactory:Dependencies(Nest).Var2 == true)
Check('DependsOn is transitive (Nest -> Var2 -> Var -> Base)', AssetFactory:DependsOn('Nest', 'Base'))
Check('no false dependency', not AssetFactory:DependsOn('Base', 'Nest'))

-- ---- AssetManager:ApplyOps -----------------------------------------------------------------------
local R = { name = 'Ops', guid = 'O1', members = {}, connections = {} }
AssetFactory:SetRecipe(R)
local ok, err = AssetManager:ApplyOps(R, {
	{ op = 'addMember', member = { key = 'x', typeName = 'BoolEntityData' } },
	{ op = 'addMember', member = { key = 'y', typeName = 'DelayEntityData' } },
	{ op = 'addMember', member = { key = 'z', typeName = 'ReferenceObjectData', blueprint = { asset = 'Base' } } },
	{ op = 'connect', connection = { kind = 'event', source = 'x', sourceField = 'OnTrue', target = 'y', targetField = 'In' } },
	{ op = 'moveMember', key = 'Z', index = 1 },
	{ op = 'setField', key = 'Y', field = 'delay', type = 'Float32', value = 3 },
})
Check('ApplyOps batch', ok and Keys(R.members) == 'Z,X,Y', tostring(err) .. ' ' .. Keys(R.members))
Check('connection ids/keys normalised', R.connections[1].source == 'X' and R.connections[1].id ~= nil)
ok = AssetManager:ApplyOps(R, { { op = 'removeMember', key = 'x' } })
Check('removing a member removes its connections', ok and #R.connections == 0)
ok, err = AssetManager:ApplyOps(R, { { op = 'addMember', member = { typeName = 'ReferenceObjectData', blueprint = { asset = 'Ops' } } } })
Check('nesting an asset into itself is refused', not ok, err)
AssetFactory:SetRecipe(R)
ok, err = AssetManager:ApplyOps(Base, { { op = 'addMember', member = { typeName = 'ReferenceObjectData', blueprint = { asset = 'Ops' } } } })
Check('a cycle through nesting is refused (Base would nest Ops, which nests Base)', not ok, err)
ok, err = AssetManager:ApplyOps(R, { { op = 'connect', connection = { kind = 'bogus', source = 'y', target = 'y', sourceField = 'a', targetField = 'b' } } })
Check('bad connection kind refused', not ok)
ok, err = AssetManager:ApplyOps(R, { { op = 'addMember', member = { typeName = 'NoSuchTypeData' } } })
Check('unknown type refused', not ok, err)

local V = { name = 'OpsVar', guid = 'OV', base = 'Ops', ops = {} }
ok = AssetManager:ApplyOps(V, { { op = 'setField', key = 'y', field = 'delay', type = 'Float32', value = 9 }, { op = 'removeMember', key = 'z' } })
Check('variant records ops instead of editing members', ok and #V.ops == 2 and V.members == nil)
ok = AssetManager:ApplyOps(V, { { op = 'revertOverride', index = 2 } })
Check('variant revertOverride', ok and #V.ops == 1 and V.ops[1].op == 'set')
ok = AssetManager:ApplyOps(V, { { op = 'moveMember', key = 'y', index = 1 } })
Check('variant refuses reordering the base', not ok)

print(string.format('%d passed, %d failed', s_Passed, s_Failed))
if s_Failed > 0 then error('asset recipe test failed') end
