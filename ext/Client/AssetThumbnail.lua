-- Thumbnails for the Content Browser. The WebUI asks for the tiles that it shows. Cached images are answered at once. The
-- rest are captured several at a time, each from a DocumentPreview of its own. Objects that the level does not have come
-- in groups from an ObjectBundle.
local DocumentPreview = require 'DocumentPreview'
local ObjectBundle = require 'ObjectBundle'

-- The view is twice as large as SIZE in WebUI AssetThumbnail.vue, because ClientUtils halves a capture.
local SIZE = 288
local VIEWS = 8
-- An author's own request to Rime waits until the group before it is done.
local GROUP_LIMIT = 32
-- Groups on their way or in use. The game takes about 25 frames to load a bundle, but it can load several at a time.
local GROUPS = 4
local CAPTURE_TIMEOUT = 5

local VIEW = {width = SIZE, height = SIZE, yaw = 35, pitch = 20, zoom = 1, panX = 0, panY = 0, mode = 'lit'}

-- Requests of the WebUI that no group has, the oldest first.
local queue = {}
-- Views in use: {request, preview, group, elapsed}.
local jobs = {}
-- {bundle, requests, ready}. requests have no view yet.
local groups = {}
-- Keys of the objects that this level could not draw.
local failed = {}

-- url nil tells the WebUI the request was dropped and may be asked again. '' means it cannot be rendered.
local function reply(key, url)
	WebUpdater:AddUpdate('Thumbnail', {key = key, url = url})
end

local function fail(key)
	failed[key] = true
	reply(key, '')
end

local function isDrawn(key)
	for _, job in ipairs(jobs) do
		if job.request.key == key then return true end
	end
	return false
end

-- The list with the waiting request of this key and its place there.
local function findWaiting(key)
	local lists = {queue}
	for _, group in ipairs(groups) do table.insert(lists, group.requests) end
	for _, requests in ipairs(lists) do
		for i, request in ipairs(requests) do
			if request.key == key then return requests, i end
		end
	end
end

local function source(request, group)
	if group then return group.bundle:Source(request.item) or {} end
	if request.guid then return {guids = {request.guid}} end
	return {partition = request.partition, instance = request.instance, variation = request.variation}
end

local function open(request, group)
	local preview = DocumentPreview.Open(source(request, group))
	local viewId = preview and preview:Update(VIEW) or 0
	-- The capture takes the next picture that the view draws.
	if viewId ~= 0 and ClientUtils:CaptureThumbnail(viewId, request.key) then
		table.insert(jobs, {request = request, preview = preview, group = group, elapsed = 0})
		return
	end
	if preview then preview:Close() end
	fail(request.key)
end

-- Has Rime make the next group: the objects of one source, because Rime reads all of a source for its first object. A
-- group that could not be made comes back in halves, until the object at fault is alone.
local function openGroup()
	local first
	for _, request in ipairs(queue) do
		if request.item then
			first = request
			break
		end
	end
	if not first then return end

	local group = {requests = {}}
	local items, rest = {}, {}
	for _, request in ipairs(queue) do
		local fits = request.item and request.item.source == first.item.source and request.limit == first.limit
		if fits and #items < (first.limit or GROUP_LIMIT) then
			table.insert(group.requests, request)
			table.insert(items, request.item)
		else
			table.insert(rest, request)
		end
	end
	queue = rest
	table.insert(groups, group)

	group.bundle = ObjectBundle.Open(items, function(message)
		if not message then
			group.ready = true
			return
		end
		if #items == 1 then print('[MapEditor] No picture of ' .. items[1].name .. ': ' .. message) end
		for _, request in ipairs(group.requests) do
			request.limit = #items // 2
			if #items == 1 then
				fail(request.key)
			else
				table.insert(queue, request)
			end
		end
		group.requests = {}
	end)
end

local function closeGroups()
	for i = #groups, 1, -1 do
		local group = groups[i]
		local used = #group.requests > 0
		for _, job in ipairs(jobs) do used = used or job.group == group end
		if not used then
			group.bundle:Close()
			table.remove(groups, i)
		end
	end
end

local function openNext()
	for i, request in ipairs(queue) do
		if not request.item then
			table.remove(queue, i)
			open(request)
			return
		end
	end
	for _, group in ipairs(groups) do
		if group.ready and #group.requests > 0 then
			open(table.remove(group.requests, 1), group)
			return
		end
	end
end

Events:Subscribe('Engine:Update', function(delta)
	if not Gameplay.m_IsLevelLoaded then return end
	for i = #jobs, 1, -1 do
		local job = jobs[i]
		job.elapsed = job.elapsed + delta
		local url = ClientUtils:GetCachedThumbnail(job.request.key)
		if url ~= '' or job.elapsed > CAPTURE_TIMEOUT then
			if url ~= '' then reply(job.request.key, url) else fail(job.request.key) end
			job.preview:Close()
			table.remove(jobs, i)
		end
	end
	if #jobs < VIEWS and not StagedBundles:IsLoading() then openNext() end
	closeGroups()
	if #groups < GROUPS then openGroup() end
end)

-- {key, partition, instance} for a loaded blueprint, {key, guid} for a level object, {key, item} for a catalog item that is
-- not loaded, {key} for a picture from before only, which gets no answer without one, {key, cancel = true}.
Events:Subscribe('MapEditor:Thumbnail', function(message)
	local ok, request = pcall(json.decode, message)
	if not ok or type(request) ~= 'table' or type(request.key) ~= 'string' then return end

	local requests, index = findWaiting(request.key)
	if request.cancel then
		if requests then table.remove(requests, index) end
		return
	end
	if requests or isDrawn(request.key) then return end

	local url = failed[request.key] and '' or ClientUtils:GetCachedThumbnail(request.key)
	if url ~= '' or failed[request.key] then
		reply(request.key, url)
	elseif request.partition or request.guid or request.item then
		table.insert(queue, request)
	end
end)

-- DocumentPreview and ObjectBundle free what they have on Level:Destroy.
Events:Subscribe('Level:Destroy', function()
	for _, request in ipairs(queue) do reply(request.key, nil) end
	for _, job in ipairs(jobs) do reply(job.request.key, nil) end
	for _, group in ipairs(groups) do
		for _, request in ipairs(group.requests) do reply(request.key, nil) end
	end
	queue, jobs, groups, failed = {}, {}, {}, {}
end)
