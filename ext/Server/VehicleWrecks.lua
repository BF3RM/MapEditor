---@class VehicleWrecks
---What stays of a destroyed vehicle. Some parts of a vehicle leave a wreck each when its health is gone, on most vehicles
---only the body does.
VehicleWrecks = class 'VehicleWrecks'

local EbxEdits = require '__shared/EbxEdits'

local FIELD = 'SpawnedBangerBlueprint'
local COPY_FIELD = 'CopyDamageToBanger'

function VehicleWrecks:__init()
	GameplayEdits:AddOp('vehicleWrecks', function(_, p_Args) return self:Read(p_Args.vehicle) end, true)
	GameplayEdits:AddOp('setVehicleWreck', function(...) return self:Set(...) end)
end

---The records of a vehicle that can name a wreck, the body first: { target, wreck, stock, copies = the wreck
---lacks the parts that the vehicle lost }.
---@return table[]|nil parts, string|nil error
local function m_Parts(p_Vehicle)
	local s_Blueprint, s_Error = VehicleRecords:Blueprint(p_Vehicle)

	if s_Blueprint == nil then
		return nil, s_Error
	end

	local s_Parts = {}

	-- VehicleRecords:Tree reads far more, and the question needs the parts of every vehicle of the level.
	local function Visit(p_Components)
		for _, l_Component in ipairs(p_Components) do
			local s_IsBody = l_Component:Is('ChassisComponentData')

			for _, l_State in ipairs(l_Component:Is('PartComponentData') and PartComponentData(l_Component).healthStates or {}) do
				local s_Target = EbxEdits.Reference(l_State)
				local s_Original = GameplayEdits:OriginalOf(s_Target)
				local s_Stock = GameplayEdits:StockValue(s_Original, FIELD)

				if s_Stock ~= nil and not EbxEdits.IsNullReference(s_Stock) then
					table.insert(s_Parts, s_IsBody and 1 or #s_Parts + 1,
						{ target = s_Target, wreck = GameplayEdits:CurrentValue(s_Target, FIELD), stock = s_Stock,
							copies = GameplayEdits:StockValue(s_Original, COPY_FIELD) })
				end
			end

			-- Not every member is a component.
			Visit(l_Component:Is('ComponentData') and ComponentData(l_Component).components or {})
		end
	end

	Visit(VehicleEntityData(s_Blueprint.object).components)

	return s_Parts
end

---The wrecks of a vehicle, and the vehicles of this level whose wreck it can have.
---@return table|nil result { from = the vehicle of the level whose wreck it has, choices, both { partition, instance, name },
---lasts = seconds that the wreck stays }. from is nil when it has its own wreck. Without choices it leaves nothing.
function VehicleWrecks:Read(p_Vehicle)
	local s_Parts, s_Error = m_Parts(p_Vehicle)

	if s_Parts == nil then
		return nil, s_Error
	end

	local s_Result = { choices = {}, lasts = 0 }

	for _, l_Part in ipairs(s_Parts) do
		local s_Wreck = EbxEdits.Typed(EbxEdits.Find(l_Part.wreck)).object
		s_Result.lasts = math.max(s_Result.lasts, s_Wreck:Is('BangerEntityData') and BangerEntityData(s_Wreck).timeToLive or 0)
	end

	local s_Stock = GameplayEdits:OriginalOf({ partition = p_Vehicle.partition, instance = tostring(p_Vehicle.instance):lower() })

	for _, l_Row in ipairs(s_Parts[1] ~= nil and GameplayCatalog:List('vehicle').rows or {}) do
		local s_Other = l_Row.origin == 'game' and l_Row.instance:lower() ~= s_Stock.instance and m_Parts(l_Row) or {}

		if s_Other[1] ~= nil then
			local s_Choice = { partition = l_Row.partition, instance = l_Row.instance, name = l_Row.name }
			table.insert(s_Result.choices, s_Choice)

			if s_Parts[1].wreck.instance == s_Other[1].stock.instance and s_Parts[1].wreck.instance ~= s_Parts[1].stock.instance then
				s_Result.from = s_Choice
			end
		end
	end

	return s_Result
end

---{ vehicle, from }: from is the vehicle whose wreck it gets, nil for its own.
---@return boolean|nil ok, string|nil error
function VehicleWrecks:Set(p_Op, p_Args)
	local s_Parts, s_Error = m_Parts(p_Args.vehicle)
	local s_Others = {}

	if s_Parts ~= nil and p_Args.from ~= nil then
		s_Others, s_Error = m_Parts(p_Args.from)
	end

	if s_Parts == nil or s_Others == nil then
		return nil, s_Error
	elseif s_Parts[1] == nil then
		return nil, 'This vehicle leaves no wreck.'
	elseif p_Args.from ~= nil and s_Others[1] == nil then
		return nil, 'That vehicle leaves no wreck.'
	end

	p_Op.m_Args.scope = 'vehicle'

	for i, l_Part in ipairs(s_Parts) do
		local s_Own, s_OwnError = p_Op:Own(p_Args.vehicle, l_Part.target)
		local s_Done = s_Own

		if s_Own ~= nil then
			-- A part cannot be told to leave nothing, so one that the other vehicle does not have keeps its own wreck.
			s_Done, s_OwnError = p_Op:Set(s_Own, FIELD, s_Others[i] ~= nil and s_Others[i].stock or l_Part.stock)
		end

		if s_Done then
			-- The parts have other numbers in the wreck of another vehicle. It could lose its body and fall through the ground.
			s_Done, s_OwnError = p_Op:Set(s_Own, COPY_FIELD, s_Others[i] == nil and l_Part.copies)
		end

		if not s_Done then
			return nil, s_OwnError
		end
	end

	return true
end

VehicleWrecks = VehicleWrecks()

return VehicleWrecks
