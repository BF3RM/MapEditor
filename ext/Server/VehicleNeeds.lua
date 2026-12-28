---@class VehicleNeeds
---What the parts of a vehicle need from each other. Without it the server or the clients end when the vehicle spawns or drives.
---Every vehicle of the project has it after each change, so a change that takes something away is refused.
VehicleNeeds = class 'VehicleNeeds'

local EbxEdits = require '__shared/EbxEdits'

-- An array of the game has no elements where the data has none.
local function m_Parts(p_Holder, p_IsUsed, p_Parts)
	for _, l_Part in ipairs(p_Holder.components) do
		local s_Part = EbxEdits.Typed(l_Part)
		local s_IsPart = s_Part:Is('ComponentData')
		local s_IsUsed = p_IsUsed and not (s_IsPart and s_Part.excluded)
		table.insert(p_Parts, { data = s_Part, isUsed = s_IsUsed })

		if s_IsPart then
			m_Parts(s_Part, s_IsUsed, p_Parts)
		end
	end

	return p_Parts
end

-- 'EngineComponentData' as the graph shows it: 'Engine Component'.
local function m_Name(p_Name)
	return (p_Name:gsub('Data$', ''):gsub('(%l)(%u)', '%1 %2'))
end

---@return string|nil
local function m_MissingValue(p_Part)
	for _, l_Field in ipairs(GraphTypes.TABLE.needs[p_Part.typeInfo.name] or {}) do
		if p_Part[firstToLower(l_Field)] == nil then
			return m_Name(p_Part.typeInfo.name) .. ' needs ' .. m_Name(l_Field) .. '.'
		end
	end

	return nil
end

-- A fixed vehicle, such as an anti-air gun, never moves.
local function m_CanMove(p_Vehicle)
	for _, l_Body in ipairs(p_Vehicle.physicsData ~= nil and PhysicsEntityData(p_Vehicle.physicsData).rigidBodies or {}) do
		local s_Body = RigidBodyData(l_Body)

		if s_Body.rigidBodyType == RigidBodyType.RBTypeCollision and s_Body.motionType ~= RigidBodyMotionType.RigidBodyMotionType_Fixed then
			return true
		end
	end

	return false
end

