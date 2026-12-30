-- Terrain requests that need Rime: the native layers for the info reply, heightmap export, preview and import.
-- Each one is a Rime inspection through AssetServer. Heightmaps are files in Admin/Authoring/terrain/ on the server. The
-- editor names a file there and never gives a path.
local AssetServer = require "AssetServer"
local ShaderEditServer = require "ShaderEditServer"
local TerrainBuild = require "TerrainBuild"
local ProjectLevel = require "__shared/ProjectLevel"

local m_Logger = Logger("TerrainServer", true)

local TERRAIN_FOLDER = 'Admin/Authoring/terrain/'

-- The ground of every new map has the layers of MP_012.
local NEW_MAP_LAYERS = { [0] = 'Sand', 'Rock on slopes', 'Light sand', 'Pebbles', 'Wet ground', 'Asphalt' }

-- The layers report of the loaded level. Native layers do not change while it stays loaded.
local m_Layers = nil
local m_LayersWaiting = nil

-- The layer textures and the textures that the level loads, as Rime last reported them, and the revision of the edited
-- surfaces they belong to.
local m_Textures = nil
local m_LoadedTextures = nil
local m_TexturesRevision = nil

-- The requests for layer textures that wait, as { args, reply }. Each one starts from the surfaces that the one before
-- it left.
local m_TextureRequests = {}

-- Imported heightmaps previewed on this server, by source name. Import accepts only these.
local m_Previewed = {}

-- Runs a Rime inspection. p_Callback(report) gets the decoded report, or nil and the message for the editor.
local function Inspect(p_Request, p_Callback)
	-- An empty Lua table encodes as an object. Rime accepts an omitted edit list for the original terrain.
	if p_Request.edits and #p_Request.edits.strokes == 0 then
		p_Request.edits = nil
	end

	local function s_Done(p_Status, p_Report)
		local s_Ok, s_Report = pcall(json.decode, p_Report)

		if not s_Ok or type(s_Report) ~= 'table' then
			s_Report = {}
		end

		if p_Status >= 200 and p_Status < 300 then
			p_Callback(s_Report)
		else
			p_Callback(nil, tostring(s_Report.message or ('Rime answered ' .. tostring(p_Status) .. '.')))
		end
	end

	local s_Started, s_Reason = AssetServer.Inspect(json.encode(p_Request), s_Done)

	if not s_Started then
		p_Callback(nil, s_Reason)
	end
end

-- The working terrain's strokes in Rime's form, or nil and why they cannot be read.
local function WorkingStrokes()
	local s_Problems = {}
	local s_Strokes = TerrainBuild.Strokes(TerrainEditManager:ProjectStrokes(), s_Problems)

	if #s_Problems > 0 then
		return nil, table.concat(s_Problems, '\n')
	end

	return s_Strokes
end

local function Failed(p_Reply, p_Message)
	p_Reply({ ok = false, message = p_Message })
end

-- A reply table from a report: ok plus every field Rime wrote.
local function Answer(p_Report)
	local s_Reply = { ok = true }

	for l_Key, l_Value in pairs(p_Report) do
		s_Reply[l_Key] = l_Value
	end

	return s_Reply
end

local function InfoFromLayers(p_Report)
	local s_Info = {
		layers = p_Report.layers or {},
		materials = p_Report.materials or json.null,
		paint = p_Report.paint == true,
		material = p_Report.material == true,
		color = p_Report.color == true,
		heightmap = { export = true, import = p_Report.writable == true },
		reasons = {}
	}

	if type(p_Report.materials) == 'table' then
		local s_Names = {}

		for _, l_Index in ipairs(p_Report.materials.palette) do
			local s_Material, s_Property = ProjectLevel.TerrainMaterial(l_Index)
			s_Names[('%d'):format(l_Index)] = s_Material .. ', ' .. s_Property:gsub('(%l)(%u)', '%1 %2'):lower()
		end

		p_Report.materials.names = s_Names
	end

	-- Rime can paint every layer on the ground of a new map (create_level). At the start only layer 0 covers it.
	if MapProject:IsLoaded() then
		s_Info.paint = true

		for _, l_Layer in ipairs(s_Info.layers) do
			l_Layer.name = NEW_MAP_LAYERS[l_Layer.index]
			l_Layer.area = nil
		end
	end

	for _, l_Name in ipairs({ 'paint', 'material', 'color' }) do
		if not s_Info[l_Name] then
			s_Info.reasons[l_Name] = type(p_Report.reasons) == 'table' and p_Report.reasons[l_Name] or
				'The native writer does not support this on the loaded terrain.'
		end
	end

	if not s_Info.heightmap.import then
		s_Info.reasons.import = type(p_Report.reasons) == 'table' and p_Report.reasons.import or
			'The native writer does not support this on the loaded terrain.'
	end

	if type(p_Report.streamingTree) == 'string' then
		s_Info.terrain = { asset = p_Report.streamingTree }
	end

	return s_Info
