---@class VehicleDrive
---The Handling page of the vehicle editor: km/h, seconds and metres in place of the values of the records
---(VehicleHandling), and the test drive that proves them.
---
---In a test drive a bot drives a new vehicle in the open level, and the speeds, times and turns that it reaches are measured.
---The drive needs only a small free place. The vehicle goes back to the middle of it with its speed whenever it is a few
---metres away, which changes nothing in the numbers.
VehicleDrive = class 'VehicleDrive'

local EbxEdits = require '__shared/EbxEdits'
local AuthorSoldier = require 'AuthorSoldier'

local ROPE = 3.0
local AIR_ROPE = 300.0
local AIR_HEIGHT = 300.0
-- Near the greatest height of the level the engines lose their lift.
local BELOW_CEILING = 60.0
local JET_SPEED = 300.0
-- A helicopter flies level with its nose this far down. More makes it faster, but it sinks.
local FAST_NOSE = -20.0
local CLIMB_NOSE = -2.0

local MAX_SLOPE = 0.03
local MAX_ROUGH = 0.12
local GRID = 2.0
local SEARCH_RADIUS = 120.0
local SEARCH_STEP = 8.0
-- The game stands still while the search runs, so it gets this much time of each tick.
local SEARCH_MS = 3

-- One that jumps higher than this from an even place turned over or fell.
local MAX_CLIMB = 3.0

local SOLID = RayCastFlags.DontCheckCharacter | RayCastFlags.DontCheckRagdoll | RayCastFlags.DontCheckPhantoms
local GROUND = SOLID | RayCastFlags.DontCheckWater

local BOT = 'Test driver'

-- The records that decide how a vehicle drives. The table does not know a vehicle with other changes in them.
local DRIVING_TYPES = { 'VehicleConfigData', 'GearboxConfigData', 'EngineConfigData', 'RotorParameters', 'WheelConfigData',
	'WingPhysicsData', 'AeroDynamicPhysicsData', 'MotionDampingData', 'FloatPhysicsData', 'ChassisComponentData', 'WheelComponentData',
	'EngineComponentData', 'WingComponentData', 'PhysicsEntityData' }

-- The speeds that the way to a stop is measured from.
local BRAKE_SPEEDS = { 50, 30, 20, 10, 5 }

-- A measured value is shown beside the calculated one when it is farther away than this share.
local CLOSE = 0.02

function VehicleDrive:__init()
	-- The drives that run. The page starts one, the measuring of the table several at once.
	self.m_Drives = {}
	-- Guid of a blueprint -> its last test drive: { state (Key), values, points }.
	self.m_Measured = {}
	-- Guid of a blueprint -> how it was before the last correction: { drive, aims, wishes, factors, note }.
	self.m_BeforeFit = {}
	-- The test drive of the page { vehicle, search, drive }, or nil. drive is nil while it searches a place.
	self.m_TestDrive = nil

	GameplayEdits:AddOp('handling', function(_, p_Args) return self:Handling(p_Args.vehicle) end, true)
	GameplayEdits:AddOp('handle', function(...) return self:Handle(...) end)
	GameplayEdits:AddOp('testDrive', function(_, p_Args) return self:TestDrive(p_Args.vehicle) end)
	GameplayEdits:AddOp('stopTestDrive', function()
		self:StopTestDrive()

		return {}
	end)

	Events:Subscribe('UpdateManager:Update', self, self.OnUpdatePass)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Extension:Unloading', self, self.OnLevelDestroy)
end

function VehicleDrive:IsDriving()
	return #self.m_Drives > 0 or self.m_TestDrive ~= nil
end

-- ---------------------------------------------------------------------------------------------
-- What the bot does

local function m_Clamp(p_Value)
	return MathUtils:Clamp(p_Value, -1, 1)
end

local function m_Set(p_Input, p_Levels)
	for l_Action, l_Level in pairs(p_Levels) do
		p_Input:SetLevel(EntryInputActionEnum[l_Action], l_Level)
	end
end

-- These drives start in the air.
local FLIES = { rotor = true, jet = true, hover = true }

---Holds the nose at an angle and the wings level.
local function m_Nose(p_Input, p_State, p_Degrees)
	local s_Nose = math.deg(math.asin(p_State.transform.forward.y))
	local s_Bank = math.deg(math.asin(p_State.transform.left.y))
	local s_Pitching = math.deg(p_State.spin:Dot(p_State.transform.left))

	m_Set(p_Input, { EIAPitch = m_Clamp((s_Nose - p_Degrees) / 15 - s_Pitching / 40), EIARoll = m_Clamp(-s_Bank / 20) })
end

---A helicopter holds its height with the lift.
local function m_Hover(p_Input, p_State, p_Degrees)
	m_Nose(p_Input, p_State, p_Degrees)
	m_Set(p_Input, { EIAThrottle = m_Clamp(p_State.climbed / -10 - p_State.velocity.y / 8) })
end

---A jet holds its height with the nose.
local function m_Level(p_Input, p_State)
	m_Nose(p_Input, p_State, MathUtils:Clamp(p_State.climbed * -0.3 - p_State.velocity.y * 0.5, -15, 15))
	m_Set(p_Input, { EIAThrottle = 1 })
end

local function m_Rest() end

local function m_FullThrottle(p_Input)
	m_Set(p_Input, { EIAThrottle = 1 })
end

local function m_Brake(p_Input)
	m_Set(p_Input, { EIABrake = 1, EIAThrottle = -1 })
end

-- The steps of a drive by kind. isHome: starts at the start again, at rest or with speed (km/h). untilSteady: ends when the
-- speed does not grow any more. isFast: starts with the speed that the step 'speed' reached. isStraight: goes back to the start in
-- the first direction. label: for the author.
local STEPS = {
	wheels = {
		{ drive = m_Rest, seconds = 1.5, isHome = true, label = 'Gets ready' },
		{ name = 'speed', drive = m_FullThrottle, seconds = 30, untilSteady = true, isStraight = true, label = 'Full speed' },
		{ name = 'stop', drive = m_Brake, seconds = 5, isStraight = true, label = 'Brakes' },
		{ drive = m_Rest, seconds = 1, isHome = true, label = 'Turns' },
		{ name = 'turn', drive = function(p_Input, p_State)
			m_Set(p_Input, { EIAYaw = 1, EIAThrottle = m_Clamp(30 / 3.6 - p_State.velocity.magnitude + 0.3) })
		end, seconds = 5, label = 'Turns' },
	},
	boat = {
		{ drive = m_Rest, seconds = 3, isHome = true, label = 'Gets ready' },
		{ name = 'speed', drive = m_FullThrottle, seconds = 25, isStraight = true, label = 'Full speed' },
		{ drive = m_Rest, seconds = 2, isHome = true, label = 'Turns' },
		{ name = 'turn', drive = function(p_Input) m_Set(p_Input, { EIAYaw = 1, EIAThrottle = 1 }) end, seconds = 12, label = 'Turns' },
	},
	rotor = {
		{ drive = function(p_Input, p_State) m_Hover(p_Input, p_State, 0) end, seconds = 6, isHome = true, label = 'Gets ready' },
		{ name = 'speed', drive = function(p_Input, p_State) m_Hover(p_Input, p_State, FAST_NOSE) end, seconds = 40,
			untilSteady = true, isStraight = true, label = 'Full speed' },
		{ drive = function(p_Input, p_State) m_Hover(p_Input, p_State, 0) end, seconds = 6, isHome = true, label = 'Turns' },
		{ name = 'spin', drive = function(p_Input, p_State)
			m_Hover(p_Input, p_State, 0)
			m_Set(p_Input, { EIAYaw = 1 })
		end, seconds = 5, label = 'Turns' },
		{ drive = function(p_Input, p_State) m_Hover(p_Input, p_State, 0) end, seconds = 6, isHome = true, label = 'Climbs' },
		-- Exactly straight up, some wings brake as no real flight makes them brake.
		{ name = 'climb', drive = function(p_Input, p_State)
			m_Nose(p_Input, p_State, CLIMB_NOSE)
			m_FullThrottle(p_Input)
		end, seconds = 6, label = 'Climbs' },
	},
	hover = {
		{ drive = m_Rest, seconds = 1.5, isHome = true, label = 'Gets ready' },
		{ name = 'speed', drive = function(p_Input) m_Set(p_Input, { EIAStrafe = 1 }) end, seconds = 20, untilSteady = true,
			isStraight = true, label = 'Full speed' },
		{ drive = m_Rest, seconds = 1, isHome = true, label = 'Turns' },
		{ name = 'spin', drive = function(p_Input) m_Set(p_Input, { EIAYaw = 1 }) end, seconds = 4, label = 'Turns' },
		{ drive = m_Rest, seconds = 1, isHome = true, label = 'Climbs' },
		{ name = 'climb', drive = m_FullThrottle, seconds = 6, label = 'Climbs' },
	},
	jet = {
		-- The engine needs some seconds to its full thrust.
		{ drive = m_Level, seconds = 6, isHome = true, speed = JET_SPEED, isStraight = true, label = 'Gets ready' },
		{ name = 'speed', drive = m_Level, seconds = 40, isHome = true, speed = JET_SPEED, untilSteady = true, isStraight = true,
			label = 'Full speed' },
		-- How fast it turns depends on its speed, and the engine holds the top speed.
		{ name = 'pull', drive = function(p_Input) m_Set(p_Input, { EIAThrottle = 1, EIAPitch = -1 }) end, seconds = 1.5,
			isHome = true, speed = JET_SPEED, label = 'Pulls up' },
	},
}

