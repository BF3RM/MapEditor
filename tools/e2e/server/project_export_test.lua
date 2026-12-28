-- The in-game Export and Import carry every section of a project that tools/level.py compares, and a file
-- without the newer sections still imports. Run from the repo root: lua5.4 <this file>
local s_Noop = setmetatable({}, { __index = function() return function() end end })

function class()
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function() return setmetatable({}, s_Class) end })
end

local m_Errors = {}
function Logger()
	return setmetatable({ Error = function(_, p_Message) table.insert(m_Errors, p_Message) end }, { __index = function() return function() end end })
end
Events, Hooks = s_Noop, s_Noop
ME_CONFIG, ProjectLoadingState = {}, { Loaded = 0 }
BundleManager = { Normalize = function(_, p_Manifest) return p_Manifest end }
ContentPacks = { InferManifest = function() end }
TerrainEdits = { ReadStroke = function(p_Stroke) return p_Stroke end }
dofile("ext/Shared/Enums/Enums.lua")

local function Copy(p_Value)
	if type(p_Value) ~= "table" then return p_Value end
	local s_Out = {}
	for l_Key, l_Value in pairs(p_Value) do s_Out[l_Key] = Copy(l_Value) end
	return s_Out
end
local function Same(p_A, p_B)
	if type(p_A) ~= "table" or type(p_B) ~= "table" then return p_A == p_B end
	for l_Key, l_Value in pairs(p_A) do if not Same(l_Value, p_B[l_Key]) then return false end end
	for l_Key in pairs(p_B) do if p_A[l_Key] == nil then return false end end
	return true
end

-- Text on the outside, so a value that was never encoded or never decoded shows up.
local m_Encoded = {}
json = {
	encode = function(p_Value) table.insert(m_Encoded, Copy(p_Value)) return "json#" .. #m_Encoded end,
	decode = function(p_Text) return Copy(m_Encoded[tonumber(p_Text:match("^json#(%d+)$"))]) end
}

-- The statements the managers send: INSERT INTO t (a, b) VALUES (?, ?) and SELECT a, b FROM t WHERE c = ? [ORDER BY ...].
local m_Tables, m_LastId = {}, 0
SQL = { Open = function() end, Error = function() return "" end, LastInsertId = function() return m_LastId end }
function SQL:Query(p_Query, ...)
	local s_Table, s_Columns = p_Query:match("^INSERT INTO ([%w_]+) ?%((.-)%)")
	if s_Table ~= nil then
		local s_Row, s_Values, s_Index = {}, { ... }, 0
		for l_Column in s_Columns:gmatch("[%w_]+") do s_Index = s_Index + 1 s_Row[l_Column] = s_Values[s_Index] end
		m_LastId = m_LastId + 1
		s_Row.id = m_LastId
		m_Tables[s_Table] = m_Tables[s_Table] or {}
		table.insert(m_Tables[s_Table], s_Row)
		return true
	end
	local s_From, s_Column = p_Query:match("^SELECT .- FROM ([%w_]+) WHERE ([%w_]+) = %?")
	if s_From ~= nil then
		local s_Rows = {}
		for _, l_Row in ipairs(m_Tables[s_From] or {}) do
			if l_Row[s_Column] == (...) then table.insert(s_Rows, l_Row) end
		end
		return s_Rows
	end
	assert(p_Query:match("^CREATE") or p_Query:match("^DELETE"), "statement this test does not know: " .. p_Query)
	return true
end

dofile("ext/Server/AssetManager.lua")
dofile("ext/Server/VehiclePartManager.lua")
dofile("ext/Server/TerrainEditManager.lua")

