---@class CommandActions
CommandActions = class 'CommandActions'

---@type Logger
local m_Logger = Logger("CommandActions", false)

---@param p_Realm Realm|integer
function CommandActions:__init(p_Realm)
	m_Logger:Write("Initializing CommandActions: " .. tostring(p_Realm))
	self.m_Realm = p_Realm
	self:RegisterVars()
end

function CommandActions:RegisterVars()
	m_Logger:Write("Initialized vars")

	self.SpawnGameObjectCommand = self.SpawnGameObject
	self.DeleteGameObjectCommand = self.DeleteGameObject
	self.UndoApplyBlueprintOverridesCommand = self.UndoApplyBlueprintOverrides
	self.RevertBlueprintOverridesCommand = self.RevertBlueprintOverrides
	self.UndeleteGameObjectCommand = self.UndeleteGameObject
	self.SetTransformCommand = self.SetTransform
	self.SelectGameObjectCommand = self.SelectGameObject
	self.EnableGameObjectCommand = self.EnableGameObject
	self.DisableGameObjectCommand = self.DisableGameObject
	self.SetSelectableCommand = self.SetSelectable
	self.SetVariationCommand = self.SetVariation
	self.SetObjectNameCommand = self.SetObjectName
	self.SetEBXFieldCommand = self.SetEBXField
	self.ApplyBlueprintOverridesCommand = self.ApplyBlueprintOverrides
	self.ApplyTerrainStrokeCommand = self.ApplyTerrainStroke
	self.RevertTerrainStrokeCommand = self.RevertTerrainStroke
end

function CommandActions:SpawnGameObject(p_Command, p_UpdatePass)
	if p_Command.gameObjectTransferData == nil then
		m_Logger:Error("The SpawnGameObjectCommand needs to have a valid gameObjectTransferData set.")
		return nil, CARResponseType.Failure
	end

	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return nil, CARResponseType.Queue
	end

	local s_GameObjectTransferData = p_Command.gameObjectTransferData

	-- Set parentData to root if parentData is vanilla
	local s_VanillaGameObjectGuids = GameObjectManager:GetVanillaGameObjectsGuids()

	if s_VanillaGameObjectGuids[tostring(s_GameObjectTransferData.parentData.guid)] then
		s_GameObjectTransferData.parentData = GameObjectParentData:GetRootParentData()
	end

	local s_SpawnGuid = s_GameObjectTransferData.guid:upper()

	-- Fix duplicate-on-load: when a vanilla object's variation is changed it is turned into a
	-- Custom object that REUSES the original vanilla guid (SetVariation does DeleteGameObject +
	-- InvokeBlueprintSpawn with the same guid). Live this is fine because the native vanilla was
	-- deleted first, but on level reload the native vanilla loads again and this spawn just adds
	-- the custom copy ON TOP of it, so both are visible (original at its old spot / variation,
	-- custom at the new one). Mirror the live behaviour: if a native (Vanilla/NoHavok) object
	-- with the exact same guid already exists, hide it before spawning the custom copy over it.
	-- Normal custom spawns use fresh guids, so this is a no-op for them.
	-- The same goes for a part of a placed prefab with a new variation or its own EBX edits: the prefab has
	-- just built the original part again.
	local s_ExistingObject = GameObjectManager:GetGameObject(s_SpawnGuid)

	if s_ExistingObject ~= nil and s_ExistingObject.isDeleted ~= true and
		(s_ExistingObject.origin == GameObjectOriginType.Vanilla or
			s_ExistingObject.origin == GameObjectOriginType.NoHavok or
			s_ExistingObject.origin == GameObjectOriginType.CustomChild) then
		m_Logger:Write("Removing the original before spawning modified copy over guid " .. s_SpawnGuid)
		GameObjectManager:DeleteGameObject(s_SpawnGuid)
	end

	-- A client only runs what the server accepted. A changed copy that takes the place of the level's own group
	-- does not add a second one.
	if SharedUtils:IsServerModule() and s_ExistingObject == nil then
		local s_Reason = GameObjectManager:LevelGroupReason(s_GameObjectTransferData.blueprintCtrRef.partitionGuid,
			s_GameObjectTransferData.blueprintCtrRef.instanceGuid)

		if s_Reason ~= nil then
			m_Logger:Warning(s_Reason)
			return nil, CARResponseType.Failure, s_Reason
		end
	end

	local s_SpawnResult = GameObjectManager:InvokeBlueprintSpawn(s_SpawnGuid,
		p_Command.sender,
		s_GameObjectTransferData.blueprintCtrRef.partitionGuid,
		s_GameObjectTransferData.blueprintCtrRef.instanceGuid,
		s_GameObjectTransferData.parentData,
		s_GameObjectTransferData.transform,
		s_GameObjectTransferData.variation,
		false,
		s_GameObjectTransferData.overrides,
		s_GameObjectTransferData.timeStamp,
		s_GameObjectTransferData.prefab
	)

	if s_SpawnResult == false then
		-- Send error to webui
		m_Logger:Warning("Failed to spawn blueprint " .. s_GameObjectTransferData.blueprintCtrRef.name)
		return nil, CARResponseType.Failure
	end

	local s_ResultGameObjectTransferData = {
		guid = s_GameObjectTransferData.guid,
		name = s_GameObjectTransferData.name,
	}

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.SpawnedGameObject,
		gameObjectTransferData = s_ResultGameObjectTransferData,
	}

	return s_CommandActionResult, CARResponseType.Success
