---@class MapEditorClient
MapEditorClient = class 'MapEditorClient'

---@type Logger
local m_Logger = Logger("MapEditorClient", false)

require "WebUpdater"
require "Freecam"
require "LevelView"
require "Symbols"
require "SelectionCollision"
require "SelectedParts"
require "Reach"
require "Editor"
require "UIManager"
require "MessageActions"
require "ClientTransactionManager"
require "ClientGameObjectManager"
require "PartitionInspector"
require "TerrainOutline"
require "TerrainBrush"
require "OutlineEditor"
require "PlacementTools"
local m_AssetClient = require "AssetClient"
local m_DocumentPreview = require "DocumentPreview"
require "GameplayPreview"
require "Gameplay"
require "PlayMode"
require "WeaponPlay"
require "VehiclePlay"
require "WeaponLoadouts"
require "WeaponListen"
require "EffectPreview"
require "WeaponEffects"
require "SeatPoses"
require "AssetThumbnail"
require "LiveInspection"
require "ShaderEditClient"
require "BuildTestClient"
require "MapProjectClient"
require "Minimap"
require "MinimapTextures"
require "ProjectObjectsClient"
require "Lights"
require "Prefabs"
require "OtherAuthors"

Events:Subscribe('MapEditor:BuildProject', function(p_Build)
	local s_Build = json.decode(p_Build)
	NetEvents:SendLocal('ProjectManager:Build', s_Build.name, s_Build.isForTest)
end)

Events:Subscribe('MapEditor:PageError', function(p_Text)
	m_Logger:Error('Error in the page: ' .. json.decode(p_Text))
end)

NetEvents:Subscribe('MapEditorClient:ProjectBuild', function(p_Result)
	WebUpdater:AddUpdate('ProjectBuild', p_Result)
end)

Events:Subscribe('MapEditor:BakeLight', function(p_IsWanted)
	NetEvents:SendLocal('LevelLight:Bake', json.decode(p_IsWanted))
end)

local ProjectLevel = require '__shared/ProjectLevel'

NetEvents:Subscribe('LevelWater:Show', function(p_Water)
	-- The server sends it again when the level of this client is ready.
	if Gameplay.m_IsLevelLoaded then
		ProjectLevel.ShowWater(p_Water)
	end
end)

NetEvents:Subscribe('LevelLight:Status', function(p_Status)
	WebUpdater:AddUpdate('ProjectLight', p_Status)
end)

-- The members of an enum as this game version defines them. VEXT makes every enum a global table.
Events:Subscribe('MapEditor:EnumValues', function(p_Json)
	local s_Request = json.decode(p_Json)
	local s_Enum = _G[s_Request.type]
	if type(s_Enum) ~= 'table' then
		WebUpdater:Reply(s_Request.id, { error = 'Unknown enum ' .. tostring(s_Request.type) })
		return
	end

	local s_Members = {}
	for l_Name, l_Value in pairs(s_Enum) do
		if type(l_Name) == 'string' and type(l_Value) == 'number' then
			table.insert(s_Members, { name = l_Name, value = l_Value })
		end
	end
	table.sort(s_Members, function(a, b)
		if a.value ~= b.value then
			return a.value < b.value
		end

		return a.name:lower() < b.name:lower()
	end)
	WebUpdater:Reply(s_Request.id, s_Members)
end)

local m_NativeViewport = require "NativeViewport"

function MapEditorClient:__init()
	m_Logger:Write("Initializing MapEditorClient")
	self:RegisterEvents()
end

