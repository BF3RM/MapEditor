-- ext/Client/NativeViewport.lua
-- Gameface port: the three.js/WebGL viewport can't render in Gameface, so the
-- in-world editor overlay (hover-highlight + selection boxes) is drawn natively
-- via VEXT DebugRenderer, depth-correct, from the game objects the client tracks.
--
-- Picking stays in the WebUI (three.js Raycaster is CPU and works headless): the
-- WebUI raycasts on mouse-move/click and pushes the hit guid(s) here; we just draw
-- the boxes for the highlighted / selected objects. Draw calls MUST be issued from
-- UI:DrawHud (that is the only event where DebugRenderer paints).

NativeViewport = class 'NativeViewport'

-- Frames between box-refresh requests for the selection (~4/second at 60fps). Fast enough that a
-- moving vehicle's box tracks it, slow enough to be nothing traffic-wise.
local BOX_REFRESH_FRAMES = 15
-- Most guids asked for in one RequestBoxes message; the server measures each one it is sent.
local BOX_REQUEST_LIMIT = 64

local m_ColorSelected  = Vec4(1.0, 0.45, 0.1, 1.0)  -- orange: selected
local m_ColorHighlight = Vec4(0.95, 0.95, 0.95, 0.9) -- white: hover highlight

function NativeViewport:__init()
	self.m_Active = false
	self.m_SelectedGuids = {}        -- [guidString] = true
	self.m_HighlightedGuid = nil     -- single guid string under the cursor
	self.m_GizmoCenter = nil         -- Vec3 sent from JS (selectionGroup origin), or nil

	-- Which overlays to draw (GH #395). maxDistance 0 = unlimited; anything else culls markers
	-- further than that from the camera, which also bounds the per-frame DebugRenderer cost on a
	-- busy level.
	self.m_Overlays = {
		visible = true,
		enabled = true,
		selection = true,
		collision = false,
		highlight = true,
		symbols = true,
		scenery = false,
		others = true,
		maxDistance = 0,
	}
end

--- Apply overlay visibility settings pushed from the WebUI. Unknown/missing keys keep their
--- current value, so the UI can send partial updates.
---@param p_Settings table
function NativeViewport:SetOverlaySettings(p_Settings)
	if type(p_Settings) ~= 'table' then
		return
	end

	for l_Key, l_Default in pairs(self.m_Overlays) do
		local l_Value = p_Settings[l_Key]

		if type(l_Value) == type(l_Default) then
			self.m_Overlays[l_Key] = l_Value
		end
	end
end

-- p_List = {x, y, z} from JS (selectionGroup world origin), or empty to clear.
function NativeViewport:SetGizmoCenter(p_List)
	if type(p_List) == 'table' and #p_List >= 3 then
		self.m_GizmoCenter = Vec3(p_List[1], p_List[2], p_List[3])
	else
		self.m_GizmoCenter = nil
	end
end

function NativeViewport:SetActive(p_Active)
	self.m_Active = p_Active
	if not p_Active then
		self.m_HighlightedGuid = nil
		-- Parts of an object can break while the author plays, so its lines are made again after that.
		SelectionCollision:OnDraw({})
	end
end

function NativeViewport:SetHighlight(p_Guid)
	if p_Guid == nil or p_Guid == '' then
		self.m_HighlightedGuid = nil
	else
		self.m_HighlightedGuid = tostring(p_Guid)
	end
end

--- Report, per selected object, whether this realm has anything to outline it with.
--- Exposed to the WebUI so a test (or a bug report) can tell "no box" from "not selected".
function NativeViewport:SelectionBoxReport(p_Extra)
	local s_Rows = {}

	for l_GuidStr, _ in pairs(self.m_SelectedGuids) do
		local s_Object = GameObjectManager.m_GameObjects[l_GuidStr]
		local s_Entities, s_Boxes = 0, 0

		if s_Object ~= nil and s_Object.gameEntities ~= nil then
			for _, l_GE in pairs(s_Object.gameEntities) do
				s_Entities = s_Entities + 1

				if l_GE.aabb ~= nil or (l_GE.entity ~= nil and l_GE.isSpatial) then
					s_Boxes = s_Boxes + 1
				end
			end
		end

		table.insert(s_Rows, {
			guid = l_GuidStr,
			name = s_Object ~= nil and tostring(s_Object.name) or 'MISSING',
			entities = s_Entities,
			boxes = s_Boxes,
		})
	end

	local s_Report = p_Extra or {}
	s_Report.active = self.m_Active == true
	s_Report.rows = s_Rows

	WebUI:ExecuteJS('window.__boxReport = ' .. json.encode(s_Report) .. ';')
end

function NativeViewport:SetSelection(p_GuidList)
	self.m_SelectedGuids = {}
	if type(p_GuidList) == 'table' then
		for _, l_Guid in ipairs(p_GuidList) do
			self.m_SelectedGuids[tostring(l_Guid)] = true
		end
	end
end

-- Draw an axis-aligned box as 12 edges, given its extents and a world transform.
local function DrawBoxEdges(p_Min, p_Max, p_Transform, p_Color, p_DrawLine)
	local function Corner(p_X, p_Y, p_Z)
		return Vec3(
			p_Transform.trans.x + p_Transform.left.x * p_X + p_Transform.up.x * p_Y + p_Transform.forward.x * p_Z,
			p_Transform.trans.y + p_Transform.left.y * p_X + p_Transform.up.y * p_Y + p_Transform.forward.y * p_Z,
			p_Transform.trans.z + p_Transform.left.z * p_X + p_Transform.up.z * p_Y + p_Transform.forward.z * p_Z)
	end

	local c = {
		Corner(p_Min.x, p_Min.y, p_Min.z), Corner(p_Max.x, p_Min.y, p_Min.z),
		Corner(p_Max.x, p_Min.y, p_Max.z), Corner(p_Min.x, p_Min.y, p_Max.z),
		Corner(p_Min.x, p_Max.y, p_Min.z), Corner(p_Max.x, p_Max.y, p_Min.z),
		Corner(p_Max.x, p_Max.y, p_Max.z), Corner(p_Min.x, p_Max.y, p_Max.z),
	}

	-- bottom face, top face, then the four verticals
	local s_Edges = { {1,2},{2,3},{3,4},{4,1}, {5,6},{6,7},{7,8},{8,5}, {1,5},{2,6},{3,7},{4,8} }

	for _, l_E in ipairs(s_Edges) do
		p_DrawLine(c[l_E[1]], c[l_E[2]], p_Color)
	end
end

local function DrawLine(p_From, p_To, p_Color)
	LevelView:DrawLine(p_From, p_To, p_Color)
end

-- The engine draws a whole box much faster than 12 cut edges.
local function DrawBounds(p_Box, p_Transform, p_Color)
	local s_Center = (p_Box.min + p_Box.max) * 0.5
	local s_World = p_Transform.trans + p_Transform.left * s_Center.x + p_Transform.up * s_Center.y +
		p_Transform.forward * s_Center.z

	if LevelView:Contains(s_World, (p_Box.max - s_Center).magnitude) then
		DebugRenderer:DrawOBB(p_Box, p_Transform, p_Color)
	else
		DrawBoxEdges(p_Box.min, p_Box.max, p_Transform, p_Color, DrawLine)
	end
end

-- Draw every spatial entity's OBB for one game object.
local function DrawGameObject(p_GameObject, p_Color)
	if p_GameObject == nil or p_GameObject.gameEntities == nil then
		return
	end
	for _, l_GameEntity in pairs(p_GameObject.gameEntities) do
		if l_GameEntity.entity ~= nil and l_GameEntity.isSpatial then
			pcall(function()
				local s_Spatial = SpatialEntity(l_GameEntity.entity)
				local s_Box = l_GameEntity.aabb

				if s_Spatial ~= nil and s_Box ~= nil then
					-- The entity can have moved away from its object, for example when it fell.
					DrawBounds(AxisAlignedBox(s_Box.min, s_Box.max),
						ToWorld(ToLocal(s_Box.transform, l_GameEntity.transform), s_Spatial.transform), p_Color)
				end
			end)
		elseif l_GameEntity.isSpatial and l_GameEntity.aabb ~= nil then
			-- No engine entity in THIS realm. A networked vehicle is built by the server and the
			-- client never gets a handle to its entities, so the branch above skips it and a
			-- vehicle could never be outlined. The server sends its box instead
			-- (ReplicatedSpatialEntity); it is stored relative to the object, so put it back into
			-- world space before drawing.
			pcall(function()
				local s_Transform = l_GameEntity.aabb.transform

				if p_GameObject.transform ~= nil then
					s_Transform = ToWorld(s_Transform, p_GameObject.transform)
				end

				DrawBoxEdges(l_GameEntity.aabb.min, l_GameEntity.aabb.max, s_Transform, p_Color, DrawLine)
			end)
		end
	end

	-- Recurse into child GameObjects so nested children's AABBs draw too — parity with the
	-- three.js viewport, which walks the whole subtree on select/highlight (GameObject.ts). The
	-- native drawer previously only drew the top object's own entities. Data's already here: each
	-- child carries its own gameEntities with live entity handles. (`local function` above already
	-- supports this self-recursion — the local is in scope inside its own body.)
	if p_GameObject.children ~= nil then
		for _, l_Child in pairs(p_GameObject.children) do
			DrawGameObject(l_Child, p_Color)
		end
	end
end

---The object whose symbol is at a pixel that LevelView:FindCursor gives.
---@return string|nil guid
function NativeViewport:PickSymbol(p_Eye, p_X, p_Y)
	if self.m_Overlays.enabled and self.m_Overlays.symbols then
		return Symbols:Pick(p_Eye, p_X, p_Y, self.m_Overlays)
	end
end

-- Called from UI:DrawHud each frame.
function NativeViewport:OnDraw()
	if not self.m_Active or not self.m_Overlays.visible then
		return
	end
	if GameObjectManager == nil or GameObjectManager.m_GameObjects == nil then
		return
	end

	local s_Overlays = self.m_Overlays

	if s_Overlays.enabled and s_Overlays.symbols then
		Symbols:OnDraw(s_Overlays, function(p_Guid)
			return self.m_SelectedGuids[p_Guid] and m_ColorSelected or self.m_HighlightedGuid == p_Guid and m_ColorHighlight or nil
		end)
	end

	-- A replicated box is a snapshot: the vehicle drives off under physics and the box stays put,
	-- because this realm has no entity handle to follow. Ask the server to re-measure what is
	-- selected, a few times a second. Only the selection, only while the viewport is drawing, and
	-- only when something selected actually carries a replicated box -- so a normal editing session
	-- with statics selected sends nothing at all.
	self.m_BoxRefreshTick = (self.m_BoxRefreshTick or 0) + 1

	if self.m_BoxRefreshTick >= BOX_REFRESH_FRAMES then
		self.m_BoxRefreshTick = 0

		if s_Overlays.enabled and s_Overlays.selection then
			SelectedParts:Find()
		end

		local s_Wanted = {}

		self.m_BoxAsked = self.m_BoxAsked or {}

		-- Forget objects that are no longer selected, so reselecting one asks again (and this
		-- table cannot grow for the whole session).
		for l_GuidStr, _ in pairs(self.m_BoxAsked) do
			if self.m_SelectedGuids[l_GuidStr] == nil then
				self.m_BoxAsked[l_GuidStr] = nil
			end
		end

		local s_Fresh = {}

		for l_GuidStr, _ in pairs(self.m_SelectedGuids) do
			local s_Object = GameObjectManager.m_GameObjects[l_GuidStr]

			if s_Object ~= nil then
				-- Three cases, and only the first two are worth a message:
				--
				--   mover    - a replicated box for something physics-driven. It goes stale the
				--              moment the vehicle moves, so re-measure it every refresh.
				--   no box   - nothing drawable on this realm at all. Since the client's
				--              blueprint hook never fires, EVERY vanilla object arrives as
				--              server-only transfer data carrying no entities, so selecting a
				--              vanilla LAV outlined nothing: the old condition required an
				--              already-replicated entity, which such an object can never have.
				--              Ask ONCE -- a static does not move, and the reply gives it a box.
				--   local    - a real client entity; it draws itself, so ask for nothing.
				local s_Mover, s_Drawable = false, false

				-- Only something the EDITOR spawned is re-measured continuously. A vanilla vehicle
				-- is not being dragged by anyone, so one box is enough -- and re-measuring every
				-- vanilla selection ran the server out of memory (exit 8) after a handful of
				-- vehicles: each refresh made it walk the object's entities and build a payload,
				-- four times a second, for objects that were never moving in the first place.
				-- If a vanilla vehicle does drive off, reselecting it measures again.
				local s_IsSpawned = s_Object.origin == GameObjectOriginType.Custom or
					s_Object.origin == GameObjectOriginType.CustomChild

				if s_Object.gameEntities ~= nil then
					for _, l_GE in pairs(s_Object.gameEntities) do
						if l_GE.isReplicated then
							s_Drawable = s_Drawable or l_GE.aabb ~= nil

							if s_IsSpawned and string.find(tostring(l_GE.typeName), 'Vehicle') ~= nil then
								s_Mover = true
							end
						elseif l_GE.entity ~= nil and l_GE.isSpatial then
							s_Drawable = true
						end
					end
				end

				if s_Mover then
					table.insert(s_Wanted, l_GuidStr)
				elseif not s_Drawable and self.m_BoxAsked[l_GuidStr] == nil then
					table.insert(s_Fresh, l_GuidStr)
				end
			end
		end

		-- Bound the message: selecting a whole level would otherwise ask for everything at once.
		-- Only what is actually sent is marked as asked, so the remainder comes on later refreshes.
		for _, l_GuidStr in ipairs(s_Fresh) do
			if #s_Wanted >= BOX_REQUEST_LIMIT then
				break
			end

			self.m_BoxAsked[l_GuidStr] = true
			table.insert(s_Wanted, l_GuidStr)
		end

		if #s_Wanted > 0 then
			NetEvents:SendLocal('MapEditor:RequestBoxes', json.encode(s_Wanted))
		end
	end

	if s_Overlays.enabled and s_Overlays.others then
		OtherAuthors:OnDraw(self.m_SelectedGuids, DrawGameObject)
	end

	-- Selected objects (orange).
	if s_Overlays.enabled and s_Overlays.selection then
		for l_GuidStr, _ in pairs(self.m_SelectedGuids) do
			DrawGameObject(GameObjectManager.m_GameObjects[l_GuidStr], m_ColorSelected)
		end

		SelectedParts:OnDraw(DrawBounds, m_ColorSelected)
	end

	SelectionCollision:OnDraw(s_Overlays.enabled and s_Overlays.collision and self.m_SelectedGuids or {})

	-- Hover highlight (white), unless it's already selected.
	if s_Overlays.enabled and s_Overlays.highlight
		and self.m_HighlightedGuid ~= nil and self.m_SelectedGuids[self.m_HighlightedGuid] ~= true then
		DrawGameObject(GameObjectManager.m_GameObjects[self.m_HighlightedGuid], m_ColorHighlight)
	end
end

-- Average world centre of the selected objects (from their spatial AABB transforms).
function NativeViewport:GetSelectionCenter()
	if GameObjectManager == nil or GameObjectManager.m_GameObjects == nil then
		return nil
	end
	local s_Sum = Vec3(0, 0, 0)
	local s_Count = 0
	for l_GuidStr, _ in pairs(self.m_SelectedGuids) do
		local s_GameObject = GameObjectManager.m_GameObjects[l_GuidStr]
		if s_GameObject ~= nil and s_GameObject.gameEntities ~= nil then
			for _, l_GameEntity in pairs(s_GameObject.gameEntities) do
				if l_GameEntity.entity ~= nil and l_GameEntity.isSpatial then
					local s_Ok = pcall(function()
						local s_Spatial = SpatialEntity(l_GameEntity.entity)
						if s_Spatial ~= nil and s_Spatial.aabbTransform ~= nil then
							s_Sum = s_Sum + s_Spatial.aabbTransform.trans
							s_Count = s_Count + 1
						end
					end)
					if s_Ok then break end
				end
			end
		end
	end
	if s_Count == 0 then
		return nil
	end
	return Vec3(s_Sum.x / s_Count, s_Sum.y / s_Count, s_Sum.z / s_Count)
end

NativeViewport.DrawBoxEdges = DrawBoxEdges
return NativeViewport()