end

function CommandActions:DeleteGameObject(p_Command, p_UpdatePass)
	if p_Command.gameObjectTransferData == nil then
		m_Logger:Error("The DestroyBlueprint needs to have a valid gameObjectTransferData set.")
		return nil, CARResponseType.Failure
	end

	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return nil, CARResponseType.Queue
	end

	local s_Result = GameObjectManager:DeleteGameObject(p_Command.gameObjectTransferData.guid)

	if s_Result == false then
		m_Logger:Write("Failed to destroy entity: " .. p_Command.gameObjectTransferData.guid)
		return nil, CARResponseType.Failure
	end

	local s_GameObjectTransferData = {
		guid = p_Command.gameObjectTransferData.guid,
		timeStamp = p_Command.gameObjectTransferData.timeStamp,
		isDeleted = true
	}

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.DeletedGameObject,
		gameObjectTransferData = s_GameObjectTransferData
	}

	return s_CommandActionResult, CARResponseType.Success
end

function CommandActions:UndeleteGameObject(p_Command, p_UpdatePass)
	if p_Command.gameObjectTransferData == nil then
		m_Logger:Error("The UndeleteGameObject needs to have a valid gameObjectTransferData set.")
		return
	end

	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return nil, CARResponseType.Queue
	end

	m_Logger:Write("UndeleteGameObject with guid " .. p_Command.gameObjectTransferData.guid)

	if SanitizeEnum(p_Command.gameObjectTransferData.origin) == GameObjectOriginType.Custom or
		SanitizeEnum(p_Command.gameObjectTransferData.origin) == GameObjectOriginType.CustomChild then
		return CommandActions:SpawnGameObject(p_Command, p_UpdatePass)
	end

	-- A level object that was changed before it was deleted: the change comes back too, not only the original.
	local s_Original = GameObjectManager:GetGameObject(p_Command.gameObjectTransferData.guid)

	if s_Original ~= nil and s_Original.isDeleted and
		((p_Command.gameObjectTransferData.variation or 0) ~= (s_Original.variation or 0) or
			next(p_Command.gameObjectTransferData.overrides or {}) ~= nil) then
		return CommandActions:SpawnGameObject(p_Command, p_UpdatePass)
	end

	local s_Result = GameObjectManager:UndeleteGameObject(p_Command.gameObjectTransferData.guid)

	local s_GameObjectTransferData = GameObjectManager.m_GameObjects[p_Command.gameObjectTransferData.guid]:GetGameObjectTransferData()

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.UndeletedGameObject,
		gameObjectTransferData = s_GameObjectTransferData,
	}

	if s_Result == false then
		m_Logger:Write("Failed to undelete blueprint: " .. p_Command.gameObjectTransferData.guid)
		return nil, CARResponseType.Failure
	end

	return s_CommandActionResult, CARResponseType.Success
