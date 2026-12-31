---@class WeaponSounds
---The sounds of a weapon or a vehicle: what they play, copies with other recordings, and which one it uses. Also the sounds
---at the marks of a weapon's motions.
---
---A weapon has one sound, a graph that starts recordings on the weapon's events. The engine and each gun of a vehicle have
---one too. A changed sound is a copy of a loaded one (SoundGraph) in a bundle of its own, which Rime builds. The note
---'sounds' of the weapon or vehicle has the recipe of each copy it uses, by the guid of the record that names it:
---{ sound, base = the copied sound, layers = { layer, name, files = { name, recording = a stored file } | wave = a partition,
---or neither for silence }, heardByOthers = ids of the layers that the player who holds the weapon does not hear,
---bundle = { name, toc, sb } }. With several files the game plays another one each time.
---
---The note 'marks' has the recipe of the sound at each mark, by the event of the mark (WeaponMotions). MotionSounds plays them.
---The note 'impacts' of a projectile has the recipes of its hits (WeaponEffects).
WeaponSounds = class 'WeaponSounds'

local EbxEdits = require '__shared/EbxEdits'
local SoundGraph = require 'SoundGraph'

local m_Logger = Logger('WeaponSounds', false)

local NOTE = 'sounds'
local MARKS_NOTE = 'marks'
local NO_RIME = 'Rime isn\'t available on the server. Check the server log.'

-- The records of a vehicle that name a sound: the list of Choices and the field.
local HOLDERS = {
	EngineComponentData = { list = 'engines', field = 'soundEffect' },
	FiringFunctionData = { list = 'guns', field = 'sound' },
}

function WeaponSounds:__init()
	-- Partition guid of a built sound -> its recipe.
	self.m_Built = {}
	-- The marks that the clients have.
	self.m_SentMarks = '[]'
	self:RegisterVars()

	GameplayEdits:AddOp('soundChoices', function() return self:Choices() end, true)
	GameplayEdits:AddOp('inspectSound', function(...) return self:Inspect(...) end, true)
	GameplayEdits:AddOp('buildSound', function(...) return self:Build(...) end, true)
	GameplayEdits:AddOp('assignSound', function(...) return self:Assign(...) end)
	GameplayEdits:AddOp('assignMarkSound', function(...) return self:AssignMark(...) end)

	Events:Subscribe('Level:Destroy', self, self.RegisterVars)

	StagedBundles:AddSource(function(p_Save)
		local s_Bundles = {}

		for _, l_Record in ipairs(p_Save.gameplayEdits or {}) do
			for _, l_Recipe in ipairs(self:Recipes({ l_Record })) do
				table.insert(s_Bundles, { name = l_Recipe.bundle.name, toc = l_Recipe.bundle.toc, sb = l_Recipe.bundle.sb,
					partition = l_Recipe.sound.partition, label = 'the sounds of ' .. l_Record.document:lastSegment() })
			end
		end

		for _, l_Recipe in ipairs(p_Save.ownSounds or {}) do
			table.insert(s_Bundles, { name = l_Recipe.bundle.name, toc = l_Recipe.bundle.toc, sb = l_Recipe.bundle.sb,
				partition = l_Recipe.sound.partition, label = 'one of your sounds' })
		end

		return s_Bundles
	end)
end

function WeaponSounds:RegisterVars()
	-- Partition guid of a loaded sound -> the report of its layers (SoundGraph).
	self.m_Reports = {}
end

-- ---------------------------------------------------------------------------------------------
-- Choices

