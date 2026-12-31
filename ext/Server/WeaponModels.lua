---@class WeaponModels
---Models for weapons and projectiles: the ones that Rime makes from a Blender document, and which model a weapon shows.
---
---Import makes a new model from an asset document (blender-export.md). The bones of a held model have the names of the
---game's weapon joints, and geometry without weights follows the weapon's root. A finished model never changes: a changed
---document makes a new model with the same key, so undo can go back to the earlier one.
---
---Its files travel in a bundle (StagedBundles). The project keeps the models that its edits use and the latest one of
---every key.
WeaponModels = class 'WeaponModels'

---@type Logger
local m_Logger = Logger("WeaponModels", false)

-- The fields of WeaponStateData that show a held model, by use.
local HELD_FIELDS = { held = 'Mesh1p', aiming = 'MeshZoom1p', otherPlayers = 'Mesh3p' }
-- What the page of a weapon calls some of them. Both models of a weapon often have one name.
local FIELD_LABELS = { Mesh1p = 'held model', Mesh3p = 'seen by others' }

local EbxEdits = require '__shared/EbxEdits'
local ModelData = require 'ModelData'

---The partition that the project's changes refer to. A vehicle refers to the blueprint of its inside view, not to the mesh.
local function m_PartitionOf(p_Model)
	return p_Model.inside ~= nil and p_Model.inside.partition:lower() or p_Model.partition
end

function WeaponModels:__init()
	-- Finished models, oldest first: { id, key, name, use ('Held', 'Projectile', 'Attachment' or 'Reticle', or as in
	-- ImportVehicle), joints (names of the weapon joints that move geometry), place (the transform of a rigid attachment on
	-- the weapon in Blender, nil for a skinned one), partition, instance, bundle, document, toc, sb, editor }. document, toc
	-- and sb are files of the AssetCompiler store. editor has the material edits the model was made with, as JSON text.
	-- source is the SHA-256 of the data from Blender, which a material edit does not change. warnings is what Rime says
	-- about the model. scope is for a reticle: { partition, instance } of the game's aiming model without its own reticle, nil when
	-- that model shows none.
	self.m_Models = {}
	-- Models in the making: { model, callback }.
	self.m_Imports = {}

	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)

	StagedBundles:AddSource(function(p_Save)
		local s_Bundles, s_Uses = {}, {}

		for _, l_Record in ipairs(p_Save.gameplayEdits or {}) do
			local s_Label = FIELD_LABELS[(l_Record.field or ''):match('%.(%w+)$')]

			if s_Label ~= nil and type(l_Record.value) == 'table' and l_Record.value.partitionGuid ~= nil then
				s_Uses[l_Record.value.partitionGuid:lower()] = ' (' .. s_Label .. ')'
			end
		end

		for _, l_Model in ipairs(p_Save.weaponModels or {}) do
			table.insert(s_Bundles, { name = l_Model.bundle, toc = l_Model.toc, sb = l_Model.sb, partition = m_PartitionOf(l_Model),
				label = 'the model ' .. l_Model.name .. (s_Uses[l_Model.partition:lower()] or '') })
		end

		return s_Bundles
	end)

	GameplayEdits:AddOp('weaponModels', function() return self:List() end, true)
	GameplayEdits:AddOp('importWeaponModel', function(_, p_Args) return self:Import(p_Args.document, p_Args.use) end)
	GameplayEdits:AddOp('setWeaponModel', function(...) return self:Set(...) end)
	GameplayEdits:AddOp('showWeaponPart', function(...) return self:SetPart(...) end)
end

-- ---------------------------------------------------------------------------------------------
-- Import

