-- Previews of loaded weapons, projectiles and vehicles for gameplay documents. Each preview builds client-only
-- static models of the asset's meshes and renders them through DocumentPreview. Only data that is already loaded
-- is shown, except a weapon's first person meshes: those load with its soldier weapon bundle, as they do for a
-- soldier that equips the weapon. A weapon request that is held or has an animation shows the weapon in the hands of
-- the level's soldier, playing the requested controller or doing what the request's inputs say.

local DocumentPreview = require 'DocumentPreview'
local ProjectLevel = require '__shared/ProjectLevel'

local SKIN_MARGIN = 0.2
-- In metres. No other part of an attachment is as long as a laser beam.
local BEAM_LENGTH = 1
-- How many updates a clip waits for the soldier's controller to run one of the layers that play it in game.
local LAYER_WAIT_UPDATES = 300
-- How many updates a socket object the server has just made may take to reach this client.
local OBJECT_WAIT_UPDATES = 300

-- In metres. The aiming soldier never holds the weapon quite still, and the previews stand so far away (DocumentPreview)
-- that positions there round to half a millimetre.
local EYE_STEP = 0.001
-- How long the eye must rest on the weapon before the page hears where it is.
local EYE_REST_SECONDS = 0.3

local POSES = {
	stand = CharacterPoseType.CharacterPoseType_Stand,
	crouch = CharacterPoseType.CharacterPoseType_Crouch,
	prone = CharacterPoseType.CharacterPoseType_Prone
}

local byId = {}

-- Soldier weapon bundles by name. Each loads into its own client-only compartment under the Game compartment, of which the
-- engine has 100, and is cleared when no preview uses it any more.
local weaponBundles = {}

local function reply(id, viewId, message, views, camera)
	WebUpdater:AddUpdate('GameplayPreview',
		{id = id, viewId = viewId, message = message, views = views or {}, camera = camera})
end

local function typed(instance)
	if instance == nil then return nil end
	return _G[instance.typeInfo.name](instance)
end

local function meshModel(mesh)
	return {
		data = {mesh = mesh, boneCount = 1, basePoseTransforms = {}},
		transform = LinearTransform(),
		variation = 0
	}
end

-- The mesh for a view of the first weapon state that has one, and the state with its index. With weapon, only states
-- whose Ant weapon asset has that packed id count.
local function weaponMesh(data, view, weapon)
	for index = 1, #data.weaponStates do
		local state = data.weaponStates[index]
		local mesh = state.mesh3p
		if view == 'first' then mesh = state.mesh1p end
		if mesh ~= nil and (weapon == nil or state.weapon.assetId == weapon) then return mesh, state, index end
	end
end

-- The guid of the mesh that a view of a weapon or a vehicle shows, nil for other assets.
local function shownMeshGuid(object, view, animation)
	local mesh = nil
	if object:Is('SoldierWeaponData') then
		mesh = weaponMesh(object, view, animation and math.tointeger(animation.weapon))
	elseif object:Is('VehicleEntityData') then
		mesh = view == 'third' and object.mesh or nil
	end
	return mesh and tostring(mesh.instanceGuid)
end

-- A soldier weapon bundle, its load started on first use. The entry keeps it until its preview closes.
local function weaponBundle(entry, name)
	entry.bundles[name] = true
	local bundle = weaponBundles[name]
	if not bundle then
		local compartment = ResourceManager:AllocateDynamicCompartment(name, ResourceCompartment.ResourceCompartment_Game, true)
		bundle = {compartment = compartment, loading = ResourceManager:BeginLoadData(compartment, {name})}
		weaponBundles[name] = bundle
	end
	return bundle
end

-- A bundle that is being cleared can load again only after that.
local function isBusy(bundle)
	return bundle.loading ~= nil or bundle.clearing ~= nil
end

local function weaponBundleName(data)
	return Blueprint(data.soldierWeaponBlueprint).name .. '_SoldierWeaponBundle'
end

local function cockpitData(vehicle)
	local blueprint = vehicle.cockpitMesh
	local object = blueprint and blueprint.object
	if object == nil or not object:Is('StaticModelEntityData') then return nil end

	local data = StaticModelEntityData(object)
	return data.mesh ~= nil and data or nil
end

-- The blueprint's object for a row, or nil when the row's partition is not loaded.
local function resolve(request)
	if not request.partition or not request.instance then return nil end

	local root = typed(ResourceManager:FindInstanceByGuid(Guid(request.partition), Guid(request.instance)))
	if root ~= nil and root:Is('ObjectBlueprint') then
		return typed(ObjectBlueprint(root).object)
	end
	return root
end

