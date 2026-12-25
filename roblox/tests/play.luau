-- lune run roblox/tests/play <url> <secret> <first user id> <players> <seconds>
-- Plays the game with its real code (everything except drawing and buttons) against a real server.
local net = require("@lune/net")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Aim = require("../src/shared/Aim")
local Bag = require("../src/shared/Bag")
local Bridge = require("../src/shared/Bridge")
local Inflate = require("../src/shared/Inflate")
local Inputs = require("../src/shared/Inputs")
local Physics = require("../src/shared/Physics")
local Recipes = require("../src/shared/Recipes")
local Replicator = require("../src/shared/Replicator")
local Ride = require("../src/shared/Ride")
local World = require("../src/shared/World")

local url, secret = process.args[1], process.args[2]
local first, count, seconds = tonumber(process.args[3] or 700000001) :: number, tonumber(process.args[4] or 1) :: number, tonumber(process.args[5] or 0) :: number
local part = tonumber(process.env.FARLANDS_PART or "1") :: number -- 1: moving, digging, the bag. 2: the other windows, creative, chat. 3 and 4: riding. 5: gliding. 6: the other ways to move. 7: signs, books, maps and frames. 8: what's around the edges of the screen. 9: fighting. 10: what happens around them, with a second player next to them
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
		for _, s in payload.signs do c.signs[`{s[1]} {s[2]} {s[3]}`] = s end
		for _, b in payload.beacons or {} do c.beacons[`{b[1]} {b[2]} {b[3]}`] = true end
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
		c.state = Physics.start({ x = payload.at[1], y = payload.at[2], z = payload.at[3] }, c.state)
		if c.teleports == 1 then c.yaw = 0 end
		table.insert(c.inputs, { "teleported", payload.id })
	elseif kind == "ride" then -- as Main.client.luau does it
		local old = c.mount
		if not payload.e then
			c.mount, c.driven = nil, nil
			c.sneak = false
		else
			c.mount = payload
			if not payload.by then c.driven = nil
			elseif c.driven and old and old.e == payload.e then Ride.update(c.driven, old, payload)
			else c.driven = Ride.start(payload) end
		end
	elseif kind == "vehicle" then
		c.fixed += 1
		if c.driven then c.driven = Ride.start(setmetatable({ at = payload.at }, { __index = c.mount }) :: any) end
		table.insert(c.inputs, { "teleported", payload.id })
	elseif kind == "move" then
		if c.entities[payload[1]] then c.entities[payload[1]].at = payload[2] end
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
	elseif kind == "phrases" then c.phrases, c.typed = payload.list, payload.typed
	elseif kind == "chat" then table.insert(c.heard, payload)
	elseif kind == "said" then table.insert(c.said, payload)
	elseif kind == "system" then table.insert(c.system, payload.text)
	elseif kind == "choices" then c.choices = payload
	elseif kind == "book" then c.book = payload
	elseif kind == "able" then c.able = payload
	elseif kind == "pace" then
		payload.fly = 0.05
		c.pace = payload
	elseif kind == "spin" then c.state = Physics.riptide(c.state, c.yaw, c.pitch, payload.strength, c.world)
	elseif kind == "glide" then
		if payload.on then c.state.gliding = true
		elseif payload.n == c.glides then
			c.state.gliding = false
			c.refused += 1
		end
	elseif kind == "xp" then c.level = payload.level
	elseif kind == "title" then c.title = payload
	elseif kind == "bar" then c.bar = payload.text
	elseif kind == "stock" then
		for _, i in payload.i do c.stock[i[2]] = i end
		c.world:addLooks(payload.s)
	elseif kind == "look" then c.looks[payload.e] = payload.l
	elseif kind == "act" then c.acts[payload[1]] = payload[2]
	elseif kind == "sound" then c.sounds[payload[1]] = payload[2]
	elseif kind == "push" and c.state then c.state.velocity = { x = payload.v[1], y = payload.v[2], z = payload.v[3] }
	elseif kind == "spawn" then c.entities[payload.e] = payload
	elseif kind == "sign" then c.signs[`{payload.s[1]} {payload.s[2]} {payload.s[3]}`] = payload.s
	elseif kind == "write" then c.write = payload
	elseif kind == "draft" then c.draft = payload
	elseif kind == "paints" then c.paints = payload
	elseif kind == "map" then
		if payload.d then
			c.drawn += 1
			c.map = Inflate(payload.d, payload.at[3] * payload.at[4])
		else c.icons = payload.c end
	elseif kind == "body" or kind == "bosses" or kind == "side" or kind == "effects" or kind == "list" or kind == "feats" then c[kind] = payload
	elseif kind == "cool" then c.cool = payload
	elseif kind == "toast" then table.insert(c.toasts, payload)
	elseif kind == "puff" or kind == "burst" or kind == "lid" or kind == "slide" or kind == "crack" then table.insert(c.seen, { kind, payload })
	elseif kind == "despawn" then c.gone[payload] = true
	elseif kind == "time" then c.time = payload.time
	elseif kind == "commands" then c.commands = payload.list
	elseif kind == "left" then print("LEFT", id, payload.reason) c.left = payload.reason
	end
end, 4)

for i = 1, if part == 10 then 2 else count do
	local id = tostring(first + (i - 1) * (if part == 10 then 100 else 1))
	clients[id] = {
		id = id, name = if count == 1 then `RobloxTester{part}{if i == 2 then "b" else ""}` else "T" .. id, world = World.new(), inputs = {}, chunks = 0, teleports = 0, entities = {}, gone = {},
		yaw = 0, pitch = 0, forward = 0, jump = false, sprint = false, bag = Bag.new(), recipes = Recipes.new(), windows = 0,
		said = {}, heard = {}, system = {}, stock = {}, looks = {}, acts = {}, sounds = {}, choices = {}, level = 0, flying = false, sneak = false, left_ = 0, fixed = 0, leaps = 0, glides = 0, refused = 0, signs = {}, drawn = 0, toasts = {}, seen = {}, beacons = {},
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
				c.world.bumps, c.world.crowd = {}, {}
				for id, e in c.entities do
					if c.gone[id] or (c.mount and c.mount.e == id) then continue end
					if e.x then table.insert(c.world.crowd, { e.at[1], e.at[2], e.at[3], e.wide / 2 + (if e.x == 2 then 0.2 else 0), e.tall, if e.x == 2 then 1 else 0 }) end
					table.insert(c.world.bumps, World.bump(e.k, e.at, e.wide, e.tall, c.state.position.y))
				end
			end
			if c.state and c.mount then
				local m, d = c.mount, c.driven
				if d then
					d = Ride.step(d, m, { forward = c.forward, left = c.left_, yaw = c.yaw, pitch = c.pitch, jump = c.jump, sprint = c.sprint }, c.world)
					c.driven = d
					if d.leap then
						c.leaps += 1
						push(c, { "leap", d.leap })
					end
				end
				local e = c.entities[m.e]
				local at = if d then d.position else { x = e.at[1], y = e.at[2], z = e.at[3] }
				local facing = if d then d.yaw else e.at[4]
				local feet = Ride.seat(m, at, facing)
				c.state = Physics.start(feet)
				local p = if d then at else feet
				push(c, { "ride", p.x, p.y, p.z, facing, c.yaw, c.pitch, (if d and d.ground then 1 else 0) + (if c.sneak then 2 else 0) + (if c.sprint and m.by == "camel" then 4 else 0) + (if c.jump then 8 else 0)
					+ (if c.forward > 0 then 16 else 0) + (if c.forward < 0 then 32 else 0) + (if c.left_ > 0 then 64 else 0) + (if c.left_ < 0 then 128 else 0) + (if d then 256 else 0) })
				replicator:moved(c.id, p.x, p.y, p.z)
			elseif c.state then
				local s = Physics.step(c.state, { forward = c.forward, left = 0, yaw = c.yaw, pitch = c.pitch, jump = c.jump, sneak = c.sneak, sprint = c.sprint, flying = c.flying }, c.world, c.pace)
				c.state = s
				if s.opened then
					c.glides += 1
					push(c, { "glide", c.glides })
				end
				local p = s.position
				push(c, { "move", p.x, p.y, p.z, c.yaw, c.pitch, (if s.onGround then 1 else 0) + (if c.sneak then 2 else 0) + (if s.sprint then 4 else 0) + (if s.blocked then 8 else 0) })
				replicator:moved(c.id, p.x, p.y, p.z)
			end
		end
		nextTick += 0.05
		task.wait(math.max(0, nextTick - os.clock()))
	end
end)
task.spawn(function()
	while running do
		local hurried = false
		for _, c in clients do for _, i in c.inputs do hurried = hurried or Inputs.HURRIED[i[1]] == true end end
		if not bridge:due(os.clock(), hurried) then
			task.wait(0.005)
			continue
		end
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
		task.wait(0.005)
	end
end)

-- Everyone else plays on when something here goes wrong, so stop them as well
local function assert(ok: any, what: any?): any
	if not ok then
		print(`FAILED ({part}): {what or "a check"} at {debug.info(2, "l")}`)
		process.exit(1)
	end
	return ok
end
local function wait(what: string, limit: number, test: () -> any)
	local t = os.clock()
	while not test() do
		if os.clock() - t > limit then
			print(`FAILED ({part}): {what}`)
			process.exit(1)
		end
		task.wait(0.02)
	end
	print(string.format("ok %d %-34s %.2f s", part, what, os.clock() - t))
end
local function look(c: Client): any
	local yaw, pitch = math.rad(c.yaw), math.rad(c.pitch)
	local p = c.state.position
	return Aim.find(c.world, { p.x, p.y + Physics.eye(c.state), p.z }, { -math.sin(yaw) * math.cos(pitch), -math.sin(pitch), math.cos(yaw) * math.cos(pitch) }, 4.5)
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
		if c.health == 0 then -- they died last time and left like that
			c.health = nil
			push(c, { "respawn" })
		end
		if not c.state or c.chunks < 9 or not (c.mount or c.state.onGround or c.state.fluid) then return false end
	end
	return true
