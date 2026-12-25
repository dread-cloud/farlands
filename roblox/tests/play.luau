-- lune run roblox/tests/play <url> <secret> <first user id> <players> <seconds>
-- Plays the game with its real code (everything except drawing and buttons) against a real server.
local net = require("@lune/net")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Aim = require("../src/shared/Aim")
local Bag = require("../src/shared/Bag")
local Bridge = require("../src/shared/Bridge")
local Inputs = require("../src/shared/Inputs")
local Physics = require("../src/shared/Physics")
local Recipes = require("../src/shared/Recipes")
local Replicator = require("../src/shared/Replicator")
local World = require("../src/shared/World")

local url, secret = process.args[1], process.args[2]
local first, count, seconds = tonumber(process.args[3] or 700000001) :: number, tonumber(process.args[4] or 1) :: number, tonumber(process.args[5] or 0) :: number
local SERVER = `lune-test-{os.time()}-{math.random(1e6, 9e6)}`
local bytesIn, requests, slowest = 0, 0, 0

local said: string? = nil
local bridge = Bridge.new(function(body)
	local t = os.clock()
	local ok, r = pcall(net.request, {
		url = url .. "/v1/sync", method = "POST", body = body,
		headers = { Authorization = "Bearer " .. secret, ["Content-Type"] = "application/json", ["X-Farlands-Server"] = SERVER },
	})
	requests += 1
	slowest = math.max(slowest, os.clock() - t)
	if not ok then return false, 0, "" end
	bytesIn += #r.body
	if not r.ok then print("HTTP", r.statusCode, r.body) end
	return true, r.statusCode, r.body
end, function(v) return serde.encode("json", v) end, function(s) return serde.decode("json", s) end)

local LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local function base64(data: buffer): string
	local out, size = {}, buffer.len(data)
	for i = 0, size - 1, 3 do
		local function at(o: number): number return if i + o < size then buffer.readu8(data, i + o) else 0 end
		local n = at(0) * 65536 + at(1) * 256 + at(2)
		for c = 1, 4 do
			local v = n // 64 ^ (4 - c) % 64 + 1
			table.insert(out, if i + c - 1 <= size then string.sub(LETTERS, v, v) else "=")
		end
	end
	return table.concat(out)
end

type Client = any
local clients: { [string]: Client } = {}
local replicator = Replicator.new(function(id, kind, payload)
	local c = clients[id]
	if not c then return end
	if kind == "states" then c.world:addLooks(payload)
	elseif kind == "chunk" then
		c.world:addChunk(payload.x, payload.z, payload.s, payload.low, payload.floor)
		for _, b in payload.changes do c.world:set(b[1], b[2], b[3], b[4]) end
		c.chunks += 1
	elseif kind == "deeper" then
		c.world:addSections(payload.x, payload.z, payload.s, payload.low)
		for _, b in payload.changes do c.world:set(b[1], b[2], b[3], b[4]) end
	elseif kind == "unload" then c.world:removeChunk(payload[1], payload[2])
	elseif kind == "block" then
		c.world:set(payload[1], payload[2], payload[3], payload[4])
		c.lastBlock = payload
	elseif kind == "teleport" then
		c.teleports += 1
		c.state = Physics.start({ x = payload.at[1], y = payload.at[2], z = payload.at[3] })
		if c.teleports == 1 then c.yaw = 0 end
		table.insert(c.inputs, { "teleported", payload.id })
	elseif kind == "dig" then
		c.digTicks = payload.ticks
		c.digTold = os.clock()
	elseif kind == "held" then c.held = payload.slot
	elseif kind == "items" then c.bag:set(payload.set, payload.w, payload.all)
	elseif kind == "window" then
		c.bag:open(payload)
		c.windows += 1
	elseif kind == "progress" then c.bag.values = payload.values
	elseif kind == "recipes" then c.recipes:add(payload)
	elseif kind == "known" then c.recipes:learn(payload)
	elseif kind == "note" then c.note = payload.text
	elseif kind == "health" then c.health = payload.health
	elseif kind == "push" and c.state then c.state.velocity = { x = payload.v[1], y = payload.v[2], z = payload.v[3] }
	elseif kind == "spawn" then c.entities[payload.e] = payload
	elseif kind == "despawn" then c.gone[payload] = true
	elseif kind == "time" then c.time = payload.time
	elseif kind == "left" then print("LEFT", id, payload.reason) c.left = payload.reason
	end
end, 4)

