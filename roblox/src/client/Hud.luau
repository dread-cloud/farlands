--!strict
-- Hotbar, hearts and food, crosshair, digging progress, messages, and the buttons on touch screens.
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Icons = require(ReplicatedStorage:WaitForChild("Shared").Icons)
local Controls = require(script.Parent.Controls)
local IconSheet = require(script.Parent.IconSheet)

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
local player = Players.LocalPlayer :: Player

-- onButton: the button on the message screen
function Hud.new(controls: Controls.Controls, onButton: () -> ())
	for _, kind in { Enum.CoreGuiType.Backpack, Enum.CoreGuiType.Health, Enum.CoreGuiType.EmotesMenu } do
		StarterGui:SetCoreGuiEnabled(kind, false)
	end
	task.spawn(function() -- Roblox's own "Reset Character" means nothing here
		for _ = 1, 20 do
			if pcall(function() StarterGui:SetCore("ResetButtonCallback", false) end) then break end
			task.wait(0.5)
		end
	end)
	local gui = make("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "FarlandsHud", ResetOnSpawn = false })
	-- Roblox keeps `gui` clear of its top bar, so the middle of that isn't where the camera points. This is the whole screen.
	local whole = make("ScreenGui", player:WaitForChild("PlayerGui"), { Name = "FarlandsScreen", ResetOnSpawn = false, ScreenInsets = Enum.ScreenInsets.None, DisplayOrder = 1 })
	local crosshair = make("Frame", whole, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(18, 18), BackgroundTransparency = 1 })
	for _, size in { UDim2.new(1, 0, 0, 2), UDim2.new(0, 2, 1, 0) } do
		make("Frame", crosshair, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = size, BackgroundColor3 = WHITE, BackgroundTransparency = 0.2, BorderSizePixel = 0 })
	end
	local bar = make("Frame", gui, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -8), Size = UDim2.fromOffset(9 * 44, 44), BackgroundTransparency = 1 })
	make("UIListLayout", bar, { FillDirection = Enum.FillDirection.Horizontal, SortOrder = Enum.SortOrder.LayoutOrder })
	local slots = {}
	for i = 1, 9 do
		local slot = make("TextButton", bar, { LayoutOrder = i, Size = UDim2.new(1 / 9, 0, 1, 0), BackgroundColor3 = DARK, BackgroundTransparency = 0.4, Text = "", AutoButtonColor = false })
		local edge = make("UIStroke", slot, { ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Color = WHITE, Thickness = 1, Transparency = 0.7 })
		local icon = make("ImageLabel", slot, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromScale(0.82, 0.82), BorderSizePixel = 0, Visible = false, ImageRectSize = Vector2.one * Icons.SIZE, ResampleMode = Enum.ResamplerMode.Pixelated })
		local count = make("TextLabel", slot, { Size = UDim2.new(1, -4, 1, -2), BackgroundTransparency = 1, Font = Enum.Font.GothamBold, TextSize = 14, TextColor3 = WHITE, TextStrokeTransparency = 0.3, Text = "", TextXAlignment = Enum.TextXAlignment.Right, TextYAlignment = Enum.TextYAlignment.Bottom })
		-- A tap picks the slot; on touch screens holding it drops the item, as in Bedrock
		local pressed = 0
		slot.InputBegan:Connect(function(input: InputObject)
			if input.UserInputType ~= Enum.UserInputType.Touch and input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
			controls.does.slot(i - 1)
			pressed += 1
			local mine = pressed
			if input.UserInputType == Enum.UserInputType.Touch then
				task.delay(0.6, function()
					if pressed == mine then controls.does.drop(false) end
				end)
			end
		end)
		slot.InputEnded:Connect(function()
			pressed += 1
		end)
		slots[i] = { edge = edge, icon = icon, count = count }
	end
	local function label(place: UDim2, size: number, align: Enum.TextXAlignment): any
		return make("TextLabel", gui, { AnchorPoint = Vector2.new(0.5, 1), Position = place, Size = UDim2.fromOffset(9 * 44, size + 6), BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, TextSize = size, TextColor3 = WHITE, TextStrokeTransparency = 0.5, RichText = true, Text = "", TextXAlignment = align })
	end
	local health = label(UDim2.new(0.5, 0, 1, -54), 18, Enum.TextXAlignment.Left)
	local food = label(UDim2.new(0.5, 0, 1, -54), 18, Enum.TextXAlignment.Right)
	local item = label(UDim2.new(0.5, 0, 1, -80), 16, Enum.TextXAlignment.Center)
	local progress = make("Frame", whole, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.5, 18), Size = UDim2.fromOffset(80, 5), BackgroundColor3 = DARK, BorderSizePixel = 0, Visible = false })
	local fill = make("Frame", progress, { Size = UDim2.fromScale(0, 1), BackgroundColor3 = WHITE, BorderSizePixel = 0 })

	-- Touch buttons
	local buttons = make("Frame", gui, { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false })
	local function button(place: UDim2, size: number, sign: string): any
		local b = make("TextButton", buttons, { AnchorPoint = Vector2.new(0.5, 0.5), Position = place, Size = UDim2.fromOffset(size, size), BackgroundColor3 = DARK, BackgroundTransparency = 0.5, AutoButtonColor = false, Font = Enum.Font.GothamBold, TextSize = size * 0.42, TextColor3 = WHITE, TextTransparency = 0.1, Text = sign })
		make("UICorner", b, { CornerRadius = UDim.new(0, 8) })
		make("UIStroke", b, { ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Color = WHITE, Thickness = 2, Transparency = 0.6 })
		return b
	end
	local jump = button(UDim2.new(1, -72, 1, -84), 76, "▲")
	jump.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.Touch then controls.jumping = true end
	end)
	jump.InputEnded:Connect(function()
		controls.jumping = false
	end)
	local sneak = button(UDim2.new(1, -72, 1, -164), 56, "▼")
	sneak.Activated:Connect(function()
		controls.sneaking = not controls.sneaking
	end)
	local function device()
		local touch = controls:device() == "touch"
		buttons.Visible = touch
		crosshair.Visible = not touch -- you tap what you mean instead
	end
	device()
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(device)
	task.spawn(function() -- ours replaces Roblox's jump button
		local touchGui = player:WaitForChild("PlayerGui"):WaitForChild("TouchGui", 30)
		local theirs: any = touchGui and touchGui:WaitForChild("TouchControlFrame", 30)
		theirs = theirs and theirs:WaitForChild("JumpButton", 30)
		if not theirs then return end
		local function hide()
			theirs.Visible = false
		end
		hide()
		theirs:GetPropertyChangedSignal("Visible"):Connect(hide)
	end)

	local hurt = make("Frame", whole, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(190, 0, 0), BackgroundTransparency = 1, BorderSizePixel = 0, ZIndex = 0 })
	local cover = make("Frame", whole, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = DARK, BackgroundTransparency = 0.25, BorderSizePixel = 0, Visible = false, Active = true, ZIndex = 5 })
	local message = make("TextLabel", cover, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.45), Size = UDim2.new(0.8, 0, 0, 80), BackgroundTransparency = 1, Font = Enum.Font.GothamMedium, TextSize = 22, TextWrapped = true, TextColor3 = WHITE, Text = "", ZIndex = 5 })
	-- Modal frees the mouse while this button is showing
	local answer = make("TextButton", cover, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.6), Size = UDim2.fromOffset(180, 46), BackgroundColor3 = Color3.fromRGB(70, 140, 70), BorderSizePixel = 0, Font = Enum.Font.GothamBold, TextSize = 18, TextColor3 = WHITE, Modal = true, Visible = false, ZIndex = 5 })
	answer.Activated:Connect(onButton)
	return setmetatable({
		controls = controls, slots = slots, health = health, food = food, item = item, progress = progress, fill = fill, hurt = hurt, sneak = sneak,
		cover = cover, message = message, button = answer, named = 0, before = 20,
	}, Hud)
