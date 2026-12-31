-- The Blender asset of the current VeniceEditor project. Blender requests and the editor's edits come here, and this
-- module decides what each needs: an inspection, a layout save, a shader update, a base build or a package. VU's
-- AssetCompiler runs the Rime operation against the loaded level and stores the files under opaque handles.
-- The record and editors live in DataBaseManager per project header id (0 before the first save). Raw JSON members
-- stay text, so arrays, objects and unknown fields reach the WebUI unchanged. A commit records new handles in one
-- transaction and discards the handles it replaced afterwards. docs/workspace/projects.md describes the record.
local AuthoringProject = {}

local ModelData = require 'ModelData'

local workspace = 0
local savedRevision
local session = tostring(GenerateGuid())
local queue = {}
local current
local publish, clear
-- The project id a first save gave the unsaved workspace, until ProjectManager reports the change.
local associated
-- The old files can be read only once the compiler runs.
local compiler = false

local changedMessage = 'The project changed. Send it again.'
local missingSource = 'The saved Blender source is missing. Send the asset from Blender again.'
local staleMessage = 'The preview changed. Reload before editing.'
local noLevelMessage = 'The server has no level loaded. Try again when the level has loaded.'

local function integer(raw)
	return raw and math.tointeger(tonumber(raw))
end

local function text(raw)
	if type(raw) ~= 'string' or raw:sub(1, 1) ~= '"' then return nil end
	local ok, value = pcall(json.decode, raw)
	return ok and type(value) == 'string' and value or nil
end

local function isObject(raw)
	return type(raw) == 'string' and raw:sub(1, 1) == '{'
end

-- rimeError: Rime's error object as JSON text.
local function replyBody(message, revision, layout, rimeError)
	local body = '{"message":' .. json.encode(message) .. ',"revision":' ..
		(revision and string.format('%d', revision) or 'null') .. ',"layoutOnly":' .. tostring(layout == true)
	if rimeError then body = body .. ',"error":' .. rimeError end
	return body .. '}'
end

-- Ends the running task with a reply.
local function fail(status, message, revision, rimeError)
	error({status = status, body = replyBody(message, revision, false, rimeError)}, 0)
end

local function outputError(message)
	fail(500, 'Rime couldn\'t build this. ' .. message)
end

-- The old Admin/Authoring project as its last finished publication left it. An interrupted publication that wrote
-- pending/manifest.json is finished in its files: replaced names read from pending/, removed names are gone.
local function legacyPaths()
	local pending, replaced, removed = {}, {}, {}
	local manifest = AssetCompiler:ReadFile('pending/manifest.json')
	local ok, value = pcall(json.decode, manifest or '')
	if ok and type(value) == 'table' then
		for _, entry in ipairs(AssetCompiler:ListFiles('pending') or {}) do pending[entry.name] = true end
		for _, name in ipairs(value.replace or {}) do replaced[name] = true end
		for _, name in ipairs(value.remove or {}) do removed[name] = true end
	end

	local paths = {}
	for _, entry in ipairs(AssetCompiler:ListFiles('') or {}) do
		if not entry.folder and not removed[entry.name] then paths[entry.name] = entry.name end
	end
	for name in pairs(replaced) do
		if pending[name] then paths[name] = 'pending/' .. name end
	end
	return paths
end

local function importLegacy()
	local paths = legacyPaths()
	local record = {revision = 0, imported = true}
	local metadata = paths['metadata.json'] and AssetCompiler:ReadFile(paths['metadata.json'])
	local document = metadata and paths['current.json'] and AssetCompiler:StoreFile(paths['current.json'])
	if document then
		local fields = AssetCompiler:JsonFields(metadata, {'id'}) or {}
		local library = paths['materials.json'] and AssetCompiler:ReadFile(paths['materials.json'])
		record.revision = integer(paths.revision and AssetCompiler:ReadFile(paths.revision)) or 0
		record.asset = text(fields.id) or ''
		record.document = document
		record.summary = AssetCompiler:StoreFile(paths['metadata.json'])
		record.library = library ~= '' and library or nil
	end

	local editors = {}
	for name, path in pairs(paths) do
		local digest = name:match('^(' .. string.rep('%x', 64) .. ')%.json$')
		if digest then editors[digest] = AssetCompiler:ReadFile(path) end
	end

	local ok = DataBaseManager:Transaction(function()
		for digest, editor in pairs(editors) do
			if not DataBaseManager:SetAuthoringEditor(0, 'sha256:' .. digest, editor) then return false end
		end
		return DataBaseManager:SetAuthoring(0, json.encode(record))
	end)
	if not ok then
		if document then AssetCompiler:Discard(document) end
		if record.summary then AssetCompiler:Discard(record.summary) end
		print('Could not import the old authoring project.')
		return {revision = 0}
	end
	print('Imported the old authoring project: ' .. tostring(record.asset or 'no asset') .. ' revision ' .. record.revision)
	return record
