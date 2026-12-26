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
	NetEvents:Subscribe('PrefabManager:UpdateCopies', self, self.OnUpdateCopies)
	NetEvents:Subscribe('PrefabManager:Delete', self, self.OnDelete)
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

	return { id = s_Row.id, name = s_Row.name, version = s_Row.version, timestamp = s_Row.timestamp, data = s_Data }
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

function PrefabManager:Delete(p_Name)
	if not SQL:Query('DELETE FROM ' .. TABLE .. ' WHERE name = ?', p_Name) then
		return false
	end

	self:Broadcast()

	return true
end

function PrefabManager:Broadcast()
	NetEvents:BroadcastLocal('MapEditorClient:ReceivePrefabs', self:List())
end

-- ---------------------------------------------------------------------------------------------
-- Definition from live objects

---Build a definition from the given editor objects. The first object is the pivot.
---@param p_Pivot LinearTransform|nil another pivot than the first object
---@return table|nil data, string|nil err
function PrefabManager:Capture(p_Guids, p_Pivot)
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

	local s_Pivot = p_Pivot or s_Objects[1].transform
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

---Where the pivot of a placed instance is: at member 1, or where member 1 was if that object was deleted.
---@param p_Members table[] InstanceMembers, not empty
---@param p_Data table the definition
---@return LinearTransform
function PrefabManager:PivotOf(p_Members, p_Data)
	local s_First = p_Members[1]

	if s_First.prefab.member ~= 1 then
		for _, l_Member in ipairs(p_Data.members or {}) do
			if l_Member.member == s_First.prefab.member then
				local s_Inverse = ToLocal(LinearTransform(), TableToTransform(l_Member.localTransform))

				return ToWorld(s_Inverse, s_First.transform)
			end
		end
	end

	return s_First.transform
end

