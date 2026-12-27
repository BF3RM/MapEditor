---@class Minimaps
---The minimap of the level: a photo from above, and the shapes of the houses and of the roads and the water. One player's
---client makes them from the level (ext/Client/Minimap.lua), and Rime puts them into a bundle (build_object).
---
---The level's UIMinimapData names the pictures. A change of these fields is a gameplay edit, and its note 'minimap' has
---{ picture = the author's file or nil, preview = a stored PNG in base 64, bundle = { name, toc, sb, partition } }.
Minimaps = class 'Minimaps'

local EbxEdits = require '__shared/EbxEdits'
local MinimapData = require '__shared/Modules/MinimapData'

local m_Logger = Logger('Minimaps', false)

local NOTE = 'minimap'

-- The photo of the maps of the game is blue. A new map has none, and its tint hides the photo.
local PHOTO_TINT = { x = 0.3, y = 0.6, z = 0.8, w = 1 }

-- How strong the houses and the roads are in the maps of the game.
local SHAPE_STRENGTHS = { ['Detail.ColorTint.w'] = 0.3, ['Vegetation.ColorTint.w'] = 0.1 }

-- A client that does not answer for this many seconds is gone.
local PATIENCE = 60

function Minimaps:__init()
	-- The minimap that is made now: { id, player, frame, picture, ground, photos, files, waited }.
	self.m_Job = nil
	self:OnLevelDestroy()

	GameplayEdits:AddOp('minimap', function(...) return self:Read(...) end, true)
	GameplayEdits:AddOp('makeMinimap', function(...) return self:Make(...) end, true)
	GameplayEdits:AddOp('cancelMinimap', function(...) return self:Cancel(...) end, true)
	GameplayEdits:AddOp('useMinimap', function(...) return self:Use(...) end)
	GameplayEdits:AddOp('setMinimapLook', function(...) return self:SetLook(...) end)

	NetEvents:Subscribe('Minimaps:Ground', self, self.OnGround)
	NetEvents:Subscribe('Minimaps:Photo', self, self.OnPhoto)
	NetEvents:Subscribe('Minimaps:Scanned', self, self.OnScanned)
	NetEvents:Subscribe('Minimaps:Failed', self, self.OnFailed)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)

	StagedBundles:AddSource(function(p_Save)
		local s_Bundles = {}

		for _, l_Record in ipairs(p_Save.gameplayEdits or {}) do
			if l_Record.field == '@' .. NOTE then
				local s_Bundle = l_Record.value.bundle
				table.insert(s_Bundles, { name = s_Bundle.name, toc = s_Bundle.toc, sb = s_Bundle.sb, partition = s_Bundle.partition,
					label = 'the minimap' })
			end
		end

		return s_Bundles
	end)
end

function Minimaps:OnLevelDestroy()
	if self.m_Job ~= nil then
		self:Finish(self.m_Job, nil, true)
	end

	-- The made ones by id, in the form of the note, with the references to their pictures in pictures.
	self.m_Made = {}
end

---What the page of the minimap shows. preview names the picture of the project's own minimap. The picture itself comes with
---it when known names another one.
function Minimaps:Read(_, p_Args)
	local s_Component = MinimapData.Component()

	if s_Component == nil then
		return nil, 'This level has no minimap.'
	end

	local s_Note = GameplayEdits:NoteValue(EbxEdits.Reference(s_Component), NOTE)
	local s_Data = s_Component.minimapData
	local s_Preview = s_Note and s_Note.preview

	return { picture = s_Note and s_Note.picture, preview = s_Preview,
		png = s_Preview ~= nil and s_Preview ~= p_Args.known and AssetCompiler:Read(s_Preview) or nil,
		photo = s_Data.detailTextureTint.w, shapes = s_Data.detail.colorTint.w > 0 }
end

-- ---------------------------------------------------------------------------------------------
-- Making