for i = 1, count do
	local id = tostring(first + i - 1)
	clients[id] = {
		id = id, name = if count == 1 then "RobloxTester1" else "T" .. id, world = World.new(), inputs = {}, chunks = 0, teleports = 0, entities = {}, gone = {},
		yaw = 0, pitch = 0, forward = 0, jump = false, sprint = false, bag = Bag.new(), recipes = Recipes.new(), windows = 0,
	}
end

local function push(c: Client, input: any)
	local good = Inputs.check(input)
	if not good then
		print("FAILED: the game made an input its own check refuses:", serde.encode("json", input))
		process.exit(1)
	end
	table.insert(c.inputs, good)
end

-- 20 physics ticks a second, like the Roblox client
local running = true
task.spawn(function()
	local nextTick = os.clock()
	while running do
		for _, c in clients do
			if c.state then
				local s = Physics.step(c.state, { forward = c.forward, left = 0, yaw = c.yaw, jump = c.jump, sneak = false, sprint = c.sprint }, c.world)
				c.state = s
				local p = s.position
				push(c, { "move", p.x, p.y, p.z, c.yaw, c.pitch, (if s.onGround then 1 else 0) + (if c.sprint then 4 else 0) + (if s.blocked then 8 else 0) })
				replicator:moved(c.id, p.x, p.y, p.z)
			end
		end
		nextTick += 0.05
		task.wait(math.max(0, nextTick - os.clock()))
	end
end)
task.spawn(function()
	while running do
		local t = os.clock()
		local players = {}
		for _, c in clients do
			local inputs = {}
			if bridge:ready() then inputs = Inputs.take(c.inputs) end
			table.insert(players, { id = c.id, name = c.name, attempt = 1, inputs = inputs })
		end
		for _, e in bridge:sync(players, os.clock()) do replicator:event(e) end
		for id in clients do replicator:step(id, 6) end
		if bridge.problem ~= said then
			said = bridge.problem
			print(said or "Connected again")
		end
		task.wait(math.max(0.01, 1 / Bridge.PER_SECOND - (os.clock() - t)))
	end
end)

local function wait(what: string, limit: number, test: () -> any)
	local t = os.clock()
	while not test() do
		if os.clock() - t > limit then
			print("FAILED: " .. what)
			process.exit(1)
		end
		task.wait(0.02)
	end
	print(string.format("ok %-34s %.2f s", what, os.clock() - t))
end
local function look(c: Client): any
	local yaw, pitch = math.rad(c.yaw), math.rad(c.pitch)
	local p = c.state.position
	return Aim.find(c.world, { p.x, p.y + Physics.EYE, p.z }, { -math.sin(yaw) * math.cos(pitch), -math.sin(pitch), math.cos(yaw) * math.cos(pitch) }, 4.5)
end

local me = clients[tostring(first)]
if process.args[6] then -- "save <file>": the world around the player, to look at drawing without a server
	wait("the whole view arrived", 40, function() return me.chunks >= 81 and me.state.position end)
	task.wait(tonumber(process.args[7] or 0)) -- for changing things from the console
	local states, chunks = {}, {}
	for _, s in replicator.looks do
		for id, look in s do states[id] = look end
	end
	for _, world in replicator.chunks do
		for _, chunk in world do
			local changes = {}
			for _, b in chunk.changes do table.insert(changes, b) end
			local sections = {}
			for _, s in chunk.sections do table.insert(sections, { y = s.y, p = s.p, d = base64(s.d) }) end
			table.insert(chunks, { x = chunk.x, z = chunk.z, f = chunk.floor, s = sections, changes = changes })
		end
	end
	require("@lune/fs").writeFile(process.args[6], serde.encode("json", { at = me.state.position, states = states, chunks = chunks }))
	print(`SAVED {#chunks} chunks, {bytesIn // 1024} KB received`)
	count = 0
end
wait("everyone is in the world", 25, function()
	for _, c in clients do
		if not c.state or c.chunks < 9 or not (c.state.onGround or c.state.fluid) then return false end
	end
	return true
end)
if count == 0 then
	-- only looking
