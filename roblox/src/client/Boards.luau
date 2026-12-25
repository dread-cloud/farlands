--!strict
-- What the Minecraft server puts around the edges: boss bars, the scoreboard at the side, effects, and a card
-- when they've done something. Texts wait until Roblox has checked them; until then the last ones stay.
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Bag = require(Shared.Bag)
local Spans = require(Shared.Spans)
local World = require(Shared.World)
local IconSheet = require(script.Parent.IconSheet)
local SlotView = require(script.Parent.SlotView)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any
local make = SlotView.make

local Boards = {}
Boards.__index = Boards
Boards.PATIENCE = 2 -- seconds to wait for Roblox before showing the rest without it
local CARD = 5 -- seconds a card stays
local ROMAN = { "I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X" }

type Words = { [number]: string }
type Pending = { message: any, since: number }

function Boards.new(words: Words, looks: { [number]: World.Look })
	local gui = make("ScreenGui", (Players.LocalPlayer :: Player):WaitForChild("PlayerGui"), { Name = "FarlandsBoards", ResetOnSpawn = false })
	local whole = function(name: string): any return make("Frame", gui, { Name = name, Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1 }) end
	return setmetatable({
		words = words, looks = looks, gui = gui, bars = whole("Bosses"), side = whole("Side"), effects = whole("Effects"), cards = whole("Cards"), icons = nil :: IconSheet.IconSheet?,
		waiting = {} :: { [string]: Pending }, bossTexts = {} :: { TextLabel }, lasting = {} :: { { label: TextLabel, name: string, till: number? } }, told = {} :: { any }, card = nil :: any, cardTill = 0, high = 0, second = 0,
	}, Boards)
end
export type Boards = typeof(Boards.new(nil :: any, nil :: any))

-- Whether every text in a message has been checked
function Boards.ready(words: Words, message: any): boolean
	for _, w in message.words or {} do
		if not words[w] then return false end
	end
	return true
end

-- A score is a number, or the number of a text in a list of one
function Boards.score(words: Words, s: any): string
	return if type(s) == "table" then words[s[1]] or "" else tostring(s)
end

local function touch(): boolean
	return game:GetService("UserInputService").PreferredInput == Enum.PreferredInput.Touch
end
local function screen(): Vector2 return (workspace.CurrentCamera :: Camera).ViewportSize end
local function wide(text: string, size: number): number return (utf8.len(text) or #text) * size * 0.56 end

local function bosses(self: Boards, m: any)
	self.bars:ClearAllChildren()
	local long = math.min(300, screen().X * 0.5) // 1
	local y = 8
	for _, b in m.l do
		if y > screen().Y / 3 then break end
		local colour = Theme.boss[b[4]] or Theme.accent
		make("TextLabel", self.bars, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, y), Size = UDim2.fromOffset(long * 1.6, 20), BackgroundTransparency = 1, Font = Theme.bold, TextSize = 17, TextColor3 = Theme.text, TextStrokeTransparency = 0.4, RichText = true, TextTruncate = Enum.TextTruncate.AtEnd, Text = Spans.rich(self.words[b[1]] or "", if b[2] ~= 0 then b[2] else nil) })
		local back = make("Frame", self.bars, { Name = "Bar", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, y + 22), Size = UDim2.fromOffset(long, 9), BackgroundColor3 = Theme.panel, BackgroundTransparency = Theme.hudClear, BorderSizePixel = 0 })
		make("UICorner", back, { CornerRadius = UDim.new(0.5, 0) })
		local fill = make("Frame", back, { Name = "Fill", Size = UDim2.fromScale(math.clamp(b[3], 0, 1), 1), BackgroundColor3 = colour, BorderSizePixel = 0 })
		make("UICorner", fill, { CornerRadius = UDim.new(0.5, 0) })
		for i = 1, b[5] - 1 do
			make("Frame", back, { AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.fromScale(i / b[5], 0), Size = UDim2.new(0, 2, 1, 0), BackgroundColor3 = Theme.panel, BackgroundTransparency = 0.3, BorderSizePixel = 0, ZIndex = 2 })
		end
		y += 38
	end
	self.high = if #m.l > 0 then y else 0
end

