---@class WeaponReceive
---Puts a file from Blender into use on a weapon: POST /weapon of the asset bridge (blender-export.md), one JSON object with
---the authored models and Actions.
---
---Everything in the file is built first. One gameplay op then puts it into use, so the weapon keeps its last version until
---the new one is ready, and one undo takes the whole file back. An item keeps its Blender key: a resend replaces the earlier
---version on this weapon, and other weapons keep theirs. A new item gets a use only when its name, its view or its picked
---action says which.
---
---The note '@received' of the weapon lists what it got: { models = { [model key] = { id, name, use, partition, instance,
---attachment = the type or the unlock that Blender asked for } }, motions = { [Action key] = { id, name, view, scene = the
---key of the weapon scene in Blender } } }.
WeaponReceive = class 'WeaponReceive'

---@type Logger
local m_Logger = Logger("WeaponReceive", false)

local EbxEdits = require '__shared/EbxEdits'

local NOTE = 'received'

---Raise it with VERSION of the Blender add-on and WeaponReference.CurrentVersion of Rime when what they send to each other for a
---weapon changes.
WeaponReceive.VERSION = 1

function WeaponReceive:__init()
	-- Player name -> the unlock of the weapon that player works on.
	self.m_Open = {}
	-- The files in the making, as Receive makes them.
	self.m_Files = {}
	-- Player name -> the file with only the models, until the complete file from Blender takes them.
	self.m_Early = {}

	GameplayEdits:AddOp('openWeapon', function(_, p_Args, p_Player)
		self.m_Open[p_Player.name] = p_Args.weapon

		if p_Args.weapon ~= nil then
			-- Rime needs some seconds for the first motions, so they are read before the author asks for them.
			WeaponMotions:Actions(p_Args.weapon, function() end)
		end

		return {}
	end, true)
	GameplayEdits:AddOp('receiveWeapon', function(...) return self:Use(...) end)
	GameplayEdits:AddOp('chooseWeaponModel', function(...) return self:Choose(...) end)

	Events:Subscribe('Player:Left', self, self.OnPlayerLeft)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

function WeaponReceive:OnPlayerLeft(p_Player)
	self.m_Open[p_Player.name] = nil
	self:DropEarly(p_Player.name)
end

function WeaponReceive:OnLevelDestroy()
	self.m_Open = {}
	self.m_Early = {}

	for l_File, _ in pairs(self.m_Files) do
		l_File.answer(503, json.encode({ message = 'The level was closed. Load it, then send again.' }))
	end

	self.m_Files = {}
end

-- Blender names often have _ or - where the editor's name has a space or a comma.
local function m_SameName(p_A, p_B)
	local function s_Plain(p_Name)
		return p_Name:lower():gsub('[%s_,%-]+', ' '):match('^ ?(.-) ?$')
	end

	return s_Plain(p_A) == s_Plain(p_B)
end

-- ---------------------------------------------------------------------------------------------
-- Receive

---A weapon of the project gets the file itself. For a weapon of the game it goes to the weapon that is open in the editor.
---@param p_Blueprint string the guid of the weapon that the artist picked in Blender
---@return table|nil weapon the unlock of the weapon that a file is for, string|nil error
function WeaponReceive:WeaponFor(p_Player, p_Blueprint)
	for _, l_Entry in ipairs(GameplayEdits.m_Duplicates) do
		if l_Entry.type == 'SoldierWeaponUnlockAsset' and l_Entry.parts.blueprint == p_Blueprint:lower() then
			return { partition = l_Entry.partition, instance = l_Entry.instance }
		end
	end

	if self.m_Open[p_Player.name] ~= nil then
		return self.m_Open[p_Player.name]
	end

	return nil, 'Open the weapon that this is for in VeniceEditor, then send again. For a new weapon, open Gameplay, Weapons and press New weapon.'
end

---Blender sends the SHA-256 of a model or a motion in place of it first.
---@param p_Item string an item of a file as JSON text
---@return string|nil hash nil for a whole item
local function m_Hash(p_Item)
	return p_Item:sub(1, 1) == '"' and json.decode(p_Item) or nil
end

