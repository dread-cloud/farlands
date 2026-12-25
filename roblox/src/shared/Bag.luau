--!strict
-- What the player carries, the window they have open, and what clicks in it mean. Shows the likely outcome of a
-- move at once; the server's answer replaces it, or it's undone if none comes. Plain Luau, no Roblox calls.
-- Slots: 0-8 the quick bar, 9-35 the bag, 36-39 boots to helmet, 40 the other hand, 100 and up the open window's
-- own (with nothing open: what the crafting space makes, then its four places).
local Bag = {}
Bag.__index = Bag
Bag.THEIRS = 100
Bag.PATIENCE = 1.5 -- seconds a guess stays without an answer

export type Item = { any } -- name, count, block or 0, 1 if it's used by holding, then what's special about it
export type Window = { id: number, kind: string, size: number, title: any, menu: boolean }
export type Held = { slot: number, half: boolean, one: boolean? } -- half of it, or one at a time
type Guess = { item: Item?, till: number }

-- Which slot of a window holds what it made
local RESULT: { [string]: number } = {
	bag = 0, crafting = 0, furnace = 2, blast_furnace = 2, smoker = 2, anvil = 2, grindstone = 2, cartography_table = 2, smithing = 3, merchant = 2, stonecutter = 1, loom = 3,
}
local OWN: Window = { id = 0, kind = "bag", size = 5, title = nil, menu = false }

function Bag.new()
	return setmetatable({
		items = {} :: { [number]: Item }, window = OWN, held = nil :: Held?,
		guesses = {} :: { [number]: Guess }, values = {} :: { number }, -- a furnace's progress and such
	}, Bag)
end
export type Bag = typeof(Bag.new())

-- What to show in a slot
function Bag.get(self: Bag, slot: number): Item?
	local guess = self.guesses[slot]
	if guess then return guess.item end
	return self.items[slot]
end

function Bag.result(self: Bag): number?
	local n = RESULT[self.window.kind]
	return if n then Bag.THEIRS + n else nil
end

function Bag.most(item: Item): number
	return if item[5] and item[5].m then item[5].m else 64
end

