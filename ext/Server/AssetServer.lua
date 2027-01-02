local ShaderEditServer = require "ShaderEditServer"
local AuthoringProject = require "AuthoringProject"
local EbxEdits = require "__shared/EbxEdits"
local started = false

-- The Rime inspections that wait for a result, by job. The asset compiler runs them one after the other.
local inspections = {}
-- The level build in progress, for Test Build: { job, player, data, request, where, superbundles, header, transactions,
-- changes, map }. job is nil while Rime reads the game's modes or makes the bundle with the placed objects. map is the name of a new map.
local levelBuild
-- The bundle with the placed objects of the last build: {files, bytes}. A build of the same objects uses it again.
local objectBundle
local viewers = {}
local owner
local preview
-- The base preview: { data, toc, sb }. data is its JSON text, toc and sb are the preview bundle files.
local snapshot
local shaders
-- Delivery counters: each new base or shader update increases one, and a viewer receives what it has not seen. They
-- start again with each level and are not project revisions.
local baseDelivery = 0
local overlayDelivery = 0

local function notify(player, kind, value)
	NetEvents:SendToLocal('MapEditor:AssetReply', player, {kind = kind, data = value})
end

local function message(text)
	return json.encode({message = text})
end

-- The installed assets that a saved map uses.
local function savedMapPartitions(project)
	local partitions = {}
	for _, object in ipairs(DataBaseManager:GetProjectDataByProjectId(project) or {}) do
		if not object.isDeleted and object.blueprintCtrRef then
			table.insert(partitions, tostring(object.blueprintCtrRef.partitionGuid))
		end
	end

	for _, dependency in ipairs(DataBaseManager:GetProjectDependencies(project)) do
		table.insert(partitions, dependency.id)
	end

	for _, object in ipairs(ProjectObjectsRecords:ReadProject(project)) do
		table.insert(partitions, object.item.id)
		for _, id in ipairs(object.partitions or {}) do
			table.insert(partitions, id)
		end
	end

	return partitions
end

-- The last save of each map that authors made, and the title of the running one.
local function savedMaps()
	local latest = {}
	for _, header in ipairs(DataBaseManager:GetProjectHeaders() or {}) do
		local other = latest[header.projectName]
		if header.mapName == 'EditorMap' and (not other or header.id > other.id) then
			latest[header.projectName] = header
		end
	end

	local projects = {}
	for _, header in pairs(latest) do
		local map = MapProjectRecords:ReadProject(header.id)[1]
		if map then
			table.insert(projects, { id = header.id, title = map.title })
		end
	end

	local current = MapProject:ExportForProject()[1]
	return { projects = projects, title = current and current.title }
end

local function startCompiler()
	if not started and AssetCompiler ~= nil then
		started = AssetCompiler:Start()
		if started then
			-- An older VU has no such function and keeps every file.
			if AssetCompiler.DeleteUnsavedFiles ~= nil then AssetCompiler:DeleteUnsavedFiles() end
			AuthoringProject:CompilerStarted()
		end
	end
end

-- A layout edit only refreshes what joining clients receive. Current viewers keep their copy.
AuthoringProject:Listen(function(base, overlay, layout)
	if base and layout then
		if snapshot then snapshot.data = base.data end
	elseif base then
		snapshot = base
		shaders = nil
		baseDelivery = baseDelivery + 1
	end
	if overlay then
		shaders = overlay
		if not layout then overlayDelivery = overlayDelivery + 1 end
	end
end, function()
	snapshot, shaders, preview = nil, nil, nil
	for _, viewer in pairs(viewers) do
		viewer.base, viewer.overlay = 0, nil
		notify(viewer.player, 'reset', '')
		notify(viewer.player, 'status', 'Send an asset from Blender')
	end
end)

startCompiler()
if AssetCompiler == nil then
	print("AssetCompiler is not available. Asset compilation is disabled.")
end

local function answerBlender(player, id, status, body)
	NetEvents:SendToLocal('MapEditor:BlenderReply', player, {id = id, status = status, data = body})
end

-- The save reply carries the HTTP status so the WebUI settles native and HTTP saves the same way.
local function reportSave(player, status, result)
	notify(player, 'saved', status .. ':' .. result)
end

