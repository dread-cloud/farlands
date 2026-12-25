--!strict
--!native
-- Works out the faces of a block state from the data scripts/textures.py made. Plain Luau, no Roblox calls.
-- Directions count from 1 here: down, up, north, south, west, east.
local Art = require("./Art")
local World = require("./World")

-- One texture as it goes in the atlas: tinted, sometimes with a second one on top, sometimes with its holes filled
export type Cell = { key: string, texture: string?, tint: number, over: string?, overTint: number, fill: boolean }
export type Quad = {
	at: { number }, -- 4 corners, x y z each, in blocks, counterclockwise seen from the front
	uv: { number }, -- 4 pairs, 0 to 1 across the texture
	cell: Cell,
	layer: number, -- 1 solid, 2 has holes, 3 see-through, 4 flat and seen from both sides
	plant: boolean?, -- a tilted sheet: lit like the ground it stands on, or it looks too dark
	hidden: number, -- the direction of the neighbour that can hide it, or 0
	facing: number,
}
type Choice = { weight: number, quads: { Quad } }
export type Shape = { choices: { Choice }, total: number }

local Models = {}
Models.__index = Models
Models.STEP = { { 0, -1, 0 }, { 0, 1, 0 }, { 0, 0, -1 }, { 0, 0, 1 }, { -1, 0, 0 }, { 1, 0, 0 } }
local WHITE = 0xFFFFFF
local WATER = 0x3F76E4 -- with textures from outside; our own water is already blue

-- Which of x0 y0 z0 x1 y1 z1 each corner of each face takes
local CORNERS = {
	{ 1, 2, 6, 1, 2, 3, 4, 2, 3, 4, 2, 6 },
	{ 1, 5, 3, 1, 5, 6, 4, 5, 6, 4, 5, 3 },
	{ 4, 5, 3, 4, 2, 3, 1, 2, 3, 1, 5, 3 },
	{ 1, 5, 6, 1, 2, 6, 4, 2, 6, 4, 5, 6 },
	{ 1, 5, 3, 1, 2, 3, 1, 2, 6, 1, 5, 6 },
	{ 4, 5, 6, 4, 2, 6, 4, 2, 3, 4, 5, 3 },
}
-- Where a point (in sixteenths) falls on a texture that isn't turned with the block
local function straight(d: number, x: number, y: number, z: number): (number, number)
	if d == 1 then return x, 16 - z
	elseif d == 2 then return x, z
	elseif d == 3 then return 16 - x, 16 - y
	elseif d == 4 then return x, 16 - y
	elseif d == 5 then return z, 16 - y end
	return 16 - z, 16 - y
end

-- No textures from outside: everything is drawn our own way
Models.EMPTY = { textures = {}, items = {}, blocks = {}, models = {} }

function Models.new(data: any)
	return setmetatable({
		data = data, textures = data.textures :: { [string]: any }, items = data.items :: { [string]: any },
		cells = {} :: { [string]: Cell },
		shapes = {} :: { [World.Look]: Shape },
		fluids = {} :: { [string]: { Quad } },
	}, Models)
end
export type Models = typeof(Models.new(nil :: any))

function Models.cell(self: Models, texture: string?, tint: number, fill: boolean, over: string?, overTint: number?): Cell
	local key = `{texture or ""}|{tint}|{over or ""}|{overTint or 0}|{if fill then 1 else 0}`
	local cell = self.cells[key]
	if not cell then
		cell = { key = key, texture = texture, tint = tint, over = over, overTint = overTint or WHITE, fill = fill }
		self.cells[key] = cell
	end
	return cell
end

-- Minecraft tints these in code. The colours are those of plains.
local FIXED: { [string]: number } = {
	birch_leaves = 0x80A755, spruce_leaves = 0x619961, lily_pad = 0x208030, water_cauldron = WATER, bubble_column = WATER,
	attached_melon_stem = 0xE0C71C, attached_pumpkin_stem = 0xE0C71C, leaf_litter = 0xA37546,
}
function Models.tint(name: string, properties: { [string]: string }): number
	local fixed = FIXED[name]
	if fixed then return fixed end
	if name == "redstone_wire" then
		local power = (tonumber(properties.power) or 0) / 15
		return math.floor(255 * (power * 0.6 + (if power > 0 then 0.4 else 0.3))) * 65536 + math.floor(255 * math.max(0, power * power * 0.7 - 0.5)) * 256
	elseif string.find(name, "_stem$") then
		local age = tonumber(properties.age) or 7
		return age * 32 * 65536 + (255 - age * 8) * 256 + age * 4
	elseif string.find(name, "leaves$") or name == "vine" then
		return 0x77AB2F
	end
	return 0x91BD59