---The sounds of the loaded weapons and their attachments, those of the loaded rounds, and those of the loaded vehicles:
---{ weapons = { { name, weapon, unlock, attachment, silenced, sound } }, rounds = { { name, sound } },
---engines, guns = { { name, vehicle, sound } } }. weapon and vehicle have the name.
function WeaponSounds:Choices()
	local s_Weapons = {}
	local s_Rounds = {}
	local s_Vehicles = { engines = {}, guns = {} }

	local function Add(p_List, p_Sound, p_Row, p_Silenced, p_Attachment)
		if p_Sound ~= nil and not p_Sound.isLazyLoaded then
			table.insert(p_List, { name = p_Sound.name, weapon = { name = p_Row.name, identifier = p_Row.identifier },
				unlock = p_Row.sharedUnlock and p_Row.sharedUnlock.instance, attachment = p_Attachment, silenced = p_Silenced or nil,
				sound = EbxEdits.Reference(p_Sound) })
		end
	end

	for _, l_Row in ipairs(GameplayCatalog:List('weapon').rows) do
		-- The sounds of all variants are in the data of the weapon.
		local s_Data = l_Row.data and l_Row.variant == nil and
			EbxEdits.Find({ partition = l_Row.dataPartition or l_Row.partition, instance = l_Row.data }) or nil

		if s_Data ~= nil and s_Data:Is('SoldierWeaponData') then
			s_Data = SoldierWeaponData(s_Data)

			local s_Fire = s_Data.weaponFiring ~= nil and WeaponFiringData(s_Data.weaponFiring).primaryFire or nil

			if s_Fire ~= nil then
				Add(s_Weapons, FiringFunctionData(s_Fire).sound, l_Row, s_Data.isSilenced)
			end

			for _, l_Entry in ipairs(s_Data.weaponModifierData) do
				local s_Silenced = false

				for _, l_Modifier in ipairs(l_Entry.modifiers) do
					s_Silenced = s_Silenced or l_Modifier:Is('WeaponMiscModifier') and WeaponMiscModifier(l_Modifier).isSilenced
				end

				for _, l_Modifier in ipairs(l_Entry.modifiers) do
					if l_Modifier:Is('WeaponSoundModifier') and l_Entry.unlockAsset ~= nil then
						Add(s_Weapons, WeaponSoundModifier(l_Modifier).sound, l_Row, s_Silenced, Asset(l_Entry.unlockAsset).name)
					end
				end
			end
		end
	end

	for _, l_Row in ipairs(GameplayCatalog:List('ammo').rows) do
		local s_Data = l_Row.data and EbxEdits.Find({ partition = l_Row.dataPartition or l_Row.partition, instance = l_Row.data })

		if s_Data ~= nil and (s_Data:Is('BulletEntityData') or s_Data:Is('MissileEntityData')) then
			Add(s_Rounds, EbxEdits.Typed(s_Data).flyBySound, l_Row)
		end
	end

	for _, l_Row in ipairs(GameplayCatalog:List('vehicle').rows) do
		local s_Graph = GameplayRecords:Graph(l_Row)

		for _, l_Guid in ipairs(s_Graph ~= nil and s_Graph.order or {}) do
			local s_Node = s_Graph.nodes[l_Guid]
			local s_Holder = HOLDERS[s_Node.type]

			if s_Holder ~= nil then
				local s_Sound = EbxEdits.Typed(EbxEdits.Find({ partition = s_Node.partition, instance = l_Guid }))[s_Holder.field]

				if s_Sound ~= nil and not s_Sound.isLazyLoaded then
					table.insert(s_Vehicles[s_Holder.list], { name = s_Sound.name,
						vehicle = { name = l_Row.name, identifier = l_Row.identifier }, sound = EbxEdits.Reference(s_Sound) })
				end
			end
		end
	end

	return { weapons = s_Weapons, rounds = s_Rounds, engines = s_Vehicles.engines, guns = s_Vehicles.guns }
end

-- ---------------------------------------------------------------------------------------------
-- Compiler

---@param p_Done fun(p_Result: table) runs with the job's result, unless the level goes away first
---@return boolean|nil ok, string|nil error
function WeaponSounds:Submit(p_Operation, p_Request, p_Done)
	if AssetCompiler == nil then
		return nil, NO_RIME
	end

	return CompilerJobs:Submit(p_Operation, json.encode(p_Request), p_Done)
end