-- An inspection reply goes to its requester alone. report is Rime's JSON text.
local function sendInspection(player, id, status, report)
	NetEvents:SendToLocal('MapEditor:AssetInspection', player, {id = id, status = status, report = report})
end

local function answerInspection(player, id, status, text)
	sendInspection(player, id, status, message(text))
end

-- Starts a Rime inspection. Returns false and the reason when it cannot start.
local function startInspection(data, state)
	local _, generation = AssetCompiler:Target()
	local job, reason = AssetCompiler:Submit('inspect', generation, data)
	if not job then return false, reason end
	inspections[job] = state
	return true
end

-- Requests still running are answered, so the editor does not wait for them.
local function settleInspections(text)
	local settled = inspections
	inspections = {}
	for _, state in pairs(settled) do
		if state.callback then
			state.callback(503, message(text))
		elseif viewers[state.viewer.name] == state.viewer then
			answerInspection(state.viewer.player, state.id, 503, text)
		end
	end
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

-- retry: the failure is transient, so building again without changes can succeed.
local function projectResult(player, status, text, path, retry)
	if status == 'error' then print('Project build failed: ' .. text:gsub('\n', ' ')) end
	NetEvents:SendToLocal('MapEditorClient:ProjectBuild', player, {status = status, message = text, path = path, retry = retry})
end

local function failLevelBuild(text, retry)
	local player = PlayerManager:GetPlayerByName(levelBuild.player)
	levelBuild = nil
	if player then
		projectResult(player, 'error', 'Project saved. ' .. text, nil, retry)
	end
end

local function submitLevelBuild(request)
	local _, generation = AssetCompiler:Target()
	local job, refusal = AssetCompiler:Submit('build_level', generation, request)
	levelBuild.job = job
	if not job then
		failLevelBuild(refusal, true)
	end
end

-- Puts the bundle of the placed objects into the build, and submits it.
local function buildObjects(build)
	local objects = build.objects
	if not objectBundle or objectBundle.files.name ~= objects.name then
		ProjectObjects:Build(objects.name, objects.items, function(failure, files, report)
			if failure then
				failLevelBuild(failure)
				return
			end
			if objectBundle then
				AssetCompiler:Discard(objectBundle.files.toc)
				AssetCompiler:Discard(objectBundle.files.sb)
			end
			objectBundle = {files = files, bytes = report.bytes}
			buildObjects(build)
		end)
		return
	end

	build.superbundles = {objectBundle.files}
	levelBuild.superbundles = build.superbundles
	levelBuild.where = levelBuild.where .. string.format('\nThe objects and textures that this level doesn\'t have add %.1f MB, ' ..
		'which every player downloads.', objectBundle.bytes / 1048576)
	submitLevelBuild(json.encode(build))
end

-- The build is what Test Build plays from now on.
local function setTestBuild()
	local build = levelBuild
	levelBuild = nil
	BuildTest:SetBuild(build.data, build.header, build.transactions, build.changes, build.request, build.superbundles)
end

-- Gives a prepared build to Rime.
-- test is the request for the test of a new map: it does not use the mod, but has Rime make the map again under the name of the editor's level.
local function startLevelBuild(build, test, isForTest)
	-- For Test Build, which selects the project by the name of the level.
	levelBuild.data = json.encode((test or build).data)
	levelBuild.request = test and json.encode(test)
	if isForTest and test then
		local player = PlayerManager:GetPlayerByName(levelBuild.player)
		setTestBuild()
		if player then projectResult(player, 'success', 'Project saved.') end
	elseif build.objects then
		buildObjects(build)
	else
		submitLevelBuild(json.encode(build))
	end
end

