--!strict
-- What happens in the world: particles, pieces of blocks, cracks, lids, pistons, fireworks, lightning and beams.
-- What each particle looks like is in shared/Puffs. Everything here is reused rather than made anew, and there's only
-- so much of it at once: a busy place looks a little emptier, but doesn't slow a phone down.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Models = require(Shared.Models)
local Puffs = require(Shared.Puffs)
local World = require(Shared.World)
local Entities = require(script.Parent.Entities)
local MeshPainter = require(script.Parent.MeshPainter)
local Renderer = require(script.Parent.Renderer)
local STUDS = Renderer.STUDS

local PICTURES: { [string]: string } = { -- these come with every copy of Roblox
	dot = "rbxasset://textures/particles/forcefield_glow_main.dds", smoke = "rbxasset://textures/particles/smoke_main.dds", spark = "rbxasset://textures/particles/sparkles_main.dds",
	fire = "rbxasset://textures/particles/fire_main.dds", ring = "rbxasset://textures/particles/explosion01_shockwave_main.dds",
}
local EMITTERS, CUBES, SAMPLES = 48, 160, 220 -- at once, at once, and blocks looked at each tick
local FAR = CFrame.new(0, 50000, 0) -- where cubes wait
local AWAY = 40 -- blocks; nobody sees a spark from further off
local STEPS: { { number } } = Models.STEP

type Vec = { number }
type Emitter = { part: Part, emitter: ParticleEmitter, key: string, free: number, frame: number }
type Cube = { part: Part, x: number, y: number, z: number, vx: number, vy: number, vz: number, fall: number, drag: number, till: number, rests: boolean }
type Skin = { parts: { BasePart }, places: { CFrame }, all: any, key: string } -- something drawn, around its own middle
type Crack = { x: number, y: number, z: number, stage: number, till: number, skin: Skin? }
type Lid = { x: number, y: number, z: number, state: number, facing: Vec, spins: boolean, open: number, wants: number, ends: number?, base: Skin?, top: Skin?, busy: boolean? }
type Slide = { x: number, y: number, z: number, way: Vec, since: number, state: number, skin: Skin?, shown: boolean? }
type Beam = { x: number, y: number, z: number, parts: { Part }, looks: string }

local Effects = {}
Effects.__index = Effects

function Effects.new(world: World.World, renderer: Renderer.Renderer, entities: Entities.Entities)
	local folder = Instance.new("Folder")
	folder.Name = "Effects"
	folder.Parent = workspace
	return setmetatable({
		world = world, renderer = renderer, entities = entities, folder = folder, painter = nil :: MeshPainter.MeshPainter?,
		emitters = {} :: { Emitter }, frame = 0, cubes = {} :: { Cube }, spare = {} :: { Part },
		drifts = {} :: { [number]: { Puffs.Drift } }, -- by block state
		skins = {} :: { [string]: { Skin } }, resting = 0, -- drawn before and free to use again
		cracks = {} :: { [number]: Crack }, lids = {} :: { [string]: Lid }, slides = {} :: { Slide }, beams = {} :: { [string]: Beam }, bolts = {} :: { { part: Part, till: number } },
		broken = {} :: { [string]: number }, -- what they broke themselves: that was already shown
		at = { 0, 0, 0 } :: Vec, looked = 0, ticks = 0, epoch = 0, gone = false, flash = 0,
		parts = {} :: { BasePart }, places = {} :: { CFrame },
	}, Effects)
end
export type Effects = typeof(Effects.new(nil :: any, nil :: any, nil :: any))

