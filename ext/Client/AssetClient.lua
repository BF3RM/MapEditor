local viewport = require 'NativeViewport'
local DocumentPreview = require 'DocumentPreview'
local AssetClient = {}
local active = false
local showPreview = false
local pending, model, controls
local pendingShaders
local changed = false
-- The DocumentPreview of the inspection view, which owns its render target, camera and light.
local preview
local fourViews

local function reply(kind, text)
	WebUpdater:AddUpdate('AssetEvent', {kind = kind, data = text})
end

local function vector(v)
	return Vec3(v[1], v[2], v[3])
end

local function indexOf(items, id)
	for i, item in ipairs(items) do
		if item.id == id then return i - 1 end
	end
end

local function destroyTarget()
	if not preview then return end
	preview:Close()
	preview = nil
	reply('target', 0)
end

local function assetBounds()
	local bounds = model.asset.bounds
	local low, high = vector(bounds[1]), vector(bounds[2])
	return model.transform.trans + (high + low) * 0.5, high:Distance(low)
end

local function updateCamera()
	if fourViews then return end
	local rect = controls.rect
	local size = ClientUtils:GetWindowSize()
	local width = size and math.floor(size.x * rect[3] + 0.5) or 0
	local height = size and math.floor(size.y * rect[4] + 0.5) or 0
	if controls.view == 'map' or width <= 0 or height <= 0 then
		destroyTarget()
		return
	end

	preview = preview or DocumentPreview.New()
	local bounds = model.asset.bounds
	preview:Frame(model.transform.trans + vector(bounds[1]), model.transform.trans + vector(bounds[2]))
	local inspect = controls.view == 'inspect'
	if inspect then
		preview:SetCamera(nil)
	else
		local camera = LinearTransform()
		camera.trans = preview.center + camera.forward * 0.75
		preview:SetCamera(camera, math.rad(45))
	end
	local shown = preview.target and preview.target.id
	local id = preview:Update({
		width = width, height = height, yaw = controls.orbit, pitch = controls.tilt, zoom = controls.zoom,
		panX = controls.panX, panY = controls.panY, mode = inspect and controls.shading or 'lit',
		ortho = inspect and controls.ortho
	})
	if id == 0 then
		destroyTarget()
		reply('status', 'Couldn\'t render the inspection view')
		return
	end
	if id ~= shown then reply('target', id) end
	preview.target.origin = Vec2(rect[1], rect[2])
	preview.target.size = Vec2(rect[3], rect[4])
end

local function previewEntity(typeName)
	for _, entity in pairs(model.bus.entities) do
		if entity.typeInfo.name == typeName then return entity end
	end
end

-- In map view the pick is the WebUI's cursor ray. In the inspection view it is a point in the view, 0 to 1 from
-- the top left. The camera looks along -forward, and left is the screen's right.
local function pickRay(pick)
	if controls.view == 'map' then
		if not pick.origin then return end
		return vector(pick.origin), vector(pick.direction)
	end
	local target = preview and preview.target
	if not target or not pick.x then return end
	local camera = target.camera
	local x, y = (pick.x * 2 - 1) * target.width / target.height, 1 - pick.y * 2
	if target.orthoHeight > 0 then
		local offset = (camera.left * x + camera.up * y) * (target.orthoHeight * 0.5)
		return camera.trans + offset, camera.forward * -1
	end
	local scale = math.tan(target.fov * 0.5)
	return camera.trans, camera.forward * -1 + (camera.left * x + camera.up * y) * scale
end

