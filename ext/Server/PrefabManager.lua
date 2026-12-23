---@class PrefabManager
---Editor-level prefabs: a named, versioned set of objects (blueprint refs, variations, transforms
---relative to a pivot, per-instance EBX overrides) stored in mod.db, placed as a tagged group,
---updated from a placed instance, reverted to the definition.
---
---What a prefab is here, precisely: the ROOT objects of a selection (each with the whole subtree
---its blueprint builds), with their world transforms expressed relative to the first member
---(the pivot). Placing one spawns every member through the ordinary SpawnGameObjectCommand path
---(so both realms and every client get it the usual way), each member tagged
---`prefab = { name, instanceId, member, version }`. The tag travels in the transfer data and in the
---project save, so an instance survives save/load and the editor can find its members again.
---
---Nothing here touches engine blueprints: a prefab is editor data, which is what makes it safe to
---create, edit, place and delete at runtime for any object type the editor can already spawn.
PrefabManager = class 'PrefabManager'

local m_Logger = Logger("PrefabManager", false)
local SaveConverter = require "SaveConverter"

local TABLE = "prefabs"

local function Vec3Table(p_Vec)
	return { x = p_Vec.x, y = p_Vec.y, z = p_Vec.z }
end

local function TransformToTable(p_LT)
	return {
		left = Vec3Table(p_LT.left), up = Vec3Table(p_LT.up),
		forward = Vec3Table(p_LT.forward), trans = Vec3Table(p_LT.trans),
	}
end

local function TableToTransform(p_T)
	return LinearTransform(
		Vec3(p_T.left.x, p_T.left.y, p_T.left.z),
		Vec3(p_T.up.x, p_T.up.y, p_T.up.z),
		Vec3(p_T.forward.x, p_T.forward.y, p_T.forward.z),
		Vec3(p_T.trans.x, p_T.trans.y, p_T.trans.z))
end

function PrefabManager:__init()
	self:CreateTable()
	self:RegisterEvents()
end

function PrefabManager:RegisterEvents()
	NetEvents:Subscribe('PrefabManager:Save', self, self.OnSave)
	NetEvents:Subscribe('PrefabManager:List', self, self.OnList)
	NetEvents:Subscribe('PrefabManager:Place', self, self.OnPlace)
	NetEvents:Subscribe('PrefabManager:Update', self, self.OnUpdate)
	NetEvents:Subscribe('PrefabManager:Revert', self, self.OnRevert)
	NetEvents:Subscribe('PrefabManager:Delete', self, self.OnDelete)
	NetEvents:Subscribe('PrefabManager:Get', self, self.OnGet)
	NetEvents:Subscribe('PrefabManager:ApplyMember', self, self.OnApplyMember)
	NetEvents:Subscribe('PrefabManager:ResetMember', self, self.OnResetMember)
	NetEvents:Subscribe('PrefabManager:AddMembers', self, self.OnAddMembers)
	NetEvents:Subscribe('PrefabManager:RemoveMembers', self, self.OnRemoveMembers)
end

function PrefabManager:CreateTable()
	-- Lazy and idempotent: called before every access, not only at init. At init the create ran
	-- but the first Store reported "no such table: prefabs" -- whatever the connection state at
	-- extension load is, a CREATE IF NOT EXISTS right before the write costs nothing.
	if self.m_TableReady then
		return true
	end

	-- SQL:Open() returns false when the connection is ALREADY open (DataBaseManager opened it at
	-- its init and never closes), with a stale error string ("no more rows available"). So its
	-- result says nothing useful here: open if we can, and let the CREATE + the sqlite_master check
	-- below be the verdict.
	pcall(function() SQL:Open() end)

	local s_Query = [[
		CREATE TABLE IF NOT EXISTS ]] .. TABLE .. [[ (
			id INTEGER PRIMARY KEY AUTOINCREMENT,
			name TEXT UNIQUE,
			version INTEGER,
			timestamp INTEGER,
			data TEXT
		);
	]]

	if not SQL:Query(s_Query) then
		m_Logger:Error('Failed to create the prefab table: ' .. tostring(SQL:Error()))
		return false
	end

	-- Verify rather than assume: a CREATE that "succeeds" on a connection that is not the one later
	-- queries use is exactly the failure seen at init.
	local s_Check = SQL:Query("SELECT name FROM sqlite_master WHERE type='table' AND name='" .. TABLE .. "'")

	if not s_Check or s_Check[1] == nil then
		m_Logger:Error('Prefab table still missing after CREATE (' .. tostring(SQL:Error()) .. ')')
		return false
	end

	self.m_TableReady = true

	return true
end

-- ---------------------------------------------------------------------------------------------
-- Storage

