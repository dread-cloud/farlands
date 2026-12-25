--!strict
--!native
-- Our own pictures of items: a few plain shapes each, coloured by what the thing is made of, with one outline
-- around them all. Nothing is copied from Minecraft. Plain Luau, no Roblox calls.
local Art = require("./Art")

local ItemArt = {}
type Shape = { kind: string, at: { number }, colour: number }
local tone = Art.tone

-- Coordinates are 0 to 1, from the top left
local function line(c: number, x1: number, y1: number, r1: number, x2: number, y2: number, r2: number): Shape return { kind = "line", at = { x1, y1, r1, x2, y2, r2 }, colour = c } end
local function disc(c: number, x: number, y: number, rx: number, ry: number?): Shape return { kind = "disc", at = { x, y, rx, ry or rx }, colour = c } end
local function ring(c: number, x: number, y: number, r: number, wide: number): Shape return { kind = "ring", at = { x, y, r, wide }, colour = c } end
local function poly(c: number, round: number, ...: number): Shape return { kind = "poly", at = { round, ... }, colour = c } end

local function far(s: Shape, x: number, y: number): number
	local a = s.at
	if s.kind == "line" then
		local dx, dy = a[4] - a[1], a[5] - a[2]
		local t = math.clamp(((x - a[1]) * dx + (y - a[2]) * dy) / math.max(dx * dx + dy * dy, 1e-9), 0, 1)
		return math.sqrt((x - a[1] - dx * t) ^ 2 + (y - a[2] - dy * t) ^ 2) - (a[3] + (a[6] - a[3]) * t)
	elseif s.kind == "disc" then
		return (math.sqrt(((x - a[1]) / a[3]) ^ 2 + ((y - a[2]) / a[4]) ^ 2) - 1) * math.min(a[3], a[4])
	elseif s.kind == "ring" then
		return math.abs(math.sqrt((x - a[1]) ^ 2 + (y - a[2]) ^ 2) - a[3]) - a[4]
	end
	local d, inside, n = math.huge, false, (#a - 1) // 2
	for i = 1, n do
		local j = i % n + 1
		local x1, y1, x2, y2 = a[i * 2], a[i * 2 + 1], a[j * 2], a[j * 2 + 1]
		local dx, dy = x2 - x1, y2 - y1
		local t = math.clamp(((x - x1) * dx + (y - y1) * dy) / math.max(dx * dx + dy * dy, 1e-9), 0, 1)
		d = math.min(d, (x - x1 - dx * t) ^ 2 + (y - y1 - dy * t) ^ 2)
		if (y1 > y) ~= (y2 > y) and x < dx * (y - y1) / dy + x1 then inside = not inside end
	end
	return (if inside then -1 else 1) * math.sqrt(d) - a[1]
end

local EDGE = 0.034
function ItemArt.paint(shapes: { Shape }, size: number): buffer
	local out = buffer.create(size * size * 4)
	for py = 0, size - 1 do
		for px = 0, size - 1 do
			local x, y = (px + 0.5) / size, (py + 0.5) / size
			local near, r, g, b, solid = math.huge, 0, 0, 0, 0
			for _, s in shapes do
				local d = far(s, x, y)
				near = math.min(near, d)
				local cover = math.clamp(0.5 - d * size, 0, 1)
				if cover > 0 then
					local c = tone(s.colour, 1.17 - (x + y) * 0.17 + (if d > -0.035 and d < -0.01 and x + y < 0.95 then 0.1 else 0))
					r += (c // 65536 - r) * cover
					g += (c // 256 % 256 - g) * cover
					b += (c % 256 - b) * cover
					solid = math.max(solid, cover)
				end
			end
			local edge = math.clamp(0.5 - (near - EDGE) * size, 0, 1)
			if edge > 0 then -- a dark line around the whole thing
				r, g, b = 28 + (r - 28) * solid, 27 + (g - 27) * solid, 40 + (b - 40) * solid
				buffer.writeu32(out, (py * size + px) * 4, r // 1 + g // 1 * 256 + b // 1 * 65536 + edge * 255 // 1 * 16777216)
			end
		end
	end
	return out
end

---------------------------------------------------------------- what things look like

local HANDLE = 0x9A6B40
local function handle(): Shape return line(HANDLE, 0.82, 0.86, 0.045, 0.32, 0.3, 0.04) end
type Make = (m: number) -> { Shape }
-- Endings of names, and how to draw them in a material's colour
local MADE: { { any } } = {
	{ "_sword$", function(m: number) return { line(m, 0.6, 0.62, 0.075, 0.17, 0.15, 0.03), line(tone(m, 0.8), 0.6, 0.66, 0.012, 0.22, 0.24, 0.006), line(tone(m, 0.7), 0.48, 0.76, 0.04, 0.76, 0.5, 0.04), line(HANDLE, 0.66, 0.68, 0.045, 0.84, 0.86, 0.05) } end },
	{ "_pickaxe$", function(m: number) return { handle(), line(m, 0.12, 0.52, 0.02, 0.24, 0.27, 0.065), line(m, 0.24, 0.27, 0.065, 0.36, 0.17, 0.065), line(m, 0.36, 0.17, 0.065, 0.66, 0.12, 0.02) } end },
	{ "_axe$", function(m: number) return { handle(), poly(m, 0.03, 0.3, 0.2, 0.42, 0.36, 0.3, 0.6, 0.1, 0.42, 0.12, 0.22) } end },
	{ "_shovel$", function(m: number) return { line(HANDLE, 0.82, 0.86, 0.045, 0.4, 0.4, 0.04), poly(m, 0.05, 0.16, 0.16, 0.36, 0.2, 0.46, 0.34, 0.36, 0.46, 0.2, 0.36) } end },
	{ "_hoe$", function(m: number) return { handle(), line(m, 0.36, 0.26, 0.05, 0.14, 0.4, 0.05), line(m, 0.36, 0.26, 0.05, 0.42, 0.24, 0.05) } end },
	{ "_spear$", function(m: number) return { line(HANDLE, 0.88, 0.9, 0.035, 0.32, 0.32, 0.035), poly(m, 0.015, 0.1, 0.1, 0.36, 0.2, 0.36, 0.36, 0.2, 0.36) } end },
	{ "_helmet$", function(m: number) return { poly(m, 0.05, 0.22, 0.7, 0.22, 0.42, 0.36, 0.26, 0.64, 0.26, 0.78, 0.42, 0.78, 0.7, 0.62, 0.7, 0.62, 0.56, 0.38, 0.56, 0.38, 0.7), line(tone(m, 0.78), 0.5, 0.24, 0.03, 0.5, 0.5, 0.03) } end },
	{ "_chestplate$", function(m: number) return { poly(m, 0.04, 0.14, 0.24, 0.36, 0.18, 0.42, 0.28, 0.58, 0.28, 0.64, 0.18, 0.86, 0.24, 0.84, 0.48, 0.72, 0.48, 0.7, 0.82, 0.3, 0.82, 0.28, 0.48, 0.16, 0.48), line(tone(m, 0.78), 0.34, 0.58, 0.018, 0.66, 0.58, 0.018) } end },
	{ "_leggings$", function(m: number) return { poly(m, 0.04, 0.26, 0.18, 0.74, 0.18, 0.78, 0.84, 0.6, 0.84, 0.52, 0.44, 0.48, 0.44, 0.4, 0.84, 0.22, 0.84), line(tone(m, 0.78), 0.26, 0.28, 0.02, 0.74, 0.28, 0.02) } end },
	{ "_boots$", function(m: number) return { poly(m, 0.035, 0.2, 0.3, 0.4, 0.3, 0.4, 0.74, 0.1, 0.74, 0.12, 0.6, 0.2, 0.56), poly(m, 0.035, 0.6, 0.3, 0.8, 0.3, 0.8, 0.56, 0.88, 0.6, 0.9, 0.74, 0.6, 0.74) } end },
	{ "_ingot$", function(m: number) return { poly(tone(m, 0.85), 0.03, 0.12, 0.62, 0.3, 0.36, 0.88, 0.36, 0.8, 0.64, 0.7, 0.72, 0.14, 0.72), poly(m, 0.02, 0.3, 0.36, 0.88, 0.36, 0.72, 0.56, 0.14, 0.56) } end },
	{ "copper_torch", function() return { line(HANDLE, 0.5, 0.42, 0.05, 0.5, 0.86, 0.05), disc(0x7FD694, 0.5, 0.28, 0.12, 0.16), disc(0xEFFFE8, 0.5, 0.32, 0.055, 0.08) } end },
	{ "_map$", function() return { poly(0xE7D9B4, 0.02, 0.16, 0.24, 0.84, 0.16, 0.84, 0.78, 0.16, 0.84), line(0x9C8A60, 0.28, 0.64, 0.014, 0.46, 0.44, 0.014), line(0x9C8A60, 0.46, 0.44, 0.014, 0.6, 0.52, 0.014), line(0xB7352E, 0.62, 0.34, 0.02, 0.74, 0.44, 0.02), line(0xB7352E, 0.74, 0.34, 0.02, 0.62, 0.44, 0.02) } end },
	{ "_nugget$", function(m: number) return { poly(m, 0.05, 0.36, 0.42, 0.54, 0.34, 0.68, 0.5, 0.6, 0.64, 0.4, 0.62) } end },
	{ "^raw_%a+$", function(m: number) return { poly(m, 0.05, 0.24, 0.42, 0.46, 0.22, 0.74, 0.34, 0.8, 0.6, 0.56, 0.78, 0.26, 0.68), disc(tone(m, 0.75), 0.6, 0.56, 0.08), disc(tone(m, 1.2), 0.4, 0.42, 0.06) } end },
	{ "_horse_armor$", function(m: number) return { poly(m, 0.04, 0.16, 0.34, 0.34, 0.24, 0.44, 0.4, 0.8, 0.36, 0.86, 0.56, 0.72, 0.74, 0.6, 0.6, 0.36, 0.62, 0.22, 0.52), disc(tone(m, 0.7), 0.3, 0.38, 0.03) } end },
	{ "_nautilus_armor$", function(m: number) return { poly(m, 0.05, 0.2, 0.4, 0.5, 0.24, 0.8, 0.4, 0.74, 0.7, 0.3, 0.72), ring(tone(m, 0.75), 0.52, 0.5, 0.12, 0.025) } end },
	{ "_harness$", function(m: number) return { ring(m, 0.5, 0.5, 0.26, 0.07), line(0xD8DCE0, 0.5, 0.74, 0.035, 0.5, 0.86, 0.035) } end },
	{ "_bundle$", function(m: number) return { disc(m, 0.5, 0.6, 0.29, 0.26), poly(m, 0.03, 0.36, 0.2, 0.64, 0.2, 0.56, 0.36, 0.44, 0.36), line(0xE8C15A, 0.4, 0.36, 0.025, 0.6, 0.36, 0.025) } end },
	{ "_sign$", function(m: number) return { line(tone(m, 0.7), 0.5, 0.6, 0.035, 0.5, 0.88, 0.035), poly(m, 0.02, 0.14, 0.2, 0.86, 0.2, 0.86, 0.6, 0.14, 0.6), line(tone(m, 0.65), 0.28, 0.34, 0.012, 0.72, 0.34, 0.012), line(tone(m, 0.65), 0.28, 0.46, 0.012, 0.6, 0.46, 0.012) } end },
	{ "_door$", function(m: number) return { poly(m, 0.02, 0.3, 0.1, 0.7, 0.1, 0.7, 0.9, 0.3, 0.9), poly(tone(m, 0.72), 0.01, 0.39, 0.19, 0.61, 0.19, 0.61, 0.44, 0.39, 0.44), poly(tone(m, 0.86), 0.01, 0.39, 0.54, 0.61, 0.54, 0.61, 0.8, 0.39, 0.8), disc(0xE8C15A, 0.65, 0.5, 0.025) } end },
	{ "_banner$", function(m: number) return { line(HANDLE, 0.26, 0.12, 0.025, 0.74, 0.12, 0.025), poly(m, 0.01, 0.3, 0.14, 0.7, 0.14, 0.7, 0.84, 0.5, 0.72, 0.3, 0.84) } end },
	{ "_banner_pattern$", function() return { poly(0xE7D9B4, 0.02, 0.24, 0.16, 0.76, 0.16, 0.76, 0.84, 0.24, 0.84), disc(0x4B5259, 0.5, 0.48, 0.13), disc(0xE7D9B4, 0.5, 0.48, 0.07) } end },
	{ "_smithing_template$", function(m: number) return { poly(m, 0.03, 0.24, 0.16, 0.76, 0.16, 0.84, 0.5, 0.76, 0.84, 0.24, 0.84, 0.16, 0.5), poly(tone(m, 1.3), 0.01, 0.5, 0.32, 0.64, 0.5, 0.5, 0.68, 0.36, 0.5) } end },
	{ "_pottery_sherd$", function() return { poly(0xA8593A, 0.03, 0.24, 0.24, 0.72, 0.2, 0.8, 0.6, 0.52, 0.8, 0.22, 0.64), ring(0x7A3E28, 0.48, 0.46, 0.1, 0.02) } end },
	{ "minecart$", function() return { disc(0x4B5259, 0.3, 0.78, 0.09), disc(0x4B5259, 0.7, 0.78, 0.09), poly(0x9BA1AA, 0.03, 0.12, 0.36, 0.88, 0.36, 0.78, 0.72, 0.22, 0.72), line(0x767C86, 0.14, 0.38, 0.03, 0.86, 0.38, 0.03) } end },
	{ "_head$", function(m: number) return { poly(m, 0.05, 0.22, 0.24, 0.78, 0.24, 0.78, 0.78, 0.22, 0.78), disc(0x24262C, 0.38, 0.5, 0.05), disc(0x24262C, 0.62, 0.5, 0.05) } end },
	{ "_skull$", function() return { disc(0xE6E3DA, 0.5, 0.44, 0.29, 0.27), poly(0xE6E3DA, 0.03, 0.36, 0.6, 0.64, 0.6, 0.62, 0.8, 0.38, 0.8), disc(0x33343C, 0.39, 0.46, 0.07), disc(0x33343C, 0.61, 0.46, 0.07) } end },
	{ "_shulker_box$", function(m: number) return { poly(tone(m, 0.85), 0.04, 0.18, 0.5, 0.82, 0.5, 0.82, 0.8, 0.18, 0.8), poly(m, 0.04, 0.18, 0.22, 0.82, 0.22, 0.82, 0.48, 0.18, 0.48) } end },
	{ "_button$", function(m: number) return { poly(m, 0.03, 0.34, 0.42, 0.66, 0.42, 0.66, 0.6, 0.34, 0.6) } end },
	{ "_pressure_plate$", function(m: number) return { poly(m, 0.02, 0.16, 0.56, 0.84, 0.56, 0.78, 0.68, 0.22, 0.68) } end },
	{ "torch$", function(m: number) return { line(HANDLE, 0.5, 0.42, 0.05, 0.5, 0.86, 0.05), disc(if m == 0xD62E24 then 0xF0483A elseif m == 0x33918B then 0x4FC7D8 else 0xFFB13C, 0.5, 0.28, 0.12, 0.16), disc(0xFFF0B0, 0.5, 0.32, 0.055, 0.08) } end },
	{ "_bucket$", function(m: number) return { poly(0xC3C9D1, 0.03, 0.18, 0.32, 0.82, 0.32, 0.7, 0.82, 0.3, 0.82), disc(m, 0.5, 0.32, 0.29, 0.09), ring(0x8D949E, 0.5, 0.32, 0.3, 0.012) } end },
	{ "_dye$", function(m: number) return { disc(m, 0.5, 0.64, 0.3, 0.17), disc(tone(m, 1.12), 0.46, 0.52, 0.17, 0.15), disc(m, 0.76, 0.42, 0.045) } end },
	{ "_seeds$", function(m: number) return { disc(m, 0.34, 0.4, 0.09, 0.12), disc(tone(m, 0.9), 0.6, 0.32, 0.09, 0.12), disc(tone(m, 1.1), 0.52, 0.64, 0.09, 0.12), disc(m, 0.74, 0.6, 0.08, 0.11) } end },
	{ "_spawn_egg$", function(m: number) return { disc(m, 0.5, 0.54, 0.27, 0.34), disc(tone(m, 0.65), 0.4, 0.42, 0.06), disc(tone(m, 0.65), 0.6, 0.6, 0.075), disc(tone(m, 0.65), 0.42, 0.72, 0.05) } end },
	{ "_cushion$", function(m: number) return { poly(m, 0.09, 0.24, 0.42, 0.76, 0.42, 0.74, 0.66, 0.26, 0.66), disc(tone(m, 0.72), 0.5, 0.52, 0.035) } end },
	{ "_raft$", function(m: number) return { line(tone(m, 0.75), 0.36, 0.2, 0.025, 0.66, 0.6, 0.035), line(m, 0.12, 0.56, 0.05, 0.88, 0.56, 0.05), line(tone(m, 0.88), 0.12, 0.7, 0.05, 0.88, 0.7, 0.05) } end },
	{ "_egg$", function(m: number) return { disc(m, 0.5, 0.54, 0.25, 0.32), disc(tone(m, 1.5), 0.42, 0.42, 0.05, 0.08) } end },
	{ "_boat$", function(m: number) return { poly(m, 0.03, 0.08, 0.44, 0.92, 0.44, 0.76, 0.72, 0.24, 0.72), line(tone(m, 0.75), 0.3, 0.26, 0.025, 0.62, 0.64, 0.035) } end },
	{ "music_disc", function(m: number) return { disc(0x2B2D38, 0.5, 0.5, 0.36), disc(m, 0.5, 0.5, 0.13), disc(0xEDEFF2, 0.5, 0.5, 0.03) } end },
	{ "potion$", function(m: number) return { disc(m, 0.5, 0.62, 0.26), poly(0xDCEAF2, 0.02, 0.42, 0.22, 0.58, 0.22, 0.58, 0.42, 0.42, 0.42), line(0xA67C4C, 0.44, 0.16, 0.04, 0.56, 0.16, 0.04), disc(tone(m, 1.35), 0.41, 0.54, 0.05) } end },
}
local function flatMeat(c: number, bone: boolean?): { Shape }
	local out = { disc(c, 0.46, 0.44, 0.31, 0.25), disc(tone(c, 1.3), 0.43, 0.42, 0.13, 0.09) }
	if bone then table.insert(out, 1, line(0xF1EBDC, 0.6, 0.6, 0.05, 0.84, 0.82, 0.06)) end
	return out
end
local function fish(c: number): { Shape } return { poly(tone(c, 0.85), 0.02, 0.7, 0.5, 0.92, 0.32, 0.9, 0.7), disc(c, 0.44, 0.5, 0.34, 0.19), disc(0x24262C, 0.24, 0.45, 0.03) } end
local function round(c: number, r: number?): { Shape } return { disc(c, 0.5, 0.5, r or 0.3), disc(tone(c, 1.35), 0.4, 0.38, 0.07) } end
local function dust(c: number): { Shape } return { disc(c, 0.5, 0.64, 0.3, 0.17), disc(tone(c, 1.15), 0.46, 0.52, 0.17, 0.14), disc(c, 0.76, 0.42, 0.04) } end
local function bowl(c: number): { Shape } return { poly(0x8A6440, 0.03, 0.14, 0.48, 0.86, 0.48, 0.7, 0.8, 0.3, 0.8), disc(c, 0.5, 0.47, 0.34, 0.12) } end
local function rod(c: number): { Shape } return { line(c, 0.24, 0.2, 0.05, 0.78, 0.82, 0.05), line(tone(c, 1.4), 0.34, 0.32, 0.012, 0.68, 0.71, 0.012) } end
local function shard(c: number): { Shape } return { poly(c, 0.02, 0.62, 0.12, 0.76, 0.34, 0.5, 0.86, 0.3, 0.7), poly(tone(c, 1.3), 0.005, 0.6, 0.2, 0.64, 0.36, 0.46, 0.7, 0.4, 0.62) } end
local function eye(c: number, dot: number): { Shape } return { disc(c, 0.5, 0.5, 0.3), disc(dot, 0.5, 0.5, 0.1, 0.17), disc(0xFFFFFF, 0.4, 0.36, 0.05) } end
local function bush(c: number): { Shape } return { line(0x5F9C3A, 0.5, 0.14, 0.025, 0.5, 0.4, 0.025), disc(c, 0.36, 0.54, 0.14), disc(c, 0.63, 0.5, 0.14), disc(tone(c, 0.9), 0.5, 0.72, 0.14) } end
local function paperMap(c: number): { Shape } return { poly(0xE7D9B4, 0.02, 0.16, 0.24, 0.84, 0.16, 0.84, 0.78, 0.16, 0.84), poly(c, 0.03, 0.3, 0.38, 0.56, 0.32, 0.66, 0.54, 0.4, 0.66), line(0xB7352E, 0.62, 0.66, 0.015, 0.72, 0.58, 0.015) } end
local ONE: { [string]: () -> { Shape } } = {
	gunpowder = function() return dust(0x767C86) end, sugar = function() return dust(0xF4F6F8) end, glowstone_dust = function() return dust(0xF2CC78) end, blaze_powder = function() return dust(0xF5A52C) end, bone_meal = function() return dust(0xEDEBE0) end,
	mushroom_stew = function() return bowl(0xC79A72) end, rabbit_stew = function() return bowl(0xC97D42) end, beetroot_soup = function() return bowl(0xA83A48) end, suspicious_stew = function() return bowl(0x8DB453) end, bowl = function() return bowl(0x6B4A30) end,
	blaze_rod = function() return rod(0xF5B53C) end, breeze_rod = function() return rod(0xA9B8E8) end, end_rod = function() return rod(0xF3EEE8) end,
	amethyst_shard = function() return shard(0x9D6FD8) end, echo_shard = function() return shard(0x1C5562) end, prismarine_shard = function() return shard(0x66A79B) end, disc_fragment_5 = function() return shard(0x2A6470) end,
	quartz = function() return shard(0xEFE8DF) end, prismarine_crystals = function() return { disc(0xBFE6DE, 0.36, 0.4, 0.09), disc(0x9FD6CC, 0.62, 0.36, 0.08), disc(0xBFE6DE, 0.56, 0.64, 0.11) } end,
	ender_eye = function() return eye(0x5BB58A, 0x173F3A) end, spider_eye = function() return eye(0xB02E3E, 0x3C0D16) end, fermented_spider_eye = function() return eye(0x9A6A52, 0x3C1F1A) end, magma_cream = function() return round(0xE08A3A) end,
	fire_charge = function() return round(0xD9622B) end, wind_charge = function() return round(0xB9C8F0) end, clay_ball = function() return round(0xA3AABB) end, heart_of_the_sea = function() return eye(0x2F6FC4, 0x9FE0F0) end, resin_clump = function() return round(0xF07F2E, 0.22) end,
	sweet_berries = function() return bush(0xD03A48) end, glow_berries = function() return bush(0xF5A93C) end, chorus_fruit = function() return round(0xA477A8) end, popped_chorus_fruit = function() return round(0xC9A2CB) end,
	potato = function() return { disc(0xD3A85C, 0.5, 0.52, 0.31, 0.22), disc(0xA8803E, 0.38, 0.48, 0.02), disc(0xA8803E, 0.6, 0.58, 0.02), disc(0xA8803E, 0.58, 0.42, 0.02) } end, baked_potato = function() return { disc(0xB9803F, 0.5, 0.52, 0.31, 0.22), line(0xF6E3A0, 0.36, 0.5, 0.035, 0.64, 0.5, 0.035) } end,
	poisonous_potato = function() return { disc(0xB7B65C, 0.5, 0.52, 0.31, 0.22), disc(0x6E8A36, 0.4, 0.5, 0.05), disc(0x6E8A36, 0.62, 0.56, 0.04) } end,
	golden_carrot = function() return { line(0x6BAE50, 0.66, 0.34, 0.03, 0.82, 0.14, 0.05), line(0x6BAE50, 0.66, 0.34, 0.03, 0.88, 0.3, 0.045), line(0xF5C84A, 0.62, 0.38, 0.12, 0.2, 0.82, 0.03) } end,
	beetroot = function() return { line(0x6BAE50, 0.5, 0.4, 0.03, 0.62, 0.12, 0.05), line(0x6BAE50, 0.5, 0.4, 0.03, 0.4, 0.14, 0.05), disc(0xA83A48, 0.5, 0.58, 0.23, 0.22), line(0xA83A48, 0.5, 0.76, 0.04, 0.5, 0.9, 0.01) } end,
	melon_slice = function() return { poly(0x5C9A43, 0.04, 0.12, 0.38, 0.88, 0.38, 0.72, 0.7, 0.28, 0.7), poly(0xE4524C, 0.02, 0.2, 0.34, 0.8, 0.34, 0.68, 0.6, 0.32, 0.6), disc(0x33262A, 0.42, 0.44, 0.02), disc(0x33262A, 0.58, 0.44, 0.02), disc(0x33262A, 0.5, 0.54, 0.02) } end,
	glistering_melon_slice = function() return { poly(0xC79A34, 0.04, 0.12, 0.38, 0.88, 0.38, 0.72, 0.7, 0.28, 0.7), poly(0xF08A5A, 0.02, 0.2, 0.34, 0.8, 0.34, 0.68, 0.6, 0.32, 0.6), disc(0xF5C84A, 0.42, 0.44, 0.03), disc(0xF5C84A, 0.6, 0.5, 0.03) } end,
	cookie = function() return { disc(0xC98F50, 0.5, 0.5, 0.3), disc(0x5B3A24, 0.4, 0.4, 0.045), disc(0x5B3A24, 0.6, 0.46, 0.045), disc(0x5B3A24, 0.46, 0.62, 0.045) } end,
	pumpkin_pie = function() return { poly(0xC98F50, 0.03, 0.14, 0.46, 0.86, 0.46, 0.74, 0.72, 0.26, 0.72), disc(0xE88A2A, 0.5, 0.44, 0.35, 0.14), disc(0xFBF3EC, 0.5, 0.4, 0.08, 0.05) } end,
	cake = function() return { poly(0xD9A05C, 0.03, 0.14, 0.42, 0.86, 0.42, 0.84, 0.78, 0.16, 0.78), poly(0xFBF3EC, 0.04, 0.14, 0.34, 0.86, 0.34, 0.86, 0.48, 0.14, 0.48), disc(0xD03A48, 0.5, 0.26, 0.06) } end,
	dried_kelp = function() return { poly(0x3D4A33, 0.03, 0.26, 0.2, 0.74, 0.2, 0.74, 0.8, 0.26, 0.8), line(0x5B6B4B, 0.36, 0.34, 0.012, 0.36, 0.68, 0.012), line(0x5B6B4B, 0.54, 0.3, 0.012, 0.54, 0.62, 0.012) } end,
	mutton = function() return flatMeat(0xCF5A4A, true) end, cooked_mutton = function() return flatMeat(0x8E5636, true) end, rabbit = function() return flatMeat(0xEDB9A4) end, cooked_rabbit = function() return flatMeat(0xBE7E48) end,
	rotten_flesh = function() return flatMeat(0x9A5C3A) end, rabbit_foot = function() return { line(0xD3AC7E, 0.36, 0.2, 0.09, 0.44, 0.6, 0.1), line(0xD3AC7E, 0.44, 0.7, 0.1, 0.7, 0.74, 0.09) } end, rabbit_hide = function() return { poly(0xC39A6A, 0.05, 0.28, 0.3, 0.5, 0.36, 0.72, 0.3, 0.68, 0.72, 0.5, 0.66, 0.32, 0.72) } end,
	cooked_cod = function() return fish(0xD9B98A) end, cooked_salmon = function() return fish(0xE08A52) end, tropical_fish = function() return fish(0xF28A2C) end, pufferfish = function() return { disc(0xE9C23C, 0.5, 0.52, 0.29), disc(0xF4EBC4, 0.5, 0.66, 0.18, 0.1), disc(0x24262C, 0.38, 0.44, 0.035), disc(0x24262C, 0.62, 0.44, 0.035) } end,
	enchanted_golden_apple = function() return { disc(0xF5C84A, 0.39, 0.58, 0.23, 0.26), disc(0xF5C84A, 0.6, 0.58, 0.23, 0.26), line(0x6F4A2A, 0.5, 0.36, 0.022, 0.54, 0.18, 0.025), disc(0xB882FF, 0.66, 0.24, 0.1, 0.05), disc(0xB882FF, 0.36, 0.52, 0.05) } end,
	crossbow = function() return { line(0xE6E3DA, 0.14, 0.42, 0.012, 0.5, 0.56, 0.012), line(0xE6E3DA, 0.86, 0.42, 0.012, 0.5, 0.56, 0.012), line(HANDLE, 0.5, 0.2, 0.045, 0.5, 0.86, 0.05), line(0x9BA1AA, 0.14, 0.42, 0.035, 0.5, 0.24, 0.045), line(0x9BA1AA, 0.86, 0.42, 0.035, 0.5, 0.24, 0.045) } end,
	trident = function() return { line(0x4FA99B, 0.86, 0.88, 0.035, 0.4, 0.4, 0.035), line(0x7FD6C6, 0.2, 0.52, 0.03, 0.52, 0.22, 0.03), line(0x7FD6C6, 0.36, 0.38, 0.035, 0.14, 0.14, 0.015), line(0x7FD6C6, 0.2, 0.52, 0.03, 0.12, 0.34, 0.012), line(0x7FD6C6, 0.52, 0.22, 0.03, 0.34, 0.12, 0.012) } end,
	mace = function() return { line(0x5C6069, 0.84, 0.86, 0.045, 0.44, 0.44, 0.04), poly(0x767C86, 0.05, 0.16, 0.3, 0.32, 0.14, 0.54, 0.34, 0.36, 0.52) } end,
	fishing_rod = function() return { line(0xE6E3DA, 0.2, 0.2, 0.008, 0.24, 0.72, 0.008), line(HANDLE, 0.84, 0.84, 0.045, 0.2, 0.18, 0.018), ring(0x9BA1AA, 0.24, 0.76, 0.045, 0.012) } end,
	carrot_on_a_stick = function() return { line(0xE6E3DA, 0.2, 0.2, 0.008, 0.24, 0.6, 0.008), line(HANDLE, 0.84, 0.84, 0.045, 0.2, 0.18, 0.018), line(0xEE8A2C, 0.24, 0.62, 0.06, 0.24, 0.84, 0.015) } end,
	warped_fungus_on_a_stick = function() return { line(0xE6E3DA, 0.2, 0.2, 0.008, 0.24, 0.6, 0.008), line(HANDLE, 0.84, 0.84, 0.045, 0.2, 0.18, 0.018), disc(0x33918B, 0.24, 0.68, 0.11, 0.08) } end,
	flint_and_steel = function() return { ring(0xB9BFC7, 0.36, 0.36, 0.15, 0.045), poly(0x43464E, 0.03, 0.56, 0.5, 0.8, 0.58, 0.72, 0.82, 0.52, 0.76), disc(0xFFB13C, 0.62, 0.32, 0.04) } end,
	brush = function() return { line(HANDLE, 0.8, 0.84, 0.05, 0.5, 0.52, 0.045), line(0xD97B53, 0.5, 0.52, 0.06, 0.42, 0.44, 0.06), line(0xEDE0C4, 0.4, 0.42, 0.075, 0.24, 0.24, 0.05) } end,
	spyglass = function() return { line(0xD97B53, 0.78, 0.8, 0.06, 0.56, 0.58, 0.06), line(0xF5C84A, 0.54, 0.56, 0.08, 0.26, 0.26, 0.09), disc(0xA9D5F0, 0.23, 0.23, 0.05) } end,
	compass = function() return { disc(0x9BA1AA, 0.5, 0.5, 0.33), disc(0xF1F3F2, 0.5, 0.5, 0.25), poly(0xD62E24, 0.005, 0.5, 0.28, 0.56, 0.5, 0.44, 0.5), poly(0x4B5259, 0.005, 0.5, 0.72, 0.56, 0.5, 0.44, 0.5) } end,
	recovery_compass = function() return { disc(0x2A4C58, 0.5, 0.5, 0.33), disc(0x15333E, 0.5, 0.5, 0.25), poly(0x6FE0E8, 0.005, 0.5, 0.28, 0.56, 0.5, 0.5, 0.72, 0.44, 0.5) } end,
	clock = function() return { disc(0xF5C84A, 0.5, 0.5, 0.33), disc(0x3F63A8, 0.5, 0.5, 0.25), line(0xF1F3F2, 0.5, 0.5, 0.018, 0.5, 0.33, 0.018), line(0xF1F3F2, 0.5, 0.5, 0.018, 0.62, 0.56, 0.018) } end,
	map = function() return paperMap(0xE7D9B4) end, filled_map = function() return paperMap(0x79BC5B) end, name_tag = function() return { poly(0xE7D9B4, 0.03, 0.16, 0.5, 0.34, 0.28, 0.84, 0.28, 0.84, 0.72, 0.34, 0.72), ring(0x8A6440, 0.32, 0.5, 0.05, 0.015), line(0x8F8064, 0.48, 0.5, 0.014, 0.74, 0.5, 0.014) } end,
	lead = function() return { ring(0xA8623A, 0.42, 0.44, 0.2, 0.035), line(0xA8623A, 0.56, 0.58, 0.035, 0.84, 0.84, 0.035) } end, saddle = function() return { poly(0xA8623A, 0.05, 0.16, 0.34, 0.4, 0.4, 0.62, 0.38, 0.84, 0.26, 0.76, 0.6, 0.3, 0.62), line(0x7E4526, 0.42, 0.6, 0.02, 0.42, 0.8, 0.02), ring(0xC3C9D1, 0.42, 0.84, 0.05, 0.02) } end,
	elytra = function() return { poly(0x8E88A8, 0.03, 0.46, 0.2, 0.46, 0.5, 0.26, 0.84, 0.12, 0.4, 0.24, 0.2), poly(0x8E88A8, 0.03, 0.54, 0.2, 0.54, 0.5, 0.74, 0.84, 0.88, 0.4, 0.76, 0.2) } end,
	totem_of_undying = function() return { disc(0xF5D25A, 0.5, 0.3, 0.17, 0.17), poly(0xF5C84A, 0.03, 0.2, 0.46, 0.8, 0.46, 0.66, 0.56, 0.6, 0.84, 0.4, 0.84, 0.34, 0.56), disc(0x38CE70, 0.44, 0.3, 0.03), disc(0x38CE70, 0.56, 0.3, 0.03) } end,
	nether_star = function() return { poly(0xF3F6E8, 0.01, 0.5, 0.1, 0.58, 0.42, 0.9, 0.5, 0.58, 0.58, 0.5, 0.9, 0.42, 0.58, 0.1, 0.5, 0.42, 0.42), disc(0xC9E8F5, 0.5, 0.5, 0.08) } end,
	end_crystal = function() return { poly(0x767C86, 0.02, 0.26, 0.7, 0.74, 0.7, 0.8, 0.84, 0.2, 0.84), poly(0xE9A8EE, 0.02, 0.5, 0.14, 0.72, 0.4, 0.5, 0.66, 0.28, 0.4), disc(0xF7E6FA, 0.5, 0.4, 0.07) } end,
	experience_bottle = function() return { disc(0xB8E04A, 0.5, 0.62, 0.26), poly(0xDCEAF2, 0.02, 0.42, 0.22, 0.58, 0.22, 0.58, 0.42, 0.42, 0.42), line(0xA67C4C, 0.44, 0.16, 0.04, 0.56, 0.16, 0.04), disc(0xF4FFC0, 0.42, 0.56, 0.05) } end,
	glass_bottle = function() return { disc(0xDCEAF2, 0.5, 0.62, 0.26), poly(0xDCEAF2, 0.02, 0.42, 0.22, 0.58, 0.22, 0.58, 0.42, 0.42, 0.42), disc(0x8FA9B8, 0.5, 0.64, 0.18) } end, honey_bottle = function() return { poly(0xF3A62C, 0.06, 0.32, 0.42, 0.68, 0.42, 0.68, 0.8, 0.32, 0.8), poly(0xDCEAF2, 0.03, 0.38, 0.22, 0.62, 0.22, 0.62, 0.32, 0.38, 0.32) } end, dragon_breath = function() return { disc(0xD66ACB, 0.5, 0.62, 0.26), poly(0xDCEAF2, 0.02, 0.42, 0.22, 0.58, 0.22, 0.58, 0.42, 0.42, 0.42) } end, ominous_bottle = function() return { disc(0x2F5A5F, 0.5, 0.62, 0.26), poly(0xDCEAF2, 0.02, 0.42, 0.22, 0.58, 0.22, 0.58, 0.42, 0.42, 0.42) } end,
	firework_rocket = function() return { line(HANDLE, 0.5, 0.6, 0.02, 0.5, 0.9, 0.02), poly(0xD64B3A, 0.02, 0.4, 0.34, 0.6, 0.34, 0.6, 0.66, 0.4, 0.66), poly(0xF1F3F2, 0.02, 0.5, 0.12, 0.64, 0.33, 0.36, 0.33) } end, firework_star = function() return round(0x767C86, 0.24) end,
	shulker_shell = function() return { poly(0x9A6FA0, 0.05, 0.2, 0.68, 0.3, 0.32, 0.7, 0.32, 0.8, 0.68), line(0x7C5682, 0.3, 0.5, 0.02, 0.7, 0.5, 0.02) } end, honeycomb = function() return { poly(0xE99B2F, 0.03, 0.5, 0.18, 0.76, 0.34, 0.76, 0.66, 0.5, 0.82, 0.24, 0.66, 0.24, 0.34), poly(0xF7C469, 0.02, 0.5, 0.34, 0.62, 0.42, 0.62, 0.58, 0.5, 0.66, 0.38, 0.58, 0.38, 0.42) } end,
	ink_sac = function() return { disc(0x2E3140, 0.5, 0.58, 0.24, 0.26), poly(0x2E3140, 0.03, 0.42, 0.18, 0.58, 0.18, 0.56, 0.4, 0.44, 0.4) } end, glow_ink_sac = function() return { disc(0x2FA59A, 0.5, 0.58, 0.24, 0.26), poly(0x2FA59A, 0.03, 0.42, 0.18, 0.58, 0.18, 0.56, 0.4, 0.44, 0.4) } end,
	phantom_membrane = function() return { poly(0xD3CDB8, 0.03, 0.16, 0.36, 0.5, 0.24, 0.84, 0.36, 0.66, 0.5, 0.6, 0.76, 0.5, 0.58, 0.4, 0.76, 0.34, 0.5) } end, turtle_scute = function() return { poly(0x4FB05A, 0.05, 0.32, 0.28, 0.68, 0.28, 0.78, 0.54, 0.5, 0.76, 0.22, 0.54) } end, armadillo_scute = function() return { poly(0xB9796B, 0.05, 0.32, 0.28, 0.68, 0.28, 0.78, 0.54, 0.5, 0.76, 0.22, 0.54) } end,
	nautilus_shell = function() return { disc(0xE5D9C6, 0.5, 0.52, 0.3), ring(0xB9836A, 0.5, 0.52, 0.18, 0.025), ring(0xB9836A, 0.54, 0.5, 0.07, 0.02) } end, ghast_tear = function() return { disc(0xDDEEF2, 0.5, 0.6, 0.2), poly(0xDDEEF2, 0.02, 0.5, 0.16, 0.66, 0.52, 0.34, 0.52) } end,
	goat_horn = function() return { line(0xD8D2C4, 0.24, 0.26, 0.03, 0.34, 0.6, 0.08), line(0xD8D2C4, 0.34, 0.6, 0.08, 0.72, 0.68, 0.13) } end, trial_key = function() return { ring(0xD97B53, 0.34, 0.34, 0.13, 0.045), line(0xD97B53, 0.44, 0.44, 0.035, 0.8, 0.8, 0.035), line(0xD97B53, 0.7, 0.7, 0.03, 0.8, 0.6, 0.03) } end, ominous_trial_key = function() return { ring(0x4FA0A8, 0.34, 0.34, 0.13, 0.045), line(0x4FA0A8, 0.44, 0.44, 0.035, 0.8, 0.8, 0.035), line(0x4FA0A8, 0.7, 0.7, 0.03, 0.8, 0.6, 0.03) } end,
	item_frame = function() return { poly(HANDLE, 0.03, 0.18, 0.18, 0.82, 0.18, 0.82, 0.82, 0.18, 0.82), poly(0xC79C63, 0.01, 0.28, 0.28, 0.72, 0.28, 0.72, 0.72, 0.28, 0.72) } end, glow_item_frame = function() return { poly(0x5FB89C, 0.03, 0.18, 0.18, 0.82, 0.18, 0.82, 0.82, 0.18, 0.82), poly(0xC79C63, 0.01, 0.28, 0.28, 0.72, 0.28, 0.72, 0.72, 0.28, 0.72) } end,
	painting = function() return { poly(HANDLE, 0.03, 0.14, 0.24, 0.86, 0.24, 0.86, 0.76, 0.14, 0.76), poly(0x9CC7F2, 0.005, 0.22, 0.31, 0.78, 0.31, 0.78, 0.69, 0.22, 0.69), poly(0x79BC5B, 0.005, 0.22, 0.6, 0.44, 0.46, 0.78, 0.58, 0.78, 0.69, 0.22, 0.69), disc(0xF7CB3C, 0.66, 0.41, 0.045) } end,
	armor_stand = function() return { line(HANDLE, 0.5, 0.2, 0.035, 0.5, 0.78, 0.035), line(HANDLE, 0.26, 0.36, 0.035, 0.74, 0.36, 0.035), disc(0xC79C63, 0.5, 0.18, 0.08), line(0x8C9096, 0.26, 0.84, 0.05, 0.74, 0.84, 0.05) } end,
	enchanted_book = function() return { poly(0x7A519C, 0.03, 0.2, 0.2, 0.74, 0.16, 0.8, 0.78, 0.26, 0.84), poly(0xF3EEDD, 0.005, 0.28, 0.76, 0.74, 0.71, 0.75, 0.77, 0.3, 0.81), disc(0xF5C84A, 0.5, 0.44, 0.09) } end, writable_book = function() return { poly(0x9A4B35, 0.03, 0.2, 0.2, 0.74, 0.16, 0.8, 0.78, 0.26, 0.84), line(0xF1F3F2, 0.86, 0.14, 0.035, 0.52, 0.56, 0.012) } end, written_book = function() return { poly(0x3F63A8, 0.03, 0.2, 0.2, 0.74, 0.16, 0.8, 0.78, 0.26, 0.84), poly(0xF3EEDD, 0.005, 0.28, 0.76, 0.74, 0.71, 0.75, 0.77, 0.3, 0.81), line(0xF1F3F2, 0.36, 0.36, 0.02, 0.64, 0.34, 0.02) } end,
	netherite_scrap = function() return { poly(0x6B4B40, 0.04, 0.2, 0.4, 0.44, 0.24, 0.6, 0.38, 0.82, 0.36, 0.7, 0.68, 0.44, 0.62, 0.28, 0.76) } end, charcoal = function() return { poly(0x4A3F39, 0.05, 0.24, 0.46, 0.44, 0.24, 0.72, 0.32, 0.8, 0.58, 0.54, 0.78, 0.28, 0.66), poly(0x75655B, 0.01, 0.42, 0.36, 0.56, 0.34, 0.5, 0.48) } end,
	lapis_lazuli = function() return { poly(0x315BC6, 0.06, 0.28, 0.44, 0.5, 0.26, 0.74, 0.42, 0.68, 0.7, 0.36, 0.72), disc(0x7FA0EC, 0.44, 0.44, 0.06), disc(0xE8C15A, 0.58, 0.58, 0.025) } end,
	cocoa_beans = function() return { disc(0x8A5230, 0.36, 0.42, 0.13, 0.17), disc(0x8A5230, 0.64, 0.4, 0.13, 0.17), disc(0x9E6238, 0.5, 0.66, 0.13, 0.17) } end, pitcher_pod = function() return round(0x6E8ED6, 0.22) end, debug_stick = function() return rod(0xB882FF) end,
	knowledge_book = function() return { poly(0x4F8F57, 0.03, 0.2, 0.2, 0.74, 0.16, 0.8, 0.78, 0.26, 0.84), poly(0xF3EEDD, 0.005, 0.28, 0.76, 0.74, 0.71, 0.75, 0.77, 0.3, 0.81) } end,
	brick = function() return { poly(0xA8593A, 0.03, 0.14, 0.44, 0.7, 0.32, 0.86, 0.5, 0.86, 0.62, 0.3, 0.74, 0.14, 0.58) } end, nether_brick = function() return { poly(0x5B2A32, 0.03, 0.14, 0.44, 0.7, 0.32, 0.86, 0.5, 0.86, 0.62, 0.3, 0.74, 0.14, 0.58) } end, resin_brick = function() return { poly(0xF07F2E, 0.03, 0.14, 0.44, 0.7, 0.32, 0.86, 0.5, 0.86, 0.62, 0.3, 0.74, 0.14, 0.58) } end,
	spectral_arrow = function() return { line(HANDLE, 0.24, 0.24, 0.025, 0.8, 0.8, 0.025), poly(0xF2CC78, 0.015, 0.12, 0.12, 0.34, 0.2, 0.2, 0.34), line(0xF2CC78, 0.68, 0.8, 0.03, 0.84, 0.9, 0.03), line(0xF2CC78, 0.8, 0.68, 0.03, 0.9, 0.84, 0.03) } end, tipped_arrow = function() return { line(HANDLE, 0.24, 0.24, 0.025, 0.8, 0.8, 0.025), poly(0x86CC35, 0.015, 0.12, 0.12, 0.34, 0.2, 0.2, 0.34), line(0xF1F3F2, 0.68, 0.8, 0.03, 0.84, 0.9, 0.03), line(0xF1F3F2, 0.8, 0.68, 0.03, 0.9, 0.84, 0.03) } end,
	wolf_armor = function() return { poly(0xB9796B, 0.05, 0.16, 0.36, 0.5, 0.26, 0.84, 0.36, 0.76, 0.66, 0.24, 0.66) } end, turtle_helmet = function() return { disc(0x4FB05A, 0.5, 0.5, 0.32, 0.25), poly(0x3E8E48, 0.03, 0.18, 0.56, 0.82, 0.56, 0.78, 0.68, 0.22, 0.68) } end, bundle = function() return { disc(0xA8623A, 0.5, 0.6, 0.29, 0.26), poly(0xA8623A, 0.03, 0.36, 0.2, 0.64, 0.2, 0.56, 0.36, 0.44, 0.36), line(0xE8C15A, 0.4, 0.36, 0.025, 0.6, 0.36, 0.025) } end,
	barrier = function() return { ring(0xD62E24, 0.5, 0.5, 0.28, 0.05), line(0xD62E24, 0.32, 0.32, 0.045, 0.68, 0.68, 0.045) } end,
	lever = function() return { line(HANDLE, 0.5, 0.66, 0.035, 0.68, 0.22, 0.045), poly(0x8C9096, 0.04, 0.3, 0.68, 0.7, 0.68, 0.74, 0.8, 0.26, 0.8) } end, redstone_torch = function() return { line(HANDLE, 0.5, 0.42, 0.05, 0.5, 0.86, 0.05), disc(0xF0483A, 0.5, 0.3, 0.11), disc(0xFFB0A0, 0.47, 0.27, 0.035) } end, soul_torch = function() return { line(HANDLE, 0.5, 0.42, 0.05, 0.5, 0.86, 0.05), disc(0x4FC7D8, 0.5, 0.28, 0.12, 0.16), disc(0xE4FFFF, 0.5, 0.32, 0.055, 0.08) } end,
	stick = function() return { line(HANDLE, 0.24, 0.2, 0.045, 0.78, 0.82, 0.05) } end,
	bow = function() return { line(0xE6E3DA, 0.24, 0.76, 0.01, 0.8, 0.24, 0.01), line(HANDLE, 0.24, 0.76, 0.035, 0.22, 0.44, 0.045), line(HANDLE, 0.22, 0.44, 0.045, 0.42, 0.22, 0.05), line(HANDLE, 0.42, 0.22, 0.05, 0.8, 0.24, 0.035) } end,
	arrow = function() return { line(HANDLE, 0.24, 0.24, 0.025, 0.8, 0.8, 0.025), poly(0xC3C9D1, 0.015, 0.12, 0.12, 0.34, 0.2, 0.2, 0.34), line(0xF1F3F2, 0.68, 0.8, 0.03, 0.84, 0.9, 0.03), line(0xF1F3F2, 0.8, 0.68, 0.03, 0.9, 0.84, 0.03) } end,
	shield = function() return { poly(0x8A6440, 0.04, 0.22, 0.18, 0.78, 0.18, 0.78, 0.56, 0.5, 0.84, 0.22, 0.56), line(0xC3C9D1, 0.5, 0.2, 0.03, 0.5, 0.78, 0.03), disc(0xC3C9D1, 0.5, 0.42, 0.08) } end,
	apple = function() return { disc(0xD8413A, 0.39, 0.58, 0.23, 0.26), disc(0xD8413A, 0.6, 0.58, 0.23, 0.26), line(0x6F4A2A, 0.5, 0.36, 0.022, 0.54, 0.18, 0.025), disc(0x6BAE50, 0.66, 0.24, 0.1, 0.05), disc(0xF08A7E, 0.32, 0.48, 0.05, 0.07) } end,
	golden_apple = function() return { disc(0xF5C84A, 0.39, 0.58, 0.23, 0.26), disc(0xF5C84A, 0.6, 0.58, 0.23, 0.26), line(0x6F4A2A, 0.5, 0.36, 0.022, 0.54, 0.18, 0.025), disc(0x6BAE50, 0.66, 0.24, 0.1, 0.05) } end,
	bread = function() return { line(0xD59A4C, 0.28, 0.64, 0.17, 0.72, 0.4, 0.17), line(0xF0C98A, 0.3, 0.48, 0.02, 0.38, 0.62, 0.02), line(0xF0C98A, 0.45, 0.4, 0.02, 0.53, 0.54, 0.02), line(0xF0C98A, 0.6, 0.32, 0.02, 0.68, 0.46, 0.02) } end,
	beef = function() return flatMeat(0xC9473F) end, cooked_beef = function() return flatMeat(0x7D4A2E) end,
	porkchop = function() return flatMeat(0xF0A4A0, true) end, cooked_porkchop = function() return flatMeat(0xC98A52, true) end,
	chicken = function() return flatMeat(0xF1CFB8, true) end, cooked_chicken = function() return flatMeat(0xC9853E, true) end,
	cod = function() return fish(0xB99A72) end, salmon = function() return fish(0xC9584A) end,
	carrot = function() return { line(0x6BAE50, 0.66, 0.34, 0.03, 0.82, 0.14, 0.05), line(0x6BAE50, 0.66, 0.34, 0.03, 0.88, 0.3, 0.045), line(0xEE8A2C, 0.62, 0.38, 0.12, 0.2, 0.82, 0.03) } end,
	coal = function() return { poly(0x33363E, 0.05, 0.24, 0.46, 0.44, 0.24, 0.72, 0.32, 0.8, 0.58, 0.54, 0.78, 0.28, 0.66), poly(0x555A66, 0.01, 0.42, 0.36, 0.56, 0.34, 0.5, 0.48) } end,
	diamond = function() return { poly(0x62DDE4, 0.02, 0.3, 0.24, 0.7, 0.24, 0.88, 0.44, 0.5, 0.84, 0.12, 0.44), poly(0xB6F5F5, 0.005, 0.32, 0.27, 0.62, 0.27, 0.5, 0.42, 0.2, 0.42), poly(0x3DB7C8, 0.005, 0.52, 0.76, 0.6, 0.46, 0.8, 0.46) } end,
	emerald = function() return { poly(0x38CE70, 0.02, 0.36, 0.16, 0.64, 0.16, 0.78, 0.34, 0.78, 0.66, 0.64, 0.84, 0.36, 0.84, 0.22, 0.66, 0.22, 0.34), poly(0x92F0AE, 0.005, 0.4, 0.27, 0.6, 0.27, 0.6, 0.7, 0.4, 0.7) } end,
	redstone = function() return { disc(0xD62E24, 0.5, 0.64, 0.3, 0.17), disc(0xF0584A, 0.46, 0.52, 0.17, 0.14), disc(0xD62E24, 0.76, 0.42, 0.04) } end,
	string = function() return { ring(0xEEF0F2, 0.44, 0.5, 0.2, 0.025), ring(0xD5DADF, 0.52, 0.46, 0.2, 0.025), line(0xEEF0F2, 0.62, 0.64, 0.02, 0.84, 0.82, 0.02) } end,
	bone = function() return { line(0xF1EBDC, 0.3, 0.3, 0.055, 0.7, 0.7, 0.055), disc(0xF1EBDC, 0.2, 0.32, 0.075), disc(0xF1EBDC, 0.32, 0.2, 0.075), disc(0xF1EBDC, 0.68, 0.8, 0.075), disc(0xF1EBDC, 0.8, 0.68, 0.075) } end,
	bucket = function() return { poly(0xC3C9D1, 0.03, 0.18, 0.32, 0.82, 0.32, 0.7, 0.82, 0.3, 0.82), disc(0x5C6069, 0.5, 0.32, 0.29, 0.09), ring(0x8D949E, 0.5, 0.32, 0.3, 0.012) } end,
	book = function() return { poly(0x9A4B35, 0.03, 0.2, 0.2, 0.74, 0.16, 0.8, 0.78, 0.26, 0.84), poly(0xF3EEDD, 0.005, 0.28, 0.76, 0.74, 0.71, 0.75, 0.77, 0.3, 0.81), line(0xF5C84A, 0.38, 0.34, 0.02, 0.62, 0.32, 0.02) } end,
	paper = function() return { poly(0xF3F1EA, 0.02, 0.26, 0.16, 0.64, 0.16, 0.76, 0.3, 0.76, 0.84, 0.26, 0.84), line(0xB9BDC4, 0.36, 0.42, 0.012, 0.64, 0.42, 0.012), line(0xB9BDC4, 0.36, 0.55, 0.012, 0.64, 0.55, 0.012), line(0xB9BDC4, 0.36, 0.68, 0.012, 0.54, 0.68, 0.012) } end,
	feather = function() return { line(0xF1F3F2, 0.24, 0.22, 0.05, 0.52, 0.52, 0.13), line(0xF1F3F2, 0.52, 0.52, 0.13, 0.66, 0.68, 0.05), line(0xA6ABAF, 0.28, 0.27, 0.012, 0.84, 0.86, 0.018) } end,
	leather = function() return { poly(0xA8623A, 0.05, 0.22, 0.26, 0.4, 0.3, 0.6, 0.3, 0.78, 0.26, 0.7, 0.5, 0.8, 0.76, 0.58, 0.7, 0.42, 0.7, 0.2, 0.76, 0.3, 0.5) } end,
	egg = function() return { disc(0xF0DFC2, 0.5, 0.54, 0.25, 0.32), disc(0xFFFFFF, 0.42, 0.42, 0.05, 0.08) } end,
	snowball = function() return round(0xF1F6FA, 0.27) end, ender_pearl = function() return round(0x1F7D74) end, slime_ball = function() return round(0x7ED069) end,
	flint = function() return { poly(0x43464E, 0.03, 0.4, 0.2, 0.66, 0.36, 0.62, 0.74, 0.44, 0.82, 0.3, 0.56) } end,
	wheat = function() return { line(0xC7A23E, 0.76, 0.86, 0.02, 0.4, 0.4, 0.02), line(0xE6C255, 0.44, 0.46, 0.06, 0.2, 0.18, 0.035), line(0xC7A23E, 0.84, 0.72, 0.02, 0.62, 0.42, 0.02), line(0xE6C255, 0.62, 0.42, 0.055, 0.46, 0.14, 0.03) } end,
	shears = function() return { line(0xD8DCE0, 0.5, 0.5, 0.05, 0.24, 0.14, 0.02), line(0xB9BFC7, 0.5, 0.5, 0.05, 0.76, 0.14, 0.02), ring(0xB7352E, 0.34, 0.72, 0.11, 0.035), ring(0xB7352E, 0.66, 0.72, 0.11, 0.035) } end,
}

-- A colour of its own for each name
local function any(name: string): number
	local n = 7
	for i = 1, #name do n = (n * 31 + string.byte(name, i)) % 65521 end
	local hue = n % 360 / 60
	local x = 1 - math.abs(hue % 2 - 1)
	local r, g, b = if hue < 1 then 1 elseif hue < 2 then x elseif hue < 4 then 0 elseif hue < 5 then x else 1, if hue < 1 then x elseif hue < 3 then 1 elseif hue < 4 then x else 0, if hue < 2 then 0 elseif hue < 3 then x elseif hue < 5 then 1 else x
	return (90 + r * 120) // 1 * 65536 + (90 + g * 120) // 1 * 256 + (90 + b * 120) // 1
end

-- The shapes of an item, or nil if it has no drawing of its own.
function ItemArt.shapes(name: string): { Shape }?
	local one = ONE[name]
	if one then return one() end
	local colour = Art.find(Art.STUFF, name) or Art.find(Art.WOOD, name) or Art.find(Art.DYE, name)
	for _, made in MADE do
		if string.find(name, made[1]) then
			if made[1] == "_bucket$" then colour = if string.find(name, "water") then 0x3C97D6 elseif string.find(name, "lava") then 0xF0672B elseif string.find(name, "milk") then 0xF7F8F8 else colour end
			return made[2](colour or any(name))
		end
	end
	return nil
end

-- Something new, or that we have no drawing of: a little parcel, its colour from its name
function ItemArt.parcel(name: string): { Shape }
	local c = any(name)
	return { poly(c, 0.04, 0.2, 0.28, 0.8, 0.28, 0.8, 0.78, 0.2, 0.78), line(tone(c, 0.7), 0.5, 0.28, 0.03, 0.5, 0.78, 0.03), line(tone(c, 0.7), 0.2, 0.46, 0.03, 0.8, 0.46, 0.03) }
end

return ItemArt
