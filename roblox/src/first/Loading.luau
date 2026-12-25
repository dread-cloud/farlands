--!strict
-- The loading screen: up before anything else, and until there's a world to stand in.
local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")

local Loading = { visible = false }

local function make(class: string, parent: Instance?, props: { [string]: any }): any
	local i = Instance.new(class) :: any
	for k, v in props do
		i[k] = v
	end
	i.Parent = parent
	return i
end
local WHITE = Color3.new(1, 1, 1)
local gui = make("ScreenGui", (Players.LocalPlayer :: Player):WaitForChild("PlayerGui"), { Name = "FarlandsLoading", ResetOnSpawn = false, ScreenInsets = Enum.ScreenInsets.None, DisplayOrder = 100, Enabled = false })
local all = make("CanvasGroup", gui, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(24, 20, 18), BorderSizePixel = 0 })
local tiles = make("ImageLabel", all, { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ScaleType = Enum.ScaleType.Tile, TileSize = UDim2.fromOffset(96, 96), ImageColor3 = Color3.fromRGB(85, 85, 85), ResampleMode = Enum.ResamplerMode.Pixelated })
make("TextLabel", all, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.32), Size = UDim2.new(0.9, 0, 0, 60), BackgroundTransparency = 1, Font = Enum.Font.Arcade, TextSize = 48, TextColor3 = WHITE, TextStrokeTransparency = 0.4, Text = "FARLANDS" })
local doing = make("TextLabel", all, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0.9, 0, 0, 30), BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, TextSize = 20, TextColor3 = WHITE, TextWrapped = true, Text = "" })
local bar = make("Frame", all, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 34), Size = UDim2.fromOffset(300, 12), BackgroundColor3 = Color3.new(0, 0, 0), BorderSizePixel = 0 })
make("UIStroke", bar, { Color = Color3.fromRGB(150, 150, 150), Thickness = 2 })
local fill = make("Frame", bar, { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Color3.fromRGB(90, 190, 70), BorderSizePixel = 0 })
local tip = make("TextLabel", all, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -36), Size = UDim2.new(0.8, 0, 0, 50), BackgroundTransparency = 1, Font = Enum.Font.Gotham, TextSize = 16, TextColor3 = Color3.fromRGB(215, 215, 215), TextWrapped = true, Text = "" })

local showing = 0
-- `part` is how far along it is, 0 to 1. It never goes backwards while the same thing is being done.
function Loading.show(text: string, part: number?)
	if not Loading.visible then
		Loading.visible = true
		showing += 1
		all.GroupTransparency = 0
		gui.Enabled = true
		doing.Text = ""
	end
	local size = math.clamp(part or 0, 0, 1)
	if doing.Text == text then size = math.max(size, fill.Size.X.Scale) end
	doing.Text = text
	fill.Size = UDim2.fromScale(size, 1)
end

function Loading.hide()
	if not Loading.visible then return end
	Loading.visible = false
	local mine = showing
	TweenService:Create(all, TweenInfo.new(0.4), { GroupTransparency = 1 }):Play()
	task.delay(0.45, function()
		if showing == mine and not Loading.visible then gui.Enabled = false end
	end)
end

function Loading.tip(text: string)
	tip.Text = text
end

-- A small picture to cover the background with
function Loading.backdrop(image: Content)
	tiles.ImageContent = image
end

return Loading
