--!strict
-- Writing on a sign, or in a book. What's typed stays here until Roblox has allowed it, so a "no" loses nothing.
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Inputs = require(Shared.Inputs)
local SlotView = require(script.Parent.SlotView)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any
local make = SlotView.make

local Writer = {}
Writer.__index = Writer
Writer.PAGES = 100
local PATIENCE = 15 -- seconds for Roblox to say something

type Text = { was: string, now: string, word: number? } -- `was`: what came from the server, `word` until that's checked
type Does = { send: (...any) -> (), closed: () -> () }

function Writer.new(words: { [number]: string }, does: Does)
	local gui = make("ScreenGui", (Players.LocalPlayer :: Player):WaitForChild("PlayerGui"), { Name = "FarlandsWriter", ResetOnSpawn = false, DisplayOrder = 4, Enabled = false })
	local self = setmetatable({ words = words, does = does, gui = gui, visible = false, kind = "", at = {} :: { number }, texts = {} :: { Text }, page = 1, boxes = {} :: { TextBox }, title = nil :: TextBox?, count = nil :: TextLabel?, waiting = nil :: number?, done = nil :: TextButton? }, Writer)
	UserInputService.InputBegan:Connect(function(input)
		if self.visible and input.KeyCode == Enum.KeyCode.ButtonB then self:save(true) end
	end)
	return self
end
export type Writer = typeof(Writer.new(nil :: any, nil :: any))

-- How wide Minecraft's letters are, roughly: a line of a sign has room for 90 of these, a hanging one's for 60
local THIN: { [string]: number } = {}
for wide, letters in { [2] = "i!.,:;|'", [3] = "l`", [4] = "I[]t ", [5] = "fk(){}<>\"*" } do
	for l in string.gmatch(letters, ".") do THIN[l] = wide end
end
function Writer.fit(text: string, wide: number): string
	local used, out = 0, ""
	for _, code in utf8.codes(text) do
		local l = utf8.char(code)
		used += THIN[l] or 6
		if used > wide then break end
		out ..= l
	end
	return out
end

local function text(self: Writer, word: number?): Text
	local known = if word then self.words[word] else ""
	return { was = known or "", now = known or "", word = if known then nil else word }
end

local function keep(self: Writer) -- what's in the boxes
	if self.kind == "book" then
		if self.boxes[1] and self.texts[self.page] then self.texts[self.page].now = self.boxes[1].Text end
	else
		for i, box in self.boxes do self.texts[i].now = box.Text end
	end
end

local function fill(self: Writer)
	if self.kind == "book" then
		self.boxes[1].Text = self.texts[self.page].now
		if self.count then self.count.Text = `{self.page} of {#self.texts}` end
	else
		for i, box in self.boxes do box.Text = self.texts[i].now end
	end
end

local function shut(self: Writer)
	self.visible, self.gui.Enabled, self.waiting = false, false, nil
	GuiService.SelectedObject = nil
	self.gui:ClearAllChildren()
	self.does.closed()
end

-- `give`: leave it as it was
function Writer.save(self: Writer, give: boolean)
	if self.waiting then return end
	if give then
		for i, t in self.texts do t.now = t.was end
	else keep(self) end
	local out: { any } = {}
	if self.kind == "sign" then
		out = { "sign", self.at[1], self.at[2], self.at[3], self.at[4] }
		for i = 1, 4 do table.insert(out, if self.texts[i].now ~= self.texts[i].was then self.texts[i].now else 0) end
	else
		if give then
			shut(self) -- Minecraft doesn't mind
			return
		end
		local title = if self.title and string.find(self.title.Text, "%S") then self.title.Text else 0 :: any
		local last = #self.texts
		while last > 0 and self.texts[last].now == "" do last -= 1 end
		out = { "book", title, last }
		for i = 1, last do
			if self.texts[i].now ~= self.texts[i].was then
				table.insert(out, i - 1)
				table.insert(out, self.texts[i].now)
			end
		end
	end
	self.does.send(table.unpack(out))
	self.waiting = os.clock() + PATIENCE
	if self.done then self.done.Text = "Checking…" end
end

local function button(panel: Instance, words: string, x: number, wide: number, main: boolean, does: () -> ()): TextButton
	local b = make("TextButton", panel, { Position = UDim2.new(x, 0, 1, -48), Size = UDim2.new(wide, -8, 0, 38), BackgroundColor3 = if main then Theme.accent else Theme.button, BorderSizePixel = 0, Font = Theme.bold, TextSize = 18, TextColor3 = if main then Theme.onAccent else Theme.text, Text = words })
	make("UICorner", b, { CornerRadius = UDim.new(0.2, 0) })
	b.Activated:Connect(does)
	return b
end

local function box(panel: Instance, y: number, tall: number, hint: string): TextBox
	local b = make("TextBox", panel, { Position = UDim2.fromOffset(16, y), Size = UDim2.new(1, -32, 0, tall), BackgroundColor3 = Theme.slot, BorderSizePixel = 0, Font = Theme.font, TextSize = 20, TextColor3 = Theme.text, PlaceholderText = hint, PlaceholderColor3 = Theme.quiet, Text = "", ClearTextOnFocus = false, TextWrapped = true })
	make("UICorner", b, { CornerRadius = UDim.new(0, 8) })
	return b
end