end

-- Plants whose flat item picture is grey until it's tinted
function Models.tinted(name: string): boolean
	return FIXED[name] ~= nil or name == "short_grass" or name == "tall_grass" or name == "fern" or name == "large_fern" or name == "vine"
end

local function turn(p: { number }, x: number, y: number, about: number)
	for _ = 1, x // 90 % 4 do
		p[2], p[3] = p[3], 2 * about - p[2]
	end
	for _ = 1, y // 90 % 4 do
		p[1], p[3] = 2 * about - p[3], p[1]
	end
end
local function turned(d: number, x: number, y: number): number
	if d < 1 then return 0 end
	local p = table.clone(Models.STEP[d])
	turn(p, x, y, 0)
	for i, step in Models.STEP do
		if step[1] == p[1] and step[2] == p[2] and step[3] == p[3] then return i end
	end
	return 0
end

-- Some boxes are tilted inside their model: flowers, torches on walls
local function tilt(p: { number }, r: any)
	local o = r.o
	for _, one in r.t do
		local axis = if one[1] == "x" then 1 elseif one[1] == "y" then 2 else 3
		local a, b = axis % 3 + 1, (axis + 1) % 3 + 1
		local angle = math.rad(one[2])
		local wide = if r.s == 1 then 1 / math.max(math.abs(math.cos(angle)), math.abs(math.sin(angle))) else 1
		local u, v = (p[a] - o[a]) * wide, (p[b] - o[b]) * wide
		p[a] = o[a] + u * math.cos(angle) - v * math.sin(angle)
		p[b] = o[b] + u * math.sin(angle) + v * math.cos(angle)
	end
end

local function add(self: Models, quads: { Quad }, made: Quad, texture: string, tint: number)
	-- Grass on the side of a grass block is a second face in the same place: paint it on the first instead.
	if tint ~= WHITE then
		for i, q in quads do
			if q.facing == made.facing and q.cell.texture and not q.cell.over then
				local same = true
				for n = 1, 12 do
					if math.abs(q.at[n] - made.at[n]) > 1e-4 then same = false end
				end
				if same then
					local both = table.clone(q)
					both.cell = self:cell(q.cell.texture, q.cell.tint, q.cell.fill, texture, tint)
					quads[i] = both
					return
				end
			end
		end
	end
	table.insert(quads, made)
end

-- One model, turned the way the block is. `leaves` are drawn without holes: far less to draw, and the
-- same as Minecraft's own "fast" leaves.
function Models.model(self: Models, quads: { Quad }, number: number, x: number, y: number, lock: boolean, tint: number, leaves: boolean)
	for _, box in self.data.models[number].e do
		-- A sheet with no thickness has the same picture front and back. One that's seen from both sides will do.
		local sheet = #box[7] == 2 and (box[1] == box[4] or box[2] == box[5] or box[3] == box[6]) and box[7][1][2] == box[7][2][2]
		for n, f in box[7] do
			if sheet and n == 2 then break end
			local d = f[1] + 1
			local facing = turned(d, x, y)
			local at, uv = table.create(12, 0), table.create(8, 0)
			for i = 0, 3 do
				local c = CORNERS[d]
				local p: { number } = { box[c[i * 3 + 1]], box[c[i * 3 + 2]], box[c[i * 3 + 3]] }
				if box[8] then tilt(p, box[8]) end
				turn(p, x, y, 8)
				at[i * 3 + 1], at[i * 3 + 2], at[i * 3 + 3] = p[1] / 16, p[2] / 16, p[3] / 16
				local corner = (i + f[7]) % 4
				local u, v = if corner < 2 then f[3] else f[5], if corner == 0 or corner == 3 then f[4] else f[6]
				if lock then u, v = straight(facing, p[1], p[2], p[3]) end
				uv[i * 2 + 1], uv[i * 2 + 2] = u / 16, v / 16
			end
			local colour = if f[9] >= 0 then tint else WHITE
			local kind = self.textures[f[2]][3]
			local fill = leaves and kind > 0
			add(self, quads, {
				at = at, uv = uv, cell = self:cell(f[2], colour, fill),
				layer = if sheet and kind < 2 then 4 elseif fill then 1 else kind + 1,
				hidden = turned(f[8] + 1, x, y), facing = facing, plant = sheet and box[8] ~= nil,
			}, f[2], colour)
		end
	end