---The recipe of a built sound. A copy of a weapon or a vehicle has the sound of its source, so all notes count.
---@param p_Partition string
function WeaponSounds:RecipeOf(p_Partition)
	if self.m_Built[p_Partition] ~= nil then
		return self.m_Built[p_Partition]
	end

	for _, l_Recipe in ipairs(self:Recipes(GameplayEdits.m_Changes)) do
		if l_Recipe.sound.partition == p_Partition then
			return l_Recipe
		end
	end
end

---The recipes in the notes of the weapons, the vehicles and the projectiles.
---@param p_Changes table the changes of GameplayEdits or the records of a project save
function WeaponSounds:Recipes(p_Changes)
	local s_Recipes = {}

	for _, l_Change in pairs(p_Changes) do
		if l_Change.field == '@' .. NOTE or l_Change.field == '@' .. MARKS_NOTE then
			for _, l_Recipe in pairs(l_Change.value) do
				table.insert(s_Recipes, l_Recipe)
			end
		elseif l_Change.field == '@impacts' then
			for _, l_Impact in ipairs(l_Change.value) do
				if l_Impact.sound ~= nil then
					table.insert(s_Recipes, l_Impact.sound)
				end
			end
		end
	end

	return s_Recipes
end

---The recipes of the sounds that the project names, also in a prefab or on an object, which have no note.
function WeaponSounds:ExportForProject()
	if next(self.m_Built) == nil then
		return {}
	end

	local s_Edits = ProjectManager:EditsText()
	local s_Recipes = {}

	for l_Partition, l_Recipe in pairs(self.m_Built) do
		if s_Edits:find(l_Partition, 1, true) then
			table.insert(s_Recipes, l_Recipe)
		end
	end

	table.sort(s_Recipes, function(a, b) return a.sound.partition < b.sound.partition end)

	return s_Recipes
end

---The files of these sounds came with the level (StagedBundles:Restore).
function WeaponSounds:RestoreFromProject(p_Records)
	for _, l_Recipe in ipairs(p_Records) do
		self.m_Built[l_Recipe.sound.partition] = l_Recipe
	end

	return #p_Records
end

-- Older projects have one recording in a layer.
function WeaponSounds.WithFiles(p_Layers)
	local s_Layers = {}

	for _, l_Layer in ipairs(p_Layers) do
		table.insert(s_Layers, { layer = l_Layer.layer, name = l_Layer.name, wave = l_Layer.wave,
			files = l_Layer.files or l_Layer.recording and { { name = l_Layer.name, recording = l_Layer.recording } } or nil })
	end

	return s_Layers
end

---{ sound }. Answers with { base, layers and heardByOthers of the recipe, report }. Without a report, the push 'soundReport'
---brings it: { sound = the partition that was asked for, report | error }.
function WeaponSounds:Inspect(_, p_Args, p_Player)
	local s_Recipe = self:RecipeOf(p_Args.sound.partition) or { base = p_Args.sound, layers = {} }
	local s_Key = s_Recipe.base.partition
	local s_Reply = { base = s_Recipe.base, layers = self.WithFiles(s_Recipe.layers), heardByOthers = s_Recipe.heardByOthers,
		report = self.m_Reports[s_Key] }

	if s_Reply.report ~= nil then
		return s_Reply
	end

	if AssetCompiler == nil then
		return nil, NO_RIME
	end

	local s_Name = p_Player.name
	CompilerJobs:RunWithGame(function(p_Game)
		return SoundGraph.Report(p_Game, s_Key)
	end, function(p_Problem, p_Report)
		self.m_Reports[s_Key] = p_Report
		GameplayCatalog:PushTo(s_Name, { event = 'soundReport', sound = p_Args.sound.partition, report = p_Report, error = p_Problem })
	end)

	return s_Reply
end

local function m_Discard(p_Handles)
	for _, l_Handle in ipairs(p_Handles) do
		AssetCompiler:Discard(l_Handle)
	end
end

