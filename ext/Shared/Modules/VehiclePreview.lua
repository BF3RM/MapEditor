---@class VehiclePreview
---Instance edits of NETWORKED blueprints (vehicles). A vehicle in the world keeps the containers it was built from, and
---the clone of an instance edit has no network id that every player knows, so such an edit has no live view: it is
---recorded and built per instance. The vehicle editor changes the vehicle itself or a copy with ids (RegisteredCopies).
---Apply to Blueprint writes the shared blueprint with EbxEdits.Replace on the server
---(BlueprintRecords:SetBlueprintRecords), so vehicles spawned after it carry the value.
VehiclePreview = class 'VehiclePreview'

---@type Logger
local m_Logger = Logger('VehiclePreview', false)

function VehiclePreview:__init()
	-- Set while Apply or a spawn is running, see Show.
	self.m_Suspended = false
	self.m_SuspendTicks = 0

	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
end

-- Suspend and Resume are paired around Apply, but Lua has no finally: time a suspension out instead of trusting the
-- pairing.
function VehiclePreview:OnEngineUpdate()
	if not self.m_Suspended then
		return
	end

	self.m_SuspendTicks = self.m_SuspendTicks + 1

	if self.m_SuspendTicks > 300 then
		m_Logger:Warning('Suspended for 300 ticks: Apply probably threw. Resuming.')
		self:Resume()
	end
end

function VehiclePreview:OnLevelDestroy()
	self:Resume()
end

---Is this object's blueprint one the engine builds as a networked entity (vehicles)?
function VehiclePreview:IsNetworkedBlueprint(p_GameObject)
	local s_Ok, s_Networked = pcall(function()
		local s_Ref = p_GameObject.blueprintCtrRef

		if s_Ref == nil then
			return false
		end

		local s_Blueprint = ResourceManager:FindInstanceByGuid(
			Guid(tostring(s_Ref.partitionGuid)), Guid(tostring(s_Ref.instanceGuid)))

		if s_Blueprint == nil then
			return false
		end

		return _G[s_Blueprint.typeInfo.name](s_Blueprint).needNetworkId == true
	end)

	return s_Ok and s_Networked == true
end

---Whether the refresh of a networked object after an edit is handled. It is, by showing nothing, except on the
---server while Apply or a spawn runs: then the caller refreshes the object by Disable/Enable.
function VehiclePreview:Show(p_GameObject)
	return SharedUtils:IsClientModule() or not self.m_Suspended
end

function VehiclePreview:Suspend()
	self.m_Suspended = true
	self.m_SuspendTicks = 0
end

function VehiclePreview:Resume()
	self.m_Suspended = false
	self.m_SuspendTicks = 0
end

VehiclePreview = VehiclePreview()
