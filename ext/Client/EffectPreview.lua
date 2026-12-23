---@class EffectPreview
---Plays a loaded effect for the author. Nobody else sees it. It plays on the open preview of a weapon, or in a preview of
---its own: an empty room, or a surface of the level.
EffectPreview = class 'EffectPreview'

local DocumentPreview = require 'DocumentPreview'
local GameplayPreview = require 'GameplayPreview'

-- The speed of a moving source in metres per second, and how far it goes on a weapon.
local SOURCE_SPEED = 8
local WEAPON_TRAVEL = 1.5

local SURFACE_REACH = 150
-- Below this cosine the editor camera sees a surface too flat to be a good place.
local MIN_FACING = 0.3
local NO_SURFACE = 'Turn the level view so that it shows this surface.'
-- The speed of the projectile for hit effects.
local HIT_SPEED = 300

local MAX_DEPTH = 8

-- The empty rooms are far above the level, beside the models of DocumentPreview.
local ROOM_HEIGHT = 3000
local ROOM_DISTANCE = 4000
local ROOM_SPACING = 2000
-- Most particles take no light from the lamp of the preview, only from the sun and the sky of the view. This is the sun
-- of a level in daylight. Under the default sun of 1, or on the background of the other previews, smoke is hard to see.
local ROOM_SUN = Vec3(6, 6, 6)
local ROOM_BACKGROUND = Vec4(0.036, 0.04, 0.048, 1)
-- The smallest and the largest size of the view of a room in metres.
local MIN_SIZE = 0.5
local MAX_SIZE = 25
local MAX_SURFACE_SIZE = 2

function EffectPreview:__init()
	-- The room of each open preview by its id: { index, origin, size, preview = DocumentPreview, request, lit = the view
	-- that has the sun }. A room at a surface also has the surface, the normal of the place it found, hit, and turn, the
	-- angles that turn the view of the author to the side from which the editor camera sees that place.
	self.m_Rooms = {}

	Events:Subscribe('MapEditor:EffectView', self, self.OnView)
	Events:Subscribe('MapEditor:EffectPreview', self, self.OnRequest)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

local function m_Typed(p_Container)
	return p_Container ~= nil and _G[p_Container.typeInfo.name](p_Container) or nil
end

local function m_Processors(p_Template, p_Visit)
	local s_Processor = m_Typed(p_Template.rootProcessor)

	while s_Processor ~= nil do
		p_Visit(s_Processor)
		s_Processor = m_Typed(s_Processor.nextProcessor)
	end
end

---Calls p_Visit with every component of an effect, its delay from the start of the effect, and its emitter template
---when it has one. The emitters of a parent's particles start with the parent.
local function m_Walk(p_Data, p_Delay, p_Visit, p_Depth)
	if p_Data == nil or p_Depth > MAX_DEPTH then
		return
	end

	local s_Delay = p_Delay + (p_Data:Is('EffectEntityData') and p_Data.startDelay or 0)

	local function VisitEmitter(p_Emitter, p_EmitterDepth)
		local s_Template = p_Emitter ~= nil and EmitterDocument(p_Emitter).templateData or nil

		if s_Template == nil or p_EmitterDepth > MAX_DEPTH then
			return
		end

		p_Visit(p_Data, s_Delay, s_Template)

		m_Processors(s_Template, function(p_Processor)
			for _, l_Child in pairs(p_Processor:Is('EmitterData') and p_Processor.emitterAssets or {}) do
				VisitEmitter(l_Child, p_EmitterDepth + 1)
			end
		end)
	end

	if p_Data:Is('EmitterEntityData') then
		VisitEmitter(p_Data.emitter, p_Depth)
	else
		p_Visit(p_Data, s_Delay, nil)
	end

	if p_Data:Is('EffectEntityData') then
		for _, l_Component in pairs(p_Data.components) do
			m_Walk(m_Typed(l_Component), s_Delay, p_Visit, p_Depth + 1)
		end
	end
end

---The seconds until the last particle is gone, or nil when the effect plays until it is stopped.
local function m_Duration(p_Data)
	local s_End = 0

	m_Walk(p_Data, 0, function(_, p_Delay, p_Template)
		if s_End == nil or p_Template == nil then
			return
		end

		if p_Template.repeatParticleSpawning or p_Template.lifetime == 0 and p_Template.lifetimeFrameCount == 0 then
			s_End = nil
			return
		end

		local s_Age = 0

		m_Processors(p_Template, function(p_Processor)
			if p_Processor:Is('UpdateAgeData') then
				s_Age = p_Processor.lifetime
			end
		end)

		s_End = math.max(s_End, p_Delay + p_Template.lifetime + s_Age)
	end, 0)

	return s_End
