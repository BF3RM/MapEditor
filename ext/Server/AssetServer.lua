-- The host runs the project service. Viewers receive complete revisions over
-- the same local mod event channel as the partition inspector.
local service = 'http://127.0.0.1:8092'
local viewers = {}
local owner
local preview
local snapshot
local revision = 0
local elapsed = 0
local fetching = false
local chunkSize = 8000

local function notify(player, kind, value)
	NetEvents:SendToLocal('MapEditor:AssetReply', player, {kind = kind, data = value})
end

local function leave(player)
	viewers[player.name] = nil
	if owner == player.name then
		owner = next(viewers)
		if owner then
			notify(viewers[owner].player, 'owner', 'yes')
		end
	end
end

local function fetch()
	fetching = true
	Net:GetHTTPAsync(service .. '/revision', function(response)
		local current = response and tonumber(response.body)
		if not current or current == 0 then
			for _, viewer in pairs(viewers) do
				notify(viewer.player, 'status', current and 'Send an asset from Blender' or 'Start the host asset service')
			end
		elseif revision ~= current then
			Net:GetHTTPAsync(service .. '/preview', function(result)
				if result and result.status == 200 then
					snapshot = result.body
					revision = current
				else
					for _, viewer in pairs(viewers) do
						notify(viewer.player, 'status', 'Could not build the preview')
					end
				end
				fetching = false
			end)
			return
		end
		fetching = false
	end)
end

NetEvents:Subscribe('MapEditor:AssetRequest', function(player, message)
	local action, data = message:match('^(%a+):(.*)$')
	local name = player.name
	if action == 'open' then
		owner = owner or name
		viewers[name] = {player = player, revision = 0}
		notify(player, 'owner', owner == name and 'yes' or 'no')
	elseif action == 'close' then
		leave(player)
	elseif owner == name then
		if action == 'preview' then
			preview = data
			for key, viewer in pairs(viewers) do
				if key ~= name then notify(viewer.player, 'preview', data) end
			end
		elseif action == 'edit' or action == 'build' then
			if action == 'build' then
				local request = json.decode(data)
				data = json.encode({id = request.id, revision = request.revision})
			end
			Net:PostHTTPAsync(service .. '/' .. action, data, function(response)
				local viewer = viewers[name]
				if not viewer then return end
				local result = response and response.body or '{"message":"Host asset service unavailable"}'
				notify(viewer.player, 'saved', result)
				if response and response.status == 409 then viewer.revision = 0 end
			end)
		end
	end
end)

Events:Subscribe('Engine:Update', function(dt)
	if not owner then return end
	elapsed = elapsed + dt
	if not fetching and elapsed >= 0.75 then
		elapsed = 0
		fetch()
	end
	for _, viewer in pairs(viewers) do
		if snapshot and viewer.revision ~= revision then
			viewer.revision = revision
			viewer.offset = 1
		end
		for i = 1, 8 do
			if not viewer.offset then break end
			local first = viewer.offset
			local last = first + chunkSize - 1
			NetEvents:SendToLocal('MapEditor:AssetChunk', viewer.player, {
				first = first, total = #snapshot, data = snapshot:sub(first, last)
			})
			viewer.offset = last < #snapshot and last + 1 or nil
			if not viewer.offset and preview and viewer.player.name ~= owner then
				notify(viewer.player, 'preview', preview)
			end
		end
	end
end)

Events:Subscribe('Player:Left', leave)
Events:Subscribe('Level:Destroy', function()
	viewers = {}
	owner = nil
	snapshot = nil
	preview = nil
	revision = 0
end)
