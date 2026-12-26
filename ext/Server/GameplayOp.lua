---@class GameplayOp
---One undo step of gameplay record changes. Every handler of GameplayEdits:AddOp gets one and changes records only
---through it. A change takes effect at once and is logged as a step (GameplayEdits:Run). When the handler fails,
---GameplayEdits:Request takes all of them back.
---
---A target is { partition, instance }. A field is a path in EBX names with zero-based indices, as in
---GameplayEdits:Edit.
GameplayOp = class 'GameplayOp'

local EbxEdits = require '__shared/EbxEdits'

---@param p_Args table kind, path and scope of the changes
function GameplayOp:__init(p_Author, p_Args)
	self.m_Author = p_Author
	self.m_Args = p_Args
	self.m_Steps = {}
	-- True when a record was copied, so that the references of the open document changed.
	self.m_Copied = false
	-- True while Set and Own leave every other weapon as it is, also one that was copied from the weapon that changes.
	self.m_IsForOneWeapon = false
end

---Runs steps and logs them. Two steps of one field become one, which keeps the first state before it.
---@return boolean|nil ok, string|nil error
function GameplayOp:Run(p_Steps)
	-- The editor lists every change under its document, and one without a document stops its lists.
	for _, l_Step in ipairs(p_Steps) do
		if l_Step.after ~= nil and (l_Step.after.kind == nil or l_Step.after.path == nil) then
			return nil, tostring(self.m_Args.op) .. ' needs the kind and the path of the open document'
		end

		-- A document can still be open when an undo took its item away.
		local s_State = l_Step.after or l_Step.before
		local s_Copy = l_Step.duplicate or {}

		for _, l_Instance in pairs({ s_State and s_State.instance, s_Copy.source, s_Copy.owner, s_Copy.vehicle and s_Copy.vehicle.instance }) do
			if GameplayEdits.m_Undone[l_Instance] ~= nil then
				return nil, GameplayEdits.REMOVED_ERROR
			end
		end
	end

	local s_Ok, s_Error = GameplayEdits:Run(p_Steps, 'after')

	if not s_Ok then
		return nil, s_Error
	end

	for _, l_Step in ipairs(p_Steps) do
		local s_Step = l_Step

		for i, l_Logged in ipairs(self.m_Steps) do
			if l_Step.id ~= nil and l_Logged.id == l_Step.id then
				s_Step = { id = l_Step.id, before = l_Logged.before, after = l_Step.after }
				table.remove(self.m_Steps, i)
				break
			end
		end

		table.insert(self.m_Steps, s_Step)
	end

	return true
end

function GameplayOp:Revert()
	GameplayEdits:Run(self.m_Steps, 'before')
	self.m_Steps = {}
end

---Runs a handler body that stops at the first failure with error({ reason = text }, 0).
---@return any|nil result, string|nil error
function GameplayOp.RunSteps(p_Body)
	local s_Ok, s_Result = pcall(p_Body)

	if s_Ok then
		return s_Result or {}
	elseif type(s_Result) == 'table' and s_Result.reason ~= nil then
		return nil, s_Result.reason
	end

	error(s_Result, 0)
end

---@param p_Field string a field, or '@' and the key of a note
---@return any value, string|nil error
function GameplayOp:Get(p_Target, p_Field)
	if p_Field:sub(1, 1) == '@' then
		return GameplayEdits:NoteValue(p_Target, p_Field:sub(2))
	end

	return GameplayEdits:CurrentValue(p_Target, p_Field)
end

---@return string|nil type the type name of a loaded record
function GameplayOp:Type(p_Target)
	local s_Container = EbxEdits.Find(p_Target)

	return s_Container ~= nil and s_Container.typeInfo.name or nil
end