---Starts to make a model from an asset document.
---@param p_Operation string the operation of the asset compiler
---@param p_Request fun(p_Id: string): table the request for a model with this id
---@return table|nil result { id }, string|nil error
function WeaponModels:Submit(p_Operation, p_Request, p_Document, p_Use, p_Callback, p_Materials, p_Source, p_IsSeparate)
	if AssetCompiler == nil then
		return nil, 'Rime isn\'t available on the server. Check the server log.'
	end

	local s_Fields = AssetCompiler:JsonFields(p_Document, { 'id', 'name' })
	local s_Document = s_Fields ~= nil and s_Fields.id ~= nil and s_Fields.name ~= nil and AssetCompiler:Put(p_Document)

	if not s_Document then
		return nil, 'This isn\'t a model from Blender.'
	end

	local s_Name = json.decode(s_Fields.name)
	local s_Model = { id = tostring(MathUtils:RandomGuid()):lower(), key = json.decode(s_Fields.id), name = s_Name:lastSegment(),
		use = p_Use, document = s_Document, editor = p_Materials and p_Materials.editor, source = p_Source }
	local s_Request = AssetCompiler:JsonWith(json.encode(p_Request(s_Model.id)), p_Materials or {})
	local s_Import = { model = s_Model, callback = p_Callback, isSeparate = p_IsSeparate }

	local s_Submitted, s_Reason = CompilerJobs:Submit(p_Operation, s_Request, function(p_Result)
		local s_Ok, s_Error, s_Details = self:Built(s_Import, p_Result)

		if not s_Ok then
			self:Finish(s_Import, s_Error, s_Details)
		end
	end, s_Document)

	if not s_Submitted then
		return nil, s_Reason
	end

	table.insert(self.m_Imports, s_Import)

	return { id = s_Model.id }
end

---Starts to make a model for a weapon or a projectile.
---@param p_Document string the document as JSON text
---@param p_Use string 'Held', 'Projectile', 'Attachment' or 'Reticle'
---@param p_Callback nil|fun(p_Model: table|nil, p_Error: string|nil, p_Details: string|nil) called once every player can see
---the model, or with the error and Rime's error object as JSON text
---@param p_Materials table|nil the material edits of the document: { editor, library }, both JSON text
---@param p_Source string|nil the SHA-256 of the data from Blender that the document is made from
---@param p_IsSeparate boolean|nil the project gets the model only when p_Callback gives it to Keep
---@param p_Scope string|nil the partition of the game's aiming model that a reticle is for
---@return table|nil result { id }, string|nil error
function WeaponModels:Import(p_Document, p_Use, p_Callback, p_Materials, p_Source, p_IsSeparate, p_Scope)
	return self:Submit('build_weapon_model', function(p_Id)
		return ModelData.WeaponModel(p_Id, p_Use, p_Scope)
	end, p_Document, p_Use, p_Callback, p_Materials, p_Source, p_IsSeparate)
end

---Starts to make a model of a vehicle, which the project gets when p_Callback gives it to Keep.
---@param p_Use string 'Vehicle', 'Inside', 'Wreck' or 'Track 1' and so on
---@param p_Vehicle table the vehicle of the request (build_vehicle_model), without its id
---@return table|nil result { id }, string|nil error
function WeaponModels:ImportVehicle(p_Document, p_Use, p_Vehicle, p_Callback, p_Materials, p_Source)
	return self:Submit('build_vehicle_model', function(p_Id)
		p_Vehicle.id = p_Id

		return { vehicle = p_Vehicle }
	end, p_Document, p_Use, p_Callback, p_Materials, p_Source, true)
end

-- p_Values has left, up, forward and trans one after the other.
local function m_Transform(p_Values)
	local s_Transform = {}

	for i, l_Name in ipairs({ 'left', 'up', 'forward', 'trans' }) do
		s_Transform[l_Name] = { x = p_Values[i * 3 - 2], y = p_Values[i * 3 - 1], z = p_Values[i * 3] }
	end

	return s_Transform
end

