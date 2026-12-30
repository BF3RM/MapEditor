---@class Symbols
---Flat symbols that face the camera, for the objects of the level that have nothing to see in the game.
Symbols = class 'Symbols'

-- A shape is a list of triangles on a disc with radius 1, y up. The edges go from opaque to clear over this width,
-- because the engine does not smooth them.
local SOFT = 0.07
local DARK = Vec4(0, 0, 0, 0.62)
local BRIGHT = Vec4(1, 1, 1, 1)

---Adds a filled shape without dents. The corners { x, y } go counterclockwise.
local function Fill(p_Shape, p_Corners, p_Color)
	local s_Count = #p_Corners
	local s_Clear = Vec4(p_Color.x, p_Color.y, p_Color.z, 0)
	local s_Inner, s_Outer = {}, {}

	for i, l_Corner in ipairs(p_Corners) do
		local s_Before, s_After = p_Corners[(i - 2) % s_Count + 1], p_Corners[i % s_Count + 1]
		local s_Point = Vec3(l_Corner[1], -l_Corner[2], 0)
		-- The directions away from the two sides that meet here.
		local s_Out1 = Vec3(l_Corner[2] - s_Before[2], l_Corner[1] - s_Before[1], 0):Normalize()
		local s_Out2 = Vec3(s_After[2] - l_Corner[2], s_After[1] - l_Corner[1], 0):Normalize()
		local s_Out = s_Out1 + s_Out2
		s_Inner[i] = DebugVertex(s_Point, p_Color)
		s_Outer[i] = DebugVertex(s_Point + s_Out * (2 * SOFT / math.max(0.5, s_Out:Dot(s_Out))), s_Clear)
	end

	local function Triangle(...)
		for _, l_Vertex in ipairs({ ... }) do
			table.insert(p_Shape, l_Vertex)
		end
	end

	for i = 1, s_Count do
		local s_Next = i % s_Count + 1
		Triangle(s_Inner[i], s_Outer[i], s_Outer[s_Next])
		Triangle(s_Inner[i], s_Outer[s_Next], s_Inner[s_Next])

		if i > 2 then
			Triangle(s_Inner[1], s_Inner[i - 1], s_Inner[i])
		end
	end
end

local function Circle(p_Shape, p_X, p_Y, p_Radius, p_Color)
	local s_Corners = {}
	local s_Count = p_Radius > 0.5 and 18 or 9

	for i = 1, s_Count do
		local s_Angle = 2 * math.pi * i / s_Count
		s_Corners[i] = { p_X + p_Radius * math.cos(s_Angle), p_Y + p_Radius * math.sin(s_Angle) }
	end

	Fill(p_Shape, s_Corners, p_Color or BRIGHT)
end

local function Line(p_Shape, p_X1, p_Y1, p_X2, p_Y2, p_Width)
	local s_X, s_Y = p_X2 - p_X1, p_Y2 - p_Y1
	local s_Part = p_Width / 2 / math.sqrt(s_X * s_X + s_Y * s_Y)
	s_X, s_Y = s_X * s_Part, s_Y * s_Part
	Fill(p_Shape, { { p_X1 + s_Y, p_Y1 - s_X }, { p_X2 + s_Y, p_Y2 - s_X }, { p_X2 - s_Y, p_Y2 + s_X },
		{ p_X1 - s_Y, p_Y1 + s_X } }, BRIGHT)
end

local GAME, LIGHT, AIR, SPACE, REST = Vec4(0.55, 0.9, 0.6, 1), Vec4(1.0, 0.83, 0.4, 1), Vec4(0.55, 0.78, 1.0, 1),
	Vec4(0.8, 0.7, 1.0, 1), Vec4(0.8, 0.82, 0.85, 1)