---Tell the clients (and so the WebUI) which prefab these objects belong to now.
---@param p_Objects GameObject[]
function PrefabManager:BroadcastTags(p_Objects)
	local s_Tags = {}

	for _, l_GO in ipairs(p_Objects) do
		s_Tags[#s_Tags + 1] = { guid = tostring(l_GO.guid), prefab = l_GO.prefab }
	end

	if #s_Tags > 0 then
		NetEvents:BroadcastLocal('MapEditorClient:PrefabTags', s_Tags)
	end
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
---@return boolean ok, string|number result (error text or the new version)
function PrefabManager:Save(p_Name, p_Guids)
	if type(p_Name) ~= 'string' or p_Name == '' then
		return false, 'a prefab needs a name'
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
		local s_Guid = tostring(GenerateCustomGuid())
		local s_World = ToWorld(TableToTransform(l_Member.localTransform), p_Transform)

		s_Guids[#s_Guids + 1] = s_Guid
		s_Commands[#s_Commands + 1] = {
			type = CommandActionType.SpawnGameObjectCommand,
			sender = p_Sender or 'prefab',
			gameObjectTransferData = {
				guid = s_Guid,
				name = l_Member.name,
				blueprintCtrRef = l_Member.blueprintCtrRef,
				parentData = GameObjectParentData:GetRootParentData(),
				transform = s_World,
				variation = l_Member.variation or 0,
				isDeleted = false,
				isEnabled = l_Member.isEnabled ~= false,
				overrides = l_Member.overrides,
				prefab = { name = p_Name, instanceId = s_InstanceId, member = l_Member.member, version = s_Prefab.version },
			},
		}
	end

	ServerTransactionManager:QueueCommands(s_Commands)
	m_Logger:Write('Placing prefab ' .. p_Name .. ' v' .. tostring(s_Prefab.version) .. ' as ' .. s_InstanceId ..
		' (' .. #s_Commands .. ' members)')

	return true, s_InstanceId, s_Guids
end

---Write the current state of instance `p_InstanceId` back into its prefab (a new version).
---@return boolean ok, string|number result
function PrefabManager:Update(p_InstanceId)
	local s_Members = self:InstanceMembers(p_InstanceId)

	if #s_Members == 0 then
		return false, 'no live members for instance ' .. tostring(p_InstanceId)
	end

	local s_Name = s_Members[1].prefab.name
	local s_Guids = {}

	for _, l_GO in ipairs(s_Members) do
		s_Guids[#s_Guids + 1] = tostring(l_GO.guid)
	end

	local s_Existing = self:Get(s_Name)
	local s_Data, s_Err = self:Capture(s_Guids, self:PivotOf(s_Members, s_Existing ~= nil and s_Existing.data or {}))

	if s_Data == nil then
		return false, s_Err
	end

	-- The members keep their numbers when one was deleted, so that the other copies still match.
	for i, l_GO in ipairs(s_Members) do
		s_Data.members[i].member = l_GO.prefab.member
	end

	local s_Version = (s_Existing ~= nil and (s_Existing.version or 0) or 0) + 1

	if not self:Store(s_Name, s_Data, s_Version) then
		return false, 'database write failed'
	end

	for _, l_GO in ipairs(s_Members) do
		l_GO.prefab = { name = s_Name, instanceId = tostring(p_InstanceId), member = l_GO.prefab.member, version = s_Version }
	end

	self:BroadcastTags(s_Members)
	self:Broadcast()

	return true, s_Version
end

---Put instance `p_InstanceId` back to its prefab's current definition, at its current pivot.
---Members are deleted and re-placed under the SAME instance id (fresh object guids).
---@return boolean ok, string result
function PrefabManager:Revert(p_InstanceId, p_Sender)
	local s_Members = self:InstanceMembers(p_InstanceId)

	if #s_Members == 0 then
		return false, 'no live members for instance ' .. tostring(p_InstanceId)
	end

	local s_Name = s_Members[1].prefab.name
	local s_Prefab = self:Get(s_Name)

	-- Before anything is deleted: without a definition nothing could take the place of the members.
	if s_Prefab == nil then
		return false, 'no such prefab: ' .. tostring(s_Name)
	end

	local s_Pivot = self:PivotOf(s_Members, s_Prefab.data)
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

---Rebuild every placed instance that is older than the current version of prefab `p_Name`.
---@return boolean ok, string|number result (error text or the number of instances)
function PrefabManager:UpdateCopies(p_Name, p_Sender)
	local s_Prefab = self:Get(p_Name)

	if s_Prefab == nil then
		return false, 'no such prefab: ' .. tostring(p_Name)
	end

	local s_Count = 0

	for _, l_InstanceId in ipairs(self:InstancesOf(p_Name)) do
		if self:InstanceMembers(l_InstanceId)[1].prefab.version ~= s_Prefab.version then
			local s_Ok, s_Err = self:Revert(l_InstanceId, p_Sender)

			if not s_Ok then
				return false, s_Err
			end

			s_Count = s_Count + 1
		end
	end

	return true, s_Count
end

-- ---------------------------------------------------------------------------------------------
-- NetEvents from clients (MessageActions)

function PrefabManager:OnSave(p_Player, p_Name, p_Guids)
	local s_Ok, s_Result = self:Save(p_Name, p_Guids)

	if not s_Ok then
		m_Logger:Error('Prefab save failed: ' .. tostring(s_Result))
	end
end

function PrefabManager:OnList(p_Player)
	NetEvents:SendToLocal('MapEditorClient:ReceivePrefabs', p_Player, self:List())
end

function PrefabManager:OnPlace(p_Player, p_Name, p_Transform)
	local s_Ok, s_Result = self:Place(p_Name, p_Transform, nil, p_Player ~= nil and p_Player.name or nil)

	if not s_Ok then
		m_Logger:Error('Prefab place failed: ' .. tostring(s_Result))
	end
end

function PrefabManager:OnUpdate(p_Player, p_InstanceId)
	local s_Ok, s_Result = self:Update(p_InstanceId)

	if not s_Ok then
		m_Logger:Error('Prefab update failed: ' .. tostring(s_Result))
	end
end

function PrefabManager:OnRevert(p_Player, p_InstanceId)
	local s_Ok, s_Result = self:Revert(p_InstanceId, p_Player ~= nil and p_Player.name or nil)

	if not s_Ok then
		m_Logger:Error('Prefab revert failed: ' .. tostring(s_Result))
	end
end

function PrefabManager:OnUpdateCopies(p_Player, p_Name)
	local s_Ok, s_Result = self:UpdateCopies(p_Name, p_Player ~= nil and p_Player.name or nil)

	if not s_Ok then
		m_Logger:Error('Prefab copies update failed: ' .. tostring(s_Result))
	end
end

function PrefabManager:OnDelete(p_Player, p_Name)
	self:Delete(p_Name)
end

PrefabManager = PrefabManager()

return PrefabManager