end

---The particle textures of the open level, by lowercase name.
local function m_LevelTextures()
	local s_System = LevelData(ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName())).emitterSystemAsset
	local s_Loaded = {}

	for _, l_Info in pairs(s_System and EmitterSystemAsset(s_System).textureInfos or {}) do
		s_Loaded[l_Info.textureName:lower()] = true
	end

	return s_Loaded
end

---The particle textures of an effect that the open level has no place for.
local function m_MissingTextures(p_Data)
	local s_Loaded = m_LevelTextures()
	local s_Missing = {}

	m_Walk(p_Data, 0, function(_, _, p_Template)
		if p_Template == nil or p_Template.emittableType == EmittableType.ParticleMesh then
			return
		end

		m_Processors(p_Template, function(p_Processor)
			local s_Name = p_Processor:Is('UpdateTextureCoordsData') and p_Processor.textureInfo1.textureName or ''

			if s_Name ~= '' and not s_Loaded[s_Name:lower()] then
				s_Loaded[s_Name:lower()] = true
				table.insert(s_Missing, s_Name)
			end
		end)
	end, 0)

	return s_Missing
end

---How far from its start an effect is seen: the way of its particles and their size.
local function m_Reach(p_Data)
	local s_Reach = MIN_SIZE

	m_Walk(p_Data, 0, function(_, _, p_Template)
		if p_Template == nil then
			return
		end

		local s_Values = { SpawnSpeedData = 0, SpawnSizeData = 0, UpdateAgeData = 0, AirResistanceData = 0 }
		local s_Fields = { SpawnSpeedData = 'speed', SpawnSizeData = 'size', UpdateAgeData = 'lifetime', AirResistanceData = 'dragFactor' }

		m_Processors(p_Template, function(p_Processor)
			local s_Field = s_Fields[p_Processor.typeInfo.name]

			if s_Field ~= nil then
				local s_Pre = m_Typed(p_Processor.pre)
				local s_Most = s_Pre ~= nil and s_Pre:Is('RandomEvaluatorData') and
					math.max(math.abs(s_Pre.min), math.abs(s_Pre.max)) or 1
				s_Values[p_Processor.typeInfo.name] = math.abs(p_Processor[s_Field]) * s_Most
			end
		end)

		-- An emitter without a size is there for its light.
		if s_Values.SpawnSizeData == 0 then
			return
		end

		local s_Way = s_Values.SpawnSpeedData * s_Values.UpdateAgeData
		local s_Slowed = s_Values.AirResistanceData * s_Values.UpdateAgeData

		if s_Slowed > 0 then
			s_Way = s_Way * (1 - math.exp(-s_Slowed)) / s_Slowed
		end

		s_Reach = math.max(s_Reach, s_Way * 0.5 + s_Values.SpawnSizeData)
	end, 0)

	return math.min(s_Reach, MAX_SIZE)
end

local function m_ToTransform(p_Value)
	local function Vector(p_Axis)
		return Vec3(p_Axis.x, p_Axis.y, p_Axis.z)
	end

	return LinearTransform(Vector(p_Value.left), Vector(p_Value.up), Vector(p_Value.forward), Vector(p_Value.trans))
end

---A transform at a position with p_Forward as its forward axis.
local function m_Facing(p_Position, p_Forward)
	local s_Up = math.abs(p_Forward.y) > 0.99 and Vec3(1, 0, 0) or Vec3(0, 1, 0)
	local s_Left = s_Up:Cross(p_Forward):Normalize()

	return LinearTransform(s_Left, p_Forward:Cross(s_Left), p_Forward, p_Position)
end

---The transform the game gives an effect that points along p_Transform's forward axis: effects point up.
local function m_Pointing(p_Transform)
	return LinearTransform(p_Transform.left, p_Transform.forward, p_Transform.up * -1, p_Transform.trans)
end

