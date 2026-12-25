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

local function PlaceError(p_Kind, p_Name, p_Error)
	return 'The ' .. p_Kind .. " '" .. tostring(p_Name) .. "' cannot be placed here. " .. p_Error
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
	local s_Type = s_GameObjectTransferData.blueprintCtrRef.typeName

	-- Its entities would belong to the bus of the level (EntityBus::createEntityBus), and its spawners crash the game.
	if s_Type == 'WorldPartData' or s_Type == 'SubWorldData' then
		return nil, CARResponseType.Failure, 'This is a part of a level, not an object. Place the objects in it one by one.'
	end

	local s_Asset = AssetParts:AssetOf(s_GameObjectTransferData)

	if s_Asset ~= nil and AssetFactory:GetRecipe(s_Asset) == nil then
		return nil, CARResponseType.Failure, "The prefab '" .. s_Asset .. "' was deleted."
	end

	if s_Asset ~= nil then
		local s_Blueprint, s_Error = AssetFactory:Resolve(s_GameObjectTransferData.blueprintCtrRef.instanceGuid)

		if s_Blueprint == nil then
			return nil, CARResponseType.Failure, PlaceError('prefab', s_Asset, s_Error)
		end
	end

	-- Set parentData to root if parentData is vanilla
	local s_VanillaGameObjectGuids = GameObjectManager:GetVanillaGameObjectsGuids()

	if s_VanillaGameObjectGuids[tostring(s_GameObjectTransferData.parentData.guid)] then
		s_GameObjectTransferData.parentData = GameObjectParentData:GetRootParentData()
	end

	if SharedUtils:IsServerModule() then
		AssetParts:Update(s_GameObjectTransferData)
	end

	local s_Parts = AssetParts:SpawnsOf(s_GameObjectTransferData)

	if s_Asset ~= nil and SharedUtils:IsServerModule() then
		local s_IsChange = {}

		for _, l_Part in ipairs(s_GameObjectTransferData.parts or {}) do
			s_IsChange[l_Part] = true
		end

		for _, l_Part in ipairs(s_Parts) do
			if not l_Part.isDeleted then
				local s_Blueprint, s_Error = AssetFactory:ResolveMemberBlueprint(l_Part.blueprintCtrRef, 0)

				if s_Blueprint == nil and not ServerTransactionManager.m_LoadingInProgress then
					return nil, CARResponseType.Failure, PlaceError('prefab', s_Asset, s_Error)
				elseif s_Blueprint == nil then
					-- A project that loads has the prefab with the other parts. Another game mode can have the missing part.
					local s_What = s_IsChange[l_Part] and 'A local change' or 'A part'
					ServerTransactionManager:LeaveOutOfLoad(s_What .. " of the prefab '" .. s_Asset .. "'. " .. s_Error)
				end
			end
		end
	end

	local s_IsSpawned = GameObjectManager:SpawnWithParts(p_Command.sender, s_GameObjectTransferData.guid, s_Parts,
		function()
			return GameObjectManager:SpawnInPlace(p_Command.sender, s_GameObjectTransferData)
		end)

	if not s_IsSpawned then
		-- Send error to webui
		m_Logger:Warning("Failed to spawn blueprint " .. s_GameObjectTransferData.blueprintCtrRef.name)

		local _, s_Error = AssetFactory:ResolveMemberBlueprint(s_GameObjectTransferData.blueprintCtrRef, 0)
		return nil, CARResponseType.Failure, PlaceError(s_Asset and 'prefab' or 'object', s_Asset or s_GameObjectTransferData.name,
			s_Error or 'The game could not make it.')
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

-- The capture point that spawns p_Pole (CapturePointEntityData.capturePoint): the vanilla object at the pole's position
-- whose blueprint holds such a capture point.
local function CapturePointOf(p_Pole)
	for _, l_GameObject in pairs(GameObjectManager.m_GameObjects) do
		local s_Reference = l_GameObject.blueprintCtrRef

		if l_GameObject ~= p_Pole and s_Reference ~= nil and s_Reference.instanceGuid ~= nil and
			l_GameObject.transform.trans:Distance(p_Pole.transform.trans) < 0.01 then
			local s_Blueprint = ResourceManager:SearchForInstanceByGuid(Guid(tostring(s_Reference.instanceGuid)))

			if s_Blueprint ~= nil and s_Blueprint:Is('PrefabBlueprint') then
				for _, l_Member in pairs(PrefabBlueprint(s_Blueprint).objects) do
					if l_Member ~= nil and l_Member:Is('CapturePointEntityData') then
						local s_Spawned = CapturePointEntityData(l_Member).capturePoint

						if s_Spawned ~= nil and tostring(s_Spawned.instanceGuid):upper() ==
							tostring(p_Pole.blueprintCtrRef.instanceGuid):upper() then
							return l_GameObject
						end
					end
				end
			end
		end
	end

	return nil
