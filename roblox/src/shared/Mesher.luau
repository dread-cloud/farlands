--!strict
--!native
-- Turns a 16x16x16 section into what to draw, leaving out whatever is buried. Plain Luau, no Roblox calls.
-- `faces` is for textures: the faces that can be seen. `build` is for when there are none: as few plain
-- coloured boxes as it can, by joining neighbours that look the same.
local Models = require("./Models")
local World = require("./World")

-- x0, y0, z0, x1, y1, z1 in blocks inside the section, then the colour, then how see-through it is
export type Piece = { number }
local Mesher = {}

-- Whether a section is worth drawing for a player in section px, py, pz: the surface always is, caves
-- only when the player is down there with them. This halves the work, and phones need that.
function Mesher.wanted(world: World.World, cx: number, sy: number, cz: number, px: number, py: number, pz: number): boolean
	if sy >= world:floor(cx, cz) - 1 then return true end
	return py <= world:floor(px, pz) and math.abs(sy - py) <= 2 and math.abs(cx - px) <= 3 and math.abs(cz - pz) <= 3
end

export type Layer = { quads: { Models.Quad }, at: { number } } -- `at` is x + z * 16 + y * 256 for each quad

local UP, DEEP = 18 * 18, 18 -- how far apart neighbours are in a section with a border of one block
local NEXT = { -UP, UP, -DEEP, DEEP, -1, 1 } -- the neighbour in each of Models' directions
local UNKNOWN = 65535 -- in a chunk that hasn't arrived

-- `breathe` is called now and then and may wait: a busy section takes a phone longer than one frame.
function Mesher.faces(world: World.World, models: Models.Models, cx: number, sy: number, cz: number, breathe: (() -> ())?): { Layer }
	local layers: { Layer } = {}
	for i = 1, 4 do
		layers[i] = { quads = {}, at = {} }
	end
	local chunk = world.chunks[cx .. "," .. cz]
	local section = chunk and chunk.sections[sy]
	if not section then return layers end
	local ox, oy, oz = cx * 16, sy * 16, cz * 16

	local near = buffer.create(18 * 18 * 18 * 2)
	for y = 0, 15 do
		for z = 0, 15 do
			buffer.copy(near, ((y + 1) * UP + (z + 1) * DEEP + 1) * 2, section, (y * 256 + z * 16) * 2, 32)
		end
	end
	local function border(x: number, y: number, z: number)
		buffer.writeu16(near, ((y + 1) * UP + (z + 1) * DEEP + x + 1) * 2, world:get(ox + x, oy + y, oz + z) or UNKNOWN)
	end
	for a = 0, 15 do
		for b = 0, 15 do
			border(-1, a, b)
			border(16, a, b)
			border(a, -1, b)
			border(a, 16, b)
			border(a, b, -1)
			border(a, b, 16)
		end
	end

	for _, h in world.hidden do
		local x, y, z = h[1] - ox, h[2] - oy, h[3] - oz
		if x >= -1 and x <= 16 and y >= -1 and y <= 16 and z >= -1 and z <= 16 then buffer.writeu16(near, ((y + 1) * UP + (z + 1) * DEEP + x + 1) * 2, 0) end
	end

	-- Which of those hide what's behind them
	local solid = buffer.create(18 * 18 * 18)
	local looks: { [number]: World.Look } = {}
	local last, hides = 0, false
	for i = 0, 18 * 18 * 18 - 1 do
		local state = buffer.readu16(near, i * 2)
		if state ~= last then
			last = state
			local look = looks[state]
			if not look then
				look = world:look(state)
				looks[state] = look
			end
			hides = look.opaque or state == UNKNOWN
		end
		if hides then buffer.writeu8(solid, i, 1) end
	end
	local function put(q: Models.Quad, index: number)
		local layer = layers[q.layer]
		table.insert(layer.quads, q)
		table.insert(layer.at, index)
	end

	for index = 0, 4095 do
		if breathe and index % 128 == 0 then breathe() end
		local x, z, y = index % 16, index // 16 % 16, index // 256
		local here = (y + 1) * UP + (z + 1) * DEEP + x + 1
		local state = buffer.readu16(near, here * 2)
		if state == 0 then continue end
		if buffer.readu8(solid, here + UP) == 1 and buffer.readu8(solid, here - UP) == 1 and buffer.readu8(solid, here + 1) == 1
			and buffer.readu8(solid, here - 1) == 1 and buffer.readu8(solid, here + DEEP) == 1 and buffer.readu8(solid, here - DEEP) == 1 then continue end
		local look = looks[state]
		if look.air or look.unseen then continue end
		local fluid = look.fluid
		if fluid and #look.solid == 0 and buffer.readu16(near, (here + UP) * 2) == state and buffer.readu16(near, (here - UP) * 2) == state
			and buffer.readu16(near, (here + 1) * 2) == state and buffer.readu16(near, (here - 1) * 2) == state
			and buffer.readu16(near, (here + DEEP) * 2) == state and buffer.readu16(near, (here - DEEP) * 2) == state then continue end -- deep water

		for _, q in Models.pick(models:shape(look), ox + x, oy + y, oz + z) do
			if q.hidden > 0 then
				local there = here + NEXT[q.hidden]
				if buffer.readu8(solid, there) == 1 then continue end
				-- Glass next to the same glass has no pane in between
				local other = looks[buffer.readu16(near, there * 2)]
				if q.layer ~= 1 and other and other.name == look.name and #look.seen == 1 then continue end
			end
			put(q, index)
		end

		if fluid then
			local function same(d: number): boolean
				local other = looks[buffer.readu16(near, (here + NEXT[d]) * 2)]
				return other ~= nil and other.fluid == fluid
			end
			local height = 1
			if not same(2) then
				local level = if look.name == fluid then tonumber(string.match(look.properties or "", "level=(%d+)")) or 0 else 0
				height = (if level < 8 then 8 - level else 8) / 9
			end
			for d, q in models:fluid(fluid, height) do
				if not same(d) and ((d == 2 and height < 1) or buffer.readu8(solid, here + NEXT[d]) == 0) then put(q, index) end
			end
		end
	end
	return layers
