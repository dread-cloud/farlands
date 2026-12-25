--!strict
-- Always on screen: the quick bar, health and food, the aiming dot, digging progress, messages, and buttons on touch screens.
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local World = require(ReplicatedStorage:WaitForChild("Shared").World)
local Controls = require(script.Parent.Controls)
local IconSheet = require(script.Parent.IconSheet)
local SlotView = require(script.Parent.SlotView)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any
local make = SlotView.make

local Hud = {}
Hud.__index = Hud

local player = Players.LocalPlayer :: Player

-- onButton: the button on the message screen
function Hud.new(controls: Controls.Controls, onButton: () -> ())
	for _, kind in { Enum.CoreGuiType.Backpack, Enum.CoreGuiType.Health, Enum.CoreGuiType.EmotesMenu, Enum.CoreGuiType.PlayerList } do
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
	local crosshair = make("Frame", whole, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(6, 6), BackgroundColor3 = Theme.text, BorderSizePixel = 0 })
	make("UICorner", crosshair, { CornerRadius = UDim.new(0.5, 0) })
	make("UIStroke", crosshair, { Color = Color3.new(0, 0, 0), Thickness = 1.5, Transparency = 0.5 })
	local screen = (workspace.CurrentCamera :: Camera).ViewportSize
	local size = math.clamp(math.min((screen.X - 24) / 10.8, screen.Y / 7), 30, Theme.hudSlot) // 1
	local step = size * (1 + Theme.gap)
	local long = step * 9 - size * Theme.gap
	local bar = make("Frame", gui, { Name = "Quick", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -8), Size = UDim2.fromOffset(long, size), BackgroundTransparency = 1 })
	local slots: { SlotView.View } = {}
	for i = 1, 9 do
		local view = SlotView.new(bar, size, Theme.panel, UDim2.fromOffset((i - 1) * step, 0))
		local slot = view.button
		slot.BackgroundTransparency = Theme.hudClear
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
		slots[i] = view
	end
	local function meter(x: number, colour: Color3): any
		local tall = math.max(12, size * 0.34) // 1
		local back = make("Frame", bar, { Position = UDim2.fromOffset(x, -tall - 6), Size = UDim2.fromOffset(long / 2 - 4, tall), BackgroundColor3 = Theme.panel, BackgroundTransparency = Theme.hudClear, BorderSizePixel = 0 })
		make("UICorner", back, { CornerRadius = UDim.new(0.5, 0) })
		local fill = make("Frame", back, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = colour, BorderSizePixel = 0 })
		make("UICorner", fill, { CornerRadius = UDim.new(0.5, 0) })
		local text = make("TextLabel", back, { Position = UDim2.fromOffset(tall * 0.5, 0), Size = UDim2.new(1, -tall, 1, 0), BackgroundTransparency = 1, Font = Theme.bold, TextSize = tall * 0.85, TextColor3 = Theme.text, TextStrokeTransparency = 0.6, Text = "", TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 2 })
		-- More on top of what's usual, and a thin line above for something that belongs with it
		local more = make("Frame", back, { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Theme.extra, BorderSizePixel = 0, Visible = false })
		make("UICorner", more, { CornerRadius = UDim.new(0.5, 0) })
		local thin = make("Frame", back, { Position = UDim2.fromOffset(0, -9), Size = UDim2.new(1, 0, 0, 5), BackgroundColor3 = Theme.panel, BackgroundTransparency = Theme.hudClear, BorderSizePixel = 0, Visible = false })
		make("UICorner", thin, { CornerRadius = UDim.new(0.5, 0) })
		local line = make("Frame", thin, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = if x == 0 then Theme.armor else Theme.air, BorderSizePixel = 0 })
		make("UICorner", line, { CornerRadius = UDim.new(0.5, 0) })
		return { back = back, fill = fill, text = text, more = more, thin = thin, line = line }
	end
	local health, food = meter(0, Theme.health), meter(long / 2 + 4, Theme.food)
	local xp = make("Frame", bar, { Name = "Level", Position = UDim2.fromOffset(0, -5), Size = UDim2.fromOffset(long, 3), BackgroundColor3 = Theme.panel, BackgroundTransparency = Theme.hudClear, BorderSizePixel = 0 })
	local xpFill = make("Frame", xp, { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Theme.level, BorderSizePixel = 0 })
	local level = make("TextLabel", bar, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 0, -math.max(12, size * 0.34) - 6), Size = UDim2.fromOffset(60, math.max(12, size * 0.34)), BackgroundTransparency = 1, Font = Theme.bold, TextSize = math.max(12, size * 0.34), TextColor3 = Theme.level, TextStrokeTransparency = 0.3, Text = "", ZIndex = 3 })
	local item = make("TextLabel", bar, { AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 0, -size * 0.68 - 10), Size = UDim2.fromOffset(long, 22), BackgroundTransparency = 1, Font = Theme.bold, TextSize = 17, TextColor3 = Theme.text, TextStrokeTransparency = 0.5, Text = "" })
	-- The Minecraft server's titles, and the line it can put above the quick bar
	local title = make("TextLabel", whole, { Name = "Title", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.fromScale(0.5, 0.42), Size = UDim2.new(0.9, 0, 0, 60), BackgroundTransparency = 1, Font = Theme.bold, TextSize = 44, TextScaled = false, TextWrapped = true, TextColor3 = Theme.text, TextStrokeTransparency = 0.4, Text = "" })
	local sub = make("TextLabel", whole, { Name = "Subtitle", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(0.5, 0.43), Size = UDim2.new(0.9, 0, 0, 40), BackgroundTransparency = 1, Font = Theme.font, TextSize = 24, TextWrapped = true, TextColor3 = Theme.text, TextStrokeTransparency = 0.4, Text = "" })
	local line = make("TextLabel", bar, { Name = "Line", AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 0, -size * 0.68 - 34), Size = UDim2.fromOffset(math.max(long, 300), 22), BackgroundTransparency = 1, Font = Theme.font, TextSize = 17, TextColor3 = Theme.text, TextStrokeTransparency = 0.4, Text = "" })
	local progress = make("Frame", whole, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.5, 18), Size = UDim2.fromOffset(80, 6), BackgroundColor3 = Theme.panel, BorderSizePixel = 0, Visible = false })
	make("UICorner", progress, { CornerRadius = UDim.new(0.5, 0) })
	local fill = make("Frame", progress, { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Theme.accent, BorderSizePixel = 0 })
	make("UICorner", fill, { CornerRadius = UDim.new(0.5, 0) })

	-- How ready the next hit is
	local charge = make("Frame", whole, { Name = "Charge", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0.5, 10), Size = UDim2.fromOffset(26, 4), BackgroundColor3 = Theme.panel, BackgroundTransparency = Theme.hudClear, BorderSizePixel = 0, Visible = false })
	make("UICorner", charge, { CornerRadius = UDim.new(0.5, 0) })
	local charged = make("Frame", charge, { Size = UDim2.fromScale(0, 1), BackgroundColor3 = Theme.text, BorderSizePixel = 0 })
	make("UICorner", charged, { CornerRadius = UDim.new(0.5, 0) })

	-- Touch buttons
	local buttons = make("Frame", gui, { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Visible = false })
	local function button(place: UDim2, size: number, sign: string): any
		local b = make("TextButton", buttons, { AnchorPoint = Vector2.new(0.5, 0.5), Position = place, Size = UDim2.fromOffset(size, size), BackgroundColor3 = Theme.panel, BackgroundTransparency = 0.4, AutoButtonColor = false, Font = Theme.bold, TextSize = size * 0.42, TextColor3 = Theme.text, TextTransparency = 0.1, Text = sign })
		make("UICorner", b, { CornerRadius = UDim.new(0.3, 0) })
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
	local bagButton = make("TextButton", bar, { Name = "Bag", Position = UDim2.fromOffset(long + size * 0.2, 0), Size = UDim2.fromOffset(size * 1.15, size), BackgroundColor3 = Theme.accent, BackgroundTransparency = 0.1, AutoButtonColor = false, Font = Theme.bold, TextSize = size * 0.36, TextColor3 = Theme.onAccent, Text = "Bag", BorderSizePixel = 0 })
	make("UICorner", bagButton, { CornerRadius = UDim.new(Theme.corner, 0) })
	bagButton.Activated:Connect(function() controls.does.bag() end)
	local talkButton = button(UDim2.new(1, -28, 1, -164), 40, "Say")
	talkButton.TextSize = 14
	talkButton.Activated:Connect(function() controls.does.talk() end)
	local whoButton = button(UDim2.new(1, -28, 1, -210), 40, "Who")
	whoButton.TextSize = 14
	whoButton.Activated:Connect(function() controls.does.people(1, true) end)
	local function device()
		local touch = controls:device() == "touch"
		buttons.Visible = touch
		bagButton.Visible = touch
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

	-- A map they hold
	local map = make("Frame", gui, { Name = "HeldMap", AnchorPoint = Vector2.new(1, 1), Position = UDim2.new(1, -16, 1, -16), Size = UDim2.fromOffset(math.min(260, screen.Y * 0.38), math.min(260, screen.Y * 0.38)), BackgroundTransparency = 1, Visible = false })
	make("UIStroke", map, { Color = Theme.panel, Thickness = 6 })
	local hurt = make("Frame", whole, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Theme.bad, BackgroundTransparency = 1, BorderSizePixel = 0, ZIndex = 0 })
	local frost = make("Frame", whole, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Theme.sick.frozen, BackgroundTransparency = 1, BorderSizePixel = 0, ZIndex = 0 })
	local fire = make("Frame", whole, { AnchorPoint = Vector2.new(0, 1), Position = UDim2.fromScale(0, 1), Size = UDim2.fromScale(1, 0.45), BackgroundColor3 = Theme.fire, BorderSizePixel = 0, Visible = false, ZIndex = 0 })
	make("UIGradient", fire, { Rotation = 90, Transparency = NumberSequence.new(1, 0.3) })
	local cover = make("Frame", whole, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Theme.dim, BackgroundTransparency = 0.25, BorderSizePixel = 0, Visible = false, Active = true, ZIndex = 5 })
	local message = make("TextLabel", cover, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.45), Size = UDim2.new(0.8, 0, 0, 80), BackgroundTransparency = 1, Font = Theme.bold, TextSize = 26, TextWrapped = true, TextColor3 = Theme.text, Text = "", ZIndex = 5 })
	-- Modal frees the mouse while this button is showing
	local answer = make("TextButton", cover, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.6), Size = UDim2.fromOffset(180, 46), BackgroundColor3 = Theme.accent, BorderSizePixel = 0, Font = Theme.bold, TextSize = 20, TextColor3 = Theme.onAccent, Modal = true, Visible = false, ZIndex = 5 })
	make("UICorner", answer, { CornerRadius = UDim.new(0.25, 0) })
	answer.Activated:Connect(onButton)
	local note = make("TextLabel", gui, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 12), Size = UDim2.new(0.8, 0, 0, 26), BackgroundTransparency = 1, Font = Theme.bold, TextSize = 19, TextColor3 = Theme.text, TextStrokeTransparency = 0.4, Text = "" })
	return setmetatable({
		map = map, hung = nil :: any, now = { health = 20, food = 20 }, doing = {} :: any, riding = nil :: { number }?, screen = screen, xp = xpFill, level = level, title = title, sub = sub, line = line, titled = 0, lined = 0,
		controls = controls, bar = bar, slots = slots, health = health, food = food, item = item, progress = progress, fill = fill, charge = charge, charged = charged, hurt = hurt, frost = frost, fire = fire, sneak = sneak,
		cover = cover, message = message, button = answer, note = note, noted = 0, named = 0, itemName = "", before = 20,
	}, Hud)
