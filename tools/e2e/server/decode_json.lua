-- ---- minimal JSON decoder (objects, arrays, strings, numbers, true/false/null) ------------------
local function DecodeJson(p_Text)
	local s_Pos = 1
	local s_Value

	local function SkipWs()
		s_Pos = p_Text:find('[^ \t\r\n]', s_Pos) or #p_Text + 1
	end

	local s_Escapes = { b = '\b', f = '\f', n = '\n', r = '\r', t = '\t', ['"'] = '"', ['\\'] = '\\', ['/'] = '/' }

	local function String()
		local s_Out = {}
		s_Pos = s_Pos + 1
		while true do
			local s_Start, s_End = p_Text:find('["\\]', s_Pos)
			table.insert(s_Out, p_Text:sub(s_Pos, s_Start - 1))
			if p_Text:sub(s_Start, s_Start) == '"' then
				s_Pos = s_Start + 1
				return table.concat(s_Out)
			end
			local s_Esc = p_Text:sub(s_Start + 1, s_Start + 1)
			if s_Esc == 'u' then
				table.insert(s_Out, utf8.char(tonumber(p_Text:sub(s_Start + 2, s_Start + 5), 16)))
				s_Pos = s_Start + 6
			else
				table.insert(s_Out, s_Escapes[s_Esc])
				s_Pos = s_Start + 2
			end
		end
	end

	function s_Value()
		SkipWs()
		local s_Char = p_Text:sub(s_Pos, s_Pos)
		if s_Char == '{' then
			local s_Obj = {}
			s_Pos = s_Pos + 1
			SkipWs()
			if p_Text:sub(s_Pos, s_Pos) == '}' then s_Pos = s_Pos + 1 return s_Obj end
			while true do
				SkipWs()
				local s_Key = String()
				SkipWs()
				s_Pos = s_Pos + 1 -- ':'
				s_Obj[s_Key] = s_Value()
				SkipWs()
				local s_Sep = p_Text:sub(s_Pos, s_Pos)
				s_Pos = s_Pos + 1
				if s_Sep == '}' then return s_Obj end
			end
		elseif s_Char == '[' then
			local s_Arr = {}
			s_Pos = s_Pos + 1
			SkipWs()
			if p_Text:sub(s_Pos, s_Pos) == ']' then s_Pos = s_Pos + 1 return s_Arr end
			while true do
				table.insert(s_Arr, s_Value())
				SkipWs()
				local s_Sep = p_Text:sub(s_Pos, s_Pos)
				s_Pos = s_Pos + 1
				if s_Sep == ']' then return s_Arr end
			end
		elseif s_Char == '"' then
			return String()
		elseif p_Text:sub(s_Pos, s_Pos + 3) == 'true' then
			s_Pos = s_Pos + 4 return true
		elseif p_Text:sub(s_Pos, s_Pos + 4) == 'false' then
			s_Pos = s_Pos + 5 return false
		elseif p_Text:sub(s_Pos, s_Pos + 3) == 'null' then
			s_Pos = s_Pos + 4 return nil
		else
			local s_Start, s_End = p_Text:find('^-?[%d.eE+-]+', s_Pos)
			s_Pos = s_End + 1
			return math.tointeger(tonumber(p_Text:sub(s_Start, s_End))) or tonumber(p_Text:sub(s_Start, s_End))
		end
	end

	return s_Value()
end

return DecodeJson