---{ build, picture = a file of AuthorFiles, or nil for a photo of the level }. The push 'minimapMade' brings { id, error },
---and 'minimapProgress' how much is done, from 0 to 1.
function Minimaps:Make(_, p_Args, p_Player)
	if AssetCompiler == nil then
		return nil, 'Rime isn\'t available on the server. Check the server log.'
	elseif BuildTest:IsActive() then
		return nil, BuildTest.RUNNING_ERROR
	elseif self.m_Job ~= nil then
		return nil, 'A minimap is being made. Wait until it is done.'
	end

	local s_Component = MinimapData.Component()

	if s_Component == nil then
		return nil, 'This level has no minimap.'
	end

	local s_Job = { id = p_Args.build, player = p_Player.name, ground = {}, photos = {}, files = {}, waited = 0,
		frame = MinimapData.Frame(s_Component) }

	if p_Args.picture ~= nil then
		local s_Handle, s_Error = AuthorFiles:Store('images', p_Args.picture)

		if s_Handle == nil then
			return nil, s_Error
		end

		s_Job.picture = { name = p_Args.picture, handle = s_Handle }
		table.insert(s_Job.files, s_Handle)
	end

	self.m_Job = s_Job
	NetEvents:SendToLocal('Minimaps:Scan', p_Player, s_Job.id, s_Job.frame, s_Job.picture == nil)

	return {}
end

---{ build } of Make. Its push 'minimapMade' has isCancelled.
function Minimaps:Cancel(_, p_Args, p_Player)
	local s_Job = self:JobOf(p_Player, p_Args.build)

	-- Rime and the bundle take a few seconds, which nothing stops.
	if s_Job ~= nil and not s_Job.isBuilding then
		NetEvents:SendToLocal('Minimaps:Stop', p_Player)
		self:Finish(s_Job, nil, true)
	end

	return {}
end

---The job that a message of a client belongs to, or nil when it is an old one.
function Minimaps:JobOf(p_Player, p_Id)
	local s_Job = self.m_Job

	if s_Job == nil or s_Job.id ~= p_Id or s_Job.player ~= p_Player.name then
		return nil
	end

	s_Job.waited = 0

	return s_Job
end

local function m_Progress(p_Job, p_Done)
	GameplayCatalog:PushTo(p_Job.player, { event = 'minimapProgress', done = p_Done })
end

---@param p_Ground string the cells of the level in the form of Rime's MinimapRequest
function Minimaps:OnGround(p_Player, p_Id, p_Ground, p_Done)
	local s_Job = self:JobOf(p_Player, p_Id)

	if s_Job ~= nil then
		table.insert(s_Job.ground, p_Ground)
		m_Progress(s_Job, p_Done)
	end
end

---@param p_Photo string a PNG in base 64
function Minimaps:OnPhoto(p_Player, p_Id, p_Photo, p_Done)
	local s_Job = self:JobOf(p_Player, p_Id)

	if s_Job ~= nil then
		local s_Photo = AssetCompiler:Put(p_Photo)
		table.insert(s_Job.photos, s_Photo)
		table.insert(s_Job.files, s_Photo)
		m_Progress(s_Job, p_Done)
	end
end

function Minimaps:OnFailed(p_Player, p_Id, p_Error)
	local s_Job = self:JobOf(p_Player, p_Id)

	if s_Job ~= nil then
		self:Finish(s_Job, p_Error)
	end
end

function Minimaps:OnEngineUpdate(p_Delta)
	local s_Job = self.m_Job

	if s_Job == nil or s_Job.isBuilding then
		return
	end

	s_Job.waited = s_Job.waited + p_Delta

	if s_Job.waited > PATIENCE then
		self:Finish(s_Job, 'The game didn\'t send the pictures. Try again.')
	end
end

