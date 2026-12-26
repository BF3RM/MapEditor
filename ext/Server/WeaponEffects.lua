---@class WeaponEffects
---The effects that a weapon or a gun of a vehicle plays when it fires, and the effects and sounds of its projectile on the
---surfaces of the open level. In the args of the ops, weapon is the weapon's unlock, or vehicle the vehicle's blueprint.
---
---A hit shows what the level's material grid has for the material of the projectile and the material of the surface. Many
---weapons share both. The author's own choices are the note 'impacts' of the projectile, a list of { surface, effect, sound }.
---surface is a physics material index, effect a reference, empty for no effect, and sound a recipe of WeaponSounds. The game
---has its own choice for an effect or a sound that is missing. ProjectLevel.SetImpacts makes them the projectile's own on
---the server and on every client.
WeaponEffects = class 'WeaponEffects'

local EbxEdits = require '__shared/EbxEdits'
local ProjectLevel = require '__shared/ProjectLevel'

local NO_OFFSET = { x = 0, y = 0, z = 0 }

function WeaponEffects:__init()
	-- The list that the clients have, and the list that this level's data shows.
	self.m_SentImpacts = '[]'
	self.m_AppliedImpacts = '[]'

	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)

	GameplayEdits:AddOp('addWeaponEffect', function(...) return self:Add(...) end)
	GameplayEdits:AddOp('removeWeaponEffect', function(...) return self:Remove(...) end)
	GameplayEdits:AddOp('impacts', function(_, p_Args) return self:Impacts(p_Args) end, true)
	GameplayEdits:AddOp('setImpacts', function(...) return self:SetImpacts(...) end)
end

---{ weapon or vehicle, target = the record with the list, field = the list, effect }. The new effect plays where the
---first one of the list does.
function WeaponEffects:Add(p_Op, p_Args)
	local s_Target, s_Error = p_Op:Own(p_Args.vehicle or p_Args.weapon, p_Args.target)

	if s_Target == nil then
		return nil, s_Error
	end

	local s_List, s_ReadError = p_Op:Get(s_Target, p_Args.field)

	if s_List == nil then
		return nil, s_ReadError
	end

	local s_Entry = s_List[1] or { Offset = NO_OFFSET, Rotation = NO_OFFSET, ZoomOffset = NO_OFFSET, ZoomRotation = NO_OFFSET,
		UseZoomOffset = false, UseZoomRotation = false, DisableDuringZoom = false, UpdateTransform = false,
		StopLoopingEffects = false }
	s_Entry.Effect = p_Args.effect

	return p_Op:Insert(s_Target, p_Args.field, s_Entry)
end

---{ weapon or vehicle, target, field, index = zero-based }
function WeaponEffects:Remove(p_Op, p_Args)
	local s_Target, s_Error = p_Op:Own(p_Args.vehicle or p_Args.weapon, p_Args.target)

	if s_Target == nil then
		return nil, s_Error
	end

	return p_Op:Remove(s_Target, p_Args.field, p_Args.index)
end

---{ projectile }. The effects that its hits show now and the recipes of its own sounds, by surface.
function WeaponEffects:Impacts(p_Args)
	local s_Projectile = EbxEdits.Find(p_Args.projectile)

	if s_Projectile == nil or not s_Projectile:Is('ProjectileEntityData') then
		return nil, 'This projectile isn\'t loaded in the level.'
	end

	local s_Impacts = {}

	for _, l_Impact in ipairs(GameplayEdits:NoteValue(p_Args.projectile, 'impacts') or {}) do
		s_Impacts[math.tointeger(l_Impact.surface)] = l_Impact
	end

	local s_Surfaces = {}

	for _, l_Surface in ipairs(ProjectLevel.ImpactEffects(s_Projectile)) do
		local s_Effects = {}

		for _, l_Effect in ipairs(l_Surface.effects) do
			local s_Effect = EbxEdits.Reference(l_Effect)
			s_Effect.name = EffectBlueprint(l_Effect).name
			table.insert(s_Effects, s_Effect)
		end

		local s_Impact = s_Impacts[l_Surface.index] or {}

		table.insert(s_Surfaces, { index = l_Surface.index, name = l_Surface.name, effects = s_Effects,
			changed = s_Impact.effect ~= nil, sound = s_Impact.sound })
	end

	return { surfaces = s_Surfaces }
end

