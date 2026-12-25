---@class VehicleHandling
---How a vehicle drives, in the words of the player: a wish such as 120 km/h becomes values of its records, and its
---values become km/h and seconds again.
---
---Each factor multiplies some values of the stock vehicle. VehicleDrives has the speeds and times that test drives with
---many factors gave, and this looks them up and searches in them. A ratio of a later test drive corrects them for a
---vehicle that has other changes too.
VehicleHandling = class 'VehicleHandling'

local EbxEdits = require '__shared/EbxEdits'
local DRIVES = require 'VehicleDrives'

-- What a factor multiplies. key: only this part of a vector, or of the elements of a list. isInverse: divided by it.
local FACTORS = {
	power = {
		{ type = 'CombustionEngineConfigData', field = 'EnginePowerMultiplier' },
	},
	-- All speeds of the engine and the gears. The top speed grows by the same factor.
	gears = {
		{ type = 'CombustionEngineConfigData', field = 'RpmCurvePoints' },
		{ type = 'CombustionEngineConfigData', field = 'RpmMax' },
		{ type = 'GearboxConfigData', field = 'ForwardGearSpeeds' },
		{ type = 'WheelConfigData', field = 'TransmissionLoss', key = 'x' },
	},
	steering = {
		{ type = 'WheelConfigData', field = 'SteeringSensitivity', key = 'SteeringSensitivity' },
	},
	spin = {
		{ type = 'WheelConfigData', field = 'SteeringSensitivity', key = 'SteeringSensitivity' },
		{ type = 'WheelConfigData', field = 'TrackedTurnSpeedLimit', isInverse = true },
	},
	-- Where the brakes can block the wheels, the grip decides how far it slides.
	brakes = {
		{ type = 'WheelConfigData', field = 'BrakeFactor' },
		{ type = 'WheelConfigData', field = 'HandBrakeFactor' },
		{ type = 'WheelConfigData', field = 'LongitudinalFrictionForceMaxFactor' },
		{ type = 'WheelConfigData', field = 'LateralFrictionForceMaxFactor' },
	},
	thrust = {
		{ type = 'JetEngineConfigData', field = 'ForceMagnitudeMultiplier' },
	},
	glide = {
		{ type = 'HullFloatPhysicsData', field = 'WaterResistanceAxisMod', key = 'z', isInverse = true },
		{ type = 'HullFloatPhysicsData', field = 'WaterFrictionAxisMod', key = 'z', isInverse = true },
	},
	rudder = {
		{ type = 'JetEngineConfigData', field = 'AngleInputYMultiplier' },
		{ type = 'HullFloatPhysicsData', field = 'NonEngineSteer' },
	},
	push = {
		{ type = 'RotorParameters', field = 'HorizontalForceModifier' },
	},
	lift = {
		{ type = 'RotorParameters', field = 'CollectiveThrottleInputScale' },
	},
	tail = {
		{ type = 'PropellerEngineConfigData', field = 'ForceMagnitudeMultiplier',
			isMeant = function(p_Engine) return p_Engine.rotorConfig == nil end },
	},
	elevator = {
		{ type = 'WingPhysicsData', field = 'FlapLift', isMeant = function(p_Wing) return p_Wing.inputForFlap == 0 end },
	},
}

-- The settings of each kind in the order of the page, and the factor of each one. topSpeed and toSpeed come from the same
-- two factors.
local SETTINGS = {
	wheels = { { 'topSpeed', 'gears' }, { 'toSpeed', 'power' }, { 'turning', 'steering' }, { 'brakes', 'brakes' } },
	tracks = { { 'topSpeed', 'gears' }, { 'toSpeed', 'power' }, { 'spin', 'spin' }, { 'brakes', 'brakes' } },
	boat = { { 'topSpeed', 'glide' }, { 'toSpeed', 'thrust' }, { 'turning', 'rudder' } },
	rotor = { { 'topSpeed', 'push' }, { 'climb', 'lift' }, { 'yawRate', 'tail' } },
	jet = { { 'topSpeed', 'thrust' }, { 'pitchRate', 'elevator' } },
	-- VehicleHover calculates its own.
	hover = {},
	fixed = {},
}

