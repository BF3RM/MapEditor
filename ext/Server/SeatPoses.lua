---@class SeatPoses
---Own poses for soldiers in the seats of vehicles, made in Blender.
---
---The game has a fixed list of poses with numbers, and a seat names one in AntEntryEnumeration. A vehicle brings the clips of
---its numbers, so the numbers of vehicles that the level does not have are free. Rime builds a pose for every number that it
---can take (build_seat_pose), each into a bundle of its own, and the level loads the one of a free number. So the project
---never names a number, and a pose works on every level that has a free one. Seats with the same pose share a number.
---
---The note '@seatPose' of a seat: { third, first = the Actions of the two views, { handle = a file of the AssetCompiler
---store, name, frames, isGame = it is a pose of the game }, hips = where the hips of the soldier are from his place, place =
---where he is in a closed seat, build = { name, toc, sb, key, isOpen, numbers } }. key says what the build was made from. A
---note { isStock = true } gives a copied seat the pose of the game again. A copied seat without a note has the pose of its
---source.
---
---The game forgets SoldierOffset when a soldier dies, and he jumps by it. So the own pose of a closed seat has the place in
---its clips, and SoldierOffset is zero. With his own weapon a soldier is where the Transform of the seat is, and the game
---does not read SoldierOffset. So there the clips have no place.
SeatPoses = class 'SeatPoses'

local AssetFactory = require '__shared/Modules/AssetFactory'
local EbxEdits = require '__shared/EbxEdits'
local ProjectLevel = require '__shared/ProjectLevel'
local Stock = require '__shared/GameData/SeatPoses'

local m_Logger = Logger('SeatPoses', false)

local NOTE = 'seatPose'
-- Where the hands of the driver hold the steering wheel.
local WHEEL = AssetFactory.NameHash('AnimationWheelTransform')
local ZERO = { x = 0, y = 0, z = 0 }

function SeatPoses:__init()
	-- The poses of the project (List), and the seats with their numbers that every realm has, as JSON.
	self.m_List = {}
	self.m_Sent = '[]'
	-- The function that ends each running Build with an error -> true.
	self.m_Running = {}
	self:RegisterVars()

	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)

	StagedBundles:AddSource(function(p_Save)
		local s_Bundles = {}

		for _, l_Build in ipairs(self:BuildsIn(p_Save.gameplayEdits or {})) do
			table.insert(s_Bundles, { name = l_Build.name, toc = l_Build.toc, sb = l_Build.sb, partition = l_Build.name,
				label = 'the poses of seats' })
		end

		return s_Bundles
	end)

	GameplayEdits:AddOp('seatPoses', function(_, p_Args)
		local s_Seats, s_Error = self:Seats(p_Args.vehicle)

		return s_Seats and { seats = s_Seats } or nil, s_Error
	end, true)
	GameplayEdits:AddOp('setSeatPose', function(...) return self:Set(...) end)
	GameplayEdits:AddOp('gamePoses', function(_, _, p_Player) return self:ListGame(p_Player) end, true)
	GameplayEdits:AddOp('useGamePose', function(_, p_Args, p_Player) return self:UseGame(p_Player, p_Args) end, true)
end

function SeatPoses:RegisterVars()
	self.m_IsLoaded = false
	-- Built on this level and not in a note yet.
	self.m_Builds = {}
	-- Name of a build -> the number that it has now.
	self.m_Numbers = {}
	-- Key of a number (m_Key) -> the build that was loaded last for it, which is the one that the game plays.
	self.m_Last = {}
	-- Name of a loaded bundle -> true. The game would not load it a second time.
	self.m_IsAsked = {}
	-- How many bundles are on their way to the players.
	self.m_Waiting = 0
	-- Name of a pose of the game -> { row = in Stock, third, first = its poses from Rime }, for closed and for open seats.
	self.m_Game = nil
	-- Instance of a vehicle of the game -> its seats (SeatsByPose).
	self.m_GameSeats = {}
end

function SeatPoses:OnLevelLoaded()
	self.m_IsLoaded = true
	self:Update()
end

function SeatPoses:OnLevelDestroy()
	for l_Fail in pairs(self.m_Running) do
		l_Fail('The level was closed. Load it, then try again.')
	end

	self.m_Running = {}
	self:RegisterVars()
	self:Apply({})
end

-- ---------------------------------------------------------------------------------------------
-- Seats

local function m_StockValue(p_Seat, p_Field)
	return GameplayEdits:StockValue(GameplayEdits:OriginalOf(p_Seat), p_Field)
end

local function m_Add(p_A, p_B, p_Factor)
	return { x = p_A.x + p_B.x * p_Factor, y = p_A.y + p_B.y * p_Factor, z = p_A.z + p_B.z * p_Factor }
end

local function m_Vector(p_Vec3)
	return { x = p_Vec3.x, y = p_Vec3.y, z = p_Vec3.z }
end

local function m_Transform(p_Transform)
	return { left = m_Vector(p_Transform.left), up = m_Vector(p_Transform.up), forward = m_Vector(p_Transform.forward),
		trans = m_Vector(p_Transform.trans) }
end

---The note of a seat, or of the seat that it is a copy of. nil for the pose of the game.
---@param p_Seat table { partition, instance }
function SeatPoses:PoseOf(p_Seat)
	local s_Seat = { partition = p_Seat.partition, instance = tostring(p_Seat.instance):lower() }

	while true do
		local s_Pose = GameplayEdits:NoteValue(s_Seat, NOTE)
		local s_Copy = GameplayEdits.m_Copies[s_Seat.instance]

		if s_Pose ~= nil then
			return not s_Pose.isStock and s_Pose or nil
		elseif s_Copy == nil or s_Copy.source == nil then
			return nil
		end

		s_Seat = { partition = s_Copy.sourcePartition, instance = s_Copy.source }
	end
end

