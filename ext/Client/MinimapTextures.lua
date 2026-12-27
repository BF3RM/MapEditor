---@class MinimapTextures
---Shows a new minimap at once. The game takes the pictures from the level's UIMinimapData only when the level starts, so
---the pictures it took then show the ones that the data names now.
MinimapTextures = class 'MinimapTextures'

local MinimapData = require '__shared/Modules/MinimapData'

local INTERVAL = 0.25

function MinimapTextures:__init()
	self:Reset()

	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

function MinimapTextures:Reset()
	-- The data of the level is complete only when the level has loaded.
	self.m_IsLoaded = false
	self.m_Waited = 0
	-- Picture -> the name of its texture in this level's data.
	self.m_Shown = {}
	-- Picture -> the names that it had since the level started. The game holds one of them.
	self.m_Names = { photo = {}, houses = {}, roads = {} }
end

---@return table<string, TextureAsset>
local function m_Textures(p_Data)
	return {
		photo = p_Data.detailTexture,
		houses = p_Data.detail.distanceField and p_Data.detail.distanceField.distanceFieldTexture,
		roads = p_Data.vegetation.distanceField and p_Data.vegetation.distanceField.distanceFieldTexture,
	}
end

function MinimapTextures:OnLevelLoaded()
	self.m_IsLoaded = true
	self:Update()
end

function MinimapTextures:OnEngineUpdate(p_Delta)
	self.m_Waited = self.m_Waited + p_Delta

	if self.m_IsLoaded and self.m_Waited >= INTERVAL then
		self.m_Waited = 0
		self:Update()
	end
end

function MinimapTextures:Update()
	local s_Component = MinimapData.Component()

	for l_Picture, l_Texture in pairs(s_Component ~= nil and m_Textures(s_Component.minimapData) or {}) do
		if l_Texture.name ~= self.m_Shown[l_Picture] then
			self:Show(l_Picture, l_Texture.name)
		end
	end
end

function MinimapTextures:Show(p_Picture, p_Name)
	local s_Names = self.m_Names[p_Picture]

	-- False while this client doesn't have the texture yet.
	if not ClientUtils:SetTexture(p_Name, nil) then
		return
	end

	local s_IsShown = true

	for l_Name in pairs(s_Names) do
		if l_Name ~= p_Name and not ClientUtils:SetTexture(l_Name, p_Name) then
			s_IsShown = false
		end
	end

	s_Names[p_Name] = true

	-- A texture can be out of reach while the game loads a bundle. The next update tries again then.
	if s_IsShown then
		self.m_Shown[p_Picture] = p_Name
	end
end

function MinimapTextures:OnLevelDestroy()
	for _, l_Names in pairs(self.m_Names) do
		for l_Name in pairs(l_Names) do
			ClientUtils:SetTexture(l_Name, nil)
		end
	end

	self:Reset()
end

MinimapTextures = MinimapTextures()

return MinimapTextures