end

local WATER = 0x3F6FDC -- the map colour Minecraft gives water is harsher than it looks in game
local FLUID = 2 ^ 25 -- added to a cell's number when it's the surface of water or lava

function Mesher.build(world: World.World, cx: number, sy: number, cz: number): { Piece }
	local chunk = world.chunks[cx .. "," .. cz]
	local section = chunk and chunk.sections[sy]
	if not section then return {} end
	local pieces: { Piece } = {}
	local ox, oy, oz = cx * 16, sy * 16, cz * 16
	for _, h in world.hidden do
		local x, y, z = h[1] - ox, h[2] - oy, h[3] - oz
		if x >= 0 and x < 16 and y >= 0 and y < 16 and z >= 0 and z < 16 then
			if section == chunk.sections[sy] then
				section = buffer.create(4096 * 2)
				buffer.copy(section, 0, chunk.sections[sy])
			end
			buffer.writeu16(section, (y * 256 + z * 16 + x) * 2, 0)
		end
	end

	local opaqueCache: { [number]: boolean } = {}
	local function isOpaque(state: number): boolean
		local o = opaqueCache[state]
		if o == nil then
			o = world:look(state).opaque
			opaqueCache[state] = o
		end
		return o
	end
	local function opaqueAt(x: number, y: number, z: number): boolean
		if x >= 0 and x < 16 and y >= 0 and y < 16 and z >= 0 and z < 16 then
			return isOpaque(buffer.readu16(section, (y * 256 + z * 16 + x) * 2))
		end
		local state = world:get(ox + x, oy + y, oz + z)
		return state == nil or isOpaque(state)
	end

	-- 0: nothing to draw, -1: buried (may be swallowed by a box around it), else colour + 1
	local cells = table.create(4096, 0)
	local index = 0
	for y = 0, 15 do
		for z = 0, 15 do
			for x = 0, 15 do
				index += 1
				local state = buffer.readu16(section, (index - 1) * 2)
				if state ~= 0 then
					if isOpaque(state) then
						local buried = opaqueAt(x, y + 1, z) and opaqueAt(x + 1, y, z) and opaqueAt(x - 1, y, z)
							and opaqueAt(x, y, z + 1) and opaqueAt(x, y, z - 1) and opaqueAt(x, y - 1, z)
						cells[index] = if buried then -1 else world:look(state).color + 1
					else
						local look = world:look(state)
						if look.unseen then
							continue
						elseif look.fluid and #look.solid == 0 then
							local above = world:get(ox + x, oy + y + 1, oz + z)
							local open = above ~= nil and world:look(above).fluid ~= look.fluid
							if open then cells[index] = (if look.fluid == "water" then WATER else look.color) + 1 + FLUID end
						else
							for _, b in look.seen do
								local clear = if string.find(look.name, "glass", 1, true) then 0.6 else 0
								local x0, z0, x1, z1 = b[1], b[3], b[4], b[6]
								if #look.solid == 0 and b[5] > 0.5 and x1 - x0 > 0.5 and z1 - z0 > 0.5 then
									x0, z0, x1, z1 = 0.35, 0.35, 0.65, 0.65 -- grass and flowers: a tuft, not a bush
								end
								table.insert(pieces, { x + x0, y + b[2], z + z0, x + x1, y + b[5], z + z1, look.color, clear })
							end
						end
					end
				end
			end
		end
	end

	local function fits(x0: number, x1: number, y0: number, y1: number, z0: number, z1: number, want: number): boolean
		for y = y0, y1 do
			for z = z0, z1 do
				local row = y * 256 + z * 16 + 1
				for x = x0, x1 do
					local c = cells[row + x]
					if c ~= want and (c ~= -1 or want > FLUID) then return false end
				end
			end
		end
		return true
	end
	for y = 0, 15 do
		for z = 0, 15 do
			for x = 0, 15 do
				local want = cells[y * 256 + z * 16 + x + 1]
				if want > 0 then
					local fluid = want > FLUID
					local x1, z1, y1 = x, z, y
					while x1 < 15 and fits(x1 + 1, x1 + 1, y, y, z, z, want) do x1 += 1 end
					while z1 < 15 and fits(x, x1, y, y, z1 + 1, z1 + 1, want) do z1 += 1 end
					while not fluid and y1 < 15 and fits(x, x1, y1 + 1, y1 + 1, z, z1, want) do y1 += 1 end
					for yy = y, y1 do
						for zz = z, z1 do
							for xx = x, x1 do
								local i = yy * 256 + zz * 16 + xx + 1
								if cells[i] ~= -1 then cells[i] = 0 end
							end
						end
					end
					if fluid then
						table.insert(pieces, { x, y + 0.8, z, x1 + 1, y + 0.875, z1 + 1, want - 1 - FLUID, 0.35 }) -- thin, or the sides show
					else
						table.insert(pieces, { x, y, z, x1 + 1, y1 + 1, z1 + 1, want - 1, 0 })
					end
				end
			end
		end
	end
	return pieces
end

return Mesher
