---@class MapEditorServer
MapEditorServer = class 'MapEditorServer'

---@type Logger
local m_Logger = Logger("MapEditorServer", false)

require "ServerTransactionManager"
require "ProjectManager"
require "LeftOutObjects"
require "MissingVariations"
require "DataBaseManager"
require "ServerGameObjectManager"
require "PartitionSerializer"
require "AssetManager"
require "TerrainEditManager"
require "BuildTest"
require "LevelLight"
require "AssetServer"
require "GraphObjects"
require "GameplayCatalog"
require "GameplayRecords"
require "GameplayOp"
require "GameplayEdits"
require "VehicleReturn"
require "VehicleRecords"
require "VehicleNeeds"
require "WeaponPlay"
require "VehicleHandling"
require "VehiclePlay"
require "VehicleBoost"
require "VehicleDrive"
require "WeaponLoadouts"
require "WeaponAttachments"
require "ScopeLens"
require "WeaponAmmunition"
require "VehicleDamage"
require "WeaponEffects"
require "EffectEdits"
require "WeaponModels"
require "AuthorFiles"
require "CompilerJobs"
require "MapProject"
require "OpenCommand"
require "ProjectObjects"
require "ObjectBundles"
require "Minimaps"
require "LevelWater"
require "ReadyObjects"
require "WeaponSounds"
require "WeaponMotions"
require "WeaponReceive"
require "WeaponMaterials"
require "VehicleReceive"
require "SeatPoses"
require "VehicleSeats"
require "VehicleUpgrades"
require "VehicleParts"
require "GraphEdits"
require "VehicleMotions"
require "VehicleKick"
require "VehicleEffects"
require "VehicleWrecks"
require "VehicleSwim"
require "VehicleWheels"
require "LevelConnections"
require "BlueprintLayouts"
require "LevelLinks"
require "MapBorder"
require "TerrainServer"
require "OtherAuthors"
require "DevVehicleDrives"
require "DevHarness"

function MapEditorServer:__init()
	m_Logger:Write("Initializing MapEditorServer")
	-- Ids of the players whose editor turned off their game input.
	self.m_InputRestricted = {}
	-- Player name -> what the scripts of that client knew of the level before they were reloaded.
	self.m_KeptOfClients = {}
	self:RegisterEvents()
end

function MapEditorServer:RegisterEvents()
	NetEvents:Subscribe('EnableInputRestriction', self, self.OnEnableInputRestriction)
	NetEvents:Subscribe('DisableInputRestriction', self, self.OnDisableInputRestriction)
	NetEvents:Subscribe('TeleportSoldierToPosition', self, self.OnTeleportSoldierToPosition)
	NetEvents:Subscribe('MapEditor:Keep', self, self.OnKeep)
	NetEvents:Subscribe('MapEditor:RequestPartitions', self, self.OnRequestPartitions)

	Events:Subscribe('Extension:Loaded', self, self.OnExtensionLoaded)
	Events:Subscribe('Extension:Unloading', self, self.OnExtensionUnloading)
	Events:Subscribe('UpdateManager:Update', self, self.OnUpdatePass)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
	Events:Subscribe('Level:Loaded', self, self.OnLevelLoaded)
	Events:Subscribe('Level:LoadResources', self, self.OnLoadResources)

	Events:Subscribe('Partition:Loaded', self, self.OnPartitionLoaded)
	Events:Subscribe('Player:Chat', self, self.OnChat)
	Events:Subscribe('Player:Left', self, self.OnPlayerLeft)

	Hooks:Install('ResourceManager:LoadBundles', 900, self, self.OnLoadBundles)
    Hooks:Install('EntityFactory:CreateFromBlueprint', 900, self, self.OnEntityCreateFromBlueprint)
	Hooks:Install('EntityFactory:Create', 999, self, self.OnEntityCreate)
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
function MapEditorServer:OnExtensionUnloading()
	if self.m_WasDesertingAllowed ~= nil then
		ServerSettings(ResourceManager:GetSettings('ServerSettings')).isDesertingAllowed = self.m_WasDesertingAllowed
	end

	ProjectManager:Keep(self.m_KeptOfClients)
	GameObjectManager:DeleteCustomObjects()
