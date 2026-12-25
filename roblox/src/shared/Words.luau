--!strict
-- Runs on the Roblox server. Names and texts written by Minecraft players and plugins have to pass Roblox's text
-- filter before anyone on Roblox sees them. That takes a moment, so events carry a number instead, and the words
-- follow when they're through. Plain Luau, no Roblox calls.
local Words = {}
Words.__index = Words
Words.MOST = 20000
Words.BRIEF = 2000 -- of those that aren't there for long, such as a line that counts down
local TEXTS: { [string]: { string } } = {
	window = { "title" }, left = { "reason" }, spawn = { "n" }, book = { "text", "title", "by" }, system = { "text" }, bar = { "text" }, title = { "title", "sub" }, said = { "from" }, chat = { "from", "text" }, write = { "text" },
	side = { "title" }, toast = { "title" }, list = { "head", "foot" },
}
local BRIEF: { [string]: boolean } = { left = true, system = true, bar = true, title = true, chat = true, write = true, draft = true, side = true, bosses = true }

-- `filter` may wait, and gives nil if it couldn't. `ready` is told when a text is through.
function Words.new(filter: (string) -> string?, ready: (number, string) -> (), spawn: (() -> ()) -> ())
	return setmetatable({ filter = filter, ready = ready, spawn = spawn, ids = {} :: { [string]: number }, texts = {} :: { [number]: string }, lasting = {} :: { string }, brief = {} :: { string }, kept = {} :: { [string]: boolean }, last = 0 }, Words)
end
export type Words = typeof(Words.new(nil :: any, nil :: any, nil :: any))

local function forget(self: Words, list: { string }, most: number)
	if #list < most then return end
	for i = 1, most // 4 do -- the oldest quarter
		local id = self.ids[list[i]]
		if id and (list == self.lasting or not self.kept[list[i]]) then
			self.kept[list[i]] = nil
			self.ids[list[i]] = nil
			self.texts[id] = nil
		end
	end
	table.move(list, most // 4 + 1, #list + most // 4, 1)
end

function Words.id(self: Words, text: string, brief: boolean?): number
	local known = self.ids[text]
	if known then
		if not brief and not self.kept[text] then
			self.kept[text] = true
			table.insert(self.lasting, text)
		end
		return known
	end
	if not brief then self.kept[text] = true end
	local list = if brief then self.brief else self.lasting
	forget(self, list, if brief then Words.BRIEF else Words.MOST)
	table.insert(list, text)
	self.last += 1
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
		local n = self:id(text, BRIEF[e.t])
		table.insert(used, n)
		return n
	end
	local function score(s: any): any -- a number stays that; a text is in a list, so that the two can't be mixed up
		return if type(s) == "string" then { id(s) } else s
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
	local function sign(s: { any })
		for side = 4, 5 do
			if s[side] ~= 0 then s[side].x = id(s[side].x) end
		end
	end
	if e.t == "chunk" and e.n then
		for _, s in e.n do sign(s) end
	elseif e.t == "sign" then
		sign(e.s)
	elseif e.t == "draft" then
		for i, text in e.pages do e.pages[i] = id(text) end
	elseif e.t == "map" and e.c then
		for _, icon in e.c do
			if icon[5] then icon[5] = id(icon[5]) end
		end
	elseif e.t == "look" then
		if e.l.n then e.l.n = id(e.l.n) end
		if e.l.m then e.l.m = { score(e.l.m[1]), id(e.l.m[2]) } end
	elseif e.t == "bosses" then
		for _, b in e.l do b[1] = id(b[1]) end
	elseif e.t == "side" or e.t == "list" then
		for _, row in e.rows or {} do
			row[1] = id(row[1])
			local last = if e.t == "side" then 3 else 5
			row[last] = score(row[last])
		end
	elseif e.t == "feats" then
		for _, f in e.l do f[2], f[3] = id(f[2]), id(f[3]) end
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
