---@class DevVehicleDrives
---Dev-only RCON verbs that measure the stock vehicles for VehicleDrives.lua (ME_CONFIG.DEV_RCON_HARNESS).
---tools/measure_vehicles.py runs them:
---
---  mapeditor.drives catalog                every vehicle blueprint of the game, { waits } until the answer is there
---  mapeditor.drives load <itemJson>        a vehicle of another level into this one, { waits } until it is there
---  mapeditor.drives kind <partition guid>  { kind } of a loaded vehicle
---  mapeditor.drives start <argsJson>       { vehicle = its partition guid, starts = [[x, y, z, forward x, forward z], ...],
---                                          sets = [{ factor name = factor, ... }, ...] }: one drive for each set. As many
---                                          drive at the same time as there are starts
---  mapeditor.drives take                   { left, results = { set index = result } } since the last call
---  mapeditor.drives time <factor>          how fast the time of the game runs
DevVehicleDrives = class 'DevVehicleDrives'

local EbxEdits = require '__shared/EbxEdits'

function DevVehicleDrives:__init()
	self.m_Answers = {}
	self:OnLevelDestroy()
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

function DevVehicleDrives:OnLevelDestroy()
	-- Partition guid -> the copies that drive beside each other.
	self.m_Copies = {}
	self.m_Sets = {}
	self.m_Next = 1
	self.m_Results = {}
	self.m_Left = 0
end

---Starts p_Ask at the first call with a key and gives its answer in a later one.
function DevVehicleDrives:Once(p_Key, p_Ask)
	if self.m_Answers[p_Key] == nil then
		self.m_Answers[p_Key] = { waits = true }
		p_Ask(function(p_Answer) self.m_Answers[p_Key] = p_Answer end)
	end

	return self.m_Answers[p_Key]
end

local function m_Catalog(p_Done)
	local s_Request = { kind = 'catalog', search = '', offset = 0, limit = 200, category = '', type = 'VehicleBlueprint' }
	local s_Ok, s_Error = CompilerJobs:Submit('inspect', json.encode(s_Request), function(p_Result)
		local s_Page = p_Result.status == 200 and json.decode(p_Result.report) or { error = p_Result.message }

		-- The list of all files is made at the first question.
		if s_Page.indexing then
			m_Catalog(p_Done)
		else
			p_Done(s_Page)
		end
	end)

	if not s_Ok then
		p_Done({ error = s_Error })
	end
end

local function m_Blueprint(p_Partition)
	local s_Partition = ResourceManager:FindDatabasePartition(Guid(p_Partition))

	return s_Partition ~= nil and VehicleBlueprint(s_Partition.primaryInstance) or nil
end

---Copies of a vehicle with their own records, as one addition to the level.
local function m_Copy(p_Blueprint, p_Count)
	local s_Lists, s_Copies = {}, {}

	for i = 1, p_Count do
		s_Copies[i] = { partition = tostring(p_Blueprint.partitionGuid):lower(), instance = tostring(GenerateGuid()):lower() }
		s_Lists[i] = { { op = 'duplicate', target = EbxEdits.Reference(p_Blueprint), guid = s_Copies[i].instance, register = true,
			edits = { { op = 'copy', path = {}, follow = 'partition' } } } }
	end

	local _, s_Error = next(RegisteredCopies:Add(s_Lists))

	return s_Copies, s_Error
end

