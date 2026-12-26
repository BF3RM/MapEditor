-- Surfaces that one material names on its own, so that shader edits made for that material apply to it only. Each is
-- a ShaderGraph named after the surface Rime generated the material's database under. Every realm creates it with the
-- same guid, derived from the name, so that a material override can name it.
PrivateSurfaces = {}

local EbxEdits = require '__shared/EbxEdits'

local originals = {}

function PrivateSurfaces.Guid(p_Name)
	return EbxEdits.DeriveGuid('mapeditor-private-surface/' .. p_Name)
end

-- The surface a private surface was made from, or nil when p_Name names no private surface.
function PrivateSurfaces.Original(p_Name)
	return originals[p_Name]
end

-- Returns the asset of the private surface p_Name made from p_Surface, or nil and the reason. It is a copy of the
-- ShaderGraph p_Surface, renamed, in that ShaderGraph's partition: that partition is loaded wherever a material names
-- the original, on every realm and in a built level (BuildLevel makes the same copy as EbxEdits records). The copy is
-- looked up in the partition each time and never held here, so that it goes when its partition's compartment is cleared.
function PrivateSurfaces.Create(p_Name, p_Surface)
	originals[p_Name] = p_Surface

	local original = ResourceManager:SearchForDataContainer(p_Surface)
	if not original or not original:Is('ShaderGraph') then return nil, 'the surface ' .. p_Surface .. ' isn\'t loaded' end

	local copy, problem = EbxEdits.Duplicate({ guid = PrivateSurfaces.Guid(p_Name),
		target = { partition = tostring(original.partitionGuid), instance = tostring(original.instanceGuid) } })
	if not copy then return nil, problem end

	copy:MakeWritable()
	copy.name = p_Name
	return copy
end

Events:Subscribe('Level:Destroy', function()
	originals = {}
end)

return PrivateSurfaces