-- The nearer of the bone capsules and the ordinary world collision along the pick ray.
local function pick()
	model.pick = nil
	local origin, direction = pickRay(controls.pick or {})
	if not origin then
		reply('pick', {})
		return
	end
	local to = origin + direction:Normalize() * 2000
	local result = {}
	local world = RaycastManager:Raycast(origin, to, RayCastFlags.DontCheckWater)
	local animation = model.boneCollision and previewEntity('ClientModelAnimationEntity')
	local bone = animation and EntityManager:QueryPreviewBones(animation, model.boneCollision, origin, to)
	if world then
		result = {kind = 'world', distance = origin:Distance(world.position), position = world.position}
	end
	if bone and (not world or origin:Distance(bone.position) <= result.distance) then
		local record = model.boneCollision.boneCollisionData[bone.part + 1]
		result = {
			kind = 'bone', distance = origin:Distance(bone.position), position = bone.position,
			record = bone.part, joint = bone.bone, name = record.boneName
		}
	end
	if result.kind then
		model.pick = result.position
		result.position = {result.position.x, result.position.y, result.position.z}
	end
	reply('pick', result)
end

local function setRagdoll(active, message)
	model.ragdollActive = active
	reply('ragdoll', {active = active, message = message})
end

local function startRagdoll()
	local animation = previewEntity('ClientModelAnimationEntity')
	if not model.ragdoll or not animation then
		setRagdoll(false, 'This model has no local ragdoll')
		return
	end
	local reason = EntityManager:StartPreviewRagdoll(animation, model.ragdoll)
	setRagdoll(reason == '', reason == '' and 'Ragdoll active' or reason)
end

local function resetRagdoll()
	local animation = previewEntity('ClientModelAnimationEntity')
	if animation then EntityManager:ResetPreviewRagdoll(animation) end
	-- Apply the clip again on the next pass.
	model.selector = nil
	setRagdoll(false, 'Ragdoll reset')
end

local function destroyEntities()
	for _, entity in pairs(model.bus.entities) do entity:Destroy() end
	model.bus = nil
	model.boneCollision, model.ragdoll = nil, nil
	model.pick = nil
	if model.ragdollActive then setRagdoll(false, 'Ragdoll ended') end
	model.visible = true
	model.selector = nil
	model.breaking = nil
end

local function updateControls()
	if model.inspecting ~= (controls.view ~= 'map') then
		destroyEntities()
		return
	end
	if controls.event == 'reset' or controls.event == 'replay' then
		local replay = controls.event == 'replay'
		controls.event = nil
		destroyEntities()
		if replay then model.breaking = model.broken end
		return
	end
	updateCamera()
	local asset = model.asset
	local clipIndex = indexOf(asset.clips, controls.clip)
	local clip = clipIndex and asset.clips[clipIndex + 1]
	local selector = controls.state ~= '' and model.graph or clipIndex and model.clips[clipIndex + 1]
	local event = controls.event
	if event == 'break' then
		model.breaking = indexOf(asset.parts, controls.part)
		if not model.breaking then reply('status', 'This part can\'t break in the current model') end
	end
	if event == 'ragdoll' then startRagdoll() end
	if event == 'ragdollReset' then resetRagdoll() end
	local breakStatus = 'invalid'
	for _, entity in pairs(model.bus.entities) do
		if clip then
			if selector ~= model.selector then EntityManager:SetAnimationClip(entity, selector) end
			for _, rule in ipairs(model.conditions) do
				local value = controls.inputs[rule.input] or 0
				local enabled = rule.op == '>' and value > rule.value or rule.op == '<' and value < rule.value
				EntityManager:SetAnimationBool(entity, rule.index, enabled)
			end
			EntityManager:SetAnimationTime(entity, controls.playing and -1 or controls.frame / clip.rate)
		end
		if model.breaking then
			local status = EntityManager:BreakPreviewPart(entity, model.breaking)
			if status ~= 'invalid' then breakStatus = status end
		end
		if controls.mesh ~= model.visible then entity:FireEvent(controls.mesh and 'Enable' or 'Disable') end
	end
	if model.breaking and breakStatus ~= 'waiting' then
		if breakStatus == 'broken' then
			model.broken = model.breaking
		else
			reply('status', 'This part can\'t break in the current model')
		end
		model.breaking = nil
	end
	if event == 'pick' then pick() end
	model.visible = controls.mesh
	model.selector = selector
	controls.event = nil
	-- A new breakable body joins its physics world at the next flush. Try the break again on the next update.
	changed = model.breaking ~= nil