STEPS.tracks = { STEPS.wheels[1], STEPS.wheels[2], STEPS.wheels[3], STEPS.wheels[4],
	{ name = 'spin', drive = function(p_Input) m_Set(p_Input, { EIAYaw = 1 }) end, seconds = 6, label = 'Turns' } }

---The steps of a kind, and full speed with the boost at the end, from the top speed on.
local function m_StepsOf(p_Kind, p_HasBoost)
	local s_Steps = { table.unpack(STEPS[p_Kind]) }

	for _, l_Step in ipairs(p_HasBoost and STEPS[p_Kind] or {}) do
		if l_Step.name == 'speed' then
			table.insert(s_Steps, { name = 'boost', drive = function(p_Input, p_State)
				l_Step.drive(p_Input, p_State)
				m_Set(p_Input, { EIASprint = 1 })
			end, seconds = l_Step.seconds, isHome = true, isFast = true, untilSteady = true, isStraight = true, label = 'Boost' })
		end
	end

	return s_Steps
end

-- ---------------------------------------------------------------------------------------------
-- What the samples say. A sample is { seconds, km/h over the ground, degrees a second to the side, metres climbed, degrees a
-- second up }.

---The mean of a column over the last seconds of a step.
local function m_Late(p_Samples, p_Column, p_Seconds)
	local s_From = p_Samples[#p_Samples][1] - p_Seconds
	local s_Sum, s_Count = 0, 0

	for i = #p_Samples, 1, -1 do
		if p_Samples[i][1] < s_From then
			break
		end

		s_Sum = s_Sum + p_Samples[i][p_Column]
		s_Count = s_Count + 1
	end

	return s_Sum / s_Count
end

---The highest speed over some seconds.
local function m_Fastest(p_Samples, p_Seconds)
	local s_Best, s_Sum, s_First = 0, 0, 1

	for i, l_Sample in ipairs(p_Samples) do
		s_Sum = s_Sum + l_Sample[2]

		while l_Sample[1] - p_Samples[s_First][1] > p_Seconds do
			s_Best = math.max(s_Best, s_Sum / (i - s_First + 1))
			s_Sum = s_Sum - p_Samples[s_First][2]
			s_First = s_First + 1
		end
	end

	return s_Best > 0 and s_Best or s_Sum / #p_Samples
end

---The metres from a speed to a stop, or nil when it was not that fast or did not stop.
local function m_StopsIn(p_Samples, p_Speed)
	if p_Samples[1][2] < p_Speed then
		return nil
	end

	local s_Way = 0

	for i = 2, #p_Samples do
		local s_Speed = p_Samples[i][2]

		if s_Speed < 1.5 then
			return s_Way
		elseif s_Speed <= p_Speed then
			s_Way = s_Way + s_Speed / 3.6 * (p_Samples[i][1] - p_Samples[i - 1][1])
		end
	end

	return nil
end

---@param p_Samples table step name -> samples
---@return table|nil result topSpeed, points and by kind stops (by speed), turning, spin, yawRate, climb and pitchRate, or nil when it
---did not move
local function m_Evaluate(p_Kind, p_Samples)
	local s_Run = p_Samples.speed
	-- Waves let a boat jump.
	local s_Seconds = p_Kind == 'boat' and 10 or 1
	local s_Result = { topSpeed = m_Late(s_Run, 2, s_Seconds), points = {} }

	if s_Result.topSpeed < 3 then
		return nil
	end

	local s_Next = 0

	for _, l_Sample in ipairs(s_Run) do
		if l_Sample[1] >= s_Next then
			table.insert(s_Result.points, { l_Sample[1], l_Sample[2] })
			-- The first seconds change fast.
			s_Next = l_Sample[1] < 3 and l_Sample[1] or l_Sample[1] + 0.3
		end
	end

	-- A short boost ends before the drive.
	s_Result.boostSpeed = p_Samples.boost ~= nil and m_Fastest(p_Samples.boost, s_Seconds) or nil

	if p_Samples.stop ~= nil then
		s_Result.stops = {}

		for _, l_Speed in ipairs(BRAKE_SPEEDS) do
			s_Result.stops[tostring(l_Speed)] = m_StopsIn(p_Samples.stop, l_Speed)
		end
	end

	if p_Samples.turn ~= nil then
		local s_Rate = math.rad(math.abs(m_Late(p_Samples.turn, 3, 2)))
		s_Result.turning = s_Rate > 0.02 and 2 * m_Late(p_Samples.turn, 2, 2) / 3.6 / s_Rate or nil
	end

	if p_Samples.spin ~= nil then
		s_Result[p_Kind == 'tracks' and 'spin' or 'yawRate'] = math.abs(m_Late(p_Samples.spin, 3, 2))
	end

	if p_Samples.climb ~= nil then
		local s_Climb = p_Samples.climb
		local s_Before = s_Climb[#s_Climb - math.floor(#s_Climb / 3)]
		s_Result.climb = (s_Climb[#s_Climb][4] - s_Before[4]) / (s_Climb[#s_Climb][1] - s_Before[1])
	end

	if p_Samples.pull ~= nil then
		s_Result.pitchRate = math.abs(m_Late(p_Samples.pull, 5, 0.5))
	end

	return s_Result
end

-- ---------------------------------------------------------------------------------------------
-- A place to drive

local function m_Hit(p_From, p_To, p_Flags)
	return RaycastManager:CollisionRaycast(p_From, p_To, 1, 0, p_Flags)[1]
end

---The start of a drive in a free and even circle around a point, or nil. It looks along the slope, so it drives neither up
---nor down.
---@return LinearTransform|nil
local function m_StartAt(p_Point, p_Radius, p_IsBoat)
	local s_Middle = m_Hit(p_Point + Vec3(0, 20, 0), p_Point - Vec3(0, 20, 0), SOLID)

	if s_Middle == nil then
		return nil
	end

	local s_Height = s_Middle.position.y
	local s_Count = math.ceil(p_Radius / GRID)

	---The height of a point over the middle, or nil when it is not even ground, or open water for a boat.
	local function HeightAt(p_X, p_Z)
		local s_At = Vec3(p_Point.x + p_X * GRID, s_Height, p_Point.z + p_Z * GRID)
		local s_Solid = m_Hit(s_At + Vec3(0, 2.5, 0), s_At - Vec3(0, 1.5, 0), SOLID)

		if s_Solid == nil then
			return nil
		end

		local s_Ground = m_Hit(s_At + Vec3(0, 2.5, 0), s_At - Vec3(0, 1.5, 0), GROUND)

		if p_IsBoat and s_Ground ~= nil or
			not p_IsBoat and (s_Ground == nil or s_Ground.position.y < s_Solid.position.y - 0.05) then
			return nil
		end

		return s_Solid.position.y - s_Height
	end

	-- Most places fail at the corners already.
	for _, l_Corner in ipairs({ { -1, -1 }, { -1, 1 }, { 1, -1 }, { 1, 1 } }) do
		local s_Y = HeightAt(l_Corner[1] * s_Count, l_Corner[2] * s_Count)

		if s_Y == nil or math.abs(s_Y) > MAX_SLOPE * p_Radius * 2 + MAX_ROUGH then
			return nil
		end
	end

	local s_Points = {}
	local s_SumY, s_SumXX, s_SumXY, s_SumZY = 0, 0, 0, 0

	for x = -s_Count, s_Count do
		for z = -s_Count, s_Count do
			local s_Y = HeightAt(x, z)

			if s_Y == nil then
				return nil
			end

			local s_X, s_Z = x * GRID, z * GRID
			table.insert(s_Points, { s_X, s_Y, s_Z })
			s_SumY, s_SumXX = s_SumY + s_Y, s_SumXX + s_X * s_X
			s_SumXY, s_SumZY = s_SumXY + s_X * s_Y, s_SumZY + s_Z * s_Y
		end
	end

	-- The plane through the points. They lie evenly around the middle, so each slope stands alone.
	local s_Mean, s_SlopeX, s_SlopeZ = s_SumY / #s_Points, s_SumXY / s_SumXX, s_SumZY / s_SumXX

	if s_SlopeX * s_SlopeX + s_SlopeZ * s_SlopeZ > MAX_SLOPE * MAX_SLOPE then
		return nil
	end

	for _, l_Point in ipairs(s_Points) do
		if math.abs(l_Point[2] - s_Mean - s_SlopeX * l_Point[1] - s_SlopeZ * l_Point[3]) > MAX_ROUGH then
			return nil
		end
	end

	local s_Start = Vec3(p_Point.x, s_Height + s_Mean, p_Point.z)

	for _, l_Height in ipairs({ 0.5, 1.5 }) do
		for l_Line = -s_Count, s_Count do
			local s_Side = Vec3(l_Line * GRID, l_Height, 0)
			local s_Along = Vec3(0, 0, s_Count * GRID)

			if m_Hit(s_Start + s_Side - s_Along, s_Start + s_Side + s_Along, SOLID) ~= nil then
				return nil
			end
		end
	end

	local s_Forward = Vec3(s_SlopeZ, 0, -s_SlopeX)
	s_Forward = s_Forward.magnitude > 0.001 and s_Forward:Normalize() or Vec3(0, 0, 1)

	return LinearTransform(Vec3(s_Forward.z, 0, -s_Forward.x), Vec3(0, 1, 0), s_Forward, s_Start)
end

---The start of a drive near one of these places, the nearest to any of them. Runs in a coroutine and yields after each try.
---@param p_Places Vec3[]
---@return LinearTransform|nil
function VehicleDrive:FindStart(p_Kind, p_Places)
	if FLIES[p_Kind] then
		local s_Place = p_Places[1]

		if s_Place == nil then
			return nil
		end

		local s_Level = LevelData(ResourceManager:SearchForDataContainer(SharedUtils:GetLevelName()))
		local s_Height = math.min(s_Place.y + AIR_HEIGHT, s_Level.maxVehicleHeight - BELOW_CEILING)

		return LinearTransform(Vec3(1, 0, 0), Vec3(0, 1, 0), Vec3(0, 0, 1), Vec3(s_Place.x, math.max(s_Height, s_Place.y + 5), s_Place.z))
	end

	local s_Radius = p_Kind == 'boat' and 16 or 8

	for l_Ring = 0, SEARCH_RADIUS // SEARCH_STEP do
		for _, l_Place in ipairs(p_Places) do
			local s_Count = math.max(1, math.floor(2 * math.pi * l_Ring))

			for i = 1, s_Count do
				local s_Angle = 2 * math.pi * i / s_Count
				local s_Point = l_Place + Vec3(math.cos(s_Angle), 0, math.sin(s_Angle)) * (l_Ring * SEARCH_STEP)
				local s_Start = m_StartAt(s_Point, s_Radius, p_Kind == 'boat')

				if s_Start ~= nil then
					return s_Start
				end

				coroutine.yield(false)
			end
		end
	end

	return nil
end

-- ---------------------------------------------------------------------------------------------
-- The drive

local function m_Bot(p_Transform)
	local s_Kit = ResourceManager:SearchForDataContainer('Gameplay/Kits/USAssault')
	local s_Body = ResourceManager:SearchForDataContainer('Characters/Soldiers/MpSoldier')

	if s_Kit == nil or s_Body == nil then
		return nil
	end

	local s_Number = 1

	while PlayerManager:GetPlayerByName(BOT .. ' ' .. s_Number) ~= nil do
		s_Number = s_Number + 1
	end

	local s_Bot = PlayerManager:CreatePlayer(BOT .. ' ' .. s_Number, TeamId.Team1, SquadId.SquadNone)

	if s_Bot == nil then
		return nil
	end

	s_Bot:SelectUnlockAssets(VeniceSoldierCustomizationAsset(s_Kit), {})
	s_Bot:SpawnSoldierAt(s_Bot:CreateSoldier(SoldierBlueprint(s_Body), p_Transform), p_Transform, CharacterPoseType.CharacterPoseType_Stand)

	return s_Bot
end

---Drives a new vehicle through all steps of its kind.
---@param p_Start LinearTransform from FindStart
---@param p_Done fun(p_Result: table|nil, p_Error: string|nil) see m_Evaluate
---@param p_Progress fun(p_Label: string, p_Share: number)|nil called at each step
---@param p_HasBoost boolean|nil drives with the boost too
---@return table|nil drive for Stop, string|nil error
function VehicleDrive:Start(p_Blueprint, p_Kind, p_Start, p_Done, p_Progress, p_HasBoost)
	local s_Transform = p_Start:Clone()
	s_Transform.trans = p_Start.trans + Vec3(0, 1, 0)

	local s_Vehicle = VehiclePlay.NewVehicle(p_Blueprint, s_Transform)

	if s_Vehicle == nil then
		return nil, 'The game could not make this vehicle here.'
	end

	local s_Drive = { vehicle = s_Vehicle, kind = p_Kind, steps = m_StepsOf(p_Kind, p_HasBoost), start = s_Transform,
		done = p_Done, progress = p_Progress, step = 0, samples = {}, wait = 1 }
	s_Drive.bot = m_Bot(s_Transform)

	if s_Drive.bot == nil then
		s_Vehicle:Destroy()

		return nil, 'The game could not make a driver.'
	end

	s_Vehicle:RegisterDestroyCallback(function()
		s_Drive.isLost = true
	end)

	-- A bot outside of the area of its team would be killed.
	AuthorSoldier.AllowOutside(self, true)
	table.insert(self.m_Drives, s_Drive)

	return s_Drive
end

---Takes the vehicle and its bot away. done is not called.
function VehicleDrive:Stop(p_Drive)
	for i, l_Drive in ipairs(self.m_Drives) do
		if l_Drive == p_Drive then
			table.remove(self.m_Drives, i)
			break
		end
	end

	if #self.m_Drives == 0 then
		AuthorSoldier.AllowOutside(self, false)
	end

	p_Drive.bot:ExitVehicle(true, true)
	PlayerManager:DeletePlayer(p_Drive.bot)

	if not p_Drive.isLost then
		p_Drive.vehicle:Destroy()
	end
end

function VehicleDrive:Finish(p_Drive, p_Error)
	self:Stop(p_Drive)

	local s_Result = p_Error == nil and m_Evaluate(p_Drive.kind, p_Drive.samples) or nil
	p_Drive.done(s_Result, s_Result == nil and (p_Error or 'The vehicle did not move.') or nil)
end

local function m_Move(p_Drive, p_Transform, p_Velocity, p_Spin)
	SpatialEntity(p_Drive.vehicle).transform = p_Transform

	local s_Body = PhysicsEntity(p_Drive.vehicle).physicsEntityBase
	s_Body.linearVelocity = p_Velocity
	s_Body.angularVelocity = p_Spin
end

local function m_Turned(p_Vector, p_Sin, p_Cos)
	return Vec3(p_Vector.x * p_Cos + p_Vector.z * p_Sin, p_Vector.y, p_Vector.z * p_Cos - p_Vector.x * p_Sin)
end

---Back to the start with the same speed, when it is farther away than the rope.
local function m_PullBack(p_Drive, p_State, p_IsStraight)
	local s_Rope = p_Drive.kind == 'boat' and 10 or FLIES[p_Drive.kind] and AIR_ROPE or ROPE
	local s_At, s_Start = p_State.transform, p_Drive.start
	local s_Way = Vec3(s_At.trans.x - s_Start.trans.x, 0, s_At.trans.z - s_Start.trans.z)

	if s_Way.magnitude < s_Rope then
		return
	end

	local s_Angle = p_IsStraight and
		math.atan(s_Start.forward.x, s_Start.forward.z) - math.atan(s_At.forward.x, s_At.forward.z) or 0
	local s_Sin, s_Cos = math.sin(s_Angle), math.cos(s_Angle)

	m_Move(p_Drive, LinearTransform(m_Turned(s_At.left, s_Sin, s_Cos), m_Turned(s_At.up, s_Sin, s_Cos),
		m_Turned(s_At.forward, s_Sin, s_Cos), Vec3(s_Start.trans.x, s_At.trans.y, s_Start.trans.z)),
		m_Turned(p_State.velocity, s_Sin, s_Cos), p_State.spin)
end

---True when it moves and the speed did not change by a thousandth in the last 2 seconds.
local function m_IsSteady(p_Samples)
	local s_Back = 2 * SharedUtils:GetTickrate()

	if #p_Samples <= 2 * s_Back then
		return false
	end

	local s_Now, s_Before = p_Samples[#p_Samples][2], p_Samples[#p_Samples - s_Back][2]

	return s_Now > 3 and math.abs(s_Now - s_Before) < s_Before * 0.001
end

---@return table|nil step nil when the drive has ended
function VehicleDrive:NextStep(p_Drive)
	local s_Steps = p_Drive.steps
	p_Drive.step = p_Drive.step + 1
	p_Drive.time = 0

	local s_Step = s_Steps[p_Drive.step]

	if s_Step == nil then
		self:Finish(p_Drive)
		return nil
	end

	if s_Step.name ~= nil then
		p_Drive.samples[s_Step.name] = {}
	end

	if s_Step.isHome then
		local s_Run = p_Drive.samples.speed
		local s_Speed = s_Step.isFast and s_Run[#s_Run][2] or s_Step.speed or 0
		m_Move(p_Drive, p_Drive.start, p_Drive.start.forward * (s_Speed / 3.6), Vec3(0, 0, 0))
	end

	if p_Drive.progress ~= nil then
		p_Drive.progress(s_Step.label, (p_Drive.step - 1) / #s_Steps)
	end

	return s_Step
end

function VehicleDrive:Tick(p_Drive, p_Delta)
	if p_Drive.isLost or PhysicsEntity(p_Drive.vehicle).internalHealth <= 0 then
		self:Finish(p_Drive, 'The vehicle was changed or destroyed in the test drive.')
		return
	end

	-- It falls onto the ground first, and stands there from then on.
	if p_Drive.step == 0 then
		p_Drive.wait = p_Drive.wait - p_Delta

		if p_Drive.wait > 0 then
			return
		end

		if not FLIES[p_Drive.kind] then
			p_Drive.start = SpatialEntity(p_Drive.vehicle).transform:Clone()
		end

		p_Drive.bot:EnterVehicle(p_Drive.vehicle, 0)
		self:NextStep(p_Drive)
	end

	local s_Step = p_Drive.steps[p_Drive.step]
	local s_Samples = s_Step.name and p_Drive.samples[s_Step.name]

	if p_Drive.time >= s_Step.seconds or s_Step.untilSteady and m_IsSteady(s_Samples) then
		s_Step = self:NextStep(p_Drive)

		if s_Step == nil then
			return
		end

		s_Samples = s_Step.name and p_Drive.samples[s_Step.name]
	end

	local s_Physics = PhysicsEntity(p_Drive.vehicle)
	local s_State = { transform = SpatialEntity(p_Drive.vehicle).transform, velocity = s_Physics.velocity,
		spin = s_Physics.physicsEntityBase.angularVelocity }
	s_State.climbed = s_State.transform.trans.y - p_Drive.start.trans.y

	if not FLIES[p_Drive.kind] and (s_State.transform.up.y < 0.5 or math.abs(s_State.climbed) > MAX_CLIMB) then
		self:Finish(p_Drive, 'The vehicle turned over or fell in the test drive.')
		return
	end

	if s_Samples then
		table.insert(s_Samples, { p_Drive.time, Vec3(s_State.velocity.x, 0, s_State.velocity.z).magnitude * 3.6,
			math.deg(s_State.spin.y), s_State.climbed, math.deg(s_State.spin:Dot(s_State.transform.left)) })
	end

	m_PullBack(p_Drive, s_State, s_Step.isStraight)

	local s_Input = EntryInput()
	s_Input.deltaTime = p_Delta
	s_Step.drive(s_Input, s_State)
	p_Drive.bot.input = s_Input
	p_Drive.time = p_Drive.time + p_Delta
end

function VehicleDrive:OnUpdatePass(p_Delta, p_Pass)
	if p_Pass ~= UpdatePass.UpdatePass_PreSim then
		return
	end

	if self.m_TestDrive ~= nil and self.m_TestDrive.drive == nil then
		self:SearchStart()
	end

	for i = #self.m_Drives, 1, -1 do
		self:Tick(self.m_Drives[i], p_Delta)
	end
end

function VehicleDrive:OnLevelDestroy()
	self:StopTestDrive()

	for i = #self.m_Drives, 1, -1 do
		self:Stop(self.m_Drives[i])
	end

	self.m_Measured = {}
end

-- ---------------------------------------------------------------------------------------------
-- The Handling page

local function m_StockValue(p_Target)
	return GameplayEdits:StockValue(GameplayEdits:OriginalOf(p_Target), p_Target.field)
end

---How many times the stock value a value is, from its first number that is not 0, or nil when it has none.
local function m_Factor(p_Value, p_Stock, p_Key)
	if type(p_Stock) == 'number' then
		return p_Stock ~= 0 and p_Value / p_Stock or nil
	end

	for l_Key, l_Stock in pairs(p_Stock) do
		if type(l_Stock) == 'table' or type(l_Stock) == 'number' and (p_Key == nil or l_Key == p_Key) then
			local s_Factor = p_Value[l_Key] ~= nil and m_Factor(p_Value[l_Key], l_Stock, p_Key) or nil

			if s_Factor ~= nil then
				return s_Factor
			end
		end
	end

	return nil
end

local function m_FactorOf(p_Targets)
	for _, l_Target in ipairs(p_Targets) do
		local s_Factor = m_Factor(GameplayEdits:CurrentValue(l_Target, l_Target.field), m_StockValue(l_Target), l_Target.key)

		if s_Factor ~= nil and s_Factor > 0 then
			return l_Target.isInverse and 1 / s_Factor or s_Factor
		end
	end

	return 1
end

local function m_IsDriving(p_Type)
	for _, l_Type in ipairs(DRIVING_TYPES) do
		if EbxEdits.IsA(_G[p_Type].typeInfo, l_Type) then
			return true
		end
	end

	return false
end

-- What a change of these begins with does not change the rest. In Components only the wheels do.
local SIDELINES = { 'Boost', 'VehicleModeChange', 'Components' }

local function m_IsSideline(p_Field, p_Kind)
	-- Only a boat drives on its hull.
	if p_Field == 'FloatPhysics' then
		return p_Kind ~= 'boat'
	end

	for _, l_Sideline in ipairs(SIDELINES) do
		if p_Field:find('^' .. l_Sideline) ~= nil then
			return true
		end
	end

	return false
end

---The wheels in a list of parts, by the original of each one.
local function m_WheelsOf(p_Parts)
	local s_Wheels = {}

	for _, l_Part in ipairs(p_Parts) do
		local s_Original = GameplayEdits:OriginalOf(l_Part)

		if EbxEdits.Find(s_Original):Is('WheelComponentData') then
			table.insert(s_Wheels, s_Original.instance:lower())
		end
	end

	table.sort(s_Wheels)

	return table.concat(s_Wheels, ' ')
end

---The changes of driving records that no setting makes, as one text.
local function m_OtherChanges(p_Records, p_Targets, p_Kind)
	local s_IsTarget = {}

	for _, l_Targets in pairs(p_Targets) do
		for _, l_Target in ipairs(l_Targets) do
			s_IsTarget[l_Target.instance .. l_Target.field] = true
		end
	end

	local s_Others = {}

	for _, l_Record in ipairs(p_Records) do
		for _, l_Change in ipairs(m_IsDriving(l_Record.type) and GameplayEdits:EffectiveChanges(l_Record.instance, {}) or {}) do
			-- A copy of a record in place of a shared one drives the same, and so does a value that is back at that of the game.
			local s_IsSame = l_Change.redirect or
				EbxEdits.SameValue(l_Change.value, GameplayEdits:StockValue(GameplayEdits:OriginalOf(l_Record), l_Change.field))

			if not s_IsSame and not s_IsTarget[l_Record.instance .. l_Change.field] and not m_IsSideline(l_Change.field, p_Kind) then
				table.insert(s_Others, l_Record.type .. l_Change.field .. json.encode({ l_Change.value }))
			end
		end

		-- Only the vehicle's own copy of a part can have other parts below it.
		if GameplayEdits.m_Copies[l_Record.instance] ~= nil and EbxEdits.IsA(_G[l_Record.type].typeInfo, 'ComponentData') then
			local s_Wheels = m_WheelsOf(GameplayEdits:CurrentValue(l_Record, 'Components'))

			if s_Wheels ~= m_WheelsOf(GameplayEdits:StockValue(GameplayEdits:OriginalOf(l_Record), 'Components')) then
				table.insert(s_Others, s_Wheels)
			end
		end
	end

	table.sort(s_Others)

	return table.concat(s_Others, ' ')
end

---Whether the author left alone what decides a setting. The engine and the gears decide topSpeed and toSpeed together.
local function m_IsStock(p_State, p_Id)
	local s_IsPair = p_State.row.grid ~= nil and (p_Id == 'topSpeed' or p_Id == 'toSpeed')

	for _, l_Setting in ipairs(VehicleHandling:Settings(p_State.kind)) do
		local s_Decides = l_Setting[1] == p_Id or s_IsPair and (l_Setting[1] == 'topSpeed' or l_Setting[1] == 'toSpeed')

		if s_Decides and math.abs(p_State.factors[l_Setting[2]] - 1) > 0.0001 then
			return false
		end
	end

	return true
end

---The vehicle that this one was made from, or nil for one of the game.
local function m_SourceOf(p_Vehicle)
	local s_Copy = GameplayEdits.m_Copies[tostring(p_Vehicle.instance):lower()]

	return s_Copy ~= nil and { partition = s_Copy.sourcePartition, instance = s_Copy.source } or nil
end

---The correction from a test drive of the vehicle or of the one that it was made from.
local function m_NoteOf(p_Vehicle)
	while p_Vehicle ~= nil do
		local s_Note = GameplayEdits:NoteValue(p_Vehicle, 'handling')

		if s_Note ~= nil then
			return s_Note
		end

		p_Vehicle = m_SourceOf(p_Vehicle)
	end

	return nil
end

---@return table|nil state { kind, row, isKnown, targets, factors (both by factor name), other, ratios, values }, string|nil error
function VehicleDrive:State(p_Vehicle)
	local s_Blueprint, s_Error = VehicleRecords:Blueprint(p_Vehicle)

	if s_Blueprint == nil then
		return nil, s_Error
	end

	local s_State = { kind = VehicleHandling.KindOf(s_Blueprint), targets = {}, factors = {}, ratios = {} }

	if s_State.kind == 'hover' then
		-- Its numbers are calculated, so no table and no other change counts. row tells the callers that it moves.
		s_State.row, s_State.other = {}, ''
		s_State.factors = VehicleHover:Controls(p_Vehicle)
		s_State.values = s_State.factors

		return s_State
	end

	s_State.row, s_State.isKnown = VehicleHandling:Row(tostring(s_Blueprint.partitionGuid), s_State.kind)

	if s_State.row == nil then
		return s_State
	end

	local s_Records, s_TreeError = VehicleRecords:Tree(p_Vehicle)

	if s_Records == nil then
		return nil, s_TreeError
	end

	for _, l_Setting in ipairs(VehicleHandling:Settings(s_State.kind)) do
		s_State.targets[l_Setting[2]] = VehicleHandling:Targets(s_Records, l_Setting[2])
		s_State.factors[l_Setting[2]] = m_FactorOf(s_State.targets[l_Setting[2]])
	end

	s_State.other = m_OtherChanges(s_Records, s_State.targets, s_State.kind)

	local s_Note = m_NoteOf(p_Vehicle)
	-- The brakes change the grip, and that changes everything else.
	local s_IsAsNoted = s_Note ~= nil and s_Note.other == s_State.other
	local s_Brakes = s_IsAsNoted and s_Note.brakes or 1
	s_State.brakes = s_Brakes
	s_State.isExact = (s_IsAsNoted or s_State.isKnown and s_State.other == '') and
		math.abs((s_State.factors.brakes or 1) / s_Brakes - 1) < 0.001

	-- What was measured with the wheels and the weight of the game says nothing about others.
	if s_Note ~= nil and (s_Note.other == s_State.other or s_State.other ~= '' and s_Note.other ~= '') then
		s_State.ratios = s_Note.ratios
	end

	if s_State.isKnown and s_State.other == '' then
		-- The table is right for everything that is still stock.
		for _, l_Setting in ipairs(VehicleHandling:Settings(s_State.kind)) do
			if m_IsStock(s_State, l_Setting[1]) then
				s_State.ratios[l_Setting[1]] = nil
			end
		end
	end

	s_State.values = self:Corrected(s_State, VehicleHandling:ValuesOf(s_State.row, s_State.factors))

	s_State.boost = VehicleBoost:Read(s_Records, s_State.kind)

	return s_State
end

---The state of the vehicle that this one was made from, as it is now. The author compares with it. nil for a vehicle of the
---game, and when the two move in different ways.
function VehicleDrive:SourceState(p_Vehicle, p_State)
	local s_Source = m_SourceOf(p_Vehicle)
	local s_State = s_Source ~= nil and self:State(s_Source) or nil

	return s_State ~= nil and s_State.kind == p_State.kind and s_State or nil
end

---Values of the table as this vehicle has them after its correction.
function VehicleDrive:Corrected(p_State, p_Values)
	local s_Values = {}

	for l_Id, l_Value in pairs(p_Values) do
		s_Values[l_Id] = l_Value * (p_State.ratios[l_Id] or 1)
	end

	return s_Values
end

---Two test drives with the same key give the same result.
local function m_Key(p_State)
	local s_Factors = {}

	for l_Factor, l_Value in pairs(p_State.factors) do
		table.insert(s_Factors, string.format('%s %.4f', l_Factor, l_Value))
	end

	table.sort(s_Factors)

	return table.concat(s_Factors, ' ') .. ' ' .. p_State.other .. (p_State.boost and ' boost ' .. p_State.boost.strength or '')
end

---The curve of the stock vehicle, stretched to another top speed and time.
local function m_CurveOf(p_State)
	local s_Stock = p_State.row.curve
	local s_Speed = p_State.values.topSpeed / s_Stock[#s_Stock][2]
	local s_Time = 1

	if p_State.values.toSpeed ~= nil then
		for _, l_Point in ipairs(s_Stock) do
			if l_Point[2] * s_Speed >= p_State.row.speed then
				s_Time = p_State.values.toSpeed / l_Point[1]
				break
			end
		end
	end

	local s_Curve = {}

	for i, l_Point in ipairs(s_Stock) do
		s_Curve[i] = { l_Point[1] * s_Time, l_Point[2] * s_Speed }
	end

	return s_Curve
end

---The last test drive of a vehicle, or nil when the vehicle changed after it.
function VehicleDrive:Measured(p_Vehicle, p_State)
	local s_Drive = self.m_Measured[tostring(p_Vehicle.instance):lower()]

	return s_Drive ~= nil and s_Drive.key == m_Key(p_State) and s_Drive or nil
end

local function m_StockFactors(p_State)
	local s_Factors = {}

	for l_Factor in pairs(p_State.factors) do
		s_Factors[l_Factor] = 1
	end

	return s_Factors
end

---What the author compares with.
---@param p_Source table|nil SourceState
---@return table<string, number> factors, table<string, number> values
function VehicleDrive:StockOf(p_State, p_Source)
	if p_Source ~= nil then
		return p_Source.factors, p_Source.values
	end

	local s_Factors = m_StockFactors(p_State)
	local s_Values = VehicleHandling:ValuesOf(p_State.row, s_Factors)

	return s_Factors, p_State.isKnown and s_Values or self:Corrected(p_State, s_Values)
end

---What a test drive reached, when that is not what the page says.
local function m_Miss(p_Drive, p_Id, p_Value)
	local s_Measured = p_Drive ~= nil and p_Drive.values[p_Id] or nil

	return s_Measured ~= nil and (p_Value == nil or math.abs(s_Measured / p_Value - 1) > CLOSE) and s_Measured or nil
end

-- The seconds that a jet of the game takes no damage after the start. All jets use this record.
local PROTECTION = { partition = '618589c4-7714-11e1-ba83-f99abda52942', instance = 'e8e70648-afd7-4e39-ab05-b7a3aec05582',
	field = 'Delay' }

---@return table|nil protection { value, stock, target }
local function m_Protection(p_Kind)
	if p_Kind ~= 'jet' or EbxEdits.Find(PROTECTION) == nil then
		return nil
	end

	return { value = GameplayEdits:CurrentValue(PROTECTION, PROTECTION.field), stock = m_StockValue(PROTECTION), target = PROTECTION }
end

---Answer of the op 'handling'.
function VehicleDrive:Handling(p_Vehicle)
	local s_State, s_Error = self:State(p_Vehicle)

	if s_State == nil then
		return nil, s_Error
	elseif s_State.row == nil then
		return { kind = s_State.kind, settings = {}, like = {} }
	end

	local s_Drive = self:Measured(p_Vehicle, s_State)
	local s_Source = m_SourceOf(p_Vehicle)
	local s_SourceState = self:SourceState(p_Vehicle, s_State)
	local s_Hovering = VehicleHover:Read(p_Vehicle, s_State.kind, s_Source)

	if s_State.kind == 'hover' then
		local s_Stock = s_SourceState ~= nil and s_SourceState.values or VehicleHover.DEFAULTS
		local s_Hovers = VehicleHover:Settings(p_Vehicle, s_Stock)

		for _, l_Setting in ipairs(s_Hovers) do
			l_Setting.measured = m_Miss(s_Drive, l_Setting.id, l_Setting.value)
		end

		return { kind = s_State.kind, hovers = s_Hovering, settings = s_Hovers, isExact = true, isMeasured = s_Drive ~= nil, like = {},
			fit = self:FitOf(p_Vehicle, s_State, s_SourceState, s_Drive),
			points = s_Drive ~= nil and s_Drive.points or VehicleHover.Curve(s_State.values),
			stockPoints = VehicleHover.Curve(s_Stock) }
	end

	local s_Row = s_State.row
	local _, s_Stock = self:StockOf(s_State, s_SourceState)
	local s_Settings = {}

	for _, l_Setting in ipairs(VehicleHandling:Settings(s_State.kind)) do
		local s_Id = l_Setting[1]
		local s_Value = s_State.values[s_Id]

		if s_Stock[s_Id] ~= nil and #s_State.targets[l_Setting[2]] > 0 then
			local s_Min, s_Max = VehicleHandling:Limits(s_Row, s_Id, s_State.factors)
			local s_Ratio = s_State.ratios[s_Id] or 1

			table.insert(s_Settings, { id = s_Id, value = s_Value, stock = s_Stock[s_Id], min = s_Min * s_Ratio, max = s_Max * s_Ratio,
				speed = (s_Id == 'toSpeed' or s_Id == 'brakes') and s_Row.speed or nil,
				measured = m_Miss(s_Drive, s_Id, s_Value),
				targets = s_State.targets[l_Setting[2]] })
		end
	end

	if s_State.boost ~= nil then
		local s_Value = VehicleBoost:SpeedOf(s_State, s_State.boost.strength)
		-- It follows the top speed, and only its own change counts.
		local s_StockValue = VehicleBoost:SpeedOf(s_State,
			s_SourceState ~= nil and s_SourceState.boost ~= nil and s_SourceState.boost.strength or s_State.boost.stock)

		table.insert(s_Settings, 2, { id = 'boostSpeed', value = s_Value, stock = s_StockValue,
			min = s_State.values.topSpeed, max = VehicleBoost:SpeedOf(s_State, VehicleBoost:MaxStrength(s_State)),
			measured = m_Miss(s_Drive, 'boostSpeed', s_Value), targets = s_State.boost.targets })
	end

	local s_Like = {}

	for _, l_Row in ipairs(VehicleHandling:RowsOf(s_State.kind)) do
		local s_Values = VehicleHandling:ValuesOf(l_Row, m_StockFactors(s_State))

		-- The time counts to another speed there.
		if l_Row.speed ~= s_Row.speed then
			s_Values.toSpeed = VehicleHandling.TimeInCurve(l_Row.curve, s_Row.speed)
		end

		table.insert(s_Like, { name = l_Row.name, values = s_Values })
	end

	return { kind = s_State.kind, settings = s_Settings, isExact = s_State.isExact, isMeasured = s_Drive ~= nil, like = s_Like,
		fit = self:FitOf(p_Vehicle, s_State, s_SourceState, s_Drive),
		hovers = s_State.kind ~= 'fixed' and s_Hovering or nil,
		swims = VehicleSwim:Read(p_Vehicle, s_State.kind, s_Source),
		protection = m_Protection(s_State.kind),
		wheels = s_State.kind == 'wheels' and VehicleWheels:Read(p_Vehicle) or nil,
		points = s_Drive ~= nil and s_Drive.points or m_CurveOf(s_State),
		stockPoints = s_SourceState ~= nil and m_CurveOf(s_SourceState) or s_Row.curve }
end

---Writes factors into the records.
---@return boolean|nil ok, string|nil error
function VehicleDrive:SetFactors(p_Op, p_Vehicle, p_State, p_Factors)
	for l_Factor, l_Value in pairs(p_Factors) do
		for _, l_Target in ipairs(math.abs(l_Value / p_State.factors[l_Factor] - 1) > 0.0001 and p_State.targets[l_Factor] or {}) do
			local s_Own, s_OwnError = p_Op:Own(p_Vehicle, l_Target)

			if s_Own == nil then
				return nil, s_OwnError
			end

			local s_Stock, s_Now = m_StockValue(l_Target), GameplayEdits:CurrentValue(l_Target, l_Target.field)
			local s_Value = VehicleHandling.Scaled(s_Stock, l_Target, l_Value)

			-- What the vehicle did not have in the game, such as steering of the rear wheels, changes with the rest.
			if type(s_Stock) == 'table' and next(s_Stock) == nil then
				s_Value = VehicleHandling.Scaled(s_Now, l_Target, l_Value / p_State.factors[l_Factor])
			end

			local s_Done, s_SetError = p_Op:Set(s_Own, l_Target.field, s_Value)

			if s_Done == nil then
				return nil, s_SetError
			end
		end
	end

	return true
end

---The numbers that the last test drive did not reach and that a correction changes: those that the author asked for, and with
---other wheels or another weight than in the game also those that the vehicle should keep.
---@return table<string, number> misses id -> the number that it should reach
function VehicleDrive:MissesOf(p_Vehicle, p_State, p_Source, p_Drive)
	if p_State.kind == 'hover' then
		return { yawRate = m_Miss(p_Drive, 'yawRate', p_State.values.yawRate) and p_State.values.yawRate }
	end

	local s_Wishes = self:Wishes(p_Vehicle, p_State, p_Source, {})
	local _, s_Kept = self:StockOf(p_State, p_Source)
	local s_IsPlain = p_State.isKnown and p_State.other == ''
	local s_Misses = {}

	for l_Id in pairs(p_Drive.values) do
		local s_Value = p_State.values[l_Id]

		if s_Value ~= nil and m_Miss(p_Drive, l_Id, s_Value) ~= nil then
			-- One that follows from the wish of another is no wish. The brakes change the grip and with it all others, so they need one.
			local s_IsKept = not s_IsPlain and l_Id ~= 'brakes' and s_Kept[l_Id] ~= nil and
				math.abs(s_Value / s_Kept[l_Id] - 1) < CLOSE
			s_Misses[l_Id] = s_Wishes[l_Id] or s_IsKept and s_Value or nil
		end
	end

	return s_Misses
end

---How far a test drive was from what it should reach.
---@param p_Aims table<string, number>
local function m_Distance(p_Drive, p_Aims)
	local s_Sum = 0

	for l_Id, l_Aim in pairs(p_Aims) do
		s_Sum = s_Sum + math.abs(math.log((p_Drive.values[l_Id] or l_Aim) / l_Aim))
	end

	return s_Sum
end

---Whether the last correction did not bring the numbers of the test drive closer, those that the author did not ask for too.
function VehicleDrive:IsNoBetter(p_Vehicle, p_State, p_Source, p_Drive)
	local s_Before = self.m_BeforeFit[tostring(p_Vehicle.instance):lower()]

	if s_Before == nil or p_Drive == nil or p_Drive.key == s_Before.drive.key then
		return false
	end

	return EbxEdits.SameValue(self:Wishes(p_Vehicle, p_State, p_Source, {}), s_Before.wishes) and
		m_Distance(p_Drive, s_Before.aims) > m_Distance(s_Before.drive, s_Before.aims) - 0.005
end

---What a correction can do after a test drive.
---@return string|nil fit 'possible', 'half' or 'back' when the last correction did not help, or 'closest' after 'back'
function VehicleDrive:FitOf(p_Vehicle, p_State, p_Source, p_Drive)
	if p_Drive == nil then
		return nil
	elseif p_Drive.isClosest then
		return 'closest'
	elseif self:IsNoBetter(p_Vehicle, p_State, p_Source, p_Drive) then
		return self.m_BeforeFit[tostring(p_Vehicle.instance):lower()].isHalf and 'back' or 'half'
	end

	return next(self:MissesOf(p_Vehicle, p_State, p_Source, p_Drive)) ~= nil and 'possible' or nil
end

---After a correction that did not help: takes back half of it, and all of it when that did not help either.
function VehicleDrive:TakeFitBack(p_Op, p_Vehicle, p_State)
	local s_Instance = tostring(p_Vehicle.instance):lower()
	local s_Before = self.m_BeforeFit[s_Instance]
	local s_Factors, s_Note = s_Before.factors, s_Before.note

	if s_Before.isHalf then
		s_Before.drive.isClosest = true
		self.m_Measured[s_Instance] = s_Before.drive
		self.m_BeforeFit[s_Instance] = nil
	else
		s_Before.isHalf = true
		s_Factors = {}

		for l_Factor, l_Value in pairs(s_Before.factors) do
			s_Factors[l_Factor] = math.sqrt(l_Value * p_State.factors[l_Factor])
		end

		s_Note = { ratios = {}, other = p_State.other, brakes = s_Factors.brakes }
		local s_Values = VehicleHandling:ValuesOf(p_State.row, s_Factors)

		for l_Id, l_Ratio in pairs(p_State.ratios) do
			local s_Aim = s_Before.aims[l_Id]
			s_Note.ratios[l_Id] = s_Aim ~= nil and s_Values[l_Id] ~= nil and s_Aim / s_Values[l_Id] or l_Ratio
		end
	end

	local s_Ok, s_Error = p_Op:Note(p_Vehicle, 'handling', s_Note)

	if s_Ok then
		s_Ok, s_Error = p_Op:Note(p_Vehicle, 'wishes', { values = s_Before.wishes, factors = s_Factors })
	end

	if s_Ok then
		s_Ok, s_Error = self:SetFactors(p_Op, p_Vehicle, p_State, s_Factors)
	end

	return s_Ok and { copied = p_Op.m_Copied } or nil, s_Error
end

---The op 'handle': wishes become values of the records.
---@param p_Args table vehicle and values { id = a number, or false for that of the vehicle that it was made from }, or
---correct = true to reach the wishes in the next test drive when the last one missed them (FitOf)
---@return table|nil result, string|nil error
function VehicleDrive:Handle(p_Op, p_Args)
	local s_State, s_Error = self:State(p_Args.vehicle)

	if s_State == nil then
		return nil, s_Error
	elseif s_State.row == nil then
		return nil, 'Nobody drives this vehicle.'
	end

	local s_Drive = p_Args.correct and self:Measured(p_Args.vehicle, s_State) or nil

	if p_Args.correct and s_Drive == nil then
		return nil, 'The vehicle changed after its last test drive.'
	end

	local s_Source = self:SourceState(p_Args.vehicle, s_State)

	if p_Args.correct and self:IsNoBetter(p_Args.vehicle, s_State, s_Source, s_Drive) then
		return self:TakeFitBack(p_Op, p_Args.vehicle, s_State)
	elseif s_State.kind == 'hover' then
		return VehicleHover:Handle(p_Op, p_Args.vehicle, p_Args.values or {}, s_Source ~= nil and s_Source.values or VehicleHover.DEFAULTS,
			s_Drive ~= nil and s_Drive.values.yawRate or nil)
	end

	local s_BoostSpeed = p_Args.values and p_Args.values.boostSpeed

	if s_BoostSpeed ~= nil and s_State.boost ~= nil then
		local s_Strength = s_Source ~= nil and s_Source.boost ~= nil and s_Source.boost.strength or s_State.boost.stock

		if s_BoostSpeed then
			s_Strength = VehicleBoost:StrengthFor(s_State, s_BoostSpeed)
		end

		local s_Ok, s_BoostError = VehicleBoost:Set(p_Op, p_Args.vehicle, s_State, s_Strength)

		if not s_Ok then
			return nil, s_BoostError
		end
	end

	local s_Asked = p_Args.values or {}
	-- What a test drive corrected counts for the numbers of that drive. New ones begin at the table, which is right for
	-- a vehicle with the wheels and the weight of the game.
	local s_IsPlain = s_State.isKnown and s_State.other == ''
	local s_UsesTable = s_Drive == nil and s_IsPlain
	-- A correction leaves alone what the drive reached and what the author did not ask for.
	local s_Goals = nil
	local s_StockRatios = s_Source ~= nil and s_Source.ratios or {}

	if s_UsesTable then
		for l_Id in pairs(s_Asked) do
			s_State.ratios[l_Id] = s_StockRatios[l_Id]
		end
	elseif s_Drive ~= nil then
		local s_Misses = self:MissesOf(p_Args.vehicle, s_State, s_Source, s_Drive)
		s_Goals = VehicleHandling:ValuesOf(s_State.row, s_State.factors)

		for l_Id, l_Value in pairs(s_Drive.values) do
			if s_Goals[l_Id] ~= nil and (s_Misses[l_Id] ~= nil or not s_IsPlain) then
				s_State.ratios[l_Id] = l_Value / s_Goals[l_Id]
			end
		end

		for l_Id, l_Wish in pairs(s_Misses) do
			s_Goals[l_Id] = l_Wish / s_State.ratios[l_Id]
			s_Asked[l_Id] = l_Wish
		end
	end

	local s_Wishes = self:Wishes(p_Args.vehicle, s_State, s_Source, s_Asked)
	local s_IsAsStock = s_UsesTable and next(s_Wishes) == nil

	if s_IsAsStock then
		s_State.ratios = s_StockRatios
	end

	local s_StockFactors, s_StockValues = self:StockOf(s_State, s_Source)
	local s_Factors = self:FactorsFor(s_State, s_Wishes, s_StockFactors, s_StockValues, s_Goals)

	self.m_BeforeFit[tostring(p_Args.vehicle.instance):lower()] = nil

	if s_Drive ~= nil and next(s_Wishes) ~= nil then
		local s_Aims = {}

		for l_Id, l_Value in pairs(s_State.values) do
			-- The way to a stop is so short that a small change looks large.
			s_Aims[l_Id] = s_Wishes[l_Id] or l_Id ~= 'brakes' and l_Value or nil
		end

		self.m_BeforeFit[tostring(p_Args.vehicle.instance):lower()] = { drive = s_Drive, aims = s_Aims, wishes = s_Wishes,
			factors = s_State.factors, note = GameplayEdits:NoteValue(p_Args.vehicle, 'handling') }
	end

	if p_Args.correct or s_UsesTable and GameplayEdits:NoteValue(p_Args.vehicle, 'handling') ~= nil then
		local s_Noted, s_NoteError = p_Op:Note(p_Args.vehicle, 'handling', not s_IsAsStock and { ratios = s_State.ratios,
			other = s_State.other, brakes = p_Args.correct and s_Factors.brakes or s_State.brakes } or nil)

		if not s_Noted then
			return nil, s_NoteError
		end
	end

	if next(s_Wishes) ~= nil or GameplayEdits:NoteValue(p_Args.vehicle, 'wishes') ~= nil then
		local s_Noted, s_NoteError = p_Op:Note(p_Args.vehicle, 'wishes',
			next(s_Wishes) ~= nil and { values = s_Wishes, factors = s_Factors } or nil)

		if not s_Noted then
			return nil, s_NoteError
		end
	end

	local s_Ok, s_SetError = self:SetFactors(p_Op, p_Args.vehicle, s_State, s_Factors)

	if not s_Ok then
		return nil, s_SetError
	end

	return { copied = p_Op.m_Copied, missed = self:Missed(s_State, s_Wishes, s_StockValues, s_Factors) }
end

---The page shows one decimal.
local function m_Shown(p_Value)
	return math.floor(p_Value * 10 + 0.5)
end

---The numbers that the author asked for, with those of now. The other settings follow: they keep the number of the stock
---vehicle as far as the engine lets them.
---@param p_Values table<string, number|false> false takes a wish back
---@return table<string, number> wishes
function VehicleDrive:Wishes(p_Vehicle, p_State, p_Source, p_Values)
	local s_Note = GameplayEdits:NoteValue(p_Vehicle, 'wishes')
	local s_Stock, s_StockValues = self:StockOf(p_State, p_Source)
	local s_IsCurrent = s_Note ~= nil
	local s_Wishes = {}

	for l_Factor, l_Value in pairs(p_State.factors) do
		s_IsCurrent = s_IsCurrent and math.abs(l_Value / s_Note.factors[l_Factor] - 1) < 0.001
	end

	for _, l_Setting in ipairs(VehicleHandling:Settings(p_State.kind)) do
		local s_Id, s_Factor = l_Setting[1], l_Setting[2]

		if s_IsCurrent then
			s_Wishes[s_Id] = s_Note.values[s_Id]
		elseif math.abs(p_State.factors[s_Factor] / s_Stock[s_Factor] - 1) > 0.001 then
			-- The author changed the records in another way.
			s_Wishes[s_Id] = p_State.values[s_Id]
		end

		if p_Values[s_Id] then
			s_Wishes[s_Id] = p_Values[s_Id]
		elseif p_Values[s_Id] == false then
			-- Without a wish the weight or the wheels made the difference, and only another engine takes it away.
			s_Wishes[s_Id] = s_Wishes[s_Id] == nil and s_StockValues[s_Id] or nil
		end

		local s_IsStockEngine = s_StockValues[s_Id] ~= nil and math.abs((p_State.ratios[s_Id] or 1) - 1) < CLOSE

		if s_IsStockEngine and s_Wishes[s_Id] ~= nil and m_Shown(s_Wishes[s_Id]) == m_Shown(s_StockValues[s_Id]) then
			s_Wishes[s_Id] = nil
		end
	end

	return s_Wishes
end

---The numbers that the vehicle cannot reach or keep with any engine or wheel of the table: { id, wish, value }[] with what it gets.
---@param p_StockValues table<string, number>
---@param p_Factors table<string, number> all factors
function VehicleDrive:Missed(p_State, p_Wishes, p_StockValues, p_Factors)
	local s_Values = self:Corrected(p_State, VehicleHandling:ValuesOf(p_State.row, p_Factors))
	local s_Missed = {}

	for _, l_Setting in ipairs(VehicleHandling:Settings(p_State.kind)) do
		local s_Id = l_Setting[1]
		local s_Wish, s_Value = p_Wishes[s_Id] or p_StockValues[s_Id], s_Values[s_Id]

		if s_Wish ~= nil and s_Value ~= nil and math.abs(s_Value / s_Wish - 1) > CLOSE then
			table.insert(s_Missed, { id = s_Id, wish = s_Wish, value = s_Value })
		end
	end

	return s_Missed
end

---All factors of a vehicle with these wishes, and with the numbers of the stock vehicle where there is no wish.
---@param p_Stock table<string, number> factors
---@param p_StockValues table<string, number>
---@param p_Goals table<string, number>|nil values of the table to reach instead, for a correction
function VehicleDrive:FactorsFor(p_State, p_Wishes, p_Stock, p_StockValues, p_Goals)
	local s_Settings = VehicleHandling:Settings(p_State.kind)
	local s_Goals, s_Factors = {}, {}

	for _, l_Setting in ipairs(s_Settings) do
		local s_Goal = p_Wishes[l_Setting[1]] or p_StockValues[l_Setting[1]]
		s_Goals[l_Setting[1]] = p_Goals ~= nil and p_Goals[l_Setting[1]] or s_Goal ~= nil and s_Goal / (p_State.ratios[l_Setting[1]] or 1) or nil
	end

	for l_Factor, l_Value in pairs(p_State.factors) do
		s_Factors[l_Factor] = l_Value
	end

	-- Other engines can give the numbers of the stock vehicle too, but it has its own one.
	if p_State.row.grid ~= nil and p_Wishes.topSpeed == nil and p_Wishes.toSpeed == nil then
		s_Goals.topSpeed, s_Goals.toSpeed = nil, nil

		for i = 1, 2 do
			s_Factors[s_Settings[i][2]] = p_Stock[s_Settings[i][2]]
		end
	end

	for l_Factor, l_Value in pairs(VehicleHandling:FactorsFor(p_State.row, s_Goals, s_Factors)) do
		-- The search comes only close to the stock factor, and a change that is stock must go away.
		s_Factors[l_Factor] = math.abs(l_Value / p_Stock[l_Factor] - 1) < 0.002 and p_Stock[l_Factor] or l_Value
	end

	return s_Factors
end

---Places of the level where a vehicle can drive: those where this one spawns first, then those of all vehicles.
local function m_PlacesOf(p_Vehicle)
	local s_Own, s_All = {}, {}
	local s_Instance = tostring(p_Vehicle.instance):lower()

	for _, l_Place in ipairs(VehicleRecords:Places()) do
		local s_At = Vec3(l_Place.at[1], l_Place.at[2], l_Place.at[3])
		table.insert(l_Place.vehicle.instance == s_Instance and s_Own or s_All, s_At)
	end

	return s_Own, s_All
end

local function m_Push(p_Vehicle, p_Message)
	p_Message.event = 'testDrive'
	p_Message.vehicle = p_Vehicle
	GameplayCatalog:Push(nil, p_Message)
end

---Ends the test drive of the page without a result.
function VehicleDrive:StopTestDrive()
	if self.m_TestDrive ~= nil then
		if self.m_TestDrive.drive ~= nil then
			self:Stop(self.m_TestDrive.drive)
		end

		m_Push(self.m_TestDrive.vehicle, { done = true })
		self.m_TestDrive = nil
	end
end

---The op 'testDrive'. The page gets { event = 'testDrive', vehicle, step, share } at each step and { done = true, error } at
---the end. Then 'handling' has what was measured.
---@return table|nil result, string|nil error
function VehicleDrive:TestDrive(p_Vehicle)
	if self:IsDriving() then
		return nil, 'Another test drive runs. Wait until it ends.'
	elseif VehiclePlay.m_TimeScale ~= 1 then
		return nil, 'Stop the slow motion first.'
	end

	local s_Blueprint, s_Error = VehicleRecords:Find(p_Vehicle)

	if s_Blueprint == nil then
		return nil, s_Error
	end

	local s_State, s_StateError = self:State(p_Vehicle)

	if s_State == nil then
		return nil, s_StateError
	elseif s_State.row == nil then
		return nil, 'Nobody drives this vehicle.'
	end

	local s_Own, s_All = m_PlacesOf(p_Vehicle)

	self.m_TestDrive = { vehicle = p_Vehicle, search = coroutine.wrap(function()
		return true, self:FindStart(s_State.kind, s_Own) or self:FindStart(s_State.kind, s_All)
	end) }

	return {}
end

---Goes on with the search for a place, and starts the test drive there.
function VehicleDrive:SearchStart()
	local s_TestDrive = self.m_TestDrive
	local s_End = SharedUtils:GetTimeMS() + SEARCH_MS
	local s_IsDone, s_Start = false, nil

	while not s_IsDone and SharedUtils:GetTimeMS() < s_End do
		s_IsDone, s_Start = s_TestDrive.search()
	end

	if not s_IsDone then
		return
	end

	-- The author can have changed it since the search began.
	local s_Vehicle = s_TestDrive.vehicle
	local s_Blueprint, s_Error = VehicleRecords:Find(s_Vehicle)
	local s_State = nil

	if s_Blueprint ~= nil then
		s_State, s_Error = self:State(s_Vehicle)
	end

	local function Done(p_Result, p_Error)
		self.m_TestDrive = nil

		if p_Result ~= nil then
			if s_State.row.speed ~= nil then
				p_Result.toSpeed = VehicleHandling.TimeInCurve(p_Result.points, s_State.row.speed)
				p_Result.brakes = p_Result.stops and p_Result.stops[tostring(s_State.row.speed)]
			end

			if s_State.kind == 'hover' then
				p_Result.ease = VehicleHandling.TimeInCurve(p_Result.points, p_Result.topSpeed * (1 - math.exp(-1)))
			end

			self.m_Measured[tostring(s_Vehicle.instance):lower()] = { key = m_Key(s_State), values = p_Result, points = p_Result.points }
		end

		m_Push(s_Vehicle, { done = true, error = p_Error })
	end

	if s_State ~= nil and s_Start == nil then
		s_Error = s_State.kind == 'boat' and 'This map has no open water near its vehicles.' or
			'This map has no free and even ground near its vehicles.'
	elseif s_State ~= nil then
		s_TestDrive.drive, s_Error = self:Start(s_Blueprint, s_State.kind, s_Start, Done, function(p_Label, p_Share)
			m_Push(s_Vehicle, { step = p_Label, share = p_Share })
		end, s_State.boost ~= nil and s_State.boost.strength > 1)
	end

	if s_Error ~= nil then
		Done(nil, s_Error)
	end
end

VehicleDrive = VehicleDrive()

return VehicleDrive
