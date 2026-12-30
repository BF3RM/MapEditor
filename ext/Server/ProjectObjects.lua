---@class ProjectObjects
---Objects of the game that the level does not have. Rime copies an object with all that it needs into a bundle of its own
---(build_object), and every player loads it (StagedBundles) while the level runs. A texture for the ground comes the same
---way (TerrainServer), also one that Rime makes from a picture of the author.
---
---A bundle stays until a project loads. The project keeps the bundles whose objects it places or whose texture the ground
---shows.
ProjectObjects = class 'ProjectObjects'

---@type Logger
local m_Logger = Logger("ProjectObjects", false)

local ShaderEditServer = require "ShaderEditServer"

-- Bundles from this size take long enough to reach the players that the author is told.
local LARGE_BYTES = 5 * 1024 * 1024

function ProjectObjects:__init()
	-- The objects of this level by the partition of their blueprint: { item, bundle, blueprints, partitions, waiting }. item
	-- is the catalog item, bundle the files as { name, toc, sb }, blueprints the partitions that the bundle can place,
	-- partitions those that only the bundle brought into the level. waiting lists what runs once every player has the
	-- bundle, and is nil after that.
	-- An item with a variation brings only that, for an object that the level has. Its blueprint and variation are the
	-- partitions of both, and hash is the hash of the variation. blueprints then has the _VariationKey of both.
	self.m_Objects = {}
	-- What runs once every player has registered the network ids of the objects.
	self.m_Registering = {}
	-- What authors are placing while its object still loads: { player, item, transform }. transform is what the page sent, and
	-- nil until a dragged object is dropped.
	self.m_Placing = {}
	-- Objects that Rime could not make again since the level loaded (MakeMissing).
	self.m_Unavailable = {}

	StagedBundles:AddSource(function(p_Save)
		local s_Bundles = {}

		for _, l_Record in ipairs(p_Save[ProjectObjectsRecords.EXPORT_KEY] or {}) do
			table.insert(s_Bundles, { name = l_Record.bundle.name, toc = l_Record.bundle.toc, sb = l_Record.bundle.sb,
				label = l_Record.item.name })
		end

		return s_Bundles
	end)

	NetEvents:Subscribe('ProjectObjects:Get', self, self.OnGet)
	NetEvents:Subscribe('ProjectObjects:PlaceWhenLoaded', self, self.OnPlaceWhenLoaded)
	Events:Subscribe('Player:Left', self, self.OnPlayerLeft)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

local function _Lower(p_Text)
	return tostring(p_Text):lower()
end

local function _IsLoaded(p_Id)
	return ResourceManager:FindDatabasePartition(Guid(p_Id:upper())) ~= nil
end

---The record of RegisteredCopies that gives the blueprints of an object their network ids, or nil when the level does not
---have its bundle or no blueprint in it needs one.
local function _RegistryRecord(p_Object)
	local s_Registry = StagedBundles.RegistryOf(p_Object.bundle.name)

	if s_Registry == nil or
		#s_Registry.blueprintRegistry + #s_Registry.entityRegistry + #s_Registry.referenceObjectRegistry == 0 then
		return nil
	end

	return { op = 'registry', bundle = p_Object.bundle.name }
end

-- ---------------------------------------------------------------------------------------------
-- Objects for the running level

---An author wants to see an object, or to place it. An object that needs its level's own files comes with the next load
---of the level instead (ProjectDependencies).
---@param p_Item table a catalog item
---@param p_ForPlacing boolean
function ProjectObjects:OnGet(p_Player, p_Request, p_Item, p_ForPlacing)
	local s_Name = p_Player.name

	local function s_Reply(p_Error)
		local s_Player = PlayerManager:GetPlayerByName(s_Name)

		if s_Player ~= nil then
			NetEvents:SendToLocal('ProjectObjects:Reply', s_Player, p_Request, p_Item.id, p_Error)
		end
	end

	if BuildTest:IsActive() then
		s_Reply(BuildTest.RUNNING_ERROR)
		return
	end

	if p_ForPlacing then
		self:GetForPlacing({ player = s_Name, item = p_Item }, s_Reply)
		return
	end

	self:Load(p_Player, p_Item, function(p_Error)
		if p_Error ~= nil then
			m_Logger:Warning(p_Item.name .. ': ' .. p_Error)
		end

		s_Reply(p_Error)
	end)