end)
if count == 0 then
	-- only looking
elseif count == 1 then
	-- scripts/e2e.sh types these into the server's console
	local mc = "+" .. me.name
	local ox = (part - 1) * 40 -- everyone their own strip of land
	local function console(command: string)
		print("CONSOLE " .. command)
	end
	-- What the server says is in a slot (not what the game guessed)
	local function has(slot: number, name: string, count: number?): boolean
		local item = me.bag.items[slot]
		return item ~= nil and item[1] == name and (count == nil or item[2] == count)
	end
	if me.mount then -- they join on what they left on
		me.sneak = true
		wait("gets off what they were on last time", 4, function() return not me.mount end)
		me.sneak = false
		task.wait(0.5)
	end
	local moved = me.teleports
	console("clear " .. mc)
	console(`execute positioned {ox} -60 10 run kill @e[type=!player,distance=..19]`) -- left over from last time
	local joinedCreative = me.able.creative -- if last time stopped halfway
	console("gamemode survival " .. mc)
	console(`fill {ox - 5} -60 -5 {ox + 5} -45 40 air`)
	console(`fill {ox - 5} -63 -5 {ox + 5} -62 40 dirt`)
	console(`fill {ox - 5} -61 -5 {ox + 5} -61 40 grass_block`)
	console(`tp {mc} {ox + 0.5} -60 0.5 0 0`)
	console(`give {mc} stone 64`)
	wait("moved to the start by the server", 10, function() return me.teleports > moved and me.state.onGround end)
	wait("got the stone the test gave us", 10, function() return has(0, "stone") end)
	push(me, { "slot", 0 }) -- Minecraft remembers the one from last time
	-- `play` sends what the game's own bag code answers to a click.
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
	local bx, by, bz = 0, 0, 0
	local function here() bx, by, bz = math.floor(me.state.position.x) + 1, math.floor(me.state.position.y), math.floor(me.state.position.z) end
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
	-- Asks the server itself, until it agrees
	local function told(what: string, test: () -> string)
		local had, asked = total("paper"), 0
		wait(what, 4, function()
			if os.clock() - asked > 0.3 then
				asked = os.clock()
				console(`execute {test()} run give {mc} paper`)
			end
			return total("paper") > had
		end)
	end
	-- They're moved there, and stand or fall
	local put = 0
	local function go(x: number, y: number, z: number, yaw: number?, pitch: number?)
		me.yaw, me.pitch = yaw or 0, pitch or 0
		me.forward, me.jump, me.sneak, me.sprint = 0, false, false, false
		local before = me.teleports
		console(`tp {mc} {ox + x} {y} {z} {me.yaw} {me.pitch}`)
		wait("is put there", 4, function() return me.teleports > before end)
		put = me.teleports
	end
	local function agreed(what: string)
		task.wait(0.3)
		assert(me.teleports == put, `the server didn't agree about {what}: {me.teleports - put}`)
	end
	if part == 7 then
	-- Words, and maps
	local function sign(x: number, y: number, z: number): any return me.signs[`{x} {y} {z}`] end
	console("clear " .. mc)
	console(`setblock {ox + 2} -60 3 oak_sign[rotation=4]\{front_text:\{messages:["Hello",\{text:"red",color:"red",bold:true\},"",""],color:"lime",has_glowing_text:true\}\}`)
	wait("reads a sign", 5, function() return sign(ox + 2, -60, 3) end)
	local front = sign(ox + 2, -60, 3)[4]
	assert(front.x == "Hello\nred\n\n" and front.g and front.c == 0xBFFF00, serde.encode("json", front))
	assert(serde.encode("json", front.s) == "[6,-1,0,4,16733525,1,1,-1,0]" or front.s[5] == 16733525, serde.encode("json", front.s))
	console(`give {mc} oak_sign 2`)
	wait("gets a sign", 4, function() return has(0, "oak_sign") end)
	bx, by, bz = ox, -61, 3
	push(me, { "use", bx, by, bz, 1, 0.5, 1, 0.5 })
	wait("may write on it", 4, function() return me.write end)
	assert(me.write.at[1] == bx and me.write.at[2] == -60 and me.write.at[4] == 1 and me.write.text == "\n\n\n", serde.encode("json", me.write))
	push(me, { "sign", bx, -60, bz, 1, "From Roblox", 0, "third", 0 })
	wait("everyone can read it", 4, function() return sign(bx, -60, bz) and sign(bx, -60, bz)[4].x == "From Roblox\n\nthird\n" end)
	told("so can Minecraft", function() return `if data block {bx} -60 {bz} \{front_text:\{messages:["From Roblox","","third",""]\}\}` end)
	me.write = nil
	push(me, { "slot", 1 })
	push(me, { "use", bx, -60, bz, 3, 0.5, 0.5, 0.5 })
	wait("writes on it again", 4, function() return me.write end)
	assert(me.write.text == "From Roblox\n\nthird\n")
	push(me, { "sign", bx, -60, bz, 1, 0, "second", 0, 0 })
	wait("only that line changes", 4, function() return sign(bx, -60, bz)[4].x == "From Roblox\nsecond\nthird\n" end)
	console(`setblock {bx} -60 {bz} air`)
	task.wait(0.5)
	console(`item replace entity {mc} hotbar.1 with writable_book[writable_book_content=\{pages:["old page"]\}]`)
	wait("gets a book", 4, function() return has(1, "writable_book") end)
	push(me, { "item" })
	wait("which opens", 4, function() return me.draft end)
	assert(me.draft.pages[1] == "old page" and #me.draft.pages == 1)
	push(me, { "book", 0, 2, 1, "new page\nand a line" })
	told("the book has both", function() return `if items entity {mc} hotbar.1 writable_book[writable_book_content=\{pages:["old page","new page\\nand a line"]\}]` end)
	push(me, { "book", "My story", 1 })
	wait("and is finished", 4, function() return has(1, "written_book") end)
	push(me, { "item" })
	wait("to be read", 4, function() return me.book and me.book.title == "My story" and me.book.text == "old page" end)
	console(`item replace entity {mc} hotbar.1 with map`)
	wait("has an empty map", 4, function() return has(1, "map") end)
	push(me, { "item" })
	wait("fills it", 4, function() return has(1, "filled_map") and me.bag.items[1][5].i end)
	wait("sees what's on it", 6, function() return me.drawn > 0 and me.paints and me.icons and #me.icons > 0 end)
	assert(#me.paints == 252, #me.paints)
	assert(me.icons[1][1] == "player", serde.encode("json", me.icons))
	local colours = 0
	wait("which is coloured in", 6, function()
		colours = 0
		for i = 0, buffer.len(me.map) - 1 do if buffer.readu8(me.map, i) > 3 then colours += 1 end end
		return colours > 20
	end)
	local id = me.bag.items[1][5].i
	console(`setblock {ox + 3} -59 6 stone`)
	console(`summon item_frame {ox + 2} -59 6 \{Facing:4b,Item:\{id:"minecraft:filled_map",count:1,components:\{"minecraft:map_id":{id}\}\},ItemRotation:1b\}`)
	local hangs: number? = nil
	wait("a frame with it on the wall", 5, function()
		for e, s in me.entities do if s.k == "item_frame" and not me.gone[e] and me.looks[e] and me.looks[e].i then hangs = e end end
		return hangs
	end)
	local l, at = me.looks[hangs :: number], me.entities[hangs :: number].at
	assert(l.i[1] == "filled_map" and l.i[3] == id and l.r == 1, serde.encode("json", l))
	assert(at[4] % 360 == 90 and math.abs(at[1] - (ox + 2.96875)) < 0.01 and at[2] == -58.5, serde.encode("json", at))
	go(1.5, -60, 5.5)
	push(me, { "interact", hangs })
	wait("which they turn", 4, function() return me.looks[hangs :: number].r == 2 end)
	console(`kill @e[type=item_frame,distance=..60,x={ox},y=-60,z=6]`)
	print("WROTE")
	elseif part == 8 then
	-- Around the edges of the screen
	local json = function(v: any): string return serde.encode("json", v) end
	console("clear " .. mc)
	console(`effect clear {mc}`)
	console(`bossbar remove farlands:t`)
	for _, o in { "fl_side", "fl_list", "fl_below" } do console(`scoreboard objectives remove {o}`) end
	console("team remove fl_red")
	console(`advancement revoke {mc} everything`)
	wait("starts with nothing", 4, function() return me.bosses and #me.bosses.l == 0 and me.side and not me.side.rows and me.effects and #me.effects.l == 0 and me.body and not me.body.armor end)

	console(`bossbar add farlands:t \{text:"Big one",color:"gold"\}`)
	console("bossbar set farlands:t color purple")
	console("bossbar set farlands:t style notched_10")
	console("bossbar set farlands:t value 25")
	console(`bossbar set farlands:t players {mc}`)
	wait("a boss bar", 4, function() return #me.bosses.l == 1 end)
	assert(json(me.bosses.l[1]) == '["Big one",[7,16755200,0],0.25,"purple",10]', json(me.bosses.l[1]))
	console("bossbar set farlands:t value 50")
	wait("which goes up", 4, function() return me.bosses.l[1][3] == 0.5 end)
	console("bossbar remove farlands:t")
	wait("and away", 4, function() return #me.bosses.l == 0 end)

	console(`scoreboard objectives add fl_side dummy \{text:"Top",bold:true\}`)
	console("scoreboard objectives setdisplay sidebar fl_side")
	console(`scoreboard players set {mc} fl_side 3`)
	console("scoreboard players set Other fl_side 7")
	console("scoreboard players set #hidden fl_side 9")
	wait("a scoreboard", 5, function() return me.side.rows and #me.side.rows == 2 end)
	assert(me.side.title == "Top" and me.side.s[3] == 1 and me.side.rows[1][1] == "Other" and me.side.rows[1][3] == 7 and me.side.rows[2][1] == mc, json(me.side))
	console("team add fl_red")
	console("team modify fl_red color red")
	console(`team modify fl_red prefix \{text:"[A] ",color:"blue"\}`)
	console("team modify fl_red nametagVisibility hideForOtherTeams")
	console(`team join fl_red {mc}`)
	wait("with a team's colours", 5, function() return me.side.rows[2][1] == "[A] " .. mc end)
	assert(me.side.rows[2][2][2] == 0x5555FF and me.side.rows[2][2][5] == 0xFF5555, json(me.side))
	wait("knows their team", 4, function() return me.body.team == "fl_red" end)
	console(`scoreboard players display numberformat {mc} fl_side fixed "gold"`)
	console(`scoreboard players display name {mc} fl_side "Someone"`)
	wait("a text for a score", 5, function() return me.side.rows[2][3] == "gold" and me.side.rows[2][1] == "[A] Someone" end)
	console(`summon pig {ox + 3} -60 3 \{CustomName:"Bacon",Tags:["fl"]\}`)
	console("team join fl_red @e[tag=fl]")
	wait("a pig's name in those colours", 5, function()
		for id, l in me.looks do if l.n == "[A] Bacon" and l.y and l.q and l.q[1] == 2 and l.q[2] == "fl_red" and not me.gone[id] then return true end end
		return false
	end)
	console("kill @e[tag=fl]")

	console("scoreboard objectives add fl_list dummy")
	console("scoreboard objectives setdisplay list fl_list")
	console(`scoreboard players set {mc} fl_list 12`)
	task.wait(1.2)
	assert(not me.list, "nobody asked for that yet")
	push(me, { "watch", 1 })
	wait("who's playing", 4, function() return me.list and me.list.rows[1][5] == 12 or me.list and #me.list.rows > 1 end)
	local mine = nil
	for _, r in me.list.rows do if string.find(r[1], mc, 1, true) then mine = r end end
	assert(mine and mine[1] == "[A] " .. mc and mine[3] >= 1 and mine[4] == 0 and mine[5] == 12 and me.list.of == #me.list.rows, json(me.list))
	push(me, { "watch", 2 })
	wait("what they've achieved", 5, function() return me.feats end)
	console(`advancement grant {mc} only minecraft:story/root`)
	console(`advancement grant {mc} only minecraft:story/mine_stone`)
	wait("a new one", 5, function() return #me.toasts >= 1 end)
	assert(me.toasts[#me.toasts].title == "Stone Age" and me.toasts[#me.toasts].i[1] == "wooden_pickaxe" and me.toasts[#me.toasts].i[2] == 0, json(me.toasts))
	wait("which is in the list", 5, function()
		for _, f in me.feats.l do if f[2] == "Stone Age" and f[3] == "Mine Stone with your new Pickaxe" and f[6] == 1 and f[7] == 1 and f[1] == me.feats.l[1][1] then return true end end
		return false
	end)
	push(me, { "watch", 0 })

	console(`effect give {mc} minecraft:absorption 60 1`)
	wait("extra health", 4, function() return me.body.extra == 8 end)
	assert(me.effects.l[1][1] == "absorption" and me.effects.l[1][2] == 2 and me.effects.l[1][3] >= 58 and me.effects.l[1][4] == 0, json(me.effects))
	console(`effect give {mc} minecraft:wither infinite 0`)
	wait("something bad", 4, function() return me.body.how == "wither" and #me.effects.l == 2 end)
	for _, e in me.effects.l do assert(e[1] ~= "wither" or e[3] == -1 and e[4] == 1, json(me.effects)) end
	console(`effect clear {mc}`)
	wait("all over", 4, function() return #me.effects.l == 0 and not me.body.how and not me.body.extra end)
	console(`attribute {mc} minecraft:max_health base set 30`)
	wait("more hearts", 4, function() return me.body.most == 30 end)
	console(`attribute {mc} minecraft:max_health base set 20`)
	console(`item replace entity {mc} armor.chest with diamond_chestplate`)
	wait("armour", 4, function() return me.body.armor == 8 end)
	console(`fill {ox - 1} -60 2 {ox + 1} -57 4 water`)
	go(0.5, -60, 3.5)
	wait("runs out of air", 8, function() return me.body.air and me.body.air < 0.9 end)
	console(`fill {ox - 1} -60 2 {ox + 1} -57 4 powder_snow replace water`)
	wait("gets cold", 6, function() return me.body.cold end)
	console(`fill {ox - 1} -60 2 {ox + 1} -57 4 air`)
	wait("and breathes again", 6, function() return not me.body.air end)
	console(`summon horse {ox + 2} -60 5 \{Tame:1b,NoAI:1b,Tags:["fl"],equipment:\{saddle:\{id:"saddle"\}\}\}`)
	console(`ride {mc} mount @e[tag=fl,limit=1]`)
	wait("on a horse", 5, function() return me.mount and me.mount.health and me.mount.health > 10 and me.mount.most >= me.mount.health end)
	local was = me.mount.health
	console("damage @e[tag=fl,limit=1] 4")
	wait("whose health they see", 4, function() return me.mount and me.mount.health == was - 4 end)
	console(`ride {mc} dismount`)
	console("kill @e[tag=fl]")
	for _, o in { "fl_side", "fl_list" } do console(`scoreboard objectives remove {o}`) end
	console("team remove fl_red")
	wait("the board is gone", 5, function() return not me.side.rows and not me.body.team end)
	print("SHOWN")
	elseif part == 10 then
	-- What happens around them
	local other = clients[tostring(first + 100)]
	local function seen(kind: string, test: (any) -> boolean): number
		local n = 0
		for _, s in me.seen do if s[1] == kind and test(s[2]) then n += 1 end end
		return n
	end
	local function once(what: string, kind: string, test: (any) -> boolean)
		wait(what, 4, function() return seen(kind, test) > 0 end)
		task.wait(0.15)
		assert(seen(kind, test) == 1, `{what}, once: {seen(kind, test)}`)
		me.seen = {}
	end
	local function around(at: { number }, x: number, y: number, z: number): boolean return math.abs(at[1] - x) < 0.6 and math.abs(at[2] - y) < 0.6 and math.abs(at[3] - z) < 0.6 end
	console("clear " .. mc)
	console(`gamemode survival +{other.name}`)
	console(`clear +{other.name}`)
	console(`tp +{other.name} {ox + 2.5} -60 0.5 0 0`)
	wait("with someone next to them", 6, function() return other.state and math.abs(other.state.position.x - ox - 2.5) < 0.1 and math.abs(other.state.position.z - 0.5) < 0.1 end)
	task.wait(0.5)
	me.seen = {}
	console(`particle flame {ox + 0.5} -58.5 4.5 0.25 0.5 0.25 0.02 12`)
	once("sees flames", "puff", function(e) return e.n == "flame" and e.c == 12 and e.o[2] == 0.5 and e.s == 0.02 and around(e.at, ox + 0.5, -58.5, 4.5) end)
	console(`particle block\{block_state:"minecraft:gravel"\} {ox + 0.5} -58.5 4.5 0.2 0.2 0.2 0 9`)
	once("pieces of gravel", "puff", function(e) return e.n == "block" and me.world:look(e.b) ~= nil and me.world:look(e.b).name == "gravel" end)
	console(`particle dust\{color:[1.0,0.0,0.0],scale:1.0\} {ox + 0.5} -58.5 4.5 0.2 0.2 0.2 0 3`)
	once("red dust", "puff", function(e) return e.n == "dust" and e.d == 0xFF0000 end)

	bx, by, bz = ox, -60, 3
	open("chest[facing=north]", "chest")
	once("a chest opens", "lid", function(e) return e.n == 1 and around(e.at, bx, by, bz) end)
	close()
	once("and shuts", "lid", function(e) return e.n == 0 end)
	console(`setblock {bx} {by} {bz} air`)

	console(`setblock {ox - 2} -60 4 sticky_piston[facing=east]`)
	console(`setblock {ox - 1} -60 4 stone`)
	task.wait(0.4)
	me.seen = {}
	console(`setblock {ox - 3} -60 4 redstone_block`)
	once("a piston pushes", "slide", function(e) return e.d == 5 and e.out == 1 and around(e.at, ox - 2, -60, 4) end)
	local function at(x: number, y: number, z: number): string
		local l = me.world:look(me.world:get(x, y, z) or 0)
		return if l then l.name else "air"
	end
	wait("and the block's one further", 3, function() return at(ox, -60, 4) == "stone" end)
	console(`setblock {ox - 3} -60 4 air`)
	once("and pulls", "slide", function(e) return e.d == 5 and not e.out end)
	wait("which brings it back", 3, function() return at(ox - 1, -60, 4) == "stone" and at(ox, -60, 4) == "air" end)

	console(`setblock {ox + 2} -60 2 oak_log`)
	wait("there's a log", 4, function() return at(ox + 2, -60, 2) == "oak_log" end)
	me.seen = {}
	push(other, { "dig", ox + 2, -60, 2, 2 })
	wait("which the other cracks", 4, function() return seen("crack", function(e) return e.n >= 2 and around(e.at, ox + 2, -60, 2) end) > 0 end)
	wait("until it breaks", 5, function() return at(ox + 2, -60, 2) == "air" end)
	task.wait(0.4)
	local stage, whole = -1, nil
	for _, s in me.seen do
		if s[1] ~= "crack" then continue end
		assert(s[2].n == -1 or s[2].n >= stage, "cracks only grow")
		stage = s[2].n
		whole = stage == -1
	end
	assert(whole, "and is no longer cracked")
	once("into pieces", "puff", function(e) return e.n == "block" and e.c == 30 and me.world:look(e.b).name == "oak_log" end)

	console(`summon firework_rocket {ox + 0.5} -58 12.5 \{LifeTime:4,FireworksItem:\{id:"minecraft:firework_rocket",count:1,components:\{"minecraft:fireworks":\{explosions:[\{shape:"star",colors:[I;16711680,65280],fade_colors:[I;255],has_trail:1b,has_twinkle:1b\}]\}\}\}\}`)
	once("a firework", "burst", function(e) return serde.encode("json", e.l) == "[[2,[16711680,65280],[255],1,1]]" end)
	console(`summon tnt {ox + 0.5} -60 22.5 \{fuse:2\}`)
	wait("an explosion", 4, function() return seen("puff", function(e) return string.find(e.n, "^explosion") ~= nil end) > 0 end)
	task.wait(0.2)
	assert(seen("puff", function(e) return string.find(e.n, "^explosion") ~= nil end) == 1, "one")
	console(`fill {ox - 5} -61 14 {ox + 5} -61 31 grass_block`)
	console(`summon lightning_bolt {ox + 0.5} -60 25.5`)
	wait("lightning", 4, function()
		for _, e in me.entities do if e.k == "lightning_bolt" then return true end end
		return false
	end)

	console(`summon cow {ox - 1.5} -60 5.5 \{NoAI:1b,Silent:1b,Glowing:1b,HasVisualFire:1b,PersistenceRequired:1b,Tags:["fl{part}"]\}`)
	local cow
	wait("a cow, burning and glowing", 4, function()
		for id, e in me.entities do if e.k == "cow" and not me.gone[id] and me.looks[id] and me.looks[id].f == 1 and me.looks[id].g == 1 then cow = id end end
		return cow
	end)
	console(`effect give @e[tag=fl{part}] speed 60`)
	wait("with something drifting around it", 4, function() return me.looks[cow].x and #me.looks[cow].x == 1 end)
	console(`data merge entity @e[tag=fl{part},limit=1] \{Glowing:0b,HasVisualFire:0b\}`)
	console(`effect clear @e[tag=fl{part}]`)
	wait("and no longer", 4, function() return not me.looks[cow].f and not me.looks[cow].g and not me.looks[cow].x end)

	console(`effect give {mc} fire_resistance 30 0 true`)
	console(`setblock {ox} -60 0 fire`)
	wait("they're on fire", 4, function() return me.body and me.body.fire == 1 end)
	console(`setblock {ox} -60 0 air`)
	wait("for a while", 12, function() return not me.body.fire end)
	console(`effect clear {mc}`)
	console(`item replace entity {mc} weapon.offhand with totem_of_undying`)
	task.wait(0.3)
	me.seen = {}
	console(`damage {mc} 100`)
	once("a totem saves them", "puff", function(e) return e.n == "totem_of_undying" and around(e.at, ox + 0.5, -59.1, 0.5) end)
	console(`effect clear {mc}`)
	console(`effect give {mc} instant_health 1 5 true`)

	console(`fill {ox - 4} -61 8 {ox - 2} -61 10 iron_block`)
	console(`setblock {ox - 3} -60 9 beacon`)
	wait("a beacon", 4, function() return at(ox - 3, -60, 9) == "beacon" end)
	console(`tp +{other.name} {ox - 260} -60 0.5 0 0`) -- both far away, so it's sent again when they're back
	go(-260, -60, 0.5)
	wait("goes far away", 8, function() return me.world:get(ox - 3, -60, 9) == nil end)
	me.beacons = {}
	go(0.5, -60, 0.5)
	wait("and it's still there afterwards", 8, function() return me.beacons[`{ox - 3} -60 9`] end)
	print("SEEN")
	elseif part == 9 then
	-- Fighting
	local json = function(v: any): string return serde.encode("json", v) end
	console("clear " .. mc)
	console(`effect clear {mc}`)
	local function someone(what: string, more: string): number
		console(`kill @e[tag=fl{part}]`)
		task.wait(0.3)
		local known = {}
		for id in me.entities do known[id] = true end
		console(`summon {what} {ox + 0.5} -60 2.5 \{NoAI:1b,Silent:1b,PersistenceRequired:1b,Tags:["fl{part}"]{more}\}`)
		local found: number? = nil
		wait(`a {what} to fight`, 5, function()
			for id, e in me.entities do if e.k == what and not known[id] and not me.gone[id] then found = id end end
			return found
		end)
		return found :: number
	end
	go(0.5, -60, 0.5)
	local cow = someone("cow", `,attributes:[\{id:"max_health",base:1000\}],Health:1000f`)
	local times = {}
	for i = 1, 20 do
		me.acts[cow] = nil
		local t = os.clock()
		push(me, { "hit", cow })
		while me.acts[cow] ~= 2 and os.clock() - t < 2 do task.wait(0.005) end
		table.insert(times, (os.clock() - t) * 1000)
		task.wait(0.6 + math.random() * 0.15)
	end
	if process.env.TIMES then print("TIMES", table.concat(times, " ")) end
	table.sort(times)
	print(string.format("DELAY from a click to seeing it hurt: usually %d ms, at best %d, at worst %d", times[10], times[1], times[20]))
	-- How much a hit takes, by what the server says is left
	console(`scoreboard objectives add fl{part} dummy`)
	local function left(what: string, range: string)
		told(what, function()
			console(`execute store result score left fl{part} run data get entity @e[tag=fl{part},limit=1] Health`)
			return `if score left fl{part} matches {range}`
		end)
	end
	local function full()
		console(`data merge entity @e[tag=fl{part},limit=1] \{Health:1000f\}`)
		task.wait(0.7)
	end
	console(`item replace entity {mc} hotbar.0 with iron_sword`)
	wait("a sword, and how fast it is", 4, function() return has(0, "iron_sword") and me.body and me.body.swift and math.abs(me.body.swift - 1.6) < 0.001 end)
	assert(me.bag.items[0][4] == 0, "a sword isn't for using")
	full()
	push(me, { "hit", cow })
	left("a full hit", "994")
	full()
	task.wait(0.5)
	push(me, { "swing" })
	push(me, { "hit", cow })
	left("right after a swing hardly anything", "998..999")
	full()
	push(me, { "use", ox, -61, 1, 1, 0.5, 1, 0.5 }) -- a click that does nothing
	push(me, { "hit", cow })
	left("a useless click takes nothing off it", "994")
	full()
	me.jump = true
	wait("jumps", 2, function() return me.state.velocity.y > 0.2 end)
	me.jump = false
	wait("and falls", 2, function() return not me.state.onGround and me.state.velocity.y < -0.25 end)
	me.acts[cow] = nil
	push(me, { "hit", cow })
	left("harder on the way down", "991")
	-- Bows
	console(`item replace entity {mc} hotbar.0 with bow`)
	console(`item replace entity {mc} hotbar.1 with arrow 10`)
	wait("a bow", 4, function() return has(0, "bow") and me.bag.items[0][4] == 3 and has(1, "arrow", 10) end)
	me.pitch = 20
	full()
	push(me, { "item" })
	wait("draws it", 2, function() return me.pace.using end)
	task.wait(1.1)
	push(me, { "release" })
	left("an arrow with all its force", "..994")
	full()
	push(me, { "item" })
	task.wait(0.25)
	push(me, { "release" })
	left("and one with little", "995..999")
	console(`item replace entity {mc} hotbar.0 with crossbow`)
	wait("a crossbow", 4, function() return has(0, "crossbow") and me.bag.items[0][5].u == 25 end)
	full()
	push(me, { "item" })
	task.wait(1.3)
	push(me, { "release" })
	wait("loaded", 2, function() return me.bag.items[0][5] and me.bag.items[0][5].z == 1 and me.bag.items[0][4] == 2 end)
	push(me, { "item" })
	left("and shot", "..995")
	-- The other hand
	console(`item replace entity {mc} hotbar.0 with iron_sword`)
	console(`item replace entity {mc} weapon.offhand with shield`)
	wait("a shield", 4, function() return has(40, "shield") and me.bag.items[40][4] == 3 end)
	push(me, { "item2" })
	wait("up", 2, function() return me.pace.using end)
	task.wait(0.4)
	local before = me.health
	console(`damage {mc} 6 mob_attack at {ox + 0.5} -60 2.5`)
	task.wait(0.8)
	assert(me.health == before, "the shield takes it")
	push(me, { "release" })
	wait("down", 2, function() return not me.pace.using end)
	console(`damage {mc} 6 mob_attack at {ox + 0.5} -60 2.5`)
	wait("without it, it hurts", 2, function() return me.health < before end)
	console(`item replace entity {mc} weapon.offhand with stone 5`)
	wait("stone in the other hand", 4, function() return has(40, "stone", 5) end)
	push(me, { "use2", ox - 2, -61, 1, 1, 0.5, 1, 0.5 })
	wait("is placed from there", 3, function() return has(40, "stone", 4) end)
	console(`item replace entity {mc} hotbar.0 with ender_pearl 5`)
	wait("pearls", 4, function() return has(0, "ender_pearl", 5) end)
	push(me, { "item" })
	wait("one a second", 3, function() return me.cool and me.cool.i == "ender_pearl" and me.cool.ticks == 20 end)
	task.wait(1)
	console(`item replace entity {mc} hotbar.0 with iron_spear`)
	wait("a spear", 4, function() return has(0, "iron_spear") end)
	go(0.5, -60, -0.5, 0, 15)
	full()
	task.wait(1.5)
	push(me, { "stab" })
	left("pokes from further off", "..999")
	console(`scoreboard objectives remove fl{part}`)
	print("FOUGHT")
	elseif part == 6 then
	-- All the ways to move
	console("clear " .. mc)
	console(`effect clear {mc}`)
	for _, c in {
		"-8 -60 -5 8 -20 45 air", "-8 -61 -5 8 -61 45 stone",
		"-3 -60 2 3 -57 31 glass", "-2 -60 3 2 -57 30 water", -- a pool
		"-7 -60 2 -5 -59 16 glass", "-6 -60 3 -6 -59 15 air", "-6 -60 3 -6 -60 3 water", -- a stream
		"5 -60 2 7 -52 4 glass", "6 -60 3 6 -52 3 water", "6 -61 3 6 -61 3 soul_sand", -- a bubble column
		"5 -60 8 7 -60 10 slime_block", "5 -60 13 5 -50 13 honey_block",
		"5 -60 17 7 -58 19 powder_snow", "6 -60 23 6 -57 23 scaffolding",
	} do
		local n = string.split(c, " ")
		console(`fill {ox + tonumber(n[1]) :: number} {n[2]} {n[3]} {ox + tonumber(n[4]) :: number} {n[5]} {n[6]} {n[7]}`)
	end
	go(0.5, -58.5, 4.5)
	wait("is in the water", 4, function() return me.state.wet end)
	me.forward, me.sprint = 1, true
	wait("swims", 3, function() return me.state.swimming and me.state.pose == "swim" end)
	told("the server says so too", function() return `as @a[name="{mc}"] if predicate \{type:"minecraft:entity_properties",entity:"this",predicate:\{flags:\{is_swimming:true\}\}\}` end)
	local from, t = me.state.position.z, os.clock()
	task.wait(1.5)
	local speed = (me.state.position.z - from) / (os.clock() - t)
	assert(speed > 3.3 and speed < 4, `fast: {speed}`)
	me.pitch = -60
	wait("and up out of it", 5, function() return not me.state.swimming end)
	agreed("swimming")
	go(-5.5, -60, 4.5)
	from = me.state.position.z
	wait("the stream carries them", 8, function() return me.state.position.z > from + 3 end)
	agreed("the stream")
	go(6.5, -58, 3.5)
	local high = -100
	wait("bubbles throw them out", 8, function()
		high = math.max(high, me.state.position.y)
		return high > -50.5
	end)
	agreed("bubbles")
	go(6.5, -52, 9.5)
	high = -100
	wait("falls on slime", 4, function() return me.state.position.y < -58.5 end)
	wait("and bounces", 4, function()
		high = math.max(high, me.state.position.y)
		return high > -55
	end)
	assert(me.health == 20, "it doesn't hurt")
	agreed("bouncing")
	go(6.31, -51, 13.5, 90)
	me.forward = 1
	task.wait(1.2)
	local v = me.state.velocity.y
	assert(not me.state.onGround and v > -0.14 and v < -0.12, `honey holds them: {v}`)
	agreed("honey")
	go(6.5, -57, 18.5)
	wait("sinks into powder snow", 8, function() return me.state.position.y < -58 and me.state.snow end)
	agreed("snow")
	console(`item replace entity {mc} armor.feet with leather_boots[enchantments=\{soul_speed:3,depth_strider:3\}]`)
	wait("wears the boots", 4, function() return me.pace.boots and me.pace.water_movement_efficiency end)
	go(6.5, -56.5, 18.5)
	wait("stands on it with them", 4, function() return me.state.onGround and me.state.position.y == -57 end)
	agreed("standing on snow")
	go(0.5, -58, 4.5)
	me.forward, me.sprint = 1, false
	task.wait(1.5)
	from = me.state.position.z
	task.wait(1)
	assert(me.state.position.z - from > 2.6, `Depth Strider: {me.state.position.z - from}`)
	agreed("Depth Strider")
	console(`effect give {mc} dolphins_grace 20 0 true`)
	wait("gets a dolphin's help", 4, function() return me.pace.dolphins_grace end)
	go(0.5, -58, 4.5)
	me.forward, me.sprint = 1, true
	task.wait(2)
	assert(me.state.position.z > 18, `very fast: {me.state.position.z}`)
	agreed("a dolphin")
	console("effect clear " .. mc)
	go(6.5, -60, 22.4)
	me.forward = 1
	wait("walks into scaffolding", 3, function() return me.state.position.z > 23.3 end)
	me.forward, me.jump = 0, true
	wait("climbs it", 8, function() return me.state.position.y >= -56 end)
	me.forward, me.jump = 0, false
	wait("and stands on it", 3, function() return me.state.onGround and me.state.position.y == -56 end)
	me.sneak = true
	wait("sinks when they sneak", 6, function() return me.state.position.y < -58 end)
	agreed("scaffolding")
	go(-5.5, -60, 24.5)
	console(`summon cow {ox - 5.2} -60 24.7 \{NoAI:1b,Silent:1b\}`)
	wait("a cow makes them move over", 5, function() return me.state.position.x < ox - 5.9 end)
	agreed("the cow")
	console(`kill @e[type=cow,distance=..60,x={ox},y=-60,z=20]`)
	console(`item replace entity {mc} hotbar.0 with trident[enchantments=\{riptide:2\}]`)
	wait("has a trident", 4, function() return has(0, "trident") end)
	push(me, { "slot", 0 })
	go(0.5, -58, 8.5, 0, -50)
	push(me, { "item" })
	wait("aims slowly", 4, function() return me.pace.using end)
	task.wait(0.8)
	push(me, { "release" })
	wait("the trident pulls them out", 4, function()
		high = me.state.position.y
		return me.state.pose == "spin" or me.state.spin > 0
	end)
	wait("high up", 3, function() return me.state.position.y > -54 end)
	wait("and down again", 8, function() return me.state.onGround or me.state.fluid ~= nil end)
	agreed("the trident")
	print("MOVED")
	elseif part == 5 then
	-- Gliding
	console(`fill {ox - 8} -60 -5 {ox + 8} -30 60 air`)
	console(`fill {ox - 8} -61 -5 {ox + 8} -61 60 stone`)
	console("clear " .. mc)
	local function flies(yes: boolean): string return `{if yes then "if" else "unless"} entity @a[name="{mc}",nbt=\{FallFlying:1b\}]` end
	local function up(height: number, pitch: number, z: number?)
		me.pitch, me.yaw, me.jump = pitch, 0, false
		local before = me.teleports
		console(`tp {mc} {ox + 0.5} {height} {z or 0.5} 0 {pitch}`)
		wait("is put up high", 4, function() return me.teleports > before and me.state.position.y > height - 4 end)
		task.wait(0.3)
		me.jump = true
		task.wait(0.15)
		me.jump = false
	end
	me.refused = 0 -- they may have been in the air when they left last time
	me.glides += 1
	push(me, { "glide", me.glides })
	wait("the server doesn't let just anyone glide", 4, function() return me.refused == 1 end)
	me.refused = 0
	console(`item replace entity {mc} armor.chest with elytra`)
	wait("wears an elytra", 4, function() return me.pace.glider end)
	up(20, 0)
	assert(me.state.gliding, "spread their wings")
	local put = me.teleports
	told("the server agrees that they glide", function() return flies(true) end)
	task.wait(2)
	me.pitch = 35
	task.wait(1)
	me.pitch = -25
	task.wait(1.2)
	me.yaw = 60
	me.pitch = 0
	task.wait(0.5)
	assert(me.state.gliding and me.refused == 0 and me.teleports == put, `glides on {me.refused} {me.teleports - put}`)
	told("and where", function()
		local p, v = me.state.position, me.state.velocity
		return string.format("positioned %.3f %.3f %.3f if entity @a[name=\"%s\",distance=..6]", p.x - v.x * 3, p.y - v.y * 3, p.z - v.z * 3, mc)
	end)

	console(`give {mc} firework_rocket 3`)
	wait("has rockets", 4, function() return find("firework_rocket", 0, 8) end)
	push(me, { "slot", find("firework_rocket", 0, 8) })
	up(30, -10)
	put = me.teleports
	push(me, { "item" })
	wait("a rocket pulls them along", 4, function() return me.pace.rockets == 1 end)
	task.wait(0.6)
	local v = me.state.velocity
	assert(math.sqrt(v.x ^ 2 + v.y ^ 2 + v.z ^ 2) > 1.5, "fast")
	wait("and burns out", 6, function() return not me.pace.rockets end)
	assert(me.state.gliding and me.refused == 0 and me.teleports == put, `still glides {me.refused} {me.teleports - put}`)
	me.pitch = 5
	up(-54, 5)
	wait("lands", 10, function() return me.state.onGround and not me.state.gliding and me.state.tall == 1.8 end)
	task.wait(0.5)
	told("the server knows", function() return flies(false) end)
	assert(me.health == 20, "lands softly: " .. me.health)

	up(20, 0)
	assert(me.state.gliding)
	console(`item replace entity {mc} armor.chest with elytra[damage=431]`)
	wait("a worn-out one stops working", 4, function() return not me.state.gliding and not me.pace.glider end)
	console(`effect give {mc} slow_falling 30 0 true`)
	console(`item replace entity {mc} armor.chest with leather_chestplate[glider=\{\},unbreakable=\{\}]`)
	wait("anything can be made to glide with", 4, function() return me.pace.glider end)
	console("effect clear " .. mc)

	console(`fill {ox - 8} -60 30 {ox + 8} -20 30 stone`)
	up(-24, 35, 0.5)
	wait("flying into a wall hurts", 6, function() return me.health < 20 end)
	console(`fill {ox - 8} -60 30 {ox + 8} -20 30 air`)
	console(`effect give {mc} instant_health 1 5 true`)
	console(`item replace entity {mc} armor.chest with air`)

	console(`fill {ox - 2} -59 6 {ox + 2} -59 12 stone_slab[type=top]`)
	console(`tp {mc} {ox + 0.5} -60 2.5 0 0`)
	task.wait(1)
	me.pitch = 0
	put = me.teleports
	me.sneak, me.forward = true, 1
	task.wait(4)
	assert(me.state.tall == 1.5 and me.state.position.z > 7, "sneaks into a low place: " .. me.state.position.z)
	me.sneak = false
	task.wait(1)
	assert(me.state.tall == 1.5, "and can't stand up there")
	wait("and out of it", 8, function() return me.state.position.z > 14 and me.state.tall == 1.8 end)
	me.forward = 0
	assert(me.teleports == put, `the server didn't mind {me.teleports - put}`)

	console(`summon mannequin {ox + 0.5} -60 20 \{pose:"fall_flying",equipment:\{chest:\{id:"minecraft:elytra"\}\}\}`)
	wait("sees someone else glide", 5, function()
		for _, l in me.looks do if l.p == 5 and l.w and l.w.chestplate and l.w.chestplate[1] == "elytra" then return true end end
		return false
	end)
	console(`kill @e[type=mannequin]`)
	print("GLIDED")
	elseif part >= 3 then
	-- Riding. Whatever they steer, the server has to agree with every step of it
	console(`fill {ox - 8} -60 -5 {ox + 8} -45 60 air`)
	console(`fill {ox - 8} -63 -5 {ox + 8} -61 60 stone`)
	console("clear " .. mc)
	local tag = "ride" .. part
	console(`kill @e[tag={tag}]`)
	console(`kill @e[type=!player,x={ox - 9},y=-64,z=-6,dx=18,dy=60,dz=80]`)
	local met = {}
	-- Puts it there, gets on, and waits until the game knows
	local function getOn(kind: string, data: string, at: string?, steers: string?)
		for id in me.entities do met[id] = true end
		me.pitch, me.yaw = 0, 0
		console(`summon {kind} {at or `{ox + 0.5} -60 2.5`} \{NoAI:0b,Rotation:[0f,0f],Tags:["{tag}"]{data}\}`)
		local id: number? = nil
		wait("sees a " .. kind, 5, function()
			for n, e in me.entities do if e.k == kind and not met[n] and not me.gone[n] and math.abs(e.at[1] - ox) < 15 then id = n end end -- not the neighbours'
			return id
		end)
		task.wait(0.3)
		me.fixed = 0
		push(me, { "interact", id })
		wait("gets on", 4, function() return me.mount and me.mount.e == id and me.mount.by == steers end)
	end
	local papers = 0
	-- Asks the server itself whether the vehicle and its rider are where the game thinks
	local function agrees(what: string, by: number?)
		task.wait(0.6)
		local d, m = me.driven, me.mount
		local p = if d then d.position else nil
		if p then
			papers += 1
			console(string.format("execute positioned %.3f %.3f %.3f if entity @e[tag=%s,distance=..%.2f] run give %s paper", p.x, p.y, p.z, tag, by or 0.1, mc))
			wait(what .. ": the server has it in the same place", 4, function() return total("paper") >= papers end)
		end
		papers += 1
		local feet = me.state.position
		console(string.format("execute positioned %.3f %.3f %.3f if entity %s run give %s paper", feet.x, feet.y, feet.z, `@a[name="{mc}",distance=..{by or 0.1}]`, mc))
		wait(what .. ": and us on its back", 4, function() return total("paper") >= papers end)
		assert(me.fixed == 0 and m, `{what}: put back {me.fixed} times`)
	end
	local function getOff()
		local moved = me.teleports
		me.forward, me.left_, me.jump, me.sprint = 0, 0, false, false
		me.sneak = true
		wait("gets off", 4, function() return not me.mount and me.teleports > moved end)
		me.sneak = false
		task.wait(0.4)
		moved = me.teleports
		me.forward = 1
		task.wait(0.5)
		me.forward = 0
		task.wait(0.3)
		assert(me.teleports == moved, "can't walk after getting off")
		console(`kill @e[tag={tag}]`)
		console(`tp {mc} {ox + 0.5} -60 0.5 0 0`)
		wait("back at the start", 4, function() return me.teleports > moved and me.state.onGround end)
	end
	local function went(): number return (me.driven and me.driven.position.z or me.state.position.z) end
	local saddle = `,Tame:1b,equipment:\{saddle:\{id:"minecraft:saddle"\}\}`

	if part == 3 then
	getOn("horse", saddle .. `,attributes:[\{id:"minecraft:movement_speed",base:0.3\},\{id:"minecraft:jump_strength",base:0.8\}]`, nil, "horse")
	assert(math.abs(me.mount.speed - 0.3) < 1e-4 and math.abs(me.mount.jump - 0.8) < 1e-4, "knows this horse's speed and jump")
	console(`fill {ox - 8} -60 12 {ox + 8} -60 60 stone`)
	console(`fill {ox - 8} -59 20 {ox + 8} -59 20 oak_fence`)
	task.wait(1)
	me.forward = 1
	wait("gallops up a step", 4, function() return went() > 14 and me.driven.position.y == -59 end)
	task.wait(1)
	assert(went() < 20, "through the fence")
	agrees("horse")
	me.forward = 0
	me.jump = true
	task.wait(0.6)
	me.forward, me.jump = 1, false
	wait("leaps over the fence", 3, function() return went() > 22 and me.driven.ground end)
	assert(me.leaps == 1)
	me.yaw = 90
	task.wait(0.3)
	me.forward = 0
	task.wait(0.5)
	agrees("after the leap")
	push(me, { "inside" })
	wait("looks in its saddle", 4, function() return me.bag.window.kind == "mount" and has(100, "saddle") end)
	assert(me.bag.window.size == 2, me.bag.window.size)
	play(me.bag:quick(100, os.clock()))
	wait("takes it off, and can't steer any more", 4, function() return total("saddle") == 1 and me.mount and not me.mount.by end)
	close()
	getOff()
	console(`fill {ox - 8} -60 10 {ox + 8} -59 60 air`)
	console("clear " .. mc)
	papers = 0

	getOn("donkey", saddle .. ",ChestedHorse:1b", nil, "horse")
	push(me, { "inside" })
	wait("a donkey has bags", 4, function() return me.bag.window.kind == "mount" and me.bag.window.size == 17 end)
	close()
	getOff()

	console(`fill {ox - 8} -62 2 {ox + 8} -61 60 water`)
	task.wait(1)
	getOn("oak_chest_boat", "", `{ox + 0.5} -60.5 3.5`, "boat")
	me.forward = 1
	task.wait(3)
	local fast = me.driven.velocity
	assert(math.abs(fast.z - 0.4) < 0.01 and me.fixed == 0, `a boat goes 8 blocks a second, not {fast.z * 20}`)
	me.forward, me.left_ = 0, 1
	task.wait(1)
	assert(me.driven.yaw < -90, "turns left")
	me.left_ = 0
	task.wait(3)
	agrees("boat")
	assert(went() > 25 and me.driven.place == "water", went())
	push(me, { "inside" })
	wait("it has room inside", 4, function() return me.bag.window.kind == "generic_9x3" end)
	close()
	getOff()

	-- With someone else, who moves to the back for a player
	getOn("oak_boat", `,Passengers:[\{id:"minecraft:villager",Tags:["{tag}"]\}]`, `{ox + 0.5} -60.5 3.5`, "boat")
	assert(math.abs(me.mount.seat[3] - 0.2) < 1e-3, "sits in front")
	wait("sees who sits in the back", 4, function()
		for _, l in me.looks do if l.o and l.o[1] == me.mount.e and l.p == 4 and math.abs(l.o[4] + 0.4) < 1e-3 then return true end end
		return false
	end)
	agrees("together")
	getOff()

	-- As a cheater would: the server puts it back, and the game goes along
	getOn("oak_boat", "", `{ox + 0.5} -60.5 3.5`, "boat")
	local s0 = me.driven.position
	me.driven.position = { x = s0.x, y = s0.y, z = s0.z + 25 }
	wait("the server won't have it", 4, function() return me.fixed > 0 end)
	task.wait(1)
	me.fixed = 0
	assert(went() < 12, went())
	me.forward = 1
	task.wait(1)
	me.forward = 0
	task.wait(2.5)
	agrees("after being put back")
	getOff()

	getOn("nautilus", saddle .. ",Owner:[I;0,0,0,1]", `{ox + 0.5} -61.2 2.6`, "nautilus")
	me.pitch, me.forward = 0, 1
	task.wait(2)
	me.forward = 0
	task.wait(1.5)
	assert(went() > 15, went())
	agrees("nautilus")
	getOff()

	else
	getOn("camel", saddle, nil, "camel")
	while me.mount.sits == 1 do -- they sit down when they feel like it, and then take their time
		getOff()
		getOn("camel", saddle, nil, "camel")
	end
	me.forward, me.sprint = 1, true
	task.wait(1.5)
	me.jump = true
	task.wait(0.6)
	me.jump = false
	task.wait(1)
	assert(went() > 18 and me.leaps == 1, `{went()} {me.leaps}`)
	me.forward, me.sprint = 0, false
	task.wait(0.7)
	agrees("camel")
	getOff()
	getOn("camel", saddle .. ",LastPoseTick:-1L", nil, "camel")
	assert(me.mount.sits, "it's lying down")
	me.forward = 1
	wait("a camel that lies down gets up and goes", 6, function() return went() > 6 end)
	me.forward = 0
	task.wait(0.6)
	agrees("camel that lay down")
	getOff()

	getOn("happy_ghast", `,equipment:\{body:\{id:"minecraft:white_harness"\}\}`, `{ox + 0.5} -60 5`, "ghast")
	me.jump = true
	task.wait(3)
	me.jump, me.forward, me.pitch = false, 1, -10
	task.wait(4)
	me.forward, me.pitch = 0, 0
	task.wait(2.5)
	assert(me.driven.position.y > -56 and went() > 13, `{me.driven.position.y} {went()}`)
	agrees("happy ghast")
	getOff()

	console("clear " .. mc)
	papers = 0
	console(`item replace entity {mc} hotbar.1 with carrot_on_a_stick`)
	wait("has a carrot on a stick", 4, function() return has(1, "carrot_on_a_stick") end)
	push(me, { "slot", 0 })
	getOn("pig", saddle, nil, nil)
	push(me, { "slot", 1 })
	wait("steers a pig with it", 4, function() return me.driven end)
	task.wait(1)
	push(me, { "item" })
	wait("and spurs it on", 4, function() return me.mount.boost and me.driven.boosted end)
	task.wait(2)
	assert(went() > 10, went())
	agrees("pig", 0.8) -- it never stands still
	push(me, { "slot", 0 })
	wait("until it's put away", 4, function() return not me.driven end)
	getOff()

	console(`fill {ox - 1} -61 2 {ox + 1} -61 60 lava`)
	console("clear " .. mc)
	papers = 0
	console(`item replace entity {mc} hotbar.0 with warped_fungus_on_a_stick`)
	wait("has a fungus on a stick", 4, function() return has(0, "warped_fungus_on_a_stick") end)
	console(`effect give {mc} fire_resistance infinite 0 true`)
	getOn("strider", saddle, `{ox + 0.5} -60.5 3.2`, "strider")
	task.wait(2.5)
	assert(math.abs(me.driven.position.y + 60.5) < 0.05 and went() > 11, `{me.driven.position.y} {went()}`)
	agrees("strider on lava", 2) -- nor does it
	me.yaw = 90 -- onto land
	wait("walks out of the lava", 5, function() return me.driven.position.y > -60.01 end)
	getOff()
	console(`fill {ox - 1} -61 2 {ox + 1} -61 60 stone`)

	-- Things that go by themselves
	console(`fill {ox} -61 2 {ox} -61 40 redstone_block`)
	console(`fill {ox} -60 2 {ox} -60 40 powered_rail`)
	task.wait(0.5)
	getOn("minecart", "", `{ox + 0.5} -60 4.5`, nil)
	me.forward = 1
	wait("a minecart takes them along", 8, function() return went() > 20 end)
	assert(me.fixed == 0)
	getOff()
	end
	assert(me.health == 20, "got hurt somewhere: " .. me.health)
	print("RIDDEN " .. part)
	elseif part == 2 then
	-- Trading, cutting stone, banners, enchanting, a beacon, books and names
	here()
	local function hear(what: string): boolean
		for _, line in me.system do if string.find(line, what, 1, true) then return true end end
		return false
	end
	local function choice(kind: string): boolean return me.choices.id == me.bag.window.id and me.choices.kind == kind and #me.choices.list > 0 end
	console("clear " .. mc)
	console(`setblock {bx} {by} {bz} air`)
	console(`summon villager {bx + 0.5} {by} {bz + 0.5} \{NoAI:1b,VillagerData:\{profession:"minecraft:farmer",level:2,type:"minecraft:plains"\},Offers:\{Recipes:[\{buy:\{id:"minecraft:wheat",count:20\},sell:\{id:"minecraft:emerald",count:1\},maxUses:3\},\{buy:\{id:"minecraft:emerald",count:1\},buyB:\{id:"minecraft:wheat",count:1\},sell:\{id:"minecraft:bread",count:6\},maxUses:9\}]\}\}`)
	console(`give {mc} wheat 64`)
	local villager: number? = nil
	wait("sees a villager", 5, function()
		for id, e in me.entities do if e.k == "villager" and not me.gone[id] and me.looks[id] and me.looks[id].k and me.looks[id].k[1] == "plains" then villager = id end end
		return villager and total("wheat") == 64
	end)
	push(me, { "interact", villager })
	wait("who trades", 4, function() return me.bag.window.kind == "merchant" and choice("merchant") end)
	local trade = me.choices.list[2]
	assert(#me.choices.list == 2 and trade[1][1] == "emerald" and trade[2][1] == "wheat" and trade[3][1] == "bread" and trade[3][2] == 6 and trade[4] == 0 and next(me.choices.list[1][2]) == nil, serde.encode("json", me.choices))
	push(me, { "pick", me.bag.window.id, 0, 1 })
	wait("traded once", 4, function() return total("emerald") == 1 and find("emerald", 0, 35) end)
	task.wait(0.3)
	push(me, { "pick", me.bag.window.id, 0, 2 })
	wait("then as often as the wheat lasts", 4, function() return total("emerald") == 3 end)
	console(`give {mc} wheat 40`)
	wait("more wheat", 4, function() return total("wheat") >= 40 end)
	push(me, { "pick", me.bag.window.id, 0, 1 })
	wait("notices it's sold out", 4, function() return me.choices.list[1][4] == 1 and me.choices.list[2][4] == 0 end)
	close()
	console(`execute positioned {ox} -60 10 run kill @e[type=villager,distance=..20]`)
	console("clear " .. mc)
	console(`give {mc} stone 10`)
	open("stonecutter", "stonecutter")
	wait("has stone", 3, function() return total("stone") == 10 end)
	play(me.bag:quick(find("stone", 0, 35) :: number, os.clock()))
	wait("what stone can become", 4, function() return choice("stonecutter") end)
	local slab = 0
	for i, item in me.choices.list do if item[1] == "stone_slab" then slab = i end end
	push(me, { "pick", me.bag.window.id, slab - 1, 1 })
	wait("cut one", 4, function() return find("stone_slab", 0, 35) and total("stone_slab") == 2 and has(100, "stone", 9) end)
	task.wait(0.3)
	push(me, { "pick", me.bag.window.id, slab - 1, 2 })
	wait("cut the rest", 4, function() return total("stone_slab") == 20 end)
	close()
	console("clear " .. mc)
	console(`give {mc} white_banner 2`)
	console(`give {mc} red_dye 2`)
	open("loom", "loom")
	wait("has a banner and dye", 3, function() return total("white_banner") == 2 and total("red_dye") == 2 end)
	play(me.bag:quick(find("white_banner", 0, 35) :: number, os.clock()))
	play(me.bag:quick(find("red_dye", 0, 35) :: number, os.clock()))
	wait("patterns to choose from", 4, function() return choice("loom") and #me.choices.list > 20 end)
	push(me, { "pick", me.bag.window.id, 3, 1 })
	wait("made a banner", 4, function() return find("white_banner", 0, 35) and has(100, "white_banner", 1) end)
	close()
	console("clear " .. mc)
	console(`experience set {mc} 30 levels`)
	console(`give {mc} iron_sword`)
	console(`give {mc} lapis_lazuli 9`)
	open("enchanting_table", "enchantment")
	wait("thirty levels", 3, function() return me.level == 30 and total("lapis_lazuli") == 9 end)
	play(me.bag:quick(find("iron_sword", 0, 35) :: number, os.clock()))
	play(me.bag:quick(find("lapis_lazuli", 0, 35) :: number, os.clock()))
	wait("enchantments on offer", 4, function() return choice("enchantment") and me.choices.list[1][1] > 0 end)
	local offered = me.choices.list[1]
	assert(offered[2] ~= "" and offered[3] >= 1, "says what one of them is")
	push(me, { "pick", me.bag.window.id, 0, 0 })
	wait("enchanted: " .. offered[2], 4, function() return has(100, "iron_sword") and me.bag.items[100][5].e and me.level == 29 end)
	play(me.bag:quick(100, os.clock()))
	close()
	open("anvil", "anvil")
	play(me.bag:quick(find("iron_sword", 0, 35) :: number, os.clock()))
	wait("the sword is on the anvil", 4, function() return has(100, "iron_sword") end)
	push(me, { "name", me.bag.window.id, "Biter" })
	wait("gets a name", 4, function() return has(102, "iron_sword") and me.bag.items[102][5].n == "Biter" and (me.bag.values[1] or 0) > 0 end)
	play(me.bag:quick(102, os.clock()))
	wait("for a few levels", 4, function()
		local slot = find("iron_sword", 0, 35)
		return slot and me.bag.items[slot][5].n == "Biter" and me.level < 29
	end)
	close()
	console("clear " .. mc)
	console(`fill {bx - 1} {by - 1} {bz - 1} {bx + 1} {by - 1} {bz + 1} iron_block`)
	console(`give {mc} iron_ingot 2`)
	open("beacon", "beacon")
	wait("a beacon with one level", 8, function() return (me.bag.values[1] or 0) == 1 and total("iron_ingot") == 2 end)
	push(me, { "carry", me.bag.window.id, find("iron_ingot", 0, 35) :: number, 100, 2 })
	wait("paid", 4, function() return has(100, "iron_ingot", 1) end)
	push(me, { "power", me.bag.window.id, 1, 0 })
	wait("makes us faster", 8, function() return me.pace and math.abs(me.pace.speed - 0.12) < 0.001 end)
	close()
	console(`fill {bx - 1} {by - 1} {bz - 1} {bx + 1} {by - 1} {bz + 1} grass_block`)
	console("clear " .. mc)
	open(`lectern[has_book=true]\{Page:0,Book:\{id:"minecraft:written_book",count:1,components:\{"minecraft:written_book_content":\{title:"Old mine",author:"Al",pages:["Page one","Page two"]\}\}\}\}`, "lectern")
	wait("a book to read", 4, function() return me.book and me.book.text == "Page one" and me.book.of == 2 and me.book.title == "Old mine" end)
	push(me, { "page", me.bag.window.id, 1 })
	wait("turned the page", 4, function() return me.book.text == "Page two" and me.book.page == 1 end)
	push(me, { "pick", me.bag.window.id, 0, 0 })
	wait("took it", 4, function() return find("written_book", 0, 35) end)
	close()
	console(`setblock {bx} {by} {bz} air`)
	local at2 = find("written_book", 0, 35) :: number
	if at2 ~= 0 then push(me, { "carry", 0, at2, 0, 0 }) end
	push(me, { "slot", 0 })
	wait("holds it", 4, function() return has(0, "written_book") end)
	me.book = nil
	push(me, { "item" })
	wait("and reads it", 4, function() return me.book and me.book.id == 0 and me.book.text == "Page one" end)
	push(me, { "page", 0, 1 })
	wait("to the end", 4, function() return me.book.text == "Page two" end)
	close()

	-- Creative
	assert(not me.able.creative and (joinedCreative or next(me.stock) == nil), "no list of items in survival")
	console("gamemode creative " .. mc)
	wait("creative, with every item", 5, function() return me.able.creative and me.able.may and me.stock.gold_block and me.stock.cooked_beef end)
	local kinds = 0
	for _ in me.stock do kinds += 1 end
	assert(kinds > 1300 and not me.stock.command_block, `{kinds} items`)
	assert(me.world:look(me.stock.gold_block[3]).name == "gold_block", "and what they look like as blocks")
	play(me.bag:delete(0, os.clock()))
	play(me.bag:create(me.stock.gold_block, 64, os.clock()))
	wait("took gold blocks", 4, function() return has(0, "gold_block", 64) end)
	console(`execute if items entity {mc} hotbar.0 gold_block run give {mc} paper`)
	wait("Minecraft agrees", 4, function() return total("paper") == 1 end)
	console(`setblock {bx} {by - 1} {bz} grass_block`) -- what stood on it may have turned it to dirt
	wait("grass", 4, function() return me.world:look(me.world:get(bx, by - 1, bz) or 0).name == "grass_block" end)
	push(me, { "copy", bx, by - 1, bz })
	wait("copied the ground", 4, function() return total("grass_block") == 1 end)
	local teleports = me.teleports
	local ground = me.state.position.y
	push(me, { "fly", 1 })
	me.flying, me.jump = true, true
	task.wait(1)
	me.jump, me.forward, me.yaw, me.sprint = false, 1, 90, true
	task.wait(1.5)
	me.forward, me.sprint = 0, false
	task.wait(0.7)
	print(string.format("flew to %.1f above the ground, corrected %d times", me.state.position.y - ground, me.teleports - teleports))
	assert(me.teleports == teleports and me.state.position.y > ground + 4, "the server disagreed with our flying")
	push(me, { "fly", 0 })
	me.flying = false
	console("gamemode survival " .. mc)
	wait("and back to survival", 5, function() return not me.able.creative and not me.able.may end)

	-- What things look and sound like
	console(`tp {mc} {ox + 0.5} -60 0.5 0 0`)
	task.wait(0.6)
	console(`execute positioned {ox} -60 10 run kill @e[type=sheep,distance=..20]`)
	console(`summon sheep {ox + 3.5} -60 3.5 \{NoAI:1b,Age:-20000,Color:14b\}`)
	console(`summon armor_stand {ox - 2.5} -60 3.5 \{Invisible:1b,CustomNameVisible:1b,CustomName:"Shop"\}`)
	console(`summon item {ox + 0.5} -59.5 4.5 \{Item:\{id:"minecraft:diamond",count:3\},PickupDelay:32767\}`)
	console(`summon villager {ox + 2.5} -60 5.5 \{NoAI:1b,equipment:\{head:\{id:"minecraft:iron_helmet",count:1\},mainhand:\{id:"minecraft:iron_sword",count:1\}\}\}`)
	local function looks(kind: string, test: (any) -> any): () -> any
		return function()
			for id, e in me.entities do if e.k == kind and not me.gone[id] and me.looks[id] and test(me.looks[id]) then return id end end
			return nil
		end
	end
	wait("a red lamb", 5, looks("sheep", function(l) return l.b == 1 and l.c == 14 and l.s == 0.5 end))
	wait("a floating name", 5, looks("armor_stand", function(l) return l.h == 1 and l.v == 1 and l.n == "Shop" end))
	wait("diamonds on the ground", 5, looks("item", function(l) return l.i and l.i[1] == "diamond" end))
	-- Which kind they are: the words Minecraft's own textures go by
	local kinds: { { any } } = {
		{ "cow", 'variant:"minecraft:warm"', "warm" }, { "pig", 'variant:"minecraft:cold"', "cold" }, { "horse", "Variant:770", "chestnut/whitedots" }, { "axolotl", "Variant:3", "cyan" },
		{ "wolf", 'variant:"minecraft:ashen",Owner:[I;1,2,3,4],CollarColor:11b', "ashen/tame", function(l) return l.c == 11 end }, { "cat", 'variant:"minecraft:calico"', "calico", function(l) return l.c == nil end },
		{ "villager", 'VillagerData:{profession:"minecraft:farmer",level:3,type:"minecraft:desert"}', "desert/farmer/gold" }, { "tropical_fish", "Variant:184615425", "b/3/1/11" },
		{ "fox", 'Type:"snow",Sitting:1b', "snow", function(l) return l.p == 4 end }, { "parrot", "Variant:2", "green" }, { "rabbit", "RabbitType:3", "white_splotched" }, { "llama", "Variant:3", "gray" },
		{ "mooshroom", 'Type:"brown"', "brown" }, { "panda", 'MainGene:"brown",HiddenGene:"brown"', "brown" }, { "frog", 'variant:"minecraft:cold"', "cold" },
		{ "copper_golem", 'weather_state:"oxidized",next_weather_age:-2L', "oxidized" }, { "bee", "HasNectar:1b", "/nectar" }, { "pufferfish", "PuffState:2", "2" }, { "salmon", 'type:"large"', "large" },
	}
	for i, k in kinds do console(`summon {k[1]} {ox - 3.5 + i % 5} -60 {6.5 + i // 5} \{NoAI:1b,Silent:1b,Tags:["kinds"],{k[2]}\}`) end
	for _, k in kinds do
		wait(`a {k[1]} of its kind`, 5, looks(k[1], function(l) return l.k and table.concat(l.k, "/") == k[3] and (not k[4] or k[4](l)) end))
	end
	local first = looks("villager", function(l) return l.k and l.k[1] == "desert" end)() :: any
	console("kill @e[tag=kinds]")
	wait("and they're gone again", 5, function() return me.gone[first] end)
	local dressed = looks("villager", function(l) return l.w and l.w.helmet and l.w.helmet[1] == "iron_helmet" and l.w.main_hand and l.w.main_hand[1] == "iron_sword" end)
	wait("what a villager wears and holds", 5, dressed)
	local dresser = dressed()
	console(`execute positioned {ox} -60 10 run damage @e[type=villager,limit=1,distance=..20] 1`)
	wait("someone gets hurt", 5, function() return me.acts[dresser] == 2 end)
	console(`execute positioned {ox} -60 10 run kill @e[type=villager,distance=..20]`)
	wait("and dies", 5, function() return me.acts[dresser] == 3 and me.sounds["entity.villager.death"] ~= nil end)
	console(`playsound minecraft:block.bell.use block @a {ox} -60 0`)
	wait("a bell", 4, function() return me.sounds["block.bell.use"] ~= nil end)
	console(`title {mc} title "Welcome"`)
	console(`title {mc} actionbar "Day 3"`)
	wait("a title, and a line above the quick bar", 4, function() return me.title and me.title.title == "Welcome" and me.bar == "Day 3" end)
	console(`execute positioned {ox} -60 0 run kill @e[type=!player,distance=..20]`)

	-- Talking
	assert(me.phrases and #me.phrases == 16 and me.typed ~= nil, "has the phrases")
	push(me, { "phrase", table.find(me.phrases, "Follow me") :: number - 1 })
	console("say Restart at noon")
	wait("the server's own messages", 4, function() return hear("Restart at noon") end)
	assert(me.commands and table.find(me.commands, "help") and not table.find(me.commands, "msg"), `knows the commands, but not those that talk: {table.concat(me.commands or {}, " ")}`)
	table.insert(me.inputs, { "command", "help" }) -- the Roblox server sends these itself, so the game's check refuses them
	wait("a command answers", 4, function() return hear("Help: Index") end)
	me.note = nil
	table.insert(me.inputs, { "command", "minecraft:msg JavaWatcher secret message" })
	table.insert(me.inputs, { "command", "me secret message" })
	wait("but not one that talks", 4, function() return me.note end)
	print("BLOCKED")
	if process.env.FARLANDS_TEST_MENU then
		console("testmenu JavaWatcher Thanks!")
		wait("hears a phrase from Minecraft", 4, function() return #me.said >= 1 and me.said[#me.said].from == "JavaWatcher" and me.phrases[me.said[#me.said].k] == "Thanks!" end)
		local function theirs(): number -- lines about them; others come and go meanwhile
			local n = #me.said
			for _, line in me.system do if string.find(line, "JavaWatcher", 1, true) then n += 1 end end
			return n
		end
		local had = theirs()
		console("testmenu JavaWatcher meet me at the old oak")
		if me.typed then
			wait("hears what a Java player types", 4, function() return #me.heard == 1 and me.heard[1].from == "JavaWatcher" and me.heard[1].text == "meet me at the old oak" end)
		end
		task.wait(1.5)
		assert(not hear("old oak") and theirs() == had and (me.typed or #me.heard == 0), "a Java player's own words reached Roblox another way")
	end
	-- What's typed in Roblox's chat. The Roblox server sends it, so the game's check refuses it too
	local function own(): number -- lines about them; others come and go meanwhile
		local n = #me.heard + #me.said
		for _, line in me.system do if string.find(line, me.name, 1, true) or string.find(line, "castle") or string.find(line, "Thanks") or string.find(line, "secret") then n += 1 end end
		return n
	end
	local heard = own()
	table.insert(me.inputs, { "chat", if me.typed then "shall we build a castle" else "secret message" })
	table.insert(me.inputs, { "chat", "Thanks!" })
	table.insert(me.inputs, { "chat", "/say secret message" })
	task.wait(1.5)
	assert(own() == heard, "a Roblox player heard themselves twice")
	print(if me.typed then "BRIDGED" else "NOT BRIDGED")

	else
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
	wait("got something to eat", 5, function() return has(1, "golden_apple", 2) and me.bag.items[1][4] % 2 == 1 end)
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

	here()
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
	wait("got hurt", 5, function() return me.health >= 14 and me.health < 20 end) -- it starts to grow back at once
	console("kill " .. mc)
	wait("died", 5, function() return me.health == 0 end)
	wait("in plain English", 3, function()
		for _, line in me.system do if string.find(line, "RobloxTester1 was killed", 1, true) then return true end end
		return false
	end)
	push(me, { "respawn" })
	wait("respawned", 5, function() return me.health == 20 and me.state.onGround end)
	end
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
print(`DONE {part}`)
process.exit(0)