-- height is how far the symbol floats above an object that stands on the ground. looks is set when its direction
-- matters. scenery is a kind that a level of the game has hundreds of.
local KINDS = {
	Start = { color = GAME, height = 1.3, looks = true, draw = function(p_Shape)
		Circle(p_Shape, 0, 0.36, 0.2)
		Fill(p_Shape, { { -0.4, -0.56 }, { 0.4, -0.56 }, { 0.4, -0.2 }, { 0.32, -0.02 }, { 0.18, 0.06 }, { -0.18, 0.06 },
			{ -0.32, -0.02 }, { -0.4, -0.2 } }, BRIGHT)
	end },
	Vehicle = { color = GAME, height = 1.3, looks = true, draw = function(p_Shape)
		Fill(p_Shape, { { -0.62, -0.2 }, { 0.62, -0.2 }, { 0.62, 0.06 }, { 0.3, 0.12 }, { -0.62, 0.12 } }, BRIGHT)
		Fill(p_Shape, { { -0.5, 0.08 }, { 0.3, 0.08 }, { 0.08, 0.42 }, { -0.5, 0.42 } }, BRIGHT)

		for _, l_X in ipairs({ -0.34, 0.34 }) do
			Circle(p_Shape, l_X, -0.24, 0.24, DARK)
			Circle(p_Shape, l_X, -0.24, 0.15)
		end
	end },
	Flag = { color = GAME, height = 1.3, draw = function(p_Shape)
		Line(p_Shape, -0.32, -0.6, -0.32, 0.6, 0.11)
		Fill(p_Shape, { { -0.3, 0 }, { 0.5, 0.28 }, { -0.3, 0.56 } }, BRIGHT)
	end },
	Light = { color = LIGHT, scenery = true, draw = function(p_Shape)
		Circle(p_Shape, 0, 0.17, 0.36)
		Fill(p_Shape, { { -0.16, -0.32 }, { 0.16, -0.32 }, { 0.22, -0.1 }, { -0.22, -0.1 } }, BRIGHT)
		Line(p_Shape, -0.15, -0.5, 0.15, -0.5, 0.1)
	end },
	Sound = { color = AIR, scenery = true, draw = function(p_Shape)
		Fill(p_Shape, { { -0.6, -0.17 }, { -0.36, -0.17 }, { -0.36, 0.17 }, { -0.6, 0.17 } }, BRIGHT)
		Fill(p_Shape, { { -0.38, -0.17 }, { -0.06, -0.44 }, { -0.06, 0.44 }, { -0.38, 0.17 } }, BRIGHT)

		for l_Ring = 1, 2 do
			local s_Radius = 0.06 + 0.23 * l_Ring

			for i = -1, 1 do
				local s_A, s_B = (i - 0.5) * 0.6, (i + 0.5) * 0.6
				Line(p_Shape, s_Radius * math.cos(s_A), s_Radius * math.sin(s_A), s_Radius * math.cos(s_B),
					s_Radius * math.sin(s_B), 0.1)
			end
		end
	end },
	Effect = { color = AIR, scenery = true, draw = function(p_Shape)
		for _, l_Star in ipairs({ { -0.12, -0.08, 0.52 }, { 0.42, 0.42, 0.24 } }) do
			local x, y, s_Long, s_Thin = l_Star[1], l_Star[2], l_Star[3], l_Star[3] * 0.24
			Fill(p_Shape, { { x, y - s_Long }, { x + s_Thin, y }, { x, y + s_Long }, { x - s_Thin, y } }, BRIGHT)
			Fill(p_Shape, { { x, y - s_Thin }, { x + s_Long, y }, { x, y + s_Thin }, { x - s_Long, y } }, BRIGHT)
		end
	end },
	Camera = { color = SPACE, looks = true, looksBack = true, draw = function(p_Shape)
		Fill(p_Shape, { { -0.6, -0.3 }, { 0.18, -0.3 }, { 0.18, 0.3 }, { -0.6, 0.3 } }, BRIGHT)
		Fill(p_Shape, { { 0.26, -0.1 }, { 0.6, -0.3 }, { 0.6, 0.3 }, { 0.26, 0.1 } }, BRIGHT)
	end },
	Area = { color = SPACE, draw = function(p_Shape)
		for _, l_X in ipairs({ -1, 1 }) do
			for _, l_Y in ipairs({ -1, 1 }) do
				Line(p_Shape, l_X * 0.52, l_Y * 0.46, l_X * 0.18, l_Y * 0.46, 0.13)
				Line(p_Shape, l_X * 0.46, l_Y * 0.52, l_X * 0.46, l_Y * 0.18, 0.13)
			end
		end
	end },
	Logic = { color = REST, scenery = true, draw = function(p_Shape)
		Line(p_Shape, -0.4, 0, 0.36, 0.36, 0.1)
		Line(p_Shape, -0.4, 0, 0.36, -0.36, 0.1)

		for _, l_Point in ipairs({ { -0.4, 0 }, { 0.36, 0.36 }, { 0.36, -0.36 } }) do
			Circle(p_Shape, l_Point[1], l_Point[2], 0.18)
		end
	end },
	Other = { color = REST, height = 1.3, draw = function(p_Shape)
		Fill(p_Shape, { { 0, -0.5 }, { 0.5, 0 }, { 0, 0.5 }, { -0.5, 0 } }, BRIGHT)
	end },
}

