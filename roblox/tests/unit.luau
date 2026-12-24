-- lune run roblox/tests/unit
local Aim = require("../src/shared/Aim")
local Bridge = require("../src/shared/Bridge")
local Inputs = require("../src/shared/Inputs")
local Mesher = require("../src/shared/Mesher")
local Physics = require("../src/shared/Physics")
local Replicator = require("../src/shared/Replicator")
local World = require("../src/shared/World")

local passed = 0
local function check(name: string, ok: any, detail: any?)
	if not ok then error(`FAILED: {name}{if detail ~= nil then ` ({detail})` else ""}`, 0) end
	passed += 1
end
local function near(a: number, b: number, by: number?): boolean
	return math.abs(a - b) <= (by or 1e-6)
end

-- 1 stone, 2 slab, 3 fence, 4 water, 5 flower, 6 glass
local LOOKS = {
	["0"] = { n = "air", air = 1 },
	["1"] = { n = "stone", c = 7368816, o = 1, b = 1 },
	["2"] = { n = "stone_slab", c = 7368816, b = { 0, 0, 0, 16, 8, 16 } },
	["3"] = { n = "oak_fence", c = 9402184, b = { 6, 0, 6, 10, 24, 10 }, s = { 6, 0, 6, 10, 16, 10 } },
	["4"] = { n = "water", c = 4210943, f = "water", r = 1, b = 0 },
	["5"] = { n = "poppy", c = 31744, b = 0, s = { 5, 0, 5, 11, 10, 11 } },
	["6"] = { n = "glass", c = 0, b = 1 },
}
-- 256 stone (one layer), then 3840 air, in the plugin's own format
local FLOOR = { y = 0, p = { 1, 0 }, d = "gAIAgB4B" }
local function flat(): any
	local w = World.new()
	w:addLooks(LOOKS)
	for x = -1, 1 do
		for z = -1, 1 do
			w:addChunk(x, z, { FLOOR })
		end
	end
	return w
end
local still = { forward = 0, left = 0, yaw = 0, jump = false, sneak = false, sprint = false }
local function input(change: any): any
	local i: any = table.clone(still)
	for k, v in change do i[k] = v end
	return i
end
local function run(w: any, s: any, i: any, ticks: number): any
	for _ = 1, ticks do s = Physics.step(s, i, w) end
	return s
end

