-- What the authors see of each other: selections and cameras. Runs the real client and server scripts for three players and
-- passes their messages on. Run from the repo root: lua5.4 <this file>
local m_Vec = {}
m_Vec.__index = m_Vec
function Vec3(p_X, p_Y, p_Z) return setmetatable({ x = p_X, y = p_Y, z = p_Z }, m_Vec) end
m_Vec.__add = function(a, b) return Vec3(a.x + b.x, a.y + b.y, a.z + b.z) end
m_Vec.__sub = function(a, b) return Vec3(a.x - b.x, a.y - b.y, a.z - b.z) end
m_Vec.__mul = function(a, n) return Vec3(a.x * n, a.y * n, a.z * n) end
function m_Vec:Distance(b) return math.sqrt((self.x - b.x) ^ 2 + (self.y - b.y) ^ 2 + (self.z - b.z) ^ 2) end
function Vec4(...) return { ... } end

local function Camera(p_X, p_Forward)
	return { left = Vec3(1, 0, 0), up = Vec3(0, 1, 0), forward = p_Forward or Vec3(0, 0, 1), trans = Vec3(p_X, 0, 0), Clone = function(self) return self end }
end

-- One script VM per player and one for the server, connected by NetEvents.
local m_Players = {}
local m_Server = { events = {}, net = {} }
local m_Sent = {}
local m_Right = 1000

local function Listener(p_List)
	return function(_, p_Event, p_Context, p_Method)
		p_List[p_Event] = p_Method and function(...) p_Method(p_Context, ...) end or p_Context
	end
end

local function Load(p_File, p_Env) assert(loadfile(p_File, 't', setmetatable(p_Env, { __index = _G })))() end

Load('ext/Server/OtherAuthors.lua', {
	Events = { Subscribe = Listener(m_Server.events) },
	PlayerManager = { GetPlayerByName = function(_, p_Name) return m_Players[p_Name] end },
	NetEvents = {
		Subscribe = Listener(m_Server.net),
		SendToLocal = function(_, p_Event, p_Player, ...) p_Player.net[p_Event](...) end,
	},
})

local function Join(p_Name, p_Id)
	local s_Player = { name = p_Name, id = p_Id, net = {}, events = {}, selection = {}, isOpen = true, camera = Camera(p_Id * 10) }
	m_Players[p_Name] = s_Player
	local s_Env = {
		class = function(p_Class)
			local s_Class = {}
			s_Class.__index = s_Class
			s_Player.env[p_Class] = setmetatable(s_Class, { __call = function()
				local s_Instance = setmetatable({}, s_Class)
				s_Instance:__init()
				return s_Instance
			end })
			return s_Class
		end,
		Events = { Subscribe = Listener(s_Player.events) },
		NetEvents = {
			Subscribe = Listener(s_Player.net),
			SendLocal = function(_, p_Event, ...)
				m_Sent[p_Event] = (m_Sent[p_Event] or 0) + 1
				m_Server.net[p_Event](s_Player, ...)
			end,
		},
		ClientUtils = { GetCameraTransform = function() return s_Player.camera end },
		GameObjectManager = { GetGameObject = function(_, p_Guid) return p_Guid end },
		DebugRenderer = { DrawText2D = function(_, p_X, _, p_Text) s_Player.textX = p_X; table.insert(s_Player.drawn, p_Text) end },
		LevelView = {
			m_Eye = s_Player.camera.trans, m_Eyes = { {} },
			ToScreen = function() return 100, 100 end,
			-- The Level panel ends at m_Right.
			GetRoom = function(_, _, p_X) return m_Right - p_X end,
			DrawLine = function(_, _, p_To) s_Player.lines = s_Player.lines + 1; s_Player.lastLine = p_To end,
		},
	}
	s_Player.env = s_Env
	Load('ext/Client/OtherAuthors.lua', s_Env)
	return s_Player
end