for _, l_Kind in pairs(KINDS) do
	local s_Vertices = {}
	Circle(s_Vertices, 0, 0, 1 - SOFT, DARK)
	l_Kind.draw(s_Vertices)
	l_Kind.shape = DebugShape(s_Vertices)
	l_Kind.weak = Vec4(l_Kind.color.x, l_Kind.color.y, l_Kind.color.z, 0.35)
end

local s_Dot = {}
Circle(s_Dot, 0, 0, 1 - SOFT, DARK)
Circle(s_Dot, 0, 0, 0.7)
Symbols.DOT = DebugShape(s_Dot)

-- The kind of an entity by the name of its data. The kinds with alone often belong to something else, like the sound of
-- an engine or the start position of a base, so they need an object with nothing else.
local ENTITY_KINDS = {
	{ '^VehicleSpawn', 'Vehicle' },
	{ 'Spawn%a*Data$', 'Start', alone = true },
	{ 'LightEntityData$', 'Light' },
	{ '^EffectEntityData$', 'Effect' },
	{ '^CapturePointEntityData$', 'Flag' },
	{ '^ObjectiveEntityData$', 'Flag' },
	{ 'CameraEntityData$', 'Camera', alone = true },
	{ '^Sound', 'Sound', alone = true },
	{ 'Area', 'Area', alone = true },
}

-- The kind of an object by the name of its blueprint. The first four are objects of a new map.
local NAME_KINDS = {
	{ Placeholders.START_POSITION, 'Start' },
	{ '^levels/editormap/%w+/base_', 'Flag' },
	{ '^levels/editormap/%w+/flag_', 'Flag' },
	{ '^levels/editormap/%w+/.*_station_%a$', 'Flag' },
	{ 'flagconquest', 'Flag' },
}

local function Match(p_List, p_Name)
	for _, l_Entry in ipairs(p_List) do
		if p_Name:find(l_Entry[1]) then
			return l_Entry
		end
	end
end

function Symbols:__init()
	Events:Subscribe('Level:Destroy', self, self.ResetVars)
	NetEvents:Subscribe('BuildTest:Status', function(p_Status) self.m_IsTestBuild = p_Status.canReturn end)
	self:ResetVars()
end

function Symbols:ResetVars()
	-- The objects with symbols, by guid: { object, transform, [1..n] symbols }. m_Scenery are the lights, sounds and
	-- effects of the level.
	self.m_Objects = {}
	self.m_Scenery = {}
	self.m_NextRay = 0
end

-- The entities of an object with their places in it: { type, transform }. For a prefab from its data, because this realm
-- gets the entities that the server creates later, and sometimes for another object with the same blueprint.
local function EntitiesOf(p_GameObject, p_Blueprint)
	local s_Entities = {}

	if p_Blueprint:Is('PrefabBlueprint') then
		for _, l_Data in pairs(PrefabBlueprint(p_Blueprint).objects) do
			if l_Data ~= nil then
				local s_Transform = l_Data:Is('SpatialEntityData') and SpatialEntityData(l_Data).transform or
					l_Data:Is('ReferenceObjectData') and ReferenceObjectData(l_Data).blueprintTransform or nil
				table.insert(s_Entities, { l_Data.typeInfo.name, s_Transform and s_Transform:Clone() })
			end
		end
	else
		for _, l_Entity in pairs(p_GameObject.gameEntities) do
			table.insert(s_Entities, { l_Entity.initiatorRef and l_Entity.initiatorRef.typeName or '', l_Entity.transform })
		end
	end

	return s_Entities
end

local function IsPartOfVehicle(p_GameObject)
	while p_GameObject do
		if p_GameObject.blueprintCtrRef.typeName == 'VehicleBlueprint' then
			return true
		end

		p_GameObject = p_GameObject.parentData.guid and GameObjectManager:GetGameObject(p_GameObject.parentData.guid)
	end
end