---Blender sends the models alone first, with "more", while it still reads the motions. Their build starts at once, and the
---complete file takes it over when it has the same models.
---@param p_Body string the file as JSON text
---@param p_Answer fun(p_Status: integer, p_Body: string) called once: after the build, at once for a file with "more", or with
---the hashes of the items that Blender has to send whole, as { missing = hashes }
function WeaponReceive:Receive(p_Player, p_Body, p_Answer)
	local function s_Refuse(p_Status, p_Message)
		p_Answer(p_Status, json.encode({ message = p_Message }))
	end

	if BuildTest:IsActive() then
		s_Refuse(409, BuildTest.RUNNING_ERROR)
		return
	end

	local s_Fields = AssetCompiler:JsonFields(p_Body, { 'version', 'weapon', 'view', 'models', 'actions', 'attachments', 'scene',
		'sceneModels', 'sceneMotions', 'more' })
	local s_Models = s_Fields and AssetCompiler:JsonItems(s_Fields.models or '[]')
	local s_Actions = s_Fields and AssetCompiler:JsonItems(s_Fields.actions or '[]')

	if s_Models == nil or s_Actions == nil or s_Fields.weapon == nil then
		s_Refuse(400, 'This is not a weapon file from Blender.')
		return
	elseif tonumber(s_Fields.version) ~= self.VERSION then
		s_Refuse(409, 'The Blender add-on and VeniceEditor on the server are not from the same version of VU. Install both from the same version.')
		return
	elseif #s_Models + #s_Actions == 0 then
		-- Blender could not read the motions after it sent the models.
		self:DropEarly(p_Player.name)
		s_Refuse(400, 'The file has no models and no Actions.')
		return
	end

	local s_Weapon, s_Error = self:WeaponFor(p_Player, tostring(json.decode(s_Fields.weapon).instance))

	if s_Weapon == nil then
		s_Refuse(409, s_Error)
		return
	end

	-- The files with the same text have the same models for the same use.
	local s_Parts = { s_Weapon.instance, s_Fields.view or '', s_Fields.attachments or '' }
	local s_Hashes = {}

	for i, l_Document in ipairs(s_Models) do
		s_Hashes[i] = m_Hash(l_Document) or AssetCompiler:Sha256(l_Document)
		table.insert(s_Parts, s_Hashes[i])
	end

	local s_Early = self.m_Early[p_Player.name]
	local s_File = { player = p_Player.name, weapon = s_Weapon, view = s_Fields.view and json.decode(s_Fields.view), models = {},
		motions = {}, asked = {}, errors = {}, remarks = {}, waiting = #s_Models + 1, attachments = {},
		text = table.concat(s_Parts, ' ') }

	if s_Early ~= nil and s_Early.text == s_File.text then
		-- It has these models already.
		s_File, s_Models = s_Early, {}
	else
		self:DropEarly(p_Player.name)

		for _, l_Attachment in ipairs(s_Fields.attachments and json.decode(s_Fields.attachments) or {}) do
			s_File.attachments[l_Attachment.model] = l_Attachment
		end
	end

	local s_Received = GameplayEdits:NoteValue(s_Weapon, NOTE)

	for _, l_Key in ipairs(s_Fields.sceneModels and json.decode(s_Fields.sceneModels) or {}) do
		if s_Received == nil or s_Received.models[l_Key] == nil then
			s_File.remarks = { 'VeniceEditor does not have all of your models yet. Press Send to VeniceEditor in Blender to send them.' }
		end
	end

	local s_Missing = {}

	for i, l_Document in ipairs(s_Models) do
		if m_Hash(l_Document) ~= nil and self:FindModel(s_File, s_Hashes[i]) == nil then
			table.insert(s_Missing, s_Hashes[i])
		end
	end

	for _, l_Action in ipairs(s_Actions) do
		local s_Hash = m_Hash(l_Action)

		if s_Hash ~= nil and WeaponMotions:FindHash(s_Hash) == nil then
			table.insert(s_Missing, s_Hash)
		end
	end

	if #s_Missing > 0 then
		p_Answer(200, json.encode({ missing = s_Missing }))
		return
	end

	self.m_Files[s_File] = true

	for i, l_Document in ipairs(s_Models) do
		self:ImportModel(s_File, l_Document, s_Hashes[i])
	end

	if s_Fields.more == 'true' then
		self.m_Early[s_File.player] = s_File
		s_File.answer = function() end
		p_Answer(200, '{}')
		return
	end

	self.m_Early[s_File.player] = nil
	s_File.answer = p_Answer
	s_File.scene = s_Fields.scene and json.decode(s_Fields.scene)
	s_File.sceneMotions = s_Fields.sceneMotions and json.decode(s_Fields.sceneMotions)
	self:Push(s_File, { event = 'weaponReceiving' })

	local s_MotionCount = #WeaponMotions.m_Motions

	for _, l_Action in ipairs(s_Actions) do
		local s_Hash = m_Hash(l_Action)
		local s_Motion, s_MotionError

		if s_Hash ~= nil then
			s_Motion = WeaponMotions:FindHash(s_Hash)
		else
			s_Motion, s_MotionError = WeaponMotions:Import(l_Action)
		end

		table.insert(s_Motion ~= nil and s_File.motions or s_File.errors, s_Motion or s_MotionError)
	end

	if #WeaponMotions.m_Motions > s_MotionCount then
		WeaponMotions:Push()
	end

	self:Continue(s_File, self.BuildMotions)
end

---Forgets the models that came first when no complete file takes them.
function WeaponReceive:DropEarly(p_Player)
	local s_File = self.m_Early[p_Player]

	if s_File == nil then
		return
	end

	self.m_Early[p_Player] = nil
	self.m_Files[s_File] = nil

	for _, l_Model in ipairs(s_File.models) do
		WeaponModels:Discard(l_Model)
	end
end

---One of the parts that a file waits for is ready. After the last one everything goes into use.
function WeaponReceive:PartDone(p_File)
	p_File.waiting = p_File.waiting - 1

	if p_File.waiting == 0 and self.m_Files[p_File] then
		self:Continue(p_File, self.Finish)
	end
end