end

-- A vanilla object that no ReferenceObjectData places (a capture point's flagpole) has nothing a save or a build can
-- exclude, so it is not deleted: the message says where its spawner is.
local function GameLogicDeleteRefusal(p_GameObject)
	if p_GameObject.origin ~= GameObjectOriginType.Vanilla or (p_GameObject.parentData and p_GameObject.parentData.guid) or
		(p_GameObject.originalRef and p_GameObject.originalRef.instanceGuid) then
		return nil
	end

	local s_Text = "'" .. tostring(p_GameObject.name) .. "' is spawned by game logic, not placed by the level, so it cannot be deleted."
	local s_Owner = CapturePointOf(p_GameObject)

	if s_Owner == nil then
		return s_Text
	end

	local s_At = s_Owner.transform.trans

	return s_Text .. ' To remove it, clear capturePoint on the CapturePointEntityData of ' .. tostring(s_Owner.name) ..
		string.format(' at (%.1f, %.1f, %.1f) in Details.', s_At.x, s_At.y, s_At.z)
end

function CommandActions:DeleteGameObject(p_Command, p_UpdatePass)
	if p_Command.gameObjectTransferData == nil then
		m_Logger:Error("The DestroyBlueprint needs to have a valid gameObjectTransferData set.")
		return nil, CARResponseType.Failure
	end

	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return nil, CARResponseType.Queue
	end

	local s_GameObject = GameObjectManager:GetGameObject(p_Command.gameObjectTransferData.guid)
	local s_Refusal = s_GameObject and GameLogicDeleteRefusal(s_GameObject)

	if s_Refusal ~= nil then
		m_Logger:Warning(s_Refusal)
		return nil, CARResponseType.Failure, s_Refusal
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
		origin = GameObjectManager:GetGameObject(p_Command.gameObjectTransferData.guid).origin,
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
		origin = GameObjectManager:GetGameObject(p_Command.gameObjectTransferData.guid).origin,
		isEnabled = false
	}

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.DisabledGameObject,
		gameObjectTransferData = s_GameObjectTransferData,
	}

	return s_CommandActionResult, CARResponseType.Success
end

function CommandActions:SetSelectable(p_Command, p_UpdatePass)
	local s_Data = p_Command.gameObjectTransferData

	if s_Data == nil or type(s_Data.isSelectable) ~= "boolean" then
		m_Logger:Error("The SetSelectableCommand needs a gameObjectTransferData with isSelectable.")
		return nil, CARResponseType.Failure
	end

	if GameObjectManager:SetSelectable(s_Data.guid, s_Data.isSelectable) == false then
		return nil, CARResponseType.Failure
	end

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.SetSelectable,
		gameObjectTransferData = {
			guid = s_Data.guid,
			origin = GameObjectManager:GetGameObject(s_Data.guid).origin,
			isSelectable = s_Data.isSelectable
		}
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

	local s_Result = GameObjectManager:SetTransform(p_Command.gameObjectTransferData.guid, p_Command.gameObjectTransferData.transform, true)

	if s_Result == false then
		m_Logger:Write("Failed to set transform for object " .. p_Command.gameObjectTransferData.guid)
		return nil, CARResponseType.Failure
	end

	local s_GameObjectTransferData = {
		guid = p_Command.gameObjectTransferData.guid,
		origin = GameObjectManager:GetGameObject(p_Command.gameObjectTransferData.guid).origin,
		transform = p_Command.gameObjectTransferData.transform,
		timeStamp = p_Command.gameObjectTransferData.timeStamp
	}

	local s_CommandActionResult = {
		sender = p_Command.sender,
		type = CARType.SetTransform,
		gameObjectTransferData = s_GameObjectTransferData
	}

	return s_CommandActionResult, CARResponseType.Success
end

