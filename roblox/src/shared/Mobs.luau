--!strict
--!native
-- Which shapes and textures a mob is made of. The shapes come from scripts/Mobs.java, which describes the format, and
-- are only there in private tests; without them every mob is a box. Plain Luau, no Roblox calls.
local Pixels = require("./Pixels")

local Mobs = {}

export type Look = { k: { string }?, b: number?, c: number?, z: number?, p: number?, a: number?, h: number?, w: any }
export type Piece = { shape: number, bone: number, textures: { string }, clear: boolean, wing: { number }? } -- wing: which side, and where it's attached
export type Layer = { texture: string, tint: number? }

-- Minecraft's dyes, in its order
Mobs.DYES = { [0] = 0xF9FFFE, 0xF9801D, 0xC74EBD, 0x3AB3DA, 0xFED83D, 0x80C71F, 0xF38BAA, 0x474F52, 0x9D9D97, 0x169C9C, 0x8932B8, 0x3C44AA, 0x835432, 0x5E7C16, 0xB02E26, 0x1D1D21 }
local LEATHER = 0xA06540
local MATERIAL: { [string]: string } = { golden = "gold", turtle = "turtle_scute" }
local DEFAULTS: { [string]: string } = { trader_llama = "trader_llama" }

-- The name of its model, or nil if there's none
function Mobs.name(kinds: { [string]: any }, kind: string, look: Look): string?
	local k = look.k or {}
	local name = kind
	if kind == "player" or kind == "mannequin" then
		name = if k[2] == "slim" then "player_slim" else "player_wide"
	elseif look.b and kinds[kind .. "_baby"] then
		name = kind .. "_baby"
	end
	if k[1] and kinds[`{name}:{k[1]}`] then name = `{name}:{k[1]}` end
	local pose = if look.p == 4 then "!sit" elseif look.p == 1 then "!sneak" elseif look.a then "!mad" else ""
	if kinds[name .. pose] then return name .. pose end
	return if kinds[name] then name else nil
end

-- Fills in what kind it is: {1} the first word, {_1} with a _ before it if there is one, {1_} after it, {1:x} x if not
local function fill(text: string, k: { string }): string
	return (string.gsub(text, "{(_?)(%d)(_?):?([^}]*)}", function(...: string): string
		local before, n, after, usual = ...
		local word = k[tonumber(n) :: number] or ""
		if word == "" then word = usual end
		return if word == "" then "" else before .. word .. after
	end))
end

-- The textures it has on, from the bottom up, with their colours. `has` says which exist.
function Mobs.layers(textures: { string }, look: Look, has: { [string]: any }): { Layer }
	local layers: { Layer } = {}
	local k = look.k or {}
	for _, text in textures do
		local parts = string.split(text, "|")
		local name, dye = fill(parts[1], k), parts[2] or ""
		if not has[name] or (parts[3] == "z" and look.z) then continue end
		local tint: number? = nil
		if dye == "c" then
			if not look.c then continue end
			tint = Mobs.DYES[look.c]
		elseif dye == "c0" then
			tint = Mobs.DYES[look.c or 0]
		elseif dye == "c1" then
			if (look.c or 0) == 0 then continue end
			tint = Mobs.DYES[look.c :: number]
		elseif dye == "k3" or dye == "k4" then
			tint = Mobs.DYES[tonumber(k[if dye == "k3" then 3 else 4]) or 0]
		elseif dye ~= "" then
			tint = tonumber(dye, 16)
		end
		table.insert(layers, { texture = name, tint = tint })
	end
	return layers
end

local function armour(folder: string, material: string): { string }
	material = MATERIAL[material] or material
	local texture = `entity/equipment/{folder}/{material}`
	return if material == "leather" then { string.format("%s|%06X", texture, LEATHER), texture .. "_overlay" } else { texture }
end

-- Everything it's made of: itself, unless it can't be seen, and what it wears
function Mobs.pieces(model: any, kind: string, look: Look): { Piece }
	local pieces: { Piece } = {}
	if not look.h then
		for _, s in model.s do
			table.insert(pieces, { shape = s[1], bone = s[2], textures = s[3], clear = s[4] == 1 })
		end
	end
	local worn = model.w or {}
	local function put(slot: string, textures: { string })
		for _, s in worn[slot] or {} do
			table.insert(pieces, { shape = s[1], bone = s[2], textures = textures, clear = false })
		end
	end
	local w = look.w or {}
	for _, slot in { "helmet", "chestplate", "leggings", "boots" } do
		local material = w[slot] and string.match(w[slot][1], "^(.+)_" .. slot .. "$")
		if material then put(slot, armour(if look.b and model.w and worn.boots then "humanoid_baby" elseif slot == "leggings" then "humanoid_leggings" else "humanoid", material)) end
	end
	if model.e and w.chestplate and w.chestplate[1] == "elytra" then
		for _, e in model.e do
			table.insert(pieces, { shape = e[1], bone = 1, textures = { "entity/equipment/wings/elytra" }, clear = false, wing = { e[2], e[3] / 1000, e[4] / 1000, e[5] / 1000 } })
		end
	end
	if w.saddle then put("saddle", { `entity/equipment/{kind}_saddle/saddle` }) end
	local body: string = if w.body then w.body[1] else ""
	if string.find(body, "_horse_armor$") then put("armor", armour("horse_body", string.sub(body, 1, -13)))
	elseif string.find(body, "_nautilus_armor$") then put("armor", armour("nautilus_body", string.sub(body, 1, -16)))
	elseif body == "wolf_armor" then put("armor", { "entity/equipment/wolf_body/armadillo_scute" })
	elseif string.find(body, "_carpet$") then put("decor", { `entity/equipment/llama_body/{string.sub(body, 1, -8)}` })
	elseif DEFAULTS[kind] then put("decor", { `entity/equipment/llama_body/{DEFAULTS[kind]}{if look.b then "_baby" else ""}` }) end
	return pieces