---@param p_Step function BuildMotions or Finish
function WeaponReceive:Continue(p_File, p_Step)
	GameplayEdits:WhenReady(function()
		local s_Ok, s_Error = pcall(p_Step, self, p_File)

		-- Blender waits for an answer, and the client forwards no other request before it.
		if not s_Ok then
			m_Logger:Error('Could not use a file from Blender: ' .. tostring(s_Error))
			self:Fail(p_File, 500, 'The server could not use the file. Check the server log.')
		end
	end)
end

function WeaponReceive:Fail(p_File, p_Status, p_Error)
	self.m_Files[p_File] = nil
	self:Push(p_File, { event = 'weaponReceived', error = p_Error })
	p_File.answer(p_Status, json.encode({ message = p_Error }))
end

---The model that was made from the data with this SHA-256, if the weapon can keep it.
function WeaponReceive:FindModel(p_File, p_Hash)
	for _, l_Model in ipairs(self:CurrentModels(p_File.weapon)) do
		local s_IsAttachment = p_File.attachments[l_Model.key] ~= nil

		if l_Model.source == p_Hash and s_IsAttachment == (l_Model.use == 'Attachment')
			and StagedBundles:Refusal(l_Model.bundle) == nil then
			return l_Model
		end
	end

	return nil
end

---@param p_File table the file being received
function WeaponReceive:ModelDone(p_File, p_Name, p_Model, p_Error)
	if not self.m_Files[p_File] then
		if p_Model ~= nil then
			WeaponModels:Discard(p_Model)
		end

		return
	end

	if p_Model ~= nil then
		table.insert(p_File.models, p_Model)

		for _, l_Warning in ipairs(p_Model.warnings or {}) do
			table.insert(p_File.remarks, p_Name .. ': ' .. l_Warning)
		end
	else
		table.insert(p_File.errors, p_Name .. ': ' .. p_Error)
	end

	self:PartDone(p_File)
end

---@param p_File table the file being received
---@param p_Document string the asset document as JSON text, or its hash when the weapon has the model
---@param p_Hash string the SHA-256 of the document
function WeaponReceive:ImportModel(p_File, p_Document, p_Hash)
	local s_Known = self:FindModel(p_File, p_Hash)

	if s_Known ~= nil then
		self:ModelDone(p_File, s_Known.name, s_Known)
		return
	end

	local s_Fields = AssetCompiler:JsonFields(p_Document, { 'id', 'name', 'bones' })
	local s_Key = s_Fields ~= nil and s_Fields.id ~= nil and json.decode(s_Fields.id) or nil
	local s_Name = s_Fields ~= nil and s_Fields.name ~= nil and json.decode(s_Fields.name):lastSegment() or 'A model'
	local s_HasBones = s_Fields ~= nil and #(AssetCompiler:JsonItems(s_Fields.bones or '[]') or {}) > 0
	local s_IsHeld = s_HasBones or m_SameName(s_Name, GameplayRecords:WeaponName(p_File.weapon))

	local function s_Done(p_Model, p_Error)
		self:ModelDone(p_File, s_Name, p_Model, p_Error)
	end

	local s_Present = nil

	for _, l_Model in ipairs(self:CurrentModels(p_File.weapon)) do
		if l_Model.key == s_Key then
			s_Present = l_Model
			break
		end
	end

	local s_Use = s_IsHeld and 'Held' or 'Projectile'

	if s_Key ~= nil and p_File.attachments[s_Key] ~= nil then
		s_Use = 'Attachment'
	end

	WeaponMaterials:Merge(p_Document, s_Present, function(p_Merged, p_Materials)
		if p_Merged == nil then
			s_Done(nil, p_Materials)
			return
		end

		local s_Import, s_Error = WeaponModels:Import(p_Merged, s_Use, s_Done, p_Materials, p_Hash, true)

		if s_Import == nil then
			s_Done(nil, s_Error)
		end
	end)
end

---The motions that this weapon got from the same Blender scene and that the author deleted there since.
---@return table names by their Blender keys
function WeaponReceive:DeletedMotions(p_File)
	local s_Received = p_File.sceneMotions ~= nil and GameplayEdits:NoteValue(p_File.weapon, NOTE)
	local s_Deleted = {}

	for l_Key, l_Entry in pairs(s_Received and s_Received.motions or {}) do
		if l_Entry.scene == p_File.scene then
			s_Deleted[l_Key] = l_Entry.name
		end
	end

	for _, l_Key in ipairs(p_File.sceneMotions or {}) do
		s_Deleted[l_Key] = nil
	end

	return s_Deleted
end

---Builds the motions of the weapon while the models are built, in one build for all of them. This is one part of the file.
---Another weapon that has an earlier version of a motion keeps it.
function WeaponReceive:BuildMotions(p_File)
	p_File.deleted = self:DeletedMotions(p_File)
	p_File.build = nil

	local s_Before = WeaponMotions:Of(p_File.weapon)

	self:FindActions(p_File, s_Before, self:NewVersions(p_File, s_Before))
end

---@param p_Before table the motions of the weapon as in WeaponMotions:Of
---@return table after the same with the motions of the file in place of their earlier versions and without the deleted ones
function WeaponReceive:NewVersions(p_File, p_Before)
	local s_ByKey, s_After = {}, {}

	for _, l_Motion in ipairs(p_File.motions) do
		s_ByKey[l_Motion.key] = l_Motion
	end

	for _, l_Entry in ipairs(p_Before) do
		local s_Key = WeaponMotions:Find(l_Entry.motion).key
		local s_New = s_ByKey[s_Key]

		if p_File.deleted[s_Key] == nil then
			table.insert(s_After, { controller = l_Entry.controller, motion = s_New ~= nil and s_New.id or l_Entry.motion })
		end
	end

	return s_After