local function Run(p_Seconds)
	for _ = 1, p_Seconds * 60 do
		for _, l_Name in ipairs({ 'Ann', 'Bob', 'Cid' }) do
			local s_Player = m_Players[l_Name]
			if s_Player then s_Player.env.OtherAuthors:OnUpdate(1 / 60, s_Player.isOpen, s_Player.selection) end
		end
	end
end

-- What a player sees, as "object color" and names of cameras.
local function Seen(p_Player)
	p_Player.drawn, p_Player.lines, p_Player.colors = {}, 0, {}
	p_Player.env.OtherAuthors:OnDraw(p_Player.selection, function(p_Object, p_Color)
		table.insert(p_Player.drawn, p_Object)
		p_Player.colors[p_Object] = p_Color
	end)
	table.sort(p_Player.drawn)
	return table.concat(p_Player.drawn, ' ')
end

local m_Failed = 0
local function Check(p_Name, p_Ok, p_Got)
	print((p_Ok and 'ok   ' or 'FAIL ') .. p_Name .. (p_Ok and '' or ' got: ' .. tostring(p_Got)))
	if not p_Ok then m_Failed = m_Failed + 1 end
end
local function Sees(p_Name, p_Player, p_Expected)
	local s_Seen = Seen(p_Player)
	Check(p_Name, s_Seen == p_Expected, s_Seen)
end

local s_Ann, s_Bob = Join('Ann', 1), Join('Bob', 2)
s_Ann.selection = { rock = true }
Run(1)
Sees('Bob sees the selection and the camera of Ann', s_Bob, 'Ann rock')
Sees('Ann sees the camera of Bob and not her own things', s_Ann, 'Bob')
Check('a camera looks along the back of its transform', s_Ann.lastLine.z < 0)
Check('the name is on the right of the camera', s_Ann.textX > 100, s_Ann.textX)
m_Right = 120
Sees('a name without room there is still drawn', s_Ann, 'Bob')
Check('on the left', s_Ann.textX < 100, s_Ann.textX)
m_Right = 90
Sees('a name that does not fit in the Level panel is not drawn', s_Ann, '')
Check('its camera is', s_Ann.lines > 0)
m_Right = 1000

s_Bob.selection = { rock = true, tree = true }
Run(1)
Sees('Bob keeps the colour of his own selection', s_Bob, 'Ann')

m_Sent = {}
Run(2)
Check('nothing is sent while nothing changes', next(m_Sent) == nil)
for i = 1, 60 do
	s_Ann.camera = Camera(10 + i)
	Run(1 / 60)
end
Check('a moving camera is sent about 10 times a second', m_Sent['OtherAuthors:Camera'] <= 11 and not m_Sent['OtherAuthors:Selection'])

local s_Cid = Join('Cid', 3)
Run(1)
Sees('who joins later gets what was selected before', s_Cid, 'Ann Bob rock rock tree')
Check('each author has a colour', s_Cid.env.OtherAuthors.m_Authors[1].color ~= s_Cid.env.OtherAuthors.m_Authors[2].color)

s_Ann.isOpen = false
Run(1)
Sees('an author who plays is gone', s_Cid, 'Bob rock tree')
s_Ann.isOpen = true
s_Ann.selection = {}
Run(1)
Sees('and comes back', s_Cid, 'Ann Bob rock tree')
Sees('and sees the others again', s_Ann, 'Bob Cid rock tree')

m_Players.Bob = nil
m_Server.events['Player:Left'](s_Bob)
Sees('an author who left is gone', s_Cid, 'Ann')

for _, l_Events in ipairs({ m_Server.events, s_Ann.events, s_Cid.events }) do l_Events['Level:Destroy']() end
Sees('nothing is left after a level change', s_Cid, '')
Run(1)
Sees('until the editors open again', s_Cid, 'Ann')

os.exit(m_Failed == 0 and 0 or 1)