end

-- json.decode gives null as json.null, which is truthy.
local function object(value)
	return type(value) == 'table' and value or nil
end

-- native: the snapshot's runtime record and physics, with the bundle files toc and sb.
local function load(asset)
	local native = asset.native
	asset.native = nil
	local runtime = native.runtime
	local animation = object(runtime.animation) or {clips = {}, conditions = {}}
	local name = ResourceManager:StagePreviewBundle(native.toc, native.sb)
	if not name then
		destroyTarget()
		reply('status', 'Couldn\'t stage the preview bundle')
		return
	end
	ResourceManager:MountSuperBundle(name)
	local compartment = ResourceManager:AllocateDynamicCompartment(name, ResourceCompartment.ResourceCompartment_Game, true)
	local bundle = runtime.bundle:sub(7)
	model = {
		asset = asset, name = name, compartment = compartment, visible = true,
		partition = Guid(runtime.blueprint.partition), instance = Guid(runtime.blueprint.instance),
		-- Selector slots: -1 plays the prefab default.
		clips = animation.clips, graph = type(animation.graph) == 'number' and animation.graph or -1,
		conditions = animation.conditions,
		boneCollisionIds = object(runtime.boneCollision), ragdollIds = object(runtime.ragdoll),
		physics = native.physics,
		loading = ResourceManager:BeginLoadData(compartment, {bundle})
	}
	print('[MapEditor] Preview load started: ' .. asset.name .. ' handle ' .. tostring(model.loading))
end

local function spawn()
	print('[MapEditor] Preview spawning: ' .. model.asset.name)
	local blueprint = ResourceManager:FindInstanceByGuid(model.partition, model.instance)
	local transform = LinearTransform()
	model.inspecting = controls.view ~= 'map'
	transform.trans = model.inspecting and Vec3(0, 1500, 0) or vector(controls.origin)
	model.transform = transform
	if blueprint then
		-- Entity factory hooks run synchronously inside CreatePreview.
		DocumentPreview.creatingPreview = true
		local ok, bus = pcall(function()
			local object = blueprint:Is('ObjectBlueprint') and ObjectBlueprint(blueprint).object
			if object and object:Is('BangerEntityData') then
				local entity
				entity, model.looseData = DocumentPreview.CreateLoose(object, transform, model.compartment)
				return entity and {entities = {entity}}
			end
			return EntityManager:CreatePreview(blueprint, transform, model.compartment)
		end)
		DocumentPreview.creatingPreview = false
		if ok then model.bus = bus else print(bus) end
	end
	if not model.bus then
		reply('status', 'Couldn\'t create the model in this level')
		model.failed = true
		return
	end
	if not model.looseData then
		for _, entity in pairs(model.bus.entities) do
			entity:Init(Realm.Realm_Client, true)
		end
	end
	local ids = model.boneCollisionIds
	local wrapper = ids and ResourceManager:FindInstanceByGuid(Guid(ids.partition), Guid(ids.instance))
	model.boneCollision = wrapper and SkeletonCollisionData(DataContainerAsset(wrapper).data)
	ids = model.ragdollIds
	model.ragdoll = ids and ResourceManager:FindInstanceByGuid(Guid(ids.partition), Guid(ids.instance))
	reply('physics', {
		boneCollision = model.boneCollision ~= nil,
		ragdoll = model.ragdoll ~= nil and previewEntity('ClientModelAnimationEntity') ~= nil,
		breakable = previewEntity('ClientBreakableModelEntity') ~= nil
	})
	changed = true
	print('[MapEditor] Preview ready: ' .. model.asset.name)
	reply('status', 'Preview ready')
end

local function beginClear()
	model.clearing = ResourceManager:BeginClear(model.compartment)
end

