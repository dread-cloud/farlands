--!strict
-- One square with an item in it: in the row on screen, in the bag, in a chest, in the list of things to make.
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Art = require(Shared.Art)
local Bag = require(Shared.Bag)
local Icons = require(Shared.Icons)
local World = require(Shared.World)
local IconSheet = require(script.Parent.IconSheet)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any

local SlotView = {}
export type View = {
	button: TextButton, icon: ImageLabel, count: TextLabel, name: TextLabel, wear: Frame, fill: Frame, magic: Frame, wait: Frame, edge: UIStroke,
	wants: string?, -- the picture that belongs here now (see IconSheet)
	shown: { any }?,
}

function SlotView.make(class: string, parent: Instance?, props: { [string]: any }): any
	local i = Instance.new(class) :: any
	for k, v in props do
		i[k] = v
	end
	i.Parent = parent
	return i
end
local make = SlotView.make

function SlotView.new(parent: Instance?, size: number, colour: Color3, place: UDim2?): View
	local button = make("TextButton", parent, { Size = UDim2.fromOffset(size, size), Position = place or UDim2.new(), BackgroundColor3 = colour, BorderSizePixel = 0, Text = "", AutoButtonColor = false })
	make("UICorner", button, { CornerRadius = UDim.new(Theme.corner, 0) })
	local edge = make("UIStroke", button, { ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Color = Theme.accent, Thickness = 3, Enabled = false })
	local icon = make("ImageLabel", button, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.84, 0.84), BackgroundTransparency = 1, BorderSizePixel = 0, Visible = false, ImageRectSize = Vector2.one * Icons.SIZE })
	make("UICorner", icon, { CornerRadius = UDim.new(Theme.corner, 0) })
	local name = make("TextLabel", icon, { Size = UDim2.fromScale(1, 0.8), BackgroundTransparency = 1, Font = Theme.font, TextSize = math.max(8, size * 0.2), TextWrapped = true, TextColor3 = Theme.text, TextStrokeTransparency = 0.4, Text = "", Visible = false })
	local count = make("TextLabel", button, { Size = UDim2.new(1, -5, 1, -1), BackgroundTransparency = 1, Font = Theme.bold, TextSize = math.max(11, size * 0.3), TextColor3 = Theme.text, TextStrokeTransparency = 0.2, Text = "", TextXAlignment = Enum.TextXAlignment.Right, TextYAlignment = Enum.TextYAlignment.Bottom, ZIndex = 3 })
	local wear = make("Frame", button, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.fromScale(0.5, 0.93), Size = UDim2.new(0.72, 0, 0, math.max(3, size * 0.07)), BackgroundColor3 = Color3.new(0, 0, 0), BackgroundTransparency = 0.4, BorderSizePixel = 0, Visible = false, ZIndex = 2 })
	local fill = make("Frame", wear, { Size = UDim2.fromScale(1, 1), BorderSizePixel = 0, ZIndex = 3 })
	local magic = make("Frame", button, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.fromScale(0.92, 0.08), Size = UDim2.fromScale(0.13, 0.13), BackgroundColor3 = Theme.magic, BorderSizePixel = 0, Visible = false, ZIndex = 2 })
	make("UICorner", magic, { CornerRadius = UDim.new(0.5, 0) })
	-- Can't be used yet: gets lower until it can
	local wait = make("Frame", button, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.fromScale(1, 1), BackgroundColor3 = Theme.text, BackgroundTransparency = 0.6, BorderSizePixel = 0, Visible = false, ZIndex = 2 })
	make("UICorner", wait, { CornerRadius = UDim.new(Theme.corner, 0) })
	return { button = button, icon = icon, count = count, name = name, wear = wear, fill = fill, magic = magic, wait = wait, edge = edge, wants = nil, shown = nil }
end

-- Without pictures (see MeshPainter): the colour of the thing, and its name
local function plainly(view: View, item: { any }, look: World.Look?)
	local colour = if look then look.color else Art.find(Art.STUFF, item[1]) or Art.find(Art.WOOD, item[1]) or Art.find(Art.DYE, item[1]) or 0x8A8376
	view.icon.BackgroundTransparency = 0
	view.icon.BackgroundColor3 = Color3.fromRGB(colour // 65536, colour // 256 % 256, colour % 256)
	view.icon.ImageTransparency = 1
	view.name.Visible = true
	view.name.Text = Bag.plain(item[1])
end

-- `icons` is nil if this game can't draw pictures. `faded` for what's there but can't be had right now.
function SlotView.show(view: View, icons: IconSheet.IconSheet?, item: { any }?, looks: { [number]: World.Look }, faded: boolean?)
	view.icon.Visible = item ~= nil
	view.wants = if item then item[1] else nil
	view.shown = item
	view.count.Text = if item and item[2] > 1 then tostring(item[2]) else ""
	view.count.TextTransparency = if faded then 0.6 else 0
	local more = if item then item[5] else nil
	local left = more and more.d
	view.wear.Visible = left ~= nil
	view.magic.Visible = more ~= nil and more.e ~= nil
	if left then
		view.fill.Size = UDim2.fromScale(left / 100, 1)
		view.fill.BackgroundColor3 = if left > 50 then Theme.good elseif left > 20 then Theme.poor else Theme.bad
	end
	if not item then return end
	local look = if item[3] and item[3] ~= 0 then looks[item[3]] else nil
	view.name.Visible = false
	view.icon.BackgroundTransparency = 1
	view.icon.ImageTransparency = if faded then 0.65 else 0
	if icons then
		if not icons:show(view, item[1], look) then plainly(view, item, look) end
	else
		plainly(view, item, look)
		if faded then view.icon.BackgroundTransparency = 0.65 end
	end
end

function SlotView.mark(view: View, on: boolean)
	view.edge.Enabled = on
end

return SlotView