end

local function readRecord()
	local saved = DataBaseManager:GetAuthoring(workspace)
	if not saved then
		return workspace == 0 and compiler and importLegacy() or {revision = 0}
	end
	local record = json.decode(saved)
	record.revision = math.tointeger(record.revision) or 0
	for _, snapshot in ipairs({record.base, record.overlay}) do
		snapshot.revision = math.tointeger(snapshot.revision)
		snapshot.baseRevision = math.tointeger(snapshot.baseRevision)
	end
	return record
end

local function savedEditor(asset)
	return DataBaseManager:GetAuthoringEditor(workspace, asset)
		or DataBaseManager:GetAuthoringEditor(workspace, 'sha256:' .. AssetCompiler:Sha256(asset))
end

local function hasFile(handle)
	return handle and AssetCompiler:HasFile(handle)
end

local function metadataOf(record, editor, revision)
	local summary = record.summary and AssetCompiler:Read(record.summary)
	if not summary then return nil end
	return AssetCompiler:JsonWith(summary, {
		revision = string.format('%d', revision), editor = editor, library = record.library or 'null',
		effective = record.effective or 'null', session = json.encode(session)
	})
end

local function baseText(record, editor)
	local base = record.base
	local metadata = metadataOf(record, editor, base.revision)
	return '{"metadata":' .. json.encode(metadata) .. ',"runtime":' .. base.runtime .. ',"physics":' ..
		(base.physics or 'null') .. '}'
end

local function overlayText(record, editor)
	local overlay = record.overlay
	local metadata = '{"revision":' .. string.format('%d', record.revision) .. ',"editor":' .. editor ..
		',"library":' .. (record.library or 'null') .. ',"effective":' .. (record.effective or 'null') .. '}'
	return '{"metadata":' .. json.encode(metadata) .. ',"baseRevision":' ..
		string.format('%d', overlay.baseRevision) .. ',"shaders":' ..
		json.encode(AssetCompiler:ReadBase64(overlay.shaders) or '') .. '}'
end

-- The base belongs to the loaded level, and a shader update exists exactly when the revision is newer than the base.
local function snapshotsMatch(record, target)
	local base = record.base
	if not base or not base.runtime or base.target ~= target or base.revision > record.revision then return false end
	if not hasFile(record.summary) or not hasFile(base.toc) or not hasFile(base.sb) then return false end
	if base.revision == record.revision then return record.overlay == nil end
	local overlay = record.overlay
	return overlay ~= nil and overlay.revision == record.revision and overlay.baseRevision == base.revision
		and hasFile(overlay.shaders)
end

local function publishBase(record)
	local base = record.base
	local editor = savedEditor(record.asset) or '{}'
	publish({data = baseText(record, editor), toc = AssetCompiler:Read(base.toc), sb = AssetCompiler:Read(base.sb)},
		record.overlay and overlayText(record, editor), false)
end

-- Runs a Rime operation for the running task and waits for it. A failure ends the task with Rime's reply.
local function run(operation, request, source)
	local id, reason = AssetCompiler:Submit(operation, current.generation, request, source)
	if not id then fail(503, reason) end
	current.job = id
	local result = coroutine.yield()
	current.job = nil
	for _, handle in pairs(result.outputs or {}) do table.insert(current.held, handle) end
	if result.status ~= 200 then
		fail(result.status, result.message or 'Rime couldn\'t build this. Check the server log.', nil, result.error)
	end
	return result