end

---@param p_Placing table an entry for m_Placing
---@param p_Done fun(p_Error: string|nil) runs once the object can be placed
function ProjectObjects:GetForPlacing(p_Placing, p_Done)
	local s_Item = p_Placing.item
	table.insert(self.m_Placing, p_Placing)

	local function s_Finish(p_Error)
		self:RemovePlacing(function(p_Other) return p_Other == p_Placing end)

		if p_Error ~= nil then
			m_Logger:Warning(s_Item.name .. ': ' .. p_Error)

			local s_Player = PlayerManager:GetPlayerByName(p_Placing.player)

			if s_Player ~= nil then
				ProjectDependencies:Add(s_Player, s_Item)
			end
		end

		p_Done(p_Error)
	end

	self:Load(PlayerManager:GetPlayerByName(p_Placing.player), s_Item, function(p_Error)
		if p_Error == nil then
			self:Register(_Lower(s_Item.id), s_Finish)
		else
			s_Finish(p_Error)
		end
	end)
end

function ProjectObjects:RemovePlacing(p_IsRemoved)
	for i = #self.m_Placing, 1, -1 do
		if p_IsRemoved(self.m_Placing[i]) then
			table.remove(self.m_Placing, i)
		end
	end
end

---Where the page places an object once it has loaded. The page forgets it when the scripts are reloaded.
function ProjectObjects:OnPlaceWhenLoaded(p_Player, p_Id, p_Transform)
	for _, l_Placing in ipairs(self.m_Placing) do
		if l_Placing.player == p_Player.name and l_Placing.item.id == p_Id and l_Placing.transform == nil then
			l_Placing.transform = p_Transform
			return
		end
	end
end

function ProjectObjects:OnPlayerLeft(p_Player)
	self:RemovePlacing(function(p_Placing) return p_Placing.player == p_Player.name end)
end

local function _IdOf(p_Hash)
	return (p_Hash:gsub('^(%x%x%x%x%x%x%x%x)(%x%x%x%x)(%x%x%x%x)(%x%x%x%x)(%x%x%x%x%x%x%x%x%x%x%x%x).*', '%1-%2-%3-%4-%5'))
end

-- What the names of the textures end in, by what the ground uses them for.
local PICTURE_ENDS = { Texture = '_d', Normals = '_n', Mask = '_m' }

---The item of a texture that Rime makes from a file of the author.
---@param p_File string|table a file for the ground, as AuthorFiles:Store takes it
---@param p_Use string Texture, Normals or Mask
---@return table|nil item, string|nil error
function ProjectObjects:PictureItem(p_File, p_Use)
	local s_File, s_Error = AuthorFiles:Store('ground', p_File)

	if s_File == nil then
		return nil, s_Error
	end

	local s_End = PICTURE_ENDS[p_Use]
	local s_Hash = AssetCompiler:Sha256(AssetCompiler:Read(s_File.handle) .. s_End)
	local s_Id = _IdOf(s_Hash)
	local s_Object = self.m_Objects[s_Id]

	-- The same picture again.
	if s_Object ~= nil and (s_Object.waiting ~= nil or _IsLoaded(s_Id)) then
		AssetCompiler:Discard(s_File.handle)

		return s_Object.item
	end

	-- The level loaded without the project's texture, because its files are not on this server.
	self.m_Objects[s_Id] = nil

	local s_Title = s_File.name:sub(1, -5):lower():gsub('[^%w%-]', '_')

	return { id = s_Id, name = 'pictures/' .. s_Hash:sub(1, 8) .. '/' .. s_Title .. s_End, type = 'TextureAsset',
		file = s_File.name, picture = s_File.handle, uploaded = s_File.uploaded }
end

