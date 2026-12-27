---@class LeftOutObjects
---What the last project load could not make: objects whose blueprint the level does not have, changes of level objects that
---are not in it, and changed parts of a placed prefab. The project keeps them. Each save writes them again, so they come
---back with the map, mod or game mode that has them. An author can take them out of the project.
LeftOutObjects = class 'LeftOutObjects'

local m_Logger = Logger('LeftOutObjects', false)

local KEPT, REMOVED = 'kept', 'removed'

function LeftOutObjects:__init()
	self:Reset()

	Events:Subscribe('Level:Destroy', self, self.Reset)
	NetEvents:Subscribe('LeftOutObjects:SetRemoved', self, self.OnSetRemoved)
end

local function Upper(p_Guid)
	return tostring(p_Guid):upper()
end

function LeftOutObjects:Reset()
	-- Guid -> saved object of the project that loads. A placed prefab has its changed parts in parts (AssetParts:GatherSaved).
	self.m_Saved = {}
	-- { text, object, isPlaced, isRemoved }. With isPlaced, the level has the prefab and only the objects in parts are left out.
	self.m_LeftOut = {}
	-- Saved object -> its entry in m_LeftOut
	self.m_LeftOutOf = {}
	-- { guid of the placed prefab, name } of the parts without changes. The save does not need them.
	self.m_UnchangedParts = {}
	-- What the Output Log says -> 'kept', 'removed', or '' when there is nothing to take out of the project
	self.m_Lines = {}
	-- Guid -> name of the objects that the last save wrote and the level does not have
	self.m_Written = {}
end

---A project starts to load.
---@param p_Objects table[] its saved objects (AssetParts:GatherSaved)
function LeftOutObjects:Begin(p_Objects)
	self:Reset()

	for _, l_Object in ipairs(p_Objects) do
		self.m_Saved[Upper(l_Object.guid)] = l_Object
	end
end

---The Output Log shows this text to every author.
function LeftOutObjects:Tell(p_Text)
	self.m_Lines[p_Text] = ''
end

---The same while the level runs.
function LeftOutObjects:TellNow(p_Text)
	self:Tell(p_Text)
	NetEvents:BroadcastLocal('LeftOutObjects:Line', p_Text, '')
end

---Text for the Output Log.
---@param p_IsKept boolean whether the next save writes it
---@param p_CanRemove boolean|nil
function LeftOutObjects:AddLine(p_Text, p_IsKept, p_CanRemove)
	local s_Start = p_IsKept and 'Not loaded, but still in the project: ' or 'Not loaded. It is removed from the project when you save: '
	local s_Line = s_Start .. p_Text
	self.m_Lines[s_Line] = self.m_Lines[s_Line] or p_CanRemove and KEPT or ''

	return s_Line
end

---Leaves out a whole saved object.
---@param p_Line string what AddLine gave
function LeftOutObjects:Add(p_Object, p_Line)
	local s_LeftOut = { text = p_Line, object = p_Object }
	table.insert(self.m_LeftOut, s_LeftOut)
	self.m_LeftOutOf[p_Object] = s_LeftOut
end

---@param p_Data table|nil the transfer data of the spawn that failed
function LeftOutObjects:AddObject(p_Guid, p_Text, p_Data)
	local s_Object = self.m_Saved[Upper(p_Guid)]

	if s_Object == nil or self.m_LeftOutOf[s_Object] ~= nil then
		return
	end

	-- The spawn may have moved these to the current version of the prefab.
	if p_Data ~= nil then
		s_Object.blueprintCtrRef, s_Object.overrides, s_Object.parts = p_Data.blueprintCtrRef, p_Data.overrides, p_Data.parts
	end

	-- A map that is not installed gives the reason only here.
	local s_Reference = s_Object.blueprintCtrRef or {}
	local s_Dependency = ProjectDependencies.m_States[tostring(s_Reference.partitionGuid):lower()]

	if s_Dependency ~= nil and s_Dependency.state == 'missing' then
		p_Text = p_Text .. ' Its map didn\'t load: ' .. s_Dependency.reason .. '.'
	end

	self:Add(s_Object, self:AddLine(p_Text, true, true))
end

---Leaves out an object that is inside one that the load left out.
---@return boolean isInside
function LeftOutObjects:AddInside(p_Guid)
	local s_Above = self:FindAbove(p_Guid)

	if s_Above == nil then
		return false
	end

	local s_Object = self.m_Saved[Upper(p_Guid)]

	if self.m_LeftOutOf[s_Object] == nil then
		self:Add(s_Object, s_Above.text)
	end

	return true
end

---A changed part of a prefab that the level has.
---@param p_Data table the transfer data of the prefab
function LeftOutObjects:AddPart(p_Data, p_Part, p_Text)
	table.insert(self.m_LeftOut, {
		text = self:AddLine(p_Text, true, true),
		isPlaced = true,
		object = {
			guid = p_Data.guid,
			blueprintCtrRef = p_Data.blueprintCtrRef,
			transform = p_Data.transform,
			isEnabled = p_Data.isEnabled,
			parts = { p_Part }
		}
	})
end

---A part that a placed prefab gives by itself when the level has it.
function LeftOutObjects:AddUnchangedPart(p_Data, p_Part, p_Text)
	self:AddLine(p_Text, true)
	table.insert(self.m_UnchangedParts, { guid = p_Data.guid, name = p_Part.name })
end

---The entry in m_LeftOut of the left out object that a saved object is in, or nil.
function LeftOutObjects:FindAbove(p_Guid)
	local s_Object = self.m_Saved[Upper(p_Guid)]
	local s_Parent = s_Object and s_Object.parentData and self.m_Saved[Upper(s_Object.parentData.guid)]

	if s_Parent == nil then
		return nil
	end

	return self.m_LeftOutOf[s_Parent] or self:FindAbove(s_Parent.guid)
