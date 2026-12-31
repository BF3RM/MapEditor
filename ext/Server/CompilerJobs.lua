---@class CompilerJobs
---Asset compiler jobs of the editor's files. Their results are dropped when the level goes away.
CompilerJobs = class 'CompilerJobs'

local GamePartitions = require 'GamePartitions'

function CompilerJobs:__init()
	self:OnLevelDestroy()

	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

function CompilerJobs:OnLevelDestroy()
	-- Compiler job id -> what to do with its result.
	self.m_Jobs = {}
end

---@param p_Request string the request as JSON text
---@param p_Done fun(p_Result: table) runs with the job's result, unless the level goes away first
---@param p_Source string|nil the stored document that the job works on
---@return boolean|nil ok, string|nil error
function CompilerJobs:Submit(p_Operation, p_Request, p_Done, p_Source)
	local _, s_Generation = AssetCompiler:Target()
	local s_Job, s_Reason = AssetCompiler:Submit(p_Operation, s_Generation, p_Request, p_Source)

	if not s_Job then
		return nil, s_Reason
	end

	self.m_Jobs[s_Job] = p_Done

	return true
end

---Has Rime read partitions of the game, for GamePartitions.Run.
---@param p_Names string[] names or guids
---@param p_Answer fun(p_Report: table|nil, p_Reason: string|nil)
function CompilerJobs:ReadPartitions(p_Names, p_Answer)
	local s_Ok, s_Reason = self:Submit('inspect', json.encode({ kind = 'partitions', partitions = p_Names }), function(p_Result)
		if p_Result.status == 200 then
			p_Answer(WithLuaCollectorPaused(function() return json.decode(p_Result.report) end))
		else
			p_Answer(nil, p_Result.message)
		end
	end)

	if not s_Ok then
		p_Answer(nil, s_Reason)
	end
end

---Runs a function that reads partitions of the game. Rime reads them while the server goes on.
---@param p_Function fun(p_Game: GamePartitions)
---@param p_Done function (problem, ...) problem is nil, or why p_Function could not end. The others are its results.
function CompilerJobs:RunWithGame(p_Function, p_Done)
	GamePartitions.Run(function()
		return p_Function(GamePartitions.New())
	end, function(p_Names, p_Answer)
		self:ReadPartitions(p_Names, p_Answer)
	end, function(p_Error, ...)
		if type(p_Error) == 'string' then
			print('Could not use the data of the game: ' .. p_Error)
			p_Error = { problem = 'An error stopped this. Check the server log.' }
		end

		p_Done(p_Error and p_Error.problem, ...)
	end)
end

---Whether every job that was submitted here is done.
function CompilerJobs:IsIdle()
	return next(self.m_Jobs) == nil
end

function CompilerJobs:OnEngineUpdate()
	for l_Job, l_Done in pairs(self.m_Jobs) do
		local s_Result = AssetCompiler:PollJob(l_Job)

		if s_Result ~= nil then
			self.m_Jobs[l_Job] = nil
			l_Done(s_Result)
			return
		end
	end
end

CompilerJobs = CompilerJobs()

return CompilerJobs
