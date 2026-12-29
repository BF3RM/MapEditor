---@class SelectionCollision
---Draws the collision of the selected objects as lines: what vehicles and other objects bump into. Soldiers and bullets can
---have another shape.
SelectionCollision = class 'SelectionCollision'

local COLOR = Vec4(0.1, 1.0, 0.4, 1.0)

function SelectionCollision:__init()
	-- What the last frame drew, by the entity of the object. One without a collision has no lines.
	self.m_Drawn = {}
end

---@return Entity|nil
local function FindVehicle(p_NetworkId)
	for _, l_Vehicle in ipairs(EntitiesOfType('ClientVehicleEntity')) do
		if l_Vehicle.bus.networkId == p_NetworkId then
			return l_Vehicle
		end
	end
end

---The lines already have the scale of the collision, which is negative on the left axis for each mirrored place.
local function WithoutScale(p_Place)
	local s_Side = p_Place.left:Cross(p_Place.up):Dot(p_Place.forward) < 0 and -1 or 1

	return LinearTransform(p_Place.left:Normalize() * s_Side, p_Place.up:Normalize(), p_Place.forward:Normalize(),
		p_Place.trans)
end

---The lines are in the axes of the entity and already have the scale of the collision, so they are made once for each spawn.
---@return table|nil nothing for an entity that is not on the client, no lines for one without a collision
local function Create(p_GameEntity)
	local s_Entity = p_GameEntity.entity

	if s_Entity == nil and p_GameEntity.networkId ~= nil then
		s_Entity = FindVehicle(p_GameEntity.networkId)
	end

	if s_Entity == nil then
		return nil
	end

	local s_Body = s_Entity:Is('ClientPhysicsEntity') and PhysicsEntity(s_Entity).physicsEntityBase or nil

	return {
		entity = s_Body and SpatialEntity(s_Entity),
		spawnCount = p_GameEntity.spawnCount,
		lines = s_Body and s_Body:GetCollisionLines(),
	}
end

function SelectionCollision:DrawObject(p_GameObject, p_Drawn)
	if not p_GameObject.isEnabled then
		return
	end

	for _, l_GameEntity in pairs(p_GameObject.gameEntities or {}) do
		-- An entity that the game freed raises an error.
		pcall(function()
			local s_Collision = self.m_Drawn[l_GameEntity]

			if s_Collision == nil or s_Collision.spawnCount ~= l_GameEntity.spawnCount then
				s_Collision = Create(l_GameEntity)
			end

			if s_Collision ~= nil and s_Collision.lines ~= nil then
				LevelView:DrawLines(s_Collision.lines, WithoutScale(s_Collision.entity.transform), COLOR)
			end

			p_Drawn[l_GameEntity] = s_Collision
		end)
	end

	for _, l_Child in pairs(p_GameObject.children or {}) do
		self:DrawObject(l_Child, p_Drawn)
	end
end

---@param p_Guids table<string, boolean> the objects to show
function SelectionCollision:OnDraw(p_Guids)
	local s_Drawn = {}

	for l_Guid, _ in pairs(p_Guids) do
		local s_GameObject = GameObjectManager:GetGameObject(l_Guid)

		if s_GameObject ~= nil then
			self:DrawObject(s_GameObject, s_Drawn)
		end
	end

	self.m_Drawn = s_Drawn
end

SelectionCollision = SelectionCollision()

return SelectionCollision