---The turret that a soldier turns with, or nil when he hangs on the vehicle. With his own weapon he never turns with one.
---@param p_Slots table[] of VehicleReceive:Slots
---@param p_Seat table one of them
---@return integer|nil index in p_Slots of what carries him
function SeatPoses:Carrier(p_Slots, p_Seat)
	local s_HasSeat = {}

	if p_Seat.type == 'SoldierEntryComponentData' then
		return nil
	end

	for _, l_Slot in ipairs(p_Slots) do
		s_HasSeat[l_Slot.parent] = s_HasSeat[l_Slot.parent] or l_Slot.word == 'Seat'
	end

	for i, l_Slot in ipairs(p_Slots) do
		if l_Slot.type == 'AnimationTurretRotationComponentData' then
			local s_Holder = l_Slot.parent

			while p_Slots[s_Holder] ~= nil and not s_HasSeat[s_Holder] do
				s_Holder = p_Slots[s_Holder].parent
			end

			if s_Holder == p_Seat.parent then
				local s_Turret = AnimationTurretRotationComponentData(EbxEdits.Find(l_Slot.target))

				if s_Turret.useVehicleWorldTransform then
					return nil
				end

				-- With an index he hangs on that turning part above it, counted from 0, when the vehicle has one.
				local s_Above, s_Left = l_Slot.parent, s_Turret.soldierBaseIndex

				while s_Turret.soldierBaseIndex > 0 and p_Slots[s_Above] ~= nil do
					if p_Slots[s_Above].type == 'ChildComponentData' then
						if s_Left == 0 then
							return s_Above
						end

						s_Left = s_Left - 1
					end

					s_Above = p_Slots[s_Above].parent
				end

				return i
			end
		end
	end

	return nil
end

local function m_Slots(p_Vehicle)
	return VehicleReceive:Slots(p_Vehicle, function(_, p_Component) return p_Component.transform end)
end

---The seats in the order of their keys, as indices in p_Slots.
local function m_SeatOrder(p_Slots)
	local s_Order = {}

	for i, l_Slot in ipairs(p_Slots) do
		if l_Slot.word == 'Seat' then
			table.insert(s_Order, i)
		end
	end

	table.sort(s_Order, function(p_A, p_B)
		local s_A, s_B = p_Slots[p_A].seat, p_Slots[p_B].seat

		return s_A < s_B or s_A == s_B and p_A < p_B
	end)

	return s_Order
end

---The seats of a vehicle: { seat = its record, number (1 is F1), index = its EntryOrderNumber, which two seats can share,
---isOpen (the soldier holds his own weapon), isSeen (other players see him), isCarried (he turns with a turret), above =
---where he hangs (Carrier), place = where he is in that space, stockPlace = the part of it that SoldierOffset does not
---have, or with his own weapon his place in the game, stockHips = where the pose of the game has his hips from there, sit =
---the place of his hips now, camera = the place of the seat's camera, or nil, start = { third, first }, the names of the
---poses of the game that the seat has, pose = the note, problem, and for the preview stand = the place of the soldier on
---the vehicle and clip = { asset, time, moves, build } = what plays there }.
---@return table[]|nil seats, string|nil error
function SeatPoses:Seats(p_Vehicle)
	local s_Blueprint, s_Error = VehicleRecords:Blueprint(p_Vehicle)

	if s_Blueprint == nil then
		return nil, s_Error
	end

	local s_Slots = m_Slots(p_Vehicle)
	local s_Seats = {}

	for l_Number, l_Index in ipairs(m_SeatOrder(s_Slots)) do
		local s_Slot = s_Slots[l_Index]
		local s_Entry = EbxEdits.Typed(EbxEdits.Find(s_Slot.target))
		local s_IsOpen = s_Entry:Is('SoldierEntryComponentData')

		if s_IsOpen or s_Entry:Is('PlayerEntryComponentData') then
			local s_Carrier = s_Slots[self:Carrier(s_Slots, s_Slot)]
			local s_Above = s_Carrier ~= nil and s_Carrier.world or LinearTransform()
			local s_Row = Stock[s_IsOpen and 'open' or 'closed'][ProjectLevel.StockSeatNumber(s_Entry)] or {}
			local s_Pose = self:PoseOf(s_Slot.target)
			local s_Third, s_First = s_Pose and s_Pose.third or {}, s_Pose and s_Pose.first or {}
			local s_Seat = { seat = s_Slot.target, number = l_Number, index = s_Slot.seat, isOpen = s_IsOpen,
				isSeen = s_Entry.showSoldierInEntry, isCarried = s_Carrier ~= nil,
				above = m_Transform(s_Above), stockPlace = s_Row.place or ZERO, stockHips = s_Row.hips or ZERO,
				start = { third = s_Third.isGame and s_Third.name or s_Row.name, first = s_First.isGame and s_First.name or s_Row.first },
				pose = s_Pose,
				problem = s_Pose ~= nil and self:Problem(s_Pose.build) or nil }
			local s_Playing = Stock[s_IsOpen and 'open' or 'closed'][s_Pose ~= nil and self.m_Numbers[s_Pose.build.name]
				or ProjectLevel.StockSeatNumber(s_Entry)]

			if s_Playing ~= nil and s_Seat.isSeen then
				s_Seat.clip = { asset = s_Playing.asset, time = s_Pose == nil and s_Playing.middle or 0,
					moves = s_Pose == nil and s_Playing.middle ~= nil or s_Third.frames ~= nil and s_Third.frames > 1,
					build = s_Pose ~= nil and s_Pose.build.name or '' }
			end

			if s_IsOpen then
				local s_Stock = m_StockValue(s_Slot.target, 'Transform').trans
				s_Seat.place = m_Vector(s_Slot.world.trans)
				s_Seat.stockPlace = m_Vector(s_Slots[s_Slot.parent].world * Vec3(s_Stock.x, s_Stock.y, s_Stock.z))
				s_Seat.stand = m_Transform(s_Slot.world)
			else
				s_Seat.place = s_Pose ~= nil and s_Pose.place or m_Add(m_Vector(s_Entry.soldierOffset), s_Seat.stockPlace, 1)
				s_Seat.stand = m_Transform(LinearTransform(s_Above.left, s_Above.up, s_Above.forward,
					s_Above * Vec3(s_Seat.place.x, s_Seat.place.y, s_Seat.place.z)))
			end

			s_Seat.sit = m_Add(s_Seat.place, s_Pose ~= nil and s_Pose.hips or s_Seat.stockHips, 1)

			for _, l_Camera in ipairs(s_Slots) do
				local s_Holder = l_Camera.parent

				while s_Slots[s_Holder] ~= nil and s_Slots[s_Holder].word ~= 'Seat' do
					s_Holder = s_Slots[s_Holder].parent
				end

				if l_Camera.word == 'Camera' and s_Holder == l_Index and s_Seat.camera == nil then
					s_Seat.camera = m_Vector((l_Camera.world * s_Above:Inverse()).trans)
				end
			end

			table.insert(s_Seats, s_Seat)
		end
	end

	return s_Seats