---The item of the picture that shows a border on the minimap.
---@param p_Points table[] { x, z }
---@param p_Minimap UIMinimapData
function ProjectObjects:BorderItem(p_Points, p_Minimap)
	local s_Corners = {}

	for i, l_Point in ipairs(p_Points) do
		s_Corners[i] = { l_Point.x, l_Point.z }
	end

	local s_Border = { corners = s_Corners, center = { p_Minimap.worldCenter.x, p_Minimap.worldCenter.y }, size = p_Minimap.worldSize }
	local s_Hash = AssetCompiler:Sha256(json.encode(s_Border))

	return { id = _IdOf(s_Hash), name = 'borders/' .. s_Hash:sub(1, 8), type = 'VeniceUICombatAreaAsset', border = s_Border }
end

---Has Rime make a bundle.
---@param p_Request table the request of build_object
---@param p_Done fun(p_Error: string|nil, p_Bundle: table|nil, p_Report: table|nil) the bundle is { name, toc, sb }
local function _Build(p_Request, p_Done)
	local s_Ok, s_Error = CompilerJobs:Submit('build_object', json.encode(p_Request), function(p_Result)
		if p_Result.status ~= 200 then
			p_Done(p_Result.message or 'The object couldn\'t be read from the game.')
			return
		end

		p_Done(nil, { name = p_Request.name, toc = p_Result.outputs.toc, sb = p_Result.outputs.sb }, json.decode(p_Result.report))
	end)

	if not s_Ok then
		p_Done(s_Error)
	end
end

---Has Rime make one bundle with all that these objects need.
---@param p_Items table[] catalog items
---@param p_Done fun(p_Error: string|nil, p_Bundle: table|nil, p_Report: table|nil) the bundle is { name, toc, sb }
function ProjectObjects:Build(p_Name, p_Items, p_Done)
	local s_Objects = {}

	for _, l_Item in ipairs(p_Items) do
		table.insert(s_Objects, { blueprint = l_Item.blueprint or l_Item.id, source = l_Item.source,
			variation = l_Item.variation })
	end

	_Build({ name = p_Name, objects = s_Objects }, p_Done)
end

-- A partition with a variation, as PartitionsOf and the blueprints of an item with a variation have it.
local function _VariationKey(p_Partition, p_Variation)
	return ('%s/%d'):format(_Lower(p_Partition), p_Variation or 0)
end

---Has Rime make the bundle of one object, and puts it into the object.
---@param p_Done fun(p_Error: string|nil, p_Report: table|nil)
function ProjectObjects:BuildObject(p_Object, p_Done)
	local s_Item = p_Object.item
	-- The ground is in the level's bundle, so its textures do not go to the game mode (StagedBundles). The minimap looks for
	-- its pictures there too.
	local s_Name = ((s_Item.type == 'TextureAsset' or s_Item.border ~= nil) and 'texture_' or 'object_') .. _Lower(s_Item.id):gsub('-', '')

	local function s_Finish(p_Error, p_Bundle, p_Report)
		if p_Error ~= nil then
			p_Done(p_Error)
			return
		end

		p_Object.bundle = p_Bundle
		p_Object.blueprints = s_Item.variation and { _VariationKey(s_Item.blueprint, s_Item.hash) } or p_Report.blueprints
		p_Done(nil, p_Report)
	end

	if s_Item.picture ~= nil then
		_Build({ name = s_Name, picture = { id = s_Item.id, name = s_Item.name, file = s_Item.picture } }, s_Finish)
	elseif s_Item.border ~= nil then
		_Build({ name = s_Name, border = { id = s_Item.id, name = s_Item.name, corners = s_Item.border.corners,
			center = s_Item.border.center, size = s_Item.border.size } }, s_Finish)
	else
		self:Build(s_Name, { s_Item }, s_Finish)
	end
end

---The object with this blueprint, or another one whose bundle has this partition.
function ProjectObjects:Find(p_Id)
	if self.m_Objects[p_Id] ~= nil then
		return self.m_Objects[p_Id]
	end

	for _, l_Object in pairs(self.m_Objects) do
		for _, l_List in ipairs({ l_Object.blueprints or {}, l_Object.partitions or {} }) do
			for _, l_Partition in ipairs(l_List) do
				if _Lower(l_Partition) == p_Id then
					return l_Object
				end
			end
		end
	end

	return nil
