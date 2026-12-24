-- What the panel Prefab asks about the placed objects.

-- { guid } of a placed prefab. The answer is AssetParts:StateOf.
Events:Subscribe('MapEditor:PrefabState', function(p_Json)
	local s_Request = json.decode(p_Json)
	local s_Use = GameObjectManager:GetGameObject(s_Request.guid)

	WebUpdater:Reply(s_Request.id, s_Use and AssetParts:StateOf(s_Use) or { error = 'The prefab is not in the level any more.' })
end)

-- { guids, use } The objects as members for the placed prefab use.
Events:Subscribe('MapEditor:PrefabMembers', function(p_Json)
	local s_Request = json.decode(p_Json)
	local s_Members, s_Error = AssetParts:MembersOf(s_Request.guids, GameObjectManager:GetGameObject(s_Request.use))

	WebUpdater:Reply(s_Request.id, { members = s_Members, error = s_Error })
end)