end

function CommandActions:EnableGameObject(p_Command, p_UpdatePass)
	if p_Command.gameObjectTransferData == nil then
		m_Logger:Error("The EnableGameObject needs to have a valid gameObjectTransferData set.")
		return
	end

	local s_Result = GameObjectManager:EnableGameObject(p_Command.gameObjectTransferData.guid)

	if s_Result == false then
		m_Logger:Write("Failed to enable blueprint: " .. p_Command.gameObjectTransferData.guid)
		return nil, CARResponseType.Failure
	end

	local s_GameObjectTransferData = {
		guid = p_Command.gameObjectTransferData.guid,
		isEnabled = true
	}

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.EnabledGameObject,
		gameObjectTransferData = s_GameObjectTransferData,
	}

	return s_CommandActionResult, CARResponseType.Success
end

function CommandActions:DisableGameObject(p_Command, p_UpdatePass)
	if p_Command.gameObjectTransferData == nil then
		m_Logger:Error("The DisableGameObject needs to have a valid gameObjectTransferData set.")
		return
	end

	local s_Result = GameObjectManager:DisableGameObject(p_Command.gameObjectTransferData.guid)

	if s_Result == false then
		m_Logger:Error("Failed to disable blueprint: " .. p_Command.gameObjectTransferData.guid)
		return nil, CARResponseType.Failure
	end

	local s_GameObjectTransferData = {
		guid = p_Command.gameObjectTransferData.guid,
		isEnabled = false
	}

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.DisabledGameObject,
		gameObjectTransferData = s_GameObjectTransferData,
	}

	return s_CommandActionResult, CARResponseType.Success
end

function CommandActions:SelectGameObject(p_Command, p_UpdatePass)
	if p_Command.gameObjectTransferData == nil then
		m_Logger:Error("The SelectGameObject needs to have a valid gameObjectTransferData set.")
		return
	end

	if GameObjectManager:GetGameObject(p_Command.gameObjectTransferData.guid) == nil then
		m_Logger:Write("Failed to select that gameobject")
		return nil, CARResponseType.Failure
	end

	local s_GameObjectTransferData = {
		guid = p_Command.gameObjectTransferData.guid,
	}

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.SelectedGameObject,
		gameObjectTransferData = s_GameObjectTransferData,
	}

	return s_CommandActionResult, CARResponseType.Success
end

function CommandActions:SetTransform(p_Command, p_UpdatePass)
	if p_Command.gameObjectTransferData == nil then
		m_Logger:Error("The SetTransform needs to have a valid gameObjectTransferData set.")
		return
	end

	local s_IsEffect = GameObjectManager:IsPlacedEffect(p_Command.gameObjectTransferData.guid)

	-- Making entities is only safe in PreSim.
	if s_IsEffect and p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return nil, CARResponseType.Queue
	end

	local s_Result = GameObjectManager:SetTransform(p_Command.gameObjectTransferData.guid, p_Command.gameObjectTransferData.transform, true)

	if s_Result and s_IsEffect then
		s_Result = GameObjectManager:Respawn(p_Command.gameObjectTransferData.guid)
	end

	if s_Result == false then
		m_Logger:Write("Failed to set transform for object " .. p_Command.gameObjectTransferData.guid)
		return nil, CARResponseType.Failure
	end

	local s_GameObjectTransferData = {
		guid = p_Command.gameObjectTransferData.guid,
		transform = p_Command.gameObjectTransferData.transform,
		timeStamp = p_Command.gameObjectTransferData.timeStamp
	}

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.SetTransform,
		id = p_Command.id, -- the page only applies the answer to its last move of the object
		gameObjectTransferData = s_GameObjectTransferData
	}

	return s_CommandActionResult, CARResponseType.Success
