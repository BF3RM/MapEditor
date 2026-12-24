-- DEV_LOAD_PROFILE: how much of a level load is MapEditor's own Lua.
--
-- While a level loads the server's game thread sends nothing to its clients, and a client drops after ~8 s of
-- silence. A plain level reload on the Docker server was silent 0.25 s; with MapEditor 6.7 s (vu-devenv,
-- docs/mapeditor-docker.md). This wraps every Events:Subscribe / Hooks:Install handler MapEditor registers and sums
-- the wall time each one takes from Level:Destroy to Level:Loaded, then prints the top entries. Off unless
-- ME_CONFIG.DEV_LOAD_PROFILE: the wrapper costs two clock reads per call.
--
-- A hook handler that calls p_Hook:Call() (EntityFactory:Create) includes the engine's own work in its time.

if not ME_CONFIG or not ME_CONFIG.DEV_LOAD_PROFILE then
	return
end

local s_RealEvents = Events
local s_RealHooks = Hooks
local s_Stats = {}
local s_WindowStart = nil

local function Now()
	return SharedUtils:GetTimeMS()
end

local function Where(p_Fn)
	if debug ~= nil and debug.getinfo ~= nil then
		local s_Info = debug.getinfo(p_Fn, 'S')

		if s_Info then
			return (s_Info.short_src or '?'):gsub('^.*/', '') .. ':' .. tostring(s_Info.linedefined)
		end
	end

	return tostring(p_Fn)
end

-- Exclusive time: handlers nest (EntityFactory:Create calls p_Hook:Call(), which creates child entities and runs
-- this hook again; a blueprint creation runs entity creations), so each handler's time minus the time of the
-- handlers that ran inside it. `incl` keeps the inclusive time of the outermost calls.
local s_Depth = 0
local s_ChildMs = { [0] = 0 }

local function Wrap(p_Key, p_Fn)
	return function(...)
		local s_T0 = Now()
		s_Depth = s_Depth + 1
		s_ChildMs[s_Depth] = 0
		local s_Ret = table.pack(p_Fn(...))
		local s_Elapsed = Now() - s_T0
		local s_Self = s_Elapsed - s_ChildMs[s_Depth]
		s_Depth = s_Depth - 1
		s_ChildMs[s_Depth] = (s_ChildMs[s_Depth] or 0) + s_Elapsed
		local s_Stat = s_Stats[p_Key]

		if s_Stat == nil then
			s_Stat = { ms = 0, n = 0, incl = 0 }
			s_Stats[p_Key] = s_Stat
		end

		s_Stat.ms = s_Stat.ms + s_Self
		if s_Depth == 0 then
			s_Stat.incl = s_Stat.incl + s_Elapsed
		end
		s_Stat.n = s_Stat.n + 1
		return table.unpack(s_Ret, 1, s_Ret.n)
	end
end

-- (name, fn) or (name, context, fn); the context form calls fn(context, ...)
local function WrapArgs(p_Prefix, p_Name, ...)
	local s_Args = table.pack(...)
	local s_Fn = s_Args[s_Args.n]

	if type(s_Fn) == 'function' then
		s_Args[s_Args.n] = Wrap(p_Prefix .. p_Name .. ' ' .. Where(s_Fn), s_Fn)
	end

	return table.unpack(s_Args, 1, s_Args.n)
end

local function Proxy(p_Real, p_Methods)
	return setmetatable(p_Methods, {
		__index = function(_, p_Key)
			local s_Value = p_Real[p_Key]

			if type(s_Value) == 'function' then
				return function(_, ...) return s_Value(p_Real, ...) end
			end

			return s_Value
		end
	})
end

local function Report(p_Label)
	local s_Rows = {}
	local s_Total = 0

	for l_Key, l_Stat in pairs(s_Stats) do
		table.insert(s_Rows, { key = l_Key, ms = l_Stat.ms, n = l_Stat.n, incl = l_Stat.incl })
		s_Total = s_Total + l_Stat.ms
	end

	table.sort(s_Rows, function(a, b) return a.ms > b.ms end)
	local s_Window = s_WindowStart and (Now() - s_WindowStart) or -1
	print(string.format('[LoadProfile] %s: window %.0f ms, MapEditor handlers %.0f ms self time (engine work inside p_Hook:Call() included)',
		p_Label, s_Window, s_Total))

	for i = 1, math.min(15, #s_Rows) do
		print(string.format('[LoadProfile]   self %7.0f ms  outer %7.0f ms %7d calls  %s', s_Rows[i].ms, s_Rows[i].incl, s_Rows[i].n, s_Rows[i].key))
	end

	s_Stats = {}
	s_Depth = 0
	s_ChildMs = { [0] = 0 }
end

Events = Proxy(s_RealEvents, {
	Subscribe = function(_, p_Name, ...)
		return s_RealEvents:Subscribe(p_Name, WrapArgs('event ', p_Name, ...))
	end
})

Hooks = Proxy(s_RealHooks, {
	Install = function(_, p_Name, p_Priority, ...)
		return s_RealHooks:Install(p_Name, p_Priority, WrapArgs('hook ', p_Name, ...))
	end
})

-- Registered on the real objects: these are the measurement, not part of it.
s_RealEvents:Subscribe('Level:Destroy', function()
	Report('since the last report (until Level:Destroy)')
	s_WindowStart = Now()
end)

-- Report on the first update after Level:Loaded, so MapEditor's own Level:Loaded handlers (which run after this
-- module's, it is required first) are inside the window.
local s_ReportPending = false

s_RealEvents:Subscribe('Level:Loaded', function()
	s_ReportPending = true
end)

s_RealEvents:Subscribe('Engine:Update', function()
	if s_ReportPending then
		s_ReportPending = false
		Report('Level:Destroy -> first update after Level:Loaded')
		s_WindowStart = Now()
	end
end)

print('[LoadProfile] on: timing every MapEditor event/hook handler per level load')