end

local function release(handle)
	for i, held in ipairs(current.held) do
		if held == handle then
			table.remove(current.held, i)
			return
		end
	end
end

-- The store files of a record that a newer one replaces. Package builds stay.
local function handlesOf(record)
	local handles = {}
	for _, handle in pairs({record.document, record.summary, record.base and record.base.toc, record.base and record.base.sb,
		record.overlay and record.overlay.shaders}) do
		handles[handle] = true
	end
	return handles
end

-- Records the changed record and editor for the running task, which must still be of this session and level and see
-- the revision it started from.
local function commit(record, asset, editor)
	if current.session ~= session then fail(409, changedMessage) end
	local _, generation = AssetCompiler:Target()
	if current.generation and generation ~= current.generation then
		fail(409, 'The level changed during the build. Send it again.')
	end
	local before = readRecord()
	if before.revision ~= current.expected or (current.asset and before.asset ~= current.asset) then
		fail(409, staleMessage, before.revision)
	end

	local ok = DataBaseManager:Transaction(function()
		if editor and not DataBaseManager:SetAuthoringEditor(workspace, asset, editor) then return false end
		return DataBaseManager:SetAuthoring(workspace, json.encode(record))
	end)
	if not ok then fail(500, 'Couldn\'t save the asset. Check the server log.') end

	savedRevision = record.revision
	local kept = handlesOf(record)
	kept[record.build or ''] = true
	for handle in pairs(kept) do release(handle) end
	for handle in pairs(handlesOf(before)) do
		if not kept[handle] then AssetCompiler:Discard(handle) end
	end
end

local function store(data)
	local handle = AssetCompiler:Put(data)
	if not handle then fail(500, 'Couldn\'t store the asset data.') end
	table.insert(current.held, handle)
	return handle
end

local function requestJson(editor, record, extra)
	return '{"editor":' .. editor .. ',"library":' .. (record.library or 'null') .. (extra or '') .. '}'
end

-- The members for a build of the object itself.
local function objectJson()
	return ',' .. json.encode(ModelData.Object()):sub(2, -2)
end

-- The built base, and the warnings of Rime.
local function buildBase(record, editor, revision)
	local result = run('build_asset', requestJson(editor, record, ',"preview":' .. string.format('%d', revision) .. objectJson()),
		record.document)
	local report = AssetCompiler:JsonFields(result.report or '', {'runtime', 'physics', 'mesh', 'warnings'}) or {}
	local mesh = isObject(report.mesh) and AssetCompiler:JsonFields(report.mesh, {'declarations'}) or {}
	local outputs = result.outputs or {}
	if not isObject(report.runtime) then outputError('The report has no runtime record.') end
	if type(mesh.declarations) ~= 'string' or mesh.declarations:sub(1, 1) ~= '[' then
		outputError('The report has no mesh declarations.')
	end
	if not outputs.toc or not outputs.sb then outputError('The build has no preview bundle.') end
	return {
		revision = revision, target = current.target, runtime = report.runtime, physics = report.physics,
		declarations = mesh.declarations, toc = outputs.toc, sb = outputs.sb
	}, json.decode(report.warnings)
end

-- inspect_asset of the record's document: Rime's summary, the editor and the effective editor. previous is set on an
-- import: the materials of the document that this one replaces, as JSON text. Rime then merges the document's Blender
-- edits into the editor and keeps the edits of slots that changed in Blender. Its materials, when it returns them,
-- belong in the document.
local function inspect(record, editor, previous)
	local extra = previous and ',"import":true,"previous":' .. previous
	local result = run('inspect_asset', requestJson(editor, record, extra), record.document)
	local report = AssetCompiler:JsonFields(result.report or '', {'summary', 'editor', 'effective', 'materials'}) or {}
	if not isObject(report.summary) or not isObject(report.editor) then
		outputError('The asset inspection has no summary or editor.')
	end
	return report
end

