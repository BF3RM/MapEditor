-- The minimap settings of the loaded level.
local MinimapData = {}

-- The fields of UIMinimapData with the pictures: the photo, the houses, and the roads and the water.
MinimapData.FIELDS = {
	photo = 'DetailTexture',
	houses = 'Detail.DistanceField',
	roads = 'Vegetation.DistanceField',
}

---@return UILevelDescriptionComponent|nil component its field minimapData has the settings
function MinimapData.Component()
	local s_Level = ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName() or '')

	for _, l_Component in ipairs(s_Level ~= nil and LevelData(s_Level).levelDescription.components or {}) do
		if l_Component:Is('UILevelDescriptionComponent') then
			return UILevelDescriptionComponent(l_Component)
		end
	end

	return nil
end

---The square of the level that the minimap shows. The game reads it when the level starts, so it never changes later.
---@return table frame { x, z, size }, x and z of its middle
function MinimapData.Frame(p_Component)
	local s_Data = p_Component.minimapData

	return { x = s_Data.worldCenter.x, z = s_Data.worldCenter.y, size = s_Data.worldSize }
end

return MinimapData
