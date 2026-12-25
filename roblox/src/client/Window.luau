--!strict
-- The bag, and whatever is open next to it: a chest, a furnace, a list of things to make. Screens with more to them,
-- like trading, are in Panels. What clicks do is up to shared/Bag; how it looks is up to first/Theme. Yours is on the right, the rest on the left (or above, on a tall screen).
--   Mouse:   click picks up and puts down, right click takes half or puts one, Shift-click sends across, or drag
--   Touch:   tap an item, then tap where it goes (or again to send it across); hold for half; or drag
--   Gamepad: A picks up and puts down, X half or one, Y sends across, B closes
local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Bag = require(Shared.Bag)
local Icons = require(Shared.Icons)
local Recipes = require(Shared.Recipes)
local World = require(Shared.World)
local IconSheet = require(script.Parent.IconSheet)
local Panels = require(script.Parent.Panels)
local SlotView = require(script.Parent.SlotView)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any
local make = SlotView.make
local THEIRS = Bag.THEIRS
local PAD = 18
local HOLD = 0.45 -- seconds of holding a finger down for half

type Place = { slot: number, view: SlotView.View, x: number, y: number, size: number } -- where, on the panel
type Press = { place: Place, input: any, at: number, x: number, y: number, right: boolean, touch: boolean, done: boolean }
type Does = { send: (...any) -> (), open: () -> (), closed: () -> (), device: () -> string } -- open: the player asked for their bag

type Source = { count: number, at: (number) -> ({ any }?, boolean?, number?) } -- a list of pictures: each item, whether it's faded, and its number

local Window = {}
Window.__index = Window

---------------------------------------------------------------- what the left side has in it

-- Slots of a window that isn't a plain grid: the slot, across and down in slots, what goes there
type Spot = { any }
local COOKING: { Spot } = { { 0, 1.6, 0.3, "Put in" }, { 1, 1.6, 2.7, "Fuel" }, { 2, 6, 1.5, "Done" } }
local JOINING: { Spot } = { { 0, 0.8, 1.2, "First" }, { 1, 3, 1.2, "Second" }, { 2, 6.4, 1.2, "Result" } }
local SPOTS: { [string]: { Spot } } = {
	furnace = COOKING, blast_furnace = COOKING, smoker = COOKING, anvil = JOINING, grindstone = JOINING, cartography_table = JOINING,
	smithing = { { 0, 0.2, 1.2, "Pattern" }, { 1, 2, 1.2, "Item" }, { 2, 3.8, 1.2, "Material" }, { 3, 6.8, 1.2, "Result" } },
	brewing_stand = { { 3, 4, 0.1, "Mix in" }, { 0, 2.4, 2.4, "Bottle" }, { 1, 4, 2.4, "Bottle" }, { 2, 5.6, 2.4, "Bottle" }, { 4, 0.2, 0.1, "Fuel" } },
}
local TITLES: { [string]: string } = {
	bag = "Bag", crafting = "Workbench", furnace = "Furnace", blast_furnace = "Blast furnace", smoker = "Smoker", hopper = "Hopper", shulker_box = "Travel box",
	generic_3x3 = "Launcher", crafter_3x3 = "Auto maker", anvil = "Repair", grindstone = "Grindstone", cartography_table = "Map table", smithing = "Upgrades", brewing_stand = "Brewing",
	merchant = "Trade", stonecutter = "Cut stone", loom = "Banners", enchantment = "Enchant", beacon = "Beacon", lectern = "Book", book = "Book", mount = "Ride",
}
local WEAR = { { 39, "Head" }, { 38, "Body" }, { 37, "Legs" }, { 36, "Feet" }, { 40, "Other hand" } }

