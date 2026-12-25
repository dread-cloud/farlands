--!strict
-- Runs on the Roblox server. Keeps what the bridge said and gives each player only their part:
-- the chunks near them, nearest first, and the entities in their world. Most of a chunk is caves and rock
-- under the ground, so players get it from the surface up, and the deeper parts when they go down there.
-- Plain Luau, no Roblox calls.
local Base64 = require("./Base64")

type Chunk = { x: number, z: number, sections: { any }, floor: number, changes: { [string]: { number } }, signs: { [string]: { any } }, beacons: { { number } }? }
type Viewer = { world: string, x: number, y: number, z: number, chunks: { [string]: number }, looks: number } -- the lowest section sent of each
type Send = (player: string, kind: string, payload: any) -> ()

local LOOKS: { [string]: boolean } = { items = true, feats = true, toast = true, choices = true } -- messages with things in them that may be blocks nobody has seen yet
-- Things to see for whoever is this near, in blocks
local NEAR: { [string]: number } = { puff = 32, crack = 32, lid = 48, slide = 40, burst = 160 }
local Replicator = {}
Replicator.__index = Replicator

function Replicator.new(send: Send, radius: number)
	return setmetatable({
		send = send, radius = radius,
		chunks = {} :: { [string]: { [string]: Chunk } },
		looks = {} :: { any },
		entities = {} :: { [number]: any },
		maps = {} :: { [number]: { parts: { any }, icons: any } },
		charts = {} :: { [string]: { [number]: boolean } }, -- which of those each player has been shown
		paints = nil :: any, -- the colours in them
		dressed = {} :: { [number]: any }, -- the last word on how each of them looks
		viewers = {} :: { [string]: Viewer },
		recipes = {} :: { any },
		phrases = nil :: any, -- what can be said to Minecraft's players
		stock = {} :: { any }, -- every item, for creative players
		stocked = {} :: { [string]: number }, -- how many parts of that each player has had
		taught = {} :: { [string]: number }, -- how many of those each player has had
	}, Replicator)
end
Replicator.DEEP = 3 -- chunks away that still get what's below the surface
Replicator.BELOW = 3 -- sections below the player to have ready
export type Replicator = typeof(Replicator.new(nil :: any, 0))

function Replicator.remove(self: Replicator, player: string)
	self.viewers[player] = nil
	self.taught[player] = nil
	self.stocked[player] = nil
	self.charts[player] = nil
end

function Replicator.moved(self: Replicator, player: string, x: number, y: number, z: number)
	local v = self.viewers[player]
	if v then v.x, v.y, v.z = x, y, z end
end

local function each(self: Replicator, world: string, chunk: string?, kind: string, payload: any)
	for id, v in self.viewers do
		if v.world == world and (chunk == nil or v.chunks[chunk]) then self.send(id, kind, payload) end
	end
end

