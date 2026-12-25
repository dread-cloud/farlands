--!strict
-- Maps: in a frame on the wall, or in the hand. What's on them is drawn once each; the markers on top are our own.
local AssetService = game:GetService("AssetService")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Art = require(Shared.Art)
local Inflate = require(Shared.Inflate)
local SlotView = require(script.Parent.SlotView)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any
local make = SlotView.make

local Maps = {}
Maps.__index = Maps
local SIZE = 128
local PEOPLE = "^player" -- who holds it: not shown on a wall
type View = { back: Frame, picture: ImageLabel, marks: Frame, framed: boolean, id: number }
type Map = { image: EditableImage?, icons: { { any } }, views: { [View]: boolean } }

function Maps.new(words: { [number]: string })
	return setmetatable({ words = words, paints = table.create(256, 0) :: { number }, all = {} :: { [number]: Map }, waiting = {} :: { [number]: boolean } }, Maps)
end
export type Maps = typeof(Maps.new(nil :: any))

-- The colours, from number 4. Those before it are paper with nothing on it.
function Maps.colours(self: Maps, list: { number })
	for i, c in list do
		self.paints[i + 4] = 0xFF000000 + c % 256 * 65536 + c // 256 % 256 * 256 + c // 65536
	end
end

local function map(self: Maps, id: number): Map
	local known = self.all[id]
	if known then return known end
	local new: Map = { image = nil :: EditableImage?, icons = {}, views = {} }
	self.all[id] = new
	return new
end

local function mark(self: Maps, view: View, icon: { any })
	local kind, x, z = icon[1], icon[2] / 256 + 0.5, icon[3] / 256 + 0.5
	if view.framed and (string.find(kind, PEOPLE) or kind == "red_marker" or kind == "blue_marker") then return end
	local dye = string.match(kind, "^banner_(.+)$")
	local colour, sign, size = Theme.accent, "●", 0.07
	if dye then
		local c = Art.DYE[dye] or 0xFFFFFF
		colour, sign = Color3.fromRGB(c // 65536, c // 256 % 256, c % 256), "■"
	elseif kind == "player" then colour, sign, size = Color3.new(1, 1, 1), "▲", 0.09
	elseif string.find(kind, PEOPLE) then colour = Color3.new(1, 1, 1)
	elseif kind == "frame" then colour, sign, size = Theme.good, "▲", 0.09
	elseif kind == "red_x" or kind == "target_x" or kind == "target_point" or kind == "red_marker" then colour, sign, size = Theme.bad, "X", 0.09
	elseif kind == "blue_marker" then colour, sign = Color3.fromRGB(80, 130, 255), "▲" end
	local turned = sign == "▲"
	make("TextLabel", view.marks, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(x, z), Size = UDim2.fromScale(size, size), BackgroundTransparency = 1, Font = Theme.bold, TextScaled = true, Text = sign, TextColor3 = colour, TextStrokeTransparency = 0, Rotation = if turned then 180 + icon[4] * 22.5 else 0 })
	local name = icon[5] and self.words[icon[5]]
	if name then
		make("TextLabel", view.marks, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(x, z + 0.035), Size = UDim2.fromScale(0.3, 0.05), BackgroundTransparency = 1, Font = Theme.font, TextScaled = true, Text = name, TextColor3 = Color3.new(1, 1, 1), TextStrokeTransparency = 0.2 })
	elseif icon[5] then
		self.waiting[icon[5]] = true
	end
end

local function show(self: Maps, view: View, m: Map)
	view.marks:ClearAllChildren()
	for _, icon in m.icons do mark(self, view, icon) end
	local image = m.image
	view.picture.Visible = image ~= nil
	if image then view.picture.ImageContent = Content.fromObject(image) end
end

function Maps.update(self: Maps, e: any)
	local m = map(self, e.i)
	if e.c then
		m.icons = e.c
		for view in m.views do show(self, view, m) end
		return
	end
	local fresh = not m.image
	if fresh then
		pcall(function() m.image = AssetService:CreateEditableImage({ Size = Vector2.one * SIZE }) end)
	end
	local image = m.image
	if not image then return end -- no room for it, or this game may not draw
	local wide, high = e.at[3], e.at[4]
	local from = Inflate(e.d, wide * high)
	local out = buffer.create(wide * high * 4)
	for i = 0, wide * high - 1 do buffer.writeu32(out, i * 4, self.paints[buffer.readu8(from, i) + 1]) end
	image:WritePixelsBuffer(Vector2.new(e.at[1], e.at[2]), Vector2.new(wide, high), out)
	if fresh then
		for view in m.views do show(self, view, m) end
	end
end

-- A name on one of them has been checked
function Maps.word(self: Maps, id: number)
	if not self.waiting[id] then return end
	self.waiting[id] = nil
	for _, m in self.all do
		for view in m.views do show(self, view, m) end
	end
end

-- Hangs map `id` in something, filling it. `framed`: on a wall.
function Maps.hang(self: Maps, id: number, parent: Instance, framed: boolean): View
	local back = make("Frame", parent, { Name = "Map", Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(214, 190, 150), BorderSizePixel = 0 })
	local picture = make("ImageLabel", back, { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0, Visible = false })
	pcall(function() picture.ResampleMode = Enum.ResamplerMode.Pixelated end)
	local marks = make("Frame", back, { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ZIndex = 2 })
	local view: View = { back = back, picture = picture, marks = marks, framed = framed, id = id }
	local m = map(self, id)
	m.views[view] = true
	show(self, view, m)
	return view
end

function Maps.drop(self: Maps, view: View)
	local m = self.all[view.id]
	if m then m.views[view] = nil end
	view.back:Destroy()
end
export type Hung = View

return Maps