---{ weapon or vehicle, projectile, surfaces = physics material indices, part = 'effect' or 'sound', value = a
---reference, or nil to restore }
function WeaponEffects:SetImpacts(p_Op, p_Args)
	local s_Projectile, s_Error = p_Op:Own(p_Args.vehicle or p_Args.weapon, p_Args.projectile)

	if s_Projectile == nil then
		return nil, s_Error
	end

	local s_Value = p_Args.value

	if p_Args.part == 'sound' and s_Value ~= nil then
		s_Value = WeaponSounds:RecipeOf(s_Value.partition)
	end

	local s_BySurface = {}

	for _, l_Impact in ipairs(p_Op:Get(s_Projectile, '@impacts') or {}) do
		s_BySurface[math.tointeger(l_Impact.surface)] = l_Impact
	end

	for _, l_Surface in ipairs(p_Args.surfaces) do
		local s_Surface = math.tointeger(l_Surface)
		s_BySurface[s_Surface] = s_BySurface[s_Surface] or { surface = s_Surface }
		s_BySurface[s_Surface][p_Args.part] = s_Value
	end

	local s_Impacts = {}

	for _, l_Impact in pairs(s_BySurface) do
		if l_Impact.effect ~= nil or l_Impact.sound ~= nil then
			table.insert(s_Impacts, l_Impact)
		end
	end

	table.sort(s_Impacts, function(p_A, p_B) return p_A.surface < p_B.surface end)

	local s_Ok, s_NoteError = p_Op:Note(s_Projectile, 'impacts', #s_Impacts > 0 and s_Impacts or nil)

	if s_Ok and #self:ImpactList(GameplayEdits:CopiesAndNotes()) > ProjectLevel.ImpactRoom() then
		return nil, 'This level has no room for more projectiles with their own hit effects.'
	end

	return s_Ok, s_NoteError
end

---The impacts of a note with references to the sounds in place of their recipes.
local function m_ForLevel(p_Impacts)
	local s_Impacts = {}

	for _, l_Impact in ipairs(p_Impacts) do
		table.insert(s_Impacts, { surface = l_Impact.surface, effect = l_Impact.effect, sound = l_Impact.sound and l_Impact.sound.sound })
	end

	return s_Impacts
end

---The projectiles with impacts of their own, for ProjectLevel.SetImpacts. A copy that follows its source has those of the
---source while it has no choice of its own.
---@param p_Records table[] of GameplayEdits:ExportForProject
---@return table[] list of { projectile, impacts }
function WeaponEffects:ImpactList(p_Records)
	local s_Notes = {}
	local s_Copies = {}
	local s_List = {}

	for _, l_Record in ipairs(p_Records) do
		if l_Record.scope == 'note' and l_Record.field == '@impacts' then
			s_Notes[l_Record.instanceGuid:lower()] = l_Record.value
			table.insert(s_List, { projectile = { partition = l_Record.partition, instance = l_Record.instanceGuid:lower() },
				impacts = m_ForLevel(l_Record.value) })
		elseif l_Record.kind == 'duplicate' then
			for _, l_Copy in ipairs(l_Record.copies or {}) do
				table.insert(s_Copies, l_Copy)
				s_Copies[l_Copy.instance] = not GameplayEdits.KeepsValues(l_Copy) and l_Copy.source or nil
			end
		end
	end

	for _, l_Copy in ipairs(s_Copies) do
		local s_Source = s_Copies[l_Copy.instance]

		while s_Source ~= nil and s_Notes[s_Source] == nil do
			s_Source = s_Copies[s_Source]
		end

		if s_Source ~= nil and s_Notes[l_Copy.instance] == nil then
			table.insert(s_List, { projectile = { partition = l_Copy.sourcePartition, instance = l_Copy.instance },
				impacts = m_ForLevel(s_Notes[s_Source]) })
		end
	end

	-- Every realm gives the projectiles their materials in this order.
	table.sort(s_List, function(p_A, p_B) return p_A.projectile.instance < p_B.projectile.instance end)

	return s_List
end

---Applies the impacts and sends them to every client, also to one that joins later. They change with the notes and
---the copies.
---@param p_Records table[] of GameplayEdits:CopiesAndNotes
function WeaponEffects:SendImpacts(p_Records)
	local s_List = self:ImpactList(p_Records)
	local s_Json = json.encode(s_List)

	if s_Json ~= self.m_SentImpacts then
		self.m_SentImpacts = s_Json
		NetEvents:BroadcastRetainedLocal('WeaponEffects:Impacts', s_Json)
	end

	if s_Json ~= self.m_AppliedImpacts or not ProjectLevel.HasImpacts() then
		self.m_AppliedImpacts = s_Json
		ProjectLevel.SetImpacts(s_List)
	end
end

-- The level's material grid can stay loaded for the next round.
function WeaponEffects:OnLevelDestroy()
	ProjectLevel.SetImpacts({})
	self.m_AppliedImpacts = '[]'
end

WeaponEffects = WeaponEffects()

return WeaponEffects
