--!strict
-- Other players and mobs, as simple figures that glide between updates.
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Aim = require(ReplicatedStorage:WaitForChild("Shared").Aim)
local Renderer = require(script.Parent.Renderer)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any
local STUDS = Renderer.STUDS

type Figure = { model: Model, at: { number }, to: { number }, wide: number, tall: number, solid: boolean, word: number?, label: TextLabel? }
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
local UNTOUCHABLE: { [string]: boolean } = { item = true, experience_orb = true, arrow = true, spectral_arrow = true, falling_block = true, lightning_bolt = true, text_display = true, item_display = true, block_display = true, marker = true }

-- `words`: names, by number, once they've been checked
function Entities.new(renderer: Renderer.Renderer, words: { [number]: string })
	return setmetatable({ renderer = renderer, words = words, figures = {} :: { [number]: Figure }, me = -1 }, Entities)
end
export type Entities = typeof(Entities.new(nil :: any, nil :: any))

local function box(model: Model, size: Vector3, y: number, color: Color3): Part
	local part = Instance.new("Part")
	part.Size = size * STUDS
	part.CFrame = CFrame.new(0, y * STUDS, 0)
	part.Color = color
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.Material = Enum.Material.SmoothPlastic
	part.Parent = model
	return part
end

function Entities.spawn(self: Entities, e: any)
	if e.e == self.me then return end
	self:despawn(e.e)
	local model = Instance.new("Model")
	local wide, height = e.wide or 0.6, e.tall or 1.8
	local feet = Instance.new("Part") -- everything turns around this
	feet.Size = Vector3.one * 0.1
	feet.Transparency = 1
	feet.Anchored = true
	feet.CanCollide = false
	feet.CanQuery = false
	feet.CanTouch = false
	feet.Parent = model
	model.PrimaryPart = feet
	if e.k == "player" then
		box(model, Vector3.new(0.5, 0.7, 0.25), 0.35, Color3.fromRGB(70, 74, 88))
		box(model, Vector3.new(0.6, 0.7, 0.3), 1.05, Color3.fromRGB(240, 150, 60))
		box(model, Vector3.new(0.45, 0.4, 0.45), 1.6, Color3.fromRGB(235, 190, 150))
	else
		box(model, Vector3.new(wide, height, wide), height / 2, COLOURS[e.k] or OTHER)
	end
	local label: TextLabel? = nil
	if e.n then
		local gui = Instance.new("BillboardGui")
		gui.Size = UDim2.fromOffset(200, 24)
		gui.StudsOffsetWorldSpace = Vector3.new(0, (height + 0.4) * STUDS, 0)
		gui.MaxDistance = 64 * STUDS
		gui.Adornee = feet
		local text = Instance.new("TextLabel")
		label = text
		text.Size = UDim2.fromScale(1, 1)
		text.BackgroundTransparency = 1
		text.Text = self.words[e.n] or ""
		text.TextColor3 = Theme.text
		text.TextStrokeTransparency = 0.4
		text.Font = Theme.font
		text.TextSize = 16
		text.Parent = gui
		gui.Parent = model
	end
	model.Parent = self.renderer.folder
	self.figures[e.e] = { model = model, at = table.clone(e.at), to = e.at, wide = wide, tall = height, solid = not UNTOUCHABLE[e.k], word = e.n, label = label }
end

function Entities.word(self: Entities, id: number, text: string)
	for _, f in self.figures do
		if f.word == id and f.label then f.label.Text = text end
	end
end

function Entities.move(self: Entities, id: number, to: { number })
	local f = self.figures[id]
	if f then f.to = to end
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
	local part = 1 - math.exp(-dt * 12)
	for _, f in self.figures do
		local at, to = f.at, f.to
		local far = math.abs(to[1] - at[1]) + math.abs(to[2] - at[2]) + math.abs(to[3] - at[3]) > 16
		for i = 1, 3 do
			at[i] = if far then to[i] else at[i] + (to[i] - at[i]) * part
		end
		at[4] += ((to[4] - at[4] + 180) % 360 - 180) * part
		f.model:PivotTo(CFrame.new(self.renderer:at(at[1], at[2], at[3])) * CFrame.Angles(0, math.rad(180 - at[4]), 0))
	end
end

return Entities
