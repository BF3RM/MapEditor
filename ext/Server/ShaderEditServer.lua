-- Edited surfaces of the loaded level. AssetServer passes each applied Rime generation here. An entry holds the
-- surface's shader database, with every pixel program the edits apply to regenerated, under the key the database
-- stores it at. Every player receives all entries, and a joining player receives them once its level has loaded.
local ShaderEditServer = {}

local entries = {}
-- The entries of the project whose surface this level could not make. A save keeps them.
local unrestored = {}
-- Player name -> player, for the players whose level has loaded
local receivers = {}
-- Counts the changes of the entries
local revision = 0

-- An entry goes out whole, with the edits by the program they were made on and the surface the programs belong to, so
-- that any viewer can show and revert them.
local function send(player, entry)
	NetEvents:SendToLocal('MapEditor:ShaderEdit', player, entry)
end

local function store(entry)
	entries[entry.surfaceKey] = entry
	revision = revision + 1
	for _, player in pairs(receivers) do send(player, entry) end
end

-- A named surface belongs to one material, which names its asset through an override. Every realm resolves the
-- override when it applies it, so every client creates the asset before it can receive that override.
local function createAsset(entry)
	local asset, problem = PrivateSurfaces.Create(entry.name, entry.surface)
	if asset then NetEvents:Broadcast('MapEditor:PrivateSurface', entry.name, entry.surface) end
	return asset, problem
end

local function isEntry(entry)
	return type(entry) == 'table' and type(entry.surfaceKey) == 'string' and entry.surfaceKey ~= ''
		and type(entry.data) == 'string' and entry.data ~= ''
end

-- Takes the edited surface from Rime's generation report when apply is set. A preview or a refused edit changes
-- nothing. original names the surface that a named surface is made from. Returns false
-- and the reason when the report cannot be read, and otherwise the report without the database, which only the game
-- needs.
function ShaderEditServer:Accept(report, apply, original)
	local ok, result = pcall(json.decode, report)
	if not ok or type(result) ~= 'table' then return false, 'The shader edit report is unreadable.' end
	local data = result.data
	result.data = nil
	-- A null decodes to json.null, which is true in a test.
	if not apply or type(result.refusal) == 'string' or type(data) ~= 'string' then return true, json.encode(result) end

	local request = result.request or {}
	local entry = {
		surfaceKey = result.surfaceKey,
		surface = type(request.surface) == 'string' and request.surface or original,
		name = request.name,
		programs = request.programs,
		data = data
	}
	if not isEntry(entry) then return false, 'The shader edit report has no surface database.' end
	if type(entry.name) == 'string' then
		local asset, problem = createAsset(entry)
		if not asset then return false, 'Could not create the material\'s surface: ' .. problem end
		result.privateSurface = {
			name = entry.name,
			partitionGuid = tostring(asset.partition.guid),
			instanceGuid = tostring(asset.instanceGuid)
		}
	end
	store(entry)
	BuildTest:Changed()
	return true, json.encode(result)
end

-- Removes an edited surface. Every client goes back to the level's own surface.
function ShaderEditServer:Revert(key)
	if not entries[key] then return false end
	entries[key] = nil
	revision = revision + 1
	for _, player in pairs(receivers) do
		NetEvents:SendToLocal('MapEditor:ShaderEditRevert', player, key)
	end
	return true
end

function ShaderEditServer:Revision()
	return revision
end

-- Stores the surfaces of Rime's layer texture report. A surface without a database has no edits left.
function ShaderEditServer:Replace(surfaces)
	for _, surface in ipairs(surfaces) do
		if isEntry(surface) then
			store(surface)
		else
			ShaderEditServer:Revert(surface.surfaceKey)
		end
	end
	BuildTest:Changed()
end

-- The edited surfaces as a plain array, for saving and export. data is the surface's shader database in base64, and
-- programs the edits of the Rime request that produced it.
function ShaderEditServer:Snapshot()
	local list = {}
	for _, entry in pairs(entries) do list[#list + 1] = entry end
	for _, entry in ipairs(unrestored) do
		if not entries[entry.surfaceKey] then list[#list + 1] = entry end
	end
	table.sort(list, function(a, b) return a.surfaceKey < b.surfaceKey end)
	return list
end

-- The textures that the ground shows in place of its own, by lowercase name.
function ShaderEditServer:OtherTextures()
	local textures = {}
	for _, entry in pairs(entries) do
		for _, program in ipairs(entry.programs or {}) do
			for _, texture in pairs(program.textures or {}) do textures[texture:lower()] = true end
		end
	end
	return textures
end

-- Replaces the edited surfaces with saved ones from Snapshot. Clients load them once their level has loaded.
function ShaderEditServer:Restore(saved)
	for key in pairs(entries) do ShaderEditServer:Revert(key) end
	unrestored = {}
	for _, entry in ipairs(saved or {}) do
		if isEntry(entry) then
			local asset, problem = true, nil
			if type(entry.name) == 'string' then asset, problem = createAsset(entry) end
			if asset then
				store(entry)
			else
				unrestored[#unrestored + 1] = entry
				print('[MapEditor] Could not create the surface ' .. entry.name .. ': ' .. problem)
			end
		end
	end
end

-- Sends a joining player the asset of every named surface, ahead of the material overrides that name them.
function ShaderEditServer:SendSurfaceAssets(player)
	for _, entry in pairs(entries) do
		if type(entry.name) == 'string' then
			NetEvents:SendToLocal('MapEditor:PrivateSurface', player, entry.name, entry.surface)
		end
	end
end

-- A client asks once its level has loaded, since the surfaces belong to that level. A client that stayed through a
-- project load gets no other notice of the private surfaces it restored.
NetEvents:Subscribe('MapEditor:ShaderEditReady', function(player)
	ShaderEditServer:SendSurfaceAssets(player)
	for _, entry in pairs(entries) do send(player, entry) end
	receivers[player.name] = player
end)

Events:Subscribe('Player:Left', function(player)
	receivers[player.name] = nil
end)

-- Edited surfaces belong to the level of their database. A saved project restores them after the next load.
Events:Subscribe('Level:Destroy', function()
	entries = {}
	receivers = {}
	revision = revision + 1
end)

return ShaderEditServer
