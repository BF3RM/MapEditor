---@class MotionSounds
---The sounds at the marks of weapon motions, for the player who holds the weapon and for the others near him.
---
---A mark is a tag of the motion with an id of its own. The soldier has an entity that sends an event for each tag it
---knows, and a sound entity plays on that event. A soldier needs these parts before the level makes the first one. A
---built mod adds them for the marks it uses (Records). In the editor marks come and go while soldiers live, so each soldier
---gets a fixed number of places for marks, and the clients give them to the marks of the project.
MotionSounds = class 'MotionSounds'

local EbxEdits = require '__shared/EbxEdits'

---@type Logger
local m_Logger = Logger("MotionSounds", false)

-- characters/soldiers/mpsoldier
local PARTITION = 'f256e142-c9d8-4bfe-985b-3960b9e9d189'
local BLUEPRINT = '261e43bf-259b-41d2-bf3b-9ae4dda96ad2'
local SOLDIER = 'a9ffe6b4-257f-4fe8-a950-b323b50d2112'
-- Sends the events of the first-person animation, which only the player's own soldier has.
local LISTENER = '5f75c954-c70f-4e7e-8744-bfc077b81f3d'
local THIRD_PERSON_ANIMATION = '9159731e-72e2-4297-9654-46d85bbb3cf1'

-- What the game's own sounds of the soldier get from it: where they play and if the player looks through his eyes.
local SOUND_COMPONENT = 'bf6a7f18-8e25-4311-8952-a9ae79faec7f'
local IS_FIRST_PERSON = { source = '0c759c37-1781-4bf5-b8b9-d99d29abd826', field = 936870923 }

-- The most marks that a project can use in the editor.
MotionSounds.PLACES = 64

function MotionSounds:__init()
	Events:Subscribe('Level:LoadingInfo', self, self.OnLoadingInfo)

	if SharedUtils:IsClientModule() then
		-- The marks of the project: { event, sound } each, as in WeaponSounds:MarkList.
		self.m_Marks = {}
		-- Place -> the event of the mark that has it.
		self.m_Used = {}
		-- True while the soldier has the places.
		self.m_Active = false

		NetEvents:Subscribe('MotionSounds:Marks', self, self.OnMarks)
		Events:Subscribe('RegisteredCopies:Updated', self, self.Update)
		Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	end
end

local function m_Reference(p_Instance)
	return { partition = PARTITION, instance = p_Instance }
end

local function m_SoundEntity(p_Event)
	return EbxEdits.DeriveGuid('motionSound:' .. p_Event):lower()
end

local function m_SoundRecord(p_Event, p_Sound)
	return { op = 'set', target = m_Reference(SOLDIER), path = { 'components', { guid = m_SoundEntity(p_Event) }, 'sound' },
		value = p_Sound }
end

local function m_ComponentRecord(p_Type, p_Guid, p_Fields)
	return { op = 'add', target = m_Reference(SOLDIER), path = { 'components' }, element = { type = p_Type, guid = p_Guid,
		fields = p_Fields } }
end

local function m_ConnectionRecord(p_Field, p_Type, p_Source, p_Target, p_Fields)
	p_Fields.source = { value = m_Reference(p_Source) }
	p_Fields.target = { value = m_Reference(p_Target) }

	return { op = 'add', target = m_Reference(BLUEPRINT), path = { p_Field }, element = { type = p_Type, fields = p_Fields } }
end

local function m_EventRecord(p_Source, p_Event, p_Target, p_TargetEvent)
	return m_ConnectionRecord('eventConnections', 'EventConnection', p_Source, p_Target, {
		['sourceEvent.id'] = { value = p_Event },
		['targetEvent.id'] = { value = MathUtils:FNVHash(p_TargetEvent) },
		targetType = { value = EventConnectionTargetType.EventConnectionTargetType_Client }
	})
end

