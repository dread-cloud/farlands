--!strict
-- What's said. Players on Roblox talk to each other in Roblox's own chat. This adds what the Minecraft server says to
-- it, what people there type if the chat bridge is on, and the list of phrases that always reach them (see Chat.java).
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local TextChatService = game:GetService("TextChatService")
local UserInputService = game:GetService("UserInputService")
local SlotView = require(script.Parent.SlotView)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any
local make = SlotView.make

type Line = { texts: { number }, how: (...string) -> string, till: number, shown: ((string) -> ())? }
local Talk = {}
Talk.__index = Talk
Talk.PATIENCE = 8 -- seconds to wait for Roblox to check a text
local COLUMNS = 4

function Talk.new(words: { [number]: string }, say: (number) -> (), closed: () -> ())
	task.spawn(function()
		local bubbles = TextChatService:WaitForChild("BubbleChatConfiguration", 10)
		if bubbles then (bubbles :: any).Enabled = true end
	end)
	local gui = make("ScreenGui", (Players.LocalPlayer :: Player):WaitForChild("PlayerGui"), { Name = "FarlandsPhrases", ResetOnSpawn = false, DisplayOrder = 4, Enabled = false })
	local self = setmetatable({ words = words, say = say, closed = closed, gui = gui, phrases = {} :: { number }, lines = {} :: { Line }, visible = false, shownAt = 0, spoke = 0, explained = false }, Talk)
	UserInputService.InputBegan:Connect(function(input, used)
		if not self.visible or used or os.clock() - self.shownAt < 0.05 then return end -- not the press that opened it
		if input.KeyCode == Enum.KeyCode.T or input.KeyCode == Enum.KeyCode.ButtonB or input.KeyCode == Enum.KeyCode.DPadUp then self:hide() end
	end)
	return self
end
export type Talk = typeof(Talk.new(nil :: any, nil :: any, nil :: any))

-- Roblox reads these as markup
local function plain(text: string): string
	return (string.gsub(string.gsub(string.gsub(text, "&", "&amp;"), "<", "&lt;"), ">", "&gt;"))
end

-- A line in the chat, once all its texts have been checked. Lines stay in order.
function Talk.line(self: Talk, texts: { number }, how: (...string) -> string, shown: ((string) -> ())?)
	table.insert(self.lines, { texts = texts, how = how, till = os.clock() + Talk.PATIENCE, shown = shown })
end

-- What can be said, by the numbers of the texts. The first time also explains who hears what.
function Talk.offer(self: Talk, phrases: { number }, typed: boolean?)
	self.phrases = phrases
	if self.explained or not (typed or #phrases > 0) then return end
	self.explained = true
	self:line({}, function()
		return if typed then "Players on Minecraft see what you type here, and you see what they type. Whispers stay on Roblox."
			else "This chat is for players on Roblox. Players on Minecraft don't see it: for something everyone sees, press T or the Say button."
	end)
end

function Talk.system(self: Talk, text: number)
	self:line({ text }, function(t) return plain(t) end)
end

function Talk.said(self: Talk, from: number, phrase: number, figure: BasePart?)
	if self.phrases[phrase] then self:chat(from, self.phrases[phrase], figure) end
end

-- `figure` is who said it, if they're in sight
function Talk.chat(self: Talk, from: number, text: number, figure: BasePart?)
	self:line({ from, text }, function(name, t) return `<b>{plain(name)}</b>: {plain(t)}` end, function(t)
		if figure and figure.Parent then
			local on: BasePart = figure
			pcall(function() TextChatService:DisplayBubble(on, t) end)
		end
	end)
end

function Talk.step(self: Talk)
	while #self.lines > 0 do
		local line = self.lines[1]
		local texts, ready = {}, true
		for i, id in line.texts do
			local t = self.words[id]
			if t then texts[i] = t else ready = false end
		end
		if not ready and os.clock() < line.till then return end
		table.remove(self.lines, 1)
		if ready then
			local channels = TextChatService:FindFirstChild("TextChannels")
			local channel = channels and channels:FindFirstChild("RBXSystem")
			if channel then (channel :: TextChannel):DisplaySystemMessage(line.how(table.unpack(texts))) end
			if line.shown then line.shown(texts[#texts]) end
		end
	end
end

-- The list to pick from
local function build(self: Talk)
	self.gui:ClearAllChildren()
	local whole: Vector2 = self.gui.AbsoluteSize
	local across = if whole.X < whole.Y then 2 else COLUMNS
	local wide = math.min(170, (whole.X - 40) / across)
	local tall = 44
	local panel = make("Frame", self.gui, { Name = "Panel", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(wide * across + 16, math.ceil(#self.phrases / across) * tall + 52), BackgroundColor3 = Theme.panel, BackgroundTransparency = Theme.panelClear, BorderSizePixel = 0 })
	make("UICorner", panel, { CornerRadius = UDim.new(0, Theme.panelCorner) })
	make("TextLabel", panel, { Position = UDim2.fromOffset(16, 0), Size = UDim2.new(1, -60, 0, 40), BackgroundTransparency = 1, Font = Theme.bold, TextSize = 18, TextColor3 = Theme.text, Text = "Say to everyone", TextXAlignment = Enum.TextXAlignment.Left })
	local function button(text: string, place: UDim2, size: UDim2, does: () -> ()): any
		local b = make("TextButton", panel, { Position = place, Size = size, BackgroundColor3 = Theme.button, BorderSizePixel = 0, Font = Theme.font, TextSize = 17, TextColor3 = Theme.text, Text = text, TextTruncate = Enum.TextTruncate.AtEnd, Modal = true })
		make("UICorner", b, { CornerRadius = UDim.new(0.2, 0) })
		b.Activated:Connect(does)
		return b
	end
	button("X", UDim2.new(1, -42, 0, 6), UDim2.fromOffset(32, 30), function() self:hide() end)
	local first: any = nil
	for i, id in self.phrases do
		local b = button(self.words[id] or "…", UDim2.fromOffset(8 + (i - 1) % across * wide, 44 + (i - 1) // across * tall), UDim2.fromOffset(wide - 6, tall - 6), function()
			self:hide()
			if os.clock() - self.spoke < 1.2 then return end -- the server ignores people who are faster than this
			self.spoke = os.clock()
			self.say(i - 1)
		end)
		first = first or b
	end
	return first
end

function Talk.show(self: Talk, gamepad: boolean)
	if self.visible or #self.phrases == 0 then return end
	local first = build(self)
	self.visible, self.shownAt = true, os.clock()
	self.gui.Enabled = true
	if gamepad then GuiService.SelectedObject = first end
end

function Talk.hide(self: Talk)
	if not self.visible then return end
	self.visible = false
	self.gui.Enabled = false
	GuiService.SelectedObject = nil
	self.closed()
end

return Talk
