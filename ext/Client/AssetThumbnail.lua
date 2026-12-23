-- Thumbnails for the Content Browser. The WebUI asks for the tiles it shows. Cached images are
-- answered at once, the rest are captured one at a time from a single DocumentPreview view.
local DocumentPreview = require 'DocumentPreview'

-- Must match SIZE in WebUI AssetThumbnail.vue, which is part of every key.
local SIZE = 72
local QUEUE_LIMIT = 64
-- Time the copy renders before capture, so streamed meshes and textures can arrive.
local SETTLE_TIME = 0.5
local CAPTURE_TIMEOUT = 5
local POLL_INTERVAL = 0.1

local VIEW = {width = SIZE, height = SIZE, yaw = 35, pitch = 20, zoom = 1, panX = 0, panY = 0, mode = 'lit'}

local queue = {}
local preview
local job

-- url nil tells the WebUI the request was dropped and may be asked again. '' means it cannot be rendered.
local function reply(key, url)
	WebUpdater:AddUpdate('Thumbnail', {key = key, url = url})
end

local function removeQueued(key)
	for i, request in ipairs(queue) do
		if request.key == key then
			table.remove(queue, i)
			return
		end
	end
end

local function source(request)
	if request.guid then
		return {guids = {request.guid}}
	end

	return {partition = request.partition, instance = request.instance, variation = request.variation}
end

local function start(request)
	local ok

	if preview then
		ok = preview:SetSource(source(request))
	else
		preview = DocumentPreview.Open(source(request))
		ok = preview ~= nil
	end

	local viewId = ok and preview:Update(VIEW) or 0

	job = {key = request.key, viewId = viewId, elapsed = 0, polled = 0, captured = false}
end

local function finish(url)
	reply(job.key, url)
	job = nil

	if #queue == 0 and preview then
		preview:Close()
		preview = nil
	end
end

local function update(delta)
	if not Gameplay.m_IsLevelLoaded then
		return
	end

	if not job then
		local request = table.remove(queue, 1)

		if request then
			start(request)

			if job.viewId == 0 then
				finish('')
			end
		end

		return
	end

	job.elapsed = job.elapsed + delta

	if not job.captured then
		if job.elapsed < SETTLE_TIME then
			return
		end

		job.captured = ClientUtils:CaptureThumbnail(job.viewId, job.key)

		if not job.captured then
			finish('')
		end

		return
	end

	if job.elapsed - job.polled < POLL_INTERVAL then
		return
	end

	job.polled = job.elapsed

	local url = ClientUtils:GetCachedThumbnail(job.key)

	if url ~= '' then
		finish(url)
	elseif job.elapsed > SETTLE_TIME + CAPTURE_TIMEOUT then
		-- Destroying the view drops the capture in flight, so it cannot store the next asset under this key.
		preview:Close()
		preview = nil
		finish('')
	end
end

-- {key, partition, instance} for a loaded blueprint, {key, guid} for a level object, {key} for an asset that is not loaded,
-- which can have a picture from before, {key, cancel = true}.
Events:Subscribe('MapEditor:Thumbnail', function(message)
	local ok, request = pcall(json.decode, message)

	if not ok or type(request) ~= 'table' or type(request.key) ~= 'string' then
		return
	end

	removeQueued(request.key)

	if request.cancel or (job and job.key == request.key) then
		return
	end

	local url = ClientUtils:GetCachedThumbnail(request.key)

	if url ~= '' then
		reply(request.key, url)
		return
	end

	if not request.partition and not request.guid then
		reply(request.key, nil)
		return
	end

	table.insert(queue, request)

	if #queue > QUEUE_LIMIT then
		reply(table.remove(queue, 1).key, nil)
	end
end)

Events:Subscribe('Engine:Update', function(delta)
	update(delta)
end)

-- DocumentPreview closes its previews on Level:Destroy.
Events:Subscribe('Level:Destroy', function()
	for _, request in ipairs(queue) do
		reply(request.key, nil)
	end

	if job then
		reply(job.key, nil)
	end

	queue = {}
	job = nil
	preview = nil
end)