local function finishClear()
	ResourceManager:EndClear(model.clearing)
	ResourceManager:DestroyDynamicCompartment(model.compartment)
	ResourceManager:UnmountSuperBundle(model.name)
	ResourceManager:RemovePreviewBundle(model.name)
	model = nil
end

local function unload()
	if model.bus then ClientUtils:ClearPreviewShaders() end
	if not pending then
		destroyTarget()
	elseif preview and preview.target and model.bus then
		ClientUtils:PauseRenderTargetView(preview.target.id)
	end
	if preview then preview:removeLight() end
	if model.bus then
		destroyEntities()
		return
	end
	if not model.clearing then
		beginClear()
	elseif ResourceManager:PollBundleOperation(model.clearing) then
		finishClear()
	end
end

local function closeFourViews()
	if not fourViews then return end
	for _, id in ipairs(fourViews) do ClientUtils:DestroyRenderTargetView(id) end
	fourViews = nil
	LevelView:SetViews(nil)
	WebUpdater:AddUpdate('FourViews', {})
	changed = true
end

local function updateLevelView()
	local camera = ClientUtils:GetCameraTransform()
	return camera and ClientUtils:UpdateRenderTargetView(fourViews[1], camera, math.rad(FreeCam:GetCameraFOV() or 55))
end

Events:Subscribe('MapEditor:FourViews', function(message)
	closeFourViews()
	local size = json.decode(message)
	if size == 'close' then return end
	local camera = ClientUtils:GetCameraTransform()
	if not camera then return end

	local center, diameter
	if model and model.bus then
		center, diameter = assetBounds()
	else
		center = viewport.m_GizmoCenter or viewport:GetSelectionCenter() or camera.trans - camera.forward * 10
		diameter = 12
	end
	local height = diameter * 1.15 / math.min(1, size[1] / size[2])
	local views = {}
	local function ortho(id, yaw, pitch, mode)
		local view = DocumentPreview.orbitCamera(math.rad(yaw), math.rad(pitch))
		view.trans = center + view.forward * diameter
		table.insert(views, { id = id, camera = view, height = height })
		return ClientUtils:UpdateRenderTargetView(id, view, math.rad(45), height, mode)
	end

	destroyTarget()
	fourViews = {}
	for i = 1, 4 do
		local id = ClientUtils:CreateRenderTargetView(size[1], size[2])
		if id == 0 then return closeFourViews() end
		fourViews[i] = id
	end
	views[1] = { id = fourViews[1] }
	if not updateLevelView()
		or not ortho(fourViews[2], 0, 90, 'lit')
		or not ortho(fourViews[3], -90, 0, 'wireframe')
		or not ortho(fourViews[4], 90, 0, 'shadedWireframe') then
		return closeFourViews()
	end
	LevelView:SetViews(views)
	WebUpdater:AddUpdate('FourViews', fourViews)
end)

Events:Subscribe('Engine:Update', function()
	if showPreview and viewport.m_Active then
		showPreview = false
		WebUpdater:AddUpdate('ShowAssetPreview')
	end
	if fourViews and (not viewport.m_Active or not updateLevelView()) then closeFourViews() end
	if model and model.loading then
		if not ResourceManager:PollBundleOperation(model.loading) then return end
		model.failed = not ResourceManager:EndLoadData(model.loading)
		model.loading = nil
		print('[MapEditor] Preview load ' .. (model.failed and 'failed: ' or 'finished: ') .. model.asset.name)
		if model.failed then reply('status', 'Couldn\'t load preview resources') end
	end
	if model and (not active or pending or model.clearing or model.failed or model.discarded) then
		unload()
	elseif pending and controls then
		load(pending)
		pending = nil
	elseif model and controls then
		if not model.bus then
			if not StagedBundles:IsLoading() then spawn() end
		elseif pendingShaders then
			if ClientUtils:SetPreviewShaders(pendingShaders.shaders) then
				reply('shaders', pendingShaders.metadata)
				reply('status', 'Preview ready')
			else
				reply('status', 'No preview shaders for this render path')
			end
			pendingShaders = nil
		elseif changed then
			updateControls()
		end
	end
end)