-- instance is the weapon or vehicle to build by itself, or nil for the whole project.
local function buildProject(player, name, isForTest, instance)
	if type(name) ~= 'string' or not name:find('%S') then
		return 'Enter a project name.'
	end
	if not ServerTransactionManager:IsPlayerReady(player) then
		return 'Wait for the level to finish loading.', true
	end
	if BuildTest:IsActive() then
		return BuildTest.RUNNING_ERROR, true
	end
	if levelBuild then
		return 'A build is already in progress.', true
	end

	startCompiler()
	if not started then
		return 'Rime is missing on the server. The server needs it to build mods.'
	end
	local saved, reason = ProjectManager:SaveProjectCoroutine({projectName = name})
	if not saved then
		return reason or 'Couldn\'t save the project.'
	end

	local save = ProjectManager:ExportProject(ProjectManager.m_CurrentProjectHeader.id)
	local BuildLevel = require('BuildLevel')
	local build, problems
	if instance then
		build, problems = BuildLevel.PrepareAsset(save, instance:lower())
	else
		build, problems = BuildLevel.Prepare(save)
	end
	if not build then
		return 'Project saved, but it can\'t be built.\n' .. table.concat(problems, '\n')
	end
	local header = ProjectManager.m_CurrentProjectHeader
	levelBuild = {
		player = player.name,
		instance = instance,
		where = build.where,
		header = {id = header.id, timeStamp = header.timeStamp, mapName = header.mapName, gameModeName = header.gameModeName},
		transactions = #ServerTransactionManager.m_Transactions,
		changes = BuildTest.m_Changes,
		map = build.level and build.level.level
	}
	projectResult(player, 'building', 'Project saved. Building the mod on the server.')
	-- The test of a new map keeps the light.
	if not instance and not (isForTest and build.level) then
		LevelLight:Forget()
	end

	BuildLevel.AddModes(build, header.mapName, function(problem, test)
		if problem then
			failLevelBuild(problem)
		else
			startLevelBuild(build, test, isForTest)
		end
	end)
end

NetEvents:Subscribe('ProjectManager:Build', function(player, name, isForTest, instance)
	local ok, reason, retry = pcall(buildProject, player, name, isForTest, instance)
	if not ok then
		print('Could not prepare the project: ' .. tostring(reason))
		reason = 'Couldn\'t prepare the project. Check the server log.'
	end
	if reason then projectResult(player, 'error', reason:sub(1, 4000), nil, retry) end
end)

local function finishLevelBuild(result)
	if result.status ~= 200 then
		failLevelBuild(result.message or 'The build failed.', result.status == 503)
		return
	end
	local build = levelBuild
	if build.instance then
		levelBuild = nil
	else
		setTestBuild()
		LevelLight:Built(build, result.path)
		build.where = build.where .. '\nChoose Test Build to try it in this level.'
	end
	local player = PlayerManager:GetPlayerByName(build.player)

	local report = result.report and AssetCompiler:JsonFields(result.report, {'warnings'}) or {}
	for _, warning in ipairs(report.warnings and json.decode(report.warnings) or {}) do
		print('Warning of the build: ' .. warning)
	end
	if player then
		projectResult(player, 'success', build.where .. '\n' ..
			'To install it: 1. Copy the folder into Admin/Mods of your server. 2. Add ' .. result.path:lastSegment() .. ' as a line to Admin/ModList.txt. ' ..
			'3. Restart the server.\n' ..
			'To play alone, add the line vu.DisablePreRound true to Admin/Startup.txt. Otherwise the game waits for more players.\n' ..
			'The next build replaces this folder.', result.path)
	end
end

local function finishInspection(finished, result)
	local status, report = result.status, result.report or message(result.message or 'The inspection failed.')
	if finished.callback then
		finished.callback(status, report)
		return
	end
	-- A shader edit applies even when its sender has left, since the owner sent it.
	if finished.kind == 'shader-edit' and status >= 200 and status < 300 then
		if finished.session ~= AuthoringProject:Session() then
			status, report = 409, message('The project changed. Edit the shader again.')
		elseif BuildTest:IsActive() then
			status, report = 409, message('A Test Build started. Edit the shader again after Return to Editing.')
		else
			local accepted, result = ShaderEditServer:Accept(report, finished.apply, finished.original)
			if accepted then
				report = result
			else
				status, report = 502, message(result)
			end
		end
	end
	local viewer = finished.viewer
	if viewers[viewer.name] == viewer then
		sendInspection(viewer.player, finished.id, status, report)
	end
end

local function pollCompiler()
	AuthoringProject:Update()
	local result = levelBuild and levelBuild.job and AssetCompiler:PollJob(levelBuild.job)
	if result then finishLevelBuild(result) end
	-- A callback can start an inspection, so the finished ones leave the list first.
	local finished = {}
	for job, state in pairs(inspections) do
		result = AssetCompiler:PollJob(job)
		if result then finished[job] = {state = state, result = result} end
	end
	for job in pairs(finished) do inspections[job] = nil end
	for _, entry in pairs(finished) do finishInspection(entry.state, entry.result) end