---The surface with a physics material, or any surface for -1, that is nearest to the middle of the editor
---camera's view and faces it.
---@return RayCastHit|nil hit, Vec3 toCamera the direction from the surface to the editor camera
local function m_FindSurface(p_Material)
	local s_Camera = ClientUtils:GetCameraTransform()
	local s_Best, s_BestOffset, s_ToCamera = nil, math.huge, nil

	for l_Row = -6, 6 do
		for l_Column = -8, 8 do
			-- The camera looks along its negative forward axis.
			local s_Direction = (s_Camera.forward * -1 + s_Camera.left * (l_Column * 0.09) + s_Camera.up * (l_Row * 0.07)):Normalize()
			local s_Hit = RaycastManager:Raycast(s_Camera.trans, s_Camera.trans + s_Direction * SURFACE_REACH,
				RayCastFlags.DontCheckWater | RayCastFlags.DontCheckCharacter | RayCastFlags.DontCheckRagdoll)
			if s_Hit ~= nil and s_Hit.material ~= nil and
				(p_Material == -1 or MaterialContainerPair(s_Hit.material).physicsMaterialIndex & 0xFF == p_Material) then
				local s_Offset = l_Row * l_Row + l_Column * l_Column

				if s_Hit.normal:Dot(s_Direction * -1) < MIN_FACING then
					s_Offset = s_Offset + 1000
				end

				if s_Offset < s_BestOffset then
					s_Best, s_BestOffset, s_ToCamera = s_Hit, s_Offset, s_Direction * -1
				end
			end
		end
	end

	return s_Best, s_ToCamera
end

local function m_LightRoom(p_ViewId)
	local s_Light = OutdoorLightData()
	s_Light.sunColor = ROOM_SUN

	local s_State = VisualEnvironmentState()
	s_State.visibility = 1
	s_State.outdoorLight = s_Light
	VisualEnvironmentManager:AddState(s_State, p_ViewId)
end

---Renders a room. With p_KeepPlace a room at a surface stays where it is.
function EffectPreview:_Show(p_Room, p_KeepPlace)
	local s_Request = p_Room.request
	local s_View = s_Request

	if s_Request.surface ~= p_Room.surface or not p_KeepPlace then
		p_Room.surface = s_Request.surface
		p_Room.hit = nil
	end

	if p_Room.surface ~= nil and p_Room.hit == nil then
		local s_Hit, s_ToCamera = m_FindSurface(p_Room.surface)

		if s_Hit == nil then
			WebUpdater:AddUpdate('EffectView', { id = s_Request.id, viewId = 0, message = NO_SURFACE })
			return
		end

		-- The view turns back only when the place is another one. Nothing stands between the place and the editor
		-- camera.
		if p_Room.turn == nil or p_Room.origin:Distance(s_Hit.position) > 0.1 then
			p_Room.turn = { yaw = math.deg(math.atan(s_ToCamera.x, s_ToCamera.z)) - s_Request.yaw,
				pitch = math.deg(math.asin(s_ToCamera.y)) - s_Request.pitch }
		end

		p_Room.origin = s_Hit.position:Clone()
		p_Room.hit = s_Hit.normal:Clone()
	end

	local s_Found = ResourceManager:FindInstanceByGuid(Guid(s_Request.effect.partition), Guid(s_Request.effect.instance))

	-- The view keeps its size while the author edits the effect.
	if p_Room.size == nil and s_Found ~= nil then
		p_Room.size = m_Reach(m_Typed(EffectBlueprint(s_Found).object))
	end

	local s_Size = p_Room.size or MIN_SIZE
	local s_Middle = Vec3(0, 1, 0)

	if p_Room.hit ~= nil then
		s_Size = math.min(s_Size, MAX_SURFACE_SIZE)
		s_Middle = p_Room.hit

		s_View = {}

		for l_Name, l_Value in pairs(s_Request) do
			s_View[l_Name] = l_Value
		end

		s_View.yaw = s_Request.yaw + p_Room.turn.yaw
		s_View.pitch = s_Request.pitch + p_Room.turn.pitch
	end

	p_Room.preview.inLevel = p_Room.hit ~= nil
	p_Room.preview.background = p_Room.hit == nil and ROOM_BACKGROUND or nil

	local s_Center = p_Room.origin + s_Middle * (s_Size * 0.5)
	local s_Half = Vec3(s_Size, s_Size, s_Size) * 0.5
	p_Room.preview:Frame(s_Center - s_Half, s_Center + s_Half)

	local s_ViewId, s_Message = p_Room.preview:Update(s_View)

	-- The state goes away with its view.
	if s_ViewId ~= 0 and s_ViewId ~= p_Room.lit and p_Room.hit == nil then
		m_LightRoom(s_ViewId)
		p_Room.lit = s_ViewId
	end

	WebUpdater:AddUpdate('EffectView', { id = s_Request.id, viewId = s_ViewId, message = s_Message })
