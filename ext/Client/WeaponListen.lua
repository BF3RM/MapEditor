---@class WeaponListen
---Plays a loaded sound of a weapon or a vehicle for the author, as the game would: a sound entity at the camera gets the
---events and parameters. Nobody else hears it.
WeaponListen = class 'WeaponListen'

-- How long the last recording may play.
local TAIL_SECONDS = 8

function WeaponListen:__init()
	Events:Subscribe('MapEditor:WeaponListen', self, self.OnRequest)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	Events:Subscribe('Level:Destroy', self, self.Stop)
end

function WeaponListen:Stop()
	if self.m_Entity ~= nil then
		self.m_Entity:Destroy()
	end

	self.m_Entity = nil
	self.m_Events = nil
end

---{ sound, distance in meters, parameters = name -> number, events = { { name, time in seconds, parameters } } in order }.
---The parameters of an event count from its time on.
function WeaponListen:OnRequest(p_Json)
	local s_Request = json.decode(p_Json)
	self:Stop()

	if not Gameplay.m_IsLevelLoaded then
		WebUpdater:Reply(s_Request.id, { error = 'Level unloaded' })
		return
	end

	local s_Sound = ResourceManager:FindInstanceByGuid(Guid(s_Request.sound.partition), Guid(s_Request.sound.instance))

	if s_Sound == nil then
		WebUpdater:Reply(s_Request.id, { error = 'This sound is not loaded in the level.' })
		return
	end

	local s_Transform = ClientUtils:GetCameraTransform():Clone()
	-- The camera looks along its negative forward axis.
	s_Transform.trans = s_Transform.trans - s_Transform.forward * s_Request.distance

	-- A sound entity takes its place from its data alone.
	local s_Data = SoundEntityData()
	s_Data.sound = SoundAsset(s_Sound)
	s_Data.transform = s_Transform

	local s_Entity = EntityManager:CreateEntity(s_Data, s_Transform)

	if s_Entity == nil then
		WebUpdater:Reply(s_Request.id, { error = 'The game could not play this sound.' })
		return
	end

	s_Entity:Init(Realm.Realm_Client, true)

	self.m_Entity = s_Entity
	self.m_Events = s_Request.events
	self.m_Parameters = s_Request.parameters
	self.m_Time = 0
	WebUpdater:Reply(s_Request.id, {})
end

function WeaponListen:OnEngineUpdate(p_Delta)
	if self.m_Entity == nil then
		return
	end

	self.m_Time = self.m_Time + p_Delta

	if #self.m_Events == 0 then
		if self.m_Time > TAIL_SECONDS then
			self:Stop()
		end

		return
	end

	-- Events of the same time go out together, as in the game. The entity drops a sound that does not play yet.
	while #self.m_Events > 0 and self.m_Events[1].time <= self.m_Time do
		local s_Event = table.remove(self.m_Events, 1)
		self.m_Entity:FireEvent(s_Event.name)

		for l_Name, l_Value in pairs(s_Event.parameters or {}) do
			self.m_Parameters[l_Name] = l_Value
		end
	end

	for l_Name, l_Value in pairs(self.m_Parameters) do
		SoundEntity(self.m_Entity):SetParameter(l_Name, l_Value)
	end

	if #self.m_Events == 0 then
		self.m_Time = 0
	end
end

WeaponListen = WeaponListen()

return WeaponListen