end

-- Plain boxes with one texture (or just a colour): for blocks Minecraft draws in code, like chests.
function Models.boxes(self: Models, quads: { Quad }, boxes: { World.Box }, texture: string?, colour: number)
	local cell = self:cell(texture, if texture then WHITE else colour, false)
	local layer = if texture then self.textures[texture][3] + 1 else 1
	for _, b in boxes do
		for d, c in CORNERS do
			local at, uv = table.create(12, 0), table.create(8, 0)
			for i = 0, 3 do
				local x, y, z = b[c[i * 3 + 1]], b[c[i * 3 + 2]], b[c[i * 3 + 3]]
				at[i * 3 + 1], at[i * 3 + 2], at[i * 3 + 3] = x, y, z
				local u, v = straight(d, x * 16, y * 16, z * 16)
				uv[i * 2 + 1], uv[i * 2 + 2] = math.clamp(u / 16, 0, 1), math.clamp(v / 16, 0, 1)
			end
			local axis = (d - 1) // 2
			local side = if axis == 0 then b[if d == 1 then 2 else 5] elseif axis == 1 then b[if d == 3 then 3 else 6] else b[if d == 5 then 1 else 4]
			local edge = if d % 2 == 1 then side <= 0 else side >= 1
			table.insert(quads, { at = at, uv = uv, cell = cell, layer = layer, hidden = if edge then d else 0, facing = d })
		end
	end
end

-- Our own look (Art), for when there's no other
local function own(self: Models, quads: { Quad }, look: World.Look, has: { [string]: string })
	local style = Art.style(look, has)
	local function sheet(texture: string, at: { number }, plant: boolean)
		table.insert(quads, { at = at, uv = { 0, 0, 0, 1, 1, 1, 1, 0 }, cell = self:cell(texture, WHITE, false), layer = 4, hidden = 0, facing = if plant then 3 else 2, plant = plant })
	end
	if style.kind == "cross" then
		local a, b = 0.1, 0.9
		sheet(style.face[1], { a, 1, a, a, 0, a, b, 0, b, b, 1, b }, true)
		sheet(style.face[1], { b, 1, a, b, 0, a, a, 0, b, a, 1, b }, true)
	elseif style.kind == "flat" then
		local y = 1 / 16
		local at = if style.turn == 1 then { 0, y, 1, 1, y, 1, 1, y, 0, 0, y, 0 } else { 0, y, 0, 0, y, 1, 1, y, 1, 1, y, 0 }
		local up = style.slope
		if up then -- a rail going up a block
			for i = 0, 3 do
				local along = if up > 4 then at[i * 3 + 1] else at[i * 3 + 3]
				at[i * 3 + 2] += if up % 2 == 1 then 1 - along else along
			end
		end
		sheet(style.face[1], at, false)
	else
		local from = #quads + 1
		self:boxes(quads, look.seen, nil, look.color)
		for i = from, #quads do
			quads[i].cell = self:cell(style.face[quads[i].facing], WHITE, false)
			quads[i].layer = style.layer
		end
	end
end

local function properties(text: string?): { [string]: string }
	local found = {}
	for k, v in string.gmatch(text or "", "([%w_]+)=([%w_]+)") do
		found[k] = v
	end
	return found
end

-- Every way this block state can look; `pick` chooses one by where the block is.
function Models.shape(self: Models, look: World.Look): Shape
	local shape = self.shapes[look]
	if shape then return shape end
	local has = properties(look.properties)
	local tint = Models.tint(look.name, has)
	local leaves = string.find(look.name, "leaves$") ~= nil
	local choices: { Choice } = {}
	local particle: string? = nil
	local function build(options: { any }, onto: { Quad }?)
		for _, o in options do
			local quads = onto or {}
			self:model(quads, o[1], o[2], o[3], o[4] == 1, tint, leaves)
			particle = particle or self.data.models[o[1]].p
			if onto then return end
			if #quads > 0 then table.insert(choices, { weight = o[5], quads = quads }) end
		end
	end
	local block = self.data.blocks[look.name]
	if block and block.v then
		for _, v in block.v do
			local fits = true
			for k, want in v[1] do
				if has[k] ~= want then fits = false end
			end
			if fits then
				build(v[2])
				break
			end
		end
	elseif block then
		local quads: { Quad } = {}
		for _, part in block.m do
			for _, test in part[1] do
				local fits = true
				for k, any in test do
					if not table.find(any, has[k]) then fits = false end
				end
				if fits then
					build(part[2], quads)
					break
				end
			end
		end
		if #quads > 0 then table.insert(choices, { weight = 1, quads = quads }) end
	end
	if #choices == 0 and not look.unseen and #look.seen > 0 and not (look.fluid and #look.solid == 0) then
		local quads: { Quad } = {}
		if particle then self:boxes(quads, look.seen, particle, look.color) else own(self, quads, look, has) end
		choices = { { weight = 1, quads = quads } }
	end
	local total = 0
	for _, c in choices do
		total += c.weight
	end
	shape = { choices = choices, total = total }
	self.shapes[look] = shape
	return shape
