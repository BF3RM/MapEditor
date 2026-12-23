---@class WeaponEffects
---Shows the effects and plays the sounds that the author gave to the hits of projectiles (ext/Server/WeaponEffects.lua). They
---need the records of the project's own projectiles, which can arrive later than the list.
WeaponEffects = class 'WeaponEffects'

local ProjectLevel = require '__shared/ProjectLevel'

function WeaponEffects:__init()
	self.m_Impacts = {}
	self.m_IsLevelLoaded = false
	-- False while a projectile, an effect or a sound of the list is missing.
	self.m_IsComplete = false

	NetEvents:Subscribe('WeaponEffects:Impacts', self, self.OnImpacts)
	Events:Subscribe('RegisteredCopies:Updated', self, self.OnCopiesUpdated)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

function WeaponEffects:OnImpacts(p_Json)
	self.m_Impacts = json.decode(p_Json)

	if self.m_IsLevelLoaded then
		self.m_IsComplete = ProjectLevel.SetImpacts(self.m_Impacts)
	end
end

-- The first one of a level comes when it is loaded.
function WeaponEffects:OnCopiesUpdated()
	self.m_IsLevelLoaded = true

	if not self.m_IsComplete then
		self.m_IsComplete = ProjectLevel.SetImpacts(self.m_Impacts)
	end
end

function WeaponEffects:OnEditsApplied()
	if not ProjectLevel.HasImpacts() then
		self.m_IsComplete = ProjectLevel.SetImpacts(self.m_Impacts)
	end
end

function WeaponEffects:OnLevelDestroy()
	self.m_IsLevelLoaded = false
	self.m_IsComplete = false
	ProjectLevel.SetImpacts({})
end

WeaponEffects = WeaponEffects()