-- The views the loaded data has a model for, third person first.
local function views(object)
	local result = {}
	if object:Is('SoldierWeaponData') then
		if weaponMesh(object, 'third') then result[#result + 1] = 'third' end
		if weaponMesh(object, 'first') then result[#result + 1] = 'first' end
	elseif object:Is('VehicleEntityData') then
		if object.mesh ~= nil then result[#result + 1] = 'third' end
		if cockpitData(object) then result[#result + 1] = 'first' end
	elseif object:Is('MeshProjectileEntityData') then
		if MeshProjectileEntityData(object).mesh ~= nil then result[#result + 1] = 'third' end
	end
	return result
end

local function models(object, view)
	if object:Is('SoldierWeaponData') then
		local mesh, state = weaponMesh(object, view)
		local model = meshModel(typed(mesh))
		-- The bind pose leaves parts such as the magazine apart. Pickups and soldier attachments render both the 1p
		-- and the 3p mesh with these bone transforms, which assemble the weapon.
		model.data.basePoseTransforms = state.mesh3pTransforms
		return {model}
	end

	if object:Is('VehicleEntityData') then
		if view == 'first' then
			local cockpit = cockpitData(object)
			return {{data = cockpit, transform = LinearTransform(), variation = 0}}
		end
		return {meshModel(typed(object.mesh))}
	end

	return {meshModel(typed(MeshProjectileEntityData(object).mesh))}
end

-- The level's team 1 data. The preview soldier wears its first kit.
local function teamData()
	local iterator = EntityManager:GetIterator('ClientTeamEntity')
	local entity = iterator:Next()
	while entity do
		local data = TeamEntityData(entity.data)
		if data.id == TeamId.Team1 then return typed(data.team) end
		entity = iterator:Next()
	end
end

-- The assets of a kit's default appearance, as the server selects them for a player without selected unlocks: each
-- visual part's first selectable unlock and its first linked unlock (fillPlayerSelectedUnlockAssetsMessage), then
-- that unlock's linked blueprints and the assets of the unlocks it links (ServerPlayer::applyCustomization).
local function appearanceAssets(customization)
	local assets = {}
	local visualTable = customization.visualTable
	if visualTable == nil then return assets end

	for _, part in pairs(CustomizationTable(visualTable).unlockParts) do
		local first = typed(CustomizationUnlockParts(part).selectableUnlocks[1])
		local visual = first ~= nil and first:Is('UnlockAsset') and typed(UnlockAsset(first).linkedTo[1])
		if visual and visual:Is('UnlockAsset') then
			for _, linked in pairs(UnlockAsset(visual).linkedTo) do
				linked = typed(linked)
				if linked:Is('UnlockAsset') then
					for _, asset in pairs(UnlockAsset(linked).linkedTo) do assets[#assets + 1] = typed(asset) end
				elseif linked:Is('ObjectBlueprint') then
					assets[#assets + 1] = linked
				end
			end
		end
	end
	return assets
end

-- The meshes the appearance gives the soldier's skinned visual sockets in a view, in socket order, matched by
-- asset or variation guid as ServerCharacterCustomizationComponent::setActiveSocketMeshes does.
local function appearanceMeshes(socketList, assets, view)
	local assetField = view == 'first' and 'asset1pGuid' or 'asset3pGuid'
	local variationField = view == 'first' and 'variation1pGuids' or 'variation3pGuids'
	local sockets = CharacterSocketListAsset(socketList).skinnedVisualSockets
	local bySocket = {}

	for _, asset in ipairs(assets) do
		local pair = asset:Is('BlueprintAndVariationPair') and BlueprintAndVariationPair(asset)
		local variation = pair and pair.variation and ObjectVariation(pair.variation)
		for index, socket in pairs(sockets) do
			for _, object in pairs(SocketData(socket).availableObjects) do
				object = typed(object)
				if object:Is('SocketObjectData') then
					if object[assetField] == asset.instanceGuid then
						bySocket[index] = {mesh = asset, variation = 0}
					elseif variation then
						for _, guid in pairs(object[variationField]) do
							if guid == variation.instanceGuid then
								bySocket[index] = {mesh = typed(pair.baseAsset), variation = variation.nameHash}
							end
						end
					end
				end
			end
		end
	end

	local indices = {}
	for index in pairs(bySocket) do indices[#indices + 1] = index end
	table.sort(indices)
	local meshes = {}
	for _, index in ipairs(indices) do meshes[#meshes + 1] = bySocket[index] end
	return meshes
end

-- The parts of a soldier's data the rig needs: the animatable component with the actor guid, the socket list, the
-- weapons component and the data of its movement.
local function soldierParts(soldier, actor)
	local parts = {}
	local function walk(data)
		for _, component in pairs(data.components) do
			component = typed(component)
			if component.instanceGuid == actor then
				parts.actor = component
			elseif component:Is('CharacterCustomizationComponentData') then
				parts.socketList = component.socketList
			elseif component:Is('SoldierWeaponsComponentData') then
				parts.weapons = component
			elseif component:Is('PhysicsDrivenAnimationEntityData') then
				parts.movement = component
			end
			if component:Is('ComponentData') then walk(component) end
		end
	end
	walk(soldier)
	return parts
end

-- The guid of the component that poses the soldier in a view: the one whose creation the blueprint announces for it.
local function viewActor(blueprint, view)
	local event = MathUtils:FNVHash(view == 'first' and 'RegisterAnimatableComponent1p' or 'RegisterAnimatableComponent3p')
	for _, connection in pairs(blueprint.eventConnections) do
		if connection.targetEvent.id == event and connection.source ~= nil then return connection.source.instanceGuid end
	end
end

-- The models of the level's soldier in a view, with his data and its parts. The first model carries a client copy of the
-- view's animatable, which poses it and, through pose targets, the others.
local function levelSoldier(view, actor)
	local team = teamData()
	local customization = team and team.soldierCustomization[1]
	local blueprint = team and team.soldier and SoldierBlueprint(team.soldier)
	local soldier = blueprint and typed(blueprint.object)
	if customization == nil or soldier == nil or not soldier:Is('SoldierEntityData') then
		return nil, 'The level has no team 1 soldier kit'
	end

	local parts = soldierParts(soldier, actor and Guid(actor) or viewActor(blueprint, view))
	if not parts.actor then return nil, 'The level soldier has no animatable for this view' end
	if not parts.socketList then return nil, 'The level soldier has no sockets' end

	local meshes = appearanceMeshes(parts.socketList, appearanceAssets(typed(customization)), view)
	if #meshes == 0 then return nil, 'The kit has no meshes for this view' end

	local animatable = parts.actor:Clone()
	animatable.realm = Realm.Realm_Client
	animatable.subRealm = SubRealm.SubRealm_All
	animatable.mesh = nil
	animatable.autoActivate = true
	-- The animation manager skips culled animatables, and the preview slot is outside every game view.
	animatable.forceDisableCulling = true

	local models = {}
	for index, entry in ipairs(meshes) do
		local model = meshModel(entry.mesh)
		model.variation = entry.variation
		if index == 1 then model.components = {animatable} end
		models[#models + 1] = model
	end
	return {models = models, parts = parts, data = soldier}
end

-- The models of a soldier holding the weapon in a view, with the weapon state of the Ant weapon asset weapon. The soldier's
-- other meshes have the full pose and the weapon the weapon skeleton subset, as in the game.
local function rig(object, view, actor, weapon)
	local soldier, message = levelSoldier(view, actor)
	if not soldier then return nil, message end

	local models, parts = soldier.models, soldier.parts
	if not parts.weapons then return nil, 'The level soldier has no weapons' end
	if not parts.movement then return nil, 'The level soldier has no movement data' end

	local mesh, state, stateIndex = weaponMesh(object, view, weapon)
	if not mesh then return nil, 'No weapon state with this view\'s mesh uses the Ant weapon of this clip' end

	local weaponModel = meshModel(typed(mesh))
	weaponModel.data.basePoseTransforms = state.mesh3pTransforms
	weaponModel.skeleton = parts.weapons.weaponSkeleton
	models[#models + 1] = weaponModel
	return {
		models = models, weapons = parts.weapons, movement = parts.movement, stateIndex = stateIndex, weapon = object,
		physics = CharacterPhysicsData(soldier.data.characterPhysics)
	}
end

local function contains(list, value)
	for _, item in ipairs(list) do
		if item == value then return true end
	end
	return false
end

local function animationData(weapon)
	return weapon.animationData and weapon.animationData.instanceGuid
end

-- What decides how the soldier holds the weapon with the previewed attachments, and the WeaponAnimType among it. A
-- changed key needs holdWeapon.
local function holdKey(weapon, request)
	local key = {}
	local previewed = {}
	local animType = nil
	for _, item in ipairs(request.unlocks or {}) do
		key[#key + 1] = item.instance
		previewed[item.instance:lower()] = true
	end
	if #key == 0 then return '', nil end

	for _, entry in pairs(weapon.weaponModifierData) do
		if entry.unlockAsset and previewed[tostring(entry.unlockAsset.instanceGuid):lower()] then
			for _, modifier in pairs(entry.modifiers) do
				key[#key + 1] = tostring(modifier.instanceGuid)
				if modifier:Is('WeaponAnimTypeModifier') then
					animType = WeaponAnimTypeModifier(modifier).weaponAnimType
					key[#key + 1] = animType
				elseif modifier:Is('WeaponAnimationConfigurationModifier') then
					local config = WeaponAnimationConfigurationModifier(modifier).animationConfiguration
					local offsets = config and config.weaponOffsetModuleData
					for _, axis in ipairs(offsets and {'X', 'Y', 'Z'} or {}) do
						key[#key + 1] = offsets['weaponZoomedOffset' .. axis]
					end
				end
			end
		end
	end
	return table.concat(key, ' '), animType
end

-- Puts the weapon in the soldier's hands, with the motions its AnimationData gives it now and what the request's
-- attachments change about how it is held.
local function holdWeapon(preview, request)
	local gameplay = preview.gameplay
	local unlocks = {}
	for _, item in ipairs(request.unlocks or {}) do
		unlocks[#unlocks + 1] = typed(ResourceManager:FindInstanceByGuid(Guid(item.partition), Guid(item.instance)))
	end
	preview.holdKey, preview.animType = holdKey(gameplay.weapon, request)
	preview.motions = animationData(gameplay.weapon)
	-- The page waits for the eye of the new hold, also when it is where it was.
	preview.eye = nil
	return EntityManager:HoldAnimationWeapon(preview.body, gameplay.weapons, gameplay.movement, gameplay.weapon,
		gameplay.stateIndex - 1, preview.meshView == 'first', unlocks)
end

local function byPose(list, pose)
	for _, item in pairs(list) do
		item = typed(item)
		if item.poseType == pose then return item end
	end
end

-- How fast the soldier moves on the ground in a stance, in metres per second.
local function speed(physics, pose, move)
	if move ~= 'walk' and move ~= 'sprint' then return 0 end
	for _, state in pairs(physics.states) do
		state = typed(state)
		if state:Is('OnGroundStateData') then
			local info = byPose(state.poseInfo, pose)
			return info and info.velocity * (move == 'sprint' and info.sprintMultiplier or 1) or 0
		end
	end
	return 0
end

local function magazineCapacity(weapon)
	local firing = WeaponFiringData(weapon.weaponFiring)
	return FiringFunctionData(firing.primaryFire).ammo.magazineCapacity
end

-- The soldier lowers the weapon for a reload.
local function aims(entry)
	local inputs, run = entry.request.inputs, entry.preview.run
	return inputs ~= nil and inputs.aiming == true and not (run and run.reload and not run.done)
end

-- Lets the soldier do what the request's inputs say. Without inputs it stands still, with the rounds that the clip is for
-- or a full magazine.
local function applyInputs(entry)
	local preview = entry.preview
	if not preview.body then return end

	local inputs = entry.request.inputs or {}
	local animation = entry.request.animation or {}
	local gameplay = preview.gameplay
	local pose = POSES[inputs.stance] or POSES.stand
	local poseData = byPose(gameplay.physics.poses, pose)
	EntityManager:SetAnimationInputs(preview.body, {
		aiming = aims(entry),
		sprinting = inputs.move == 'sprint',
		rounds = preview.run and preview.run.rounds or inputs.rounds or animation.rounds or
			magazineCapacity(gameplay.weapon),
		pose = pose,
		velocity = SpatialEntity(preview.body).transform.forward * speed(gameplay.physics, pose, inputs.move),
		eyePosition = poseData and poseData.eyePosition or Vec3()
	})
end

-- Starts the run of the request's inputs, which is a trigger press or a reload: weapon events with their times in seconds
-- and the rounds that are in the weapon from then on. A run with another id starts from the beginning.
local function startRun(entry)
	local preview = entry.preview
	local run = entry.request.inputs and entry.request.inputs.run
	if not preview.body or preview.runId == (run and run.id) then return end

	-- Taking the weapon out again ends what it was doing.
	if preview.run and not preview.run.done then holdWeapon(preview, entry.request) end
	preview.runId, preview.run = run and run.id, nil
	if run then
		preview.run = {events = run.events, seconds = run.seconds, reload = run.reload, time = 0, next = 1}
	end
end

local function updateRun(id, entry, delta)
	local preview = entry.preview
	local run = preview.run
	if not run or run.done then return end

	while run.events[run.next] and run.events[run.next].time <= run.time do
		local event = run.events[run.next]
		run.next = run.next + 1
		if event.rounds then
			run.rounds = event.rounds
			applyInputs(entry)
		end
		if event.name then EntityManager:SendAnimationWeaponEvent(preview.body, event.name) end
	end
	if run.time >= run.seconds then
		run.done = true
		applyInputs(entry)
	end
	WebUpdater:AddUpdate('GameplayPreviewTime', {id = id, seconds = math.min(run.time, run.seconds)})
	run.time = run.time + delta
end

local function open(entry)
	local request = entry.request
	local object = resolve(request)
	if object == nil then return nil, 'This asset is not loaded in the current level', {} end

	local available = views(object)
	if #available == 0 then return nil, 'This asset has no loaded model', {} end

	local view = contains(available, request.view) and request.view or available[1]
	if view == 'first' and object:Is('SoldierWeaponData') then
		local bundle = weaponBundle(entry, weaponBundleName(object))
		if isBusy(bundle) or StagedBundles:IsLoading() then
			return nil, 'Loading the first person model', available, true
		end
		if not bundle.loaded then return nil, 'The first person model could not be loaded', available end
	end

	local shown, gameplay = nil, nil
	local animation = request.animation
	if (animation or request.held) and object:Is('SoldierWeaponData') then
		local message
		gameplay, message = rig(object, view, animation and animation.actor,
			animation and math.tointeger(animation.weapon))
		if not gameplay then return nil, message, available end
		shown = gameplay.models
	else
		shown = models(object, view)
	end

	local preview, status = DocumentPreview.Open({models = shown})
	if not preview then return nil, status, available end
	preview.views, preview.meshView, preview.gameplay = available, view, gameplay
	preview.object = object
	preview.meshGuid = shownMeshGuid(object, view, animation)

	if gameplay then
		preview.body = preview.modelCopies[1]
		if not preview.body then
			preview:Close()
			return nil, 'Could not create the soldier', available
		end
		for index = 2, #shown do
			local copy = preview.modelCopies[index]
			if copy then EntityManager:AddAnimationPoseTarget(preview.body, copy, shown[index].skeleton) end
		end
		local status = holdWeapon(preview, request)
		if status ~= '' then
			preview:Close()
			return nil, status, available
		end
	end

	return preview, '', available
end

-- Puts the requested clip into the first of its layers that the soldier's controller runs, as the game plays it there,
-- so that the other layers pose the soldier around it. A clip without layers in the view, or none of whose layers run
-- within LAYER_WAIT_UPDATES, plays over the soldier's pose instead. A clip none of whose layers can play is refused. The
-- clip placed before keeps playing until this one plays or is refused. Returns false while it waits.
local function placeClip(entry)
	local animation = entry.request.animation
	local preview = entry.preview
	-- A placed clip picks its version by the rounds that the soldier's last update had, which must be those of the request.
	if preview.layerWait == LAYER_WAIT_UPDATES then
		preview.layerWait = preview.layerWait - 1
		return false
	end

	local waiting, refusal = false, nil
	for _, layers in ipairs(animation.layers) do
		local state, reason = EntityManager:SetAnimationLayerController(preview.body, layers.assetId, layers.indices,
			preview.assetId, animation.loop)
		if state == 'applied' then
			preview.layerWait, preview.animationStatus = nil, ''
			return true
		end
		if state == 'waiting' then waiting = true else refusal = reason end
	end

	preview.layerWait = preview.layerWait - 1
	if waiting and preview.layerWait > 0 then return false end
	preview.layerWait = nil
	if refusal and not waiting then
		preview.animationStatus = refusal
		return true
	end

	-- First person clips are authored relative to the camera, which the soldier's own controller places.
	preview.animationStatus = EntityManager:SetAnimationController(preview.body, preview.assetId, animation.loop,
		animation.view == 'first')
	return true
end

-- Plays the requested clip on the soldier from its time in seconds, or holds the frame at that time. Returns why it
-- cannot play, or an empty string.
local function animate(entry)
	local animation = entry.request.animation
	local preview = entry.preview
	if not animation or not preview.body then return '' end

	local assetId = math.tointeger(animation.assetId)
	if preview.assetId ~= assetId or preview.loop ~= animation.loop or preview.rounds ~= animation.rounds then
		preview.assetId, preview.loop, preview.time, preview.playing = assetId, animation.loop, nil, nil
		preview.rounds = animation.rounds
		preview.animationStatus, preview.layerWait = '', LAYER_WAIT_UPDATES
	end
	if preview.layerWait then return preview.animationStatus end
	if preview.animationStatus == '' and (preview.time ~= animation.time or preview.playing ~= animation.playing) then
		EntityManager:SetAnimationTime(preview.body, animation.time)
		if animation.playing then EntityManager:SetAnimationTime(preview.body, -1) end
		preview.time, preview.playing = animation.time, animation.playing
	end
	return preview.animationStatus
end

-- Sends the time of the playing clip, which the document's timeline follows.
local function reportTime(id, entry)
	local preview = entry.preview
	local animation = entry.request.animation
	if not animation or not animation.playing or preview.layerWait or preview.animationStatus ~= '' then return end

	local seconds = EntityManager:GetAnimationTime(preview.body)
	if seconds and seconds ~= preview.reportedTime then
		preview.reportedTime = seconds
		WebUpdater:AddUpdate('GameplayPreviewTime', {id = id, seconds = seconds})
	end
end

-- The vertical field of view that the game draws the arms and the weapon with (ClientSoldierEntity::weaponFov). zoom is
-- how far the soldier has raised the weapon to aim, from 0 to 1.
local function eyeFov(entry)
	local hip = entry.preview.gameplay.weapon.renderFov
	local zoom = entry.preview.zoom or 0
	entry.preview.aimedFov = entry.request.inputs and entry.request.inputs.aimedFov or entry.preview.aimedFov
	return math.rad(hip + ((entry.preview.aimedFov or hip) - hip) * zoom)
end

-- How long the field of view takes to change (ClientSoldierAimingSimulation::getZoomAndFovTransitionTime).
local function zoomTime(weapon, from, to)
	local data = SoldierAimingSimulationData(weapon.aimingController)
	for _, times in pairs(data.zoomTransitionTimeArray) do
		if times.fromZoomLevel == from and times.toZoomLevel == to then return times.fovTransitionTime end
	end
	return data.fovTransitionTime
end

local function usesEye(request)
	if request.inputs and request.inputs.eye == false then return false end
	if request.animation then return request.animation.eye and request.animation.view == 'first' end
	return request.held and request.view == 'first'
end

local function toTransform(value)
	local function vector(axis) return Vec3(axis.x, axis.y, axis.z) end
	return LinearTransform(vector(value.left), vector(value.up), vector(value.forward), vector(value.trans))
end

-- Looks from the soldier's first person camera or from the request's look, otherwise orbits.
local function placeCamera(entry)
	local preview, look = entry.preview, entry.request.look
	local camera = usesEye(entry.request) and preview.body and
		EntityManager:GetAnimationCameraTransform(preview.body)
	if camera then
		preview:SetCamera(camera, eyeFov(entry))
	elseif look then
		preview:SetCamera(preview:place(toTransform(look.transform)), look.fov)
	else
		preview:SetCamera(nil)
	end
end

-- The mesh of a weapon socket object in the preview's view, nil without one.
local function socketMesh(preview, object, zoomed)
	local mesh = typed(object.asset3p)
	if preview.meshView == 'first' then mesh = typed(zoomed and object.asset1pzoom or object.asset1p) end
	-- Lights and laser beams are prefabs.
	return mesh ~= nil and mesh:Is('MeshAsset') and mesh or nil
end

-- The socket bones are at the origin of the pose the weapon is assembled in, so an object's own transform places it.
local function socketModel(preview, object, mesh)
	local model = meshModel(mesh)
	if object:Is('WeaponSkinnedSocketObjectData') then
		local _, state = weaponMesh(preview.object, preview.meshView)
		model.data.basePoseTransforms = state.mesh3pTransforms
		if preview.body then model.skeleton = preview.gameplay.weapons.weaponSkeleton end
	end
	return model
end

-- The soldier's bone that carries a rigid socket object of the weapon.
local function socketBone(weapon, item)
	for _, socket in pairs(weapon.sockets) do
		socket = SocketData(socket)
		for _, object in pairs(socket.availableObjects) do
			if tostring(object.instanceGuid):lower() == item.instance then return socket.boneName end
		end
	end
end

-- Where a rigid socket object is in the level now.
local function socketTransform(preview, attached)
	if not preview.body then return preview:place(attached.transform) end
	local bone = attached.bone and EntityManager:GetAnimationJointTransform(preview.body, attached.bone)
	return bone and attached.transform * bone or preview:place(attached.transform)
end

local function followBones(preview)
	for _, attached in pairs(preview.attached or {}) do
		if attached.bone and attached.entity then
			SpatialEntity(attached.entity).transform = socketTransform(preview, attached)
		end
	end
end

-- Draws the request's meshes, which a vehicle has besides its body, such as its guns and tracks.
local function addMeshes(entry)
	local preview = entry.preview
	preview.meshes = preview.meshes or {}
	local wanted = {}
	for index, item in ipairs(preview.meshView == 'third' and entry.request.meshes or {}) do
		local key = index .. ' ' .. item.instance
		wanted[key] = true
		local transform = preview:place(toTransform(item.transform))
		if preview.meshes[key] then
			SpatialEntity(preview.meshes[key]).transform = transform
		else
			local mesh = typed(ResourceManager:FindInstanceByGuid(Guid(item.partition), Guid(item.instance)))
			preview.meshes[key] = mesh and preview:AddModel(meshModel(mesh), transform)
		end
	end
	for key, entity in pairs(preview.meshes) do
		if not wanted[key] then
			preview:RemoveModel(entity)
			preview.meshes[key] = nil
		end
	end
end

-- A soldier for a seat: the entities of his meshes, and the actor that his clips play on.
local function addPerson(preview, transform)
	local soldier = levelSoldier('third')
	if not soldier then return nil end

	local person = {copies = {}, actor = soldier.parts.actor.animationData.animatable.actor.assetId}
	for index, model in ipairs(soldier.models) do
		local copy = preview:AddModel(model, transform)
		if index == 1 and not copy then return nil end
		if index > 1 and copy then EntityManager:AddAnimationPoseTarget(person.copies[1], copy, nil) end
		person.copies[#person.copies + 1] = copy
	end
	return person
end

-- Draws the request's people, each with the pose of his seat.
local function addPeople(entry)
	local preview = entry.preview
	preview.people = preview.people or {}
	local wanted = {}
	for _, item in ipairs(preview.meshView == 'third' and entry.request.people or {}) do
		wanted[item.id] = true
		local transform = preview:place(toTransform(item.stand))
		local person = preview.people[item.id] or addPerson(preview, transform)
		preview.people[item.id] = person
		if person then
			for _, copy in ipairs(person.copies) do SpatialEntity(copy).transform = transform end

			local clip = item.clip
			local key = json.encode(item)
			if person.key ~= key then
				-- The game finds the controllers of all seats through every loaded package, such as that of the actor.
				local status = EntityManager:SetAnimationController(person.copies[1],
					person.actor - (person.actor & 0xfffff) + clip.asset, true, false)
				EntityManager:SetAnimationTime(person.copies[1], item.playing and -1 or clip.time)
				person.key = status == '' and key or nil
			end
		end
	end
	for id, person in pairs(preview.people) do
		if not wanted[id] then
			for _, copy in ipairs(person.copies) do preview:RemoveModel(copy) end
			preview.people[id] = nil
		end
	end
end

-- Draws the request's weapon socket objects on the weapon and follows their transforms.
local function attach(entry)
	local preview = entry.preview
	if not preview.object:Is('SoldierWeaponData') then
		addMeshes(entry)
		addPeople(entry)
		return
	end

	preview.attached = preview.attached or {}
	local wanted = {}
	local zoomed = preview.zoom == 1
	entry.missing = false
	-- An attachment of another weapon has its first person model in that weapon's bundle.
	if preview.meshView == 'first' and #(entry.request.attachments or {}) > 0 then
		local loading = StagedBundles:IsLoading()
		for _, name in ipairs(ProjectLevel.AttachmentBundles(weaponBundleName(preview.object))) do
			loading = isBusy(weaponBundle(entry, name)) or loading
		end
		if loading then
			entry.missing = true
			entry.objectWait = OBJECT_WAIT_UPDATES
			return
		end
	end
	for _, item in ipairs(entry.request.attachments or {}) do
		local object = typed(ResourceManager:FindInstanceByGuid(Guid(item.partition), Guid(item.instance)))
		local mesh = object and socketMesh(preview, object, zoomed)
		if object == nil then entry.missing = true end
		if mesh then
			-- An edit gives the object another mesh, and the game shows other ones while the soldier aims, such as the reticle.
			local key = item.instance .. ' ' .. tostring(mesh.instanceGuid)
			wanted[key] = true
			local attached = preview.attached[key]
			if not attached then
				local model = socketModel(preview, object, mesh)
				attached = {transform = toTransform(item.transform), isBeam = mesh.name:lower():match('beam_[13]p') ~= nil}
				if not model.skeleton and preview.body then attached.bone = socketBone(preview.object, item) end
				attached.entity = preview:AddModel(model, socketTransform(preview, attached))
				if attached.entity and model.skeleton then
					EntityManager:AddAnimationPoseTarget(preview.body, attached.entity, model.skeleton)
				end
				preview.attached[key] = attached
			elseif attached.entity then
				attached.transform = toTransform(item.transform)
				SpatialEntity(attached.entity).transform = socketTransform(preview, attached)
			end
		end
	end

	for key, attached in pairs(preview.attached) do
		if not wanted[key] then
			if attached.entity then preview:RemoveModel(attached.entity) end
			preview.attached[key] = nil
		end
	end
end

-- The box from low to high with the attachments on it. The beam of a laser sight or a light would make everything else
-- small. A skinned attachment on a soldier moves with the bones that the box is around.
local function withAttachments(preview, low, high)
	for _, attached in pairs(preview.attached) do
		local isSkinned = preview.body and not attached.bone
		local from, to = preview:Bounds({attached.entity})
		if from and to:Distance(from) < BEAM_LENGTH and not attached.isBeam and not isSkinned then
			low, high = preview:Bounds({attached.entity}, low, high)
		end
	end
	return low, high
end

-- Fits the weapon with its attachments in the view, each time the page asks for it.
local function frame(entry)
	local preview = entry.preview
	if not preview.object:Is('SoldierWeaponData') or preview.frame == entry.request.frame then return end
	preview.frame = entry.request.frame
	if preview.body then
		preview.framed = false
	else
		local low, high = withAttachments(preview, preview:Bounds(preview.modelCopies))
		if low then preview:Frame(low, high, true) end
	end
end

-- The mesh bounds are those of the bind pose, which a clip can move the arms and the weapon out of. The margin covers the
-- skin around the bones. Returns false while the soldier has no pose.
local function frameSoldier(preview)
	local bounds = EntityManager:GetAnimationBounds(preview.body)
	if not bounds then return false end

	local margin = Vec3(SKIN_MARGIN, SKIN_MARGIN, SKIN_MARGIN)
	preview:Frame(withAttachments(preview, bounds.min - margin, bounds.max + margin))
	return true
end

local function updateZoom(entry, delta)
	local preview = entry.preview
	local aiming = aims(entry)
	local zoom, target = preview.zoom or 0, aiming and 1 or 0
	if zoom == target then return end
	local seconds = zoomTime(preview.gameplay.weapon, 1 - target, target)
	local step = seconds > 0 and delta / seconds or 1
	preview.zoom = math.max(0, math.min(1, zoom + (aiming and step or -step)))
	if preview.zoom == 1 or zoom == 1 then attach(entry) end
end

-- Where the aiming soldier's eye is and where it looks, in the space of the weapon. Shots go along this line.
local function reportEye(id, entry, delta)
	local preview = entry.preview
	if preview.meshView ~= 'first' or preview.zoom ~= 1 then return end
	local camera = EntityManager:GetAnimationCameraTransform(preview.body)
	local root = EntityManager:GetAnimationJointTransform(preview.body, 'Wep_Root')
	if not camera or not root then return end

	local eye = camera * root:Inverse()
	if not preview.eye or preview.eye:Distance(eye.trans) > EYE_STEP then
		preview.eye = eye.trans:Clone()
		preview.eyeRest = 0
		return
	end

	local rested = preview.eyeRest >= EYE_REST_SECONDS
	preview.eyeRest = preview.eyeRest + delta
	if not rested and preview.eyeRest >= EYE_REST_SECONDS then
		WebUpdater:AddUpdate('GameplayPreviewEye', {id = id, position = eye.trans, direction = eye.forward * -1,
			canDrawLens = ProjectLevel.CanDrawLens()})
	end
end

local function close(id)
	local entry = byId[id]
	if not entry then return end

	if entry.preview then entry.preview:Close() end
	byId[id] = nil
end

local function show(id, entry)
	if not entry.preview then
		reply(id, 0, entry.status, entry.views)
		return
	end

	local key, animType
	if entry.preview.body then
		key, animType = holdKey(entry.preview.gameplay.weapon, entry.request)
		if entry.preview.animType ~= animType then
			-- A soldier keeps the pose that it took the weapon with, so only a new one shows another WeaponAnimType.
			entry.preview:Close()
			entry.preview, entry.pending = nil, true
			return
		end
	end

	attach(entry)
	frame(entry)
	placeCamera(entry)
	local viewId, status = entry.preview:Update(entry.request)
	if status == '' then status = animate(entry) end
	if entry.preview.body and entry.preview.holdKey ~= key then holdWeapon(entry.preview, entry.request) end
	startRun(entry)
	applyInputs(entry)
	reply(id, viewId, status, entry.views, entry.preview:CameraView())
end

local function onRequest(message)
	local request = json.decode(message)
	local id = request.id

	if request.close then
		Gameplay:ShowWhenLoaded(id, nil)
		close(id)
		return
	end
	if not Gameplay.m_IsLevelLoaded then
		reply(id, 0, 'Level unloaded')
		Gameplay:ShowWhenLoaded(id, function() onRequest(message) end)
		return
	end
	-- json.decode gives null as json.null, which is truthy.
	if request.animation == json.null then request.animation = nil end
	if request.inputs == json.null then request.inputs = nil end
	if request.look == json.null then request.look = nil end

	local key = tostring(request.partition) .. '/' .. tostring(request.instance) .. '/' .. tostring(request.view) ..
		'/' .. tostring(request.animation and request.animation.actor) .. '/' ..
		tostring(request.animation and request.animation.weapon) .. '/' .. tostring(request.held)
	local entry = byId[id]
	if entry and entry.key ~= key then
		close(id)
		entry = nil
	end

	if not entry then
		entry = {key = key, bundles = {}, request = request}
		entry.preview, entry.status, entry.views, entry.pending = open(entry)
		byId[id] = entry
	end
	entry.request = request
	entry.objectWait = OBJECT_WAIT_UPDATES
	show(id, entry)
end

Events:Subscribe('MapEditor:GameplayPreview', onRequest)

Events:Subscribe('Engine:Update', function(delta)
	for _, bundle in pairs(weaponBundles) do
		if bundle.loading and ResourceManager:PollBundleOperation(bundle.loading) then
			bundle.loaded = ResourceManager:EndLoadData(bundle.loading)
			bundle.loading = nil
		end
	end

	for id, entry in pairs(byId) do
		local shown = entry.preview
		if shown and shown.meshGuid ~= shownMeshGuid(shown.object, shown.meshView, entry.request.animation) then
			-- An edit gave the weapon or the vehicle another model.
			shown:Close()
			entry.preview, entry.pending = nil, true
		end
		if entry.pending then
			entry.preview, entry.status, entry.views, entry.pending = open(entry)
			if not entry.pending then show(id, entry) end
		end
		if entry.preview and entry.missing and entry.objectWait > 0 then
			entry.objectWait = entry.objectWait - 1
			attach(entry)
			if not entry.missing then
				entry.preview.frame = nil
				show(id, entry)
			end
		end
		if entry.preview and entry.preview.body and entry.preview.motions ~= animationData(entry.preview.gameplay.weapon) then
			holdWeapon(entry.preview, entry.request)
			entry.preview.assetId = nil
			show(id, entry)
		end
		if entry.preview and entry.preview.layerWait and placeClip(entry) then show(id, entry) end
		if entry.preview and entry.preview.body then
			reportTime(id, entry)
			updateRun(id, entry, delta)
			updateZoom(entry, delta)
			reportEye(id, entry, delta)
			followBones(entry.preview)
		end
		-- The camera bone moves with the soldier's pose.
		if entry.preview and entry.preview.body and (entry.preview.camera or usesEye(entry.request)) then
			placeCamera(entry)
			entry.preview:Update(entry.request)
		end
		if entry.preview and entry.preview.framed == false and frameSoldier(entry.preview) then
			entry.preview.framed = true
			show(id, entry)
		end
	end

	local used = {}
	for _, entry in pairs(byId) do
		for name in pairs(entry.bundles) do used[name] = true end
	end

	-- A closed preview has destroyed its entities. Engine:Update keeps running while the level unloads, and finishes the
	-- clears.
	local collected = false
	for name, bundle in pairs(weaponBundles) do
		local isUnused = Gameplay.m_IsLevelLoaded and not used[name]
		if (bundle.unloading or bundle.clearing or isUnused) and not bundle.loading then
			if not bundle.clearing then
				-- Lua references to the bundle's containers must be finalized while the containers still exist.
				if not collected then collectgarbage('collect') end
				collected = true
				bundle.clearing = ResourceManager:BeginClear(bundle.compartment)
			elseif ResourceManager:PollBundleOperation(bundle.clearing) then
				ResourceManager:EndClear(bundle.clearing)
				ResourceManager:DestroyDynamicCompartment(bundle.compartment)
				weaponBundles[name] = nil
			end
		end
	end
end)

-- DocumentPreview frees its own previews when the level goes away.
Events:Subscribe('Level:Destroy', function()
	for id in pairs(byId) do reply(id, 0, 'Level unloaded', {}) end
	byId = {}
	for _, bundle in pairs(weaponBundles) do
		if bundle.loading then ResourceManager:CancelBundleOperation(bundle.loading) end
	end
end)

-- Nothing else clears the bundle compartments. The unloaded message comes after the level destroyed its entities and
-- before it clears the Game compartment.
Events:Subscribe('Engine:Message', function(message)
	if message.type ~= MessageType.ClientLevelUnloadedMessage then return end
	for _, bundle in pairs(weaponBundles) do bundle.unloading = true end
end)

-- Where the open preview of an asset has its model: a function that places a transform of the model's space in the level.
-- nil when no preview shows the asset.
local function PlacementOf(partition, instance)
	for _, entry in pairs(byId) do
		local preview = entry.preview
		if preview and entry.request.partition == partition and entry.request.instance == instance then
			return function(transform)
				local bone = preview.body and EntityManager:GetAnimationJointTransform(preview.body, 'Wep_Root')
				return bone and transform * bone or preview:place(transform)
			end
		end
	end
end

-- An edit can change what the previewed attachments do and look like.
local function OnEditsApplied()
	for id, entry in pairs(byId) do
		if entry.preview then show(id, entry) end
	end
end

return {PlacementOf = PlacementOf, OnEditsApplied = OnEditsApplied}