end
export type Hud = typeof(Hud.new(nil :: any, nil :: any))

-- `called` gives an item's name
function Hud.quick(self: Hud, items: (number) -> { any }?, selected: number, icons: IconSheet.IconSheet?, looks: { [number]: World.Look }, called: ({ any }) -> string)
	for i, view in self.slots do
		SlotView.show(view, icons, items(i - 1), looks)
		SlotView.mark(view, i - 1 == selected)
	end
	local held = items(selected)
	local name = if held then called(held) else ""
	if name == self.itemName then return end
	self.itemName = name
	self.item.Text = name
	self.named += 1
	local mine = self.named
	task.delay(2, function()
		if self.named == mine then self.item.Text = "" end
	end)
end

local function show(self: Hud)
	local b, now, ride = self.doing, self.now, self.riding
	local extra = b.extra or 0
	local most = math.max(b.most or 20, now.health)
	local h, f = self.health, self.food
	local part = math.clamp(now.health / (most + extra), 0, 1)
	h.fill.Size = UDim2.fromScale(part, 1)
	h.fill.BackgroundColor3 = Theme.sick[b.how or ""] or Theme.health
	h.more.Visible = extra > 0
	h.more.Position, h.more.Size = UDim2.fromScale(part, 0), UDim2.fromScale(extra / (most + extra), 1)
	h.text.Text = tostring(math.ceil(now.health)) .. (if extra > 0 then ` +{extra}` else "")
	h.thin.Visible = b.armor ~= nil
	h.line.Size = UDim2.fromScale(math.clamp((b.armor or 0) / 20, 0, 1), 1)
	-- What they ride matters more than food, as long as they're on it
	f.fill.BackgroundColor3 = if ride then Theme.mount elseif b.sick then Theme.sick.hunger else Theme.food
	f.fill.Size = UDim2.fromScale(math.clamp(if ride then ride[1] / ride[2] else now.food / 20, 0, 1), 1)
	f.text.Text = tostring(math.ceil(if ride then ride[1] else now.food))
	f.thin.Visible = b.air ~= nil
	f.line.Size = UDim2.fromScale(math.clamp(b.air or 1, 0, 1), 1)
	self.fire.Visible = b.fire == 1
	self.frost.BackgroundTransparency = 1 - (b.cold or 0) * 0.35