end

-- Rename (the inspector's name field, SetObjectNameCommand). There was no handler: the server logged
-- "unknown command" and dropped the rest of the batch, so a rename never happened and never reached a save.
function CommandActions:SetSelectable(p_Command, p_UpdatePass)
	local s_Data = p_Command.gameObjectTransferData

	if s_Data == nil or type(s_Data.isSelectable) ~= "boolean" then
		m_Logger:Error("The SetSelectableCommand needs a gameObjectTransferData with isSelectable set.")
		return nil, CARResponseType.Failure
	end

	if GameObjectManager:SetSelectable(s_Data.guid, s_Data.isSelectable) == false then
		m_Logger:Write("Failed to set selectable for object " .. tostring(s_Data.guid))
		return nil, CARResponseType.Failure
	end

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.SetSelectable,
		gameObjectTransferData = { guid = s_Data.guid, isSelectable = s_Data.isSelectable }
	}

	return s_CommandActionResult, CARResponseType.Success
end

function CommandActions:SetObjectName(p_Command, p_UpdatePass)
	local s_Data = p_Command.gameObjectTransferData

	if s_Data == nil or type(s_Data.name) ~= "string" or s_Data.name == "" then
		m_Logger:Error("The SetObjectNameCommand needs a gameObjectTransferData with a non-empty name.")
		return nil, CARResponseType.Failure
	end

	if GameObjectManager:SetObjectName(s_Data.guid, s_Data.name) == false then
		m_Logger:Write("Failed to rename object " .. tostring(s_Data.guid))
		return nil, CARResponseType.Failure
	end

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.SetObjectName,
		gameObjectTransferData = { guid = s_Data.guid, name = s_Data.name }
	}

	return s_CommandActionResult, CARResponseType.Success
end

function CommandActions:SetVariation(p_Command, p_UpdatePass)
	if p_Command.gameObjectTransferData == nil then
		m_Logger:Error("The SetTransform needs to have a valid gameObjectTransferData set.")
		return
	end

	local s_Result = GameObjectManager:SetVariation(p_Command.gameObjectTransferData.guid, p_Command.gameObjectTransferData.variation)

	if s_Result == false then
		m_Logger:Error("Failed to set variation for object " .. p_Command.gameObjectTransferData.guid)
		return nil, CARResponseType.Failure
	end

	local s_GameObjectTransferData = {
		guid = p_Command.gameObjectTransferData.guid,
		variation = p_Command.gameObjectTransferData.variation
	}

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.SetVariation,
		gameObjectTransferData = s_GameObjectTransferData
	}

	return s_CommandActionResult, CARResponseType.Success
end