local function open(self: Writer, kind: string, name: string, high: number): any
	if self.visible then self.gui:ClearAllChildren() end
	self.kind, self.boxes, self.title, self.count, self.waiting = kind, {}, nil, nil, nil
	make("TextButton", self.gui, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Theme.dim, BackgroundTransparency = Theme.dimClear, BorderSizePixel = 0, Text = "", AutoButtonColor = false, Modal = true, Selectable = false })
	local screen = (workspace.CurrentCamera :: Camera).ViewportSize
	-- High up: the keyboard of a phone comes over the lower half
	local panel = make("Frame", self.gui, { Name = "Panel", AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 12), Size = UDim2.fromOffset(math.min(440, screen.X - 24), math.min(high, screen.Y - 90)), BackgroundColor3 = Theme.panel, BackgroundTransparency = Theme.panelClear, BorderSizePixel = 0 })
	make("UICorner", panel, { CornerRadius = UDim.new(0, Theme.panelCorner) })
	make("TextLabel", panel, { Name = "Title", Position = UDim2.fromOffset(16, 8), Size = UDim2.new(1, -32, 0, 28), BackgroundTransparency = 1, Font = Theme.bold, TextSize = 22, TextColor3 = Theme.text, Text = name, TextXAlignment = Enum.TextXAlignment.Left })
	self.visible, self.gui.Enabled = true, true
	return panel
end

-- `at`: x, y, z, 1 for the front. `word`: its four lines as they are. `hanging`: those have less room.
function Writer.sign(self: Writer, at: { number }, word: number, hanging: boolean)
	self.at = at
	local all = self.words[word]
	local lines = string.split(all or "", "\n")
	self.texts = {}
	for i = 1, 4 do self.texts[i] = { was = lines[i] or "", now = lines[i] or "", word = if all then nil else word } end
	local panel = open(self, "sign", "Sign", 262)
	for i = 1, 4 do
		local b = box(panel, 42 + (i - 1) * 42, 36, `Line {i}`)
		b:GetPropertyChangedSignal("Text"):Connect(function()
			if b.Text == self.texts[i].was then return end
			local fits = string.sub(Writer.fit((string.gsub(b.Text, "%c", "")), if hanging then 60 else 90), 1, Inputs.LINE)
			if b.Text ~= fits then b.Text = fits end
		end)
		b.FocusLost:Connect(function(enter: boolean)
			if enter and i < 4 and self.boxes[i + 1] then self.boxes[i + 1]:CaptureFocus() end
		end)
		self.boxes[i] = b
	end
	button(panel, "Leave it", 0.03, 0.47, false, function() self:save(true) end)
	self.done = button(panel, "Done", 0.51, 0.47, true, function() self:save(false) end)
	fill(self)
	if UserInputService.PreferredInput == Enum.PreferredInput.KeyboardAndMouse then self.boxes[1]:CaptureFocus() end
end

function Writer.book(self: Writer, pages: { number })
	self.texts = {}
	for i, word in pages do self.texts[i] = text(self, word) end
	if #self.texts == 0 then self.texts[1] = text(self, nil) end
	self.page = 1
	local panel = open(self, "book", "Book", 520)
	local tall = panel.Size.Y.Offset
	local b = box(panel, 42, tall - 190, "Write here")
	b.MultiLine, b.TextYAlignment, b.TextXAlignment = true, Enum.TextYAlignment.Top, Enum.TextXAlignment.Left
	b:GetPropertyChangedSignal("Text"):Connect(function()
		if (utf8.len(b.Text) or math.huge) > Inputs.PAGE then b.Text = string.sub(b.Text, 1, (utf8.offset(b.Text, Inputs.PAGE + 1) or Inputs.PAGE + 1) - 1) end
	end)
	self.boxes[1] = b
	local function turn(by: number)
		keep(self)
		local to = self.page + by
		if to < 1 or to > Writer.PAGES then return end
		if to > #self.texts then table.insert(self.texts, text(self, nil)) end
		self.page = to
		fill(self)
	end
	local row = make("Frame", panel, { Position = UDim2.fromOffset(0, tall - 140 + 46), Size = UDim2.new(1, 0, 0, 0), BackgroundTransparency = 1 })
	button(row, "Back", 0.03, 0.25, false, function() turn(-1) end)
	self.count = make("TextLabel", row, { Position = UDim2.new(0.3, 0, 0, -48), Size = UDim2.new(0.4, 0, 0, 38), BackgroundTransparency = 1, Font = Theme.font, TextSize = 18, TextColor3 = Theme.quiet, Text = "" })
	button(row, "Next", 0.73, 0.25, false, function() turn(1) end)
	local title = box(panel, tall - 94, 36, "Title, to finish it for good")
	title:GetPropertyChangedSignal("Text"):Connect(function()
		if (utf8.len(title.Text) or 99) > 32 then title.Text = string.sub(title.Text, 1, (utf8.offset(title.Text, 33) or 33) - 1) end
	end)
	self.title = title
	button(panel, "Throw away", 0.03, 0.47, false, function() self:save(true) end)
	self.done = button(panel, "Save", 0.51, 0.47, true, function() self:save(false) end)
	fill(self)
end

-- Whether Roblox let it through
function Writer.answer(self: Writer, ok: boolean)
	if not self.visible or not self.waiting then return end
	self.waiting = nil
	if ok then shut(self) elseif self.done then self.done.Text = "Try again" end
end

-- What it said before has been checked
function Writer.word(self: Writer, id: number, known: string)
	if not self.visible then return end
	keep(self)
	for i, t in self.texts do
		if t.word ~= id then continue end
		local was = if self.kind == "sign" then string.split(known, "\n")[i] or "" else known
		if t.now == t.was then t.now = was end
		t.was, t.word = was, nil
	end
	fill(self)
end

function Writer.hide(self: Writer)
	if self.visible then shut(self) end
end

function Writer.step(self: Writer, now: number)
	if self.waiting and now > self.waiting then self:answer(false) end
end

return Writer
