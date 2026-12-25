--!strict
-- Other players and mobs. For now plain boxes in the right size and colour, gliding between updates: how they'll look
-- isn't decided. Everything else about them is here (names, babies, hurt, invisible, dropped items), so a real model
-- only has to replace `build`. The server also says what they hold and wear (`look.w`), which boxes don't show.
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Aim = require(Shared.Aim)
local Icons = require(Shared.Icons)
local World = require(Shared.World)
local IconSheet = require(script.Parent.IconSheet)
local Renderer = require(script.Parent.Renderer)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any
local STUDS = Renderer.STUDS

-- See docs/protocol.md, `look`
type Look = { n: number?, v: number?, h: number?, s: number?, b: number?, c: number?, z: number?, p: number?, i: { any }?, w: any }
type Figure = {
	kind: string, model: Model, at: { number }, to: { number }, width: number, height: number, -- as Minecraft gives them
	wide: number, tall: number, -- with its size taken into account
	solid: boolean, word: number?, label: TextLabel?, user: number?, look: Look,
	parts: { [BasePart]: Color3 }, red: number?, dead: number?, swung: number?, walked: number,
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
-- Dyes, in Minecraft's order, for sheep
local WOOL = { [0] = 0xEDEBE4, 0xE5812B, 0xBE4DB4, 0x5AADD6, 0xF0C53A, 0x7FBF2E, 0xEE9CB4, 0x4A5055, 0x9B9C94, 0x2A8C93, 0x7D3BAF, 0x3B49A5, 0x7B5130, 0x5D7B24, 0xA93129, 0x23232A }
local UNTOUCHABLE: { [string]: boolean } = {}
for _, kind in { "item", "experience_orb", "arrow", "spectral_arrow", "trident", "falling_block", "lightning_bolt", "text_display", "item_display", "block_display", "marker", "area_effect_cloud", "evoker_fangs", "snowball", "egg", "ender_pearl",
	"eye_of_ender", "experience_bottle", "splash_potion", "lingering_potion", "small_fireball", "fishing_bobber", "firework_rocket", "llama_spit", "wind_charge", "breeze_wind_charge", "ominous_item_spawner" } do UNTOUCHABLE[kind] = true end
local UNSEEN: { [string]: boolean } = { text_display = true, marker = true, interaction = true, area_effect_cloud = true }
local PICTURED: { [string]: boolean } = {} -- shown as the picture of an item
for _, kind in { "item", "item_display", "snowball", "egg", "ender_pearl", "eye_of_ender", "experience_bottle", "splash_potion", "lingering_potion", "firework_rocket", "ominous_item_spawner", "item_frame", "glow_item_frame" } do PICTURED[kind] = true end

-- `words`: names, by number, once they've been checked. `stepped`: someone else's footstep.
function Entities.new(renderer: Renderer.Renderer, words: { [number]: string }, looks: { [number]: World.Look }, stepped: ({ number }) -> ())
	return setmetatable({ renderer = renderer, words = words, looks = looks, stepped = stepped, icons = nil :: IconSheet.IconSheet?, figures = {} :: { [number]: Figure }, me = -1 }, Entities)
end
export type Entities = typeof(Entities.new(nil :: any, nil :: any, nil :: any, nil :: any))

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

-- The figure as it looks now. The model's own part is at its feet, and everything turns around that.
local function build(self: Entities, f: Figure)
	local look = f.look
	local size = look.s or 1
	f.wide, f.tall = f.width * size, f.height * size
	f.parts = {}
	f.model:ClearAllChildren()
	local feet = Instance.new("Part")
	feet.Size = Vector3.one * 0.1
	feet.Transparency = 1
	feet.Anchored = true
	feet.CanCollide = false
	feet.CanQuery = false
	feet.CanTouch = false
	feet.Parent = f.model
	f.model.PrimaryPart = feet
	local item = look.i
	if look.h or UNSEEN[f.kind] then
		-- nothing to see but maybe a name
	elseif f.kind == "player" or f.kind == "mannequin" then
		box(f, Vector3.new(0.5, 0.7, 0.25) * size, 0.35 * size, Color3.fromRGB(70, 74, 88))
		box(f, Vector3.new(0.6, 0.7, 0.3) * size, 1.05 * size, Color3.fromRGB(240, 150, 60))
		box(f, Vector3.new(0.45, 0.4, 0.45) * size, 1.6 * size, Color3.fromRGB(235, 190, 150))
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
		local colour = COLOURS[f.kind] or OTHER
		if f.kind == "sheep" and not look.z then colour = rgb(WOOL[look.c or 0]) end
		local block = item and self.looks[item[2]]
		if block then colour = rgb(block.color) end
		box(f, Vector3.new(f.wide, f.tall, f.wide), f.tall / 2, colour)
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
		text.Text = self.words[word] or ""
		text.TextColor3 = Theme.text
		text.TextStrokeTransparency = 0.4
		text.TextWrapped = true
		text.Font = Theme.font
		text.TextSize = 16
		text.Parent = gui
		gui.Parent = f.model
		f.label = text
	end
end

function Entities.spawn(self: Entities, e: any)
	if e.e == self.me then return end
	self:despawn(e.e)
	local f: Figure = {
		kind = e.k, model = Instance.new("Model"), at = table.clone(e.at), to = e.at, width = e.wide or 0.6, height = e.tall or 1.8, wide = 0, tall = 0,
		solid = not UNTOUCHABLE[e.k], word = e.n, label = nil, user = e.u, look = {}, parts = {}, red = nil, dead = nil, swung = nil, walked = 0,
	}
	build(self, f)
	f.model.Parent = self.renderer.folder
	self.figures[e.e] = f
end

-- What changes often (its name) doesn't need it built again
local function shape(l: Look): string
	local i = l.i
	return `{l.h} {l.s} {l.c} {l.z} {l.v} {l.n ~= nil} {i and i[1]} {i and i[2]}`
end

function Entities.look(self: Entities, id: number, look: Look)
	local f = self.figures[id]
	if not f then return end
	local same = shape(f.look) == shape(look)
	f.look = look
	if not same then build(self, f) elseif f.label and not f.word and look.n then f.label.Text = self.words[look.n] or f.label.Text end
end

-- 1 swung, 2 got hurt, 3 died
function Entities.act(self: Entities, id: number, what: number)
	local f = self.figures[id]
	if not f then return end
	local now = os.clock()
	if what == 1 then f.swung = now
	elseif what == 2 then
		f.red = now + 0.3
		for part in f.parts do part.Color = Theme.bad end
	else f.dead = now end
end

function Entities.word(self: Entities, id: number, text: string)
	for _, f in self.figures do
		if f.label and (f.word or f.look.n) == id then f.label.Text = text end
	end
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

function Entities.despawn(self: Entities, id: number)
	local f = self.figures[id]
	if f then
		self.figures[id] = nil
		f.model:Destroy()
	end
end

-- Who is in the way of a look from `origin` (in blocks), and how far off
function Entities.aim(self: Entities, origin: { number }, direction: { number }, reach: number): (number?, number)
	local best: number?, nearest = nil, reach
	for id, f in self.figures do
		if not f.solid then continue end
		local x, y, z, half = f.at[1], f.at[2], f.at[3], f.wide / 2 + 0.05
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

function Entities.step(self: Entities, dt: number)
	local part, now = 1 - math.exp(-dt * 12), os.clock()
	for _, f in self.figures do
		local at, to = f.at, f.to
		if f.red and now > f.red then
			f.red = nil
			for p, colour in f.parts do p.Color = colour end
		end
		local dx, dz = to[1] - at[1], to[3] - at[3]
		local far = math.abs(dx) + math.abs(to[2] - at[2]) + math.abs(dz) > 16
		for i = 1, 3 do
			at[i] = if far then to[i] else at[i] + (to[i] - at[i]) * part
		end
		at[4] += ((to[4] - at[4] + 180) % 360 - 180) * part
		if f.kind == "player" and not far and math.abs(to[2] - at[2]) < 0.05 then
			f.walked += math.sqrt(dx * dx + dz * dz) * part
			if f.walked > 1.8 then
				f.walked = 0
				if f.look.p ~= 1 then self.stepped(at) end -- nobody hears people sneak
			end
		end
		local cf = CFrame.new(self.renderer:at(at[1], at[2], at[3])) * CFrame.Angles(0, math.rad(180 - at[4]), 0)
		local pose = f.look.p
		if f.dead then cf *= CFrame.Angles(0, 0, math.min(1, (now - f.dead) * 3) * math.pi / 2)
		elseif pose == 2 or pose == 3 then cf *= CFrame.Angles(-math.pi / 2, 0, 0) -- lying in bed, or swimming
		elseif f.swung and now - f.swung < 0.25 then cf *= CFrame.Angles(-0.25 * math.sin((now - f.swung) * 4 * math.pi), 0, 0)
		elseif pose == 1 then cf *= CFrame.new(0, -0.2 * STUDS, 0) end
		f.model:PivotTo(cf)
		-- Roblox hangs its speech bubbles on a player's own body, which stands nowhere until we put it here
		local friend = if f.user then Players:GetPlayerByUserId(f.user) else nil
		local body = friend and friend.Character and friend.Character.PrimaryPart
		if body then body.CFrame = cf + Vector3.new(0, f.tall * STUDS * 0.8, 0) end
	end
end

return Entities