---@return table|nil { id, name, version, timestamp, data = decoded }
function PrefabManager:Get(p_Name)
	self:CreateTable()
	local s_Rows = SQL:Query('SELECT * FROM ' .. TABLE .. ' WHERE name = ? LIMIT 1', p_Name)

	if not s_Rows or s_Rows[1] == nil then
		return nil
	end

	local s_Row = s_Rows[1]
	local s_Ok, s_Data = pcall(function() return json.decode(s_Row.data) end)

	if not s_Ok or type(s_Data) ~= 'table' then
		m_Logger:Error('Prefab ' .. tostring(p_Name) .. ' has unreadable data')
		return nil
	end

	return { id = s_Row.id, name = s_Row.name, version = s_Row.version, timestamp = s_Row.timestamp,
		data = SaveConverter.Prefab(s_Data, s_Row.name) }
end

---Headers only (no member data): what a browser lists.
function PrefabManager:List()
	self:CreateTable()
	local s_Rows = SQL:Query('SELECT id, name, version, timestamp, data FROM ' .. TABLE .. ' ORDER BY name')
	local s_Out = {}

	for _, l_Row in pairs(s_Rows or {}) do
		local s_Members = 0
		local s_Ok, s_Data = pcall(function() return json.decode(l_Row.data) end)

		if s_Ok and type(s_Data) == 'table' and type(s_Data.members) == 'table' then
			s_Members = #s_Data.members
		end

		s_Out[#s_Out + 1] = { id = l_Row.id, name = l_Row.name, version = l_Row.version,
			timestamp = l_Row.timestamp, members = s_Members }
	end

	return s_Out
end

function PrefabManager:Store(p_Name, p_Data, p_Version)
	if not self:CreateTable() then
		return false
	end

	local s_Json = json.encode(p_Data)
	local s_Query = 'INSERT OR REPLACE INTO ' .. TABLE .. ' (name, version, timestamp, data) VALUES (?, ?, ?, ?)'

	if not SQL:Query(s_Query, p_Name, p_Version, SharedUtils:GetTimeMS(), s_Json) then
		m_Logger:Error('Failed to store prefab ' .. tostring(p_Name) .. ': ' .. SQL:Error())
		return false
	end

	return true
end

