local viewport = require 'NativeViewport'
local chunks = {}
local received = 0
local active = false
local pending, model, controls
local changed = false
local target
local fourViews

local function reply(kind, text)
	WebUI:ExecuteJS('if(window.__assetEvent)window.__assetEvent(' .. json.encode(kind) .. ',' .. json.encode(text) .. ')')
end

local function vector(v)
	return Vec3(v[1], v[2], v[3])
end

local function indexOf(items, id)
	for i, item in ipairs(items) do
		if item.id == id then return i - 1 end
	end
end

local function removeLight()
	if not model.light then return end
	model.light:Destroy()
	model.light, model.lightData = nil, nil
end

local function destroyTarget()
	if not target then return end
	ClientUtils:DestroyRenderTargetView(target.id)
	target = nil
	reply('target', 0)
end

local function orbitCamera(yaw, pitch)
	local camera = LinearTransform()
	local x, z = math.sin(yaw), math.cos(yaw)
	camera.left = Vec3(z, 0, -x)
	camera.up = Vec3(-x * math.sin(pitch), math.cos(pitch), -z * math.sin(pitch))
	camera.forward = Vec3(x * math.cos(pitch), math.sin(pitch), z * math.cos(pitch))
	return camera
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
		removeLight()
		destroyTarget()
		return
	end
	if target and (width ~= target.width or height ~= target.height) then destroyTarget() end

	local center, diameter = assetBounds()
	local distance = diameter * 1.4 / math.min(1, width / height)
	local camera
	if controls.view == 'inspect' then
		camera = orbitCamera(math.rad(controls.orbit), math.rad(controls.tilt))
	else
		camera = LinearTransform()
		distance = 0.75
	end
	camera.trans = center + camera.forward * distance

	if model.light and model.lightDistance ~= distance then removeLight() end
	if model.light then
		SpatialEntity(model.light).transform = camera
	else
		local data = PointLightEntityData()
		data.color = Vec3(1, 1, 1)
		data.visible = true
		data.radius = distance * 2
		data.intensity = 30
		model.lightData = data
		model.lightDistance = distance
		model.light = EntityManager:CreateEntity(data, camera)
		if model.light then model.light:Init(Realm.Realm_Client, true) end
	end
	local fov = math.rad(45)
	local orthoHeight = 0
	local shading = 'lit'
	if controls.view == 'inspect' then
		shading = controls.shading
		local zoomDistance = distance / controls.zoom
		if controls.ortho then
			-- Match the perspective frame at the orbit center without moving through the mesh.
			orthoHeight = 2 * zoomDistance * math.tan(fov / 2)
		else
			camera.trans = center + camera.forward * zoomDistance
		end
	end

	local id = target and target.id or ClientUtils:CreateRenderTargetView(width, height)
	if id == 0 or not ClientUtils:UpdateRenderTargetView(id, camera, fov, orthoHeight, shading) then
		if target then
			destroyTarget()
		elseif id ~= 0 then
			ClientUtils:DestroyRenderTargetView(id)
		end
		removeLight()
		reply('status', 'Could not render the inspection view')
		return
	end
	if not target then
		target = {id = id, width = width, height = height}
		reply('target', id)
	end
	target.origin = Vec2(rect[1], rect[2])
	target.size = Vec2(rect[3], rect[4])
end

local function destroyEntities()
	for _, entity in pairs(model.bus.entities) do entity:Destroy() end
	model.bus = nil
	model.visible = true
	model.selector = nil
end

local function updateControls()
	if controls.event == 'reset' or controls.event == 'replay' then
		model.replay = controls.event == 'replay'
		controls.event = nil
		destroyEntities()
		return
	end
	updateCamera()
	local asset = model.asset
	local clipIndex = indexOf(asset.clips, controls.clip)
	local clip = clipIndex and asset.clips[clipIndex + 1]
	local selector = controls.state ~= '' and -1 or clipIndex
	local event = controls.event
	if event == 'break' then model.broken = indexOf(asset.parts, controls.part) end
	local broken = false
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
		if (event == 'break' or model.replay) and model.broken then
			if EntityManager:BreakPreviewPart(entity, model.broken) then broken = true end
		end
		if controls.mesh ~= model.visible then entity:FireEvent(controls.mesh and 'Enable' or 'Disable') end
	end
	if event == 'break' and not broken then reply('status', 'This part cannot break in the current model') end
	model.replay = false
	model.visible = controls.mesh
	model.selector = selector
	controls.event = nil
	changed = false
end