---Calls p_Call with every component of a vehicle that is not excluded, in the order of the tree.
local function m_EachComponent(p_Components, p_Call)
	for i = 1, #p_Components do
		local s_Component = EbxEdits.Typed(p_Components[i])

		if s_Component:Is('ComponentData') and not s_Component.excluded then
			p_Call(s_Component)
			m_EachComponent(s_Component.components, p_Call)
		end
	end
end

---@param p_Blueprint VehicleBlueprint
---@return string kind 'wheels', 'tracks', 'rotor', 'jet', 'boat', 'hover', or 'fixed' for one that a player cannot move
function VehicleHandling.KindOf(p_Blueprint)
	if VehicleHover:Records(EbxEdits.Reference(p_Blueprint)) ~= nil then
		return 'hover'
	end

	local s_Found = {}

	m_EachComponent(VehicleEntityData(p_Blueprint.object).components, function(p_Component)
		if p_Component:Is('TrackWheelComponentData') then
			s_Found.tracks = true
		elseif p_Component:Is('EngineComponentData') and p_Component.config ~= nil then
			local s_Config = EbxEdits.Typed(p_Component.config)

			if s_Config:Is('CombustionEngineConfigData') then
				s_Found.wheels = true
			elseif s_Config:Is('JetEngineConfigData') then
				s_Found[s_Config.isWaterJetEngine and 'boat' or 'jet'] = true
			elseif s_Config:Is('PropellerEngineConfigData') and s_Config.rotorConfig ~= nil then
				s_Found.rotor = true
			end
		end
	end)

	-- Armour that swims has a water jet beside its engine, and the F-35B has a rotor beside its jet.
	if s_Found.wheels then
		return s_Found.tracks and 'tracks' or 'wheels'
	end

	return s_Found.jet and 'jet' or s_Found.rotor and 'rotor' or s_Found.boat and 'boat' or 'fixed'
end

-- ---------------------------------------------------------------------------------------------
-- Factors

---What a factor multiplies in one vehicle.
---@param p_Records table[] VehicleRecords:Tree
---@return table[] targets { partition, instance, field, key, isInverse }
function VehicleHandling:Targets(p_Records, p_Factor)
	local s_Targets = {}

	for _, l_Record in ipairs(p_Records) do
		for _, l_Part in ipairs(FACTORS[p_Factor]) do
			if EbxEdits.IsA(_G[l_Record.type].typeInfo, l_Part.type) and
				(l_Part.isMeant == nil or l_Part.isMeant(EbxEdits.Typed(EbxEdits.Find(l_Record)))) then
				table.insert(s_Targets, { partition = l_Record.partition, instance = l_Record.instance, field = l_Part.field,
					key = l_Part.key, isInverse = l_Part.isInverse })
			end
		end
	end

	return s_Targets
end

---The value of a target when its factor changes.
---@param p_Value any the value at factor 1 in its JSON form
function VehicleHandling.Scaled(p_Value, p_Target, p_Factor)
	local s_Factor = p_Target.isInverse and 1 / p_Factor or p_Factor

	if type(p_Value) == 'number' then
		return p_Value * s_Factor
	end

	local s_Value = {}

	for l_Key, l_Part in pairs(p_Value) do
		if type(l_Part) == 'table' or type(l_Part) == 'number' and (p_Target.key == nil or l_Key == p_Target.key) then
			s_Value[l_Key] = VehicleHandling.Scaled(l_Part, p_Target, p_Factor)
		else
			s_Value[l_Key] = l_Part
		end
	end

	return s_Value
end

-- ---------------------------------------------------------------------------------------------
-- The table

local FAR = 1e9
-- The engines that a search tries for one top speed.
local CHOICES = 60

---The place of a value in a rising list: the index before it and the share of the way to the next one, on a scale where
---equal steps are equal factors. Outside of the list the value of its end counts.
local function m_Between(p_List, p_Value)
	for i = 1, #p_List - 1 do
		if p_Value <= p_List[i + 1] then
			return i, math.max(0, math.log(p_Value / p_List[i]) / math.log(p_List[i + 1] / p_List[i]))
		end
	end

	return #p_List - 1, 1
