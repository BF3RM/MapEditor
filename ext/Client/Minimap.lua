---@class Minimap
---Makes the pictures of the minimap from the level as it is now (ext/Server/Minimaps.lua asks for them). Rays from above
---tell where the ground, the water and the objects are, and a camera that looks straight down takes photos in squares.
Minimap = class 'Minimap'

local CELLS = 1024
-- The rays go into blocks of 2 x 2 cells first, and into all cells only where a block differs from one beside it.
local BLOCKS = CELLS // 2
-- The rows of one message.
local ROWS = 16
local PHOTOS = 4
-- ClientUtils halves a capture.
local PHOTO_SIZE = 1024

-- The rays and the camera begin at TOP. From less than about 1000 m the game puts wrong pictures on parts of the ground that
-- are far from the player.
local TOP, BOTTOM = 2000, -500
-- The milliseconds of a frame that the rays get.
local RAY_TIME = 12
local RAYS_PER_CHECK = 32

-- The game loads the models and the ground of a new place while the view shows it.
local SETTLE_FRAMES = 20

local RAY_FLAGS = RayCastFlags.CheckDetailMesh | RayCastFlags.DontCheckRagdoll | RayCastFlags.DontCheckCharacter |
	RayCastFlags.DontCheckPhantoms

local MATERIALS = 'Materials/MaterialContainer'

-- The values of Rime's GroundCell.
local NONE, GROUND, ROAD, WATER, OBJECT = 0, 1, 2, 3, 4
-- Everything else moves, such as a vehicle.
local CLASSES = { TerrainPhysicsEntity = GROUND, WaterPhysicsEntity = WATER,
	StaticPhysicsEntity = OBJECT, GroupPhysicsEntity = OBJECT, BreakablePhysicsEntity = OBJECT }

-- Objects of these materials are rocks and plants.
local NATURE = { Stone = true, Grass = true, Foliage = true, Tree_Branch = true, Leafs = true }

-- The light of the level would make some squares brighter than others.
local PHOTO_SETTINGS = { nearPlane = 1, farPlane = 4000, skyEnable = false, fogEnable = false, sunFlareEnable = false,
	vignetteEnable = false, levelEnvironmentEnable = false }
local SUN, SKY = Vec3(2.5, 2.5, 2.5), Vec3(1, 1, 1)

local PNG = 'data:image/png;base64,'

function Minimap:__init()
	-- { id, frame, works = coroutines, view, done from 0 to 1 }
	self.m_Job = nil

	NetEvents:Subscribe('Minimaps:Scan', self, self.OnScan)
	NetEvents:Subscribe('Minimaps:Stop', self, self.Stop)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	Events:Subscribe('Level:Destroy', self, self.Stop)
end

---@param p_Frame table { x, z, size } the square of the level that the minimap shows
function Minimap:OnScan(p_Id, p_Frame, p_TakesPhotos)
	self:Stop()

	local s_Job = { id = p_Id, frame = p_Frame, done = 0 }
	s_Job.works = { coroutine.create(function() self:SendGround(s_Job, p_TakesPhotos and 0.5 or 1) end) }

	if p_TakesPhotos then
		table.insert(s_Job.works, coroutine.create(function() self:SendPhotos(s_Job, 0.5) end))
	end

	self.m_Job = s_Job
end

function Minimap:Stop()
	if self.m_Job ~= nil and self.m_Job.view ~= nil then
		ClientUtils:DestroyRenderTargetView(self.m_Job.view)
	end

	self.m_Job = nil
end

function Minimap:OnEngineUpdate()
	local s_Job = self.m_Job

	if s_Job == nil then
		return
	end

	local s_IsDone = true

	for _, l_Work in ipairs(s_Job.works) do
		if coroutine.status(l_Work) ~= 'dead' then
			local s_Ok, s_Error = coroutine.resume(l_Work)

			if not s_Ok then
				NetEvents:SendLocal('Minimaps:Failed', s_Job.id, tostring(s_Error))
				self:Stop()
				return
			end

			s_IsDone = s_IsDone and coroutine.status(l_Work) == 'dead'
		end
	end

	if s_IsDone then
		NetEvents:SendLocal('Minimaps:Scanned', s_Job.id)
		self:Stop()
	end