end

---A controller plays several motions when each is for another number of loaded rounds.
---@param p_Entries table the motions of a weapon as in WeaponMotions:Of
local function m_IsFree(p_Entries, p_Controller, p_Motion)
	for _, l_Entry in ipairs(p_Entries) do
		if l_Entry.controller == p_Controller then
			local s_Rounds = WeaponMotions:Find(l_Entry.motion).rounds

			if s_Rounds == nil or p_Motion.rounds == nil or s_Rounds == p_Motion.rounds then
				return false
			end
		end
	end

	return true
end

local function m_SameMotions(p_A, p_B)
	local s_Motions = {}

	for _, l_Entry in ipairs(p_A) do
		s_Motions[l_Entry.controller .. l_Entry.motion] = true
	end

	for _, l_Entry in ipairs(p_B) do
		if not s_Motions[l_Entry.controller .. l_Entry.motion] then
			return false
		end
	end

	return #p_A == #p_B
end

---Gives the new motions of a file their action, then builds. An action that has a motion from Blender keeps it. A motion
---that got no action before, or that has another one in Blender now, is tried again. One that the author took out of use
---in the editor stays out.
function WeaponReceive:FindActions(p_File, p_Before, p_After)
	local s_Received = GameplayEdits:NoteValue(p_File.weapon, NOTE)
	local s_Known = s_Received ~= nil and s_Received.motions or {}
	local s_New, s_IsUsed = {}, {}

	for _, l_Entry in ipairs(p_After) do
		s_IsUsed[WeaponMotions:Find(l_Entry.motion).key] = true
	end

	for _, l_Motion in ipairs(p_File.motions) do
		local s_Entry = s_Known[l_Motion.key]
		local s_Old = s_Entry ~= nil and WeaponMotions:Find(s_Entry.id) or nil
		-- Motions of an older add-on have a source only when they are copies.
		local s_HasOtherAction = s_Old ~= nil and (s_Old.action ~= l_Motion.action
			or s_Old.source ~= nil and l_Motion.source ~= nil and s_Old.source ~= l_Motion.source)

		if s_IsUsed[l_Motion.key] then
			if s_HasOtherAction then
				table.insert(p_File.errors, 'Motions: ' .. l_Motion.name .. ' keeps the action that it has in VeniceEditor. Change it there.')
			end
		elseif s_Entry == nil or s_Entry.open or s_HasOtherAction then
			table.insert(s_New, l_Motion)
			p_File.asked[l_Motion.key] = true
		end
	end

	local function s_Build()
		if m_SameMotions(p_Before, p_After) then
			self:PartDone(p_File)
		else
			self:BuildFor(p_File, p_Before, p_After)
		end
	end

	if #s_New == 0 then
		s_Build()
		return
	end

	local function s_Fit(p_Actions, p_Error, p_Words)
		if p_Actions == nil then
			table.insert(p_File.errors, p_Error)
			s_Build()
			return
		end

		p_File.links = WeaponMotions:Links(p_File.weapon, p_Actions, p_Before)

		for _, l_Motion in ipairs(s_New) do
			local s_Action = l_Motion.action

			for l_Action, l_Name in pairs(p_Words) do
				if s_Action == nil and l_Motion.source == nil and m_SameName(l_Motion.name, l_Name) then
					s_Action = l_Action
				end
			end

			for _, l_Controller in ipairs(WeaponMotions:Fit(p_Actions, { name = l_Motion.name, view = l_Motion.view, action = s_Action,
				source = l_Motion.source }) or {}) do
				-- The author made a motion for an action that followed another one.
				if p_File.links[l_Controller] then
					p_File.links[l_Controller] = false
					p_After = WeaponMotions:Without(p_After, l_Controller)
				end

				if m_IsFree(p_After, l_Controller, l_Motion) then
					table.insert(p_After, { controller = l_Controller, motion = l_Motion.id })
				end
			end
		end

		p_After = WeaponMotions:FollowLinks(p_After, p_File.links)
		s_Build()
	end

	local s_Ok, s_Error = WeaponMotions:Actions(p_File.weapon, s_Fit)

	if s_Ok == nil then
		s_Fit(nil, s_Error)
	end
end