function CommandActions:SetEBXField(p_Command, p_UpdatePass)
	if p_Command.gameObjectTransferData == nil then
		m_Logger:Error("The SetEBXFieldCommand needs to have a valid gameObjectTransferData set.")
		return
	end

	-- Run only in PreSim, exactly like spawn/delete/undelete above.
	--
	-- Editing EBX swaps a DataContainer that LIVE entities read. That is the same class of
	-- operation as creating or destroying an entity, and those are all gated to PreSim -- but this
	-- handler never took p_UpdatePass at all, so an edit landed at whatever point in the frame the
	-- command happened to arrive, including mid-simulation while a vehicle was reading its config.
	--
	-- Measured before this: ~1 in 3 first edits killed the client or server, almost always on the
	-- FIRST swap, and neither disabling the entity first nor changing the refresh moved the rate.
	-- A frame-timing race fits that shape exactly.
	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return nil, CARResponseType.Queue
	end

	local s_Result, s_Path = nil, nil

	if p_Command.gameObjectTransferData.guid then -- Override only this instance
		local s_GameObject = GameObjectManager:GetGameObject(p_Command.gameObjectTransferData.guid)

		if not s_GameObject then
			m_Logger:Warning('Could not find GameObject: ' .. p_Command.gameObjectTransferData.guid)
			return nil, CARResponseType.Failure
		end

		s_Result, s_Path = s_GameObject:SetOverrides(p_Command.gameObjectTransferData.overrides)
	else
		--s_Result = EBXManager:SetFields(nil, p_Command.gameObjectTransferData.overrides)
	end

	if s_Result == false then
		-- tostring() every part. This branch was unreachable until SetOverrides began reporting a
		-- refused edit, and the moment it fired this line threw
		--     CommandActions.lua:321: attempt to concatenate a nil value (field 'type')
		-- because an override chain node carries `type` only when it has one -- so the handler for
		-- a failed edit became a SECOND, worse failure. An error path must never be able to throw.
		-- `overrides` is a COLLECTION of chains, so reading .type/.field off it yields "nil nil"
		-- -- which is what this printed and told nobody anything. Name the object and the leaf of
		-- each chain instead; SetOverrides has already logged the specific reason it refused.
		local s_Ovr = p_Command.gameObjectTransferData.overrides
		local s_Leaves = {}

		if type(s_Ovr) == 'table' then
			for _, l_Chain in pairs(s_Ovr) do
				local s_Node = l_Chain
				local s_Path = ''

				while type(s_Node) == 'table' and s_Node.field ~= nil do
					s_Path = s_Path .. (s_Path == '' and '' or '.') .. tostring(s_Node.field)
					s_Node = s_Node.value
				end

				if s_Path ~= '' then
					table.insert(s_Leaves, s_Path)
				end
			end
		end

		m_Logger:Error("Failed to set field on '" ..
			tostring(p_Command.gameObjectTransferData.guid) .. "': " ..
			(#s_Leaves > 0 and table.concat(s_Leaves, ', ') or '<no readable chain>') ..
			" (see the preceding line for why it was refused)")

		return nil, CARResponseType.Failure
	end

	p_Command.gameObjectTransferData.overrides.path = s_Path
	local s_GameObjectTransferData = {
		guid = p_Command.gameObjectTransferData.guid,
		overrides = p_Command.gameObjectTransferData.overrides
	}

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.SetField,
		gameObjectTransferData = s_GameObjectTransferData
	}

	return s_CommandActionResult, CARResponseType.Success
end

-- "Apply to Blueprint" (Unity Apply-to-Prefab): promote one instance's per-instance overrides
-- onto the shared base blueprint, then rebuild every instance of it so they pick up the new base
-- (siblings keep their own not-yet-applied overrides on top). See GameObjectManager for details.
function CommandActions:RevertBlueprintOverrides(p_Command, p_UpdatePass)
	if p_Command.gameObjectTransferData == nil then
		m_Logger:Error("RevertBlueprintOverridesCommand needs a valid gameObjectTransferData.")
		return nil, CARResponseType.Failure
	end

	-- Swaps DataContainers that live entities read, so PreSim, same as apply.
	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return nil, CARResponseType.Queue
	end

	local s_GameObject = GameObjectManager:GetGameObject(p_Command.gameObjectTransferData.guid)

	if s_GameObject == nil or s_GameObject.blueprintCtrRef == nil then
		m_Logger:Error("RevertBlueprintOverrides: object not found")
		return nil, CARResponseType.Failure
	end

	local s_Done, s_Total = GameObjectManager:RevertAllBlueprintOverrides(
		s_GameObject.blueprintCtrRef.instanceGuid)

	m_Logger:Warning("RevertBlueprintOverrides: restored " .. tostring(s_Done) .. " of " ..
		tostring(s_Total) .. " to vanilla")

	-- Report honestly: a partial revert is not a success, and silently showing a cleared panel
	-- while values stayed applied is the exact failure this whole layer exists to avoid.
	if s_Done < s_Total then
		return nil, CARResponseType.Failure
	end

	return nil, CARResponseType.Success