-- Header, objects, overrides and blueprint layer: DataBaseManager's side of it.
local m_Projects = {}
DataBaseManager = {
	m_ExportHeaderName = "header", m_ExportDataName = "data",
	SaveProject = function(_, p_Name, p_Map, p_Mode, p_Bundles, p_Data, p_Version, p_TimeStamp)
		table.insert(m_Projects, { header = { projectName = p_Name, mapName = p_Map, gameModeName = p_Mode, requiredBundles = p_Bundles,
			saveVersion = p_Version, timeStamp = p_TimeStamp }, data = p_Data, ebx = {}, layer = {} })
		return true, nil, #m_Projects
	end,
	SetProjectBundleManifest = function(_, p_Id, p_Manifest) m_Projects[p_Id].header.bundleManifest = p_Manifest end,
	GetProjectByProjectId = function(_, p_Id) return { header = Copy(m_Projects[p_Id].header), data = Copy(m_Projects[p_Id].data) } end,
	GetProjectHeaders = function() return {} end,
	SaveProjectEbx = function(_, p_Id, p_Guid, p_Name, p_Json)
		table.insert(m_Projects[p_Id].ebx, { objectGuid = p_Guid, name = p_Name, partition = json.decode(p_Json) })
		return true
	end,
	GetProjectEbx = function(_, p_Id) return Copy(m_Projects[p_Id].ebx) end,
	SaveProjectBlueprintLayer = function(_, p_Id, p_Guid, p_Name, p_Json)
		m_Projects[p_Id].layer[p_Guid] = { name = p_Name, overrides = json.decode(p_Json) }
	end,
	GetProjectBlueprintLayer = function(_, p_Id) return Copy(m_Projects[p_Id].layer) end
}

local m_Exported, m_Answer
NetEvents = setmetatable({ SendToLocal = function(_, p_Event, _, p_Payload)
	if p_Event == "MapEditorClient:ReceiveProjectData" then m_Exported = p_Payload end
	if p_Event == "MapEditorClient:ProjectImportFinished" then m_Answer = p_Payload end
end }, { __index = function() return function() end end })
dofile("ext/Server/ProjectManager.lua")

local function Import(p_File)
	ProjectManager:OnRequestProjectImport(nil, json.encode(p_File))
	assert(m_Answer:match("^Successfully"), m_Answer)
	return #m_Projects
end
local function Export(p_Id)
	ProjectManager:OnRequestProjectData(nil, p_Id)
	return Copy(m_Exported)
end

local FILE = {
	header = { projectName = "P", mapName = "MP_001", gameModeName = "ConquestLarge0", requiredBundles = {}, saveVersion = "0.1.3",
		timeStamp = 1, bundleManifest = { packs = {}, mounts = {} } },
	data = { { guid = "TREE", timeStamp = 1 } },
	ebx = { { objectGuid = "", name = "MapEditorAssets/House", partition = { ["$guid"] = "HOUSE" } } },
	blueprintLayer = { { blueprintGuid = "LAMP", name = "Lamp", overrides = { radius = 2 } } },
	terrainEdits = { { id = "1", op = "raise", author = "ALICE", dabs = "1,2,3,4" } },
	assets = { { name = "Door", recipe = { name = "Door", guid = "D1" } }, { name = "House", recipe = { name = "House", guid = "H1", members = { { asset = "Door" } } } } },
	vehicleParts = { { blueprintGuid = "KLR650", name = "Vehicles/KLR650", data = { name = "Vehicles/KLR650", parts = { { type = "Wing" } } } } }
}

local s_Export = Export(Import(FILE))
-- The list of sections is tools/level.py's own, so a section added there is asked for here.
local s_Sections = io.open("tools/level.py"):read("a"):match("\nSECTIONS = (%b{})")
local s_Count = 0
for l_Section in s_Sections:gmatch("\n    '(%w+)': lambda") do
	s_Count = s_Count + 1
	assert(FILE[l_Section] ~= nil, "this test has no " .. l_Section)
	assert(s_Export[l_Section] ~= nil, "the in-game export leaves out " .. l_Section)
	assert(Same(FILE[l_Section], s_Export[l_Section]), l_Section .. " changed on the way")
end
assert(s_Count >= 7, "sections found in tools/level.py: " .. s_Count)

-- What a project load reads.
assert(VehiclePartManager:ReadProject(1).KLR650.parts[1].type == "Wing", "the parts load with the imported project")

-- An older file: no assets, no parts, nothing else but the two sections every file has.
local s_Old = Export(Import({ header = FILE.header, data = FILE.data }))
assert(#s_Old.data == 1, "an older file imports")
for _, l_Section in ipairs({ "assets", "vehicleParts", "terrainEdits", "ebx", "blueprintLayer" }) do
	assert(s_Old[l_Section] == nil, "a project without " .. l_Section .. " exports without the key")
end
assert(#m_Errors == 0, m_Errors[1])
print("project_export_test: ok")
