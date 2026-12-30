---@class LightingPresets
---@overload fun():LightingPresets
---The list behind the "Lighting" menu of the viewport: the lighting presets the VEManager mod knows for
---this level, and switching between them.
---
---VEManager has no event that lists its presets, but every mod hands them over with an event of its own
---(VEManager:RegisterPreset) before the level is loaded, and shows and hides them with events too. Those
---events reach every mod, so this class keeps the list by listening. It never changes a preset, and a switch
---is only seen by this player.
LightingPresets = class 'LightingPresets'

---@type Logger
local m_Logger = Logger("LightingPresets", false)

-- VEManager makes this one from the level's own lighting and shows it at every level load. Presets of a map
-- are shown on top of it, so it stays on.
local LEVEL_PRESET = 'Vanilla'

-- What VEManager brings itself. These are not registered with an event.
local BUILT_IN_PRESETS = { 'DefaultMorning', 'DefaultNoon', 'DefaultEvening', 'DefaultNight', 'DefaultLateNight' }

function LightingPresets:__init()
	self:RegisterVars()
	self:RegisterEvents()
end

function LightingPresets:RegisterVars()
	-- VEManager has built its presets, they can be shown now.
	self.m_Ready = false
	---@type string[] presets other mods registered for this level
	self.m_Presets = {}
	---@type string[] presets that are on, the last one is on top
	self.m_Shown = {}
	---@type string[]|nil what was on before the first switch in the editor
	self.m_BeforePreview = nil
end

function LightingPresets:RegisterEvents()
	Events:Subscribe('VEManager:RegisterPreset', self, self.OnRegisterPreset)
	Events:Subscribe('VEManager:PresetsLoaded', self, self.OnPresetsLoaded)

	-- Every way VEManager has to turn a preset on or off.
	Events:Subscribe('VEManager:EnablePreset', self, self.OnPresetOn)
	Events:Subscribe('VEManager:DisablePreset', self, self.OnPresetOff)
	Events:Subscribe('VEManager:FadeIn', self, self.OnPresetOn)
	Events:Subscribe('VEManager:FadeOut', self, self.OnPresetOff)
	Events:Subscribe('VEManager:SetVisibility', self, self.OnSetVisibility)
	Events:Subscribe('VEManager:FadeTo', self, self.OnFadeTo)
	NetEvents:Subscribe('VEManager:EnablePreset', self, self.OnPresetOn)

	Events:Subscribe('MapEditor:RequestLightingPresets', self, self.SendToUI)
	Events:Subscribe('MapEditor:ShowLightingPreset', self, self.OnShowPreset)
	Events:Subscribe('MapEditor:RestoreLighting', self, self.Restore)
end

function LightingPresets:OnLevelDestroy()
	self:RegisterVars()
end

---@param p_List string[]
---@param p_Name string
---@return integer|nil
local function _IndexOf(p_List, p_Name)
	for l_Index, l_Name in ipairs(p_List) do
		if l_Name == p_Name then
			return l_Index
		end
	end
end

---Mods also register effects as presets: pain, suppression, blurred menus. Only lighting has a sun or a sky.
---@param p_Json string
---@return boolean
local function _IsLighting(p_Json)
	local s_Ok, s_Preset = pcall(function() return json.decode(p_Json) end)

	return s_Ok and type(s_Preset) == 'table' and (s_Preset.OutdoorLight ~= nil or s_Preset.Sky ~= nil)
end

---@param p_Name string
---@param p_Json string
function LightingPresets:OnRegisterPreset(p_Name, p_Json)
	-- VEManager builds its presets once, right after the level load. It cannot show what comes later.
	if self.m_Ready or _IndexOf(self.m_Presets, p_Name) or not _IsLighting(p_Json) then
		return
	end

	table.insert(self.m_Presets, p_Name)
end