---Finds the symbols of an object that was built or placed.
---@param p_GameObject GameObject
---@param p_Blueprint Blueprint
function Symbols:Add(p_GameObject, p_Blueprint)
	local s_Guid = tostring(p_GameObject.guid)
	local s_Type = p_GameObject.blueprintCtrRef.typeName
	local s_Entry = { object = p_GameObject }
	self.m_Objects[s_Guid], self.m_Scenery[s_Guid] = nil, nil

	-- A click on a symbol of a world part would select everything in it.
	if s_Type == 'WorldPartData' or s_Type == 'SubWorldData' or IsPartOfVehicle(p_GameObject) then
		return
	end

	local function Insert(p_Kind, p_Local)
		for _, l_Symbol in ipairs(s_Entry) do
			-- A lamp often has two lights at one place.
			if l_Symbol.kind == KINDS[p_Kind] and (not p_Local or not l_Symbol.place or
				(l_Symbol.place.trans - p_Local.trans).magnitude < 0.5) then
				return
			end
		end

		table.insert(s_Entry, { kind = KINDS[p_Kind], place = p_Local, guid = s_Guid })
	end

	local s_NameMatch = Match(NAME_KINDS, tostring(p_GameObject.name):lower())

	if s_NameMatch then
		Insert(s_NameMatch[2])
	elseif s_Type == 'LogicPrefabBlueprint' then
		Insert('Logic')
	else
		local s_IsAlone = #p_GameObject.children == 0 and p_Blueprint:Is('PrefabBlueprint')
		local s_Alone = {}

		for _, l_Entity in ipairs(EntitiesOf(p_GameObject, p_Blueprint)) do
			local s_Match = Match(ENTITY_KINDS, l_Entity[1])
			s_IsAlone = s_IsAlone and not l_Entity[1]:find('Model')

			if s_Match and s_Match.alone then
				table.insert(s_Alone, { s_Match[2], l_Entity[2] })
			elseif s_Match then
				Insert(s_Match[2], l_Entity[2])
			end
		end

		if s_IsAlone and s_Entry[1] == nil then
			for _, l_Found in ipairs(s_Alone) do
				Insert(l_Found[1], l_Found[2])
			end
		end

		if s_Entry[1] == nil and (s_IsAlone or p_GameObject.isPlaceholder) then
			Insert(p_GameObject.isPlaceholder and 'Other' or 'Logic')
		end
	end

	if s_Entry[1] ~= nil then
		local s_IsScenery = s_Entry[1].kind.scenery and p_GameObject.origin == GameObjectOriginType.Vanilla
		self[s_IsScenery and 'm_Scenery' or 'm_Objects'][s_Guid] = s_Entry
	end
end

---Works out where the symbols of an object are in the world, after it moved.
local function Place(p_Entry)
	p_Entry.transform = p_Entry.object.transform

	for _, l_Symbol in ipairs(p_Entry) do
		local s_World = l_Symbol.place and ToWorld(l_Symbol.place, p_Entry.transform) or p_Entry.transform
		l_Symbol.world = s_World
		l_Symbol.x, l_Symbol.y, l_Symbol.z = s_World.trans.x, s_World.trans.y + (l_Symbol.kind.height or 0), s_World.trans.z
	end
end