-- POST /asset: a Blender document replaces the asset. It keeps the editor saved for its id.
local function import(body)
	if not current.target then fail(503, noLevelMessage) end
	local fields = AssetCompiler:JsonFields(body, {'id'})
	if not fields then fail(400, 'Send the asset as a JSON object.') end
	local asset = text(fields.id) or ''
	local record = readRecord()
	current.expected = record.revision

	local replaced = record.asset == asset and hasFile(record.document) and AssetCompiler:Read(record.document)
	local previous = replaced and (AssetCompiler:JsonFields(replaced, {'materials'}) or {}).materials or '[]'

	record.document = store(body)
	local report = inspect(record, savedEditor(asset) or '{}', previous)
	if report.materials and report.materials ~= 'null' then
		record.document = store(AssetCompiler:JsonWith(body, {materials = report.materials}))
	end
	record.asset = asset
	record.summary = store(report.summary)
	record.effective = isObject(report.effective) and report.effective or nil
	record.revision = record.revision + 1
	local base, warnings = buildBase(record, report.editor, record.revision)
	record.base = base
	record.overlay = nil
	commit(record, asset, report.editor)
	publishBase(record)
	return 200, replyBody(table.concat({'Saved preview', table.unpack(warnings)}, '\n'), record.revision, false)
end

-- The id and revision an edit or package was made against, which must be the saved ones.
local function checkBase(fields, record)
	if not fields then fail(400, 'Send the asset as a JSON object.') end
	if text(fields.session) ~= session then fail(409, changedMessage) end
	local asset = text(fields.id)
	if not asset or asset ~= record.asset or integer(fields.revision) ~= record.revision then
		fail(409, staleMessage, record.revision)
	end
	if not hasFile(record.document) then fail(500, missingSource) end
	current.asset = asset
	current.expected = record.revision
end

-- POST /edit and the editor's edit: { id, session, revision, change, editor, effective?, library? }. effective is the
-- editor's draft with the library applied. A layout change needs no build and
-- leaves the revision. A material change of a current base is a shader update, anything else a base build.
local function edit(body)
	local fields = AssetCompiler:JsonFields(body, {'id', 'revision', 'session', 'change', 'editor', 'effective', 'library'})
	local record = readRecord()
	checkBase(fields, record)
	local editor = fields.editor
	if not isObject(editor) then fail(400, 'The edit has no editor state.') end
	if isObject(fields.library) then record.library = fields.library end
	record.effective = isObject(fields.effective) and fields.effective or editor

	local change = text(fields.change)
	local matches = current.target and snapshotsMatch(record, current.target)
	if change ~= 'layout' and change ~= 'materials' and change ~= 'model' then
		fail(400, 'Name the change: layout, materials or model.')
	end
	if change ~= 'layout' then record.revision = record.revision + 1 end
	if not (change == 'layout' and matches) and not current.target then fail(503, noLevelMessage) end

	local layout = change == 'layout' and matches
	if change == 'materials' and matches then
		local base = record.base
		local result = run('build_shaders', requestJson(editor, record,
			',"preview":' .. string.format('%d', base.revision) .. ',"declarations":' .. base.declarations), record.document)
		if not (result.outputs or {}).shaders then outputError('The shader build has no database.') end
		record.overlay = {
			revision = record.revision, baseRevision = base.revision, shaders = result.outputs.shaders
		}
	elseif not layout then
		if not hasFile(record.summary) then
			record.summary = store(inspect(record, editor).summary)
		end
		record.base = buildBase(record, editor, record.revision)
		record.overlay = nil
	end
	commit(record, record.asset, editor)

	if record.overlay then
		publish(nil, overlayText(record, editor), layout)
	elseif layout then
		publish({data = baseText(record, editor)}, nil, true)
	else
		publishBase(record)
	end
	return 200, replyBody(change == 'layout' and 'Saved layout' or 'Saved preview', record.revision, layout)
end