---A motion that cannot be used does not stop the others. The weapon keeps the earlier version of it.
function WeaponReceive:BuildFor(p_File, p_Before, p_After)
	-- The same for every version of one Blender Action.
	local function s_Key(p_Entry)
		return p_Entry.controller .. WeaponMotions:Find(p_Entry.motion).key
	end

	if #p_After == 0 then
		p_File.build = { before = p_Before }
		self:PartDone(p_File)
		return
	end

	local function s_Done(p_Build, p_Error, p_Refused)
		if p_Build == nil then
			table.insert(p_File.errors, 'Motions: ' .. p_Error)

			-- The weapon keeps all of its motions.
			p_File.deleted = {}
			self:PartDone(p_File)
			return
		end

		local s_Refused, s_Earlier, s_Kept, s_IsSaid = {}, {}, {}, {}

		for _, l_Refused in ipairs(p_Refused) do
			s_Refused[l_Refused.controller .. l_Refused.id] = true

			if not s_IsSaid[l_Refused.reason] then
				s_IsSaid[l_Refused.reason] = true
				table.insert(p_File.errors, 'Motions: ' .. l_Refused.reason)
			end
		end

		for _, l_Entry in ipairs(p_Before) do
			s_Earlier[s_Key(l_Entry)] = l_Entry
		end

		for _, l_Entry in ipairs(p_After) do
			local s_Usable = l_Entry

			if s_Refused[s_Key(l_Entry)] then
				s_Usable = s_Earlier[s_Key(l_Entry)]
			end

			table.insert(s_Kept, s_Usable)
		end

		local s_Present = WeaponMotions:BuildOf(p_File.weapon)

		if m_SameMotions(p_Before, s_Kept) and (s_Present == nil or s_Present.motionBuilder == p_Build.motionBuilder) then
			self:PartDone(p_File)
			return
		end

		-- An earlier motion can be refused too. Then the weapon goes on without it.
		if not m_SameMotions(p_Build.motions, s_Kept) and not m_SameMotions(p_After, s_Kept) then
			self:BuildFor(p_File, p_Before, s_Kept)
			return
		end

		for _, l_Warning in ipairs(p_Build.warnings) do
			table.insert(p_File.remarks, 'Motions: ' .. l_Warning)
		end

		p_File.build = { before = p_Before, build = p_Build }
		self:PartDone(p_File)
	end

	local s_Ok, s_Error = WeaponMotions:Build(p_File.weapon, p_After, s_Done)

	if s_Ok == nil then
		s_Done(nil, s_Error)
	end
end

---Every item is built and every player has it, or it failed.
function WeaponReceive:Finish(p_File)
	if p_File.build ~= nil and not m_SameMotions(p_File.build.before, WeaponMotions:Of(p_File.weapon)) then
		-- The author chose other motions during the build.
		p_File.waiting = 1
		self:BuildMotions(p_File)
		return
	end

	for _, l_Model in ipairs(p_File.models) do
		WeaponModels:Keep(l_Model)
	end

	self.m_Files[p_File] = nil
	local s_Player = PlayerManager:GetPlayerByName(p_File.player)

	if s_Player == nil then
		return
	end

	local s_Reply, s_Error = nil, table.concat(p_File.errors, '\n')

	if #p_File.models + #p_File.motions > 0 then
		s_Reply, s_Error = GameplayEdits:Request(s_Player, { op = 'receiveWeapon', kind = 'weapon', weapon = p_File.weapon,
			path = self:DocumentPath(p_File.weapon), file = p_File })
	end

	if s_Reply == nil then
		m_Logger:Warning('A file from Blender was not used: ' .. s_Error)
		self:Fail(p_File, 400, s_Error)
		return
	end

	BuildTest:Changed()
	GameplayEdits:PushChanges()

	s_Reply.event = 'weaponReceived'
	s_Reply.errors = p_File.errors
	s_Reply.remarks = p_File.remarks
	self:Push(p_File, s_Reply)

	local s_Text = (s_Reply.again and 'Updated ' or 'Sent to ') .. GameplayRecords:WeaponName(p_File.weapon) .. '.'

	local s_Unused = {}

	for _, l_List in ipairs({ s_Reply.unusedModels, s_Reply.unusedMotions }) do
		for _, l_Name in ipairs(l_List) do
			table.insert(s_Unused, l_Name)
		end
	end

	if #s_Unused > 0 then
		s_Text = s_Text .. ' Not used yet: ' .. table.concat(s_Unused, ', ') .. '.'
	end

	if #s_Reply.deleted > 0 then
		s_Text = s_Text .. ' Deleted in Blender and removed here: ' .. table.concat(s_Reply.deleted, ', ') .. '.'
	end

	for _, l_List in ipairs({ p_File.errors, p_File.remarks }) do
		for _, l_Text in ipairs(l_List) do
			s_Text = s_Text .. '\n' .. l_Text
		end
	end

	p_File.answer(200, json.encode({ message = s_Text }))
end

function WeaponReceive:DocumentPath(p_Weapon)
	return GameplayCatalog:Path(GameplayEdits:FindUnlock(p_Weapon).weapon)
end

function WeaponReceive:Push(p_File, p_Result)
	p_Result.weapon = p_File.weapon
	GameplayCatalog:PushTo(p_File.player, p_Result)
end

-- ---------------------------------------------------------------------------------------------
-- Use

---@return table|nil projectile the data of the round that the weapon fires, string|nil name
local function m_Round(p_Op, p_Weapon)
	local s_Firing = p_Op:Get(GameplayEdits:WeaponData(p_Weapon), 'WeaponFiring')
	local s_Shot = s_Firing ~= nil and p_Op:Get(s_Firing, 'PrimaryFire')

	if not s_Shot then
		return nil
	end

	local s_Blueprint = p_Op:Get(s_Shot, 'Shot.Projectile')
	local s_HasBlueprint = s_Blueprint ~= nil and not EbxEdits.IsNullReference(s_Blueprint)
	local s_Round = s_HasBlueprint and p_Op:Get(s_Blueprint, 'Object') or p_Op:Get(s_Shot, 'Shot.ProjectileData')

	if s_Round == nil or EbxEdits.IsNullReference(s_Round) then
		return nil
	end

	local s_Root = EbxEdits.Find(s_HasBlueprint and s_Blueprint or s_Round)

	return s_Round, s_Root ~= nil and GameplayCatalog:_Row('ammo', s_Root).name or nil
