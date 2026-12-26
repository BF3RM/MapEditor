---@class ObjectVariations
---The variations that the level has for an object. The game cannot draw a mesh with one that is not there, so the editor makes
---such an object with another variation until an author has chosen (ext/Server/MissingVariations.lua).
---
---A variation is the hash of the name of an ObjectVariation. 0 is the default variation, and some meshes do not have it.
ObjectVariations = {}

-- The types of objects that draw a mesh.
local MESH_TYPES = {
	'StaticModelEntityData', 'BreakableModelEntityData', 'DynamicModelEntityData', 'BangerEntityData', 'DebrisClusterData',
	'MeshProxyEntityData', 'VegetationBaseEntityData', 'VehicleEntityData'
}

local MAX_DEPTH = 8

---The data of an object that draws a mesh, and its type. Nil for another object.
function ObjectVariations.MeshData(p_Object)
	for _, l_Type in ipairs(MESH_TYPES) do
		if p_Object:Is(l_Type) then
			return _G[l_Type](p_Object), l_Type
		end
	end
end

-- Adds the meshes that get the variation of the object to p_Meshes. A reference in a prefab can have its own variation.
local function _AddMeshes(p_Blueprint, p_Meshes, p_Depth)
	if p_Depth > MAX_DEPTH then
		return
	end

	if p_Blueprint:Is('ObjectBlueprint') then
		local s_Object = ObjectBlueprint(p_Blueprint).object
		local s_Data = s_Object and ObjectVariations.MeshData(s_Object)

		if s_Data and s_Data.mesh then
			p_Meshes[tostring(s_Data.mesh.instanceGuid)] = true
		end
	elseif p_Blueprint:Is('PrefabBlueprint') then
		for _, l_Object in pairs(PrefabBlueprint(p_Blueprint).objects) do
			local s_Reference = l_Object ~= nil and l_Object:Is('ReferenceObjectData') and ReferenceObjectData(l_Object)

			if s_Reference and s_Reference.blueprint and not s_Reference.objectVariation then
				_AddMeshes(s_Reference.blueprint, p_Meshes, p_Depth + 1)
			end
		end
	end
end

---@param p_Counts nil|fun(p_Database: string): boolean whether the variations of a database count. By default all of the level do.
local function _HasVariation(p_Mesh, p_Variation, p_Counts)
	local s_Databases = InstanceParser.m_LevelVariations[p_Mesh][p_Variation]

	if s_Databases == nil or p_Counts == nil then
		return s_Databases ~= nil
	end

	for l_Database, _ in pairs(s_Databases) do
		if p_Counts(l_Database) then
			return true
		end
	end

	return false
end

---The variations that all these meshes have, the default one first.
local function _VariationsOf(p_Meshes, p_Counts)
	local s_First = next(p_Meshes)
	local s_Variations = {}

	for l_Variation, _ in pairs(InstanceParser.m_LevelVariations[s_First] or {}) do
		local s_IsInAll = true

		for l_Mesh, _ in pairs(p_Meshes) do
			s_IsInAll = s_IsInAll and _HasVariation(l_Mesh, l_Variation, p_Counts)
		end

		if s_IsInAll then
			table.insert(s_Variations, l_Variation)
		end
	end

	table.sort(s_Variations)

	return s_Variations
end

---The meshes of a blueprint that get the variation of an object, by their instance guid.
---@return table<string, boolean>
function ObjectVariations.MeshesOf(p_Blueprint)
	local s_Meshes = {}
	_AddMeshes(p_Blueprint, s_Meshes, 0)

	return s_Meshes
end

---Those whose variations the level tells.
---@param p_Model string|nil the instance guid of the mesh that an object has in place of that of its blueprint
local function _KnownMeshes(p_Blueprint, p_Model)
	InstanceParser:ReadVariations()

	local s_Meshes = ObjectVariations.MeshesOf(p_Blueprint)

	if p_Model ~= nil and next(s_Meshes) ~= nil then
		s_Meshes = { [p_Model] = true }
	end

	for l_Mesh, _ in pairs(s_Meshes) do
		if InstanceParser.m_LevelVariations[l_Mesh] == nil then
			s_Meshes[l_Mesh] = nil
		end
	end

	return s_Meshes
end

local function _Shown(p_Meshes, p_Variation, p_Counts)
	for l_Mesh, _ in pairs(p_Meshes) do
		if not _HasVariation(l_Mesh, p_Variation, p_Counts) then
			return _VariationsOf(p_Meshes, p_Counts)[1] or 0, true
		end
	end

	return p_Variation, false
end

---The variations that an object of this blueprint can have, the default one first.
---@return integer[]
function ObjectVariations.Of(p_Blueprint, p_Counts, p_Model)
	return _VariationsOf(_KnownMeshes(p_Blueprint, p_Model), p_Counts)
end

---The variation to make an object with: p_Variation, or the first one that is there.
---@return integer variation 0 when the meshes have none in common
---@return boolean isMissing whether the level does not have p_Variation
function ObjectVariations.Shown(p_Blueprint, p_Variation, p_Counts, p_Model)
	return _Shown(_KnownMeshes(p_Blueprint, p_Model), p_Variation, p_Counts)
end

---The same for one mesh, or nil for an object without one.
function ObjectVariations.ShownOfMesh(p_Mesh, p_Variation)
	if p_Mesh == nil then
		return p_Variation
	end

	InstanceParser:ReadVariations()

	local s_Mesh = tostring(p_Mesh.instanceGuid)

	return InstanceParser.m_LevelVariations[s_Mesh] and _Shown({ [s_Mesh] = true }, p_Variation) or p_Variation
end

return ObjectVariations
