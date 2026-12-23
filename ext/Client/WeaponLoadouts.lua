---@class WeaponLoadouts
---Shows the names and pictures of the project's new weapons in the deployment screen while editing. The server sends the
---list (ext/Server/WeaponLoadouts.lua). A built mod does the same in ProjectLevel.
WeaponLoadouts = class 'WeaponLoadouts'

local ProjectLevel = require '__shared/ProjectLevel'

function WeaponLoadouts:__init()
	self.m_Menu = {}
	self.m_LevelLoaded = false

	NetEvents:Subscribe('WeaponLoadouts:Menu', self, self.OnMenu)
	-- After RegisteredCopies, which makes the weapons in the same event.
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

function WeaponLoadouts:OnMenu(p_Json)
	self.m_Menu = json.decode(p_Json)

	if self.m_LevelLoaded then
		ProjectLevel.SetWeaponMenu(self.m_Menu)
	end
end

function WeaponLoadouts:OnLevelLoaded()
	-- During a Test Build the build has its own list.
	self.m_LevelLoaded = ResourceManager:GetTestBuild() == nil

	if self.m_LevelLoaded then
		ProjectLevel.SetWeaponMenu(self.m_Menu)
	end
end

function WeaponLoadouts:OnLevelDestroy()
	self.m_LevelLoaded = false
end

WeaponLoadouts = WeaponLoadouts()

return WeaponLoadouts