local function rgb(c: number): Color3 return Color3.fromRGB(c // 65536 % 256, c // 256 % 256, c % 256) end
local function between(a: number, b: number): number return a + (b - a) * math.random() end
local function spot(x: number, y: number, z: number): string return `{x},{y},{z}` end

local function solid(part: Part)
	part.Anchored, part.CanCollide, part.CanQuery, part.CanTouch, part.CastShadow = true, false, false, false, false
	part.Material = Enum.Material.SmoothPlastic
end

---------------------------------------------------------------- particles

local function near(self: Effects, x: number, y: number, z: number, reach: number): boolean
	local at = self.at
	return (x - at[1]) ^ 2 + (y - at[2]) ^ 2 + (z - at[3]) ^ 2 < reach * reach
end

-- One set up for this look, if there's any to be had. What's already in the air changes along with some of an
-- emitter's settings, so it only gets another look once that's gone.
local function emitter(self: Effects, key: string, p: Puffs.Puff, colour: number): Emitter?
	local now, best = os.clock(), nil :: Emitter?
	for _, e in self.emitters do
		if e.key == key and e.frame ~= self.frame then
			best = e
			break
		elseif e.free <= now and e.frame ~= self.frame and not best then best = e end
	end
	if not best then
		if #self.emitters >= EMITTERS then return nil end
		local part = Instance.new("Part")
		solid(part)
		part.Transparency = 1
		local new = Instance.new("ParticleEmitter")
		new.Enabled = false
		new.Shape = Enum.ParticleEmitterShape.Box
		new.ShapeStyle = Enum.ParticleEmitterShapeStyle.Volume
		new.Parent = part
		part.Parent = self.folder
		best = { part = part, emitter = new, key = "", free = 0, frame = -1 }
		table.insert(self.emitters, best :: Emitter)
	end
	local e = best :: Emitter
	if e.key ~= key then
		e.key = key
		local new = e.emitter
		new.Texture = PICTURES[p.look] or PICTURES.dot
		new.Color = if p.fade then ColorSequence.new(rgb(colour), rgb(p.fade)) else ColorSequence.new(rgb(colour))
		new.Size = NumberSequence.new(p.size * STUDS, p.size * p.grow * STUDS)
		new.Transparency = if p.look == "smoke" then NumberSequence.new(0.2, 1) else NumberSequence.new(0, if p.grow == 1 then 0 else 0.6)
		new.LightEmission = p.glow
		new.LightInfluence = 1 - p.glow
		new.Drag = p.drag
		new.Acceleration = Vector3.new(0, -p.fall * STUDS, 0)
		new.Lifetime = NumberRange.new(p.life[1], p.life[2])
		new.Rotation = if p.look == "smoke" then NumberRange.new(0, 360) else NumberRange.new(0, 0)
	end
	e.free, e.frame = now + p.life[2], self.frame
	return e
end

local function cube(self: Effects, x: number, y: number, z: number, v: Vec, size: number, colour: Color3, life: number, fall: number, shines: boolean?, drag: number?)
	if #self.cubes >= CUBES then return end
	local part = table.remove(self.spare)
	if not part then
		part = Instance.new("Part")
		solid(part :: Part);
		(part :: Part).Parent = self.folder
	end
	local new = part :: Part
	new.Size = Vector3.one * size * STUDS
	new.Color = colour
	new.CFrame = CFrame.new(self.renderer:at(x, y, z))
	new.Material = if shines then Enum.Material.Neon else Enum.Material.SmoothPlastic
	table.insert(self.cubes, { part = new, x = x, y = y, z = z, vx = v[1], vy = v[2], vz = v[3], fall = fall, drag = drag or 0.6, till = os.clock() + life, rests = false })
end

local function shade(c: number): Color3
	local by = between(0.75, 1.05)
	return Color3.fromRGB(math.min(255, c // 65536 * by), math.min(255, c // 256 % 256 * by), math.min(255, c % 256 * by))
end

-- Little pieces of a block. `out` is the side they come off, if it's only that.
local function pieces(self: Effects, x: number, y: number, z: number, spread: Vec, count: number, colour: number, p: Puffs.Puff, speed: number)
	for _ = 1, count do
		local v = { between(-1.4, 1.4) + between(-1, 1) * speed * 10, p.rise + between(0.5, 3) + math.random() * speed * 10, between(-1.4, 1.4) + between(-1, 1) * speed * 10 }
		cube(self, x + between(-1, 1) * spread[1], y + between(-1, 1) * spread[2], z + between(-1, 1) * spread[3], v, p.size * between(0.6, 1.3), shade(colour), between(p.life[1], p.life[2]), p.fall)
	end
end

-- A number of one kind. `spread` is how far around it, `speed` how fast they fly apart, in blocks per tick as Minecraft
-- has it; a count of 0 is a single one that goes the way `spread` says.
function Effects.puff(self: Effects, name: string, x: number, y: number, z: number, count: number, spread: Vec?, speed: number?, colour: number?, state: number?)
	if self.gone or not near(self, x, y, z, AWAY) then return end
	local p = Puffs.of(name)
	local s, fast = spread or { 0, 0, 0 }, speed or 0
	local tint = colour
	if p.hue then -- a note: how high it is says which colour
		local h = s[1] % 1
		local c = Color3.fromHSV((0.33 - h) % 1, 0.9, 1)
		tint, s, fast, count = math.floor(c.R * 255) * 65536 + math.floor(c.G * 255) * 256 + math.floor(c.B * 255), { 0, 0, 0 }, 0, 1
	end
	local look = if state then self.world:look(state) else nil
	if look and not look.air then tint = look.color end
	local which = tint or p.colour[math.random(#p.colour)]
	if p.look == "cube" then
		pieces(self, x, y, z, s, math.clamp(count, 1, 40), which, p, math.min(fast, 1))
		return
	end
	local way: Vector3? = nil
	if count == 0 then
		local v = Vector3.new(s[1], s[2], s[3]) * fast
		if v.Magnitude > 0.001 then way = v end
		s, count = { 0, 0, 0 }, 1
	end
	if p.many then
		count *= p.many
		local wide = p.wide or 1
		s = { s[1] + wide, s[2] + wide, s[3] + wide }
	end
	local e = emitter(self, `{name} {which}`, p, which)
	if not e then return end
	local at = self.renderer:at(x, y, z)
	local new = e.emitter
	e.part.Size = Vector3.new(math.max(0.05, s[1] * 2 * STUDS), math.max(0.05, s[2] * 2 * STUDS), math.max(0.05, s[3] * 2 * STUDS))
	if way then
		e.part.CFrame = CFrame.lookAt(at, at + way, if math.abs(way.Unit.Y) > 0.99 then Vector3.xAxis else Vector3.yAxis) * CFrame.Angles(-math.pi / 2, 0, 0)
		local v = way.Magnitude * 20 * STUDS
		new.Speed, new.SpreadAngle = NumberRange.new(v), Vector2.zero
	else
		e.part.CFrame = CFrame.new(at)
		if fast > 0 then new.Speed, new.SpreadAngle = NumberRange.new(0, fast * 30 * STUDS), Vector2.new(180, 180)
		else new.Speed, new.SpreadAngle = NumberRange.new(p.rise * 0.7 * STUDS, p.rise * 1.3 * STUDS), Vector2.new(12, 12) end
	end
	new:Emit(math.min(count, 80))
end

-- As the server says it: see `puff` in docs/protocol.md
function Effects.told(self: Effects, e: any)
	local at = e.at
	if e.n == "block" and e.b and e.c > 20 and (self.broken[spot(math.floor(at[1]), math.floor(at[2]), math.floor(at[3]))] or 0) > os.clock() then return end
	self:puff(e.n, at[1], at[2], at[3], e.c or 1, e.o, e.s, e.d, e.b)
end

-- They hit or break a block themselves: Minecraft leaves showing that to them
function Effects.chip(self: Effects, x: number, y: number, z: number, state: number, face: number)
	local d, look = STEPS[face + 1], self.world:look(state)
	if look.air or not d then return end
	local b = look.seen[1] or { 0, 0, 0, 1, 1, 1 }
	local at = {}
	for i = 1, 3 do
		at[i] = if d[i] == 0 then between(b[i], b[i + 3]) elseif d[i] > 0 then b[i + 3] + 0.06 else b[i] - 0.06
	end
	pieces(self, x + at[1], y + at[2], z + at[3], { 0, 0, 0 }, 1, look.color, Puffs.of("block"), 0)
end
function Effects.smash(self: Effects, x: number, y: number, z: number, state: number)
	self.broken[spot(x, y, z)] = os.clock() + 1.5
	local look = self.world:look(state)
	if look.air then return end
	pieces(self, x + 0.5, y + 0.5, z + 0.5, { 0.35, 0.35, 0.35 }, 24, look.color, Puffs.of("block"), 0)
end

-- What a runner's feet throw up
function Effects.run(self: Effects, x: number, y: number, z: number)
	local look = self.world:look(self.world:get(math.floor(x), math.floor(y - 0.2), math.floor(z)) or 0)
	if look.air or look.fluid or #look.solid == 0 then return end
	pieces(self, x, y + 0.1, z, { 0.25, 0, 0.25 }, 1, look.color, Puffs.of("block"), 0)
end

-- Some of the blocks around the player at random, as Minecraft does it: torches burn, portals swirl
local function drift(self: Effects)
	local world, at = self.world, self.at
	local bx, by, bz = math.floor(at[1]), math.floor(at[2]), math.floor(at[3])
	for _ = 1, SAMPLES do
		local x, y, z = bx + math.random(0, 14) - math.random(0, 14), by + math.random(0, 14) - math.random(0, 14), bz + math.random(0, 14) - math.random(0, 14)
		local state = world:get(x, y, z)
		if not state or state == 0 then continue end
		local gives = self.drifts[state]
		if not gives then
			gives = Puffs.block(world:look(state))
			self.drifts[state] = gives
		end
		for _, d in gives do
			if math.random() >= d.chance then continue end
			if d.kind == "lava" and d.y == 1 and not world:look(world:get(x, y + 1, z) or 0).air then continue end
			self:puff(d.kind, x + d.x + between(-d.wide, d.wide), y + d.y + between(-d.high, d.high), z + d.z + between(-d.wide, d.wide), 1)
		end
	end
	for _, f in self.entities.figures do
		local gives, drifting = Puffs.creature(f.kind), f.look.x
		if not gives and not drifting or f.look.h and not drifting or not near(self, f.at[1], f.at[2], f.at[3], AWAY) then continue end
		for _, g in gives or {} do
			if math.random() < g[2] then self:puff(g[1], f.at[1] + between(-0.5, 0.5) * f.wide, f.at[2] + math.random() * f.tall, f.at[3] + between(-0.5, 0.5) * f.wide, 1) end
		end
		if drifting and math.random() < 0.25 then
			self:puff("entity_effect", f.at[1] + between(-0.5, 0.5) * f.wide, f.at[2] + math.random() * f.tall, f.at[3] + between(-0.5, 0.5) * f.wide, 1, nil, nil, drifting[math.random(#drifting)])
		end
	end
end

---------------------------------------------------------------- blocks drawn by themselves

local function boxes(quads: { World.Box }, colour: number, clear: number): { BasePart }
	local parts = {}
	for _, b in quads do
		local part = Instance.new("Part")
		solid(part)
		part.Size = Vector3.new(b[4] - b[1], b[5] - b[2], b[6] - b[3]) * STUDS
		part.CFrame = CFrame.new(Vector3.new(b[1] + b[4] - 1, b[2] + b[5] - 1, b[3] + b[6] - 1) * (STUDS / 2))
		part.Color, part.Transparency = rgb(colour), clear
		table.insert(parts, part)
	end
	return parts
end

-- Something drawn before if there is one, or a new one. May wait, and gives nil if there's no room for it.
local function skin(self: Effects, key: string, quads: () -> { Models.Quad }?, plain: () -> { BasePart }): Skin?
	local list = self.skins[key]
	if list and #list > 0 then
		self.resting -= 1
		return table.remove(list)
	end
	local parts: { BasePart }, all = {}, nil :: any
	local painter = self.painter
	local faces = if painter then quads() else nil
	if painter and faces then
		local ok, drawing = pcall(function(): any return painter:thing(faces, function() end) end)
		if not ok then return nil end
		all = drawing
		for _, thing in drawing do if thing:IsA("BasePart") then table.insert(parts, thing) end end
	else
		parts = plain()
		all = parts
	end
	local places = {}
	for i, part in parts do places[i] = part.CFrame end
	return { parts = parts, places = places, all = all, key = key }
end

local function pose(self: Effects, s: Skin, cf: CFrame)
	for i, part in s.parts do
		part.CFrame = cf * s.places[i]
		if part.Parent ~= self.folder then part.Parent = self.folder end
	end
end

local function rest(self: Effects, s: Skin?)
	if not s then return end
	for _, part in s.parts do part.Parent = nil end
	if self.resting >= 60 then
		for _, thing in s.all do thing:Destroy() end
		return
	end
	self.resting += 1
	local list = self.skins[s.key] or {}
	self.skins[s.key] = list
	table.insert(list, s)
end

local function middle(self: Effects, x: number, y: number, z: number): CFrame
	return CFrame.new(self.renderer:at(x + 0.5, y + 0.5, z + 0.5))
end

-- Takes a block out of the world's own picture, or puts it back
local function hide(self: Effects, x: number, y: number, z: number, on: boolean)
	local key = spot(x, y, z)
	if (self.world.hidden[key] ~= nil) == on then return end
	self.world.hidden[key] = if on then { x, y, z } else nil
	self.renderer:block(x, y, z)
end

-- A block getting closer to breaking: 0 to 9, or less when it's over. `who` breaks it; -1 is the player
function Effects.crack(self: Effects, who: number, x: number, y: number, z: number, stage: number)
	local c = self.cracks[who]
	if c and (stage < 0 or c.x ~= x or c.y ~= y or c.z ~= z) then
		self.cracks[who] = nil
		rest(self, c.skin)
		c.skin, c = nil, nil
	end
	if stage < 0 then return end
	local new: Crack = c or { x = x, y = y, z = z, stage = -1, till = 0, skin = nil }
	new.till = os.clock() + 20
	self.cracks[who] = new
	if new.stage == stage then return end
	new.stage = stage
	local look = self.world:look(self.world:get(x, y, z) or 0)
	if look.air or #look.seen == 0 then return end
	local shape = {}
	for _, b in look.seen do table.insert(shape, table.concat(b, " ")) end
	task.spawn(function()
		local s = skin(self, `crack {stage} {table.concat(shape, "/")}`, function() return (self.painter :: MeshPainter.MeshPainter).models:cracks(look, stage) end, function()
			local bigger = {}
			for i, b in look.seen do bigger[i] = { b[1] - 0.004, b[2] - 0.004, b[3] - 0.004, b[4] + 0.004, b[5] + 0.004, b[6] + 0.004 } end
			return boxes(bigger, 0, 0.92 - stage * 0.05)
		end)
		if self.cracks[who] ~= new or new.stage ~= stage then
			rest(self, s)
			return
		end
		if s then
			rest(self, new.skin)
			new.skin = s
			pose(self, s, middle(self, x, y, z))
		end
	end)
end

local WAYS: { [string]: Vec } = { down = { 0, -1, 0 }, up = { 0, 1, 0 }, north = { 0, 0, -1 }, south = { 0, 0, 1 }, west = { -1, 0, 0 }, east = { 1, 0, 0 } }

-- Someone opens (1) or closes (0) a chest or a shulker box
function Effects.lid(self: Effects, x: number, y: number, z: number, looking: number)
	local key = spot(x, y, z)
	local l = self.lids[key]
	if l then
		l.wants = if looking > 0 then 1 else 0
		l.ends = nil
		return
	end
	local state = self.world:get(x, y, z)
	local look = self.world:look(state or 0)
	local spins = string.find(look.name, "shulker_box$") ~= nil
	if looking <= 0 or not state or not spins and not string.find(look.name, "chest$") then return end
	local facing = WAYS[string.match(look.properties or "", "facing=(%a+)") or ""] or (if spins then WAYS.up else WAYS.south)
	local new: Lid = { x = x, y = y, z = z, state = state, facing = facing, spins = spins, open = 0, wants = 1, ends = nil, base = nil, top = nil }
	self.lids[key] = new
	task.spawn(function()
		local opens = if spins then facing else WAYS.up
		local painter = self.painter
		local still: any, moves: any = nil, nil
		if painter then still, moves = painter.models:lid(look, opens) end
		local b = look.seen[1] or { 0, 0, 0, 1, 1, 1 }
		local at = b[2] + (b[5] - b[2]) * (if spins then 0.5 else 0.65)
		local base = skin(self, `base {state}`, function() return still end, function() return boxes({ { b[1], b[2], b[3], b[4], at, b[6] } }, look.color, 0) end)
		local top = skin(self, `top {state}`, function() return moves end, function() return boxes({ { b[1], at, b[3], b[4], b[5], b[6] } }, look.color, 0) end)
		if self.lids[key] ~= new or not base or not top then
			rest(self, base)
			rest(self, top)
			if self.lids[key] == new then self.lids[key] = nil end
			return
		end
		new.base, new.top = base, top
		hide(self, x, y, z, true)
	end)
end

local function drop(self: Effects, key: string, l: Lid)
	self.lids[key] = nil
	rest(self, l.base)
	rest(self, l.top)
	hide(self, l.x, l.y, l.z, false)
end

local function lids(self: Effects, dt: number)
	for key, l in self.lids do
		local base, top = l.base, l.top
		if not base or not top then continue end
		if self.world:get(l.x, l.y, l.z) ~= l.state then
			drop(self, key, l)
			continue
		end
		l.open = math.clamp(l.open + (if l.wants > 0 then 2 else -2) * dt, 0, 1)
		local cf = middle(self, l.x, l.y, l.z)
		pose(self, base, cf)
		local f = Vector3.new(l.facing[1], l.facing[2], l.facing[3])
		if l.spins then
			pose(self, top, cf * CFrame.fromAxisAngle(f, l.open * math.pi * 1.5) + f * (l.open * 0.5 * STUDS))
		else
			local hinge = CFrame.new((f * (-7 / 16) + Vector3.new(0, 1 / 16, 0)) * STUDS)
			pose(self, top, cf * hinge * CFrame.fromAxisAngle(f:Cross(Vector3.yAxis), (1 - (1 - l.open) ^ 3) * math.pi / 2) * hinge:Inverse())
		end
		if l.open == 0 and l.wants == 0 then -- the world's own picture of it needs a moment to come back
			hide(self, l.x, l.y, l.z, false)
			l.ends = l.ends or os.clock() + 0.3
			if os.clock() > l.ends :: number then drop(self, key, l) end
		elseif l.ends == nil then hide(self, l.x, l.y, l.z, true) end
	end
end

local MOVES_NOT: { [string]: boolean } = { obsidian = true, crying_obsidian = true, bedrock = true, respawn_anchor = true, reinforced_deepslate = true, moving_piston = true }

-- A piston at x, y, z pushes what's in front of it, or pulls it back. Only what's straight ahead: slime takes more along.
function Effects.slide(self: Effects, x: number, y: number, z: number, direction: number, out: boolean)
	local d = STEPS[direction + 1]
	if not d or not near(self, x, y, z, 24) then return end
	local moving: { { number } } = {}
	if out then
		for n = 1, 13 do
			local ax, ay, az = x + d[1] * n, y + d[2] * n, z + d[3] * n
			local state = self.world:get(ax, ay, az)
			local look = self.world:look(state or 0)
			if not state or look.replaceable or #look.solid == 0 or MOVES_NOT[look.name] then break end
			table.insert(moving, { ax, ay, az, state })
		end
		if #moving > 12 then return end
	else
		local sticky = self.world:look(self.world:get(x, y, z) or 0).name == "sticky_piston"
		local ax, ay, az = x + d[1] * 2, y + d[2] * 2, z + d[3] * 2
		local state = self.world:get(ax, ay, az)
		local look = self.world:look(state or 0)
		if not sticky or not state or look.air or #look.solid == 0 or MOVES_NOT[look.name] then return end
		table.insert(moving, { ax, ay, az, state })
	end
	if #self.slides + #moving > 24 then return end
	local way = if out then d else { -d[1], -d[2], -d[3] }
	for _, m in moving do
		local new: Slide = { x = m[1] + way[1], y = m[2] + way[2], z = m[3] + way[3], way = way, since = os.clock(), state = m[4], skin = nil }
		table.insert(self.slides, new)
		local look = self.world:look(m[4])
		task.spawn(function()
			local s = skin(self, `whole {m[4]}`, function() return Models.pick((self.painter :: MeshPainter.MeshPainter).models:shape(look), 0, 0, 0) end, function() return boxes(look.seen, look.color, 0) end)
			if table.find(self.slides, new) then new.skin = s else rest(self, s) end
		end)
	end
end

local function slides(self: Effects)
	local now = os.clock()
	for i = #self.slides, 1, -1 do
		local s = self.slides[i]
		local went = (now - s.since) / 0.15
		local name = self.world:look(self.world:get(s.x, s.y, s.z) or 0).name
		if went >= 1 and name ~= "moving_piston" or went > 5 then
			-- It's where it goes; the world's picture of that is on its way
			if went > 3 or not s.skin then
				table.remove(self.slides, i)
				rest(self, s.skin)
				continue
			end
		end
		local skinned = s.skin
		if skinned then
			local back = 1 - math.min(1, went)
			pose(self, skinned, middle(self, s.x - s.way[1] * back, s.y - s.way[2] * back, s.z - s.way[3] * back))
		end
	end
end

---------------------------------------------------------------- in the sky

-- A rocket goes off: [[shape, colours, colours after, trail, twinkle], ...]
function Effects.burst(self: Effects, at: Vec, stars: { any })
	if self.gone then return end
	local x, y, z = at[1], at[2], at[3]
	local first = stars[1] and stars[1][2][1] or 0xFFFFFF
	local flash = Puffs.of("flash")
	local lit = emitter(self, `flash {first}`, flash, first)
	if lit then
		lit.part.Size, lit.part.CFrame = Vector3.one * 0.05, CFrame.new(self.renderer:at(x, y, z))
		lit.emitter.Speed = NumberRange.new(0)
		lit.emitter:Emit(1)
	end
	for _, s in stars do
		local shape, colours, after = s[1], s[2], s[3]
		if #colours == 0 then colours = { 0x1E1B1B } end
		local points = Puffs.SHAPES[shape]
		if points then
			-- Turned any way around, so it isn't always seen from the side
			local turn = math.random() * 2 * math.pi
			for _, p in points do
				cube(self, x, y, z, { p[1] * math.cos(turn) * 11, p[2] * 11, p[1] * math.sin(turn) * 11 }, 0.16, rgb(colours[math.random(#colours)]), between(1.2, 1.8), 1.5, true, 1.6)
			end
			continue
		end
		local count = if shape == 1 then 160 else 70
		for i = 1, math.min(#colours, 3) do
			local fade = after[(i - 1) % math.max(#after, 1) + 1]
			local p = table.clone(Puffs.of("firework"))
			p.fade, p.size, p.drag = fade, if s[4] == 1 then 0.3 else 0.22, 2.2
			local e = emitter(self, `burst {colours[i]} {fade or ""} {s[4]} {s[5]}`, p, colours[i])
			if not e then continue end
			local new = e.emitter
			if s[5] == 1 then -- twinkles
				local keys = {}
				for k = 0, 10 do keys[k + 1] = NumberSequenceKeypoint.new(k / 10, if k > 4 and k % 2 == 1 then 1 else 0) end
				new.Transparency = NumberSequence.new(keys)
			end
			e.part.Size, e.part.CFrame = Vector3.one * 0.05, CFrame.new(self.renderer:at(x, y, z))
			local fast = (if shape == 1 then 16 elseif shape == 4 then 12 else 9) * STUDS
			-- A ball is as fast every way; a burst isn't
			new.Speed = if shape == 4 then NumberRange.new(fast * 0.2, fast * 1.2) else NumberRange.new(fast * 0.94, fast)
			new.SpreadAngle = if shape == 4 then Vector2.new(70, 70) else Vector2.new(180, 180)
			new:Emit(count // math.min(#colours, 3))
		end
	end
end

-- Lightning strikes: crooked, from the sky down to there
function Effects.bolt(self: Effects, at: Vec)
	local till = os.clock() + 0.3
	self.flash = till
	local ox, oz = 0, 0
	local from: Vector3 = self.renderer:at(at[1], at[2], at[3])
	for i = 1, 14 do
		ox += between(-2.5, 2.5)
		oz += between(-2.5, 2.5)
		local to: Vector3 = self.renderer:at(at[1] + ox, at[2] + i * 9, at[3] + oz)
		local part = Instance.new("Part")
		solid(part)
		part.Material = Enum.Material.Neon
		part.Color = Color3.fromRGB(214, 222, 255)
		part.Size = Vector3.new(0.35 * STUDS, 0.35 * STUDS, (to - from).Magnitude + 0.3)
		part.CFrame = CFrame.lookAt((from + to) / 2, to)
		part.Parent = self.folder
		table.insert(self.bolts, { part = part, till = till })
		from = to
	end
end

local BASES: { [string]: boolean } = { iron_block = true, gold_block = true, diamond_block = true, emerald_block = true, netherite_block = true }
local GLASS: { [string]: number } = {
	white = 0xF9FFFE, orange = 0xF9801D, magenta = 0xC74EBD, light_blue = 0x3AB3DA, yellow = 0xFED83D, lime = 0x80C71F, pink = 0xF38BAA, gray = 0x474F52,
	light_gray = 0x9D9D97, cyan = 0x169C9C, purple = 0x8932B8, blue = 0x3C44AA, brown = 0x835432, green = 0x5E7C16, red = 0xB02E26, black = 0x1D1D21,
}
local TOP = 320 -- where beams end, about: they go on far above anything built

-- Where a beacon is. Whether it shines is up to what's under and over it.
function Effects.beacon(self: Effects, x: number, y: number, z: number)
	local key = spot(x, y, z)
	self.beams[key] = self.beams[key] or { x = x, y = y, z = z, parts = {}, looks = "" }
end

local function dark(b: Beam)
	for _, part in b.parts do part:Destroy() end
	b.parts, b.looks = {}, ""
end

local function shine(self: Effects, key: string, b: Beam)
	local world = self.world
	local state = world:get(b.x, b.y, b.z)
	if not state or world:look(state).name ~= "beacon" then
		dark(b)
		if state or not world:hasChunk(b.x // 16, b.z // 16) then self.beams[key] = nil end
		return
	end
	local stands = true
	for dx = -1, 1 do
		for dz = -1, 1 do
			local under = world:get(b.x + dx, b.y - 1, b.z + dz)
			if under and not BASES[world:look(under).name] then stands = false end
		end
	end
	-- Each: from how high, and which colour
	local bits: { { number } } = { { b.y, 0xF9FFFE } }
	local coloured = false
	if stands then
		for y = b.y + 1, math.min(TOP, b.y + 200) do
			local over = world:get(b.x, y, b.z)
			if not over or over == 0 then continue end
			local look = world:look(over)
			local dye = string.match(look.name, "^(.-)_stained_glass")
			if dye and GLASS[dye] then
				local before, c = bits[#bits][2], GLASS[dye]
				if coloured then -- through more than one: half of each
					c = (before // 65536 + c // 65536) // 2 * 65536 + (before // 256 % 256 + c // 256 % 256) // 2 * 256 + (before % 256 + c % 256) // 2
				end
				coloured = true
				if c ~= before then table.insert(bits, { y, c }) end
			elseif look.opaque and look.name ~= "bedrock" then
				stands = false
				break
			end
		end
	end
	local looks = if stands then `{self.renderer.originX} {self.renderer.originZ}` else "none"
	if stands then for _, one in bits do looks ..= ` {one[1]} {one[2]}` end end
	if looks == b.looks then return end
	dark(b)
	b.looks = looks
	if not stands then return end
	for i, one in bits do
		local to = if bits[i + 1] then bits[i + 1][1] else math.max(TOP, b.y + 100) + 200
		for n = 1, 2 do
			local part = Instance.new("Part")
			solid(part)
			local wide = if n == 1 then 0.3 else 0.5
			part.Material = if n == 1 then Enum.Material.Neon else Enum.Material.SmoothPlastic
			part.Transparency = if n == 1 then 0.1 else 0.75
			part.Color = rgb(one[2])
			part.Size = Vector3.new(wide, to - one[1], wide) * STUDS
			part.CFrame = CFrame.new(self.renderer:at(b.x + 0.5, (one[1] + to) / 2, b.z + 0.5))
			part.Parent = self.folder
			table.insert(b.parts, part)
		end
	end
end

---------------------------------------------------------------- all of it

-- Another world: nothing from before
function Effects.clear(self: Effects)
	for who, c in self.cracks do self:crack(who, c.x, c.y, c.z, -1) end
	for key, l in self.lids do
		self.lids[key] = nil
		rest(self, l.base)
		rest(self, l.top)
	end
	for _, s in self.slides do rest(self, s.skin) end
	table.clear(self.slides)
	table.clear(self.world.hidden)
	for _, b in self.beams do dark(b) end
	table.clear(self.beams)
	for _, c in self.cubes do c.till = 0 end
	table.clear(self.drifts)
end

-- Every tick, with where the player is
function Effects.tick(self: Effects, x: number, y: number, z: number)
	self.at = { x, y, z }
	self.ticks += 1
	drift(self)
	if self.ticks % 20 == 0 then
		for key, b in self.beams do shine(self, key, b) end
		local now = os.clock()
		for key, till in self.broken do if now > till then self.broken[key] = nil end end
		for who, c in self.cracks do if now > c.till then self:crack(who, c.x, c.y, c.z, -1) end end
	end
end

local function rests(self: Effects, c: Cube): boolean
	local x, y, z = math.floor(c.x), math.floor(c.y), math.floor(c.z)
	local look = self.world:look(self.world:get(x, y, z) or 0)
	for _, b in look.solid do
		if c.x - x >= b[1] and c.x - x <= b[4] and c.z - z >= b[3] and c.z - z <= b[6] and c.y - y >= b[2] and c.y - y < b[5] then
			c.y = y + b[5] + 0.01
			return true
		end
	end
	return false
end

-- Every frame
function Effects.step(self: Effects, dt: number)
	self.frame += 1
	local now = os.clock()
	lids(self, dt)
	slides(self)
	for i = #self.bolts, 1, -1 do
		local b = self.bolts[i]
		if now > b.till then
			b.part:Destroy()
			table.remove(self.bolts, i)
		else b.part.Transparency = if math.random() < 0.3 then 0.7 else 0 end
	end
	if #self.cubes == 0 then return end
	local parts, places = self.parts, self.places
	table.clear(parts)
	table.clear(places)
	for i = #self.cubes, 1, -1 do
		local c = self.cubes[i]
		table.insert(parts, c.part)
		if now > c.till then
			table.insert(places, FAR)
			table.insert(self.spare, c.part)
			self.cubes[i] = self.cubes[#self.cubes]
			self.cubes[#self.cubes] = nil
			continue
		end
		if not c.rests then
			local keep = math.exp(-c.drag * dt)
			c.vy -= c.fall * dt
			c.vx, c.vy, c.vz = c.vx * keep, c.vy * keep, c.vz * keep
			c.x += c.vx * dt
			c.y += c.vy * dt
			c.z += c.vz * dt
			c.rests = c.vy < 0 and rests(self, c)
		end
		table.insert(places, CFrame.new(self.renderer:at(c.x, c.y, c.z)))
	end
	workspace:BulkMoveTo(parts, places, Enum.BulkMoveMode.FireCFrameChanged)
end

return Effects