---@param p_Chassis DataContainer the body
---@return string|nil
local function m_EngineProblem(p_Config, p_Chassis, p_CanMove)
	local s_Vehicle, s_Gearbox = VehicleConfigData(p_Chassis.vehicleConfig), GearboxConfigData(p_Chassis.gearboxConfig)

	if p_CanMove and p_Config:Is('PropellerEngineConfigData') and p_Config.propellerType == PropellerType.PropellerType_Rotor and
		p_Config.rotorConfig == nil and #s_Vehicle.stabilizers == 0 then
		return 'This engine needs stabilizers. First add SPPitchAngle and SPRollAngle to Stabilizers in Vehicle Config.'
	elseif p_Config:Is('JetEngineConfigData') and not s_Vehicle.useGearbox and
		(#s_Gearbox.forwardGearRatios == 0 or #s_Gearbox.reverseGearRatios == 0) then
		return 'This engine needs Use Gearbox, or a number in Forward Gear Ratios and in Reverse Gear Ratios.'
	end

	return nil
end

---@return boolean
local function m_NeedsEngine(p_Wheel)
	local s_Config = WheelConfigData(p_Wheel.config)

	return p_Wheel.physicsType == WheelPhysicsType.wptNormal and s_Config.drivingType ~= 0 and
		(#s_Config.transmissionLoss > 0 or s_Config.adjustWheelRotation)
end

---@param p_Blueprint DataContainer
---@return string|nil problem
function VehicleNeeds:Problem(p_Blueprint)
	if not p_Blueprint:Is('VehicleBlueprint') then
		return nil
	end

	local s_Vehicle = VehicleEntityData(VehicleBlueprint(p_Blueprint).object)
	local s_Chassis, s_HasSeat = nil, false
	local s_Engines, s_Wheels = {}, {}

	for _, l_Part in ipairs(m_Parts(s_Vehicle, true, {})) do
		if l_Part.data:Is('EntryComponentData') then
			if not s_HasSeat and not l_Part.isUsed then
				return 'You can\'t remove the first seat.'
			end

			s_HasSeat = true
		end

		if l_Part.isUsed then
			local s_Problem = m_MissingValue(l_Part.data)

			if s_Problem ~= nil then
				return s_Problem
			elseif l_Part.data:Is('ChassisComponentData') then
				s_Chassis = l_Part.data
			elseif l_Part.data:Is('EngineComponentData') then
				table.insert(s_Engines, EbxEdits.Typed(l_Part.data.config))
			elseif l_Part.data:Is('WheelComponentData') then
				table.insert(s_Wheels, l_Part.data)
			end
		end
	end

	local s_CanMove = m_CanMove(s_Vehicle)

	for _, l_Config in ipairs(s_Engines) do
		local s_Problem = m_EngineProblem(l_Config, s_Chassis, s_CanMove)

		if s_Problem ~= nil then
			return s_Problem
		end
	end

	for _, l_Wheel in ipairs(s_Wheels) do
		if m_NeedsEngine(l_Wheel) and s_Engines[WheelConfigData(l_Wheel.config).engineIndex + 1] == nil then
			return 'The wheels need an engine. Add the new one first, then remove the old one.'
		end
	end

	return nil
end

---The problem of a blueprint with records that the running level does not have.
---@param p_Records table[]
---@return string|nil
function VehicleNeeds:ProblemWith(p_Blueprint, p_Records)
	if not p_Blueprint:Is('VehicleBlueprint') then
		return nil
	end

	local s_Guid = Guid(EbxEdits.DeriveGuid('needs/' .. tostring(p_Blueprint.instanceGuid)))

	return self:Problem(VehicleBlueprint((EbxEdits.ClonePath(p_Blueprint, p_Records, s_Guid))))
end

---The problem that a placed vehicle has with p_Records, id -> record, as its own.
---@return string|nil
function VehicleNeeds:ProblemOfObject(p_Object, p_Records)
	local s_Layer = BlueprintRecords:GetBlueprintLayerOps(p_Object.blueprintCtrRef.instanceGuid)

	return self:ProblemWith(p_Object.blueprintCtrRef:Get(), (GameObject.RecordsWithLayer(s_Layer, p_Records)))
end

---Tells the author that a load did not use the changes of a vehicle.
function VehicleNeeds:Tell(p_Blueprint, p_Problem)
	LeftOutObjects:Tell(('Your changes to %s aren\'t used. They\'re still in the project. %s'):format(p_Blueprint.name:lastSegment(), p_Problem))
end

---Why the project cannot be built.
---@return string[]
function VehicleNeeds:Problems()
	local s_Problems = {}

	for _, l_Held in ipairs(GameplayEdits:HeldVehicles()) do
		table.insert(s_Problems, l_Held.vehicle:lastSegment() .. ': ' .. l_Held.problem)
	end

	local s_Shared = {}

	for _, l_Record in ipairs(BlueprintRecords:ExportBlueprintLayer()) do
		local s_Guid = tostring(l_Record.target.instance)
		s_Shared[s_Guid] = s_Shared[s_Guid] or {}
		table.insert(s_Shared[s_Guid], l_Record)
	end

	for l_Guid, l_Records in pairs(s_Shared) do
		local s_Blueprint = ResourceManager:SearchForInstanceByGuid(Guid(l_Guid))
		local s_Problem = s_Blueprint ~= nil and self:ProblemWith(s_Blueprint, l_Records) or nil

		if s_Problem ~= nil then
			table.insert(s_Problems, VehicleBlueprint(s_Blueprint).name:lastSegment() .. ': ' .. s_Problem)
		end
	end

	for _, l_Object in pairs(GameObjectManager.m_GameObjects) do
		if not l_Object.isDeleted and next(l_Object.overrides or {}) ~= nil and VehiclePreview:IsNetworkedBlueprint(l_Object) then
			local s_Problem = self:ProblemOfObject(l_Object, l_Object.overrides)

			if s_Problem ~= nil then
				table.insert(s_Problems, tostring(l_Object.name) .. ': ' .. s_Problem)
			end
		end
	end

	table.sort(s_Problems)

	return s_Problems
end

VehicleNeeds = VehicleNeeds()

return VehicleNeeds
