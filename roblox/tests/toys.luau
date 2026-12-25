-- Made-up mobs for the tests, in the format of scripts/Mobs.java and scripts/textures.py: sticks and cubes in one colour.
local function cube(x: number, y: number, z: number, wide: number, tall: number): any
	local a, b, c, d, e, f = x - wide / 2, y, z - wide / 2, x + wide / 2, y + tall, z + wide / 2
	local corners = { a, b, c, d, b, c, d, e, c, a, e, c, a, b, f, d, b, f, d, e, f, a, e, f }
	local sides = {}
	for _, s in { { 2, 1, 0, 3 }, { 7, 4, 5, 6 }, { 3, 0, 4, 7 }, { 6, 5, 1, 2 }, { 3, 7, 6, 2 }, { 4, 0, 1, 5 } } do
		for i, corner in s do
			table.insert(sides, corner)
			table.insert(sides, if i > 2 then 8184 else 8)
			table.insert(sides, if i == 2 or i == 3 then 8184 else 8)
		end
	end
	return { corners, sides }
end
local function still(x: number, y: number, z: number, n: number): { number }
	local all = {}
	for _ = 1, n do for _, v in { x, y, z, 0, 0, 0, 4000 } do table.insert(all, v) end end
	return all
end
local swinging = { 0, 700, 0, 2000, 0, 0, 3464, 0, 700, 0, 0, 0, 0, 4000, 0, 700, 0, -2000, 0, 0, 3464, 0, 700, 0, 0, 0, 0, 4000 }
local beast = { r = 1, s = { { 1, 1, { "entity/toy/{1:plain}", "entity/toy/collar|c" }, 0 }, { 2, 2, { "entity/toy/{1:plain}" }, 0 }, { 3, 3, { "entity/toy/{1:plain}" }, 0 } } }
local person = { r = 1, s = beast.s, h = { 3, 300, 700, 0, 0, 0, 0, 4000 }, o = { 3, -300, 700, 0, 0, 0, 0, 4000 }, w = { helmet = { { 2, 2 } }, chestplate = { { 1, 1 } }, leggings = { { 3, 3 } }, boots = { { 3, 3 } } }, e = { { 4, -1, 300, 1400, 120 }, { 4, 1, -300, 1400, 120 } } }
local mobs = {
	kinds = {
		cow = beast, cow_baby = { r = 1, s = { beast.s[3] } }, sheep = { r = 1, s = { { 1, 1, { "entity/toy/wool|c0|z" }, 0 }, { 2, 2, { "entity/toy/plain" }, 0 } } },
		wolf = beast, ["wolf!sit"] = { r = 2, s = beast.s }, zombie = person, armor_stand = person, player_wide = person, player_slim = person, arrow = { r = 2, f = 1, s = { beast.s[3] } },
	},
	rigs = {
		{ b = { { 0, 700, 0, 0, 0 }, { 0, 1400, 0, -100, -100 }, { 0, 700, 0, 0, 0 } }, i = 0, w = { 9400, 4, { ["3"] = swinging } }, a = { 6000, 4, { ["3"] = swinging } } },
		{ b = { { 0, 700, 0, 0, 0 }, { 0, 1400, 0, 0, 0 }, { 0, 700, 0, 0, 0 } }, i = { 40000, 2, { ["1"] = still(0, 700, 0, 2) } }, w = 0, a = 0 },
	},
	shapes = { { cube(0, 700, 0, 600, 700) }, { cube(0, 1400, 0, 400, 400) }, { cube(0, 0, 0, 200, 700) }, { cube(0, -1000, 0, 200, 1000) } },
}
local LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function base64(bytes: { number }): string
	local out = ""
	for i = 1, #bytes, 3 do
		local n = bytes[i] * 65536 + (bytes[i + 1] or 0) * 256 + (bytes[i + 2] or 0)
		for j = 3, 0, -1 do
			local c = n // 64 ^ j % 64
			out ..= if (j == 1 and not bytes[i + 1]) or (j == 0 and not bytes[i + 2]) then "=" else string.sub(LETTERS, c + 1, c + 1)
		end
	end
	return out
end
local textures = {}
for name, c in { plain = { 200, 150, 100 }, steve = { 60, 120, 200 }, snow = { 250, 250, 250 }, wool = { 255, 255, 255 }, collar = { 255, 255, 255 } } do
	textures["entity/toy/" .. name] = { 2, 2, 0, 1, base64({ c[1], c[2], c[3], 255, 0, 0 }) }
end
textures["entity/equipment/humanoid/iron"] = { 2, 2, 0, 1, base64({ 220, 220, 220, 255, 0, 0 }) }
textures["entity/equipment/wings/elytra"] = { 2, 2, 0, 1, base64({ 90, 90, 110, 255, 0, 0 }) }
textures["item/stick"] = { 2, 2, 1, 2, base64({ 120, 80, 40, 255, 0, 0, 0, 0, 0x01, 0x10 }) } -- two pixels of it, crosswise
return { mobs = mobs, textures = textures, items = { iron_sword = { l = { "item/stick" }, t = {}, h = { 0, -90, 55, 0, 4, 0.5, 0.85 } }, bread = { l = { "item/stick" }, t = {} } }, blocks = {}, models = {} }
