---@class ScopeLens
---Real scopes: sights that magnify only inside their lens. The switch is in the note '@attachments' of the weapon
---(WeaponAttachments): lens = { eye, center, radius, exitPupil, aimingModel, reticle }. eye is where the soldier looks from.
---center, radius and exitPupil are there only when the author set them. This file finds them otherwise, from the model that
---the attachment has at that moment. aimingModel is the model that the switch replaced, reticle marks one that it added.
---
---Lengths are in metres in the space of the sight's model. x points left, y up and z forward.
ScopeLens = class 'ScopeLens'

local EbxEdits = require '__shared/EbxEdits'
local Reticles = require 'ScopeReticles'

-- The scopes of the game that magnify, by the folder of the model: the middle of the rear glass and the radius that its tube
-- or the dark ring of its aiming model leaves free. The aiming model of those with a reticle here fills the screen, so
-- they keep the model from the hip.
local SCOPES = {
	acog = { y = 0.0317, z = -0.0673, radius = 0.0088 },
	ballistic_scope = { y = 0.0348, z = -0.1271, radius = 0.0137, reticle = 'ballistic_scope' },
	m145 = { y = 0.0366, z = -0.0489, radius = 0.0107 },
	pka = { y = 0.0289, z = -0.0469, radius = 0.0129 },
	['pks-07'] = { y = 0.035, z = -0.1263, radius = 0.011, reticle = 'pks-07' },
	['pso-1'] = { y = 0.0326, z = -0.1042, radius = 0.0084 },
	rifle_scope = { y = 0.0369, z = -0.1296, radius = 0.0111, reticle = 'rifle_scope' },
}

-- Whether this vu.exe can read the models and pictures of real scopes. A missing function raises an error.
local CAN_UNPACK = pcall(function() return AssetCompiler.Unpack end)

-- For a sight of the author in which no opening is found.
local RADIUS = 0.012

-- The engine draws a black border of this size around the lens, which covers the gap to the tube.
local BORDER = 1.15

local MIN_EXIT_PUPIL = 0.15

-- The world's field of view from the hip, in degrees.
local HIP_VIEW = 55

function ScopeLens:__init()
	-- The openings of the author's sights, by the model and the eye.
	self.m_Openings = {}

	GameplayEdits:AddOp('scopeLens', function(_, p_Args) return self:Read(p_Args) end, true)
end

-- ---------------------------------------------------------------------------------------------
-- The opening of the author's sights

-- How far from the eye line a sight has its tube, and what still counts as its glass.
local TUBE_RADIUS = 0.04
local GLASS_RADIUS = 0.003

-- The directions around the eye line in which a tube must have an edge.
local SECTORS = 8

---A list of numbers as the Blender add-on sends it, four bytes for each.
---@param p_Text string a JSON string
---@param p_Format string of string.unpack
local function m_Numbers(p_Text, p_Format)
	local s_Bytes = AssetCompiler:Unpack(p_Text:sub(2, -2))
	local s_Numbers = {}

	for i = 1, #s_Bytes, 4 do
		table.insert(s_Numbers, (string.unpack(p_Format, s_Bytes, i)))
	end

	return s_Numbers
end

---The triangles of a model as lists of three points.
local function m_Triangles(p_Document)
	local s_Fields = AssetCompiler:JsonFields(AssetCompiler:Read(p_Document), { 'parts' })
	local s_Triangles = {}

	for _, l_Part in ipairs(AssetCompiler:JsonItems(s_Fields.parts)) do
		local s_Part = AssetCompiler:JsonFields(l_Part, { 'positions', 'indices' })
		local s_Positions, s_Indices = m_Numbers(s_Part.positions, '<f'), m_Numbers(s_Part.indices, '<i4')
		local s_Points = {}

		for i = 1, #s_Positions, 3 do
			table.insert(s_Points, Vec3(s_Positions[i], s_Positions[i + 1], s_Positions[i + 2]))
		end

		for i = 1, #s_Indices, 3 do
			table.insert(s_Triangles, { s_Points[s_Indices[i] + 1], s_Points[s_Indices[i + 1] + 1], s_Points[s_Indices[i + 2] + 1] })
		end
	end

	return s_Triangles
