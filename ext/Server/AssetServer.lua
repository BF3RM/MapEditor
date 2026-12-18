local started = false

local function startCompiler()
	if not started and AssetCompiler ~= nil then
		started = AssetCompiler:Start()
	end
end

startCompiler()
if AssetCompiler == nil then
	print("AssetCompiler is missing from this server build. Asset compilation is disabled.")
end

local pending
local inspection
local viewers = {}
local owner
local preview
local snapshot
local revision = 0
local shaders
local shaderRevision = 0
local chunkSize = 8000

local function notify(player, kind, value)
	NetEvents:SendToLocal('MapEditor:AssetReply', player, {kind = kind, data = value})
end

-- The save reply carries the HTTP status so the WebUI settles native and HTTP saves the same way.
local function reportSave(player, status, result)
	notify(player, 'saved', status .. ':' .. result)
end

-- Inspection replies go to their requester alone as "id:status:first:total:piece". first and total count bytes. A
-- piece ends on a whole UTF-8 character, so it reaches the WebUI as valid text. Returns where the next piece starts.
local function sendInspection(player, id, status, first, data)
	local after = first + chunkSize
	-- Bytes 0x80-0xBF continue a UTF-8 character, which is at most 4 bytes long.
	for _ = 1, 3 do
		local byte = data:byte(after)
		if not byte or byte < 0x80 or byte >= 0xC0 then break end
		after = after - 1
	end
	notify(player, 'inspection', id .. ':' .. status .. ':' .. first .. ':' .. #data .. ':' .. data:sub(first, after - 1))
	return after
end

local function answerInspection(player, id, status, message)
	sendInspection(player, id, status, 1, json.encode({message = message}))
end

-- A request still running or still being sent is answered, so the editor does not wait for it.
local function settleInspections(message)
	if inspection and viewers[inspection.viewer.player.name] == inspection.viewer then
		answerInspection(inspection.viewer.player, inspection.id, 503, message)
	end
	inspection = nil
	for _, viewer in pairs(viewers) do
		if viewer.inspection then
			answerInspection(viewer.player, viewer.inspection.id, 503, message)
			viewer.inspection = nil
		end
	end
end

local function leave(player)
	if pending == viewers[player.name] then pending = nil end
	viewers[player.name] = nil
	if owner == player.name then
		owner = next(viewers)
		if owner then
			notify(viewers[owner].player, 'owner', 'yes')
		end
	end
end

local function showPreview()
	if owner then
		notify(viewers[owner].player, 'show', '')
		return
	end

	local players = PlayerManager:GetPlayers()
	if #players == 1 then
		notify(players[1], 'show', '')
	end
end

local function pollCompiler()
	local data, status, result, update, layout, show = AssetCompiler:Poll()
	if status ~= 0 then
		if pending then
			reportSave(pending.player, status, result)
			-- A conflict means the viewer holds a stale base, so it receives the base and shader update again.
			if status == 409 then pending.revision = 0 end
		end
		pending = nil
	end
	-- A layout edit, in game or over HTTP, only refreshes what joining clients receive. Current viewers
	-- keep their copy, and a transfer of the replaced data restarts with the refreshed data.
	if layout then
		for _, viewer in pairs(viewers) do
			local sending = viewer.data
			if sending and data ~= '' and sending == snapshot then
				viewer.data, viewer.revision = nil, 0
			elseif sending and update ~= '' and sending == shaders then
				viewer.data, viewer.shaderRevision = nil, nil
			end
		end
	end
	if data ~= '' then
		snapshot = data
		if not layout then
			shaders = nil
			revision = revision + 1
			if show then showPreview() end
		end
	end
	if update ~= '' then
		shaders = update
		if not layout then shaderRevision = shaderRevision + 1 end
	end

	local inspected, report = AssetCompiler:PollInspection()
	if inspected ~= 0 and inspection then
		local viewer = inspection.viewer
		if viewers[viewer.player.name] == viewer then
			viewer.inspection = {id = inspection.id, status = inspected, data = report, offset = 1}
		end
		inspection = nil
	end
end

NetEvents:Subscribe('MapEditor:AssetRequest', function(player, message)
	local action, data = message:match('^(%a+):(.*)$')
	local name = player.name
	if action == 'open' then
		startCompiler()
		owner = owner or name
		viewers[name] = {player = player, revision = 0}
		notify(player, 'owner', owner == name and 'yes' or 'no')
		if not started then
			notify(player, 'status', 'Asset compiler unavailable. Check the server log.')
		elseif not snapshot then
			notify(player, 'status', 'Send an asset from Blender')
		end
	elseif action == 'close' then
		leave(player)
	elseif action == 'inspect' then
		-- Any viewer may inspect. It changes neither the project nor the preview.
		local ok, request = pcall(json.decode, data)
		-- json.decode gives every number as a float, which would reach the WebUI as "1.0".
		local id = ok and type(request) == 'table' and type(request.id) == 'number' and math.tointeger(request.id)
		if not id then return end
		local viewer = viewers[name]
		if not viewer then
			answerInspection(player, id, 503, 'Open the asset view first.')
		elseif not started then
			answerInspection(player, id, 503, 'Asset compiler unavailable.')
		elseif viewer.inspection then
			answerInspection(player, id, 503, 'The previous inspection is still being sent.')
		elseif AssetCompiler:InspectAsync(data) then
			inspection = {viewer = viewer, id = id}
		else
			answerInspection(player, id, 503, 'Another inspection is in progress.')
		end
	elseif owner == name then
		if action == 'preview' then
			preview = data
			for key, viewer in pairs(viewers) do
				if key ~= name then notify(viewer.player, 'preview', data) end
			end
		elseif action == 'edit' or action == 'build' then
			if not started then
				reportSave(player, 503, '{"message":"Asset compiler unavailable."}')
			elseif AssetCompiler:BuildAsync(action, data) then
				pending = viewers[name]
			else
				reportSave(player, 503, '{"message":"A build is already in progress."}')
			end
		end
	end
end)

Events:Subscribe('Engine:Update', function()
	if not started then return end
	pollCompiler()
	for _, viewer in pairs(viewers) do
		if snapshot and viewer.revision ~= revision then
			viewer.revision = revision
			viewer.shaderRevision = nil
			viewer.data, viewer.offset = snapshot, 1
		elseif not viewer.data and shaders and viewer.shaderRevision ~= shaderRevision then
			viewer.shaderRevision = shaderRevision
			viewer.data, viewer.offset = shaders, 1
		end
		-- Snapshot and shader data go first. An inspection takes the rest of the chunks of this update.
		local budget = 8
		while budget > 0 do
			local data = viewer.data
			if not data then break end
			local first = viewer.offset
			local last = first + chunkSize - 1
			NetEvents:SendToLocal('MapEditor:AssetChunk', viewer.player, {
				first = first, total = #data, data = data:sub(first, last)
			})
			budget = budget - 1
			viewer.offset = last + 1
			if last >= #data then
				viewer.data = nil
				if data == snapshot and preview and viewer.player.name ~= owner then
					notify(viewer.player, 'preview', preview)
				end
				break
			end
		end
		while budget > 0 and viewer.inspection do
			local sending = viewer.inspection
			sending.offset = sendInspection(viewer.player, sending.id, sending.status, sending.offset, sending.data)
			budget = budget - 1
			if sending.offset > #sending.data then viewer.inspection = nil end
		end
	end
end)

Events:Subscribe('Player:Left', leave)

-- The compiler builds for the loaded level. Another local server may still own the Blender port while shutting down.
Events:Subscribe('Level:Loaded', function()
	startCompiler()
	if not started then return end
	AssetCompiler:CaptureTarget()
	-- The compiler drops a save sent before the level finished loading.
	if pending then
		reportSave(pending.player, 503, '{"message":"The level changed. Send it again."}')
		pending = nil
	end
	settleInspections('The level changed. Inspect again.')
end)

Events:Subscribe('Level:Destroy', function()
	if started then AssetCompiler:ClearTarget() end
	settleInspections('The level changed. Inspect again.')
	viewers = {}
	owner = nil
	preview = nil
	pending = nil
	snapshot = nil
	shaders = nil
	revision = 0
	shaderRevision = 0
end)
