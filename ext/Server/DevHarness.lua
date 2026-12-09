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
---  mapeditor.projects                   project headers
---  mapeditor.serialize <guid> [offset]  the object's clone/overlay partition JSON, 3000 chars a call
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
			queue = #(ServerTransactionManager.m_Queue or {}),
			transactions = #(ServerTransactionManager.m_Transactions or {}),
			errorsTotal = p_Self.m_ErrorTotal,
			map = ProjectManager.m_MapName,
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

		for _, l_GE in pairs(s_GO.gameEntities or {}) do
			s_Types[#s_Types + 1] = tostring(l_GE.typeName)
		end

		table.sort(s_Types)
		s_Summary.entityTypes = s_Types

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

		ProjectManager:OnRequestProjectSave(nil, { projectName = s_Name })

		return Reply({ saved = s_Name })
	end)

	self:Register("mapeditor.projects", function()
		return Reply(DataBaseManager:GetProjectHeaders() or {})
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
end

DevHarness = DevHarness()

return DevHarness
