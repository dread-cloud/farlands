--!strict
-- Who's playing, and what they've achieved: one panel with two sides. Holding Tab shows the first for as long as
-- it's held. Minecraft is only asked for what's being looked at.
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Spans = require(Shared.Spans)
local World = require(Shared.World)
local Boards = require(script.Parent.Boards)
local IconSheet = require(script.Parent.IconSheet)
local SlotView = require(script.Parent.SlotView)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any
local make = SlotView.make

local People = {}
People.__index = People
People.LIST, People.FEATS = 1, 2
local PATIENCE = 4
type Does = { watch: (number) -> (), closed: () -> () }

function People.new(words: { [number]: string }, looks: { [number]: World.Look }, does: Does)
	local gui = make("ScreenGui", (Players.LocalPlayer :: Player):WaitForChild("PlayerGui"), { Name = "FarlandsPeople", ResetOnSpawn = false, DisplayOrder = 3, Enabled = false })
	local self = setmetatable({
		words = words, looks = looks, does = does, gui = gui, icons = nil :: IconSheet.IconSheet?, visible = false, held = false, side = 0, shownAt = 0,
		list = nil :: any, feats = nil :: any, group = 1, dirty = false, drawn = 0, scrolled = Vector2.zero, scroll = nil :: ScrollingFrame?, pad = false,
	}, People)
	UserInputService.InputBegan:Connect(function(input)
		if not self.visible or self.held or os.clock() - self.shownAt < 0.05 then return end -- not the press that opened it
		local key = input.KeyCode
		if key == Enum.KeyCode.L or key == Enum.KeyCode.Tab or key == Enum.KeyCode.ButtonB or key == Enum.KeyCode.DPadLeft then self:hide() end
	end)
	return self
end
export type People = typeof(People.new(nil :: any, nil :: any, nil :: any))

-- `held`: only while a key is down, so there's nothing to press in it
function People.show(self: People, side: number, held: boolean, gamepad: boolean?)
	if self.visible and self.side == side then return end
	self.visible, self.held, self.side, self.dirty, self.shownAt, self.pad = true, held, side, true, os.clock(), gamepad == true
	self.scrolled = Vector2.zero
	self.gui.Enabled = true
	self.does.watch(side)
end

function People.hide(self: People)
	if not self.visible then return end
	self.visible, self.side = false, 0
	self.gui.Enabled = false
	self.gui:ClearAllChildren()
	self.scroll = nil
	GuiService.SelectedObject = nil
	self.does.watch(0)
	if not self.held then self.does.closed() end
end

local function label(parent: Instance, text: string, place: UDim2, size: UDim2, props: { [string]: any }): TextLabel
	local l = make("TextLabel", parent, { Position = place, Size = size, BackgroundTransparency = 1, Font = Theme.font, TextSize = 16, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, Text = text })
	for k, v in props do (l :: any)[k] = v end
	return l
end

