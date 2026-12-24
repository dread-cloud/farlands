--!strict
-- Hotbar, health, crosshair, digging progress and messages.
local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")

local Hud = {}
Hud.__index = Hud

local function make(class: string, parent: Instance?, props: { [string]: any }): any
	local i = Instance.new(class) :: any
	for k, v in props do
		i[k] = v
	end
	i.Parent = parent
	return i
end
local DARK, WHITE = Color3.fromRGB(20, 20, 24), Color3.new(1, 1, 1)

function Hud.new(onSlot: (number) -> (), onButton: () -> ())
	for _, kind in { Enum.CoreGuiType.Backpack, Enum.CoreGuiType.Health, Enum.CoreGuiType.EmotesMenu } do
		StarterGui:SetCoreGuiEnabled(kind, false)
	end
	task.spawn(function() -- Roblox's own "Reset Character" means nothing here
		for _ = 1, 20 do
			if pcall(function() StarterGui:SetCore("ResetButtonCallback", false) end) then break end
			task.wait(0.5)
		end
	end)
	local gui = make("ScreenGui", (Players.LocalPlayer :: Player):WaitForChild("PlayerGui"), { Name = "FarlandsHud", ResetOnSpawn = false })
	make("Frame", gui, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(4, 4), BackgroundColor3 = WHITE, BorderSizePixel = 0 })
	local bar = make("Frame", gui, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -8), Size = UDim2.fromOffset(9 * 44, 44), BackgroundTransparency = 1 })
	make("UISizeConstraint", bar, { MaxSize = Vector2.new(9 * 44, 44) })
	make("UIListLayout", bar, { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder })
	local slots = {}
	for i = 1, 9 do
		local slot = make("TextButton", bar, { LayoutOrder = i, Size = UDim2.new(1 / 9, 0, 1, 0), BackgroundColor3 = DARK, BackgroundTransparency = 0.4, Text = "", AutoButtonColor = false })
		local edge = make("UIStroke", slot, { ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Color = WHITE, Thickness = 1, Transparency = 0.7 })
		local icon = make("Frame", slot, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.42), Size = UDim2.fromScale(0.5, 0.5), BorderSizePixel = 0, Visible = false })
		local count = make("TextLabel", slot, { Size = UDim2.new(1, -4, 1, -2), BackgroundTransparency = 1, Font = Enum.Font.GothamBold, TextSize = 13, TextColor3 = WHITE, TextStrokeTransparency = 0.5, Text = "", TextXAlignment = Enum.TextXAlignment.Right, TextYAlignment = Enum.TextYAlignment.Bottom })
		slot.Activated:Connect(function()
			onSlot(i - 1)
		end)
		slots[i] = { edge = edge, icon = icon, count = count }
	end
	local function label(y: number, size: number): any
		return make("TextLabel", gui, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, y), Size = UDim2.fromOffset(500, size + 6), BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, TextSize = size, TextColor3 = WHITE, TextStrokeTransparency = 0.5, Text = "" })
	end
	local progress = make("Frame", gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.5, 18), Size = UDim2.fromOffset(80, 5), BackgroundColor3 = DARK, BorderSizePixel = 0, Visible = false })
	local fill = make("Frame", progress, { Size = UDim2.fromScale(0, 1), BackgroundColor3 = WHITE, BorderSizePixel = 0 })
	local cover = make("Frame", gui, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = DARK, BackgroundTransparency = 0.25, BorderSizePixel = 0 })
	local message = make("TextLabel", cover, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.45), Size = UDim2.new(0.8, 0, 0, 80), BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, TextSize = 22, TextWrapped = true, TextColor3 = WHITE, Text = "" })
	-- Modal frees the mouse while this button is showing
	local button = make("TextButton", cover, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.6), Size = UDim2.fromOffset(180, 46), BackgroundColor3 = Color3.fromRGB(70, 140, 70), BorderSizePixel = 0, Font = Enum.Font.GothamBold, TextSize = 18, TextColor3 = WHITE, Modal = true, Visible = false })
	button.Activated:Connect(onButton)
	return setmetatable({ slots = slots, health = label(-58, 18), item = label(-84, 16), progress = progress, fill = fill, cover = cover, message = message, button = button, named = 0 }, Hud)
end
export type Hud = typeof(Hud.new(nil :: any, nil :: any))

local function plain(name: string): string
	local text = string.gsub(name, "_", " ")
	return string.upper(string.sub(text, 1, 1)) .. string.sub(text, 2)
end

function Hud.hotbar(self: Hud, items: { any }, colorOf: (number) -> Color3?, selected: number)
	for i, slot in self.slots do
		local item = items[i]
		local has = item ~= nil and item[1] ~= nil
		slot.icon.Visible = has
		slot.count.Text = if has and item[2] > 1 then tostring(item[2]) else ""
		if has then slot.icon.BackgroundColor3 = colorOf(item[3]) or Color3.fromRGB(190, 170, 120) end
		slot.edge.Transparency = if i - 1 == selected then 0 else 0.7
		slot.edge.Thickness = if i - 1 == selected then 3 else 1
	end
	local held = items[selected + 1]
	self.item.Text = if held and held[1] then plain(held[1]) else ""
	self.named = os.clock()
	local at = self.named
	task.delay(2, function()
		if self.named == at then self.item.Text = "" end
	end)
end

function Hud.vitals(self: Hud, health: number, food: number)
	self.health.Text = `❤ {math.ceil(health)}/20     Food {food}/20`
end

function Hud.digging(self: Hud, part: number?)
	self.progress.Visible = part ~= nil
	if part then self.fill.Size = UDim2.fromScale(math.clamp(part, 0, 1), 1) end
end

-- Covers the screen with a message, or uncovers it with nil.
function Hud.say(self: Hud, text: string?, button: string?)
	self.cover.Visible = text ~= nil
	self.message.Text = text or ""
	self.button.Visible = button ~= nil
	self.button.Text = button or ""
end

return Hud