function Window.new(bag: Bag.Bag, recipes: Recipes.Recipes, world: World.World, words: { [number]: string }, does: Does)
	local playerGui = (Players.LocalPlayer :: Player):WaitForChild("PlayerGui")
	-- Covers the whole screen, and frees the mouse. A click on it is a click next to the window.
	local back = make("ScreenGui", playerGui, { Name = "FarlandsBack", ResetOnSpawn = false, ScreenInsets = Enum.ScreenInsets.None, DisplayOrder = 2, Enabled = false })
	make("TextButton", back, { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Theme.dim, BackgroundTransparency = Theme.dimClear, BorderSizePixel = 0, Text = "", AutoButtonColor = false, Modal = true, Selectable = false })
	local gui = make("ScreenGui", playerGui, { Name = "FarlandsWindow", ResetOnSpawn = false, DisplayOrder = 3, Enabled = false, ZIndexBehavior = Enum.ZIndexBehavior.Sibling })
	local ghost = make("ImageLabel", gui, { Name = "Ghost", AnchorPoint = Vector2.new(0.5, 0.5), BackgroundTransparency = 1, BorderSizePixel = 0, ImageRectSize = Vector2.one * Icons.SIZE, Visible = false, ZIndex = 10 })
	local self = setmetatable({
		bag = bag, recipes = recipes, world = world, words = words, does = does, icons = nil :: IconSheet.IconSheet?,
		visible = false, back = back, gui = gui, ghost = ghost, panel = nil :: any, built = "", dirty = false, wait = 0,
		places = {} :: { Place }, size = 0, corner = Vector2.zero, whole = Vector2.zero,
		hover = nil :: Place?, press = nil :: Press?,
		list = {} :: { Recipes.Entry }, cells = {} :: { { view: SlotView.View, id: number? } }, scroll = nil :: any, chosen = nil :: number?,
		source = nil :: Source?, picked = nil :: number?, rows = {} :: { [number]: any }, rowsKey = "",
		choices = {} :: { any }, book = nil :: any, level = 0, creative = false, making = false, stock = {} :: { any }, search = nil :: any,
		found = {} :: { any }, wanted = "", wantedOf = -1, first = 0, second = 0,
		card = nil :: any, bars = {} :: { [string]: any }, nextMake = 0,
	}, Window)
	self:listen()
	return self
end
export type Window = typeof(Window.new(nil :: any, nil :: any, nil :: any, nil :: any, nil :: any))

---------------------------------------------------------------- building it

local function label(parent: any, x: number, y: number, wide: number, tall: number, text: string, colour: Color3?, size: number?): any
	return make("TextLabel", parent, { Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(wide, tall), BackgroundTransparency = 1, Font = Theme.font, TextSize = size or tall * 0.8,
		TextColor3 = colour or Theme.quiet, Text = text, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd })
end
local function button(parent: any, text: string, main: boolean, does: () -> ()): any
	local b = make("TextButton", parent, { BackgroundColor3 = if main then Theme.accent else Theme.button, BorderSizePixel = 0, Font = Theme.bold, TextColor3 = if main then Theme.onAccent else Theme.text, Text = text, Visible = false })
	make("UICorner", b, { CornerRadius = UDim.new(0.2, 0) })
	b.Activated:Connect(does)
	return b
end

-- What's on the left
function Window.kind(self: Window): string
	local w = self.bag.window
	if w.id == 0 and self.book then return "book" end
	return if w.kind == "bag" and self.creative and not self.making then "creative" else w.kind
end

function Window.title(self: Window): string
	local w = self.bag.window
	local book = self.book
	if book and book.title then return self.words[book.title] or "Book" end
	if self:kind() == "book" then return "Book" end
	local own = w.title and self.words[w.title]
	return own or TITLES[w.kind] or "Storage"
end

-- A slot people can put things in, at x, y on the panel
local function place(self: Window, slot: number, x: number, y: number, size: number, colour: Color3?)
	local view = SlotView.new(self.panel, size, colour or Theme.slot, UDim2.fromOffset(x, y))
	local p: Place = { slot = slot, view = view, x = x, y = y, size = size }
	table.insert(self.places, p)
	view.button.InputBegan:Connect(function(input: InputObject)
		local kind = input.UserInputType
		local touch, right = kind == Enum.UserInputType.Touch, kind == Enum.UserInputType.MouseButton2
		if kind == Enum.UserInputType.MouseMovement then
			self.hover = p
			self.dirty = true
		elseif touch or right or kind == Enum.UserInputType.MouseButton1 then
			self.press = { place = p, input = input, at = os.clock(), x = input.Position.X, y = input.Position.Y, right = right, touch = touch, done = false }
		end
	end)
	view.button.InputEnded:Connect(function(input: InputObject)
		if input.UserInputType == Enum.UserInputType.MouseMovement and self.hover == p then
			self.hover = nil
			self.dirty = true
		end
	end)
	view.button.SelectionGained:Connect(function() -- gamepad
		self.hover = p
		self.dirty = true
	end)
	view.button.Activated:Connect(function(input: InputObject)
		if string.find(input.UserInputType.Name, "Gamepad") then self:click(p, {}) end
	end)
end