end

---How near a flat polygon comes to the origin. 0 when it covers it.
---@param p_Points table[] { x, y }
local function m_Distance(p_Points)
	local s_Distance = math.huge
	local s_Left, s_Right = false, false

	for i, l_From in ipairs(p_Points) do
		local s_To = p_Points[i % #p_Points + 1]
		local s_X, s_Y = s_To.x - l_From.x, s_To.y - l_From.y
		local s_Length = s_X * s_X + s_Y * s_Y
		local s_Along = s_Length > 0 and math.max(0, math.min(1, -(l_From.x * s_X + l_From.y * s_Y) / s_Length)) or 0
		local s_Side = l_From.x * s_Y - l_From.y * s_X

		s_Distance = math.min(s_Distance, math.sqrt((l_From.x + s_Along * s_X) ^ 2 + (l_From.y + s_Along * s_Y) ^ 2))
		s_Left = s_Left or s_Side > 0
		s_Right = s_Right or s_Side < 0
	end

	return s_Left ~= s_Right and 0 or s_Distance
end

---The part of a triangle that is behind p_Z, seen from the eye, on the plane through p_Center.
local function m_Seen(p_Triangle, p_Z, p_Eye, p_Center)
	local s_Points = {}

	local function Add(p_Point)
		local s_Scale = (p_Center.z - p_Eye.z) / (p_Point.z - p_Eye.z)
		table.insert(s_Points, { x = p_Eye.x + (p_Point.x - p_Eye.x) * s_Scale - p_Center.x,
			y = p_Eye.y + (p_Point.y - p_Eye.y) * s_Scale - p_Center.y })
	end

	for i, l_From in ipairs(p_Triangle) do
		local s_To = p_Triangle[i % 3 + 1]

		if l_From.z < p_Z then
			Add(l_From)
		end

		if (l_From.z < p_Z) ~= (s_To.z < p_Z) then
			Add(l_From + (s_To - l_From) * ((p_Z - l_From.z) / (s_To.z - l_From.z)))
		end
	end

	return s_Points
end

---Splits the flat faces that look along the eye line into those that share points.
local function m_Faces(p_Triangles)
	local s_Parents = {}

	local function Root(p_Point)
		while s_Parents[p_Point] ~= p_Point do
			p_Point = s_Parents[p_Point]
		end

		return p_Point
	end

	local s_Flat = {}

	for _, l_Triangle in ipairs(p_Triangles) do
		local s_Normal = (l_Triangle[2] - l_Triangle[1]):Cross(l_Triangle[3] - l_Triangle[1])

		if math.abs(s_Normal.z) > 0.9 * s_Normal.magnitude then
			local s_Keys = {}

			for i, l_Point in ipairs(l_Triangle) do
				s_Keys[i] = string.format('%.5f %.5f %.5f', l_Point.x, l_Point.y, l_Point.z)
				s_Parents[s_Keys[i]] = s_Parents[s_Keys[i]] or s_Keys[i]
			end

			s_Parents[Root(s_Keys[2])] = Root(s_Keys[1])
			s_Parents[Root(s_Keys[3])] = Root(s_Keys[1])
			s_Flat[l_Triangle] = s_Keys[1]
		end
	end

	local s_Faces = {}

	for l_Triangle, l_Key in pairs(s_Flat) do
		local s_Root = Root(l_Key)
		s_Faces[s_Root] = s_Faces[s_Root] or {}
		table.insert(s_Faces[s_Root], l_Triangle)
	end

	return s_Faces
end

---The glass that is nearest to the eye: a flat face that closes the tube.
---@return table|nil glass { triangles, min, max }
local function m_Glass(p_Triangles, p_Eye)
	local s_Glass = nil

	for _, l_Face in pairs(m_Faces(p_Triangles)) do
		local s_Covers = false
		local s_Min, s_Max = l_Face[1][1]:Clone(), l_Face[1][1]:Clone()

		for _, l_Triangle in ipairs(l_Face) do
			s_Covers = s_Covers or m_Distance(m_Seen(l_Triangle, math.huge, p_Eye, Vec3(p_Eye.x, p_Eye.y, l_Triangle[1].z))) == 0

			for _, l_Point in ipairs(l_Triangle) do
				s_Min = Vec3(math.min(s_Min.x, l_Point.x), math.min(s_Min.y, l_Point.y), math.min(s_Min.z, l_Point.z))
				s_Max = Vec3(math.max(s_Max.x, l_Point.x), math.max(s_Max.y, l_Point.y), math.max(s_Max.z, l_Point.z))
			end
		end

		local s_Radius = (s_Max.x - s_Min.x) / 2

		if s_Covers and s_Radius > GLASS_RADIUS and s_Radius < TUBE_RADIUS and s_Min.z > p_Eye.z and
			(s_Glass == nil or s_Min.z < s_Glass.min.z) then
			s_Glass = { triangles = l_Face, min = s_Min, max = s_Max }
		end
	end

	return s_Glass
end

---The middle of the edge of an open tube that is nearest to the eye.
---@return Vec3|nil
local function m_Rim(p_Triangles, p_Eye)
	local s_Points = {}

	for _, l_Triangle in ipairs(p_Triangles) do
		for _, l_Point in ipairs(l_Triangle) do
			if l_Point.z > p_Eye.z and (l_Point.x - p_Eye.x) ^ 2 + (l_Point.y - p_Eye.y) ^ 2 < TUBE_RADIUS ^ 2 then
				table.insert(s_Points, l_Point)
			end
		end
	end

	table.sort(s_Points, function(p_A, p_B) return p_A.z < p_B.z end)

	-- The nearest point in every direction, until there is one in each.
	local s_Nearest, s_Count = {}, 0

	for _, l_Point in ipairs(s_Points) do
		local s_X, s_Y = l_Point.x - p_Eye.x, l_Point.y - p_Eye.y
		local s_Sector = math.floor((math.atan(s_Y, s_X) / math.pi + 1) / 2 * SECTORS) % SECTORS
		local s_Distance = s_X * s_X + s_Y * s_Y

		if s_Nearest[s_Sector] == nil then
			s_Count = s_Count + 1
		end

		if s_Nearest[s_Sector] == nil or s_Distance < s_Nearest[s_Sector].distance then
			s_Nearest[s_Sector] = { point = l_Point, distance = s_Distance }
		end

		if s_Count == SECTORS then
			return Vec3(p_Eye.x, p_Eye.y, l_Point.z)
		end
	end
end

---The lens that fits into a model: the glass nearest to the eye or the open end of the tube, as far as nothing covers it.
---@param p_Eye Vec3
---@return table|nil lens { center, radius }
local function m_Opening(p_Triangles, p_Eye)
	local s_Glass = m_Glass(p_Triangles, p_Eye)
	local s_Center = nil
	local s_IsGlass = {}
	local s_Radius = TUBE_RADIUS

	if s_Glass ~= nil then
		s_Center = Vec3((s_Glass.min.x + s_Glass.max.x) / 2, (s_Glass.min.y + s_Glass.max.y) / 2, s_Glass.min.z)
		s_Radius = (s_Glass.max.x - s_Glass.min.x) / 2

		for _, l_Triangle in ipairs(s_Glass.triangles) do
			s_IsGlass[l_Triangle] = true
		end
	else
		s_Center = m_Rim(p_Triangles, p_Eye)
	end

	if s_Center == nil then
		return nil
	end

	for _, l_Triangle in ipairs(p_Triangles) do
		if not s_IsGlass[l_Triangle] and l_Triangle[1].z > p_Eye.z and l_Triangle[2].z > p_Eye.z and l_Triangle[3].z > p_Eye.z then
			local s_Points = m_Seen(l_Triangle, s_Center.z + 0.0001, p_Eye, s_Center)
			s_Radius = #s_Points > 2 and math.min(s_Radius, m_Distance(s_Points)) or s_Radius
		end
	end

	return s_Radius > GLASS_RADIUS and { center = s_Center, radius = s_Radius / BORDER } or nil
end

-- ---------------------------------------------------------------------------------------------
-- The lens of an attachment

---The rigid object of the attachment that is its scope.
---@param p_Data SoldierWeaponData
---@return table|nil sight { object, game (an entry of SCOPES) or model (an entry of WeaponModels) }
local function m_Sight(p_Data, p_Unlock)
	for _, l_Socket in ipairs(p_Data.sockets) do
		if l_Socket.unlockAsset ~= nil and l_Socket.unlockAsset.instanceGuid == p_Unlock.instanceGuid then
			for _, l_Object in ipairs(l_Socket.availableObjects) do
				local s_Object = l_Object:Is('WeaponRegularSocketObjectData') and WeaponRegularSocketObjectData(l_Object) or nil

				if s_Object ~= nil and s_Object.asset1p ~= nil then
					local s_Game = SCOPES[Asset(s_Object.asset1p).name:lower():match('([^/]+)/[^/]+$')]
					local s_Model = WeaponModels:Find(tostring(s_Object.asset1p.instanceGuid):lower())

					if s_Game ~= nil or s_Model ~= nil then
						return { object = s_Object, game = s_Game, model = s_Model }
					end
				end
			end
		end
	end
end

---One over the magnification, which is what the picture of a real scope leaves for the eye.
local function m_ExitPupil(p_Data, p_Unlock)
	local s_View = HIP_VIEW

	for _, l_Entry in ipairs(p_Data.weaponModifierData) do
		if l_Entry.unlockAsset ~= nil and l_Entry.unlockAsset.instanceGuid == p_Unlock.instanceGuid then
			for _, l_Modifier in ipairs(l_Entry.modifiers) do
				if l_Modifier:Is('WeaponAimingSimulationModifier') then
					local s_Levels = SoldierAimingSimulationData(WeaponAimingSimulationModifier(l_Modifier).aimingController).zoomLevels
					s_View = ZoomLevelData(s_Levels[#s_Levels]).fieldOfView
				end
			end
		end
	end

	return math.max(MIN_EXIT_PUPIL, math.min(1, math.tan(math.rad(s_View / 2)) / math.tan(math.rad(HIP_VIEW / 2))))
end

function ScopeLens:Opening(p_Model, p_Eye)
	local s_Key = string.format('%s %.4f %.4f %.4f', p_Model.id, p_Eye.x, p_Eye.y, p_Eye.z)

	if self.m_Openings[s_Key] == nil then
		self.m_Openings[s_Key] = CAN_UNPACK and m_Opening(m_Triangles(p_Model.document), p_Eye) or false
	end

	return self.m_Openings[s_Key]
end

---@param p_Weapon SoldierWeaponUnlockAsset
---@param p_Unlock UnlockAssetBase the attachment
---@param p_Lens table the lens of the note
---@return table|nil values { center, radius, exitPupil, isFound (false when the model has no opening) }, table|nil sight
function ScopeLens:Values(p_Weapon, p_Unlock, p_Lens)
	local s_Data = SoldierWeaponData(SoldierWeaponBlueprint(p_Weapon.weapon).object)
	local s_Sight = m_Sight(s_Data, p_Unlock)

	if s_Sight == nil then
		return nil
	end

	local s_Eye = Vec3(p_Lens.eye.x, p_Lens.eye.y, p_Lens.eye.z)
	local s_Found = nil

	if s_Sight.game ~= nil then
		s_Found = { center = Vec3(0, s_Sight.game.y, s_Sight.game.z), radius = s_Sight.game.radius }
	else
		s_Found = self:Opening(s_Sight.model, s_Eye)
	end

	local s_Lens = s_Found or { center = Vec3(s_Eye.x, s_Eye.y, 0), radius = RADIUS }
	local s_Center = p_Lens.center

	return {
		center = s_Center ~= nil and Vec3(s_Center.x, s_Center.y, s_Center.z) or s_Lens.center,
		radius = p_Lens.radius or s_Lens.radius,
		exitPupil = p_Lens.exitPupil or m_ExitPupil(s_Data, p_Unlock),
		isFound = s_Found ~= false,
	}, s_Sight
end

local function m_Point(p_Vector)
	return { x = p_Vector.x, y = p_Vector.y, z = p_Vector.z }
end

---Where the soldier looks from in the space of the sight's model.
---@param p_Eye table the same in the space of the weapon
---@return table|nil eye, string|nil error
function ScopeLens:EyeInModel(p_Weapon, p_Unlock, p_Eye)
	local s_Weapon, s_Unlock = GameplayEdits:FindUnlock(p_Weapon), EbxEdits.Find(p_Unlock)
	local s_Data = s_Weapon and SoldierWeaponData(SoldierWeaponBlueprint(s_Weapon.weapon).object)
	local s_Sight = s_Data and s_Unlock and m_Sight(s_Data, s_Unlock)

	if not s_Sight then
		return nil, 'This sight has no model for a lens.'
	end

	return m_Point(s_Sight.object.transform:Inverse() * Vec3(p_Eye.x, p_Eye.y, p_Eye.z))
end

---What the page shows and needs to switch the lens on.
---@param p_Args table { weapon, unlock, lens = the lens of the note or nil, eye = where the soldier looks from, in the space of the weapon }
---@return table|nil result { values, place (the center in the space of the weapon), eye (in the space of the model),
---reticle = { name, handle } for a sight that needs one }, string|nil error
function ScopeLens:Read(p_Args)
	if not CAN_UNPACK then
		return nil, 'Real scopes need a newer version of VU on the server.'
	end

	local s_Eye, s_Error = self:EyeInModel(p_Args.weapon, p_Args.unlock, p_Args.eye)

	if s_Eye == nil then
		return nil, s_Error
	end

	local s_Weapon, s_Unlock = GameplayEdits:FindUnlock(p_Args.weapon), EbxEdits.Find(p_Args.unlock)
	local s_Values, s_Sight = self:Values(s_Weapon, s_Unlock, p_Args.lens or { eye = s_Eye })
	local s_Name = s_Sight.game ~= nil and s_Sight.game.reticle or s_Sight.model ~= nil and 'cross' or nil
	local s_Reticle = nil

	if s_Name ~= nil and p_Args.needsReticle then
		s_Reticle = { name = s_Name, handle = AssetCompiler:Put(AssetCompiler:Unpack(Reticles[s_Name])) }
	end

	return { values = { center = m_Point(s_Values.center), radius = s_Values.radius, exitPupil = s_Values.exitPupil,
		isFound = s_Values.isFound }, place = m_Point(s_Sight.object.transform * s_Values.center), eye = s_Eye, reticle = s_Reticle,
		keepsHipModel = s_Sight.game ~= nil and s_Sight.game.reticle ~= nil }
end

---The lenses of all weapons, for ProjectLevel.SetScopeLenses.
---@param p_Records table[] of GameplayEdits:CopiesAndNotes
---@return table[] lenses { weapon (id of its SoldierWeaponData), sight (id of its unlock), center and eye (in the space
---of the bone that carries the sight), radius, exitPupil }
function ScopeLens:Lenses(p_Records)
	local s_Lenses = {}

	for _, l_Record in ipairs(p_Records) do
		if l_Record.scope == 'note' and l_Record.field == '@attachments' then
			local s_Weapon = GameplayEdits:FindUnlock({ partition = l_Record.partitionGuid, instance = l_Record.instanceGuid })

			for _, l_Note in ipairs(s_Weapon ~= nil and l_Record.value or {}) do
				local s_Unlock = l_Note.lens ~= nil and EbxEdits.Find(l_Note.unlock) or nil
				local s_Values, s_Sight = nil, nil

				if s_Unlock ~= nil then
					s_Values, s_Sight = self:Values(s_Weapon, s_Unlock, l_Note.lens)
				end

				if s_Values ~= nil then
					local s_Transform, s_Eye = s_Sight.object.transform, l_Note.lens.eye

					table.insert(s_Lenses, { weapon = tostring(SoldierWeaponBlueprint(s_Weapon.weapon).object.instanceGuid),
						sight = l_Note.unlock.instance, center = m_Point(s_Transform * s_Values.center),
						eye = m_Point(s_Transform * Vec3(s_Eye.x, s_Eye.y, s_Eye.z)), radius = s_Values.radius, exitPupil = s_Values.exitPupil })
				end
			end
		end
	end

	return s_Lenses
end

ScopeLens = ScopeLens()

return ScopeLens