---@return boolean ok, string|nil error, string|nil details
function WeaponModels:Built(p_Import, p_Result)
	local s_Model = p_Import.model
	local s_Outputs = p_Result.outputs or {}

	if p_Result.status ~= 200 or s_Outputs.toc == nil or s_Outputs.sb == nil then
		return false, p_Result.message or 'Rime couldn\'t make the model.', p_Result.error
	end

	local s_Fields = AssetCompiler:JsonFields(p_Result.report, { 'weaponModel', 'vehicleModel', 'warnings' })
	local s_IsWeapon = s_Fields.vehicleModel == nil or s_Fields.vehicleModel == 'null'
	local s_Report = json.decode(s_IsWeapon and s_Fields.weaponModel or s_Fields.vehicleModel)
	s_Model.warnings = json.decode(s_Fields.warnings)
	s_Model.partition = s_Report.mesh.partition:lower()
	s_Model.instance = s_Report.mesh.instance:lower()
	s_Model.joints = s_Report.joints
	s_Model.physics = type(s_Report.physics) == 'table' and s_Report.physics or nil
	s_Model.inside = type(s_Report.inside) == 'table' and s_Report.inside or nil
	-- Only a track has it: how many times its picture passes for each metre.
	s_Model.turns = type(s_Report.turns) == 'number' and s_Report.turns or nil
	s_Model.place = type(s_Report.place) == 'table' and m_Transform(s_Report.place) or nil

	if type(s_Report.scope) == 'table' then
		s_Model.scope = { partition = s_Report.scope.partition:lower(), instance = s_Report.scope.instance:lower() }
	end

	-- MountSuperBundle and BeginLoadData add the platform prefix.
	s_Model.bundle = s_Report.bundle:gsub('^[Ww]in32/', '')
	s_Model.toc = s_Outputs.toc
	s_Model.sb = s_Outputs.sb

	return StagedBundles:Add(s_Model.bundle, s_Model.toc, s_Model.sb, function(p_Error)
		self:Finish(p_Import, p_Error)
	end)
end

function WeaponModels:Finish(p_Import, p_Error, p_Details)
	for i, l_Import in ipairs(self.m_Imports) do
		if l_Import == p_Import then
			table.remove(self.m_Imports, i)
			break
		end
	end

	if p_Error ~= nil then
		m_Logger:Error('Could not import ' .. p_Import.model.name .. ': ' .. p_Error)
		self:Push({ id = p_Import.model.id, name = p_Import.model.name, error = p_Error })
	elseif not p_Import.isSeparate then
		self:Keep(p_Import.model)
	end

	if p_Import.callback ~= nil then
		p_Import.callback(p_Error == nil and p_Import.model or nil, p_Error, p_Details)
	end
end

---Adds a finished model to the project.
function WeaponModels:Keep(p_Model)
	if self:Find(p_Model.id) == nil then
		table.insert(self.m_Models, p_Model)
		m_Logger:Write('Imported ' .. p_Model.name .. ' (' .. p_Model.bundle .. ')')
		self:Push({ id = p_Model.id, name = p_Model.name })
	end
end

---Forgets a finished model that the project did not get. The running level keeps its bundle, as that of an earlier version.
function WeaponModels:Discard(p_Model)
	if self:Find(p_Model.id) == nil then
		self:DiscardBuild(p_Model)
	end
end

---Deletes what a build made. Another version can use the same document, so that stays until DeleteUnsavedFiles.
function WeaponModels:DiscardBuild(p_Model)
	for _, l_Name in ipairs({ 'toc', 'sb' }) do
		if p_Model[l_Name] ~= nil then
			AssetCompiler:Discard(p_Model[l_Name])
		end
	end
end

---The next level can have another project.
function WeaponModels:OnLevelDestroy()
	for _, l_Import in ipairs(self.m_Imports) do
		self:DiscardBuild(l_Import.model)
	end

	self.m_Imports = {}
end

-- ---------------------------------------------------------------------------------------------
-- Choices

---The models that the project has for weapons and the game's own held models of the loaded weapons.
function WeaponModels:List()
	local s_Models = {}

	for _, l_Model in ipairs(self.m_Models) do
		if not self.IsForVehicle(l_Model) then
			table.insert(s_Models, { id = l_Model.id, key = l_Model.key, name = l_Model.name, use = l_Model.use, joints = l_Model.joints,
				partition = l_Model.partition, instance = l_Model.instance })
		end
	end

	return { models = s_Models, game = self:GameModels() }
end