end

---Loads the bundle of an object into the running level, on the server and on every client.
---@param p_Done fun(p_Error: string|nil) runs once every player has it
function ProjectObjects:Load(p_Player, p_Item, p_Done)
	local s_Id = _Lower(p_Item.id)
	local s_Object = self:Find(s_Id)

	if s_Object ~= nil and s_Object.waiting ~= nil then
		table.insert(s_Object.waiting, p_Done)
		return
	elseif _IsLoaded(s_Id) then
		p_Done(nil)
		return
	elseif self.m_Objects[s_Id] ~= nil then
		p_Done('The level loaded without it.')
		return
	end

	s_Object = { item = p_Item, waiting = { p_Done } }
	self.m_Objects[s_Id] = s_Object

	local function s_Finish(p_Error)
		if p_Error ~= nil then
			self.m_Objects[s_Id] = nil
		end

		self:FinishLoad(s_Object, p_Error)
	end

	local s_Name = p_Player.name

	self:BuildObject(s_Object, function(p_Error, p_Report)
		if p_Error ~= nil then
			s_Finish(p_Error)
			return
		end

		s_Object.partitions = {}

		for _, l_Partition in ipairs(p_Report.partitions) do
			if not _IsLoaded(l_Partition) then
				table.insert(s_Object.partitions, l_Partition)
			end
		end

		local s_Player = PlayerManager:GetPlayerByName(s_Name)

		if p_Report.bytes > LARGE_BYTES and s_Player ~= nil then
			NetEvents:SendToLocal('ProjectObjects:Large', s_Player, s_Id, p_Report.bytes)
		end

		local s_Bundle = s_Object.bundle
		local s_Added, s_Refused = StagedBundles:Add(s_Bundle.name, s_Bundle.toc, s_Bundle.sb, s_Finish)

		if not s_Added then
			s_Finish(s_Refused)
		end
	end)
end

function ProjectObjects:FinishLoad(p_Object, p_Error)
	local s_Waiting = p_Object.waiting
	p_Object.waiting = nil

	if p_Error == nil then
		self:ShareBundles()

		if _RegistryRecord(p_Object) == nil then
			self:Offer(p_Object)
		end
	end

	for _, l_Done in ipairs(s_Waiting) do
		l_Done(p_Error)
	end
end

---Tells every client that it can place the blueprints of an object, or that a blueprint has another variation.
function ProjectObjects:Offer(p_Object)
	NetEvents:BroadcastLocal('ProjectObjects:Offer', p_Object.item.blueprint and { p_Object.item.blueprint } or p_Object.blueprints)
end

---Gives the blueprints of a loaded object their network ids. Only an object that is placed gets them, because a
---level has ids for a limited number of objects (RegisteredCopies).
function ProjectObjects:Register(p_Id, p_Done)
	local s_Object = self:Find(p_Id)
	local s_Record = s_Object and _RegistryRecord(s_Object)

	if s_Record == nil then
		p_Done(nil)
		return
	end

	local s_Failed = RegisteredCopies:Add({ { s_Record } })[1]

	if s_Failed ~= nil then
		p_Done(s_Failed)
		return
	end

	table.insert(self.m_Registering, function()
		self:Offer(s_Object)
		p_Done(nil)
	end)
end

---If an object is still on its way to the players, or they do not have its network ids yet.
function ProjectObjects:IsGetting()
	for _, l_Object in pairs(self.m_Objects) do
		if l_Object.waiting ~= nil then
			return true
		end
	end

	return #self.m_Registering > 0 or RegisteredCopies:Refusal() ~= nil
end

function ProjectObjects:OnEngineUpdate()
	if #self.m_Registering == 0 or RegisteredCopies:Refusal() ~= nil then
		return
	end

	local s_Registering = self.m_Registering
	self.m_Registering = {}

	for _, l_Done in ipairs(s_Registering) do
		l_Done()
	end
end