local function side(self: Boards, m: any)
	self.side:ClearAllChildren()
	if not m.rows then return end
	local tall = math.clamp(screen().Y * 0.62 / (#m.rows + 1.4), 10, 20) // 1
	local size = tall * 0.8 // 1
	local title = self.words[m.title] or ""
	local broad = wide(title, size + 1)
	local rows = {}
	for _, r in m.rows do
		local text, score = self.words[r[1]] or "", Boards.score(self.words, r[3])
		table.insert(rows, { text, r[2], score })
		broad = math.max(broad, wide(text, size) + (if score == "" then 0 else wide(score, size) + 12))
	end
	broad = math.clamp(broad + 20, 90, math.min(300, screen().X * 0.4)) // 1
	local panel = make("Frame", self.side, { Name = "Board", AnchorPoint = Vector2.new(1, 0.5), Position = if touch() then UDim2.new(1, -150, 0.36, 0) else UDim2.new(1, -8, 0.45, 0), Size = UDim2.fromOffset(broad, tall * (#rows + 1) + 14), BackgroundColor3 = Theme.panel, BackgroundTransparency = Theme.hudClear, BorderSizePixel = 0 })
	make("UICorner", panel, { CornerRadius = UDim.new(0, 10) })
	local function label(text: string, spans: any, y: number, right: boolean, props: { [string]: any })
		local l = make("TextLabel", panel, { Position = UDim2.fromOffset(10, y), Size = UDim2.new(1, -20, 0, tall), BackgroundTransparency = 1, Font = Theme.font, TextSize = size, TextColor3 = Theme.text, RichText = true, TextTruncate = Enum.TextTruncate.AtEnd, TextXAlignment = if right then Enum.TextXAlignment.Right else Enum.TextXAlignment.Left, Text = Spans.rich(text, if spans ~= 0 then spans else nil) })
		for k, v in props do l[k] = v end
	end
	label(title, m.s or 0, 5, false, { Font = Theme.bold, TextSize = size + 1, TextColor3 = Theme.accent, TextXAlignment = Enum.TextXAlignment.Center })
	for i, r in rows do
		label(r[1], r[2], 8 + i * tall, false, if r[3] == "" then {} else { Size = UDim2.new(1, -26 - wide(r[3], size) // 1, 0, tall) })
		if r[3] ~= "" then label(r[3], 0, 8 + i * tall, true, { TextColor3 = Theme.quiet }) end
	end
end

local function clock(seconds: number): string
	if seconds >= 3600 then return string.format("%d:%02d:%02d", seconds // 3600, seconds // 60 % 60, seconds % 60) end
	return string.format("%d:%02d", seconds // 60, seconds % 60)
end

-- [name, level, seconds or -1, 1 if it's bad for them]
function Boards.magic(self: Boards, list: { { any } })
	self.effects:ClearAllChildren()
	self.lasting = {}
	for i, e in list do
		if i > 10 then break end
		local name = Bag.plain(e[1])
		if e[2] > 1 then name ..= " " .. (ROMAN[e[2]] or tostring(e[2])) end
		local chip = make("Frame", self.effects, { AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -8, 0, 8 + (i - 1) * 24), Size = UDim2.fromOffset(math.max(118, wide(name .. " 00:00", 14) + 26) // 1, 21), BackgroundColor3 = Theme.panel, BackgroundTransparency = Theme.hudClear, BorderSizePixel = 0 })
		make("UICorner", chip, { CornerRadius = UDim.new(0.5, 0) })
		local dot = make("Frame", chip, { Position = UDim2.fromOffset(7, 7), Size = UDim2.fromOffset(7, 7), BackgroundColor3 = if e[4] == 1 then Theme.bad else Theme.good, BorderSizePixel = 0 })
		make("UICorner", dot, { CornerRadius = UDim.new(0.5, 0) })
		local label = make("TextLabel", chip, { Position = UDim2.fromOffset(20, 0), Size = UDim2.new(1, -28, 1, 0), BackgroundTransparency = 1, Font = Theme.font, TextSize = 14, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left, Text = name })
		table.insert(self.lasting, { label = label, name = name, till = if e[3] >= 0 then os.clock() + e[3] else nil })
	end
	self.second = 0
end

function Boards.toast(self: Boards, t: any)
	if #self.told < 8 then table.insert(self.told, { message = t, since = os.clock() }) end
end

function Boards.show(self: Boards, kind: "bosses" | "side", message: any)
	local before = self.waiting[kind]
	self.waiting[kind] = { message = message, since = if before then before.since else os.clock() }
end

local function card(self: Boards, t: any)
	local title = self.words[t.title] or ""
	local head = if t.kind == 2 then "Challenge done!" elseif t.kind == 1 then "Goal reached!" else "New achievement!"
	local broad = math.clamp(math.max(wide(title, 17), wide(head, 14)) + 74, 180, 320) // 1
	local panel = make("Frame", self.cards, { Name = "Card", AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -8, 0, 8), Size = UDim2.fromOffset(broad, 54), BackgroundColor3 = Theme.card, BorderSizePixel = 0, ZIndex = 5 })
	make("UICorner", panel, { CornerRadius = UDim.new(0, 12) })
	make("UIStroke", panel, { Color = if t.kind == 2 then Theme.magic else Theme.accent, Thickness = 2 })
	local view = SlotView.new(panel, 38, Theme.slot, UDim2.fromOffset(8, 8))
	SlotView.show(view, self.icons, { t.i[1], 1, t.i[2] }, self.looks)
	view.button.ZIndex = 5
	make("TextLabel", panel, { Position = UDim2.fromOffset(56, 7), Size = UDim2.new(1, -66, 0, 18), BackgroundTransparency = 1, Font = Theme.font, TextSize = 14, TextColor3 = if t.kind == 2 then Theme.magic else Theme.accent, TextXAlignment = Enum.TextXAlignment.Left, Text = head, ZIndex = 5 })
	make("TextLabel", panel, { Position = UDim2.fromOffset(56, 25), Size = UDim2.new(1, -66, 0, 20), BackgroundTransparency = 1, Font = Theme.bold, TextSize = 17, TextColor3 = Theme.text, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd, Text = title, ZIndex = 5 })
	return panel
end

function Boards.step(self: Boards, now: number)
	for kind, p in self.waiting do
		if now - p.since < Boards.PATIENCE and not Boards.ready(self.words, p.message) then continue end
		self.waiting[kind] = nil
		if kind == "bosses" then bosses(self, p.message) else side(self, p.message) end
	end
	if self.card and now > self.cardTill then
		self.card:Destroy()
		self.card = nil
	end
	local first = self.told[1]
	if first and not self.card and (self.words[first.message.title] or now - first.since > Boards.PATIENCE * 4) then
		table.remove(self.told, 1)
		if self.words[first.message.title] then
			self.card = card(self, first.message)
			self.cardTill = now + CARD
		end
	end
	self.effects.Position = UDim2.fromOffset(0, if self.card then 62 else 0)
	if now < self.second then return end
	self.second = now + 0.25
	for _, l in self.lasting do
		if not l.till then continue end
		local left = math.max(0, math.ceil(l.till - now))
		l.label.Text = `{l.name}  {clock(left)}`
		l.label.TextTransparency = if left <= 10 and now % 1 < 0.5 then 0.5 else 0
	end
end

return Boards