function MapEditorClient:RegisterEvents()
	--VEXT events
	Events:Subscribe('Client:UpdateInput', self, self.OnUpdateInput)
	Events:Subscribe('Extension:Loaded', self, self.OnExtensionLoaded)
	Events:Subscribe('Extension:Unloading', self, self.OnExtensionUnloading)
	Events:Subscribe('Engine:Message', self, self.OnEngineMessage)
	Events:Subscribe('Engine:Update', self, self.OnUpdate)
	Events:Subscribe('Partition:Loaded', self, self.OnPartitionLoaded)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('UpdateManager:Update', self, self.OnUpdatePass)
	Events:Subscribe('UI:DrawHud', self, self.OnDrawHud)
	Events:Subscribe('Level:LoadingInfo', self, self.OnLoadingInfo)
	Events:Subscribe('Level:LoadResources', self, self.OnLoadResources)

	-- Editor Events
	NetEvents:Subscribe('MapEditorClient:ReceivePartitions', self, self.OnReceivePartitions)
	NetEvents:Subscribe('MapEditorClient:ReceiveProjectData', self, self.OnReceiveProjectData)
	NetEvents:Subscribe('MapEditorClient:ReceiveProjectHeaders', self, self.OnReceiveProjectHeaders)
	NetEvents:Subscribe('MapEditorClient:ReceiveCurrentProjectHeader', self, self.OnReceiveCurrentProjectHeader)
	NetEvents:Subscribe('MapEditorClient:ProjectImportFinished', self, self.OnProjectImportFinished)
	NetEvents:Subscribe('MapEditorClient:AssetResult', self, self.OnAssetResult)
	NetEvents:Subscribe('MapEditorClient:AssetVersions', self, self.OnAssetVersions)
	NetEvents:Subscribe('MapEditor:TerrainLayer', TerrainBrush, TerrainBrush.OnLayer)

	-- WebUI events
	Events:Subscribe('MapEditor:UIReloaded', self, self.OnUIReloaded)
	Events:Subscribe('MapEditor:SendToServer', self, self.OnSendCommandsToServer)
	Events:Subscribe('MapEditor:ReceiveMessage', self, self.OnReceiveMessages)

	Events:Subscribe('MapEditor:SetHighlight', self, self.OnSetHighlight)
	Events:Subscribe('MapEditor:SetSelection', self, self.OnSetSelection)
	Events:Subscribe('MapEditor:SetSelectedParts', self, self.OnSetSelectedParts)
	Events:Subscribe('MapEditor:BoxReport', self, self.OnBoxReport)
	Events:Subscribe('MapEditor:SetGizmoMode', self, self.OnSetGizmoMode)
	Events:Subscribe('MapEditor:SetWorldSpace', self, self.OnSetWorldSpace)
	Events:Subscribe('MapEditor:SetGizmoCenter', self, self.OnSetGizmoCenter)
	Events:Subscribe('MapEditor:SetGizmoBasis', self, self.OnSetGizmoBasis)
	Events:Subscribe('MapEditor:SetOverlaySettings', self, self.OnSetOverlaySettings)
	Events:Subscribe('MapEditor:SetLevelView', self, self.OnSetLevelView)
	Events:Subscribe('MapEditor:SetLevelCovers', self, self.OnSetLevelCovers)
	Events:Subscribe('MapEditor:NativePick', self, self.OnNativePick)
	Events:Subscribe('MapEditor:LevelPoint', Editor, Editor.OnLevelPoint)
	Events:Subscribe('MapEditor:SurfacePoints', PlacementTools, PlacementTools.OnSurfacePoints)
	Events:Subscribe('MapEditor:PlacementPreview', PlacementTools, PlacementTools.OnPreview)
	Events:Subscribe('MapEditor:FreeView', Editor, Editor.OnFreeView)
	Events:Subscribe('MapEditor:NativeHighlight', self, self.OnNativeHighlight)
	Events:Subscribe('MapEditor:EnableFreeCamMovement', self, self.OnEnableFreeCamMovement)
	Events:Subscribe('MapEditor:DisableEditorMode', self, self.OnDisableEditorMode)
	Events:Subscribe('MapEditor:controlStart', self, self.OnCameraControlStart)
	Events:Subscribe('MapEditor:controlEnd', self, self.OnCameraControlEnd)
	Events:Subscribe('MapEditor:controlUpdate', self, self.OnCameraControlUpdate)
	Events:Subscribe('MapEditor:FocusCamera', self, self.OnFocusCamera)
	-- Terrain mode (ext/Client/TerrainBrush.lua): toolbar settings, the cursor ray, paint on/off,
	-- and two test/support hooks.
	Events:Subscribe('MapEditor:TerrainBrush', TerrainBrush, TerrainBrush.OnSettings)
	Events:Subscribe('MapEditor:TerrainBrushRay', TerrainBrush, TerrainBrush.OnRay)
	Events:Subscribe('MapEditor:TerrainBrushPaint', TerrainBrush, TerrainBrush.OnPaint)
	Events:Subscribe('MapEditor:TerrainReport', TerrainBrush, TerrainBrush.OnReport)
	Events:Subscribe('MapEditor:TerrainProbe', TerrainBrush, TerrainBrush.OnProbe)
	-- the WebUI boots lazily (first F1), after the layer of a late join arrived: hand it the layer again
	Events:Subscribe('MapEditor:UIReady', TerrainBrush, TerrainBrush.OnUIReady)

	-- Hooks
	Hooks:Install('Input:PreUpdate', 200, self, self.OnUpdateInputHook)
	Hooks:Install('UI:PushScreen', 999, self, self.OnPushScreen)

	Hooks:Install('ResourceManager:LoadBundles', 900, self, self.OnLoadBundles)
    Hooks:Install('EntityFactory:CreateFromBlueprint', 900, self, self.OnEntityCreateFromBlueprint)
	Hooks:Install('EntityFactory:Create', 999, self, self.OnEntityCreate)
