local chunks = {}
local received = 0
local triangles = {}
local lines = {}
local orange = Vec4(1, 0.55, 0.1, 1)

local function reply(kind, text)
	WebUI:ExecuteJS('if(window.__assetEvent)window.__assetEvent(' .. json.encode(kind) .. ',' .. json.encode(text) .. ')')
end

local function clear()
	chunks = {}
	received = 0
	triangles = {}
	lines = {}
end

Events:Subscribe('Level:Destroy', clear)
Events:Subscribe('MapEditor:Asset', function(message)
	if message:sub(1,6) == 'close:' then clear() end
	NetEvents:SendLocal('MapEditor:AssetRequest', message)
end)

NetEvents:Subscribe('MapEditor:AssetReply', function(message)
	reply(message.kind, message.data)
end)

NetEvents:Subscribe('MapEditor:AssetChunk', function(chunk)
	if chunk.first == 1 then
		chunks = {}
		received = 0
	end
	if received + 1 ~= chunk.first then return end
	chunks[#chunks + 1] = chunk.data
	received = received + #chunk.data
	if received == chunk.total then
		reply('asset', table.concat(chunks))
		chunks = {}
		received = 0
	end
end)

Events:Subscribe('MapEditor:AssetGeometry', function(message)
	local geometry = json.decode(message)
	local numbers = geometry.vertices
	local function point(i)
		return Vec3(numbers[i], numbers[i+1], numbers[i+2])
	end
	local faces = {}
	local edges = {}
	local index = 1
	for i = 1, geometry.triangles do
		local color = Vec4(numbers[index], numbers[index+1], numbers[index+2], 1)
		faces[i] = {point(index+3), point(index+6), point(index+9), color}
		index = index + 12
	end
	while index <= #numbers do
		edges[#edges+1] = {point(index), point(index+3)}
		index = index + 6
	end
	triangles = faces
	lines = edges
end)

Events:Subscribe('UI:DrawHud', function()
	for _, face in ipairs(triangles) do
		DebugRenderer:DrawTriangle(face[1], face[2], face[3], face[4], face[4], face[4])
	end
	for _, edge in ipairs(lines) do
		DebugRenderer:DrawLine(edge[1], edge[2], orange, orange)
	end
end)