end

---Where the effect plays: a function that gives the level transform after the source has moved p_Distance, and the
---distance that a moving source covers. nil and the reason when it cannot play there.
function EffectPreview:_Place(p_Request)
	local s_Own = p_Request.transform and m_ToTransform(p_Request.transform) or LinearTransform()

	if p_Request.where == 'weapon' then
		local s_Placement = GameplayPreview.PlacementOf(p_Request.asset.partition, p_Request.asset.instance)

		if s_Placement == nil then
			return nil, 'The weapon is not shown in the preview.'
		end

		return function(p_Distance)
			local s_Transform = s_Own:Clone()
			s_Transform.trans = s_Transform.trans + s_Transform.forward * p_Distance

			return m_Pointing(s_Placement(s_Transform))
		end, WEAPON_TRAVEL
	end

	local s_Room = self.m_Rooms[p_Request.view]

	if s_Room == nil then
		return nil, 'The preview is not open.'
	end

	if s_Room.surface ~= nil then
		-- The author can have turned the level view since the last time.
		self:_Show(s_Room)

		if s_Room.hit == nil then
			return nil, NO_SURFACE
		end

		-- As ClientEffectUtils::onCollision places it.
		local s_Transform = m_Pointing(m_Facing(s_Room.origin + s_Room.hit * 0.01, s_Room.hit))

		return function()
			return s_Transform
		end, 0
	end

	local s_Travel = p_Request.moving and s_Room.size * 2 or 0

	return function(p_Distance)
		if s_Travel == 0 then
			return LinearTransform(Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1), s_Room.origin)
		end

		return m_Pointing(m_Facing(s_Room.origin + Vec3(p_Distance - s_Travel / 2, 0, 0), Vec3(1, 0, 0)))
	end, s_Travel
end

function EffectPreview:Stop()
	if self.m_Entity ~= nil then
		self.m_Entity:Destroy()
	end

	if self.m_Handle ~= nil then
		EffectManager:StopEffect(self.m_Handle)
	end

	if self.m_Play ~= nil then
		WebUpdater:AddUpdate('EffectPreviewEnded', { play = self.m_Play })
	end

	self.m_Entity = nil
	self.m_EntityData = nil
	self.m_Handle = nil
	self.m_Place = nil
	self.m_Play = nil
	self.m_View = nil
end

---Starts the effect at a transform. The game skips a short effect outside its own camera's view, so an effect in a
---preview away from the level is an entity of its own, without a cull distance.
function EffectPreview:_Start(p_Blueprint, p_Transform, p_Request)
	local s_Room = self.m_Rooms[p_Request.view]

	if s_Room ~= nil and s_Room.surface ~= nil then
		local s_Params = EffectParams()
		s_Params:SetFloat('EmitterParameter1', HIT_SPEED)
		self.m_Handle = EffectManager:PlayEffect(p_Blueprint, p_Transform, s_Params, false)

		return self.m_Handle ~= 0
	end

	-- The entity does not own its data.
	self.m_EntityData = EffectEntityData(p_Blueprint.object:Clone())
	self.m_EntityData.cullDistance = 0
	self.m_Entity = EntityManager:CreateEntity(self.m_EntityData, p_Transform)

	if self.m_Entity == nil then
		return false
	end

	self.m_Entity:Init(Realm.Realm_Client, true)
	self.m_Entity:FireEvent('Start')

	return true
end