end
export type Hud = typeof(Hud.new(nil :: any, nil :: any))

local function plain(name: string): string
	local text = string.gsub(name, "_", " ")
	return string.upper(string.sub(text, 1, 1)) .. string.sub(text, 2)
end

-- `picture` gives an item's icon, or else the colour of its block
function Hud.hotbar(self: Hud, items: { any }, selected: number, picture: (any) -> (IconSheet.Icon?, Color3?))
	for i, slot in self.slots do
		local item = items[i]
		local has = item ~= nil and item[1] ~= nil
		slot.icon.Visible = has
		slot.count.Text = if has and item[2] > 1 then tostring(item[2]) else ""
		if has then
			local icon, colour = picture(item)
			slot.icon.BackgroundTransparency = if icon then 1 else 0
			slot.icon.BackgroundColor3 = colour or Color3.fromRGB(190, 170, 120)
			slot.icon.ImageTransparency = if icon then 0 else 1
			if icon then
				slot.icon.ImageContent = icon.image
				slot.icon.ImageRectOffset = icon.corner
			end
		end
		slot.edge.Transparency = if i - 1 == selected then 0 else 0.7
		slot.edge.Thickness = if i - 1 == selected then 3 else 1
	end
	local held = items[selected + 1]
	local name = if held and held[1] then plain(held[1]) else ""
	if name == self.item.Text then return end
	self.item.Text = name
	self.named += 1
	local mine = self.named
	task.delay(2, function()
		if self.named == mine then self.item.Text = "" end
	end)
end

local function row(sign: string, colour: string, amount: number): string
	local full = math.clamp(math.ceil(amount / 2), 0, 10)
	return `<font color="{colour}">{string.rep(sign, full)}</font><font color="#3a3a3a">{string.rep(sign, 10 - full)}</font>`
end

function Hud.vitals(self: Hud, health: number, food: number)
	self.health.Text = row("♥", "#ff2a2a", health)
	self.food.Text = row("●", "#d08a3c", food)
	if health < self.before then
		self.hurt.BackgroundTransparency = 0.65
		TweenService:Create(self.hurt, TweenInfo.new(0.35), { BackgroundTransparency = 1 }):Play()
	end
	self.before = health
end

-- `at` is where on the screen, for a finger; otherwise it's under the crosshair.
function Hud.digging(self: Hud, part: number?, at: Vector2?)
	self.progress.Visible = part ~= nil
	if not part then return end
	self.fill.Size = UDim2.fromScale(math.clamp(part, 0, 1), 1)
	local top = if at then at + GuiService:GetGuiInset() else Vector2.zero -- fingers are counted from below the top bar
	self.progress.Position = if at then UDim2.fromOffset(top.X, top.Y - 70) else UDim2.new(0.5, 0, 0.5, 18)
end

function Hud.step(self: Hud)
	self.sneak.BackgroundColor3 = if self.controls.sneaking then Color3.fromRGB(70, 140, 70) else DARK
end

-- Covers the screen with a message, or uncovers it with nil.
function Hud.say(self: Hud, text: string?, button: string?)
	self.cover.Visible = text ~= nil
	self.message.Text = text or ""
	self.button.Visible = button ~= nil
	self.button.Text = button or ""
end

return Hud
