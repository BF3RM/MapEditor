-- How high aircraft can fly: LevelData.MaxVehicleHeight. The physics of server and client read it only when the level loads,
-- so the editor gives them each later value.
local FlightHeight = {}

---@return LevelData|nil
function FlightHeight.Level()
	local s_Level = ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName() or '')

	return s_Level and LevelData(s_Level)
end

function FlightHeight.Apply()
	local s_Level = FlightHeight.Level()

	if s_Level ~= nil then
		SharedUtils:SetMaxVehicleHeight(s_Level.maxVehicleHeight)
	end
end

return FlightHeight