---Remove prefab `p_Name` from the library. Its placements stay in the level as plain objects: their
---tags go too, so a later prefab with the same name cannot claim them.
---@return boolean ok, string|nil err
function PrefabManager:Delete(p_Name)
	self:CreateTable()

	if not SQL:Query('DELETE FROM ' .. TABLE .. ' WHERE name = ?', p_Name) then
		return false, 'database write failed'
	end

	local s_Untagged = {}

	-- Deleted objects too: an undo brings them back with whatever tag they still carry.
	for _, l_GO in pairs(GameObjectManager.m_GameObjects) do
		if l_GO ~= nil and type(l_GO.prefab) == 'table' and l_GO.prefab.name == p_Name then
			l_GO.prefab = nil
			s_Untagged[#s_Untagged + 1] = l_GO
		end
	end

	self:BroadcastTags(s_Untagged)
	self:Broadcast()

	return true
end

function PrefabManager:Broadcast()
	NetEvents:BroadcastLocal('MapEditorClient:ReceivePrefabs', self:List())
end

---Send the clients the current prefab tags of these objects (the tag lives on the server's GameObject). Every tag
---change comes through here. A tag is saved with the project but changes outside transactions, so it counts as a
---project edit for Test Build. A project load restores tags through here too, before BuildTest:ProjectLoaded.
function PrefabManager:BroadcastTags(p_GameObjects)
	local s_Tags = {}

	for _, l_GO in ipairs(p_GameObjects) do
		s_Tags[#s_Tags + 1] = { guid = tostring(l_GO.guid), prefab = l_GO.prefab }
	end

	if #s_Tags > 0 then
		BuildTest:Changed()
		NetEvents:BroadcastLocal('MapEditorClient:PrefabTags', s_Tags)
	end
end

-- ---------------------------------------------------------------------------------------------
-- Definition from live objects

---Build a definition from the given editor objects. The first object is the pivot.
---@return table|nil data, string|nil err
function PrefabManager:Capture(p_Guids)
	local s_Objects = {}

	for _, l_Guid in ipairs(p_Guids or {}) do
		local s_GO = GameObjectManager:GetGameObject(tostring(l_Guid):upper())

		if s_GO == nil or s_GO.isDeleted then
			return nil, 'no such object: ' .. tostring(l_Guid)
		end

		if s_GO.blueprintCtrRef == nil or s_GO.transform == nil then
			return nil, 'object has no blueprint/transform: ' .. tostring(l_Guid)
		end

		s_Objects[#s_Objects + 1] = s_GO
	end

	if #s_Objects == 0 then
		return nil, 'nothing selected'
	end

	local s_Pivot = s_Objects[1].transform
	local s_Members = {}

	for i, l_GO in ipairs(s_Objects) do
		local s_Local = ToLocal(l_GO.transform, s_Pivot)

		s_Members[#s_Members + 1] = {
			member = i,
			name = l_GO.name,
			blueprintCtrRef = l_GO.blueprintCtrRef:GetTable(),
			variation = l_GO.variation or 0,
			localTransform = TransformToTable(s_Local),
			overrides = l_GO.overrides or {},
			isEnabled = l_GO.isEnabled ~= false,
		}
	end

	return { members = s_Members }
end

---Every live object tagged with this instance id, ordered by member index.
function PrefabManager:InstanceMembers(p_InstanceId)
	local s_Out = {}

	for _, l_GO in pairs(GameObjectManager.m_GameObjects) do
		if l_GO ~= nil and not l_GO.isDeleted and type(l_GO.prefab) == 'table' and
			tostring(l_GO.prefab.instanceId) == tostring(p_InstanceId) then
			s_Out[#s_Out + 1] = l_GO
		end
	end

	table.sort(s_Out, function(a, b) return (a.prefab.member or 0) < (b.prefab.member or 0) end)

	return s_Out
end

---Every instance id of a prefab currently placed.
function PrefabManager:InstancesOf(p_Name)
	local s_Ids = {}

	for _, l_GO in pairs(GameObjectManager.m_GameObjects) do
		if l_GO ~= nil and not l_GO.isDeleted and type(l_GO.prefab) == 'table' and l_GO.prefab.name == p_Name then
			s_Ids[tostring(l_GO.prefab.instanceId)] = true
		end
	end

	local s_Out = {}

	for l_Id, _ in pairs(s_Ids) do
		s_Out[#s_Out + 1] = l_Id
	end

	table.sort(s_Out)

	return s_Out
end

-- ---------------------------------------------------------------------------------------------
-- Operations

---Save the given objects as prefab `p_Name` (new, or a new version of an existing one).
---Objects that belong to a use leave it only when `p_MoveFromUses` confirms the move.
---@return boolean ok, string|number result (error text or the new version)
function PrefabManager:Save(p_Name, p_Guids, p_MoveFromUses)
	if type(p_Name) ~= 'string' or p_Name == '' then
		return false, 'a prefab needs a name'
	end

	if not p_MoveFromUses then
		for _, l_Guid in ipairs(p_Guids or {}) do
			local s_GO = GameObjectManager:GetGameObject(tostring(l_Guid):upper())

			if s_GO ~= nil and type(s_GO.prefab) == 'table' then
				return false, tostring(s_GO.name) .. ' belongs to a use of ' .. tostring(s_GO.prefab.name) ..
					'. Confirm moving it into the new prefab'
			end
		end
	end

	local s_Data, s_Err = self:Capture(p_Guids)

	if s_Data == nil then
		return false, s_Err
	end

	local s_Existing = self:Get(p_Name)
	local s_Version = (s_Existing ~= nil and (s_Existing.version or 0) or 0) + 1

	if not self:Store(p_Name, s_Data, s_Version) then
		return false, 'database write failed'
	end

	-- The objects it was captured from ARE an instance of it from now on (member 1 is the pivot),
	-- so Update/Revert work on them without placing a copy first.
	local s_InstanceId = tostring(GenerateCustomGuid())
	local s_Tagged = {}

	for i, l_Guid in ipairs(p_Guids) do
		local s_GO = GameObjectManager:GetGameObject(tostring(l_Guid):upper())

		if s_GO ~= nil then
			s_GO.prefab = { name = p_Name, instanceId = s_InstanceId, member = i, version = s_Version }
			s_Tagged[#s_Tagged + 1] = s_GO
		end
	end

	-- The tags only existed on the SERVER: the clients' GameObjects (and so the WebUI) never learned
	-- that the source objects became an instance, so selecting them offered no Update/Revert until a
	-- reload (measured 2026-12-10, tools/e2e/client_prefab_e2e.py). Placements carry their tag in the
	-- spawn transfer data; the source objects get it here.
	self:BroadcastTags(s_Tagged)
	self:Broadcast()
	m_Logger:Write('Saved prefab ' .. p_Name .. ' v' .. s_Version .. ' (' .. #s_Data.members .. ' members)')

	return true, s_Version, s_InstanceId
end

---The spawn command for one definition member of an instance whose pivot is at `p_Pivot`.
local function MemberSpawnCommand(p_Prefab, p_Member, p_Pivot, p_InstanceId, p_Sender)
	return {
		type = CommandActionType.SpawnGameObjectCommand,
		sender = p_Sender or 'prefab',
		gameObjectTransferData = {
			guid = tostring(GenerateCustomGuid()),
			name = p_Member.name,
			blueprintCtrRef = p_Member.blueprintCtrRef,
			parentData = GameObjectParentData:GetRootParentData(),
			transform = ToWorld(TableToTransform(p_Member.localTransform), p_Pivot),
			variation = p_Member.variation or 0,
			isDeleted = false,
			isEnabled = p_Member.isEnabled ~= false,
			overrides = p_Member.overrides,
			prefab = { name = p_Prefab.name, instanceId = p_InstanceId, member = p_Member.member, version = p_Prefab.version },
		},
	}
end

---Spawn an instance of prefab `p_Name` with its pivot at `p_Transform`.
---@return boolean ok, string result (error text or the instance id), table|nil guids
function PrefabManager:Place(p_Name, p_Transform, p_InstanceId, p_Sender)
	local s_Prefab = self:Get(p_Name)

	if s_Prefab == nil then
		return false, 'no such prefab: ' .. tostring(p_Name)
	end

	if type(p_Transform) == 'table' then
		p_Transform = TableToTransform(p_Transform)
	end

	if p_Transform == nil then
		return false, 'a place transform is required'
	end

	local s_InstanceId = p_InstanceId or tostring(GenerateCustomGuid())
	local s_Commands = {}
	local s_Guids = {}

	for _, l_Member in ipairs(s_Prefab.data.members or {}) do
		local s_Command = MemberSpawnCommand(s_Prefab, l_Member, p_Transform, s_InstanceId, p_Sender)

		s_Guids[#s_Guids + 1] = s_Command.gameObjectTransferData.guid
		s_Commands[#s_Commands + 1] = s_Command
	end

	ServerTransactionManager:QueueCommands(s_Commands)
	m_Logger:Write('Placing prefab ' .. p_Name .. ' v' .. tostring(s_Prefab.version) .. ' as ' .. s_InstanceId ..
		' (' .. #s_Commands .. ' members)')

	return true, s_InstanceId, s_Guids
end

local function SameValue(p_A, p_B)
	if type(p_A) == 'number' and type(p_B) == 'number' then
		-- Stored values went through JSON once.
		return math.abs(p_A - p_B) <= 1e-5 * math.max(1, math.abs(p_A), math.abs(p_B))
	end

	if type(p_A) ~= 'table' or type(p_B) ~= 'table' then
		return p_A == p_B
	end

	for l_Key, l_Value in pairs(p_A) do
		if not SameValue(l_Value, p_B[l_Key]) then
			return false
		end
	end

	for l_Key, _ in pairs(p_B) do
		if p_A[l_Key] == nil then
			return false
		end
	end

	return true
end

local function SameTransform(p_A, p_B)
	for _, l_Axis in ipairs({ 'left', 'up', 'forward', 'trans' }) do
		for _, l_Component in ipairs({ 'x', 'y', 'z' }) do
			if math.abs(p_A[l_Axis][l_Component] - p_B[l_Axis][l_Component]) >= 0.001 then
				return false
			end
		end
	end

	return true
end

local function SameBlueprint(p_A, p_B)
	return tostring(p_A.partitionGuid):upper() == tostring(p_B.partitionGuid):upper() and
		tostring(p_A.instanceGuid):upper() == tostring(p_B.instanceGuid):upper()
end

---Why placement `p_InstanceId` differs from definition `p_Prefab`, or nil when it matches it exactly.
---@return string|nil
function PrefabManager:PlacementDifference(p_InstanceId, p_Prefab)
	local s_Members = self:InstanceMembers(p_InstanceId)

	if #s_Members == 0 then
		return 'no live members'
	end

	if s_Members[1].prefab.name ~= p_Prefab.name then
		return 'a use of ' .. tostring(s_Members[1].prefab.name)
	end

	local s_Stored = {}

	for _, l_Member in ipairs(p_Prefab.data.members or {}) do
		s_Stored[l_Member.member] = l_Member
	end

	local s_Seen = {}
	local s_Guids = {}

	for _, l_GO in ipairs(s_Members) do
		local s_Index = l_GO.prefab.member

		if l_GO.prefab.version ~= p_Prefab.version then
			return 'uses v' .. tostring(l_GO.prefab.version)
		end

		if s_Seen[s_Index] then
			return 'member ' .. tostring(s_Index) .. ' occurs twice'
		end

		if s_Stored[s_Index] == nil then
			return 'member ' .. tostring(s_Index) .. ' was added'
		end

		s_Seen[s_Index] = true
		s_Guids[#s_Guids + 1] = tostring(l_GO.guid)
	end

	for l_Index, _ in pairs(s_Stored) do
		if not s_Seen[l_Index] then
			return 'member ' .. tostring(l_Index) .. ' was deleted'
		end
	end

	if s_Members[1].prefab.member ~= 1 then
		return 'the pivot member was deleted'
	end

	local s_Data, s_Err = self:Capture(s_Guids)

	if s_Data == nil then
		return s_Err
	end

	for i, l_Live in ipairs(s_Data.members) do
		local s_Index = s_Members[i].prefab.member
		local s_Member = s_Stored[s_Index]
		local s_Label = 'member ' .. tostring(s_Index)

		if l_Live.name ~= s_Member.name then
			return s_Label .. ' was renamed'
		end

		if not SameBlueprint(l_Live.blueprintCtrRef, s_Member.blueprintCtrRef) then
			return s_Label .. ' has another blueprint'
		end

		if not SameTransform(l_Live.localTransform, s_Member.localTransform) then
			return s_Label .. ' was moved'
		end

		if (l_Live.variation or 0) ~= (s_Member.variation or 0) then
			return s_Label .. ' has another variation'
		end

		if l_Live.isEnabled ~= (s_Member.isEnabled ~= false) then
			return s_Label .. ' was ' .. (l_Live.isEnabled and 'enabled' or 'disabled')
		end

		if not SameValue(l_Live.overrides or {}, s_Member.overrides or {}) then
			return s_Label .. ' has other overrides'
		end
	end

	return nil
end

---The requested uses that still match `p_Base`, the definition before this write. The applied use
---itself and every use that differs are skipped, each with its reason.
---@return table unchanged instance ids, table skipped reasons
function PrefabManager:UnchangedUses(p_Base, p_InstanceIds, p_AppliedInstanceId)
	local s_Unchanged = {}
	local s_Skipped = {}
	local s_Done = { [tostring(p_AppliedInstanceId)] = true }

	for _, l_Id in ipairs(p_InstanceIds or {}) do
		local s_Id = tostring(l_Id)

		-- Reverting one use twice would queue its deletes twice and place two copies.
		if not s_Done[s_Id] then
			s_Done[s_Id] = true

			local s_Reason = p_Base == nil and 'the prefab was not in the library' or
				self:PlacementDifference(s_Id, p_Base)

			if s_Reason == nil then
				s_Unchanged[#s_Unchanged + 1] = s_Id
			else
				s_Skipped[#s_Skipped + 1] = s_Reason
			end
		end
	end

	return s_Unchanged, s_Skipped
end

---Rebuild the given uses from the library's current definition (same instance ids) and say what
---happened, or nil when no other use was requested.
---@return string|nil note
function PrefabManager:UpdateUses(p_InstanceIds, p_Skipped, p_Sender)
	local s_Updated = 0

	for _, l_Id in ipairs(p_InstanceIds) do
		local s_Ok, s_Result = self:Revert(l_Id, p_Sender)

		if s_Ok then
			s_Updated = s_Updated + 1
		else
			p_Skipped[#p_Skipped + 1] = s_Result
		end
	end

	if s_Updated == 0 and #p_Skipped == 0 then
		return nil
	end

	local s_Note = 'Updated ' .. s_Updated .. ' unchanged use' .. (s_Updated == 1 and '' or 's')

	if #p_Skipped > 0 then
		s_Note = s_Note .. '. Kept ' .. #p_Skipped .. ': ' .. table.concat(p_Skipped, '; ')
	end

	return s_Note
end

---Write the current state of instance `p_InstanceId` back into its prefab (a new version).
---`p_BaseVersion` is the library version the author confirmed against. When another placement or
---client wrote a newer one meanwhile, the update is refused instead of silently replacing it.
---`p_UpdateUses` lists other uses to rebuild from the new version. Only those that match the base
---definition exactly are rebuilt.
---@return boolean ok, string|number result, string|nil note
function PrefabManager:Update(p_InstanceId, p_BaseVersion, p_UpdateUses, p_Sender)
	local s_Members = self:InstanceMembers(p_InstanceId)

	if #s_Members == 0 then
		return false, 'no live members for instance ' .. tostring(p_InstanceId)
	end

	local s_Name = s_Members[1].prefab.name
	local s_Guids = {}

	for _, l_GO in ipairs(s_Members) do
		s_Guids[#s_Guids + 1] = tostring(l_GO.guid)
	end

	local s_Data, s_Err = self:Capture(s_Guids)

	if s_Data == nil then
		return false, s_Err
	end

	local s_Existing = self:Get(s_Name)
	local s_Current = s_Existing ~= nil and (s_Existing.version or 0) or 0

	if p_BaseVersion ~= nil and p_BaseVersion ~= s_Current then
		return false, s_Name .. ' is now at v' .. s_Current .. ' (you applied against v' .. tostring(p_BaseVersion) ..
			'). Check it and apply again'
	end

	local s_Unchanged, s_Skipped = self:UnchangedUses(s_Existing, p_UpdateUses, p_InstanceId)
	local s_Version = s_Current + 1

	if not self:Store(s_Name, s_Data, s_Version) then
		return false, 'database write failed'
	end

	for i, l_GO in ipairs(s_Members) do
		l_GO.prefab = { name = s_Name, instanceId = tostring(p_InstanceId), member = i, version = s_Version }
	end

	self:BroadcastTags(s_Members)
	self:Broadcast()

	return true, s_Version, self:UpdateUses(s_Unchanged, s_Skipped, p_Sender)
end

---The world transform of a placement's pivot. Member 1 is the pivot. When it was deleted, the pivot
---follows from a surviving member and its offset in the definition.
---@return LinearTransform|nil
local function PlacementPivot(p_Members, p_Prefab)
	if p_Members[1].prefab.member == 1 then
		return p_Members[1].transform
	end

	for _, l_GO in ipairs(p_Members) do
		for _, l_Member in ipairs(p_Prefab.data.members or {}) do
			if l_Member.member == l_GO.prefab.member then
				-- world = local * pivot, so pivot = local^-1 * world.
				return TableToTransform(l_Member.localTransform):Inverse() * l_GO.transform
			end
		end
	end

	return nil
end

---Put instance `p_InstanceId` back to its prefab's current definition, at its current pivot.
---Members are deleted and re-placed under the SAME instance id (fresh object guids).
---@return boolean ok, string result
function PrefabManager:Revert(p_InstanceId, p_Sender)
	local s_Members = self:InstanceMembers(p_InstanceId)

	if #s_Members == 0 then
		return false, 'no live members for instance ' .. tostring(p_InstanceId)
	end

	-- Resolve everything before the deletes are queued: a failure after them would lose the placement.
	local s_Name = s_Members[1].prefab.name
	local s_Prefab = self:Get(s_Name)

	if s_Prefab == nil then
		return false, s_Name .. ' is no longer in the library'
	end

	local s_Pivot = PlacementPivot(s_Members, s_Prefab)

	if s_Pivot == nil then
		return false, 'no remaining member of this placement is in ' .. s_Name .. ' v' .. tostring(s_Prefab.version)
	end

	local s_Commands = {}

	for _, l_GO in ipairs(s_Members) do
		s_Commands[#s_Commands + 1] = {
			type = CommandActionType.DeleteGameObjectCommand,
			sender = p_Sender or 'prefab',
			gameObjectTransferData = { guid = tostring(l_GO.guid) },
		}
	end

	-- Deletes first, in their own batch, then the placement (QueueCommands keeps order).
	ServerTransactionManager:QueueCommands(s_Commands)

	local s_Ok, s_Result = self:Place(s_Name, s_Pivot, tostring(p_InstanceId), p_Sender)

	if not s_Ok then
		return false, s_Result
	end

	return true, tostring(p_InstanceId)
end

---Resolve one member of a placement for a per-member apply or reset. Only a placement whose
---members all use the library's current version and whose pivot (member 1) is still placed:
---otherwise the member's offset has no defined pivot, or the other members would be marked current.
---@return table|nil context { prefab, members, pivot, live, index }, string|nil err
function PrefabManager:MemberContext(p_InstanceId, p_Member)
	local s_Members = self:InstanceMembers(p_InstanceId)

	if #s_Members == 0 then
		return nil, 'no live members for instance ' .. tostring(p_InstanceId)
	end

	local s_Prefab = self:Get(s_Members[1].prefab.name)

	if s_Prefab == nil then
		return nil, 'no such prefab: ' .. tostring(s_Members[1].prefab.name)
	end

	if s_Members[1].prefab.member ~= 1 then
		return nil, 'the pivot member of this placement was deleted'
	end

	local s_Live = nil

	for _, l_GO in ipairs(s_Members) do
		if l_GO.prefab.version ~= s_Prefab.version then
			return nil, 'placement uses v' .. tostring(l_GO.prefab.version) .. ', the library has v' .. tostring(s_Prefab.version)
		end

		if l_GO.prefab.member == p_Member then
			s_Live = l_GO
		end
	end

	local s_Index = nil

	for i, l_Member in ipairs(s_Prefab.data.members or {}) do
		if l_Member.member == p_Member then
			s_Index = i
		end
	end

	-- A live member without a definition entry was added to this placement (AddMembers): it can be
	-- applied, which appends it to the definition, but not reset. A definition entry without a live
	-- member was deleted from the placement: applying removes it, resetting places it again.
	if s_Index == nil and s_Live == nil then
		return nil, 'prefab ' .. s_Prefab.name .. ' has no member ' .. tostring(p_Member)
	end

	return { prefab = s_Prefab, members = s_Members, pivot = s_Members[1], live = s_Live, index = s_Index }
end

---Write one placed member back into the definition (a new version): its current state, or its
---removal when it was deleted from the placement. The other members keep their stored values.
---`p_UpdateUses` lists other uses to rebuild from the new version, as in Update.
---@return boolean ok, string|number result, string|nil note
function PrefabManager:ApplyMember(p_InstanceId, p_Member, p_UpdateUses, p_Sender)
	local s_Context, s_Err = self:MemberContext(p_InstanceId, p_Member)

	if s_Context == nil then
		return false, s_Err
	end

	local s_Prefab = s_Context.prefab
	-- Before the member table below is edited in place.
	local s_Unchanged, s_Skipped = self:UnchangedUses(s_Prefab, p_UpdateUses, p_InstanceId)

	if s_Context.live == nil then
		table.remove(s_Prefab.data.members, s_Context.index)
	else
		local s_Data, s_CaptureErr = self:Capture({ tostring(s_Context.pivot.guid), tostring(s_Context.live.guid) })

		if s_Data == nil then
			return false, s_CaptureErr
		end

		local s_Captured = s_Data.members[2]
		s_Captured.member = p_Member
		s_Prefab.data.members[s_Context.index or #s_Prefab.data.members + 1] = s_Captured
	end

	local s_Version = (s_Prefab.version or 0) + 1

	if not self:Store(s_Prefab.name, s_Prefab.data, s_Version) then
		return false, 'database write failed'
	end

	-- Every member of this placement matched the old version, so it is a placement of the new one.
	for _, l_GO in ipairs(s_Context.members) do
		l_GO.prefab = { name = s_Prefab.name, instanceId = tostring(p_InstanceId), member = l_GO.prefab.member, version = s_Version }
	end

	self:BroadcastTags(s_Context.members)
	self:Broadcast()

	return true, s_Version, self:UpdateUses(s_Unchanged, s_Skipped, p_Sender)
end

---Rebuild one member of a placement from the definition, at the placement's pivot. A member that
---was deleted from the placement is placed again.
---@return boolean ok, string result
function PrefabManager:ResetMember(p_InstanceId, p_Member, p_Sender)
	local s_Context, s_Err = self:MemberContext(p_InstanceId, p_Member)

	if s_Context == nil then
		return false, s_Err
	end

	if s_Context.index == nil then
		return false, 'member ' .. tostring(p_Member) .. ' was added to this placement and is not in the prefab yet'
	end

	if s_Context.live ~= nil then
		ServerTransactionManager:QueueCommands({ {
			type = CommandActionType.DeleteGameObjectCommand,
			sender = p_Sender or 'prefab',
			gameObjectTransferData = { guid = tostring(s_Context.live.guid) },
		} })
	end

	local s_Member = s_Context.prefab.data.members[s_Context.index]
	ServerTransactionManager:QueueCommands({
		MemberSpawnCommand(s_Context.prefab, s_Member, s_Context.pivot.transform, tostring(p_InstanceId), p_Sender)
	})

	return true, tostring(p_InstanceId)
end

---Tag the given objects as new members of placement `p_InstanceId`, after its last member. The
---definition and other placements stay as they are until Update or ApplyMember.
---@return boolean ok, string result
function PrefabManager:AddMembers(p_InstanceId, p_Guids)
	local s_Members = self:InstanceMembers(p_InstanceId)

	if #s_Members == 0 then
		return false, 'no live members for instance ' .. tostring(p_InstanceId)
	end

	local s_Pivot = s_Members[1]

	if s_Pivot.prefab.member ~= 1 then
		return false, 'the pivot member of this placement was deleted'
	end

	-- After every live member and every defined one, so a deleted member can still be reset.
	local s_Next = s_Members[#s_Members].prefab.member
	local s_Prefab = self:Get(s_Pivot.prefab.name)

	for _, l_Member in ipairs(s_Prefab ~= nil and s_Prefab.data.members or {}) do
		s_Next = math.max(s_Next, l_Member.member or 0)
	end

	local s_Added = {}

	for _, l_Guid in ipairs(p_Guids or {}) do
		local s_GO = GameObjectManager:GetGameObject(tostring(l_Guid):upper())

		if s_GO == nil or s_GO.isDeleted then
			return false, 'no such object: ' .. tostring(l_Guid)
		end

		if s_GO.prefab ~= nil then
			return false, tostring(s_GO.name) .. ' is already a member of a prefab placement'
		end

		if s_GO.blueprintCtrRef == nil or s_GO.transform == nil then
			return false, 'object has no blueprint/transform: ' .. tostring(l_Guid)
		end

		s_Added[#s_Added + 1] = s_GO
	end

	if #s_Added == 0 then
		return false, 'nothing selected'
	end

	for i, l_GO in ipairs(s_Added) do
		l_GO.prefab = { name = s_Pivot.prefab.name, instanceId = tostring(p_InstanceId), member = s_Next + i,
			version = s_Pivot.prefab.version }
	end

	self:BroadcastTags(s_Added)
	self:Broadcast()

	return true, tostring(p_InstanceId)
end

---Take the given objects out of placement `p_InstanceId`. They stay in the world as plain objects.
---The pivot (member 1) stays: every other member's offset is relative to it.
---@return boolean ok, string result
function PrefabManager:RemoveMembers(p_InstanceId, p_Guids)
	local s_Removed = {}

	for _, l_Guid in ipairs(p_Guids or {}) do
		local s_GO = GameObjectManager:GetGameObject(tostring(l_Guid):upper())

		if s_GO == nil or type(s_GO.prefab) ~= 'table' or tostring(s_GO.prefab.instanceId) ~= tostring(p_InstanceId) then
			return false, 'not a member of instance ' .. tostring(p_InstanceId) .. ': ' .. tostring(l_Guid)
		end

		if s_GO.prefab.member == 1 then
			return false, 'the pivot member cannot be removed from its placement'
		end

		s_Removed[#s_Removed + 1] = s_GO
	end

	if #s_Removed == 0 then
		return false, 'nothing selected'
	end

	for _, l_GO in ipairs(s_Removed) do
		l_GO.prefab = nil
	end

	self:BroadcastTags(s_Removed)
	self:Broadcast()

	return true, tostring(p_InstanceId)
end

-- ---------------------------------------------------------------------------------------------
-- NetEvents from clients (MessageActions)

---Tell the requesting player how an operation ended: { op, ok, result, note } with the error text, or
---the new version or instance id, and what happened to other uses.
function PrefabManager:Answer(p_Player, p_Op, p_Ok, p_Result, p_Note)
	if not p_Ok then
		m_Logger:Error('Prefab ' .. p_Op .. ' failed: ' .. tostring(p_Result))
		-- The list is the editor's acknowledgement: without it the request looks pending forever.
		self:OnList(p_Player)
	end

	if p_Player ~= nil then
		NetEvents:SendToLocal('MapEditorClient:PrefabResult', p_Player,
			json.encode({ op = p_Op, ok = p_Ok, result = p_Result, note = p_Note }))
	end
end

local function SenderName(p_Player)
	return p_Player ~= nil and p_Player.name or nil
end

---Only a player whose editor finished joining may change prefabs: the same gate as editor commands.
function PrefabManager:Authorize(p_Player, p_Op)
	if BuildTest:IsActive() then
		self:Answer(p_Player, p_Op, false, BuildTest.RUNNING_ERROR)
		return false
	end

	if p_Player ~= nil and ServerTransactionManager:IsPlayerReady(p_Player) then
		return true
	end

	self:Answer(p_Player, p_Op, false, 'only a loaded editor client can change prefabs')

	return false
end

function PrefabManager:OnSave(p_Player, p_Name, p_Guids, p_MoveFromUses)
	if not self:Authorize(p_Player, 'save') then
		return
	end

	local s_Ok, s_Result = self:Save(p_Name, p_Guids, p_MoveFromUses == true)
	self:Answer(p_Player, 'save', s_Ok, s_Result)
end

function PrefabManager:OnList(p_Player)
	NetEvents:SendToLocal('MapEditorClient:ReceivePrefabs', p_Player, self:List())
end

function PrefabManager:OnPlace(p_Player, p_Name, p_Transform)
	if not self:Authorize(p_Player, 'place') then
		return
	end

	local s_Ok, s_Result = self:Place(p_Name, p_Transform, nil, SenderName(p_Player))
	self:Answer(p_Player, 'place', s_Ok, s_Result)
end

function PrefabManager:OnUpdate(p_Player, p_InstanceId, p_BaseVersion, p_UpdateUses)
	if not self:Authorize(p_Player, 'apply') then
		return
	end

	self:Answer(p_Player, 'apply',
		self:Update(p_InstanceId, tonumber(p_BaseVersion), p_UpdateUses, SenderName(p_Player)))
end

function PrefabManager:OnRevert(p_Player, p_InstanceId)
	if not self:Authorize(p_Player, 'reset') then
		return
	end

	self:Answer(p_Player, 'reset', self:Revert(p_InstanceId, SenderName(p_Player)))
end

function PrefabManager:OnDelete(p_Player, p_Name)
	if not self:Authorize(p_Player, 'delete') then
		return
	end

	self:Answer(p_Player, 'delete', self:Delete(p_Name))
end

---One definition with its members: { id, name, version, timestamp, data = { members } }, or
---{ name, missing = true }. JSON, so empty override tables and member order survive the NetEvent.
function PrefabManager:OnGet(p_Player, p_Name)
	local s_Prefab = self:Get(p_Name) or { name = p_Name, missing = true }
	NetEvents:SendToLocal('MapEditorClient:ReceivePrefab', p_Player, json.encode(s_Prefab))
end

function PrefabManager:OnApplyMember(p_Player, p_InstanceId, p_Member, p_UpdateUses)
	if not self:Authorize(p_Player, 'apply member') then
		return
	end

	self:Answer(p_Player, 'apply member',
		self:ApplyMember(p_InstanceId, tonumber(p_Member), p_UpdateUses, SenderName(p_Player)))
end

function PrefabManager:OnResetMember(p_Player, p_InstanceId, p_Member)
	if not self:Authorize(p_Player, 'reset member') then
		return
	end

	local s_Ok, s_Result = self:ResetMember(p_InstanceId, tonumber(p_Member), SenderName(p_Player))

	self:Answer(p_Player, 'reset member', s_Ok, s_Result)

	-- A reset writes no new version, so nothing else acknowledges it.
	if s_Ok then
		self:OnList(p_Player)
	end
end

function PrefabManager:OnAddMembers(p_Player, p_InstanceId, p_Guids)
	if not self:Authorize(p_Player, 'add members') then
		return
	end

	self:Answer(p_Player, 'add members', self:AddMembers(p_InstanceId, p_Guids))
end

function PrefabManager:OnRemoveMembers(p_Player, p_InstanceId, p_Guids)
	if not self:Authorize(p_Player, 'remove members') then
		return
	end

	self:Answer(p_Player, 'remove members', self:RemoveMembers(p_InstanceId, p_Guids))
end

PrefabManager = PrefabManager()

return PrefabManager