---The held models of the loaded weapons: { partition, instance, name, fields }. Only these are bound to the joints of the
---weapon skeleton. fields.Mesh3p is set on those that any weapon can show. The files of the first person models are loaded
---only with their own weapon.
function WeaponModels:GameModels()
	local s_Models = {}
	local s_ByGuid = {}

	for _, l_Target in ipairs(GameplayRecords:Unlocks()) do
		local s_Unlock = GameplayEdits:FindUnlock(l_Target)
		local s_Data = s_Unlock ~= nil and SoldierWeaponBlueprint(s_Unlock.weapon).object or nil
		local s_States = s_Data ~= nil and SoldierWeaponData(s_Data).weaponStates or {}

		for i = 1, #s_States do
			local s_Meshes = { Mesh1p = s_States[i].mesh1p, MeshZoom1p = s_States[i].meshZoom1p, Mesh3p = s_States[i].mesh3p }

			for l_Field, l_Mesh in pairs(s_Meshes) do
				local s_Instance = tostring(l_Mesh.instanceGuid):lower()

				if s_ByGuid[s_Instance] == nil and not l_Mesh.isLazyLoaded and self:Find(s_Instance) == nil then
					s_ByGuid[s_Instance] = { partition = tostring(l_Mesh.partitionGuid):lower(), instance = s_Instance, fields = {},
						name = MeshAsset(l_Mesh).name }
					table.insert(s_Models, s_ByGuid[s_Instance])
				end

				if s_ByGuid[s_Instance] ~= nil and l_Field == 'Mesh3p' then
					s_ByGuid[s_Instance].fields.Mesh3p = true
				end
			end
		end
	end

	table.sort(s_Models, function(a, b) return a.name < b.name end)

	return s_Models
end

function WeaponModels.IsForVehicle(p_Model)
	return p_Model.physics ~= nil or p_Model.inside ~= nil or p_Model.turns ~= nil
end

function WeaponModels:Find(p_Instance)
	for _, l_Model in ipairs(self.m_Models) do
		if l_Model.instance == p_Instance or l_Model.id == p_Instance then
			return l_Model
		end
	end

	return nil
end

---@param p_Result table|nil the import that ended: { id, name, error }
function WeaponModels:Push(p_Result)
	local s_List = self:List()
	s_List.event = 'weaponModels'
	s_List.finished = p_Result
	GameplayCatalog:Push(nil, s_List)
end

-- ---------------------------------------------------------------------------------------------
-- Use

---Gives a weapon a model for one or more uses, in one undo step.
---@param p_Args table weapon (its unlock), model (the id of an imported model, or { partition, instance } of a loaded
---mesh), uses (list of 'held', 'aiming', 'otherPlayers' and 'projectile'), projectile (the projectile data of the
---weapon, for the use 'projectile')
function WeaponModels:Set(p_Op, p_Args)
	local s_IsReference = type(p_Args.model) == 'table'
	local s_Model = self:Find(s_IsReference and tostring(p_Args.model.instance):lower() or p_Args.model)
	local s_Mesh = s_Model or s_IsReference and p_Args.model

	if not s_Mesh then
		return nil, 'The project doesn\'t have this model.'
	end

	local s_Refusal = s_Model ~= nil and StagedBundles:Refusal(s_Model.bundle) or nil

	if s_Refusal ~= nil then
		return nil, s_Refusal
	end

	s_Mesh = { partition = s_Mesh.partition, instance = tostring(s_Mesh.instance):lower() }

	for _, l_Use in ipairs(p_Args.uses) do
		local s_Ok, s_Error = nil, 'There is no use ' .. tostring(l_Use) .. '.'

		if l_Use == 'projectile' then
			s_Ok, s_Error = self:SetProjectile(p_Op, p_Args, s_Mesh)
		elseif HELD_FIELDS[l_Use] ~= nil then
			s_Ok, s_Error = self:SetHeld(p_Op, p_Args.weapon, l_Use, s_Mesh, s_Model)
		end

		if not s_Ok then
			return nil, s_Error
		end
	end

	return { copied = p_Op.m_Copied }
end

function WeaponModels:SetProjectile(p_Op, p_Args, p_Mesh)
	if p_Op:Type(p_Mesh) ~= 'RigidMeshAsset' then
		return nil, 'A projectile needs a model without joints.'
	end

	local s_Projectile, s_Error = p_Op:Own(p_Args.weapon, p_Args.projectile)

	if s_Projectile == nil then
		return nil, s_Error
	end

	return p_Op:Set(s_Projectile, 'Mesh', p_Mesh)