end

---Gives one use of the weapon a model, or its original one without p_Model. While aiming and for other players the weapon
---shows the held model until the author chooses another, so those two follow a new held model.
---@param p_Model string|table|nil as in WeaponModels:Set
---@return boolean|nil ok, string|nil error
local function m_SetModel(p_Op, p_Weapon, p_Use, p_Model)
	if p_Use == 'projectile' then
		local s_Round = m_Round(p_Op, p_Weapon)

		if s_Round == nil then
			return nil, 'This weapon has no projectile.'
		end

		return WeaponModels:Set(p_Op, { weapon = p_Weapon, uses = { p_Use }, projectile = s_Round,
			model = p_Model or GameplayEdits:StockValue(s_Round, 'Mesh') })
	end

	local s_Data = GameplayEdits:WeaponData(p_Weapon)
	local s_Now, s_Original = {}, {}

	for _, l_Use in ipairs({ 'held', 'aiming', 'otherPlayers' }) do
		local s_Field = WeaponModels.HeldField(l_Use, 0)
		s_Now[l_Use] = p_Op:Get(s_Data, s_Field)
		s_Original[l_Use] = GameplayEdits:StockValue(s_Data, s_Field)
	end

	local s_IsHeldOriginal = EbxEdits.SameValue(s_Now.held, s_Original.held)
	local s_Models = {}

	if p_Use == 'held' then
		s_Models.held = p_Model or s_Original.held

		for _, l_Use in ipairs({ 'aiming', 'otherPlayers' }) do
			local s_IsOriginal = EbxEdits.SameValue(s_Now[l_Use], s_Original[l_Use])

			if s_IsHeldOriginal and s_IsOriginal or not s_IsHeldOriginal and EbxEdits.SameValue(s_Now[l_Use], s_Now.held) then
				s_Models[l_Use] = p_Model or s_Original[l_Use]
			end
		end
	else
		s_Models[p_Use] = p_Model or (s_IsHeldOriginal and s_Original or s_Now)[s_IsHeldOriginal and p_Use or 'held']
	end

	for l_Use, l_Model in pairs(s_Models) do
		local s_Ok, s_Error = WeaponModels:Set(p_Op, { weapon = p_Weapon, uses = { l_Use }, model = l_Model })

		if s_Ok == nil then
			return nil, s_Error
		end
	end

	return true
end

---{ weapon, use = 'held', 'aiming', 'otherPlayers' or 'projectile', model = as in setWeaponModel, or nil for the original }
function WeaponReceive:Choose(p_Op, p_Args)
	local s_Ok, s_Error = m_SetModel(p_Op, p_Args.weapon, p_Args.use, p_Args.model)

	return s_Ok and { copied = p_Op.m_Copied }, s_Error
end

---The entry of a model in the note '@received'.
---@param p_Attachment string|nil the type or the unlock that Blender asked for
local function m_Entry(p_Model, p_Attachment)
	return { id = p_Model.id, name = p_Model.name, use = p_Model.use, partition = p_Model.partition, instance = p_Model.instance,
		attachment = p_Attachment }
end

---Points the weapon of the file at a version of a model in place of its earlier ones.
---@return boolean|nil ok, string|nil error
function WeaponReceive:UseVersion(p_Op, p_Model, p_Weapon)
	-- The reference to this version by the guid of each earlier one.
	local s_Old = {}

	for _, l_Model in ipairs(WeaponModels.m_Models) do
		if l_Model.key == p_Model.key and l_Model ~= p_Model then
			s_Old[l_Model.instance] = { partition = p_Model.partition, instance = p_Model.instance }
		end
	end

	if next(s_Old) == nil then
		return true
	end

	if p_Model.use == 'Attachment' then
		local s_Ok, s_Error = WeaponAttachments:NewVersion(p_Op, p_Model, p_Weapon)

		if s_Ok == nil then
			return nil, s_Error
		end
	end

	local s_Ok, s_Error = p_Op:Repoint(p_Weapon, s_Old)

	for _, l_Key in ipairs({ 'attachments', 'parts' }) do
		local s_Note = s_Ok and p_Op:Get(p_Weapon, '@' .. l_Key)

		if s_Note and WeaponAttachments:ModelReplaced(s_Note, s_Old, p_Model.instance) then
			s_Ok, s_Error = p_Op:Note(p_Weapon, l_Key, s_Note)
		end
	end

	return s_Ok, s_Error
end

