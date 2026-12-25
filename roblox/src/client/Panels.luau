--!strict
-- The left side of the window for screens that are more than slots: trading, enchanting, cutting stone, patterns for
-- banners, beacons, books, and the list of every item for creative players. Each has a `build`, and may have a
-- `show` for when something changed and an `offer`: what the card says about the thing picked, and what its buttons do.
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Bag = require(ReplicatedStorage:WaitForChild("Shared").Bag)
local SlotView = require(script.Parent.SlotView)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any
local make = SlotView.make
local THEIRS = Bag.THEIRS

-- Something to pick: pictures of items, or a name. `dim` when it can't be had right now
type Row = { id: number, items: { any }?, text: string?, note: string?, dim: boolean? }
export type Offer = { item: { any }?, name: string, text: string?, main: string?, all: string?, can: boolean?, does: (boolean) -> () }
export type Tools = { label: any, button: any, place: any, grid: any, list: any }
export type Panel = { build: (any, Tools, number, number, number, number, number) -> (), show: ((any) -> ())?, offer: ((any) -> Offer?)? }

local Panels: { [string]: Panel } = {}

local function scroller(self: any, name: string, x: number, y: number, wide: number, tall: number): any
	return make("ScrollingFrame", self.panel, { Name = name, Position = UDim2.fromOffset(x - 3, y - 3), Size = UDim2.fromOffset(wide + 6, tall + 6), BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 4, ScrollBarImageColor3 = Theme.quiet, ScrollingDirection = Enum.ScrollingDirection.Y, CanvasSize = UDim2.new() })
end