end

-- ---------------------------------------------------------------------------------------------
-- Blender

local function m_Refuse(p_Answer, p_Status, p_Message)
	p_Answer(p_Status, json.encode({ message = p_Message }))
end

---Answers with the seats of the vehicle in p_Body, { vehicle }.
function SeatPoses:Describe(p_Body, p_Answer)
	local s_Request = json.decode(p_Body)
	local s_Seats, s_Error = self:Seats(type(s_Request) == 'table' and s_Request.vehicle or nil)

	if s_Seats == nil then
		m_Refuse(p_Answer, 409, s_Error)
		return
	end

	for _, l_Seat in ipairs(s_Seats) do
		l_Seat.hasPose = l_Seat.pose ~= nil
		l_Seat.pose = nil
	end

	p_Answer(200, json.encode({ version = VehicleReceive.VERSION, seats = s_Seats }))
end

---Uses a pose from Blender for a seat: { version, vehicle, seat, third or first (an Action), place, hips }.
---@param p_Answer fun(p_Status: integer, p_Body: string)
function SeatPoses:Receive(p_Player, p_Body, p_Answer)
	local s_Fields = AssetCompiler:JsonFields(p_Body, { 'version', 'vehicle', 'seat', 'third', 'first', 'place', 'hips' })

	if s_Fields == nil or s_Fields.vehicle == nil or s_Fields.seat == nil then
		m_Refuse(p_Answer, 400, 'This is not a pose from Blender.')
		return
	elseif tonumber(s_Fields.version) ~= VehicleReceive.VERSION then
		m_Refuse(p_Answer, 409, 'The Blender add-on and VeniceEditor on the server are not from the same version of VU. Install both from the same version.')
		return
	end

	local s_Changes = { place = s_Fields.place and json.decode(s_Fields.place), hips = s_Fields.hips and json.decode(s_Fields.hips) }

	for _, l_View in ipairs({ 'third', 'first' }) do
		local s_Action = s_Fields[l_View]
		local s_Named = s_Action and AssetCompiler:JsonFields(s_Action, { 'name', 'frames' })

		if s_Named ~= nil and s_Named.name ~= nil and tonumber(s_Named.frames) ~= nil then
			s_Changes[l_View] = { handle = AssetCompiler:Put(s_Action), name = json.decode(s_Named.name), frames = tonumber(s_Named.frames) }
		elseif s_Action ~= nil then
			m_Refuse(p_Answer, 400, 'This is not a pose from Blender.')
			return
		end
	end

	self:Build(p_Player, json.decode(s_Fields.vehicle), json.decode(s_Fields.seat), s_Changes, p_Answer)
end

-- ---------------------------------------------------------------------------------------------
-- Poses of the game

---The seats of a vehicle in the order of their keys, with the names that the page of the vehicle has:
---{ isOpen, pose = the name of its pose or nil, name }.
local function m_NamedSeats(p_Vehicle)
	local s_Slots = m_Slots(p_Vehicle)
	local s_Kind = VehicleHandling.KindOf(VehicleBlueprint(EbxEdits.Find(p_Vehicle)))
	local s_SeatIn, s_HasGun, s_Counts, s_Seats = {}, {}, {}, {}

	for i, l_Slot in ipairs(s_Slots) do
		if l_Slot.word == 'Seat' then
			s_SeatIn[l_Slot.parent] = i
		end
	end

	for _, l_Slot in ipairs(s_Slots) do
		if l_Slot.type == 'WeaponComponentData' then
			local s_Holder = l_Slot.parent

			while s_Slots[s_Holder] ~= nil and s_SeatIn[s_Holder] == nil do
				s_Holder = s_Slots[s_Holder].parent
			end

			s_HasGun[s_SeatIn[s_Holder] or 0] = true
		end
	end

	for l_Number, l_Index in ipairs(m_SeatOrder(s_Slots)) do
		local s_Entry = EbxEdits.Typed(EbxEdits.Find(s_Slots[l_Index].target))
		local s_IsOpen = s_Entry:Is('SoldierEntryComponentData')
		local s_Pose = Stock[s_IsOpen and 'open' or 'closed'][ProjectLevel.StockSeatNumber(s_Entry)]
		local s_Name = s_HasGun[l_Index] and 'Gunner' or 'Passenger'

		if l_Number == 1 then
			s_Name = s_Kind == 'fixed' and 'Gunner' or (s_Kind == 'rotor' or s_Kind == 'jet' or s_Kind == 'hover') and 'Pilot' or 'Driver'
		end

		s_Counts[s_Name] = (s_Counts[s_Name] or 0) + 1
		table.insert(s_Seats, { isOpen = s_IsOpen, pose = s_Pose ~= nil and s_Pose.name or nil,
			name = s_Counts[s_Name] > 1 and s_Name .. ' ' .. s_Counts[s_Name] or s_Name })
	end

	return s_Seats
end

