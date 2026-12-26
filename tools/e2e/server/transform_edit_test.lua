-- A transform field that is changed in the inspector is written, saved, and dropped when it is set back.
-- Run from the repo root: lua5.4 <this file>
function class(p_Name)
	_G[p_Name] = setmetatable({}, { __call = function(p_Self) return p_Self end })
	return _G[p_Name]
end
local LOG = {}
function Logger() return setmetatable({}, { __index = function(_, p_Name)
	return function(_, p_Text) if p_Name == "Error" then LOG[#LOG + 1] = p_Text end end
end }) end
function isPrintable(p_Type) return p_Type == "LinearTransform" or p_Type == "Vec3" end
function Vec3(p_X, p_Y, p_Z) return { x = p_X, y = p_Y, z = p_Z } end
local ENGINE = {}
function LinearTransform(p_Left, p_Up, p_Forward, p_Trans)
	return setmetatable({ left = p_Left, up = p_Up, forward = p_Forward, trans = p_Trans }, ENGINE)
end
function LightData(p_Value) return p_Value end
dofile("ext/Shared/Modules/EBXManager.lua")
dofile("ext/Shared/Types/GameObject.lua")

-- Like the engine, a transform field takes a LinearTransform and no plain table.
local function Light()
	local s_Transform = nil
	return setmetatable({ typeInfo = { name = "LightData" }, instanceGuid = "LIGHT", MakeWritable = function() end }, {
		__index = function(_, p_Name) return p_Name == "transform" and s_Transform or nil end,
		__newindex = function(_, p_Name, p_Value)
			assert(p_Name == "transform" and getmetatable(p_Value) == ENGINE, "cannot set (new_index) into this object")
			s_Transform = p_Value
		end,
	})
end
-- As it arrives from the page: plain tables, with the extra fields of the page's class.
local function Value(p_Changes)
	local s_Value = { left = Vec3(1, 0, 0), up = Vec3(0, 1, 0), forward = Vec3(0, 0, 1), trans = Vec3(1, 2, 3), _scale = Vec3(1, 1, 1) }
	for l_Key, l_Vector in pairs(p_Changes or {}) do s_Value[l_Key] = l_Vector end
	return s_Value
end
local function Edit(p_Value)
	return { field = "transform", type = "LinearTransform", value = p_Value, oldValue = Value() }
end

-- A placeholder only records its overrides.
local s_Placeholder = { isPlaceholder = true, overrides = {}, SetField = function() end }
for l_Key, l_Vector in pairs({ trans = Vec3(1, 2, 4), left = Vec3(2, 0, 0), up = Vec3(0, 2, 0), forward = Vec3(0, 0, 2) }) do
	GameObject.SetOverrides(s_Placeholder, { Edit(Value({ [l_Key] = l_Vector })) })
	assert(s_Placeholder.overrides[".transform"] ~= nil, "a changed " .. l_Key .. " is saved")
	GameObject.SetOverrides(s_Placeholder, { Edit(Value({ _scale = Vec3(9, 9, 9) })) })
	assert(next(s_Placeholder.overrides) == nil, "set back, nothing is saved")
end

local s_Light = Light()
local s_Object = { overrides = {}, internalBlueprint = s_Light }
GameObject.SetOverride(s_Object, Edit(Value({ trans = Vec3(1, 2, 4) })))
assert(s_Light.transform ~= nil and s_Light.transform.trans.z == 4, "the transform is written: " .. tostring(LOG[1]))
assert(s_Object.overrides[".transform"] ~= nil, "and saved")
GameObject.SetOverride(s_Object, Edit(Value()))
assert(s_Light.transform.trans.z == 3 and next(s_Object.overrides) == nil, "set back, nothing is saved")

GameObject.SetOverride(s_Object, Edit(Value({ up = { x = 0, y = "nonsense", z = 0 } })))
assert(s_Light.transform.up.y == 1 and next(s_Object.overrides) == nil and #LOG == 1, "a bad number is refused")

print("transform_edit_test: ok")