function Replicator.event(self: Replicator, e: any)
	local t = e.t
	if t == "states" then
		table.insert(self.looks, e.s)
	elseif t == "chunk" then
		local world = self.chunks[e.w] or {}
		self.chunks[e.w] = world
		local at = e.x .. "," .. e.z
		for _, s in e.s do
			if type(s.d) == "string" then s.d = Base64.decode(s.d) end -- once here rather than on every device, and Roblox packs it smaller
		end
		world[at] = { x = e.x, z = e.z, sections = e.s, floor = e.f or -math.huge, changes = {}, signs = {}, beacons = e.l }
		for _, s in e.n or {} do world[at].signs[`{s[1]},{s[2]},{s[3]}`] = s end
		for _, v in self.viewers do -- a newer copy: send it again on the next step
			if v.world == e.w then v.chunks[at] = nil end
		end
	elseif t == "unload" then
		local at = e.x .. "," .. e.z
		if self.chunks[e.w] then self.chunks[e.w][at] = nil end
		each(self, e.w, at, "unload", { e.x, e.z })
		for _, v in self.viewers do
			if v.world == e.w then v.chunks[at] = nil end
		end
	elseif t == "block" then
		local b = e.b
		local at = b[1] // 16 .. "," .. b[3] // 16
		local chunk = self.chunks[e.w] and self.chunks[e.w][at]
		if not chunk then return end
		chunk.changes[b[1] .. "," .. b[2] .. "," .. b[3]] = b
		if b[2] // 16 == chunk.floor - 1 then chunk.floor -= 1 end -- someone is digging down
		for id, v in self.viewers do
			if v.world == e.w and v.chunks[at] and b[2] // 16 >= v.chunks[at] then
				Replicator.catchUp(self, id, v)
				self.send(id, "block", b)
			end
		end
	elseif t == "sign" then
		local s = e.s
		local at = s[1] // 16 .. "," .. s[3] // 16
		local chunk = self.chunks[e.w] and self.chunks[e.w][at]
		if not chunk then return end
		chunk.signs[`{s[1]},{s[2]},{s[3]}`] = if s[4] == 0 and s[5] == 0 then nil else s
		each(self, e.w, at, "sign", { s = s, words = e.words })
	elseif t == "paints" then
		self.paints = e.c
	elseif t == "map" then
		local map = self.maps[e.i] or { parts = {}, icons = nil }
		self.maps[e.i] = map
		if e.c then map.icons = e
		else
			e.d = Base64.decode(e.d)
			if e.at[3] == 128 and e.at[4] == 128 then map.parts = {} end -- all of it
			table.insert(map.parts, e)
		end
		for id, charts in self.charts do
			if charts[e.i] then self.send(id, "map", e) end
		end
	elseif t == "chart" then -- from now on this player sees that map
		local charts, map = self.charts[e.p], self.maps[e.i]
		if not charts then
			charts = {}
			self.charts[e.p] = charts
			self.send(e.p, "paints", self.paints)
		end
		if charts[e.i] or not map then return end
		charts[e.i] = true
		for _, part in map.parts do self.send(e.p, "map", part) end
		if map.icons then self.send(e.p, "map", map.icons) end
	elseif t == "spawn" then
		self.entities[e.e] = e
		self.dressed[e.e] = nil
		each(self, e.w, nil, "spawn", e)
	elseif t == "look" then
		local entity = self.entities[e.e]
		if entity then
			self.dressed[e.e] = e
			each(self, entity.w, nil, "look", e)
		end
	elseif t == "act" then
		local entity = self.entities[e.e]
		if entity then each(self, entity.w, nil, "act", { e.e, e.a }) end
	elseif t == "sound" then
		local reach = 16 * math.clamp(e.v, 1, 4)
		for id, v in self.viewers do
			if v.world == e.w and (v.x - e.at[1]) ^ 2 + (v.y - e.at[2]) ^ 2 + (v.z - e.at[3]) ^ 2 < reach * reach then self.send(id, "sound", { e.n, e.at, e.v, e.r }) end
		end
	elseif NEAR[t] then
		local reach, at, state = NEAR[t], e.at, e.b
		for id, v in self.viewers do
			if v.world ~= e.w or (v.x - at[1]) ^ 2 + (v.y - at[2]) ^ 2 + (v.z - at[3]) ^ 2 > reach * reach then continue end
			if state then self:catchUp(id, v) end
			self.send(id, t, e)
		end
	elseif t == "move" then
		local entity = self.entities[e.e]
		if entity then
			entity.at = e.at
			each(self, entity.w, nil, "move", { e.e, e.at })
		end
	elseif t == "despawn" then
		local entity = self.entities[e.e]
		if entity then
			self.entities[e.e] = nil
			self.dressed[e.e] = nil
			each(self, entity.w, nil, "despawn", e.e)
		end
	elseif t == "recipes" then
		table.insert(self.recipes, e.r)
	elseif t == "known" then
		local had = self.taught[e.p] or 0
		while had < #self.recipes do
			had += 1
			self.send(e.p, "recipes", self.recipes[had])
		end
		self.taught[e.p] = had
		self.send(e.p, t, e)
	elseif t == "world" then
		self.viewers[e.p] = { world = e.w, x = 0, y = 0, z = 0, chunks = {}, looks = 0 }
		self.send(e.p, "world", e)
		for _, entity in self.entities do
			if entity.w ~= e.w then continue end
			self.send(e.p, "spawn", entity)
			if self.dressed[entity.e] then self.send(e.p, "look", self.dressed[entity.e]) end
		end
		if self.phrases then self.send(e.p, "phrases", self.phrases) end
	elseif t == "phrases" then
		self.phrases = e
		for id in self.viewers do self.send(id, t, e) end
	elseif t == "stock" then
		table.insert(self.stock, { i = e.i, s = e.s })
		for id, had in self.stocked do Replicator.supply(self, id, had) end
	elseif t == "able" then
		self.send(e.p, t, e)
		if e.creative then Replicator.supply(self, e.p, self.stocked[e.p] or 0) end
	elseif e.p then
		local v = self.viewers[e.p]
		if v and LOOKS[t] then self:catchUp(e.p, v) end
		if t == "teleport" then self:moved(e.p, e.at[1], e.at[2], e.at[3]) end
		self.send(e.p, t, e)
	end