end

---The field of a weapon's SoldierWeaponData with the model of a use.
---@param p_Use string 'held', 'aiming' or 'otherPlayers'
---@param p_State integer the weapon state, zero-based
function WeaponModels.HeldField(p_Use, p_State)
	return 'WeaponStates[' .. p_State .. '].' .. HELD_FIELDS[p_Use]
end

---True for a model that the weapon has without the changes of the project.
local function m_IsOriginal(p_Data, p_Instance)
	for l_Use, _ in pairs(HELD_FIELDS) do
		local s_Mesh = GameplayEdits:StockValue(p_Data, WeaponModels.HeldField(l_Use, 0))

		if s_Mesh ~= nil and tostring(s_Mesh.instance):lower() == p_Instance then
			return true
		end
	end

	return false
end

function WeaponModels:SetHeld(p_Op, p_Weapon, p_Use, p_Mesh, p_Model)
	if p_Model ~= nil and p_Model.use ~= 'Held' then
		return nil, 'This model can\'t be held by a soldier.'
	end

	local s_Data, s_Error = GameplayEdits:WeaponData(p_Weapon)
	local s_IsOriginal = s_Data ~= nil and p_Model == nil and m_IsOriginal(s_Data, p_Mesh.instance)

	if s_Data ~= nil and p_Model == nil and not s_IsOriginal then
		local s_Model = self:GameModel(p_Mesh.instance)

		if s_Model == nil then
			return nil, 'This model can\'t be held by a soldier.'
		elseif not s_Model.fields.Mesh3p then
			return nil, 'This model only works on its own weapon. Make a new weapon from that one to use it.'
		end
	end

	if p_Use == 'held' then
		local s_Ok, s_AttachmentError = WeaponAttachments:ModelChanges(p_Op, p_Weapon, p_Mesh.instance)

		if s_Ok == nil then
			return nil, s_AttachmentError
		end
	end

	if s_Data ~= nil then
		s_Data, s_Error = p_Op:Own(p_Weapon, s_Data)
	end

	if s_Data == nil then
		return nil, s_Error
	end

	if p_Use == 'held' then
		local s_Ok, s_PartError = self:PartsForModel(p_Op, p_Weapon, s_Data, p_Mesh.instance, s_IsOriginal)

		if s_Ok == nil then
			return nil, s_PartError
		end
	end

	for i = 0, #p_Op:Get(s_Data, 'WeaponStates') - 1 do
		local s_Change, s_SetError = p_Op:Set(s_Data, WeaponModels.HeldField(p_Use, i), p_Mesh)

		if s_Change == nil then
			return nil, s_SetError
		end
	end

	return true
end

---The parts that a weapon shows besides its model, with any attachments, such as a rail: the objects of its sockets
---without an unlock. The note '@parts' has them too, so that hidden ones can come back.
---@return table[] parts { socket, object, shown, places }. places has by held model whether the part shows, for the models
---the weapon does not have now. A held model's key is the guid of its first person mesh.
function WeaponModels:Parts(p_Op, p_Weapon, p_Data)
	local s_Parts = p_Op:Get(p_Weapon, '@parts') or {}
	local s_ByObject = {}

	for _, l_Part in ipairs(s_Parts) do
		l_Part.shown = false
		s_ByObject[l_Part.object.instance] = l_Part
	end

	for _, l_Socket in ipairs(p_Op:Get(p_Data, 'Sockets') or {}) do
		local s_Unlock = p_Op:Get(l_Socket, 'UnlockAsset')
		local s_IsAlways = s_Unlock == nil or EbxEdits.IsNullReference(s_Unlock)

		for _, l_Object in ipairs(s_IsAlways and p_Op:Get(l_Socket, 'AvailableObjects') or {}) do
			local s_Part = s_ByObject[l_Object.instance]

			if s_Part == nil then
				s_Part = { object = l_Object, places = {} }
				table.insert(s_Parts, s_Part)
			end

			s_Part.socket = l_Socket
			s_Part.shown = true
		end
	end

	return s_Parts