-- POST /build and the editor's build: { id, session, revision }. Packages the saved asset as a playable mod.
local function package(body)
	local record = readRecord()
	checkBase(AssetCompiler:JsonFields(body, {'id', 'revision', 'session'}), record)
	if not current.target then fail(503, noLevelMessage) end
	local editor = savedEditor(record.asset) or '{}'
	local placement = (AssetCompiler:JsonFields(editor, {'placement'}) or {}).placement
	local extra = placement and placement ~= 'null' and ',"placement":' .. placement or ''
	local result = run('package_asset', requestJson(editor, record, extra .. objectJson()), record.document)
	if not (result.outputs or {}).build then outputError('The package has no build directory.') end
	record.build = result.outputs.build
	record.buildPath = result.path
	commit(record)
	return 200, replyBody('Built revision ' .. record.revision .. ' in ' .. tostring(result.path), record.revision, false)
end

-- Rebuilds the saved asset's preview for the loaded level when its snapshots belong to another level or are older than
-- the runtime record, at the saved revision. Needs neither a viewer nor Blender.
local function refresh()
	local record = readRecord()
	current.expected = record.revision
	current.asset = record.asset
	local editor = savedEditor(record.asset) or '{}'
	local report = inspect(record, editor)
	record.summary = store(report.summary)
	record.effective = isObject(report.effective) and report.effective or nil
	record.base = buildBase(record, editor, record.revision)
	record.overlay = nil
	commit(record)
	publishBase(record)
end

local function settle(task, status, body)
	if task.reply then task.reply(status, body) end
end

local function finish(ok, status, body)
	local task = current
	for _, handle in ipairs(task.held) do AssetCompiler:Discard(handle) end
	current = nil
	if ok then
		settle(task, status, body)
	elseif type(status) == 'table' then
		if not task.reply then print('Cannot build the authoring preview for this level: ' .. status.body) end
		settle(task, status.status, status.body)
	else
		print('Authoring request failed: ' .. tostring(status))
		settle(task, 500, replyBody('The request failed. Check the server log.'))
	end
end

local function resume(...)
	local ok, status, body = coroutine.resume(current.co, ...)
	if coroutine.status(current.co) == 'dead' then finish(ok, status, body) end
end

local function start()
	local task = table.remove(queue, 1)
	if task.session ~= session then
		settle(task, 409, replyBody(changedMessage))
		return
	end
	current = task
	task.held = {}
	task.target, task.generation = AssetCompiler:Target()
	task.co = coroutine.create(task.run)
	resume(task.body)
end

local operations = {asset = import, edit = edit, build = package}

-- kind: 'asset', 'edit' or 'build'. reply(status, body) runs later on the game thread with the HTTP status and the
-- JSON reply. Requests run one at a time in the order they arrive.
function AuthoringProject:Request(kind, body, reply)
	table.insert(queue, {run = operations[kind], body = body, reply = reply, session = session})
end

-- The session to pass to Request's callers that queue a request themselves, and to compare with Session later.
function AuthoringProject:Session()
	return session
end

function AuthoringProject:Revision()
	if not savedRevision then savedRevision = readRecord().revision end
	return savedRevision
end

-- The asset's metadata as JSON text, or nil without an asset.
function AuthoringProject:Metadata()
	local record = readRecord()
	if not record.asset then return nil end
	if not hasFile(record.document) then return nil, missingSource end
	local metadata = metadataOf(record, savedEditor(record.asset) or '{}', record.revision)
	if not metadata then self:Refresh() end
	return metadata
end

-- The edits for "Every use", by the key of the Blender material, as JSON text.
function AuthoringProject:Library()
	return readRecord().library or 'null'
end

-- Another editor changed the edits for every use. The project's own asset is built again with them.
function AuthoringProject:SetLibrary(library)
	table.insert(queue, {session = session, run = function()
		local record = readRecord()
		current.expected = record.revision
		record.library = library
		if not record.asset or not hasFile(record.document) then
			commit(record)
			return
		end
		local editor = savedEditor(record.asset) or '{}'
		local report = inspect(record, editor)
		record.effective = isObject(report.effective) and report.effective or nil
		record.revision = record.revision + 1
		record.base = buildBase(record, editor, record.revision)
		record.overlay = nil
		commit(record)
		publishBase(record)
	end})
end