end

-- The parts of the list of items a creative player hasn't had yet
function Replicator.supply(self: Replicator, player: string, had: number)
	while had < #self.stock do
		had += 1
		self.send(player, "stock", self.stock[had])
	end
	self.stocked[player] = had
end

-- Block descriptions this player hasn't had yet. Always sent before the blocks that use them.
function Replicator.catchUp(self: Replicator, player: string, v: Viewer)
	while v.looks < #self.looks do
		v.looks += 1
		self.send(player, "states", self.looks[v.looks])
	end
end

-- Sends up to `most` missing chunks (or missing depths of them), nearest first, and drops the ones left far behind.
function Replicator.step(self: Replicator, player: string, most: number)
	local v = self.viewers[player]
	local world = v and self.chunks[v.world]
	if not v or not world then return end
	local cx, cy, cz = v.x // 16, v.y // 16, v.z // 16
	for at in v.chunks do
		local chunk = world[at]
		if chunk and math.max(math.abs(chunk.x - cx), math.abs(chunk.z - cz)) > self.radius + 1 then
			v.chunks[at] = nil
			self.send(player, "unload", { chunk.x, chunk.z })
		end
	end
	local missing: { { distance: number, at: string, chunk: Chunk, low: number } } = {}
	for at, chunk in world do
		local dx, dz = chunk.x - cx, chunk.z - cz
		local far = math.max(math.abs(dx), math.abs(dz))
		if far > self.radius then continue end
		local low = chunk.floor - 1
		if far <= Replicator.DEEP then low = math.min(low, cy - Replicator.BELOW) end
		if low < (v.chunks[at] or math.huge) then
			table.insert(missing, { distance = dx * dx + dz * dz, at = at, chunk = chunk, low = low })
		end
	end
	table.sort(missing, function(a: any, b: any): boolean
		return a.distance < b.distance
	end)
	for i = 1, math.min(most, #missing) do
		local chunk, low, at = missing[i].chunk, missing[i].low, missing[i].at
		local before = v.chunks[at] or math.huge
		self:catchUp(player, v)
		local sections, changes = {}, {}
		for _, s in chunk.sections do
			if s.y >= low and s.y < before then table.insert(sections, s) end
		end
		for _, b in chunk.changes do
			if b[2] // 16 >= low and b[2] // 16 < before then table.insert(changes, b) end
		end
		v.chunks[at] = low
		local signs, words = {}, {}
		if before == math.huge then
			for _, s in chunk.signs do
				table.insert(signs, s)
				for side = 4, 5 do
					if s[side] ~= 0 then table.insert(words, s[side].x) end
				end
			end
		end
		self.send(player, if before == math.huge then "chunk" else "deeper", { x = chunk.x, z = chunk.z, s = sections, changes = changes, low = low, floor = chunk.floor, signs = signs, words = words, beacons = chunk.beacons })
	end
end

return Replicator
