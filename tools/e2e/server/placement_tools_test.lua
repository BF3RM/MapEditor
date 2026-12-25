-- Offline test of ext/Client/PlacementTools.lua: the ground at many points, and the marks of the object painter.
--
--     lua5.4 tools/e2e/server/placement_tools_test.lua

local ROOT = (arg and arg[0] or ''):match('^(.*)/tools/e2e/server/') or '.'

local m_Meta = {}
m_Meta.__index = m_Meta
function Vec3(x, y, z) return setmetatable({ x = x, y = y, z = z }, m_Meta) end
function Vec4(...) return { ... } end
m_Meta.__add = function(a, b) return Vec3(a.x + b.x, a.y + b.y, a.z + b.z) end
m_Meta.__sub = function(a, b) return Vec3(a.x - b.x, a.y - b.y, a.z - b.z) end
m_Meta.__mul = function(a, f) return Vec3(a.x * f, a.y * f, a.z * f) end
function m_Meta:Cross(b)
	return Vec3(self.y * b.z - self.z * b.y, self.z * b.x - self.x * b.z, self.x * b.y - self.y * b.x)
end
function m_Meta:Normalize() return self * (1 / math.sqrt(self.x ^ 2 + self.y ^ 2 + self.z ^ 2)) end

function class(p_Name)
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function(p_Self)
		local s_Object = setmetatable({}, p_Self)
		s_Object:__init()
		return s_Object
	end })
end

local m_Rays, m_Reply, m_Lines, m_Failed = {}, nil, {}, false
-- The test hands over tables where the game has JSON.
json = { decode = function(p_Table) return p_Table end }
WebUpdater = { Reply = function(_, p_Id, p_Reply) m_Reply = { id = p_Id, reply = p_Reply } end }
LevelView = { DrawLine = function(_, p_From, p_To) table.insert(m_Lines, { p_From, p_To }) end }
-- A floor at height 0 that ends at x = 10.
RaycastManager = { Raycast = function(_, p_From, p_To)
	table.insert(m_Rays, { p_From, p_To })
	if p_From.x > 10 or p_From.y < 0 or p_To.y > 0 then return nil end
	return { position = Vec3(p_From.x, 0, p_From.z), normal = Vec3(0, 1, 0) }
end }

dofile(ROOT .. '/ext/Client/PlacementTools.lua')

local function Check(p_Name, p_Ok)
	print((p_Ok and 'PASS ' or 'FAIL ') .. p_Name)
	if not p_Ok then m_Failed = true end
end

local s_Up = { x = 0, y = 1, z = 0 }
PlacementTools:OnSurfacePoints({ id = 4, up = s_Up, reach = 5, points = {
	{ x = 1, y = 2, z = 3 }, { x = 11, y = 2, z = 3 }, { x = 1, y = 9, z = 3 }
} })
local s_Surfaces = m_Reply.reply.surfaces
Check('answers the request', m_Reply.id == 4 and #s_Surfaces == 3)
Check('casts from above the point to below it', m_Rays[1][1].y == 7 and m_Rays[1][2].y == -3)
Check('gives the point on the ground', s_Surfaces[1].position.y == 0 and s_Surfaces[1].normal.y == 1)
Check('says false where there is no ground', s_Surfaces[2] == false and s_Surfaces[3] == false)

local s_Many = {}
for i = 1, 5000 do s_Many[i] = { x = 0, y = 0, z = 0 } end
PlacementTools:OnSurfacePoints({ id = 5, up = s_Up, reach = 1, points = s_Many })
Check('limits the rays of one request', #m_Reply.reply.surfaces == 200)

local s_Mark = { trans = { x = 0, y = 0, z = 0 }, up = s_Up, forward = { x = 0, y = 0, z = 1 } }
local function Draw(p_Preview)
	PlacementTools:OnPreview(p_Preview)
	m_Lines = {}
	PlacementTools:OnDraw()
	return #m_Lines
end

local s_Ring = { center = { x = 1, y = 0, z = 1 }, normal = s_Up, radius = 3 }
Check('draws the ring', Draw({ ring = s_Ring, marks = {} }) == 32)
local s_Round = true
for _, l_Line in ipairs(m_Lines) do
	local s_Distance = math.sqrt((l_Line[2].x - 1) ^ 2 + (l_Line[2].z - 1) ^ 2)
	s_Round = s_Round and math.abs(s_Distance - 3) < 1e-6
end
Check('the ring has the radius of the brush', s_Round)
Check('adds marks', Draw({ marks = { s_Mark, s_Mark } }) == 4 and Draw({ marks = { s_Mark } }) == 6)
Check('takes the marks away', Draw({ marks = {}, clear = true }) == 0)
Check('draws the path', Draw({ marks = {}, clear = true, path = { s_Up, s_Up, s_Up } }) == 2)
Check('keeps the path while the brush moves', Draw({ ring = s_Ring, marks = {} }) == 34)
Draw({ ring = s_Ring, marks = { s_Mark }, path = { s_Up, s_Up } })
PlacementTools:OnLevelDestroy()
Check('forgets all with the level', Draw({ marks = {} }) == 0)

os.exit(m_Failed and 1 or 0)