---The seats of the game's vehicles in the level by the name of their pose, for closed and for open ones: { vehicle, seat }.
function SeatPoses:SeatsByPose()
	local s_Seats = { closed = {}, open = {} }

	for _, l_Row in ipairs(GameplayCatalog:List('vehicle').rows) do
		if l_Row.origin == 'game' then
			-- Kept, because reading all vehicles takes 0.2 seconds on a big level.
			self.m_GameSeats[l_Row.instance] = self.m_GameSeats[l_Row.instance] or m_NamedSeats(l_Row)

			for _, l_Seat in ipairs(self.m_GameSeats[l_Row.instance]) do
				local s_List = s_Seats[l_Seat.isOpen and 'open' or 'closed']

				if l_Seat.pose ~= nil and s_List[l_Seat.pose] == nil then
					s_List[l_Seat.pose] = { vehicle = { name = l_Row.name, identifier = l_Row.identifier }, seat = l_Seat.name }
				end
			end
		end
	end

	return s_Seats
end

---Reads the poses that the vehicles of the level have into m_Game.
---@param p_Done fun(p_Error: string|nil)
---@return boolean ok, string|nil error
function SeatPoses:ReadGame(p_Done)
	if self.m_Game ~= nil then
		p_Done()
		return true
	end

	return CompilerJobs:Submit('inspect', json.encode({ kind = 'seat-poses' }), function(p_Result)
		if p_Result.status ~= 200 then
			p_Done(p_Result.message or 'Rime could not read the poses of the game.')
			return
		end

		local s_ByView = { thirdPerson = {}, firstPerson = {}, ownWeapon = {} }

		for _, l_Pose in ipairs(json.decode(p_Result.report).poses) do
			s_ByView[l_Pose.view][l_Pose.name] = l_Pose
		end

		self.m_Game = { closed = {}, open = {} }

		for l_Kind, l_View in pairs({ closed = 'thirdPerson', open = 'ownWeapon' }) do
			for _, l_Row in pairs(Stock[l_Kind]) do
				local s_Third = s_ByView[l_View][l_Row.name]
				local s_Known = self.m_Game[l_Kind][l_Row.name]

				if s_Third ~= nil and (s_Known == nil or s_Known.first == nil) then
					self.m_Game[l_Kind][l_Row.name] = { row = l_Row, third = s_Third, first = s_ByView.firstPerson[l_Row.first] }
				end
			end
		end

		p_Done()
	end)
end

---The answer has the seats of SeatsByPose, and the push 'gamePoses' { closed, open } the names of all poses.
function SeatPoses:ListGame(p_Player)
	local s_Name = p_Player.name

	local s_Ok, s_Error = self:ReadGame(function(p_Error)
		if p_Error ~= nil then
			m_Logger:Warning('Could not read the poses of the game: ' .. p_Error)
			return
		end

		local s_Push = { event = 'gamePoses', closed = {}, open = {} }

		for l_Kind, l_Poses in pairs(self.m_Game) do
			for l_Pose in pairs(l_Poses) do
				table.insert(s_Push[l_Kind], l_Pose)
			end
		end

		GameplayCatalog:PushTo(s_Name, s_Push)
	end)

	if not s_Ok then
		return nil, s_Error
	end

	return WithLuaCollectorPaused(function() return self:SeatsByPose() end)
end