end

-- Armour, air and the like: see `body` in docs/protocol.md
function Hud.body(self: Hud, b: any)
	self.doing = b
	show(self)
end

function Hud.rides(self: Hud, health: number?, most: number?)
	self.riding = if health and most and most > 0 then { health, most } else nil
	show(self)
end

function Hud.vitals(self: Hud, health: number, food: number)
	self.now = { health = health, food = food }
	show(self)
	if health < self.before then
		self.hurt.BackgroundTransparency = 0.65
		TweenService:Create(self.hurt, TweenInfo.new(0.35), { BackgroundTransparency = 1 }):Play()
	end
	self.before = health
end

-- Creative players don't get hurt or hungry
function Hud.creative(self: Hud, on: boolean)
	for _, part in { self.health.fill.Parent, self.food.fill.Parent, self.xp.Parent, self.level } do part.Visible = not on end
end

function Hud.experience(self: Hud, level: number, part: number)
	self.level.Text = if level > 0 then tostring(level) else ""
	self.xp.Size = UDim2.fromScale(math.clamp(part, 0, 1), 1)
end

function Hud.big(self: Hud, title: string, sub: string, seconds: number)
	self.title.Text, self.sub.Text = title, sub
	self.titled += 1
	local mine = self.titled
	task.delay(math.clamp(seconds, 0.5, 20), function()
		if self.titled == mine then self.title.Text, self.sub.Text = "", "" end
	end)
