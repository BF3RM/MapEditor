---@class SelectedParts
---Draws a box around the parts of a vehicle that are selected in its graph, on every vehicle of the level that has them.
SelectedParts = class 'SelectedParts'

-- For a part that nobody sees, such as a seat or a hinge.
local SMALL = AxisAlignedBox(Vec3(-0.05, -0.05, -0.05), Vec3(0.05, 0.05, 0.05))

function SelectedParts:__init()
	self.m_Guids = {}
	self.m_Found = {}
end

---@param p_Guids string[] the records of the parts, in lower case
function SelectedParts:Set(p_Guids)
	self.m_Guids = {}

	for _, l_Guid in ipairs(p_Guids) do
		self.m_Guids[l_Guid] = true
	end

	self:Find()
end

---Finds the parts again, because an edit can give a vehicle new ones.
function SelectedParts:Find()
	self.m_Found = {}

	if next(self.m_Guids) == nil then
		return
	end

	local s_Iterator = EntityManager:GetIterator('ClientVehicleEntity')
	local s_Vehicle = s_Iterator:Next()

	while s_Vehicle ~= nil do
		for _, l_Part in pairs(ControllableEntity(s_Vehicle).components) do
			if self.m_Guids[tostring(l_Part.componentData.instanceGuid):lower()] then
				table.insert(self.m_Found, l_Part)
			end
		end

		s_Vehicle = s_Iterator:Next()
	end
end

---@param p_DrawBounds fun(p_Box: AxisAlignedBox, p_Transform: LinearTransform, p_Color: Vec4)
---@param p_Color Vec4
function SelectedParts:OnDraw(p_DrawBounds, p_Color)
	for _, l_Part in ipairs(self.m_Found) do
		-- A part that the game freed raises an error.
		pcall(function()
			p_DrawBounds(l_Part.localBoundingBox or SMALL, l_Part.computedWorldTransform, p_Color)
		end)
	end
end

SelectedParts = SelectedParts()

return SelectedParts
