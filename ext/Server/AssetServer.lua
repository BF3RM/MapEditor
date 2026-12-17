local started = AssetCompiler:Start()
local pending
local viewers = {}
local owner
local preview
local snapshot
local revision = 0
local chunkSize = 8000

local function notify(player, kind, value)
	NetEvents:SendToLocal('MapEditor:AssetReply', player, {kind = kind, data = value})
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

local function pollCompiler()
	local data, status, result = AssetCompiler:Poll()
	if status ~= 0 then
		if pending then
			notify(pending.player, 'saved', result)
			if status == 409 then pending.revision = 0 end
		end
		pending = nil
	end
	if data ~= '' then
		snapshot = data
		revision = revision + 1
	end
end

NetEvents:Subscribe('MapEditor:AssetRequest', function(player, message)
	local action, data = message:match('^(%a+):(.*)$')
	local name = player.name
	if action == 'open' then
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
	elseif owner == name then
		if action == 'preview' then
			preview = data
			for key, viewer in pairs(viewers) do
				if key ~= name then notify(viewer.player, 'preview', data) end
			end
		elseif action == 'edit' or action == 'build' then
			if not started then
				notify(player, 'saved', '{"message":"Asset compiler unavailable."}')
			elseif AssetCompiler:BuildAsync(action, data) then
				pending = viewers[name]
			else
				notify(player, 'saved', '{"message":"A build is already in progress."}')
			end
		end
	end
end)

Events:Subscribe('Engine:Update', function()
	if not started or not owner then return end
	pollCompiler()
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
	preview = nil
	pending = nil
end)