local function m_PropertyRecord(p_Source, p_Field, p_Target, p_TargetField)
	return m_ConnectionRecord('propertyConnections', 'PropertyConnection', p_Source, p_Target, {
		sourceFieldId = { value = p_Field },
		targetFieldId = { value = MathUtils:FNVHash(p_TargetField) }
	})
end

-- The records that add a listener to the third-person animation. It is off for the player's own soldier, whose marks come
-- from LISTENER.
local function m_OthersListener(p_Listener)
	local s_IsOwn = EbxEdits.DeriveGuid(p_Listener):lower()

	return {
		m_ComponentRecord('AntEventEntityData', p_Listener),
		m_ConnectionRecord('linkConnections', 'LinkConnection', p_Listener, THIRD_PERSON_ANIMATION, {
			sourceFieldId = { value = MathUtils:FNVHash('AntAnimatableComponent') } }),
		m_EventRecord(THIRD_PERSON_ANIMATION, MathUtils:FNVHash('OnAnimatableCreated'), p_Listener, 'Activate'),
		m_ComponentRecord('BoolToEventEntityData', s_IsOwn, { realm = { value = Realm.Realm_Client } }),
		m_PropertyRecord(SOLDIER, MathUtils:FNVHash('HasLocalPlayer'), s_IsOwn, 'Value'),
		m_EventRecord(s_IsOwn, MathUtils:FNVHash('OnTrue'), p_Listener, 'Deactivate'),
		m_EventRecord(s_IsOwn, MathUtils:FNVHash('OnFalse'), p_Listener, 'Activate')
	}
end

-- The records that add the parts for one mark, without its sound.
local function m_Parts(p_Event, p_OthersListener)
	local s_Sound = m_SoundEntity(p_Event)
	local s_Records = {
		m_ComponentRecord('SoundEntityData', s_Sound),
		m_PropertyRecord(SOUND_COMPONENT, MathUtils:FNVHash('SoldierTransform'), s_Sound, 'Transform'),
		m_PropertyRecord(SOUND_COMPONENT, MathUtils:FNVHash('ObstructionHandle'), s_Sound, 'ObstructionHandle'),
		m_PropertyRecord(IS_FIRST_PERSON.source, IS_FIRST_PERSON.field, s_Sound, 'IsFirstPerson')
	}

	for _, l_Listener in ipairs({ LISTENER, p_OthersListener }) do
		table.insert(s_Records, { op = 'add', target = m_Reference(l_Listener), path = { 'onEnterEvents' }, element = {
			type = 'AntEventData', fields = { tagId = { value = p_Event }, ['event.id'] = { value = p_Event } } } })
		table.insert(s_Records, m_EventRecord(l_Listener, p_Event, s_Sound, 'Fire'))
	end

	return s_Records
end

-- Every built mod has a listener of its own, because the marks of two mods are never the same.
local function m_ListenerOf(p_FirstEvent)
	return EbxEdits.DeriveGuid('motionListener:' .. p_FirstEvent):lower()
end

local EDITOR_LISTENER = m_ListenerOf(1)

---The EbxEdits records that let the soldiers play the sounds at these marks.
---@param p_Marks table[] list of { event, sound }. event is the event of the mark, which is also the id of its tag.
function MotionSounds.Records(p_Marks)
	if #p_Marks == 0 then
		return {}
	end

	local s_Listener = m_ListenerOf(p_Marks[1].event)
	local s_Records = m_OthersListener(s_Listener)

	for _, l_Mark in ipairs(p_Marks) do
		for _, l_Record in ipairs(m_Parts(l_Mark.event, s_Listener)) do
			table.insert(s_Records, l_Record)
		end

		-- A record of its own, because it waits until the partition of the sound is loaded.
		table.insert(s_Records, m_SoundRecord(l_Mark.event, l_Mark.sound))
	end

	return s_Records
end

-- ---------------------------------------------------------------------------------------------
-- The places in the editor. The event of a place is its number, and its tag that of the mark that has it.