-- publish(base, overlay, layout): base = { data, toc, sb } or nil, overlay = shader update text or nil. With
-- layout only the metadata changed: base has no toc and sb, and current viewers keep their copy. clear(): the
-- project has no preview.
function AuthoringProject:Listen(onPublish, onClear)
	publish, clear = onPublish, onClear
end

-- AssetServer: the compiler started, on a loaded level or before one.
function AuthoringProject:CompilerStarted()
	compiler = true
	self:Refresh()
end

-- On every level load and project restore: publishes the saved preview when it belongs to the loaded level, and
-- otherwise rebuilds it.
function AuthoringProject:Refresh()
	if not compiler then return end
	local target = AssetCompiler:Target()
	local record = readRecord()
	if not target or not record.asset then return end
	if not hasFile(record.document) then
		print(missingSource)
		return
	end
	if snapshotsMatch(record, target) then
		publishBase(record)
		return
	end
	if current and current.run == refresh and current.session == session then return end
	for _, task in ipairs(queue) do
		if task.run == refresh and task.session == session then return end
	end
	table.insert(queue, {run = refresh, session = session})
end

-- On Level:Destroy. Queued requests never move to the next level. A running job is reported stale by VU.
function AuthoringProject:LevelChanged()
	for _, task in ipairs(queue) do settle(task, 503, replyBody('The level changed. Send it again.')) end
	queue = {}
end

function AuthoringProject:Update()
	if current and current.job then
		local result = AssetCompiler:PollJob(current.job)
		if result then resume(result) end
	elseif not current and queue[1] then
		start()
	end
end

local function changeSession(id)
	session = tostring(GenerateGuid())
	workspace = id or 0
	savedRevision = nil
	for _, task in ipairs(queue) do settle(task, 409, replyBody(changedMessage)) end
	queue = {}
	if clear then clear() end
end

-- ProjectManager: the current project changed. id is nil for an unsaved project. A first save keeps the asset, its
-- preview and the requests in progress, which now belong to the saved project.
function AuthoringProject:ProjectChanged(id)
	if id ~= nil and id == associated then
		workspace = id
	else
		changeSession(id)
	end
	associated = nil
end

-- ProjectManager: the project loaded, also when it was the current one already.
function AuthoringProject:ProjectRestored(id)
	changeSession(id)
	self:Refresh()
end

-- ProjectManager, inside the save transaction of a project's first save: the unsaved asset becomes the project's.
function AuthoringProject:Associate(id)
	if not DataBaseManager:MoveAuthoring(0, id) or not DataBaseManager:SetAuthoring(0, json.encode({revision = 0, imported = true})) then
		return false, 'Couldn\'t save the Blender asset with the project.'
	end
	associated = id
	return true
end

-- Save As owns its files independently. Replacing a preview discards the old handles.
function AuthoringProject:CopyTo(id, copies)
	local record = readRecord()
	if record.asset then
		if not compiler then return false, 'Rime isn\'t available on the server. Check the server log.' end
		if not hasFile(record.document) then return false, missingSource end
		if not snapshotsMatch(record, AssetCompiler:Target()) then
			record.base, record.overlay = nil, nil
		end
		if not hasFile(record.summary) then record.summary = nil end

		local handles = handlesOf(record)
		for handle in pairs(handles) do
			local copy = AssetCompiler:Copy(handle)
			if not copy then return false, 'Couldn\'t copy the Blender asset files.' end
			table.insert(copies, copy)
			handles[handle] = copy
		end
		record.document = handles[record.document]
		record.summary = handles[record.summary]
		if record.base then
			record.base.toc = handles[record.base.toc]
			record.base.sb = handles[record.base.sb]
		end
		if record.overlay then record.overlay.shaders = handles[record.overlay.shaders] end
		record.build, record.buildPath = nil, nil
	end
	if not DataBaseManager:CopyAuthoringEditors(workspace, id) or not DataBaseManager:SetAuthoring(id, json.encode(record)) then
		return false, 'Couldn\'t copy the Blender workspace.'
	end
	return true
end

function AuthoringProject:SaveFailed(copies)
	associated = nil
	for _, handle in ipairs(copies) do AssetCompiler:Discard(handle) end
end

return AuthoringProject
