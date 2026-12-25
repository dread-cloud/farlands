--!strict
--!native
-- Prepares textures as the exact pixels to draw with. Plain Luau, no Roblox calls.
local Art = require("./Art")
local Base64 = require("./Base64")
local Inflate = require("./Inflate")
local Models = require("./Models")

local Pixels = {}
Pixels.__index = Pixels

export type Image = { width: number, height: number, data: buffer } -- 4 bytes per pixel: r, g, b, a

function Pixels.new(textures: { [string]: any })
	return setmetatable({ textures = textures, images = {} :: { [string]: Image } }, Pixels)
end
export type Pixels = typeof(Pixels.new(nil :: any))

-- The format is in scripts/textures.py: the colours used, then which one each pixel is
function Pixels.decode(raw: any): Image
	local width, height, colours = raw[1], raw[2], raw[4]
	local bytes = Base64.decode(raw[5])
	if raw[6] then bytes = Inflate(bytes, raw[6]) end
	local data = buffer.create(width * height * 4)
	for i = 0, width * height - 1 do
		local n
		if colours <= 16 then
			local pair = buffer.readu8(bytes, colours * 4 + i // 2)
			n = if i % 2 == 0 then pair // 16 else pair % 16
		else
			n = buffer.readu8(bytes, colours * 4 + i)
		end
		buffer.writeu32(data, i * 4, buffer.readu32(bytes, n * 4))
	end
	return { width = width, height = height, data = data }
end

function Pixels.image(self: Pixels, name: string): Image?
	local found = self.images[name]
	if found then return found end
	local raw = self.textures[name]
	if not raw then
		local own = Art.paint(name)
		if own then self.images[name] = own end
		return own
	end
	local image = Pixels.decode(raw)
	self.images[name] = image
	return image
end

local function split(colour: number): (number, number, number)
	return colour // 65536 / 255, colour // 256 % 256 / 255, colour % 256 / 255
end

-- One cell of the atlas, `size` pixels square, with its own edge repeated `gutter` pixels around it so
-- that neighbouring textures don't show up along the edges of blocks.
function Pixels.cell(self: Pixels, cell: Models.Cell, size: number, gutter: number): buffer
	local whole = size + gutter * 2
	local out = buffer.create(whole * whole * 4)
	local under = if cell.texture then self:image(cell.texture) else nil
	local over = if cell.over then self:image(cell.over) else nil
	local r, g, b = split(cell.tint)
	local r2, g2, b2 = split(cell.overTint)
	local fr, fg, fb = 0, 0, 0 -- what shows through the holes when they're filled: the texture, in shadow
	if cell.fill and under then
		local n = 0
		for i = 0, buffer.len(under.data) - 4, 4 do
			if buffer.readu8(under.data, i + 3) > 127 then
				fr += buffer.readu8(under.data, i)
				fg += buffer.readu8(under.data, i + 1)
				fb += buffer.readu8(under.data, i + 2)
				n += 1
			end
		end
		n = math.max(n, 1) / 0.5
		fr, fg, fb = fr / n * r, fg / n * g, fb / n * b
	end
	-- Colour it once at its own size, then blow it up, copying whole rows
	local small = math.min(size, math.max(16, if under then under.width else 0, if over then over.width else 0))
	local colours = buffer.create(small * small * 4)
	for y = 0, small - 1 do
		for x = 0, small - 1 do
			local pr, pg, pb = 255 * r, 255 * g, 255 * b
			local pa = 255
			if under then
				local i = (y * under.height // small * under.width + x * under.width // small) * 4
				pr, pg, pb = buffer.readu8(under.data, i) * r, buffer.readu8(under.data, i + 1) * g, buffer.readu8(under.data, i + 2) * b
				pa = buffer.readu8(under.data, i + 3)
			end
			if cell.fill then
				if pa < 128 then pr, pg, pb = fr, fg, fb end
				pa = 255
			end
			if over then
				local i = (y * over.height // small * over.width + x * over.width // small) * 4
				if buffer.readu8(over.data, i + 3) > 127 then
					pa = 255
					pr, pg, pb = buffer.readu8(over.data, i) * r2, buffer.readu8(over.data, i + 1) * g2, buffer.readu8(over.data, i + 2) * b2
				end
			end
			buffer.writeu32(colours, (y * small + x) * 4, pr // 1 + pg // 1 * 256 + pb // 1 * 65536 + pa * 16777216)
		end
	end
	local last = -1
	for y = 0, whole - 1 do
		local row = math.clamp(y - gutter, 0, size - 1) * small // size
		if row == last then
			buffer.copy(out, y * whole * 4, out, (y - 1) * whole * 4, whole * 4)
			continue
		end
		last = row
		for x = 0, whole - 1 do
			buffer.writeu32(out, (y * whole + x) * 4, buffer.readu32(colours, (row * small + math.clamp(x - gutter, 0, size - 1) * small // size) * 4))
		end
	end
	return out
end

return Pixels
