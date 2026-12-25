--!strict
--!native
-- The blocks a player knows about. Plain Luau: no Roblox calls, so it can be tested outside Roblox.
-- Coordinates are Minecraft's: whole blocks, y up.
local Base64 = require("./Base64")

export type Box = { number } -- x0, y0, z0, x1, y1, z1, in blocks
export type Look = {
	name: string,
	properties: string?, -- "axis=y" and so on, for finding its shape
	color: number,
	air: boolean,
	opaque: boolean, -- fills its block and hides what's behind it
	replaceable: boolean, -- placing against it puts the new block in its place (grass, water)
	fluid: string?,
	solid: { Box }, -- what you bump into
	seen: { Box }, -- what you see and aim at
	unseen: boolean?, -- there, but never drawn
}
-- low: the lowest section we were sent. What's below that comes when the player goes there.
type Chunk = { x: number, z: number, sections: { [number]: buffer }, low: number, floor: number? }
type Guess = { truth: number, expires: number }

local World = {}
World.__index = World
export type World = typeof(setmetatable(
	{} :: { looks: { [number]: Look }, chunks: { [string]: Chunk }, guesses: { [string]: Guess }, bumps: { Box } },
	World
))

local FULL: { Box } = { { 0, 0, 0, 1, 1, 1 } }
local NONE: { Box } = {}
local AIR: Look = { name = "air", color = 0, air = true, opaque = false, replaceable = true, solid = NONE, seen = NONE }

local function boxes(raw: any): { Box }
	if raw == nil or raw == 0 then return NONE end
	if raw == 1 then return FULL end
	local list = {}
	for i = 1, #raw, 6 do
		table.insert(list, { raw[i] / 16, raw[i + 1] / 16, raw[i + 2] / 16, raw[i + 3] / 16, raw[i + 4] / 16, raw[i + 5] / 16 })
	end
	return list
end

local UNSEEN: { [string]: boolean } = { barrier = true, light = true, structure_void = true, moving_piston = true }

local function key(x: number, z: number): string
	return x .. "," .. z
end

function World.new(): World
	return setmetatable({ looks = {}, chunks = {}, guesses = {}, bumps = {} }, World)
end

-- The section wire format is in docs/protocol.md: a palette, then runs in y, z, x order.
function World.decodeSection(palette: { number }, data: string | buffer): buffer
	local raw: buffer = if type(data) == "string" then (Base64.decode(data)) else data
	local size = buffer.len(raw)
	local out = buffer.create(4096 * 2)
	local at, index = 0, 0
	local function varint(): number
		local value, scale = 0, 1
		while true do
			local b = buffer.readu8(raw, at)
			at += 1
			value += b % 128 * scale
			if b < 128 then return value end
			scale *= 128
		end
	end
	while at < size do
		local run, state = varint(), palette[varint() + 1]
		assert(index + run <= 4096, "Too many blocks in a section")
		for i = index, index + run - 1 do
			buffer.writeu16(out, i * 2, state)
		end
		index += run
	end
	assert(index == 4096, "Too few blocks in a section")
	return out
end

function World.addLooks(self: World, states: { [string]: any })
	for id, s: any in states do
		local solid = boxes(s.b)
		local seen = if s.s ~= nil then boxes(s.s) else solid
		-- We draw no holes in leaves, so they hide what's behind them like any full block.
		local hides = s.o == 1 or string.find(s.n, "leaves$") ~= nil
		self.looks[tonumber(id) :: number] = {
			name = s.n,
			properties = s.p,
			color = s.c or 0,
			air = s.air == 1,
			opaque = hides,
			replaceable = s.r == 1 or s.air == 1,
			fluid = s.f,
			solid = solid,
			seen = seen,
			unseen = UNSEEN[s.n],
		} :: Look
	end
end

function World.look(self: World, state: number): Look
	return self.looks[state] or AIR
end

-- Without `low` it's the whole chunk.
function World.addChunk(self: World, x: number, z: number, sections: { any }, low: number?, floor: number?)
	self.chunks[key(x, z)] = { x = x, z = z, sections = {}, low = low or -math.huge, floor = floor }
	self:addSections(x, z, sections, low)
end

-- The deeper part of a chunk we have, down to `low`.
function World.addSections(self: World, x: number, z: number, sections: { any }, low: number?)
	local chunk = self.chunks[key(x, z)]
	if not chunk then return end
	for _, s in sections do
		chunk.sections[s.y] = World.decodeSection(s.p, s.d)
	end
	chunk.low = low or chunk.low
end

function World.removeChunk(self: World, x: number, z: number)
	self.chunks[key(x, z)] = nil
end

function World.hasChunk(self: World, x: number, z: number): boolean
	return self.chunks[key(x, z)] ~= nil
end

