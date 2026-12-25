---@class WeaponMotions
---New motions for weapons: the Actions received from Blender, and which weapon plays them in place of the game's motions.
---
---Rime builds all new motions of one weapon into one bundle (build_weapon_motions). The weapon's AnimationData names the
---animation package in it, and the soldier who holds the weapon then plays them (AntAnimatable::setControllerReplacements).
---The game's controllers stay as they are, so no other weapon changes. A finished build never changes: every other
---selection of motions is a new build, so undo can go back to the earlier one.
---
---The weapon's note 'motions' has the build that the weapon uses:
---{ package, bundle = { name, toc, sb }, motions = { { controller, motion = the id of a motion, sequences, sounds } },
---warnings = what Rime says about them, motionBuilder = the number of the version of Rime's motion builder }. An old build has no
---number.
---Several entries with one controller are its versions by loaded rounds. sequences has the times at which the game enters and
---leaves the motion, as in Rime's animation report, without the 'into' that is null. sounds has the marks of the motion that
---play a sound: { name, event, time } each.
---
---The note 'motionLinks' has the controllers that follow another one ("Same as" on the page Motions): { [controller] = the
---controller that it follows, or false when the author chose something else }.
WeaponMotions = class 'WeaponMotions'

---@type Logger
local m_Logger = Logger("WeaponMotions", false)

local NOTE = 'motions'
local LINKS = 'motionLinks'

-- The soldier of every multiplayer level. Its view controllers lead to the motions of a weapon.
local CHARACTER = 'characters/soldiers/mpsoldier'

function WeaponMotions:__init()
	-- The received Actions, oldest first: { id, key (the Blender id), name, view, action, source (the controller that it
	-- replaces, or nil), seconds, rounds (the loaded rounds that it is for, or nil), markers = { { name, time } },
	-- handle (a file of the AssetCompiler store), hash (the SHA-256 of the Action from Blender) }.
	self.m_Motions = {}
	-- Partition guid of a built package -> its build, as in the note.
	self.m_Builds = {}
	self:RegisterVars()

	Events:Subscribe('Level:Destroy', self, self.RegisterVars)

	StagedBundles:AddSource(function(p_Save)
		local s_Bundles = {}

		for _, l_Record in ipairs(p_Save.gameplayEdits or {}) do
			for _, l_Build in ipairs(self:BuildsIn({ l_Record })) do
				table.insert(s_Bundles, { name = l_Build.bundle.name, toc = l_Build.bundle.toc, sb = l_Build.bundle.sb,
					partition = l_Build.package.partition, label = 'the motions of ' .. l_Record.document:lastSegment() })
			end
		end

		return s_Bundles
	end)

	GameplayEdits:AddOp('weaponMotions', function(_, p_Args)
		return { motions = self.m_Motions, used = p_Args.weapon and self:Of(p_Args.weapon) or nil,
			path = p_Args.weapon and self:GameWeapon(p_Args.weapon) or nil }
	end, true)
	GameplayEdits:AddOp('oldWeaponMotions', function(_, p_Args) return { weapons = self:Old(p_Args.motionBuilder) } end, true)
	GameplayEdits:AddOp('buildWeaponMotions', function(...) return self:BuildForEditor(...) end, true)
	GameplayEdits:AddOp('assignWeaponMotions', function(p_Op, p_Args)
		local s_Build = p_Args.package and self:FindBuild(p_Args.package.partition)

		if p_Args.package and s_Build == nil then
			return nil, 'The project does not have these motions.'
		end

		return self:Set(p_Op, p_Args.weapon, s_Build, p_Args.links)
	end)
end

function WeaponMotions:RegisterVars()
	-- Path of a game weapon -> { clips = its motions, words = the names of their actions } (Actions).
	self.m_Actions = {}
end

-- ---------------------------------------------------------------------------------------------
-- Received motions

---Keeps an Action. It builds nothing and changes no weapon.
---@param p_Action string the Action as JSON text (blender-export.md)
---@return table|nil motion, string|nil error
function WeaponMotions:Import(p_Action)
	if AssetCompiler == nil then
		return nil, 'The server has no asset compiler.'
	end

	local s_Hash = AssetCompiler:Sha256(p_Action)
	local s_Present = self:FindHash(s_Hash)

	if s_Present ~= nil then
		return s_Present
	end

	local s_Fields = AssetCompiler:JsonFields(p_Action, { 'id', 'name', 'view', 'action', 'source', 'frames', 'rate', 'rounds', 'markers' })
	local s_Handle = s_Fields ~= nil and s_Fields.id ~= nil and s_Fields.name ~= nil and s_Fields.view ~= nil and AssetCompiler:Put(p_Action)

	if not s_Handle then
		return nil, 'This is not a motion from Blender.'
	end

	local s_Action = s_Fields.action ~= nil and json.decode(s_Fields.action)
	local s_Source = s_Fields.source ~= nil and json.decode(s_Fields.source)
	local s_Markers = s_Fields.markers ~= nil and json.decode(s_Fields.markers)
	local s_Rate = tonumber(s_Fields.rate)
	-- As Rime builds it: a motion has at least two frames.
	local s_Seconds = s_Rate ~= nil and s_Rate > 0 and (math.max(2, tonumber(s_Fields.frames) or 0) - 1) / s_Rate or 0
	local s_Motion = { id = tostring(MathUtils:RandomGuid()):lower(), key = json.decode(s_Fields.id), name = json.decode(s_Fields.name),
		view = json.decode(s_Fields.view), action = type(s_Action) == 'string' and s_Action or nil,
		source = type(s_Source) == 'table' and s_Source.controller or nil, seconds = s_Seconds, rounds = math.tointeger(tonumber(s_Fields.rounds)),
		markers = type(s_Markers) == 'table' and s_Markers or {}, handle = s_Handle, hash = s_Hash }

	table.insert(self.m_Motions, s_Motion)

	return s_Motion
end

---@param p_Hash string the SHA-256 of an Action from Blender
function WeaponMotions:FindHash(p_Hash)
	for _, l_Motion in ipairs(self.m_Motions) do
		if l_Motion.hash == p_Hash then
			return l_Motion
		end
	end

	return nil
end

---@param p_Id string
function WeaponMotions:Find(p_Id)
	for _, l_Motion in ipairs(self.m_Motions) do
		if l_Motion.id == p_Id then
			return l_Motion
		end
	end

	return nil
end

function WeaponMotions:Push()
	GameplayCatalog:Push(nil, { event = 'weaponMotions', motions = self.m_Motions })
end

-- ---------------------------------------------------------------------------------------------
-- The motions of a weapon

---The path of the game weapon that a weapon is made from.
---@param p_Weapon table the weapon's unlock
---@return string|nil path, string|nil error
function WeaponMotions:GameWeapon(p_Weapon)
	local s_Unlock = GameplayEdits:FindUnlock(GameplayEdits:OriginalOf({ partition = p_Weapon.partition,
		instance = tostring(p_Weapon.instance):lower() }))

	if s_Unlock == nil then
		return nil, 'The level has no such weapon.'
	end

	return GameplayCatalog:Path(s_Unlock.weapon)
end

---The motions the game has for a weapon: { controller, action, attachment, stance, views, seconds } each.
---@param p_Callback fun(p_Actions: table|nil, p_Error: string|nil, p_Words: table|nil) p_Words has Rime's name of each action
---@return boolean|nil ok, string|nil error
function WeaponMotions:Actions(p_Weapon, p_Callback)
	local s_Path, s_Error = self:GameWeapon(p_Weapon)

	if s_Path == nil then
		return nil, s_Error
	end

	local s_Known = self.m_Actions[s_Path]

	if s_Known ~= nil then
		p_Callback(s_Known.clips, nil, s_Known.words)
		return true
	end

	return self:Submit('inspect', { kind = 'animation', subject = s_Path, character = CHARACTER }, function(p_Result)
		local s_Fields = p_Result.status == 200 and AssetCompiler:JsonFields(p_Result.report, { 'weapons', 'weaponWords' })
		local s_Weapons = s_Fields and json.decode(s_Fields.weapons) or {}

		if s_Weapons[1] == nil then
			p_Callback(nil, p_Result.message or 'Rime found no motions for this weapon.')
			return
		end

		local s_Actions = { clips = s_Weapons[1].clips, words = json.decode(s_Fields.weaponWords).actions }
		self.m_Actions[s_Path] = s_Actions
		p_Callback(s_Actions.clips, nil, s_Actions.words)
	end)
end

---Where a received motion goes: the controller that the author picked in Blender, or those of its action when this weapon has
---another one for it.
---@param p_Actions table from Actions
---@return string[]|nil controllers, string|nil error
function WeaponMotions:Fit(p_Actions, p_Motion)
	local s_Controllers = {}

	for _, l_Clip in ipairs(p_Actions) do
		if l_Clip.controller == p_Motion.source and (p_Motion.action == nil or p_Motion.action == l_Clip.action) then
			return { l_Clip.controller }
		end

		-- A clip that both views play is the first-person motion of its action.
		local s_View = #l_Clip.views > 1 and 'firstPerson' or l_Clip.views[1]

		if p_Motion.action ~= nil and l_Clip.action == p_Motion.action and s_View == p_Motion.view and type(l_Clip.attachment) ~= 'string' and
			(type(l_Clip.stance) ~= 'string' or l_Clip.stance == 'stand') then
			table.insert(s_Controllers, l_Clip.controller)
		end
	end

	if #s_Controllers == 0 then
		return nil, 'This weapon has no motion that ' .. p_Motion.name .. ' can replace.'
	end

	return s_Controllers
end

---The weapon's data record and the package it names.
local function m_ReadPackage(p_Weapon)
	local s_Data, s_Error = GameplayEdits:WeaponData(p_Weapon)

	if s_Data == nil then
		return nil, s_Error
	end

	return s_Data, GameplayEdits:CurrentValue(s_Data, 'AnimationData')
end

---The package that the game's own weapon names, which a copy starts with. It holds the first-person motions.
local function m_GamePackage(p_Data)
	return GameplayEdits:StockValue(GameplayEdits:OriginalOf(p_Data), 'AnimationData')
end

---The build that a weapon uses, or nil while it has the game's motions.
function WeaponMotions:BuildOf(p_Weapon)
	local s_Data, s_Package = m_ReadPackage(p_Weapon)

	return s_Data ~= nil and type(s_Package) == 'table' and self:FindBuild(s_Package.partition) or nil
end

---What a weapon plays in place of the game's motions, as in the note.
function WeaponMotions:Of(p_Weapon)
	local s_Build = self:BuildOf(p_Weapon)

	return s_Build ~= nil and s_Build.motions or {}
end

---The motions of one controller, as a text to compare.
local function m_MotionsOf(p_Motions, p_Controller)
	local s_Ids = {}

	for _, l_Entry in ipairs(p_Motions) do
		if l_Entry.controller == p_Controller then
			table.insert(s_Ids, l_Entry.motion)
		end
	end

	table.sort(s_Ids)

	return table.concat(s_Ids, ' ')
end

---The links of a weapon, as in the note. An older project has none, so there "Fire while aiming" follows "Fire" when both have
---the same motions (motionLinks in WeaponMotions.ts).
---@param p_Actions table from Actions
---@param p_Motions table as in Of
function WeaponMotions:Links(p_Weapon, p_Actions, p_Motions)
	local s_Links = GameplayEdits:NoteValue(p_Weapon, LINKS) or {}
	local s_Fire = nil

	for _, l_Clip in ipairs(p_Actions) do
		if l_Clip.action == 'fire' and l_Clip.views[1] == 'firstPerson' and type(l_Clip.attachment) ~= 'string' then
			s_Fire = s_Fire or l_Clip.controller
		end
	end

	local s_Motions = m_MotionsOf(p_Motions, s_Fire)

	for _, l_Clip in ipairs(p_Actions) do
		if l_Clip.action == 'aimedFire' and type(l_Clip.attachment) ~= 'string' and s_Links[l_Clip.controller] == nil and s_Motions ~= ''
			and m_MotionsOf(p_Motions, l_Clip.controller) == s_Motions then
			s_Links[l_Clip.controller] = s_Fire
		end
	end

	return s_Links
end

---@param p_Motions table { controller, motion } each
---@return table motions the same without those of a controller
function WeaponMotions:Without(p_Motions, p_Controller)
	local s_Motions = {}

	for _, l_Entry in ipairs(p_Motions) do
		if l_Entry.controller ~= p_Controller then
			table.insert(s_Motions, l_Entry)
		end
	end

	return s_Motions
end

---@param p_Motions table { controller, motion } each
---@param p_Links table from Links
---@return table motions the same, where each controller with a link has the motions of the one that it follows
function WeaponMotions:FollowLinks(p_Motions, p_Links)
	local s_Motions = p_Motions

	for l_Controller, l_Followed in pairs(p_Links) do
		if l_Followed then
			s_Motions = self:Without(s_Motions, l_Controller)

			for _, l_Entry in ipairs(p_Motions) do
				if l_Entry.controller == l_Followed then
					table.insert(s_Motions, { controller = l_Controller, motion = l_Entry.motion })
				end
			end
		end
	end

	return s_Motions
end

-- ---------------------------------------------------------------------------------------------
-- Build

---json.decode gives a null as a userdata, which a NetEvent and a project save cannot hold.
local function m_WithoutNulls(p_Value)
	if type(p_Value) == 'userdata' then
		return nil
	end

	if type(p_Value) ~= 'table' then
		return p_Value
	end

	local s_Copy = {}

	for l_Key, l_Value in pairs(p_Value) do
		s_Copy[l_Key] = m_WithoutNulls(l_Value)
	end

	return s_Copy
end

---@param p_Done fun(p_Result: table) runs with the job's result, unless the level goes away first
---@return boolean|nil ok, string|nil error
function WeaponMotions:Submit(p_Operation, p_Request, p_Done)
	if AssetCompiler == nil then
		return nil, 'The server has no asset compiler.'
	end

	return CompilerJobs:Submit(p_Operation, json.encode(p_Request), p_Done)
end

---Builds the motions of a weapon and loads them for every player. The weapon does not change.
---@param p_Motions table the complete list for the weapon: { controller, motion = the id of a motion } each
---@param p_Callback fun(p_Build: table|nil, p_Error: string|nil, p_Refused: table|nil) p_Refused
---lists the motions that are not in the build because they cannot replace their controller: { id = the Blender id, controller,
---reason } each
---@return boolean|nil ok, string|nil error
function WeaponMotions:Build(p_Weapon, p_Motions, p_Callback)
	local s_Path, s_Error = self:GameWeapon(p_Weapon)

	if s_Path == nil then
		return nil, s_Error
	end

	local s_Choices = {}

	for _, l_Entry in ipairs(p_Motions) do
		local s_Motion = self:Find(l_Entry.motion)

		if s_Motion == nil then
			return nil, 'The project does not have this motion.'
		end

		table.insert(s_Choices, { controller = l_Entry.controller, action = s_Motion.handle })
	end

	return self:Submit('build_weapon_motions', { id = tostring(MathUtils:RandomGuid()):lower(), motions = s_Choices,
		unlock = p_Weapon.instance, weapon = { kind = 'animation', subject = s_Path, character = CHARACTER } }, function(p_Result)
		if p_Result.status ~= 200 then
			p_Callback(nil, p_Result.message or 'Rime could not build the motions.')
			return
		end

		local s_Report = json.decode(p_Result.report)
		local s_Used = {}

		for _, l_Motion in ipairs(s_Report.motions) do
			for _, l_Entry in ipairs(p_Motions) do
				if l_Entry.controller == l_Motion.controller and self:Find(l_Entry.motion).key == l_Motion.id then
					table.insert(s_Used, { controller = l_Entry.controller, motion = l_Entry.motion,
						sequences = m_WithoutNulls(l_Motion.sequences), sounds = l_Motion.sounds })
				end
			end
		end

		local s_Build = { motions = s_Used, warnings = s_Report.warnings, motionBuilder = s_Report.motionBuilder,
			package = { partition = s_Report.package.partition:lower(), instance = s_Report.package.instance:lower() },
			-- MountSuperBundle and BeginLoadData add the platform prefix.
			bundle = { name = s_Report.bundle:gsub('^[Ww]in32/', ''), toc = p_Result.outputs.toc, sb = p_Result.outputs.sb } }
		local s_Ok, s_AddError = StagedBundles:Add(s_Build.bundle.name, s_Build.bundle.toc, s_Build.bundle.sb, function(p_Error)
			if p_Error == nil then
				self.m_Builds[s_Build.package.partition] = s_Build
				m_Logger:Write('Built ' .. #s_Used .. ' motions for ' .. s_Path .. ' (' .. s_Build.bundle.name .. ')')
				p_Callback(s_Build, nil, s_Report.refused)
			else
				p_Callback(nil, p_Error)
			end
		end)

		if not s_Ok then
			p_Callback(nil, s_AddError)
		end
	end)
end

---{ weapon, motions, build = any id }. The push 'weaponMotionsBuilt' brings { id, package, warnings | error }. warnings has
---only those that the weapon's present build does not have.
function WeaponMotions:BuildForEditor(_, p_Args, p_Player)
	if BuildTest:IsActive() then
		return nil, BuildTest.RUNNING_ERROR
	end

	local s_Name = p_Player.name
	local s_Ok, s_Error = self:Build(p_Args.weapon, p_Args.motions, function(p_Build, p_BuildError, p_Refused)
		local s_Warnings = p_Build ~= nil and p_Build.warnings or {}

		-- The author chose one motion, so without it there is nothing to change.
		if p_Refused ~= nil and #p_Refused > 0 then
			p_Build, p_BuildError = nil, p_Refused[1].reason
		end

		local s_Present = self:BuildOf(p_Args.weapon)
		local s_Known, s_New = {}, {}

		for _, l_Warning in ipairs(s_Present ~= nil and s_Present.warnings or {}) do
			s_Known[l_Warning] = true
		end

		for _, l_Warning in ipairs(s_Warnings) do
			if not s_Known[l_Warning] then
				table.insert(s_New, l_Warning)
			end
		end

		GameplayCatalog:PushTo(s_Name, { event = 'weaponMotionsBuilt', id = p_Args.build, package = p_Build and p_Build.package,
			warnings = s_New, error = p_BuildError })
	end)

	return s_Ok and {} or nil, s_Error
end

---The weapons of the project that can use motions from Blender.
function WeaponMotions:Weapons()
	local s_Weapons, s_Added = {}, {}

	local function s_Add(p_Record)
		if not s_Added[p_Record.instance] then
			s_Added[p_Record.instance] = true
			table.insert(s_Weapons, { partition = p_Record.partition, instance = p_Record.instance })
		end
	end

	for _, l_Change in pairs(GameplayEdits.m_Changes) do
		if l_Change.field == '@' .. NOTE then
			s_Add(l_Change)
		end
	end

	for _, l_Entry in ipairs(GameplayEdits.m_Duplicates) do
		if l_Entry.type == 'SoldierWeaponUnlockAsset' then
			s_Add(l_Entry)
		end
	end

	return s_Weapons
end

---The weapons that play the build of another one because they were copied from it.
---@param p_Weapon table the unlock of the weapon whose note has the build
function WeaponMotions:CopiesWithBuild(p_Weapon)
	local s_Build = GameplayEdits:NoteValue(p_Weapon, NOTE)
	local s_Copies = {}

	for _, l_Weapon in ipairs(s_Build ~= nil and self:Weapons() or {}) do
		local s_Used = GameplayEdits:NoteValue(l_Weapon, NOTE) == nil and self:BuildOf(l_Weapon) or nil

		if s_Used ~= nil and s_Used.package.partition == s_Build.package.partition then
			table.insert(s_Copies, l_Weapon)
		end
	end

	return s_Copies
end

---The weapons whose motions another version of the motion builder built.
---@param p_MotionBuilder number the present version
function WeaponMotions:Old(p_MotionBuilder)
	local s_Old = {}

	for _, l_Weapon in ipairs(self:Weapons()) do
		local s_Build = self:BuildOf(l_Weapon)

		if s_Build ~= nil and s_Build.motionBuilder ~= p_MotionBuilder then
			table.insert(s_Old, { weapon = l_Weapon, path = WeaponReceive:DocumentPath(l_Weapon), name = GameplayRecords:WeaponName(l_Weapon),
				motions = s_Build.motions })
		end
	end

	return s_Old
end

---The build of a package. A weapon that was copied from another uses the build of that one, so all notes count.
---@param p_Partition string
function WeaponMotions:FindBuild(p_Partition)
	local s_Partition = tostring(p_Partition):lower()

	if self.m_Builds[s_Partition] ~= nil then
		return self.m_Builds[s_Partition]
	end

	for _, l_Build in ipairs(self:BuildsIn(GameplayEdits.m_Changes)) do
		if l_Build.package.partition == s_Partition then
			return l_Build
		end
	end

	return nil
end

---The builds in the notes of the weapons.
---@param p_Changes table the changes of GameplayEdits or the records of a project save
function WeaponMotions:BuildsIn(p_Changes)
	local s_Builds = {}

	for _, l_Change in pairs(p_Changes) do
		if l_Change.field == '@' .. NOTE then
			table.insert(s_Builds, l_Change.value)
		end
	end

	return s_Builds
end

-- ---------------------------------------------------------------------------------------------
-- Use

---Gives a weapon a build of motions, or the game's motions when p_Build is nil.
---@param p_Links table|nil from Links, when they changed
---@return table|nil result, string|nil error
function WeaponMotions:Set(p_Op, p_Weapon, p_Build, p_Links)
	if p_Build ~= nil then
		local s_Refusal = StagedBundles:Refusal(p_Build.bundle.name)

		if s_Refusal ~= nil then
			return nil, s_Refusal
		end
	end

	local s_Before = self:BuildOf(p_Weapon)
	local s_Copies = self:CopiesWithBuild(p_Weapon)
	local s_Data, s_Error = m_ReadPackage(p_Weapon)
	p_Op.m_IsForOneWeapon = true

	if s_Data ~= nil then
		s_Data, s_Error = p_Op:Own(p_Weapon, s_Data)
	end

	if s_Data == nil then
		return nil, s_Error
	end

	local s_Change, s_SetError = p_Op:Set(s_Data, 'AnimationData', p_Build and p_Build.package or m_GamePackage(s_Data))

	if s_Change == nil then
		return nil, s_SetError
	end

	local s_Ok, s_NoteError = p_Op:Note(p_Weapon, NOTE, p_Build)

	if s_Ok and p_Links ~= nil then
		s_Ok, s_NoteError = p_Op:Note(p_Weapon, LINKS, p_Links)
	end

	if s_Ok and p_Build ~= nil then
		s_Ok, s_NoteError = WeaponSounds:KeepMarks(p_Op, p_Weapon, s_Before, p_Build)
	end

	-- A copy goes on with the build, which only the note of this weapon had.
	for _, l_Copy in ipairs(s_Copies) do
		if s_Ok then
			s_Ok, s_NoteError = p_Op:InDocumentOf(l_Copy.instance, function()
				local s_Noted, s_Error = p_Op:Note(l_Copy, NOTE, s_Before)

				if not s_Noted then
					return nil, s_Error
				end

				return WeaponSounds:KeepMarks(p_Op, l_Copy, s_Before, s_Before)
			end)
		end
	end

	return s_Ok and { copied = p_Op.m_Copied } or nil, s_NoteError
end

-- ---------------------------------------------------------------------------------------------
-- Project

---The motions that a weapon uses, and those that the notes of the weapons list as received.
function WeaponMotions:ExportForProject()
	local s_Kept = {}
	local s_Records = {}

	for _, l_Build in ipairs(self:BuildsIn(GameplayEdits.m_Changes)) do
		for _, l_Entry in ipairs(l_Build.motions) do
			s_Kept[l_Entry.motion] = true
		end
	end

	for _, l_Change in pairs(GameplayEdits.m_Changes) do
		for _, l_Entry in pairs(l_Change.field == '@received' and l_Change.value.motions or {}) do
			s_Kept[l_Entry.id] = true
		end
	end

	for _, l_Motion in ipairs(self.m_Motions) do
		if s_Kept[l_Motion.id] then
			table.insert(s_Records, l_Motion)
		end
	end

	return s_Records
end

function WeaponMotions:RestoreFromProject(p_Records)
	self.m_Motions = p_Records
	self:Push()

	return #p_Records
end

WeaponMotions = WeaponMotions()

return WeaponMotions