---The bundles that came with the level get their network ids as one entry.
function ProjectObjects:OnLevelLoaded()
	local s_Lists = {}

	for _, l_Object in pairs(self.m_Objects) do
		local s_Record = _RegistryRecord(l_Object)

		if s_Record ~= nil then
			table.insert(s_Lists, { s_Record })
		end
	end

	if #s_Lists > 0 then
		RegisteredCopies:Add(s_Lists)
	end

	self:ShareBundles()
end

---Lets Rime read the objects of other maps that this level has.
function ProjectObjects:ShareBundles()
	local s_Names = {}

	for _, l_Object in pairs(self.m_Objects) do
		if l_Object.bundle ~= nil and l_Object.waiting == nil then
			table.insert(s_Names, l_Object.bundle.name)
		end
	end

	AssetCompiler:SetStagedBundles(s_Names)
end

function ProjectObjects:OnLevelDestroy()
	self.m_Registering = {}
	self.m_Placing = {}
	self.m_Unavailable = {}

	for l_Id, l_Object in pairs(self.m_Objects) do
		l_Object.waiting = nil

		if l_Object.bundle == nil then
			self.m_Objects[l_Id] = nil
		end
	end
end

-- ---------------------------------------------------------------------------------------------
-- The project

---The partitions of the game that placed objects use, also inside the author's own assets. Each one is there alone and with
---the variation of the object (_VariationKey).
---@return table<string, boolean>
function ProjectObjects:PartitionsOf(p_Objects)
	local s_Placed = {}

	local function Add(p_Partition, p_Variation)
		s_Placed[_Lower(p_Partition)] = true
		s_Placed[_VariationKey(p_Partition, p_Variation)] = true
	end

	for _, l_GameObject in pairs(p_Objects) do
		if l_GameObject.origin == GameObjectOriginType.Custom and not l_GameObject.isDeleted then
			Add(l_GameObject.blueprintCtrRef.partitionGuid, l_GameObject.variation)
		end
	end

	for l_Name in pairs(AssetManager:AssetsUsedBy(p_Objects)) do
		for _, l_Member in ipairs(AssetFactory:Effective(AssetFactory:GetRecipe(l_Name)) or {}) do
			if l_Member.blueprint ~= nil and l_Member.blueprint.partitionGuid ~= nil then
				Add(l_Member.blueprint.partitionGuid, l_Member.variation)
			end
		end
	end

	return s_Placed
end

local function _Record(p_Object)
	return { item = p_Object.item, bundle = p_Object.bundle, blueprints = p_Object.blueprints, partitions = p_Object.partitions }
end

---The objects that the project uses: those of the placed objects, those of which an edit names something, such as the source
---of a new vehicle or a model, and the textures of the ground.
---@param p_Placed table|nil the placed objects, by default those of the project
function ProjectObjects:ExportForProject(p_Placed)
	if next(self.m_Objects) == nil then
		return {}
	end

	local s_Placed = self:PartitionsOf(p_Placed or LeftOutObjects:WithLevel())
	local s_Edits = ProjectManager:EditsText(p_Placed)
	local s_Records = {}
	local s_Textures = ShaderEditServer:OtherTextures()

	for _, l_Object in pairs(self.m_Objects) do
		local s_IsUsed = l_Object.bundle ~= nil and s_Textures[_Lower(l_Object.item.name)]

		for _, l_Partition in ipairs(l_Object.blueprints or {}) do
			s_IsUsed = s_IsUsed or s_Placed[_Lower(l_Partition)] or s_Edits:find(_Lower(l_Partition), 1, true) ~= nil
		end

		for _, l_Partition in ipairs(l_Object.partitions or {}) do
			s_IsUsed = s_IsUsed or s_Edits:find(_Lower(l_Partition), 1, true) ~= nil
		end

		if s_IsUsed then
			table.insert(s_Records, _Record(l_Object))
		end
	end

	table.sort(s_Records, function(a, b) return a.item.id < b.item.id end)

	return s_Records
end