-- The block state at a position, or nil if we haven't been sent it.
function World.get(self: World, x: number, y: number, z: number): number?
	local chunk = self.chunks[key(x // 16, z // 16)]
	if not chunk then return nil end
	local section = chunk.sections[y // 16]
	if not section then return if y // 16 < chunk.low then nil else 0 end
	return buffer.readu16(section, (y % 16 * 256 + z % 16 * 16 + x % 16) * 2)
end

local function write(self: World, x: number, y: number, z: number, state: number): boolean
	local chunk = self.chunks[key(x // 16, z // 16)]
	if not chunk or y // 16 < chunk.low then return false end
	local section = chunk.sections[y // 16]
	if not section then
		section = buffer.create(4096 * 2)
		chunk.sections[y // 16] = section
	end
	buffer.writeu16(section, (y % 16 * 256 + z % 16 * 16 + x % 16) * 2, state)
	if chunk.floor and y // 16 <= chunk.floor then chunk.floor = nil end
	return true
end

-- The section holding the lowest ground open to the sky in a chunk. Anything well below it is caves.
function World.floor(self: World, cx: number, cz: number): number
	local chunk = self.chunks[key(cx, cz)]
	if not chunk then return 0 end
	if chunk.floor then return chunk.floor end
	local heights: { number } = {}
	for sy in chunk.sections do
		table.insert(heights, sy)
	end
	table.sort(heights, function(a: number, b: number): boolean return a > b end)
	local open, left = table.create(256, true), 256
	local floor = heights[#heights] or 0
	for _, sy in heights do
		local section = chunk.sections[sy]
		for y = 15, 0, -1 do
			for c = 0, 255 do
				if open[c + 1] and self:look(buffer.readu16(section, (y * 256 + c) * 2)).opaque then
					open[c + 1] = false
					left -= 1
				end
			end
			if left == 0 then break end
		end
		if left == 0 then
			floor = sy
			break
		end
	end
	chunk.floor = floor
	return floor
end

-- What the server says is there. Always wins over a guess.
function World.set(self: World, x: number, y: number, z: number, state: number): boolean
	self.guesses[x .. "," .. y .. "," .. z] = nil
	return write(self, x, y, z, state)
end

-- Show a change before the server confirms it. If it never does, `expire` puts the old block back.
function World.guess(self: World, x: number, y: number, z: number, state: number, expires: number)
	local at = x .. "," .. y .. "," .. z
	local before = self.guesses[at]
	local truth = if before then before.truth else self:get(x, y, z)
	if truth == nil then return end
	self.guesses[at] = { truth = truth, expires = expires }
	write(self, x, y, z, state)
end

function World.expire(self: World, now: number): { { number } }
	local undone = {}
	for at, g in self.guesses do
		if now >= g.expires then
			local p = string.split(at, ",")
			local x, y, z = tonumber(p[1]) :: number, tonumber(p[2]) :: number, tonumber(p[3]) :: number
			self.guesses[at] = nil
			write(self, x, y, z, g.truth)
			table.insert(undone, { x, y, z })
		end
	end
	return undone
end

-- What fluid is in a block, how high it stands there, and whether it's still
function World.fluid(self: World, x: number, y: number, z: number): (string?, number, boolean)
	local state = self:get(x, y, z)
	local look = self:look(state or 0)
	if not look.fluid then return nil, 0, false end
	local level = if look.name == look.fluid then tonumber(string.match(look.properties or "", "level=(%d+)")) or 0 else 0
	if self:look(self:get(x, y + 1, z) or 0).fluid == look.fluid then return look.fluid, 1, level == 0 end
	return look.fluid, (if level == 0 or level >= 8 then 8 else 8 - level) / 9, level == 0
end

-- Every box you could bump into inside the given space.
function World.solids(self: World, x0: number, y0: number, z0: number, x1: number, y1: number, z1: number): { Box }
	local list = {}
	-- One block lower than asked: fences and walls are taller than their block.
	for y = math.floor(y0) - 1, math.floor(y1) do
		for z = math.floor(z0), math.floor(z1) do
			for x = math.floor(x0), math.floor(x1) do
				local state = self:get(x, y, z)
				if state and state ~= 0 then
					for _, b in self:look(state).solid do
						table.insert(list, { x + b[1], y + b[2], z + b[3], x + b[4], y + b[5], z + b[6] })
					end
				end
			end
		end
	end
	for _, b in self.bumps do -- boats and such
		if b[1] < x1 and b[4] > x0 and b[2] < y1 and b[5] > y0 and b[3] < z1 and b[6] > z0 then table.insert(list, b) end
	end
	return list
end

-- What someone at `feet` bumps into, if it's this kind of thing
function World.bump(kind: string, at: { number }, wide: number, tall: number, feet: number): Box?
	if not (string.find(kind, "_boat$") or string.find(kind, "_raft$") or kind == "shulker" or kind == "happy_ghast") then return nil end
	if kind == "happy_ghast" and feet < at[2] + tall - 1e-3 then return nil end -- only its back holds
	-- We know its place to a thousandth, and Minecraft forgives nothing on the wrong side of that
	local half, top = wide / 2 + 0.002, at[2] + tall + 0.002
	if feet < top and feet > top - 0.01 then top = feet end
	return { at[1] - half, at[2], at[3] - half, at[1] + half, top, at[3] + half }
end

return World
