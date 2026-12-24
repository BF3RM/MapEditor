-- The terrain part of a playable build. The build request carries the saved project's strokes in apply order, and
-- Rime's build_level_bundle applies them to the level's stock layers and encodes the whole terrain.
local TerrainBuild = {}

-- Imported heightmaps keep the content-hash name Rime gave them under the authoring folder's terrain/.
function TerrainBuild.IsHeightmapSource(p_Source)
	return type(p_Source) == 'string' and p_Source:match('^%x+%.r16$') ~= nil
end

-- The stroke as Rime reads it, or nil and the reason it cannot be built.
local function BuildStroke(p_Stroke)
	local s_Stroke, _, s_Err = TerrainEdits.ReadStroke(p_Stroke)

	if s_Stroke == nil then
		return nil, 'stroke ' .. tostring(type(p_Stroke) == 'table' and p_Stroke.id or '?') .. ': ' .. tostring(s_Err)
	end

	if s_Stroke.op == 'heightmap' then
		return { id = s_Stroke.id, op = s_Stroke.op, source = s_Stroke.source }
	end

	return { id = s_Stroke.id, op = s_Stroke.op, dabs = s_Stroke.dabs, layer = s_Stroke.layer, color = s_Stroke.color,
		material = s_Stroke.material }
end

---The strokes as Rime reads them, in order. Every stroke that cannot be built adds a reason to p_Problems.
---@param p_Strokes table[] project strokes { id, op, dabs, layer?, color?, material?, source? }
---@param p_Problems string[]
---@return table[]
function TerrainBuild.Strokes(p_Strokes, p_Problems)
	local s_Built = {}

	for _, l_Stroke in ipairs(p_Strokes) do
		local s_Stroke, s_Err = BuildStroke(l_Stroke)

		if s_Stroke == nil then
			table.insert(p_Problems, 'Terrain: ' .. s_Err)
		else
			table.insert(s_Built, s_Stroke)
		end
	end

	return s_Built
end

---@param p_Save table the project as ProjectManager:ExportProject gives it
---@param p_Problems string[] every reason the terrain cannot be built is appended here
---@return table|nil request { level, edits = { strokes } } for build_level_bundle, nil when the project has no terrain edits
function TerrainBuild.Prepare(p_Save, p_Problems)
	local s_Saved = p_Save.terrainEdits

	if type(s_Saved) ~= 'table' or #s_Saved == 0 then
		return nil
	end

	local s_Level = p_Save.header and p_Save.header.mapName

	if type(s_Level) ~= 'string' or s_Level == '' then
		table.insert(p_Problems, 'The project has terrain edits but no level.')
		return nil
	end

	local s_Strokes = TerrainBuild.Strokes(s_Saved, p_Problems)

	if #s_Strokes == 0 then
		return nil
	end

	return { level = s_Level:lower(), edits = { strokes = s_Strokes } }
end

return TerrainBuild
