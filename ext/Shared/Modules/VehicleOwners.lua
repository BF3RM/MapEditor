---@class VehicleOwners
---Finds the object of a vehicle under the cursor. Only the server knows which object a vehicle belongs to.
VehicleOwners = class 'VehicleOwners'

-- The place of a moving vehicle is not quite the same on both sides.
local MAX_DISTANCE = 5.0

function VehicleOwners:__init()
	self:ResetVars()

	if SharedUtils:IsClientModule() then
		NetEvents:Subscribe('MapEditor:VehicleOwner', self, self.OnOwner)
		Events:Subscribe('MapEditor:VehicleAt', self, self.OnVehicleAt)
		Events:Subscribe('Level:Destroy', self, self.ResetVars)
	else
		NetEvents:Subscribe('MapEditor:FindVehicleOwner', self, self.OnFindOwner)
	end
end

function VehicleOwners:ResetVars()
	-- The instanceId of a vehicle -> the guid of its object.
	self.m_Guids = {}
	-- The key of a question -> what waits for the answer. For a vehicle under the cursor it is its instanceId.
	self.m_Waiting = {}
end

---Calls p_Found with the guid of the object, '' for a vehicle without one.
---@param p_Hit RayCastHit
---@param p_Found function
---@return boolean isVehicle
function VehicleOwners:Find(p_Hit, p_Found)
	local s_Vehicle = p_Hit.rigidBody ~= nil and p_Hit.rigidBody.userData or nil

	if s_Vehicle == nil or not s_Vehicle:Is('ClientVehicleEntity') then
		return false
	end

	local s_Id = s_Vehicle.instanceId
	local s_Guid = self.m_Guids[s_Id]

	if s_Guid ~= nil and GameObjectManager:GetGameObject(s_Guid) ~= nil then
		p_Found(s_Guid)
	elseif self.m_Waiting[s_Id] ~= nil then
		table.insert(self.m_Waiting[s_Id], p_Found)
	else
		self:Ask(s_Id, SpatialEntity(s_Vehicle).transform.trans, function(p_Guid)
			-- Without an object it is asked again, because the object can come later.
			self.m_Guids[s_Id] = p_Guid ~= '' and p_Guid or nil
			p_Found(p_Guid)
		end)
	end

	return true
end

function VehicleOwners:Ask(p_Id, p_Position, p_Found)
	self.m_Waiting[p_Id] = { p_Found }
	NetEvents:SendLocal('MapEditor:FindVehicleOwner', p_Id, p_Position)
end

---The WebUI asks for the vehicle at a place.
---@param p_Json string { id, point }
function VehicleOwners:OnVehicleAt(p_Json)
	local s_Request = json.decode(p_Json)
	local s_Point = s_Request.point

	self:Ask('request ' .. s_Request.id, Vec3(s_Point.x, s_Point.y, s_Point.z), function(p_Guid)
		WebUpdater:Reply(s_Request.id, { guid = p_Guid })
	end)
end

function VehicleOwners:OnOwner(p_Id, p_Guid)
	local s_Waiting = self.m_Waiting[p_Id] or {}
	self.m_Waiting[p_Id] = nil

	for _, l_Found in ipairs(s_Waiting) do
		l_Found(p_Guid)
	end
end

function VehicleOwners:OnFindOwner(p_Player, p_Id, p_Position)
	local s_Guid = ''
	local s_Nearest = MAX_DISTANCE
	local s_Iterator = EntityManager:GetIterator('ServerVehicleEntity')
	local s_Entity = s_Iterator:Next()

	while s_Entity ~= nil do
		local s_Owner = GameObjectManager.m_EntityOwners[s_Entity.instanceId]
		local s_Distance = SpatialEntity(s_Entity).transform.trans:Distance(p_Position)

		if s_Owner ~= nil and not s_Owner.isDeleted and s_Distance < s_Nearest then
			s_Guid, s_Nearest = tostring(s_Owner.guid), s_Distance
		end

		s_Entity = s_Iterator:Next()
	end

	NetEvents:SendToLocal('MapEditor:VehicleOwner', p_Player, p_Id, s_Guid)
end

VehicleOwners = VehicleOwners()

return VehicleOwners
