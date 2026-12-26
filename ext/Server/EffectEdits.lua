---@class EffectEdits
---New effects for the author, and what the effect editor shows of an effect.
---
---An effect is a tree of records: the blueprint, its object, the emitters and other components, the document and the
---template of each emitter and the template's list of processors. Most effects share emitters. So a new effect copies
---the whole tree and does not follow its source any more: the source's changes at that time are part of the copy.
---
---The engine keeps what it built from a template by the template's name until the level ends. So a copied template has a
---name of its own, and a template whose texture or mesh changes gets another name.
EffectEdits = class 'EffectEdits'

local EbxEdits = require '__shared/EbxEdits'
local ProjectLevel = require '__shared/ProjectLevel'

-- The fields that lead from an effect's object to its other records, by VEXT name.
local MEMBERS = { 'components', 'emitter', 'templateData', 'rootProcessor', 'nextProcessor', 'pre', 'emitterAssets',
	'emitterAsset' }

-- Fields that say nothing to an author.
local HIDDEN = { IndexInBlueprint = true, IsEventConnectionTarget = true, IsPropertyConnectionTarget = true,
	Color = true, HighEndPc = true, MediumPc = true, LowEndPc = true, ResetInstanceWhenStarted = true }

local function m_Guid(p_Container)
	return tostring(p_Container.instanceGuid):lower()
end

function EffectEdits:__init()
	-- The texture settings of the emitters that were loaded, by lowercase texture name.
	self.m_Textures = {}
	-- What Copies returned, by the copy's guid.
	self.m_Copies = {}

	Events:Subscribe('Partition:Loaded', self, self.OnPartitionLoaded)

	GameplayEdits:AddOp('effect', function(_, p_Args) return self:Describe(p_Args) end, true)
	GameplayEdits:AddOp('effectTextures', function() return self:Textures() end, true)
	GameplayEdits:AddOp('editEffect', function(...) return self:Edit(...) end)
	GameplayEdits:AddOp('saveEffect', function(...) return self:Save(...) end)
end

local function m_Effect(p_Reference)
	local s_Effect = EbxEdits.Find(p_Reference)

	if s_Effect == nil or not s_Effect:Is('EffectBlueprint') then
		return nil, 'This effect isn\'t loaded in the level.'
	end

	return EffectBlueprint(s_Effect)
end

-- ---------------------------------------------------------------------------------------------
-- Copies

---The records of an effect that a copy of it copies, and their copies by the guid of the original.
---@return table|nil members, table copies the error without members
local function m_Members(p_Source, p_Guid)
	local s_Members, s_Error = EbxEdits.Follow(p_Source.object, MEMBERS)

	if s_Members == nil then
		return nil, s_Error
	end

	table.insert(s_Members, 1, p_Source.object)

	local s_Copies = {}

	for _, l_Member in ipairs(s_Members) do
		s_Copies[m_Guid(l_Member)] = { partition = tostring(p_Source.partitionGuid):lower(),
			instance = EbxEdits.CopyGuid(p_Guid, l_Member.instanceGuid):lower() }
	end

	return s_Members, s_Copies
end