end

function MapEditorServer:OnExtensionLoaded()
	local s_Kept = ProjectManager:TakeKept()

	if s_Kept == nil then
		return
	end

	-- The scripts were reloaded in a running level, so the events of its load do not come.
	InstanceParser:ReadPartitions(s_Kept.partitions)
	RegisteredCopies:RestoreKept(s_Kept.copies)
	StagedBundles:RestoreKept(s_Kept.staged)
	self.m_KeptOfClients = s_Kept.clients
	Events:DispatchLocal('Level:Loaded', SharedUtils:GetLevelName(), SharedUtils:GetCurrentGameMode())
	ProjectManager:RestoreKept(s_Kept)
end

---The scripts of a client are reloaded after those of the server, so this comes from the old ones.
function MapEditorServer:OnKeep(p_Player, p_Kept)
	self.m_KeptOfClients[p_Player.name] = p_Kept
end

function MapEditorServer:OnRequestPartitions(p_Player)
	NetEvents:SendToLocal('MapEditorClient:ReceivePartitions', p_Player, InstanceParser:GetPartitions(),
		self.m_KeptOfClients[p_Player.name])
end

function MapEditorServer:OnUpdatePass(p_DeltaTime, p_UpdatePass)
	ServerTransactionManager:OnUpdatePass(p_DeltaTime, p_UpdatePass)
	ProjectManager:OnUpdatePass(p_DeltaTime, p_UpdatePass)
end

function MapEditorServer:OnLevelLoaded(p_Map, p_GameMode, p_Round)
	--ServerTransactionManager:OnLevelLoaded(p_Map, p_GameMode, p_Round)
	ProjectManager:OnLevelLoaded(p_Map, p_GameMode, p_Round)

	-- Play and Test Build can start outside the combat area that the author is editing.
	local s_Settings = ServerSettings(ResourceManager:GetSettings('ServerSettings'))

	if self.m_WasDesertingAllowed == nil then
		self.m_WasDesertingAllowed = s_Settings.isDesertingAllowed
	end

	s_Settings.isDesertingAllowed = true

	-- Clicks and keys in the editor are no input for the game, so it would kick an author as idle.
	RCON:SendCommand('vars.idleTimeout', { '0' })
end

function MapEditorServer:OnLevelDestroy()
	m_Logger:Write("Destroy!")
	self.m_KeptOfClients = {}
	ProjectManager:OnLevelDestroy()
	GameObjectManager:OnLevelDestroy()
	ServerTransactionManager:OnLevelDestroy()
	ServerGameObjectManager:OnLevelDestroy()

	-- Every editor closes with the level, but the restriction belongs to the player and would stay.
	for l_PlayerId, _ in pairs(self.m_InputRestricted) do
		local s_Player = PlayerManager:GetPlayerById(l_PlayerId)

		-- When a hosted game ends, its players are gone before the level.
		if s_Player ~= nil then
			self:SetInputRestriction(s_Player, true)
		end
	end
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

function MapEditorServer:OnLoadBundles(p_Hook, p_Bundles, p_Compartment)
	EditorCommon:OnLoadBundles(p_Hook, p_Bundles, p_Compartment, ProjectManager.m_CurrentProjectHeader)
	ProjectManager:OnLoadBundles(p_Bundles, p_Compartment)
end

function MapEditorServer:OnPlayerLeft(p_Player)
	self.m_InputRestricted[p_Player.id] = nil
	self.m_KeptOfClients[p_Player.name] = nil
	ServerTransactionManager:OnPlayerLeft(p_Player)
end

function MapEditorServer:OnLoadResources()
	ServerTransactionManager:OnLoadResources()
end

function MapEditorServer:SetInputRestriction(p_Player, p_Enabled)
	self.m_InputRestricted[p_Player.id] = not p_Enabled or nil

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