end

-- How far wings are open, as { x, y, z } in radians, and how much lower they are in blocks. `down` is how much of the way someone goes is down, 0 to 1.
function Mobs.spread(gliding: boolean, sneaking: boolean, down: number): { number }
	if gliding then
		local open = 1 - down ^ 1.5
		return { math.rad(15 + 5 * open), 0, math.rad(-15 - 75 * open), 0 }
	end
	return if sneaking then { math.rad(40), math.rad(5), math.rad(-45), 3 / 16 } else { math.rad(15), 0, math.rad(-15), 0 }
end

-- Paints layers over each other. They're as big as the first one.
function Mobs.paint(textures: { [string]: any }, layers: { Layer }, breathe: () -> ()): Pixels.Image
	local under: Pixels.Image? = nil
	for _, layer in layers do
		breathe()
		local image = Pixels.decode(textures[layer.texture])
		local r, g, b = 1, 1, 1
		if layer.tint then r, g, b = layer.tint // 65536 / 255, layer.tint // 256 % 256 / 255, layer.tint % 256 / 255 end
		local from = image.data
		if not under then
			under = image
			if layer.tint then
				for i = 0, buffer.len(from) - 4, 4 do
					buffer.writeu8(from, i, buffer.readu8(from, i) * r // 1)
					buffer.writeu8(from, i + 1, buffer.readu8(from, i + 1) * g // 1)
					buffer.writeu8(from, i + 2, buffer.readu8(from, i + 2) * b // 1)
				end
			end
			continue
		end
		local width, height, data = under.width, under.height, under.data
		for y = 0, height - 1 do
			if y % 64 == 0 then breathe() end
			local row = y * image.height // height * image.width
			for x = 0, width - 1 do
				local i, o = (row + x * image.width // width) * 4, (y * width + x) * 4
				local a = buffer.readu8(from, i + 3) / 255
				if a == 0 then continue end
				buffer.writeu8(data, o, (buffer.readu8(from, i) * r * a + buffer.readu8(data, o) * (1 - a)) // 1)
				buffer.writeu8(data, o + 1, (buffer.readu8(from, i + 1) * g * a + buffer.readu8(data, o + 1) * (1 - a)) // 1)
				buffer.writeu8(data, o + 2, (buffer.readu8(from, i + 2) * b * a + buffer.readu8(data, o + 2) * (1 - a)) // 1)
				buffer.writeu8(data, o + 3, math.max(buffer.readu8(data, o + 3), a * 255 // 1))
			end
		end
	end
	return assert(under, "no texture")
end

export type Faces = { at: { number }, uv: { number } } -- 12 and 8 numbers for each: its corners, from the top left

-- A shape's faces, in blocks
function Mobs.faces(shape: { any }): Faces
	local at, uv = {}, {}
	for _, box in shape do
		local corners, sides = box[1], box[2]
		for i = 1, #sides, 3 do
			local c = sides[i] * 3
			table.insert(at, corners[c + 1] / 1000)
			table.insert(at, corners[c + 2] / 1000)
			table.insert(at, corners[c + 3] / 1000)
			table.insert(uv, sides[i + 1] / 8192)
			table.insert(uv, sides[i + 2] / 8192)
		end
	end
	return { at = at, uv = uv }
end

-- A picture of an item as a thin thing with edges, around its own middle, 1 block wide
function Mobs.slab(data: buffer, size: number): Faces
	local at, uv = {}, {}
	local T = 1 / 32
	local function face(corners: { number }, spots: { number })
		table.move(corners, 1, 12, #at + 1, at)
		table.move(spots, 1, 8, #uv + 1, uv)
	end
	face({ -0.5, 0.5, T, -0.5, -0.5, T, 0.5, -0.5, T, 0.5, 0.5, T }, { 0, 0, 0, 1, 1, 1, 1, 0 })
	face({ 0.5, 0.5, -T, 0.5, -0.5, -T, -0.5, -0.5, -T, -0.5, 0.5, -T }, { 1, 0, 1, 1, 0, 1, 0, 0 })
	local function solid(x: number, y: number): boolean
		return x >= 0 and y >= 0 and x < size and y < size and buffer.readu8(data, (y * size + x) * 4 + 3) > 127
	end
	for line = 0, size - 1 do
		for side = -1, 1, 2 do
			local start, start2 = nil :: number?, nil :: number?
			for i = 0, size do
				local edge = solid(i, line) and not solid(i, line + side) -- along a row
				if edge and not start then start = i
				elseif not edge and start then
					local a, b, y = start / size - 0.5, i / size - 0.5, 0.5 - (line + (side + 1) / 2) / size
					local u, w, v = start / size, i / size, (line + 0.5) / size
					local z = -T * side -- so that it faces outward
					face({ a, y, -z, a, y, z, b, y, z, b, y, -z }, { u, v, u, v, w, v, w, v })
					start = nil
				end
				edge = solid(line, i) and not solid(line + side, i) -- down a column
				if edge and not start2 then start2 = i
				elseif not edge and start2 then
					local a, b, x = 0.5 - start2 / size, 0.5 - i / size, (line + (side + 1) / 2) / size - 0.5
					local v, w, u = start2 / size, i / size, (line + 0.5) / size
					local z = T * side
					face({ x, a, z, x, b, z, x, b, -z, x, a, -z }, { u, v, u, w, u, w, u, v })
					start2 = nil
				end
			end
		end
	end
	return { at = at, uv = uv }
end

return Mobs