end

function Hud.above(self: Hud, text: string)
	self.line.Text = text
	self.lined += 1
	local mine = self.lined
	task.delay(3, function()
		if self.lined == mine then self.line.Text = "" end
	end)
end

-- The map they hold, or nil. On a touch screen it's out of the way of the buttons
function Hud.holds(self: Hud, maps: any, id: number?)
	if self.hung and self.hung.id == id then return end
	if self.hung then maps:drop(self.hung) end
	self.hung = if id then maps:hang(id, self.map, false) else nil
	self.map.Visible = id ~= nil
	local touch = self.controls:device() == "touch"
	self.map.AnchorPoint = Vector2.new(1, if touch then 0 else 1)
	self.map.Position = if touch then UDim2.new(1, -16, 0, 16) else UDim2.new(1, -16, 1, -16)
end

-- A line at the top for a few seconds
function Hud.tell(self: Hud, text: string)
	self.note.Text = text
	self.noted += 1
	local mine = self.noted
	task.delay(4, function()
		if self.noted == mine then self.note.Text = "" end
	end)
end

-- `at` is where on the screen, for a finger; otherwise it's under the crosshair.
function Hud.digging(self: Hud, part: number?, at: Vector2?)
	self.progress.Visible = part ~= nil
	if not part then return end
	self.fill.Size = UDim2.fromScale(math.clamp(part, 0, 1), 1)
	local top = if at then at + GuiService:GetGuiInset() else Vector2.zero -- fingers are counted from below the top bar
	self.progress.Position = if at then UDim2.fromOffset(top.X, top.Y - 70) else UDim2.new(0.5, 0, 0.5, 18)
end

-- `part` of a full hit, or nil to hide it. `ready`: someone's in reach and it'd be as hard as it gets
function Hud.charges(self: Hud, part: number?, ready: boolean)
	self.charge.Visible = part ~= nil
	self.charged.Size = UDim2.fromScale(part or 0, 1)
	self.charged.BackgroundColor3 = if ready then Theme.accent else Theme.text
end

-- Which items can't be used for now, by name: since when and until when
function Hud.waits(self: Hud, cooling: { [string]: { number } }, now: number)
	for _, view in self.slots do
		local c = if view.wants then cooling[view.wants] else nil
		local left = if c then (c[2] - now) / (c[2] - c[1]) else 0
		view.wait.Visible = left > 0
		if left > 0 then view.wait.Size = UDim2.fromScale(1, math.min(left, 1)) end
	end
end

function Hud.step(self: Hud)
	self.sneak.BackgroundColor3 = if self.controls.sneaking then Theme.good else Theme.panel
end

-- Covers the screen with a message, or uncovers it with nil.
function Hud.say(self: Hud, text: string?, button: string?)
	self.cover.Visible = text ~= nil
	self.message.Text = text or ""
	self.button.Visible = button ~= nil
	self.button.Text = button or ""
end

return Hud
