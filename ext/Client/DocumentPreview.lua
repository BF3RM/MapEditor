-- Isolated previews of level objects and loaded blueprints for document tabs and thumbnails, and the render target,
-- camera and light of every engine preview. Each preview owns a render target view and client-only copies of the
-- source meshes in a private slot far above the level. The copies are bare StaticModelEntityData with the source mesh:
-- no physics, no network id and no game object, so neither gameplay nor world picking can reach them.

local viewport = require 'NativeViewport'
local ObjectBundle = require 'ObjectBundle'
local AssetFactory = require '__shared/Modules/AssetFactory'

-- creatingPreview is set while a preview creates entities, which the editor's entity creation hooks then skip.
local DocumentPreview = { creatingPreview = false }
DocumentPreview.__index = DocumentPreview

local SLOT_HEIGHT = 3000
local SLOT_SPACING = 2000
local REFRESH_FRAMES = 30
local MAX_BLUEPRINT_DEPTH = 8
local FOV = math.rad(45)
-- Degrees in a second.
local TURN_SPEED = 40
-- How much larger the view is than a model that is framed from the side.
local SIDE_MARGIN = 1.15
-- Intensities of the light. LIGHT shows a texture in its own colors.
local LIGHT = 30
local LEVEL_LIGHT = 56

local previews = {}
local byId = {}
local frames = 0

local function reply(id, viewId, message)
	WebUpdater:AddUpdate('DocumentPreview', {id = id, viewId = viewId, message = message})
end

-- A camera that looks at the origin from yaw and pitch in radians. The camera looks along -forward.
function DocumentPreview.orbitCamera(yaw, pitch)
	local camera = LinearTransform()
	local x, z = math.sin(yaw), math.cos(yaw)
	camera.left = Vec3(z, 0, -x)
	camera.up = Vec3(-x * math.sin(pitch), math.cos(pitch), -z * math.sin(pitch))
	camera.forward = Vec3(x * math.cos(pitch), math.sin(pitch), z * math.cos(pitch))
	return camera
end

local function hasMaterialOverrides(gameObject)
	for _, override in pairs(gameObject.overrides or {}) do
		if GameObject.MaterialSlot(override) then return true end
	end
	return false
end

-- The live static models of an object and its children, with the variation and material overrides they render with.
local function collectObject(gameObject, models, seen)
	if gameObject.isDeleted then return end
	local overrides = (gameObject.variation or 0) == 0 and hasMaterialOverrides(gameObject)
	for _, gameEntity in pairs(gameObject.gameEntities) do
		local entity = gameEntity.entity
		if entity ~= nil and not seen[gameEntity.instanceId] and entity.data and entity.data:Is('StaticModelEntityData') then
			seen[gameEntity.instanceId] = true
			models[#models + 1] = {
				data = StaticModelEntityData(entity.data),
				transform = SpatialEntity(entity).transform,
				variation = gameObject.variation or 0,
				overrides = overrides,
				instanceId = gameEntity.instanceId
			}
		end
	end
	for _, child in pairs(gameObject.children or {}) do
		collectObject(child, models, seen)
	end
end

