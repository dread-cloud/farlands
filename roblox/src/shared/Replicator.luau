--!strict
-- Runs on the Roblox server. Keeps what the bridge said and gives each player only their part:
-- the chunks near them, nearest first, and the entities in their world. Plain Luau, no Roblox calls.
type Chunk = { x: number, z: number, sections: { any }, changes: { [string]: { number } } }
type Viewer = { world: string, x: number, z: number, chunks: { [string]: boolean }, looks: number, seen: { [number]: boolean } }
type Send = (player: string, kind: string, payload: any) -> ()

local Replicator = {}
Replicator.__index = Replicator

function Replicator.new(send: Send, radius: number)
	return setmetatable({
		send = send, radius = radius,
		chunks = {} :: { [string]: { [string]: Chunk } },
		looks = {} :: { any },
		entities = {} :: { [number]: any },
		viewers = {} :: { [string]: Viewer },
	}, Replicator)
end
export type Replicator = typeof(Replicator.new(nil :: any, 0))

function Replicator.remove(self: Replicator, player: string)
	self.viewers[player] = nil
end

function Replicator.moved(self: Replicator, player: string, x: number, z: number)
	local v = self.viewers[player]
	if v then v.x, v.z = x, z end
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
		world[at] = { x = e.x, z = e.z, sections = e.s, changes = {} }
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
		for id, v in self.viewers do
			if v.world == e.w and v.chunks[at] then
				Replicator.catchUp(self, id, v)
				self.send(id, "block", b)
			end
		end
	elseif t == "spawn" then
		self.entities[e.e] = e
		each(self, e.w, nil, "spawn", e)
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
			each(self, entity.w, nil, "despawn", e.e)
		end
	elseif t == "world" then
		self.viewers[e.p] = { world = e.w, x = 0, z = 0, chunks = {}, looks = 0, seen = {} }
		self.send(e.p, "world", e)
		for _, entity in self.entities do
			if entity.w == e.w then self.send(e.p, "spawn", entity) end
		end
	elseif e.p then
		if t == "teleport" then self:moved(e.p, e.at[1], e.at[3]) end
		self.send(e.p, t, e)
	end
end

-- Block descriptions this player hasn't had yet. Always sent before the blocks that use them.
function Replicator.catchUp(self: Replicator, player: string, v: Viewer)
	while v.looks < #self.looks do
		v.looks += 1
		self.send(player, "states", self.looks[v.looks])
	end
end

-- Sends up to `most` missing chunks, nearest first, and drops the ones left far behind.
function Replicator.step(self: Replicator, player: string, most: number)
	local v = self.viewers[player]
	local world = v and self.chunks[v.world]
	if not v or not world then return end
	local cx, cz = v.x // 16, v.z // 16
	for at in v.chunks do
		local chunk = world[at]
		if chunk and math.max(math.abs(chunk.x - cx), math.abs(chunk.z - cz)) > self.radius + 1 then
			v.chunks[at] = nil
			self.send(player, "unload", { chunk.x, chunk.z })
		end
	end
	local missing: { { distance: number, at: string, chunk: Chunk } } = {}
	for at, chunk in world do
		if not v.chunks[at] then
			local dx, dz = chunk.x - cx, chunk.z - cz
			if math.max(math.abs(dx), math.abs(dz)) <= self.radius then
				table.insert(missing, { distance = dx * dx + dz * dz, at = at, chunk = chunk })
			end
		end
	end
	table.sort(missing, function(a: any, b: any): boolean
		return a.distance < b.distance
	end)
	for i = 1, math.min(most, #missing) do
		local chunk = missing[i].chunk
		self:catchUp(player, v)
		local changes = {}
		for _, b in chunk.changes do
			table.insert(changes, b)
		end
		v.chunks[missing[i].at] = true
		self.send(player, "chunk", { x = chunk.x, z = chunk.z, s = chunk.sections, changes = changes })
	end
end

return Replicator