-- Rename (the inspector's name field, SetObjectNameCommand). There was no handler: the server logged
-- "unknown command" and dropped the rest of the batch, so a rename never happened and never reached a save.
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
		gameObjectTransferData = { guid = s_Data.guid, origin = GameObjectManager:GetGameObject(s_Data.guid).origin, name = s_Data.name }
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
	local s_Data = p_Command.gameObjectTransferData

	if s_Data == nil or s_Data.guid == nil then
		m_Logger:Error("The SetEBXFieldCommand needs a gameObjectTransferData with a guid.")
		return nil, CARResponseType.Failure
	end

	-- Editing EBX rebuilds entities, which is only safe in PreSim, like spawn and delete. An edit that landed
	-- mid-simulation while a vehicle read its config killed a realm in about 1 of 3 first edits.
	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return nil, CARResponseType.Queue
	end

	local s_GameObject = GameObjectManager:GetGameObject(s_Data.guid)

	if not s_GameObject or s_GameObject.isDeleted then
		m_Logger:Warning('Could not find GameObject: ' .. tostring(s_Data.guid))
		return nil, CARResponseType.Failure, 'the object no longer exists'
	end

	-- json.decode gives json.null for a JSON null: a null record drops its id, a null expect is no record.
	local s_Edits = {}

	for _, l_Edit in ipairs(s_Data.edits or {}) do
		table.insert(s_Edits, { id = l_Edit.id, record = l_Edit.record ~= json.null and l_Edit.record or nil,
			expect = l_Edit.expect ~= json.null and l_Edit.expect or nil })
	end

	local s_Ok, s_Why = s_GameObject:SetOverrides(s_Edits)

	if not s_Ok then
		m_Logger:Warning("Refused edit on '" .. tostring(s_GameObject.name) .. "': " .. tostring(s_Why))
		return nil, CARResponseType.Failure, s_Why or 'the server could not apply this edit'
	end

	return {
		sender = p_Command.sender,
		type = CARType.SetField,
		gameObjectTransferData = { guid = s_Data.guid, overrides = s_GameObject.overrides }
	}, CARResponseType.Success
end

-- Apply to Blueprint (Unity's Apply to Prefab), its undo and the revert of applied records. They change the records
-- every instance of a blueprint is built with (BlueprintRecords:SetBlueprintRecords), which rebuilds entities:
-- PreSim only.
local function BlueprintCommand(p_Command, p_UpdatePass, p_Run)
	local s_Data = p_Command.gameObjectTransferData

	if s_Data == nil or s_Data.guid == nil then
		m_Logger:Error(tostring(p_Command.type) .. " needs a gameObjectTransferData with a guid.")
		return nil, CARResponseType.Failure
	end

	if p_UpdatePass ~= UpdatePass.UpdatePass_PreSim then
		return nil, CARResponseType.Queue
	end

	local s_GameObject = GameObjectManager:GetGameObject(s_Data.guid)

	if s_GameObject == nil or s_GameObject.blueprintCtrRef == nil then
		return nil, CARResponseType.Failure, 'the object no longer exists'
	end

	-- The server sends every client the records it ends with (BlueprintRecords:PublishBlueprintOverrides and the
	-- objects' InstanceOverrides), so a client does not run the change itself.
	local s_Ok, s_Why = true, nil

	if not SharedUtils:IsClientModule() then
		s_Ok, s_Why = p_Run(s_GameObject, s_Data)
	end

	if not s_Ok then
		m_Logger:Warning(tostring(p_Command.type) .. " refused on '" .. tostring(s_GameObject.name) .. "': " .. tostring(s_Why))
		return nil, CARResponseType.Failure, s_Why
	end

	return {
		sender = p_Command.sender,
		type = CARType.SetField,
		gameObjectTransferData = { guid = s_Data.guid, overrides = s_GameObject.overrides }
	}, CARResponseType.Success
end

function CommandActions:ApplyBlueprintOverrides(p_Command, p_UpdatePass)
	return BlueprintCommand(p_Command, p_UpdatePass, function(p_GameObject)
		return BlueprintRecords:ApplyOverridesToBlueprint(p_GameObject)
	end)
end

function CommandActions:UndoApplyBlueprintOverrides(p_Command, p_UpdatePass)
	return BlueprintCommand(p_Command, p_UpdatePass, function(p_GameObject, p_Data)
		return BlueprintRecords:UndoApplyOverridesToBlueprint(p_GameObject, p_Data.overrides or {},
			p_Data.blueprintOverrides or {})
	end)
end

function CommandActions:RevertBlueprintOverrides(p_Command, p_UpdatePass)
	return BlueprintCommand(p_Command, p_UpdatePass, function(p_GameObject, p_Data)
		return BlueprintRecords:RevertBlueprintOverrides(p_GameObject, p_Data.ids)
	end)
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