---@param p_Extra table|nil fields of the change that the caller sets, such as redirect
---@return table|nil change, string|nil error
function GameplayOp:Set(p_Target, p_Field, p_Value, p_Extra)
	local s_Followers = self.m_IsForOneWeapon and GameplayEdits:FollowersOf(p_Target, p_Field) or {}
	local s_Before = #s_Followers > 0 and self:Get(p_Target, p_Field)
	local s_Steps, s_Error = GameplayEdits:Edit({ kind = self.m_Args.kind, path = self.m_Args.path, scope = self.m_Args.scope,
		partition = p_Target.partition, instance = p_Target.instance, field = p_Field, value = p_Value, extra = p_Extra }, self.m_Author)

	if s_Steps == nil then
		return nil, s_Error
	end

	local s_Ok, s_RunError = self:Run(s_Steps)

	if not s_Ok then
		return nil, s_RunError
	end

	for _, l_Follower in ipairs(s_Followers) do
		local s_Kept, s_KeepError = self:InDocumentOf(l_Follower.instance, function()
			-- A copy of this copy follows it back to the value.
			self.m_IsForOneWeapon = false
			local s_Change, s_SetError = self:Set(l_Follower, p_Field, s_Before, { redirect = true })
			self.m_IsForOneWeapon = true

			return s_Change, s_SetError
		end)

		if s_Kept == nil then
			return nil, s_KeepError
		end
	end

	local s_Last = s_Steps[#s_Steps]

	return s_Last ~= nil and s_Last.after or {}
end

---Sets several fields of a record.
---@param p_Values table<string, any> field -> value
---@param p_Prefix string|nil what comes before the name of each field
---@return boolean|nil ok, string|nil error
function GameplayOp:SetAll(p_Target, p_Values, p_Prefix)
	for l_Field, l_Value in pairs(p_Values) do
		local s_Change, s_Error = self:Set(p_Target, (p_Prefix or '') .. l_Field, l_Value)

		if s_Change == nil then
			return nil, s_Error
		end
	end

	return true
end

---Runs p_Change with its changes in the document of a copy.
---@param p_Instance string the guid of the copy
function GameplayOp:InDocumentOf(p_Instance, p_Change)
	local s_Args = self.m_Args
	self.m_Args = GameplayEdits:DocumentOf(p_Instance)
	local s_Result, s_Error = p_Change()
	self.m_Args = s_Args

	return s_Result, s_Error
end

---Points one weapon at other records.
---@param p_Weapon table the weapon's unlock
---@param p_Map table<string, table> guid -> the new reference
---@return boolean|nil ok, string|nil error
function GameplayOp:Repoint(p_Weapon, p_Map)
	local s_Graph, s_Error = GameplayRecords:Graph(p_Weapon)

	if s_Graph == nil then
		return nil, s_Error
	end

	for l_Old, l_New in pairs(p_Map) do
		for _, l_Edge in ipairs(s_Graph.into[l_Old] or {}) do
			local s_Holder, s_OwnError = self:Own(p_Weapon, { partition = s_Graph.nodes[l_Edge.from].partition, instance = l_Edge.from })

			if s_Holder == nil then
				return nil, s_OwnError
			end

			local s_Change, s_SetError = self:Set(s_Holder, l_Edge.field, l_New)

			if s_Change == nil then
				return nil, s_SetError
			end
		end
	end

	return true
end

---Gives changes of the project another value.
---@param p_New fun(p_Change: table): any, boolean|nil the value, and whether it is another one
---@return boolean|nil ok, string|nil error
function GameplayOp:ReplaceValues(p_New)
	local s_Steps = {}

	for l_Id, l_Change in pairs(GameplayEdits.m_Changes) do
		local s_Value, s_IsNew = p_New(l_Change)

		if s_IsNew then
			local s_After = AssetFactory.DeepCopyTable(l_Change)
			s_After.value = s_Value
			s_After.author = self.m_Author
			s_After.seq = ProjectManager:NextEditSeq()
			table.insert(s_Steps, { id = l_Id, before = l_Change, after = s_After })
		end
	end

	local s_Ok, s_Error = self:Run(s_Steps)

	if not s_Ok then
		return nil, s_Error
	end

	-- A copy that keeps an old value gets the new one as a change in the document of its weapon or round.
	for _, l_Kept in ipairs(GameplayEdits:AllKeptValues()) do
		local s_Value, s_IsNew = p_New(l_Kept)

		if s_IsNew and EbxEdits.Find(l_Kept) ~= nil then
			local s_Change, s_SetError = self:InDocumentOf(l_Kept.instance, function()
				return self:Set(l_Kept, l_Kept.field, s_Value, { redirect = true })
			end)

			if s_Change == nil then
				return nil, s_SetError
			end
		end
	end

	return true
end

---The zero-based index of the first element that p_Match describes: a reference, or some fields of a struct.
---@return integer|nil index, string|nil error
function GameplayOp:Find(p_Target, p_Field, p_Match)
	local s_List, s_Error = self:Get(p_Target, p_Field)

	if s_List == nil then
		return nil, s_Error
	end

	for i, l_Element in ipairs(s_List) do
		local s_Matches = p_Match.instance == nil or EbxEdits.SameValue(l_Element, p_Match)

		for l_Name, l_Value in pairs(p_Match.instance == nil and p_Match or {}) do
			s_Matches = s_Matches and EbxEdits.SameValue(l_Element[l_Name], l_Value)
		end

		if s_Matches then
			return i - 1
		end
	end

	return nil, 'there is no such element in ' .. p_Field
end

---@param p_Index integer|nil zero-based, the end when nil
---@return table|nil change, string|nil error
function GameplayOp:Insert(p_Target, p_Field, p_Value, p_Index)
	local s_List, s_Error = self:Get(p_Target, p_Field)

	if s_List == nil then
		return nil, s_Error
	end

	table.insert(s_List, math.min(math.tointeger(p_Index) or #s_List, #s_List) + 1, p_Value)

	return self:Set(p_Target, p_Field, s_List)
end

---@param p_Index integer zero-based
---@return table|nil change, string|nil error
function GameplayOp:Remove(p_Target, p_Field, p_Index)
	local s_List, s_Error = self:Get(p_Target, p_Field)

	if s_List == nil then
		return nil, s_Error
	end

	if s_List[p_Index + 1] == nil then
		return nil, 'there is no element ' .. tostring(p_Index) .. ' in ' .. p_Field
	end

	table.remove(s_List, math.tointeger(p_Index) + 1)

	return self:Set(p_Target, p_Field, s_List)
end

---A new record beside its source. Own never uses it in place of the source. It keeps the values that the source has now.
---@param p_Owner string|nil the unlock guid of the weapon that the copy belongs to
---@return table|nil copy { partition, instance, object }, string|nil error
function GameplayOp:Copy(p_Target, p_Label, p_Owner)
	local s_Entry, s_Error = GameplayEdits:CopyEntry(p_Target, p_Label, p_Owner, self.m_Author)

	if s_Entry == nil then
		return nil, s_Error
	end

	GameplayEdits:KeepValues(s_Entry)

	local s_Copy, s_AddError = self:Add(s_Entry)

	for _, l_Copy in ipairs(s_Copy ~= nil and s_Entry.copies or {}) do
		local s_Impacts = GameplayEdits:ImpactsOf({ partition = l_Copy.sourcePartition, instance = l_Copy.source })
		local s_Ok, s_NoteError = true, nil

		if s_Impacts ~= nil then
			s_Ok, s_NoteError = self:Note(GameplayEdits:CopyReference(l_Copy.instance), 'impacts', s_Impacts)
		end

		if not s_Ok then
			return nil, s_NoteError
		end
	end

	return s_Copy, s_AddError
end

---@param p_Owner string|nil the unlock guid of the weapon that the record belongs to
---@return table|nil record { partition, instance }, string|nil error
function GameplayOp:New(p_Type, p_Partition, p_Label, p_Owner)
	local s_Entry, s_Error = GameplayEdits:NewEntry(p_Type, p_Partition, p_Label, p_Owner, self.m_Author)

	return self:Add(s_Entry, s_Error)
end

---@param p_Entry table|nil an entry of GameplayEdits.m_Duplicates
function GameplayOp:Add(p_Entry, p_Error)
	if p_Entry == nil then
		return nil, p_Error
	end

	local s_Ok, s_Error = self:Run({ { duplicate = p_Entry } })

	if not s_Ok then
		return nil, s_Error
	end

	self.m_Copied = true

	local s_Object = p_Entry.copies[2]

	return { partition = p_Entry.partition, instance = p_Entry.instance,
		object = s_Object and { partition = p_Entry.partition, instance = s_Object.instance } }
end

---Saves a value with a weapon. It writes no record.
---@return boolean|nil ok, string|nil error
function GameplayOp:Note(p_Weapon, p_Key, p_Value)
	return self:Run({ GameplayEdits:NoteStep(p_Weapon, p_Key, p_Value, self.m_Args, self.m_Author) })
end

---The record that one weapon or vehicle alone uses in place of p_Target. For a project weapon and for every vehicle the
---shared records on the way from it to the target get copies, and every reference of the item to them is pointed at the
---copy.
---@param p_Item table the unlock of a weapon or the blueprint of a vehicle
---@return table|nil target, string|nil error
function GameplayOp:Own(p_Item, p_Target)
	local s_Target = tostring(p_Target.instance):lower()
	local s_Item = tostring(p_Item.instance):lower()
	local s_Graph, s_Error = GameplayRecords:Graph(p_Item)

	if s_Graph == nil then
		return nil, s_Error
	end

	local s_Root = s_Graph.nodes[s_Item]
	local s_IsVehicle = s_Root.type == 'VehicleBlueprint'

	-- The caller can still name the shared record after an earlier edit made this item's copy.
	if s_Graph.nodes[s_Target] == nil then
		s_Target = GameplayEdits:OwnedCopyOf(s_Item, s_Target) or s_Target
	end

	if s_Graph.nodes[s_Target] == nil then
		return nil, (s_IsVehicle and 'This vehicle' or 'This weapon') .. ' doesn\'t use ' .. GameplayRecords:Name(p_Target) .. '.'
	end

	local s_Node = s_Graph.nodes[s_Target]
	local s_Found = { partition = s_Node.partition, instance = s_Target }

	if GameplayRecords:IsOwn(s_Item, s_Target) then
		-- A weapon that was copied from this one can use the record too.
		for _, l_Use in ipairs(self.m_IsForOneWeapon and GameplayRecords:Uses(s_Target) or {}) do
			if l_Use.blueprint ~= s_Graph.blueprint then
				local s_Copy, s_CopyError = self:InDocumentOf(l_Use.unlock.instance, function() return self:Own(l_Use.unlock, s_Found) end)

				if s_Copy == nil then
					return nil, s_CopyError
				end
			end
		end

		return s_Found
	end

	if not s_IsVehicle and GameplayEdits:EntryOf(s_Item) == nil then
		return nil, GameplayRecords:Name(s_Found) .. ' is shared with ' .. GameplayRecords:SharedWith(s_Item, s_Target) ..
			'. Duplicate the weapon to change it for one weapon only.'
	end

	-- Every record from which the target can be reached.
	local s_OnPath = { [s_Target] = true }
	local s_Queue = { s_Target }

	while #s_Queue > 0 do
		for _, l_Edge in ipairs(s_Graph.into[table.remove(s_Queue)] or {}) do
			if not s_OnPath[l_Edge.from] then
				s_OnPath[l_Edge.from] = true
				table.insert(s_Queue, l_Edge.from)
			end
		end
	end

	-- A copied blueprint brings the copy of its object, so blueprints go first.
	local s_Copies = {}

	for _, l_Blueprints in ipairs({ true, false }) do
		for _, l_Guid in ipairs(s_Graph.order) do
			local l_Node = s_Graph.nodes[l_Guid]

			if s_OnPath[l_Guid] and l_Node.blueprint == l_Blueprints and s_Copies[l_Guid] == nil and
				not GameplayRecords:IsOwn(s_Item, l_Guid) then
				local s_Owned = GameplayEdits:OwnedCopyOf(s_Item, l_Guid)

				if s_Owned ~= nil then
					s_Copies[l_Guid] = GameplayEdits:CopyReference(s_Owned)
				else
					local s_Entry, s_CopyError = GameplayEdits:CopyEntry({ partition = l_Node.partition, instance = l_Guid }, nil,
						s_Item, self.m_Author, true)

					if s_Entry ~= nil and s_IsVehicle then
						s_Entry.vehicle = { partition = s_Root.partition, instance = s_Item }
					end

					local s_Copy = nil
					s_Copy, s_CopyError = self:Add(s_Entry, s_CopyError)

					if s_Copy == nil then
						return nil, GameplayRecords:Name({ partition = l_Node.partition, instance = l_Guid }) ..
							' can\'t be separated: ' .. s_CopyError
					end

					s_Copies[l_Guid] = s_Copy

					if l_Node.object ~= nil then
						s_Copies[l_Node.object] = s_Copy.object
					end
				end
			end
		end
	end

	for _, l_Guid in ipairs(s_Graph.order) do
		for _, l_Edge in ipairs(s_OnPath[l_Guid] and s_Graph.into[l_Guid] or {}) do
			local s_From = s_Graph.nodes[l_Edge.from]

			if s_Copies[l_Guid] ~= nil and not (s_From.blueprint and s_From.object == l_Guid) then
				local s_Holder = s_Copies[l_Edge.from] or { partition = s_From.partition, instance = l_Edge.from }
				local s_Done, s_SetError = self:Set(s_Holder, l_Edge.field, s_Copies[l_Guid], { redirect = true })

				if s_Done == nil then
					return nil, s_SetError
				end
			end
		end
	end

	return s_Copies[s_Target]
end