end

---The names of the materials by their numbers.
local function m_Materials()
	local s_Names = {}

	for i, l_Name in ipairs(MaterialContainerAsset(ResourceManager:SearchForDataContainer(MATERIALS)).materialNames) do
		s_Names[i - 1] = l_Name
	end

	return s_Names
end

---@return integer class, integer height in tenths of a metre
local function m_Cell(p_X, p_Z, p_Materials)
	local s_Hit = RaycastManager:Raycast(Vec3(p_X, TOP, p_Z), Vec3(p_X, BOTTOM, p_Z), RAY_FLAGS)
	local s_Class = s_Hit ~= nil and s_Hit.rigidBody ~= nil and CLASSES[s_Hit.rigidBody.typeInfo.name]

	if not s_Class then
		return NONE, 0
	end

	local s_Material = s_Hit.material ~= nil
		and p_Materials[MaterialContainerPair(s_Hit.material).physicsMaterialIndex & 0xFF] or ''

	-- Tarmac can also be on a bridge. Concrete is a road only on the ground.
	if s_Material:find('^Tarmac') or s_Class == GROUND and s_Material == 'Concrete' then
		s_Class = ROAD
	elseif s_Class == OBJECT and NATURE[s_Material] then
		s_Class = NONE
	end

	return s_Class, math.floor(s_Hit.position.y * 10)
end

---The blocks beside a block, with those at its corners.
local function m_Beside(p_Block)
	local s_Row, s_Column = p_Block // BLOCKS, p_Block % BLOCKS
	local s_Blocks = {}

	for l_Row = math.max(s_Row - 1, 0), math.min(s_Row + 1, BLOCKS - 1) do
		for l_Column = math.max(s_Column - 1, 0), math.min(s_Column + 1, BLOCKS - 1) do
			table.insert(s_Blocks, l_Row * BLOCKS + l_Column)
		end
	end

	return s_Blocks
end

