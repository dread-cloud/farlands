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
local Theme = require(script.Parent:WaitForChild("Theme")) :: any
local gui = make("ScreenGui", (Players.LocalPlayer :: Player):WaitForChild("PlayerGui"), { Name = "FarlandsLoading", ResetOnSpawn = false, ScreenInsets = Enum.ScreenInsets.None, DisplayOrder = 100, Enabled = false })
local all = make("CanvasGroup", gui, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.new(1, 1, 1), BorderSizePixel = 0 })
make("UIGradient", all, { Rotation = 90, Color = ColorSequence.new(Theme.panel, Theme.dim) })
make("TextLabel", all, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.34), Size = UDim2.new(0.9, 0, 0, 70), BackgroundTransparency = 1, Font = Theme.bold, TextSize = 60, TextColor3 = Theme.accent, Text = "Farlands" })
local doing = make("TextLabel", all, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.new(0.9, 0, 0, 30), BackgroundTransparency = 1, Font = Theme.font, TextSize = 21, TextColor3 = Theme.text, TextWrapped = true, Text = "" })
local bar = make("Frame", all, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, 34), Size = UDim2.fromOffset(300, 12), BackgroundColor3 = Theme.slot, BorderSizePixel = 0 })
make("UICorner", bar, { CornerRadius = UDim.new(0.5, 0) })
local fill = make("Frame", bar, { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Theme.accent, BorderSizePixel = 0 })
make("UICorner", fill, { CornerRadius = UDim.new(0.5, 0) })
local tip = make("TextLabel", all, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -36), Size = UDim2.new(0.8, 0, 0, 50), BackgroundTransparency = 1, Font = Theme.font, TextSize = 17, TextColor3 = Theme.quiet, TextWrapped = true, Text = "" })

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

return Loading