local function same(a: Item, b: Item): boolean
	local x, y = a[5], b[5]
	return a[1] == b[1] and (x == y or (x ~= nil and y ~= nil and x.n == y.n and x.d == y.d and #(x.e or {}) == #(y.e or {})))
end
local function with(item: Item, count: number): Item?
	if count <= 0 then return nil end
	local copy = table.clone(item)
	copy[2] = count
	return copy
end

-- From the server ------------------------------------------------------------------------------------------------

-- `window` is the one the news is about: it may have closed since.
function Bag.set(self: Bag, list: { { any } }, window: number, all: boolean?)
	if all then
		table.clear(self.items)
		table.clear(self.guesses)
	end
	for _, s in list do
		local slot = s[1]
		if slot >= Bag.THEIRS and window ~= self.window.id then continue end
		self.items[slot] = if s[2] then { s[2], s[3], s[4], s[5], s[6] } else nil :: any
		self.guesses[slot] = nil
	end
	local held = self.held
	if held and not self:get(held.slot) then self.held = nil end
end

function Bag.open(self: Bag, w: any)
	for slot in table.clone(self.items) do
		if slot >= Bag.THEIRS then self.items[slot] = nil end
	end
	table.clear(self.guesses)
	table.clear(self.values)
	self.held = nil
	self.window = if w.kind then { id = w.id, kind = w.kind, size = w.size, title = w.title, menu = w.menu == true } else OWN
end

-- Undoes guesses the server never answered. Returns whether there were any.
function Bag.expire(self: Bag, now: number): boolean
	local any = false
	for slot, guess in table.clone(self.guesses) do
		if now > guess.till then
			self.guesses[slot] = nil
			any = true
		end
	end
	return any
end

-- From the player: each returns the inputs to send ---------------------------------------------------------------

function Bag.quick(self: Bag, slot: number, now: number): { { any } }
	if not self:get(slot) then return {} end
	self.held = nil
	if slot ~= self:result() then self.guesses[slot] = { item = nil, till = now + Bag.PATIENCE } end
	return { { "quick", self.window.id, slot } }
end

-- how: 0 all of it, 1 half, 2 one
function Bag.carry(self: Bag, from: number, to: number, how: number, now: number): { { any } }
	local a, b = self:get(from), self:get(to)
	if not a or from == to or to == self:result() then return {} end
	local fits = b == nil or same(a, b)
	local count = if how == 0 or not fits then a[2] elseif how == 1 then (a[2] + 1) // 2 else 1
	local till = now + Bag.PATIENCE
	if from ~= self:result() then
		if fits then
			local moved = math.min(count, Bag.most(a) - (if b then b[2] else 0))
			if moved > 0 then
				self.guesses[from] = { item = with(a, a[2] - moved), till = till }
				self.guesses[to] = { item = with(a, moved + (if b then b[2] else 0)), till = till }
			end
		else
			self.guesses[from], self.guesses[to] = { item = b, till = till }, { item = a, till = till }
		end
	end
	return { { "carry", self.window.id, from, to, how } }
end

function Bag.throw(self: Bag, slot: number, all: boolean, now: number): { { any } }
	local item = self:get(slot)
	if not item or slot == self:result() then return {} end
	self.guesses[slot] = { item = if all then nil else with(item, item[2] - 1), till = now + Bag.PATIENCE }
	if all or item[2] <= 1 then self.held = nil end
	return { { "throw", self.window.id, slot, if all then 1 else 0 } }
end

export type Click = { right: boolean?, quick: boolean?, touch: boolean? }

-- A click, or a tap: picks up, puts down, or sends across.
function Bag.click(self: Bag, slot: number, how: Click, now: number): { { any } }
	if self.window.menu and slot >= Bag.THEIRS then -- a button in a plugin's menu
		self.held = nil
		return { { "press", self.window.id, slot, if how.right then 1 else 0 } }
	end
	local held = self.held
	if how.quick then return self:quick(slot, now) end
	if not held then
		if self:get(slot) then self.held = { slot = slot, half = how.right == true and slot ~= self:result() } end
		return {}
	end
	if held.slot == slot then
		self.held = nil
		return if how.touch and not how.right then self:quick(slot, now) else {}
	end
	if how.right or held.one then -- one at a time, and keep holding the rest
		local out = self:carry(held.slot, slot, 2, now)
		if not self:get(held.slot) then self.held = nil end
		return out
	end
	self.held = nil
	return self:carry(held.slot, slot, if held.half then 1 else 0, now)
end

-- A creative player takes `count` of something from the list of everything ({number, name, block}): into a free slot,
-- or in place of what's in the quick bar's first.
function Bag.create(self: Bag, what: { any }, count: number, now: number): { { any } }
	local to = 0
	for slot = 0, 35 do
		if not self:get(slot) then
			to = slot
			break
		end
	end
	self.guesses[to] = { item = { what[2], count, what[3] }, till = now + Bag.PATIENCE }
	return { { "create", to, what[1], count } }
end

-- And gets rid of what's in a slot
function Bag.delete(self: Bag, slot: number, now: number): { { any } }
	if slot >= Bag.THEIRS or not self:get(slot) then return {} end
	self.held = nil
	self.guesses[slot] = { item = nil, till = now + Bag.PATIENCE }
	return { { "create", slot, 0, 0 } }
end

-- A click next to the window
function Bag.outside(self: Bag, right: boolean, now: number): { { any } }
	local held = self.held
	if not held then return {} end
	if held.slot == self:result() then
		self.held = nil
		return {}
	end
	local out = self:throw(held.slot, not right, now)
	if not right then self.held = nil end
	return out
end

function Bag.close(self: Bag): { { any } }
	local id = self.window.id
	self:open({})
	return { { "close", id } }
end

-- How much of each item there is to make things from, by name
function Bag.stock(self: Bag): { [string]: number }
	local stock: { [string]: number } = {}
	for slot, item in self.items do
		local crafting = slot > Bag.THEIRS and (self.window.kind == "bag" or self.window.kind == "crafting")
		if slot < 36 or crafting then
			local shown = self:get(slot)
			if shown then stock[shown[1]] = (stock[shown[1]] or 0) + shown[2] end
		end
	end
	return stock
end

-- "oak_planks" to "Oak planks"
function Bag.plain(name: string): string
	local text = string.gsub(name, "_", " ")
	return string.upper(string.sub(text, 1, 1)) .. string.sub(text, 2)
end

return Bag
