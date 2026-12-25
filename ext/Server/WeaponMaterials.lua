---@class WeaponMaterials
---The material edits of the models that Blender sent for weapons and vehicles, made in the material editor of Blender
---imports.
---
---Every version of such a model keeps its own edits: the field editor of a WeaponModels entry, the editor state of an asset
---(AuthoringProject) as JSON text. An edit builds the model again as a new version, and every weapon and vehicle with the
---edited version gets it in one step. Undo gives them the earlier version, and with it the earlier edits. The materials for
---"Every use" are the project's (AuthoringProject:Library).
WeaponMaterials = class 'WeaponMaterials'

local AuthoringProject = require 'AuthoringProject'

function WeaponMaterials:__init()
	GameplayEdits:AddOp('weaponMaterials', function(...) return self:Open(...) end, true)
	-- The edit answers before the model is built. The op that puts it into use is useWeaponModels.
	GameplayEdits:AddOp('editWeaponMaterials', function(...) return self:Edit(...) end, true)
	GameplayEdits:AddOp('useWeaponModels', function(p_Op, p_Args)
		for _, l_Item in ipairs(p_Args.models) do
			local s_Ok, s_Error = WeaponReceive:ReplaceModel(p_Op, l_Item.model, l_Item.source)

			if not s_Ok then
				return nil, s_Error
			end
		end

		return {}
	end)
	GameplayEdits:AddOp('setMaterialLibrary', function(_, p_Args)
		AuthoringProject:SetLibrary(p_Args.library)
		return {}
	end)

end

---Rime's inspect_asset of a document with its material edits.
---@param p_Request table editor, library and for an import import and previous, all JSON texts
---@param p_Done fun(p_Report: table|nil, p_Error: string|nil) the report's summary, editor, effective and materials as JSON texts
function WeaponMaterials:Inspect(p_Document, p_Request, p_Done)
	local s_Ok, s_Error = CompilerJobs:Submit('inspect_asset', AssetCompiler:JsonWith('{}', p_Request), function(p_Result)
		if p_Result.status == 200 then
			p_Done(AssetCompiler:JsonFields(p_Result.report, { 'summary', 'editor', 'effective', 'materials' }))
		else
			p_Done(nil, p_Result.message or 'Rime could not read the model.')
		end
	end, p_Document)

	if not s_Ok then
		p_Done(nil, s_Error)
	end
end

-- ---------------------------------------------------------------------------------------------
-- A model that arrives again

---Brings the edits of the present version of a model into a document that replaces it.
---@param p_Document string the document from Blender as JSON text
---@param p_Model table|nil the present version, nil when the model is new
---@param p_Done fun(p_Document: string|nil, p_Materials: table|string) the document and the materials for WeaponModels:Import,
---or nil and the error
function WeaponMaterials:Merge(p_Document, p_Model, p_Done)
	local s_Library = AuthoringProject:Library()
	local s_Editor = p_Model ~= nil and p_Model.editor or '{}'

	-- The heat of a vehicle's material stays with its slot, so it needs no merge.
	local s_HasEdits = s_Library ~= 'null' or next(json.decode(s_Editor).scopes or {}) ~= nil

	-- Without edits Rime only keeps the last image of a material that Blender could not read (blender-export.md).
	if p_Model == nil or not s_HasEdits and not p_Document:find('"textureError"', 1, true) then
		p_Done(p_Document, { editor = s_Editor, library = s_Library })
		return
	end

	local s_Previous = AssetCompiler:JsonFields(AssetCompiler:Read(p_Model.document) or '{}', { 'materials' })
	local s_Source = AssetCompiler:Put(p_Document)

	self:Inspect(s_Source, { editor = s_Editor, library = s_Library, import = 'true',
		previous = s_Previous.materials or '[]' }, function(p_Report, p_Error)
		AssetCompiler:Discard(s_Source)

		if p_Report == nil then
			p_Done(nil, p_Error)
			return
		end

		local s_HasMaterials = p_Report.materials ~= nil and p_Report.materials ~= 'null'
		p_Done(s_HasMaterials and AssetCompiler:JsonWith(p_Document, { materials = p_Report.materials }) or p_Document,
			{ editor = p_Report.editor, library = s_Library })
	end)
end

-- ---------------------------------------------------------------------------------------------
-- The material editor

---{ model = the id of a model }. The push 'weaponMaterials' brings { model, isVehicle, asset = what the material editor shows as
---JSON text } or { model, error }.
function WeaponMaterials:Open(_, p_Args, p_Player)
	local s_Model = WeaponModels:Find(p_Args.model)

	if s_Model == nil then
		return nil, 'The project does not have this model.'
	end

	local s_Library = AuthoringProject:Library()
	local s_Name = p_Player.name

	self:Inspect(s_Model.document, { editor = s_Model.editor or '{}', library = s_Library }, function(p_Report, p_Error)
		GameplayCatalog:PushTo(s_Name, { event = 'weaponMaterials', model = s_Model.id, error = p_Error,
			isVehicle = WeaponModels.IsForVehicle(s_Model),
			asset = p_Report ~= nil and AssetCompiler:JsonWith(p_Report.summary, { editor = p_Report.editor,
				effective = p_Report.effective, library = s_Library }) or nil })
	end)

	return {}
end

