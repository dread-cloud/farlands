--!strict
-- What the player knows how to make, and how many of it they could make now. Plain Luau, no Roblox calls.
-- A recipe is { o = { name, count, block }, n = { { how many, name or name... }... }, c = kind, s = 1 if it fits in the
-- small crafting space }.
local Recipes = {}
Recipes.__index = Recipes
export type Recipe = { o: { any }, n: { { any } }, c: number, s: number? }
export type Entry = { id: number, recipe: Recipe, times: number, big: boolean }

function Recipes.new()
	return setmetatable({ all = {} :: { [number]: Recipe }, known = {} :: { [number]: boolean }, blocks = {} :: { [string]: number } }, Recipes)
end
export type Recipes = typeof(Recipes.new())

function Recipes.add(self: Recipes, list: { [string]: Recipe })
	for id, r in list do
		self.all[tonumber(id) :: number] = r
		self.blocks[r.o[1]] = r.o[3]
	end
end

-- The block something places, if there's a recipe for it; otherwise 0.
function Recipes.block(self: Recipes, name: string): number
	return self.blocks[name] or 0
end

function Recipes.learn(self: Recipes, news: any)
	if news.all then table.clear(self.known) end
	for _, id in news.add do self.known[id] = true end
	for _, id in news.remove do self.known[id] = nil end
end

-- How many times it can be made from the stock.
function Recipes.times(recipe: Recipe, stock: { [string]: number }): number
	if #recipe.n == 1 then
		local need, best = recipe.n[1], 0
		for i = 2, #need do
			best += stock[need[i]] or 0
		end
		return best // need[1]
	end
	-- Whatever has the fewest options picks first, so planks of any kind don't use up the one kind something else needs.
	local order = table.clone(recipe.n)
	table.sort(order, function(a: { any }, b: { any }) return #a < #b end)
	local function enough(times: number): boolean
		local left = table.clone(stock)
		for _, need in order do
			local missing = need[1] * times
			for i = 2, #need do
				local has = left[need[i]] or 0
				local used = math.min(has, missing)
				left[need[i]] = has - used
				missing -= used
				if missing == 0 then break end
			end
			if missing > 0 then return false end
		end
		return true
	end
	if not enough(1) then return 0 end
	local low, high = 1, 64
	while low < high do
		local middle = (low + high + 1) // 2
		if enough(middle) then low = middle else high = middle - 1 end
	end
	return low
end

-- Everything known, what can be made now first. `bench`: whether they're at a workbench.
function Recipes.list(self: Recipes, stock: { [string]: number }, bench: boolean): { Entry }
	local out: { Entry } = {}
	for id in self.known do
		local r = self.all[id]
		if r then table.insert(out, { id = id, recipe = r, times = Recipes.times(r, stock), big = not bench and r.s ~= 1 }) end
	end
	local function rank(e: Entry): number return if e.times > 0 and not e.big then 0 elseif e.times > 0 then 1 else 2 end
	table.sort(out, function(a, b)
		local x, y = rank(a), rank(b)
		if x ~= y then return x < y end
		if a.recipe.c ~= b.recipe.c then return a.recipe.c < b.recipe.c end
		return a.id < b.id
	end)
	return out
end

return Recipes