-- Returns how high it came out
local function list(self: People, panel: any, wide: number, y: number, most: number): number
	local m = self.list
	local function lines(word: number?, spans: any)
		local text = word and self.words[word]
		if not text then return end
		for _, line in Spans.lines(text, spans) do
			label(panel, line, UDim2.fromOffset(12, y), UDim2.new(1, -24, 0, 18), { RichText = true, TextSize = 15, TextXAlignment = Enum.TextXAlignment.Center })
			y += 18
		end
		y += 6
	end
	lines(m.head, m.hs)
	local room = math.max(4, (most - y - 60) // 24)
	local across = math.clamp(math.ceil(#m.rows / math.min(room, 20)), 1, math.max(1, wide // 150))
	local down = math.ceil(#m.rows / across)
	local each = (wide - 24) / across
	for i, r in m.rows do
		local at = i - 1
		if at % down >= room then continue end -- there's no more space; the number at the top says how many there are
		local row = make("Frame", panel, { Position = UDim2.fromOffset(12 + at // down * each, y + at % down * 24), Size = UDim2.fromOffset(each - 6, 21), BackgroundColor3 = Theme.slot, BackgroundTransparency = 0.3, BorderSizePixel = 0 })
		make("UICorner", row, { CornerRadius = UDim.new(0, 6) })
		local score = if r[5] ~= nil then Boards.score(self.words, r[5]) else ""
		label(row, Spans.rich(self.words[r[1]] or "…", if r[2] ~= 0 then r[2] else nil), UDim2.fromOffset(8, 0), UDim2.new(1, if score == "" then -30 else -80, 1, 0), { RichText = true, TextTransparency = if r[4] == 1 then 0.5 else 0 })
		if score ~= "" then label(row, score, UDim2.new(1, -76, 0, 0), UDim2.new(0, 50, 1, 0), { TextColor3 = Theme.accent, TextXAlignment = Enum.TextXAlignment.Right }) end
		local dot = make("Frame", row, { AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(1, -12, 0.5, 0), Size = UDim2.fromOffset(8, 8), BackgroundColor3 = if r[3] >= 4 then Theme.good elseif r[3] >= 2 then Theme.poor else Theme.bad, BorderSizePixel = 0 })
		make("UICorner", dot, { CornerRadius = UDim.new(0.5, 0) })
	end
	y += math.min(down, room) * 24 + 6
	lines(m.foot, m.fs)
	return y
end

local function feats(self: People, panel: any, wide: number, y: number, most: number): number
	local groups, names, done, of = {} :: { { any } }, {} :: { string }, 0, 0
	for _, f in self.feats.l do
		if not groups[f[1]] then
			groups[f[1]] = {}
			names[f[1]] = self.words[f[2]] or "…"
		end
		table.insert(groups[f[1]], f)
	end
	if #groups == 0 then
		label(panel, "Nothing yet.", UDim2.fromOffset(16, y), UDim2.new(1, -32, 0, 24), { TextColor3 = Theme.quiet })
		return y + 36
	end
	self.group = math.clamp(self.group, 1, #groups)
	local across = math.max(1, math.min(#groups, (wide - 24) // 104))
	for i, name in names do
		local at = i - 1
		local b = make("TextButton", panel, { Position = UDim2.fromOffset(12 + at % across * (wide - 24) / across, y + at // across * 34), Size = UDim2.fromOffset((wide - 24) / across - 6, 29), BackgroundColor3 = if i == self.group then Theme.accent else Theme.button, BorderSizePixel = 0, Font = Theme.bold, TextSize = 15, TextColor3 = if i == self.group then Theme.onAccent else Theme.text, TextTruncate = Enum.TextTruncate.AtEnd, Text = name })
		make("UICorner", b, { CornerRadius = UDim.new(0.25, 0) })
		b.Activated:Connect(function()
			self.group, self.dirty, self.drawn, self.scrolled = i, true, 0, Vector2.zero
		end)
	end
	y += math.ceil(#groups / across) * 34 + 4
	for _, f in groups[self.group] do
		of += 1
		if f[7] > 0 and f[6] >= f[7] then done += 1 end
	end
	label(panel, `{done} of {of} done`, UDim2.fromOffset(16, y), UDim2.new(1, -32, 0, 18), { TextColor3 = Theme.quiet, TextSize = 15 })
	y += 22
	local columns = if wide > 560 then 2 else 1
	local each, tall = (wide - 30) / columns, 60
	local rows = math.ceil(of / columns)
	local high = math.min(rows * tall, most - y - 12)
	local scroll = make("ScrollingFrame", panel, { Name = "Done", Position = UDim2.fromOffset(12, y), Size = UDim2.fromOffset(wide - 20, high), BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 4, ScrollBarImageColor3 = Theme.quiet, ScrollingDirection = Enum.ScrollingDirection.Y, CanvasSize = UDim2.fromOffset(0, rows * tall), CanvasPosition = self.scrolled })
	self.scroll = scroll
	for i, f in groups[self.group] do
		local got = f[7] > 0 and f[6] >= f[7]
		local card = make("Frame", scroll, { Position = UDim2.fromOffset((i - 1) % columns * each, (i - 1) // columns * tall), Size = UDim2.fromOffset(each - 6, tall - 6), BackgroundColor3 = Theme.card, BackgroundTransparency = if got then 0 else 0.4, BorderSizePixel = 0 })
		make("UICorner", card, { CornerRadius = UDim.new(0, 10) })
		local view = SlotView.new(card, 38, if got then Theme.made else Theme.slot, UDim2.fromOffset(8, 8))
		view.button.Active, view.button.Selectable = false, false
		SlotView.show(view, self.icons, { f[4][1], 1, f[4][2] }, self.looks, not got)
		label(card, self.words[f[2]] or "…", UDim2.fromOffset(56, 5), UDim2.new(1, -64, 0, 18), { Font = Theme.bold, TextColor3 = if got then (if f[5] == 2 then Theme.magic else Theme.accent) else Theme.text })
		label(card, self.words[f[3]] or "", UDim2.fromOffset(56, 23), UDim2.new(1, -64, 0, 28), { TextSize = 13, TextColor3 = Theme.quiet, TextWrapped = true, TextYAlignment = Enum.TextYAlignment.Top })
		if not got and f[7] > 1 then
			label(card, `{f[6]}/{f[7]}`, UDim2.new(1, -58, 0, 5), UDim2.fromOffset(50, 18), { TextSize = 14, TextColor3 = Theme.quiet, TextXAlignment = Enum.TextXAlignment.Right })
		end
	end
	return y + high + 12
end

local function draw(self: People)
	if self.scroll then self.scrolled = self.scroll.CanvasPosition end
	self.gui:ClearAllChildren()
	self.scroll = nil
	local whole: Vector2 = (workspace.CurrentCamera :: Camera).ViewportSize
	local message = if self.side == People.LIST then self.list else self.feats
	local people = if self.side == People.LIST and self.list then #self.list.rows else 0
	local wide = math.min(whole.X - 24, if self.side == People.FEATS then 720 elseif people > 40 then 860 elseif people > 16 then 620 else 380) // 1
	local most = whole.Y - 90
	if not self.held then
		make("TextButton", self.gui, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Theme.dim, BackgroundTransparency = Theme.dimClear, BorderSizePixel = 0, Text = "", AutoButtonColor = false, Modal = true, Selectable = false }).Activated:Connect(function() self:hide() end)
	end
	local panel = make("Frame", self.gui, { Name = "Panel", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 12), Size = UDim2.fromOffset(wide, 90), BackgroundColor3 = Theme.panel, BackgroundTransparency = if self.held then Theme.hudClear else Theme.panelClear, BorderSizePixel = 0, Active = true })
	make("UICorner", panel, { CornerRadius = UDim.new(0, Theme.panelCorner) })
	local y = 12
	if self.held then
		label(panel, "Players", UDim2.fromOffset(16, y), UDim2.new(1, -32, 0, 22), { Font = Theme.bold, TextSize = 19 })
	else
		local first
		for i, name in { "Players", "Progress" } do
			local b = make("TextButton", panel, { Position = UDim2.fromOffset(12 + (i - 1) * 104, y - 2), Size = UDim2.fromOffset(98, 32), BackgroundColor3 = if i == self.side then Theme.accent else Theme.button, BorderSizePixel = 0, Font = Theme.bold, TextSize = 17, TextColor3 = if i == self.side then Theme.onAccent else Theme.text, Text = name })
			make("UICorner", b, { CornerRadius = UDim.new(0.25, 0) })
			b.Activated:Connect(function() self:show(i, false, self.pad) end)
			if i == self.side then first = b end
		end
		local close = make("TextButton", panel, { Position = UDim2.new(1, -44, 0, y - 2), Size = UDim2.fromOffset(32, 32), BackgroundColor3 = Theme.button, BorderSizePixel = 0, Font = Theme.bold, TextSize = 17, TextColor3 = Theme.text, Text = "X" })
		make("UICorner", close, { CornerRadius = UDim.new(0.25, 0) })
		close.Activated:Connect(function() self:hide() end)
		if self.pad then GuiService.SelectedObject = first end
		y += 10
	end
	if self.side == People.LIST and self.list then
		label(panel, `{self.list.of} online`, UDim2.new(1, if self.held then -116 else -150, 0, y - (if self.held then 0 else 6)), UDim2.fromOffset(100, 22), { TextColor3 = Theme.quiet, TextXAlignment = Enum.TextXAlignment.Right })
	end
	y += 32
	if not message then
		label(panel, "One moment…", UDim2.fromOffset(16, y), UDim2.new(1, -32, 0, 24), { TextColor3 = Theme.quiet })
		y += 36
	elseif self.side == People.LIST then y = list(self, panel, wide, y, most)
	else y = feats(self, panel, wide, y, most) end
	panel.Size = UDim2.fromOffset(wide, y)
end

function People.told(self: People, kind: "list" | "feats", message: any)
	if kind == "list" then self.list = message else self.feats = message end
	self.dirty = true
end

function People.word(self: People)
	if self.visible then self.dirty = true end
end

function People.step(self: People, now: number)
	if not self.visible or not self.dirty or now - self.drawn < 0.25 then return end -- texts can come in one by one
	local message = if self.side == People.LIST then self.list else self.feats
	if message and self.scroll and now - self.drawn < PATIENCE and not Boards.ready(self.words, message) then return end
	self.dirty, self.drawn = false, now
	draw(self)
end

return People
