---One weapon or vehicle of a project by itself: what Build Mod puts into its mod (Select), the installed mods of this kind,
---and the zip files of Export Copy and Import Copy (Copy).
local GameplayAsset = {}

require 'GameplayProject'

---The installed mods, by the instance of the unlock or the blueprint: { partition, instance, name, parts }. Each answers
---MapEditor:ListAssets (ProjectLevel).
GameplayAsset.installed = {}

-- The records that belong to the gameplay edits of an item.
local ITEM_RECORDS = { WeaponModelsProject, WeaponMotionsProject, OwnSoundsProject, BlueprintLayoutsProject }

Events:Subscribe('MapEditor:GameplayAsset', function(p_Asset)
	GameplayAsset.installed[p_Asset.instance] = p_Asset
end)

Events:Subscribe('Level:LoadResources', function()
	GameplayAsset.installed = {}
	Events:Dispatch('MapEditor:ListAssets')
end)

local function IsItem(p_Record)
	return p_Record.kind == 'duplicate' and (p_Record.parts ~= nil or p_Record.type == 'VehicleBlueprint')
end

---Why a save cannot be used beside the installed mods, or nil.
---@return string|nil
function GameplayAsset.Conflict(p_Save)
	for _, l_Record in ipairs(p_Save.gameplayEdits or {}) do
		if IsItem(l_Record) then
			for _, l_Mod in pairs(GameplayAsset.installed) do
				if l_Mod.instance == l_Record.instanceGuid or l_Mod.name:lower() == l_Record.name:lower() then
					return l_Record.name .. ' is also in the installed mod ' .. l_Mod.name ..
						'. Remove the mod from the editor server or remove the copy from the project.'
				end
			end
		end
	end

	return nil
end

local function AddReferences(p_Value, p_Used)
	if type(p_Value) == 'table' then
		for _, l_Value in pairs(p_Value) do
			AddReferences(l_Value, p_Used)
		end
	elseif type(p_Value) == 'string' and #p_Value == 36 then
		p_Used[p_Value:lower()] = true
	end
end

---The gameplay edits that an item needs.
---@return table|nil item, table[] records in the order of p_Records, table<string, boolean> used the guids and paths in them
local function RecordsOf(p_Records, p_Instance)
	local s_Used = { [p_Instance] = true }
	local s_Included = {}
	local s_Root = nil

	-- Changing the ammunition leaves edits in the document for projectiles it no longer uses.
	local s_CreatedBy = {}
	for _, l_Record in ipairs(p_Records) do
		for _, l_Copy in ipairs(l_Record.copies or {}) do
			s_CreatedBy[l_Copy.instance] = l_Record.instanceGuid
		end
	end

	-- A weapon can refer to an earlier copy, or to ammunition that was made after it.
	local s_Changed = true
	while s_Changed do
		s_Changed = false

		for _, l_Record in ipairs(p_Records) do
			local s_Creator = s_CreatedBy[l_Record.instanceGuid]
			local s_IsUsed = s_Used[l_Record.instanceGuid] or s_Used[l_Record.owner] or
				(not s_Creator and s_Used[l_Record.document])

			if s_IsUsed and not s_Included[l_Record] and l_Record.scope ~= 'placement' then
				s_Included[l_Record] = true
				s_Changed = true

				if s_Creator then
					s_Used[s_Creator] = true
				end

				AddReferences(l_Record.partitionGuid, s_Used)
				AddReferences(l_Record.value, s_Used)

				if l_Record.kind == 'duplicate' then
					AddReferences(l_Record.records, s_Used)
					AddReferences(l_Record.copies, s_Used)

					if l_Record.owner == nil and l_Record.name ~= nil then
						s_Used[GameplayEdits:DocumentOf(l_Record.instanceGuid).path] = true
					end

					if l_Record.instanceGuid == p_Instance and IsItem(l_Record) then
						s_Root = l_Record
					end
				end
			end
		end
	end

	local s_Records = {}
	for _, l_Record in ipairs(p_Records) do
		if s_Included[l_Record] then
			table.insert(s_Records, l_Record)
		end
	end

	return s_Root, s_Records, s_Used
end

