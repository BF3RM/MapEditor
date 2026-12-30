---@class ModeBorders
-- The ready-made borders of a game mode, and the pictures that show them on the minimap.
local ModeBorders = {}
ModeBorders.__index = ModeBorders

local EbxEdits = require '__shared/EbxEdits'
local RushRules = require 'RushRules'

---The pictures of a build. requests gets those that Rime has to make.
---@param p_Seed string what their identifiers derive from
---@param p_Name string what their names begin with
---@param p_Center number[] the middle { x, z } of the minimap
---@param p_Size number the sides of the minimap in meters
function ModeBorders.Pictures(p_Seed, p_Name, p_Center, p_Size)
	return { seed = p_Seed, name = p_Name, center = p_Center, size = p_Size, requests = {}, byCorners = {} }
end

---@param p_Pictures table of Pictures. The modes of a build share them.
function ModeBorders.New(p_Objects, p_Pictures)
	return setmetatable({ objects = p_Objects, pictures = p_Pictures, hasTime = {} }, ModeBorders)
end

---The last border for an area ({ team, stage }). One for a team also counts for an area of all teams.
function ModeBorders:For(p_Area)
	for i = #self.objects, 1, -1 do
		local s_Values = self.objects[i].v

		if (p_Area.stage == nil or RushRules.StageOf(self.objects[i]) == p_Area.stage) and
			(s_Values.team == 'any' or p_Area.team == 'any' or s_Values.team == p_Area.team) then
			return self.objects[i]
		end
	end
end

---@param p_Points table[] { x, z }
function ModeBorders.Corners(p_Points)
	local s_Corners = {}

	for l_Index, l_Point in ipairs(p_Points) do
		s_Corners[l_Index] = { l_Point.x, l_Point.z }
	end

	return s_Corners
end

---The request for a picture, which shows the outside of a border on the minimap.
---@param p_Corners number[][] { x, z }
---@param p_Center number[] the middle { x, z } of the minimap
---@param p_Size number the sides of the minimap in meters
function ModeBorders.Request(p_Id, p_Name, p_Corners, p_Center, p_Size)
	return { id = p_Id, name = p_Name, corners = p_Corners, center = p_Center, size = p_Size }
end

---The asset that shows an area on the minimap: { partition, instance }. Areas with the same corners share one.
function ModeBorders:Picture(p_Corners)
	local s_Key = {}

	for l_Index, l_Corner in ipairs(p_Corners) do
		s_Key[l_Index] = ('%.17g %.17g'):format(l_Corner[1], l_Corner[2])
	end

	s_Key = table.concat(s_Key, ' ')
	local s_Pictures = self.pictures
	local s_Request = s_Pictures.byCorners[s_Key]

	if s_Request == nil then
		local s_End = '/border' .. #s_Pictures.requests
		local s_Seed = s_Pictures.seed .. s_End
		s_Request = ModeBorders.Request(EbxEdits.DeriveGuid(s_Seed):lower(), s_Pictures.name .. s_End, p_Corners, s_Pictures.center,
			s_Pictures.size)
		s_Request.instance = EbxEdits.DeriveGuid(s_Seed .. '/area'):lower()
		s_Pictures.byCorners[s_Key] = s_Request
		table.insert(s_Pictures.requests, s_Request)
	end

	return { partition = s_Request.id, instance = s_Request.instance }
end

return ModeBorders
