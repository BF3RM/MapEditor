---@class EBXManager
EBXManager = class 'EBXManager'

local EbxEdits = require '__shared/EbxEdits'

local m_Logger = Logger("EBXManager", false)

function EBXManager:__init(p_Realm)
	m_Logger:Write("Initializing EBXManager: " .. tostring(p_Realm))
	self.m_Realm = p_Realm
end

function EBXManager:OnLevelDestroy()
	self.m_RuntimeGuids = {}
end

--- Was the container with this instance guid constructed at runtime by an add op?
---
--- Entities built from such a container are freed by their PARENT entity's teardown, and must not
--- be Destroy()ed or sent Disable/Stop by GameObject:Destroy (see the runtime branch there).
--- Measured 2026-12-09 on a LoadingPallet (docs/VERIFICATION.md): Destroy() of the runtime
--- entity through the engine alone is fine and the engine stops listing it; Destroy() of it AND
--- of the object's root entity, in either order, kills the dedicated server (an execute fault at
--- 0x69746E45, "Enti", or eip = 0); left alone, the root's teardown frees it and the engine's
--- live list is back to the stock count. Firing Disable/Stop at it is a separate hazard: a
--- CompareBoolEntity dies on either event even when it is a STOCK gamemode entity.
function EBXManager:IsRuntimeGuid(p_Guid)
	if p_Guid == nil or self.m_RuntimeGuids == nil then
		return false
	end

	return self.m_RuntimeGuids[tostring(p_Guid):upper()] == true
end

--- Marks a container an add record made, by instance guid (see IsRuntimeGuid).
function EBXManager:MarkRuntime(p_Guid)
	self.m_RuntimeGuids = self.m_RuntimeGuids or {}
	self.m_RuntimeGuids[tostring(p_Guid):upper()] = true
end

local m_ConnectionTypes = { EventConnection = true, PropertyConnection = true, LinkConnection = true }
-- Material parameter structs a mesh material override may add, such as a colour the material leaves at the shader's
-- default, and the health states of a static model. Like a connection, the engine builds no entity from one.
local m_ParameterTypes = { VectorShaderParameter = true, HealthStateData = true }

function EBXManager:IsAddAllowed(p_TypeName)
	return ME_CONFIG.COMPONENT_ADD_UNRESTRICTED == true or m_ConnectionTypes[p_TypeName] == true or
		m_ParameterTypes[p_TypeName] == true or (ME_CONFIG.COMPONENT_ADD_ALLOWED or {})[p_TypeName] == true
end

--- The engine registers an entity as the receiver of events and links (EntityBusPeer) and of
--- property changes (DataBus listener) only in the realms its isEventConnectionTarget /
--- isPropertyConnectionTarget name. Stock data sets them only on objects that already are a
--- target, so a new connection to any other object would never deliver. Same rule as AssetFactory.
local m_TargetFlags = {
	EventConnection = 'isEventConnectionTarget',
	LinkConnection = 'isEventConnectionTarget',
	PropertyConnection = 'isPropertyConnectionTarget'
}

local function m_IsTarget(p_Target, p_TypeName)
	local s_IsTarget = false

	pcall(function()
		s_IsTarget = not p_Target:Is('GameObjectData') or
			GameObjectData(p_Target)[m_TargetFlags[p_TypeName]] == Realm.Realm_ClientAndServer
	end)

	return s_IsTarget
end

--- Why the editor refuses an add record on a live clone, or nil: only allowed types, and a new connection's target
--- that is this placement's copy or already a target in both realms (the flag is written on the copy only, never on
--- a shared container).
function EBXManager:RefuseAdd(p_Record, p_Copies)
	local s_TypeName = p_Record.element.type

	if not self:IsAddAllowed(s_TypeName) then
		return 'refusing to add a ' .. s_TypeName .. ': not in ME_CONFIG.COMPONENT_ADD_ALLOWED (only types ' ..
			'measured to survive teardown are built at runtime)'
	end

	local s_TargetField = p_Record.element.fields.target

	if m_ConnectionTypes[s_TypeName] and s_TargetField ~= nil then
		local s_Value = s_TargetField.value or {}
		local s_Target = EbxEdits.Find(s_Value, p_Copies)
		local s_Copied = s_Target ~= nil and p_Copies ~= nil and p_Copies[tostring(s_Value.instance):upper()] == s_Target

		if s_Target == nil then
			return 'the connection target ' .. tostring(s_Value.instance) .. ' could not be resolved'
		end

		if not s_Copied and not m_IsTarget(s_Target, s_TypeName) then
			return 'the connection target is not reachable from the blueprint and is not a target in both realms'
		end
	end

	return nil
end

EBXManager = EBXManager()

return EBXManager