---Points everything in the project that uses a model at another version of it.
---@param p_Old table the model, an entry of WeaponModels
---@return boolean|nil ok, string|nil error
function WeaponReceive:ReplaceModel(p_Op, p_Model, p_Old)
	local s_Old = { [p_Old.instance] = { partition = p_Model.partition, instance = p_Model.instance } }

	-- What a vehicle has beside the mesh.
	for _, l_Name in ipairs({ 'physics', 'inside' }) do
		if p_Old[l_Name] ~= nil then
			s_Old[p_Old[l_Name].instance:lower()] = p_Model[l_Name]
		end
	end

	return p_Op:ReplaceValues(function(p_Change)
		local s_Value, s_Changed = nil, false

		if p_Change.field == '@attachments' or p_Change.field == '@parts' then
			s_Value = GameplayEdits:NoteValue(p_Change, p_Change.field:sub(2))
			s_Changed = WeaponAttachments:ModelReplaced(s_Value, s_Old, p_Model.instance)
		elseif p_Change.field == '@' .. NOTE then
			s_Value = GameplayEdits:NoteValue(p_Change, NOTE)
			local s_Entry = s_Value.models[p_Model.key]
			s_Changed = s_Entry ~= nil and s_Old[s_Entry.instance] ~= nil
			s_Value.models[p_Model.key] = s_Changed and m_Entry(p_Model, s_Entry.attachment) or s_Entry
		elseif p_Change.field == VehicleReceive.NOTE_FIELD then
			s_Value = GameplayEdits:NoteValue(p_Change, p_Change.field:sub(2))
			s_Changed = VehicleReceive:ModelReplaced(s_Value, s_Old, p_Model.id, p_Old.id)
		elseif p_Change.scope ~= 'note' then
			s_Value, s_Changed = GameplayEdits.MapReferences(p_Change.value, s_Old)
		end

		return s_Value, s_Changed
	end)
end