local function close()
	active = false
	showPreview = false
	pending, controls, pendingShaders = nil, nil, nil
	destroyTarget()
end

-- Blender and the WebUI development server reach the server of this session through the client's loopback listener.
-- One request at a time goes to the server and back.
local bridge = AssetBridge ~= nil and AssetBridge:Start()
local forward

local function sendRequest(request)
	forward = {id = request.id, import = request.method == 'POST' and request.path == '/asset'}
	NetEvents:SendLocal('MapEditor:BlenderRequest', request)
end

local fileKind
Events:Subscribe('MapEditor:FileKind', function(kind)
	fileKind = json.decode(kind)
end)

-- The listener never gives the id 0, so the answer to it goes to the page. The window gives two files for a heightmap,
-- and no name when the author closed it.
Events:Subscribe('WebUI:FileOpened', function(error, name, data, otherName, otherData)
	if error ~= '' or name == '' then
		WebUpdater:AddUpdate('FileOpened', {message = error})
	elseif fileKind == 'project' then
		WebUpdater:AddUpdate('FileOpened', {text = data})
	elseif forward then
		WebUpdater:AddUpdate('FileOpened', {message = 'Wait for the other file to finish.'})
	else
		if name:lower():sub(-5) == '.json' then
			name, data, otherName, otherData = otherName, otherData, name, data
		end
		sendRequest({
			id = 0, method = 'POST', path = '/file', kind = fileKind, name = name, body = data,
			metadataName = otherName, metadata = otherData
		})
	end
end)

local function nextForward()
	local id, method, path, body = AssetBridge:Poll()
	if id == 0 then return end
	sendRequest({id = id, method = method, path = path, body = body})
	if forward.import then reply('status', 'Building preview') end
end

Events:Subscribe('Engine:Update', function()
	if bridge and not forward then nextForward() end
end)

NetEvents:Subscribe('MapEditor:BlenderReply', function(answer)
	if not forward or answer.id ~= forward.id then return end
	local status = math.tointeger(answer.status) or 500
	if forward.id == 0 then
		forward = nil
		WebUpdater:AddUpdate('FileOpened', json.decode(answer.data))
		return
	end
	if forward.import and (status < 200 or status >= 300) then
		local ok, result = pcall(json.decode, answer.data)
		reply('status', ok and type(result) == 'table' and result.message or 'The Blender import failed')
	end
	AssetBridge:Reply(forward.id, status, answer.data)
	forward = nil
end)

-- A request never moves to the next level or session. Blender sends it again.
local function refuseForwards()
	if forward and forward.id == 0 then forward = nil end
	if not bridge then return end
	local message = '{"message":"The VeniceEditor level changed. Send it again."}'
	if forward then AssetBridge:Reply(forward.id, 409, message) end
	forward = nil
	while true do
		local id = AssetBridge:Poll()
		if id == 0 then break end
		AssetBridge:Reply(id, 409, message)
	end
end

Events:Subscribe('Level:Destroy', function()
	refuseForwards()
	ClientUtils:ClearPreviewShaders()
	closeFourViews()
	-- The level destroys the preview entities and the light with its own.
	if preview then preview:Forget() end
	close()
	if not model then return end
	if model.loading then ResourceManager:CancelBundleOperation(model.loading) end
	model.bus = nil
	model.boneCollision, model.ragdoll = nil, nil
end)

-- The preview compartment is a child of the level's Game compartment, and nothing else clears it. The unloaded message
-- comes after the level destroyed its entities and before it clears the Game compartment. Engine:Update keeps running
-- while the level unloads and finishes the clear, or begins it once a cancelled load has ended.
function AssetClient.OnEngineMessage(message)
	if not model or message.type ~= MessageType.ClientLevelUnloadedMessage then return end
	if not model.loading and not model.clearing then beginClear() end
end