end

---The saved objects of an entry in m_LeftOut, a prefab at the current version of its recipe.
local function ObjectsOf(p_LeftOut)
	local s_Object = p_LeftOut.object
	local s_Objects = {}

	AssetParts:Update(s_Object)

	if p_LeftOut.isPlaced then
		local s_Placed = GameObjectManager:GetGameObject(s_Object.guid)

		if s_Placed == nil or s_Placed.isDeleted then
			return s_Objects
		end

		for _, l_Part in ipairs(s_Object.parts) do
			l_Part.transform = ToWorld(ToLocal(AssetParts.AsTransform(l_Part.transform),
				AssetParts.AsTransform(s_Object.transform)), s_Placed.transform)
		end

		s_Object.transform = s_Placed.transform:Clone()
	else
		local s_Saved = AssetFactory.ShallowCopy(s_Object)
		s_Saved.parts = nil
		table.insert(s_Objects, s_Saved)
	end

	return table.move(s_Object.parts or {}, 1, #(s_Object.parts or {}), #s_Objects + 1, s_Objects)
end

---The saved objects that the project keeps.
---@return table[]
function LeftOutObjects:Kept()
	local s_Objects = {}

	for _, l_LeftOut in ipairs(self.m_LeftOut) do
		if not l_LeftOut.isRemoved then
			local s_Own = ObjectsOf(l_LeftOut)
			table.move(s_Own, 1, #s_Own, #s_Objects + 1, s_Objects)
		end
	end

	if #self.m_LeftOut == 0 then
		return s_Objects
	end

	-- The unchanged parts of a prefab of the game have no command. They lead from a changed part to the prefab.
	for l_Guid, l_Object in pairs(self.m_Saved) do
		if l_Object.origin == GameObjectOriginType.CustomChild and not l_Object.isDeleted then
			local s_Above = self:FindAbove(l_Guid)

			if s_Above ~= nil and not s_Above.isRemoved then
				table.insert(s_Objects, l_Object)
			end
		end
	end

	return s_Objects
end

---The objects of the level and those that the project keeps. The project needs what any of them uses.
---@return table[]
function LeftOutObjects:WithLevel()
	local s_Objects = self:Kept()

	for _, l_GameObject in pairs(GameObjectManager.m_GameObjects) do
		table.insert(s_Objects, l_GameObject)
	end

	return s_Objects
end

function LeftOutObjects:IsRemoved(p_Guid)
	local s_Object = self.m_Saved[Upper(p_Guid)]
	local s_LeftOut = s_Object and self.m_LeftOutOf[s_Object]

	return s_LeftOut ~= nil and s_LeftOut.isRemoved == true
end

---Adds what the project keeps to the objects of a save. One that the save has already wins.
---@param p_Saves table[]
function LeftOutObjects:AddToSave(p_Saves)
	local s_IsSaved = {}
	self.m_Written = {}

	for _, l_Saved in ipairs(p_Saves) do
		s_IsSaved[Upper(l_Saved.guid)] = true
	end

	for _, l_Object in ipairs(self:Kept()) do
		local s_Guid = Upper(l_Object.guid)

		if not s_IsSaved[s_Guid] then
			s_IsSaved[s_Guid] = true
			self.m_Written[s_Guid] = tostring(l_Object.name)
			table.insert(p_Saves, l_Object)
		end
	end
end

---The saved objects without those that the level does not have, for a build of the last save.
---@return table[] objects, string|nil text which ones are missing
function LeftOutObjects:TakeFrom(p_Saves)
	local s_Objects, s_Names, s_IsNamed = {}, {}, {}

	local function AddName(p_Name)
		if not s_IsNamed[p_Name] then
			s_IsNamed[p_Name] = true
			table.insert(s_Names, (p_Name:gsub('.*/', '')))
		end
	end

	for _, l_Saved in ipairs(p_Saves) do
		local s_Name = self.m_Written[Upper(l_Saved.guid)]

		if s_Name == nil then
			table.insert(s_Objects, l_Saved)
		elseif l_Saved.parentData == nil or self.m_Written[Upper(l_Saved.parentData.guid)] == nil then
			AddName(s_Name)
		end
	end

	for _, l_Part in ipairs(self.m_UnchangedParts) do
		local s_Placed = GameObjectManager:GetGameObject(l_Part.guid)

		if s_Placed ~= nil and not s_Placed.isDeleted then
			AddName(tostring(l_Part.name))
		end
	end

	if #s_Names == 0 then
		return s_Objects
	end

	return s_Objects, 'These objects aren\'t in the mod, because this level couldn\'t load them: ' .. table.concat(s_Names, ', ') ..
		'. The Output Log says why.'
end

---Takes the objects of a line out of the project, or puts them back.
function LeftOutObjects:OnSetRemoved(p_Player, p_Line, p_IsRemoved)
	if not ServerTransactionManager:IsPlayerReady(p_Player) or (self.m_Lines[p_Line] or '') == '' then
		return
	end

	for _, l_LeftOut in ipairs(self.m_LeftOut) do
		if l_LeftOut.text == p_Line then
			l_LeftOut.isRemoved = p_IsRemoved == true
		end
	end

	self.m_Lines[p_Line] = p_IsRemoved and REMOVED or KEPT
	m_Logger:Write((p_IsRemoved and 'Removed from the project: ' or 'Back in the project: ') .. p_Line)
	BuildTest:Changed()
	NetEvents:BroadcastLocal('LeftOutObjects:Line', p_Line, self.m_Lines[p_Line])
end

LeftOutObjects = LeftOutObjects()

return LeftOutObjects
