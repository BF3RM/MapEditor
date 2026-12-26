---@class BlueprintLayouts
---How the authors arranged graphs: the places of the nodes, the pins they added and their comments. A graph is named by
---the id that the editor gives it. Stock blueprints and the views of shaders and animations have one here once an author
---arranged them.
---
---An item is { kind = 'node'|'pin'|'comment', id, value }. A change without a value removes the item. Changes merge by
---item, so authors who arrange different nodes of one graph keep all of them. The places of a removed object stay, so
---that undo brings it back where it was.
---
---A build has none of this. So a change does not count as an edit of the project (BuildTest:Changed), and an open
---project gets it at once and not with the next save: Return to Editing would lose it otherwise.
BlueprintLayouts = class 'BlueprintLayouts'

local EbxEdits = require '__shared/EbxEdits'

---@type Logger
local m_Logger = Logger('BlueprintLayouts', false)

local KINDS = { node = true, pin = true, comment = true }

function BlueprintLayouts:__init()
	-- Graph id -> item key -> item.
	self.m_Graphs = {}
	-- What the rows of the project hold: { header, ordinals = graph id -> ordinal, count }. Nil after a save or a load.
	self.m_Rows = nil

	GameplayEdits:AddOp('blueprintLayouts', function() return { graphs = self:Records() } end, true)
	GameplayEdits:AddOp('changeBlueprintLayout', function(_, p_Args) return self:Change(p_Args) end, true)
end

local function m_Key(p_Item)
	return p_Item.kind .. ' ' .. p_Item.id
end

-- Without a place, or with one that the automatic layout gave.
local function m_IsAutomatic(p_Value)
	return p_Value == nil or p_Value.auto ~= nil
end

local function m_AreItems(p_Items)
	if type(p_Items) ~= 'table' then
		return false
	end

	for _, l_Item in ipairs(p_Items) do
		if type(l_Item) ~= 'table' or not KINDS[l_Item.kind] or type(l_Item.id) ~= 'string' or
			l_Item.value ~= nil and type(l_Item.value) ~= 'table' then
			return false
		end
	end

	return true
end

---{ graph, changes = items, keep = places for nodes without one, expect = items that undo and redo take back }
---@return table|nil result { before } the items that the changes replaced, string|nil error
function BlueprintLayouts:Change(p_Args)
	local s_Keep, s_Expect = p_Args.keep or {}, p_Args.expect or {}

	if type(p_Args.graph) ~= 'string' or not m_AreItems(p_Args.changes) or not m_AreItems(s_Keep) or
		not m_AreItems(s_Expect) then
		return nil, 'The layout change is not valid.'
	elseif ProjectManager:IsLoading() then
		return nil, 'Wait for the project to finish loading.'
	end

	local s_Items = self.m_Graphs[p_Args.graph] or {}

	for _, l_Expected in ipairs(s_Expect) do
		local s_Value = (s_Items[m_Key(l_Expected)] or {}).value
		local s_IsKept = s_Value ~= nil and s_Value.kept and m_IsAutomatic(l_Expected.value)

		if not s_IsKept and not EbxEdits.SameValue(s_Value, l_Expected.value) then
			return nil, 'Someone else changed this part of the layout.'
		end
	end

	local s_Before, s_Pushed = {}, {}

	for _, l_Change in ipairs(p_Args.changes) do
		local s_Key = m_Key(l_Change)

		table.insert(s_Before, s_Items[s_Key] or { kind = l_Change.kind, id = l_Change.id })
		table.insert(s_Pushed, l_Change)
		s_Items[s_Key] = l_Change.value ~= nil and l_Change or nil
	end

	for _, l_Item in ipairs(s_Keep) do
		if m_IsAutomatic((s_Items[m_Key(l_Item)] or {}).value) then
			table.insert(s_Pushed, l_Item)
			s_Items[m_Key(l_Item)] = l_Item
		end
	end

	if #s_Pushed > 0 then
		self.m_Graphs[p_Args.graph] = next(s_Items) ~= nil and s_Items or nil
		self:Store(p_Args.graph)
		GameplayCatalog:Push(nil, { event = 'blueprintLayout', graph = p_Args.graph, items = s_Pushed })
	end

	return { before = s_Before }
end