---A preview of an effect: { id, effect, width, height, yaw, pitch, zoom, panX, panY, surface } or { id, close = true }.
---surface is a physics material, -1 for any, or nil for an empty room.
function EffectPreview:OnView(p_Json)
	local s_Request = json.decode(p_Json)
	local s_Room = self.m_Rooms[s_Request.id]

	if s_Request.close then
		Gameplay:ShowWhenLoaded(s_Request.id, nil)

		if s_Room ~= nil then
			if self.m_View == s_Request.id then
				self:Stop()
			end

			s_Room.preview:Close()
			self.m_Rooms[s_Request.id] = nil
		end

		return
	end

	if not Gameplay.m_IsLevelLoaded then
		WebUpdater:AddUpdate('EffectView', { id = s_Request.id, viewId = 0, message = 'Level unloaded' })
		Gameplay:ShowWhenLoaded(s_Request.id, function() self:OnView(p_Json) end)
		return
	end

	if s_Room == nil then
		local s_Used = {}

		for _, l_Room in pairs(self.m_Rooms) do
			s_Used[l_Room.index] = true
		end

		local s_Index = 1

		while s_Used[s_Index] do
			s_Index = s_Index + 1
		end

		s_Room = { index = s_Index, origin = Vec3(s_Index * ROOM_SPACING, ROOM_HEIGHT, ROOM_DISTANCE),
			preview = DocumentPreview.New() }
		self.m_Rooms[s_Request.id] = s_Room
	end

	s_Room.request = s_Request
	self:_Show(s_Room, true)
end

-- DocumentPreview frees its views of the level itself.
function EffectPreview:OnLevelDestroy()
	self:Stop()
	self.m_Rooms = {}
end

---{ effect, play = a number for this playback, where = 'weapon' | 'room', asset, view, transform, moving }, or
---{ stop = true }, or { textures = true } for the particle textures of the level. asset is the weapon and view the id of
---the preview of a room.
function EffectPreview:OnRequest(p_Json)
	local s_Request = json.decode(p_Json)

	if not Gameplay.m_IsLevelLoaded then
		WebUpdater:Reply(s_Request.id, { error = 'Level unloaded' })
		return
	end

	if s_Request.textures then
		WebUpdater:Reply(s_Request.id, { textures = m_LevelTextures() })
		return
	end

	self:Stop()

	if s_Request.stop then
		WebUpdater:Reply(s_Request.id, {})
		return
	end

	local s_Found = ResourceManager:FindInstanceByGuid(Guid(s_Request.effect.partition), Guid(s_Request.effect.instance))
	local s_Data = s_Found ~= nil and EffectBlueprint(s_Found).object or nil

	if s_Data == nil then
		WebUpdater:Reply(s_Request.id, { error = 'This effect is not loaded in the level.' })
		return
	end

	local s_Place, s_Travel = self:_Place(s_Request)

	if s_Place == nil then
		WebUpdater:Reply(s_Request.id, { error = s_Travel })
		return
	end

	local s_Typed = m_Typed(s_Data)

	if not self:_Start(EffectBlueprint(s_Found), s_Place(0), s_Request) then
		self:Stop()
		WebUpdater:Reply(s_Request.id, { error = 'The game could not play this effect.' })
		return
	end

	self.m_Play = s_Request.play
	self.m_View = s_Request.view
	self.m_Place = s_Place
	self.m_Travel = s_Request.moving and s_Travel or 0
	self.m_Time = 0
	self.m_Duration = m_Duration(s_Typed)
	WebUpdater:Reply(s_Request.id, { missing = m_MissingTextures(s_Typed), duration = self.m_Duration })
end

function EffectPreview:OnEngineUpdate(p_Delta)
	if self.m_Play == nil then
		return
	end

	self.m_Time = self.m_Time + p_Delta

	local s_Moving = self.m_Travel / SOURCE_SPEED

	if self.m_Time <= s_Moving or self.m_Entity ~= nil then
		local s_Transform = self.m_Place(math.min(self.m_Time * SOURCE_SPEED, self.m_Travel))

		if self.m_Entity ~= nil then
			SpatialEntity(self.m_Entity).transform = s_Transform
		else
			EffectManager:SetEffectTransform(self.m_Handle, s_Transform)
		end
	end

	-- A source that arrived stops, and its particles stay as long as they live.
	if self.m_Travel > 0 and self.m_Time > s_Moving and self.m_Duration == nil then
		if self.m_Entity ~= nil then
			self.m_Entity:FireEvent('Stop')
		else
			EffectManager:StopEffect(self.m_Handle)
		end

		self.m_Duration = s_Moving + 5
	end

	if self.m_Duration ~= nil and self.m_Time > math.max(self.m_Duration, s_Moving) then
		self:Stop()
	end
end

EffectPreview = EffectPreview()

return EffectPreview