end

----------- Game functions----------------

---@param p_Delta number
---@param p_SimulationDelta number
function MapEditorClient:OnUpdate(p_Delta, p_SimulationDelta)
	-- Perform a lazy WebUI boot requested by F1, here in Engine:Update — doing WebUI:Init()
	-- inside the input event froze the client.
	UIManager:PumpPendingBoot()
	UIManager:TickAutoEnter(p_Delta)
	WebUpdater:OnUpdate(p_Delta, p_SimulationDelta)
	OtherAuthors:OnUpdate(p_Delta, UIManager.m_ActiveMode == EditorMode.Editor, m_NativeViewport.m_SelectedGuids)
end

function MapEditorClient:OnLevelLoaded(p_MapName, p_GameModeName)
	if not ME_CONFIG.LAZY_WEBUI then
		UIManager:BootWebUI()
	end
	InstanceParser:OnLevelLoaded(p_MapName, p_GameModeName)
	FreeCam:OnLevelLoaded(p_MapName)
	-- Dev/test: schedule the auto-enter (fires ~5s later via TickAutoEnter in OnUpdate).
	UIManager:RequestDevAutoEnter()

end

function MapEditorClient:OnExtensionLoaded()
	local s_Level = SharedUtils:GetLevelName()

	-- A client that joins loads the scripts in the loading screen, before the level of the server.
	if s_Level ~= nil and s_Level ~= 'Levels/Web_Loading/Web_Loading' then
		NetEvents:SendLocal('MapEditor:RequestPartitions')
	end

	-- Lazy WebUI: defer the boot to the first F1 (UIManager:BootWebUI) so the Gameface
	-- app's ~400-500MB never stack on top of the level-load memory peak (32-bit process).
	if ME_CONFIG.LAZY_WEBUI then
		return
	end

	-- Eager boot. Default input to the GAME (freecam) on load; the WebUI grabs it only in
	-- editor mode (F1). Without this the shown WebUI swallows mouse+keyboard so
	-- freecam/WASD stop working.
	UIManager:BootWebUI()
end

---After a reload of the scripts in a running level the events of its load do not come, so this also does their work.
---@param p_Kept table|nil what OnExtensionUnloading sent, nil before the level of a client that joins has begun to load
function MapEditorClient:OnReceivePartitions(p_Partitions, p_Kept)
	InstanceParser:ReadPartitions(p_Partitions)

	-- After two reloads the answers to both can come to the same scripts.
	if p_Kept == nil or RegisteredCopies.m_Active then
		return
	end

	StagedBundles:RestoreKept(p_Kept.staged)

	-- This client still loads the level, and gets the events.
	if p_Kept.copies == nil then
		return
	end

	RegisteredCopies:RestoreIds(p_Kept.copies)
	Events:DispatchLocal('Level:Loaded', SharedUtils:GetLevelName(), SharedUtils:GetCurrentGameMode())
	ClientTransactionManager:ClientReady()
end

