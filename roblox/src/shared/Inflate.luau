--!strict
--!native
-- Undoes "raw deflate", the compression scripts/textures.py uses. You have to know how long the result is.
local LENGTHS = { 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 }
local LENGTH_BITS = { 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 }
local BACK = { 1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577 }
local BACK_BITS = { 0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 }
local ORDER = { 17, 18, 19, 1, 9, 8, 10, 7, 11, 6, 12, 5, 13, 4, 14, 3, 15, 2, 16 }

-- What the next bits mean, whatever comes after them: symbol * 16 + how many bits it takes
type Code = { bits: number, means: { number } }

local function code(lengths: { number }, from: number, to: number): Code
	local bits, count = 1, table.create(16, 0)
	for i = from, to do
		local l = lengths[i]
		if l > 0 then
			count[l] += 1
			bits = math.max(bits, l)
		end
	end
	local next, at = table.create(16, 0), 0
	for l = 1, bits do
		next[l] = at
		at = (at + count[l]) * 2
	end
	local size = bit32.lshift(1, bits)
	local means = table.create(size, 0)
	for i = from, to do
		local l = lengths[i]
		if l == 0 then continue end
		local n, turned = next[l], 0 -- the bits come in the other way round
		next[l] += 1
		for _ = 1, l do
			turned = turned * 2 + n % 2
			n //= 2
		end
		for j = turned + 1, size, bit32.lshift(1, l) do
			means[j] = (i - from) * 16 + l
		end
	end
	return { bits = bits, means = means }
end

local fixed: { Code }? = nil

local function Inflate(packed: buffer, size: number): buffer
	local length = buffer.len(packed)
	local data = buffer.create(length + 8) -- so that looking ahead never goes past the end
	buffer.copy(data, 0, packed)
	local out, to, at = buffer.create(size), 0, 0 -- `at` counts bits
	local last = false
	while not last do
		assert(at < length * 8, "it stops halfway")
		last = buffer.readbits(data, at, 1) == 1
		local kind = buffer.readbits(data, at + 1, 2)
		at += 3
		if kind == 0 then
			local from = (at + 7) // 8
			local count = buffer.readu16(data, from)
			buffer.copy(out, to, data, from + 4, count)
			to += count
			at = (from + 4 + count) * 8
			continue
		end
		assert(kind < 3, "not deflate")
		local words: Code, backs: Code
		if kind == 1 then
			if not fixed then
				local l = table.create(320, 5)
				for i = 1, 288 do l[i] = if i <= 144 then 8 elseif i <= 256 then 9 elseif i <= 280 then 7 else 8 end
				fixed = { code(l, 1, 288), code(l, 289, 320) }
			end
			local both = fixed :: any
			words, backs = both[1], both[2]
		else
			local a, b, c = buffer.readbits(data, at, 5) + 257, buffer.readbits(data, at + 5, 5) + 1, buffer.readbits(data, at + 10, 4) + 4
			at += 14
			local short = table.create(19, 0)
			for i = 1, c do
				short[ORDER[i]] = buffer.readbits(data, at, 3)
				at += 3
			end
			local first = code(short, 1, 19)
			local lengths, n = table.create(a + b, 0), 0
			while n < a + b do
				local m = first.means[buffer.readbits(data, at, first.bits) + 1]
				at += m % 16
				local s = m // 16
				if s < 16 then
					n += 1
					lengths[n] = s
				else
					local again, times = 0, 0
					if s == 16 then
						again, times = lengths[n], 3 + buffer.readbits(data, at, 2)
						at += 2
					elseif s == 17 then
						times = 3 + buffer.readbits(data, at, 3)
						at += 3
					else
						times = 11 + buffer.readbits(data, at, 7)
						at += 7
					end
					for _ = 1, times do
						n += 1
						lengths[n] = again
					end
				end
			end
			words, backs = code(lengths, 1, a), code(lengths, a + 1, a + b)
		end
		local wordMeans, wordBits, backMeans, backBits = words.means, words.bits, backs.means, backs.bits
		while true do
			local m = wordMeans[buffer.readbits(data, at, wordBits) + 1]
			at += m % 16
			local s = m // 16
			if s < 256 then
				assert(m > 0, "not deflate")
				buffer.writeu8(out, to, s)
				to += 1
			elseif s == 256 then
				break
			else
				local extra = LENGTH_BITS[s - 256]
				local count = LENGTHS[s - 256] + buffer.readbits(data, at, extra)
				at += extra
				m = backMeans[buffer.readbits(data, at, backBits) + 1]
				at += m % 16
				s = m // 16 + 1
				extra = BACK_BITS[s]
				local from = to - BACK[s] - buffer.readbits(data, at, extra)
				at += extra
				if from + count <= to then
					buffer.copy(out, to, out, from, count)
				else -- it repeats itself
					for i = 0, count - 1 do buffer.writeu8(out, to + i, buffer.readu8(out, from + i)) end
				end
				to += count
			end
		end
	end
	assert(to == size, "not as long as it should be")
	return out
end

return Inflate
