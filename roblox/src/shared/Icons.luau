--!strict
--!native
-- Draws the picture of an item: flat ones from their texture, blocks from the corner like in Minecraft's
-- inventory. Plain Luau, no Roblox calls.
local ItemArt = require("./ItemArt")
local Models = require("./Models")
local Pixels = require("./Pixels")
local World = require("./World")

local Icons = {}
Icons.SIZE = 64 -- small textures (16) and big ones (64) both fit in it evenly
local SIZE = Icons.SIZE
local SHADE = { 0.5, 1, 0.8, 0.8, 0.6, 0.6 } -- by direction, as in Minecraft

local function put(out: buffer, at: number, data: buffer, from: number, r: number, g: number, b: number)
	local a = buffer.readu8(data, from + 3)
	if a < 10 then return end
	buffer.writeu8(out, at, buffer.readu8(data, from) * r // 1)
	buffer.writeu8(out, at + 1, buffer.readu8(data, from + 1) * g // 1)
	buffer.writeu8(out, at + 2, buffer.readu8(data, from + 2) * b // 1)
	buffer.writeu8(out, at + 3, math.max(a, buffer.readu8(out, at + 3)))
end

local COS, SIN = math.cos(math.rad(225)), math.sin(math.rad(225))
local UP, OVER = math.cos(math.rad(30)), math.sin(math.rad(30))
local function project(x: number, y: number, z: number): (number, number, number)
	x, y, z = x - 0.5, y - 0.5, z - 0.5
	local across, back = x * COS + z * SIN, z * COS - x * SIN
	return SIZE / 2 + across * SIZE * 0.625, SIZE / 2 - (y * UP - back * OVER) * SIZE * 0.625, y * OVER + back * UP
end

local function block(pixels: Pixels.Pixels, quads: { Models.Quad }): buffer
	local out, depth = buffer.create(SIZE * SIZE * 4), table.create(SIZE * SIZE, -math.huge)
	for _, q in quads do
		local x0, y0, z0 = project(q.at[1], q.at[2], q.at[3])
		local x1, y1, z1 = project(q.at[4], q.at[5], q.at[6]) -- down the texture
		local x3, y3, z3 = project(q.at[10], q.at[11], q.at[12]) -- across it
		local ax, ay, bx, by = x3 - x0, y3 - y0, x1 - x0, y1 - y0
		local size = ax * by - ay * bx
		if math.abs(size) < 0.5 or (size < 0 and not q.plant) then continue end -- edge on, or facing away
		local image = if q.cell.texture then pixels:image(q.cell.texture) else nil
		local wide = if image then math.clamp(image.width, 16, 64) else 16
		local data = pixels:cell(q.cell, wide, 0)
		local x2, y2 = x1 + ax, y1 + ay
		local shade = if q.plant then 1 else SHADE[q.facing]
		for y = math.max(0, math.floor(math.min(y0, y1, y2, y3))), math.min(SIZE - 1, math.ceil(math.max(y0, y1, y2, y3))) do
			for x = math.max(0, math.floor(math.min(x0, x1, x2, x3))), math.min(SIZE - 1, math.ceil(math.max(x0, x1, x2, x3))) do
				local px, py = x + 0.5 - x0, y + 0.5 - y0
				local s, t = (px * by - py * bx) / size, (ax * py - ay * px) / size
				if s < 0 or s > 1 or t < 0 or t > 1 then continue end
				local z, i = z0 + s * (z3 - z0) + t * (z1 - z0), y * SIZE + x
				if z < depth[i + 1] then continue end
				local u = q.uv[1] + s * (q.uv[7] - q.uv[1]) + t * (q.uv[3] - q.uv[1])
				local v = q.uv[2] + s * (q.uv[8] - q.uv[2]) + t * (q.uv[4] - q.uv[2])
				local from = (math.clamp(v * wide // 1, 0, wide - 1) * wide + math.clamp(u * wide // 1, 0, wide - 1)) * 4
				if buffer.readu8(data, from + 3) < 10 then continue end
				depth[i + 1] = z
				put(out, i * 4, data, from, shade, shade, shade)
			end
		end
	end
	return out
end

-- SIZE x SIZE pixels, 4 bytes each, never nil for our own look. `look` is the block it places.
function Icons.draw(models: Models.Models, pixels: Pixels.Pixels, name: string, look: World.Look?): buffer?
	local item = models.items[name]
	if item and item.l then
		local out = buffer.create(SIZE * SIZE * 4)
		for n, texture in item.l do
			local image = pixels:image(texture)
			local tint = item.t[n]
			if not tint or tint < 0 then tint = if look and n == 1 and Models.tinted(look.name) then Models.tint(look.name, {}) else 0xFFFFFF end
			if not image then continue end
			for y = 0, SIZE - 1 do
				for x = 0, SIZE - 1 do
					local from = (y * image.height // SIZE * image.width + x * image.width // SIZE) * 4
					put(out, (y * SIZE + x) * 4, image.data, from, tint // 65536 / 255, tint // 256 % 256 / 255, tint % 256 / 255)
				end
			end
		end
		return out
	end
	local quads: { Models.Quad } = {}
	if item and item.b then
		local tint = if look then Models.tint(look.name, {}) else 0xFFFFFF
		models:model(quads, item.b, 0, if string.find(name, "chest$") then 180 else 0, false, -- chests face away otherwise
			 tint, look ~= nil and string.find(look.name, "leaves$") ~= nil)
	else
		local own = if item then nil else ItemArt.shapes(name)
		if own then return ItemArt.paint(own, SIZE) end
		if look then quads = Models.pick(models:shape(look), 0, 0, 0) end
		if #quads == 0 then return ItemArt.paint(ItemArt.parcel(name), SIZE) end
		local first = quads[1]
		if first.layer == 4 then -- a plant or a rail: its picture is the item's too
			local out, data = buffer.create(SIZE * SIZE * 4), pixels:cell(first.cell, 32, 0)
			for y = 0, SIZE - 1 do
				for x = 0, SIZE - 1 do
					put(out, (y * SIZE + x) * 4, data, (y * 32 // SIZE * 32 + x * 32 // SIZE) * 4, 1, 1, 1)
				end
			end
			return out
		end
	end
	return if #quads > 0 then block(pixels, quads) else nil
end

return Icons