-- World
local w = flat()
check("floor", w:get(5, 0, 5) == 1 and w:get(-16, 0, -1) == 1)
check("air above, and in missing sections", w:get(5, 1, 5) == 0 and w:get(5, 100, 5) == 0 and w:get(5, -5, 5) == 0)
check("unknown chunk", w:get(100, 0, 0) == nil)
w:set(-1, 20, -1, 2)
check("set makes a section", w:get(-1, 20, -1) == 2 and w:get(-2, 20, -1) == 0)
w:guess(3, 0, 3, 0, 10)
w:guess(3, 0, 3, 6, 10)
check("guess shows", w:get(3, 0, 3) == 6)
check("guess not expired yet", #w:expire(9) == 0 and w:get(3, 0, 3) == 6)
check("guess undone to the real block", #w:expire(10) == 1 and w:get(3, 0, 3) == 1)
w:guess(3, 0, 3, 0, 10)
w:set(3, 0, 3, 0)
check("a confirmed guess stays", #w:expire(99) == 0 and w:get(3, 0, 3) == 0)

-- Physics, against Minecraft's known numbers
w = flat()
local s = run(w, Physics.start({ x = 0.5, y = 3, z = 0.5 }), still, 40)
check("lands on the floor", s.onGround and near(s.position.y, 1), s.position.y)
local a = run(w, s, input({ forward = 1 }), 40)
local b = Physics.step(a, input({ forward = 1 }), w)
check("walks 4.317 blocks a second", near((b.position.z - a.position.z) * 20, 4.317, 0.01), (b.position.z - a.position.z) * 20)
a = run(w, s, input({ forward = 1, sprint = true }), 40)
b = Physics.step(a, input({ forward = 1, sprint = true }), w)
check("sprints 5.612 blocks a second", near((b.position.z - a.position.z) * 20, 5.612, 0.01), (b.position.z - a.position.z) * 20)
check("yaw 90 faces -x", run(w, s, input({ forward = 1, yaw = 90 }), 10).position.x < 0)
check("left of +z is +x", run(w, s, input({ left = 1 }), 10).position.x > 1)
local top, j = 0, s
for _ = 1, 12 do
	j = Physics.step(j, input({ jump = true }), w)
	top = math.max(top, j.position.y)
end
check("jumps 1.2522 blocks", near(top - 1, 1.2522, 0.001), top - 1)
w:set(0, 1, 3, 1)
a = run(w, s, input({ forward = 1 }), 40)
check("a wall stops you 0.3 away", near(a.position.z, 2.7) and a.blocked, a.position.z)
w:set(0, 1, 3, 2)
check("walks up a slab", run(w, s, input({ forward = 1 }), 14).position.y == 1.5)
w:set(0, 1, 3, 3)
a = run(w, s, input({ forward = 1, jump = true }), 60)
check("can't jump a fence", a.position.z < 3.375, a.position.z)
w = flat()
for z = 3, 15 do w:set(0, 0, z, 0) w:set(1, 0, z, 0) w:set(-1, 0, z, 0) end
a = run(w, s, input({ forward = 1, sneak = true }), 200)
check("sneaking stops at an edge", near(a.position.y, 1) and a.position.z > 3 and a.position.z <= 3.3, a.position.z)
check("not sneaking falls off", run(w, s, input({ forward = 1 }), 60).position.y < 0)
a = Physics.start({ x = 500, y = 5, z = 500 })
check("holds still where the ground isn't loaded", Physics.step(a, still, w).position.y == 5)

-- Aim
w = flat()
local hit = Aim.find(w, { 0.5, 2.62, 0.5 }, { 0, -1, 0 }, 4.5) :: any
check("looking down", hit.y == 0 and hit.face == 1 and near(hit.distance, 1.62))
w:set(0, 2, 4, 1)
hit = Aim.find(w, { 0.5, 2.62, 0.5 }, { 0, 0, 1 }, 4.5) :: any
check("looking +z hits the north face", hit.z == 4 and hit.face == 2 and near(hit.at[2], 0.62))
hit = Aim.find(w, { 0.5, 2.62, 7.5 }, { 0, 0, -1 }, 4.5) :: any
check("looking -z hits the south face", hit.z == 4 and hit.face == 3)
check("out of reach", Aim.find(w, { 0.5, 2.62, -4.5 }, { 0, 0, 1 }, 4.5) == nil)
w:set(0, 2, 2, 4)
check("aims through water", (Aim.find(w, { 0.5, 2.62, 0.5 }, { 0, 0, 1 }, 4.5) :: any).z == 4)

-- Mesher: every visible block covered once, nothing else
w = flat()
for i, p in { { 2, 1, 2, 1 }, { 3, 1, 2, 1 }, { 2, 2, 2, 1 }, { 8, 1, 8, 2 }, { 9, 1, 9, 5 } } do
	w:set(p[1], p[2], p[3], p[4])
end
local pieces = Mesher.build(w, 0, 0, 0)
local volume, covered = 0, {}
for _, p in pieces do
	if p[8] == 0 and p[7] == 7368816 and p[5] % 1 == 0 and p[2] % 1 == 0 then
		for y = p[2], p[5] - 1 do for z = p[3], p[6] - 1 do for x = p[1], p[4] - 1 do
			local at = `{x},{y},{z}`
			check("no overlap", not covered[at], at)
			covered[at] = true
			check("only real blocks", w:get(x, y, z) == 1, at)
			volume += 1
		end end end
	end
end
check("the floor and three blocks", volume == 259, volume)
check("few boxes", #pieces <= 5, #pieces)

w = flat()
for x = 0, 15 do for z = 0, 15 do w:set(x, 5, z, 4) end end
pieces = Mesher.build(w, 0, 0, 0)
check("a lake is one piece", #pieces == 2, #pieces)
w = flat()
for x = 0, 15 do for z = 0, 15 do w:set(x, 70, z, 1) w:set(x, 100, z, 6) end end
check("finds the ground under glass", w:floor(0, 0) == 4 and w:floor(1, 0) == 0, w:floor(0, 0))
check("caves are skipped from the surface", not Mesher.wanted(w, 0, 0, 0, 0, 5, 0) and Mesher.wanted(w, 0, 3, 0, 0, 5, 0))
check("caves are drawn from inside", Mesher.wanted(w, 0, 0, 0, 0, 1, 0))
w:set(3, 70, 3, 0)
check("a hole in the ground is noticed", w:floor(0, 0) == 0)

-- Inputs
check("good move", Inputs.check({ "move", 1.5, 2, 3, 90, 0, 1 }))
for _, bad in { { "move", 0 / 0, 2, 3, 90, 0, 1 }, { "move", 1, 2, 3, 90, 0, 16 }, { "op", 1 }, { "dig", 1, 2, 3, 6 }, { "dig", 1.5, 2, 3, 1 }, { "slot", 9 }, { "slot" }, "move", {}, { "move", 1, 2, 3, 4, 5, 6, 7 }, { "move", math.huge, 0, 0, 0, 0, 0 }, { "use", 1, 2, 3, 1, {}, 0, 0 } } :: { any } do
	check("refused", Inputs.check(bad) == nil)
end

local queue: { any } = { { "teleported", 1 } }
for i = 1, 200 do table.insert(queue, { "move", i, 0, 0, 0, 0, 0 }) end
local taken = Inputs.take(queue)
check("a long queue keeps the newest steps and everything else", #taken == 60 and taken[1][1] == "teleported" and taken[60][2] == 200 and #queue == 0, #taken)

-- Bridge: a lost answer is retried with the same batch
local bodies, reply = {}, { true, 200, "" } :: { any }
local bridge = Bridge.new(function(body)
	table.insert(bodies, body)
	return reply[1], reply[2], reply[3]
end, function(v) return `{v.batch}:{v.ack}` end, function() return { seq = 7, events = { "e" } } end)
check("events come back", #bridge:sync({}, 0) == 1)
reply[1] = false
check("nothing on failure", #bridge:sync({}, 1) == 0 and not bridge:ready())
check("waits before retrying", #bridge:sync({}, 1.1) == 0 and #bodies == 2)
reply[1] = true
bridge:sync({}, 3)
check("same batch again", bodies[2] == "2:7" and bodies[3] == "2:7" and bridge:ready())

-- Replicator
local log = {}
local r = Replicator.new(function(player, kind, payload) table.insert(log, { player, kind, payload }) end, 2)
local function kinds(player: string): string
	local out = {}
	for _, l in log do if l[1] == player then table.insert(out, l[2]) end end
	table.clear(log)
	return table.concat(out, " ")
end
r:event({ t = "states", s = LOOKS })
for x = 0, 6 do r:event({ t = "chunk", w = "a", x = x, z = 0, s = { FLOOR } }) end
r:event({ t = "world", p = "1", w = "a", e = 1 })
r:event({ t = "teleport", p = "1", id = 1, at = { 8, 1, 8, 0, 0 } })
r:step("1", 10)
check("descriptions first, then only near chunks", kinds("1") == "world teleport states chunk chunk chunk")
r:event({ t = "block", w = "a", b = { 1, 1, 1, 1 } })
r:event({ t = "block", w = "a", b = { 100, 1, 1, 1 } })
check("only changes in chunks they have", kinds("1") == "block")
r:event({ t = "world", p = "2", w = "a", e = 2 })
r:event({ t = "teleport", p = "2", id = 1, at = { 8, 1, 8, 0, 0 } })
r:step("2", 1)
check("a late joiner gets earlier changes", log[#log][2] == "chunk" and #log[#log][3].changes == 1)
kinds("2")
r:moved("1", 80, 8)
r:step("1", 10)
check("walking loads ahead and drops behind", kinds("1") == "unload unload chunk chunk chunk chunk", "order")
r:event({ t = "world", p = "3", w = "b", e = 3 })
kinds("3")
r:event({ t = "spawn", w = "a", e = 9, k = "cow", at = { 0, 0, 0, 0, 0 } })
check("other worlds don't see it", kinds("3") == "")

print(`{passed} checks passed`)
