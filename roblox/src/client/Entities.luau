--!strict
-- Other players and mobs, gliding between updates. Figures makes their bodies if the game has shapes for them;
-- otherwise, and for what it doesn't know, they're plain boxes in the right size and colour, which don't show what they
-- hold and wear (`look.w`).
local Debris = game:GetService("Debris")
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Aim = require(Shared.Aim)
local Mobs = require(Shared.Mobs)
local Ride = require(Shared.Ride)
local Icons = require(Shared.Icons)
local Spans = require(Shared.Spans)
local World = require(Shared.World)
local Figures = require(script.Parent.Figures)
local IconSheet = require(script.Parent.IconSheet)
local Maps = require(script.Parent.Maps)
local Renderer = require(script.Parent.Renderer)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any
local STUDS = Renderer.STUDS

-- See docs/protocol.md, `look`
type Look = { n: number?, v: number?, h: number?, s: number?, b: number?, c: number?, z: number?, p: number?, i: { any }?, w: any, k: { string }?, a: number?, o: { number }?, r: number?, y: { number }?, q: { any }?, m: { any }?, u: number?, f: number?, g: number?, x: { number }? }
type Figure = {
	kind: string, model: Model, at: { number }, to: { number }, width: number, height: number, -- as Minecraft gives them
	wide: number, tall: number, -- with its size taken into account
	solid: boolean, word: number?, label: TextLabel?, user: number?, look: Look,
	parts: { [BasePart]: Color3 }, red: number?, dead: number?, swung: number?, walked: number,
	body: Figures.Body?, order: {}?, -- which one it's waiting for: a new one means it no longer wants the old
	map: Maps.Hung?, hung: number?, -- a frame on a wall: the map in it, and the renderer's originX when it was put there
	pushes: number?, -- out of its place; 2 only from above
	glided: number, turned: number, -- for how many ticks, and how far they lean into a turn
	age: number, stride: number, speed: number, facing: number, -- see Figures.Pose; `facing` is where its body faces, `at` its head
}
local Entities = {}
Entities.__index = Entities

local COLOURS: { [string]: Color3 } = {
	cow = Color3.fromRGB(80, 60, 45), pig = Color3.fromRGB(235, 160, 160), sheep = Color3.fromRGB(230, 230, 230), chicken = Color3.fromRGB(245, 245, 245),
	horse = Color3.fromRGB(120, 80, 50), wolf = Color3.fromRGB(215, 210, 205), villager = Color3.fromRGB(150, 110, 85), iron_golem = Color3.fromRGB(215, 205, 190),
	zombie = Color3.fromRGB(75, 120, 65), skeleton = Color3.fromRGB(200, 200, 200), creeper = Color3.fromRGB(90, 175, 80), spider = Color3.fromRGB(50, 45, 45),
	enderman = Color3.fromRGB(25, 22, 30), drowned = Color3.fromRGB(85, 145, 140), husk = Color3.fromRGB(165, 145, 100), slime = Color3.fromRGB(120, 200, 100),
	squid = Color3.fromRGB(45, 65, 90), salmon = Color3.fromRGB(165, 60, 55), cod = Color3.fromRGB(180, 150, 110), bat = Color3.fromRGB(75, 60, 50),
	item = Color3.fromRGB(250, 215, 100), experience_orb = Color3.fromRGB(150, 230, 60), arrow = Color3.fromRGB(150, 130, 100), boat = Color3.fromRGB(150, 115, 65),
}
local OTHER = Color3.fromRGB(150, 150, 160)
local UNTOUCHABLE: { [string]: boolean } = {}
for _, kind in { "item", "experience_orb", "arrow", "spectral_arrow", "trident", "falling_block", "lightning_bolt", "text_display", "item_display", "block_display", "marker", "area_effect_cloud", "evoker_fangs", "snowball", "egg", "ender_pearl",
	"eye_of_ender", "experience_bottle", "splash_potion", "lingering_potion", "small_fireball", "fishing_bobber", "firework_rocket", "llama_spit", "wind_charge", "breeze_wind_charge", "ominous_item_spawner" } do UNTOUCHABLE[kind] = true end