local function load(asset)
	local native = asset.native
	asset.native = nil
	local name = ResourceManager:StagePreviewBundle(native.toc, native.sb)
	if not name then
		destroyTarget()
		reply('status', 'Could not stage the preview bundle')
		return
	end
	ResourceManager:MountSuperBundle(name)
	local compartment = ResourceManager:AllocateDynamicCompartment(name, ResourceCompartment.ResourceCompartment_Game, true)
	local bundle = native.bundle:sub(7)
	model = {
		asset = asset, name = name, compartment = compartment, visible = true,
		partition = Guid(native.partitionGuid), instance = Guid(native.instanceGuid), conditions = native.conditions,
		loading = ResourceManager:BeginLoadData(compartment, {bundle})
	}
end

local function spawn()
	local blueprint = ResourceManager:FindInstanceByGuid(model.partition, model.instance)
	local transform = LinearTransform()
	transform.trans = vector(controls.origin)
	model.transform = transform
	model.bus = blueprint and EntityManager:CreatePreview(blueprint, transform, model.compartment)
	if not model.bus then
		reply('status', 'Could not create the model in this level')
		model.failed = true
		return
	end
	for _, entity in pairs(model.bus.entities) do
		entity:Init(Realm.Realm_Client, true)
	end
	changed = true
	reply('status', 'Preview ready')
end

local function unload()
	if not pending then destroyTarget() end
	removeLight()
	if model.bus then
		destroyEntities()
		return
	end
	if not model.clearing then
		model.clearing = ResourceManager:BeginClear(model.compartment)
	elseif ResourceManager:PollBundleOperation(model.clearing) then
		ResourceManager:EndClear(model.clearing)
		ResourceManager:DestroyDynamicCompartment(model.compartment)
		ResourceManager:UnmountSuperBundle(model.name)
		model = nil
	end
end

local function closeFourViews()
	if not fourViews then return end
	for _, id in ipairs(fourViews) do ClientUtils:DestroyRenderTargetView(id) end
	fourViews = nil
	WebUI:ExecuteJS('if(window.__setFourViews)window.__setFourViews([])')
	changed = true
end

local function updateLevelView()
	local camera = ClientUtils:GetCameraTransform()
	return camera and ClientUtils:UpdateRenderTargetView(fourViews[1], camera, math.rad(FreeCam:GetCameraFOV() or 55))
end

Events:Subscribe('MapEditor:FourViews', function(message)
	closeFourViews()
	if message == 'close' then return end
	local size = json.decode(message)
	local camera = ClientUtils:GetCameraTransform()
	if not camera then return end

	local center, diameter
	if model and model.bus then
		center, diameter = assetBounds()
	else
		center = viewport:GetSelectionCenter() or camera.trans - camera.forward * 10
		diameter = 12
	end
	local height = diameter * 1.15 / math.min(1, size[1] / size[2])
	local function ortho(id, yaw, pitch, mode)
		local view = orbitCamera(math.rad(yaw), math.rad(pitch))
		view.trans = center + view.forward * diameter
		return ClientUtils:UpdateRenderTargetView(id, view, math.rad(45), height, mode)
	end

	destroyTarget()
	fourViews = {}
	for i = 1, 4 do
		local id = ClientUtils:CreateRenderTargetView(size[1], size[2])
		if id == 0 then return closeFourViews() end
		fourViews[i] = id
	end
	if not updateLevelView()
		or not ortho(fourViews[2], 0, 90, 'lit')
		or not ortho(fourViews[3], -90, 0, 'wireframe')
		or not ortho(fourViews[4], 90, 0, 'shadedWireframe') then
		return closeFourViews()
	end
	WebUI:ExecuteJS('if(window.__setFourViews)window.__setFourViews(' .. json.encode(fourViews) .. ')')
end)

Events:Subscribe('Engine:Update', function()
	if fourViews and (not viewport.m_Active or not updateLevelView()) then closeFourViews() end
	if model and model.loading then
		if not ResourceManager:PollBundleOperation(model.loading) then return end
		model.failed = not ResourceManager:EndLoadData(model.loading)
		model.loading = nil
		if model.failed then reply('status', 'Could not load preview resources') end
	end
	if model and (not active or pending or model.clearing or model.failed) then
		unload()
	elseif pending and controls then
		load(pending)
		pending = nil
	elseif model and controls then
		if not model.bus then spawn()
		elseif changed then updateControls() end
	end
end)

local function close()
	active = false
	pending, controls = nil, nil
	chunks = {}
	received = 0
	destroyTarget()
end

Events:Subscribe('Level:Destroy', function()
	closeFourViews()
	close()
	if model and model.loading then ResourceManager:CancelBundleOperation(model.loading) end
	model = nil
end)

Events:Subscribe('MapEditor:Asset', function(message)
	if message:sub(1,5) == 'open:' then active = true end
	if message:sub(1,6) == 'close:' then close() end
	NetEvents:SendLocal('MapEditor:AssetRequest', message)
end)

