---@class MapEditorServer
MapEditorServer = class 'MapEditorServer'

---@type Logger
local m_Logger = Logger("MapEditorServer", false)

require "ServerTransactionManager"
require "ProjectManager"
require "MeshBudget"
require "BundleSync"
require "DataBaseManager"
require "ServerGameObjectManager"
require "FBSettingsManager"
require "PartitionSerializer"
require "PrefabManager"
require "AssetManager"
require "VehiclePartManager"
require "TerrainEditManager"
require "RealityModLevels"
require "DevVehicleHarness"
require "DevHarness"

function MapEditorServer:__init()
	m_Logger:Write("Initializing MapEditorServer")
	self:RegisterEvents()
	-- a project armed for this start loads with the first level (before its bundles are requested)
	ProjectManager:TakeBootProject()
end

function MapEditorServer:RegisterEvents()
	NetEvents:Subscribe('EnableInputRestriction', self, self.OnEnableInputRestriction)
	NetEvents:Subscribe('DisableInputRestriction', self, self.OnDisableInputRestriction)
	NetEvents:Subscribe('TeleportSoldierToPosition', self, self.OnTeleportSoldierToPosition)

	Events:Subscribe('UpdateManager:Update', self, self.OnUpdatePass)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:LoadResources', self, self.OnLoadResources)

	Events:Subscribe('Partition:Loaded', self, self.OnPartitionLoaded)
	Events:Subscribe('Player:Chat', self, self.OnChat)
	Events:Subscribe('Player:Left', self, self.OnPlayerLeft)

	-- Record the engine's list before gameplay mods contribute their own bundles.
	Hooks:Install('ResourceManager:LoadBundles', 65534, self, self.OnEngineBundles)
	Hooks:Install('ResourceManager:LoadBundles', 900, self, self.OnLoadBundles)
    Hooks:Install('EntityFactory:CreateFromBlueprint', 900, self, self.OnEntityCreateFromBlueprint)
	-- Low priority: the handler creates every entity itself with Call(), and no mod with a lower priority hears about
	-- that entity any more. The other mods on the server come first. BlueprintManager uses 1.
	Hooks:Install('EntityFactory:Create', 2, self, self.OnEntityCreate)
end

----------- Debug ----------------
function MapEditorServer:OnChat(p_Player, p_RecipientMask, p_Message)
	if p_Message == '' then
		return
	end

	if p_Player == nil then
		return
	end

	m_Logger:Write('Chat: ' .. p_Message)

	p_Message = p_Message:lower()

	local s_Parts = p_Message:split(' ')
	local s_FirstPart = s_Parts[1]

	if s_FirstPart == 'save' then
		ProjectManager:OnRequestProjectSave(p_Player, {
			projectName = "DebugProject",
			mapName = "XP2_Skybar",
			gameModeName = "TeamDeathMatchC0",
			requiredBundles = { "levels/XP2_Skybar/XP2_Skybar", "levels/XP2_Skybar/XP2_Skybar" }
		})
	end
end

----------- Game functions----------------
function MapEditorServer:OnUpdatePass(p_DeltaTime, p_UpdatePass)
	ServerTransactionManager:OnUpdatePass(p_DeltaTime, p_UpdatePass)
	ProjectManager:OnUpdatePass(p_DeltaTime, p_UpdatePass)
end

function MapEditorServer:OnLevelLoaded(p_Map, p_GameMode, p_Round)
	--ServerTransactionManager:OnLevelLoaded(p_Map, p_GameMode, p_Round)
	ProjectManager:OnLevelLoaded(p_Map, p_GameMode, p_Round)
end

function MapEditorServer:OnLevelDestroy()
	m_Logger:Write("Destroy!")
	GameObjectManager:OnLevelDestroy()
	ServerTransactionManager:OnLevelDestroy()
	ServerGameObjectManager:OnLevelDestroy()
	ProjectManager:OnLevelDestroy()
end

function MapEditorServer:OnPartitionLoaded(p_Partition)
	InstanceParser:OnPartitionLoaded(p_Partition)
end

function MapEditorServer:OnEntityCreateFromBlueprint(p_Hook, p_Blueprint, p_Transform, p_Variation, p_Parent )
	GameObjectManager:OnEntityCreateFromBlueprint(p_Hook, p_Blueprint, p_Transform, p_Variation, p_Parent )
end

function MapEditorServer:OnEntityCreate(p_Hook, p_EntityData, p_Transform)
	GameObjectManager:OnEntityCreate(p_Hook, p_EntityData, p_Transform )
end

function MapEditorServer:OnEngineBundles(p_Hook, p_Bundles, p_Compartment)
	self.m_EngineBundles = {}
	for _, l_Name in ipairs(p_Bundles) do
		self.m_EngineBundles[l_Name:lower()] = true
	end
end

function MapEditorServer:OnLoadBundles(p_Hook, p_Bundles, p_Compartment)
	local s_Bundles = EditorCommon:OnLoadBundles(p_Hook, p_Bundles, p_Compartment, ProjectManager.m_CurrentProjectHeader)
	ProjectManager:OnLoadBundles(s_Bundles, self.m_EngineBundles, p_Bundles)
end

function MapEditorServer:OnPlayerLeft(p_Player)
	ServerTransactionManager:OnPlayerLeft(p_Player)
end

function MapEditorServer:OnLoadResources()
	ServerTransactionManager:OnLoadResources()
	ProjectManager:OnLoadResources()
end

function MapEditorServer:SetInputRestriction(p_Player, p_Enabled)
	for i = 0, 125 do
		p_Player:EnableInput(i, p_Enabled)
	end
end
----------- Editor functions----------------

function MapEditorServer:OnEnableInputRestriction(p_Player)
	self:SetInputRestriction(p_Player, false)
end

function MapEditorServer:OnDisableInputRestriction(p_Player)
	self:SetInputRestriction(p_Player, true)
end

function MapEditorServer:OnTeleportSoldierToPosition(p_Player, p_NewTransform)
	if p_Player.soldier == nil then
		return
	end

	p_Player.soldier:SetTransform(p_NewTransform)
end

return MapEditorServer()