-- Fills `bars.rows` with buttons, `across` in a row. Only makes new ones when the list is a different one.
local function rows(self: any, list: { Row }, across: number, tall: number)
	local frame, c = self.bars.rows, self.size
	local key = ""
	for _, r in list do
		key ..= `{r.id}{r.text}{r.note}{r.dim}`
		for _, i in r.items or {} do key ..= `{i[1]}{i[2]}` end
	end
	local wide = (frame.Size.X.Offset - 8) / across
	if key ~= self.rowsKey then
		self.rowsKey = key
		frame:ClearAllChildren()
		self.rows = {}
		for n, r in list do
			local b = make("TextButton", frame, { Position = UDim2.fromOffset((n - 1) % across * wide + 3, (n - 1) // across * (tall + 4) + 3), Size = UDim2.fromOffset(wide - 4, tall), BackgroundColor3 = Theme.slot, BorderSizePixel = 0, Font = Theme.font, TextSize = c * 0.34, TextColor3 = if r.dim then Theme.quiet else Theme.text, Text = "", AutoButtonColor = false })
			make("UICorner", b, { CornerRadius = UDim.new(0, c * 0.14) })
			local edge = make("UIStroke", b, { ApplyStrokeMode = Enum.ApplyStrokeMode.Border, Color = Theme.accent, Thickness = 3, Enabled = false })
			for i, item in r.items or {} do
				if not item[1] then continue end
				local view = SlotView.new(b, tall - 6, Theme.card, UDim2.fromOffset(4 + (i - 1) * (tall + c * 0.25) + (if i == 3 then c * 0.6 else 0), 3))
				view.button.Active, view.button.Selectable, view.button.Interactable = false, false, false
				SlotView.show(view, self.icons, item, self.world.looks, r.dim)
			end
			if r.items then make("TextLabel", b, { Position = UDim2.fromOffset(4 + 2 * (tall + c * 0.25) - c * 0.1, 0), Size = UDim2.fromOffset(c * 0.6, tall), BackgroundTransparency = 1, Font = Theme.font, TextSize = c * 0.4, TextColor3 = Theme.quiet, Text = "→" }) end
			for i, text in { r.text, r.note } :: { any } do
				make("TextLabel", b, { Position = UDim2.fromOffset(c * 0.2, 0), Size = UDim2.new(1, -c * 0.4, 1, 0), BackgroundTransparency = 1, Font = if i == 1 then Theme.bold else Theme.font, TextSize = c * 0.3, TextColor3 = if i == 1 and not r.dim then Theme.text else Theme.quiet, Text = text, TextWrapped = true,
					TextXAlignment = if i == 1 and not r.items then Enum.TextXAlignment.Left else Enum.TextXAlignment.Right })
			end
			b.Activated:Connect(function() self:pick(r.id) end)
			self.rows[r.id] = edge
		end
		frame.CanvasSize = UDim2.fromOffset(0, math.ceil(#list / across) * (tall + 4) + 6)
	end
	for id, edge in self.rows do edge.Enabled = id == self.picked end
end

local function under(self: any, t: Tools, slot: number, x: number, y: number, c: number, text: string, colour: Color3?)
	t.place(self, THEIRS + slot, x, y, c, colour)
	local l = t.label(self.panel, x - c * 0.5, y + c, c * 2, c * 0.32, text)
	l.TextXAlignment = Enum.TextXAlignment.Center
end

local function pick(self: any, how: (boolean) -> number): (boolean) -> ()
	return function(all) self.does.send("pick", self.bag.window.id, self.picked, how(all)) end
end

Panels.merchant = {
	build = function(self: any, t: Tools, x: number, y: number, across: number, down: number, c: number)
		self.bars.rows = scroller(self, "Trades", x, y, across, down - c * 1.6)
		under(self, t, 0, x + c * 1, y + down - c * 1.4, c, "Yours")
		under(self, t, 1, x + c * 2.6, y + down - c * 1.4, c, "Yours")
		under(self, t, 2, x + c * 6, y + down - c * 1.4, c, "Theirs", Theme.made)
	end,
	show = function(self: any)
		local list: { Row } = {}
		for i: number, trade: any in self.choices do
			table.insert(list, { id = i - 1, items = { trade[1], trade[2], trade[3] }, note = if trade[4] == 1 then "Sold out" else nil, dim = trade[4] == 1 })
		end
		rows(self, list, 1, self.size * 0.95)
	end,
	offer = function(self: any): Offer?
		local trade = self.choices[self.picked + 1]
		if not trade then return nil end
		local stock = self.bag:stock()
		local lines, can = {}, trade[4] ~= 1
		for i = 1, 2 do
			local cost = trade[i]
			if cost[1] then
				local have = stock[cost[1]] or 0
				for slot = THEIRS, THEIRS + 1 do -- what's on the table already
					local there = self.bag:get(slot)
					if there and there[1] == cost[1] then have += there[2] end
				end
				can = can and have >= cost[2]
				table.insert(lines, `{cost[2]} {self:itemName(cost)} (you have {have})`)
			end
		end
		return { item = trade[3] :: { any }, name = self:itemName(trade[3]) :: string, text = if trade[4] == 1 then "Sold out for now" else "For " .. table.concat(lines, " and "), main = "Trade", all = "Trade all", can = can, does = pick(self, function(all) return if all then 2 else 1 end) }
	end,
}

Panels.stonecutter = {
	build = function(self: any, t: Tools, x: number, y: number, across: number, down: number, c: number)
		under(self, t, 0, x + c * 1, y + c * 0.1, c, "Stone")
		under(self, t, 1, x + c * 6, y + c * 0.1, c, "Result", Theme.made)
		t.list(self, x, y + c * 1.8, c, (down - c * 1.8) / (c * (1 + Theme.gap)))
	end,
	show = function(self: any)
		self.source = { count = #self.choices, at = function(n: number) return self.choices[n], false, n - 1 end }
	end,
	offer = function(self: any): Offer?
		local item = self.choices[self.picked + 1]
		return if item then { item = item, name = self:itemName(item), text = `{item[2]} from each`, main = "Make 1", all = "Make all", can = true, does = pick(self, function(all) return if all then 2 else 1 end) } else nil
	end,
}

Panels.loom = {
	build = function(self: any, t: Tools, x: number, y: number, across: number, down: number, c: number)
		under(self, t, 0, x + c * 0.5, y + c * 0.1, c, "Banner")
		under(self, t, 1, x + c * 2.2, y + c * 0.1, c, "Dye")
		under(self, t, 2, x + c * 3.9, y + c * 0.1, c, "Pattern")
		under(self, t, 3, x + c * 7, y + c * 0.1, c, "Result", Theme.made)
		self.bars.rows = scroller(self, "Patterns", x, y + c * 1.8, across, down - c * 1.8)
	end,
	show = function(self: any)
		local list: { Row } = {}
		for i: number, name: string in self.choices do table.insert(list, { id = i - 1, text = Bag.plain(name) }) end
		rows(self, list, 3, self.size * 0.8)
	end,
	offer = function(self: any): Offer?
		local name = self.choices[self.picked + 1]
		return if name then { name = Bag.plain(name), text = "Uses one banner and one dye", main = "Make 1", can = true, does = pick(self, function() return 1 end) } else nil
	end,
}

Panels.enchantment = {
	build = function(self: any, t: Tools, x: number, y: number, across: number, down: number, c: number)
		under(self, t, 0, x + c * 1.6, y + c * 0.1, c, "Item")
		under(self, t, 1, x + c * 4.4, y + c * 0.1, c, "Lapis")
		self.bars.rows = scroller(self, "Offers", x, y + c * 1.9, across, c * 3.6)
		self.bars.note = t.label(self.panel, x, y + down - c * 0.6, across, c * 0.36, "")
	end,
	show = function(self: any)
		local list: { Row } = {}
		for i: number, o: any in self.choices do
			if o[1] > 0 then table.insert(list, { id = i - 1, text = if o[2] ~= "" then `{o[2]} {o[3]} and maybe more` else "Something", note = `needs level {o[1]}`, dim = self.level < o[1] }) end
		end
		rows(self, list, 1, self.size * 1.05)
		self.bars.note.Text = if #list == 0 then "Put in something to enchant" else `You're at level {self.level}`
	end,
	offer = function(self: any): Offer?
		local o, n = self.choices[self.picked + 1], self.picked + 1
		if not o or o[1] <= 0 then return nil end
		local lapis = self.bag:get(THEIRS + 1)
		return { item = self.bag:get(THEIRS), name = if o[2] ~= "" then `{o[2]} {o[3]}` else "Something", text = `Takes {n} {if n == 1 then "level" else "levels"} and {n} lapis`, main = "Enchant", can = self.level >= o[1] and lapis ~= nil and lapis[2] >= n, does = pick(self, function() return 0 end) }
	end,
}

-- What a beacon can do: the levels it takes. The sixth only on top of another
local POWERS: { any } = { { "Speed", 1 }, { "Haste", 1 }, { "Resistance", 2 }, { "Jump boost", 2 }, { "Strength", 3 }, { "Regeneration", 4 } }
Panels.beacon = {
	build = function(self: any, t: Tools, x: number, y: number, across: number, down: number, c: number)
		self.bars.powers = {}
		self.first, self.second = 0, 0
		for i: number, power: any in POWERS do
			local b = t.button(self.panel, power[1], false, function()
				if (self.bag.values[1] or 0) < power[2] then return end
				if i == 6 then self.second = if self.second == 6 then 0 else 6 else self.first = i end
				self.dirty = true
			end)
			b.Visible, b.TextSize = true, c * 0.32
			b.Position = UDim2.fromOffset(x + ((i - 1) % 2) * across / 2, y + ((i - 1) // 2) * c * 0.95 + c * 0.45)
			b.Size = UDim2.fromOffset(across / 2 - 6, c * 0.8)
			self.bars.powers[i] = b
		end
		self.bars.double = t.button(self.panel, "", false, function()
			if (self.bag.values[1] or 0) < 4 or self.first == 0 then return end
			self.second = if self.second == self.first then 0 else self.first
			self.dirty = true
		end)
		self.bars.double.Visible, self.bars.double.TextSize = true, c * 0.32
		self.bars.double.Position, self.bars.double.Size = UDim2.fromOffset(x, y + c * 3.4), UDim2.fromOffset(across - 6, c * 0.8)
		self.bars.note = t.label(self.panel, x, y, across, c * 0.34, "")
		under(self, t, 0, x + c * 1, y + c * 4.8, c, "Ingot or gem")
		local go = t.button(self.panel, "Start", true, function()
			if self.first > 0 and self.bag:get(THEIRS) then self.does.send("power", self.bag.window.id, self.first, self.second) end
		end)
		go.Visible, go.TextSize, go.Position, go.Size = true, c * 0.36, UDim2.fromOffset(x + c * 4, y + c * 4.9), UDim2.fromOffset(c * 3, c * 0.8)
		self.bars.go = go
	end,
	show = function(self: any)
		local v = self.bag.values
		local levels = v[1] or 0
		if self.first == 0 and (v[2] or 0) > 0 then self.first, self.second = v[2], v[3] or 0 end -- what it's doing now
		for i: number, b: any in self.bars.powers do
			local on = self.first == i or (i == 6 and self.second == 6)
			b.BackgroundColor3 = if on then Theme.good else Theme.button
			b.BackgroundTransparency = if levels < POWERS[i][2] then 0.6 else 0
		end
		self.bars.double.Text = if self.first > 0 then `Stronger {string.lower(POWERS[self.first][1])}` else "Stronger"
		self.bars.double.BackgroundColor3 = if self.second > 0 and self.second == self.first then Theme.good else Theme.button
		self.bars.double.BackgroundTransparency = if levels < 4 or self.first == 0 then 0.6 else 0
		self.bars.note.Text = `Its pyramid has {levels} of 4 levels`
		self.bars.go.BackgroundTransparency = if self.first > 0 and self.bag:get(THEIRS) then 0 else 0.6
	end,
}

Panels.book = {
	build = function(self: any, t: Tools, x: number, y: number, across: number, down: number, c: number)
		self.bars.page = make("TextLabel", self.panel, { Name = "Page", Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(across, down - c * 1), BackgroundColor3 = Theme.card, BorderSizePixel = 0, Font = Theme.font, TextColor3 = Theme.text, Text = "", TextWrapped = true, TextScaled = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top })
		make("UITextSizeConstraint", self.bars.page, { MaxTextSize = math.max(14, c * 0.4), MinTextSize = 8 })
		make("UIPadding", self.bars.page, { PaddingLeft = UDim.new(0, c * 0.3), PaddingRight = UDim.new(0, c * 0.3), PaddingTop = UDim.new(0, c * 0.2), PaddingBottom = UDim.new(0, c * 0.2) })
		local function turn(by: number)
			local book = self.book
			if book and book.page and book.page + by >= 0 and book.page + by < book.of then self.does.send("page", self.bag.window.id, book.page + by) end
		end
		for i: number, b: any in { { "Back", function() turn(-1) end }, { "Next", function() turn(1) end }, { "Take book", function() self.does.send("pick", self.bag.window.id, 0, 0) end } } :: { any } do
			local made = t.button(self.panel, b[1], false, b[2])
			made.Visible = i < 3 or self.bag.window.kind == "lectern"
			made.TextSize = c * 0.32
			made.Position, made.Size = UDim2.fromOffset(x + (if i == 3 then c * 6.6 else (i - 1) * c * 2.1), y + down - c * 0.8), UDim2.fromOffset(c * (if i == 3 then 2.6 else 2), c * 0.7)
		end
		self.bars.count = t.label(self.panel, x + c * 4.3, y + down - c * 0.7, c * 2.2, c * 0.4, "")
	end,
	show = function(self: any)
		local book = self.book
		self.bars.page.Text = if not book then "" elseif not book.text then "There's nothing here to read" else self.words[book.text] or "…"
		self.bars.count.Text = if book and book.of then `{book.page + 1} of {math.max(1, book.of)}` else ""
	end,
}
Panels.lectern = Panels.book

-- Every item there is
Panels.creative = {
	build = function(self: any, t: Tools, x: number, y: number, across: number, down: number, c: number)
		self.search = make("TextBox", self.panel, { Name = "Search", Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(across, c * 0.75), BackgroundColor3 = Theme.slot, BorderSizePixel = 0, Font = Theme.font, TextSize = c * 0.36, TextColor3 = Theme.text, PlaceholderText = "Search", PlaceholderColor3 = Theme.quiet, Text = "", ClearTextOnFocus = false, TextXAlignment = Enum.TextXAlignment.Left })
		make("UIPadding", self.search, { PaddingLeft = UDim.new(0, c * 0.25) })
		make("UICorner", self.search, { CornerRadius = UDim.new(0.25, 0) })
		self.search:GetPropertyChangedSignal("Text"):Connect(function()
			self.scroll.CanvasPosition = Vector2.zero
			self.dirty = true
		end)
		t.list(self, x, y + c * 0.95, c, (down - c * 0.95) / (c * (1 + Theme.gap)))
	end,
	show = function(self: any)
		local want = string.lower((string.gsub(self.search.Text, "^%s*(.-)%s*$", "%1")))
		if want ~= self.wanted or #self.stock ~= self.wantedOf then
			self.wanted, self.wantedOf = want, #self.stock
			self.found = {}
			for _, i: any in self.stock do
				if want == "" or string.find(string.gsub(i[2], "_", " "), want, 1, true) then table.insert(self.found, i) end
			end
		end
		local found = self.found
		self.source = { count = #found, at = function(n: number): ({ any }?, boolean?, number?)
			local i = found[n]
			if not i then return nil, nil, nil end
			return { i[2], 1, i[3] } :: { any }?, false, i[1]
		end }
	end,
	offer = function(self: any): Offer?
		for _, i: any in self.stock do
			if i[1] == self.picked then
				return { item = { i[2], 1, i[3] }, name = Bag.plain(i[2]), main = "Take 1", all = "Take a stack", can = true, does = function(all: boolean)
					self:act(function(bag: any, now: number) return bag:create(i, if all then 64 else 1, now) end)
				end }
			end
		end
		return nil
	end,
}

return Panels