Events:Subscribe('MapEditor:AssetControls', function(message)
	controls = json.decode(message)
	changed = true
end)

NetEvents:Subscribe('MapEditor:AssetReply', function(message)
	reply(message.kind, message.data)
end)

NetEvents:Subscribe('MapEditor:AssetChunk', function(chunk)
	if not active then return end
	if chunk.first == 1 then
		chunks = {}
		received = 0
	end
	if received + 1 ~= chunk.first then return end
	chunks[#chunks + 1] = chunk.data
	received = received + #chunk.data
	if received == chunk.total then
		local snapshot = json.decode(table.concat(chunks))
		chunks = {}
		received = 0
		reply('asset', snapshot.metadata)
		if snapshot.native then
			local asset = json.decode(snapshot.metadata)
			asset.native = snapshot.native
			pending = asset
			reply('status', 'Loading model')
		else
			reply('status', snapshot.error)
		end
	end
end)

local function worldPoint(transform, x, y, z)
	return transform.trans + transform.left * x + transform.up * y + transform.forward * z
end

local function drawLine(a, b, color)
	if controls.view == 'map' then
		DebugRenderer:DrawLine(a, b, color, color)
	elseif target then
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

local function drawRound(low, high, kind, transform, color)
	local half = (high - low) * 0.5
	local mid = (low + high) * 0.5
	local center = worldPoint(transform, mid.x, mid.y, mid.z)
	if kind == 'sphere' then
		drawSphere(center, math.min(half.x, half.y, half.z), color)
		return
	end

	local axes = {transform.left, transform.up, transform.forward}
	local sizes = {half.x, half.y, half.z}
	local axis = half.x >= math.max(half.y, half.z) and 1 or (half.y >= half.z and 2 or 3)
	local u, v = axis % 3 + 1, (axis + 1) % 3 + 1
	local radius = math.min(sizes[u], sizes[v])
	local length = sizes[axis] - (kind == 'capsule' and radius or 0)
	local offset = axes[axis] * length
	local a, b = center - offset, center + offset
	if kind == 'capsule' then
		drawSphere(a, radius, color)
		if length == 0 then return end
		drawSphere(b, radius, color)
	end
	local previous = axes[u] * radius
	for i = 1, 16 do
		local angle = i * math.pi / 8
		local edge = (axes[u] * math.cos(angle) + axes[v] * math.sin(angle)) * radius
		if kind == 'cylinder' then
			drawLine(a + previous, a + edge, color)
			drawLine(b + previous, b + edge, color)
		end
		if i % 4 == 0 then drawLine(a + edge, b + edge, color) end
		previous = edge
	end
end

local function drawCollider(shape, transform, animation, color)
	local kind = shape.kind
	if shape.bone then
		-- The exported skeleton has Reference and AITrajectory before the Blender bones.
		local bone = animation and EntityManager:GetPreviewBone(animation, shape.bone + 2)
		if bone then drawRound(vector(shape.localMin), vector(shape.localMax), 'capsule', bone, color) end
	elseif kind == 'convex' and shape.edges then
		local points = {}
		local vertices = shape.vertices
		for i = 1, #vertices, 3 do
			points[#points + 1] = worldPoint(transform, vertices[i], vertices[i + 1], vertices[i + 2])
		end
		for i = 1, #shape.edges, 2 do
			local a, b = shape.edges[i], shape.edges[i + 1]
			drawLine(points[a + 1], points[b + 1], color)
		end
	elseif kind == 'sphere' or kind == 'capsule' or kind == 'cylinder' then
		drawRound(vector(shape.min), vector(shape.max), kind, transform, color)
	else
		viewport.DrawBoxEdges(vector(shape.min), vector(shape.max), transform, color, drawLine)
	end
end

local orange = Vec4(1, 0.55, 0.1, 1)
local green = Vec4(0.25, 0.9, 0.5, 1)
Events:Subscribe('UI:DrawHud', function()
	if fourViews then return end
	if not model or not model.bus or not controls or not (controls.collision or controls.supports) then return end
	local asset = model.asset
	local physics, animation
	for _, entity in pairs(model.bus.entities) do
		local name = entity.typeInfo.name
		if name == 'ClientBreakableModelEntity' then physics = entity.physicsEntityBase end
		if name == 'ClientModelAnimationEntity' then animation = entity end
	end
	for _, shape in ipairs(asset.colliders) do
		local index = indexOf(asset.parts, shape.part)
		local fixed = asset.editor.fixed and asset.editor.fixed[shape.part]
		if fixed == nil and index then fixed = asset.parts[index + 1].fixed end
		if (controls.collision or fixed) and (not physics or physics:IsPartEnabled(index)) then
			drawCollider(shape, model.transform, animation, fixed and green or orange)
		end
	end
end)
