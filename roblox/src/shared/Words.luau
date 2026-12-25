--!strict
-- Runs on the Roblox server. Names and texts written by Minecraft players and plugins have to pass Roblox's text
-- filter before anyone on Roblox sees them. That takes a moment, so events carry a number instead, and the words
-- follow when they're through. Plain Luau, no Roblox calls.
local Words = {}
Words.__index = Words
Words.MOST = 3000
local TEXTS: { [string]: { string } } = {
	window = { "title" }, left = { "reason" }, spawn = { "n" }, book = { "text", "title", "by" }, system = { "text" }, bar = { "text" }, title = { "title", "sub" }, said = { "from" }, chat = { "from", "text" },
}

-- `filter` may wait, and gives nil if it couldn't. `ready` is told when a text is through.
function Words.new(filter: (string) -> string?, ready: (number, string) -> (), spawn: (() -> ()) -> ())
	return setmetatable({ filter = filter, ready = ready, spawn = spawn, ids = {} :: { [string]: number }, texts = {} :: { [number]: string }, count = 0, last = 0 }, Words)
end
export type Words = typeof(Words.new(nil :: any, nil :: any, nil :: any))

function Words.id(self: Words, text: string): number
	local known = self.ids[text]
	if known then return known end
	if self.count >= Words.MOST then
		table.clear(self.ids)
		table.clear(self.texts)
		self.count = 0
	end
	self.last += 1
	self.count += 1
	local id = self.last
	self.ids[text] = id
	self.spawn(function()
		local clean = if string.find(text, "%S") then self.filter(text) else ""
		if clean == nil then -- try again the next time it comes up
			if self.ids[text] == id then self.ids[text] = nil end
			return
		end
		self.texts[id] = clean
		self.ready(id, clean)
	end)
	return id
end

-- Swaps the texts in an event for their numbers, and lists those in it as `words`.
function Words.hide(self: Words, e: any)
	local used: { number } = {}
	local function id(text: string): number
		local n = self:id(text)
		table.insert(used, n)
		return n
	end
	local function item(more: any) -- what's special about an item
		if not more then return end
		if more.n then more.n = id(more.n) end
		if more.l then
			for i, line in more.l do more.l[i] = id(line) end
		end
	end
	for _, field in TEXTS[e.t] or {} do
		if e[field] then e[field] = id(e[field]) end
	end
	if e.t == "look" and e.l.n then
		e.l.n = id(e.l.n)
	elseif e.t == "items" then
		for _, one in e.set do item(one[6]) end
	elseif e.t == "phrases" then
		for i, text in e.list do e.list[i] = id(text) end
	elseif e.t == "choices" and e.kind == "merchant" then
		for _, trade in e.list do
			for i = 1, 3 do item(trade[i][5]) end
		end
	end
	if #used > 0 then e.words = used end
end

return Words