---Adds what authors are placing to the project that is kept over a reload of the scripts, and the objects that no part of the
---project uses yet. The level still has those, and an author can place them later.
function ProjectObjects:Keep(p_Kept)
	local s_Records = p_Kept[ProjectObjectsRecords.EXPORT_KEY]
	p_Kept.placing = {}
	p_Kept.loadingObjects = {}

	-- A Test Build and a load of a project end what authors are placing.
	if s_Records == nil then
		return
	end

	local s_IsKept = {}

	for _, l_Record in ipairs(s_Records) do
		s_IsKept[_Lower(l_Record.item.id)] = true
	end

	for l_Id, l_Object in pairs(self.m_Objects) do
		if l_Object.bundle ~= nil then
			if not s_IsKept[l_Id] then
				table.insert(s_Records, _Record(l_Object))
			end

			if l_Object.waiting ~= nil then
				table.insert(p_Kept.loadingObjects, l_Id)
			end
		end
	end

	for _, l_Placing in ipairs(self.m_Placing) do
		if l_Placing.transform ~= nil then
			table.insert(p_Kept.placing, l_Placing)
		end
	end
end

---Goes on with what Keep has kept. The client places the objects, because the page has forgotten them.
function ProjectObjects:RestoreKept(p_Kept)
	for _, l_Id in ipairs(p_Kept.loadingObjects) do
		local s_Object = self.m_Objects[l_Id]
		s_Object.waiting = {}

		StagedBundles:WhenLoaded(s_Object.bundle.name, function(p_Error)
			-- The bundle can have loaded while no scripts ran.
			InstanceParser:ReadPartitions(s_Object.partitions)
			NetEvents:BroadcastLocal('ProjectObjects:Loaded', s_Object.partitions)
			self:FinishLoad(s_Object, p_Error)
		end)
	end

	for _, l_Placing in ipairs(p_Kept.placing) do
		if PlayerManager:GetPlayerByName(l_Placing.player) ~= nil then
			self:GetForPlacing(l_Placing, function(p_Error)
				local s_Player = PlayerManager:GetPlayerByName(l_Placing.player)

				if p_Error ~= nil then
					LeftOutObjects:TellNow("'" .. l_Placing.item.name .. "' was still loading when MapEditor was reloaded, and couldn't be placed. " .. p_Error)
				elseif s_Player ~= nil then
					NetEvents:SendToLocal('ProjectObjects:Place', s_Player, l_Placing.item.id, l_Placing.transform)
				end
			end)
		end
	end
end

---The objects of a project that is about to load. Their files load with the level (StagedBundles:Restore).
function ProjectObjects:RestoreFromProject(p_Records)
	self.m_Objects = {}

	for _, l_Record in ipairs(p_Records) do
		-- A copy, because a second reload of the scripts during the load keeps the records again, which can't have waiting.
		self.m_Objects[_Lower(l_Record.item.id)] = _Record(l_Record)
	end

	return #p_Records
end

---Makes the next object of a saved project again whose files are not on this server, for example after an import, and
---then loads the project.
---@return boolean whether it began
function ProjectObjects:MakeMissing(p_Player, p_ProjectId, p_Save)
	local s_Records = p_Save[ProjectObjectsRecords.EXPORT_KEY] or {}

	for _, l_Record in ipairs(s_Records) do
		local s_HasFiles = AssetCompiler:HasFile(l_Record.bundle.toc) and AssetCompiler:HasFile(l_Record.bundle.sb)

		if not s_HasFiles and not self.m_Unavailable[l_Record.item.id] then
			-- A server command has no player.
			local s_Name = p_Player and p_Player.name

			self:BuildObject(l_Record, function(p_Error)
				if p_Error ~= nil then
					m_Logger:Error(l_Record.item.name .. ': ' .. p_Error)
					self.m_Unavailable[l_Record.item.id] = true
				else
					ProjectObjectsRecords:WriteProject(p_ProjectId, s_Records)
				end

				ProjectManager:OnRequestProjectLoad(s_Name and PlayerManager:GetPlayerByName(s_Name), p_ProjectId)
			end)

			return true
		end
	end

	return false
end

ProjectObjects = ProjectObjects()

return ProjectObjects
