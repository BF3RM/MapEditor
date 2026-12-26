---@class DevHarness
---Server-side test harness, driven over RCON. OFF unless ME_CONFIG.DEV_RCON_HARNESS is true.
---
---Why it exists: every editor operation reaches the engine through the same command path on both
---realms (CommandActions via the transaction managers), and the server executes queued commands
---with NO player connected (ServerTransactionManager:OnUpdatePass). So the server realm of spawn /
---edit / delete / duplicate / vehicle work can be exercised and measured without a client at all --
---from a shell, in a cold-booted dedicated server, with the realm's survival read off the unit.
---
---That is the fast loop (~30 s per cycle instead of minutes through a client), and it is also the
---only loop available when no client can join. It does not replace the client e2e: the client
---realm has its own failure modes (renderer, replication) that only a client can show.
---
---Commands (all RequiresLogin; every reply is "OK" + one JSON word, or an error word):
---  mapeditor.ping                       liveness
---  mapeditor.status                     counts (objects, clones, queue, pending), recent errors
---  mapeditor.cmd <json>                 queue ONE editor command (same JSON the WebUI sends)
---  mapeditor.cmds <json-array>          queue several
---  mapeditor.objects [substring]        custom objects (or every object whose name matches)
---  mapeditor.object <guid>              one object's transfer data, overrides, clone/entity counts
---  mapeditor.blueprint <name>           resolve a blueprint by name: guids, type, needNetworkId
---  mapeditor.errors [clear]             the recent Logger:Error lines (ring of 40)
---  mapeditor.save <projectName>         save the project (ProjectManager)
---  mapeditor.audit <projectId>          compare saved custom placements with the live scene
---  mapeditor.projects                   project headers
---  mapeditor.load <projectId|name>      load a saved project (round restart + respawn, the WebUI's Load path)
---  mapeditor.layer                      the blueprint layer per blueprint (value + structural paths)
---  mapeditor.serialize <guid> [offset]  the object's clone/overlay partition JSON, 3000 chars a call
---  mapeditor.terrain [layer|full|live|test|height x z|project id ...]  terrain edits and physics heights
---  mapeditor.boot [projectId|clear]  the project the next server start loads with its first level
---  mapeditor.probe <what> ...           fixed probes: globals/knob/ctor/find/partition/addinstance/entities/owners/fire/gedisable/destroyentity/clonecomp/runtime
DevHarness = class 'DevHarness'

local m_Logger = Logger("DevHarness", false)

local ERROR_RING = 40
local SERIALIZE_CHUNK = 3000

function DevHarness:__init()
	self.m_Errors = {}
	self.m_ErrorTotal = 0
	self.m_SerializeCache = {}

	if ME_CONFIG.DEV_RCON_HARNESS ~= true then
		return
	end

	self:HookLogger()
	self:RegisterCommands()
	DevVehicleHarness:Register(self)
	m_Logger:Warning("DEV RCON harness enabled (ME_CONFIG.DEV_RCON_HARNESS): mapeditor.* RCON commands are live")
end

--- Keep the last N Logger:Error lines so a driver can ask "did anything error since my last step"
--- without tailing the console. Wraps the class method, so every logger instance reports here.
function DevHarness:HookLogger()
	local s_Harness = self
	local s_Original = Logger.Error

	Logger.Error = function(p_Logger, p_Message)
		s_Harness.m_ErrorTotal = s_Harness.m_ErrorTotal + 1
		s_Harness.m_Errors[#s_Harness.m_Errors + 1] = "[" .. tostring(p_Logger.className) .. "] " .. tostring(p_Message)

		if #s_Harness.m_Errors > ERROR_RING then
			table.remove(s_Harness.m_Errors, 1)
		end

		return s_Original(p_Logger, p_Message)
	end
end

local function Reply(p_Table)
	local s_Ok, s_Json = pcall(function() return json.encode(p_Table) end)

	if not s_Ok then
		return { "EncodeError", tostring(s_Json) }
	end

	return { "OK", s_Json }
end

local function Fail(p_Message)
	return { "Error", tostring(p_Message) }
end

--- Register one command; the handler runs inside pcall so a harness bug can never take the server
--- down, and the error text comes back over RCON instead of dying in the console.
function DevHarness:Register(p_Name, p_Handler)
	local s_Harness = self

	RCON:RegisterCommand(p_Name, RemoteCommandFlag.RequiresLogin, function(p_Command, p_Args, p_LoggedIn)
		local s_Ok, s_Result = pcall(p_Handler, s_Harness, p_Args or {})

		if not s_Ok then
			return Fail("harness: " .. tostring(s_Result))
		end

		return s_Result
	end)
end

local function Vec3Table(p_Vec)
	if p_Vec == nil then
		return nil
	end

	return { x = p_Vec.x, y = p_Vec.y, z = p_Vec.z }
end

local function TransformTable(p_LT)
	if p_LT == nil then
		return nil
	end

	local s_Out = nil

	pcall(function()
		s_Out = {
			left = Vec3Table(p_LT.left), up = Vec3Table(p_LT.up),
			forward = Vec3Table(p_LT.forward), trans = Vec3Table(p_LT.trans),
		}
	end)

	return s_Out
end

local function OverridePaths(p_Overrides)
	local s_Paths = {}

	for l_Path, _ in pairs(p_Overrides or {}) do
		s_Paths[#s_Paths + 1] = tostring(l_Path)
	end

	table.sort(s_Paths)

	return s_Paths
end

function DevHarness:ObjectSummary(p_GameObject)
	local s_Entities = 0

	for _, _ in pairs(p_GameObject.gameEntities or {}) do
		s_Entities = s_Entities + 1
	end

	local s_Children = 0

	for _, _ in pairs(p_GameObject.children or {}) do
		s_Children = s_Children + 1
	end

	local s_Guid = tostring(p_GameObject.guid)

	return {
		guid = s_Guid,
		name = p_GameObject.name,
		origin = p_GameObject.origin,
		isDeleted = p_GameObject.isDeleted == true,
		isEnabled = p_GameObject.isEnabled ~= false,
		isSelectable = p_GameObject.isSelectable ~= false,
		isPlaceholder = p_GameObject.isPlaceholder == true,
		entities = s_Entities,
		children = s_Children,
		overrides = OverridePaths(p_GameObject.overrides),
		hasClone = GameObjectManager:GetInstanceClone(s_Guid) ~= nil,
		blueprint = p_GameObject.blueprintCtrRef ~= nil and p_GameObject.blueprintCtrRef.name or nil,
		variation = p_GameObject.variation,
		pos = p_GameObject.transform ~= nil and Vec3Table(p_GameObject.transform.trans) or nil,
	}
end

function DevHarness:RegisterCommands()
	self:Register("mapeditor.ping", function()
		return { "OK", "pong" }
	end)

	self:Register("mapeditor.status", function(p_Self)
		local s_Total, s_Custom, s_Deleted = 0, 0, 0

		for _, l_GO in pairs(GameObjectManager.m_GameObjects) do
			s_Total = s_Total + 1

			if l_GO.origin == GameObjectOriginType.Custom or l_GO.origin == GameObjectOriginType.CustomChild then
				s_Custom = s_Custom + 1
			end

			if l_GO.isDeleted == true then
				s_Deleted = s_Deleted + 1
			end
		end

		local s_Clones = GetLength(GameObjectManager.m_InstanceClones or {})
		local s_PendingReinst = GetLength(GameObjectManager.m_PendingReinstantiate or {})
		local s_Applied = GetLength(GameObjectManager.m_AppliedBlueprints or {})

		return Reply({
			objects = s_Total,
			custom = s_Custom,
			deleted = s_Deleted,
			clones = s_Clones,
			pendingReinstantiate = s_PendingReinst,
			pendingOverrides = #(GameObjectManager.m_PendingOverrides or {}),
			appliedBlueprints = s_Applied,
			replacedVanilla = GetLength(GameObjectManager.m_ReplacedVanilla or {}),
			queue = #(ServerTransactionManager.m_Queue or {}),
			transactions = #(ServerTransactionManager.m_Transactions or {}),
			errorsTotal = p_Self.m_ErrorTotal,
			map = ProjectManager.m_MapName,
			project = ProjectManager.m_CurrentProjectHeader and ProjectManager.m_CurrentProjectHeader.id,
			gameMode = ProjectManager.m_GameMode,
		})
	end)

	self:Register("mapeditor.cmd", function(p_Self, p_Args)
		local s_Json = p_Args[1]

		if s_Json == nil then
			return Fail("usage: mapeditor.cmd <json>")
		end

		local s_Ok, s_Command = pcall(function() return json.decode(s_Json) end)

		if not s_Ok or type(s_Command) ~= "table" then
			return Fail("bad json: " .. tostring(s_Command))
		end

		s_Command = DecodeParams(s_Command)
		s_Command.sender = s_Command.sender or "harness"
		ServerTransactionManager:QueueCommands({ s_Command })

		return Reply({ queued = 1, type = s_Command.type })
	end)

	self:Register("mapeditor.cmds", function(p_Self, p_Args)
		local s_Json = p_Args[1]

		if s_Json == nil then
			return Fail("usage: mapeditor.cmds <json-array>")
		end

		local s_Ok, s_Commands = pcall(function() return json.decode(s_Json) end)

		if not s_Ok or type(s_Commands) ~= "table" then
			return Fail("bad json: " .. tostring(s_Commands))
		end

		for _, l_Command in ipairs(s_Commands) do
			DecodeParams(l_Command)
			l_Command.sender = l_Command.sender or "harness"
		end

		ServerTransactionManager:QueueCommands(s_Commands)

		return Reply({ queued = #s_Commands })
	end)

	self:Register("mapeditor.objects", function(p_Self, p_Args)
		local s_Filter = p_Args[1]
		local s_Out = {}

		for _, l_GO in pairs(GameObjectManager.m_GameObjects) do
			local s_Take

			if s_Filter ~= nil and s_Filter ~= "" then
				s_Take = tostring(l_GO.name or ""):lower():find(s_Filter:lower(), 1, true) ~= nil
			else
				s_Take = l_GO.origin == GameObjectOriginType.Custom or l_GO.origin == GameObjectOriginType.CustomChild
			end

			if s_Take then
				s_Out[#s_Out + 1] = p_Self:ObjectSummary(l_GO)
			end
		end

		table.sort(s_Out, function(a, b) return a.guid < b.guid end)

		return Reply(s_Out)
	end)

	self:Register("mapeditor.object", function(p_Self, p_Args)
		local s_Guid = p_Args[1]

		if s_Guid == nil then
			return Fail("usage: mapeditor.object <guid>")
		end

		local s_GO = GameObjectManager:GetGameObject(s_Guid:upper()) or GameObjectManager:GetGameObject(s_Guid)

		if s_GO == nil then
			return Reply({ found = false, guid = s_Guid })
		end

		local s_Summary = p_Self:ObjectSummary(s_GO)
		s_Summary.found = true
		s_Summary.transform = TransformTable(s_GO.transform)
		s_Summary.overrideFields = s_GO.overrides
		s_Summary.blueprintOverrides = s_GO.blueprintCtrRef ~= nil and
			GameObjectManager:GetBlueprintOverrides(s_GO.blueprintCtrRef.instanceGuid) or nil
		s_Summary.parent = s_GO.parentData ~= nil and tostring(s_GO.parentData.guid) or nil
		s_Summary.isUserModified = s_GO:IsUserModified()

		local s_Types = {}
		local s_Details = {}

		for _, l_GE in pairs(s_GO.gameEntities or {}) do
			s_Types[#s_Types + 1] = tostring(l_GE.typeName)

			local s_Row = { type = tostring(l_GE.typeName), instanceId = l_GE.instanceId,
				editorSpawned = l_GE.isEditorSpawned == true }

			pcall(function()
				s_Row.dataGuid = l_GE.initiatorRef ~= nil and tostring(l_GE.initiatorRef.instanceGuid) or nil
			end)

			s_Details[#s_Details + 1] = s_Row
		end

		table.sort(s_Types)
		s_Summary.entityTypes = s_Types
		s_Summary.entityDetails = s_Details

		return Reply(s_Summary)
	end)

	self:Register("mapeditor.blueprint", function(p_Self, p_Args)
		local s_Name = p_Args[1]

		if s_Name == nil then
			return Fail("usage: mapeditor.blueprint <name>")
		end

		local s_DC = nil
		pcall(function() s_DC = ResourceManager:SearchForDataContainer(s_Name) end)

		if s_DC == nil then
			return Reply({ found = false, name = s_Name })
		end

		local s_TypeName = s_DC.typeInfo.name
		local s_Casted = _G[s_TypeName] ~= nil and _G[s_TypeName](s_DC) or s_DC
		local s_NeedNetworkId = nil
		pcall(function() s_NeedNetworkId = s_Casted.needNetworkId end)

		return Reply({
			found = true,
			name = s_Name,
			typeName = s_TypeName,
			instanceGuid = tostring(s_DC.instanceGuid),
			partitionGuid = tostring(InstanceParser:GetPartition(s_DC.instanceGuid)),
			needNetworkId = s_NeedNetworkId,
			isPlaceholder = GameObjectManager:IsPlaceholderBlueprint(s_Name),
		})
	end)

	-- Every blueprint the level loaded (what the editor's browser lists), optionally filtered by a
	-- substring of the name or by exact type name.
	self:Register("mapeditor.blueprints", function(p_Self, p_Args)
		local s_Filter = p_Args[1] ~= nil and p_Args[1]:lower() or nil
		local s_Out = {}

		for _, l_Bp in pairs(InstanceParser.m_Blueprints or {}) do
			local s_Name = tostring(l_Bp.name or "")

			if s_Filter == nil or s_Name:lower():find(s_Filter, 1, true) ~= nil or
				tostring(l_Bp.typeName):lower() == s_Filter then
				s_Out[#s_Out + 1] = {
					name = s_Name,
					typeName = l_Bp.typeName,
					instanceGuid = l_Bp.instanceGuid,
					partitionGuid = l_Bp.partitionGuid,
				}
			end
		end

		table.sort(s_Out, function(a, b) return a.name < b.name end)

		return Reply(s_Out)
	end)

	-- Editor prefabs (PrefabManager): mapeditor.prefab save <name> <json guids> | list | place <name>
	-- <json transform> | update <instanceId> | revert <instanceId> | delete <name> | instances <name>
	self:Register("mapeditor.prefab", function(p_Self, p_Args)
		local s_Verb = p_Args[1]

		if s_Verb == "list" then
			return Reply(PrefabManager:List())
		elseif s_Verb == "save" then
			local s_Guids = json.decode(p_Args[3] or "[]")
			local s_Ok, s_Result, s_InstanceId = PrefabManager:Save(p_Args[2], s_Guids)
			return s_Ok and Reply({ version = s_Result, instanceId = s_InstanceId }) or Fail(s_Result)
		elseif s_Verb == "place" then
			local s_Transform = json.decode(p_Args[3] or "null")
			local s_Ok, s_Result, s_Guids = PrefabManager:Place(p_Args[2], s_Transform, nil, "harness")
			return s_Ok and Reply({ instanceId = s_Result, guids = s_Guids }) or Fail(s_Result)
		elseif s_Verb == "update" then
			local s_Ok, s_Result = PrefabManager:Update(p_Args[2])
			return s_Ok and Reply({ version = s_Result }) or Fail(s_Result)
		elseif s_Verb == "revert" then
			local s_Ok, s_Result = PrefabManager:Revert(p_Args[2], "harness")
			return s_Ok and Reply({ instanceId = s_Result }) or Fail(s_Result)
		elseif s_Verb == "delete" then
			return PrefabManager:Delete(p_Args[2]) and Reply({ deleted = p_Args[2] }) or Fail("delete failed")
		elseif s_Verb == "instances" then
			local s_Out = {}

			for _, l_Id in ipairs(PrefabManager:InstancesOf(p_Args[2])) do
				local s_Members = {}

				for _, l_GO in ipairs(PrefabManager:InstanceMembers(l_Id)) do
					s_Members[#s_Members + 1] = p_Self:ObjectSummary(l_GO)
					s_Members[#s_Members].member = l_GO.prefab.member
					s_Members[#s_Members].version = l_GO.prefab.version
				end

				s_Out[#s_Out + 1] = { instanceId = l_Id, members = s_Members }
			end

			return Reply(s_Out)
		elseif s_Verb == "get" then
			return Reply(PrefabManager:Get(p_Args[2]) or { found = false })
		end

		return Fail("usage: mapeditor.prefab save|list|place|update|revert|delete|instances|get ...")
	end)

	-- Editor-authored assets (AssetManager / AssetFactory):
	--   mapeditor.asset list | get <name> | create <name> [json members] [json connections]
	--   | edit <name> <json ops> | variant <name> <base> | delete <name> | place <name> <json transform> [guid]
	--   | instances <name> | fromselection <name> <json guids> [keep] | built <name>
	self:Register("mapeditor.asset", function(p_Self, p_Args)
		local s_Verb = p_Args[1]

		local function Decode(p_Raw, p_Default)
			if p_Raw == nil or p_Raw == '' then
				return p_Default
			end

			return json.decode(p_Raw)
		end

		if s_Verb == "list" then
			local s_Out = {}

			for _, l_Recipe in ipairs(AssetManager:LibraryInOrder()) do
				s_Out[#s_Out + 1] = { name = l_Recipe.name, version = l_Recipe.version, guid = l_Recipe.guid,
					base = l_Recipe.base, members = l_Recipe.members ~= nil and #l_Recipe.members or nil,
					ops = l_Recipe.ops ~= nil and #l_Recipe.ops or nil,
					instances = #AssetManager:InstancesOf(l_Recipe.name) }
			end

			return Reply(s_Out)
		elseif s_Verb == "get" then
			return Reply(AssetFactory:GetRecipe(p_Args[2]) or { found = false })
		elseif s_Verb == "create" then
			local s_Ok, s_Result = AssetManager:Create(p_Args[2], Decode(p_Args[3], nil), Decode(p_Args[4], nil))
			return s_Ok and Reply({ name = s_Result.name, guid = s_Result.guid, version = s_Result.version }) or Fail(s_Result)
		elseif s_Verb == "edit" then
			local s_Ok, s_Result, s_Changed = AssetManager:Edit(p_Args[2], Decode(p_Args[3], {}), "harness")
			local s_Names = {}

			for l_Name, _ in pairs(s_Changed or {}) do
				s_Names[#s_Names + 1] = l_Name
			end

			table.sort(s_Names)

			return s_Ok and Reply({ name = s_Result.name, guid = s_Result.guid, version = s_Result.version, changed = s_Names }) or Fail(s_Result)
		elseif s_Verb == "variant" then
			local s_Ok, s_Result = AssetManager:CreateVariant(p_Args[2], p_Args[3])
			return s_Ok and Reply({ name = s_Result.name, guid = s_Result.guid }) or Fail(s_Result)
		elseif s_Verb == "delete" then
			local s_Ok, s_Result = AssetManager:Delete(p_Args[2])
			return s_Ok and Reply({ deleted = p_Args[2] }) or Fail(s_Result)
		elseif s_Verb == "place" then
			local s_Ok, s_Result = AssetManager:Place(p_Args[2], Decode(p_Args[3], nil), "harness", nil, p_Args[4])
			return s_Ok and Reply({ guid = s_Result }) or Fail(s_Result)
		elseif s_Verb == "instances" then
			local s_Out = {}

			for _, l_GO in ipairs(AssetManager:InstancesOf(p_Args[2])) do
				local s_Summary = p_Self:ObjectSummary(l_GO)
				s_Summary.blueprintGuid = tostring(l_GO.blueprintCtrRef.instanceGuid)
				s_Out[#s_Out + 1] = s_Summary
			end

			return Reply(s_Out)
		elseif s_Verb == "fromselection" then
			local s_Ok, s_Result = AssetManager:CreateFromSelection(p_Args[2], Decode(p_Args[3], {}), p_Args[4] ~= "keep", "harness")
			return s_Ok and Reply({ name = p_Args[2], instance = s_Result }) or Fail(s_Result)
		elseif s_Verb == "reparent" then
			local s_Ok, s_Result = AssetManager:Reparent(Decode(p_Args[2], {}), p_Args[3], "harness")
			return s_Ok and Reply({ name = s_Result.name, version = s_Result.version, guid = s_Result.guid }) or Fail(s_Result)
		elseif s_Verb == "unparent" then
			local s_Ok, s_Result = AssetManager:Unparent(p_Args[2], "harness")
			return s_Ok and Reply({ guid = s_Result }) or Fail(s_Result)
		elseif s_Verb == "built" then
			-- Read the BUILT containers back through the engine: what the engine holds, not the recipe.
			local s_Recipe = AssetFactory:GetRecipe(p_Args[2])

			if s_Recipe == nil then
				return Fail("no such asset")
			end

			local s_BP, s_Err = AssetFactory:Materialize(s_Recipe)

			if s_BP == nil then
				return Fail(s_Err)
			end

			local s_Typed = SpatialPrefabBlueprint(s_BP)
			local s_Members = {}

			for i = 1, #s_Typed.objects do
				local s_M = s_Typed.objects[i]
				local s_Row = { type = s_M.typeInfo.name, guid = tostring(s_M.instanceGuid) }

				pcall(function()
					local s_G = GameObjectData(s_M)
					s_Row.indexInBlueprint = s_G.indexInBlueprint
					s_Row.ev = s_G.isEventConnectionTarget
					s_Row.pr = s_G.isPropertyConnectionTarget
				end)
				pcall(function()
					if s_M:Is('ReferenceObjectData') then
						local s_R = ReferenceObjectData(s_M)
						s_Row.blueprint = s_R.blueprint ~= nil and _G[s_R.blueprint.typeInfo.name](s_R.blueprint).name or nil
						s_Row.blueprintGuid = s_R.blueprint ~= nil and tostring(s_R.blueprint.instanceGuid) or nil
					end
				end)

				s_Members[#s_Members + 1] = s_Row
			end

			local s_Events = {}

			for i = 1, #s_Typed.eventConnections do
				local s_C = s_Typed.eventConnections[i]
				s_Events[#s_Events + 1] = {
					source = tostring(s_C.source.instanceGuid), target = tostring(s_C.target.instanceGuid),
					sourceEvent = s_C.sourceEvent.id, targetEvent = s_C.targetEvent.id, targetType = s_C.targetType,
				}
			end

			local s_Props = {}

			for i = 1, #s_Typed.propertyConnections do
				local s_C = s_Typed.propertyConnections[i]
				s_Props[#s_Props + 1] = {
					source = tostring(s_C.source.instanceGuid), target = tostring(s_C.target.instanceGuid),
					sourceFieldId = s_C.sourceFieldId, targetFieldId = s_C.targetFieldId,
				}
			end

			return Reply({ guid = tostring(s_BP.instanceGuid), name = s_Typed.name, members = s_Members,
				eventConnections = s_Events, propertyConnections = s_Props, links = #s_Typed.linkConnections,
				interfaceHasConnections = s_Typed.interfaceHasConnections })
		end

		return Fail("usage: mapeditor.asset list|get|create|edit|variant|delete|place|instances|fromselection|built ...")
	end)

	self:Register("mapeditor.errors", function(p_Self, p_Args)
		local s_Out = { total = p_Self.m_ErrorTotal, recent = {} }

		for _, l_Line in ipairs(p_Self.m_Errors) do
			s_Out.recent[#s_Out.recent + 1] = l_Line
		end

		if p_Args[1] == "clear" then
			p_Self.m_Errors = {}
		end

		return Reply(s_Out)
	end)

	self:Register("mapeditor.save", function(p_Self, p_Args)
		local s_Name = p_Args[1]

		if s_Name == nil then
			return Fail("usage: mapeditor.save <projectName>")
		end

		local ok, err, id = ProjectManager:OnRequestProjectSave(nil, { projectName = s_Name })
		if not ok then return Fail(err or "save failed") end
		return Reply({ saved = s_Name, id = id })
	end)

	-- Compare the stored placements on this realm without thousands of RCON round trips.
	self:Register("mapeditor.audit", function(p_Self, p_Args)
		local id = tonumber(p_Args[1])
		local header = ProjectManager.m_CurrentProjectHeader
		if not header or header.id ~= id or not id then return Fail("project not active") end
		local project = DataBaseManager:GetProjectByProjectId(id)
		if not project then return Fail("usage: mapeditor.audit <projectId>") end
		local result = {
			expected = 0, missing = 0, moved = 0, examples = {},
			children = 0, orphaned = 0, liveChildren = 0,
			pendingRealm = #ServerTransactionManager.m_RealmEdits,
			skipped = ServerTransactionManager.m_SkippedDuringLoad or 0,
			runtimePaths = GetLength(ContentPacks.m_RuntimePaths),
			markers = GetLength(GameObjectManager.m_Placeholders),
		}
		local records = project[DataBaseManager.m_ExportDataName]
		if not records then return Fail("project data unavailable") end
		local saved = {}
		for _, record in pairs(records) do
			saved[record.guid:upper()] = true
		end
		for _, obj in pairs(GameObjectManager.m_GameObjects) do
			if obj.origin == GameObjectOriginType.CustomChild then
				result.liveChildren = result.liveChildren + 1
			end
		end
		-- Children are created by the engine with their prefab. Count orphaned
		-- input records separately so they cannot mask missing root placements.
		for _, record in pairs(records) do
			if record.origin == GameObjectOriginType.CustomChild then
				local parent = record.parentData and record.parentData.guid
				if parent and saved[parent:upper()] then
					result.children = result.children + 1
				else
					result.orphaned = result.orphaned + 1
				end
			elseif record.origin == GameObjectOriginType.Custom then
				result.expected = result.expected + 1
				local obj = GameObjectManager:GetGameObject(record.guid:upper())
				local actual = obj and TransformTable(obj.transform)
				local target = record.transform.trans
				local problem
				if not actual or obj.isDeleted then
					problem = "missing"
				elseif math.abs(actual.trans.x - target.x) > 0.05 or math.abs(actual.trans.y - target.y) > 0.05 or math.abs(actual.trans.z - target.z) > 0.05 then
					problem = "moved"
				end
				if problem then
					result[problem] = result[problem] + 1
					if #result.examples < 5 then
						table.insert(result.examples, {guid = record.guid, name = record.name, reason = problem})
					end
				end
			end
		end
		return Reply(result)
	end)

	self:Register("mapeditor.projects", function()
		return Reply(DataBaseManager:GetProjectHeaders() or {})
	end)

	-- Load a saved project by id or name: the same path the WebUI's Load takes
	-- (ProjectManager:OnRequestProjectLoad -> mapList.restartRound -> objects respawned post-load),
	-- so a driver can measure a save + reload cycle. The RCON connection may drop across the round
	-- restart; drivers reconnect (me_rcon.Harness.raw does).
	self:Register("mapeditor.load", function(p_Self, p_Args)
		local s_Arg = p_Args[1]

		if s_Arg == nil then
			return Fail("usage: mapeditor.load <projectId|projectName>")
		end

		local s_Id = tonumber(s_Arg)

		if s_Id == nil then
			for _, l_Header in ipairs(DataBaseManager:GetProjectHeaders() or {}) do
				if l_Header.projectName == s_Arg and (not s_Id or l_Header.id > s_Id) then
					s_Id = l_Header.id
				end
			end
		end

		if s_Id == nil or not DataBaseManager:GetProjectHeader(s_Id) then
			return Fail("no such project: " .. tostring(s_Arg))
		end

		-- Inside this RCON handler, on purpose. Deferring it to the next Engine:Update (a one-shot
		-- subscription that unsubscribes itself) KILLED the server on the load, exit 0, 2 of 2 (MP_001 and
		-- XP5_001, no vehicle parts involved), while this nested form survives (2026-12-16).
		local s_Error = ProjectManager:OnRequestProjectLoad(nil, s_Id)

		if s_Error then
			return Fail(s_Error)
		end

		return Reply({ loading = s_Id })
	end)

	-- The blueprint LAYER as the server holds it: per blueprint the override paths (value and
	-- structural), plus the applied-blueprint and apply-undo bookkeeping.
	self:Register("mapeditor.layer", function()
		local s_Layers = {}

		for l_BpGuid, l_Overrides in pairs(GameObjectManager.m_BlueprintOverrides or {}) do
			local s_Structural, s_Values = {}, {}

			for l_Path, l_Field in pairs(l_Overrides) do
				if EBXManager:StructuralLeaf(l_Field) ~= nil then
					s_Structural[#s_Structural + 1] = tostring(l_Path)
				else
					s_Values[#s_Values + 1] = tostring(l_Path)
				end
			end

			table.sort(s_Structural)
			table.sort(s_Values)
			s_Layers[l_BpGuid] = { structural = s_Structural, values = s_Values }
		end

		return Reply({
			layers = s_Layers,
			appliedBlueprints = GetLength(GameObjectManager.m_AppliedBlueprints or {}),
			undoDepth = #(GameObjectManager.m_AppliedUndo or {}),
		})
	end)

	-- Terrain edits as the server holds them, and terrain heights as the server's physics sees them.
	--   mapeditor.terrain                    -> { available, count, strokes = [{id, op, dabs (count), author}] }
	--   mapeditor.terrain height x z [x z..] -> { heights = [{x, z, y|nil, kind}] } (vertical ray, terrain only)
	--   mapeditor.terrain full               -> the layer with the encoded dabs
	--   mapeditor.terrain live               -> does an edit take on this level: { live (the level's probe),
	--                                           probeNow, levelLoads } (frozen: the load kept resources)
	--   mapeditor.terrain test x z [r] [d]   -> one raw edit, measured, reverted: { before, after, back, took }
	--   mapeditor.terrain project <id>       -> the strokes a saved project holds: { project, count, ids }
	--   mapeditor.terrain carry | atload x z [r] [d] | revertatload   level-transition experiments (docs/terrain-editing.md)
	--   mapeditor.terrain apply x z [r] [d] | revertall   raw engine calls (experiments)
	self:Register("mapeditor.terrain", function(p_Self, p_Args)
		local s_Verb = p_Args[1] or 'layer'

		-- one raw engine edit, measured and taken back out: does TerrainEditing work here, now?
		if s_Verb == 'test' then
			local x, z = tonumber(p_Args[2]), tonumber(p_Args[3])
			local r, d = tonumber(p_Args[4] or "12") or 12, tonumber(p_Args[5] or "3") or 3

			if x == nil or z == nil then
				return Fail("usage: mapeditor.terrain test x z [radius] [delta]")
			end

			local s_Before, s_Kind = TerrainEdits.SampleHeight(x, z)
			local s_Id = TerrainEditing:ApplyHeightEdit(x, z, r, d)
			local s_After = TerrainEdits.SampleHeight(x, z)
			local s_Reverted = TerrainEditing:RevertEdit(s_Id)
			local s_Back = TerrainEdits.SampleHeight(x, z)
			return Reply({ kind = s_Kind, before = s_Before, after = s_After, back = s_Back, id = s_Id,
				reverted = s_Reverted, took = s_Before ~= nil and s_After ~= nil and math.abs(s_After - s_Before) > 0.1 * math.abs(d) })
		end

		-- one raw engine edit that stays (experiments on how edits survive a level load)
		if s_Verb == 'apply' or s_Verb == 'revertall' then
			if s_Verb == 'revertall' then
				TerrainEditing:RevertAll()
				return Reply({ revertedAll = true })
			end

			local x, z = tonumber(p_Args[2]), tonumber(p_Args[3])
			local r, d = tonumber(p_Args[4] or "12") or 12, tonumber(p_Args[5] or "3") or 3

			if x == nil or z == nil then
				return Fail("usage: mapeditor.terrain apply x z [radius] [delta]")
			end

			return Reply({ id = TerrainEditing:ApplyHeightEdit(x, z, r, d), after = TerrainEdits.SampleHeight(x, z) })
		end

		-- experiments on the level transition: 'carry' keeps the layer (and makes NO engine call) at
		-- the next Level:Destroy; 'atload x z [r] [d]' applies one raw edit during the next
		-- Level:LoadResources, before the next level's terrain exists
		-- the strokes a saved project holds (project_terrain_edits), not the live layer
		if s_Verb == 'project' then
			local s_Id = tonumber(p_Args[2])

			if s_Id == nil then
				return Fail("usage: mapeditor.terrain project <projectId>")
			end

			local s_Ids = {}

			for i, l_Stroke in ipairs(TerrainEditManager:ReadProject(s_Id)) do
				s_Ids[i] = l_Stroke.id
			end

			return Reply({ project = s_Id, count = #s_Ids, ids = s_Ids })
		end

		if s_Verb == 'carry' then
			TerrainEdits.m_Carry = true
			return Reply({ carry = true, count = TerrainEdits:Count() })
		end

		if s_Verb == 'revertatload' then
			local s_Sub
			s_Sub = Events:Subscribe('Level:LoadResources', function()
				s_Sub:Unsubscribe()
				TerrainEditing:RevertAll()
				print('[terrain-exp] RevertAll at Level:LoadResources')
			end)
			return Reply({ armed = true })
		end

		if s_Verb == 'atload' then
			local x, z = tonumber(p_Args[2]), tonumber(p_Args[3])
			local r, d = tonumber(p_Args[4] or "12") or 12, tonumber(p_Args[5] or "3") or 3
			local s_Sub
			s_Sub = Events:Subscribe('Level:LoadResources', function()
				s_Sub:Unsubscribe()
				local s_Id = TerrainEditing:ApplyHeightEdit(x, z, r, d)
				print('[terrain-exp] atload edit id ' .. tostring(s_Id))
			end)
			return Reply({ armed = true })
		end

		if s_Verb == 'live' then
			local s_Probe, x, z = TerrainEdits:ProbeLive()
			local s_Status = TerrainEditManager:Status()
			return Reply({ live = TerrainEdits:IsLive(), frozen = TerrainEdits:IsFrozen(), probeNow = s_Probe, x = x, z = z,
				levelLoads = TerrainEdits.m_LevelLoads, count = TerrainEdits:Count(), projectCount = s_Status.projectCount,
				refused = s_Status.refused, boot = s_Status.boot, project = s_Status.project,
				foreignContent = TerrainEdits.m_ForeignContent, foreignTerrain = TerrainEdits.m_ForeignTerrains[1] })
		end

		if s_Verb == 'height' then
			local s_Out = {}

			for i = 2, #p_Args - 1, 2 do
				local x, z = tonumber(p_Args[i]), tonumber(p_Args[i + 1])

				if x == nil or z == nil then
					return Fail("height wants pairs of numbers: x z [x z ...]")
				end

				local y, s_Kind = TerrainEdits.SampleHeight(x, z)
				s_Out[#s_Out + 1] = { x = x, z = z, y = y, kind = s_Kind }
			end

			return Reply({ heights = s_Out })
		end

		local s_Strokes = {}

		for _, l_Stroke in ipairs(TerrainEdits:Strokes()) do
			local s_Dabs = TerrainEdits.DecodeDabs(l_Stroke.dabs) or {}
			s_Strokes[#s_Strokes + 1] = {
				id = l_Stroke.id, op = l_Stroke.op, author = l_Stroke.author, dabCount = #s_Dabs,
				dabs = s_Verb == 'full' and l_Stroke.dabs or nil,
			}
		end

		return Reply({ available = TerrainEdits:IsAvailable(), count = #s_Strokes, strokes = s_Strokes })
	end)

	-- The project the next server start loads with its first level (ProjectManager:ArmBootProject).
	--   mapeditor.boot                 -> { boot = {id, projectName, mapName} | null }
	--   mapeditor.boot <projectId>     arm it;  mapeditor.boot clear   disarm
	-- mapeditor.bundles [get]          -> BundleSync:Status() (manifest, applied, every client's match, level)
	-- mapeditor.bundles apply <json>   -> persist in the current project and reload as the editor does
	-- mapeditor.bundles check <json>   -> how many meshes the level would have with them, error when a client cannot
	--                                     hold that many (ext/Server/MeshBudget.lua) or a prepared copy of an
	--                                     expansion level is missing (ContentPacks:CheckCopies); nothing is applied
	-- mapeditor.bundles set <json>     -> apply a manifest to the running level and reload it, like the Bundle Manager's
	--                                     Apply with no project loaded (the project's own manifest is not changed)
	-- mapeditor.bundles clear          -> the same with no packs and no mounts: e.g. a control run of a level without
	--                                     its content pack, no restart needed
	self:Register("mapeditor.bundles", function(p_Self, p_Args)
		local s_Verb = p_Args[1] or 'get'

		if s_Verb == 'get' then
			return Reply(BundleSync:Status())
		end

		local s_Manifest

		if s_Verb == 'clear' then
			s_Manifest = { packs = {}, mounts = {} }
		elseif s_Verb == 'apply' then
			local ok, result = BundleSync:OnRequestApply(nil, table.concat(p_Args, ' ', 2))
			if not ok then return Fail(result or 'invalid bundle manifest') end
			return Reply({ applied = true, id = result })
		elseif s_Verb == 'check' then
			local s_Ok, s_Decoded = pcall(function() return json.decode(table.concat(p_Args, ' ', 2)) end)

			if not s_Ok or type(s_Decoded) ~= 'table' then
				return Fail('usage: mapeditor.bundles check {"packs":["RealityMod"],"mounts":[]}')
			end

			s_Manifest = BundleManager:Normalize(s_Decoded)
			return Reply({
				meshes = MeshBudget:Count(s_Manifest),
				error = ContentPacks:CheckCopies(SharedUtils:GetLevelName() or '', SharedUtils:GetCurrentGameMode() or '', s_Manifest)
					or MeshBudget:Check(s_Manifest)
			})
		elseif s_Verb == 'set' then
			local s_Ok, s_Decoded = pcall(function() return json.decode(table.concat(p_Args, ' ', 2)) end)

			if not s_Ok or type(s_Decoded) ~= 'table' then
				return Fail('usage: mapeditor.bundles set {"packs":["RealityMod"],"mounts":[]}')
			end

			s_Manifest = BundleManager:Normalize(s_Decoded)

			for _, l_Mount in ipairs(s_Manifest.mounts) do
				if not BundleSync:InCatalog(l_Mount) then
					return Fail("not in the catalog: " .. tostring(l_Mount.superBundle))
				end
			end
		else
			return Fail("usage: mapeditor.bundles [get | check <json> | set <json> | apply <json> | clear]")
		end

		BundleManager:SetManifest(s_Manifest)
		BundleSync:Broadcast()
		BundleSync:ReloadLevel()
		return Reply({ manifest = BundleManager:GetManifest(), reloading = SharedUtils:GetLevelName() })
	end)

	self:Register("mapeditor.boot", function(p_Self, p_Args)
		local s_Arg = p_Args[1]

		if s_Arg ~= nil then
			local s_Id = s_Arg ~= 'clear' and tonumber(s_Arg) or nil

			if s_Arg ~= 'clear' and s_Id == nil then
				return Fail("usage: mapeditor.boot [projectId|clear]")
			end

			local _, s_Err = ProjectManager:ArmBootProject(s_Id)

			if s_Err ~= nil then
				return Fail(s_Err)
			end

			TerrainEditManager:SendStatus(nil)
		end

		return Reply({ boot = ProjectManager:GetBootProject() or false })
	end)

	self:Register("mapeditor.serialize", function(p_Self, p_Args)
		local s_Guid = p_Args[1]
		local s_Offset = tonumber(p_Args[2] or "1") or 1

		if s_Guid == nil then
			return Fail("usage: mapeditor.serialize <guid> [offset]")
		end

		local s_Json = p_Self.m_SerializeCache[s_Guid]

		if s_Json == nil or s_Offset == 1 then
			local s_GO = GameObjectManager:GetGameObject(s_Guid:upper())

			if s_GO == nil then
				return Fail("no such object")
			end

			local s_Entry = GameObjectManager.m_InstanceClones[tostring(s_GO.guid)]
			local s_Partition = nil

			if s_Entry ~= nil and s_Entry.dc ~= nil then
				local s_Original = nil

				if s_Entry.originalRef ~= nil then
					pcall(function() s_Original = CtrRef(s_Entry.originalRef):Get() end)
				end

				local s_Name = "CustomBlueprints/" .. tostring(s_GO.guid):lower()

				if s_Original ~= nil then
					local s_Ok, s_Part = pcall(function()
						return PartitionSerializer:SerializeOverlayPartition(s_Entry.dc, s_Original, s_Name,
							s_Entry.originalRef.partitionGuid)
					end)
					s_Partition = s_Ok and s_Part or nil
				end

				if s_Partition == nil then
					local s_Ok, s_Part = pcall(function()
						return PartitionSerializer:SerializeCloneSubtree(s_Entry.dc, s_Name)
					end)
					s_Partition = s_Ok and s_Part or nil
				end
			else
				-- No clone: serialize the shared blueprint partition the object points at.
				local s_Ok, s_Part = pcall(function()
					return PartitionSerializer:SerializePartition(tostring(s_GO.blueprintCtrRef.partitionGuid),
						s_GO.blueprintCtrRef.name)
				end)
				s_Partition = s_Ok and s_Part or nil
			end

			if s_Partition == nil then
				return Fail("could not serialize")
			end

			local s_Ok, s_Enc = pcall(function() return json.encode(s_Partition) end)

			if not s_Ok then
				return Fail("encode: " .. tostring(s_Enc))
			end

			s_Json = s_Enc
			p_Self.m_SerializeCache[s_Guid] = s_Json
		end

		local s_Piece = string.sub(s_Json, s_Offset, s_Offset + SERIALIZE_CHUNK - 1)
		local s_Next = s_Offset + SERIALIZE_CHUNK

		if s_Next > #s_Json then
			s_Next = 0
			p_Self.m_SerializeCache[s_Guid] = nil
		end

		return { "OK", tostring(#s_Json), tostring(s_Next), s_Piece }
	end)

	-- Fixed probes (the VM has no load/loadstring, measured; a Lua-chunk command is not possible). Each answers one API question on the running server.
	--   mapeditor.probe globals                          which loaders exist
	--   mapeditor.probe knob <ME_CONFIG key> <value>     set a knob at runtime (true/false/number/string/nil)
	--   mapeditor.probe ctor <Type> [guid]               construct a container: guid / partition / readOnly
	--   mapeditor.probe partition <blueprintName>        the blueprint's partition and its object's components
	--   mapeditor.probe addinstance <Type> <guid> <bp>   construct + DatabasePartition:AddInstance into the bp's partition
	--   mapeditor.probe find <Type> [limit]              stock instances of a type with their fields (the control for ctor)
	--   mapeditor.probe entities <EntityType>            the engine's LIVE entities of a type, with their data guids
	--   mapeditor.probe owners <EntityType>              which GameObject owns each live entity of a type
	--   mapeditor.probe fire <EntityType> <id> <Event>   FireEvent on one live entity (cold-boot experiment)
	--   mapeditor.probe gedisable <EntityType> <id>      EditorEntity:Disable + :Enable on one live entity (the guarded path)
	--   mapeditor.probe destroyentity <EntityType> <id>  Destroy() one live entity (cold-boot experiment)
	--   mapeditor.probe clonecomp <objectGuid>           the per-instance clone's object.components, read through Lua
	--   mapeditor.probe runtime                          EBXManager's runtime guid bookkeeping + the add knobs
	self:Register("mapeditor.probe", function(p_Self, p_Args)
		local s_What = p_Args[1]

		local function BlueprintOf(p_Name)
			local s_DC = ResourceManager:SearchForDataContainer(tostring(p_Name))

			if s_DC == nil then
				error("no such blueprint: " .. tostring(p_Name))
			end

			return _G[s_DC.typeInfo.name](s_DC)
		end

		-- Every printable field of a container (own type and bases), as strings.
		local function Fields(p_DC)
			local s_Out = {}
			local s_Typed = _G[p_DC.typeInfo.name](p_DC)

			for _, l_Field in ipairs(getFields(p_DC.typeInfo)) do
				if l_Field.typeInfo ~= nil and (isPrintable(l_Field.typeInfo.name) or l_Field.typeInfo.enum) then
					local s_Name = firstToLower(l_Field.name)
					local s_Value = nil
					pcall(function() s_Value = s_Typed[s_Name] end)
					s_Out[s_Name] = tostring(s_Value)
				end
			end

			return s_Out
		end

		local function Describe(p_DC, p_WithFields)
			return {
				type = p_DC.typeInfo.name,
				instanceGuid = tostring(p_DC.instanceGuid),
				partition = p_DC.partition ~= nil and tostring(p_DC.partition.name) or nil,
				partitionGuid = tostring(p_DC.partitionGuid),
				isReadOnly = p_DC.isReadOnly,
				isLazyLoaded = p_DC.isLazyLoaded,
				fields = p_WithFields and Fields(p_DC) or nil,
			}
		end

		if s_What == "globals" then
			local s_Out = {}

			for _, l_Name in ipairs({ "load", "loadstring", "dofile", "require", "setfenv", "debug", "collectgarbage" }) do
				s_Out[l_Name] = rawget(_G, l_Name) ~= nil
			end

			return Reply(s_Out)
		elseif s_What == "knob" then
			local s_Key, s_Raw = p_Args[2], p_Args[3]

			if s_Key == nil then
				return Fail("usage: mapeditor.probe knob <key> <value>")
			end

			local s_Value = s_Raw

			if s_Raw == "true" then
				s_Value = true
			elseif s_Raw == "false" then
				s_Value = false
			elseif s_Raw == "nil" or s_Raw == nil then
				s_Value = nil
			elseif tonumber(s_Raw) ~= nil then
				s_Value = tonumber(s_Raw)
			end

			ME_CONFIG[s_Key] = s_Value

			return Reply({ key = s_Key, value = tostring(ME_CONFIG[s_Key]), valueType = type(ME_CONFIG[s_Key]) })
		elseif s_What == "ctor" then
			local s_Ctor = _G[tostring(p_Args[2])]

			if s_Ctor == nil then
				return Fail("unknown type " .. tostring(p_Args[2]))
			end

			local s_New = p_Args[3] ~= nil and s_Ctor(Guid(p_Args[3])) or s_Ctor()

			return Reply(Describe(s_New, true))
		elseif s_What == "find" then
			-- Stock instances of a type in the loaded partitions (PartitionSerializer's cache), with
			-- their fields: the control a constructed container is compared against.
			local s_Type = tostring(p_Args[2])
			local s_Limit = tonumber(p_Args[3] or "3") or 3
			local s_Out = {}

			for _, l_Partition in pairs(PartitionSerializer.m_Partitions or {}) do
				for _, l_Instance in pairs(l_Partition.instances) do
					if l_Instance.typeInfo.name == s_Type then
						s_Out[#s_Out + 1] = Describe(l_Instance, true)

						if #s_Out >= s_Limit then
							return Reply(s_Out)
						end
					end
				end
			end

			return Reply(s_Out)
		elseif s_What == "partition" then
			local s_BP = BlueprintOf(p_Args[2])
			local s_Partition = s_BP.partition
			local s_Object = _G[s_BP.object.typeInfo.name](s_BP.object)
			local s_Components = {}

			for i = 1, #s_Object.components do
				s_Components[#s_Components + 1] = Describe(s_Object.components[i])
			end

			return Reply({
				blueprint = Describe(s_BP),
				partitionName = s_Partition ~= nil and s_Partition.name or nil,
				instances = s_Partition ~= nil and #s_Partition.instances or nil,
				object = Describe(s_Object),
				components = s_Components,
			})
		elseif s_What == "addinstance" then
			local s_Ctor = _G[tostring(p_Args[2])]

			if s_Ctor == nil or p_Args[3] == nil or p_Args[4] == nil then
				return Fail("usage: mapeditor.probe addinstance <Type> <guid> <blueprintName>")
			end

			local s_BP = BlueprintOf(p_Args[4])
			local s_Partition = s_BP.partition
			local s_Before = #s_Partition.instances
			local s_New = s_Ctor(Guid(p_Args[3]))
			s_Partition:AddInstance(s_New)
			local s_Found = s_Partition:FindInstance(Guid(p_Args[3]))

			return Reply({
				before = s_Before,
				after = #s_Partition.instances,
				new = Describe(s_New),
				found = s_Found ~= nil and Describe(s_Found) or nil,
				viaResourceManager = ResourceManager:SearchForInstanceByGuid(Guid(p_Args[3])) ~= nil,
			})
		elseif s_What == "entities" then
			-- The LIVE entities of a type as the engine lists them (EntityManager:GetIterator), with
			-- the guid of the data each was built from: a EditorEntity wrapper whose entity is not in
			-- this list is stale, and touching it is a use-after-free.
			local s_Type = tostring(p_Args[2])
			local s_Out = {}
			local s_Iterator = EntityManager:GetIterator(s_Type)
			local s_Entity = s_Iterator:Next()

			while s_Entity ~= nil do
				local s_Row = { instanceId = s_Entity.instanceId, type = s_Entity.typeInfo.name }

				pcall(function()
					s_Row.dataGuid = tostring(s_Entity.data.instanceGuid)
					s_Row.dataType = s_Entity.data.typeInfo.name
				end)

				s_Out[#s_Out + 1] = s_Row
				s_Entity = s_Iterator:Next()
			end

			return Reply({ type = s_Type, count = #s_Out, entities = s_Out })
		elseif s_What == "fire" or s_What == "destroyentity" then
			-- Fire an event on (or Destroy) ONE live entity, picked by type and instanceId -- a cold
			-- boot experiment: a STOCK entity of the type is the control for a runtime-built one.
			--   mapeditor.probe fire <EntityType> <instanceId> <EventName>
			--   mapeditor.probe destroyentity <EntityType> <instanceId>
			local s_Type = tostring(p_Args[2])
			local s_Id = tonumber(p_Args[3])
			local s_Iterator = EntityManager:GetIterator(s_Type)
			local s_Entity = s_Iterator:Next()

			while s_Entity ~= nil and s_Entity.instanceId ~= s_Id do
				s_Entity = s_Iterator:Next()
			end

			if s_Entity == nil then
				return Fail("no live " .. s_Type .. " with instanceId " .. tostring(s_Id))
			end

			local s_DataGuid = nil
			pcall(function() s_DataGuid = tostring(s_Entity.data.instanceGuid) end)

			if s_What == "fire" then
				s_Entity:FireEvent(tostring(p_Args[4]))
			else
				s_Entity:Destroy()
			end

			return Reply({ done = s_What, type = s_Type, instanceId = s_Id, dataGuid = s_DataGuid, event = p_Args[4] })
		elseif s_What == "owners" then
			-- Which editor GameObject owns each live entity of a type (m_EntityOwners), and whether
			-- the owner's wrapper would reach it on a Disable/Delete: the question behind the
			-- Disable/Stop denylist (a vanilla object owning a CompareBoolEntity hides/deletes
			-- through EditorEntity:Disable).
			--   mapeditor.probe owners <EntityType>
			local s_Type = tostring(p_Args[2])
			local s_Out = {}
			local s_Iterator = EntityManager:GetIterator(s_Type)
			local s_Entity = s_Iterator:Next()

			while s_Entity ~= nil do
				local s_Row = { instanceId = s_Entity.instanceId }
				local s_Owner = GameObjectManager.m_EntityOwners[s_Entity.instanceId]

				if s_Owner ~= nil then
					s_Row.owner = tostring(s_Owner.guid)
					s_Row.ownerName = s_Owner.name
					s_Row.ownerOrigin = s_Owner.origin
					s_Row.wrapped = s_Owner.gameEntities ~= nil and s_Owner.gameEntities[s_Entity.instanceId] ~= nil
				end

				s_Out[#s_Out + 1] = s_Row
				s_Entity = s_Iterator:Next()
			end

			return Reply({ type = s_Type, count = #s_Out, entities = s_Out })
		elseif s_What == "gedisable" then
			-- Run the editor's OWN disable path (EditorEntity:Disable, then :Enable) against one live
			-- entity: the owner's wrapper when the editor has one, else a wrapper built here around
			-- the found entity. This is the guarded path; `probe fire <Type> <id> Disable` is the
			-- raw FireEvent control that kills the server on a CompareBoolEntity.
			--   mapeditor.probe gedisable <EntityType> <instanceId>
			local s_Type = tostring(p_Args[2])
			local s_Id = tonumber(p_Args[3])
			local s_Iterator = EntityManager:GetIterator(s_Type)
			local s_Entity = s_Iterator:Next()

			while s_Entity ~= nil and s_Entity.instanceId ~= s_Id do
				s_Entity = s_Iterator:Next()
			end

			if s_Entity == nil then
				return Fail("no live " .. s_Type .. " with instanceId " .. tostring(s_Id))
			end

			local s_Owner = GameObjectManager.m_EntityOwners[s_Id]
			local s_GE = s_Owner ~= nil and s_Owner.gameEntities ~= nil and s_Owner.gameEntities[s_Id] or nil
			local s_Source = 'owner'

			if s_GE == nil then
				s_GE = EditorEntity { entity = s_Entity, instanceId = s_Id, typeName = s_Entity.typeInfo.name }
				s_Source = 'built'
			end

			local s_Denied = s_GE:IsEventDenied()
			s_GE:Disable()
			s_GE:Enable()

			return Reply({ done = "gedisable", type = s_Type, instanceId = s_Id, wrapper = s_Source,
				denied = s_Denied, handleAlive = s_GE.entity ~= nil })
		elseif s_What == "clonecomp" then
			-- Read the per-instance clone's object.components through Lua (type, guid, fields): a
			-- container the engine freed under us reads as garbage or faults here.
			local s_GO = GameObjectManager:GetGameObject(tostring(p_Args[2]):upper())

			if s_GO == nil then
				return Fail("no such object")
			end

			local s_Clone = GameObjectManager:GetInstanceClone(s_GO.guid)

			if s_Clone == nil then
				return Fail("no clone")
			end

			local s_Root = _G[s_Clone.typeInfo.name](s_Clone)
			local s_Object = _G[s_Root.object.typeInfo.name](s_Root.object)
			local s_Out = {}

			for i = 1, #s_Object.components do
				local s_Row = { index = i }
				local s_Ok, s_Err = pcall(function()
					s_Row.described = Describe(s_Object.components[i], true)
				end)
				s_Row.ok = s_Ok
				s_Row.err = s_Ok and nil or tostring(s_Err)
				s_Out[#s_Out + 1] = s_Row
			end

			return Reply({ clone = tostring(s_Clone.instanceGuid), components = s_Out })
		elseif s_What == "runtime" then
			local s_Runtime = {}

			for l_Guid, _ in pairs(EBXManager.m_RuntimeGuids or {}) do
				s_Runtime[#s_Runtime + 1] = l_Guid
			end

			return Reply({
				runtime = s_Runtime,
				pinned = #(EBXManager.m_Pinned or {}),
				teardown = tostring(ME_CONFIG.COMPONENT_ADD_TEARDOWN),
				unrestricted = tostring(ME_CONFIG.COMPONENT_ADD_UNRESTRICTED),
			})
		-- What the join path (ServerTransactionManager:OnClientReady -> GameObjectManager:
		-- SendBlueprintLayerTo) sends a client that joins NOW: one MapEditor:BlueprintOverrides payload
		-- per blueprint with a non-empty layer. `joinlayer send <playerName>` performs the send to a
		-- connected player (the same function the handshake calls).
		elseif s_What == "joinlayer" then
			local s_Entries = GameObjectManager:BlueprintLayerForJoin()
			local s_Out = {}

			for _, l_Entry in ipairs(s_Entries) do
				local s_Paths = {}

				for l_Path, _ in pairs(l_Entry.overrides) do
					s_Paths[#s_Paths + 1] = tostring(l_Path)
				end

				table.sort(s_Paths)
				s_Out[#s_Out + 1] = { guid = l_Entry.guid, paths = s_Paths, payloadBytes = #json.encode(l_Entry) }
			end

			local s_Players = {}

			for _, l_Player in pairs(PlayerManager:GetPlayers() or {}) do
				s_Players[#s_Players + 1] = l_Player.name
			end

			local s_Sent = nil

			if p_Args[2] == "send" then
				local s_Player = p_Args[3] ~= nil and PlayerManager:GetPlayerByName(p_Args[3]) or nil

				if s_Player == nil then
					return Fail("joinlayer send: no connected player named " .. tostring(p_Args[3]))
				end

				s_Sent = GameObjectManager:SendBlueprintLayerTo(s_Player)
			end

			return Reply({ blueprints = #s_Out, entries = s_Out, players = s_Players, sent = s_Sent })
		-- Vanilla objects a clone respawn replaced (Apply on a blueprint the level instantiates), i.e.
		-- the ones RestoreReplacedVanilla can put back once the layer is empty.
		elseif s_What == "replaced" then
			local s_Out = {}

			for l_Guid, l_GO in pairs(GameObjectManager.m_ReplacedVanilla or {}) do
				local s_Current = GameObjectManager.m_GameObjects[l_Guid]
				s_Out[#s_Out + 1] = {
					guid = l_Guid, name = l_GO.name, vanillaDeleted = l_GO.isDeleted == true,
					currentOrigin = s_Current ~= nil and s_Current.origin or nil,
					currentIsVanilla = s_Current == l_GO,
				}
			end

			table.sort(s_Out, function(a, b) return a.guid < b.guid end)

			return Reply({ replaced = s_Out })
		-- Where the PHYSICS put each object whose name contains <substring> (default BMP2): the y of
		-- its first live spatial entity, keyed by the last 6 chars of the editor guid. Vehicles are
		-- server-simulated, so this is the honest "did it rise or fall" observable for the gravity
		-- e2e scripts (tools/e2e/apply_twice_e2e.py positions()). It replaces the client->server
		-- ProbePositions NetEvent round trip removed in 7df13798.
		-- A full Lua garbage collection, and the heap before/after (KB). Lets a scenario make "the
		-- clone of a deleted object has actually been freed" happen NOW instead of whenever the
		-- incremental collector gets to it.
		-- Has a RUNTIME clone leaked into the STOCK graph of a blueprint? Walks <blueprintName>'s shared
		-- object.components (and their components, 3 levels) and reports every container whose guid
		-- DataContainerExt:ShallowCopy recorded as a clone. A clone made from a container whose array
		-- was written in place would show up here.
		-- `bparrays <blueprintName>`: the STOCK blueprint's own arrays, its object guid and the object's
		-- components, read the way DataContainerExt:DeepCopy reads them. A count that changes between
		-- rounds of an edit loop is the stock graph being written; a garbage count is the corruption
		-- the vehicle edit soak dies on (2026-12-11).
		elseif s_What == "bparrays" then
			local s_BP = BlueprintOf(p_Args[2])
			local s_Cast = _G[s_BP.typeInfo.name](s_BP)
			local s_R = { bp = tostring(s_BP.instanceGuid) }

			for _, l_Name in ipairs({ 'propertyConnections', 'linkConnections', 'eventConnections' }) do
				local s_Ok, s_N = pcall(function() return #s_Cast[l_Name] end)
				s_R[l_Name] = s_Ok and s_N or ('err: ' .. tostring(s_N))
			end

			pcall(function()
				local s_Obj = _G[s_Cast.object.typeInfo.name](s_Cast.object)
				s_R.object = tostring(s_Obj.instanceGuid)
				s_R.components = #s_Obj.components
				local s_G = {}

				for i = 1, #s_Obj.components do
					s_G[#s_G + 1] = tostring(s_Obj.components[i].instanceGuid):sub(1, 8)
				end

				s_R.componentGuids = table.concat(s_G, ',')
			end)

			return Reply(s_R)
		-- `deepcopy <blueprintName> <n> <copy|set> <dotted.path> <Type> <value>`: what a per-instance
		-- edit does to the blueprint, n times, and NOTHING else -- no spawn, no delete, no registration.
		-- copy: CollectPathContainers + DataContainerExt:DeepCopy, then drop the clone.
		-- set:  as copy, then EBXManager:SetField on the clone (the edit itself).
		-- For bisecting the vehicle-edit server death of 2026-12-11.
		elseif s_What == "deepcopy" then
			local s_BP = BlueprintOf(p_Args[2])
			local s_N = tonumber(p_Args[3]) or 1
			local s_Mode = p_Args[4] or 'copy'
			local s_Parts = {}

			for l_Part in tostring(p_Args[5]):gmatch('[^%.]+') do
				s_Parts[#s_Parts + 1] = l_Part
			end

			local s_Value = p_Args[7]

			if p_Args[6] == 'Float32' then
				s_Value = tonumber(s_Value)
			elseif p_Args[6] == 'Boolean' then
				s_Value = s_Value == 'true'
			end

			local function Chain()
				local s_Node = { field = s_Parts[#s_Parts], type = p_Args[6], value = s_Value }

				for i = #s_Parts - 1, 1, -1 do
					s_Node = { field = s_Parts[i], value = s_Node }
				end

				return { field = 'object', type = 'GameObjectData', value = s_Node }
			end

			local s_Done, s_Guids = 0, 0

			for _ = 1, s_N do
				local s_Field = Chain()
				local s_PathGuids = { [tostring(s_BP.instanceGuid)] = GenerateGuid() }
				local s_Found = {}
				EBXManager:CollectPathContainers(s_BP, s_Field, s_Found)

				for l_Guid, _ in pairs(s_Found) do
					s_PathGuids[l_Guid] = s_PathGuids[l_Guid] or GenerateGuid()
				end

				s_Guids = GetLength(s_PathGuids)
				local s_Clone = g_DataContainerExt:DeepCopy(s_BP, s_PathGuids)

				if s_Mode == 'set' then
					EBXManager:SetField(s_Clone, s_Field, '')
				end

				s_Clone = nil
				s_Done = s_Done + 1
			end

			return Reply({ done = s_Done, pathGuids = s_Guids })
		elseif s_What == "stockleak" then
			local s_BP = BlueprintOf(p_Args[2])
			local s_Leaks, s_Seen = {}, 0

			local function Walk(p_Dc, p_Path, p_Depth)
				if p_Dc == nil or p_Depth > 3 then
					return
				end

				local s_Guid = tostring(p_Dc.instanceGuid):upper()
				s_Seen = s_Seen + 1

				if g_RuntimeCloneGuids ~= nil and g_RuntimeCloneGuids[s_Guid] then
					s_Leaks[#s_Leaks + 1] = { path = p_Path, guid = s_Guid, type = p_Dc.typeInfo.name }
				end

				local s_Cast = _G[p_Dc.typeInfo.name](p_Dc)
				local s_Components = nil
				pcall(function() s_Components = s_Cast.components end)

				if s_Components ~= nil then
					for i = 1, #s_Components do
						Walk(s_Components[i], p_Path .. '.components.' .. i, p_Depth + 1)
					end
				end
			end

			local s_Object = s_BP.object
			Walk(s_BP, 'blueprint', 0)
			Walk(s_Object, 'object', 0)

			return Reply({ seen = s_Seen, leaks = s_Leaks })
		-- Serialize a blueprint's STOCK partition the way the inspector's request does
		-- (PartitionSerializer:SerializePartition), optionally json.encode it, and report sizes only.
		-- `serpart <blueprintName> [json]`. For bisecting the heap corruption of 2026-12-10.
		elseif s_What == "serpart" then
			local s_BP = BlueprintOf(p_Args[2])
			local s_Part = PartitionSerializer:SerializePartition(tostring(s_BP.partitionGuid), tostring(p_Args[2]))
			local s_Bytes = nil

			if p_Args[3] == "json" and s_Part ~= nil then
				s_Bytes = #json.encode(s_Part)
			end

			return Reply({ instances = s_Part ~= nil and #s_Part["$instances"] or -1, bytes = s_Bytes })
		-- `deploy <playerName> [x y z]`: give a joined player a soldier, the way the DEPLOY button would,
		-- so the editor's freecam opens (UIManager:EnableFreeCam refuses without a live soldier) and
		-- the world is rendered for a screenshot. The deploy screen is native UI that CDP cannot
		-- click. Queued and run on the next Engine:Update (Admin/Mods/Dust2Probe's sequence: an
		-- EntryInput kept referenced, a kit, an appearance, SpawnSoldierAt before AttachSoldier).
		-- Refused for a player on no team: CreateSoldier on a TeamNeutral player exits the server
		-- (measured in the dust2 port).
		elseif s_What == "deploy" then
			local s_Player = nil

			if p_Args[2] == '*' then
				s_Player = PlayerManager:GetPlayers()[1]          -- the (only) joined player
			else
				s_Player = PlayerManager:GetPlayerByName(tostring(p_Args[2]))
			end

			if s_Player == nil then
				return Fail("no such player")
			end

			if s_Player.teamId == TeamId.TeamNeutral then
				return Fail("player is on no team")
			end

			local s_At = Vec3(tonumber(p_Args[3]) or 0.0, tonumber(p_Args[4]) or 85.0, tonumber(p_Args[5]) or 0.0)
			p_Self.m_DeployQueue = p_Self.m_DeployQueue or {}
			p_Self.m_DeployQueue[#p_Self.m_DeployQueue + 1] = { name = s_Player.name, at = s_At }
			p_Self:EnsureDeployPump()

			return Reply({ queued = s_Player.name, team = tostring(s_Player.teamId),
				hasSoldier = s_Player.soldier ~= nil })
		-- `bigreply <n>`: an RCON reply carrying n characters (bisects the RCON transport itself).
		elseif s_What == "bigreply" then
			return { "OK", string.rep("x", tonumber(p_Args[2]) or 3000) }
		-- `dump <blueprintName|asset:Name> [memberIndex]`: EVERY field of a blueprint (or of its
		-- objects[memberIndex]), references included (type of the target, or nil), arrays as counts.
		-- The control for an asset: dump a stock SpatialPrefabBlueprint next to it.
		elseif s_What == "dump" then
			local s_DC

			if tostring(p_Args[2]):sub(1, 6) == 'asset:' then
				s_DC = AssetFactory:Materialize(AssetFactory:GetRecipe(tostring(p_Args[2]):sub(7)))
			else
				s_DC = BlueprintOf(p_Args[2])
			end

			s_DC = _G[s_DC.typeInfo.name](s_DC)

			if p_Args[3] ~= nil then
				local s_Member = s_DC.objects[tonumber(p_Args[3])]
				s_DC = _G[s_Member.typeInfo.name](s_Member)
			end

			local s_Out = { type = s_DC.typeInfo.name, guid = tostring(s_DC.instanceGuid),
				partitionGuid = tostring(s_DC.partitionGuid), fields = {} }

			for _, l_Field in ipairs(getFields(s_DC.typeInfo)) do
				local s_Name = firstToLower(l_Field.name)
				local s_Row = nil

				pcall(function()
					local s_Value = s_DC[s_Name]
					local s_Type = l_Field.typeInfo ~= nil and l_Field.typeInfo.name or '?'

					if l_Field.typeInfo ~= nil and l_Field.typeInfo.array then
						s_Row = s_Type .. '[' .. tostring(s_Value ~= nil and #s_Value or 'nil') .. ']'
					elseif l_Field.typeInfo ~= nil and (isPrintable(s_Type) or l_Field.typeInfo.enum) then
						s_Row = tostring(s_Value)
					elseif s_Value == nil then
						s_Row = 'nil (' .. s_Type .. ')'
					elseif type(s_Value) == 'userdata' and s_Value.typeInfo ~= nil and s_Value.instanceGuid ~= nil then
						s_Row = 'ref ' .. s_Value.typeInfo.name .. ' ' .. tostring(s_Value.instanceGuid)
					else
						s_Row = 'struct ' .. s_Type
					end
				end)

				s_Out.fields[s_Name] = s_Row or 'unreadable'
			end

			return Reply(s_Out)
		elseif s_What == "gc" then
			local s_Before = collectgarbage("count")
			collectgarbage("collect")
			return Reply({ beforeKb = math.floor(s_Before), afterKb = math.floor(collectgarbage("count")) })
		elseif s_What == "positions" then
			local s_Needle = tostring(p_Args[2] or "BMP2")
			local s_Out = {}

			for l_Guid, l_Object in pairs(GameObjectManager.m_GameObjects or {}) do
				if l_Object ~= nil and l_Object.gameEntities ~= nil and l_Object.name ~= nil and
					string.find(tostring(l_Object.name), s_Needle, 1, true) ~= nil then
					for _, l_GE in pairs(l_Object.gameEntities) do
						if l_GE.entity ~= nil and l_GE.isSpatial then
							local s_Ok, s_Y = pcall(function()
								return SpatialEntity(l_GE.entity).transform.trans.y
							end)

							if s_Ok and s_Y ~= nil then
								s_Out[tostring(l_Guid):sub(-6)] = math.floor(s_Y * 100) / 100
								break
							end
						end
					end
				end
			end

			return Reply(s_Out)
		end

		return Fail("unknown probe " .. tostring(s_What))
	end)
end

--- Engine:Update pump for `probe deploy` (subscribed on first use only).
function DevHarness:EnsureDeployPump()
	if self.m_DeploySub ~= nil then
		return
	end

	self.m_DeployInputs = {}
	self.m_DeploySub = Events:Subscribe('Engine:Update', function()
		local s_Job = self.m_DeployQueue ~= nil and table.remove(self.m_DeployQueue, 1) or nil

		if s_Job == nil then
			return
		end

		local s_Ok, s_Err = pcall(function()
			local s_Player = PlayerManager:GetPlayerByName(s_Job.name)

			if s_Player == nil or s_Player.teamId == TeamId.TeamNeutral then
				print('[DevHarness] deploy: ' .. tostring(s_Job.name) .. ' gone or on no team')
				return
			end

			local s_Input = EntryInput()
			s_Input.deltaTime = 1.0 / SharedUtils:GetTickrate()
			s_Input.flags = EntryInputFlags.AuthoritativeAiming
			s_Player.input = s_Input
			self.m_DeployInputs[s_Player.id] = s_Input -- a collected input takes the soldier with it

			if s_Player.selectedKit == nil then
				s_Player.selectedKit = ResourceManager:SearchForDataContainer('Characters/Soldiers/MpSoldier')
			end

			if s_Player.soldier ~= nil then
				print('[DevHarness] deploy: ' .. tostring(s_Job.name) .. ' already has a soldier')
				return
			end

			local s_Team = s_Player.teamId == TeamId.Team2 and 'Ru' or 'Us'
			local s_Appearance = nil

			for _, l_Path in ipairs({
				'Persistence/Unlocks/Soldiers/Visual/MP/' .. s_Team .. '/MP_' .. s_Team:upper() .. '_Assault_Appearance01',
				'Persistence/Unlocks/Soldiers/Visual/MP/Us/MP_US_Assault_Appearance01' }) do
				if s_Appearance == nil then
					pcall(function() s_Appearance = ResourceManager:SearchForDataContainer(l_Path) end)
				end
			end

			if s_Appearance ~= nil then
				s_Player:SelectUnlockAssets(s_Player.selectedKit, { s_Appearance })
			end

			local s_Transform = LinearTransform()
			s_Transform.trans = s_Job.at
			local s_Soldier = s_Player:CreateSoldier(s_Player.selectedKit, s_Transform)

			if s_Soldier == nil then
				print('[DevHarness] deploy: CreateSoldier returned nothing')
				return
			end

			s_Player:SpawnSoldierAt(s_Soldier, s_Transform, CharacterPoseType.CharacterPoseType_Stand)
			s_Player:AttachSoldier(s_Soldier)
			print(string.format('[DevHarness] deploy: spawned %s at (%.1f,%.1f,%.1f)', s_Player.name,
				s_Job.at.x, s_Job.at.y, s_Job.at.z))
		end)

		if not s_Ok then
			print('[DevHarness] deploy failed: ' .. tostring(s_Err))
		end
	end)
end

DevHarness = DevHarness()

return DevHarness