end

-- The same block in other boxes: half of a chest, say
function Models.cut(self: Models, look: World.Look, boxes: { World.Box }): { Quad }
	local part = table.clone(look)
	part.seen = boxes
	local quads: { Quad } = {}
	local shape = self:shape(look)
	local whole = shape.choices[1]
	local first = whole and whole.quads[1]
	if first and first.cell.texture and self.textures[first.cell.texture] then self:boxes(quads, boxes, first.cell.texture, look.color)
	else own(self, quads, part, properties(look.properties)) end
	return quads
end

-- What opens: the part that stays and the part that moves. Real chests come as three boxes, and the first stays.
function Models.lid(self: Models, look: World.Look, facing: { number }): ({ Quad }, { Quad })
	local whole = self:shape(look).choices[1]
	if whole and #whole.quads == 18 and self.data.blocks[look.name] then return table.move(whole.quads, 1, 6, 1, {}), table.move(whole.quads, 7, 18, 1, {}) end
	local all = look.seen[1] or { 0, 0, 0, 1, 1, 1 }
	local stays, moves = table.clone(all), table.clone(all)
	local axis = if facing[1] ~= 0 then 1 elseif facing[2] ~= 0 then 2 else 3
	local part = if string.find(look.name, "shulker") then 0.5 else 0.65
	if facing[axis] > 0 then
		local at = all[axis] + (all[axis + 3] - all[axis]) * part
		stays[axis + 3], moves[axis] = at, at
	else
		local at = all[axis + 3] - (all[axis + 3] - all[axis]) * part
		stays[axis], moves[axis + 3] = at, at
	end
	return self:cut(look, { stays }), self:cut(look, { moves })
end

-- The cracks over a block, or nothing if there's no picture of them
function Models.cracks(self: Models, look: World.Look, stage: number): { Quad }?
	local texture = `block/destroy_stage_{stage}`
	if not self.textures[texture] then return nil end
	local quads: { Quad } = {}
	self:boxes(quads, look.seen, texture, WHITE)
	for _, q in quads do -- just over the block itself
		for i = 1, 12 do q.at[i] = 0.5 + (q.at[i] - 0.5) * 1.006 end
	end
	return quads
end

local NONE: { Quad } = {}
function Models.pick(shape: Shape, x: number, y: number, z: number): { Quad }
	local choices = shape.choices
	if #choices == 1 then return choices[1].quads end
	if #choices == 0 then return NONE end
	local h = (x % 4096 * 374761 + y % 4096 * 668265 + z % 4096 * 1274126) % 4294967296
	h = bit32.bxor(h, h // 8192) % 1048576 * 1274126177 % 4294967296 // 65536 % shape.total
	for _, c in choices do
		h -= c.weight
		if h < 0 then return c.quads end
	end
	return choices[1].quads
end

-- A block of water or lava, `height` of a block tall. One quad per direction.
function Models.fluid(self: Models, kind: string, height: number): { Quad }
	local key = `{kind}{height}`
	local quads = self.fluids[key]
	if not quads then
		quads = {}
		self:boxes(quads, { { 0, 0, 0, 1, height, 1 } }, nil, 0)
		local texture = `block/{kind}_still`
		local cell = if self.textures[texture] then self:cell(texture, if kind == "water" then WATER else WHITE, false)
			else self:cell(Art.name(kind, if kind == "water" then 0x3C97D6 else 0xE0612A), WHITE, false)
		for _, q in quads do
			q.cell = cell
			q.layer = if kind == "water" then 3 else 1
		end
		self.fluids[key] = quads
	end
	return quads
end

return Models
