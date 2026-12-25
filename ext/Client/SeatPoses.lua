---@class SeatPoses
---Gives the seats of vehicles the numbers of their own poses, as the server does (ext/Server/SeatPoses.lua). They need the
---records of the project's own vehicles, which can arrive later than the list.
SeatPoses = class 'SeatPoses'

local ProjectLevel = require '__shared/ProjectLevel'

function SeatPoses:__init()
	self.m_List = {}
	self.m_IsLevelLoaded = false
	-- False while a seat of the list is missing.
	self.m_IsComplete = false

	NetEvents:Subscribe('SeatPoses:Numbers', self, self.OnNumbers)
	Events:Subscribe('RegisteredCopies:Updated', self, self.OnCopiesUpdated)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

function SeatPoses:OnNumbers(p_Json)
	self.m_List = json.decode(p_Json)

	if self.m_IsLevelLoaded then
		self.m_IsComplete = ProjectLevel.SetSeatNumbers(self.m_List)
	end
end

-- The first one of a level comes when it is loaded.
function SeatPoses:OnCopiesUpdated()
	self.m_IsLevelLoaded = true

	if not self.m_IsComplete then
		self.m_IsComplete = ProjectLevel.SetSeatNumbers(self.m_List)
	end
end

function SeatPoses:OnLevelDestroy()
	self.m_IsLevelLoaded = false
	self.m_IsComplete = false
	ProjectLevel.SetSeatNumbers({})
end

SeatPoses = SeatPoses()