---{ base, layers, heardByOthers }: a copy of a sound with some layers changed, as in the recipe. A file without a recording
---is one of AuthorFiles. The push 'soundBuilt' brings { id, sound | error } when every client has it.
function WeaponSounds:Build(_, p_Args, p_Player)
	if BuildTest:IsActive() then
		return nil, BuildTest.RUNNING_ERROR
	end

	local s_Recipe = { base = p_Args.base, layers = p_Args.layers, heardByOthers = p_Args.heardByOthers }
	local s_Layers = {}
	-- The files this build stored, which nothing uses when it fails.
	local s_New, s_NewNames, s_Recordings = {}, {}, {}

	for _, l_Layer in ipairs(p_Args.layers) do
		local s_Files = l_Layer.files and {}

		for _, l_File in ipairs(l_Layer.files or {}) do
			if l_File.recording == nil then
				local s_File, s_Error = AuthorFiles:Store('sounds', l_File.source or l_File.name)

				if s_File == nil then
					m_Discard(s_New)
					return nil, s_Error
				end

				l_File.source = nil
				l_File.uploaded = s_File.uploaded
				l_File.recording = s_File.handle
				table.insert(s_New, s_File.handle)
				table.insert(s_NewNames, l_File.name)
			end

			table.insert(s_Files, l_File.recording)
			table.insert(s_Recordings, l_File.recording)
		end

		table.insert(s_Layers, { layer = l_Layer.layer, recordings = s_Files, wave = l_Layer.wave })
	end

	local s_Build = { id = p_Args.build, player = p_Player.name, recipe = s_Recipe, new = s_New }
	-- Rime does not know the names.
	local s_Names = #s_NewNames > 0 and table.concat(s_NewNames, ', ') .. ': ' or ''

	-- An empty table would be an object in the JSON.
	local s_Request = { recordings = #s_Recordings > 0 and s_Recordings or nil }
	local s_Submitted, s_Error = self:Submit('inspect_recordings', s_Request, function(p_Result)
		if p_Result.status ~= 200 then
			self:Finish(s_Build, s_Names .. (p_Result.message or 'The sound couldn\'t be built.'))
			return
		end

		local s_ByFile = {}

		for _, l_Recording in ipairs(json.decode(p_Result.report).recordings) do
			s_ByFile[l_Recording.name] = l_Recording
		end

		CompilerJobs:RunWithGame(function(p_Game)
			return SoundGraph.Copy(p_Game, { base = s_Recipe.base.partition, layers = s_Layers, heardByOthers = s_Recipe.heardByOthers }, s_ByFile)
		end, function(p_Problem, p_Made)
			if p_Problem ~= nil then
				self:Finish(s_Build, p_Problem)
			else
				self:BuildCopy(s_Build, p_Made, s_Names)
			end
		end)
	end)

	if not s_Submitted then
		m_Discard(s_New)
	end

	return s_Submitted, s_Error
end

---@param p_Made table the copy of SoundGraph
---@param p_Names string what an error begins with
function WeaponSounds:BuildCopy(p_Build, p_Made, p_Names)
	local s_Recipe = p_Build.recipe
	s_Recipe.sound = { partition = p_Made.sound.partition, instance = p_Made.sound.instance }

	-- The same recordings in the same layers give the same sound, which can be loaded only once.
	local s_Known = self:RecipeOf(s_Recipe.sound.partition)

	if s_Known ~= nil and EbxEdits.Find(s_Known.sound) ~= nil then
		s_Recipe.bundle = s_Known.bundle
		self:Finish(p_Build)
		return
	end

	local s_Request = {
		superbundle = 'win32/me_sound_' .. tostring(MathUtils:RandomGuid()):lower():gsub('-', ''),
		bundles = json.decode((AssetCompiler:Target())).bundles, uses = p_Made.uses, partitions = p_Made.partitions,
		waves = #p_Made.waves > 0 and p_Made.waves or nil
	}

	local s_Submitted, s_Error = self:Submit('build_sound', s_Request, function(p_Result)
		if p_Result.status ~= 200 then
			self:Finish(p_Build, p_Names .. (p_Result.message or 'The sound couldn\'t be built.'))
			return
		end

		s_Recipe.bundle = { name = json.decode(p_Result.report).superbundle:gsub('^[Ww]in32/', ''), toc = p_Result.outputs.toc, sb = p_Result.outputs.sb }

		local s_Ok, s_Error = StagedBundles:Add(s_Recipe.bundle.name, p_Result.outputs.toc, p_Result.outputs.sb, function(p_Error)
			self:Finish(p_Build, p_Error)
		end)

		if not s_Ok then
			self:Finish(p_Build, s_Error)
		end
	end)

	if not s_Submitted then
		self:Finish(p_Build, s_Error)
	end
end

function WeaponSounds:Finish(p_Build, p_Error)
	if p_Error ~= nil then
		m_Logger:Warning('Sound build failed: ' .. p_Error)
		m_Discard(p_Build.new)
	else
		self.m_Built[p_Build.recipe.sound.partition] = p_Build.recipe
	end

	GameplayCatalog:PushTo(p_Build.player, { event = 'soundBuilt', id = p_Build.id, error = p_Error, sound = p_Error == nil and p_Build.recipe.sound or nil })
end

-- ---------------------------------------------------------------------------------------------
-- Assign

---{ weapon = its unlock, or vehicle = its blueprint, owner = the record that names the sound, field, sound }. This weapon or
---vehicle alone then uses the sound.
function WeaponSounds:Assign(p_Op, p_Args)
	local s_Item = p_Args.weapon or p_Args.vehicle

	if s_Item == nil then
		return nil, 'This weapon can\'t have a sound of its own.'
	end

	local s_Sound = EbxEdits.Find(p_Args.sound)

	if s_Sound == nil or not s_Sound:Is('SoundAsset') then
		return nil, 'This sound isn\'t loaded in the level.'
	end

	local s_Owner, s_Error = p_Op:Own(s_Item, p_Args.owner)

	if s_Owner == nil then
		return nil, s_Error
	end

	local s_Change, s_SetError = p_Op:Set(s_Owner, p_Args.field, { partition = p_Args.sound.partition, instance = p_Args.sound.instance })

	if s_Change == nil then
		return nil, s_SetError
	end

	local s_Ok, s_NoteError = self:Keep(p_Op, s_Item, s_Owner, p_Args.field)

	return s_Ok and { owner = s_Owner, copied = p_Op.m_Copied }, s_NoteError
end

---Notes the recipe of the sound that a record names, so the project has its bundle as long as the weapon or vehicle.
---@param p_Item table the unlock of the weapon or the blueprint of the vehicle
---@param p_Owner table the record that names the sound
---@param p_Field string its field
---@return boolean|nil ok, string|nil error
function WeaponSounds:Keep(p_Op, p_Item, p_Owner, p_Field)
	local s_Sound = p_Op:Get(p_Owner, p_Field)
	local s_Notes = p_Op:Get(p_Item, '@' .. NOTE) or {}
	s_Notes[p_Owner.instance] = s_Sound ~= nil and self:RecipeOf(s_Sound.partition) or nil

	return p_Op:Note(p_Item, NOTE, next(s_Notes) ~= nil and s_Notes or nil)
end

-- ---------------------------------------------------------------------------------------------
-- Marks

-- The key of a mark in the note. A decoded JSON number can be a float.
local function m_MarkKey(p_Event)
	return tostring(math.tointeger(p_Event))
end

---{ weapon = its unlock, event = of a mark in its motions, sound, or nil for silence }
function WeaponSounds:AssignMark(p_Op, p_Args)
	local s_Marks = p_Op:Get(p_Args.weapon, '@' .. MARKS_NOTE) or {}
	s_Marks[m_MarkKey(p_Args.event)] = p_Args.sound and self:RecipeOf(p_Args.sound.partition)

	local s_Ok, s_Error = p_Op:Note(p_Args.weapon, MARKS_NOTE, next(s_Marks) ~= nil and s_Marks or nil)

	if s_Ok and #self:MarkList(GameplayEdits:CopiesAndNotes()) > MotionSounds.PLACES then
		return nil, 'This level has no room for more sounds in motions.'
	end

	return s_Ok and {}, s_Error
end

---The recipe of the sound at a mark.
function WeaponSounds:MarkRecipe(p_Event)
	for _, l_Change in pairs(GameplayEdits.m_Changes) do
		if l_Change.field == '@' .. MARKS_NOTE and l_Change.value[m_MarkKey(p_Event)] ~= nil then
			return l_Change.value[m_MarkKey(p_Event)]
		end
	end
end

---The marks of a weapon keep their sounds in a new build. A copy of a weapon plays the motions of its source, and gets
---marks of its own with its first build.
---@param p_Before table|nil the build of WeaponMotions that the weapon had
---@param p_After table
---@return boolean|nil ok, string|nil error
function WeaponSounds:KeepMarks(p_Op, p_Weapon, p_Before, p_After)
	local s_Recipes = {}

	for _, l_Motion in ipairs(p_Before ~= nil and p_Before.motions or {}) do
		for _, l_Mark in ipairs(l_Motion.sounds or {}) do
			s_Recipes[l_Mark.name:lower()] = self:MarkRecipe(l_Mark.event)
		end
	end

	local s_Marks = p_Op:Get(p_Weapon, '@' .. MARKS_NOTE) or {}
	local s_IsChanged = false

	for _, l_Motion in ipairs(p_After.motions) do
		for _, l_Mark in ipairs(l_Motion.sounds or {}) do
			local s_Key = m_MarkKey(l_Mark.event)

			if s_Marks[s_Key] == nil and s_Recipes[l_Mark.name:lower()] ~= nil then
				s_Marks[s_Key] = s_Recipes[l_Mark.name:lower()]
				s_IsChanged = true
			end
		end
	end

	if not s_IsChanged then
		return true
	end

	return p_Op:Note(p_Weapon, MARKS_NOTE, s_Marks)
end

---The marks in the motions of the project's weapons that have a sound.
---@param p_Records table[] of GameplayEdits:ExportForProject
---@return table[] list of { event, sound }
function WeaponSounds:MarkList(p_Records)
	local s_Marks, s_List = {}, {}

	for _, l_Record in ipairs(p_Records) do
		if l_Record.field == '@' .. MARKS_NOTE then
			s_Marks[l_Record.instanceGuid:lower()] = l_Record.value
		end
	end

	for _, l_Record in ipairs(p_Records) do
		local s_Recipes = l_Record.field == '@motions' and s_Marks[l_Record.instanceGuid:lower()]
		local s_Listed = {}

		for _, l_Motion in ipairs(s_Recipes and l_Record.value.motions or {}) do
			for _, l_Mark in ipairs(l_Motion.sounds or {}) do
				local s_Key = m_MarkKey(l_Mark.event)

				if s_Recipes[s_Key] ~= nil and not s_Listed[s_Key] then
					s_Listed[s_Key] = true
					table.insert(s_List, { event = math.tointeger(l_Mark.event), sound = s_Recipes[s_Key].sound })
				end
			end
		end
	end

	-- Both realms of a built mod add the parts in this order.
	table.sort(s_List, function(p_A, p_B) return p_A.event < p_B.event end)

	return s_List
end

---Sends the marks to every client, also to one that joins later.
---@param p_Records table[] of GameplayEdits:CopiesAndNotes
function WeaponSounds:SendMarks(p_Records)
	local s_Json = json.encode(self:MarkList(p_Records))

	if s_Json ~= self.m_SentMarks then
		self.m_SentMarks = s_Json
		NetEvents:BroadcastRetainedLocal('MotionSounds:Marks', s_Json)
	end
end

WeaponSounds = WeaponSounds()

return WeaponSounds