---An entry of GameplayEdits for a copy of an effect with all its records.
---@param p_Owner string|nil the guid of the weapon's unlock or of the vehicle's blueprint that the copy is for
---@return table|nil entry, string|nil error
function EffectEdits:Entry(p_Effect, p_Owner, p_Author)
	local s_Source, s_Error = m_Effect(p_Effect)

	if s_Source == nil then
		return nil, s_Error
	end

	local s_Partition = tostring(s_Source.partitionGuid):lower()
	local s_Guid = tostring(GenerateGuid()):lower()
	local s_Members, s_Copies = m_Members(s_Source, s_Guid)

	if s_Members == nil then
		return nil, 'This effect can\'t be copied: ' .. s_Copies
	end

	local s_Records = { { op = 'duplicate', target = EbxEdits.Reference(s_Source), guid = s_Guid, register = true,
		edits = { { op = 'copy', path = { 'object' }, follow = MEMBERS } } } }

	local function Set(p_Target, p_Path, p_Value)
		-- The references to copied records name their copies.
		table.insert(s_Records, { op = 'set', target = p_Target, path = p_Path, value = GameplayEdits.MapReferences(p_Value, s_Copies) })
	end

	-- Every realm makes the copy before it has the changes of the source.
	local s_SourceEntry = GameplayEdits:EntryOf(m_Guid(s_Source))

	for _, l_Record in ipairs(s_SourceEntry ~= nil and s_SourceEntry.records or {}) do
		if l_Record.op == 'set' then
			Set(s_Copies[l_Record.target.instance], l_Record.path, l_Record.value)
		end
	end

	for _, l_Member in ipairs(s_Members) do
		local s_Target = EbxEdits.Reference(l_Member)

		for _, l_Change in ipairs(GameplayEdits:ChangesOf(s_Target.instance)) do
			local s_Resolved = l_Change.scope ~= 'note' and
				GameplayEdits:ResolveTarget(s_Target.partition, s_Target.instance, l_Change.field)

			if s_Resolved then
				Set(s_Copies[s_Target.instance], s_Resolved.path, l_Change.value)
			end
		end

		if l_Member:Is('EmitterTemplateData') then
			local s_Name = EmitterTemplateData(l_Member).name:gsub('#.*$', '')
			Set(s_Copies[s_Target.instance], { 'name' }, s_Name .. '#' .. s_Guid)
		end
	end

	return {
		partition = s_Partition,
		instance = s_Guid,
		source = m_Guid(s_Source),
		type = 'EffectBlueprint',
		label = 'New effect from ' .. s_Source.name:lastSegment(),
		owner = p_Owner,
		author = p_Author,
		seq = ProjectManager:NextEditSeq(),
		records = GameplayEdits.LastWrites(s_Records),
		copies = {
			{ instance = s_Guid, source = m_Guid(s_Source), sourcePartition = s_Partition, own = { 'object' } },
			{ instance = s_Copies[m_Guid(s_Source.object)].instance, own = {} },
		},
	}
end

---The records that an entry of GameplayEdits copied with an effect.
---@return table copies { partition, instance } by the guid of the original, empty for another record or an effect that is
---not loaded
function EffectEdits:Copies(p_Entry)
	if self.m_Copies[p_Entry.instance] == nil and p_Entry.type == 'EffectBlueprint' then
		local s_Source = m_Effect({ partition = p_Entry.partition, instance = p_Entry.source })
		local s_Members, s_Copies = nil, nil

		if s_Source ~= nil then
			s_Members, s_Copies = m_Members(s_Source, p_Entry.instance)
		end

		self.m_Copies[p_Entry.instance] = s_Members and s_Copies
	end

	return self.m_Copies[p_Entry.instance] or {}
end

---What a copied effect has in the fields that its source changes, for the build. An emitter's changes are in it before the
---build copies it, and a copy of that copy has them too. These records go before the records of the copy, which hold the
---changes that it took over.
---@return table[] records of GameplayEdits:ExportForProject
function EffectEdits:SourceValues()
	local s_Records = {}

	for _, l_Entry in ipairs(GameplayEdits.m_Duplicates) do
		-- The entry's copies by the records of its source, then by those of the source's source.
		local s_Copies = self:Copies(l_Entry)
		local s_Levels = { s_Copies }
		local s_Source = GameplayEdits:EntryOf(l_Entry.source)

		while next(s_Copies) ~= nil and s_Source ~= nil do
			local s_Mapped = {}

			for l_Original, l_Copy in pairs(self:Copies(s_Source)) do
				s_Mapped[l_Original] = s_Copies[l_Copy.instance]
			end

			s_Copies = s_Mapped
			table.insert(s_Levels, 1, s_Copies)
			s_Source = GameplayEdits:EntryOf(s_Source.source)
		end

		for _, l_Copies in ipairs(s_Levels) do
			self:AddSourceValues(l_Entry, l_Copies, s_Records)
		end
	end

	return s_Records
end

function EffectEdits:AddSourceValues(p_Entry, p_Copies, p_Records)
	for _, l_Id in ipairs(next(p_Copies) ~= nil and GameplayEdits.m_Order or {}) do
		local s_Change = GameplayEdits.m_Changes[l_Id]
		local s_Copy = s_Change.scope ~= 'note' and s_Change.stock ~= nil and p_Copies[s_Change.instance]
		local s_Resolved = s_Copy and GameplayEdits:ResolveTarget(s_Change.partition, s_Change.instance, s_Change.field)

		if s_Resolved then
			table.insert(p_Records, { kind = 'inherited', label = s_Change.label, partitionGuid = s_Copy.partition,
				instanceGuid = s_Copy.instance, path = s_Resolved.path, value = GameplayEdits.MapReferences(s_Change.stock, p_Copies),
				seq = p_Entry.seq })
		end
	end