end

local changes = {['POST /asset'] = 'asset', ['POST /edit'] = 'edit', ['POST /build'] = 'build'}

-- When a weapon acts after an input, in seconds from the start of its motion (WeaponFiring in the engine).
local function weaponTimings(row)
	local data = row.dataType == 'SoldierWeaponData' and EbxEdits.Find({partition = row.dataPartition or row.partition, instance = row.data})
	local firing = data and SoldierWeaponData(data).weaponFiring
	local primary = firing and WeaponFiringData(firing).primaryFire
	if not primary then return {} end
	primary = FiringFunctionData(primary)
	local logic = primary.fireLogic
	local mode, reload = logic.fireLogicType, logic.reloadType

	local timings = {{action = 'equip', name = 'Ready', seconds = WeaponFiringData(firing).deployTime}}
	if mode == FireLogicType.fltHoldAndRelease then
		-- The game starts the release motion at the release, and the round leaves after the spawn delay.
		timings[2] = {action = 'throwStart', name = 'Earliest release', seconds = logic.preFireDelay + logic.holdAndRelease.delay}
		timings[3] = {action = 'throwRelease', name = 'Shot', seconds = primary.shot.spawnDelay}
	else
		-- For other players the round leaves when "Fire" starts.
		local spawn = mode ~= FireLogicType.fltAutomaticFire and primary.shot.spawnDelay or 0
		timings[2] = {action = 'fire', view = 'firstPerson', name = 'Shot', seconds = logic.preFireDelay + spawn}
		timings[3] = {action = 'fire', view = 'thirdPerson', name = 'Shot', seconds = 0}
	end
	local function addReload(action, seconds)
		timings[#timings + 1] = {action = action, name = 'Ammunition', seconds = seconds * logic.reloadThreshold}
		timings[#timings + 1] = {action = action, name = 'Reload ends', seconds = seconds}
	end
	addReload('reload', logic.reloadTime)
	if reload ~= ReloadType.rtMagazine and logic.reloadTimeBulletsLeft >= 0 then
		addReload('reloadRoundsLeft', logic.reloadTimeBulletsLeft)
	end
	return timings
end

-- The attachments that the author made for a weapon, for the Blender add-on.
local function ownAttachments(unlock)
	local attachments = {}
	for _, note in ipairs(unlock and GameplayEdits:NoteValue(unlock, 'attachments') or {}) do
		if note.custom then
			attachments[#attachments + 1] = {unlock = note.unlock.instance, name = note.name}
		end
	end
	return attachments
end

-- The weapons of the level for the Blender add-on. reference names the game's own weapon that a project weapon is made
-- from, directly or as a copy of another one, because Rime reads the models and motions from the game files. The timings
-- are those of the edited weapon.
local function listWeapons()
	local rows = WithLuaCollectorPaused(function() return GameplayCatalog:List('weapon').rows end)
	local weapons = {}
	for _, row in ipairs(rows) do
		-- The variants of a weapon have its model and motions.
		if not row.variant then
			weapons[#weapons + 1] = {
				instance = row.instance,
				name = row.name,
				path = row.path,
				reference = GameplayCatalog:Path(EbxEdits.Find(GameplayEdits:OriginalOf({partition = row.partition, instance = row.instance:lower()}))),
				timings = weaponTimings(row),
				attachments = ownAttachments(row.sharedUnlock)
			}
		end
	end
	return json.encode({version = WeaponReceive.VERSION, weapons = weapons})
end

-- The effects of the level for the Blender add-on, by the names that Rime finds them with.
local function listEffects()
	local effects = {}
	for _, blueprint in pairs(InstanceParser.m_Blueprints) do
		if blueprint.typeName == 'EffectBlueprint' then effects[#effects + 1] = blueprint.name end
	end
	table.sort(effects)
	return json.encode({version = WeaponReceive.VERSION, effects = effects})
end

-- A Blender request that a client forwards from its listener: { id, method, path, body }. An import, edit or build
-- needs the asset ownership that in-game edits need, and a sender without an owner takes ownership. Reads and
-- inspections, which change nothing, need none. A successful import opens the preview for its sender alone.
local function handleBlender(player, request)
	local name = player.name
	local function answer(status, body)
		local current = PlayerManager:GetPlayerByName(name)
		if current then answerBlender(current, request.id, status, body) end
	end
	if type(request.method) ~= 'string' or type(request.path) ~= 'string' or type(request.body) ~= 'string' then
		answer(400, message('Blender sent an incomplete request. Send again.'))
		return
	end
	local route = request.method .. ' ' .. request.path
	local change = changes[route]
	if not ServerTransactionManager:IsPlayerReady(player) then
		answer(409, message('Wait for the level to finish loading, then send again.'))
		return
	elseif change and owner and owner ~= name then
		answer(409, message(owner .. ' is using the asset preview. Send again after they close it.'))
		return
	end
	startCompiler()
	if not started then
		answer(503, message('Rime isn\'t available on the server. Check the server log.'))
		return
	end

	local metadata, missing
	if route == 'GET /metadata' then metadata, missing = AuthoringProject:Metadata() end
	if route == 'GET /revision' then
		answer(200, string.format('%d', AuthoringProject:Revision()))
	elseif route == 'GET /session' then
		answer(200, json.encode({session = AuthoringProject:Session(), revision = AuthoringProject:Revision()}))
	elseif metadata then
		answer(200, metadata)
	elseif missing then
		answer(500, message(missing))
	elseif route == 'GET /weapons' then
		answer(200, listWeapons())
	elseif route == 'GET /effects' then
		answer(200, listEffects())
	elseif route == 'GET /vehicles' then
		answer(200, VehicleReceive:List(player))
	elseif route == 'POST /seats' then
		SeatPoses:Describe(request.body, answer)
	elseif route == 'POST /file' then
		local file, reason = AuthorFiles:Upload(request)
		answer(file and 200 or 400, file and json.encode(file) or message(reason))
	elseif route == 'POST /inspect' then
		local ok, reason = startInspection(request.body, {callback = answer})
		if not ok then answer(503, message(reason)) end
	elseif route == 'POST /weapon' or route == 'POST /vehicle' or route == 'POST /seat' then
		local receiver = route == 'POST /weapon' and WeaponReceive or route == 'POST /seat' and SeatPoses or VehicleReceive
		-- The collector does work for every new byte, which doubles the time for a file of many megabytes.
		WithLuaCollectorPaused(function()
			receiver:Receive(player, request.body, answer)
		end)
	elseif change then
		local claimed = not owner
		if claimed then owner = name end
		AuthoringProject:Request(change, request.body, function(status, body)
			local success = status >= 200 and status < 300
			if claimed and not success and owner == name and not viewers[name] then owner = nil end
			local current = PlayerManager:GetPlayerByName(name)
			if not current then return end
			answerBlender(current, request.id, status, body)
			if change == 'asset' and success then notify(current, 'show', '') end
		end)
	else
		answer(404, message('Send an asset from Blender.'))
	end
end

-- The client forwards the next request only after an answer to this one.
NetEvents:Subscribe('MapEditor:BlenderRequest', function(player, request)
	local ok, failure = pcall(handleBlender, player, request)
	if not ok then
		print('Blender request failed: ' .. tostring(failure))
		answerBlender(player, request.id, 500, message('The request failed. Check the server log.'))
	end
end)

-- id: the WebUI's request id, for an inspection.
NetEvents:Subscribe('MapEditor:AssetRequest', function(player, action, data, id)
	local name = player.name
	if action == 'open' then
		startCompiler()
		owner = owner or name
		viewers[name] = {name = name, player = player, base = 0}
		notify(player, 'owner', owner == name and 'yes' or 'no')
		if not started then
			notify(player, 'status', 'Rime isn\'t available on the server. Check the server log.')
		elseif not snapshot then
			notify(player, 'status', 'Send an asset from Blender')
		end
	elseif action == 'close' then
		leave(player)
	elseif action == 'inspect' then
		-- Any viewer may inspect. It changes neither the project nor the preview. A shader edit or revert changes
		-- the level for every player, so only the owner may send one.
		local ok, request = pcall(json.decode, data)
		-- json.decode gives every number as a float, which would reach the WebUI as "1.0".
		id = type(id) == 'number' and math.tointeger(id)
		if not ok or type(request) ~= 'table' or not id then return end
		local viewer = viewers[name]
		local changesLevel = request.kind == 'shader-edit' or request.kind == 'shader-revert'
		if not viewer then
			answerInspection(player, id, 503, 'Open the asset view first.')
		elseif request.kind == 'saved-maps' then
			sendInspection(player, id, 200, json.encode(savedMaps()))
		elseif request.kind == 'saved-map' then
			sendInspection(player, id, 200, json.encode({ partitions = savedMapPartitions(request.project) }))
		elseif changesLevel and owner ~= name then
			answerInspection(player, id, 403, 'Only the player who opened the asset view can edit shaders.')
		elseif changesLevel and BuildTest:IsActive() then
			answerInspection(player, id, 409, BuildTest.RUNNING_ERROR)
		elseif request.kind == 'shader-revert' then
			if ShaderEditServer:Revert(request.target) then
				BuildTest:Changed()
				sendInspection(player, id, 200, json.encode({message = 'Original surface restored.', target = request.target}))
			else
				answerInspection(player, id, 404, 'This shader has no live edit.')
			end
		elseif not started then
			answerInspection(player, id, 503, 'Asset compiler unavailable.')
		else
			-- Rime only generates. apply, which the asset compiler does not pass on, makes the game run the result.
			-- original, which it does not pass on either, names the surface that a named surface is made from.
			local inspecting, reason = startInspection(data, {
				viewer = viewer, id = id, kind = request.kind, apply = request.apply == true, original = request.original,
				session = AuthoringProject:Session()
			})
			if not inspecting then answerInspection(player, id, 503, reason) end
		end
	elseif owner == name then
		if action == 'preview' then
			preview = data
			for key, viewer in pairs(viewers) do
				if key ~= name then notify(viewer.player, 'preview', data) end
			end
		elseif action == 'edit' or action == 'build' then
			if not started then
				reportSave(player, 503, message('Asset compiler unavailable.'))
				return
			end
			-- The save runs and commits even when its sender leaves. Only the reply needs the viewer.
			local viewer = viewers[name]
			AuthoringProject:Request(action, data, function(status, result)
				if not viewer or viewers[name] ~= viewer then return end
				reportSave(viewer.player, status, result)
				-- A conflict means the viewer holds a stale base, so it receives the base and shader update again.
				if status == 409 then viewer.base = 0 end
			end)
		end
	end
end)

Events:Subscribe('Engine:Update', function()
	if not started then return end
	pollCompiler()
	for _, viewer in pairs(viewers) do
		if snapshot and viewer.base ~= baseDelivery then
			viewer.base = baseDelivery
			viewer.overlay = nil
			NetEvents:SendToLocal('MapEditor:AssetSnapshot', viewer.player, snapshot.data, snapshot.toc, snapshot.sb)
			if preview and viewer.player.name ~= owner then notify(viewer.player, 'preview', preview) end
		elseif shaders and viewer.overlay ~= overlayDelivery then
			viewer.overlay = overlayDelivery
			NetEvents:SendToLocal('MapEditor:AssetSnapshot', viewer.player, shaders)
		end
	end
end)

Events:Subscribe('Player:Left', leave)

-- The compiler builds for the loaded level. Another local server may still own the Blender port while shutting down.
Events:Subscribe('Level:Loaded', function()
	local running = started
	startCompiler()
	if not started then return end
	local dependencies, bundles = ProjectDependencies:CompilerBundles()
	local superbundles = {table.unpack(dependencies)}
	for _, name in ipairs(MapProject:LoadedSuperbundles()) do table.insert(superbundles, name) end
	AssetCompiler:CaptureTarget(superbundles, bundles)
	settleInspections('The level changed. Inspect again.')
	if running then AuthoringProject:Refresh() end
end)

Events:Subscribe('Level:Destroy', function()
	if started then AssetCompiler:ClearTarget() end
	AuthoringProject:LevelChanged()
	settleInspections('The level changed. Inspect again.')
	viewers = {}
	owner = nil
	preview = nil
	levelBuild = nil
	snapshot = nil
	shaders = nil
	baseDelivery = 0
	overlayDelivery = 0
end)

-- A Rime inspection for another server module, such as TerrainServer. callback(status, report) runs on the game
-- thread, also with 503 when the level changes first. Returns false and the reason when it cannot start.
local function inspectForServer(data, callback)
	startCompiler()
	if not started then
		return false, 'Rime isn\'t available on the server. Check the server log.'
	end
	return startInspection(data, {callback = callback})
end

return {Inspect = inspectForServer}