end

local function m_Mix(p_A, p_B, p_Share)
	return p_A * (p_B / p_A) ^ p_Share
end

---The value of a setting at a factor, or the factor that gives a value when p_IsInverse.
---@param p_Pairs table[] { factor, value } with rising factors
local function m_Look(p_Pairs, p_At, p_IsInverse)
	local s_From, s_To = p_IsInverse and 2 or 1, p_IsInverse and 1 or 2
	local s_First, s_Last, s_Step = 1, #p_Pairs, 1

	if p_Pairs[1][s_From] > p_Pairs[#p_Pairs][s_From] then
		s_First, s_Last, s_Step = #p_Pairs, 1, -1
	end

	local s_List, s_Values = {}, {}

	for i = s_First, s_Last, s_Step do
		table.insert(s_List, p_Pairs[i][s_From])
		table.insert(s_Values, p_Pairs[i][s_To])
	end

	local i, s_Share = m_Between(s_List, p_At)

	return m_Mix(s_Values[i], s_Values[i + 1], s_Share)
end

---Calls the function that it gives with p_At(i, j), a value of each cell, and gets the value between the cells.
local function m_Mixer(p_Grid, p_First, p_Second)
	local i, s_ShareI = m_Between(p_Grid.first, p_First)
	local j, s_ShareJ = m_Between(p_Grid.second, p_Second)

	return function(p_At)
		return m_Mix(m_Mix(p_At(i, j), p_At(i, j + 1), s_ShareJ), m_Mix(p_At(i + 1, j), p_At(i + 1, j + 1), s_ShareJ), s_ShareI)
	end
end

---The top speed and the seconds to a speed with two factors.
local function m_Drive(p_Grid, p_First, p_Second, p_Speed)
	local Mixed = m_Mixer(p_Grid, p_First, p_Second)
	local s_Top = Mixed(function(a, b) return p_Grid.top[a][b] end)
	local s_Shares = DRIVES.shares
	local s_Share = p_Speed / s_Top

	if s_Share > s_Shares[#s_Shares] then
		return s_Top, FAR
	end

	local s_Before, s_BeforeTime = 0, 0

	for n, l_Share in ipairs(s_Shares) do
		local s_Time = Mixed(function(a, b) return p_Grid.times[a][b][n] end)

		if s_Share <= l_Share then
			return s_Top, s_BeforeTime + (s_Time - s_BeforeTime) * (s_Share - s_Before) / (l_Share - s_Before)
		end

		s_Before, s_BeforeTime = l_Share, s_Time
	end
end

---The value between two others where p_IsAbove changes from false to true.
local function m_Search(p_Low, p_High, p_IsAbove)
	for _ = 1, 40 do
		local s_Middle = math.sqrt(p_Low * p_High)

		if p_IsAbove(s_Middle) then
			p_High = s_Middle
		else
			p_Low = s_Middle
		end
	end

	return math.sqrt(p_Low * p_High)
end

---The engines that a vehicle with this top speed can have, from the weakest to the strongest one.
---@return table[] choices { first, second, time }
local function m_Choices(p_Grid, p_Speed, p_Top)
	local s_Firsts, s_Seconds = p_Grid.first, p_Grid.second

	local function IsFaster(p_First, p_Second)
		return m_Drive(p_Grid, p_First, p_Second, p_Speed) > p_Top
	end

	local s_Weakest = m_Search(s_Seconds[1], s_Seconds[#s_Seconds], function(p_Second)
		return IsFaster(s_Firsts[#s_Firsts], p_Second)
	end)
	local s_Strongest = m_Search(s_Seconds[1], s_Seconds[#s_Seconds], function(p_Second)
		return IsFaster(s_Firsts[1], p_Second)
	end)
	local s_Choices = {}

	for i = 0, CHOICES do
		local s_Second = m_Mix(s_Weakest, s_Strongest, i / CHOICES)
		local s_First = m_Search(s_Firsts[1], s_Firsts[#s_Firsts], function(p_First)
			return IsFaster(p_First, s_Second)
		end)
		s_Choices[i + 1] = { first = s_First, second = s_Second, time = select(2, m_Drive(p_Grid, s_First, s_Second, p_Speed)) }
	end

	return s_Choices
end

---The two factors for a top speed and a time to a speed. The top speed goes first: when a vehicle with this top speed cannot
---have this time, it gets the closest one.
---@param p_Time number|nil nil keeps the engine
---@param p_Now number the second factor of now. A stronger engine is not always faster, so two can have the same time. Then
---the one that is closer to the engine of now counts
local function m_Solve(p_Grid, p_Speed, p_Top, p_Time, p_Now)
	local s_Choices = m_Choices(p_Grid, p_Speed, p_Top)
	local s_Best, s_BestMiss, s_BestWay = nil, nil, nil

	local function Try(p_First, p_Second, p_Miss)
		local s_Way = math.abs(math.log(p_Second / p_Now))

		if s_Best == nil or p_Miss < s_BestMiss or p_Miss == s_BestMiss and s_Way < s_BestWay then
			s_Best, s_BestMiss, s_BestWay = { p_First, p_Second }, p_Miss, s_Way
		end
	end

	for i, l_Choice in ipairs(s_Choices) do
		Try(l_Choice.first, l_Choice.second, p_Time ~= nil and math.max(0, math.abs(l_Choice.time / p_Time - 1) - 0.005) or 0)

		local s_Next = s_Choices[i + 1]

		if p_Time ~= nil and s_Next ~= nil and (l_Choice.time - p_Time) * (s_Next.time - p_Time) < 0 then
			local s_Share = (p_Time - l_Choice.time) / (s_Next.time - l_Choice.time)
			Try(m_Mix(l_Choice.first, s_Next.first, s_Share), m_Mix(l_Choice.second, s_Next.second, s_Share), 0)
		end
	end

	return s_Best[1], s_Best[2]
end

---How many times larger the turning circle or the pitch rate is with this engine than with the stock one.
local function m_ByEngine(p_Row, p_Id, p_Factors)
	if p_Id == 'pitchRate' then
		return m_Look(p_Row.pitchByThrust, p_Factors.thrust) / m_Look(p_Row.pitchByThrust, 1)
	elseif p_Id ~= 'turning' then
		return 1
	end

	local s_Grid = p_Row.grid
	local s_Settings = SETTINGS[p_Row.kind]

	local function Circle(p_First, p_Second)
		return m_Mixer(s_Grid, p_First, p_Second)(function(a, b) return s_Grid.turning[a][b] end)
	end

	return Circle(p_Factors[s_Settings[1][2]], p_Factors[s_Settings[2][2]]) / Circle(1, 1)
end

---The settings of a kind: { id, factor }[] in the order of the page.
function VehicleHandling:Settings(p_Kind)
	return SETTINGS[p_Kind]
end

---What the test drives of a stock vehicle gave. A vehicle without any gets those of another one of its kind, which are only
---good for the way from one value to another.
---@param p_Partition string the partition guid of its blueprint. A copy has the one of its source
---@return table|nil row, boolean isKnown
function VehicleHandling:Row(p_Partition, p_Kind)
	local s_Row = DRIVES[p_Partition:lower()]

	if s_Row ~= nil then
		return s_Row, true
	end

	local s_Other = nil

	for _, l_Row in pairs(DRIVES) do
		if l_Row.kind == p_Kind and (s_Other == nil or l_Row.name < s_Other.name) then
			s_Other = l_Row
		end
	end

	return s_Other, false
end

---What a vehicle does with some factors.
---@param p_Factors table<string, number>
---@return table<string, number> values setting -> value. toSpeed is nil when it does not get that fast
function VehicleHandling:ValuesOf(p_Row, p_Factors)
	local s_Values = {}

	for _, l_Setting in ipairs(SETTINGS[p_Row.kind]) do
		local s_Id, s_Factor = l_Setting[1], p_Factors[l_Setting[2]]

		if p_Row[s_Id] ~= nil then
			s_Values[s_Id] = m_Look(p_Row[s_Id], s_Factor) * m_ByEngine(p_Row, s_Id, p_Factors)
		end
	end

	if p_Row.grid ~= nil then
		local s_Settings = SETTINGS[p_Row.kind]
		local s_Top, s_Time = m_Drive(p_Row.grid, p_Factors[s_Settings[1][2]], p_Factors[s_Settings[2][2]], p_Row.speed)
		s_Values.topSpeed = s_Top
		s_Values.toSpeed = s_Time < FAR and s_Time or nil
	end

	return s_Values
end

---The factors that give these values, or the closest ones that were tried.
---@param p_Values table<string, number> all settings that change. A wish for toSpeed needs topSpeed too
---@param p_Factors table<string, number> the factors of now
---@return table<string, number> factors
function VehicleHandling:FactorsFor(p_Row, p_Values, p_Factors)
	local s_Factors = {}
	local s_Settings = SETTINGS[p_Row.kind]

	if p_Row.grid ~= nil and p_Values.topSpeed ~= nil then
		local s_FirstName, s_SecondName = s_Settings[1][2], s_Settings[2][2]
		s_Factors[s_FirstName], s_Factors[s_SecondName] = m_Solve(p_Row.grid, p_Row.speed, p_Values.topSpeed, p_Values.toSpeed,
			p_Factors[s_SecondName])
	end

	local s_Then = {}

	for l_Factor, l_Now in pairs(p_Factors) do
		s_Then[l_Factor] = s_Factors[l_Factor] or l_Now
	end

	for _, l_Setting in ipairs(s_Settings) do
		local s_Id, s_Value = l_Setting[1], p_Values[l_Setting[1]]

		if s_Value ~= nil and p_Row[s_Id] ~= nil then
			local s_Factor = m_Look(p_Row[s_Id], s_Value / m_ByEngine(p_Row, s_Id, s_Then), true)
			s_Factors[l_Setting[2]] = s_Factor
			s_Then[l_Setting[2]] = s_Factor
		end
	end

	return s_Factors
end

---The lowest and the highest value of a setting that the table has.
---@return number min, number max
function VehicleHandling:Limits(p_Row, p_Id, p_Factors)
	if p_Row[p_Id] ~= nil then
		local s_ByEngine = m_ByEngine(p_Row, p_Id, p_Factors)
		local s_First, s_Last = p_Row[p_Id][1][2] * s_ByEngine, p_Row[p_Id][#p_Row[p_Id]][2] * s_ByEngine

		return math.min(s_First, s_Last), math.max(s_First, s_Last)
	end

	local s_Grid = p_Row.grid

	if p_Id == 'topSpeed' then
		return s_Grid.top[1][1], s_Grid.top[#s_Grid.first][#s_Grid.second]
	end

	local s_Min, s_Max = FAR, 0

	for _, l_Choice in ipairs(m_Choices(s_Grid, p_Row.speed, self:ValuesOf(p_Row, p_Factors).topSpeed)) do
		if l_Choice.time < FAR then
			s_Min, s_Max = math.min(s_Min, l_Choice.time), math.max(s_Max, l_Choice.time)
		end
	end

	return s_Min, s_Max
end

---The seconds to a speed in a list of { seconds, km/h }, or nil when it is not reached.
function VehicleHandling.TimeInCurve(p_Curve, p_Speed)
	for i = 2, #p_Curve do
		local s_Before, s_After = p_Curve[i - 1], p_Curve[i]

		if s_After[2] >= p_Speed then
			return s_Before[1] + (s_After[1] - s_Before[1]) * math.max(0, p_Speed - s_Before[2]) / (s_After[2] - s_Before[2])
		end
	end

	return nil
end

---Rows of the same kind, for "Drives like the ...".
---@return table[] rows
function VehicleHandling:RowsOf(p_Kind)
	local s_Rows = {}

	for _, l_Row in pairs(DRIVES) do
		if l_Row.kind == p_Kind then
			table.insert(s_Rows, l_Row)
		end
	end

	table.sort(s_Rows, function(p_A, p_B) return p_A.name < p_B.name end)

	return s_Rows
end

VehicleHandling = VehicleHandling()

return VehicleHandling
