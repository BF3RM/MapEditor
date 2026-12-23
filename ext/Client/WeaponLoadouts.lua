---@class WeaponLoadouts
---Shows the names and pictures of the project's new weapons in the deployment screen while editing, and gives sights their
---lens. The server sends both lists (ext/Server/WeaponLoadouts.lua). A built mod does the same in ProjectLevel.
WeaponLoadouts = class 'WeaponLoadouts'

local ProjectLevel = require '__shared/ProjectLevel'

function WeaponLoadouts:__init()
	self.m_Menu = {}
	self.m_Lenses = {}
	self.m_LevelLoaded = false
	-- True once this level's menu has the entries.
	self.m_IsShown = false

	NetEvents:Subscribe('WeaponLoadouts:Menu', self, self.OnMenu)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

function WeaponLoadouts:OnMenu(p_Json)
	local s_Lists = json.decode(p_Json)
	self.m_Menu = s_Lists.menu
	self.m_Lenses = s_Lists.lenses

	if self.m_IsShown then
		self:Show()
	end
end

function WeaponLoadouts:Show()
	ProjectLevel.SetWeaponMenu(self.m_Menu)
	ProjectLevel.SetScopeLenses(self.m_Lenses)
end

function WeaponLoadouts:OnLevelLoaded()
	-- During a Test Build the build has its own list.
	self.m_LevelLoaded = ResourceManager:GetTestBuild() == nil
end

---The menu finds an attachment by its Identifier, which a new attachment gets with the edits.
function WeaponLoadouts:OnEditsApplied()
	if self.m_LevelLoaded and not self.m_IsShown then
		self.m_IsShown = true
		self:Show()
	end
end

function WeaponLoadouts:OnLevelDestroy()
	self.m_LevelLoaded = false
	self.m_IsShown = false
end

WeaponLoadouts = WeaponLoadouts()

return WeaponLoadouts
