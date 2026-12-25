---@class VehicleBoost
---How fast a vehicle gets while its driver holds the key for more power.
---
---The game multiplies the push of the engine by a strength, but not on wheels. On wheels and tracks it moves the curve of
---the losses to higher speeds, by 100 km/h for each whole of the strength above 1. So the key does nothing in a jeep, which
---has no losses.
VehicleBoost = class 'VehicleBoost'

local EbxEdits = require '__shared/EbxEdits'

local STRENGTH = 'Boost.ForwardStrength'
local REVERSE = 'Boost.ReverseStrength'

-- The engine of each kind that has the boost, and the factor that does the same as the stronger push.
local ENGINES = {
	wheels = { 'CombustionEngineConfigData', 'power' },
	tracks = { 'CombustionEngineConfigData', 'power' },
	boat = { 'JetEngineConfigData', 'thrust' },
	jet = { 'JetEngineConfigData', 'thrust' },
}

local LOSS_SHIFT = 100
-- A vehicle with losses gets this much faster at most. Beyond that its gears end.
local MAX_SHIFT = 40

---@param p_Records table[] VehicleRecords:Tree
---@return table|nil boost { targets, strength, stock, scale, hasLosses, factor }, or nil for a vehicle without one
function VehicleBoost:Read(p_Records, p_Kind)
	local s_Engine = ENGINES[p_Kind]

	if s_Engine == nil then
		return nil
	end

	local s_Boost = { targets = {}, factor = s_Engine[2] }

	for _, l_Record in ipairs(p_Records) do
		if l_Record.type == s_Engine[1] then
			table.insert(s_Boost.targets, { partition = l_Record.partition, instance = l_Record.instance, field = STRENGTH })
		elseif EbxEdits.IsA(_G[l_Record.type].typeInfo, 'WheelConfigData') then
			s_Boost.hasLosses = s_Boost.hasLosses or #GameplayEdits:CurrentValue(l_Record, 'TransmissionLoss') > 1
		end
	end

	local s_Target = s_Boost.targets[1]

	if s_Target == nil or p_Kind == 'wheels' and not s_Boost.hasLosses then
		return nil
	end

	s_Boost.strength = GameplayEdits:CurrentValue(s_Target, STRENGTH)
	s_Boost.stock = GameplayEdits:StockValue(GameplayEdits:OriginalOf(s_Target), STRENGTH)
	s_Boost.scale = 1

	if s_Engine[2] == 'power' then
		s_Boost.scale = p_Kind == 'tracks' and GameplayEdits:CurrentValue(s_Target, 'Boost.AccelerationScale') or 0
	end

	return s_Boost
end

---The top speed with a boost of some strength.
---@param p_State table VehicleDrive:State
function VehicleBoost:SpeedOf(p_State, p_Strength)
	local s_Boost = p_State.boost
	local s_Factors = {}

	for l_Factor, l_Value in pairs(p_State.factors) do
		s_Factors[l_Factor] = l_Value
	end

	s_Factors[s_Boost.factor] = s_Factors[s_Boost.factor] * ((p_Strength - 1) * s_Boost.scale + 1)

	return VehicleHandling:ValuesOf(p_State.row, s_Factors).topSpeed * (p_State.ratios.topSpeed or 1) +
		(s_Boost.hasLosses and (p_Strength - 1) * LOSS_SHIFT or 0)
end

---The strongest boost that the table knows.
function VehicleBoost:MaxStrength(p_State)
	local s_Boost, s_Row = p_State.boost, p_State.row
	local s_Highest = s_Boost.hasLosses and 1 + MAX_SHIFT / LOSS_SHIFT or math.huge

	if s_Boost.scale == 0 then
		return s_Highest
	end

	local s_Most = s_Row.grid ~= nil and s_Row.grid.second[#s_Row.grid.second] or s_Row.topSpeed[#s_Row.topSpeed][1]
	local s_Strength = (s_Most / p_State.factors[s_Boost.factor] - 1) / s_Boost.scale + 1

	return math.max(1, math.min(s_Strength, s_Highest))
end

---The strength for a top speed, or the closest one.
function VehicleBoost:StrengthFor(p_State, p_Speed)
	local s_Low, s_High = 1, self:MaxStrength(p_State)

	for _ = 1, 30 do
		local s_Middle = (s_Low + s_High) / 2

		if self:SpeedOf(p_State, s_Middle) < p_Speed then
			s_Low = s_Middle
		else
			s_High = s_Middle
		end
	end

	-- The search comes only close to no boost.
	return s_High - 1 > 0.001 and s_High or 1
end

---@return boolean|nil ok, string|nil error
function VehicleBoost:Set(p_Op, p_Vehicle, p_State, p_Strength)
	for _, l_Target in ipairs(p_State.boost.targets) do
		local s_Own, s_Error = p_Op:Own(p_Vehicle, l_Target)
		local s_Done = s_Own

		-- Backwards it is as strong, where the stock vehicle has that too.
		for _, l_Field in ipairs({ STRENGTH, REVERSE }) do
			local s_Stock = GameplayEdits:StockValue(GameplayEdits:OriginalOf(l_Target), l_Field)

			if s_Done and (l_Field == STRENGTH or s_Stock ~= 1) then
				s_Done, s_Error = p_Op:Set(s_Own, l_Field, p_Strength)
			end
		end

		if not s_Done then
			return nil, s_Error
		end
	end

	return true
end

VehicleBoost = VehicleBoost()

return VehicleBoost