---The models that Blender sent for the project's weapons, in the version that each weapon got.
---@param p_Weapon table|nil lists the models of this weapon first
function WeaponReceive:CurrentModels(p_Weapon)
	local s_Notes, s_Models, s_Added = {}, {}, {}

	for _, l_Change in pairs(GameplayEdits.m_Changes) do
		if l_Change.field == '@' .. NOTE then
			local s_IsFirst = p_Weapon ~= nil and EbxEdits.SameValue(p_Weapon, l_Change)
			table.insert(s_Notes, s_IsFirst and 1 or #s_Notes + 1, l_Change.value)
		end
	end

	for _, l_Note in ipairs(s_Notes) do
		for _, l_Entry in pairs(l_Note.models) do
			if not s_Added[l_Entry.id] then
				s_Added[l_Entry.id] = true
				table.insert(s_Models, WeaponModels:Find(l_Entry.id))
			end
		end
	end

	return s_Models
end

---The use that a new model gets by the view of its Blender scene or by its name, unless the author gave that use a model
---already.
---@return string|nil use
function WeaponReceive:UseFor(p_Op, p_Weapon, p_Model, p_View)
	if p_Model.use == 'Held' then
		local s_Data = GameplayEdits:WeaponData(p_Weapon)

		local s_Held, s_OtherPlayers = WeaponModels.HeldField('held', 0), WeaponModels.HeldField('otherPlayers', 0)

		if p_View == 'thirdPerson' then
			local s_Now = p_Op:Get(s_Data, s_OtherPlayers)

			return (EbxEdits.SameValue(s_Now, GameplayEdits:StockValue(s_Data, s_OtherPlayers))
				or EbxEdits.SameValue(s_Now, p_Op:Get(s_Data, s_Held))) and 'otherPlayers' or nil
		end

		local s_IsFree = EbxEdits.SameValue(p_Op:Get(s_Data, s_Held), GameplayEdits:StockValue(s_Data, s_Held))

		return s_IsFree and (p_View == 'firstPerson' or m_SameName(p_Model.name, GameplayRecords:WeaponName(p_Weapon))) and 'held' or nil
	end

	local s_Round, s_Name = m_Round(p_Op, p_Weapon)
	local s_IsFree = s_Name ~= nil and EbxEdits.SameValue(p_Op:Get(s_Round, 'Mesh'), GameplayEdits:StockValue(s_Round, 'Mesh'))

	return s_IsFree and m_SameName(p_Model.name, s_Name) and 'projectile' or nil
end

---Makes the attachment that a model is for, or gives the model to one that the weapon has.
---@param p_Asked table { name, type or unlock } as in the file
---@return table|nil unlock nil without an error when the weapon does not have the attachment, string|nil error
function WeaponReceive:UseAttachment(p_Op, p_Weapon, p_Model, p_Asked)
	local s_Notes = p_Op:Get(p_Weapon, '@attachments') or {}
	local s_Model = { imported = p_Model.id, transform = p_Model.place }
	local s_IsTaken = {}

	for _, l_Note in ipairs(s_Notes) do
		if l_Note.custom and l_Note.unlock.instance == p_Asked.unlock then
			if WeaponAttachments:Shows(p_Op, p_Weapon, l_Note.unlock, p_Model) then
				return l_Note.unlock
			end

			local s_Ok, s_Error = WeaponAttachments:SetModel(p_Op, { weapon = p_Weapon, unlock = l_Note.unlock, model = s_Model })

			return s_Ok and l_Note.unlock, s_Error
		end

		s_IsTaken[(l_Note.name or ''):lower()] = true
	end

	if p_Asked.unlock ~= nil then
		return nil
	end

	local s_Name, s_Number = p_Asked.name, 1

	while s_IsTaken[s_Name:lower()] do
		s_Number = s_Number + 1
		s_Name = p_Asked.name .. ' ' .. s_Number
	end

	local s_Made, s_Error = WeaponAttachments:Create(p_Op, { weapon = p_Weapon, name = s_Name, type = p_Asked.type,
		model = s_Model })

	return s_Made and s_Made.unlock, s_Error
end

---Puts the items of a file that are built into use. { weapon, file }
function WeaponReceive:Use(p_Op, p_Args)
	local s_File = p_Args.file
	local s_Note = p_Op:Get(p_Args.weapon, '@' .. NOTE) or { models = {}, motions = {} }
	local s_Result = { again = false, used = {}, unusedModels = {}, unusedMotions = {}, deleted = {}, attachments = {} }

	-- The other weapons keep what they have, also those that were copied from this one.
	p_Op.m_IsForOneWeapon = true

	-- True when the file has the model that the weapon holds.
	local s_HasHeld = false

	-- A new held model switches off the attachments that the weapon has, so those of the file come after it.
	table.sort(s_File.models, function(p_A, p_B) return p_A.use ~= 'Attachment' and p_B.use == 'Attachment' end)

	for _, l_Model in ipairs(s_File.models) do
		local s_Ok, s_Error = self:UseVersion(p_Op, l_Model, p_Args.weapon)
		local s_Entry = s_Note.models[l_Model.key]
		local s_Asked = s_File.attachments[l_Model.key]
		local s_AskedFor = s_Asked ~= nil and (s_Asked.unlock or s_Asked.type) or nil

		if s_Ok and s_Asked ~= nil and (s_Entry == nil or s_Entry.attachment ~= s_AskedFor) then
			local s_Unlock = nil
			s_Unlock, s_Error = self:UseAttachment(p_Op, p_Args.weapon, l_Model, s_Asked)
			s_Ok = s_Error == nil

			if s_Unlock ~= nil then
				table.insert(s_Result.attachments, s_Unlock.instance)
			elseif s_Ok then
				table.insert(s_File.errors, l_Model.name .. ': this weapon does not have the attachment that was picked in Blender.')
			end

			table.insert(s_Unlock ~= nil and s_Result.used or s_Result.unusedModels, s_Unlock ~= nil and s_Asked.name or l_Model.name)
		elseif s_Ok and s_Entry == nil then
			local s_Use = self:UseFor(p_Op, p_Args.weapon, l_Model, s_File.view)

			if s_Use ~= nil then
				s_Ok, s_Error = m_SetModel(p_Op, p_Args.weapon, s_Use, l_Model.id)
			end

			table.insert(s_Use ~= nil and s_Result.used or s_Result.unusedModels, l_Model.name)
		elseif s_Ok then
			s_Result.again = true
		end

		if not s_Ok then
			return nil, l_Model.name .. ': ' .. s_Error
		end

		if l_Model.use == 'Held' then
			local s_Held = p_Op:Get(GameplayEdits:WeaponData(p_Args.weapon), WeaponModels.HeldField('held', 0))
			s_HasHeld = s_HasHeld or s_Held.instance == l_Model.instance
		elseif s_HasHeld and l_Model.use == 'Attachment' then
			s_Ok, s_Error = WeaponAttachments:KeepOn(p_Op, p_Args.weapon, l_Model)

			if s_Ok == nil then
				return nil, s_Error
			end
		end

		s_Note.models[l_Model.key] = m_Entry(l_Model, s_AskedFor)
	end

	local s_Used, s_IsSent = {}, {}

	if s_File.build ~= nil then
		local s_Ok, s_Error = WeaponMotions:Set(p_Op, p_Args.weapon, s_File.build.build, s_File.links)

		if s_Ok == nil then
			return nil, 'Motions: ' .. s_Error
		end
	end

	for _, l_Entry in ipairs(WeaponMotions:Of(p_Args.weapon)) do
		s_Used[l_Entry.motion] = true
	end

	for _, l_Motion in ipairs(s_File.motions) do
		local s_IsNew, s_IsAsked = s_Note.motions[l_Motion.key] == nil, s_File.asked[l_Motion.key]

		if s_IsNew or s_IsAsked then
			table.insert(s_Used[l_Motion.id] and s_Result.used or s_Result.unusedMotions, l_Motion.name)
		end

		s_Result.again = s_Result.again or not s_IsNew
		s_IsSent[l_Motion.name] = true
		s_Note.motions[l_Motion.key] = { id = l_Motion.id, name = l_Motion.name, view = l_Motion.view, scene = s_File.scene,
			open = s_IsAsked and not s_Used[l_Motion.id] or nil }
	end

	for l_Key, l_Name in pairs(s_File.deleted) do
		s_Note.motions[l_Key] = nil

		-- One with the same name takes its place.
		if not s_IsSent[l_Name] then
			table.insert(s_Result.deleted, l_Name)
		end
	end

	table.sort(s_Result.deleted)

	s_Result.copied = p_Op.m_Copied

	local s_Ok, s_Error = p_Op:Note(p_Args.weapon, NOTE, s_Note)

	return s_Ok and s_Result, s_Error
end

WeaponReceive = WeaponReceive()

return WeaponReceive
