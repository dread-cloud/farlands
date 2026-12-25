--!strict
--!native
-- Our own look for blocks: every pattern here is worked out by these rules, nothing is copied from Minecraft.
-- A texture is named after how to make it ("art:brick:a05040"), so names double as recipes and nothing is stored.
-- Plain Luau, no Roblox calls.
local World = require("./World")

local Art = {}
Art.SIZE = 32
local SIZE = Art.SIZE
export type Image = { width: number, height: number, data: buffer }
-- boxes: a texture for each direction (down up north south west east). cross: standing sheets. flat: lying on the ground.
export type Style = { kind: "boxes" | "cross" | "flat", face: { string }, layer: number, tall: number?, turn: number?, slope: number? }

---------------------------------------------------------------- colours

Art.WOOD = {
	dark_oak = 0x5B3F27, pale_oak = 0xE4DAD2, oak = 0xC79C63, spruce = 0x8A6440, birch = 0xE2CE98, jungle = 0xBB845E, acacia = 0xCB6C40,
	mangrove = 0x8E403E, cherry = 0xEBB9B6, bamboo = 0xD8BF5A, crimson = 0x8E3F61, warped = 0x33918B,
} :: { [string]: number }
Art.BARK = {
	dark_oak = 0x413020, pale_oak = 0x928B84, oak = 0x7D603E, spruce = 0x543B25, birch = 0xE9E7DE, jungle = 0x6F5E33, acacia = 0x80786D,
	mangrove = 0x624A3A, cherry = 0x51333E, bamboo = 0x8AA443, crimson = 0x74283D, warped = 0x286A70,
} :: { [string]: number }
Art.STUFF = { -- longest names first where one contains another (see `find`)
	netherite = 0x4E484D, diamond = 0x62DDE4, emerald = 0x38CE70, redstone = 0xD62E24, amethyst = 0x9D6FD8, prismarine = 0x66A79B,
	golden = 0xF5C84A, gold = 0xF5C84A, iron = 0xD8DCE0, lapis = 0x315BC6, coal = 0x30333A, quartz = 0xEFE8DF, copper = 0xD97B53,
	exposed_copper = 0xB28D74, weathered_copper = 0x71A281, oxidized_copper = 0x52B097, wooden = 0xA67C4C, stone = 0x8C9096, leather = 0x9A5B35,
	chainmail = 0x9BA1AA, turtle = 0x4FB05A, resin = 0xF07F2E,
} :: { [string]: number }
Art.DYE = {
	light_blue = 0x55B7E0, light_gray = 0xA6ABAF, white = 0xF1F3F2, orange = 0xF2852D, magenta = 0xC657BE, yellow = 0xF8CF45, lime = 0x86CC35,
	pink = 0xF29DBB, gray = 0x4B5259, cyan = 0x23989C, purple = 0x8640B6, blue = 0x3F49AE, brown = 0x7F5434, green = 0x5F8031, red = 0xB7352E, black = 0x24262C,
} :: { [string]: number }
local GRASS, DIRT, LEAF, STONE = 0x79BC5B, 0x9C7350, 0x5FA544, 0x8C9096
local LEAVES: { [string]: number } = {
	dark_oak = 0x4C8A38, pale_oak = 0x9DA79B, oak = LEAF, spruce = 0x47805A, birch = 0x8DB453, jungle = 0x4DAF36, acacia = 0x7FA83B, mangrove = 0x5F9C3A,
	cherry = 0xF3B5D2, flowering_azalea = 0x7E9F52, azalea = 0x6D9B40,
}

-- The entry whose name appears in `name`; the longest wins, so "dark_oak" beats "oak".
function Art.find(list: { [string]: number }, name: string): number?
	local best, long = nil, 0
	for k, v in list do
		if #k > long and string.find(name, k, 1, true) then best, long = v, #k end
	end
	return best
end

local function rgb(c: number): (number, number, number) return c // 65536, c // 256 % 256, c % 256 end
local function pack(r: number, g: number, b: number): number
	return math.clamp(r, 0, 255) // 1 * 65536 + math.clamp(g, 0, 255) // 1 * 256 + math.clamp(b, 0, 255) // 1
end
function Art.mix(a: number, b: number, t: number): number
	local r, g, l = rgb(a)
	local r2, g2, l2 = rgb(b)
	return pack(r + (r2 - r) * t, g + (g2 - g) * t, l + (l2 - l) * t)
end
local mix = Art.mix
-- Lighter above 1, darker below. Shadows lean blue and light leans warm: flat colours look dead without it.
function Art.tone(c: number, k: number): number
	if k >= 1 then return mix(c, 0xFFF6DC, math.min((k - 1) * 1.1, 1)) end
	return mix(c, 0x1B1C38, math.min((1 - k) * 1.05, 1))
end
local tone = Art.tone

---------------------------------------------------------------- patterns