-- data stays JSON text, which the server passes to the asset compiler unchanged.
Events:Subscribe('MapEditor:Asset', function(message)
	local request = json.decode(message)
	if request.op == 'open' then active = true end
	if request.op == 'close' then close() end
	NetEvents:SendLocal('MapEditor:AssetRequest', request.op, request.data, request.id)
end)

Events:Subscribe('MapEditor:AssetControls', function(message)
	controls = json.decode(message)
	changed = true
end)

NetEvents:Subscribe('MapEditor:AssetReply', function(message)
	if message.kind == 'show' then
		showPreview = true
		reply('show', '')
		UIManager:RequestEditor()
	elseif message.kind == 'reset' then
		-- The project changed: its preview is not this one.
		pending, pendingShaders = nil, nil
		if model then model.discarded = true end
		reply('reset', '')
	else
		reply(message.kind, message.data)
	end
end)

-- The reply to the WebUI's vext.request. report is Rime's JSON text.
NetEvents:Subscribe('MapEditor:AssetInspection', function(answer)
	WebUpdater:Reply(answer.id, {status = answer.status, report = answer.report})
end)

-- A base preview comes with its bundle files, toc and sb. A shader update comes alone.
NetEvents:Subscribe('MapEditor:AssetSnapshot', function(text, toc, sb)
	if not active then return end
	local snapshot = json.decode(text)
	if snapshot.shaders then
		local base = pending or (model and model.asset)
		if base and base.revision == snapshot.baseRevision then pendingShaders = snapshot end
		return
	end
	pendingShaders = nil
	reply('asset', snapshot.metadata)
	if snapshot.runtime then
		local asset = json.decode(snapshot.metadata)
		asset.native = {runtime = snapshot.runtime, physics = snapshot.physics, toc = toc, sb = sb}
		pending = asset
		reply('status', 'Loading model')
	else
		reply('status', snapshot.error)
	end
end)

local function drawLine(a, b, color)
	if controls.view == 'map' then
		DebugRenderer:DrawLine(a, b, color, color)
	elseif preview and preview.target then
		local target = preview.target
		DebugRenderer:DrawRenderTargetLine(target.id, a, b, color, target.origin, target.size)
	end
end

local function drawSphere(center, radius, color)
	if controls.view == 'map' then
		DebugRenderer:DrawSphere(center, radius, color, true, false)
		return
	end
	local axes = {Vec3(radius, 0, 0), Vec3(0, radius, 0), Vec3(0, 0, radius)}
	for i, axis in ipairs(axes) do
		local previous = center + axis
		for j = 1, 24 do
			local angle = j * math.pi / 12
			local point = center + axis * math.cos(angle) + axes[i % 3 + 1] * math.sin(angle)
			drawLine(previous, point, color)
			previous = point
		end
	end
end

-- A capsule has spheres at both ends of its axis from a to b, a cylinder rings.
local function drawTube(a, b, radius, capped, color)
	if capped then
		drawSphere(a, radius, color)
		drawSphere(b, radius, color)
	end
	if a:Distance(b) == 0 then return end
	local axis = (b - a):Normalize()
	local u = axis:Cross(math.abs(axis.y) < 0.9 and Vec3(0, 1, 0) or Vec3(1, 0, 0)):Normalize() * radius
	local v = axis:Cross(u)
	local previous = u
	for i = 1, 16 do
		local angle = i * math.pi / 8
		local edge = u * math.cos(angle) + v * math.sin(angle)
		if not capped then
			drawLine(a + previous, a + edge, color)
			drawLine(b + previous, b + edge, color)
		end
		if i % 4 == 0 then drawLine(a + edge, b + edge, color) end
		previous = edge
	end
end

local function point(transform, v)
	return transform.trans + transform.left * v[1] + transform.up * v[2] + transform.forward * v[3]
end

