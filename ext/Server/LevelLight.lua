---@class LevelLight
---The indirect light of a built mod. The author turns it on in the build window. The mod is complete without it, so
---AssetCompiler:BakeLight runs after the build, and the author can go on with the work. The light goes into the mod
---(data.light of ProjectLevel) and into Test Build.
LevelLight = class 'LevelLight'

---@type Logger
local m_Logger = Logger("LevelLight", false)

function LevelLight:__init()
	-- The mod of the last build: { player, path, id, level, testLevel, name }. testLevel is the level that Test Build
	-- plays a new map on, name the one of the superbundle.
	self.m_Mod = nil
	-- What the author sees: { status, step, message }. status is '' | 'baking' | 'success' | 'error'. step is that of
	-- AssetCompiler:PollLight.
	self.m_Status = { status = '' }
	-- The light that Test Build has, one of AssetCompiler:PollLight.
	self.m_Light = nil

	NetEvents:Subscribe('LevelLight:Bake', self, self.OnBake)
	NetEvents:Subscribe('ClientTransactionManager:ClientReady', self, self.OnClientReady)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
end

local function LevelPath(p_MapName)
	local s_Name = p_MapName:gsub('.*/', ''):lower()

	return 'levels/' .. s_Name .. '/' .. s_Name
end

---AssetServer: a build is about to replace the mod.
function LevelLight:Forget()
	AssetCompiler:StopLight()

	if self.m_Light ~= nil then
		BuildTest:SetLight(self.m_Mod.id, nil)
		self:Discard(self.m_Light)
		self.m_Light = nil
	end

	if self.m_Mod ~= nil then
		self:Show({ status = '' })
		self.m_Mod = nil
	end
end

function LevelLight:Discard(p_Light)
	AssetCompiler:Discard(p_Light.toc)
	AssetCompiler:Discard(p_Light.sb)
end

---AssetServer: the mod is built.
---@param p_Build table levelBuild of AssetServer
function LevelLight:Built(p_Build, p_Path)
	local s_Id = BuildTest.BuildId(p_Build.header)

	self.m_Mod = {
		player = p_Build.player,
		path = p_Path,
		id = s_Id,
		level = LevelPath(p_Build.map or p_Build.header.mapName),
		testLevel = p_Build.map and LevelPath(p_Build.header.mapName),
		-- The game keeps the files of a name that it knows, so each build has its own.
		name = 'light_' .. s_Id
	}
end

function LevelLight:Show(p_Status)
	self.m_Status = p_Status

	local s_Player = PlayerManager:GetPlayerByName(self.m_Mod.player)

	if s_Player then
		self:OnClientReady(s_Player)
	end
end

function LevelLight:OnClientReady(p_Player)
	if self.m_Mod ~= nil and self.m_Mod.player == p_Player.name then
		NetEvents:SendToLocal('LevelLight:Status', p_Player, self.m_Status)
	end
end

---The author wants the light in the mod, or not any more.
function LevelLight:OnBake(p_Player, p_IsWanted)
	-- The bake can have ended since the last update.
	self:OnEngineUpdate()

	if self.m_Mod == nil or self.m_Status.status == 'success' then
		return
	end

	self.m_Mod.player = p_Player.name

	if not p_IsWanted then
		AssetCompiler:StopLight()
		self:Show({ status = '' })
		return
	end

	local s_Lights = { { level = self.m_Mod.level, superbundle = self.m_Mod.name } }

	if self.m_Mod.testLevel then
		table.insert(s_Lights, { level = self.m_Mod.testLevel, superbundle = self.m_Mod.name .. '_test' })
	end

	local s_Refusal = AssetCompiler:BakeLight(self.m_Mod.path, s_Lights)

	if s_Refusal ~= nil then
		self:Show({ status = 'error', message = s_Refusal })
		return
	end

	m_Logger:Write('Baking the light of ' .. self.m_Mod.path)
	self:Show({ status = 'baking', step = 1 })
end

function LevelLight:OnEngineUpdate()
	if self.m_Status.status ~= 'baking' then
		return
	end

	local s_Progress = AssetCompiler:PollLight()

	if s_Progress == nil then
		return
	elseif not s_Progress.done then
		if s_Progress.step ~= self.m_Status.step then
			self:Show({ status = 'baking', step = s_Progress.step })
		end
	elseif s_Progress.error ~= nil then
		self:Show({ status = 'error', message = s_Progress.error })
	else
		local s_Lights = s_Progress.lights
		self.m_Light = s_Lights[#s_Lights]
		BuildTest:SetLight(self.m_Mod.id, self.m_Light)

		-- The mod has its own copy, and the test of a new map uses the second light.
		if #s_Lights > 1 then
			self:Discard(s_Lights[1])
		end

		local s_Size = s_Lights[1].bytes / 1048576
		local s_Lines = { 'It adds ' .. (s_Size < 0.1 and 'less than 0.1' or string.format('%.1f', s_Size)) .. ' MB, which every player downloads.' }
		table.move(s_Progress.notes, 1, #s_Progress.notes, 2, s_Lines)
		self:Show({ status = 'success', message = table.concat(s_Lines, '\n') })
	end
end

LevelLight = LevelLight()

return LevelLight