---The part of a save that one weapon or vehicle uses.
---@return table|nil save, table|string item or error, table[]|nil loadouts the kits that have the weapon
function GameplayAsset.Select(p_Save, p_Instance)
	local s_Choices, s_Others = WeaponLoadouts:Choices(p_Save.gameplayEdits or {})
	local s_Root, s_Records, s_Used = RecordsOf(s_Others, p_Instance)
	if s_Root == nil then
		return nil, 'Choose a weapon or vehicle you made in this project.'
	end

	local s_Selection = { header = p_Save.header, data = {}, gameplayEdits = s_Records }

	local function Keep(p_Key, p_Record)
		s_Selection[p_Key] = s_Selection[p_Key] or {}
		table.insert(s_Selection[p_Key], p_Record)
	end

	for _, l_Model in ipairs(p_Save.weaponModels or {}) do
		local s_Partition = l_Model.inside and l_Model.inside.partition or l_Model.partition
		if s_Used[s_Partition:lower()] or s_Used[l_Model.id] then
			Keep('weaponModels', l_Model)
		end
	end

	for _, l_Motion in ipairs(p_Save.weaponMotions or {}) do
		if s_Used[l_Motion.id] then
			Keep('weaponMotions', l_Motion)
		end
	end

	for _, l_Recipe in ipairs(p_Save.ownSounds or {}) do
		if s_Used[l_Recipe.sound.partition:lower()] then
			Keep('ownSounds', l_Recipe)
		end
	end

	for _, l_Layout in ipairs(p_Save.blueprintLayouts or {}) do
		if s_Used[l_Layout.graph] then
			Keep('blueprintLayouts', l_Layout)
		end
	end

	for _, l_Dependency in ipairs(p_Save.dependencies or {}) do
		if s_Used[l_Dependency.id:lower()] then
			Keep('dependencies', l_Dependency)
		end
	end

	local s_Loadouts = {}
	for _, l_Choice in ipairs(s_Choices) do
		-- The weapon that it replaces can be another one of this project.
		if l_Choice.weapon and l_Choice.weapon.instance:lower() == p_Instance then
			l_Choice.replaces = nil
			table.insert(s_Loadouts, l_Choice)
		end
	end

	return s_Selection, s_Root, s_Loadouts
end

local function MissingBundle(p_Copy)
	for _, l_Bundle in ipairs(StagedBundles:InSave(p_Copy)) do
		if not AssetCompiler:HasFile(l_Bundle.toc) or not AssetCompiler:HasFile(l_Bundle.sb) then
			return 'The files of ' .. l_Bundle.label .. ' are missing. Copy them to the server and export again.'
		end
	end

	return nil
end

local function WriteCopy(p_Save, p_Instance)
	local s_Copy, s_Asset = GameplayAsset.Select(p_Save, p_Instance)
	if not s_Copy then
		return nil, s_Asset
	end

	local s_Problem = MissingBundle(s_Copy)
	if s_Problem then
		return nil, s_Problem
	end

	s_Copy.header.assetInstance = p_Instance
	local s_Text = json.encode(s_Copy)
	local s_Files = {}

	for l_Value in s_Text:gmatch('%x+') do
		if #l_Value == 32 and AssetCompiler:HasFile(l_Value) then
			s_Files[l_Value] = l_Value
		end
	end

	local s_Name = s_Asset.name:gsub('[^%w_ %-]', '_') .. '-' .. p_Instance:sub(1, 8) .. '.zip'
	if not AssetCompiler:WriteProject(s_Name, s_Text, s_Files) then
		return nil, 'Could not write ' .. s_Name .. '. Check the server log.'
	end

	return { message = 'Copy saved in Admin/Authoring/projects/' .. s_Name }
end

local function IdOf(p_Record)
	return p_Record.id or p_Record.graph or p_Record.sound.partition
end

