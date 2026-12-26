---@class BlueprintRecords
---The shared records of each blueprint (Apply to Blueprint). Every instance of the blueprint is built with them under
---its own records.
BlueprintRecords = class 'BlueprintRecords'

local EbxEdits = require '__shared/EbxEdits'

---@type Logger
local m_Logger = Logger("BlueprintRecords", false)

function BlueprintRecords:__init()
	self:ResetVars()

	if SharedUtils:IsClientModule() then
		NetEvents:Subscribe('MapEditor:BlueprintOverrides', self, self.OnBlueprintOverrides)
		NetEvents:Subscribe('MapEditor:InstanceOverrides', self, self.OnInstanceOverrides)
	end

	Events:Subscribe('Level:Destroy', self, self.ResetVars)
end

function BlueprintRecords:ResetVars()
	-- By blueprint guid in upper case: id -> record.
	self.m_BlueprintOverrides = {}
	-- Server: the records of the loaded project whose blueprint the level does not have. The project keeps them.
	self.m_Kept = {}
end

---Send a blueprint's applied-override set to every client so their inspectors can show it.
function BlueprintRecords:PublishBlueprintOverrides(p_BlueprintGuid)
	local s_BpGuid = tostring(p_BlueprintGuid):upper()

	NetEvents:Broadcast('MapEditor:BlueprintOverrides', json.encode({
		guid = s_BpGuid,
		overrides = self.m_BlueprintOverrides[s_BpGuid] or {},
	}))
end

---Client: the server's shared records of a blueprint. The client writes what differs from its own (a client that joined
---later never ran the Apply), and the WebUI shows them on every instance of the blueprint.
function BlueprintRecords:OnBlueprintOverrides(p_Payload)
	-- The blueprints of the level that this client leaves go away. The records come again with ClientReady.
	if not ClientTransactionManager.m_IsPlayerReady then
		return
	end

	local s_Ok, s_Data = pcall(function() return json.decode(p_Payload) end)

	if not s_Ok or type(s_Data) ~= 'table' or s_Data.guid == nil then
		return
	end

	local s_Failed, s_Rebuild = self:SetBlueprintRecords(s_Data.guid, s_Data.overrides or {})

	if s_Rebuild then
		self:RebuildInstancesOf(s_Data.guid)
	end

	for l_Id, l_Why in pairs(s_Failed) do
		m_Logger:Error('Could not apply the shared record ' .. tostring(l_Id) .. ': ' .. tostring(l_Why))
	end

	if WebUpdater ~= nil then
		WebUpdater:AddUpdate('SetBlueprintOverrides', {
			guid = tostring(s_Data.guid),
			overrides = s_Data.overrides or {},
		})
	end
end

---Client: the server's word on what an instance carries of its own after an Apply. Adopted on this
---realm's GameObject and pushed to the WebUI, which replaces the instance's own records with it.
function BlueprintRecords:OnInstanceOverrides(p_Payload)
	local s_Ok, s_Data = pcall(function() return json.decode(p_Payload) end)

	if not s_Ok or type(s_Data) ~= 'table' or s_Data.guid == nil then
		return
	end

	local s_GameObject = GameObjectManager:GetGameObject(s_Data.guid)

	if s_GameObject ~= nil then
		s_GameObject.overrides = GameObject.CanonicalOverrides(s_Data.overrides)
	end

	if ClientTransactionManager ~= nil then
		ClientTransactionManager:AddResponse({ {
			type = CARType.SetField,
			gameObjectTransferData = { guid = tostring(s_Data.guid), overrides = s_Data.overrides or {} },
		} })
	end
end

---The shared records of a blueprint (Apply to Blueprint), id -> record.
function BlueprintRecords:GetBlueprintOverrides(p_BlueprintGuid)
	return self.m_BlueprintOverrides[tostring(p_BlueprintGuid):upper()] or {}
end