-- A collision leaf as Rime read it back, in model space. Placement is three rotation columns and the translation.
-- Convex and mesh leaves draw their lines, 0-based index pairs into points, or their part's box when they have none.
local function drawLeaf(leaf, bounds, color)
	local p = leaf.placement
	local frame = LinearTransform(Vec3(p[1], p[2], p[3]), Vec3(p[4], p[5], p[6]), Vec3(p[7], p[8], p[9]),
		Vec3(p[10], p[11], p[12])) * model.transform
	if leaf.kind == 'box' then
		local half = vector(leaf.halfExtents)
		viewport.DrawBoxEdges(half * -1, half, frame, color, drawLine)
	elseif leaf.kind == 'sphere' then
		drawSphere(frame.trans, leaf.radius, color)
	elseif leaf.kind == 'capsule' or leaf.kind == 'cylinder' then
		local radius = leaf.kind == 'capsule' and leaf.radius or leaf.cylinderRadius
		drawTube(point(frame, leaf.vertexA), point(frame, leaf.vertexB), radius, leaf.kind == 'capsule', color)
	elseif type(leaf.lines) == 'table' and #leaf.lines > 0 then
		local points = leaf.points
		local function corner(index)
			return point(frame, {points[index * 3 + 1], points[index * 3 + 2], points[index * 3 + 3]})
		end
		for i = 1, #leaf.lines, 2 do
			drawLine(corner(leaf.lines[i]), corner(leaf.lines[i + 1]), color)
		end
	elseif bounds then
		viewport.DrawBoxEdges(Vec3(bounds[1], bounds[2], bounds[3]), Vec3(bounds[4], bounds[5], bounds[6]),
			model.transform, color, drawLine)
	end
end

local orange = Vec4(1, 0.55, 0.1, 1)
local green = Vec4(0.25, 0.9, 0.5, 1)
local white = Vec4(1, 1, 1, 1)
local blue = Vec4(0.3, 0.6, 1, 1)
Events:Subscribe('UI:DrawHud', function()
	if fourViews then return end
	if not model or not model.bus or not controls then return end
	if model.pick then
		local size = 0.05
		for _, axis in ipairs({Vec3(size, 0, 0), Vec3(0, size, 0), Vec3(0, 0, size)}) do
			drawLine(model.pick - axis, model.pick + axis, white)
		end
	end
	if not (controls.collision or controls.supports) then return end
	local physics, animation
	for _, entity in pairs(model.bus.entities) do
		local name = entity.typeInfo.name
		if name == 'ClientBreakableModelEntity' then physics = entity.physicsEntityBase end
		if name == 'ClientModelAnimationEntity' then animation = entity end
	end
	local built = model.physics
	local breakable = type(built) == 'table' and type(built.breakable) == 'table' and built.breakable
	local readback = type(built) == 'table' and type(built.readback) == 'table' and built.readback
	if breakable then
		for _, child in ipairs(breakable.children) do
			local part = child.userData
			local fixed = model.asset.editor.fixed and model.asset.editor.fixed[breakable.parts[part + 1]]
			if fixed == nil then fixed = child.fixed end
			if (controls.collision or fixed) and (not physics or physics:IsPartEnabled(part)) then
				for _, leaf in ipairs(child.leaves) do drawLeaf(leaf, breakable.partBounds[part + 1], fixed and green or orange) end
			end
		end
	elseif readback and controls.collision then
		for _, leaf in ipairs(readback.leaves) do drawLeaf(leaf, readback.partBounds[leaf.userData + 1], orange) end
	end
	if animation and model.boneCollision and controls.collision then
		for _, capsule in ipairs(EntityManager:GetPreviewBoneCapsules(animation, model.boneCollision)) do
			drawTube(capsule.from, capsule.to, capsule.radius, true, orange)
		end
	end
	if animation and model.ragdoll and controls.collision then
		for _, capsule in ipairs(EntityManager:GetPreviewRagdollCapsules(animation, model.ragdoll)) do
			drawTube(capsule.from, capsule.to, capsule.radius, true, blue)
		end
	end
end)

return AssetClient
