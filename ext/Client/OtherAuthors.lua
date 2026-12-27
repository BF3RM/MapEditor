---@class OtherAuthors
---Shows what the other authors selected and where their cameras are, each author in one colour.
OtherAuthors = class 'OtherAuthors'

-- How often this editor sends its own camera and selection, in seconds, and only what changed.
local SEND_TIME = 0.1
-- The most selected objects that are sent.
local MAX_SELECTION = 100
-- Pixels of a letter of a name.
local LETTER_WIDTH = 8

-- Not the orange and white of the own selection and highlight.
local COLORS = {
	Vec4(0.2, 0.75, 1.0, 1), Vec4(0.95, 0.35, 0.85, 1), Vec4(0.45, 0.95, 0.4, 1),
	Vec4(0.7, 0.55, 1.0, 1), Vec4(1.0, 0.9, 0.3, 1), Vec4(0.3, 0.95, 0.85, 1),
}

function OtherAuthors:__init()
	NetEvents:Subscribe('OtherAuthors:Set', self, self.OnSet)
	NetEvents:Subscribe('OtherAuthors:Remove', self, self.OnRemove)
	Events:Subscribe('Level:Destroy', self, self.ResetVars)
	self:ResetVars()
end

function OtherAuthors:ResetVars()
	-- By player id: { name, color, selection, camera }
	self.m_Authors = {}
	self.m_IsOpen = false
	self.m_SentSelection = nil
	self.m_SentCamera = nil
	self.m_Wait = 0
end

---@param p_Field string 'selection' (guids) or 'camera' (LinearTransform)
function OtherAuthors:OnSet(p_Id, p_Name, p_Field, p_Value)
	-- Sent before the server knew that this editor closed.
	if not self.m_IsOpen then
		return
	end

	local s_Author = self.m_Authors[p_Id] or { name = p_Name, color = COLORS[p_Id % #COLORS + 1], selection = {} }
	s_Author[p_Field] = p_Value
	self.m_Authors[p_Id] = s_Author
end

function OtherAuthors:OnRemove(p_Id)
	self.m_Authors[p_Id] = nil
end

local function IsSameView(p_A, p_B)
	return p_A.trans:Distance(p_B.trans) < 0.01 and p_A.forward:Distance(p_B.forward) < 0.002 and p_A.up:Distance(p_B.up) < 0.002
end

---Sends what changed to the other authors.
---@param p_IsOpen boolean whether the editor is open
---@param p_Selection table<string, boolean> the selected guids, a new table after each change
function OtherAuthors:OnUpdate(p_Delta, p_IsOpen, p_Selection)
	if not p_IsOpen then
		if self.m_IsOpen then
			-- The server sends everything again when the editor opens.
			self:ResetVars()
			NetEvents:SendLocal('OtherAuthors:Close')
		end

		return
	end

	self.m_IsOpen = true
	self.m_Wait = self.m_Wait - p_Delta

	if self.m_Wait > 0 then
		return
	end

	self.m_Wait = SEND_TIME

	if self.m_SentSelection ~= p_Selection then
		local s_Guids = {}

		for l_Guid, _ in pairs(p_Selection) do
			if #s_Guids < MAX_SELECTION then
				table.insert(s_Guids, l_Guid)
			end
		end

		self.m_SentSelection = p_Selection
		NetEvents:SendLocal('OtherAuthors:Selection', s_Guids)
	end

	local s_Camera = ClientUtils:GetCameraTransform()

	if s_Camera ~= nil and (self.m_SentCamera == nil or not IsSameView(self.m_SentCamera, s_Camera)) then
		self.m_SentCamera = s_Camera:Clone()
		NetEvents:SendLocal('OtherAuthors:Camera', self.m_SentCamera)
	end
end

---Draws a camera as a pyramid that opens in the direction in which it looks, with the name of the author.
local function DrawCamera(p_Author)
	local s_Camera = p_Author.camera
	local s_Eye = LevelView.m_Eye
	local s_Distance = s_Camera.trans:Distance(Vec3(s_Eye.x, s_Eye.y, s_Eye.z))

	-- Both look from the same place, for example after a click on the same object in the Outliner.
	if s_Distance < 1 then
		return
	end

	-- It stays visible from far away.
	local s_Size = math.max(0.5, s_Distance * 0.03)
	local s_Left, s_Up = s_Camera.left * (s_Size * 0.8), s_Camera.up * (s_Size * 0.45)
	-- A camera looks along the back of its transform.
	local s_Middle = s_Camera.trans - s_Camera.forward * s_Size
	local s_Corners = { s_Middle + s_Left + s_Up, s_Middle - s_Left + s_Up, s_Middle - s_Left - s_Up, s_Middle + s_Left - s_Up }

	for l_Index, l_Corner in ipairs(s_Corners) do
		LevelView:DrawLine(s_Camera.trans, l_Corner, p_Author.color)
		LevelView:DrawLine(l_Corner, s_Corners[l_Index % 4 + 1], p_Author.color)
	end

	for _, l_Eye in ipairs(LevelView.m_Eyes) do
		local s_X, s_Y = LevelView:ToScreen(l_Eye, s_Camera.trans)

		if s_X ~= nil then
			local s_Width = #p_Author.name * LETTER_WIDTH

			-- The game draws text over the page, so the name goes to the side where it covers no menu and no other panel.
			for _, l_Start in ipairs({ s_X + 10, s_X - 10 - s_Width }) do
				if math.min(LevelView:GetRoom(l_Eye, l_Start, s_Y), LevelView:GetRoom(l_Eye, l_Start + s_Width, s_Y)) >= LETTER_WIDTH then
					DebugRenderer:DrawText2D(math.floor(l_Start), math.floor(s_Y) - 8, p_Author.name, p_Author.color, 1.0)
					break
				end
			end
		end
	end
end

---@param p_Selection table<string, boolean> the own selection, which keeps its colour
---@param p_DrawObject fun(p_GameObject: GameObject, p_Color: Vec4)
function OtherAuthors:OnDraw(p_Selection, p_DrawObject)
	for _, l_Author in pairs(self.m_Authors) do
		for _, l_Guid in ipairs(l_Author.selection) do
			if not p_Selection[l_Guid] then
				p_DrawObject(GameObjectManager:GetGameObject(l_Guid), l_Author.color)
			end
		end

		if l_Author.camera ~= nil and LevelView.m_Eye ~= nil then
			DrawCamera(l_Author)
		end
	end
end

OtherAuthors = OtherAuthors()

return OtherAuthors