---@param p_Share number the part of the whole work that this is
function Minimap:SendGround(p_Job, p_Share)
	local s_Frame = p_Job.frame
	local s_Size = s_Frame.size / CELLS
	local s_West, s_North = s_Frame.x - s_Frame.size / 2, s_Frame.z - s_Frame.size / 2
	local s_Materials = m_Materials()
	local s_Start = SharedUtils:GetTimeMS()
	local s_Rays = 0

	local function s_Trace(p_Row, p_Column)
		s_Rays = s_Rays + 1

		if s_Rays % RAYS_PER_CHECK == 0 and SharedUtils:GetTimeMS() - s_Start > RAY_TIME then
			coroutine.yield()
			s_Start = SharedUtils:GetTimeMS()
		end

		return m_Cell(s_West + (p_Column + 0.5) * s_Size, s_North + (p_Row + 0.5) * s_Size, s_Materials)
	end

	-- By the number of the block, from 0.
	local s_Classes, s_Heights = {}, {}

	for l_Block = 0, BLOCKS * BLOCKS - 1 do
		s_Classes[l_Block], s_Heights[l_Block] = s_Trace(l_Block // BLOCKS * 2, l_Block % BLOCKS * 2)

		if l_Block % (BLOCKS * ROWS) == 0 then
			p_Job.done = p_Job.done + p_Share * ROWS / BLOCKS * 0.7
		end
	end

	-- Block -> its four cells, for the blocks with several classes.
	local s_Cells = {}
	local s_Queue, s_IsQueued = {}, {}

	local function s_Add(p_Block)
		if not s_IsQueued[p_Block] then
			s_IsQueued[p_Block] = true
			table.insert(s_Queue, p_Block)
		end
	end

	for l_Block = 0, BLOCKS * BLOCKS - 1 do
		local s_Class = s_Classes[l_Block]

		if l_Block % BLOCKS > 0 and s_Classes[l_Block - 1] ~= s_Class then
			s_Add(l_Block - 1)
			s_Add(l_Block)
		end

		if l_Block >= BLOCKS and s_Classes[l_Block - BLOCKS] ~= s_Class then
			s_Add(l_Block - BLOCKS)
			s_Add(l_Block)
		end
	end

	local i = 1

	while s_Queue[i] ~= nil do
		local s_Block = s_Queue[i]
		local s_Row, s_Column = s_Block // BLOCKS * 2, s_Block % BLOCKS * 2
		local s_IsMixed = false
		local s_Own = { string.pack('<Bh', s_Classes[s_Block], s_Heights[s_Block]) }

		for l_Cell = 1, 3 do
			local s_Class, s_Height = s_Trace(s_Row + l_Cell // 2, s_Column + l_Cell % 2)
			s_IsMixed = s_IsMixed or s_Class ~= s_Classes[s_Block]
			table.insert(s_Own, string.pack('<Bh', s_Class, s_Height))
		end

		s_Cells[s_Block] = s_Own

		-- What is thinner than a block goes on beside it.
		if s_IsMixed then
			for _, l_Beside in ipairs(m_Beside(s_Block)) do
				s_Add(l_Beside)
			end
		end

		i = i + 1
	end

	local s_Rows = {}

	for l_Row = 0, CELLS - 1 do
		for l_Column = 0, BLOCKS - 1 do
			local s_Block = l_Row // 2 * BLOCKS + l_Column
			local s_Own = s_Cells[s_Block]

			if s_Own ~= nil then
				table.insert(s_Rows, s_Own[l_Row % 2 * 2 + 1] .. s_Own[l_Row % 2 * 2 + 2])
			else
				table.insert(s_Rows, string.pack('<Bh', s_Classes[s_Block], s_Heights[s_Block]):rep(2))
			end
		end

		if (l_Row + 1) % ROWS == 0 then
			p_Job.done = p_Job.done + p_Share * ROWS / CELLS * 0.3
			NetEvents:SendLocal('Minimaps:Ground', p_Job.id, table.concat(s_Rows), p_Job.done)
			s_Rows = {}
			coroutine.yield()
		end
	end
end

local function m_LightView(p_View)
	local s_Light = OutdoorLightData()
	s_Light.enable = true
	s_Light.sunColor = SUN
	s_Light.skyColor = SKY
	s_Light.groundColor = SKY
	s_Light.sunRotationX = 315
	s_Light.sunRotationY = 60
	s_Light.sunShadowHeightScale = 1

	local s_State = VisualEnvironmentState()
	s_State.visibility = 1
	s_State.outdoorLight = s_Light
	VisualEnvironmentManager:AddState(s_State, p_View)
end

function Minimap:SendPhotos(p_Job, p_Share)
	local s_Frame = p_Job.frame
	local s_Size = s_Frame.size / PHOTOS
	local s_View = ClientUtils:CreateRenderTargetView(PHOTO_SIZE, PHOTO_SIZE)
	p_Job.view = s_View
	m_LightView(s_View)

	for i = 0, PHOTOS * PHOTOS - 1 do
		local s_X = s_Frame.x - s_Frame.size / 2 + (i % PHOTOS + 0.5) * s_Size
		local s_Z = s_Frame.z - s_Frame.size / 2 + (i // PHOTOS + 0.5) * s_Size
		-- North is at the top.
		local s_Camera = LinearTransform(Vec3(1, 0, 0), Vec3(0, 0, -1), Vec3(0, 1, 0), Vec3(s_X, TOP, s_Z))

		local function s_Render()
			if not ClientUtils:UpdateRenderTargetView(s_View, s_Camera, 1, s_Size, 'lit', PHOTO_SETTINGS) then
				error('The game couldn\'t take a photo of the level.', 0)
			end

			coroutine.yield()
		end

		for _ = 1, SETTLE_FRAMES do
			s_Render()
		end

		local s_Key = 'minimap-' .. i
		ClientUtils:CaptureThumbnail(s_View, s_Key)
		local s_Url = ''

		while s_Url == '' do
			s_Render()
			s_Url = ClientUtils:GetCachedThumbnail(s_Key)
		end

		p_Job.done = p_Job.done + p_Share / (PHOTOS * PHOTOS)
		NetEvents:SendLocal('Minimaps:Photo', p_Job.id, s_Url:sub(#PNG + 1), p_Job.done)
	end
end

Minimap = Minimap()

return Minimap