---The symbols that a camera shows, the nearest last.
---@param p_Eye table a camera of LevelView.m_Eyes
---@param p_Overlays table the settings of the Overlays menu
---@return table[]
function Symbols:Collect(p_Eye, p_Overlays)
	local s_Farthest = p_Overlays.maxDistance > 0 and p_Overlays.maxDistance or math.huge
	local s_Shown = {}

	for _, l_Objects in ipairs(p_Overlays.scenery and { self.m_Objects, self.m_Scenery } or { self.m_Objects }) do
		for l_Guid, l_Entry in pairs(l_Objects) do
			local s_Object = l_Entry.object

			if GameObjectManager.m_GameObjects[l_Guid] ~= s_Object then
				l_Objects[l_Guid] = nil
			elseif not s_Object.isDeleted and s_Object.isEnabled ~= false then
				if not rawequal(l_Entry.transform, s_Object.transform) then
					Place(l_Entry)
				end

				for _, l_Symbol in ipairs(l_Entry) do
					l_Symbol.column, l_Symbol.row, l_Symbol.depth = LevelView:ToScreen(p_Eye, l_Symbol)

					if l_Symbol.depth and l_Symbol.depth <= s_Farthest and
						LevelView:GetRoom(p_Eye, l_Symbol.column, l_Symbol.row) > 0 then
						s_Shown[#s_Shown + 1] = l_Symbol
					end
				end
			end
		end
	end

	table.sort(s_Shown, function(a, b) return a.depth > b.depth end)

	return s_Shown
end

---The radius of a symbol in pixels. It stays between two sizes and gets smaller at the edges of the view and of a menu.
local function RadiusOf(p_Symbol, p_Eye)
	local s_Size = LevelView.m_Views and 0.018 or math.max(0.017, math.min(0.036, 0.4 / p_Symbol.depth))

	return math.min(s_Size * LevelView.m_Eye.middleY, LevelView:GetRoom(p_Eye, p_Symbol.column, p_Symbol.row))
end

-- How many symbols a frame looks for a wall in front of.
local RAYS = 4
local RAY_FLAGS = RayCastFlags.DontCheckWater | RayCastFlags.DontCheckCharacter | RayCastFlags.DontCheckRagdoll

---Finds out for a few symbols whether something is between them and the player's camera.
---@param p_Shown table[]
function Symbols:FindHidden(p_Shown)
	local s_Eye = LevelView.m_Eye.camera.trans

	for _ = 1, math.min(RAYS, #p_Shown) do
		self.m_NextRay = self.m_NextRay % #p_Shown + 1
		local s_Symbol = p_Shown[self.m_NextRay]
		local s_Point = Vec3(s_Symbol.x, s_Symbol.y, s_Symbol.z)
		local s_Hit = RaycastManager:Raycast(s_Eye, s_Point, RAY_FLAGS)
		s_Symbol.hidden = s_Hit ~= nil and (s_Hit.position - s_Point).magnitude > 0.5
	end
end

---Draws an arrow on the ground in the direction in which an object looks. A camera looks along its negative forward axis.
local function DrawDirection(p_World, p_IsBack, p_Color)
	local s_Forward = p_IsBack and p_World.forward * -1 or p_World.forward
	local s_Tip = p_World.trans + s_Forward * 1.4
	local s_Back, s_Side = s_Forward * 0.35, p_World.left * 0.25
	LevelView:DrawLine(p_World.trans, s_Tip, p_Color)
	LevelView:DrawLine(s_Tip, s_Tip - s_Back + s_Side, p_Color)
	LevelView:DrawLine(s_Tip, s_Tip - s_Back - s_Side, p_Color)
end

---Draws the symbols of a frame.
---@param p_Overlays table the settings of the Overlays menu
---@param p_GetColor function gives the color of a selected or hovered guid, or nil
function Symbols:OnDraw(p_Overlays, p_GetColor)
	if self.m_IsTestBuild then
		return
	end

	-- DrawLine draws in every view itself.
	local s_Arrows = {}

	for _, l_Eye in ipairs(LevelView.m_Eyes) do
		local s_Shown = self:Collect(l_Eye, p_Overlays)

		if not LevelView.m_Views then
			self:FindHidden(s_Shown)
		end

		for _, l_Symbol in ipairs(s_Shown) do
			local s_Kind = l_Symbol.kind
			local s_Marked = p_GetColor(l_Symbol.guid)
			local s_IsWeak = l_Symbol.hidden and not LevelView.m_Views
			local s_Color = s_Marked or s_IsWeak and s_Kind.weak or s_Kind.color
			DebugRenderer:DrawShape(s_Kind.shape, l_Symbol.column, l_Symbol.row, RadiusOf(l_Symbol, l_Eye), s_Color)

			if s_Kind.looks and s_Marked then
				s_Arrows[l_Symbol] = s_Marked
			end
		end
	end

	for l_Symbol, l_Color in pairs(s_Arrows) do
		DrawDirection(l_Symbol.world, l_Symbol.kind.looksBack, l_Color)
	end
end

---The object of the front symbol at a pixel of the window.
---@param p_Eye table the camera of LevelView.m_Eyes that shows the pixel
---@param p_Overlays table the settings of the Overlays menu
---@return string|nil guid
function Symbols:Pick(p_Eye, p_X, p_Y, p_Overlays)
	if self.m_IsTestBuild then
		return
	end

	local s_Shown = self:Collect(p_Eye, p_Overlays)

	for i = #s_Shown, 1, -1 do
		local s_Symbol = s_Shown[i]
		local s_X, s_Y, s_Radius = s_Symbol.column - p_X, s_Symbol.row - p_Y, RadiusOf(s_Symbol, p_Eye)

		if s_X * s_X + s_Y * s_Y <= s_Radius * s_Radius then
			return s_Symbol.guid
		end
	end
end

Symbols = Symbols()

return Symbols