end

function CommandActions:UndoApplyBlueprintOverrides(p_Command, p_UpdatePass)
	if p_Command.gameObjectTransferData == nil then
		m_Logger:Error("UndoApplyBlueprintOverridesCommand needs a valid gameObjectTransferData.")
		return nil, CARResponseType.Failure
	end

	-- Same frame-pass gate as the apply it reverses: this swaps DataContainers that live entities
	-- read, which is only safe in PreSim.
	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return nil, CARResponseType.Queue
	end

	local s_Ok, s_Restored = GameObjectManager:UndoApplyOverridesToBlueprint(
		p_Command.gameObjectTransferData.guid)

	if not s_Ok then
		-- Report the failure rather than letting the UI show a successful undo of nothing.
		m_Logger:Error("UndoApplyBlueprintOverrides: restored nothing for " ..
			tostring(p_Command.gameObjectTransferData.guid))
		return nil, CARResponseType.Failure
	end

	m_Logger:Warning("UndoApplyBlueprintOverrides: restored " .. tostring(s_Restored) .. " path(s)")

	return nil, CARResponseType.Success
end

function CommandActions:ApplyBlueprintOverrides(p_Command, p_UpdatePass)
	if p_Command.gameObjectTransferData == nil or p_Command.gameObjectTransferData.guid == nil then
		m_Logger:Error("ApplyBlueprintOverridesCommand needs a gameObjectTransferData with a guid.")
		return nil, CARResponseType.Failure
	end

	-- Run only in PreSim, exactly like spawn/delete/undelete above.
	--
	-- Editing EBX swaps a DataContainer that LIVE entities read. That is the same class of
	-- operation as creating or destroying an entity, and those are all gated to PreSim -- but this
	-- handler never took p_UpdatePass at all, so an edit landed at whatever point in the frame the
	-- command happened to arrive, including mid-simulation while a vehicle was reading its config.
	--
	-- Measured before this: ~1 in 3 first edits killed the client or server, almost always on the
	-- FIRST swap, and neither disabling the entity first nor changing the refresh moved the rate.
	-- A frame-timing race fits that shape exactly.
	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return nil, CARResponseType.Queue
	end

	local s_Ok = GameObjectManager:ApplyOverridesToBlueprint(p_Command.gameObjectTransferData.guid)

	if not s_Ok then
		return nil, CARResponseType.Failure
	end

	-- Echo what the instance STILL carries, not an unconditional {}: an override whose write to the
	-- shared blueprint was refused is kept on the instance (so the edit is not lost), and the
	-- WebUI must keep showing it rather than drop it on the strength of this echo.
	local s_Remaining = {}
	local s_Applier = GameObjectManager:GetGameObject(p_Command.gameObjectTransferData.guid)

	if s_Applier ~= nil and s_Applier.overrides ~= nil then
		s_Remaining = s_Applier.overrides
	end

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.SetField,
		-- replaceOverrides: the WebUI REPLACES the instance's personal set with s_Remaining instead of
		-- merging it (a merge of {} changed nothing, so an Apply sent as a bare command -- another
		-- client's, the harness's -- left the moved value showing as a personal override).
		gameObjectTransferData = { guid = p_Command.gameObjectTransferData.guid, overrides = s_Remaining,
			replaceOverrides = true }
	}

	return s_CommandActionResult, CARResponseType.Success
end

-- Terrain strokes (ext/Shared/Modules/TerrainEdits.lua). The command carries the whole stroke, so
-- apply and revert are both self-contained: redo re-sends the same data, and a realm that never saw
-- a stroke can still revert it (a no-op) or apply it. Both are idempotent.
--   gameObjectTransferData = { guid = <stroke id>, terrainStroke = { op, dabs = "x,z,r,d;..." } }