function LightingPresets:OnPresetsLoaded()
	self.m_Ready = true

	-- VEManager shows it without an event. It goes to the bottom, another mod may have got this event first
	-- and shown its own preset already.
	if not _IndexOf(self.m_Shown, LEVEL_PRESET) then
		table.insert(self.m_Shown, 1, LEVEL_PRESET)
	end

	m_Logger:Write(#self.m_Presets .. " lighting presets for this level")
	self:SendToUI()
end

---@param p_Name string
---@return boolean
function LightingPresets:IsKnown(p_Name)
	return p_Name == LEVEL_PRESET or _IndexOf(self.m_Presets, p_Name) ~= nil or _IndexOf(BUILT_IN_PRESETS, p_Name) ~= nil
end

---@param p_Name string
function LightingPresets:OnPresetOn(p_Name)
	if not self:IsKnown(p_Name) or _IndexOf(self.m_Shown, p_Name) then
		return
	end

	table.insert(self.m_Shown, p_Name)
	self:SendToUI()
end

---@param p_Name string
function LightingPresets:OnPresetOff(p_Name)
	local s_Index = _IndexOf(self.m_Shown, p_Name)

	if s_Index == nil then
		return
	end

	table.remove(self.m_Shown, s_Index)
	self:SendToUI()
end

---@param p_Name string
---@param p_Visibility number
function LightingPresets:OnSetVisibility(p_Name, p_Visibility)
	if (tonumber(p_Visibility) or 0) > 0 then
		self:OnPresetOn(p_Name)
	else
		self:OnPresetOff(p_Name)
	end
end

---@param p_Name string
---@param p_From number|nil
---@param p_To number
function LightingPresets:OnFadeTo(p_Name, p_From, p_To)
	self:OnSetVisibility(p_Name, p_To)
end

---Leaves exactly these presets on, the last one on top.
---@param p_Names string[]
function LightingPresets:Apply(p_Names)
	-- Going through a copy, the events below change the list.
	for _, l_Name in ipairs({ table.unpack(self.m_Shown) }) do
		-- The level's own lighting only goes off when it is not wanted. Presets on top of it are made anew,
		-- of two presets with the same priority the newer one wins.
		if l_Name ~= LEVEL_PRESET or not _IndexOf(p_Names, LEVEL_PRESET) then
			Events:Dispatch('VEManager:DisablePreset', l_Name)
			self:OnPresetOff(l_Name)
		end
	end

	for _, l_Name in ipairs(p_Names) do
		if not _IndexOf(self.m_Shown, l_Name) then
			Events:Dispatch('VEManager:EnablePreset', l_Name)
			self:OnPresetOn(l_Name)
		end
	end
end

---@param p_Json string the name of a preset
function LightingPresets:OnShowPreset(p_Json)
	local s_Ok, s_Name = pcall(function() return json.decode(p_Json) end)

	if not s_Ok or type(s_Name) ~= 'string' or not self.m_Ready or not self:IsKnown(s_Name) then
		return
	end

	if self.m_BeforePreview == nil then
		self.m_BeforePreview = { table.unpack(self.m_Shown) }
	end

	self:Apply(s_Name == LEVEL_PRESET and { LEVEL_PRESET } or { LEVEL_PRESET, s_Name })
	self:SendToUI()
end

---Back to what the game showed before the first switch.
function LightingPresets:Restore()
	if self.m_BeforePreview == nil then
		return
	end

	local s_Names = self.m_BeforePreview
	self.m_BeforePreview = nil
	self:Apply(s_Names)
	self:SendToUI()
end

function LightingPresets:SendToUI()
	WebUpdater:AddUpdate('SetLightingPresets', {
		ready = self.m_Ready,
		level = LEVEL_PRESET,
		map = self.m_Presets,
		builtIn = BUILT_IN_PRESETS,
		shown = self.m_Shown[#self.m_Shown],
		previewing = self.m_BeforePreview ~= nil
	}, true)
end

LightingPresets = LightingPresets()

return LightingPresets