---Writes only the row of this graph, because all graphs of a large project take 20 ms.
function BlueprintLayouts:Store(p_Graph)
	local s_Header = ProjectManager.m_CurrentProjectHeader

	-- An untitled project has no id.
	if s_Header == nil or s_Header.id == nil then
		return
	end

	local s_Rows = self.m_Rows
	local s_Ok, s_Error = DataBaseManager:Transaction(function()
		if s_Rows == nil or s_Rows.header ~= s_Header.id then
			local s_Records = self:Records()
			s_Rows = { header = s_Header.id, ordinals = {}, count = #s_Records }

			for i, l_Record in ipairs(s_Records) do
				s_Rows.ordinals[l_Record.graph] = i
			end

			return BlueprintLayoutsProject:WriteProject(s_Header.id, s_Records)
		end

		if s_Rows.ordinals[p_Graph] == nil then
			s_Rows.count = s_Rows.count + 1
			s_Rows.ordinals[p_Graph] = s_Rows.count
		end

		return BlueprintLayoutsProject:WriteRecord(s_Header.id, s_Rows.ordinals[p_Graph], self:Record(p_Graph))
	end)

	self.m_Rows = s_Ok and s_Rows or nil

	if not s_Ok then
		m_Logger:Error('Could not store the graph layouts: ' .. tostring(s_Error))
	end
end

-- A node of one pin has the id of its object before a colon.
local function m_CopyId(p_Id, p_Ids)
	return (p_Id:gsub('^[^:]+', p_Ids))
end

---Gives the copy of a blueprint the layout of its source.
---@param p_Ids table<string, string> object id in the source -> object id in the copy
function BlueprintLayouts:Copy(p_From, p_To, p_Ids)
	local s_Changes = {}

	for _, l_Item in pairs(self.m_Graphs[p_From] or {}) do
		local s_Item = AssetFactory.DeepCopyTable(l_Item)
		s_Item.id = m_CopyId(s_Item.id, p_Ids)

		for i, l_Member in ipairs(s_Item.value.members or {}) do
			s_Item.value.members[i] = m_CopyId(l_Member, p_Ids)
		end

		table.insert(s_Changes, s_Item)
	end

	self:Change({ graph = p_To, changes = s_Changes })
end

---The members of a prefab keep their keys in the copy. Only the id of the prefab itself is another one.
function BlueprintLayouts:CopyPrefab(p_From, p_To)
	local s_From, s_To = 'asset/' .. p_From, 'asset/' .. p_To
	self:Copy(s_From, s_To, { [s_From] = s_To })
end

---A new prefab can have the name of a deleted one, which left its layout for undo.
function BlueprintLayouts:ClearPrefab(p_Name)
	local s_Graph, s_Changes = 'asset/' .. p_Name, {}

	for _, l_Item in pairs(self.m_Graphs[s_Graph] or {}) do
		table.insert(s_Changes, { kind = l_Item.kind, id = l_Item.id })
	end

	self:Change({ graph = s_Graph, changes = s_Changes })
end

---@return table|nil record { graph, items }
function BlueprintLayouts:Record(p_Graph)
	local s_Items = {}

	for _, l_Item in pairs(self.m_Graphs[p_Graph] or {}) do
		table.insert(s_Items, l_Item)
	end

	return #s_Items > 0 and { graph = p_Graph, items = s_Items } or nil
end

---@return table[] records
function BlueprintLayouts:Records()
	local s_Records = {}

	for l_Graph in pairs(self.m_Graphs) do
		table.insert(s_Records, self:Record(l_Graph))
	end

	return s_Records
end

---A save writes all rows again.
function BlueprintLayouts:ExportForProject()
	self.m_Rows = nil

	return self:Records()
end

---@return integer count, string[] errors
function BlueprintLayouts:RestoreFromProject(p_Records)
	local s_Errors = {}
	self.m_Graphs = {}
	self.m_Rows = nil

	for _, l_Record in ipairs(p_Records) do
		if type(l_Record.graph) == 'string' and m_AreItems(l_Record.items) then
			local s_Items = {}

			for _, l_Item in ipairs(l_Record.items) do
				s_Items[m_Key(l_Item)] = l_Item
			end

			self.m_Graphs[l_Record.graph] = s_Items
		else
			table.insert(s_Errors, 'The layout of the graph ' .. tostring(l_Record.graph) .. ' cannot be read.')
		end
	end

	GameplayCatalog:Push(nil, { event = 'blueprintLayouts', graphs = self:Records() })

	return #p_Records - #s_Errors, s_Errors
end

BlueprintLayouts = BlueprintLayouts()

return BlueprintLayouts