---Puts the item of a copy into a save.
---@return table|nil result { name }, or { conflict = name } when the save has the item and p_Replace is not set
---@return string|nil error
local function MergeCopy(p_Save, p_Copy, p_Replace)
	local s_Instance = p_Copy.header.assetInstance
	local s_IsNew = {}
	local s_Name = nil
	local s_Removed = {}
	local s_Seq = 0

	for _, l_Record in ipairs(p_Copy.gameplayEdits) do
		if l_Record.kind == 'duplicate' then
			s_IsNew[l_Record.instanceGuid] = true

			if l_Record.instanceGuid == s_Instance then
				s_Name = l_Record.name
			end
		end
	end

	if s_Name == nil then
		return nil, 'The file has no weapon or vehicle.'
	end

	local s_Problem = GameplayAsset.Conflict(p_Copy)
	if s_Problem then
		return nil, s_Problem
	end

	for _, l_Record in ipairs(p_Save.gameplayEdits or {}) do
		s_Seq = math.max(s_Seq, l_Record.seq or 0)

		if l_Record.kind == 'duplicate' then
			if l_Record.instanceGuid == s_Instance then
				if not p_Replace then
					return { conflict = l_Record.name }
				end

				for _, l_Old in ipairs(GameplayAsset.Select(p_Save, s_Instance).gameplayEdits) do
					s_Removed[l_Old] = true
				end
			elseif l_Record.name and l_Record.name:lower() == s_Name:lower() then
				return nil, 'This project already has another item named ' .. s_Name .. '. Rename it before importing.'
			end
		end
	end

	local s_Edits = {}
	for _, l_Record in ipairs(p_Save.gameplayEdits or {}) do
		if not s_Removed[l_Record] then
			if l_Record.kind == 'duplicate' and s_IsNew[l_Record.instanceGuid] then
				return nil, l_Record.label .. ' is already used by this project.'
			end

			table.insert(s_Edits, l_Record)
		end
	end

	-- The edit number has meaning only within the project that made the copy.
	for _, l_Record in ipairs(p_Copy.gameplayEdits) do
		l_Record.seq = s_Seq + (l_Record.seq or 0)
		table.insert(s_Edits, l_Record)
	end

	p_Save.gameplayEdits = s_Edits

	for _, l_Records in ipairs(ITEM_RECORDS) do
		local s_List = p_Save[l_Records.EXPORT_KEY] or {}
		local s_Places = {}

		for l_Index, l_Record in ipairs(s_List) do
			s_Places[IdOf(l_Record)] = l_Index
		end

		for _, l_Record in ipairs(p_Copy[l_Records.EXPORT_KEY] or {}) do
			s_List[s_Places[IdOf(l_Record)] or #s_List + 1] = l_Record
		end

		p_Save[l_Records.EXPORT_KEY] = s_List
	end

	return { name = s_Name }
end

local function ListCopies()
	local s_Files = {}

	for _, l_File in ipairs(AssetCompiler:ListFiles('projects')) do
		if not l_File.folder and l_File.name:sub(-4) == '.zip' then
			table.insert(s_Files, l_File.name)
		end
	end

	table.sort(s_Files)

	return { files = s_Files }
end

---The dependencies of a copy that a save does not have.
local function NewDependencies(p_Save, p_Copy)
	local s_Known = {}

	for _, l_Dependency in ipairs(p_Save.dependencies or {}) do
		s_Known[l_Dependency.id] = true
	end

	local s_New = {}

	for _, l_Dependency in ipairs(p_Copy.dependencies or {}) do
		if not s_Known[l_Dependency.id] then
			table.insert(s_New, l_Dependency)
		end
	end

	return s_New
end

local function ReadCopy(p_File, p_Save, p_HeaderId, p_Replace, p_Player)
	local s_Archive = AssetCompiler:ReadProject(p_File)

	if not s_Archive then
		return nil, 'Could not open this copy. Check the zip on the server.'
	end

	-- The files have new handles on this server.
	local s_Text = s_Archive.project:gsub('%x+', s_Archive.files)
	local s_Copy, s_Error = ProjectManager:ParseJSONProject(s_Text)

	if not s_Copy or not s_Copy.header.assetInstance or not s_Copy.gameplayEdits then
		return nil, s_Error or 'Choose the zip of a weapon or a vehicle.'
	end

	local s_Problem = MissingBundle(s_Copy)

	if s_Problem then
		return nil, s_Problem
	end

	local s_Result, s_Reason = MergeCopy(p_Save, s_Copy, p_Replace)

	if not s_Result or s_Result.conflict then
		return s_Result, s_Reason
	end

	local s_Saved, s_Message = DataBaseManager:Transaction(function()
		for _, l_Records in ipairs({ GameplayProject, table.unpack(ITEM_RECORDS) }) do
			local s_Written, s_WriteError = l_Records:ImportInto(p_HeaderId, p_Save)

			if not s_Written then
				return false, s_WriteError
			end
		end

		if not DataBaseManager:SaveProjectDependencies(p_HeaderId, NewDependencies(p_Save, s_Copy)) then
			return false, 'Couldn\'t store the project dependencies'
		end

		return true
	end)

	if not s_Saved then
		return nil, s_Message
	end

	if not ProjectManager:OnRequestProjectLoad(p_Player, p_HeaderId, true) then
		return nil, 'Imported ' .. s_Result.name .. '. Open the project again to load it.'
	end

	return { message = 'Imported ' .. s_Result.name .. '. Reloading the level.' }
end

---Lists the zip files, or saves the project and exports an item from it or imports one into it.
---@param p_Args table { action = list, export or import, projectName, instance (export), file and replace (import) }
---@return table|nil result { files }, { message } or { conflict = name of the item to replace }, string|nil error
function GameplayAsset.Copy(p_Args, p_Player)
	if AssetCompiler == nil or not AssetCompiler:Start() then
		return nil, 'Rime isn\'t available on the server. Check the server log.'
	end

	if p_Args.action == 'list' then
		return ListCopies()
	end

	local s_Ok, s_Problem = ProjectManager:SaveProjectCoroutine({ projectName = p_Args.projectName })

	if not s_Ok then
		return nil, s_Problem
	end

	local s_HeaderId = ProjectManager.m_CurrentProjectHeader.id
	local s_Save = ProjectManager:ExportProject(s_HeaderId)

	if p_Args.action == 'export' then
		return WriteCopy(s_Save, p_Args.instance:lower())
	end

	return ReadCopy(p_Args.file, s_Save, s_HeaderId, p_Args.replace, p_Player)
end

return GameplayAsset