---The add and remove records among a blueprint's shared records, id -> record. They are never written to the stock
---containers (in place breaks spawns, and replacing the blueprint's root object kills the client), so every instance's
---clone gets them under the object's own records (GameObject:SetOverrides).
function BlueprintRecords:GetBlueprintLayerOps(p_BlueprintGuid)
	local s_Out = {}

	for l_Id, l_Record in pairs(self:GetBlueprintOverrides(p_BlueprintGuid)) do
		if l_Record.op ~= 'set' then
			s_Out[l_Id] = l_Record
		end
	end

	return s_Out
end

function BlueprintRecords:BlueprintHasLayer(p_BlueprintGuid)
	return next(self:GetBlueprintLayerOps(p_BlueprintGuid)) ~= nil
end

-- Writes p_Value at p_Path of the blueprint by replacing the container that holds it (EbxEdits.Replace): entities
-- built from the stock container keep working and new spawns read the value.
local function m_WriteByReplacement(p_Blueprint, p_Path, p_Value)
	if p_Value == nil then
		return false, 'no original value is recorded'
	end

	local s_Needed = EbxEdits.FindInGameMode(p_Value)

	-- Only a copy of the blueprint can join the game mode (EbxEdits.JoinGameMode).
	if s_Needed ~= nil and s_Needed.partition.compartment > p_Blueprint.partition.compartment then
		return false, 'the value comes from another map or from the game mode, so only single objects can have it'
	end

	local s_Target, s_Why = EbxEdits.Resolve(p_Blueprint, p_Path)

	if s_Target == nil then
		return false, s_Why
	end

	local s_Copy, s_ReplaceWhy = EbxEdits.Replace(s_Target.owner, function(p_Copy)
		return EbxEdits.Write(p_Copy, { op = 'set', path = s_Target.tail, value = p_Value })
	end)

	return s_Copy ~= nil, s_ReplaceWhy
end

---Why a vehicle cannot have p_New in place of p_Current as its shared records, or nil.
local function m_VehicleProblem(p_Blueprint, p_Current, p_New)
	local s_Records = GameObject.RecordsWithLayer(p_New, {})

	-- The blueprint still has the values of the dropped ones.
	for l_Id, l_Record in pairs(p_Current) do
		if p_New[l_Id] == nil and l_Record.op == 'set' then
			table.insert(s_Records, { op = 'set', path = l_Record.path, value = l_Record.stock })
		end
	end

	return VehicleNeeds:ProblemWith(p_Blueprint, s_Records)
end

---Makes the shared records of a blueprint exactly p_Records. A changed set record is written onto the blueprint by
---replacement, and a dropped one writes its stock value back. Add and remove records only change what the instances'
---clones get, and for a networked blueprint what a build has, because the running level has no clones of one.
---@return table failed id -> why (those records keep their old state), boolean rebuild (instances must be rebuilt)
function BlueprintRecords:SetBlueprintRecords(p_BlueprintGuid, p_Records)
	local s_BpGuid = tostring(p_BlueprintGuid):upper()
	local s_Current = self.m_BlueprintOverrides[s_BpGuid] or {}
	local s_Blueprint = ResourceManager:SearchForInstanceByGuid(Guid(s_BpGuid))
	local s_Failed = {}

	if s_Blueprint == nil then
		for l_Id, _ in pairs(p_Records) do
			s_Failed[l_Id] = 'the blueprint ' .. s_BpGuid .. ' isn\'t loaded'
		end

		return s_Failed, false
	end

	s_Blueprint = _G[s_Blueprint.typeInfo.name](s_Blueprint)

	local s_Result = {}
	local s_Changed = false
	local s_Ids = {}

	for l_Id, _ in pairs(s_Current) do
		s_Ids[l_Id] = true
	end

	for l_Id, _ in pairs(p_Records) do
		s_Ids[l_Id] = true
	end

	local s_Problem = not SharedUtils:IsClientModule() and m_VehicleProblem(s_Blueprint, s_Current, p_Records) or nil

	for l_Id, _ in pairs(s_Problem ~= nil and s_Ids or {}) do
		s_Failed[l_Id] = s_Problem
	end

	if s_Problem ~= nil then
		return s_Failed, false
	end

	for l_Id, _ in pairs(s_Ids) do
		local s_Old, s_New = s_Current[l_Id], p_Records[l_Id]
		local s_Ok, s_Why = true, nil

		if not EbxEdits.Equal(s_Old, s_New) then
			local s_Record = s_New or s_Old

			if s_Record.op == 'set' then
				-- The stock value stays the one the first record of this field saw.
				if s_New ~= nil and s_Old ~= nil then
					s_New.stock = s_Old.stock
				end

				local s_Value = s_Old and s_Old.stock

				if s_New ~= nil then
					s_Value = s_New.value
				end

				s_Ok, s_Why = m_WriteByReplacement(s_Blueprint, s_Record.path, s_Value)
			end

			if s_Ok then
				s_Changed = true
			else
				s_Failed[l_Id] = s_Why
			end
		end

		if s_Ok then
			s_Result[l_Id] = s_New
		else
			s_Result[l_Id] = s_Old
		end
	end

	self.m_BlueprintOverrides[s_BpGuid] = s_Result

	if not SharedUtils:IsClientModule() and s_Changed then
		self:PublishBlueprintOverrides(s_BpGuid)
	end

	return s_Failed, s_Changed and not s_Blueprint.needNetworkId
end

---Apply to Blueprint: the object's records become shared records of its blueprint, and every instance is rebuilt with
---them. A record that does not apply to the blueprint stays on the object.
---@return boolean ok, string|nil why
function BlueprintRecords:ApplyOverridesToBlueprint(p_GameObject)
	local s_Own = p_GameObject.overrides or {}

	if next(s_Own) == nil then
		return false, 'nothing to apply'
	end

	local s_BpGuid = tostring(p_GameObject.blueprintCtrRef.instanceGuid)
	local s_Target = { partition = tostring(p_GameObject.blueprintCtrRef.partitionGuid),
		instance = tostring(p_GameObject.blueprintCtrRef.instanceGuid) }
	local s_Desired = {}

	for l_Id, l_Record in pairs(self:GetBlueprintOverrides(s_BpGuid)) do
		s_Desired[l_Id] = l_Record
	end

	for l_Id, l_Record in pairs(s_Own) do
		local s_Shared = {}

		for l_Key, l_Value in pairs(l_Record) do
			s_Shared[l_Key] = l_Value
		end

		s_Shared.target = s_Target
		s_Shared.seq = ProjectManager:NextEditSeq()
		s_Desired[l_Id] = s_Shared
	end

	local s_Failed, s_Rebuild = self:SetBlueprintRecords(s_BpGuid, s_Desired)
	local s_Kept = {}
	local s_Why = nil

	for l_Id, l_Why in pairs(s_Failed) do
		s_Why = l_Why
		m_Logger:Warning("Apply to Blueprint: '" .. tostring(l_Id) .. "' stays on '" .. tostring(p_GameObject.name) ..
			"': " .. tostring(l_Why))
		s_Kept[l_Id] = s_Own[l_Id]
	end

	if GetLength(s_Kept) == GetLength(s_Own) then
		return false, s_Why
	end

	p_GameObject.overrides = s_Kept
	p_GameObject:SetField('overrides', s_Kept)

	if s_Rebuild then
		self:RebuildInstancesOf(s_BpGuid)
	end

	if not SharedUtils:IsClientModule() then
		NetEvents:Broadcast('MapEditor:InstanceOverrides', json.encode({ guid = tostring(p_GameObject.guid), overrides = s_Kept }))
	end

	return true
end

---Undo of Apply to Blueprint: the object's own records and its blueprint's shared records as they were before it.
---@return boolean ok, string|nil why
function BlueprintRecords:UndoApplyOverridesToBlueprint(p_GameObject, p_Own, p_Shared)
	local s_BpGuid = tostring(p_GameObject.blueprintCtrRef.instanceGuid)
	local s_Failed = self:SetBlueprintRecords(s_BpGuid, GameObject.CanonicalOverrides(p_Shared))

	if next(s_Failed) ~= nil then
		local s_Id, s_Why = next(s_Failed)
		return false, tostring(s_Id) .. ': ' .. tostring(s_Why)
	end

	p_GameObject.overrides = GameObject.CanonicalOverrides(p_Own)
	p_GameObject:SetField('overrides', p_GameObject.overrides)
	self:RebuildInstancesOf(s_BpGuid)

	if not SharedUtils:IsClientModule() then
		NetEvents:Broadcast('MapEditor:InstanceOverrides', json.encode({ guid = tostring(p_GameObject.guid),
			overrides = p_GameObject.overrides }))
	end

	return true
end

---Drops shared records of the object's blueprint (all when p_Ids is nil): the fields go back to their stock values.
---@return boolean ok, string|nil why
function BlueprintRecords:RevertBlueprintOverrides(p_GameObject, p_Ids)
	local s_BpGuid = tostring(p_GameObject.blueprintCtrRef.instanceGuid)
	local s_Desired = {}

	if p_Ids ~= nil then
		for l_Id, l_Record in pairs(self:GetBlueprintOverrides(s_BpGuid)) do
			s_Desired[l_Id] = l_Record
		end

		for _, l_Id in ipairs(p_Ids) do
			s_Desired[l_Id] = nil
		end
	end

	local s_Failed, s_Rebuild = self:SetBlueprintRecords(s_BpGuid, s_Desired)

	if s_Rebuild then
		self:RebuildInstancesOf(s_BpGuid)
	end

	if next(s_Failed) ~= nil then
		local s_Id, s_Why = next(s_Failed)
		return false, tostring(s_Id) .. ': ' .. tostring(s_Why)
	end

	return true
end

---Rebuilds every live instance of a blueprint after its shared records changed: an instance with records to write
---(its own or the blueprint's add and remove records) gets a fresh clone, a vanilla instance that Apply replaced and
---that has none goes back to the level's object, any other is disabled and enabled, so it reads the replaced
---containers. Networked blueprints are never rebuilt: that kills the realm.
---@return number rebuilt
function BlueprintRecords:RebuildInstancesOf(p_BlueprintGuid)
	local s_BpGuid = tostring(p_BlueprintGuid):upper()
	local s_Guids = {}

	for l_Guid, l_GO in pairs(GameObjectManager.m_GameObjects) do
		if l_GO ~= nil and not l_GO.isPlaceholder and l_GO.blueprintCtrRef ~= nil and
			tostring(l_GO.blueprintCtrRef.instanceGuid):upper() == s_BpGuid and
			not VehiclePreview:IsNetworkedBlueprint(l_GO) then
			table.insert(s_Guids, l_Guid)
		end
	end

	local s_HasLayer = self:BlueprintHasLayer(s_BpGuid)
	local s_Rebuilt = 0

	for _, l_Guid in ipairs(s_Guids) do
		local l_GO = GameObjectManager.m_GameObjects[l_Guid]
		local s_Ok, s_Err = true, nil

		if s_HasLayer or next(l_GO.overrides or {}) ~= nil then
			s_Ok, s_Err = pcall(function() l_GO:SetOverrides(nil, true) end)
		elseif GameObjectManager.m_ReplacedVanilla[l_Guid] ~= nil then
			s_Ok = GameObjectManager:RestoreReplacedVanilla(l_Guid)
		elseif GameObjectManager:GetInstanceClone(l_Guid) ~= nil then
			s_Ok, s_Err = pcall(function() l_GO:SetOverrides(nil, true) end)
		else
			l_GO:Disable(true)
			l_GO:Enable(true)
		end

		if s_Ok then
			s_Rebuilt = s_Rebuilt + 1
		else
			m_Logger:Error("RebuildInstancesOf: '" .. tostring(l_GO.name) .. "' failed: " .. tostring(s_Err))
		end
	end

	return s_Rebuilt
end

---Everything a client joining NOW has to be told about the blueprint layer: one entry per blueprint
---with a non-empty layer, shaped like the MapEditor:BlueprintOverrides payload Apply/Revert/restore
---broadcast. Sorted so a probe and a log line read the same every time.
---@return table[] { guid, overrides }
function BlueprintRecords:BlueprintLayerForJoin()
	local s_Out = {}

	for l_BpGuid, l_Overrides in pairs(self.m_BlueprintOverrides or {}) do
		if type(l_Overrides) == 'table' and next(l_Overrides) ~= nil then
			s_Out[#s_Out + 1] = { guid = tostring(l_BpGuid), overrides = l_Overrides }
		end
	end

	table.sort(s_Out, function(a, b) return a.guid < b.guid end)

	return s_Out
end

---Server: send the current blueprint layer to ONE player, on join. The broadcast on Apply/Revert/
---restore reaches only the clients connected at that moment; a client joining later had an empty
---m_BlueprintOverrides and built its instances without the Applied components until the next reload.
---Called from the ClientReady handshake BEFORE the transaction sync, so the layer is in place when the
---client replays the commands that spawn the instances.
---@return number blueprints sent
function BlueprintRecords:SendBlueprintLayerTo(p_Player)
	if p_Player == nil then
		return 0
	end

	local s_Entries = self:BlueprintLayerForJoin()

	for _, l_Entry in ipairs(s_Entries) do
		NetEvents:SendTo('MapEditor:BlueprintOverrides', p_Player, json.encode(l_Entry))
	end

	m_Logger:Warning('BlueprintLayer: sent the layer of ' .. tostring(#s_Entries) .. ' blueprint(s) to ' ..
		tostring(p_Player.name) .. ' on join')

	return #s_Entries
end

---The shared records of every blueprint, for the project save, in apply order.
function BlueprintRecords:ExportBlueprintLayer()
	local s_Out = {}
	local s_Guids = {}

	for l_BpGuid, _ in pairs(self.m_BlueprintOverrides) do
		table.insert(s_Guids, l_BpGuid)
	end

	table.sort(s_Guids)

	for _, l_BpGuid in ipairs(s_Guids) do
		for _, l_Record in ipairs(EbxEdits.Ordered(self.m_BlueprintOverrides[l_BpGuid])) do
			table.insert(s_Out, l_Record)
		end
	end

	-- The author may have added the blueprint and changed the same value since the load.
	for _, l_Record in ipairs(self.m_Kept) do
		if self:GetBlueprintOverrides(l_Record.target.instance)[EbxEdits.Id(l_Record)] == nil then
			table.insert(s_Out, l_Record)
		end
	end

	return s_Out
end

---Server: puts saved shared records back (project load, before the project's objects spawn, so each spawn's clone
---carries the blueprint's add and remove records).
---@param p_Records table records with target = the blueprint
---@return integer restored, string[] errors
function BlueprintRecords:RestoreBlueprintLayer(p_Records)
	local s_ByBlueprint = {}
	local s_Errors = {}
	self.m_Kept = {}

	for _, l_Record in ipairs(p_Records or {}) do
		local s_BpGuid = tostring(l_Record.target.instance):upper()

		if ResourceManager:SearchForInstanceByGuid(Guid(s_BpGuid)) == nil then
			table.insert(self.m_Kept, l_Record)
		else
			s_ByBlueprint[s_BpGuid] = s_ByBlueprint[s_BpGuid] or {}
			s_ByBlueprint[s_BpGuid][EbxEdits.Id(l_Record)] = l_Record
		end
	end

	if #self.m_Kept > 0 then
		LeftOutObjects:AddLine('Changes of blueprints (Apply to Blueprint) that this level and game mode don\'t have. ' ..
			'Another map, game mode or mod may have them.', true)
	end

	for l_BpGuid, l_Records in pairs(s_ByBlueprint) do
		local s_Blueprint = ResourceManager:SearchForInstanceByGuid(Guid(l_BpGuid))
		local s_Problem = m_VehicleProblem(s_Blueprint, self:GetBlueprintOverrides(l_BpGuid), l_Records)

		if s_Problem ~= nil then
			VehicleNeeds:Tell(VehicleBlueprint(s_Blueprint), s_Problem)
			table.move(EbxEdits.Ordered(l_Records), 1, GetLength(l_Records), #self.m_Kept + 1, self.m_Kept)
		else
			for l_Id, l_Why in pairs((self:SetBlueprintRecords(l_BpGuid, l_Records))) do
				table.insert(s_Errors, 'Couldn\'t restore the shared record ' .. tostring(l_Id) .. ': ' .. tostring(l_Why))
			end
		end
	end

	return #(p_Records or {}) - #self.m_Kept - #s_Errors, s_Errors
end

BlueprintRecords = BlueprintRecords()

return BlueprintRecords