---Adds the models that show one of these Blender materials to p_Models.
---@param p_Keys table the keys of the Blender materials
function WeaponMaterials:AddModelsWith(p_Keys, p_Models)
	local s_IsKey, s_IsAdded = {}, {}

	for _, l_Key in ipairs(p_Keys) do
		s_IsKey[l_Key] = true
	end

	for _, l_Model in ipairs(p_Models) do
		s_IsAdded[l_Model] = true
	end

	for _, l_List in ipairs({ WeaponReceive:CurrentModels(), VehicleReceive:CurrentModels() }) do
		for _, l_Model in ipairs(l_List) do
			local s_Fields = AssetCompiler:JsonFields(AssetCompiler:Read(l_Model.document) or '{}', { 'materials' })

			for _, l_Material in ipairs(not s_IsAdded[l_Model] and AssetCompiler:JsonItems(s_Fields.materials or '[]') or {}) do
				local s_Material = AssetCompiler:JsonFields(l_Material, { 'id', 'material' })

				if s_IsKey[json.decode(s_Material.material or s_Material.id)] then
					table.insert(p_Models, l_Model)
					break
				end
			end
		end
	end
end

---Builds a model again with other material edits.
---@param p_Callback fun(p_Model: table|nil, p_Error: string|nil, p_Details: string|nil) as for WeaponModels:Import
---@param p_Materials table { editor, library }, both JSON text
---@return table|nil result, string|nil error
function WeaponMaterials:Build(p_Model, p_Callback, p_Materials)
	local s_Document = AssetCompiler:Read(p_Model.document)

	if WeaponModels.IsForVehicle(p_Model) then
		return VehicleReceive:ImportAgain(p_Model, s_Document, p_Callback, p_Materials)
	end

	return WeaponModels:Import(s_Document, p_Model.use, p_Callback, p_Materials, p_Model.source)
end

---{ weapon, or vehicle and path, model, editor (JSON text), layout = true when only nodes moved, library (JSON text) and
---shared (keys of the Blender materials it changes) when the edit is for every use }. The push 'weaponMaterialsSaved' brings
---the steps, or { error, details (Rime's error) }.
function WeaponMaterials:Edit(_, p_Args, p_Player)
	local s_Model = WeaponModels:Find(p_Args.model)

	if s_Model == nil then
		return nil, 'The project does not have this model.'
	elseif BuildTest:IsActive() then
		return nil, BuildTest.RUNNING_ERROR
	elseif p_Args.layout then
		s_Model.editor = p_Args.editor
		return {}
	end

	local s_LibraryBefore = AuthoringProject:Library()
	local s_Library = p_Args.library or s_LibraryBefore
	-- The inside view and the wreck of a vehicle show the same materials.
	local s_Sources = VehicleReceive:ModelsBeside(s_Model) or { s_Model }
	local s_OwnCount = #s_Sources

	if p_Args.library ~= nil then
		self:AddModelsWith(p_Args.shared, s_Sources)
	end

	local s_Name = p_Player.name
	local s_Built, s_Waiting, s_Failed = {}, #s_Sources, false

	local function s_Fail(p_Error, p_Details)
		for _, l_Item in ipairs(s_Built) do
			WeaponModels:Discard(l_Item.model)
		end

		if not s_Failed then
			s_Failed = true
			GameplayCatalog:PushTo(s_Name, { event = 'weaponMaterialsSaved', model = s_Model.id, error = p_Error, details = p_Details })
		end
	end

	for i, l_Source in ipairs(s_Sources) do
		local s_Editor = i <= s_OwnCount and p_Args.editor or l_Source.editor or '{}'

		local function s_Done(p_Model, p_Error, p_Details)
			if p_Model == nil then
				s_Fail(p_Error, p_Details)
				return
			elseif s_Failed then
				WeaponModels:Discard(p_Model)
				return
			end

			table.insert(s_Built, { model = p_Model, source = l_Source })
			s_Waiting = s_Waiting - 1

			if s_Waiting > 0 then
				return
			end

			local s_Player = PlayerManager:GetPlayerByName(s_Name)

			if s_Player == nil then
				return
			end

			for _, l_Item in ipairs(s_Built) do
				WeaponModels:Keep(l_Item.model)
			end

			local s_Reply, s_UseError = GameplayEdits:Request(s_Player, { op = 'useWeaponModels', models = s_Built,
				kind = p_Args.vehicle ~= nil and 'vehicle' or 'weapon',
				path = p_Args.vehicle ~= nil and p_Args.path or WeaponReceive:DocumentPath(p_Args.weapon) })

			if s_Reply == nil then
				s_Fail(s_UseError)
				return
			end

			if p_Args.library ~= nil then
				AuthoringProject:SetLibrary(s_Library)
				s_Reply.library = { before = s_LibraryBefore, after = s_Library }
			end

			BuildTest:Changed()
			GameplayEdits:PushChanges()
			s_Reply.event = 'weaponMaterialsSaved'
			s_Reply.model = s_Model.id
			GameplayCatalog:PushTo(s_Name, s_Reply)
		end

		local s_Ok, s_Error = self:Build(l_Source, s_Done, { editor = s_Editor, library = s_Library })

		if s_Ok == nil then
			s_Fail(s_Error)
			break
		end
	end

	return {}
end

WeaponMaterials = WeaponMaterials()

return WeaponMaterials
