--!strict
--!native
local Base64 = {}

local values = table.create(256, 0)
do
	local letters = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	for i = 1, 64 do
		values[string.byte(letters, i) + 1] = i - 1
	end
end

function Base64.decode(text: string): (buffer, number)
	local length = #text
	local size = length // 4 * 3
	if string.sub(text, -2) == "==" then
		size -= 2
	elseif string.sub(text, -1) == "=" then
		size -= 1
	end
	local out = buffer.create(size)
	local at = 0
	for i = 1, length, 4 do
		local a, b, c, d = string.byte(text, i, i + 3)
		local n = values[a + 1] * 262144 + values[b + 1] * 4096 + values[c + 1] * 64 + values[d + 1]
		if at < size then buffer.writeu8(out, at, n // 65536) end
		if at + 1 < size then buffer.writeu8(out, at + 1, n // 256 % 256) end
		if at + 2 < size then buffer.writeu8(out, at + 2, n % 256) end
		at += 3
	end
	return out, size
end

return Base64