end

-- True when an edit of the effect changes nothing but this weapon or vehicle.
function EffectEdits:IsOwn(p_Item, p_Effect)
	local s_Owner = tostring(p_Item.instance):lower()
	local s_Entry = GameplayEdits:EntryOf(p_Effect.instance)

	if s_Entry == nil or s_Entry.owner ~= s_Owner or GameplayRecords:Graph(p_Item) == nil then
		return false
	end

	-- A round made from another one can still show the effect of that one.
	for _, l_Value in ipairs(GameplayEdits:AllKeptValues()) do
		if type(l_Value.value) == 'table' and l_Value.value.instance == p_Effect.instance then
			return false
		end
	end

	for _, l_Change in pairs(GameplayEdits.m_Changes) do
		local s_Projectile = l_Change.field == '@impacts' and GameplayEdits:EntryOf(l_Change.instance)

		if s_Projectile and s_Projectile.owner ~= s_Owner then
			for _, l_Impact in ipairs(l_Change.value) do
				if l_Impact.effect ~= nil and l_Impact.effect.instance == p_Effect.instance then
					return false
				end
			end
		end
	end

	return #GameplayRecords:OtherUses(s_Owner, p_Effect.instance) == 0
end

---The effect to change for a request: the named one, or with a weapon or vehicle the one that this one alone uses. Its place
---that names the effect then gets the copy.
---@param p_Args table effect, and for one of them: weapon (its unlock) or vehicle (its blueprint), and place,
---{ target, field } for a reference or { projectile, surfaces } for hits
---@return table|nil effect, string|nil error
function EffectEdits:Own(p_Op, p_Args)
	local s_Item = p_Args.vehicle or p_Args.weapon
	local s_Effect = { partition = tostring(p_Args.effect.partition):lower(), instance = tostring(p_Args.effect.instance):lower() }

	if s_Item == nil or self:IsOwn(s_Item, s_Effect) then
		return s_Effect
	end

	-- The caller can still name the shared effect after an earlier edit made this copy.
	local s_Current = p_Args.place ~= nil and self:AtPlace(s_Item, p_Args.place) or nil
	local s_Entry = s_Current and GameplayEdits:EntryOf(s_Current.instance)

	if s_Entry and s_Entry.source == s_Effect.instance and self:IsOwn(s_Item, s_Current) then
		return s_Current
	end

	local s_Copy, s_Error = p_Op:Add(self:Entry(s_Effect, tostring(s_Item.instance):lower(), p_Op.m_Author))

	if s_Copy == nil then
		return nil, s_Error
	end

	s_Copy = { partition = s_Copy.partition, instance = s_Copy.instance }

	local s_Place = p_Args.place
	local s_Done, s_PlaceError

	if s_Place.projectile ~= nil then
		s_Done, s_PlaceError = WeaponEffects:SetImpacts(p_Op, { weapon = p_Args.weapon, vehicle = p_Args.vehicle,
			projectile = s_Place.projectile, surfaces = s_Place.surfaces, part = 'effect', value = s_Copy })
	else
		local s_Target
		s_Target, s_PlaceError = p_Op:Own(s_Item, s_Place.target)
		s_Done = s_Target

		if s_Target ~= nil then
			s_Done, s_PlaceError = p_Op:Set(s_Target, s_Place.field, s_Copy)
		end
	end

	if not s_Done then
		return nil, s_PlaceError
	end

	return s_Copy
end