local function gridOf(self: Window, from: number, count: number, across: number, x: number, y: number, c: number, colour: Color3?)
	for i = 0, count - 1 do
		place(self, from + i, x + i % across * c * (1 + Theme.gap), y + i // across * c * (1 + Theme.gap), c, colour)
	end
end

-- The list of things to make. Only the rows in sight exist.
local function makeList(self: Window, x: number, y: number, c: number, rows: number)
	local step = c * (1 + Theme.gap)
	local tall = rows * step - c * Theme.gap
	local scroll = make("ScrollingFrame", self.panel, { Name = "Make", Position = UDim2.fromOffset(x - 3, y - 3), Size = UDim2.fromOffset(step * 9 + 6, tall + 6), BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 4, ScrollBarImageColor3 = Theme.quiet, ScrollingDirection = Enum.ScrollingDirection.Y, CanvasSize = UDim2.new() })
	self.scroll = scroll
	for i = 1, (math.ceil(rows) + 1) * 9 do
		local cell = { view = SlotView.new(scroll, c, Theme.slot), id = nil :: number? }
		cell.view.button.Activated:Connect(function()
			if cell.id then self:pick(cell.id) end
		end)
		self.cells[i] = cell
	end
	scroll:GetPropertyChangedSignal("CanvasPosition"):Connect(function() self:showList() end)
end

local TOOLS: Panels.Tools = { label = label, button = button, place = place, grid = gridOf, list = makeList }
local BUTTONS = { "make", "makeAll", "across", "half", "one", "drop", "delete" }

local function build(self: Window)
	local whole: Vector2 = self.gui.AbsoluteSize
	local w = self.bag.window
	local kind = self:kind()
	local key = `{kind} {w.kind} {w.size} {whole} {self.creative}`
	if key == self.built then return end
	self.built, self.whole = key, whole
	if self.panel then self.panel:Destroy() end
	self.places, self.cells, self.bars = {}, {}, {}
	self.scroll, self.hover, self.press = nil, nil, nil
	self.source, self.picked, self.rows, self.rowsKey, self.search = nil, nil, {}, "", nil

	local step = 1 + Theme.gap
	local wide, tall = 9 * step - Theme.gap, 7.35 -- one side, in slots
	local stacked = whole.X < whole.Y
	local c = math.min(Theme.biggest, (whole.X - PAD * 2 - 8) / (if stacked then wide else wide * 2 + 0.5), (whole.Y - PAD - 8) / (if stacked then tall * 2 + 1.35 else tall + 1)) // 1
	local head = c * 0.95
	local across, down = wide * c, tall * c
	local size = if stacked then Vector2.new(across + PAD * 2, down * 2 + c * 0.25 + head + PAD) else Vector2.new(across * 2 + c * 0.5 + PAD * 2, down + head + PAD)
	self.size = c
	self.panel = make("Frame", self.gui, { Name = "Panel", AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(size.X, size.Y), BackgroundColor3 = Theme.panel, BackgroundTransparency = Theme.panelClear, BorderSizePixel = 0, Active = true })
	self.corner = (whole - size) / 2
	make("UICorner", self.panel, { CornerRadius = UDim.new(0, Theme.panelCorner) })
	self.bars.title = make("TextLabel", self.panel, { Position = UDim2.fromOffset(PAD, 0), Size = UDim2.fromOffset(size.X - PAD * 2 - c, head), BackgroundTransparency = 1, Font = Theme.bold, TextSize = c * 0.46, TextColor3 = Theme.text, Text = "", TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd })
	local close = button(self.panel, "X", false, function() self:close() end)
	close.AnchorPoint, close.Position, close.Size, close.TextSize, close.Visible = Vector2.new(1, 0), UDim2.fromOffset(size.X - PAD * 0.6, PAD * 0.4), UDim2.fromOffset(head * 0.8, head * 0.8), c * 0.36, true

	-- Left: what's open
	local x, y, text = PAD, head, c * 0.38
	if w.kind == "bag" and self.creative and kind ~= "book" then
		local swap = button(self.panel, if self.making then "All items" else "Recipes", false, function()
			self.making = not self.making
			self:show()
		end)
		swap.Visible, swap.TextSize, swap.Size, swap.Position = true, c * 0.3, UDim2.fromOffset(c * 2, head * 0.7), UDim2.fromOffset(PAD + across - c * 2, head * 0.12)
	end
	if Panels[kind] then
		Panels[kind].build(self, TOOLS, x, y, across, down, c)
	elseif w.kind == "bag" or w.kind == "crafting" then
		local bench = w.kind == "crafting"
		if not bench then
			for i, wear in WEAR do
				local at = x + (i - 1) * c * 1.5
				place(self, wear[1] :: number, at, y, c)
				local under = label(self.panel, at - c * 0.25, y + c, c * 1.5, text * 0.85, wear[2] :: string)
				under.TextXAlignment = Enum.TextXAlignment.Center
			end
			y += c + text * 1.3
		end
		label(self.panel, x, y, across, text, "Make")
		local own = if bench then 3 * step else 1
		local rows = (down - (y - head) - text * 2 - own * c - c * 0.3) / (c * step)
		makeList(self, x, y + text, c, rows)
		y = head + down - own * c
		label(self.panel, x, y - text, across, text, if bench then "By hand" else "Mix by hand")
		if bench then gridOf(self, THEIRS + 1, 9, 3, x, y, c) else gridOf(self, THEIRS + 1, 4, 4, x, y, c) end
		local middle = y + (own * c - c) / 2
		local arrow = label(self.panel, x + c * (if bench then 3.5 else 4.6), middle, c, c, "→", Theme.quiet, c * 0.5)
		arrow.TextXAlignment = Enum.TextXAlignment.Center
		place(self, THEIRS, x + c * (if bench then 4.8 else 5.8), middle, c, Theme.made)
	elseif SPOTS[w.kind] then
		for _, spot in SPOTS[w.kind] do
			local at, top = x + (spot[2] :: number) * c, y + ((spot[3] :: number) + 0.6) * c
			place(self, THEIRS + (spot[1] :: number), at, top, c, if spot[4] == "Done" or spot[4] == "Result" then Theme.made else nil)
			local under = label(self.panel, at - c * 0.5, top + c, c * 2, text * 0.85, spot[4])
			under.TextXAlignment = Enum.TextXAlignment.Center
		end
		local function bar(name: string, at: number, top: number, long: number, colour: Color3)
			local out = make("Frame", self.panel, { Position = UDim2.fromOffset(x + at * c, y + top * c), Size = UDim2.fromOffset(long * c, c * 0.16), BackgroundColor3 = Theme.slot, BorderSizePixel = 0, ClipsDescendants = true })
			make("UICorner", out, { CornerRadius = UDim.new(0.5, 0) })
			local fill = make("Frame", out, { Size = UDim2.fromScale(0, 1), BackgroundColor3 = colour, BorderSizePixel = 0 })
			make("UICorner", fill, { CornerRadius = UDim.new(0.5, 0) })
			self.bars[name] = fill
		end
		if SPOTS[w.kind] == COOKING then
			bar("work", 3.1, 2.52, 2.4, Theme.accent)
			bar("fuel", 1.1, 2.75, 2, Theme.bad)
		elseif w.kind == "brewing_stand" then
			bar("work", 2.4, 2.52, 4.2, Theme.accent)
			bar("fuel", 0, 2.52, 1.4, Theme.bad)
		end
		self.bars.note = label(self.panel, x, y + 5 * c, across, text, "")
		if w.kind == "anvil" then
			local box = make("TextBox", self.panel, { Name = "Name", Position = UDim2.fromOffset(x + c * 0.8, y + c * 3.9), Size = UDim2.fromOffset(c * 5, c * 0.8), BackgroundColor3 = Theme.slot, BorderSizePixel = 0, Font = Theme.font, TextSize = c * 0.36, TextColor3 = Theme.text, PlaceholderText = "New name", PlaceholderColor3 = Theme.quiet, Text = "", ClearTextOnFocus = false, TextXAlignment = Enum.TextXAlignment.Left })
			self.bars.name = box
			make("UIPadding", box, { PaddingLeft = UDim.new(0, c * 0.25) })
			make("UICorner", box, { CornerRadius = UDim.new(0.25, 0) })
			local go = button(self.panel, "Name it", false, function()
				local name = string.gsub(box.Text, "%c", "")
				if (utf8.len(name) or 99) <= 50 and self.bag:get(THEIRS) then self.does.send("name", self.bag.window.id, name) end
			end)
			go.Visible, go.TextSize, go.Position, go.Size = true, c * 0.32, UDim2.fromOffset(x + c * 6, y + c * 3.9), UDim2.fromOffset(c * 2, c * 0.8)
		end
	elseif w.kind == "mount" then -- what it wears, and its bags
		for n, name in { "Saddle", "Armour" } do
			gridOf(self, THEIRS + n - 1, 1, 1, x + (n - 1) * 2 * c, y, c)
			label(self.panel, x + (n - 1) * 2 * c, y + c * 1.05, c * 2, text * 0.85, name)
		end
		if w.size > 2 then gridOf(self, THEIRS + 2, w.size - 2, math.max(1, (w.size - 2) // 3), x, y + c * 1.8, c) end
	else
		local count = w.size
		local wideGrid = if count % 9 == 0 and w.kind ~= "generic_3x3" and w.kind ~= "crafter_3x3" then 9 elseif count == 9 then 3 else 5
		gridOf(self, THEIRS, count, wideGrid, x + (across - (wideGrid * step - Theme.gap) * c) / 2, y, c)
	end

	-- Right: yours
	x, y = if stacked then PAD else PAD + across + c * 0.5, if stacked then head + down + c * 0.25 else head
	local card = make("Frame", self.panel, { Name = "Card", Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(across, c * 2.1), BackgroundColor3 = Theme.card, BorderSizePixel = 0 })
	make("UICorner", card, { CornerRadius = UDim.new(0, Theme.panelCorner * 0.7) })
	local view = SlotView.new(card, c * 1.1, Theme.slot, UDim2.fromOffset(c * 0.18, c * 0.18))
	view.button.Selectable = false
	local name = label(card, c * 1.45, c * 0.12, across - c * 1.6, c * 0.42, "", Theme.text)
	name.Font = Theme.bold
	local about = make("TextLabel", card, { Position = UDim2.fromOffset(c * 1.45, c * 0.56), Size = UDim2.fromOffset(across - c * 1.6, c * 0.74), BackgroundTransparency = 1, Font = Theme.font, TextColor3 = Theme.quiet, Text = "", TextWrapped = true, TextScaled = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top })
	make("UITextSizeConstraint", about, { MaxTextSize = math.max(10, c * 0.32), MinTextSize = 7 })
	local needs = {}
	for i = 1, 5 do
		local need = SlotView.new(card, c * 0.62, Theme.slot, UDim2.fromOffset(c * 1.45 + (i - 1) * c * 1.5, c * 0.62))
		need.button.Selectable = false
		needs[i] = { view = need, text = label(card, c * 2.11 + (i - 1) * c * 1.5, c * 0.62, c * 0.85, c * 0.62, "", Theme.text, c * 0.28) }
	end
	self.card = {
		view = view, name = name, about = about, needs = needs, wide = across,
		make = button(card, "Make 1", true, function() self:take(false) end),
		makeAll = button(card, "Make all", false, function() self:take(true) end),
		delete = button(card, "Delete", false, function() self:act(function(b, now) return if b.held then b:delete(b.held.slot, now) else {} end) end),
		across = button(card, "Send across", true, function() self:act(function(b, now) return if b.held then b:quick(b.held.slot, now) else {} end) end),
		half = button(card, "Half", false, function() self:how("half") end),
		one = button(card, "One", false, function() self:how("one") end),
		drop = button(card, "Drop", false, function() self:act(function(b, now) return if b.held then b:throw(b.held.slot, true, now) else {} end) end),
	}
	for _, b in BUTTONS do
		self.card[b].Size = UDim2.fromOffset(c * (if b == "across" then 2.4 elseif b == "make" or b == "makeAll" then 2 else 1.5), c * 0.6)
		self.card[b].TextSize = c * 0.3
	end
	y += down - c * (4 * step + 0.2)
	gridOf(self, 9, 27, 9, x, y, c)
	gridOf(self, 0, 9, 9, x, y + c * (3 * step + 0.2), c, Theme.quick)
end

---------------------------------------------------------------- showing what's in it

function Window.itemName(self: Window, item: { any }): string
	local own = item[5] and item[5].n
	return own and self.words[own] or Bag.plain(item[1])
end

-- The rows of the list that are in sight
function Window.showList(self: Window)
	local scroll = self.scroll
	if not scroll then return end
	local step = self.size * (1 + Theme.gap)
	local first = math.max(0, scroll.CanvasPosition.Y // step)
	local source = self.source
	for i, cell in self.cells do
		local n = first * 9 + i
		local item: { any }?, faded: boolean?, id: number? = nil, nil, nil
		if source and n <= source.count then item, faded, id = source.at(n) end
		cell.id = id
		cell.view.button.Visible = item ~= nil
		if item then
			cell.view.button.Position = UDim2.fromOffset((n - 1) % 9 * step + 3, (n - 1) // 9 * step + 3)
			SlotView.show(cell.view, self.icons, item, self.world.looks, faded)
			SlotView.mark(cell.view, id == self.chosen or id == self.picked)
		end
	end
end

local function offer(self: Window): Panels.Offer?
	local panel = Panels[self:kind()]
	return if self.picked and panel and panel.offer and not self.bag.held then panel.offer(self) else nil
end

local function showCard(self: Window)
	local card, bag, looks = self.card, self.bag, self.world.looks
	local held = bag.held
	local item = if held then bag:get(held.slot) elseif self.hover then bag:get(self.hover.slot) else nil
	local entry: Recipes.Entry? = nil
	if self.chosen and not held then
		for _, e in self.list do
			if e.id == self.chosen then entry = e end
		end
	end
	local deal = offer(self)
	if entry or deal then item = nil end
	local touch = self.does.device() == "touch"
	local shown = {}
	if entry then
		local o = entry.recipe.o
		SlotView.show(card.view, self.icons, { o[1], o[2], o[3] }, looks)
		card.name.Text = Bag.plain(o[1])
		if entry.big then
			shown = {}
		else
			shown = { "make", "makeAll" }
		end
	elseif deal then
		SlotView.show(card.view, self.icons, deal.item, looks)
		card.name.Text = deal.name
		shown = if deal.all then { "make", "makeAll" } elseif deal.main then { "make" } else {}
	elseif item then
		SlotView.show(card.view, self.icons, item, looks)
		card.name.Text = self:itemName(item)
		if held and touch then shown = { "across", "half", "one", "drop" } end
		if held and self:kind() == "creative" then shown = if touch then { "half", "one", "drop", "delete" } else { "delete" } end
	else
		SlotView.show(card.view, nil, nil, looks)
		card.name.Text = ""
	end
	local lines: { string } = {}
	if entry then
		if entry.big then table.insert(lines, "\nNeeds a workbench: put one down and use it.") end
	elseif deal then
		if deal.text then table.insert(lines, deal.text) end
	elseif item then
		local more = item[5] or {}
		if held and held.half then table.insert(lines, `Holding {(item[2] + 1) // 2} of {item[2]}`) elseif item[2] > 1 then table.insert(lines, `{item[2]} here`) end
		if held and held.one then table.insert(lines, "Tap to put down one at a time") end
		if more.d then table.insert(lines, `{more.d}% left`) end
		if more.e then table.insert(lines, table.concat(more.e, ", ")) end
		for _, id in more.l or {} do table.insert(lines, self.words[id] or "") end
	elseif self.does.device() == "touch" then
		table.insert(lines, "Tap an item, then tap where it goes. Tap it twice to send it across. Hold for half.")
	elseif self.does.device() == "gamepad" then
		table.insert(lines, "A picks up and puts down. X takes half or puts down one. Y sends it across. B closes.")
	else
		table.insert(lines, "Click to pick up and put down. Right click for half, or one at a time. Shift-click sends it across.")
	end
	local help = entry == nil and item == nil and deal == nil -- nothing to picture: the text has the whole card
	card.view.button.Visible = not help and (deal == nil or deal.item ~= nil)
	card.about.Text = table.concat(lines, "\n")
	card.about.Position = UDim2.fromOffset(self.size * (if help then 0.3 else 1.45), self.size * (if help then 0.3 else 0.56))
	card.about.Size = UDim2.fromOffset(card.wide - self.size * (if help then 0.6 else 1.6), self.size * (if help then 1.5 else 0.74))
	local stock = if entry then bag:stock() else {}
	for i, need in card.needs do
		local n = if entry and not entry.big then entry.recipe.n[i] else nil
		need.view.button.Visible = n ~= nil
		need.text.Visible = n ~= nil
		if n then
			local have, best, most = 0, n[2], -1 -- show the one they have most of
			for k = 2, #n do
				local has = stock[n[k]] or 0
				have += has
				if has > most then best, most = n[k], has end
			end
			SlotView.show(need.view, self.icons, { best, 1, self:blockOf(best) }, looks)
			need.text.Text = `{have}/{n[1]}`
			need.text.TextColor3 = if have >= n[1] then Theme.good else Theme.bad
		end
	end
	local at = self.size * 1.45
	for _, b in BUTTONS do
		local on = table.find(shown, b) ~= nil
		card[b].Visible = on
		if on then
			card[b].Position = UDim2.fromOffset(at, self.size * 1.38)
			at += card[b].Size.X.Offset + self.size * 0.12
		end
	end
	local can = if deal then deal.can == true else entry ~= nil and entry.times > 0
	card.make.Text = if deal then deal.main or "" else "Make 1"
	card.make.BackgroundTransparency = if can then 0 else 0.6
	card.makeAll.BackgroundTransparency = if can then 0 else 0.6
	card.makeAll.Text = if deal then deal.all or "" elseif entry and entry.times > 1 then `All ({entry.times * entry.recipe.o[2]})` else "Make all"
	card.half.BackgroundColor3 = if held and held.half then Theme.good else Theme.button
	card.one.BackgroundColor3 = if held and held.one then Theme.good else Theme.button
end

-- What block an ingredient places, for its picture: from the bag, or from a recipe that makes it
function Window.blockOf(self: Window, name: string): number
	for _, item in self.bag.items do
		if item[1] == name then return item[3] or 0 end
	end
	return self.recipes:block(name)
end

function Window.refresh(self: Window)
	self.dirty = false
	local bag = self.bag
	self.bars.title.Text = self:title()
	local held = bag.held
	for _, p in self.places do
		local item = bag:get(p.slot)
		SlotView.show(p.view, self.icons, item, self.world.looks, held ~= nil and held.slot == p.slot and not held.half and not held.one)
		SlotView.mark(p.view, held ~= nil and held.slot == p.slot)
	end
	local panel = Panels[self:kind()]
	if panel then
		if panel.show then panel.show(self) end
	elseif self.scroll then
		self.list = self.recipes:list(bag:stock(), bag.window.kind == "crafting")
		local list = self.list
		self.source = { count = #list, at = function(n: number)
			local entry = list[n]
			local o = entry.recipe.o
			return { o[1], o[2], o[3] }, entry.times == 0 or entry.big, entry.id
		end }
	end
	if self.scroll and self.source then
		self.scroll.CanvasSize = UDim2.fromOffset(0, math.ceil(self.source.count / 9) * self.size * (1 + Theme.gap) + 6)
		self:showList()
	end
	local v = bag.values
	if self.bars.work then
		if bag.window.kind == "brewing_stand" then
			self.bars.work.Size = UDim2.fromScale(if (v[1] or 0) > 0 then 1 - v[1] / 400 else 0, 1)
			self.bars.fuel.Size = UDim2.fromScale((v[2] or 0) / 20, 1)
		else
			self.bars.work.Size = UDim2.fromScale(math.clamp((v[3] or 0) / math.max(1, v[4] or 1), 0, 1), 1)
			self.bars.fuel.Size = UDim2.fromScale(math.clamp((v[1] or 0) / math.max(1, v[2] or 1), 0, 1), 1)
		end
	elseif bag.window.kind == "anvil" then
		self.bars.note.Text = if (v[1] or 0) > 0 then `Costs {v[1]} levels` else ""
	end
	showCard(self)
	-- What's being carried follows the mouse
	local item = if held then bag:get(held.slot) else nil
	local icon = if item and self.icons then self.icons:get(item[1], self.world.looks[item[3] or 0]) else nil
	self.ghost.Visible = icon ~= nil and self.does.device() == "keyboard"
	if icon then
		self.ghost.ImageContent = icon.image
		self.ghost.ImageRectOffset = icon.corner
		self.ghost.Size = UDim2.fromOffset(self.size * 0.84, self.size * 0.84)
	end
end

---------------------------------------------------------------- doing things

-- `what` asks the bag for inputs to send; it already shows what they'll likely do.
function Window.act(self: Window, what: (Bag.Bag, number) -> { { any } })
	for _, input in what(self.bag, os.clock()) do
		self.does.send(table.unpack(input))
	end
	self.dirty = true
end

-- Something in a list on the left. Doing it again, except with a finger, does what the card's first button does.
function Window.pick(self: Window, id: number)
	local again = self.does.device() ~= "touch"
	self.bag.held = nil
	if Panels[self:kind()] then
		if self.picked == id and again then self:take(false) end
		self.picked = id
	else
		if self.chosen == id and again then self:make(false) end
		self.chosen = id
	end
	self.dirty = true
end

function Window.take(self: Window, all: boolean)
	local deal = offer(self)
	if not deal then
		self:make(all)
		return
	end
	local now = os.clock()
	if not deal.can or now < self.nextMake then return end
	self.nextMake = now + 0.15
	deal.does(all)
	self.dirty = true
end

function Window.click(self: Window, p: Place, how: Bag.Click)
	self.chosen = nil
	self.picked = nil
	self:act(function(bag, now) return bag:click(p.slot, how, now) end)
end

function Window.how(self: Window, what: "half" | "one")
	local held = self.bag.held
	if not held then return end
	held.half = what == "half" and not held.half
	held.one = what == "one" and not held.one
	self.dirty = true
end

function Window.make(self: Window, all: boolean)
	local now = os.clock()
	if now < self.nextMake then return end -- the server ignores people who ask much faster than this
	for _, e in self.list do
		if e.id == self.chosen and e.times > 0 and not e.big then
			self.nextMake = now + 0.25
			self.does.send("make", self.bag.window.id, e.id, if all then 1 else 0)
		end
	end
end

local function at(self: Window, position: Vector3): Place?
	local x, y = position.X - self.gui.AbsolutePosition.X - self.corner.X, position.Y - self.gui.AbsolutePosition.Y - self.corner.Y
	for _, p in self.places do
		if x >= p.x - 2 and x <= p.x + p.size + 2 and y >= p.y - 2 and y <= p.y + p.size + 2 then return p end
	end
	return nil
end
local function outside(self: Window, position: Vector3): boolean
	local x, y = position.X - self.gui.AbsolutePosition.X - self.corner.X, position.Y - self.gui.AbsolutePosition.Y - self.corner.Y
	return x < 0 or y < 0 or x > self.whole.X - self.corner.X * 2 or y > self.whole.Y - self.corner.Y * 2
end

-- The button or finger came up somewhere
local function released(self: Window, input: any)
	local press = self.press
	local kind = input.UserInputType
	if not press then
		if (kind == Enum.UserInputType.MouseButton1 or kind == Enum.UserInputType.MouseButton2 or kind == Enum.UserInputType.Touch) and outside(self, input.Position) then
			self:act(function(bag, now) return bag:outside(kind == Enum.UserInputType.MouseButton2, now) end)
		end
		return
	end
	if kind ~= press.input.UserInputType or (press.touch and input ~= press.input) then return end
	self.press = nil
	local from, to = press.place, at(self, input.Position)
	if to and to.slot == from.slot then
		if press.done then return end
		self:click(from, { right = press.right, touch = press.touch, quick = not press.touch and UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) })
	elseif to and (to.slot < THEIRS or not self.bag.window.menu) and (from.slot < THEIRS or not self.bag.window.menu) then
		local target = to.slot
		self.chosen, self.picked = nil, nil
		self:act(function(bag, now)
			local held = bag.held
			local half = held ~= nil and held.half and press.done
			bag.held = nil
			return bag:carry(from.slot, target, if press.right or half then 1 else 0, now)
		end)
	elseif outside(self, input.Position) then
		self:act(function(bag, now)
			bag.held = { slot = from.slot, half = false }
			return bag:outside(press.right, now)
		end)
	end
end

function Window.listen(self: Window)
	UserInputService.InputEnded:Connect(function(input)
		if self.visible then released(self, input) end
	end)
	UserInputService.InputBegan:Connect(function(input, used)
		local key = input.KeyCode
		if not self.visible then
			if key == Enum.KeyCode.E and not used then self.does.open() end
			return
		end
		if UserInputService:GetFocusedTextBox() then return end -- typing a name, or looking for something
		local over = self.hover
		local number = key.Value - Enum.KeyCode.One.Value
		if key == Enum.KeyCode.E then self:close()
		elseif over and number >= 0 and number <= 8 then self:act(function(bag, now) return if bag:get(over.slot) then bag:carry(over.slot, number, 0, now) else bag:carry(number, over.slot, 0, now) end)
		elseif over and key == Enum.KeyCode.Q then self:act(function(bag, now) return bag:throw(over.slot, UserInputService:IsKeyDown(Enum.KeyCode.LeftControl), now) end) end
	end)
	self.gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if self.visible then
			build(self)
			self.dirty = true
		end
	end)
end

-- With no window from the server, it's the player's own bag.
function Window.show(self: Window)
	build(self)
	self.chosen, self.picked = nil, nil
	self.first, self.second = 0, 0
	if self.bars.name then self.bars.name.Text = "" end
	if self.scroll then self.scroll.CanvasPosition = Vector2.zero end
	self:refresh()
	if self.visible then return end
	self.visible = true
	self.back.Enabled = true
	self.gui.Enabled = true
	ContextActionService:BindActionAtPriority("FarlandsWindow", function(_: string, inputState: Enum.UserInputState, input: InputObject): Enum.ContextActionResult?
		if inputState ~= Enum.UserInputState.Begin then return Enum.ContextActionResult.Sink end
		local over = self.hover
		if input.KeyCode == Enum.KeyCode.ButtonB then self:close()
		elseif over and input.KeyCode == Enum.KeyCode.ButtonX then self:click(over, { right = true })
		elseif over and input.KeyCode == Enum.KeyCode.ButtonY then self:click(over, { quick = true }) end
		return Enum.ContextActionResult.Sink
	end, false, 3000, Enum.KeyCode.ButtonB, Enum.KeyCode.ButtonX, Enum.KeyCode.ButtonY)
	if self.does.device() == "gamepad" then
		for _, p in self.places do
			if p.slot == 9 then GuiService.SelectedObject = p.view.button end
		end
	end
end

function Window.hide(self: Window)
	if not self.visible then return end
	self.visible = false
	self.press, self.hover = nil, nil
	self.back.Enabled = false
	self.gui.Enabled = false
	GuiService.SelectedObject = nil
	ContextActionService:UnbindAction("FarlandsWindow")
	self.does.closed()
end

-- The player closes it
function Window.close(self: Window)
	if not self.visible then return end
	self.book = nil
	self:act(function(bag) return bag:close() end)
	self:hide()
end

-- Every frame
function Window.step(self: Window)
	if not self.visible then return end
	local now = os.clock()
	if self.bag:expire(now) then self.dirty = true end
	local press = self.press
	if press and press.touch and not press.done and not self.bag.held and now - press.at > HOLD then
		local p = at(self, press.input.Position)
		if p and p.slot == press.place.slot then
			press.done = true
			self:click(p, { right = true, touch = true })
		end
	end
	if self.dirty and now >= self.wait then
		self.wait = now + 0.05
		self:refresh()
	end
	if self.ghost.Visible then
		local mouse = UserInputService:GetMouseLocation() - GuiService:GetGuiInset() - self.gui.AbsolutePosition
		self.ghost.Position = UDim2.fromOffset(mouse.X, mouse.Y)
	end
end

return Window