function MapEditorClient:OnExtensionUnloading()
	--Editor:OnExtensionUnloading() -- TODO: this was never implemented?
	-- Scripts that wait for the answer to an earlier reload know nothing yet, and the server still has what the last ones sent.
	if StagedBundles.m_LevelName ~= nil then
		NetEvents:SendLocal('MapEditor:Keep', { copies = RegisteredCopies.m_Active and RegisteredCopies:KeepIds() or nil,
			staged = StagedBundles:Keep() })
	end

	GameObjectManager:DeleteCustomObjects()
end

function MapEditorClient:OnPartitionLoaded(p_Partition)
	InstanceParser:OnPartitionLoaded(p_Partition)
end

---@param p_Message Message
function MapEditorClient:OnEngineMessage(p_Message)
	Editor:OnEngineMessage(p_Message)
	ClientTransactionManager:OnEngineMessage(p_Message)
	m_AssetClient.OnEngineMessage(p_Message)
end

function MapEditorClient:OnPushScreen(p_Hook, p_Screen, p_GraphPriority, p_ParentGraph)
	UIManager:OnPushScreen(p_Hook, p_Screen, p_GraphPriority, p_ParentGraph)
end

function MapEditorClient:OnUpdateInputHook(p_Hook, p_Cache, p_DeltaTime)
	FreeCam:OnUpdateInputHook(p_Hook, p_Cache, p_DeltaTime)
end

function MapEditorClient:OnUpdateInput(p_Delta)
	FreeCam:OnUpdateInput(p_Delta)
	UIManager:OnUpdateInput(p_Delta)
end

---@param p_Delta number
---@param p_Pass UpdatePass
function MapEditorClient:OnUpdatePass(p_Delta, p_Pass)
	if p_Pass == UpdatePass.UpdatePass_PreSim then
		Editor:OnUpdatePassPreSim()
		TerrainBrush:OnUpdatePassPreSim(p_Delta)
	end

	ClientTransactionManager:OnUpdatePass(p_Delta, p_Pass)
end

function MapEditorClient:OnDrawHud()
	Editor:OnDrawHud()
	LevelView:OnDraw()
	-- DebugRenderer draws must be issued from UI:DrawHud (not Engine:Update).
	m_NativeViewport:OnDraw()

	if m_NativeViewport.m_Overlays.visible then
		OutlineEditor:OnDraw()
		TerrainBrush:OnDraw()
		PlacementTools:OnDraw()
	end
end

---@param p_Json string
function MapEditorClient:OnSetHighlight(p_Json)
	local s_Ok, s_Guid = pcall(function() return json.decode(p_Json) end)
	m_NativeViewport:SetHighlight(s_Ok and s_Guid or nil)
end

---@param p_Json string
--- Ask the viewport to publish what it can outline (window.__boxReport). Test/support hook.
function MapEditorClient:OnBoxReport()
	-- Carry the editor state too: "no box" and "the editor never entered" look identical from
	-- the WebUI otherwise, and the reason entry fails is logged client-side where nothing reads it.
	local s_Soldier = false
	local s_Player = false

	pcall(function()
		local s_LocalPlayer = PlayerManager:GetLocalPlayer()
		s_Player = s_LocalPlayer ~= nil
		s_Soldier = s_LocalPlayer ~= nil and s_LocalPlayer.soldier ~= nil
	end)

	m_NativeViewport:SelectionBoxReport({
		mode = tostring(UIManager.m_ActiveMode),
		hasPlayer = s_Player,
		hasSoldier = s_Soldier,
	})
end

function MapEditorClient:OnSetSelection(p_Json)
	local s_Ok, s_List = pcall(function() return json.decode(p_Json) end)
	m_NativeViewport:SetSelection((s_Ok and type(s_List) == 'table') and s_List or {})
end

---@param p_Json string
function MapEditorClient:OnSetSelectedParts(p_Json)
	SelectedParts:Set(json.decode(p_Json))
end

---@param p_Json string
function MapEditorClient:OnSetGizmoMode(p_Json)
	local s_Ok, s_Mode = pcall(function() return json.decode(p_Json) end)
	m_NativeViewport:SetGizmoMode((s_Ok and type(s_Mode) == 'string') and s_Mode or 'select')
end

