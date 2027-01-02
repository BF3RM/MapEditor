-- Offline test (no game): the lighting presets of the viewport menu (ext/Client/LightingPresets.lua), with a
-- stand-in for VEManager that keeps what is on, in the order it was made.
-- Run from the MapEditor root with Lua 5.4.
function class()
	local s_Class = {}
	s_Class.__index = s_Class
	return setmetatable(s_Class, { __call = function(_, ...)
		local s_Object = setmetatable({}, s_Class)
		if s_Object.__init then s_Object:__init(...) end
		return s_Object
	end })
end

function Logger() return { Write = function() end } end

-- A preset is its table here, the page sends plain strings.
json = { decode = function(p_Value)
	if p_Value == 'broken' then error('not JSON') end
	return p_Value
end }

local m_Handlers = {}
local m_On = {} -- what VEManager shows, the newest last

local function Remove(p_Name)
	for i = #m_On, 1, -1 do
		if m_On[i] == p_Name then table.remove(m_On, i) end
	end
end

local m_Delayed -- with a table here, events reach other mods later
Events = {
	Subscribe = function(_, p_Name, p_Self, p_Function)
		m_Handlers[p_Name] = function(...) p_Function(p_Self, ...) end
	end,
	Dispatch = function(_, p_Name, ...)
		if p_Name == 'VEManager:EnablePreset' or p_Name == 'VEManager:FadeIn' then
			Remove(...)
			table.insert(m_On, (...))
		elseif p_Name == 'VEManager:DisablePreset' or p_Name == 'VEManager:FadeOut' then
			Remove(...)
		end
		if m_Delayed then
			table.insert(m_Delayed, table.pack(p_Name, ...))
		elseif m_Handlers[p_Name] then
			m_Handlers[p_Name](...)
		end
	end
}
NetEvents = { Subscribe = function() end }

local m_Page -- the last thing the page got
WebUpdater = { AddUpdate = function(_, p_Path, p_Payload)
	assert(p_Path == 'SetLightingPresets')
	m_Page = p_Payload
end }

dofile('ext/Client/LightingPresets.lua')

local function Expect(p_List, p_Want, p_What)
	local s_Got = table.concat(p_List, ', ')
	assert(s_Got == p_Want, p_What .. ': got "' .. s_Got .. '", want "' .. p_Want .. '"')
end

local function Show(p_Name) Events:Dispatch('MapEditor:ShowLightingPreset', p_Name) end

local function LoadLevel()
	Events:Dispatch('VEManager:RegisterPreset', 'Storm', { Sky = {}, OutdoorLight = {} })
	Events:Dispatch('VEManager:RegisterPreset', 'Night', { OutdoorLight = {} })
	Events:Dispatch('VEManager:RegisterPreset', 'LowHealthState', { Vignette = {} })
	Events:Dispatch('VEManager:RegisterPreset', 'Broken', 'broken')
	m_On = { 'Vanilla' }
	-- the other mod gets PresetsLoaded before the editor does
	Events:Dispatch('VEManager:EnablePreset', 'Storm')
	Events:Dispatch('VEManager:PresetsLoaded')
end

-- Without VEManager: nothing to show, nothing happens.
Events:Dispatch('MapEditor:RequestLightingPresets')
assert(m_Page.ready == false)
Show('Vanilla')
Expect(m_On, '', 'without VEManager')

LoadLevel()
Expect(m_Page.map, 'Storm, Night', 'only lighting is listed')
assert(m_Page.ready and m_Page.shown == 'Storm' and not m_Page.previewing)

-- A switch replaces the preset and keeps the level's own lighting below it.
Show('Night')
Expect(m_On, 'Vanilla, Night', 'switch')
assert(m_Page.shown == 'Night' and m_Page.previewing)
Show('Night')
Expect(m_On, 'Vanilla, Night', 'the same again')
Show('DefaultNight')
Expect(m_On, 'Vanilla, DefaultNight', 'a preset of VEManager')
Show('Vanilla')
Expect(m_On, 'Vanilla', 'the level itself')
assert(m_Page.shown == 'Vanilla')
Show('LowHealthState')
Show('Nothing')
Expect(m_On, 'Vanilla', 'a name that is not in the list')

-- Effects of other mods come and go without a change in the list.
Events:Dispatch('VEManager:FadeIn', 'LowHealthState', 100)
assert(m_Page.shown == 'Vanilla')
Events:Dispatch('VEManager:FadeOut', 'LowHealthState', 100)

Events:Dispatch('MapEditor:RestoreLighting')
Expect(m_On, 'Vanilla, Storm', 'back to the game')
assert(m_Page.shown == 'Storm' and not m_Page.previewing)

-- The game switches itself: RealityMod fades one out and the other in.
Events:Dispatch('VEManager:FadeOut', 'Storm', 0)
Events:Dispatch('VEManager:FadeIn', 'Night', 0)
assert(m_Page.shown == 'Night' and not m_Page.previewing)
Events:Dispatch('VEManager:FadeTo', 'Night', 1, 0, 100)
assert(m_Page.shown == 'Vanilla')
Events:Dispatch('VEManager:SetVisibility', 'Night', 0.5)
assert(m_Page.shown == 'Night')

-- The same result when the editor's own events come back late.
m_Delayed = {}
LightingPresets:OnShowPreset('Storm')
LightingPresets:OnShowPreset('DefaultNoon')
Expect(m_On, 'Vanilla, DefaultNoon', 'two quick switches')
m_Delayed = nil

-- A new level starts empty.
LightingPresets:OnLevelDestroy()
Events:Dispatch('MapEditor:RequestLightingPresets')
assert(m_Page.ready == false and #m_Page.map == 0 and not m_Page.previewing)
LoadLevel()
Expect(m_Page.map, 'Storm, Night', 'the next level')

print('lighting_presets_test: OK')