---Changes fields of an effect's records: { effect, weapon, place, edits = list of { partition, instance, field, value,
---template } }. template is the emitter template that has to be built again for this change (texture, mesh). With a
---weapon or vehicle only that one shows the change.
function EffectEdits:Edit(p_Op, p_Args)
	local s_Effect, s_Error = self:Own(p_Op, p_Args)

	if s_Effect == nil then
		return nil, s_Error
	end

	-- The caller can still name the records of the shared effect.
	local s_Entry = GameplayEdits:EntryOf(s_Effect.instance)
	local s_Copies = s_Entry ~= nil and self:Copies(s_Entry) or {}

	local function Target(p_Reference)
		return s_Copies[tostring(p_Reference.instance):lower()] or p_Reference
	end

	for _, l_Edit in ipairs(p_Args.edits) do
		local s_Change, s_SetError = p_Op:Set(Target(l_Edit), l_Edit.field, l_Edit.value)

		if s_Change == nil then
			return nil, s_SetError
		end

		if l_Edit.template ~= nil then
			local s_Template = Target(l_Edit.template)
			local s_Name = p_Op:Get(s_Template, 'Name')
			local s_Hash = GameplayEdits.HashString(s_Name .. json.encode(l_Edit.value))
			local s_Named, s_NameError = p_Op:Set(s_Template, 'Name', s_Name:gsub('@%x+$', '') .. string.format('@%08x', s_Hash))

			if s_Named == nil then
				return nil, s_NameError
			end
		end
	end

	return { effect = s_Effect, copied = s_Effect.instance ~= tostring(p_Args.effect.instance):lower() }
end

---Gives an effect a name, so that the author can choose it for other weapons: { effect, name, weapon, place }. A shipped
---effect is copied first.
function EffectEdits:Save(p_Op, p_Args)
	local s_Name = tostring(p_Args.name or ''):match('^%s*(.-)%s*$')

	if s_Name == '' then
		return nil, 'Give the effect a name.'
	end

	for _, l_Change in pairs(GameplayEdits.m_Changes) do
		if l_Change.field == '@effectName' and l_Change.value:lower() == s_Name:lower() then
			return nil, 'There is already an effect called ' .. l_Change.value .. '.'
		end
	end

	local s_Effect, s_Error = self:Own(p_Op, p_Args)

	if s_Effect ~= nil and GameplayEdits:EntryOf(s_Effect.instance) == nil then
		local s_Copy
		s_Copy, s_Error = p_Op:Add(self:Entry(s_Effect, nil, p_Op.m_Author))
		s_Effect = s_Copy and { partition = s_Copy.partition, instance = s_Copy.instance }
	end

	if s_Effect == nil then
		return nil, s_Error
	end

	local s_Ok, s_NoteError = p_Op:Note(s_Effect, 'effectName', s_Name)

	return s_Ok and { effect = s_Effect }, s_NoteError
end

-- ---------------------------------------------------------------------------------------------
-- Description for the editor

-- A record with its plain fields: { partition, instance, type, values }.
local function m_Record(p_Container)
	local s_Container = EbxEdits.Typed(p_Container)
	local s_Record = EbxEdits.Reference(s_Container)
	s_Record.type = s_Container.typeInfo.name
	s_Record.values = {}

	for _, l_Field in ipairs(getFields(s_Container.typeInfo)) do
		local s_Type = l_Field.typeInfo

		if not HIDDEN[l_Field.name] and not s_Type.array and not EbxEdits.IsA(s_Type, 'DataContainer') then
			local s_Ok, s_Value = pcall(EbxEdits.Encode, { typeInfo = s_Type }, s_Container[firstToLower(l_Field.name)])

			if s_Ok then
				s_Record.values[l_Field.name] = s_Value
			end
		end
	end

	return s_Record
end

-- An emitter: { name, template, processors = list of records with pre, mesh, children = emitters that its particles
-- start, onlyLight = true when its particles are there only to keep its light on }.
local function m_Emitter(p_Document, p_Seen)
	local s_Document = EmitterDocument(p_Document)
	local s_Template = EmitterTemplateData(s_Document.templateData)
	local s_Emitter = { name = s_Document.name, template = m_Record(s_Template), processors = {}, children = {} }

	if s_Template.mesh ~= nil then
		s_Emitter.mesh = Asset(s_Template.mesh).name
	end

	p_Seen[m_Guid(s_Document)] = true
	local s_Unseen = false
	local s_Next = s_Template.rootProcessor

	while s_Next ~= nil do
		local s_Processor = EbxEdits.Typed(s_Next)
		local s_Record = m_Record(s_Processor)

		if s_Processor.pre ~= nil then
			s_Record.pre = m_Record(s_Processor.pre)
		end

		-- An author who sets a size to 0 still needs the field.
		if s_Record.type == 'SpawnSizeData' then
			s_Unseen = s_Record.values.Size == 0 and GameplayEdits:StockValue(s_Record, 'Size') == 0
		end

		table.insert(s_Emitter.processors, s_Record)

		local s_Children = {}

		if s_Processor:Is('EmitterData') then
			for _, l_Child in ipairs(s_Processor.emitterAssets) do
				table.insert(s_Children, l_Child)
			end
		elseif s_Processor:Is('BaseEmitterData') and s_Processor.emitterAsset ~= nil then
			table.insert(s_Children, s_Processor.emitterAsset)
		end

		for _, l_Child in ipairs(s_Children) do
			if not p_Seen[m_Guid(l_Child)] then
				table.insert(s_Emitter.children, m_Emitter(l_Child, p_Seen))
			end
		end

		s_Next = s_Processor.nextProcessor
	end

	s_Emitter.onlyLight = s_Unseen and s_Template.actAsPointLight and #s_Emitter.children == 0

	return s_Emitter
