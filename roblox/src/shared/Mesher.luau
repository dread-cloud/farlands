--!strict
--!native
-- Turns a 16x16x16 section into as few coloured boxes as it can: buried blocks are skipped and
-- neighbours that look the same are joined. Plain Luau, no Roblox calls.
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

local WATER = 0x3F6FDC -- the map colour Minecraft gives water is harsher than it looks in game
local FLUID = 2 ^ 25 -- added to a cell's number when it's the surface of water or lava

function Mesher.build(world: World.World, cx: number, sy: number, cz: number): { Piece }
	local chunk = world.chunks[cx .. "," .. cz]
	local section = chunk and chunk.sections[sy]
	if not section then return {} end
	local pieces: { Piece } = {}
	local ox, oy, oz = cx * 16, sy * 16, cz * 16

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
						if look.fluid and #look.solid == 0 then
							local above = world:get(ox + x, oy + y + 1, oz + z)
							local open = above ~= nil and world:look(above).fluid ~= look.fluid
							if open then cells[index] = (if look.fluid == "water" then WATER else look.color) + 1 + FLUID end
						else
							for _, b in look.seen do
								local full = b[1] == 0 and b[2] == 0 and b[3] == 0 and b[4] == 1 and b[5] == 1 and b[6] == 1
								local clear = if full and string.find(look.name, "glass", 1, true) then 0.6 else 0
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