end

local function UnavailableInfo(p_Message)
	return {
		heightmap = { export = false, import = false },
		paint = false,
		material = false,
		color = false,
		reasons = { export = p_Message, import = p_Message, paint = p_Message, material = p_Message, color = p_Message }
	}
end

TerrainEditManager:RegisterRequest('info', function(p_Player, p_Args, p_Reply)
	if m_Layers ~= nil then
		p_Reply(m_Layers)
		return
	end

	if m_LayersWaiting ~= nil then
		table.insert(m_LayersWaiting, p_Reply)
		return
	end

	m_LayersWaiting = { p_Reply }

	Inspect({ kind = 'terrain-layers' }, function(p_Report, p_Message)
		local s_Info

		if p_Report ~= nil then
			s_Info = InfoFromLayers(p_Report)
			m_Layers = s_Info
		else
			s_Info = UnavailableInfo(p_Message)
		end

		local s_Waiting = m_LayersWaiting or {}
		m_LayersWaiting = nil

		for _, l_Reply in ipairs(s_Waiting) do
			l_Reply(s_Info)
		end
	end)
end)

TerrainEditManager:RegisterRequest('exportHeightmap', function(p_Player, p_Args, p_Reply)
	local s_Name = type(p_Args.name) == 'string' and p_Args.name ~= '' and p_Args.name or
		(tostring(ProjectManager.m_MapName or 'terrain'):lower() .. '_heightmap')

	if not s_Name:lower():match('%.r16$') then
		s_Name = s_Name .. '.r16'
	end

	if not s_Name:match('^[%w_%-][%w_%-%.]*$') then
		Failed(p_Reply, 'Use only letters, digits, "_", "-" and "." in the file name.')
		return
	end

	local s_Strokes, s_Err = WorkingStrokes()

	if s_Strokes == nil then
		Failed(p_Reply, s_Err)
		return
	end

	Inspect({ kind = 'terrain-export', file = s_Name, edits = { strokes = s_Strokes } }, function(p_Report, p_Message)
		if p_Report == nil then
			Failed(p_Reply, p_Message)
			return
		end

		local s_Reply = Answer(p_Report)
		s_Reply.path = TERRAIN_FOLDER .. s_Name
		p_Reply(s_Reply)
	end)
end)

TerrainEditManager:RegisterRequest('previewHeightmap', function(p_Player, p_Args, p_Reply)
	local s_File, s_Metadata = p_Args.file, nil

	-- A file of AuthorFiles:Upload.
	if type(s_File) == 'table' then
		s_File, s_Metadata = s_File.handle, s_File.metadata
	end

	if type(s_File) ~= 'string' or s_File == '' then
		Failed(p_Reply, 'Name a heightmap file in ' .. TERRAIN_FOLDER .. ' on the server.')
		return
	end

	local s_Strokes, s_Err = WorkingStrokes()

	if s_Strokes == nil then
		Failed(p_Reply, s_Err)
		return
	end

	local s_Request = { kind = 'terrain-preview', file = s_File, metadata = s_Metadata, edits = { strokes = s_Strokes } }

	Inspect(s_Request, function(p_Report, p_Message)
		if p_Report == nil then
			Failed(p_Reply, p_Message)
			return
		end

		if not TerrainBuild.IsHeightmapSource(p_Report.source) then
			Failed(p_Reply, 'Rime previewed the heightmap but did not store it for import.')
			return
		end

		m_Previewed[p_Report.source] = true
		p_Reply(Answer(p_Report))
	end)
end)