elseif count == 1 then
	-- scripts/e2e.sh types these into the server's console
	local mc = "+" .. me.name
	local function console(command: string)
		print("CONSOLE " .. command)
	end
	-- What the server says is in a slot (not what the game guessed)
	local function has(slot: number, name: string, count: number?): boolean
		local item = me.bag.items[slot]
		return item ~= nil and item[1] == name and (count == nil or item[2] == count)
	end
	local moved = me.teleports
	console("clear " .. mc)
	console("kill @e[type=cow]")
	console("fill -5 -60 -5 5 -50 40 air")
	console("fill -5 -63 -5 5 -62 40 dirt")
	console("fill -5 -61 -5 5 -61 40 grass_block")
	console(`tp {mc} 0.5 -60 0.5 0 0`)
	console(`give {mc} stone 64`)
	wait("moved to the start by the server", 10, function() return me.teleports > moved and me.state.onGround end)
	wait("got the stone the test gave us", 10, function() return has(0, "stone") end)
	push(me, { "slot", 0 }) -- Minecraft remembers the one from last time
	local teleports = me.teleports
	local start = me.state.position
	me.forward, me.sprint = 1, true
	task.wait(1.5)
	me.jump = true
	task.wait(1.5)
	me.jump, me.forward, me.sprint = false, 0, false
	task.wait(1)
	local p = me.state.position
	print(string.format("walked %.2f blocks to %.3f %.3f %.3f, corrected %d times", p.z - start.z, p.x, p.y, p.z, me.teleports - teleports))
	assert(me.teleports == teleports, "the server disagreed with our movement")

	me.pitch = 60
	task.wait(0.4)
	local hit = look(me)
	print(`BREAKS ({hit.x}, {hit.y}, {hit.z})`)
	local before = os.clock()
	push(me, { "dig", hit.x, hit.y, hit.z, hit.face })
	wait("broke the block", 5, function() return me.world:get(hit.x, hit.y, hit.z) == 0 end)
	print(string.format("   (told after %.2f s; %d ticks of digging = %.2f s; %.2f s of delay)", me.digTold - before, me.digTicks, me.digTicks / 20, os.clock() - before - me.digTicks / 20))

	-- Holding the button down, as Main.client.luau does it: each block disappears here when its time is
	-- up, and the next one starts 0.3 s later without waiting for the server.
	local mined = {}
	for _ = 1, 3 do
		local h = look(me)
		me.digTold = nil
		local started = os.clock()
		push(me, { "dig", h.x, h.y, h.z, h.face })
		wait("told how long", 3, function() return me.digTold end)
		task.wait(math.max(0, me.digTicks / 20 - (os.clock() - started)))
		me.world:guess(h.x, h.y, h.z, 0, os.clock() + 2)
		table.insert(mined, h)
		task.wait(0.3)
	end
	task.wait(2)
	local undone = me.world:expire(os.clock())
	print("mined", #mined, "in a row, undone by the server:", #undone)
	assert(#undone == 0, "the server didn't break every block we did")
	me.yaw = 180 -- away from the hole
	task.wait(0.4)
	task.wait(0.3)
	local at = look(me)
	local s = Aim.STEP[at.face]
	push(me, { "use", at.x, at.y, at.z, at.face, at.at[1], at.at[2], at.at[3] })
	print(`PLACES ({at.x + s[1]}, {at.y + s[2]}, {at.z + s[3]})`)
	wait("placed stone", 5, function() return me.world:look(me.world:get(at.x + s[1], at.y + s[2], at.z + s[3]) or 0).name == "stone" end)
	wait("one stone fewer in the hotbar", 3, function() return has(0, "stone", 63) end)
	local java = 0
	for _, e in me.entities do if e.n == "JavaWatcher" then java += 1 end end
	assert(java == 1, "should see the Java player")
	console(`execute at {mc} run summon cow ~2 ~ ~2`)
	wait("sees a cow", 5, function()
		for _, e in me.entities do if e.k == "cow" then return true end end
		return false
	end)
	task.wait(1)
	p = me.state.position
	print(string.format("FINAL %.4f %.4f %.4f", p.x, p.y, p.z))
	task.wait(1)
	console(`execute at {mc} run summon cow ~1 ~ ~1 \{NoAI:1b,Health:1f,CustomName:"Target"\}`)
	local target: number? = nil
	wait("sees the cow to hit", 5, function()
		for id, e in me.entities do if e.k == "cow" and math.abs(e.at[1] - p.x - 1) < 0.01 and math.abs(e.at[3] - p.z - 1) < 0.01 then target = id end end
		return target
	end)
	assert(me.entities[target].wide == 0.9 and math.abs(me.entities[target].tall - 1.4) < 0.01, "a cow's size")
	push(me, { "hit", target })
	wait("hit it, and it's gone", 4, function() return me.gone[target] end)
	console(`item replace entity {mc} hotbar.1 with golden_apple 2`)
	wait("got something to eat", 5, function() return has(1, "golden_apple", 2) and me.bag.items[1][4] == 1 end)
	push(me, { "slot", 1 })
	push(me, { "item" })
	wait("ate one", 4, function() return has(1, "golden_apple", 1) end)
	push(me, { "release" })
	push(me, { "drop", 0 })
	wait("dropped the other", 3, function() return me.bag.items[1] == nil end)
	push(me, { "slot", 0 })
	push(me, { "swap" })
	wait("stone to the other hand", 3, function() return me.bag.items[0] == nil and has(40, "stone") end)
	push(me, { "swap" })
	wait("and back", 3, function() return has(0, "stone") end)
	assert(me.time and me.held, "told the time of day and the slot in hand")

	-- The bag, a chest, making things and a furnace. `play` sends what the game's own bag code answers to a click.
	local function play(inputs: { { any } })
		assert(#inputs > 0, "that click did nothing")
		for _, i in inputs do push(me, i) end
	end
	local function total(name: string): number
		local n = 0
		for slot, item in me.bag.items do if item[1] == name and slot ~= me.bag:result() then n += item[2] end end
		return n
	end
	local function find(name: string, from: number, to: number): number?
		for slot = from, to do if has(slot, name) then return slot end end
		return nil
	end
	local bx, by, bz = math.floor(me.state.position.x) + 1, math.floor(me.state.position.y), math.floor(me.state.position.z)
	local function open(block: string, kind: string)
		console(`setblock {bx} {by} {bz} {block}`)
		wait("there's a " .. kind, 4, function()
			local look = me.world:look(me.world:get(bx, by, bz) or 0)
			return look and string.find(block, "^" .. look.name) ~= nil
		end)
		push(me, { "use", bx, by, bz, 1, 0.5, 0.875, 0.5 })
		wait("which opens", 4, function() return me.bag.window.kind == kind end)
	end
	local function close()
		play(me.bag:close())
		task.wait(0.4)
	end
	console("clear " .. mc)
	console(`recipe give {mc} *`)
	wait("knows every recipe", 6, function()
		local n = 0
		for _ in me.recipes.known do n += 1 end
		return n > 500 and next(me.bag.items) == nil
	end)
	local function make(name: string, many: boolean)
		for _, e in me.recipes:list(me.bag:stock(), me.bag.window.kind == "crafting") do
			if e.recipe.o[1] == name and e.times > 0 and not e.big then
				push(me, { "make", me.bag.window.id, e.id, if many then 1 else 0 })
				return
			end
		end
		print("FAILED: can't make " .. name)
		process.exit(1)
	end
	open('chest\{Items:[\{Slot:0b,id:"minecraft:oak_log",count:9\},\{Slot:13b,id:"minecraft:iron_helmet",count:1\}]\}', "generic_9x3")
	wait("with what's in it", 3, function() return has(100, "oak_log", 9) and has(113, "iron_helmet", 1) end)
	play(me.bag:click(100, { quick = true }, os.clock()))
	wait("sent the logs across", 3, function() return me.bag.items[100] == nil and find("oak_log", 0, 35) end)
	me.bag:click(find("oak_log", 0, 35) :: number, { right = true }, os.clock())
	play(me.bag:click(120, {}, os.clock()))
	wait("put half of them back", 3, function() return has(120, "oak_log", 5) and total("oak_log") == 9 end)
	me.bag:click(113, {}, os.clock())
	play(me.bag:click(30, {}, os.clock()))
	wait("picked up the helmet", 3, function() return has(30, "iron_helmet") and me.bag.items[113] == nil end)
	close()
	console(`execute if data block {bx} {by} {bz} \{Items:[\{Slot:20b,count:5\}]\} run give {mc} paper`)
	wait("the chest has them too", 3, function() return total("paper") == 1 end)
	play(me.bag:quick(30, os.clock()))
	wait("wears the helmet", 3, function() return has(39, "iron_helmet") and me.bag.items[30] == nil end)
	make("oak_planks", false)
	wait("made four planks", 3, function() return total("oak_planks") == 4 and total("oak_log") == 3 end)
	task.wait(0.3)
	make("oak_planks", true)
	wait("and all the rest", 4, function() return total("oak_planks") == 16 and total("oak_log") == 0 end)
	local planks = find("oak_planks", 0, 35) :: number
	push(me, { "carry", 0, planks, 101, 2 })
	wait("one plank by hand makes a button", 3, function() return has(100, "oak_button", 1) and has(101, "oak_planks", 1) end)
	me.bag:click(100, {}, os.clock())
	play(me.bag:click(33, {}, os.clock()))
	wait("took it", 3, function() return has(33, "oak_button", 1) and me.bag.items[101] == nil and total("oak_planks") == 15 end)
	open("crafting_table", "crafting")
	make("chest", false)
	wait("made a chest at the workbench", 3, function() return total("chest") == 1 and total("oak_planks") == 7 end)
	me.bag:click(find("oak_planks", 0, 35) :: number, {}, os.clock())
	play(me.bag:click(105, { right = true }, os.clock()))
	wait("left a plank in it", 3, function() return has(105, "oak_planks", 1) end)
	close()
	wait("and got it back", 3, function() return total("oak_planks") == 7 end)
	console(`item replace entity {mc} hotbar.3 with raw_iron 2`)
	console(`item replace entity {mc} hotbar.4 with coal 2`)
	open("furnace", "furnace")
	wait("got iron and coal", 3, function() return has(3, "raw_iron", 2) and has(4, "coal", 2) end)
	play(me.bag:quick(3, os.clock()))
	play(me.bag:quick(4, os.clock()))
	wait("both in the right place", 3, function() return has(100, "raw_iron", 2) and has(101, "coal", 1) end)
	wait("it's cooking", 3, function() return (me.bag.values[3] or 0) > 0 and (me.bag.values[1] or 0) > 0 end)
	wait("and done", 14, function() return has(102, "iron_ingot", 1) end)
	play(me.bag:quick(102, os.clock()))
	wait("took the iron", 3, function() return find("iron_ingot", 0, 35) end)
	console(`setblock {bx} {by} {bz} air`)
	wait("it closes when the furnace goes", 4, function() return me.bag.window.id == 0 end)
	if process.env.FARLANDS_TEST_MENU then -- a plugin on the test server that opens a menu
		console("testmenu " .. me.name)
		wait("a plugin's menu opens", 4, function() return me.bag.window.menu and has(104, "compass") end)
		assert(me.bag.items[104][5].n, "with its own names")
		push(me, { "carry", me.bag.window.id, 104, 20, 0 }) -- as a cheater would
		push(me, { "quick", me.bag.window.id, 104 })
		task.wait(1)
		assert(total("compass") == 1 and has(104, "compass"), "took an item out of a menu")
		play(me.bag:click(104, { right = true }, os.clock()))
		wait("and pressing it works", 4, function() return total("emerald") == 1 end)
	end

	console("effect clear " .. mc) -- the apple's
	console(`damage {mc} 6`)
	wait("got hurt", 5, function() return me.health == 14 end)
	console("kill " .. mc)
	wait("died", 5, function() return me.health == 0 end)
	push(me, { "respawn" })
	wait("respawned", 5, function() return me.health == 20 and me.state.onGround end)
else
	for i, c in clients do
		c.yaw = (tonumber(i) :: number) * 137 % 360
		c.forward, c.sprint, c.jump = 1, true, true
	end
	bytesIn, requests, slowest = 0, 0, 0
	local t = os.clock()
	while os.clock() - t < seconds do
		task.wait(3)
		for _, c in clients do
			local p = c.state and c.state.position
			c.home = c.home or p
			if p and math.max(math.abs(p.x - c.home.x), math.abs(p.z - c.home.z)) > 60 then
				c.yaw = math.deg(math.atan2(p.x - c.home.x, c.home.z - p.z)) -- back towards the start
			else
				c.yaw = (c.yaw + 97) % 360
			end
		end
	end
	local took = os.clock() - t
	local gone, fixed = 0, 0
	for _, c in clients do
		if c.left then gone += 1 end
		fixed += c.teleports - 1
	end
	local had, all = 0, 0 -- how much of the chunks they have was worth sending
	for _, v in replicator.viewers do
		for at, low in v.chunks do
			local chunk = (replicator.chunks[v.world] or {})[at]
			if chunk then
				for _, part in chunk.sections do
					all += buffer.len(part.d)
					if part.y >= low then had += buffer.len(part.d) end
				end
			end
		end
	end
	print(string.format("LOAD players=%d requests/s=%.1f KB/s=%.0f slowest=%.0fms kicked=%d corrections=%d sent=%.0f%% of the land", count, requests / took, bytesIn / 1024 / took, slowest * 1000, gone, fixed, had / math.max(all, 1) * 100))
end
running = false
task.wait(0.2)
bridge.waitUntil, bridge.retry = 0, nil
bridge:sync({}, os.clock())
print("DONE")
process.exit(0)
