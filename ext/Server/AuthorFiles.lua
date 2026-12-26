---@class AuthorFiles
---Files that the author puts in a folder of Admin/Authoring on the server: WAV files in sounds, PNG files in images. The
---ground also takes DDS files from images.
---
---Picking one copies it into the asset compiler's store. The project keeps the handle of that copy, so it still builds
---after the author removed the file. When the file changed, the editor takes it again before the author plays, listens or
---builds (changedFiles and takeChangedFiles).
AuthorFiles = class 'AuthorFiles'

local FOLDERS = { sounds = 'sounds', images = 'images', ground = 'images' }
local EXTENSIONS = {
	sounds = { ['.wav'] = true },
	images = { ['.png'] = true },
	ground = { ['.png'] = true, ['.dds'] = true }
}

function AuthorFiles:__init()
	GameplayEdits:AddOp('authorFiles', function(_, p_Args) return self:List(p_Args.folder) end, true)
	GameplayEdits:AddOp('changedFiles', function() return self:Changed() end, true)
	GameplayEdits:AddOp('takeChangedFiles', function(...) return self:TakeChanged(...) end)
end

---@param p_Kind string sounds, images or ground
---@return table|nil result { files = names in order }, string|nil error
function AuthorFiles:List(p_Kind)
	if AssetCompiler == nil then
		return nil, 'Rime isn\'t available on the server. Check the server log.'
	end

	local s_Files = {}

	for _, l_Entry in ipairs(FOLDERS[p_Kind] and AssetCompiler:ListFiles(FOLDERS[p_Kind]) or {}) do
		if not l_Entry.folder and EXTENSIONS[p_Kind][l_Entry.name:lower():sub(-4)] then
			table.insert(s_Files, l_Entry.name)
		end
	end

	table.sort(s_Files, function(a, b) return a:lower() < b:lower() end)

	return { files = s_Files }
end

---@param p_Name string the name of a file that List gives
---@return string|nil handle of a new copy in the store, string|nil error
function AuthorFiles:Store(p_Kind, p_Name)
	local s_Files, s_Error = self:List(p_Kind)

	if s_Files == nil then
		return nil, s_Error
	end

	for _, l_Name in ipairs(s_Files.files) do
		if l_Name == p_Name then
			local s_Handle = AssetCompiler:StoreFile(FOLDERS[p_Kind] .. '/' .. p_Name)

			return s_Handle, s_Handle == nil and p_Name .. ' couldn\'t be read.' or nil
		end
	end

	return nil, tostring(p_Name) .. ' isn\'t in Admin/Authoring/' .. FOLDERS[p_Kind] .. ' any more.'
end

local function m_IsChanged(p_Folder, p_Name, p_Handle)
	local s_Content = AssetCompiler:ReadFile(p_Folder .. '/' .. p_Name)

	return s_Content ~= nil and s_Content ~= AssetCompiler:Read(p_Handle)
end

local function m_HasChangedImage(p_Change)
	local s_Image = p_Change.field == '@menu' and p_Change.value.image

	return s_Image and m_IsChanged('images', s_Image.name, s_Image.handle)
end

---What the project has an old copy of: { sounds, image, ground }. sounds has the recipe of each sound (WeaponSounds), without the
---recordings of the changed files, so that WeaponSounds:Build takes the files again. image is true for any picture of the
---menu. ground has the textures of the ground that the page changes itself, as { name, file }.
function AuthorFiles:Changed()
	local s_Sounds, s_Listed, s_Image, s_Ground = {}, {}, false, {}

	for _, l_Recipe in ipairs(WeaponSounds:Recipes(GameplayEdits.m_Changes)) do
		-- Many surfaces have one sound.
		if not s_Listed[l_Recipe.sound.partition] then
			s_Listed[l_Recipe.sound.partition] = true

			local s_Recipe = AssetFactory.DeepCopyTable(l_Recipe)
			local s_IsChanged = false
			s_Recipe.layers = WeaponSounds.WithFiles(s_Recipe.layers)

			for _, l_Layer in ipairs(s_Recipe.layers) do
				for _, l_File in ipairs(l_Layer.files or {}) do
					if m_IsChanged('sounds', l_File.name, l_File.recording) then
						l_File.recording = nil
						s_IsChanged = true
					end
				end
			end

			if s_IsChanged then
				table.insert(s_Sounds, s_Recipe)
			end
		end
	end

	for _, l_Change in pairs(GameplayEdits.m_Changes) do
		s_Image = s_Image or m_HasChangedImage(l_Change)
	end

	for _, l_Record in ipairs(ProjectObjects:ExportForProject()) do
		local s_Item = l_Record.item

		if s_Item.picture ~= nil and m_IsChanged('images', s_Item.file, s_Item.picture) then
			table.insert(s_Ground, { name = s_Item.name, file = s_Item.file })
		end
	end

	return { sounds = s_Sounds, image = s_Image or nil, ground = s_Ground }
end

---A value with other sounds.
---@param p_Recipes table<string, table> partition of the old sound -> recipe of the new one
---@return any value, boolean changed
local function m_WithSounds(p_Value, p_Recipes)
	if type(p_Value) ~= 'table' then
		return p_Value, false
	elseif p_Recipes[p_Value.partition] ~= nil then
		return p_Recipes[p_Value.partition].sound, true
	elseif p_Value.sound ~= nil and p_Recipes[p_Value.sound.partition] ~= nil then
		return p_Recipes[p_Value.sound.partition], true
	end

	local s_New, s_IsChanged = {}, false

	for l_Key, l_Value in pairs(p_Value) do
		local s_Value, s_ValueChanged = m_WithSounds(l_Value, p_Recipes)
		s_New[l_Key] = s_Value
		s_IsChanged = s_IsChanged or s_ValueChanged
	end

	return s_New, s_IsChanged
end

---{ sounds = list of { old = partition of the old sound, sound = the new one of WeaponSounds:Build } }. Every weapon and
---projectile gets the new sounds and pictures, in one undo step.
function AuthorFiles:TakeChanged(p_Op, p_Args)
	local s_Recipes, s_Images = {}, {}

	for _, l_Sound in ipairs(p_Args.sounds) do
		s_Recipes[l_Sound.old] = WeaponSounds:RecipeOf(l_Sound.sound.partition)
	end

	for _, l_Change in pairs(GameplayEdits.m_Changes) do
		if m_HasChangedImage(l_Change) then
			local s_Name = l_Change.value.image.name
			local s_Handle, s_Error = self:Store('images', s_Name)

			if s_Handle == nil then
				return nil, s_Error
			end

			s_Images[l_Change] = { name = s_Name, handle = s_Handle }
		end
	end

	local s_Ok, s_Error = p_Op:ReplaceValues(function(p_Change)
		local s_Value, s_IsChanged = m_WithSounds(p_Change.value, s_Recipes)

		if s_Images[p_Change] ~= nil then
			s_Value.image = s_Images[p_Change]
			s_IsChanged = true
		end

		return s_Value, s_IsChanged
	end)

	return s_Ok and {}, s_Error
end

AuthorFiles = AuthorFiles()

return AuthorFiles