local function hash(a: number, b: number, c: number): number
	local h = bit32.bxor((a * 374761393 + b * 668265263 + c * 1274126177) % 4294967296, 0x5BD1E995)
	h = bit32.bxor(h, h // 32768) % 65536 * 40503 % 4294967296
	return bit32.bxor(h, h // 4096) % 1024 / 1024
end
-- The square is cut into about n x n irregular pieces that join up at the edges. Gives a number for the piece, how far
-- the nearest crack is, and where in the piece this is.
local function pieces(u: number, v: number, n: number, seed: number): (number, number, number, number)
	local x, y = u * n, v * n
	local gx, gy = x // 1, y // 1
	local d1, d2, id, dx, dy = 9, 9, 0, 0, 0
	for i = -1, 1 do
		for j = -1, 1 do
			local cx, cy = (gx + i) % n, (gy + j) % n
			local px, py = gx + i + 0.15 + hash(cx, cy, seed) * 0.7, gy + j + 0.15 + hash(cx, cy, seed + 7) * 0.7
			local d = math.sqrt((x - px) ^ 2 + (y - py) ^ 2)
			if d < d1 then
				d1, d2, id, dx, dy = d, d1, hash(cx, cy, seed + 13), x - px, y - py
			elseif d < d2 then
				d2 = d
			end
		end
	end
	return id, d2 - d1, dx, dy
end
local function wave(u: number, times: number, shift: number): number return math.sin((u * times + shift) * 2 * math.pi) end
local function rim(u: number, v: number): number return math.min(u, v, 1 - u, 1 - v) end
local function bevel(u: number, v: number, wide: number): number -- lit from the top left
	if math.min(u, v) < wide and math.min(u, v) <= math.min(1 - u, 1 - v) then return 1.13 end
	if math.min(1 - u, 1 - v) < wide then return 0.84 end
	return 1
end

type Paint = (u: number, v: number, a: number, b: number) -> (number, number?) -- colour, and how solid (255)
local P = {} :: { [string]: any }

P.plain = function(u: number, v: number, a: number): ...any return tone(a, 1.03 - 0.05 * v) end
P.rock = function(u: number, v: number, a: number): ...any
	local id, _, dx, dy = pieces(u, v, 4, 1)
	return tone(a, 0.93 + id * 0.14 - (dx + dy) * 0.05)
end
P.cobble = function(u: number, v: number, a: number, b: number): ...any
	local id, gap, dx, dy = pieces(u, v, 4, 5)
	if gap < 0.12 then return tone(if b ~= 0 and id > 0.35 then b else a, 0.66) end
	return tone(if b ~= 0 and id > 0.72 then b else a, 0.92 + id * 0.16 - (dx + dy) * 0.12)
end
P.polished = function(u: number, v: number, a: number): ...any
	local id = pieces(u, v, 3, 9)
	return tone(a, bevel(u, v, 0.07) * (0.98 + id * 0.05))
end
P.brick = function(u: number, v: number, a: number, b: number): ...any
	local row = v * 4 // 1
	local x = (u * 2 + (row % 2) * 0.5) % 2
	local fx, fy = x % 1, v * 4 % 1
	if fx < 0.07 or fy < 0.13 then return if b ~= 0 then b else tone(a, 0.7) end
	return tone(a, 0.93 + hash(x // 1, row, 3) * 0.13 + (if fy < 0.28 then 0.07 elseif fy > 0.88 then -0.08 else 0))
end
P.tile = function(u: number, v: number, a: number): ...any
	local x, y = u * 2 % 1, v * 2 % 1
	if rim(x, y) < 0.05 then return tone(a, 0.68) end
	return tone(a, bevel(x, y, 0.13) * (0.95 + hash(u * 2 // 1, v * 2 // 1, 4) * 0.1))
end
P.chisel = function(u: number, v: number, a: number): ...any
	local d = math.max(math.abs(u - 0.5), math.abs(v - 0.5))
	if d > 0.43 then return tone(a, bevel(u, v, 0.07)) end
	local e = math.abs(u - 0.5) + math.abs(v - 0.5)
	return tone(a, if d > 0.38 then 0.78 elseif e < 0.17 then 1.12 elseif e < 0.24 then 0.76 elseif e < 0.36 then 0.96 else 1.03)
end
P.planks = function(u: number, v: number, a: number): ...any
	local row = v * 4 // 1
	local fy = v * 4 % 1
	local seam = hash(row, 1, 2)
	if fy > 0.88 then return tone(a, 0.74) end
	if math.abs((u - seam + 0.5) % 1 - 0.5) < 0.017 then return tone(a, 0.76) end
	return tone(a, 0.95 + hash(row, if u > seam then 1 else 0, 6) * 0.11 + (if fy < 0.14 then 0.06 else 0) - (if math.abs(fy - 0.5 - 0.12 * wave(u, 1, hash(row, 3, 3))) < 0.07 then 0.06 else 0))
end
P.bark = function(u: number, v: number, a: number): ...any
	local x = u * 6 + 0.35 * wave(v, 1, (u * 6 // 1) * 0.31)
	local f = x % 1
	return tone(a, if f < 0.2 then 0.76 else 0.94 + hash(x // 1 % 6, v * 4 // 1, 5) * 0.12 + (if f < 0.4 then 0.08 else 0))
end
P.pale = function(u: number, v: number, a: number): ...any -- birch
	local y = v * 8 // 1
	local from = hash(y, 1, 8)
	local dark = hash(y, 2, 8) > 0.35 and (u - from) % 1 < 0.12 + hash(y, 3, 8) * 0.3 and v * 8 % 1 < 0.45
	return if dark then 0x4A463F else tone(a, 0.98 + hash(u * 5 // 1, 1, 9) * 0.05)
end
P.rings = function(u: number, v: number, a: number, b: number): ...any
	if rim(u, v) < 0.09 then return tone(b, 0.92) end
	local x, y = u - 0.5, v - 0.5
	local d = (math.abs(x) ^ 3 + math.abs(y) ^ 3) ^ (1 / 3) * 9
	return tone(a, if d % 1 < 0.36 and d > 0.5 then 0.84 else 1.02)
end
P.leaves = function(u: number, v: number, a: number): ...any
	local id, gap, dx, dy = pieces(u, v, 6, 11)
	return tone(a, if gap < 0.07 then 0.66 else 0.82 + id * 0.3 - (dx + dy) * 0.16)
end
P.soil = function(u: number, v: number, a: number): ...any
	local id, gap = pieces(u, v, 6, 3)
	return tone(a, if id > 0.88 and gap > 0.2 then 1.14 elseif id < 0.16 then 0.86 else 0.96 + id * 0.07)
end
P.turf = function(u: number, v: number, a: number): ...any
	local id, gap, dx, dy = pieces(u, v, 5, 21)
	return tone(a, 0.95 + id * 0.11 + (if gap > 0.32 and dy < -0.05 and math.abs(dx) < 0.16 then 0.08 else 0))
end
P.bank = function(u: number, v: number, a: number, b: number): ...any -- soil with something growing over the top
	local edge = 0.25 + 0.07 * wave(u, 2, 0.1) + 0.04 * wave(u, 5, 0.6)
	if v < edge then return tone(b, if v < 0.07 then 1.08 else 1 - v * 0.25) end
	if v < edge + 0.05 then return tone(a, 0.72) end
	return P.soil(u, v, a, 0)
end
P.furrows = function(u: number, v: number, a: number): ...any
	local f = v * 4 % 1
	return tone(a, if f < 0.3 then 0.7 elseif f < 0.5 then 1.05 else 0.92)
end
P.sand = function(u: number, v: number, a: number): ...any
	local f = (v * 4 + 0.35 * wave(u, 1, 0) + 0.12 * wave(u, 3, 0.4)) % 1
	return tone(a, if f < 0.16 then 0.93 elseif f < 0.34 then 1.05 else 1)
end
P.gravel = function(u: number, v: number, a: number): ...any
	local id, gap, dx, dy = pieces(u, v, 7, 8)
	return tone(a, if gap < 0.1 then 0.74 else 0.84 + id * 0.3 - (dx + dy) * 0.1)
end
P.ore = function(u: number, v: number, a: number, b: number): ...any
	for i = 0, 4 do -- cut gems, half light and half dark
		local x, y, r = 0.18 + 0.64 * hash(i, 1, 31), 0.12 + i * 0.19, 0.08 + 0.045 * hash(i, 3, 31)
		local dx, dy = u - x, v - y
		local d = math.abs(dx) * 1.1 + math.abs(dy)
		if d < r then return tone(b, if dx + dy < -r * 0.35 then 1.35 elseif dx > 0 then 0.84 else 1.05) end
		if d < r + 0.045 then return tone(a, 0.62) end
	end
	return P.rock(u, v, a, 0)
end
P.plate = function(u: number, v: number, a: number): ...any
	if rim(u, v) < 0.07 then return tone(a, bevel(u, v, 0.07)) end
	local x, y = math.abs(u - 0.5), math.abs(v - 0.5)
	if (x - 0.35) ^ 2 + (y - 0.35) ^ 2 < 0.0016 then return tone(a, 0.72) end
	return tone(a, if math.max(x, y) > 0.24 and math.max(x, y) < 0.275 then 0.86 elseif (u + v) % 0.5 < 0.1 and math.max(x, y) < 0.24 then 1.12 else 1.02)
end
P.gem = function(u: number, v: number, a: number): ...any -- one big cut stone
	local x, y = u - 0.5, v - 0.5
	local d = math.max(math.abs(x), math.abs(y))
	if d > 0.45 then return tone(a, 0.7) end
	if d < 0.22 then return tone(a, if x + y < -0.12 then 1.4 else 1.18) end
	return tone(a, if math.abs(y) > math.abs(x) then (if y < 0 then 1.24 else 0.76) elseif x < 0 then 1.06 else 0.88)
end
P.weave = function(u: number, v: number, a: number): ...any
	local x, y = u * 8, v * 8
	local over = (x // 1 + y // 1) % 2 == 0
	local f = if over then x % 1 else y % 1
	return tone(a, (if over then 1.02 else 0.95) - (if f < 0.2 or f > 0.8 then 0.05 else 0))
end
P.glaze = function(u: number, v: number, a: number, b: number): ...any -- quarter circles, on glazed tiles
	local flip = (u * 2 // 1 + v * 2 // 1) % 2 == 0
	local x, y = u * 2 % 1, v * 2 % 1
	if flip then x = 1 - x end
	local d = math.min(math.sqrt(x * x + y * y), math.sqrt((1 - x) ^ 2 + (1 - y) ^ 2))
	return if d > 0.38 and d < 0.62 then b elseif d < 0.2 then tone(b, 0.8) else a
end
P.glass = function(u: number, v: number, a: number): ...any
	if rim(u, v) < 0.055 then return tone(a, 1.05), 255 end
	local s = u + v
	if (s > 0.55 and s < 0.64 or s > 0.7 and s < 0.74) and rim(u, v) > 0.12 then return 0xFFFFFF, 255 end
	return a, 0
end
P.tinted = function(u: number, v: number, a: number): ...any
	if rim(u, v) < 0.055 then return tone(a, 0.85), 235 end
	return tone(a, if u + v > 0.6 and u + v < 0.72 then 1.3 else 1), 120
end
P.ice = function(u: number, v: number, a: number): ...any
	local id, gap = pieces(u, v, 3, 14)
	return tone(a, if gap < 0.05 then 1.4 else 0.98 + id * 0.08), 205
end
P.frost = function(u: number, v: number, a: number): ...any
	local id, gap = pieces(u, v, 3, 14)
	return tone(a, if gap < 0.05 then 1.35 else 0.96 + id * 0.1)
end
P.glow = function(u: number, v: number, a: number): ...any
	local id, gap = pieces(u, v, 4, 17)
	return tone(a, if gap < 0.1 then 0.84 else 1.1 + math.min(gap, 0.6) * 0.5 + id * 0.06)
end
P.lamp = function(u: number, v: number, a: number, b: number): ...any
	local d = math.max(math.abs(u - 0.5), math.abs(v - 0.5))
	if d > 0.4 or math.abs(u - 0.5) < 0.03 or math.abs(v - 0.5) < 0.03 then return tone(b, bevel(u, v, 0.06)) end
	return tone(a, 1.28 - d * 0.7)
end
P.water = function(u: number, v: number, a: number): ...any
	local f = (v * 3 + 0.3 * wave(u, 1, 0) + 0.12 * wave(u, 2, 0.3)) % 1
	return tone(a, if f < 0.1 then 1.22 elseif f < 0.45 then 1.03 else 0.97), 175
end
P.lava = function(u: number, v: number, a: number): ...any
	local id, gap = pieces(u, v, 4, 19)
	return if gap < 0.14 then 0xFFE27A elseif gap < 0.3 then 0xFFB13C else tone(a, 0.86 + id * 0.18)
end
P.portal = function(u: number, v: number, a: number): ...any
	local x, y = u - 0.5, v - 0.5
	local f = (math.atan2(y, x) / math.pi + math.sqrt(x * x + y * y) * 3) % 1
	return tone(a, 0.85 + f * 0.5), 190
end
P.basket = function(u: number, v: number, a: number): ...any -- hay, dried things
	local f = (u * 8 + 0.3 * wave(v, 1, 0)) % 1
	if math.abs(v - 0.25) < 0.05 or math.abs(v - 0.75) < 0.05 then return 0xB5473B end
	return tone(a, if f < 0.25 then 0.82 else 0.97 + hash(u * 8 // 1, 1, 2) * 0.1)
end
P.ribs = function(u: number, v: number, a: number): ...any -- pumpkins, melons, cactus
	local f = math.abs((u * 4) % 1 - 0.5) * 2
	return tone(a, 1.12 - f * f * 0.42)
end
P.cactus = function(u: number, v: number, a: number): ...any
	local f = math.abs((u * 4) % 1 - 0.5) * 2
	if f < 0.2 and (v * 5 + (u * 4 // 1) * 0.5) % 1 < 0.18 then return 0xF0F3D0 end
	return tone(a, 1.08 - f * 0.34)
end
P.pillar = function(u: number, v: number, a: number): ...any
	local f = u * 5 % 1
	return tone(a, if v < 0.06 or v > 0.94 then 0.84 elseif f < 0.18 then 0.82 elseif f < 0.36 then 1.1 else 1)
end
P.honey = function(u: number, v: number, a: number): ...any
	local row = v * 4 // 1
	local x, y = (u * 4 + row % 2 * 0.5) % 1 - 0.5, v * 4 % 1 - 0.5
	local d = math.max(math.abs(x), math.abs(x) * 0.5 + math.abs(y) * 0.87)
	return tone(a, if d > 0.4 then 0.76 elseif d < 0.2 then 1.16 else 1)
end
P.bars = function(u: number, v: number, a: number): ...any
	local on = math.abs((u * 4) % 1 - 0.5) < 0.16 or math.abs(v - 0.12) < 0.05 or math.abs(v - 0.88) < 0.05
	return tone(a, if (u * 4) % 1 < 0.5 then 1.1 else 0.85), if on then 255 else 0
end
P.cage = function(u: number, v: number, a: number): ...any
	local on = rim(u, v) < 0.08 or math.abs((u * 3) % 1 - 0.5) < 0.13 or math.abs((v * 3) % 1 - 0.5) < 0.13
	return tone(a, if rim(u, v) < 0.08 then 1.05 else 0.85), if on then 255 else 0
end
P.ladder = function(u: number, v: number, a: number): ...any
	if math.abs(u - 0.16) < 0.07 or math.abs(u - 0.84) < 0.07 then return tone(a, 1), 255 end
	local f = (v * 4) % 1
	return tone(a, if f < 0.5 then 1.1 else 0.85), if f > 0.32 and f < 0.68 and u > 0.1 and u < 0.9 then 255 else 0
end
-- Things that do something. The front faces the player who put it there.
P.oven = function(u: number, v: number, a: number, b: number): ...any -- b: lit
	local x, y = math.abs(u - 0.5), v - 0.62
	local inside = x < 0.26 and y > (if x < 0.26 then -0.26 * math.sqrt(math.max(0, 1 - (x / 0.26) ^ 2)) else 0) and v < 0.84
	if inside then
		if b ~= 0 then
			local f = v - 0.52 - 0.14 * math.abs(wave(u, 3, 0.2))
			return if f > 0.14 then 0xFFD95C elseif f > 0 then 0xF58A2B else 0x5A2A1E
		end
		return if v > 0.76 then 0x4A4C52 else 0x25262C
	end
	if x < 0.32 and y > -0.33 and v < 0.9 then return tone(a, 0.68) end
	return P.brick(u, v, a, 0)
end
P.bench = function(u: number, v: number, a: number, b: number): ...any -- the top of a workbench: a cutting mat and a frame
	local d = math.max(math.abs(u - 0.5), math.abs(v - 0.5))
	if d > 0.4 then return tone(a, bevel(u, v, 0.05)) end
	if d > 0.36 then return tone(b, 0.8) end
	local x, y = (u - 0.14) * 4.17 % 1, (v - 0.14) * 4.17 % 1
	return tone(b, if x < 0.09 or y < 0.09 then 1.22 else 1)
end
P.chest = function(u: number, v: number, a: number, b: number): ...any -- b: the front, with its clasp
	if rim(u, v) < 0.12 then return tone(a, 0.72) end
	if math.abs(v - 0.42) < 0.03 then return tone(a, 0.6) end
	if b ~= 0 and math.abs(u - 0.5) < 0.09 and math.abs(v - 0.46) < 0.12 then return tone(b, if v < 0.42 then 1.2 else 0.92) end
	return tone(a, 1 + (if math.abs(u - 0.3) < 0.012 or math.abs(u - 0.7) < 0.012 then -0.16 else 0))
end
P.hoops = function(u: number, v: number, a: number): ...any -- barrels
	if math.abs(v - 0.2) < 0.055 or math.abs(v - 0.8) < 0.055 then return tone(0x767C86, if v * 10 % 1 < 0.4 then 1.12 else 0.9) end
	return tone(a, if u * 5 % 1 < 0.1 then 0.74 else 0.95 + hash(u * 5 // 1, 1, 4) * 0.12)
end
P.lid = function(u: number, v: number, a: number): ...any
	local d = math.sqrt((u - 0.5) ^ 2 + (v - 0.5) ^ 2)
	if rim(u, v) < 0.08 then return tone(a, 0.72) end
	return tone(a, if d < 0.09 then 0.5 elseif u * 5 % 1 < 0.1 then 0.78 else 1.02)
end
P.books = function(u: number, v: number, a: number): ...any
	local shelf = v * 2 // 1
	local y = v * 2 % 1
	if y < 0.1 or y > 0.92 or rim(u, 0.5) < 0.04 then return tone(a, 0.95) end
	local i = (u * 8) // 1
	local top = 0.14 + hash(i, shelf, 3) * 0.24
	if y < top or u * 8 % 1 < 0.1 then return 0x3B2A20 end
	local covers = { 0xB9483E, 0x3E6FA8, 0x4F8F57, 0xD2A53C, 0x7A519C, 0xC9C2B2 }
	return tone(covers[hash(i, shelf, 9) * 6 // 1 + 1], if y > top + 0.12 and y < top + 0.2 then 1.35 else 1)
end
P.face = function(u: number, v: number, a: number, b: number): ...any -- machines: a round opening
	local d = math.sqrt((u - 0.5) ^ 2 + (v - 0.5) ^ 2)
	return if d < 0.17 then 0x26272D elseif d < 0.23 then tone(if b ~= 0 then b else a, 0.72) else P.polished(u, v, a, 0)
end
P.lantern = function(u: number, v: number, a: number, b: number): ...any -- a hollow pumpkin: two slanted eyes and a plain smile
	local x = math.abs(u - 0.5)
	local eye = x > 0.12 and x < 0.33 and v > 0.3 + (0.33 - x) * 0.35 and v < 0.46
	local mouth = x < 0.3 and v > 0.62 + x * x * -0.9 and v < 0.76 - x * x * 1.5
	return if eye or mouth then (if b ~= 0 then 0xFFE07A else 0x3A2312) else P.ribs(u, v, a, 0)
end
P.crate = function(u: number, v: number, a: number, b: number): ...any -- explosives: striped
	if v > 0.34 and v < 0.66 then return if (u * 4 + v * 4) % 1 < 0.5 then 0x2E2F36 else b end
	return tone(a, if u * 4 % 1 < 0.12 then 0.76 else 1.02)
end
P.door = function(u: number, v: number, a: number, b: number): ...any -- b 1: the upper half, with a window
	if rim(u, v) < 0.06 and (u < 0.06 or u > 0.94 or (b == 1 and v < 0.06) or (b ~= 1 and v > 0.94)) then return tone(a, 0.78), 255 end
	local d = math.max(math.abs(u - 0.5) - 0.24, math.abs(v - 0.5) - 0.26)
	if b == 1 then
		local r = math.sqrt((u - 0.5) ^ 2 + (v - 0.5) ^ 2)
		if r < 0.2 then return a, 0 end
		if r < 0.27 then return tone(a, 0.76), 255 end
	else
		if (u - 0.86) ^ 2 + (v - 0.16) ^ 2 < 0.003 then return 0xE8C15A, 255 end
		if math.abs(d) < 0.03 then return tone(a, 0.78), 255 end
	end
	return tone(a, if u * 4 % 1 < 0.07 then 0.86 else 1.02), 255
end
P.bed = function(u: number, v: number, a: number, b: number): ...any -- b 1: where the head goes
	return if b == 1 and v < 0.4 then tone(0xF3F1EA, bevel(u, v / 0.4, 0.12)) else P.weave(u, v, a, 0)
end
P.rail = function(u: number, v: number, a: number, b: number): ...any -- along v
	local x = math.abs(u - 0.5)
	if math.abs(x - 0.31) < 0.05 then return tone(0xC5CBD3, if u < 0.5 then 1.1 else 0.95), 255 end
	if b ~= 0 and x < 0.06 then return b, 255 end
	return tone(0x8A6440, 1), if v * 4 % 1 < 0.42 and x < 0.44 then 255 else 0
end
P.wire = function(u: number, v: number, a: number, b: number): ...any -- b: which ways it goes, north 1 south 2 west 4 east 8
	local x, y = u - 0.5, v - 0.5
	local on = math.max(math.abs(x), math.abs(y)) < 0.13
		or math.abs(x) < 0.06 and (y < 0 and b % 2 == 1 or y > 0 and b // 2 % 2 == 1) or math.abs(y) < 0.06 and (x < 0 and b // 4 % 2 == 1 or x > 0 and b // 8 % 2 == 1)
	return tone(a, if hash(u * 16 // 1, v * 16 // 1, 3) > 0.6 then 1.2 else 1), if on then 255 else 0
end
P.pad = function(u: number, v: number, a: number): ...any -- lily pads and fallen petals
	local x, y = u - 0.5, v - 0.5
	local d, angle = math.sqrt(x * x + y * y), math.atan2(y, x)
	return tone(a, if math.abs(angle % (math.pi / 4) - math.pi / 8) < 0.06 then 1.15 else 1), if d < 0.45 and not (angle > 0.5 and angle < 0.95) then 255 else 0
end
P.litter = function(u: number, v: number, a: number): ...any
	local id, gap = pieces(u, v, 4, 23)
	return tone(a, 0.85 + id * 0.4), if gap > 0.42 and id > 0.3 then 255 else 0
end
P.web = function(u: number, v: number, a: number): ...any
	local x, y = u - 0.5, v - 0.5
	local d, angle = math.sqrt(x * x + y * y), math.atan2(y, x)
	local spoke = math.abs((angle / math.pi * 4 + 0.5) % 1 - 0.5) * d < 0.017
	return a, if d < 0.5 and (spoke or (d * (1 + 0.12 * math.cos(angle * 8)) * 9) % 1 < 0.26) then 255 else 0
end
-- Growing things, on standing sheets
local function blade(u: number, v: number, foot: number, tip: number, top: number, wide: number): boolean
	if v < top then return false end
	local t = (1 - v) / (1 - top)
	return math.abs(u - (foot + (tip - foot) * t * t)) < wide * (1 - t * 0.85)
end
P.tuft = function(u: number, v: number, a: number, b: number): ...any -- b: how tall, in tenths
	local top = 1 - (if b ~= 0 then b else 8) / 10
	for i = 0, 6 do
		local foot = 0.16 + i * 0.113
		if blade(u, v, foot, foot + (hash(i, 1, 41) - 0.5) * 0.42, top + hash(i, 2, 41) * 0.35 * (1 - top), 0.055) then return tone(a, 0.86 + i % 3 * 0.14 + (0.5 - v) * 0.12), 255 end
	end
	return a, 0
end
P.reeds = function(u: number, v: number, a: number): ...any
	for i = 0, 3 do
		if math.abs(u - 0.17 - i * 0.22 - 0.02 * wave(v, 1, i * 0.3)) < 0.055 then return tone(a, if (v * 3 + i * 0.4) % 1 < 0.1 then 0.7 else 0.92 + i % 2 * 0.16), 255 end
	end
	return a, 0
end
P.crop = function(u: number, v: number, a: number, b: number): ...any -- green stems with something ripe on top
	for i = 0, 4 do
		local x, top = 0.12 + i * 0.19, 0.08 + hash(i, 5, 41) * 0.12
		if math.abs(u - x) < 0.06 and v > top and v < top + 0.34 then return tone(b, if (v * 12 + u * 6) % 1 < 0.4 then 0.84 else 1.08), 255 end
		if math.abs(u - x) < 0.028 and v >= top then return tone(a, 0.95), 255 end
	end
	return a, 0
end
local function stem(u: number, v: number, from: number): number?
	if v > from and math.abs(u - 0.5 - 0.03 * wave(v, 1, 0)) < 0.03 then return 0x5B9A45 end
	if v > 0.62 and v < 0.86 and (((u - 0.63) / 0.14) ^ 2 + ((v - 0.76 + (u - 0.5) * 0.5) / 0.05) ^ 2 < 1 or ((u - 0.38) / 0.13) ^ 2 + ((v - 0.7 - (u - 0.5) * 0.5) / 0.05) ^ 2 < 1) then return 0x6BAE50 end
	return nil
end
P.flower = function(u: number, v: number, a: number, b: number): ...any -- five round petals
	local x, y = u - 0.5, v - 0.3
	local d = math.sqrt(x * x + y * y)
	if d < 0.075 then return if b ~= 0 then b else 0xF6C944, 255 end
	for i = 0, 4 do
		local angle = i * 1.2566 - 1.57
		if (x - math.cos(angle) * 0.14) ^ 2 + (y - math.sin(angle) * 0.14) ^ 2 < 0.0125 then return tone(a, if i < 2 or i == 4 then 1.08 else 0.9), 255 end
	end
	local s = stem(u, v, 0.4)
	return s or a, if s then 255 else 0
end
P.bell = function(u: number, v: number, a: number): ...any -- tulips and other cups
	local x = u - 0.5
	if v > 0.14 + math.abs(wave(u, 3, 0.33)) * 0.1 and v < 0.46 and math.abs(x) < 0.17 * math.sqrt(math.max(0, 1 - ((v - 0.24) / 0.23) ^ 2 * (if v > 0.24 then 1 else 0))) then
		return tone(a, if math.abs(x) < 0.05 then 1.14 elseif x > 0 then 0.86 else 1), 255
	end
	local s = stem(u, v, 0.4)
	return s or a, if s then 255 else 0
end
P.spire = function(u: number, v: number, a: number): ...any -- many small flowers up a tall stem
	for i = 0, 11 do
		local y = 0.08 + i * 0.055
		local x = 0.5 + (if i % 2 == 0 then -1 else 1) * (0.05 + i * 0.012)
		if (u - x) ^ 2 + (v - y) ^ 2 < 0.0045 then return tone(a, if i % 3 == 0 then 1.12 else 0.92), 255 end
	end
	local s = stem(u, v, 0.1)
	return s or a, if s then 255 else 0
end
P.shoot = function(u: number, v: number, a: number, b: number): ...any -- a young tree
	for i = 0, 2 do
		local y, r = 0.2 + i * 0.19, 0.15 + i * 0.045
		if ((u - 0.5) / r) ^ 2 + ((v - y) / 0.13) ^ 2 < 1 then return tone(a, 1.12 - i * 0.12 - (u - 0.5) * 0.4), 255 end
	end
	return b, if math.abs(u - 0.5) < 0.035 and v > 0.5 then 255 else 0
end
P.shroom = function(u: number, v: number, a: number, b: number): ...any
	local x, y = u - 0.5, v - 0.68
	if y < 0 and (x / 0.24) ^ 2 + (y / 0.24) ^ 2 < 1 then return if b ~= 0 and hash(u * 7 // 1, v * 7 // 1, 6) > 0.7 then b else tone(a, 1.1 - (u - 0.35) * 0.5), 255 end
	return 0xEDE3D2, if math.abs(x) < 0.07 and v >= 0.68 then 255 else 0
end
P.twig = function(u: number, v: number, a: number): ...any
	for i = 0, 5 do
		local tip = 0.1 + i * 0.16
		if v > 0.25 + i % 2 * 0.13 and math.abs(u - (0.5 + (tip - 0.5) * (1 - v) * 1.35)) < 0.022 then return tone(a, 0.9 + i % 2 * 0.2), 255 end
	end
	return a, 0
end
P.vine = function(u: number, v: number, a: number): ...any
	local id, gap, dx, dy = pieces(u, v, 5, 27)
	return tone(a, 0.8 + id * 0.35 - (dx + dy) * 0.15), if id > 0.3 and gap > 0.12 then 255 else 0
end
P.coral = function(u: number, v: number, a: number): ...any
	for i = 0, 4 do
		local tip = 0.12 + i * 0.19
		local x = 0.5 + (tip - 0.5) * math.sqrt(math.clamp(1 - v, 0, 1))
		if v > 0.12 + i % 2 * 0.14 and math.abs(u - x) < 0.055 then return tone(a, 1.12 - v * 0.25), 255 end
	end
	return a, 0
end
P.flame = function(u: number, v: number, a: number, b: number): ...any
	local reach = 1 - v
	local top = 0.35 + 0.33 * math.abs(wave(u, 1.5, 0.12)) + 0.16 * wave(u, 3, 0.4)
	if reach > top + 0.12 then return a, 0 end
	return if reach < top * 0.45 then b elseif reach < top * 0.8 then mix(a, b, 0.5) else a, 255
end
P.torch = function(u: number, v: number, a: number, b: number): ...any
	return if v < 0.5 then (if v < 0.42 then 0xFFF0B0 else a) else tone(b, if v > 0.7 then 0.9 else 1.05)
end

---------------------------------------------------------------- names to pictures

local function name(pattern: string, a: number, b: number?): string
	return if b then string.format("art:%s:%06x:%x", pattern, a, b) else string.format("art:%s:%06x", pattern, a)
end
Art.name = name

function Art.paint(texture: string): Image?
	local pattern, first, second = string.match(texture, "^art:(%a+):(%x+):?(%x*)$")
	local paint: Paint? = if pattern then P[pattern] else nil
	if not paint then return nil end
	local a, b = tonumber(first, 16) :: number, tonumber(second :: string, 16) or 0
	local data = buffer.create(SIZE * SIZE * 4)
	for y = 0, SIZE - 1 do
		for x = 0, SIZE - 1 do
			local colour, solid = paint((x + 0.5) / SIZE, (y + 0.5) / SIZE, a, b)
			buffer.writeu32(data, (y * SIZE + x) * 4, colour // 65536 + colour // 256 % 256 * 256 + colour % 256 * 65536 + (solid or 255) * 16777216)
		end
	end
	return { width = SIZE, height = SIZE, data = data }
end

---------------------------------------------------------------- which block looks like what

local SIDE = { down = 1, up = 2, north = 3, south = 4, west = 5, east = 6 }
local function has(text: string, ...: string): boolean
	for _, part in { ... } do
		if string.find(text, part) then return true end
	end
	return false
end
local function all(texture: string, layer: number?): Style
	return { kind = "boxes", face = table.create(6, texture), layer = layer or 1 }
end
local function ends(cap: string, side: string, along: number): Style -- `along`: 1 down/up, 3 north/south, 5 west/east
	local s = all(side)
	s.face[along], s.face[along + 1] = cap, cap
	return s
end
local function front(side: string, face: string, facing: string?, cap: string?): Style
	local s = all(side)
	if cap then s.face[1], s.face[2] = cap, cap end
	s.face[(SIDE :: any)[facing or "north"] or 3] = face
	return s
end
local AXIS = { x = 5, y = 1, z = 3 }

local FLOWERS: { [string]: { any } } = { -- what kind of flower, and its colour
	dandelion = { "flower", 0xF7CB3C, 0xE89A22 }, poppy = { "flower", 0xDC4038, 0x35262A }, blue_orchid = { "flower", 0x4DB5E8, 0xF3EFD2 }, allium = { "spire", 0xB57AE0 },
	azure_bluet = { "flower", 0xE9EEF2 }, oxeye_daisy = { "flower", 0xF6F6F2 }, cornflower = { "flower", 0x4C70DB, 0x2C3E8E }, lily_of_the_valley = { "spire", 0xF3F5F0 },
	wither_rose = { "flower", 0x34302F, 0x6B6462 }, torchflower = { "bell", 0xF28A2C }, sunflower = { "flower", 0xF7C62F, 0x6B4426 }, lilac = { "spire", 0xD7A4DF },
	rose_bush = { "flower", 0xCE3546, 0xF08A8F }, peony = { "flower", 0xEFB3D3 }, pitcher_plant = { "bell", 0x6E8ED6 }, open_eyeblossom = { "flower", 0xF08A3A }, closed_eyeblossom = { "bell", 0x8E8B88 },
	pink_petals = { "litter", 0xF3B5D2 }, wildflowers = { "litter", 0xF7DB6A }, spore_blossom = { "flower", 0xE58BB8 }, cactus_flower = { "flower", 0xEF7BA8 },
}
local CROPS: { [string]: number } = { wheat = 0xDDB64E, carrots = 0xEE8A2C, potatoes = 0xD8B771, beetroots = 0xA83A48, nether_wart = 0xA5262E, sweet_berry_bush = 0xC83440, cocoa = 0xA5672E, torchflower_crop = 0xF28A2C, pitcher_crop = 0x6E8ED6 }

local function plant(n: string, p: { [string]: string }, colour: number): Style?
	local function sheet(texture: string, turn: number?): Style return { kind = "cross", face = { texture }, layer = 4, turn = turn } end
	local flower = FLOWERS[n]
	if flower then
		local texture = name(flower[1], flower[2], flower[3])
		return if flower[1] == "litter" then { kind = "flat", face = { texture }, layer = 4 } else sheet(if p.half == "lower" then name("tuft", 0x6BAE50, 10) else texture)
	end
	if CROPS[n] then
		local age, most = tonumber(p.age) or 7, if n == "wheat" or n == "carrots" or n == "potatoes" then 7 else 3
		return sheet(if age >= most then name("crop", 0x7FA83B, CROPS[n]) else name("tuft", mix(0x6DB04A, 0xB5B451, age / most * 0.6), 3 + age * 6 // most))
	end
	if string.find(n, "tulip$") then return sheet(name("bell", Art.find(Art.DYE, n) or 0xDC4038)) end
	if has(n, "sapling$", "propagule$") or n == "azalea" or n == "flowering_azalea" then return sheet(name("shoot", Art.find(LEAVES, n) or LEAF, Art.find(Art.BARK, n) or 0x7D603E)) end
	if has(n, "_mushroom$", "_fungus$") then return sheet(name("shroom", if has(n, "red") then 0xCE3A34 elseif has(n, "crimson") then 0xA5262E elseif has(n, "warped") then 0x33918B else 0xA57C5B, if has(n, "red", "crimson") then 0xF7EFE0 else 0)) end
	if n == "sugar_cane" then return sheet(name("reeds", 0x9CCB6B)) end
	if has(n, "^kelp") then return sheet(name("reeds", 0x5C8A33)) end
	if has(n, "seagrass", "sea_pickle") then return sheet(name("tuft", 0x3E9A5B, 9)) end
	if has(n, "dead_bush", "leafless") then return sheet(name("twig", 0x9A7448)) end
	if has(n, "cobweb") then return sheet(name("web", 0xE8EBEE)) end
	if has(n, "fire$") then return sheet(if has(n, "soul") then name("flame", 0x2FA4C8, 0xB8F4F4) else name("flame", 0xF0672B, 0xFFE27A)) end
	if has(n, "coral") then return sheet(name("coral", if has(n, "dead") then 0x8C8783 elseif has(n, "tube") then 0x3F63D6 elseif has(n, "brain") then 0xD66AA7 elseif has(n, "bubble") then 0xA22FB0 elseif has(n, "fire") then 0xC23440 else 0xDCC83E)) end
	if has(n, "vines", "hanging_roots", "pale_hanging_moss", "cave_vines") then return sheet(name("vine", if has(n, "weeping") then 0xA5262E elseif has(n, "twisting") then 0x33918B elseif has(n, "pale") then 0x9DA79B elseif has(n, "roots") then 0xA57C5B else LEAF)) end
	if has(n, "grass$", "fern$", "roots$", "sprouts$", "bush$", "stem$", "dripleaf", "bamboo_sapling", "cactus_flower") then
		return sheet(name("tuft", if has(n, "crimson") then 0xA5364E elseif has(n, "warped", "nether") then 0x33918B elseif has(n, "dry") then 0xC2A75E elseif has(n, "fern") then 0x5E9F52 else GRASS, if p.half or has(n, "tall") then 10 elseif has(n, "fern", "bush") then 7 else 6))
	end
	return nil
end

-- `properties` are the block state's own: facing, axis, lit and so on.
function Art.style(look: World.Look, p: { [string]: string }): Style
	local n, colour = look.name, look.color
	local wood = Art.find(Art.WOOD, n)
	local dye = Art.find(Art.DYE, n)
	local stuff = Art.find(Art.STUFF, n)
	if has(n, "^potted_") then return all(name("polished", 0xA8593A)) end
	if #look.solid == 0 or has(n, "^azalea", "^flowering_azalea$", "cocoa", "sea_pickle", "sweet_berry") and not has(n, "leaves") then
		local found = plant(n, p, colour)
		if found then return found end
	end

	-- Ground
	if n == "grass_block" or n == "podzol" or n == "mycelium" or has(n, "nylium$") then
		local top = if p.snowy == "true" then 0xF4F8FB elseif n == "podzol" then 0x8A5A32 elseif n == "mycelium" then 0x8C7C93 elseif n == "crimson_nylium" then 0xA52F3C elseif n == "warped_nylium" then 0x2F9A8C else GRASS
		local soil = if has(n, "nylium") then 0x7A3536 else DIRT
		local s = all(name("bank", soil, top))
		s.face[1], s.face[2] = name("soil", soil), name("turf", top)
		return s
	end
	if n == "dirt_path" then return ends(name("gravel", 0xC2A162), name("bank", DIRT, 0xC2A162), 1) end
	if n == "farmland" then return ends(name("furrows", if p.moisture == "7" then 0x6B4A30 else 0x9C7350), name("soil", DIRT), 1) end
	if n == "dirt" or has(n, "dirt$", "^mud$", "soul_s", "^clay$", "moss_block", "muddy", "rooted") then
		return all(name("soil", if n == "clay" then 0xA3AABB elseif has(n, "pale_moss") then 0x9DA79B elseif has(n, "moss") then 0x6F9239 elseif has(n, "soul") then 0x5B463A elseif has(n, "mud") then 0x574F52 else DIRT))
	end
	if n == "snow" or n == "snow_block" or n == "powder_snow" then return all(name("turf", 0xF4F8FB)) end
	if n == "gravel" then return all(name("gravel", 0x9A9490)) end
	if has(n, "concrete_powder$") then return all(name("sand", tone(dye or colour, 1.08))) end
	if has(n, "sandstone") then
		local c = if has(n, "red") then 0xD0813F else 0xE6D8A3
		return if has(n, "chiseled") then all(name("chisel", c)) elseif has(n, "cut", "smooth") then all(name("polished", c)) else ends(name("sand", c), name("brick", c), 1)
	end
	if has(n, "sand$") then return all(name("sand", if n == "red_sand" then 0xD0813F else 0xECDDA8)) end

	-- Trees
	if has(n, "leaves$") then return all(name("leaves", Art.find(LEAVES, n) or LEAF)) end
	local bark = Art.find(Art.BARK, n)
	if wood and bark and has(n, "_log$", "_wood$", "_stem$", "_hyphae$", "bamboo_block$") then
		if has(n, "stripped") then bark = tone(wood, 0.95) end
		local side = name(if has(n, "birch") and not has(n, "stripped") then "pale" else "bark", bark)
		return if has(n, "_wood$", "_hyphae$") then all(side) else ends(name("rings", wood, bark), side, (AXIS :: any)[p.axis or "y"] or 1)
	end
	if n == "mangrove_roots" or n == "muddy_mangrove_roots" then return all(name("bark", 0x624A3A)) end
	if has(n, "_door$") then return all(name("door", wood or stuff or colour, if p.half == "upper" then 1 else 0), 2) end
	if n == "bamboo" then return all(name("bark", 0x8AA443)) end
	if n == "ladder" then return all(name("ladder", 0xA67C4C), 2) end
	if n == "vine" or n == "glow_lichen" or n == "sculk_vein" or n == "resin_clump" then return all(name("vine", if n == "vine" then LEAF elseif n == "resin_clump" then 0xF07F2E elseif n == "sculk_vein" then 0x174B57 else 0x7FA79B), 2) end

	-- Things that do something
	if n == "crafting_table" or has(n, "fletching", "smithing_table", "cartography", "loom$", "lectern", "composter", "beehive", "bee_nest") then
		local c = if n == "smithing_table" then 0x4B4C57 elseif has(n, "cartography", "loom", "lectern") then 0x8A6440 elseif has(n, "bee") then 0xE0A83C else 0xC79C63
		if has(n, "bee") then return front(name("honey", c), name("face", c), p.facing) end
		local s = all(name("planks", c))
		s.face[2] = name("bench", tone(c, 0.92), if n == "crafting_table" then 0x4F9C8B elseif n == "smithing_table" then 0x9BA1AA elseif n == "cartography_table" then 0xE7D9B4 else 0xB9583E)
		return s
	end
	if has(n, "furnace$", "^smoker$", "campfire") then
		if has(n, "campfire") then return if p.lit == "true" then all(name("rings", 0xF58A2B, 0x7D603E)) else all(name("bark", 0x7D603E)) end
		local c = if n == "blast_furnace" then 0x767C86 elseif n == "smoker" then 0x8A7458 else 0x8C9096
		return front(name("brick", c), name("oven", c, if p.lit == "true" then 1 else 0), p.facing, name("polished", c))
	end
	if has(n, "chest$") then
		local c = if n == "ender_chest" then 0x2E4046 elseif has(n, "copper") then stuff or colour else 0xB9803F
		return front(name("chest", c), name("chest", c, if n == "trapped_chest" then 0xD62E24 elseif n == "ender_chest" then 0x6FE0B0 else 0xE9EDF0), p.facing, name("polished", c))
	end
	if n == "barrel" then
		local facing = (SIDE :: any)[p.facing or "up"] or 2
		return ends(name("lid", 0xA67C4C), name("hoops", 0xA67C4C), if facing % 2 == 1 then facing else facing - 1)
	end
	if has(n, "shulker_box$") then return ends(name("polished", dye or 0x9A6FA0), name("chest", dye or 0x9A6FA0), 1) end
	if has(n, "bookshelf$") then return ends(name("planks", 0xC79C63), name("books", 0xC79C63), 1) end
	if n == "tnt" then return ends(name("lid", 0xD64B3A), name("crate", 0xD64B3A, 0xF6D35A), 1) end
	if has(n, "dispenser", "dropper", "observer", "^crafter$", "piston") then return front(name("cobble", STONE), name(if has(n, "piston") then "planks" else "face", if has(n, "piston") then 0xC79C63 else STONE), p.facing) end
	if has(n, "command_block$", "^jigsaw$", "structure_block$") then return front(name("polished", colour), name("face", colour), p.facing) end
	if n == "jack_o_lantern" or n == "carved_pumpkin" then return front(name("ribs", 0xE88A2A), name("lantern", 0xE88A2A, if n == "jack_o_lantern" then 1 else 0), p.facing) end
	if n == "pumpkin" then return all(name("ribs", 0xE88A2A)) end
	if n == "melon" then return all(name("ribs", 0x8DB43C)) end
	if n == "cactus" then return ends(name("lid", 0x6BA34A), name("cactus", 0x5C9A43), 1) end
	if n == "hay_block" then return ends(name("rings", 0xE0BB4E, 0xC29A34), name("basket", 0xE0BB4E), (AXIS :: any)[p.axis or "y"] or 1) end
	if n == "cake" then return ends(name("soil", 0xFBF3EC), name("bank", 0xD9A05C, 0xFBF3EC), 1) end
	if has(n, "_bed$") then
		local s = all(name("weave", dye or colour))
		s.face[2] = name("bed", dye or colour, if p.part == "head" then 1 else 0)
		s.face[1] = name("planks", 0xC79C63)
		return s
	end
	if n == "spawner" or n == "trial_spawner" or n == "vault" then return all(name("cage", 0x3D4A5C), 2) end
	if n == "scaffolding" then return all(name("cage", 0xD8BF5A), 2) end

	-- Light
	if has(n, "torch$") then return all(name("torch", if has(n, "soul") then 0x4FC7D8 elseif has(n, "redstone") then (if p.lit == "false" then 0x6B2A26 else 0xF0483A) elseif has(n, "copper") then 0x7FD694 else 0xFFB13C, 0x8A6440)) end
	if has(n, "lantern$", "redstone_lamp", "bulb$") then
		local on = p.lit ~= "false"
		return all(name("lamp", if not on then 0x6B4A38 elseif has(n, "soul") then 0x6FDCE8 elseif has(n, "sea") then 0xBFE6DE else 0xFFC860, if has(n, "sea") then 0x8FBDB2 else 0x4B5259))
	end
	if has(n, "glowstone", "shroomlight", "froglight", "magma") then return all(name(if has(n, "magma") then "lava" else "glow", if has(n, "magma") then 0x6B3226 elseif has(n, "verdant") then 0xC9EBB4 elseif has(n, "pearlescent") then 0xEBD3E6 elseif has(n, "shroom") then 0xF09A4C else 0xF2CC78)) end
	if has(n, "portal$", "gateway$") then return if n == "nether_portal" then all(name("portal", 0x8B45D8), 3) else all(name("glow", 0x1D2B3A)) end

	-- Clear things
	if n == "ice" or n == "frosted_ice" then return all(name("ice", 0x9CC7F2), 3) end
	if has(n, "_ice$") then return all(name("frost", if n == "blue_ice" then 0x74AEF5 else 0x98C2F2)) end
	if n == "slime_block" then return all(name("tinted", 0x7ED069), 3) end
	if n == "honey_block" then return all(name("tinted", 0xF3A62C), 3) end
	if n == "tinted_glass" then return all(name("tinted", 0x3A3240), 3) end
	if has(n, "stained_glass") then return all(name("tinted", dye or colour), 3) end
	if has(n, "glass") then return all(name("glass", 0xCFE4EC), 2) end
	if has(n, "bars$", "grate$", "chain$") then return all(name(if has(n, "grate") then "cage" else "bars", stuff or 0x767C86), 2) end

	-- Lying flat
	if has(n, "rail$") then
		local shape = p.shape or "north_south"
		local up = string.match(shape, "ascending_(%a+)")
		return { kind = "flat", face = { name("rail", 0xC5CBD3, if n == "powered_rail" then 0xF5C84A elseif n == "rail" then 0 else 0xD62E24) }, layer = 4,
			turn = if has(shape, "east", "west") and not has(shape, "north", "south") then 1 else 0, slope = if up then (SIDE :: any)[up] else nil }
	end
	if n == "redstone_wire" then
		local ways = 0
		for i, side in { "north", "south", "west", "east" } do
			if p[side] and p[side] ~= "none" then ways += 2 ^ (i - 1) end
		end
		return { kind = "flat", face = { name("wire", mix(0x6B1F1A, 0xF0382A, (tonumber(p.power) or 0) / 15), ways) }, layer = 4 }
	end
	if n == "lily_pad" then return { kind = "flat", face = { name("pad", 0x4F9A3F) }, layer = 4 } end
	if n == "leaf_litter" then return { kind = "flat", face = { name("litter", 0xB07A3C) }, layer = 4 } end

	-- Everything made of something
	if has(n, "_ore$") or n == "gilded_blackstone" or n == "ancient_debris" then
		local base = if has(n, "deepslate") then 0x5A5C66 elseif has(n, "nether", "ancient") then 0x7A3536 elseif has(n, "blackstone") then 0x3A353F else STONE
		return all(name("ore", base, if n == "ancient_debris" then 0xB08A6A elseif has(n, "gilded") then 0xF5C84A else stuff or 0xF3EAD8))
	end
	if has(n, "wool$", "carpet$", "banner$") or n == "sponge" or n == "wet_sponge" then return all(name("weave", dye or (if has(n, "moss") then 0x6F9239 else colour))) end
	if has(n, "glazed_terracotta$") then return all(name("glaze", dye or colour, tone(dye or colour, if n == "white_glazed_terracotta" then 0.7 else 1.55))) end
	if has(n, "terracotta$") then return all(name("plain", colour)) end
	if has(n, "concrete$") then return all(name("plain", dye or colour)) end
	if n == "bricks" or n == "brick_stairs" or n == "brick_slab" or n == "brick_wall" or n == "flower_pot" then return all(name("brick", 0xA8593A, 0xD3C3B5)) end
	if has(n, "honeycomb") then return all(name("honey", 0xE99B2F)) end
	if n == "obsidian" or n == "crying_obsidian" then return all(name(if n == "obsidian" then "rock" else "ore", 0x2A2238, 0x9D4CE0)) end
	if n == "bone_block" then return ends(name("rings", 0xEDE6CC, 0xD9D0AE), name("pillar", 0xEDE6CC), (AXIS :: any)[p.axis or "y"] or 1) end
	if has(n, "pillar$", "basalt$") then
		local c = if has(n, "purpur") then 0xB48AB4 elseif has(n, "quartz") then 0xEFE8DF else 0x55565F
		return if n == "smooth_basalt" then all(name("rock", c)) else ends(name("polished", c), name("pillar", c), (AXIS :: any)[p.axis or "y"] or 1)
	end
	local base = if has(n, "deepslate") then 0x5A5C66 elseif has(n, "blackstone") then 0x3A353F elseif n == "bedrock" then 0x47484F elseif has(n, "nether_brick") then (if has(n, "red") then 0x71262A else 0x47282E)
		elseif has(n, "end_stone") then 0xE0E0A8 elseif has(n, "purpur") then 0xB48AB4 elseif has(n, "prismarine") then (if has(n, "dark") then 0x3A6B5E else 0x66A79B) elseif has(n, "netherrack") then 0x7A3536
		elseif has(n, "granite") then 0xA5745F elseif has(n, "diorite") then 0xC4C6C9 elseif has(n, "andesite") then 0x868B8C elseif has(n, "tuff") then 0x6E716A elseif has(n, "calcite") then 0xE3E4DE elseif has(n, "resin") then 0xF07F2E
		elseif has(n, "mud_brick") then 0x8F6F53 elseif has(n, "sculk") then 0x15333E elseif has(n, "quartz") then 0xEFE8DF elseif has(n, "stone") then STONE else nil
	if base then
		if has(n, "chiseled") then return all(name("chisel", base)) end
		if has(n, "brick") then return all(name(if has(n, "prismarine") then "tile" else "brick", base, if has(n, "mossy") then 0x6F9239 else nil)) end
		if has(n, "tiles?") then return all(name("tile", base)) end
		if has(n, "cobble") then return all(name("cobble", base, if has(n, "mossy") then 0x6F9239 else nil)) end
		if has(n, "polished", "smooth", "cut", "quartz", "purpur") then return all(name("polished", base)) end
		if n == "bedrock" then return all(name("cobble", base)) end
		return all(name("rock", base))
	end
	if stuff and not wood then
		if has(n, "^raw_") then return all(name("cobble", stuff)) end
		if has(n, "diamond", "emerald", "lapis", "amethyst") then return all(name("gem", stuff)) end
		if has(n, "redstone", "coal") then return all(name("rock", stuff)) end
		return all(name(if has(n, "cut_") then "tile" elseif has(n, "chiseled") then "chisel" else "plate", stuff))
	end
	if wood then return all(name("planks", wood)) end
	if has(n, "anvil") then return all(name("polished", 0x55585F)) end
	if has(n, "cauldron", "hopper", "^bell$") then return all(name("polished", if n == "bell" then 0xF5C84A else 0x5C6069)) end
	if n == "nether_wart_block" or n == "warped_wart_block" or has(n, "mushroom_block") then return all(name("leaves", if has(n, "warped") then 0x2F9A8C elseif has(n, "brown") then 0xA57C5B else 0xB0282F)) end
	return all(name(if dye then "polished" else "rock", dye or colour))
end

return Art