---@param p_Json string
function MapEditorClient:OnSetWorldSpace(p_Json)
	local s_Ok, s_Space = pcall(function() return json.decode(p_Json) end)
	m_NativeViewport:SetWorldSpace((s_Ok and type(s_Space) == 'string') and s_Space or 'world')
end

---@param p_Json string
function MapEditorClient:OnSetGizmoCenter(p_Json)
	local s_Ok, s_List = pcall(function() return json.decode(p_Json) end)
	m_NativeViewport:SetGizmoCenter((s_Ok and type(s_List) == 'table') and s_List or nil)
end

---@param p_Json string
function MapEditorClient:OnSetGizmoBasis(p_Json)
	local s_Ok, s_List = pcall(function() return json.decode(p_Json) end)
	if s_Ok and type(s_List) == 'table' then
		m_NativeViewport:SetGizmoBasis(s_List)
	end
end

---Overlay/gizmo visibility toggles from the viewport header (GH #395).
---@param p_Json string
function MapEditorClient:OnSetOverlaySettings(p_Json)
	local s_Ok, s_Settings = pcall(function() return json.decode(p_Json) end)

	if s_Ok and type(s_Settings) == 'table' then
		m_NativeViewport:SetOverlaySettings(s_Settings)
	end
end

---The Level panel moved or changed its size.
---@param p_Json string
function MapEditorClient:OnSetLevelView(p_Json)
	LevelView:SetBounds(json.decode(p_Json))
	Editor:SetPendingRaycast(RaycastType.Camera)
end

---A menu or popup of the WebUI opened, moved or closed.
---@param p_Json string
function MapEditorClient:OnSetLevelCovers(p_Json)
	LevelView:SetCovers(json.decode(p_Json))
end

local function hitOwner(p_Entity)
	if not p_Entity then return nil end
	local s_Owner = GameObjectManager.m_EntityOwners[p_Entity.instanceId]
	if s_Owner and not s_Owner.isDeleted then
		return tostring(s_Owner.guid)
	end
end

function MapEditorClient:FindGuidAtPoint(p_Point, p_HitEntity)
	local s_Guid = hitOwner(p_HitEntity)
	if s_Guid then return s_Guid end

	local s_Best = ''
	local s_BestVol = 1e30
	-- Grouped level geometry can share one physics body. Resolve the individual object on click.
	local s_CullSq = 150.0 * 150.0
	for l_GuidStr, l_GO in pairs(GameObjectManager.m_GameObjects) do
		local s_Near = true
		if l_GO ~= nil and l_GO.transform ~= nil and l_GO.transform.trans ~= nil then
			local o = l_GO.transform.trans
			local dx, dy, dz = p_Point.x - o.x, p_Point.y - o.y, p_Point.z - o.z
			s_Near = (dx * dx + dy * dy + dz * dz) <= s_CullSq
		end
		if l_GO ~= nil and l_GO.gameEntities ~= nil and s_Near then
			for _, l_GE in pairs(l_GO.gameEntities) do
				if l_GE.entity ~= nil and l_GE.isSpatial then
					pcall(function()
						local s_S = SpatialEntity(l_GE.entity)
						if s_S == nil or s_S.aabb == nil then return end
						local s_AABB = s_S.aabb
						local s_T = s_S.aabbTransform
						local s_Rel = p_Point - s_T.trans
						local lx = s_Rel:Dot(s_T.left)
						local ly = s_Rel:Dot(s_T.up)
						local lz = s_Rel:Dot(s_T.forward)
						-- small epsilon so a surface hit still counts as inside
						local e = 0.05
						if lx >= s_AABB.min.x - e and lx <= s_AABB.max.x + e and
							ly >= s_AABB.min.y - e and ly <= s_AABB.max.y + e and
							lz >= s_AABB.min.z - e and lz <= s_AABB.max.z + e then
							local vol = (s_AABB.max.x - s_AABB.min.x) *
								(s_AABB.max.y - s_AABB.min.y) *
								(s_AABB.max.z - s_AABB.min.z)
							if vol < s_BestVol then
								s_BestVol = vol
								s_Best = l_GuidStr
							end
						end
					end)
				end
			end
		end
	end
	return s_Best
end

---Calls p_Found with the guid of the object under the cursor, or nil. A symbol is in front of everything.
---@param p_Json string the ray
---@param p_FindOwner function gives the object of a hit of the engine's raycast
---@param p_Found function for a vehicle it can be called later
local function findUnderCursor(p_Json, p_FindOwner, p_Found)
	local s_Ok, s_Guid = pcall(function()
		local s_Ray = json.decode(p_Json)
		local s_From = Vec3(s_Ray.ox, s_Ray.oy, s_Ray.oz)
		local s_Direction = Vec3(s_Ray.dx, s_Ray.dy, s_Ray.dz)
		local s_Eye, s_X, s_Y = LevelView:FindCursor(s_From, s_Direction)

		if s_Eye == nil then
			return nil
		end

		local s_Symbol = m_NativeViewport:PickSymbol(s_Eye, s_X, s_Y)

		if s_Symbol then
			return s_Symbol
		end

		s_From, s_Direction = LevelView:GetRay(s_Eye, s_X, s_Y)
		local s_Flags = RayCastFlags.DontCheckWater

		if s_Ray.throughInvisible then
			-- The shape for bullets. An invisible wall only has the one for soldiers.
			s_Flags = s_Flags | RayCastFlags.CheckDetailMesh
		end

		local s_Hit = RaycastManager:Raycast(s_From, s_From + s_Direction * 2000.0, s_Flags)

		if s_Hit == nil then
			return nil
		end

		return not VehicleOwners:Find(s_Hit, p_Found) and p_FindOwner(s_Hit)
	end)

	if not s_Ok or s_Guid ~= false then
		p_Found(s_Ok and s_Guid or nil)
	end
end

---@param p_Json string
function MapEditorClient:OnNativePick(p_Json)
	local s_IsFixed = false

	findUnderCursor(p_Json, function(p_Hit)
		local s_Guid = self:FindGuidAtPoint(p_Hit.position, p_Hit.rigidBody)
		-- The game holds most models of a level in groups that are one body each.
		s_IsFixed = s_Guid == '' and p_Hit.rigidBody ~= nil and p_Hit.rigidBody.typeInfo.name == 'GroupPhysicsEntity'

		return s_Guid
	end, function(p_Guid)
		local s_Safe = (p_Guid or ''):gsub("[^%x%-]", "")
		WebUI:ExecuteJS(string.format("if(window.__onNativePick){window.__onNativePick('%s', %s);}", s_Safe, s_IsFixed))
	end)
end

---@param p_Json string
function MapEditorClient:OnNativeHighlight(p_Json)
	local s_Hover = {}
	self.m_Hover = s_Hover

	findUnderCursor(p_Json, function(p_Hit)
		return hitOwner(p_Hit.rigidBody)
	end, function(p_Guid)
		if self.m_Hover == s_Hover then
			m_NativeViewport:SetHighlight(p_Guid)
		end
	end)
end

function MapEditorClient:OnLevelDestroy()
	GameObjectManager:OnLevelDestroy()
	FreeCam:OnLevelDestroy()
	ClientTransactionManager:OnLevelDestroy()
	ClientGameObjectManager:OnLevelDestroy()
	UIManager:OnLevelDestroy()
	TerrainBrush:OnLevelDestroy()
	SelectedParts:Set({})
	PlacementTools:OnLevelDestroy()
end

function MapEditorClient:OnLoadResources()
	ClientTransactionManager:OnLoadResources()
end

function MapEditorClient:OnLoadBundles(p_Hook, p_Bundles, p_Compartment)
	local s_LoadingInfo = ''

	for l_Index, l_Bundle in pairs(p_Bundles) do
		s_LoadingInfo = s_LoadingInfo .. l_Bundle

		if l_Index ~= #p_Bundles then
			s_LoadingInfo = s_LoadingInfo .. ", "
		end
	end

	UIManager:SetLoadingInfo('Mounting bundles: ' .. tostring(s_LoadingInfo))
	EditorCommon:OnLoadBundles(p_Hook, p_Bundles, p_Compartment)
end

function MapEditorClient:OnEntityCreate(p_Hook, p_EntityData, p_Transform )
	if m_DocumentPreview.creatingPreview then return end
	GameObjectManager:OnEntityCreate(p_Hook, p_EntityData, p_Transform )
end

function MapEditorClient:OnEntityCreateFromBlueprint(p_Hook, p_Blueprint, p_Transform, p_Variation, p_Parent )
	if m_DocumentPreview.creatingPreview then return end
	GameObjectManager:OnEntityCreateFromBlueprint(p_Hook, p_Blueprint, p_Transform, p_Variation, p_Parent )
end

function MapEditorClient:OnLoadingInfo(p_Info)
	UIManager:SetLoadingInfo(p_Info)
end

----------- Editor functions----------------

function MapEditorClient:OnSendCommandsToServer(p_CommandsJson)
	ClientTransactionManager:OnSendCommandsToServer(p_CommandsJson)
end

function MapEditorClient:OnReceiveMessages(p_Messages)
	ClientTransactionManager:OnReceiveMessages(p_Messages)
end

function MapEditorClient:OnReceiveProjectData(p_ProjectData)
	-- TODO: Handle properly in the project admin view
	WebUpdater:AddUpdate('SetProjectData', p_ProjectData)
end

function MapEditorClient:OnProjectImportFinished(p_Msg)
	WebUpdater:AddUpdate('ProjectImportFinished', p_Msg)
end

----------- WebUI functions----------------

function MapEditorClient:OnUIReloaded()
	WebUpdater:OnUIReloaded()
	Editor:InitializeUIData(ClientTransactionManager:GetExecutedCommandActions())
	UIManager:OnUIReloaded()
	ClientTransactionManager:ReportRefusedInLoad()
	ClientTransactionManager:ReportMissingVariations()
	TerrainBrush:OnUIReady()
end

function MapEditorClient:OnReceiveProjectHeaders(p_ProjectHeaders)
	for _, l_Header in ipairs(p_ProjectHeaders) do
		local s_Map = Maps[l_Header.mapName]
		local s_GameMode = GameModes[l_Header.gameModeName]

		l_Header.mapTitle = s_Map ~= nil and s_Map.DisplayName or l_Header.mapName
		l_Header.gameModeTitle = s_GameMode ~= nil and s_GameMode.DisplayName or l_Header.gameModeName
	end

	WebUpdater:AddUpdate('SetProjectHeaders', p_ProjectHeaders)
end

function MapEditorClient:OnReceiveCurrentProjectHeader(p_CurrentProjectHeader)
	WebUpdater:AddUpdate('SetCurrentProjectHeader', p_CurrentProjectHeader)
end

--- The server's verdict on an asset operation: { ok, result } (result is the error text on failure).
function MapEditorClient:OnAssetResult(p_Json)
	local s_Ok, s_Data = pcall(function() return json.decode(p_Json) end)

	if s_Ok and type(s_Data) == 'table' then
		WebUpdater:AddUpdate('AssetResult', s_Data)
	end
end

--- The versions of an asset that the library keeps: { name, versions }.
function MapEditorClient:OnAssetVersions(p_Json)
	WebUpdater:AddUpdate('SetAssetVersions', json.decode(p_Json))
end

function MapEditorClient:OnEnableFreeCamMovement()
	UIManager:OnEnableFreeCamMovement()
	FreeCam:OnEnableFreeCamMovement()
end

function MapEditorClient:OnDisableEditorMode()
	UIManager:OnDisableEditorMode()
end

function MapEditorClient:OnCameraControlStart()
	FreeCam:OnControlStart()
end

function MapEditorClient:OnCameraControlEnd()
	FreeCam:OnControlEnd()
end

function MapEditorClient:OnCameraControlUpdate(p_TransformJson)
	local s_Transform = DecodeParams(json.decode(p_TransformJson))

	if s_Transform then
		FreeCam:OnControlUpdate(s_Transform.transform)
	end
end

function MapEditorClient:OnFocusCamera(p_Json)
	local s_Params = DecodeParams(json.decode(p_Json))
	if s_Params and s_Params.transform then
		FreeCam:StartFocus(s_Params.transform, s_Params.duration or 0.26)
	end
end

return MapEditorClient()
