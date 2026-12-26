---@class VehicleReceive
---Puts a vehicle from Blender into use: POST /vehicle of the asset bridge (blender-export.md), one JSON object with the
---document of the whole vehicle, what each object is for, and places such as seats.
---
---The game has one mesh and one physics resource for a vehicle, so Rime builds it again for every send and for every other
---choice of a part: the vehicle, what the people inside see, and the wreck. One gameplay op then puts all of it into use.
---The vehicle keeps its last version until then, and one undo takes it back.
---
---A part is a component of the vehicle with a number in the mesh. An object keeps its part by its key. A new one gets the
---nearest free part of its purpose, and one without a part is not used yet.
---
---The note '@model' of the vehicle has what it got: { document, key, name, source, objects, places (as sent), uses = { [key
---of an object or a place] = { parts = guids of components, purpose, chosen = true when the author chose them } }, kept =
---guids of components that look as in the game's vehicle, models = { Vehicle, Inside, Wreck, ['Track 1'], ..., [key of a
---Round] = ids of WeaponModels }, fields = the values that the model changed }.
---
---A Round is what a gun shoots. It is a model of its own, and its part is the gun.
---
---A track of the game that runs around its wheels has a model of its own too. The objects with the purpose Track go into it.
VehicleReceive = class 'VehicleReceive'

---@type Logger
local m_Logger = Logger("VehicleReceive", false)

local AuthoringProject = require 'AuthoringProject'
local EbxEdits = require '__shared/EbxEdits'

local NOTE = 'model'
local NO_PART = 4294967295
-- The shaders of the game move the parts 0 to 59.
local DRAWN_PARTS = 60

-- As far beside each other, in metres, are guns of one barrel that are kinds of shells of one gun.
local SAME_BARREL = 0.15

-- As far over the middle of the vehicle, in metres, an object does not count for the track of the other side.
local SAME_SIDE = 0.1

-- What the author reads when the game's vehicle has more of something than the file.
local LEFT_OVER = { Seat = 'seats', Muzzle = 'guns', Wheel = 'wheels' }

---Raise it with VERSION of the Blender add-on when what it sends for a vehicle changes.
VehicleReceive.VERSION = 1

VehicleReceive.NOTE_FIELD = '@' .. NOTE

function VehicleReceive:__init()
	-- Player name -> the blueprint of the vehicle that player works on.
	self.m_Open = {}
	-- Guid of a vehicle -> the file in the making for it, as Build takes it.
	self.m_Files = {}

	GameplayEdits:AddOp('openVehicle', function(_, p_Args, p_Player)
		self.m_Open[p_Player.name] = p_Args.vehicle
		return {}
	end, true)
	GameplayEdits:AddOp('vehicleModel', function(_, p_Args) return self:Describe(p_Args.vehicle) end, true)
	-- It answers before the vehicle is built. The op that puts it into use is receiveVehicle.
	GameplayEdits:AddOp('chooseVehiclePart', function(...) return self:Choose(...) end, true)
	GameplayEdits:AddOp('keepVehicleParts', function(...) return self:KeepParts(...) end, true)
	GameplayEdits:AddOp('receiveVehicle', function(...) return self:Use(...) end)
	GameplayEdits:AddOp('removeVehicleModel', function(...) return self:Remove(...) end)

	Events:Subscribe('Player:Left', self, function(_, p_Player) self.m_Open[p_Player.name] = nil end)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

function VehicleReceive:OnLevelDestroy()
	self.m_Open = {}

	for _, l_File in pairs(self.m_Files) do
		l_File.answer(503, json.encode({ message = 'The level was closed. Load it, then send again.' }))
	end

	self.m_Files = {}
end

-- ---------------------------------------------------------------------------------------------
-- Places

local COLUMNS = { 'left', 'up', 'forward', 'trans' }

---@param p_Values number[] 12 values
local function m_Matrix(p_Values)
	local s_Columns = {}

	for i = 1, 4 do
		s_Columns[i] = Vec3(p_Values[i * 3 - 2], p_Values[i * 3 - 1], p_Values[i * 3])
	end

	return LinearTransform(table.unpack(s_Columns))
end