TerrainEditManager:RegisterRequest('importHeightmap', function(p_Player, p_Args, p_Reply)
	if not m_Previewed[p_Args.source] then
		Failed(p_Reply, 'Preview the heightmap before importing it.')
		return
	end

	local s_Id = tostring(GenerateGuid()):upper()
	m_Logger:Write(tostring(p_Player.name) .. ' imports heightmap ' .. p_Args.source .. ' as stroke ' .. s_Id)
	p_Reply({ ok = true, stroke = { id = s_Id, op = 'heightmap', source = p_Args.source } })
end)

local function NextTextureRequest()
	local s_Args, s_Reply = table.unpack(m_TextureRequests[1])
	local s_Revision = ShaderEditServer:Revision()

	local function s_Finish(p_Answer)
		table.remove(m_TextureRequests, 1)
		s_Reply(p_Answer)

		if #m_TextureRequests > 0 then
			NextTextureRequest()
		end
	end

	if s_Args.textures == nil and m_TexturesRevision == s_Revision then
		s_Finish({ ok = true, textures = m_Textures })
		return
	end

	local s_Surfaces = {}

	for _, l_Entry in ipairs(ShaderEditServer:Snapshot()) do
		if l_Entry.name == nil then
			table.insert(s_Surfaces, { surfaceKey = l_Entry.surfaceKey, programs = l_Entry.programs })
		end
	end

	Inspect({
		kind = 'terrain-textures',
		surfaces = #s_Surfaces > 0 and s_Surfaces or nil,
		textures = s_Args.textures,
		scale = s_Args.scale,
		size = s_Args.size,
		replacement = s_Args.replacement
	}, function(p_Report, p_Message)
		if p_Report == nil then
			s_Finish({ ok = false, message = p_Message })
		elseif BuildTest:IsActive() then
			s_Finish({ ok = false, message = BuildTest.RUNNING_ERROR })
		elseif ShaderEditServer:Revision() ~= s_Revision then
			-- A shader edit came in between.
			NextTextureRequest()
		else
			if s_Args.textures ~= nil then
				ShaderEditServer:Replace(p_Report.surfaces)
			end

			m_Textures = p_Report.textures
			m_LoadedTextures = p_Report.loaded
			m_TexturesRevision = ShaderEditServer:Revision()
			s_Finish({ ok = true, textures = m_Textures, replacement = s_Args.replacement })
		end
	end)
end

-- Without textures to change this only reports. A texture that the level does not have comes with its catalog item, or as
-- the name of a file of the author with its use.
TerrainEditManager:RegisterRequest('layerTextures', function(p_Player, p_Args, p_Reply)
	if p_Args.picture ~= nil then
		local s_Item, s_Error = ProjectObjects:PictureItem(p_Args.picture, p_Args.use)

		if s_Item == nil then
			Failed(p_Reply, s_Error)
			return
		end

		p_Args.item, p_Args.replacement = s_Item, s_Item.name
	end

	local function s_Run(p_Error)
		if p_Error ~= nil then
			Failed(p_Reply, p_Error)
			return
		end

		table.insert(m_TextureRequests, { p_Args, p_Reply })

		if #m_TextureRequests == 1 then
			NextTextureRequest()
		end
	end

	if p_Args.item == nil then
		s_Run()
	elseif BuildTest:IsActive() then
		s_Run(BuildTest.RUNNING_ERROR)
	else
		ProjectObjects:Load(p_Player, p_Args.item, s_Run)
	end
end)

-- The textures that the ground can show: the ones that the level loads, and the ground textures of all maps as catalog
-- items. catalog is nil while Rime still makes its index.
TerrainEditManager:RegisterRequest('groundTextures', function(p_Player, p_Args, p_Reply)
	Inspect({ kind = 'catalog', category = 'Ground textures', limit = 500 }, function(p_Report)
		local s_HasIndex = p_Report ~= nil and not p_Report.indexing

		p_Reply({ ok = true, loaded = m_LoadedTextures or {}, catalog = s_HasIndex and p_Report.items or nil })
	end)
end)

Events:Subscribe('Level:Destroy', function()
	m_Layers = nil

	-- A change is for the level that goes away.
	for _, l_Request in ipairs(m_TextureRequests) do
		l_Request[1] = {}
	end
end)
