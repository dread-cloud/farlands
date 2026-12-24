--!strict
-- Other players and mobs, as simple figures that glide between updates.
local Renderer = require(script.Parent.Renderer)
local STUDS = Renderer.STUDS

type Figure = { model: Model, at: { number }, to: { number }, height: number }
local Entities = {}
Entities.__index = Entities

-- width, height in blocks, colour
local KINDS: { [string]: { any } } = {
	cow = { 0.9, 1.4, Color3.fromRGB(80, 60, 45) }, pig = { 0.9, 0.9, Color3.fromRGB(235, 160, 160) },
	sheep = { 0.9, 1.3, Color3.fromRGB(230, 230, 230) }, chicken = { 0.4, 0.7, Color3.fromRGB(245, 245, 245) },
	zombie = { 0.6, 1.95, Color3.fromRGB(75, 120, 65) }, skeleton = { 0.6, 1.99, Color3.fromRGB(200, 200, 200) },
	creeper = { 0.6, 1.7, Color3.fromRGB(90, 175, 80) }, spider = { 1.4, 0.9, Color3.fromRGB(50, 45, 45) },
	item = { 0.25, 0.25, Color3.fromRGB(250, 215, 100) },
}
local OTHER = { 0.6, 1.8, Color3.fromRGB(150, 150, 160) }

function Entities.new(renderer: Renderer.Renderer)
	return setmetatable({ renderer = renderer, figures = {} :: { [number]: Figure }, me = -1 }, Entities)
end
export type Entities = typeof(Entities.new(nil :: any))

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
	local kind = KINDS[e.k] or OTHER
	local height: number = kind[2]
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
		height = 1.8
		box(model, Vector3.new(0.5, 0.7, 0.25), 0.35, Color3.fromRGB(50, 60, 130))
		box(model, Vector3.new(0.6, 0.7, 0.3), 1.05, Color3.fromRGB(0, 150, 160))
		box(model, Vector3.new(0.45, 0.4, 0.45), 1.6, Color3.fromRGB(235, 190, 150))
	else
		box(model, Vector3.new(kind[1], height, kind[1]), height / 2, kind[3])
	end
	if e.n then
		local gui = Instance.new("BillboardGui")
		gui.Size = UDim2.fromOffset(200, 24)
		gui.StudsOffsetWorldSpace = Vector3.new(0, (height + 0.4) * STUDS, 0)
		gui.MaxDistance = 64 * STUDS
		gui.Adornee = feet
		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.Text = e.n
		label.TextColor3 = Color3.new(1, 1, 1)
		label.TextStrokeTransparency = 0.4
		label.Font = Enum.Font.GothamMedium
		label.TextSize = 16
		label.Parent = gui
		gui.Parent = model
	end
	model.Parent = self.renderer.folder
	self.figures[e.e] = { model = model, at = table.clone(e.at), to = e.at, height = height }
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