-- When the soldier gets the places. The client part of a listen server gets no 'Registering entity resources'.
local STAGE = SharedUtils:IsListenServer() and 'Creating material grid' or 'Registering entity resources'

-- The soldier's data can stay loaded for the next level, with its places.
function MotionSounds:OnLoadingInfo(p_Info)
	if p_Info ~= STAGE or EbxEdits.Find(m_Reference(SOLDIER)) == nil then
		return
	end

	-- In a listen server the client part gives the places to the marks, so it also makes them.
	if SharedUtils:IsListenServer() and SharedUtils:IsServerModule() then
		return
	end

	if EbxEdits.Find(m_Reference(EDITOR_LISTENER)) == nil then
		local s_Records = m_OthersListener(EDITOR_LISTENER)

		for l_Place = 1, MotionSounds.PLACES do
			for _, l_Record in ipairs(m_Parts(l_Place, EDITOR_LISTENER)) do
				table.insert(s_Records, l_Record)
			end
		end

		for _, l_Record in ipairs(s_Records) do
			local s_Done, s_Why = EbxEdits.Apply(l_Record)

			if not s_Done then
				m_Logger:Error('Could not add the places for marks: ' .. s_Why)
				return
			end
		end
	end

	if SharedUtils:IsClientModule() then
		self.m_Active = true
		self:Update()
	end
end

function MotionSounds:OnMarks(p_Json)
	self.m_Marks = json.decode(p_Json)
	self:Update()
end

-- A mark waits while its sound is not here yet.
function MotionSounds:Update()
	-- A Test Build has its own parts for its marks.
	if not self.m_Active or ResourceManager:GetTestBuild() ~= nil then
		return
	end

	local s_Sounds = {}

	for _, l_Mark in ipairs(self.m_Marks) do
		if EbxEdits.Find(l_Mark.sound) ~= nil then
			s_Sounds[l_Mark.event] = l_Mark.sound
		end
	end

	self:Use(s_Sounds)
end

local function m_SetPlace(p_Place, p_Tag, p_Sound)
	for _, l_Guid in ipairs({ LISTENER, EDITOR_LISTENER }) do
		local s_Listener = AntEventEntityData(EbxEdits.Find(m_Reference(l_Guid)))

		for l_Index, l_Event in ipairs(s_Listener.onEnterEvents) do
			if l_Event.event.id == p_Place then
				EbxEdits.Write(s_Listener, { op = 'set', path = { 'onEnterEvents', l_Index, 'tagId' }, value = p_Tag })
			end
		end
	end

	EbxEdits.Apply(m_SoundRecord(p_Place, p_Sound))
end

---@param p_Sounds table<integer, table> the reference of a sound by the event of its mark
function MotionSounds:Use(p_Sounds)
	local s_Free = {}

	for l_Place = MotionSounds.PLACES, 1, -1 do
		local s_Event = self.m_Used[l_Place]

		if s_Event ~= nil and p_Sounds[s_Event] ~= nil then
			EbxEdits.Apply(m_SoundRecord(l_Place, p_Sounds[s_Event]))
			p_Sounds[s_Event] = nil
		else
			if s_Event ~= nil then
				m_SetPlace(l_Place, l_Place, EbxEdits.NULL_REFERENCE)
				self.m_Used[l_Place] = nil
			end

			table.insert(s_Free, l_Place)
		end
	end

	for l_Event, l_Sound in pairs(p_Sounds) do
		local s_Place = table.remove(s_Free)

		if s_Place ~= nil then
			m_SetPlace(s_Place, l_Event, l_Sound)
			self.m_Used[s_Place] = l_Event
		end
	end
end

-- The sounds go with the level, the soldier's data can stay.
function MotionSounds:OnLevelDestroy()
	if self.m_Active then
		self:Use({})
		self.m_Active = false
	end
end

MotionSounds = MotionSounds()

return MotionSounds