---A pose of Rime as an Action like those from Blender.
local function m_GameAction(p_Pose)
	local s_Joints, s_Samples = {}, {}

	for l_Joint in pairs(p_Pose.joints) do
		table.insert(s_Joints, l_Joint)
	end

	table.sort(s_Joints)

	for _, l_Joint in ipairs(s_Joints) do
		-- A joint without a turn or a place has none in the game either.
		local s_Turn, s_Place = p_Pose.joints[l_Joint].turn, p_Pose.joints[l_Joint].place

		table.move(type(s_Turn) == 'table' and s_Turn or { 0, 0, 0, 1 }, 1, 4, #s_Samples + 1, s_Samples)
		table.move(type(s_Place) == 'table' and s_Place or { 0, 0, 0 }, 1, 3, #s_Samples + 1, s_Samples)
		table.insert(s_Samples, 1)
	end

	return { handle = AssetCompiler:Put(json.encode({ id = p_Pose.name, name = p_Pose.name, frames = 1, rate = 30, joints = s_Joints,
		samples = s_Samples })), name = p_Pose.name, frames = 1, isGame = true }
end

---Gives a seat a pose of another seat of the game: { vehicle, seat, name }. His hips stay where they are. The push 'seatPose'
---brings the result.
function SeatPoses:UseGame(p_Player, p_Args)
	local s_Name = p_Player.name

	local s_Ok, s_Error = self:ReadGame(function(p_Error)
		local s_Player = PlayerManager:GetPlayerByName(s_Name)

		if s_Player == nil then
			return
		end

		local s_Changes, s_ChangeError = nil, p_Error

		if p_Error == nil then
			s_Changes, s_ChangeError = self:GameChanges(p_Args)
		end

		if s_Changes ~= nil then
			self:Build(s_Player, p_Args.vehicle, p_Args.seat, s_Changes)
		else
			GameplayCatalog:Push(s_Player, { event = 'seatPose', vehicle = p_Args.vehicle, seat = p_Args.seat, error = s_ChangeError })
		end
	end)

	return s_Ok and {} or nil, s_Error
end

---@return table|nil changes for Build, string|nil error
function SeatPoses:GameChanges(p_Args)
	local s_Seats, s_Error = self:Seats(p_Args.vehicle)

	for _, l_Seat in ipairs(s_Seats or {}) do
		if l_Seat.seat.instance:lower() == tostring(p_Args.seat.instance):lower() then
			local s_Pose = self.m_Game[l_Seat.isOpen and 'open' or 'closed'][p_Args.name]

			if s_Pose == nil then
				return nil, 'No vehicle of this level has this pose.'
			end

			-- The author's own hands stay.
			local s_First = l_Seat.pose ~= nil and l_Seat.pose.first or nil

			if s_First == nil or s_First.isGame then
				s_First = s_Pose.first ~= nil and l_Seat.camera ~= nil and m_GameAction(s_Pose.first)
			end

			return { third = m_GameAction(s_Pose.third), first = s_First, hips = s_Pose.row.hips,
				place = m_Add(l_Seat.sit, s_Pose.row.hips, -1) }
		end
	end

	return nil, s_Error or 'This vehicle does not have this seat.'
end

-- ---------------------------------------------------------------------------------------------
-- Build

---The builds in the notes of the seats.
---@param p_Records table the changes of GameplayEdits or the records of a project save
function SeatPoses:BuildsIn(p_Records)
	local s_Builds = {}

	for _, l_Record in pairs(p_Records) do
		if l_Record.field == '@' .. NOTE and l_Record.value.build ~= nil then
			table.insert(s_Builds, l_Record.value.build)
		end
	end

	return s_Builds
end

local function m_FindBuild(p_Builds, p_Key)
	for _, l_Build in ipairs(p_Builds) do
		if l_Build.key == p_Key then
			return l_Build
		end
	end

	return nil
end

---Rime's request for a pose, without its id, and what the note of the build keeps.
local function m_Request(p_Seat, p_Pose)
	local s_Numbers = p_Seat.isOpen and Stock.openStills or p_Pose.third.frames > 1 and Stock.loops or Stock.stills

	if s_Numbers == Stock.stills then
		-- A still pose also fits a number with a loop, but a loop needs it more.
		s_Numbers = { table.unpack(Stock.stills) }
		table.move(Stock.loops, 1, #Stock.loops, #s_Numbers + 1, s_Numbers)
	end

	local s_Request, s_Kept = {}, {}

	for _, l_Number in ipairs(s_Numbers) do
		local s_Row = Stock[p_Seat.isOpen and 'open' or 'closed'][l_Number]
		local s_Place = p_Pose.place or ZERO
		local s_Motions = { { controller = s_Row.name, action = p_Pose.third.handle, place = { s_Place.x, s_Place.y, s_Place.z } } }

		if p_Pose.first ~= nil then
			table.insert(s_Motions, { controller = s_Row.first, action = p_Pose.first.handle,
				place = { p_Seat.camera.x, p_Seat.camera.y, p_Seat.camera.z } })
		end

		table.insert(s_Request, { number = l_Number, motions = s_Motions })
		table.insert(s_Kept, { number = l_Number, package = s_Row.package })
	end

	local s_Key = { tostring(p_Seat.isOpen) }

	for i, l_Motion in ipairs(s_Request[1].motions) do
		local s_Action = i == 1 and p_Pose.third or p_Pose.first
		table.insert(s_Key, ('%s %.4f %.4f %.4f'):format(s_Action.isGame and s_Action.name or s_Action.handle, table.unpack(l_Motion.place)))
	end

	return s_Request, { key = table.concat(s_Key, ' '), isOpen = p_Seat.isOpen, numbers = s_Kept }
end

---Builds a pose, loads it for every player and gives it to the seat, as one undo step of the player. The push 'seatPose'
---brings { vehicle, seat, steps | error }.
---@param p_Changes table { third, first, place, hips }, what is new. The rest stays as it is, and with first = false
---the seat has no hands of its own. With isSeatMoved the seat and its cameras stay where they are. isMove goes to the push,
---because the steps belong to the edit that moved the seat. restore has the places { partition, instance, field } of the seat
---and its views that get their original value, and then they do not move with the soldier.
---@param p_Answer fun(p_Status: integer, p_Body: string)|nil for Blender
function SeatPoses:Build(p_Player, p_Vehicle, p_Seat, p_Changes, p_Answer)
	local s_Name = p_Player.name
	local s_Fail

	local function s_Finish(p_Status, p_Result, p_Text)
		self.m_Running[s_Fail] = nil
		p_Result.event, p_Result.vehicle, p_Result.seat, p_Result.isMove = 'seatPose', p_Vehicle, p_Seat, p_Changes.isMove
		GameplayCatalog:PushTo(s_Name, p_Result)

		if p_Answer ~= nil then
			m_Refuse(p_Answer, p_Status, p_Text or p_Result.error)
		end

		return p_Status == 200
	end

	function s_Fail(p_Error)
		m_Logger:Warning('A pose for a seat was not used: ' .. p_Error)

		return s_Finish(409, { error = p_Error })
	end

	if BuildTest:IsActive() then
		return s_Fail(BuildTest.RUNNING_ERROR)
	end

	local s_Seats, s_Error = self:Seats(p_Vehicle)
	local s_Seat = nil

	for _, l_Seat in ipairs(s_Seats or {}) do
		s_Seat = l_Seat.seat.instance:lower() == tostring(p_Seat.instance):lower() and l_Seat or s_Seat
	end

	if s_Seat == nil then
		return s_Fail(s_Error or 'This vehicle does not have this seat any more. Press Find Seats and pick it again.')
	end

	local s_Old = s_Seat.pose or {}
	local s_First = p_Changes.first

	if s_First == nil then
		s_First = s_Old.first
	end

	local s_Pose = { third = p_Changes.third or s_Old.third, first = s_First or nil, hips = p_Changes.hips or s_Old.hips,
		place = not s_Seat.isOpen and (p_Changes.place or s_Seat.place) or nil }

	if s_Pose.third == nil then
		return s_Fail('Send the pose that other players see first.')
	elseif s_Pose.first ~= nil and s_Seat.isOpen then
		return s_Fail('In a seat with the own weapon the soldier sees the hands of his weapon. Only other players see a pose there.')
	elseif s_Pose.first ~= nil and s_Seat.camera == nil then
		return s_Fail('This seat has no camera, so it has no first person view.')
	end

	local s_By = nil

	if s_Seat.isOpen then
		s_By = p_Changes.place and m_Add(p_Changes.place, s_Seat.place, -1)
	elseif not p_Changes.isSeatMoved and (p_Changes.third == nil or m_StockValue(s_Seat.seat, 'ShowSoldierInEntry')) then
		-- In a seat in which the game hides the soldier, his new pose says nothing about the cameras.
		s_By = m_Add(m_Add(s_Pose.place, s_Pose.hips or s_Seat.stockHips, 1), s_Seat.sit, -1)
	end

	-- Set moves the cameras with the soldier.
	if s_By ~= nil and s_Seat.camera ~= nil and not s_Seat.isCarried then
		s_Seat.camera = m_Add(s_Seat.camera, s_By, 1)
	end

	local s_Request, s_Build = m_Request(s_Seat, s_Pose)
	local s_Room = self:Room(s_Build, s_Seat.pose and s_Seat.pose.build)

	if s_Room ~= nil then
		return s_Fail(s_Room)
	end

	-- Blender sends nothing else before it has the answer.
	self.m_Running[s_Fail] = true

	local function s_Set()
		local s_Player = PlayerManager:GetPlayerByName(s_Name)

		if s_Player == nil then
			self.m_Running[s_Fail] = nil
			return
		end

		local s_Reply, s_OpError = GameplayEdits:Request(s_Player, { op = 'setSeatPose', kind = 'vehicle', scope = 'vehicle',
			path = GameplayCatalog:Path(VehicleRecords:Blueprint(p_Vehicle)), vehicle = p_Vehicle, seat = p_Seat, pose = s_Pose,
			by = s_By, restore = p_Changes.restore })

		if s_Reply == nil then
			s_Fail(s_OpError)
			return
		end

		BuildTest:Changed()
		GameplayEdits:PushChanges()
		s_Finish(200, { steps = s_Reply.steps }, 'Seat ' .. s_Seat.number .. ' has the new pose.')
	end

	local function s_Use()
		GameplayEdits:WhenReady(function()
			-- The level was closed in the meantime.
			if self.m_Running[s_Fail] == nil then
				return
			end

			local s_Ok, s_Error = pcall(s_Set)

			if not s_Ok then
				m_Logger:Error('Could not use a pose for a seat: ' .. tostring(s_Error))
				s_Fail('The server could not use the pose. Check the server log.')
			end
		end)
	end

	s_Pose.build = m_FindBuild(self:BuildsIn(GameplayEdits.m_Changes), s_Build.key) or m_FindBuild(self.m_Builds, s_Build.key)

	if s_Pose.build ~= nil then
		s_Use()
		return true
	end

	local s_Job = json.encode({ id = tostring(MathUtils:RandomGuid()):lower(), numbers = s_Request })
	local s_Ok, s_SubmitError = CompilerJobs:Submit('build_seat_pose', s_Job,
		function(p_Result)
			if p_Result.status ~= 200 then
				s_Fail(p_Result.message or 'Rime could not build the pose.')
				return
			end

			-- MountSuperBundle and BeginLoadData add the platform prefix.
			s_Build.name = json.decode(p_Result.report).superbundle:gsub('^[Ww]in32/', '')
			s_Build.toc, s_Build.sb = p_Result.outputs.toc, p_Result.outputs.sb
			s_Pose.build = s_Build

			local s_Added, s_AddError = StagedBundles:Add(s_Build.name, s_Build.toc, s_Build.sb, function(p_Error)
				if p_Error ~= nil then
					s_Fail(p_Error)
					return
				end

				table.insert(self.m_Builds, s_Build)
				s_Use()
			end)

			if not s_Added then
				s_Fail(s_AddError)
			end
		end)

	return s_Ok or s_Fail(s_SubmitError or 'The server has no asset compiler.')
end

---The game puts the steering wheel where the pose of the driver has it. An own pose has it anywhere, so there it keeps the place
---of its part.
---@param p_Seat table the vehicle's own record
---@param p_IsHeld boolean the driver has the pose of the game
---@return any ok, string|nil error
function SeatPoses:SetWheel(p_Op, p_Vehicle, p_Seat, p_IsHeld)
	local s_IsDriver, s_Wires, s_WasHeld = {}, {}, false

	for _, l_Wire in ipairs(p_Op:Get(p_Vehicle, 'EventConnections')) do
		if l_Wire.Source.instance == p_Seat.instance then
			s_IsDriver[l_Wire.Target.instance] = true
		end
	end

	for _, l_Wire in ipairs(p_Op:Get(p_Vehicle, 'PropertyConnections')) do
		if l_Wire.SourceFieldId == WHEEL and s_IsDriver[l_Wire.Source.instance] then
			s_WasHeld = true
		else
			table.insert(s_Wires, l_Wire)
		end
	end

	if s_WasHeld == p_IsHeld then
		return true
	end

	local s_Count = #s_Wires
	local s_Stock = GameplayEdits:OriginalOf({ partition = p_Vehicle.partition, instance = tostring(p_Vehicle.instance):lower() })

	for i, l_Wire in ipairs(p_IsHeld and GameplayEdits:StockValue(s_Stock, 'PropertyConnections') or {}) do
		local s_Driver = l_Wire.SourceFieldId == WHEEL and p_Op:Own(p_Vehicle, l_Wire.Source) or nil
		local s_Part = s_Driver ~= nil and s_IsDriver[s_Driver.instance] and p_Op:Own(p_Vehicle, l_Wire.Target) or nil

		if s_Part ~= nil then
			-- At its old place, so that the list is the one of the game again.
			table.insert(s_Wires, math.min(i, #s_Wires + 1),
				{ Source = s_Driver, Target = s_Part, SourceFieldId = WHEEL, TargetFieldId = l_Wire.TargetFieldId })
		end
	end

	-- Most seats have no steering wheel.
	return p_IsHeld and #s_Wires == s_Count or p_Op:Set(p_Vehicle, 'PropertyConnections', s_Wires)
end

---{ vehicle, seat, pose = the new note, or nil for the pose of the game, by = how far his hips move with the new pose }. His
---cameras go with them, but not in a turret. restore is that of Build.
function SeatPoses:Set(p_Op, p_Args)
	local s_Seat, s_Error = p_Op:Own(p_Args.vehicle, p_Args.seat)
	local s_Old = nil

	for _, l_Seat in ipairs(s_Seat and self:Seats(p_Args.vehicle) or {}) do
		s_Old = l_Seat.seat.instance:lower() == s_Seat.instance and l_Seat or s_Old
	end

	if s_Old == nil then
		return nil, s_Error or 'This vehicle does not have this seat.'
	end

	local s_Pose = p_Args.pose
	local s_Change, s_SetError = true, nil

	local s_By, s_Place = p_Args.by or ZERO, s_Old.place

	if s_Pose == nil then
		-- Back from a pose of another seat he sits as before it. Back from an own pose he keeps the place that the author gave him.
		if s_Old.pose ~= nil and s_Old.pose.third.isGame then
			s_Place = m_Add(s_Old.sit, s_Old.stockHips, -1)
		end

		s_By = s_Old.isOpen and m_Add(s_Place, s_Old.place, -1)
			or m_StockValue(s_Seat, 'ShowSoldierInEntry') and m_Add(m_Add(s_Place, s_Old.stockHips, 1), s_Old.sit, -1) or ZERO
	end

	if p_Args.restore ~= nil then
		for _, l_Target in ipairs(p_Args.restore) do
			if s_Change ~= nil then
				s_Change, s_SetError = p_Op:Set(l_Target, l_Target.field, GameplayEdits:StockValue(l_Target, l_Target.field))
			end
		end
	elseif not s_Old.isCarried and Vec3(s_By.x, s_By.y, s_By.z).magnitude > 0.0005 then
		s_Change, s_SetError = VehicleSeats:Shift(p_Op, p_Args.vehicle, p_Args.seat, s_By)
	end

	if s_Change ~= nil and not s_Old.isOpen then
		local s_Offset = ZERO

		if s_Pose == nil then
			s_Offset = m_Add(s_Place, s_Old.stockPlace, -1)
			local s_Stock = m_StockValue(s_Seat, 'SoldierOffset')

			-- The sums are not exact.
			if (Vec3(s_Stock.x, s_Stock.y, s_Stock.z) - Vec3(s_Offset.x, s_Offset.y, s_Offset.z)).magnitude < 0.001 then
				s_Offset = s_Stock
			end
		end

		s_Change, s_SetError = p_Op:Set(s_Seat, 'SoldierOffset', s_Offset)

		-- The game does not draw the soldiers in a tank, and in some seats not the player's own hands.
		for l_Field, l_IsSeen in pairs({ ShowSoldierInEntry = s_Pose ~= nil, Show1pSoldierInEntry = s_Pose ~= nil and s_Pose.first ~= nil }) do
			if s_Change ~= nil then
				s_Change, s_SetError = p_Op:Set(s_Seat, l_Field, l_IsSeen or m_StockValue(s_Seat, l_Field))
			end
		end
	end

	if s_Change ~= nil then
		s_Change, s_SetError = self:SetWheel(p_Op, p_Args.vehicle, s_Seat, s_Pose == nil)
	end

	if s_Change == nil then
		return nil, s_SetError
	end

	local s_Copy = GameplayEdits.m_Copies[s_Seat.instance]
	local s_Source = s_Copy ~= nil and s_Copy.source ~= nil and
		self:PoseOf({ partition = s_Copy.sourcePartition, instance = s_Copy.source }) or nil
	local s_Ok, s_NoteError = p_Op:Note(s_Seat, NOTE, s_Pose or s_Source and { isStock = true } or nil)

	return s_Ok and {} or nil, s_NoteError
end

-- ---------------------------------------------------------------------------------------------
-- Numbers

---The poses that seats have, for this level or a mod: { name, bundle, isOpen, numbers = { { number, package } }, seats }.
---@param p_Records table[] of GameplayEdits:CopiesAndNotes or a project save
function SeatPoses:List(p_Records)
	local s_Notes, s_Copies = {}, {}

	for _, l_Record in ipairs(p_Records) do
		if l_Record.scope == 'note' and l_Record.field == '@' .. NOTE then
			s_Notes[l_Record.instanceGuid:lower()] = { partition = l_Record.partition, pose = l_Record.value }
		elseif l_Record.kind == 'duplicate' then
			for _, l_Copy in ipairs(l_Record.copies or {}) do
				s_Copies[l_Copy.instance] = l_Copy
			end
		end
	end

	local s_Seats = {}

	for l_Guid, l_Note in pairs(s_Notes) do
		table.insert(s_Seats, { partition = l_Note.partition, instance = l_Guid, pose = l_Note.pose })
	end

	for l_Guid, l_Copy in pairs(s_Copies) do
		local s_Source = l_Copy

		while s_Notes[l_Guid] == nil and s_Source ~= nil and s_Source.source ~= nil do
			if s_Notes[s_Source.source] ~= nil then
				table.insert(s_Seats, { partition = l_Copy.sourcePartition, instance = l_Guid, pose = s_Notes[s_Source.source].pose })
				break
			end

			s_Source = s_Copies[s_Source.source]
		end
	end

	-- Every realm goes through them in this order.
	table.sort(s_Seats, function(p_A, p_B) return p_A.instance < p_B.instance end)

	local s_List, s_ByBuild = {}, {}

	for _, l_Seat in ipairs(s_Seats) do
		local s_Build = l_Seat.pose.build

		if s_Build ~= nil then
			if s_ByBuild[s_Build.name] == nil then
				s_ByBuild[s_Build.name] = { name = l_Seat.pose.third.name, bundle = s_Build.name, isOpen = s_Build.isOpen,
					numbers = s_Build.numbers, seats = {} }
				table.insert(s_List, s_ByBuild[s_Build.name])
			end

			table.insert(s_ByBuild[s_Build.name].seats, { partition = l_Seat.partition, instance = l_Seat.instance })
		end
	end

	return s_List
end

local function m_Key(p_IsOpen, p_Number)
	return (p_IsOpen and 'open ' or 'closed ') .. p_Number
end

---Gives every pose of the project a number that is free. One that has a number keeps it.
function SeatPoses:Assign()
	local s_Numbers, s_IsTaken = {}, {}

	for _, l_Pose in ipairs(self.m_List) do
		local s_Number = self.m_Numbers[l_Pose.bundle]

		if s_Number ~= nil then
			s_Numbers[l_Pose.bundle] = s_Number
			s_IsTaken[m_Key(l_Pose.isOpen, s_Number)] = true
		end
	end

	for _, l_Pose in ipairs(self.m_List) do
		local s_Best, s_BestRank = nil, 4

		for _, l_Number in ipairs(s_Numbers[l_Pose.bundle] == nil and ProjectLevel.FreeSeatNumbers(l_Pose.numbers) or {}) do
			local s_Key = m_Key(l_Pose.isOpen, l_Number)
			local s_Last = self.m_Last[s_Key]
			-- An undo can bring back a pose that was loaded before, so its number is the last one to take.
			local s_Rank = s_Last == l_Pose.bundle and 1 or self.m_IsAsked[l_Pose.bundle .. '_' .. l_Number] and 4 or s_Last == nil and 2 or 3

			if not s_IsTaken[s_Key] and s_Rank < s_BestRank then
				s_Best, s_BestRank = l_Number, s_Rank
			end
		end

		if s_Best ~= nil then
			s_Numbers[l_Pose.bundle] = s_Best
			s_IsTaken[m_Key(l_Pose.isOpen, s_Best)] = true
		end
	end

	self.m_Numbers = s_Numbers
end

---Why a pose cannot get a number, or nil.
---@param p_Build table
---@param p_Old table|nil the build that the seat has now
function SeatPoses:Room(p_Build, p_Old)
	local s_Free = ProjectLevel.FreeSeatNumbers(p_Build.numbers)
	local s_IsFree = {}
	local s_Count = 0

	for _, l_Number in ipairs(s_Free) do
		s_IsFree[l_Number] = true
	end

	for _, l_Pose in ipairs(self.m_List) do
		local s_IsLeft = p_Old ~= nil and l_Pose.bundle == p_Old.name and #l_Pose.seats == 1

		if l_Pose.isOpen == p_Build.isOpen and not s_IsLeft and s_IsFree[self.m_Numbers[l_Pose.bundle]] then
			s_Count = s_Count + 1
		end
	end

	if s_Count < #s_Free then
		return nil
	end

	local s_Kind = p_Build.isOpen and 'seats with the own weapon' or #p_Build.numbers == #Stock.loops and 'seats with a motion' or
		'closed seats'

	return ('The vehicles of this level leave %d numbers for the poses of %s, and %d other poses use them. ' ..
		'Give two seats the same pose, or use a level with fewer kinds of vehicles.'):format(#s_Free, s_Kind, s_Count)
end

---Why a seat shows the pose of the game in place of its own one, or nil.
function SeatPoses:Problem(p_Build)
	if not self.m_IsLoaded or self.m_Numbers[p_Build.name] ~= nil then
		return nil
	end

	return self:Room(p_Build) or StagedBundles:Refusal(p_Build.name) or 'Load the level again to see this pose.'
end

---Sends the poses of the project to every client, also to one that joins later. They change with the notes and the copies.
---@param p_Records table[] of GameplayEdits:CopiesAndNotes
function SeatPoses:Send(p_Records)
	self.m_List = self:List(p_Records)
	-- The author can change the seats of a vehicle of the game too.
	self.m_GameSeats = {}
	self:Update()
end

---Loads what the poses need, and then gives the seats their numbers.
function SeatPoses:Update()
	if not self.m_IsLoaded or self.m_Waiting > 0 then
		return
	end

	self:Assign()

	local s_List = {}

	for _, l_Pose in ipairs(self.m_List) do
		local s_Number = self.m_Numbers[l_Pose.bundle]
		local s_Part = l_Pose.bundle .. '_' .. tostring(s_Number)

		if s_Number ~= nil then
			table.insert(s_List, { seats = l_Pose.seats, number = s_Number })
		end

		if s_Number ~= nil and not self.m_IsAsked[s_Part] then
			self.m_IsAsked[s_Part] = true
			self.m_Last[m_Key(l_Pose.isOpen, s_Number)] = l_Pose.bundle
			self.m_Waiting = self.m_Waiting + 1

			StagedBundles:LoadPart(s_Part, function(p_Error)
				self.m_Waiting = self.m_Waiting - 1

				if p_Error ~= nil then
					m_Logger:Error('Could not load the pose of a seat: ' .. p_Error)
				end

				self:Update()
			end)
		end
	end

	if self.m_Waiting == 0 then
		self:Apply(s_List)
	end
end

---@param p_List table[] of ProjectLevel.SetSeatNumbers
function SeatPoses:Apply(p_List)
	local s_Json = json.encode(p_List)

	if s_Json == self.m_Sent then
		return
	end

	-- Who sits in a vehicle has the pose from the moment when he took the seat. So the vehicles with a changed seat make
	-- place for new ones, with the same people.
	local s_Numbers = {}

	for i, l_List in ipairs({ json.decode(self.m_Sent), p_List }) do
		for _, l_Pose in ipairs(l_List) do
			for _, l_Seat in ipairs(l_Pose.seats) do
				s_Numbers[l_Seat.instance] = s_Numbers[l_Seat.instance] or { seat = l_Seat }
				s_Numbers[l_Seat.instance][i] = math.tointeger(l_Pose.number)
			end
		end
	end

	for _, l_Change in pairs(self.m_IsLoaded and s_Numbers or {}) do
		local s_Seat = l_Change[1] ~= l_Change[2] and EbxEdits.Find(l_Change.seat) or nil

		if s_Seat ~= nil then
			VehicleRecords:BeforeWrite(EbxEdits.Typed(s_Seat), { 'antEntryEnumeration' })
		end
	end

	self.m_Sent = s_Json
	NetEvents:BroadcastRetainedLocal('SeatPoses:Numbers', s_Json)
	ProjectLevel.SetSeatNumbers(p_List)
	GameplayCatalog:Push(nil, { event = 'seatPoses' })
end

SeatPoses = SeatPoses()

return SeatPoses