local function m_Numbers(p_Matrix)
	local s_Values = {}

	for _, l_Name in ipairs(COLUMNS) do
		local s_Column = p_Matrix[l_Name]
		table.move({ s_Column.x, s_Column.y, s_Column.z }, 1, 3, #s_Values + 1, s_Values)
	end

	return s_Values
end

---p_Value as EbxEdits.Encode makes it.
local function m_FromValue(p_Value)
	local s_Values = {}

	for _, l_Name in ipairs(COLUMNS) do
		table.move({ p_Value[l_Name].x, p_Value[l_Name].y, p_Value[l_Name].z }, 1, 3, #s_Values + 1, s_Values)
	end

	return m_Matrix(s_Values)
end

local function m_ToValue(p_Matrix)
	local s_Value = {}

	for _, l_Name in ipairs(COLUMNS) do
		s_Value[l_Name] = { x = p_Matrix[l_Name].x, y = p_Matrix[l_Name].y, z = p_Matrix[l_Name].z }
	end

	return s_Value
end

---p_Matrix at another point.
local function m_At(p_Matrix, p_Origin)
	return LinearTransform(p_Matrix.left, p_Matrix.up, p_Matrix.forward, Vec3(table.unpack(p_Origin)))
end

---p_Matrix moved to its front.
local function m_Moved(p_Matrix, p_Distance)
	return LinearTransform(p_Matrix.left, p_Matrix.up, p_Matrix.forward, p_Matrix.trans + p_Matrix.forward * p_Distance)
end

local function m_Distance(p_A, p_B)
	return (p_A - p_B).magnitude
end

-- ---------------------------------------------------------------------------------------------
-- The vehicle

local function m_Blueprint(p_Vehicle)
	return VehicleBlueprint(EbxEdits.Find(p_Vehicle))
end

---The partition of a record or of what it was copied from, by which Rime finds it in the game.
local function m_PartitionName(p_Record)
	return ResourceManager:FindDatabasePartition(Guid(GameplayEdits:OriginalOf(p_Record).partition)).name:lower()
end

---The numbers of a component in the mesh. A rotor has one for the slow and one for the fast rotor.
local function m_PartNumbers(p_Component)
	local s_Found = {}

	if p_Component:Is('RotorComponentData') then
		s_Found = { p_Component.lowRpmModel.partIndex, p_Component.highRpmModel.partIndex }
	elseif p_Component:Is('PartComponentData') and #p_Component.healthStates > 0 then
		s_Found = { HealthStateData(p_Component.healthStates[1]).partIndex }
	end

	local s_Numbers = {}

	for _, l_Number in ipairs(s_Found) do
		if l_Number ~= NO_PART then
			table.insert(s_Numbers, l_Number)
		end
	end

	return s_Numbers
end

---The value of a field in the game's vehicle.
local function m_GameValue(p_Target, p_Field)
	return GameplayEdits:StockValue(GameplayEdits:OriginalOf(p_Target), p_Field)
end

---How far the end of the barrel is in front of a gun. The guns of a tank are at the turret, and their flash is at the end.
local function m_BarrelLength(p_Gun)
	local s_Firing = WeaponComponentData(p_Gun).weaponFiring
	local s_Shot = s_Firing ~= nil and WeaponFiringData(s_Firing).primaryFire or nil
	local s_Effects = s_Shot ~= nil and m_GameValue(EbxEdits.Reference(s_Shot), 'FireEffects3p') or {}

	if #s_Effects == 0 then
		return 0
	end

	-- The author can have moved or removed the flash.
	local s_Offset = m_GameValue(EbxEdits.Reference(s_Shot), 'FireEffects3p[0].Offset') or s_Effects[1].Offset

	return math.max(s_Offset.z, 0)
end

---Where a part is, for a gun the end of its barrel.
---@return Vec3
local function m_PointOf(p_Slot)
	return p_Slot.world.trans + p_Slot.world.forward * (p_Slot.length or 0)
end

---What a component is, in the words of the add-on (stock_word), or nil.
local function m_Word(p_Component, p_Slot, p_Slots)
	if p_Component:Is('EntryComponentData') then
		return 'Seat'
	elseif p_Component:Is('CameraComponentData') then
		return 'Camera'
	elseif p_Component:Is('WeaponComponentData') then
		return 'Muzzle'
	elseif p_Component:Is('VehicleExitPointComponentData') then
		return 'Exit'
	elseif p_Component:Is('TrackComponentData') then
		return 'Track'
	end

	local s_Parent = p_Slots[p_Slot.parent]

	if p_Component:Is('EffectComponentData') then
		return s_Parent ~= nil and s_Parent.type:find('EngineComponentData$') and 'Exhaust' or nil
	elseif #p_Slot.numbers == 0 then
		return nil
	elseif s_Parent == nil then
		return 'Body'
	elseif p_Slot.type:find('WheelComponentData$') then
		return 'Wheel'
	elseif p_Slot.type == 'RotorComponentData' then
		return 'Rotor'
	elseif p_Slot.type == 'ChildComponentData' then
		while s_Parent ~= nil do
			if s_Parent.type == 'ChildComponentData' then
				return 'Barrel'
			end

			s_Parent = p_Slots[s_Parent.parent]
		end

		return 'Turret'
	end

	return 'Moving Part'
end

---The first gun of the barrel that a gun is on, when it is another kind of shells of the same gun.
---@return integer|nil index
local function m_FirstGun(p_Slots, p_Slot)
	local function s_CarrierOf(p_Gun)
		local s_Index = p_Gun.parent

		while p_Slots[s_Index] ~= nil and #p_Slots[s_Index].numbers == 0 do
			s_Index = p_Slots[s_Index].parent
		end

		return s_Index
	end

	for i, l_Slot in ipairs(p_Slots) do
		local s_Apart = l_Slot.world.trans - p_Slot.world.trans

		if l_Slot.word == 'Muzzle' and l_Slot ~= p_Slot and l_Slot.first == nil and l_Slot.seat == p_Slot.seat and
			s_CarrierOf(l_Slot) == s_CarrierOf(p_Slot) and math.max(math.abs(s_Apart.x), math.abs(s_Apart.y)) < SAME_BARREL then
			return i
		end
	end

	return nil
end

---The components of a vehicle in the order of its tree, without the excluded ones: { target, type, parent (index), numbers,
---word, first (the index of an earlier place of this kind at the same point, which leads it), length (of the barrel of a gun),
---seat, isUpgrade (only a player with an upgrade has it), transform, world, drawn (the target, or the part of VehicleKick below it
---that has its picture) }. A copy of a part that needs a number of its own to be seen has no numbers.
---@param p_Transform fun(p_Target: table, p_Component: DataContainer): LinearTransform the transform to use
function VehicleReceive:Slots(p_Vehicle, p_Transform)
	local s_Slots, s_IsTaken, s_ByPlace, s_HasOriginal = {}, {}, {}, {}

	local function s_Add(p_Components, p_Parent)
		local s_Above = s_Slots[p_Parent]

		for i = 1, #p_Components do
			local s_Component = EbxEdits.Typed(p_Components[i])
			local s_Target = EbxEdits.Reference(s_Component)
			local s_IsPicture = s_Above ~= nil and s_Above.drawn.instance == s_Target.instance

			if s_Component:Is('ComponentData') and not s_Component.excluded and not s_IsPicture then
				local s_Picture = VehicleKick:PictureOf(s_Component)
				local s_Slot = { target = s_Target, type = s_Component.typeInfo.name, parent = p_Parent,
					drawn = s_Picture ~= nil and EbxEdits.Reference(s_Picture) or s_Target, numbers = m_PartNumbers(s_Picture or s_Component),
					seat = s_Above and s_Above.seat, isUpgrade = s_Above ~= nil and s_Above.isUpgrade }

				-- An inverted one shows its parts until the player has the upgrade.
				if s_Component:Is('UnlockComponentData') and not (s_Component.invertUnlockTest and s_Component.unlockAsset ~= nil) then
					s_Slot.isUpgrade = true
				end

				s_Slot.transform = p_Transform(s_Slot.target, s_Component)
				s_Slot.world = s_Above ~= nil and s_Slot.transform * s_Above.world or s_Slot.transform
				local s_Original = GameplayEdits:OriginalOf(s_Slot.target)
				local s_IsCopy = s_HasOriginal[s_Original.instance:lower()] and s_Slot.type ~= 'RotorComponentData'
				s_HasOriginal[s_Original.instance:lower()] = true

				if s_IsCopy and #s_Slot.numbers == 0 then
					s_Slot.numbers = m_PartNumbers(EbxEdits.Typed(EbxEdits.Find(s_Original)))
				end

				s_Slot.word = m_Word(s_Component, s_Slot, s_Slots)
				table.insert(s_Slots, s_Slot)

				if s_IsCopy and s_IsTaken[s_Slot.numbers[1]] then
					s_Slot.numbers = {}
				end

				local s_Index = #s_Slots

				if s_Slot.word == 'Seat' then
					s_Slot.seat = s_Component.entryOrderNumber
				end

				if s_Slot.word == 'Body' then
					s_Slots.body = s_Slots.body or s_Slot
					s_Slot.word = s_Slots.body == s_Slot and 'Body' or 'Moving Part'
				end

				-- What is at one place moves together.
				if s_Slot.word == 'Muzzle' then
					s_Slot.length = m_BarrelLength(s_Component)
					s_Slot.first = m_FirstGun(s_Slots, s_Slot)
				elseif s_Slot.word == 'Camera' or s_Slot.word == 'Exhaust' then
					local s_At = s_Slot.world.trans
					local s_Key = ('%s %.2f %.2f %.2f'):format(s_Slot.word, s_At.x, s_At.y, s_At.z)
					s_Slot.first = s_ByPlace[s_Key]
					s_ByPlace[s_Key] = s_Slot.first or s_Index
				end

				for _, l_Number in ipairs(s_Slot.numbers) do
					if s_IsTaken[l_Number] or l_Number >= DRAWN_PARTS then
						s_Slot.word = nil
					end

					s_IsTaken[l_Number] = true
				end

				s_Add(s_Component.components, s_Index)
			end
		end
	end

	WithLuaCollectorPaused(function() s_Add(VehicleEntityData(m_Blueprint(p_Vehicle).object).components, 0) end)

	return s_Slots
end

---The guids of a record and of the records that it was copied from.
local function m_Sources(p_Instance)
	local s_Guids, s_Copy = { p_Instance }, GameplayEdits.m_Copies[p_Instance]

	while s_Copy ~= nil and s_Copy.source ~= nil do
		table.insert(s_Guids, s_Copy.source)
		s_Copy = GameplayEdits.m_Copies[s_Copy.source]
	end

	return s_Guids
end

---The note of a vehicle, or of the vehicle that it was duplicated from.
---@return table|nil note
function VehicleReceive:NoteOf(p_Vehicle)
	for _, l_Guid in ipairs(m_Sources(tostring(p_Vehicle.instance):lower())) do
		local s_Note = GameplayEdits:NoteValue({ partition = p_Vehicle.partition, instance = l_Guid }, NOTE)

		if s_Note ~= nil then
			return s_Note
		end
	end

	return nil
end

---The models of the last file for each vehicle.
---@return table[]
function VehicleReceive:CurrentModels()
	local s_Models, s_IsAdded = {}, {}

	for _, l_Change in pairs(GameplayEdits.m_Changes) do
		for _, l_Id in pairs(l_Change.field == self.NOTE_FIELD and l_Change.value.models or {}) do
			if not s_IsAdded[l_Id] then
				s_IsAdded[l_Id] = true
				table.insert(s_Models, WeaponModels:Find(l_Id))
			end
		end
	end

	return s_Models
end

---A vehicle that has a model, and a copy of its note.
---@return table|nil vehicle { partition, instance }, table|nil note
function VehicleReceive:VehicleWith(p_Model)
	for _, l_Change in pairs(GameplayEdits.m_Changes) do
		for _, l_Id in pairs(l_Change.field == self.NOTE_FIELD and l_Change.value.models or {}) do
			if l_Id == p_Model.id then
				return { partition = l_Change.partition, instance = l_Change.instance }, GameplayEdits:NoteValue(l_Change, NOTE)
			end
		end
	end

	return nil
end

---The models that were made from the same file for the same vehicle: the vehicle itself, its inside view, its wreck and its tracks.
---@return table[]|nil models nil when no vehicle has this model, or for a Round
function VehicleReceive:ModelsBeside(p_Model)
	local _, s_Note = self:VehicleWith(p_Model)
	local s_Models = {}

	for _, l_Use in ipairs({ 'Vehicle', 'Inside', 'Wreck' }) do
		table.insert(s_Models, s_Note ~= nil and s_Note.models[l_Use] ~= nil and WeaponModels:Find(s_Note.models[l_Use]) or nil)
	end

	for l_Use, l_Id in pairs(s_Note ~= nil and s_Note.models or {}) do
		table.insert(s_Models, l_Use:find('^Track %d+$') and WeaponModels:Find(l_Id) or nil)
	end

	return s_Note ~= nil and p_Model.use ~= 'Projectile' and s_Models or nil
end

---Builds one model of a vehicle again with other material edits, as WeaponModels:Import does.
---@return table|nil result, string|nil error
function VehicleReceive:ImportAgain(p_Model, p_Document, p_Callback, p_Materials)
	local s_Vehicle, s_Note = self:VehicleWith(p_Model)

	if s_Vehicle == nil then
		return nil, 'No vehicle has this model any more.'
	end

	local s_Plan, s_Error = self:Plan({ vehicle = s_Vehicle, objects = s_Note.objects, places = s_Note.places }, s_Note)

	if s_Plan == nil then
		return nil, s_Error
	end

	return WeaponModels:ImportVehicle(p_Document, p_Model.use, s_Plan.builds[p_Model.use], p_Callback, p_Materials, p_Model.source)
end

---Puts a model into a note in place of its earlier version.
---@param p_Map table<string, table> guid of a record of the earlier version -> the new reference
---@return boolean isChanged
function VehicleReceive:ModelReplaced(p_Note, p_Map, p_New, p_Old)
	local s_IsChanged = false

	for l_Use, l_Id in pairs(p_Note.models) do
		if l_Id == p_Old then
			p_Note.models[l_Use], s_IsChanged = p_New, true
		end
	end

	for _, l_Field in ipairs(p_Note.fields) do
		l_Field.value = GameplayEdits.MapReferences(l_Field.value, p_Map)
	end

	return s_IsChanged
end

---Finds records of a vehicle also by the guids of the records that they were copied from.
---@param p_Records table[] { partition, instance }
local function m_ByGuid(p_Records)
	local s_ByGuid = {}

	for _, l_Record in ipairs(p_Records) do
		s_ByGuid[l_Record.instance] = l_Record
	end

	for _, l_Record in ipairs(p_Records) do
		for _, l_Guid in ipairs(m_Sources(l_Record.instance)) do
			s_ByGuid[l_Guid] = s_ByGuid[l_Guid] or l_Record
		end
	end

	return s_ByGuid
end

---The tracks of the game that run around their wheels, in the order of the tree.
---@return integer[] indices
local function m_RunningTracks(p_Slots)
	local s_Tracks = {}

	for i, l_Slot in ipairs(p_Slots) do
		local s_Skeleton = l_Slot.word == 'Track' and m_GameValue(l_Slot.target, 'Skeleton') or nil

		if s_Skeleton ~= nil and not EbxEdits.IsNullReference(s_Skeleton) then
			table.insert(s_Tracks, i)
		end
	end

	return s_Tracks
end

---Whether an object from Blender reaches the side of a track. One object can be the tracks of both sides.
local function m_IsBesideTrack(p_Object, p_Track)
	local s_Half = p_Object.size[1] / 2 - SAME_SIDE

	if p_Track.world.trans.x > 0 then
		return p_Object.origin[1] + s_Half > 0
	end

	return p_Object.origin[1] - s_Half < 0
end

---Where the game's vehicle has the hips of a soldier, in the space of what carries his seat.
---@param p_Row table of SeatPoses:Seats
---@return Vec3
local function m_GameSit(p_Row)
	local s_Offset, s_Sit = p_Row.isOpen and Vec3(0, 0, 0) or m_GameValue(p_Row.seat, 'SoldierOffset'), {}

	for i, l_Axis in ipairs({ 'x', 'y', 'z' }) do
		s_Sit[i] = s_Offset[l_Axis] + p_Row.stockPlace[l_Axis] + p_Row.stockHips[l_Axis]
	end

	return Vec3(table.unpack(s_Sit))
end

-- ---------------------------------------------------------------------------------------------
-- Receive

---@param p_Body string the file as JSON text
---@param p_Answer fun(p_Status: integer, p_Body: string) called once: after the build, or with the hash of the document when
---Blender has to send it whole, as { missing = hashes }
function VehicleReceive:Receive(p_Player, p_Body, p_Answer)
	local function s_Refuse(p_Status, p_Message)
		p_Answer(p_Status, json.encode({ message = p_Message }))
	end

	if BuildTest:IsActive() then
		s_Refuse(409, BuildTest.RUNNING_ERROR)
		return
	end

	local s_Fields = AssetCompiler:JsonFields(p_Body, { 'version', 'vehicle', 'models', 'objects', 'places' })
	local s_Documents = s_Fields and AssetCompiler:JsonItems(s_Fields.models or '[]') or {}

	if #s_Documents == 0 or s_Fields.vehicle == nil or s_Fields.objects == nil then
		s_Refuse(400, 'This isn\'t a vehicle from Blender.')
		return
	elseif tonumber(s_Fields.version) ~= self.VERSION then
		s_Refuse(409, 'The Blender add-on and the server have different VU versions. Install the same version of both.')
		return
	end

	local s_Blueprint = VehicleRecords:Blueprint(json.decode(s_Fields.vehicle))

	if s_Blueprint == nil then
		s_Refuse(409, 'The vehicle chosen in Blender isn\'t in this level. Press Find Vehicles in Blender and choose again.')
		return
	end

	local s_File = { player = p_Player.name, vehicle = EbxEdits.Reference(s_Blueprint), objects = json.decode(s_Fields.objects),
		places = json.decode(s_Fields.places or '[]'), answer = p_Answer }
	local s_Note = self:NoteOf(s_File.vehicle)
	local s_Missing = {}
	-- What to merge: { document, model = the present version, key = that of a Round }.
	local s_New = {}
	local s_IsKnown = false
	s_File.rounds = {}

	for i, l_Document in ipairs(s_Documents) do
		local s_Round = nil

		for _, l_Object in ipairs(i > 1 and s_File.objects or {}) do
			s_Round = l_Object.model == i - 1 and l_Object.id or s_Round
		end

		local s_Model = s_Note ~= nil and WeaponModels:Find(s_Note.models[s_Round or 'Vehicle']) or nil

		if l_Document:sub(1, 1) ~= '"' then
			table.insert(s_New, { document = l_Document, model = s_Model, key = s_Round })
		else
			local s_Source = json.decode(l_Document)
			local s_Known = s_Round == nil and s_Note or s_Model

			if s_Known == nil or s_Known.source ~= s_Source or not AssetCompiler:HasFile(s_Known.document) then
				table.insert(s_Missing, s_Source)
			elseif s_Round == nil then
				s_IsKnown, s_File.source = true, s_Source
			end
		end
	end

	if #s_Missing > 0 then
		p_Answer(200, json.encode({ missing = s_Missing }))
		return
	end

	local s_Document = s_IsKnown and AssetCompiler:Read(s_Note.document) or nil

	-- The materials keep their edits, one document after the other.
	local function s_Merge(p_Index)
		local s_Item = s_New[p_Index]

		if s_Item == nil then
			self:Build(s_File, s_Note, s_Document)
			return
		end

		WeaponMaterials:Merge(s_Item.document, s_Item.model, function(p_Document, p_Materials)
			if p_Document == nil then
				s_Refuse(400, p_Materials)
				return
			end

			local s_Source = AssetCompiler:Sha256(s_Item.document)

			if s_Item.key ~= nil then
				s_File.rounds[s_Item.key] = { document = p_Document, materials = p_Materials, source = s_Source }
			else
				s_Document, s_File.materials, s_File.source = p_Document, p_Materials, s_Source
			end

			s_Merge(p_Index + 1)
		end)
	end

	s_Merge(1)
end

function VehicleReceive:Push(p_File, p_Result)
	p_Result.vehicle, p_Result.isChoice = p_File.vehicle, p_File.isChoice
	GameplayCatalog:PushTo(p_File.player, p_Result)
end

function VehicleReceive:Fail(p_File, p_Status, p_Error)
	self.m_Files[p_File.vehicle.instance] = nil
	m_Logger:Warning('A vehicle from Blender was not used: ' .. p_Error)
	self:Push(p_File, { event = 'vehicleReceived', error = p_Error })
	p_File.answer(p_Status, json.encode({ message = p_Error }))
end

---Runs a step of a file when the records are ready. The client forwards no other request from Blender before the answer.
function VehicleReceive:Continue(p_File, p_Step)
	GameplayEdits:WhenReady(function()
		if self.m_Files[p_File.vehicle.instance] ~= p_File then
			return
		end

		local s_Ok, s_Error = pcall(p_Step)

		if not s_Ok then
			m_Logger:Error('Could not use a vehicle from Blender: ' .. tostring(s_Error))
			self:Fail(p_File, 500, 'The server couldn\'t use the vehicle. Check the server log.')
		end
	end)
end

-- ---------------------------------------------------------------------------------------------
-- Which object is which part

local function m_ByName(p_A, p_B)
	-- "Seat 10" comes after "Seat 9".
	local function s_Key(p_Item)
		return p_Item.name:lower():gsub('%d+', function(p_Number) return ('%08d'):format(tonumber(p_Number)) end)
	end

	return s_Key(p_A) < s_Key(p_B)
end

---The use that the author's last file gave an object: by its key, or by its name when the object with this name is gone.
local function m_KnownUse(p_Note, p_Item, p_IsSent)
	if p_Note == nil then
		return nil
	end

	local s_Use = p_Note.uses[p_Item.id]

	for _, l_List in ipairs(s_Use == nil and { p_Note.objects, p_Note.places } or {}) do
		for _, l_Old in ipairs(l_List) do
			if l_Old.name == p_Item.name and not p_IsSent[l_Old.id] then
				s_Use = s_Use or p_Note.uses[l_Old.id]
			end
		end
	end

	return s_Use ~= nil and (s_Use.chosen or s_Use.purpose == p_Item.purpose) and s_Use or nil
end

---How well each place for a seat fits each seat, as distances. Its name can say it: the driver or pilot, a gunner, who turns
---with a turret, or a number (Seat 1 is F1). Without such names the one in front drives, and the others get the nearest seat.
---@param p_Items table[] the places
---@param p_Seats table[] the seats in the order of the game: { slot (index), isFree, isGunner, trans }
---@return table[] pairs { item, slot, distance }
local function m_SeatPairs(p_Items, p_Seats)
	local s_Pairs, s_Names, s_Driver = {}, {}, nil

	for _, l_Item in ipairs(p_Items) do
		local s_Name = l_Item.name:lower():gsub('co%W?driver', ''):gsub('co%W?pilot', '')
		s_Names[l_Item] = { number = tonumber(s_Name:match('^seat (%d+)$')), isGunner = s_Name:find('gunner', 1, true) ~= nil }

		if s_Name:find('driver', 1, true) or s_Name:find('pilot', 1, true) then
			s_Names[l_Item].number = 1
		elseif s_Names[l_Item].number == nil and not s_Names[l_Item].isGunner
			and (s_Driver == nil or l_Item.place[12] > s_Driver.place[12] + 0.01) then
			s_Driver = l_Item
		end
	end

	for _, l_Item in ipairs(p_Items) do
		local s_Name = s_Names[l_Item]

		for i, l_Seat in ipairs(p_Seats) do
			local s_Distance = m_Distance(l_Seat.trans, Vec3(table.unpack(l_Item.place, 10, 12)))

			if s_Name.number == i then
				s_Distance = s_Distance - 3000
			elseif l_Item == s_Driver and i == 1 then
				s_Distance = s_Distance - 2000
			elseif s_Name.number ~= nil or i == 1 or s_Name.isGunner and not l_Seat.isGunner then
				s_Distance = s_Distance + 1000
			end

			if l_Seat.isFree then
				table.insert(s_Pairs, { item = l_Item, slot = l_Seat.slot, distance = s_Distance })
			end
		end
	end

	return s_Pairs
end

---The camera that the player of a seat looks through, or another one of the seat.
---@param p_Seats table[] the slots of all seats
---@param p_Free integer[] the cameras that no place has yet, as slot indices
---@return integer|nil index in p_Free
local function m_FreeCamera(p_Slots, p_Seats, p_Seat, p_Free)
	local s_IsOfSeat, s_Other = {}, nil

	for _, l_Camera in ipairs(p_Seat ~= nil and VehicleSeats:Cameras(p_Slots, p_Seats, p_Seat) or {}) do
		s_IsOfSeat[p_Slots[l_Camera.first] or l_Camera] = true
	end

	for i, l_Index in ipairs(p_Free) do
		local s_Slot = p_Slots[l_Index]

		if s_IsOfSeat[s_Slot] then
			if CameraComponentData(EbxEdits.Find(s_Slot.target)).isFirstPerson then
				return i
			end

			s_Other = s_Other or i
		end
	end

	return s_Other
end

---Gives the objects and places of a file their parts.
---@param p_Note table|nil what the vehicle has now
---@return table uses item id -> { slots (indices), purpose, chosen }
local function m_Assign(p_File, p_Slots, p_Note)
	local s_Items, s_IsSent, s_Uses, s_IsTaken = {}, {}, {}, {}
	-- The gun of a Round has its Muzzle too.
	local s_HasRound = {}
	-- Slot index -> where the file has the muzzle of the gun.
	local s_Muzzles = {}

	for _, l_List in ipairs({ p_File.objects, p_File.places }) do
		for _, l_Item in ipairs(l_List) do
			s_IsSent[l_Item.id] = true
			table.insert(s_Items, l_Item)
		end
	end

	table.sort(s_Items, m_ByName)

	local s_Targets = {}

	for i, l_Slot in ipairs(p_Slots) do
		s_Targets[i] = { partition = l_Slot.target.partition, instance = l_Slot.target.instance, index = i }
	end

	local s_ByGuid = m_ByGuid(s_Targets)

	-- The names of the seats decide again when the author changed one.
	local s_SeatNames, s_IsRenamed = {}, false

	for _, l_Old in ipairs(p_Note ~= nil and p_Note.places or {}) do
		s_SeatNames[l_Old.id] = l_Old.purpose == 'Seat' and l_Old.name or nil
	end

	for _, l_Item in ipairs(s_Items) do
		s_IsRenamed = s_IsRenamed or s_SeatNames[l_Item.id] ~= nil and s_SeatNames[l_Item.id] ~= l_Item.name
	end

	for _, l_Item in ipairs(s_Items) do
		local s_Known = m_KnownUse(p_Note, l_Item, s_IsSent)
		local s_IsOpen = s_IsRenamed and (l_Item.purpose == 'Seat' or l_Item.purpose == 'Camera')

		if s_Known ~= nil and (s_Known.chosen or not s_IsOpen) then
			local s_Use = { slots = {}, purpose = l_Item.purpose, chosen = s_Known.chosen }
			local s_Taken = l_Item.purpose == 'Round' and s_HasRound or s_IsTaken

			for _, l_Guid in ipairs(s_Known.parts) do
				local s_Target = s_ByGuid[l_Guid]

				if s_Target ~= nil and p_Slots[s_Target.index].word ~= nil and not s_Taken[s_Target.index] then
					s_Taken[s_Target.index] = true
					table.insert(s_Use.slots, s_Target.index)
				end
			end

			-- One that found no part before tries again.
			if s_Known.chosen or #s_Use.slots > 0 then
				s_Uses[l_Item.id] = s_Use
			end
		end
	end

	local function s_IsBelow(p_Index, p_Slot)
		while p_Index > 0 and p_Index ~= p_Slot do
			p_Index = p_Slots[p_Index].parent
		end

		return p_Index == p_Slot
	end

	local function s_IsWithTurret(p_Index)
		while p_Index > 0 and p_Slots[p_Index].word ~= 'Turret' do
			p_Index = p_Slots[p_Index].parent
		end

		return p_Index > 0
	end

	-- In the order of the game, so the driver is the first.
	local s_SeatSlots = {}

	-- A turret comes before its barrel, so that the barrel gets the one of its turret, and a seat before its camera.
	for _, l_Word in ipairs({ 'Turret', 'Barrel', 'Wheel', 'Steering Wheel', 'Rotor', 'Moving Part', 'Seat', 'Camera', 'Muzzle', 'Exhaust', 'Exit', 'Round' }) do
		local s_Pairs, s_Free, s_Order, s_Seats, s_NewSeats = {}, {}, {}, {}, {}
		local s_Taken = l_Word == 'Round' and s_HasRound or s_IsTaken

		for i, l_Slot in ipairs(p_Slots) do
			local s_IsMeant = l_Slot.word == l_Word or l_Word == 'Steering Wheel' and l_Slot.word == 'Moving Part'
				or l_Word == 'Round' and l_Slot.word == 'Muzzle'

			if s_IsMeant and l_Slot.first == nil then
				s_Order[i] = (l_Slot.seat or 99) * 1000 + i

				if not s_Taken[i] then
					table.insert(s_Free, i)
				end

				if l_Word == 'Seat' then
					table.insert(s_Seats, { slot = i, isFree = not s_IsTaken[i], isGunner = s_IsWithTurret(i), trans = l_Slot.world.trans })
				end
			end
		end

		table.sort(s_Seats, function(p_A, p_B) return s_Order[p_A.slot] < s_Order[p_B.slot] end)

		for i, l_Seat in ipairs(s_Seats) do
			s_SeatSlots[i] = p_Slots[l_Seat.slot]
		end

		table.sort(s_Free, function(p_A, p_B) return s_Order[p_A] < s_Order[p_B] end)

		for _, l_Item in ipairs(s_Items) do
			if l_Item.purpose == l_Word and s_Uses[l_Item.id] == nil then
				s_Uses[l_Item.id] = { slots = {}, purpose = l_Word }

				local s_Above = l_Item.parent ~= nil and s_Uses[l_Item.parent] or nil

				if l_Word == 'Seat' then
					table.insert(s_NewSeats, l_Item)
				elseif l_Word == 'Camera' then
					-- That of the seat that it hangs on, or the driver's.
					local s_Seat = s_SeatSlots[1]

					if s_Above ~= nil and s_Above.purpose == 'Seat' then
						s_Seat = p_Slots[s_Above.slots[1]]
					end

					local s_Index = m_FreeCamera(p_Slots, s_SeatSlots, s_Seat, s_Free)

					if s_Index ~= nil then
						table.insert(s_Uses[l_Item.id].slots, table.remove(s_Free, s_Index))
					end
				else
					for _, l_Index in ipairs(s_Free) do
						local s_At = l_Item.origin or { table.unpack(l_Item.place, 10, 12) }
						local s_Point, s_Far = m_PointOf(p_Slots[l_Index]), 0

						if l_Word == 'Round' and s_Muzzles[l_Index] ~= nil then
							s_Point = s_Muzzles[l_Index]
						elseif l_Word == 'Round' and next(s_Muzzles) ~= nil then
							s_Far = 100
						end

						local s_IsFar = s_Above ~= nil and s_Above.slots[1] ~= nil and not s_IsBelow(l_Index, s_Above.slots[1])
						s_Far = s_Far + (s_IsFar and 1000 or 0) + (p_Slots[l_Index].isUpgrade and 500 or 0)
						table.insert(s_Pairs, { item = l_Item, slot = l_Index,
							distance = m_Distance(s_Point, Vec3(table.unpack(s_At))) + s_Far })
					end
				end
			end
		end

		if #s_NewSeats > 0 then
			s_Pairs = m_SeatPairs(s_NewSeats, s_Seats)
		end

		table.sort(s_Pairs, function(p_A, p_B) return p_A.distance < p_B.distance end)

		for _, l_Pair in ipairs(s_Pairs) do
			local s_Use = s_Uses[l_Pair.item.id]

			if #s_Use.slots == 0 and not s_Taken[l_Pair.slot] then
				s_Taken[l_Pair.slot] = true
				table.insert(s_Use.slots, l_Pair.slot)
			end
		end

		for _, l_Place in ipairs(l_Word == 'Muzzle' and p_File.places or {}) do
			local s_Use = s_Uses[l_Place.id]

			if l_Place.purpose == 'Muzzle' and s_Use ~= nil and #s_Use.slots > 0 then
				s_Muzzles[s_Use.slots[1]] = m_Matrix(l_Place.place).trans
			end
		end
	end

	return s_Uses
end

---The object that carries an object without a purpose, or nil for the body.
local function m_CarrierOf(p_Object, p_ById)
	local s_Parent, s_Seen = p_ById[p_Object.parent], {}

	while s_Parent ~= nil and s_Parent.purpose == '' and not s_Seen[s_Parent.id] do
		s_Seen[s_Parent.id] = true
		s_Parent = p_ById[s_Parent.parent]
	end

	return s_Parent
end

---The wreck that a vehicle leaves. The first one is that of its body.
---@return table|nil wreck { banger, base, number, place }, table[] states the health states that leave another one
function VehicleReceive:WreckOf(p_Vehicle, p_Slots)
	local s_Wreck, s_Others = nil, {}

	for _, l_Slot in ipairs(p_Slots) do
		local s_Component = EbxEdits.Typed(EbxEdits.Find(l_Slot.drawn))
		local s_States = s_Component:Is('PartComponentData') and s_Component.healthStates or {}

		for i = 1, #s_States do
			local s_State = HealthStateData(s_States[i])
			local s_Game = m_GameValue(EbxEdits.Reference(s_State), 'SpawnedBangerBlueprint')
			local s_Banger = s_State.spawnedBangerBlueprint ~= nil and ObjectBlueprint(s_State.spawnedBangerBlueprint) or nil

			if s_Game ~= nil and not EbxEdits.IsNullReference(s_Game) then
				if s_Wreck == nil and s_Banger ~= nil and s_Banger.object ~= nil and s_Banger.object:Is('BangerEntityData') then
					s_Wreck = { banger = EbxEdits.Reference(s_Banger.object), base = m_PartitionName(EbxEdits.Reference(s_Banger)) }
					local s_Components = BangerEntityData(s_Banger.object).components
					local s_IsSure = false

					for j = 1, #s_Components do
						local s_Part = EbxEdits.Typed(s_Components[j])
						local s_Numbers = s_Part:Is('PartComponentData') and m_PartNumbers(s_Part) or {}

						-- A part with a second state falls off.
						if #s_Numbers > 0 and not s_IsSure then
							s_IsSure = #s_Part.healthStates == 1

							if s_IsSure or s_Wreck.number == nil then
								s_Wreck.number, s_Wreck.place = s_Numbers[1], m_Numbers(s_Part.transform)
							end
						end
					end
				else
					table.insert(s_Others, EbxEdits.Reference(s_State))
				end
			end
		end
	end

	return s_Wreck ~= nil and s_Wreck.number ~= nil and s_Wreck or nil, s_Others
end

-- What turns a gun and the steering wheel.
local STEERS = { [EntryInputActionEnum.EIAPitch] = true, [EntryInputActionEnum.EIARoll] = true, [EntryInputActionEnum.EIAYaw] = true }

---Whether a part of the vehicle only carries another one that opens with a key. Guns and steering
---wheels can have the same parts.
---@param p_Slot table of VehicleReceive:Slots
local function m_IsHinge(p_Slot)
	local s_Hinge = p_Slot.type == 'ChildComponentData' and ChildComponentData(EbxEdits.Find(p_Slot.target)) or nil

	-- A part that jumps back has its picture in a part of its own, such as a barrel that turns while the gun shoots.
	if s_Hinge == nil or #p_Slot.numbers > 0 or #s_Hinge.healthStates > 0 or #s_Hinge.components ~= 1 or
		s_Hinge.components[1].typeInfo.name ~= 'PartComponentData' or s_Hinge.movingBody == nil or
		not s_Hinge.movingBody:Is('ChildRotationBodyData') then
		return false
	end

	return not STEERS[ChildRotationBodyData(s_Hinge.movingBody).rotationInput]
end

---Decides what Rime builds and what the records of the vehicle get.
---@param p_Note table|nil what the vehicle has now
---@return table|nil plan { uses, builds = { [use] = the vehicle request without an id }, transforms, wheels, numbers, states, remarks,
---unused }, string|nil error
function VehicleReceive:Plan(p_File, p_Note)
	-- A part that an earlier file moved and this one does not goes back to where the game has it.
	local s_IsMoved = {}

	for _, l_Field in ipairs(p_Note ~= nil and p_Note.fields or {}) do
		s_IsMoved[l_Field.instance] = s_IsMoved[l_Field.instance] or l_Field.field == 'Transform'
	end

	local s_Slots = self:Slots(p_File.vehicle, function(p_Target, p_Component)
		for _, l_Guid in ipairs(next(s_IsMoved) ~= nil and m_Sources(p_Target.instance) or {}) do
			if s_IsMoved[l_Guid] then
				return m_FromValue(m_GameValue(p_Target, 'Transform'))
			end
		end

		return p_Component.transform:Clone()
	end)

	if s_Slots.body == nil then
		return nil, 'This vehicle can\'t have a model of your own.'
	end

	local s_Uses = m_Assign(p_File, s_Slots, p_Note)
	local s_Plan = { uses = {}, transforms = {}, wheels = {}, numbers = {}, remarks = {}, unused = {}, builds = {}, kept = {},
		rounds = {}, tracks = {} }
	local s_Body, s_ById, s_Moves, s_IsKept = nil, {}, {}, {}

	for _, l_Guid in ipairs(p_Note ~= nil and p_Note.kept or {}) do
		s_IsKept[l_Guid] = true
	end

	for i, l_Slot in ipairs(s_Slots) do
		s_Body = l_Slot == s_Slots.body and i or s_Body
	end

	for _, l_Object in ipairs(p_File.objects) do
		s_ById[l_Object.id] = l_Object
	end

	-- The objects by part, without those of the body and the inside view and the wreck, which have lists of their own.
	local s_Parts, s_Lists = {}, { Body = {}, ['Inside View'] = {}, Wreck = {} }
	local s_Tracks, s_IsTrack = { objects = {} }, {}

	local function s_ListOf(p_Object)
		return s_Lists[p_Object.purpose == 'Track' and 'Body' or p_Object.purpose]
	end

	for _, l_Object in ipairs(p_File.objects) do
		local s_Use, s_List, s_Objects = s_Uses[l_Object.id], s_ListOf(l_Object), { l_Object.id }

		if l_Object.purpose == 'Track' then
			table.insert(s_Tracks.objects, l_Object.id)
		end

		if s_List ~= nil then
			table.insert(s_List, l_Object.id)
		elseif s_Use ~= nil and l_Object.purpose == 'Round' then
			for _, l_Index in ipairs(s_Use.slots) do
				for i, l_Slot in ipairs(s_Slots) do
					-- All kinds of shells of one gun.
					if i == l_Index or l_Slot.first == l_Index then
						table.insert(s_Plan.rounds, { object = l_Object, gun = l_Slot.target })
					end
				end
			end
		elseif s_Use ~= nil then
			for i, l_Index in ipairs(s_Use.slots) do
				s_Moves[l_Index] = i == 1 and m_At(s_Slots[l_Index].world, l_Object.origin) or s_Slots[l_Index].world
				s_Parts[l_Index] = { object = l_Object, objects = s_Objects, isFirst = i == 1 }
			end
		end
	end

	for _, l_Index in ipairs(m_RunningTracks(s_Slots)) do
		for _, l_Object in ipairs(p_File.objects) do
			if l_Object.purpose == 'Track' and not s_IsTrack[l_Index] and m_IsBesideTrack(l_Object, s_Slots[l_Index]) then
				s_IsTrack[l_Index] = true
				table.insert(s_Tracks, l_Index)
			end
		end
	end

	if #s_Lists.Body == #s_Tracks.objects then
		return nil, 'No object is the Body. In Blender, set the purpose of the main object to Body, then send again.'
	end

	for _, l_Object in ipairs(p_File.objects) do
		if s_Uses[l_Object.id] ~= nil then
			if #s_Uses[l_Object.id].slots == 0 then
				table.insert(s_Plan.unused, l_Object.name)
			end
		elseif l_Object.purpose == '' then
			local s_Carrier = m_CarrierOf(l_Object, s_ById)
			local s_List = s_Carrier == nil and s_Lists.Body or s_ListOf(s_Carrier)

			if s_Carrier ~= nil and s_Carrier.purpose == 'Track' then
				table.insert(s_Tracks.objects, l_Object.id)
			end

			local s_Part = s_List == nil and s_Parts[s_Uses[s_Carrier.id].slots[1]] or nil

			-- What hangs on an object that is not used is not used either.
			if s_List ~= nil or s_Part ~= nil then
				table.insert(s_List or s_Part.objects, l_Object.id)
			end
		end
	end

	local s_Rows, s_Sits = {}, {}

	for _, l_Row in ipairs(SeatPoses:Seats(p_File.vehicle) or {}) do
		s_Rows[l_Row.seat.instance] = l_Row
	end

	for _, l_Place in ipairs(p_File.places) do
		local s_Use = s_Uses[l_Place.id]

		if s_Use ~= nil and #s_Use.slots > 0 then
			local s_Index = s_Use.slots[1]
			local s_Slot = s_Slots[s_Index]
			s_Moves[s_Index] = m_Moved(m_Matrix(l_Place.place), -(s_Slot.length or 0))

			-- The place is that of the soldier's hips, and the camera and what else hangs on the seat move as far as they do.
			if s_Slot.word == 'Seat' and s_Rows[s_Slot.target.instance] ~= nil then
				local s_Carrier, s_Sit = s_Slots[SeatPoses:Carrier(s_Slots, s_Slot)], m_GameSit(s_Rows[s_Slot.target.instance])
				s_Sits[l_Place.id] = { at = s_Moves[s_Index].trans, carrier = s_Carrier }
				s_Moves[s_Index] = s_Slot.world:Clone()
				s_Moves[s_Index].trans = s_Slot.world.trans + s_Sits[l_Place.id].at -
					(s_Carrier ~= nil and s_Carrier.world * s_Sit or s_Sit)
			end
		else
			table.insert(s_Plan.unused, l_Place.name)
		end
	end

	for l_Id, l_Use in pairs(s_Uses) do
		local s_Guids = {}

		for i, l_Index in ipairs(l_Use.slots) do
			s_Guids[i] = s_Slots[l_Index].target.instance
		end

		s_Plan.uses[l_Id] = { parts = s_Guids, purpose = l_Use.purpose, chosen = l_Use.chosen }
	end

	-- The hinge of a part goes with the part.
	for i, l_Slot in ipairs(s_Slots) do
		local s_Hinge = s_Slots[l_Slot.parent]

		if s_Moves[i] ~= nil and s_Hinge ~= nil and s_Moves[l_Slot.parent] == nil and m_IsHinge(s_Hinge) then
			local s_World = s_Hinge.world
			s_Moves[l_Slot.parent] = LinearTransform(s_World.left, s_World.up, s_World.forward, s_Moves[i].trans)
		end
	end

	-- The leg of a wheel that goes in and out goes with the wheel, when Blender has no object for it.
	local s_IsMotion = VehicleMotions:Parts(p_File.vehicle)

	for i, l_Slot in ipairs(s_Slots) do
		local s_Leg, s_Index = nil, s_Parts[i] ~= nil and l_Slot.parent or 0

		while s_Slots[s_Index] ~= nil and s_Moves[s_Index] == nil do
			s_Leg = s_IsMotion[s_Slots[s_Index].target.instance] and s_Index or s_Leg
			s_Index = s_Slots[s_Index].parent
		end

		if s_Leg ~= nil then
			local s_World = s_Slots[s_Leg].world
			s_Moves[s_Leg] = LinearTransform(s_World.left, s_World.up, s_World.forward,
				s_World.trans + s_Moves[i].trans - l_Slot.world.trans)
		end
	end

	-- From the top of the tree down, so that everything without an object of its own keeps its place on what carries it.
	for i, l_Slot in ipairs(s_Slots) do
		local s_Above = s_Slots[l_Slot.parent]
		local s_Move = s_Moves[i]

		if l_Slot.first ~= nil and s_Moves[l_Slot.first] ~= nil then
			local s_First = s_Slots[l_Slot.first]
			s_Move = l_Slot.word == 'Muzzle' and m_Moved(s_Moves[l_Slot.first], s_First.length - l_Slot.length)
				or l_Slot.world * s_First.world:Inverse() * s_Moves[l_Slot.first]
		end

		if s_Move ~= nil then
			l_Slot.newWorld = s_Move
			table.insert(s_Plan.transforms, { target = l_Slot.target,
				value = m_ToValue(s_Above ~= nil and s_Move * s_Above.newWorld:Inverse() or s_Move) })
		else
			l_Slot.newWorld = s_Above ~= nil and l_Slot.transform * s_Above.newWorld or l_Slot.transform
		end
	end

	for l_Id, l_Sit in pairs(s_Sits) do
		local s_Sit = l_Sit.carrier ~= nil and l_Sit.carrier.newWorld:Inverse() * l_Sit.at or l_Sit.at
		s_Plan.uses[l_Id].sit = { x = s_Sit.x, y = s_Sit.y, z = s_Sit.z }
	end

	-- An object from Blender takes the place of a part of the game.
	for i, l_Slot in ipairs(s_Slots) do
		for _, l_Guid in ipairs(s_Parts[i] == nil and not s_IsTrack[i] and i ~= s_Body and l_Slot.word ~= nil and m_Sources(l_Slot.target.instance) or {}) do
			l_Slot.isKept = l_Slot.isKept or s_IsKept[l_Guid]
		end

		if l_Slot.isKept then
			table.insert(s_Plan.kept, l_Slot.target.instance)
		end
	end

	self:PlanBuilds(p_File, s_Plan, s_Slots, s_Parts, s_Lists)
	self:PlanTracks(s_Plan, s_Slots, s_Tracks)

	local s_Left, s_HasSent = {}, { Wheel = true }

	for _, l_Place in ipairs(p_File.places) do
		s_HasSent[l_Place.purpose] = true
	end

	for i, l_Slot in ipairs(s_Slots) do
		if s_HasSent[l_Slot.word or ''] and l_Slot.first == nil and s_Moves[i] == nil and not l_Slot.isKept then
			s_Left[l_Slot.word] = (s_Left[l_Slot.word] or 0) + 1
		end
	end

	for _, l_Word in ipairs({ 'Wheel', 'Seat', 'Muzzle' }) do
		if s_Left[l_Word] ~= nil then
			table.insert(s_Plan.remarks, ('The original has %d more %s. They stay where they are%s.'):format(s_Left[l_Word],
				LEFT_OVER[l_Word], l_Word == 'Wheel' and ' but can\'t be seen' or ''))
		end
	end

	local s_IsSeen = {}

	for i, l_Slot in ipairs(s_Slots) do
		if s_Parts[i] ~= nil then
			local s_Id = s_Parts[i].object.id
			s_IsSeen[s_Id] = s_IsSeen[s_Id] or not l_Slot.isUpgrade
		end
	end

	for _, l_Object in ipairs(p_File.objects) do
		if s_IsSeen[l_Object.id] == false then
			table.insert(s_Plan.remarks, l_Object.name .. ' only shows with an upgrade, like the part that it replaces. ' ..
				'You can choose another part on the Model page.')
		end
	end

	for _, l_Index in ipairs(#s_Tracks > 0 and m_RunningTracks(s_Slots) or {}) do
		if not s_IsTrack[l_Index] and not s_Slots[l_Index].isKept then
			table.insert(s_Plan.remarks, ('The %s side has no track. You can show the original one on the Model page.'):format(
				s_Slots[l_Index].world.trans.x > 0 and 'left' or 'right'))
		end
	end

	return s_Plan
end

---The numbers that a part of the vehicle has in any state.
local function m_UsedNumbers(p_Slots)
	local s_IsUsed = {}

	for _, l_Slot in ipairs(p_Slots) do
		local s_Component = EbxEdits.Typed(EbxEdits.Find(l_Slot.drawn))

		for _, l_Number in ipairs(l_Slot.numbers) do
			s_IsUsed[l_Number] = true
		end

		for i = 1, s_Component:Is('PartComponentData') and #s_Component.healthStates or 0 do
			s_IsUsed[HealthStateData(s_Component.healthStates[i]).partIndex] = true
		end
	end

	return s_IsUsed
end

---The parts of the three builds, the numbers of copied parts, and the size of the wheels.
---@param p_Parts table slot index -> { object, objects, isFirst }
---@param p_Lists table the ids of the objects of the body, the inside view and the wreck
function VehicleReceive:PlanBuilds(p_File, p_Plan, p_Slots, p_Parts, p_Lists)
	local s_Base = m_PartitionName(p_File.vehicle)
	local s_Parts, s_All = {}, { table.unpack(p_Lists.Body) }

	local s_IsUsed = m_UsedNumbers(p_Slots)

	for i, l_Slot in ipairs(p_Slots) do
		local s_Part = p_Parts[i]

		if s_Part ~= nil or l_Slot == p_Slots.body or l_Slot.isKept then
			local s_At = l_Slot.newWorld
			-- A copied component has a number that the game's vehicle does not know.
			local s_Original = m_PartNumbers(EbxEdits.Typed(EbxEdits.Find(GameplayEdits:OriginalOf(l_Slot.target))))

			if l_Slot.drawn.instance ~= l_Slot.target.instance then
				s_Original = { m_GameValue(GameplayEdits:CurrentValue(l_Slot.drawn, 'HealthStates[0]'), 'PartIndex') }
			end

			local s_IsNew = #l_Slot.numbers == 0 and #s_Original > 0

			for l_Number = 0, s_IsNew and DRAWN_PARTS - 1 or -1 do
				if #l_Slot.numbers == 0 and not s_IsUsed[l_Number] then
					l_Slot.numbers[1] = l_Number
					s_IsUsed[l_Number] = true
				end
			end

			if s_IsNew and #l_Slot.numbers == 0 then
				table.insert(p_Plan.remarks, ('A vehicle can have %d parts, and all are used. %s can\'t be seen.'):format(DRAWN_PARTS,
					s_Part ~= nil and s_Part.object.name or 'A copy of a part'))
			elseif l_Slot.numbers[1] ~= s_Original[1] then
				table.insert(p_Plan.numbers, { target = l_Slot.drawn, number = l_Slot.numbers[1], isNew = s_IsNew })
			end

			for j, l_Number in ipairs(l_Slot.numbers) do
				local s_Number = { number = l_Number, place = m_Numbers(s_At), materialOf = s_Original[j] or l_Number }

				if l_Slot.isKept then
					s_Number.isKept = true
				elseif s_Part ~= nil then
					s_Number.objects, s_Number.origin = s_Part.objects, s_Part.object.origin
					s_Number.isTurned = not s_Part.isFirst and s_Part.object.origin[1] * s_At.trans.x < 0
				else
					s_Number.objects, s_Number.origin = p_Lists.Body, { s_At.trans.x, s_At.trans.y, s_At.trans.z }
				end

				table.insert(s_Parts, s_Number)
			end
		end

		if s_Part ~= nil then
			if s_Part.isFirst then
				table.move(s_Part.objects, 1, #s_Part.objects, #s_All + 1, s_All)
			end

			if l_Slot.word == 'Wheel' then
				table.insert(p_Plan.wheels, { target = l_Slot.target, name = s_Part.object.name,
					radius = math.max(s_Part.object.size[2], s_Part.object.size[3]) / 2 })
			end
		end
	end

	p_Plan.builds.Vehicle = { base = s_Base, use = 'Vehicle', parts = s_Parts }

	if #p_Lists['Inside View'] > 0 then
		local s_Inside = AssetFactory.DeepCopyTable(s_Parts)

		for _, l_Part in ipairs(s_Inside) do
			if l_Part.number == p_Slots.body.numbers[1] then
				l_Part.objects = p_Lists['Inside View']
			end
		end

		p_Plan.builds.Inside = { base = s_Base, use = 'Inside', parts = s_Inside }
	end

	p_Plan.wreck, p_Plan.states = self:WreckOf(p_File.vehicle, p_Slots)

	if p_Plan.wreck ~= nil then
		local s_IsOwn = #p_Lists.Wreck > 0
		p_Plan.builds.Wreck = { base = p_Plan.wreck.base, use = 'Vehicle', isBurnt = not s_IsOwn, parts = { {
			number = p_Plan.wreck.number, objects = s_IsOwn and p_Lists.Wreck or s_All, place = p_Plan.wreck.place,
			origin = { table.unpack(p_Plan.wreck.place, 10, 12) } } } }
	elseif #p_Lists.Wreck > 0 then
		table.insert(p_Plan.remarks, 'The original leaves no wreck, so the wreck from Blender isn\'t used.')
	end
end

---The models of the tracks that run. The rest of the vehicle does not draw them, and its wreck has them as fixed parts.
---@param p_Tracks table the indices of the slots, and objects = the ids of the objects of all tracks
function VehicleReceive:PlanTracks(p_Plan, p_Slots, p_Tracks)
	for i, l_Index in ipairs(p_Tracks) do
		local s_Slot = p_Slots[l_Index]
		local s_At = s_Slot.newWorld
		local s_Skeleton = m_GameValue(s_Slot.target, 'Skeleton')
		local s_Bones = SkeletonAsset(EbxEdits.Find(s_Skeleton))
		local s_Joints, s_Wheels, s_Radius = {}, {}, nil

		for j = 1, #s_Bones.boneNames do
			s_Joints[s_Bones.boneNames[j]] = j
		end

		for j, l_Slot in ipairs(p_Slots) do
			local s_Wheel = l_Slot.parent == l_Index and EbxEdits.Typed(EbxEdits.Find(l_Slot.target)) or nil

			if s_Wheel ~= nil and s_Wheel:Is('TrackWheelComponentData') then
				local s_Joint = s_Wheel.physicsType ~= WheelPhysicsType.wptStatic and s_Joints[s_Wheel.boneName] or nil
				local s_Place = (l_Slot.newWorld * s_At:Inverse()).trans

				if s_Joint ~= nil then
					table.insert(s_Wheels, { joint = s_Joint - 1, place = { s_Place.x, s_Place.y, s_Place.z },
						rest = s_Bones.localPose[s_Joint].trans.y })
				end

				if s_Wheel.physicsType == WheelPhysicsType.wptNormal then
					s_Radius = s_Radius or self:RadiusOf(p_Plan, l_Slot.target)
				end
			end
		end

		local s_Use = 'Track ' .. i
		p_Plan.tracks[i] = { target = s_Slot.target, use = s_Use, radius = s_Radius or 0 }
		p_Plan.builds[s_Use] = { base = p_Plan.builds.Vehicle.base, use = 'Track', track = { joints = #s_Bones.boneNames, wheels = s_Wheels },
			parts = { { number = 0, objects = p_Tracks.objects, origin = { s_At.trans.x, s_At.trans.y, s_At.trans.z }, place = m_Numbers(s_At) } } }
		p_Plan.builds.Vehicle.hitOnly = p_Tracks.objects
	end
end

---How big a wheel is for the game with this plan. Wheels with one set of values have the size of the first one.
function VehicleReceive:RadiusOf(p_Plan, p_Wheel)
	local s_Config = EbxEdits.Typed(EbxEdits.Find(p_Wheel)).config

	for _, l_Wheel in ipairs(p_Plan.wheels) do
		if EbxEdits.Typed(EbxEdits.Find(l_Wheel.target)).config.instanceGuid == s_Config.instanceGuid then
			return l_Wheel.radius
		end
	end

	return EbxEdits.Typed(s_Config).radius
end

-- ---------------------------------------------------------------------------------------------
-- Build

---@param p_Note table|nil what the vehicle has now
---@param p_Document string the asset document as JSON text, with its material edits
function VehicleReceive:Build(p_File, p_Note, p_Document)
	local s_Earlier = self.m_Files[p_File.vehicle.instance]

	if s_Earlier ~= nil then
		self:Fail(s_Earlier, 409, 'A newer version of this vehicle arrived.')
	end

	self.m_Files[p_File.vehicle.instance] = p_File

	local s_Present = p_Note ~= nil and WeaponModels:Find(p_Note.models.Vehicle) or nil
	p_File.materials = p_File.materials or { editor = s_Present ~= nil and s_Present.editor or '{}', library = AuthoringProject:Library() }
	self:Push(p_File, { event = 'vehicleReceiving' })

	self:Continue(p_File, function()
		local s_Plan, s_Error = self:Plan(p_File, p_Note)

		if s_Plan == nil then
			self:Fail(p_File, 400, s_Error)
			return
		end

		p_File.plan, p_File.models, p_File.waiting = s_Plan, {}, 1

		for _, l_Object in ipairs(p_File.objects) do
			p_File.models[l_Object.id] = l_Object.purpose == 'Round' and p_Note ~= nil and WeaponModels:Find(p_Note.models[l_Object.id]) or nil
		end

		local function s_Done(p_Use, p_Model, p_Why)
			if self.m_Files[p_File.vehicle.instance] ~= p_File then
				return
			elseif p_Model == nil then
				self:Fail(p_File, 400, p_Why)
				return
			end

			p_File.models[p_Use] = p_Model
			p_File.waiting = p_File.waiting - 1

			if p_File.waiting == 0 then
				self:Continue(p_File, function() self:Finish(p_File) end)
			end
		end

		for l_Use, l_Build in pairs(s_Plan.builds) do
			p_File.waiting = p_File.waiting + 1

			local s_Import, s_ImportError = WeaponModels:ImportVehicle(p_Document, l_Use, l_Build, function(p_Model, p_Why)
				s_Done(l_Use, p_Model, p_Why)
			end, p_File.materials, p_File.source)

			if s_Import == nil then
				s_Done(l_Use, nil, s_ImportError)
				return
			end
		end

		for l_Key, l_Round in pairs(p_File.rounds or {}) do
			p_File.waiting = p_File.waiting + 1

			local s_Import, s_ImportError = WeaponModels:Import(l_Round.document, 'Projectile', function(p_Model, p_Why)
				s_Done(l_Key, p_Model, p_Why)
			end, l_Round.materials, l_Round.source, true)

			if s_Import == nil then
				s_Done(l_Key, nil, s_ImportError)
				return
			end
		end

		p_File.waiting = p_File.waiting - 1
	end)
end

---Every model is built and every player has it.
function VehicleReceive:Finish(p_File)
	local s_Player = PlayerManager:GetPlayerByName(p_File.player)

	if s_Player == nil then
		self.m_Files[p_File.vehicle.instance] = nil
		return
	end

	for _, l_Model in pairs(p_File.models) do
		WeaponModels:Keep(l_Model)
	end

	local s_Reply, s_Error = GameplayEdits:Request(s_Player, { op = 'receiveVehicle', kind = 'vehicle', scope = 'vehicle',
		path = GameplayCatalog:Path(m_Blueprint(p_File.vehicle)), file = p_File })

	if s_Reply == nil then
		self:Fail(p_File, 400, s_Error)
		return
	end

	self.m_Files[p_File.vehicle.instance] = nil
	BuildTest:Changed()
	GameplayEdits:PushChanges()
	self:BuildPoses(s_Player, p_File.vehicle, p_File.poses)

	local s_Plan = p_File.plan

	-- The other builds have the same objects.
	for _, l_Warning in ipairs(p_File.models.Vehicle.warnings or {}) do
		table.insert(s_Plan.remarks, l_Warning)
	end

	s_Reply.event = 'vehicleReceived'
	s_Reply.unused = s_Plan.unused
	s_Reply.remarks = s_Plan.remarks
	self:Push(p_File, s_Reply)

	local s_Text = (s_Reply.again and 'Updated ' or 'Sent to ') .. GameplayCatalog:_Row('vehicle', m_Blueprint(p_File.vehicle)).name .. '.'

	if #s_Plan.unused > 0 then
		s_Text = s_Text .. ' Not used yet: ' .. table.concat(s_Plan.unused, ', ') .. '.'
	end

	p_File.answer(200, json.encode({ message = table.concat({ s_Text, table.unpack(s_Plan.remarks) }, '\n') }))
end

-- ---------------------------------------------------------------------------------------------
-- Use

local function m_IsSame(p_A, p_B)
	if type(p_A) ~= 'table' or type(p_B) ~= 'table' then
		return p_A == p_B or type(p_A) == 'number' and type(p_B) == 'number' and math.abs(p_A - p_B) < 0.0001
	end

	for l_Key, l_Value in pairs(p_A) do
		if not m_IsSame(l_Value, p_B[l_Key]) then
			return false
		end
	end

	return true
end

---Writes the values of a vehicle's model, and gives back the ones that an earlier version wrote and this one does not. A value
---that the earlier version had too is not written again, because the author can have changed it on the page since.
---@param p_Old table[] { partition, instance, field, value } of the earlier version
---@return fun(p_Target: table, p_Field: string, p_Value: any): table write gives the vehicle's own record, fun(): table[] finish
---both stop with an error
local function m_Writer(p_Op, p_Vehicle, p_Old)
	local s_Fields, s_IsWritten, s_OldValues = {}, {}, {}

	for _, l_Field in ipairs(p_Old) do
		s_OldValues[l_Field.instance .. l_Field.field] = l_Field.value
	end

	local function s_Set(p_Target, p_Field, p_Value)
		local s_Target, s_Error = p_Op:Own(p_Vehicle, p_Target)
		local s_Change = nil

		if s_Target ~= nil then
			s_Change, s_Error = p_Op:Set(s_Target, p_Field, p_Value)
		end

		if s_Change == nil then
			error(s_Error, 0)
		end

		return s_Target
	end

	return function(p_Target, p_Field, p_Value)
		local s_Target = nil

		for _, l_Guid in ipairs(m_Sources(p_Target.instance)) do
			local s_Old = s_OldValues[l_Guid .. p_Field]
			s_Target = s_Target or s_Old ~= nil and m_IsSame(p_Value, s_Old) and p_Target or nil
		end

		s_Target = s_Target or s_Set(p_Target, p_Field, p_Value)
		s_IsWritten[s_Target.instance .. p_Field] = true
		table.insert(s_Fields, { partition = s_Target.partition, instance = s_Target.instance, field = p_Field, value = p_Value })

		return s_Target
	end, function()
		if #p_Old > 0 then
			local s_ByGuid = m_ByGuid(VehicleRecords:Tree(p_Vehicle))

			for _, l_Field in ipairs(p_Old) do
				local s_Target = s_ByGuid[l_Field.instance]

				-- A removed part is not in the tree any more.
				if s_Target ~= nil and not s_IsWritten[s_Target.instance .. l_Field.field] then
					s_Set(s_Target, l_Field.field, m_GameValue(s_Target, l_Field.field))
				end
			end
		end

		return s_Fields
	end
end

---@return table|nil projectile the data of what a gun shoots
local function m_ShotOf(p_Op, p_Gun)
	local s_Firing = p_Op:Get(p_Gun, 'WeaponFiring')
	local s_Shot = s_Firing ~= nil and p_Op:Get(s_Firing, 'PrimaryFire')
	local s_Blueprint = s_Shot and p_Op:Get(s_Shot, 'Shot.Projectile')
	local s_HasBlueprint = s_Blueprint and not EbxEdits.IsNullReference(s_Blueprint)
	local s_Data = s_HasBlueprint and p_Op:Get(s_Blueprint, 'Object') or s_Shot and p_Op:Get(s_Shot, 'Shot.ProjectileData')

	return s_Data and not EbxEdits.IsNullReference(s_Data) and s_Data or nil
end

---{ vehicle, file }: puts the built models of a file into use.
function VehicleReceive:Use(p_Op, p_Args)
	local s_File, s_Vehicle = p_Args.file, p_Args.file.vehicle
	local s_Plan, s_Models = s_File.plan, s_File.models
	local s_Note = self:NoteOf(s_Vehicle)
	local s_Data = VehicleEntityData(m_Blueprint(s_Vehicle).object)
	local s_Write, s_Finish = m_Writer(p_Op, s_Vehicle, s_Note ~= nil and s_Note.fields or {})

	s_Write(EbxEdits.Reference(s_Data), 'Mesh', { partition = s_Models.Vehicle.partition, instance = s_Models.Vehicle.instance })
	s_Write(EbxEdits.Reference(s_Data.physicsData), 'ScaledAssets[0]', s_Models.Vehicle.physics)
	s_Write(EbxEdits.Reference(s_Data), 'CockpitMesh', s_Models.Inside ~= nil and s_Models.Inside.inside or EbxEdits.NULL_REFERENCE)

	-- A vehicle drowns when the middle of its collision is below the water, and that of a flat boat always is.
	for _, l_Config in ipairs(VehicleRecords:Records(s_Vehicle, 'VehicleConfigData')) do
		local s_Hull = GameplayEdits:CurrentValue(l_Config, 'FloatPhysics')

		if s_Hull ~= nil and not EbxEdits.IsNullReference(s_Hull) then
			s_Write(EbxEdits.Reference(s_Data), 'WaterDamage', 0)
		end
	end

	local s_IsKept, s_Tracks = {}, {}

	for _, l_Guid in ipairs(s_Plan.kept) do
		s_IsKept[l_Guid] = true
	end

	for _, l_Track in ipairs(s_Plan.tracks) do
		s_Tracks[l_Track.target.instance] = l_Track
	end

	-- The interior, the antennas and the rockets of the game's vehicle are meshes of their own.
	for _, l_Target in ipairs(VehicleRecords:Records(s_Vehicle, 'MeshComponentData')) do
		local s_Track = s_Tracks[l_Target.instance]

		if s_IsKept[l_Target.instance] then
			-- A kept track runs as in the game.
		elseif s_Track ~= nil then
			local s_Model = s_Models[s_Track.use]
			s_Write(l_Target, 'Mesh', { partition = s_Model.partition, instance = s_Model.instance })
			-- The game multiplies it by how fast the wheels turn.
			s_Write(l_Target, 'ScrollFactor', s_Model.turns * s_Track.radius)
		elseif EbxEdits.Find(l_Target):Is('TrackComponentData') then
			-- The wheels of a track need the component. Without a skeleton it moves no links.
			s_Write(l_Target, 'Mesh', EbxEdits.NULL_REFERENCE)
			s_Write(l_Target, 'Skeleton', EbxEdits.NULL_REFERENCE)
		else
			s_Write(l_Target, 'Excluded', true)
		end
	end

	for _, l_Transform in ipairs(s_Plan.transforms) do
		s_Write(l_Transform.target, 'Transform', l_Transform.value)
	end

	for _, l_Part in ipairs(s_Plan.numbers) do
		local s_State = EbxEdits.Reference(EbxEdits.Typed(EbxEdits.Find(l_Part.target)).healthStates[1])

		-- The copy of a component has the states of the first one.
		if l_Part.isNew then
			local s_Copy, s_Error = p_Op:Copy(s_State, nil, s_Vehicle.instance)

			if s_Copy == nil then
				return nil, s_Error
			end

			s_State = { partition = s_Copy.partition, instance = s_Copy.instance }
		end

		s_Write(l_Part.target, 'HealthStates[0]', s_State)
		s_Write(s_State, 'PartIndex', l_Part.number)
	end

	self:SetWheels(s_Plan, s_Write)
	s_File.poses = self:SetSeats(p_Op, s_Vehicle, s_Note ~= nil and s_Note.uses or {}, s_Plan.uses)

	if s_Models.Wreck ~= nil then
		local s_Banger = BangerEntityData(EbxEdits.Find(s_Plan.wreck.banger))
		s_Write(s_Plan.wreck.banger, 'Mesh', { partition = s_Models.Wreck.partition, instance = s_Models.Wreck.instance })
		s_Write(EbxEdits.Reference(s_Banger.physicsData), 'ScaledAssets[0]', s_Models.Wreck.physics)
	end

	-- Guns that share what they shoot can only have one model for it.
	local s_RoundOf = {}

	for _, l_Round in ipairs(s_Plan.rounds) do
		local s_Shot, s_Model = m_ShotOf(p_Op, l_Round.gun), s_Models[l_Round.object.id]
		local s_Other = s_Shot ~= nil and s_RoundOf[s_Shot.instance] or nil

		if s_Shot == nil then
			table.insert(s_Plan.remarks, 'The gun of ' .. l_Round.object.name .. ' fires nothing that can have a model.')
		elseif s_Other ~= nil then
			if s_Other ~= l_Round.object then
				table.insert(s_Plan.remarks, ('The guns of %s and %s fire the same round, so both show %s.'):format(s_Other.name,
					l_Round.object.name, s_Other.name))
			end
		elseif s_Model ~= nil then
			s_Shot = s_Write(s_Shot, 'Mesh', { partition = s_Model.partition, instance = s_Model.instance })
			s_RoundOf[s_Shot.instance] = l_Round.object
		end
	end

	for _, l_State in ipairs(s_Plan.states) do
		s_Write(l_State, 'SpawnedBangerBlueprint', EbxEdits.NULL_REFERENCE)
	end

	local s_New = { document = s_Models.Vehicle.document, key = s_Models.Vehicle.key, name = s_Models.Vehicle.name,
		source = s_File.source, objects = s_File.objects, places = s_File.places, uses = s_Plan.uses, kept = s_Plan.kept, models = {} }

	for l_Use, l_Model in pairs(s_Models) do
		s_New.models[l_Use] = l_Model.id
	end

	s_New.fields = s_Finish()

	local s_Ok, s_Error = VehicleMotions:Fit(p_Op, s_Vehicle)

	if s_Ok then
		s_Ok, s_Error = VehicleKick:Fit(p_Op, s_Vehicle)
	end

	if s_Ok then
		s_Ok, s_Error = p_Op:Note(s_Vehicle, NOTE, s_New)
	end

	return s_Ok and { again = s_Note ~= nil, copied = p_Op.m_Copied }, s_Error
end

---Moves the soldiers to the places for seats, and back those that have none any more. Who stays where the last file had him
---is left alone, because his pose from Blender has a place too. A soldier with his own weapon moves with his seat.
---@param p_Old table, p_New table the uses of the last file and of this one
---@return table[] poses { seat, place }: an own pose in a closed seat has the place in it and needs a new build
function VehicleReceive:SetSeats(p_Op, p_Vehicle, p_Old, p_New)
	local s_Poses = {}

	for _, l_Row in ipairs(SeatPoses:Seats(p_Vehicle) or {}) do
		local s_IsSeat = {}

		for _, l_Guid in ipairs(m_Sources(l_Row.seat.instance)) do
			s_IsSeat[l_Guid] = true
		end

		local function s_SitOf(p_Uses)
			for _, l_Use in pairs(p_Uses) do
				if l_Use.sit ~= nil and s_IsSeat[l_Use.parts[1]] then
					return Vec3(l_Use.sit.x, l_Use.sit.y, l_Use.sit.z)
				end
			end
		end

		local s_Old, s_New = s_SitOf(p_Old), s_SitOf(p_New)

		local s_IsMoved = s_New ~= nil and (s_Old == nil or m_Distance(s_Old, s_New) > 0.001) or s_New == nil and s_Old ~= nil

		if s_IsMoved and not l_Row.isOpen then
			local s_Way = (s_New or m_GameSit(l_Row)) - Vec3(l_Row.sit.x, l_Row.sit.y, l_Row.sit.z)

			if l_Row.pose ~= nil then
				table.insert(s_Poses, { seat = l_Row.seat, place = { x = l_Row.place.x + s_Way.x, y = l_Row.place.y + s_Way.y,
					z = l_Row.place.z + s_Way.z } })
			elseif s_Way.magnitude > 0.001 then
				local s_Offset = EbxEdits.Typed(EbxEdits.Find(l_Row.seat)).soldierOffset + s_Way
				local s_Seat, s_Error = p_Op:Own(p_Vehicle, l_Row.seat)

				if s_Seat ~= nil then
					s_Seat, s_Error = p_Op:Set(s_Seat, 'SoldierOffset', { x = s_Offset.x, y = s_Offset.y, z = s_Offset.z })
				end

				if s_Seat == nil then
					error(s_Error, 0)
				end
			end
		end
	end

	return s_Poses
end

---Wheels with one set of values have one size in the game. Its Width is only for how hard the wheel rolls, so it stays.
function VehicleReceive:SetWheels(p_Plan, p_Write)
	local s_Sizes = {}

	for _, l_Wheel in ipairs(p_Plan.wheels) do
		local s_Config = EbxEdits.Reference(EbxEdits.Typed(EbxEdits.Find(l_Wheel.target)).config)
		local s_Size = s_Sizes[s_Config.instance]

		if s_Size == nil then
			s_Sizes[s_Config.instance] = l_Wheel
			p_Write(s_Config, 'Radius', l_Wheel.radius)
		elseif math.abs(s_Size.radius - l_Wheel.radius) > 0.02 then
			table.insert(p_Plan.remarks, ('%s uses the wheel size of %s, because they share it.'):format(l_Wheel.name,
				s_Size.name))
		end
	end
end

---@param p_Poses table[] of SetSeats
function VehicleReceive:BuildPoses(p_Player, p_Vehicle, p_Poses)
	for _, l_Pose in ipairs(p_Poses) do
		SeatPoses:Build(p_Player, p_Vehicle, l_Pose.seat, { place = l_Pose.place, isSeatMoved = true })
	end
end

---{ vehicle }: the vehicle gets the model of the game back.
function VehicleReceive:Remove(p_Op, p_Args, p_Player)
	local s_Note = self:NoteOf(p_Args.vehicle)

	if s_Note == nil then
		return nil, 'This vehicle has the original model.'
	end

	local _, s_Finish = m_Writer(p_Op, p_Args.vehicle, s_Note.fields)
	s_Finish()
	local s_Poses = self:SetSeats(p_Op, p_Args.vehicle, s_Note.uses, {})
	local s_Name = p_Player.name

	-- The place in an own pose is a step of its own, after this one.
	table.insert(GameplayEdits.m_Waiting, function()
		local s_Player = PlayerManager:GetPlayerByName(s_Name)

		if s_Player ~= nil then
			self:BuildPoses(s_Player, p_Args.vehicle, s_Poses)
		end
	end)

	local s_Ok, s_Error = VehicleMotions:Fit(p_Op, p_Args.vehicle)

	if s_Ok then
		s_Ok, s_Error = VehicleKick:Fit(p_Op, p_Args.vehicle)
	end

	if not s_Ok then
		return nil, s_Error
	end

	return p_Op:Note(p_Args.vehicle, NOTE, nil)
end

-- ---------------------------------------------------------------------------------------------
-- The page

---{ vehicle, item = the key of an object or a place, parts = the guids of components, or nil for the automatic choice }. An
---object with several parts is drawn at each of them, and moves the first one to its own place. The push 'vehicleReceived'
---brings the steps, or { error }.
function VehicleReceive:Choose(_, p_Args, p_Player)
	local s_Note, s_Error = self:NoteToChange(p_Args.vehicle)

	if s_Note == nil then
		return nil, s_Error
	end

	local s_Item = nil

	for _, l_List in ipairs({ s_Note.objects, s_Note.places }) do
		for _, l_Item in ipairs(l_List) do
			s_Item = l_Item.id == p_Args.item and l_Item or s_Item
		end
	end

	if s_Item == nil then
		return nil, 'The vehicle doesn\'t have this object any more.'
	end

	local s_IsChosen = {}

	for _, l_Guid in ipairs(p_Args.parts or {}) do
		s_IsChosen[l_Guid] = true
	end

	-- The object that had the part looks for another one. A gun has a Round and a Muzzle.
	for _, l_Use in pairs(s_Note.uses) do
		for i = #l_Use.parts, 1, -1 do
			if s_IsChosen[l_Use.parts[i]] and (l_Use.purpose == 'Round') == (s_Item.purpose == 'Round') then
				table.remove(l_Use.parts, i)
				l_Use.chosen = nil
			end
		end
	end

	s_Note.uses[s_Item.id] = p_Args.parts ~= nil and { parts = p_Args.parts, purpose = s_Item.purpose, chosen = true } or
		{ parts = {}, purpose = s_Item.purpose }

	return self:Rebuild(p_Args.vehicle, s_Note, p_Player)
end

---{ vehicle, parts = the guids of components }: these parts look as in the game's vehicle, unless an object from Blender is
---used there. The others are not seen. The push is that of chooseVehiclePart.
function VehicleReceive:KeepParts(_, p_Args, p_Player)
	local s_Note, s_Error = self:NoteToChange(p_Args.vehicle)

	if s_Note == nil then
		return nil, s_Error
	end

	s_Note.kept = p_Args.parts

	return self:Rebuild(p_Args.vehicle, s_Note, p_Player)
end

---@return table|nil note a copy, string|nil error
function VehicleReceive:NoteToChange(p_Vehicle)
	local s_Blueprint, s_Error = VehicleRecords:Blueprint(p_Vehicle)
	local s_Note = s_Blueprint ~= nil and self:NoteOf(EbxEdits.Reference(s_Blueprint)) or nil

	if s_Note == nil then
		return nil, s_Error or 'This vehicle has no model from Blender.'
	elseif BuildTest:IsActive() then
		return nil, BuildTest.RUNNING_ERROR
	end

	return s_Note
end

---Builds the last file of a vehicle again, with other choices. The pushes have isChoice then.
function VehicleReceive:Rebuild(p_Vehicle, p_Note, p_Player)
	self:Build({ player = p_Player.name, vehicle = EbxEdits.Reference(VehicleRecords:Blueprint(p_Vehicle)), source = p_Note.source,
		objects = p_Note.objects, places = p_Note.places, isChoice = true, answer = function() end },
		p_Note, AssetCompiler:Read(p_Note.document))

	return {}
end

---What the page of the model shows: { model = { name, id, key, items = { id, name, purpose, parent, parts (guids), sit, chosen } } or nil,
---parts = { partition, instance, word, seat, at, isKept, isOwn } } with every part of the vehicle that an object or a place can
---have, and its tracks. isKept is true for a part that looks as in the game's vehicle, and isOwn for a track of the own model.
function VehicleReceive:Describe(p_Vehicle)
	local s_Blueprint, s_Error = VehicleRecords:Blueprint(p_Vehicle)

	if s_Blueprint == nil then
		return nil, s_Error
	end

	local s_Result = { vehicle = EbxEdits.Reference(s_Blueprint), parts = {} }
	local s_Slots = self:Slots(s_Result.vehicle, function(_, p_Component) return p_Component.transform:Clone() end)

	for _, l_Slot in ipairs(s_Slots) do
		if l_Slot.word ~= nil and l_Slot.first == nil then
			local s_At = m_PointOf(l_Slot)
			table.insert(s_Result.parts, { partition = l_Slot.target.partition, instance = l_Slot.target.instance, word = l_Slot.word,
				seat = l_Slot.seat, at = { s_At.x, s_At.y, s_At.z } })
		end
	end

	local s_Note = self:NoteOf(s_Result.vehicle)

	if s_Note ~= nil then
		local s_ByGuid = m_ByGuid(s_Result.parts)
		s_Result.model = { name = s_Note.name, id = s_Note.models.Vehicle, key = s_Note.key, items = {} }

		for _, l_Guid in ipairs(s_Note.kept or {}) do
			if s_ByGuid[l_Guid] ~= nil then
				s_ByGuid[l_Guid].isKept = true
			end
		end

		for _, l_Part in ipairs(s_Result.parts) do
			l_Part.isOwn = l_Part.word == 'Track' and not l_Part.isKept and TrackComponentData(EbxEdits.Find(l_Part)).mesh ~= nil or nil
		end

		for _, l_List in ipairs({ s_Note.objects, s_Note.places }) do
			for _, l_Item in ipairs(l_List) do
				local s_Use = s_Note.uses[l_Item.id]
				local s_Parts = {}

				for _, l_Guid in ipairs(s_Use ~= nil and s_Use.parts or {}) do
					table.insert(s_Parts, s_ByGuid[l_Guid] ~= nil and s_ByGuid[l_Guid].instance or nil)
				end

				table.insert(s_Result.model.items, { id = l_Item.id, name = l_Item.name, purpose = l_Item.purpose, parent = l_Item.parent,
					parts = s_Parts, sit = s_Use ~= nil and s_Use.sit or nil, chosen = s_Use ~= nil and s_Use.chosen or nil })
			end
		end
	end

	return s_Result
end

---The vehicles of the level for the add-on, as JSON text.
function VehicleReceive:List(p_Player)
	local s_Rows = WithLuaCollectorPaused(function() return GameplayCatalog:List('vehicle').rows end)
	local s_Open = self.m_Open[p_Player.name]
	local s_List = { version = self.VERSION, vehicles = {} }

	for i, l_Row in ipairs(s_Rows) do
		local s_Instance = tostring(l_Row.instance):lower()

		if s_Open ~= nil and tostring(s_Open.instance):lower() == s_Instance then
			-- The add-on counts from zero.
			s_List.open = i - 1
		end

		s_List.vehicles[i] = { partition = l_Row.partition, instance = s_Instance, name = l_Row.name, path = l_Row.path,
			isStock = l_Row.origin == 'game', stock = m_PartitionName(l_Row) }
	end

	return json.encode(s_List)
end

VehicleReceive = VehicleReceive()

return VehicleReceive