local function TerrainResult(p_Command, p_Type, p_Stroke)
	return {
		sender = p_Command.sender,
		type = p_Type,
		gameObjectTransferData = { guid = p_Command.gameObjectTransferData.guid, terrainStroke = p_Stroke }
	}
end

function CommandActions:ApplyTerrainStroke(p_Command, p_UpdatePass)
	local s_Data = p_Command.gameObjectTransferData

	if s_Data == nil or s_Data.guid == nil or s_Data.terrainStroke == nil then
		m_Logger:Error("ApplyTerrainStrokeCommand needs gameObjectTransferData.guid and .terrainStroke")
		return nil, CARResponseType.Failure
	end

	-- Terrain physics is read by the simulation: change it between frames, like spawns.
	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return nil, CARResponseType.Queue
	end

	local s_Stroke = s_Data.terrainStroke
	s_Stroke.author = s_Stroke.author or p_Command.sender

	local s_Ok, s_Err, s_Why = TerrainEdits:ApplyStroke(s_Stroke, s_Data.guid)

	if not s_Ok then
		if s_Why == 'frozen' and SharedUtils:IsClientModule() then
			-- The server applied it (it only broadcasts what it applied); this game process can no longer
			-- show it. The toolbar says so (TerrainStatus); the command still counts as executed here, or
			-- the client's transaction count would drift from the server's.
			m_Logger:Warning("ApplyTerrainStroke " .. tostring(s_Data.guid) .. " not shown on this client: " .. tostring(s_Err))
			return TerrainResult(p_Command, CARType.TerrainStrokeApplied, s_Stroke), CARResponseType.Success
		end

		-- On the server a frozen terrain refuses the stroke: recording it would make the server's layer (what a
		-- late joiner gets, what is saved) disagree with the terrain its physics has.
		if s_Why == 'frozen' then
			m_Logger:Warning("ApplyTerrainStroke " .. tostring(s_Data.guid) .. " refused: " .. tostring(s_Err))
		else
			m_Logger:Error("ApplyTerrainStroke " .. tostring(s_Data.guid) .. ": " .. tostring(s_Err))
		end

		return nil, CARResponseType.Failure
	end

	return TerrainResult(p_Command, CARType.TerrainStrokeApplied, s_Stroke), CARResponseType.Success
end

function CommandActions:RevertTerrainStroke(p_Command, p_UpdatePass)
	local s_Data = p_Command.gameObjectTransferData

	if s_Data == nil or s_Data.guid == nil then
		m_Logger:Error("RevertTerrainStrokeCommand needs gameObjectTransferData.guid")
		return nil, CARResponseType.Failure
	end

	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return nil, CARResponseType.Queue
	end

	local s_Ok, s_Err, s_Why = TerrainEdits:RevertStroke(s_Data.guid)

	if not s_Ok then
		if s_Why == 'frozen' and SharedUtils:IsClientModule() then
			m_Logger:Warning("RevertTerrainStroke " .. tostring(s_Data.guid) .. " not shown on this client: " .. tostring(s_Err))
			return TerrainResult(p_Command, CARType.TerrainStrokeReverted, s_Data.terrainStroke), CARResponseType.Success
		end

		m_Logger:Warning("RevertTerrainStroke " .. tostring(s_Data.guid) .. " refused: " .. tostring(s_Err))
		return nil, CARResponseType.Failure
	end

	return TerrainResult(p_Command, CARType.TerrainStrokeReverted, s_Data.terrainStroke), CARResponseType.Success
end

if SharedUtils:IsClientModule() then
	CommandActions = CommandActions(Realm.Realm_Client)
else
	CommandActions = CommandActions(Realm.Realm_ClientAndServer)
end

return CommandActions
