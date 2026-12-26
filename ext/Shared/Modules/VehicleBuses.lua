---@class VehicleBuses
---Knows when the last shot and effect of the old vehicles of a kind has ended. The game stops when their connections
---change or when a vehicle with other connections comes before that.
VehicleBuses = class 'VehicleBuses'

function VehicleBuses:__init()
	-- The guid of the VehicleEntityData -> the buses of the vehicles made from it, also those that ended since.
	self.m_Buses = {}

	Events:Subscribe('Level:Destroy', self, function() self.m_Buses = {} end)
end

---@param p_Data DataContainer VehicleEntityData
function VehicleBuses:Add(p_Data, p_Bus)
	local s_Data = tostring(p_Data.instanceGuid):lower()
	local s_Buses = self:Read(s_Data)
	table.insert(s_Buses, p_Bus)
	self.m_Buses[s_Data] = s_Buses
end

---@return EntityBus[]
function VehicleBuses:Read(p_Data)
	local s_Buses = {}

	for _, l_Bus in ipairs(self.m_Buses[p_Data] or {}) do
		-- One that ended has no values.
		if pcall(function() return l_Bus.instanceId end) then
			table.insert(s_Buses, l_Bus)
		end
	end

	return s_Buses
end

---@param p_Data table<string, boolean> guids of VehicleEntityData
---@return boolean
function VehicleBuses:HasAny(p_Data)
	for l_Data in pairs(p_Data) do
		if #self:Read(l_Data) > 0 then
			return true
		end
	end

	return false
end

---Takes the shots away that still fly. One that hits nothing flies for a minute.
function VehicleBuses:EndShots(p_Data)
	for l_Data in pairs(p_Data) do
		for _, l_Bus in ipairs(self:Read(l_Data)) do
			for _, l_Entity in ipairs(l_Bus.entities) do
				if l_Entity:Is('ServerProjectileEntity') then
					l_Entity:Destroy()
				end
			end
		end
	end
end

VehicleBuses = VehicleBuses()

return VehicleBuses