---The client sent everything. Rime makes the pictures and their bundle.
function Minimaps:OnScanned(p_Player, p_Id)
	local s_Job = self:JobOf(p_Player, p_Id)

	if s_Job == nil then
		return
	end

	local s_Guid = tostring(MathUtils:RandomGuid()):lower()
	local s_Name = 'minimap_' .. s_Guid:gsub('-', '')
	local s_Ground = AssetCompiler:Put(table.concat(s_Job.ground))
	table.insert(s_Job.files, s_Ground)
	s_Job.isBuilding = true

	local s_Ok, s_Error = CompilerJobs:Submit('build_object', json.encode({ name = s_Name, minimap = {
		id = s_Guid,
		name = 'minimaps/' .. s_Guid,
		size = s_Job.frame.size,
		ground = s_Ground,
		photos = s_Job.picture == nil and s_Job.photos or nil,
		picture = s_Job.picture and s_Job.picture.handle
	} }), function(p_Result)
		if self.m_Job ~= s_Job then
			return
		end

		if p_Result.status ~= 200 then
			self:Finish(s_Job, p_Result.message or 'The minimap couldn\'t be made.')
			return
		end

		local s_Report = json.decode(p_Result.report)
		s_Job.minimap = { pictures = { photo = s_Report.photo, houses = s_Report.houses, roads = s_Report.roads }, note = {
			picture = s_Job.picture and s_Job.picture.name,
			preview = AssetCompiler:Put(s_Report.preview),
			bundle = { name = s_Name, toc = p_Result.outputs.toc, sb = p_Result.outputs.sb, partition = s_Report.photo.partition:lower() }
		} }

		local s_Added, s_Refused = StagedBundles:Add(s_Name, p_Result.outputs.toc, p_Result.outputs.sb, function(p_Error)
			self:Finish(s_Job, p_Error)
		end)

		if not s_Added then
			self:Finish(s_Job, s_Refused)
		end
	end)

	if not s_Ok then
		self:Finish(s_Job, s_Error)
	end
end

function Minimaps:Finish(p_Job, p_Error, p_IsCancelled)
	if self.m_Job ~= p_Job then
		return
	end

	self.m_Job = nil

	for _, l_File in ipairs(p_Job.files) do
		AssetCompiler:Discard(l_File)
	end

	if p_Error ~= nil then
		m_Logger:Warning('No minimap: ' .. p_Error)
	elseif not p_IsCancelled then
		self.m_Made[p_Job.id] = p_Job.minimap
	end

	GameplayCatalog:PushTo(p_Job.player, { event = 'minimapMade', id = p_Job.id, error = p_Error,
		isCancelled = p_IsCancelled })
end

-- ---------------------------------------------------------------------------------------------
-- Changes

---Gives the level a minimap of Make.
---@param p_Args table { build } of Make
function Minimaps:Use(p_Op, p_Args)
	local s_Minimap = self.m_Made[p_Args.build]

	if s_Minimap == nil then
		return nil, 'This minimap isn\'t in the level any more. Make it again.'
	end

	local s_Component = MinimapData.Component()
	local s_Target = EbxEdits.Reference(s_Component)

	local s_Values = {}

	for l_Picture, l_Field in pairs(MinimapData.FIELDS) do
		local s_Reference = s_Minimap.pictures[l_Picture]
		s_Values[l_Field] = { partition = s_Reference.partition, instance = s_Reference.instance }
	end

	if s_Component.minimapData.detailTextureTint.w == 0 then
		s_Values.DetailTextureTint = PHOTO_TINT
	end

	p_Op.m_Args.kind, p_Op.m_Args.path = 'map', 'map'

	local s_Ok, s_Error = p_Op:SetAll(s_Target, s_Values, 'MinimapData.')

	if not s_Ok then
		return nil, s_Error
	end

	return p_Op:Note(s_Target, NOTE, s_Minimap.note)
end

---{ photo } from 0 to 1, or { shapes = whether the houses and roads are shown }
function Minimaps:SetLook(p_Op, p_Args)
	local s_Component = MinimapData.Component()
	local s_Target = EbxEdits.Reference(s_Component)
	p_Op.m_Args.kind, p_Op.m_Args.path = 'map', 'map'

	if p_Args.photo ~= nil then
		return p_Op:Set(s_Target, 'MinimapData.DetailTextureTint.w', p_Args.photo)
	end

	local s_Values = {}

	for l_Field, l_Default in pairs(SHAPE_STRENGTHS) do
		local s_Stock = GameplayEdits:StockValue(s_Target, 'MinimapData.' .. l_Field)
		s_Values[l_Field] = p_Args.shapes and (s_Stock > 0 and s_Stock or l_Default) or 0
	end

	return p_Op:SetAll(s_Target, s_Values, 'MinimapData.')
end

Minimaps = Minimaps()

return Minimaps
