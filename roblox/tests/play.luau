-- lune run roblox/tests/play <url> <secret> <first user id> <players> <seconds>
-- Plays the game with its real code (everything except drawing and buttons) against a real server.
local net = require("@lune/net")
local process = require("@lune/process")
local serde = require("@lune/serde")
local task = require("@lune/task")
local Aim = require("../src/shared/Aim")
local Bridge = require("../src/shared/Bridge")
local Inputs = require("../src/shared/Inputs")
local Physics = require("../src/shared/Physics")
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

type Client = any
local clients: { [string]: Client } = {}
local replicator = Replicator.new(function(id, kind, payload)
	local c = clients[id]
	if not c then return end
	if kind == "states" then c.world:addLooks(payload)
	elseif kind == "chunk" then
		c.world:addChunk(payload.x, payload.z, payload.s)
		for _, b in payload.changes do c.world:set(b[1], b[2], b[3], b[4]) end
		c.chunks += 1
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
	elseif kind == "hotbar" then c.hotbar = payload.items
	elseif kind == "health" then c.health = payload.health
	elseif kind == "push" and c.state then c.state.velocity = { x = payload.v[1], y = payload.v[2], z = payload.v[3] }
	elseif kind == "spawn" then c.entities[payload.e] = payload
	elseif kind == "left" then print("LEFT", id, payload.reason) c.left = payload.reason
	end
end, 4)

for i = 1, count do
	local id = tostring(first + i - 1)
	clients[id] = {
		id = id, name = if count == 1 then "RobloxTester1" else "T" .. id, world = World.new(), inputs = {}, chunks = 0, teleports = 0, entities = {},
		yaw = 0, pitch = 0, forward = 0, jump = false, sprint = false, hotbar = {},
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
				replicator:moved(c.id, p.x, p.z)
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
if process.args[6] then -- "view <file>": how much there is to draw, and the shapes themselves
	wait("the whole view arrived", 40, function() return me.chunks >= 81 and me.state.position end)
	local Mesher = require("../src/shared/Mesher")
	local all, blocks, longest, sections, t = {}, 0, 0, 0, os.clock()
	for _, chunk in me.world.chunks do
		for sy, section in chunk.sections do
			local p = me.state.position
			if not Mesher.wanted(me.world, chunk.x, sy, chunk.z, p.x // 16, p.y // 16, p.z // 16) then continue end
			local one = os.clock()
			local pieces = Mesher.build(me.world, chunk.x, sy, chunk.z)
			longest = math.max(longest, os.clock() - one)
			sections += 1
			for _, p in pieces do
				table.insert(all, { chunk.x * 16 + p[1], sy * 16 + p[2], chunk.z * 16 + p[3], chunk.x * 16 + p[4], sy * 16 + p[5], chunk.z * 16 + p[6], p[7], p[8] })
			end
		end
	end
	print(string.format("VIEW chunks=%d sections=%d parts=%d mesh=%.0fms worst section=%.1fms KB received=%.0f", me.chunks, sections, #all, (os.clock() - t) * 1000, longest * 1000, bytesIn / 1024))
	require("@lune/fs").writeFile(process.args[6], serde.encode("json", { at = me.state.position, pieces = all }))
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
	local moved = me.teleports
	console("clear " .. mc)
	console("kill @e[type=cow]")
	console("fill -5 -60 -5 5 -50 40 air")
	console("fill -5 -63 -5 5 -62 40 dirt")
	console("fill -5 -61 -5 5 -61 40 grass_block")
	console(`tp {mc} 0.5 -60 0.5 0 0`)
	console(`give {mc} stone 64`)
	wait("moved to the start by the server", 10, function() return me.teleports > moved and me.state.onGround end)
	wait("got the stone the test gave us", 10, function() return me.hotbar[1] and me.hotbar[1][1] == "stone" end)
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
	wait("one stone fewer in the hotbar", 3, function() return me.hotbar[1][2] == 63 end)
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
	print(string.format("LOAD players=%d requests/s=%.1f KB/s=%.0f slowest=%.0fms kicked=%d corrections=%d", count, requests / took, bytesIn / 1024 / took, slowest * 1000, gone, fixed))
end
running = false
task.wait(0.2)
bridge.waitUntil, bridge.retry = 0, nil
bridge:sync({}, os.clock())
print("DONE")
process.exit(0)
