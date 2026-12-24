---@class ObjectBundles
---Objects that one player wants to see but the level does not have (ext/Client/ObjectBundle.lua). Rime makes a bundle for
---them, and only that player gets its files. The server does not keep or load them.
---
---Rime works on one request at a time, so a bundle waits until nothing else of the editor does.
ObjectBundles = class 'ObjectBundles'

function ObjectBundles:__init()
	self:OnLevelDestroy()

	NetEvents:Subscribe('ObjectBundles:Get', self, self.OnGet)
	NetEvents:Subscribe('ObjectBundles:Cancel', self, self.OnCancel)
	Events:Subscribe('Engine:Update', self, self.OnEngineUpdate)
	Events:Subscribe('Player:Left', self, self.OnPlayerLeft)
	Events:Subscribe('Level:Destroy', self, self.OnLevelDestroy)
end

function ObjectBundles:OnLevelDestroy()
	-- { player, id, items } in the order in which Rime gets them.
	self.m_Queue = {}
end

---@param p_Id integer the client's number for the bundle
---@param p_Items table[] catalog items
---@param p_Urgent boolean|nil before the others that wait
function ObjectBundles:OnGet(p_Player, p_Id, p_Items, p_Urgent)
	local s_Place = p_Urgent and 1 or #self.m_Queue + 1
	table.insert(self.m_Queue, s_Place, { player = p_Player.id, id = p_Id, items = p_Items })
end

---Drops the waiting requests of a player, or only the one with this id.
function ObjectBundles:Drop(p_PlayerId, p_Id)
	for i = #self.m_Queue, 1, -1 do
		local s_Request = self.m_Queue[i]

		if s_Request.player == p_PlayerId and (p_Id == nil or s_Request.id == p_Id) then
			table.remove(self.m_Queue, i)
		end
	end
end

function ObjectBundles:OnCancel(p_Player, p_Id)
	self:Drop(p_Player.id, p_Id)
end

function ObjectBundles:OnPlayerLeft(p_Player)
	self:Drop(p_Player.id)
end

function ObjectBundles:OnEngineUpdate()
	if #self.m_Queue == 0 or not CompilerJobs:IsIdle() then
		return
	end

	local s_Request = table.remove(self.m_Queue, 1)

	ProjectObjects:Build('object_' .. s_Request.id, s_Request.items, function(p_Error, p_Bundle)
		self:Send(s_Request, p_Error, p_Bundle)
	end)
end

function ObjectBundles:Send(p_Request, p_Error, p_Bundle)
	local s_Player = PlayerManager:GetPlayerById(p_Request.player)

	if p_Error ~= nil then
		if s_Player ~= nil then
			NetEvents:SendToLocal('ObjectBundles:Reply', s_Player, p_Request.id, p_Error)
		end

		return
	end

	if s_Player ~= nil then
		-- The collector does work for every new byte, which takes longer than to read the files.
		WithLuaCollectorPaused(function()
			NetEvents:SendToLocal('ObjectBundles:Reply', s_Player, p_Request.id, nil, p_Bundle.name,
				AssetCompiler:Read(p_Bundle.toc), AssetCompiler:Read(p_Bundle.sb))
		end)
	end

	AssetCompiler:Discard(p_Bundle.toc)
	AssetCompiler:Discard(p_Bundle.sb)
end

ObjectBundles = ObjectBundles()

return ObjectBundles