end

-- The effect at a place of a weapon or vehicle (see Own) now. It can have got its own record there since the caller read
-- it.
function EffectEdits:AtPlace(p_Item, p_Place)
	local s_Target = p_Place.projectile or p_Place.target
	local s_Owned = GameplayEdits:OwnedCopyOf(tostring(p_Item.instance):lower(), tostring(s_Target.instance):lower())

	if s_Owned ~= nil then
		s_Target = GameplayEdits:CopyReference(s_Owned)
	end

	if p_Place.projectile == nil then
		return GameplayEdits:CurrentValue(s_Target, p_Place.field)
	end

	local s_Projectile = EbxEdits.Find(s_Target)

	for _, l_Surface in ipairs(s_Projectile ~= nil and ProjectLevel.ImpactEffects(s_Projectile) or {}) do
		if l_Surface.index == math.tointeger(p_Place.surfaces[1]) and l_Surface.effects[1] ~= nil then
			return EbxEdits.Reference(l_Surface.effects[1])
		end
	end

	return nil, 'This projectile shows no effect there.'
end

---{ effect } or the effect at { weapon or vehicle, place }. Its object and its components in order, each with emitter when
---it is one.
function EffectEdits:Describe(p_Args)
	local s_Reference, s_Error = p_Args.effect, nil

	if p_Args.place ~= nil then
		s_Reference, s_Error = self:AtPlace(p_Args.vehicle or p_Args.weapon, p_Args.place)
	end

	if s_Reference == nil then
		return nil, s_Error
	end

	local s_Effect
	s_Effect, s_Error = m_Effect(s_Reference)

	if s_Effect == nil then
		return nil, s_Error
	end

	local s_Object = EffectEntityData(s_Effect.object)
	local s_Components = {}

	for _, l_Component in ipairs(s_Object.components) do
		local s_Component = m_Record(l_Component)

		if l_Component:Is('EmitterEntityData') and EmitterEntityData(l_Component).emitter ~= nil then
			s_Component.emitter = m_Emitter(EmitterEntityData(l_Component).emitter, {})
		end

		table.insert(s_Components, s_Component)
	end

	return { effect = EbxEdits.Reference(s_Effect), name = s_Effect.name, title = GameplayEdits:NoteValue(EbxEdits.Reference(s_Effect), 'effectName'),
		isNew = GameplayEdits:EntryOf(m_Guid(s_Effect)) ~= nil, object = m_Record(s_Object), components = s_Components }
end

function EffectEdits:OnPartitionLoaded(p_Partition)
	local s_Primary = p_Partition.primaryInstance

	if s_Primary == nil or not s_Primary:Is('EmitterTemplateData') then
		return
	end

	for _, l_Instance in pairs(p_Partition.instances) do
		if l_Instance:Is('UpdateTextureCoordsData') then
			local s_Info = UpdateTextureCoordsData(l_Instance).textureInfo1
			self.m_Textures[s_Info.textureName:lower()] = { TextureName = s_Info.textureName, NormalmapName = s_Info.normalmapName,
				AnimationFrameCount = s_Info.animationFrameCount, AnimationFrameColumnCount = s_Info.animationFrameColumnCount,
				EnableAnimation = s_Info.enableAnimation }
		end
	end
end

---The texture settings of the loaded emitters: { textures = list of TextureInfo1 values }. Only a client knows which of
---them the level has.
function EffectEdits:Textures()
	local s_Textures = {}

	for _, l_Texture in pairs(self.m_Textures) do
		table.insert(s_Textures, l_Texture)
	end

	table.sort(s_Textures, function(p_A, p_B) return p_A.TextureName:lower() < p_B.TextureName:lower() end)

	return { textures = s_Textures }
end

EffectEdits = EffectEdits()

return EffectEdits
