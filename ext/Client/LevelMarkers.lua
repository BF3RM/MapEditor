---@class LevelMarkers
---Finds the parts of objects that have a place in the level but nothing to see: vehicle spawns, spawn points,
---capture points, triggers and placed logic (GH #392). NativeViewport draws a marker for each.
---
---They are read from the data of the blueprint. The entities cannot tell, because the server makes most of them and
---the client has no handle to those.
LevelMarkers = class 'LevelMarkers'

-- How far markers are shown while the draw distance of the Overlays menu is unlimited, and how many at once. A level
-- of the game has hundreds.
local DEFAULT_DISTANCE = 250.0
local MAX_SHOWN = 80
-- Frames between two searches for the nearest ones.
local REFRESH_FRAMES = 15

-- Type name of the data (Lua pattern) and label.
local KINDS = {
	{ '^VehicleSpawnReferenceObjectData$', 'Vehicle spawn' },
	{ '^CharacterSpawnReferenceObjectData$', 'Character spawn' },
	{ '^AlternateSpawnEntityData$', 'Spawn point' },
	{ '^CapturePointEntityData$', 'Capture point' },
	{ '^ObjectiveEntityData$', 'Objective' },
	{ 'AreaTriggerEntityData$', 'Trigger' },
	{ '^GeometryTriggerEntityData$', 'Trigger' },
}

-- Everything in these is one object for the editor, so a click on a marker would select a whole part of the level.
local CONTAINERS = { WorldPartData = true, SubWorldData = true, LevelData = true }

---The last part of the name of a blueprint.
---@param p_Name string|nil
---@return string
function LevelMarkers.ShortName(p_Name)
	return tostring(p_Name or ''):match('[^/]*$')
end

function LevelMarkers:__init()
	Events:Subscribe('GameObjectManager:GameObjectReady', self, self.Add)
	Events:Subscribe('Level:Destroy', self, self.Reset)
	self:Reset()
end

function LevelMarkers:Reset()
	self.m_Parts = {}   -- blueprint guid -> list of { label, place }
	self.m_Entries = {} -- object guid -> { object, parts, clickable, transform, [1..n] markers }
	self.m_Shown = {}
	self.m_Tick = 0
end

local function LabelOf(p_TypeName)
	for _, l_Kind in ipairs(KINDS) do
		if p_TypeName:find(l_Kind[1]) then
			return l_Kind[2]
		end
	end
end

---The parts of a prefab, world part or sub level that need a marker, with their place in it.
local function ReadParts(p_Ref)
	local s_Parts = {}
	local s_Instance = ResourceManager:FindInstanceByGuid(Guid(tostring(p_Ref.partitionGuid)), Guid(tostring(p_Ref.instanceGuid)))

	if s_Instance == nil or not s_Instance:Is('PrefabBlueprint') then
		return s_Parts
	end

	for _, l_Member in pairs(PrefabBlueprint(s_Instance).objects) do
		-- The arrays of the game can have empty entries.
		local s_Label = l_Member ~= nil and LabelOf(l_Member.typeInfo.name)

		if s_Label then
			local s_Place

			if l_Member:Is('ReferenceObjectData') then
				local s_Reference = ReferenceObjectData(l_Member)
				s_Place = s_Reference.blueprintTransform

				if s_Reference.blueprint ~= nil and not s_Reference.blueprint.isLazyLoaded then
					s_Label = s_Label .. ': ' .. LevelMarkers.ShortName(Blueprint(s_Reference.blueprint).name)
				end
			else
				s_Place = SpatialEntityData(l_Member).transform
			end

			-- A trigger of a world part without a place gets it from a shape elsewhere.
			local s_Trans = s_Place.trans
			local s_HasPlace = not CONTAINERS[p_Ref.typeName] or s_Trans.x ~= 0 or s_Trans.y ~= 0 or s_Trans.z ~= 0

			if s_HasPlace then
				table.insert(s_Parts, { label = s_Label, place = s_Place:Clone() })
			end
		end
	end

	return s_Parts
end

---Called when an object is in the editor: from the level, a save or placed. Its children come with it.
---@param p_GameObject GameObject
function LevelMarkers:Add(p_GameObject)
	for _, l_Child in pairs(p_GameObject.children or {}) do
		self:Add(l_Child)
	end

	local s_Guid = tostring(p_GameObject.guid)
	local s_Ref = p_GameObject.blueprintCtrRef
	self.m_Entries[s_Guid] = nil

	-- Placeholders have a marker of their own.
	if s_Ref == nil or s_Ref.instanceGuid == nil or p_GameObject.isPlaceholder then
		return
	end

	local s_Key = tostring(s_Ref.instanceGuid)
	local s_Parts = self.m_Parts[s_Key]

	if s_Parts == nil then
		-- Not every blueprint of the server is loaded here.
		local s_Ok, s_Result = pcall(ReadParts, s_Ref)
		s_Parts = s_Ok and s_Result or {}
		self.m_Parts[s_Key] = s_Parts
	end

	-- Logic that someone placed. The level's own is left out: it is mostly at the origin of the map.
	if #s_Parts == 0 and s_Ref.typeName == 'LogicPrefabBlueprint' and p_GameObject.origin == GameObjectOriginType.Custom then
		s_Parts = { { label = LevelMarkers.ShortName(p_GameObject.name) } }
	end

	if #s_Parts > 0 then
		self.m_Entries[s_Guid] = { object = p_GameObject, parts = s_Parts, clickable = not CONTAINERS[s_Ref.typeName] }
	end
end

---Works out where the markers of an object are, after it moved.
local function Place(p_Entry, p_Guid)
	p_Entry.transform = p_Entry.object.transform

	for i, l_Part in ipairs(p_Entry.parts) do
		p_Entry[i] = {
			guid = p_Guid,
			label = l_Part.label,
			clickable = p_Entry.clickable,
			transform = l_Part.place and ToWorld(l_Part.place, p_Entry.transform) or p_Entry.transform,
		}
	end
end

---The nearest markers to a point.
---@param p_Eye Vec3
---@param p_MaxDistance number 0 = unlimited
---@return table[] { guid, label, clickable, transform }
function LevelMarkers:Nearest(p_Eye, p_MaxDistance)
	self.m_Tick = self.m_Tick - 1

	if self.m_Tick > 0 then
		return self.m_Shown
	end

	self.m_Tick = REFRESH_FRAMES
	local s_Farthest = (p_MaxDistance > 0 and p_MaxDistance or DEFAULT_DISTANCE) ^ 2
	local s_Found = {}

	for l_Guid, l_Entry in pairs(self.m_Entries) do
		local s_Object = l_Entry.object

		if GameObjectManager.m_GameObjects[l_Guid] ~= s_Object then
			self.m_Entries[l_Guid] = nil
		elseif not s_Object.isDeleted and s_Object.isEnabled ~= false and s_Object.transform ~= nil then
			if not rawequal(l_Entry.transform, s_Object.transform) then
				Place(l_Entry, l_Guid)
			end

			for _, l_Marker in ipairs(l_Entry) do
				local s_Trans = l_Marker.transform.trans
				local x, y, z = s_Trans.x - p_Eye.x, s_Trans.y - p_Eye.y, s_Trans.z - p_Eye.z
				l_Marker.distance = x * x + y * y + z * z

				if l_Marker.distance <= s_Farthest then
					table.insert(s_Found, l_Marker)
				end
			end
		end
	end

	table.sort(s_Found, function(a, b) return a.distance < b.distance end)

	for i = MAX_SHOWN + 1, #s_Found do
		s_Found[i] = nil
	end

	self.m_Shown = s_Found

	return s_Found
end

---Forget the last search, so that the next call of Nearest looks again.
function LevelMarkers:Refresh()
	self.m_Tick = 0
end

---The first marker along a ray.
---@param p_Markers table[] { guid, transform, clickable }
---@param p_Origin Vec3
---@param p_Direction Vec3 unit vector
---@return string|nil guid, number|nil distance
function LevelMarkers.Pick(p_Markers, p_Origin, p_Direction)
	local s_Guid, s_Distance

	for _, l_Marker in ipairs(p_Markers) do
		if l_Marker.clickable then
			-- The middle of the 2 m high box.
			local c, u = l_Marker.transform.trans, l_Marker.transform.up
			local x, y, z = c.x + u.x - p_Origin.x, c.y + u.y - p_Origin.y, c.z + u.z - p_Origin.z
			local s_Along = x * p_Direction.x + y * p_Direction.y + z * p_Direction.z
			local s_Beside = x * x + y * y + z * z - s_Along * s_Along
			local s_Radius = math.max(0.9, s_Along * 0.01)

			if s_Along > 0 and s_Beside < s_Radius * s_Radius and (s_Distance == nil or s_Along < s_Distance) then
				s_Guid, s_Distance = l_Marker.guid, s_Along
			end
		end
	end

	return s_Guid, s_Distance
end

LevelMarkers = LevelMarkers()

return LevelMarkers