end

---@return boolean|nil ok, string|nil error
local function m_ShowPart(p_Op, p_Weapon, p_Part, p_Shown)
	if p_Part.shown == p_Shown then
		return true
	end

	local s_Socket, s_Error = p_Op:Own(p_Weapon, p_Part.socket)
	local s_Change = nil

	if s_Socket ~= nil and p_Shown then
		s_Change, s_Error = p_Op:Insert(s_Socket, 'AvailableObjects', p_Part.object)
	elseif s_Socket ~= nil then
		s_Change, s_Error = p_Op:Remove(s_Socket, 'AvailableObjects', p_Op:Find(s_Socket, 'AvailableObjects', p_Part.object))
	end

	if s_Change == nil then
		return nil, s_Error
	end

	p_Part.socket, p_Part.shown = s_Socket, p_Shown

	return true
end

---Call it before the held model changes. The parts belong to the weapon's own model, so another model starts without them.
---@return boolean|nil ok, string|nil error
function WeaponModels:PartsForModel(p_Op, p_Weapon, p_Data, p_Model, p_IsOriginal)
	local s_Old = tostring(p_Op:Get(p_Data, 'WeaponStates[0].Mesh1p').instance):lower()
	local s_Parts = self:Parts(p_Op, p_Weapon, p_Data)

	if s_Old == p_Model or #s_Parts == 0 then
		return true
	end

	for _, l_Part in ipairs(s_Parts) do
		local s_Shown = l_Part.places[p_Model]
		l_Part.places[s_Old] = l_Part.shown
		l_Part.places[p_Model] = nil

		if s_Shown == nil then
			s_Shown = p_IsOriginal
		end

		local s_Ok, s_Error = m_ShowPart(p_Op, p_Weapon, l_Part, s_Shown)

		if s_Ok == nil then
			return nil, s_Error
		end
	end

	return p_Op:Note(p_Weapon, 'parts', s_Parts)
end

---Shows or hides one part of the game's model.
---@param p_Args table weapon (its unlock), object (the part's socket object), shown
function WeaponModels:SetPart(p_Op, p_Args)
	local s_Data, s_Error = GameplayEdits:WeaponData(p_Args.weapon)

	if s_Data == nil then
		return nil, s_Error
	end

	local s_Parts = self:Parts(p_Op, p_Args.weapon, s_Data)

	for _, l_Part in ipairs(s_Parts) do
		if l_Part.object.instance == tostring(p_Args.object.instance):lower() then
			local s_Ok = nil
			s_Ok, s_Error = m_ShowPart(p_Op, p_Args.weapon, l_Part, p_Args.shown)

			if s_Ok ~= nil then
				s_Ok, s_Error = p_Op:Note(p_Args.weapon, 'parts', s_Parts)
			end

			return s_Ok and { copied = p_Op.m_Copied }, s_Error
		end
	end

	return nil, 'This weapon doesn\'t have that part.'
end

function WeaponModels:GameModel(p_Instance)
	for _, l_Model in ipairs(self:GameModels()) do
		if l_Model.instance == p_Instance then
			return l_Model
		end
	end

	return nil
end

-- ---------------------------------------------------------------------------------------------
-- Project

function WeaponModels:ExportForProject()
	if #self.m_Models == 0 then
		return {}
	end

	local s_Edits = ProjectManager:EditsText()
	local s_Latest = {}
	local s_Records = {}

	for _, l_Model in ipairs(self.m_Models) do
		s_Latest[l_Model.key] = l_Model
	end

	for _, l_Model in ipairs(self.m_Models) do
		if s_Latest[l_Model.key] == l_Model or s_Edits:find(m_PartitionOf(l_Model), 1, true) then
			table.insert(s_Records, l_Model)
		end
	end

	return s_Records
end

---The files of these models came with the level (StagedBundles:Restore).
function WeaponModels:RestoreFromProject(p_Records)
	self.m_Models = p_Records
	self:Push()

	return #p_Records
end

WeaponModels = WeaponModels()

return WeaponModels
