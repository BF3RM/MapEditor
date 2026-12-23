---@class EditorCommon
EditorCommon = class 'EditorCommon'

local m_Logger = Logger("EditorCommon", false)

function EditorCommon:__init()
	m_Logger:Write("Initializing EditorCommon")
end

---Both realms. The content packs (ContentPacks.lua) decide what else this level loads; the project
---header is not used for that: a client has no way to receive it before its own level load.
function EditorCommon:OnLoadBundles(p_Hook, p_Bundles, p_Compartment, p_ProjectHeader)
	local s_Bundles = ContentPacks:GetBundles(p_Bundles, p_Compartment)

	if s_Bundles ~= nil then
		p_Hook:Pass(s_Bundles, p_Compartment)
	end

	return s_Bundles or p_Bundles
end

EditorCommon = EditorCommon()

return EditorCommon