function DevVehicleDrives:Start(p_Args)
	local s_Stock = m_Blueprint(p_Args.vehicle)

	if s_Stock == nil then
		error('The level does not have ' .. p_Args.vehicle)
	end

	if self.m_Copies[p_Args.vehicle] == nil then
		local s_Copies, s_Error = m_Copy(s_Stock, #p_Args.starts)

		if s_Error ~= nil then
			error(s_Error)
		end

		self.m_Copies[p_Args.vehicle] = s_Copies
	end

	self.m_Sets, self.m_Next, self.m_Results, self.m_Left = p_Args.sets, 1, {}, #p_Args.sets
	local s_Kind = VehicleHandling.KindOf(s_Stock)

	for i, l_Start in ipairs(p_Args.starts) do
		local s_Forward = Vec3(l_Start[4], 0, l_Start[5]):Normalize()
		self:DriveNext(self.m_Copies[p_Args.vehicle][i], s_Kind, LinearTransform(Vec3(s_Forward.z, 0, -s_Forward.x), Vec3(0, 1, 0),
			s_Forward, Vec3(l_Start[1], l_Start[2], l_Start[3])))
	end

	return {}
end

function DevVehicleDrives:DriveNext(p_Copy, p_Kind, p_Start)
	local s_Index = self.m_Next
	local s_Factors = self.m_Sets[s_Index]

	if s_Factors == nil then
		return
	end

	self.m_Next = s_Index + 1
	local s_Written = {}

	for l_Factor, l_Value in pairs(s_Factors) do
		for _, l_Target in ipairs(VehicleHandling:Targets(VehicleRecords:Tree(p_Copy), l_Factor)) do
			local s_Path = GameplayEdits.PathOf(l_Target.field)
			local s_Stock = GameplayEdits:CurrentValue(l_Target, l_Target.field)
			table.insert(s_Written, 1, { l_Target, s_Path, s_Stock })
			assert(EbxEdits.Write(EbxEdits.Find(l_Target), { op = 'set', path = s_Path, value = VehicleHandling.Scaled(s_Stock, l_Target, l_Value) }))
		end
	end

	local function Done(p_Result, p_Error)
		for _, l_Written in ipairs(s_Written) do
			EbxEdits.Write(EbxEdits.Find(l_Written[1]), { op = 'set', path = l_Written[2], value = l_Written[3] })
		end

		self.m_Results[tostring(s_Index)] = p_Result or { error = p_Error }
		self.m_Left = self.m_Left - 1
		self:DriveNext(p_Copy, p_Kind, p_Start)
	end

	local s_Drive, s_Error = VehicleDrive:Start(EbxEdits.Typed(EbxEdits.Find(p_Copy)), p_Kind, p_Start, Done)

	if s_Drive == nil then
		Done(nil, s_Error)
	end
end

function DevVehicleDrives:Command(p_Args)
	local s_Verb, s_Json = p_Args[1], p_Args[2]

	if s_Verb == 'catalog' then
		return self:Once('catalog', m_Catalog)
	elseif s_Verb == 'load' then
		local s_Item = json.decode(s_Json)

		return self:Once(s_Item.id, function(p_Done)
			-- Load tells its player about a large one.
			local s_Player = PlayerManager:GetPlayerByName('Loader') or PlayerManager:CreatePlayer('Loader', TeamId.Team1, SquadId.SquadNone)
			ProjectObjects:Load(s_Player, s_Item, function(p_Error) p_Done({ error = p_Error }) end)
		end)
	elseif s_Verb == 'kind' then
		return { kind = VehicleHandling.KindOf(m_Blueprint(s_Json)) }
	elseif s_Verb == 'start' then
		return WithLuaCollectorPaused(function() return self:Start(json.decode(s_Json)) end)
	elseif s_Verb == 'take' then
		local s_Results = self.m_Results
		self.m_Results = {}

		return { left = self.m_Left, results = s_Results }
	elseif s_Verb == 'time' then
		local s_Settings = GameTimeSettings(ResourceManager:GetSettings('GameTimeSettings'))
		s_Settings.timeScale = tonumber(s_Json)
		s_Settings.clampTicks = math.max(2, math.ceil(2 * tonumber(s_Json)))

		return {}
	end

	error('unknown verb ' .. tostring(s_Verb))
end

function DevVehicleDrives:Register(p_Harness)
	p_Harness:Register('mapeditor.drives', function(_, p_Args) return { 'OK', json.encode(self:Command(p_Args)) } end)
end

DevVehicleDrives = DevVehicleDrives()

return DevVehicleDrives