-- The mesh of an object as StaticModelEntityData has it, or nil when the object draws none.
local function meshData(object)
	local data, name = ObjectVariations.MeshData(object)
	if data == nil or name == 'StaticModelEntityData' then return data end
	local posed = name == 'MeshProxyEntityData' or name == 'VegetationBaseEntityData'
	local poses = posed and data.basePoseTransforms or {}
	return {mesh = data.mesh, boneCount = math.max(1, #poses), basePoseTransforms = poses}
end

local function collectBlueprint(blueprint, transform, variation, models, depth)
	if depth > MAX_BLUEPRINT_DEPTH then return end
	if blueprint:Is('ObjectBlueprint') then
		local object = ObjectBlueprint(blueprint).object
		local data = object and meshData(object)
		if data then models[#models + 1] = {data = data, transform = transform, variation = variation} end
	elseif blueprint:Is('PrefabBlueprint') then
		for _, object in pairs(PrefabBlueprint(blueprint).objects) do
			if object:Is('ReferenceObjectData') then
				local reference = ReferenceObjectData(object)
				if reference.blueprint then
					local inner = reference.objectVariation and reference.objectVariation.nameHash or variation
					collectBlueprint(reference.blueprint, reference.blueprintTransform * transform, inner, models, depth + 1)
				end
			end
		end
	end
end

local function collect(source)
	if source.models then return source.models end
	local models = {}
	if source.guids then
		local seen = {}
		for _, guid in ipairs(source.guids) do
			local gameObject = GameObjectManager:GetGameObject(tostring(guid))
			if gameObject then collectObject(gameObject, models, seen) end
		end
	elseif source.loaded then
		collectBlueprint(source.loaded, LinearTransform(), 0, models, 0)
		for _, model in ipairs(models) do
			if model.variation == 0 and model.data.mesh then
				model.variation = source.variations[tostring(model.data.mesh.instanceGuid)] or 0
			end
		end
	elseif source.partition and source.instance then
		local blueprint = AssetFactory:Resolve(source.instance, 0, true)
			or ResourceManager:FindInstanceByGuid(Guid(source.partition), Guid(source.instance))
		if blueprint then collectBlueprint(blueprint, LinearTransform(), source.variation or 0, models, 0) end
	end
	return models
end

-- Changes when the live object respawns, which is how material edits and undo reach the level.
local function signature(models)
	local ids = {}
	for i, model in ipairs(models) do ids[i] = tostring(model.instanceId) end
	return table.concat(ids, ',')
end

local function createCopy(model, transform, compartment)
	local source = model.data
	local data = StaticModelEntityData()
	data.mesh = source.mesh
	data.boneCount = source.boneCount
	for _, pose in pairs(source.basePoseTransforms) do data.basePoseTransforms:add(pose) end
	data.visible = true
	-- Components live in the entity's component collection, which only has room for runtimeComponentCount of them.
	for _, component in ipairs(model.components or {}) do data.components:add(component) end
	data.runtimeComponentCount = #(model.components or {})

	local params = EntityCreationParams()
	params.transform = transform
	-- A bundle of a preview has the variations of its own meshes.
	params.variationNameHash = compartment and model.variation or ObjectVariations.ShownOfMesh(source.mesh, model.variation)
	params.networked = false
	if compartment then params.compartment = compartment end
	local entity = EntityManager:CreateEntity(data, params)
	if not entity then return end
	entity:Init(Realm.Realm_Client, true)
	if model.overrides then ClientUtils:ApplyMaterialOverrides(entity) end
	return entity, data
end

-- A loose object as a static model that looks the same, because only the server can make the object. The caller keeps the data.
function DocumentPreview.CreateLoose(object, transform, compartment)
	local banger = BangerEntityData(object)
	local model = {data = meshData(banger), components = {}, variation = 0}
	for _, component in pairs(banger.components) do model.components[#model.components + 1] = component end
	return createCopy(model, transform, compartment)
end

local function corners(box, transform, low, high)
	for i = 0, 7 do
		local x = i % 2 == 0 and box.min.x or box.max.x
		local y = i % 4 < 2 and box.min.y or box.max.y
		local z = i < 4 and box.min.z or box.max.z
		local point = transform.trans + transform.left * x + transform.up * y + transform.forward * z
		low = low and Vec3(math.min(low.x, point.x), math.min(low.y, point.y), math.min(low.z, point.z)) or point
		high = high and Vec3(math.max(high.x, point.x), math.max(high.y, point.y), math.max(high.z, point.z)) or point
	end
	return low, high
end

local function freeSlot()
	local used = {}
	for preview in pairs(previews) do
		if preview.slot then used[preview.slot] = true end
	end
	local slot = 1
	while used[slot] do slot = slot + 1 end
	return slot
end

function DocumentPreview:destroyCopies()
	for _, entity in ipairs(self.copies) do entity:Destroy() end
	self.copies = {}
	self.copyData = {}
	self.modelCopies = {}
end

function DocumentPreview:removeLight()
	if not self.light then return end
	self.light:Destroy()
	self.light = nil
end

-- Replaces the copies and keeps the render target view. source: {guids} of level objects, {partition, instance, variation}
-- of a blueprint, {loaded, compartment, variations} from an ObjectBundle, or {models}.
function DocumentPreview:SetSource(source)
	self:destroyCopies()
	self.source = source
	local models = collect(source)
	self.signature = source.guids and signature(models)
	if #models == 0 then return false, 'Nothing to preview' end

	local anchor = Vec3(0, 0, 0)
	for _, model in ipairs(models) do anchor = anchor + model.transform.trans end
	anchor = anchor * (1 / #models)
	self.slot = self.slot or freeSlot()
	local origin = Vec3(self.slot * SLOT_SPACING, SLOT_HEIGHT, 0)
	self.offset = origin - anchor

	DocumentPreview.creatingPreview = true
	local ok, err = pcall(function()
		for index, model in ipairs(models) do
			local placed = model.transform
			local transform = LinearTransform(placed.left, placed.up, placed.forward, placed.trans - anchor + origin)
			local entity, data = createCopy(model, transform, source.compartment)
			if entity then
				self.copies[#self.copies + 1] = entity
				self.modelCopies[index] = entity
				-- The entity does not own its data.
				self.copyData[#self.copyData + 1] = data
			end
		end
	end)
	DocumentPreview.creatingPreview = false
	if not ok then print('[MapEditor] Document preview copy failed: ' .. tostring(err)) end

	local low, high = self:Bounds(self.copies)
	if not low or high:Distance(low) < 0.01 then
		low, high = origin - Vec3(1, 1, 1), origin + Vec3(1, 1, 1)
	end
	self:Frame(low, high)
	if #self.copies == 0 then return false, 'Couldn\'t create the preview models' end
	return true, ''
end

-- The world box around some of the copies, and around the box from low to high when it is given.
function DocumentPreview:Bounds(entities, low, high)
	for _, entity in ipairs(entities) do
		local bounds = EntityManager:GetModelBounds(entity)
		if bounds then
			low, high = corners(bounds, LinearTransform(), low, high)
		else
			local spatial = SpatialEntity(entity)
			low, high = corners(spatial.aabb, spatial.aabbTransform, low, high)
		end
	end
	return low, high
end

-- Adds a model at a level transform, and keeps the framing. Returns its entity, or nil when it cannot be created.
function DocumentPreview:AddModel(model, transform)
	DocumentPreview.creatingPreview = true
	local ok, entity, data = pcall(createCopy, model, transform)
	DocumentPreview.creatingPreview = false
	if not ok or not entity then return nil end
	self.copies[#self.copies + 1] = entity
	self.copyData[#self.copyData + 1] = data
	return entity
end

function DocumentPreview:RemoveModel(entity)
	for index, copy in ipairs(self.copies) do
		if copy == entity then
			entity:Destroy()
			table.remove(self.copies, index)
			table.remove(self.copyData, index)
			return
		end
	end
end

-- The level position of a transform in the space of the source's models.
function DocumentPreview:place(transform)
	return LinearTransform(transform.left, transform.up, transform.forward, transform.trans + self.offset)
end

-- The camera that the target was last rendered with, in the space of the source's models.
function DocumentPreview:CameraView()
	if not self.target or not self.offset then return nil end
	local camera = self.target.camera
	local view = AssetFactory.TransformToTable(camera)
	view.trans = AssetFactory.Vec3Table(camera.trans - self.offset)
	view.fov = self.target.fov
	return view
end

-- Orbits the camera around the world box from low to high, at a distance that fits it in the view. With fromSide a long
-- model fills the view when the camera looks along x.
function DocumentPreview:Frame(low, high, fromSide)
	self.center = (low + high) * 0.5
	self.diameter = high:Distance(low)
	self.sideSize = fromSide and high - low or nil
end

-- How far the camera is from the center at zoom 1.
function DocumentPreview:framedDistance(aspect)
	if not self.sideSize then return self.diameter * 1.4 / math.min(1, aspect) end
	local size = self.sideSize
	local viewHeight = math.max(size.y, size.z / aspect) * SIDE_MARGIN
	-- The camera stays outside the model when it orbits.
	return math.max(viewHeight / 2 / math.tan(FOV / 2) + size.x / 2, self.diameter * 0.6)
end

-- Looks from camera with the vertical fov in radians, in place of the orbit, until SetCamera(nil).
function DocumentPreview:SetCamera(camera, fov)
	self.camera, self.cameraFov = camera, fov
end

-- A preview without a source, for a caller that creates its own entities. Frame it before the first Update.
function DocumentPreview.New()
	local preview = setmetatable({copies = {}, copyData = {}, modelCopies = {}}, DocumentPreview)
	previews[preview] = true
	return preview
end

function DocumentPreview.Open(source)
	local preview = DocumentPreview.New()
	local ok, message = preview:SetSource(source)
	if not ok then
		preview:Close()
		return nil, message
	end
	return preview
end

-- The exposure of a preview is fixed, so its light stays at a fixed distance from the center on the side of the camera.
-- Zooming, panning and the shape of the view leave the brightness alone. A light reads its data only when it is created.
function DocumentPreview:updateLight(camera)
	local distance = self.diameter * 2
	local transform = LinearTransform(camera.left, camera.up, camera.forward, self.center + camera.forward * distance)
	if self.light and (self.lightDistance ~= distance or self.lightInLevel ~= self.inLevel) then self:removeLight() end
	if self.light then
		SpatialEntity(self.light).transform = transform
		return
	end
	local data = PointLightEntityData()
	data.color = Vec3(1, 1, 1)
	data.visible = true
	data.radius = distance * 2
	data.intensity = self.inLevel and LEVEL_LIGHT or LIGHT
	self.lightData = data
	self.lightDistance, self.lightInLevel = distance, self.inLevel
	DocumentPreview.creatingPreview = true
	self.light = EntityManager:CreateEntity(data, transform)
	DocumentPreview.creatingPreview = false
	if self.light then self.light:Init(Realm.Realm_Client, true) end
end

function DocumentPreview:destroyTarget()
	if not self.target then return end
	ClientUtils:DestroyRenderTargetView(self.target.id)
	self.target = nil
end

-- view: {width, height, yaw, pitch, zoom, panX, panY, mode, ortho}. Angles in degrees, positive pitch looks down, zoom 1
-- frames the bounds, pan is in view heights at the orbit center. Returns the view id, or 0, and a status message. The
-- target keeps the camera, fov and ortho height it rendered with.
function DocumentPreview:Update(view)
	self.view = view
	local width, height = math.floor(view.width or 0), math.floor(view.height or 0)
	if width <= 0 or height <= 0 then
		self:destroyTarget()
		return 0, 'The preview has no size'
	end
	if self.source and #self.copies == 0 then
		self:destroyTarget()
		return 0, 'Nothing to preview'
	end
	if self.target and (self.target.width ~= width or self.target.height ~= height) then self:destroyTarget() end

	local framed = self:framedDistance(width / height)
	local camera, fov, distance
	local orthoHeight = 0
	if self.camera then
		camera, fov, distance = self.camera, self.cameraFov, self.camera.trans:Distance(self.center)
	else
		camera = DocumentPreview.orbitCamera(math.rad(view.yaw or 0), math.rad(view.pitch or 0))
		fov = FOV
		local viewHeight = 2 * framed * math.tan(fov / 2)
		distance = framed
		if view.ortho then
			orthoHeight = viewHeight / (view.zoom or 1)
		else
			distance = framed / (view.zoom or 1)
		end
		camera.trans = self.center + camera.forward * distance
		camera.trans = camera.trans + (camera.up * (view.panY or 0) - camera.left * (view.panX or 0)) * viewHeight
	end
	self:updateLight(camera)

	local id = self.target and self.target.id or ClientUtils:CreateRenderTargetView(width, height)
	if id == 0 then return 0, 'Couldn\'t create the preview view' end
	if not self.target then
		self.target = {id = id, width = width, height = height}
		viewport:SetHighlight(nil)
	end
	local settings = {
		nearPlane = 0.01,
		farPlane = distance + self.diameter * 2,
		skyEnable = false,
		fogEnable = false,
		sunFlareEnable = false,
		vignetteEnable = false,
		levelEnvironmentEnable = self.inLevel == true,
		clearColor = self.background or Vec4(0.09, 0.1, 0.12, 1)
	}
	if not ClientUtils:UpdateRenderTargetView(id, camera, fov, orthoHeight, view.mode or 'lit', settings) then
		self:destroyTarget()
		return 0, 'Couldn\'t render the preview'
	end
	self.target.camera, self.target.fov, self.target.orthoHeight = camera, fov, orthoHeight
	return id, ''
end

function DocumentPreview:closeBundle()
	if not self.bundle then return end
	self:destroyCopies()
	self.source = nil
	self.bundle:Close()
	self.bundle = nil
end

-- Shows a catalog item that the level does not have, once it is loaded.
function DocumentPreview:LoadItem(item)
	self:closeBundle()
	self:destroyCopies()
	self:destroyTarget()
	self.source = nil
	self.loading = true
	self.bundle = ObjectBundle.Open({item}, function(message)
		self.loading = false
		if message then
			reply(self.id, 0, message)
			return
		end
		self:SetSource(self.bundle:Source(item) or {})
		reply(self.id, self:Update(self.view))
	end, true)
	reply(self.id, 0, 'Getting the object from the game')
end

function DocumentPreview:Close()
	self:closeBundle()
	self:destroyCopies()
	self:removeLight()
	self:destroyTarget()
	previews[self] = nil
end

-- The level tears the copies and lights down with it. Only the render target view is ours to free.
function DocumentPreview:Forget()
	self:destroyTarget()
	self.copies, self.copyData, self.modelCopies, self.light = {}, {}, {}, nil
end

Events:Subscribe('MapEditor:DocumentPreview', function(message)
	local request = json.decode(message)
	local id = request.id
	local preview = byId[id]
	if request.close then
		if preview then preview:Close() end
		byId[id] = nil
		return
	end
	if not Gameplay.m_IsLevelLoaded then
		reply(id, 0, 'Level unloaded')
		return
	end

	if request.item then
		if not preview then
			preview = DocumentPreview.New()
			preview.id = id
			byId[id] = preview
		end
		preview.view = request
		if preview.key ~= request.item.id then
			preview.key = request.item.id
			preview:LoadItem(request.item)
		elseif not preview.loading then
			reply(id, preview:Update(request))
		end
		return
	end

	local source = request.blueprint or {guids = request.guids or {}}
	local key = source.guids and table.concat(source.guids, ',') or source.instance .. ',' .. source.variation
	if not preview then
		local status
		preview, status = DocumentPreview.Open(source)
		if not preview then
			reply(id, 0, status)
			return
		end
		preview.id, preview.key = id, key
		byId[id] = preview
	elseif preview.key ~= key then
		preview.key = key
		preview:closeBundle()
		preview:SetSource(source)
	end
	reply(id, preview:Update(request))
end)

Events:Subscribe('Engine:Update', function(delta)
	for preview in pairs(previews) do
		if preview.target and preview.view.turn then
			preview.view.yaw = (preview.view.yaw + TURN_SPEED * delta) % 360
			preview:Update(preview.view)
		end
	end

	frames = frames + 1
	if frames < REFRESH_FRAMES then return end
	frames = 0
	for preview in pairs(previews) do
		if preview.source and preview.source.guids and signature(collect(preview.source)) ~= preview.signature then
			local _, status = preview:SetSource(preview.source)
			local viewId = 0
			if preview.view then viewId, status = preview:Update(preview.view) end
			if preview.id then reply(preview.id, viewId, status) end
		end
	end
end)

Events:Subscribe('Level:Destroy', function()
	for preview in pairs(previews) do
		preview:Forget()
		if preview.id then reply(preview.id, 0, 'Level unloaded') end
	end
	previews = {}
	byId = {}
end)

return DocumentPreview