local UNSEEN: { [string]: boolean } = { lightning_bolt = true, text_display = true, marker = true, interaction = true, area_effect_cloud = true }
local PICTURED: { [string]: boolean } = {} -- shown as the picture of an item
for _, kind in { "item", "item_display", "snowball", "egg", "ender_pearl", "eye_of_ender", "experience_bottle", "splash_potion", "lingering_potion", "firework_rocket", "ominous_item_spawner"} do PICTURED[kind] = true end

-- `words`: names, by number, once they've been checked. `stepped`: someone else's footstep.
function Entities.new(renderer: Renderer.Renderer, words: { [number]: string }, looks: { [number]: World.Look }, stepped: ({ number }) -> (), maps: Maps.Maps)
	return setmetatable({ renderer = renderer, words = words, looks = looks, maps = maps, stepped = stepped, icons = nil :: IconSheet.IconSheet?, bodies = nil :: Figures.Figures?, moving = {} :: { BasePart }, places = {} :: { CFrame }, turn = 0, figures = {} :: { [number]: Figure }, me = -1, mount = -1, team = nil :: string?, drive = nil :: { number }? }, Entities)
end
export type Entities = typeof(Entities.new(nil :: any, nil :: any, nil :: any, nil :: any, nil :: any))

local function rgb(c: number): Color3 return Color3.fromRGB(c // 65536, c // 256 % 256, c % 256) end

local function box(f: Figure, size: Vector3, y: number, color: Color3): Part
	local part = Instance.new("Part")
	part.Size = size * STUDS
	part.CFrame = CFrame.new(0, y * STUDS, 0)
	part.Color = color
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = Enum.Material.SmoothPlastic
	part.Parent = f.model
	f.parts[part] = color
	return part
end

local function undress(self: Entities, f: Figure)
	f.order = nil
	if f.body and self.bodies then self.bodies:drop(f.body) end
	f.body = nil
end

local function plain(self: Entities, f: Figure)
	local look = f.look
	local size = look.s or 1
	if f.kind == "player" or f.kind == "mannequin" then
		box(f, Vector3.new(0.5, 0.7, 0.25) * size, 0.35 * size, Color3.fromRGB(70, 74, 88))
		box(f, Vector3.new(0.6, 0.7, 0.3) * size, 1.05 * size, Color3.fromRGB(240, 150, 60))
		box(f, Vector3.new(0.45, 0.4, 0.45) * size, 1.6 * size, Color3.fromRGB(235, 190, 150))
		return
	end
	local colour = COLOURS[f.kind] or OTHER
	if f.kind == "sheep" and not look.z then colour = rgb(Mobs.DYES[look.c or 0]) end
	local block = look.i and self.looks[look.i[2]]
	if block then colour = rgb(block.color) end
	box(f, Vector3.new(f.wide, f.tall, f.wide), f.tall / 2, colour)
end

-- Gets it a real body, if there is one for it. The old one stays until then.
local function dress(self: Entities, f: Figure): boolean
	local bodies, look = self.bodies, f.look
	if not bodies then return false end
	local token = {}
	local function wanted(): boolean return f.order == token end
	local function done(body: Figures.Body?)
		undress(self, f)
		f.body = body
		if body then
			if f.red then bodies:tint(body, Theme.bad) end
			for _, p in body.parts do p.Parent = f.model end
			for _, w in body.wings do w.part.Parent = f.model end
		elseif not look.h then
			plain(self, f)
			if f.model.PrimaryPart then f.model:PivotTo(f.model.PrimaryPart.CFrame) end
		end
	end
	local name = bodies:name(f.kind, look)
	if name then
		if look.h and not look.w then return false end
		f.order = token
		bodies:dress(name, f.kind, look, self.looks, wanted, done)
	elseif (f.kind == "falling_block" and look.i) or f.kind == "tnt" then
		f.order = token
		bodies:block(f.kind, look.i and self.looks[look.i[2]], look.s or 1, wanted, done)
	else
		return false
	end
	return true
end

-- How big it is. Players get lower when they sneak, and much more so when they swim or glide
local function measure(f: Figure)
	local size, pose = f.look.s or 1, f.look.p
	f.wide, f.tall = f.width * size, f.height * size
	if f.kind == "player" then f.tall *= if pose == 1 then 1.5 / 1.8 elseif pose == 3 or pose == 5 then 0.6 / 1.8 else 1 end
end

local FRAMES: { [string]: Color3 } = { item_frame = Color3.fromRGB(143, 104, 62), glow_item_frame = Color3.fromRGB(95, 160, 140) }

-- A frame hangs flat on something, and `at` is its middle. Which way it faces is in how it's turned.
local function hangs(at: { number }): CFrame
	return CFrame.Angles(math.rad(at[5]), 0, 0) * CFrame.Angles(0, math.rad(180 - at[4]), 0)
end

local function frame(self: Entities, f: Figure)
	local look = f.look
	local item = look.i
	local map = item and item[3]
	if f.map then
		self.maps:drop(f.map)
		f.map = nil
	end
	f.model:ClearAllChildren()
	f.parts, f.hung = {}, nil
	local wide = if map then 1 else 0.75
	f.wide, f.tall = wide, wide
	local board = box(f, Vector3.new(wide, wide, 1 / 16), 0, FRAMES[f.kind])
	board.CFrame = CFrame.identity
	board.Transparency = if look.h then 1 else 0
	f.model.PrimaryPart = board
	if not item then return end
	local gui = Instance.new("SurfaceGui")
	gui.Face = Enum.NormalId.Front
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = if map then 128 / STUDS else 50
	gui.LightInfluence = if f.kind == "glow_item_frame" then 0 else 1
	gui.MaxDistance = 64 * STUDS
	gui.Parent = board
	if map then
		local hung = self.maps:hang(map, gui, true)
		hung.back.Rotation = (look.r or 0) % 4 * 90
		f.map = hung
	elseif self.icons then
		local icon = Instance.new("ImageLabel")
		icon.AnchorPoint = Vector2.new(0.5, 0.5)
		icon.Position = UDim2.fromScale(0.5, 0.5)
		icon.Size = UDim2.fromScale(0.5 / wide, 0.5 / wide)
		icon.Rotation = (look.r or 0) * 45
		icon.BackgroundTransparency = 1
		icon.BorderSizePixel = 0
		icon.ImageRectSize = Vector2.one * Icons.SIZE
		icon.Parent = gui
		self.icons:show({ icon = icon, wants = item[1] }, item[1], self.looks[item[2]])
	end
end

-- What it says over its head: the name in its team's colours, and for players perhaps a score under it
local function name(self: Entities, f: Figure)
	local label, look = f.label, f.look
	if not label then return end
	local q = look.q
	label.Visible = not q or not (q[1] == 1 or q[1] == 2 and q[2] ~= self.team or q[1] == 3 and q[2] == self.team)
	local styled = if look.n then self.words[look.n] else nil
	local text = Spans.escape(if f.word then self.words[f.word] or "" else "")
	if styled then text = Spans.rich(styled, look.y) end
	local m = look.m
	if m and #text > 0 then text ..= `\n{Spans.escape(`{if type(m[1]) == "table" then self.words[m[1][1]] or "" else m[1]} {self.words[m[2]] or ""}`)}` end
	if #text > 0 then label.Text = text end
end

-- Burning, and glowing so that it's seen through walls
local function lights(f: Figure)
	local feet, look = f.model.PrimaryPart, f.look
	if not feet then return end
	local fire = feet:FindFirstChild("Burns")
	if look.f and not fire then
		local new = Instance.new("ParticleEmitter")
		new.Name = "Burns"
		new.Texture = "rbxasset://textures/particles/fire_main.dds"
		new.LightEmission, new.LightInfluence = 0.8, 0
		new.Rate = math.clamp(18 * f.wide * f.tall, 8, 50)
		new.Lifetime = NumberRange.new(0.5, 0.9)
		new.Speed = NumberRange.new(f.tall * 1.1 * STUDS, f.tall * 1.6 * STUDS)
		new.SpreadAngle = Vector2.new(14, 14)
		new.Size = NumberSequence.new(f.wide * 0.9 * STUDS, 0.1)
		new.Transparency = NumberSequence.new(0.2, 1)
		new.Parent = feet
	elseif fire and not look.f then fire:Destroy() end
	local glow = f.model:FindFirstChild("Glows")
	if look.g and not glow then
		local new = Instance.new("Highlight")
		new.Name = "Glows"
		new.FillTransparency = 1
		new.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
		new.Adornee = f.model
		new.Parent = f.model
		glow = new
	elseif glow and not look.g then glow:Destroy() end
	if look.g and glow then (glow :: Highlight).OutlineColor = if look.y and look.y[3] then rgb(look.y[3]) else Color3.new(1, 1, 1) end -- its team's colour
end

-- The figure as it looks now. The model's own part is at its feet, and everything turns around that.
local function build(self: Entities, f: Figure)
	if FRAMES[f.kind] then return frame(self, f) end
	local look = f.look
	measure(f)
	f.parts = {}
	local keep: { [Instance]: boolean } = {}
	local dressed = not UNSEEN[f.kind] and dress(self, f)
	if not dressed then undress(self, f) end
	if f.body then
		for _, p in f.body.parts do keep[p] = true end
		for _, w in f.body.wings do keep[w.part] = true end
	end
	local before = if f.model.PrimaryPart then f.model.PrimaryPart.CFrame else nil
	for _, child in f.model:GetChildren() do
		if not keep[child] then child:Destroy() end
	end
	local feet = Instance.new("Part")
	feet.Size = Vector3.one * 0.1
	feet.Transparency = 1
	feet.Anchored = true
	feet.CanCollide = false
	feet.CanQuery = false
	feet.CanTouch = false
	if before then feet.CFrame = before end
	feet.Parent = f.model
	f.model.PrimaryPart = feet
	local item = look.i
	if look.h or UNSEEN[f.kind] or dressed then
		-- nothing to see but maybe a name, or its body is on its way
	elseif item and PICTURED[f.kind] and self.icons then
		local gui = Instance.new("BillboardGui")
		gui.Size = UDim2.fromScale(0.45 * STUDS, 0.45 * STUDS)
		gui.StudsOffsetWorldSpace = Vector3.new(0, math.max(0.3, f.tall / 2) * STUDS, 0)
		gui.MaxDistance = 40 * STUDS
		gui.Adornee = feet
		local icon = Instance.new("ImageLabel")
		icon.Size = UDim2.fromScale(1, 1)
		icon.BackgroundTransparency = 1
		icon.BorderSizePixel = 0
		icon.ImageRectSize = Vector2.one * Icons.SIZE
		icon.Parent = gui
		gui.Parent = f.model
		self.icons:show({ icon = icon, wants = item[1] }, item[1], self.looks[item[2]])
	else
		plain(self, f)
	end
	-- Players are always named; anything else if it has been given a name to show
	f.label = nil
	local word = f.word or (if look.v or look.h then look.n else nil)
	if word then
		local gui = Instance.new("BillboardGui")
		gui.Size = UDim2.fromOffset(220, 60)
		gui.StudsOffsetWorldSpace = Vector3.new(0, ((if f.kind == "text_display" then 0 else f.tall) + 0.4) * STUDS, 0)
		gui.MaxDistance = 64 * STUDS
		gui.Adornee = feet
		local text = Instance.new("TextLabel")
		text.Size = UDim2.fromScale(1, 1)
		text.BackgroundTransparency = 1
		text.RichText = true
		text.TextColor3 = Theme.text
		text.TextStrokeTransparency = 0.4
		text.TextWrapped = true
		text.Font = Theme.font
		text.TextSize = 16
		text.Parent = gui
		gui.Parent = f.model
		f.label = text
		name(self, f)
	end
end

function Entities.spawn(self: Entities, e: any)
	if e.e == self.me then return end
	self:despawn(e.e)
	local f: Figure = {
		kind = e.k, model = Instance.new("Model"), at = table.clone(e.at), to = e.at, width = e.wide or 0.6, height = e.tall or 1.8, wide = 0, tall = 0,
		solid = not UNTOUCHABLE[e.k], word = e.n, label = nil, user = e.u, look = {}, parts = {}, red = nil, dead = nil, swung = nil, walked = 0,
		map = nil, hung = nil, pushes = e.x, body = nil, order = nil, glided = 0, turned = 0, age = math.random() * 1000, stride = 0, speed = 0, facing = e.at[4],
	}
	build(self, f)
	f.model.Parent = self.renderer.folder
	self.figures[e.e] = f
end

local SLOTS = { "main_hand", "off_hand", "helmet", "chestplate", "leggings", "boots", "body", "saddle" }

-- What changes often (its name) doesn't need it built again
local function shape(l: Look): string
	local i = l.i
	local all = { `{l.h} {l.s} {l.c} {l.z} {l.v} {l.b} {l.a} {l.p == 4} {l.p == 1} {l.p == 3 or l.p == 5} {l.n ~= nil} {i and i[1]} {i and i[2]} {i and i[3]} {l.r}`, table.concat(l.k or {}, "/") }
	for _, slot in SLOTS do
		local worn = l.w and l.w[slot]
		table.insert(all, if worn then `{worn[1]} {worn[2]}` else "")
	end
	return table.concat(all, ",")
end

function Entities.look(self: Entities, id: number, look: Look)
	local f = self.figures[id]
	if not f then return end
	local same = shape(f.look) == shape(look)
	f.look = look
	if not FRAMES[f.kind] then measure(f) end
	if not same then build(self, f) else name(self, f) end
	lights(f)
end

-- Little sparks where it was hit well
local function sparks(f: Figure, colour: Color3)
	local feet = f.model.PrimaryPart
	if not feet then return end
	local at = Instance.new("Attachment")
	at.Position = Vector3.new(0, f.tall / 2 * STUDS, 0)
	local e = Instance.new("ParticleEmitter")
	e.Enabled = false
	e.Color = ColorSequence.new(colour)
	e.LightEmission = 0.6
	e.Lifetime = NumberRange.new(0.3, 0.6)
	e.Speed = NumberRange.new(4, 9)
	e.SpreadAngle = Vector2.new(180, 180)
	e.Acceleration = Vector3.new(0, -14, 0)
	e.Size = NumberSequence.new(0.35, 0)
	e.Parent = at
	at.Parent = feet
	e:Emit(14)
	Debris:AddItem(at, 1)
end

-- 1 swung, 2 got hurt, 3 died, 4 hit where it hurts, 5 hit by something enchanted
function Entities.act(self: Entities, id: number, what: number)
	local f = self.figures[id]
	if not f then return end
	local now = os.clock()
	if what == 1 then f.swung = now
	elseif what == 2 then
		f.red = now + 0.3
		for part in f.parts do part.Color = Theme.bad end
		if f.body and self.bodies then self.bodies:tint(f.body, Theme.bad) end
	elseif what == 3 then f.dead = now
	else sparks(f, if what == 5 then Theme.magic else Theme.accent) end
end

function Entities.word(self: Entities, id: number)
	for _, f in self.figures do
		if f.label and (f.word == id or f.look.n == id or f.look.m and (f.look.m[2] == id or type(f.look.m[1]) == "table" and f.look.m[1][1] == id)) then name(self, f) end
	end
end

-- Which team they're in themselves: some names are only for that, or only for the others
function Entities.side(self: Entities, team: string?)
	if team == self.team then return end
	self.team = team
	for _, f in self.figures do name(self, f) end
end

function Entities.move(self: Entities, id: number, to: { number })
	local f = self.figures[id]
	if f then f.to = to end
end

-- To hang a speech bubble on
function Entities.part(self: Entities, id: number): BasePart?
	local f = self.figures[id]
	return f and f.model.PrimaryPart
end

function Entities.kind(self: Entities, id: number): string
	local f = self.figures[id]
	return if f then f.kind else ""
end

-- What the player can't walk through
function Entities.bumps(self: Entities, feet: number): { World.Box }
	local list = {}
	for id, f in self.figures do
		if id == self.mount or f.dead then continue end
		local b = World.bump(f.kind, f.to, f.wide, f.tall, feet)
		if b then table.insert(list, b) end
	end
	return list
end

-- Those close by who push others away
function Entities.crowd(self: Entities, at: { x: number, y: number, z: number }): { { number } }
	local list = {}
	for id, f in self.figures do
		if not f.pushes or id == self.mount or f.dead or f.look.o then continue end
		local to = f.to
		if math.abs(to[1] - at.x) > 5 or math.abs(to[3] - at.z) > 5 or math.abs(to[2] - at.y) > 5 then continue end
		local boat = f.pushes == 2
		table.insert(list, { to[1], to[2], to[3], f.wide / 2 + (if boat then 0.2 else 0), f.tall, if boat then 1 else 0 })
	end
	return list
end

-- Where one is drawn right now, and which way its body faces
function Entities.spot(self: Entities, id: number): ({ number }?, number)
	local f = self.figures[id]
	if not f then return nil, 0 end
	return f.at, if f.body and f.body.rig.heads then f.facing else f.at[4]
end

function Entities.despawn(self: Entities, id: number)
	local f = self.figures[id]
	if f then
		self.figures[id] = nil
		undress(self, f)
		if f.map then self.maps:drop(f.map) end
		f.model:Destroy()
	end
end

-- Who is in the way of a look from `origin` (in blocks), and how far off
function Entities.aim(self: Entities, origin: { number }, direction: { number }, reach: number): (number?, number)
	local best: number?, nearest = nil, reach
	for id, f in self.figures do
		if not f.solid or id == self.mount then continue end
		local x, y, z, half = f.at[1], f.at[2], f.at[3], f.wide / 2 + 0.05
		if FRAMES[f.kind] then
			local out = hangs(f.at).LookVector
			local a, b, c = 0.03 + (1 - math.abs(out.X)) * (half - 0.05), 0.03 + (1 - math.abs(out.Y)) * (half - 0.05), 0.03 + (1 - math.abs(out.Z)) * (half - 0.05)
			local hit = Aim.box(origin, direction, { x - a, y - b, z - c, x + a, y + b, z + c }, nearest)
			if hit then best, nearest = id, hit end
			continue
		end
		local hit = Aim.box(origin, direction, { x - half, y, z - half, x + half, y + f.tall, z + half }, nearest)
		if hit then best, nearest = id, hit end
	end
	return best, nearest
end

function Entities.clear(self: Entities)
	for id in table.clone(self.figures) do
		self:despawn(id)
	end
end

local function between(from: number, to: number): number return (to - from + 180) % 360 - 180 end

-- Its legs and body, the way Minecraft works them out: they follow where it goes, and its head can only turn so far
local function stride(f: Figure, body: Figures.Body, dx: number, dz: number, dt: number)
	local ticks = math.max(dt * 20, 0.001)
	local far = math.sqrt(dx * dx + dz * dz) / ticks
	f.age += ticks
	local rides = f.look.p == 4 or f.look.p == 5 or f.dead ~= nil
	f.speed += ((if rides then 0 else math.min(far * 4, 1)) - f.speed) * (1 - 0.6 ^ ticks)
	f.stride += f.speed * ticks * (if f.look.b then 3 else 1)
	if not body.rig.heads then
		f.facing = f.at[4]
		return
	end
	local ease = 1 - 0.7 ^ ticks
	if far > 0.02 and not rides then
		local way = math.deg(math.atan2(-dx, dz))
		if math.abs(between(way, f.at[4])) > 95 then way += 180 end -- it walks backwards
		f.facing += between(f.facing, way) * ease
	elseif f.kind ~= "player" then
		f.facing += between(f.facing, f.at[4]) * ease * 0.3
	end
	local turned = between(f.facing, f.at[4])
	f.facing += turned - math.clamp(turned, -50, 50)
end

-- Which hand is busy, and with what
local function aims(l: Look): { any }?
	local hand = l.u
	local held = if hand and l.w then l.w[if hand == 1 then "main_hand" else "off_hand"] else nil
	return if held then { hand, held[1] } else nil
end

function Entities.step(self: Entities, dt: number)
	local part, now = 1 - math.exp(-dt * 12), os.clock()
	local bodies, moving, places = self.bodies, self.moving, self.places
	table.clear(moving)
	table.clear(places)
	if bodies then bodies:step() end
	self.turn += 1
	local eye = workspace.CurrentCamera and workspace.CurrentCamera.CFrame.Position or Vector3.zero
	local function one(id: number, f: Figure)
		if FRAMES[f.kind] then
			if f.hung == self.renderer.originX and f.at == f.to then return end
			f.hung, f.at = self.renderer.originX, f.to
			f.model:PivotTo(CFrame.new(self.renderer:at(f.to[1], f.to[2], f.to[3])) * hangs(f.to))
			return
		end
		local at, to = f.at, f.to
		if f.red and now > f.red then
			f.red = nil
			for p, colour in f.parts do p.Color = colour end
			if f.body and bodies then bodies:tint(f.body, Color3.new(1, 1, 1)) end
		end
		local dx, dz = to[1] - at[1], to[3] - at[3]
		local far = math.abs(dx) + math.abs(to[2] - at[2]) + math.abs(dz) > 16
		local on, seat = f.look.o, nil :: { number }?
		if on then
			local under, yaw = self:spot(on[1])
			local vehicle = self.figures[on[1]]
			if under then
				local s = Ride.seat({ seat = { on[2], on[3], on[4] } } :: any, { x = under[1], y = under[2], z = under[3] }, yaw)
				seat = { s.x, s.y, s.z }
				if not string.find(vehicle.kind, "minecart", 1, true) then f.facing = yaw end
			end
		end
		local drive = if id == self.mount then self.drive else nil
		if drive then -- the player steers it, so it's exactly where they are
			dx, dz = drive[1] - at[1], drive[3] - at[3]
			far = math.abs(dx) + math.abs(dz) > 16
			at[1], at[2], at[3], at[4], at[5] = drive[1], drive[2], drive[3], drive[4], drive[5]
			f.facing = drive[4]
			f.to = table.clone(at)
		else
			for i = 1, 3 do
				at[i] = if seat then seat[i] elseif far then to[i] else at[i] + (to[i] - at[i]) * part
			end
			at[4] += between(at[4], to[4]) * part
			at[5] += (to[5] - at[5]) * part
		end
		if f.kind == "player" and not seat and not far and math.abs(to[2] - at[2]) < 0.05 then
			f.walked += math.sqrt(dx * dx + dz * dz) * part
			if f.walked > 1.8 then
				f.walked = 0
				if f.look.p ~= 1 then self.stepped(at) end -- nobody hears people sneak
			end
		end
		local body = f.body
		if body then
			if far then dx, dz = 0, 0 end
			stride(f, body, if drive then dx else dx * part, if drive then dz else dz * part, dt)
		end
		local gliding = f.look.p == 5 and not f.dead
		if gliding or (body and #body.wings > 0) then
			-- What moves it towards where it is going, which stands in for its speed
			local ticks = math.max(dt * 20, 0.001)
			local dy = if far or seat then 0 else to[2] - at[2]
			local flat = math.sqrt(dx * dx + dz * dz)
			f.glided = if gliding then f.glided + ticks else 0
			if gliding then
				f.facing = at[4]
				local x, z = -math.sin(math.rad(at[4])), math.cos(math.rad(at[4]))
				local lean = if flat > 0.01 then math.sign(dx * z - dz * x) * math.acos(math.min(1, math.abs(dx * x + dz * z) / flat)) else 0
				f.turned += (lean - f.turned) * part
			else f.turned = 0 end
			if body then
				local long = math.sqrt(flat * flat + dy * dy)
				local want = Mobs.spread(gliding, f.look.p == 1, if long > 0.01 then math.max(0, -dy / long) else 0)
				local s, ease = body.spread, 1 - 0.7 ^ ticks
				body.spread = { s[1] + (want[1] - s[1]) * ease, s[2] + (want[2] - s[2]) * ease, s[3] + (want[3] - s[3]) * ease, s[4] + (want[4] - s[4]) * ease }
			end
		else f.glided = 0 end
		local yaw = if not body then 180 - at[4] elseif body.backwards then at[4] - 180 else 180 - f.facing
		local cf = CFrame.new(self.renderer:at(at[1], at[2], at[3])) * CFrame.Angles(0, math.rad(yaw), 0)
		local pose = f.look.p
		if f.dead then cf *= CFrame.Angles(0, 0, math.min(1, (now - f.dead) * 3) * math.pi / 2)
		elseif gliding then cf *= CFrame.Angles(-math.min(1, f.glided * f.glided / 100) * math.rad(90 + at[5]), 0, 0) * CFrame.Angles(0, f.turned, 0) -- head first
		elseif pose == 2 or pose == 3 then cf *= CFrame.Angles(-math.pi / 2, 0, 0) -- lying in bed, or swimming
		elseif not body and f.swung and now - f.swung < 0.25 then cf *= CFrame.Angles(-0.25 * math.sin((now - f.swung) * 4 * math.pi), 0, 0)
		elseif pose == 1 and not body then cf *= CFrame.new(0, -0.2 * STUDS, 0) end
		if body and bodies then
			-- What's far away moves its legs less often
			local away = (cf.Position - eye).Magnitude / STUDS
			if away < 24 or (self.turn + id) % (if away < 48 then 3 else 8) == 0 or body.poses[1] == CFrame.identity then
				local swing = if f.swung then (now - f.swung) / body.rig.hits else 1
				local steady = body.backwards or not body.rig.heads
				bodies:pose(body, { age = f.age, walked = f.stride, speed = f.speed, hit = if swing < 1 then swing else nil, yaw = if steady then 0 else math.rad(between(f.facing, at[4])), pitch = if gliding then -math.pi / 4 else math.rad(at[5]), using = aims(f.look) })
			end
			bodies:place(body, cf, moving, places)
			table.insert(moving, f.model.PrimaryPart :: BasePart)
			table.insert(places, cf)
		else
			f.model:PivotTo(cf)
		end
		-- Roblox hangs its speech bubbles on a player's own body, which stands nowhere until we put it here
		local friend = if f.user then Players:GetPlayerByUserId(f.user) else nil
		local own = friend and friend.Character and friend.Character.PrimaryPart
		if own then own.CFrame = cf + Vector3.new(0, f.tall * STUDS * 0.8, 0) end
	end
	-- Riders after what they're on
	for id, f in self.figures do if not f.look.o then one(id, f) end end
	for id, f in self.figures do if f.look.o then one(id, f) end end
	if #moving > 0 then workspace:BulkMoveTo(moving, places, Enum.BulkMoveMode.FireCFrameChanged) end
end

return Entities
