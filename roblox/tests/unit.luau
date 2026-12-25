-- lune run roblox/tests/unit
local Aim = require("../src/shared/Aim")
local Art = require("../src/shared/Art")
local Bag = require("../src/shared/Bag")
local Bridge = require("../src/shared/Bridge")
local Hands = require("../src/shared/Hands")
local Inputs = require("../src/shared/Inputs")
local Icons = require("../src/shared/Icons")
local Inflate = require("../src/shared/Inflate")
local Mesher = require("../src/shared/Mesher")
local Mobs = require("../src/shared/Mobs")
local Models = require("../src/shared/Models")
local Puffs = require("../src/shared/Puffs")
local Physics = require("../src/shared/Physics")
local Pixels = require("../src/shared/Pixels")
local Quality = require("../src/shared/Quality")
local Recipes = require("../src/shared/Recipes")
local Replicator = require("../src/shared/Replicator")
local Ride = require("../src/shared/Ride")
local Touch = require("../src/shared/Touch")
local Words = require("../src/shared/Words")
local Spans = require("../src/shared/Spans")
local World = require("../src/shared/World")

local serde = require("@lune/serde")
local toys = require("./toys") :: any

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

-- Flying, climbing, effects
local air = flat()
air:addLooks({ ["7"] = { n = "ladder", c = 0, b = { 0, 0, 0, 3, 16, 16 } }, ["8"] = { n = "cobweb", c = 0, b = 0 }, ["9"] = { n = "soul_sand", c = 0, sp = 0.4, o = 1, b = 1 } })
local PACE = { speed = 0.1, fly = 0.05 }
local function go(from: any, change: any, ticks: number, pace: any?): any
	local s = from
	for _ = 1, ticks do s = Physics.step(s, input(change), air, pace or PACE) end
	return s
end
local up = Physics.start({ x = 8.5, y = 1, z = 8.5 })
local flown = go(up, { flying = true, jump = true }, 40)
check("flies up at 7.5 blocks a second", near(flown.position.y - go(up, { flying = true, jump = true }, 20).position.y, 7.5, 0.1), flown.position.y)
local hanging = go(flown, { flying = true }, 40)
check("and hangs there", near(go(hanging, { flying = true }, 40).position.y, hanging.position.y, 0.001))
hanging = go(go(Physics.start({ x = 2.5, y = 1, z = -14.5 }), { flying = true, jump = true }, 40), { flying = true }, 40)
local ahead = go(hanging, { flying = true, forward = 1 }, 60)
local further = go(ahead, { flying = true, forward = 1 }, 5)
check("10.9 blocks a second forward", near((further.position.z - ahead.position.z) * 4, 10.9, 0.15), (further.position.z - ahead.position.z) * 4)
check("twice that when sprinting", (go(hanging, { flying = true, forward = 1, sprint = true }, 20).position.z - hanging.position.z) > (go(hanging, { flying = true, forward = 1 }, 20).position.z - hanging.position.z) * 1.9)
check("lands", go(flown, { flying = true, sneak = true }, 60).onGround)
check("falls when it stops flying", go(hanging, {}, 60).position.y < hanging.position.y - 5)
for y = 1, 8 do air:set(8, y, 8, 7) end
local foot = Physics.start({ x = 8.6, y = 1, z = 8.5 })
local climbed = go(foot, { jump = true }, 40)
check("climbs a ladder", near(climbed.position.y - go(foot, { jump = true }, 20).position.y, 2.35, 0.1), climbed.position.y)
check("sneaking holds on", near(go(go(climbed, { sneak = true }, 5), { sneak = true }, 40).position.y, go(climbed, { sneak = true }, 5).position.y, 0.01))
local slid = go(climbed, {}, 20)
check("lets go slowly", climbed.position.y - slid.position.y < 3.2 and climbed.position.y - slid.position.y > 1, climbed.position.y - slid.position.y)
local open = Physics.start({ x = 2.5, y = 1, z = 2.5 })
local function top(pace: any): number
	local s, best = open, 0
	for _ = 1, 30 do
		s = Physics.step(s, input({ jump = true }), air, pace)
		best = math.max(best, s.position.y - 1)
	end
	return best
end
check("jump boost jumps higher", near(top(PACE), 1.25, 0.01) and near(top({ speed = 0.1, fly = 0.05, jump_boost = 2 }), 2.52, 0.05), top({ speed = 0.1, fly = 0.05, jump_boost = 2 }))
check("speed walks faster", (go(open, { forward = 1 }, 40, { speed = 0.14, fly = 0.05 }).position.z - 2.5) > (go(open, { forward = 1 }, 40).position.z - 2.5) * 1.3)
check("levitation lifts", go(open, {}, 100, { speed = 0.1, fly = 0.05, levitation = 1 }).position.y > 4)
local dropped = Physics.start({ x = 2.5, y = 40, z = 2.5 })
check("slow falling", go(dropped, {}, 40, { speed = 0.1, fly = 0.05, slow_falling = 1 }).position.y > 32 and go(dropped, {}, 40).position.y < 10, go(dropped, {}, 40, { speed = 0.1, fly = 0.05, slow_falling = 1 }).position.y)
air:set(2, 1, 5, 8)
check("a cobweb holds", (go(Physics.start({ x = 2.5, y = 1, z = 5.5 }), { forward = 1 }, 20).position.z - 5.5) < 0.6)

-- Gliding. The places are worked out separately from Minecraft's formulas
do
	local WINGS = { speed = 0.1, fly = 0.05, glider = 1 }
	local PULLED = { speed = 0.1, fly = 0.05, glider = 1, rockets = 1 }
	local high = Physics.start({ x = 2.5, y = 200, z = 2.5 })
	local air = World.new()
	air:addLooks(LOOKS)
	for x = -2, 4 do for z = -2, 20 do air:addChunk(x, z, { FLOOR }) end end
	local function fly(from: any, change: any, ticks: number, pace: any?): any
		for _ = 1, ticks do from = Physics.step(from, input(change), air, pace or WINGS) end
		return from
	end
	local off = fly(high, { jump = true }, 1)
	check("jumping in the air spreads the wings", off.gliding and off.opened and off.tall == 0.6 and near(Physics.eye(off), 0.4))
	check("once", not fly(off, { jump = true }, 1).opened)
	check("not without an elytra", not fly(high, { jump = true }, 1, PACE).gliding)
	check("not while levitating", not fly(high, { jump = true }, 1, { speed = 0.1, fly = 0.05, glider = 1, levitation = 1 }).gliding)
	check("not while still holding the button from before", not fly(fly(high, { jump = true }, 1, PACE), { jump = true }, 5).gliding)
	check("not by jumping off the ground", not go(s, { jump = true }, 8, WINGS).gliding)
	local g = fly(high, { jump = true }, 200)
	check("glides", near(g.position.y - 200, -28.780919276083836, 1e-6) and near(g.position.z - 2.5, 162.75342286445786, 1e-6) and g.position.x == 2.5, `{g.position.y} {g.position.z}`)
	g = fly(fly(high, { jump = true, pitch = 40 }, 40), { yaw = 30, pitch = -30 }, 40)
	check("dives, then climbs in a turn", near(g.position.x - 2.5, -8.474196798717461, 1e-6) and near(g.position.y - 200, -17.980815637168263, 1e-6) and near(g.position.z - 2.5, 33.61014805307332, 1e-6), `{g.position.x} {g.position.y} {g.position.z}`)
	g = fly(high, { jump = true, pitch = -20 }, 30, PULLED)
	check("a rocket pulls", near(g.position.y - 200, 18.406570856630793, 1e-6) and near(g.position.z - 2.5, 44.381873010034404, 1e-6), `{g.position.y} {g.position.z}`)
	check("only who glides", fly(high, { pitch = -20 }, 30, PULLED).position.y < 180)
	check("walking keys do nothing", fly(off, { forward = 1, left = 1 }, 20).position.z == fly(off, {}, 20).position.z)
	check("taking it off ends it", not fly(off, {}, 1, PACE).gliding)
	local down = fly(fly(Physics.start({ x = 2.5, y = 4, z = 2.5 }), { jump = true, pitch = 30 }, 1), { pitch = 30 }, 60)
	check("lands and stands up", down.onGround and not down.gliding and down.tall == 1.8 and near(down.position.y, 1), down.position.y)
	air:set(2, 100, 40, 1)
	air:set(2, 102, 40, 1)
	for y = 103, 110 do for x = 0, 5 do air:set(x, y, 40, 1) end end
	local fast: any = table.clone(Physics.start({ x = 2.5, y = 101.1, z = 38 }))
	fast.gliding, fast.tall, fast.velocity = true, 0.6, { x = 0, y = 0, z = 1 }
	check("fits through a hole one block high", fly(fast, {}, 6).position.z > 41, fly(fast, {}, 6).position.z)
	check("stays put where it was put", Physics.start({ x = 0, y = 0, z = 0 }, off).gliding)

	local still, flat, dive = Mobs.spread(false, false, 0), Mobs.spread(true, false, 0), Mobs.spread(true, false, 1)
	check("wings open wide, and close in a dive", near(flat[3], -math.pi / 2) and near(dive[1], still[1]) and near(dive[3], still[3]))

	-- Low places
	air:addLooks({ ["11"] = { n = "top_slab", p = "type=top", c = 0, b = { 0, 8, 0, 16, 16, 16 } } })
	for z = 4, 8 do for x = 0, 5 do air:set(x, 2, z, 11) end end
	local stand = fly(Physics.start({ x = 2.5, y = 1, z = 2.5 }), {}, 3)
	check("can't walk under one and a half blocks", fly(stand, { forward = 1 }, 60).position.z < 4)
	local under = fly(stand, { forward = 1, sneak = true }, 60)
	check("sneaking fits", under.position.z > 5 and under.tall == 1.5 and near(Physics.eye(under), 1.27), under.position.z)
	check("and they can't stand up there", fly(under, {}, 5).tall == 1.5)
	check("and walk slowly", near(fly(under, { forward = 1 }, 21).position.z - fly(under, { forward = 1 }, 20).position.z, 4.317 / 20 * 0.3, 0.001))
	check("until they're out", fly(under, { forward = 1 }, 80).tall == 1.8)
end

-- Water and special blocks
do
	local pond = World.new()
	pond:addLooks(LOOKS)
	pond:addLooks({
		["7"] = { n = "water", p = "level=2", c = 0, f = "water", b = 0 }, ["8"] = { n = "water", p = "level=8", c = 0, f = "water", b = 0 }, ["9"] = { n = "slime_block", c = 0, b = 1, sl = 0.8, bo = 1 },
		["10"] = { n = "bubble_column", p = "drag=false", c = 0, f = "water", b = 0 }, ["11"] = { n = "powder_snow", c = 0, b = 0 }, ["12"] = { n = "honey_block", c = 0, b = { 1, 0, 1, 15, 15, 15 }, sp = 0.4, j = 0.5 },
		["13"] = { n = "scaffolding", p = "bottom=false,distance=0", c = 0, b = { 0, 14, 0, 16, 16, 16 } }, ["14"] = { n = "sweet_berry_bush", c = 0, b = 0 },
	})
	for x = -1, 1 do for z = -1, 4 do pond:addChunk(x, z, { FLOOR }) end end
	local function fill(state: number, x0: number, y0: number, z0: number, x1: number, y1: number, z1: number)
		for x = x0, x1 do for y = y0, y1 do for z = z0, z1 do pond:set(x, y, z, state) end end end
	end
	local function at(x: number, y: number, z: number): any return Physics.start({ x = x, y = y, z = z }) end
	local function step(from: any, change: any, ticks: number, pace: any?): any
		for _ = 1, ticks do from = Physics.step(from, input(change), pond, pace) end
		return from
	end
	fill(4, -3, 1, 0, 3, 5, 40)
	local swims = step(at(0.5, 3, 1.5), { forward = 1, sprint = true }, 60)
	check("sprinting under water swims", swims.swimming and swims.pose == "swim" and near(Physics.eye(swims), 0.4))
	check("3.92 blocks a second", near((step(swims, { forward = 1, sprint = true }, 1).position.z - swims.position.z) * 20, 3.92, 0.01), (step(swims, { forward = 1, sprint = true }, 1).position.z - swims.position.z) * 20)
	check("down where they look", step(swims, { forward = 1, sprint = true, pitch = 60 }, 10).position.y < swims.position.y - 0.5)
	check("stops when they do", not step(swims, {}, 2).swimming)
	check("not while only wading", not step(at(0.5, 5.2, 1.5), { forward = 1, sprint = true }, 2).swimming)
	check("Depth Strider", step(at(0.5, 3, 1.5), { forward = 1 }, 40, { speed = 0.1, fly = 0.05, water_movement_efficiency = 1 }).position.z > step(at(0.5, 3, 1.5), { forward = 1 }, 40).position.z * 1.3)
	local fx, fy, fz = pond:flow(0, 3, 5)
	check("a lake is still", fx == 0 and fy == 0 and fz == 0)
	fill(0, -5, 1, 0, 5, 6, 60)
	fill(1, -1, 1, 0, 1, 1, 10)
	fill(4, 0, 1, 1, 0, 1, 1)
	fill(7, 0, 1, 2, 0, 1, 2)
	fx, fy, fz = pond:flow(0, 1, 1)
	check("a stream flows on", fx == 0 and fz == 1, `{fx} {fz}`)
	check("and carries them", step(at(0.5, 1, 1.5), {}, 40).position.z > 2)
	fill(8, 0, 2, 5, 0, 2, 5)
	fill(1, 1, 2, 5, 1, 2, 5)
	fx, fy = pond:flow(0, 2, 5)
	check("a fall pulls down", fy < -0.9, fy)
	fill(0, -5, 1, 0, 5, 6, 60)
	fill(9, 0, 1, 0, 0, 1, 0)
	local function highest(from: any, change: any, ticks: number): number
		local most = -math.huge
		for _ = 1, ticks do
			from = step(from, change, 1)
			if from.velocity.y > 0 then most = math.max(most, from.position.y) end
		end
		return most
	end
	local back = highest(at(0.5, 8, 0.5), {}, 60)
	check("slime throws them back", back > 5.5 and back < 8, back)
	check("not when they sneak", highest(at(0.5, 8, 0.5), { sneak = true }, 60) < 2.1)
	fill(10, 0, 1, 0, 0, 6, 0)
	check("bubbles lift", highest(at(0.5, 1, 0.5), {}, 60) > 7.5, highest(at(0.5, 1, 0.5), {}, 60))
	fill(0, 0, 1, 0, 0, 6, 0)
	fill(11, 0, 1, 0, 0, 3, 0)
	local sunk = step(at(0.5, 3.5, 0.5), {}, 10)
	check("they sink into powder snow", sunk.position.y < 3.5 and sunk.position.y > 1 and sunk.snow, sunk.position.y)
	check("not with leather boots", step(at(0.5, 4.2, 0.5), {}, 20, { speed = 0.1, fly = 0.05, boots = 1 }).position.y == 4)
	fill(0, 0, 1, 0, 0, 3, 0)
	fill(12, 0, 1, 0, 0, 12, 0)
	local slides = step(at(-0.24, 12, 0.5), { forward = 1, yaw = -90 }, 20)
	check("honey lets them down slowly", near(slides.velocity.y, -0.1274, 1e-4), slides.velocity.y)
	fill(0, 0, 1, 0, 0, 12, 0)
	fill(13, 0, 1, 0, 0, 3, 0)
	local inside = step(at(0.5, 1, 0.5), { jump = true }, 40)
	check("up through scaffolding", inside.position.y > 3.5, inside.position.y)
	check("it holds them", step(at(0.5, 4.5, 0.5), {}, 40).position.y == 4)
	check("until they sneak", step(at(0.5, 4.5, 0.5), { sneak = true }, 40).position.y < 3)
	fill(0, 0, 1, 0, 0, 12, 0)
	local free, slowed = step(at(0.5, 1, 1.5), { forward = 1 }, 40), nil
	fill(14, -1, 1, 0, 1, 1, 12)
	slowed = step(at(0.5, 1, 1.5), { forward = 1 }, 40)
	check("bushes slow them", slowed.position.z - 1.5 < (free.position.z - 1.5) * 0.7)
	fill(0, -1, 1, 0, 1, 1, 12)
	pond.crowd = { { 0.3, 1, 1.5, 0.45, 1.4, 0 } }
	check("a cow in the same place pushes them away", step(at(0.5, 1, 1.5), {}, 20).position.x > 0.8, step(at(0.5, 1, 1.5), {}, 20).position.x)
	pond.crowd = {}
	local thrown = Physics.riptide(step(at(0.5, 1, 1.5), {}, 5), 0, -45, 2.25, pond)
	check("a trident throws them", near(thrown.position.y, 2.2) and thrown.spin == 20 and step(thrown, {}, 10).position.y > 9 and step(thrown, {}, 1).pose == "spin", step(thrown, {}, 10).position.y)
	check("out of a wall", (function()
		fill(1, 2, 1, 1, 2, 2, 1)
		return step(at(1.9, 1, 1.5), {}, 10).position.x < 1.75
	end)())
	check("diagonally they sneak faster than straight", (function()
		local a, b = step(at(-5, 1, 1.5), { forward = 1, sneak = true }, 20), step(at(-5, 1, 1.5), { forward = 1, left = 1, sneak = true }, 20)
		return math.sqrt((b.position.x + 5) ^ 2 + (b.position.z - 1.5) ^ 2) > (a.position.z - 1.5) * 1.3
	end)())
end

-- Colours in text, and how long texts are remembered
check("text without colours", Spans.rich("a < b & c") == "a &lt; b &amp; c")
check("with them", Spans.rich("Hé red", { 3, -1, 0, 3, 0xFF0000, 3 }) == 'Hé <i><b><font color="#FF0000">red</font></b></i>', Spans.rich("Hé red", { 3, -1, 0, 3, 0xFF0000, 3 }))
do
	local l = Spans.lines("one\ntwo\n", { 5, 0xFF, 0, 3, -1, 0 })
	check("over lines", #l == 3 and l[1] == '<font color="#0000FF">one</font>' and l[2] == '<font color="#0000FF">t</font>wo' and l[3] == "", table.concat(l, "|"))
	check("plain when the filter changed it", Spans.rich("###", { 4, 0xFF, 0 }) == "###")
	local store = Words.new(function(t: string): string? return t end, function() end, function(f) f() end)
	local sign = store:id("a sign")
	local both = store:id("a word", true)
	check("known by the same number", store:id("a word") == both)
	for i = 1, Words.BRIEF * 2 do store:id("count " .. i, true) end
	check("lines that come and go don't push out signs", store.texts[sign] == "a sign" and store.texts[both] == "a word" and #store.brief <= Words.BRIEF and store.texts[store:id("count 1", true)] == "count 1")
end

for input, fine in { [1] = { "watch", 2 }, [2] = { "watch", 1 } } do check(`may look at {input}`, Inputs.check(fine) ~= nil) end
check("but at nothing else", Inputs.check({ "watch", 3 }) == nil and Inputs.check({ "watch", 0.5 }) == nil and Inputs.check({ "watch" }) == nil)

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

-- Riding, against the speeds and heights Minecraft is known for (blocks a second, blocks)
do
	local land = World.new()
	land:addLooks(LOOKS)
	land:addLooks({ ["7"] = { n = "blue_ice", c = 0, sl = 0.989, o = 1, b = 1 }, ["8"] = { n = "lava", p = "level=0", c = 0, f = "lava", b = 0 }, ["9"] = { n = "water", p = "level=4", c = 0, f = "water", b = 0 } })
	for x = -2, 2 do for z = -2, 30 do land:addChunk(x, z, { FLOOR }) end end
	local function fill(state: number, y0: number, y1: number, z0: number, z1: number)
		for y = y0, y1 do for z = z0, z1 do for x = -3, 3 do land:set(x, y, z, state) end end end
	end
	local function mount(by: string, more: any?): any
		local m: any = { e = 1, k = by, by = by, seat = { 0, 1, 0 }, wide = 1.3964844, tall = 1.6, speed = 0.225, jump = 0.7, step = 1, at = { 0.5, 1, 0.5, 0, 0 } }
		if by == "boat" then m.wide, m.tall = 1.375, 0.5625 end
		for k, v in more or {} do m[k] = v end
		return m
	end
	local function ride(s: any, m: any, change: any, ticks: number, each: ((any) -> ())?): any
		local i: any = { forward = 0, left = 0, yaw = 0, pitch = 0, jump = false, sprint = false }
		for k, v in change do i[k] = v end
		for _ = 1, ticks do
			s = Ride.step(s, m, i, land)
			if each then each(s) end
		end
		return s
	end
	-- How fast it ends up going
	local function pace(m: any, change: any, ticks: number?): number
		local a = ride(Ride.start(m), m, change, ticks or 60)
		local b = ride(a, m, change, 1)
		return math.sqrt((b.position.x - a.position.x) ^ 2 + (b.position.y - a.position.y) ^ 2 + (b.position.z - a.position.z) ^ 2) * 20
	end
	local GO = { forward = 1 }

	check("a horse runs", near(pace(mount("horse"), GO), 9.71, 0.02), pace(mount("horse"), GO))
	check("backwards slower", near(pace(mount("horse"), { forward = -1 }), 9.71 / 4, 0.02))
	check("a camel walks", near(pace(mount("camel", { speed = 0.09 }), GO), 3.88, 0.02))
	check("and runs", near(pace(mount("camel", { speed = 0.09 }), { forward = 1, sprint = true }), 8.2, 0.02))
	check("a pig trots by itself", near(pace(mount("pig", { speed = 0.25 }), {}), 2.48, 0.01), pace(mount("pig", { speed = 0.25 }), {}))
	check("a happy ghast floats along", near(pace(mount("ghast", { speed = 0.05, wide = 4, tall = 4, at = { 0.5, 20, 0.5, 0, 0 } }), GO, 200), 3.6, 0.05), pace(mount("ghast", { speed = 0.05, at = { 0.5, 20, 0.5, 0, 0 } }), GO, 200))
	local h = ride(Ride.start(mount("ghast", { speed = 0.05, at = { 0.5, 20, 0.5, 0, 0 } })), mount("ghast", { speed = 0.05 }), {}, 40)
	check("and stays up", h.position.y == 20)
	check("no saddle, no steering", Ride.step(h, mount("horse", { by = false }), { forward = 1, left = 0, yaw = 0, pitch = 0, jump = false, sprint = false }, land) == h)

	-- Leaping
	local function leap(m: any, hold: number, change: any?): (number, number, any)
		local s = ride(Ride.start(m), m, {}, 5)
		local top, told = 1, 0
		local held: any, free: any = { jump = true }, {}
		for k, v in change or {} do held[k], free[k] = v, v end
		s = ride(s, m, held, hold)
		s = ride(s, m, free, 40, function(now) top = math.max(top, now.position.y) told = now.leap or told end)
		return top - 1, told, s
	end
	local high, told = leap(mount("horse", { jump = 1 }), 11)
	check("the best horse jumps over five blocks", told == 100 and near(high, 5.92, 0.01), high)
	high, told = leap(mount("horse", { jump = 1 }), 4)
	check("a short press jumps lower", told == 30 and high > 1 and high < 2.5, high)
	local _, _, landed = leap(mount("horse"), 11, GO)
	check("it lands again", landed.position.y == 1 and landed.ground)
	local _, dashed, after = leap(mount("camel", { speed = 0.09, jump = 0.42 }), 11)
	check("a camel dashes ahead", dashed == 100 and after.position.z > 9 and after.rest > 0, after.position.z)

	-- Steps, walls and edges
	for z = 6, 40 do for x = -3, 3 do land:set(x, 1, z, 1) end end
	for z = 9, 40 do for x = -3, 3 do land:set(x, 2, z, 1) land:set(x, 3, z, 1) end end
	h = ride(Ride.start(mount("horse")), mount("horse"), GO, 60)
	check("a horse walks up a block, not two", h.position.y == 2 and near(h.position.z, 9 - 1.3964844 / 2), `{h.position.y} {h.position.z}`)
	h = ride(Ride.start(mount("boat")), mount("boat"), GO, 200)
	check("a boat doesn't climb at all", h.position.y == 1 and near(h.position.z, 6 - 1.375 / 2), `{h.position.y} {h.position.z}`)
	fill(0, 1, 3, 6, 40)

	-- Boats
	fill(4, 0, 0, -3, 400)
	fill(1, -1, -1, -3, 400)
	h = ride(Ride.start(mount("boat", { at = { 0.5, 3, 0.5, 0, 0 } })), mount("boat"), {}, 100)
	local floats = h.position.y
	check("a boat floats", floats > 0.4 and floats < 0.89 and math.abs(h.velocity.y) < 1e-3 and h.place == "water", floats)
	check("and rows", near(pace(mount("boat", { at = { 0.5, floats, 0.5, 0, 0 } }), GO, 100), 8, 0.02), pace(mount("boat", { at = { 0.5, floats, 0.5, 0, 0 } }), GO, 100))
	h = ride(h, mount("boat"), { left = 1 }, 60)
	check("left turns it left", near(h.turning, -10, 0.1) and h.yaw < -400, h.turning)
	h = ride(Ride.start(mount("horse", { at = { 0.5, 1, 0.5, 0, 0 } })), mount("horse"), GO, 40)
	check("a horse swims, slowly", h.position.y > -0.2 and h.position.z < 6 and h.position.z > 1, `{h.position.y} {h.position.z}`)
	local mid = mount("nautilus", { speed = 1, wide = 0.875, tall = 0.95, at = { 0.5, 0, 0.5, 0, 0 } })
	fill(4, 1, 6, -3, 400)
	check("a nautilus swims where they look", near(pace(mid, GO), 0.0325 * 10 * 20, 0.05), pace(mid, GO))
	h = ride(Ride.start(mid), mid, { forward = 1, pitch = -45 }, 12)
	check("also up", h.position.y > 1 and near(h.position.y, h.position.z - 0.5, 0.05), `{h.position.y} {h.position.z}`)
	h = ride(Ride.start(mount("boat", { at = { 0.5, 1.5, 0.5, 0, 0 } })), mount("boat"), {}, 20)
	check("a boat sinks under water", h.place == "under" and h.position.y < 1.9)
	fill(0, 1, 6, -3, 400)
	fill(7, 0, 0, -3, 400)
	check("a boat flies over blue ice", near(pace(mount("boat"), GO, 1), 0, 1.6) and near(pace(mount("boat"), GO, 90), 72.7 * (1 - 0.989 ^ 90), 1.5), pace(mount("boat"), GO, 90))

	land.bumps = { World.bump("oak_boat", { 0.5, 1, 4.5 }, 1.375, 0.5625, 1) :: any }
	h = ride(Ride.start(mount("boat")), mount("boat"), GO, 90)
	check("boats bump into each other", near(h.position.z, 4.5 - 1.375, 0.003), h.position.z)
	local on = Physics.start({ x = 0.5, y = 3, z = 4.5 })
	for _ = 1, 40 do on = Physics.step(on, input({}), land) end
	check("and you can stand on one", near(on.position.y, 1.5625, 0.003) and on.onGround, on.position.y)
	check("not on a cow", World.bump("cow", { 0, 0, 0 }, 1, 1, 5) == nil and World.bump("happy_ghast", { 0, 0, 0 }, 4, 4, 1) == nil and World.bump("happy_ghast", { 0, 0, 0 }, 4, 4, 4) ~= nil)
	land.bumps = {}

	-- Lava
	fill(8, 0, 0, -3, 400)
	local strider = mount("strider", { speed = 0.175, wide = 0.9, tall = 1.7, at = { 0.5, 0.6, 0.5, 0, 0 } })
	check("a strider walks on lava", near(pace(strider, {}), 4.24, 0.01), pace(strider, {}))
	h = ride(Ride.start(strider), strider, {}, 60)
	check("on top of it", h.position.y == 0.5 and h.ground)
	strider.cold = 1
	check("a cold one is slow", near(pace(strider, {}), 4.24 * 0.35 / 0.55, 0.05))

	-- What the server adds
	fill(1, 0, 0, -3, 400)
	local pig = mount("pig", { speed = 0.25 })
	h = Ride.start(pig)
	local spurred = table.clone(pig)
	spurred.boost = { 1, 200 }
	Ride.update(h, pig, spurred)
	h = ride(h, spurred, {}, 100)
	local from = h.position.z
	h = ride(h, spurred, {}, 1)
	check("spurring a pig on makes it over twice as fast", near((h.position.z - from) * 20, 2.48 * 2.15, 0.1), (h.position.z - from) * 20)
	h = ride(h, spurred, {}, 160)
	check("for a while", h.boosted == nil)
	local lying = mount("camel", { speed = 0.09, sits = 1 })
	h = ride(Ride.start(lying), lying, GO, 40)
	check("a camel takes its time to get up", near(h.position.z, 0.5) and not h.sits, h.position.z)
	h = ride(h, lying, GO, 40)
	check("and then goes", h.position.z > 2)
	local seat = Ride.seat({ seat = { 0, 1, 0.5 } } :: any, { x = 10, y = 5, z = 10 }, 90)
	check("the seat turns along", near(seat.x, 9.5) and near(seat.y, 6) and near(seat.z, 10), `{seat.x} {seat.z}`)
	check("holds still where the ground isn't loaded", Ride.step(Ride.start(mount("horse", { at = { 900, 5, 0, 0, 0 } })), mount("horse"), { forward = 1, left = 0, yaw = 0, pitch = 0, jump = false, sprint = false }, land).position.y == 5)
	check("falling water is no lake", select(2, land:fluid(0, 0, 0)) == 0)
	land:set(0, 5, 0, 9)
	check("shallow water is lower", near((select(2, land:fluid(0, 5, 0))) :: any, 4 / 9))
end

-- Inputs
check("good ride", Inputs.check({ "ride", 1, 2, 3, 700, 90, 0, 511 }) and Inputs.check({ "leap", 100 }) and Inputs.check({ "inside" }))
check("bad ride", not Inputs.check({ "ride", 1, 2, 3, 0, 90, 0, 512 }) and not Inputs.check({ "leap", 101 }) and not Inputs.check({ "leap", -1 }))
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
r:moved("1", 80, 1, 8)
r:step("1", 10)
check("walking loads ahead and drops behind", kinds("1") == "unload unload chunk chunk chunk chunk", "order")
r:event({ t = "world", p = "3", w = "b", e = 3 })
kinds("3")
r:event({ t = "spawn", w = "a", e = 9, k = "cow", at = { 0, 0, 0, 0, 0 } })
check("other worlds don't see it", kinds("3") == "")

-- What entities look like, sounds, phrases and the list of every item
local function told(player: string): string
	local out = {}
	for _, l in log do if l[1] == player then table.insert(out, `{l[2]}:{if l[2] == "chunk" then "" else serde.encode("json", l[3])}`) end end
	log = {}
	return table.concat(out, " ")
end
log = {}
r = Replicator.new(function(player, kind, payload) table.insert(log, { player, kind, payload }) end, 4)
r:event({ t = "states", s = LOOKS })
r:event({ t = "phrases", list = { 1, 2 } })
r:event({ t = "world", p = "1", w = "a", e = 1 })
check("phrases for everyone who joins", string.find(told("1"), "phrases:", 1, true) ~= nil)
r:event({ t = "teleport", p = "1", id = 1, at = { 8, 1, 8, 0, 0 } })
r:event({ t = "chunk", w = "a", x = 0, z = 0, s = { FLOOR } })
r:step("1", 10)
r:event({ t = "spawn", w = "a", e = 9, k = "cow", at = { 5, 1, 5, 0, 0 } })
r:event({ t = "look", w = "a", e = 9, l = { b = 1 } })
r:event({ t = "act", w = "a", e = 9, a = 2 })
local heard = told("1")
check("a look and a blow reach those who see it", string.find(heard, "look:", 1, true) ~= nil and string.find(heard, "act:[9,2]", 1, true) ~= nil, heard)
r:event({ t = "world", p = "2", w = "a", e = 2 })
r:event({ t = "teleport", p = "2", id = 1, at = { 8, 1, 8, 0, 0 } })
r:step("2", 10)
heard = told("2")
check("someone who comes later sees how it looks", string.find(heard, "spawn:", 1, true) ~= nil and string.find(heard, "look:", 1, true) ~= nil, heard)
r:moved("2", 200, 1, 8)
told("2")
r:event({ t = "sound", w = "a", n = "entity.cow.hurt", at = { 5, 1, 5 }, v = 1, r = 1 })
check("a sound is heard nearby only", string.find(told("1"), "sound:", 1, true) ~= nil)
r:event({ t = "sound", w = "a", n = "entity.cow.hurt", at = { 5, 1, 5 }, v = 1, r = 1 })
check("not far off", told("2") == "")
r:event({ t = "states", s = { ["77"] = { n = "gravel", c = 1, b = 1 } } })
r:event({ t = "puff", w = "a", n = "block", at = { 5, 1, 5 }, c = 30, b = 77 })
heard = told("1")
local described, shownAt = string.find(heard, "gravel", 1, true), string.find(heard, "puff:", 1, true)
check("what a puff is made of is described first", described and shownAt and described < shownAt, heard)
r:event({ t = "puff", w = "a", n = "block", at = { 5, 1, 5 }, c = 30, b = 77 })
check("and only who's near sees it", not string.find(told("2"), "puff:", 1, true))
r:event({ t = "burst", w = "a", at = { 100, 6, 5 }, l = {} })
check("fireworks are seen from afar", string.find(told("2"), "burst:", 1, true) ~= nil)
r:event({ t = "stock", i = { { 1, "stone", 1 } }, s = {} })
check("the list of items is only for creative players", told("1") == "")
r:event({ t = "able", p = "1", creative = true, may = true, flying = false, speed = 0.05 })
heard = told("1")
check("who get all of it", string.find(heard, "stock:", 1, true) ~= nil and string.find(heard, "able:", 1, true) ~= nil, heard)
r:event({ t = "stock", i = { { 2, "dirt", 2 } }, s = {} })
r:event({ t = "able", p = "1", creative = true, may = true, flying = true, speed = 0.05 })
heard = told("1")
check("once", select(2, string.gsub(heard, "stock:", "")) == 1, heard)

-- Depths: a chunk with ground in section 0 and two sections of rock below it
local ROCK = { p = { 1 }, d = "gCAA" }
local function rock(y: number): any return { y = y, p = ROCK.p, d = ROCK.d } end
log = {}
r = Replicator.new(function(player, kind, payload) table.insert(log, { player, kind, payload }) end, 4)
r:event({ t = "states", s = LOOKS })
r:event({ t = "chunk", w = "a", x = 0, z = 0, f = 5, s = { rock(1), rock(2), rock(4), rock(5) } })
r:event({ t = "block", w = "a", b = { 1, 20, 1, 0 } })
r:event({ t = "world", p = "1", w = "a", e = 1 })
r:event({ t = "teleport", p = "1", id = 1, at = { 8, 140, 8, 0, 0 } })
r:step("1", 10)
local first = log[#log]
check("the surface first", first[2] == "chunk" and #first[3].s == 2 and first[3].low == 4 and #first[3].changes == 0)
local under = World.new()
under:addLooks(LOOKS)
under:addChunk(0, 0, first[3].s, first[3].low, first[3].floor)
check("we know what we don't have", under:get(1, 70, 1) == 1 and under:get(1, 63, 1) == nil and under:get(1, 200, 1) == 0)
check("floor is taken as told", under:floor(0, 0) == 5)
r:event({ t = "block", w = "a", b = { 2, 20, 2, 0 } })
r:step("1", 10)
check("changes down there can wait", log[#log] == first)
r:moved("1", 8, 90, 8)
r:step("1", 10)
local rest = log[#log]
check("deeper parts when they go down", rest[2] == "deeper" and #rest[3].s == 1 and rest[3].s[1].y == 2 and #rest[3].changes == 0 and rest[3].low == 2)
r:moved("1", 8, 60, 8)
r:step("1", 10)
rest = log[#log]
check("with what changed there", rest[3].low == 0 and rest[3].s[1].y == 1 and #rest[3].changes == 2)
under:addSections(0, 0, rest[3].s, rest[3].low)
check("then it's known", under:get(1, 20, 1) == 1 and under:get(1, 5, 1) == 0)

-- Touch
local fingers = Touch.new()
fingers:began("a", 100, 100, 0)
fingers:moved("a", 105, 98)
check("a tap", fingers:held(0.1) == nil and fingers:ended("a", 0.2) == 105)
fingers:began("a", 100, 100, 1)
fingers:moved("a", 160, 100)
check("a drag never taps or mines", fingers:held(2) == nil and fingers:ended("a", 1.1) == nil)
fingers:began("a", 100, 100, 3)
check("a hold", fingers:held(3.1) == nil and fingers:held(3.35) == 100)
fingers:moved("a", 300, 50)
check("keeps mining as the finger moves", fingers:held(3.4) == 300)
fingers:began("b", 10, 10, 3.5)
check("a second finger can still tap", fingers:ended("b", 3.6) == 10 and fingers:held(3.6) == 300)
check("lifting stops it", fingers:ended("a", 4) == nil and fingers:held(4) == nil)

-- Quality
local q = Quality.new(4)
local function run2(fps: number, seconds: number) for _ = 1, fps * seconds do q:frame(1 / fps) end end
run2(60, 30)
check("full distance when it's smooth", q.reach == 4)
run2(20, 5)
check("less when it isn't", q.reach == 3)
run2(20, 60)
check("but never nothing", q.reach == Quality.LEAST)
run2(60, 60)
check("doesn't bounce back to what was too much", q.reach == 2)
run2(60, 130)
check("until much later", q.reach == 4)
q:frame(30)
check("a hidden window isn't a slow one", q.reach == 4 and q.bad == 0)

-- Textures: a cube with a different texture on top, a pane of glass, a plant, and a two-pixel picture
local function faces(top: string, side: string): { any }
	local out = {}
	for d = 0, 5 do table.insert(out, { d, if d == 1 then top else side, 0, 0, 16, 16, 0, d, if d == 1 then 0 else -1 }) end
	return out
end
local data = {
	-- red and half see-through green, side by side: palette, then one byte per two pixels
	textures = { ["block/two"] = { 2, 2, 1, 2, "/wAA/wD/AIABAQ==" }, ["block/top"] = { 2, 2, 0, 2, "/////wD/AP8BAQ==" } },
	models = {
		{ p = "block/two", e = { { 0, 0, 0, 16, 16, 16, faces("block/top", "block/two") } } },
		{ p = "block/two", e = { { 0, 0, 8, 16, 16, 8, { { 2, "block/two", 0, 0, 16, 16, 0, -1, -1 }, { 3, "block/two", 0, 0, 16, 16, 0, -1, -1 } } } } },
		{ p = "block/two", e = { { 0, 0, 0, 16, 8, 16, faces("block/two", "block/two") } } },
	},
	blocks = {
		stone = { v = { { {}, { { 1, 0, 0, 0, 1 } } } } },
		poppy = { v = { { {}, { { 2, 0, 0, 0, 1 } } } } },
		oak_stairs = { v = { { { half = "top" }, { { 3, 180, 0, 0, 1 } } }, { { half = "bottom" }, { { 3, 0, 90, 0, 1 } } } } },
	},
	items = { stick = { l = { "block/two" }, t = {} }, stone = { b = 1 } },
}
local models, pixels = Models.new(data), Pixels.new(data.textures)
local function bounds(quads: { any }): (number, number)
	local low, high = math.huge, -math.huge
	for _, quad in quads do
		for i = 2, 11, 3 do low, high = math.min(low, quad.at[i]), math.max(high, quad.at[i]) end
	end
	return low, high
end
local function look(name: string, state: string?): any return { name = name, properties = state, color = 0, solid = { { 0, 0, 0, 1, 1, 1 } }, seen = { { 0, 0, 0, 1, 1, 1 } }, opaque = true } end
local cube = Models.pick(models:shape(look("stone")), 1, 2, 3)
check("a cube has six sides", #cube == 6)
for _, quad in cube do -- counterclockwise from outside: the corners' own direction must be the face's
	local a, n = quad.at, {}
	for i = 1, 3 do
		local j, k = i % 3 + 1, (i + 1) % 3 + 1
		n[i] = (a[3 + j] - a[j]) * (a[6 + k] - a[k]) - (a[3 + k] - a[k]) * (a[6 + j] - a[j])
	end
	local step = Models.STEP[quad.facing]
	check("each faces outwards", near(n[1], step[1]) and near(n[2], step[2]) and near(n[3], step[3]), quad.facing)
end
check("states choose the model", select(2, bounds(Models.pick(models:shape(look("oak_stairs", "half=bottom")), 0, 0, 0))) == 0.5
	and bounds(Models.pick(models:shape(look("oak_stairs", "half=top")), 0, 0, 0)) == 0.5)
check("a sheet is one face seen from both sides", (function()
	local p = Models.pick(models:shape(look("poppy")), 0, 0, 0)
	return #p == 1 and p[1].layer == 4
end)())
do
	local mystery = look("mystery")
	local still, moves = models:lid(mystery, { 0, 1, 0 })
	local s0, s1 = select(2, bounds(still)), nil
	for _, q in moves do for i = 2, 12, 3 do s1 = math.min(s1 or 9, q.at[i]) end end
	check("a chest opens in two", #still == 6 and #moves == 6 and math.abs(s0 - s1) < 1e-6 and s0 > 0.5 and s0 < 1, `{s0} {s1}`)
	check("no picture of cracks, no cracks", models:cracks(mystery, 3) == nil)
end
do -- every particle Minecraft has
	for name in string.gmatch("angry_villager block bubble sulfur_bubbles noxious_gas noxious_gas_cloud geyser geyser_base geyser_poof geyser_plume cloud copper_fire_flame crit damage_indicator dragon_breath dripping_lava falling_lava landing_lava dripping_water falling_water dust dust_color_transition effect elder_guardian enchanted_hit enchant end_rod entity_effect explosion_emitter explosion gust small_gust gust_emitter_large gust_emitter_small sonic_boom falling_dust firework fishing flame infested cherry_leaves pale_oak_leaves red_poplar_leaves orange_poplar_leaves yellow_poplar_leaves tinted_leaves sculk_soul sculk_charge sculk_charge_pop soul_fire_flame soul flash happy_villager composter heart instant_effect item vibration trail pause_mob_growth reset_mob_growth item_slime item_cobweb item_snowball large_smoke lava mycelium note poof portal rain smoke white_smoke sneeze spit squid_ink sweep_attack totem_of_undying underwater splash witch bubble_pop current_down bubble_column_up nautilus dolphin campfire_cosy_smoke campfire_signal_smoke dripping_honey falling_honey landing_honey falling_nectar falling_spore_blossom ash crimson_spore warped_spore spore_blossom_air dripping_obsidian_tear falling_obsidian_tear landing_obsidian_tear reverse_portal white_ash small_flame snowflake dripping_dripstone_lava falling_dripstone_lava dripping_dripstone_water falling_dripstone_water glow_squid_ink glow wax_on wax_off electric_spark scrape shriek egg_crack dust_plume trial_spawner_detection trial_spawner_detection_ominous vault_connection dust_pillar ominous_spawning raid_omen trial_omen block_crumble firefly sulfur_cube_goo", "[%w_]+") do
		check(`knows what {name} looks like`, Puffs.known(name))
	end
	local function gives(name: string, properties: string?): { Puffs.Drift } return Puffs.block({ name = name, properties = properties } :: any) end
	local wall = gives("wall_torch", "facing=east")[1]
	check("a torch on a wall burns at its tip", wall.kind == "flame" and wall.x < 0.5 and wall.z == 0.5, wall.x)
	check("a soul torch burns blue", gives("soul_torch")[1].kind == "soul_fire_flame")
	check("not when it's out", #gives("redstone_torch", "lit=false") == 0 and #gives("campfire", "lit=false,facing=north") == 0 and #gives("furnace", "facing=north,lit=false") == 0)
	local furnace = gives("furnace", "facing=north,lit=true")
	check("a furnace smokes in front", #furnace == 2 and furnace[1].z < 0, furnace[1].z)
	check("stone does nothing", #gives("stone") == 0)
	check("a star and a face are drawn in points", #Puffs.SHAPES[2] == 50 and #Puffs.SHAPES[3] > 15)
end
check("a block we have no picture of is still drawn", #Models.pick(models:shape(look("mystery")), 0, 0, 0) == 6)
local two = pixels:image("block/two")
check("reads a picture", two.width == 2 and buffer.readu8(two.data, 0) == 255 and buffer.readu8(two.data, 5) == 255 and buffer.readu8(two.data, 7) == 128)
local cell = pixels:cell(models:cell("block/two", 0x0000FF, false), 16, 4)
check("tints it", buffer.len(cell) == 24 * 24 * 4 and buffer.readu8(cell, 0) == 0 and buffer.readu8(cell, 3) == 255)
check("and repeats its edge", buffer.readu32(cell, 0) == buffer.readu32(cell, (4 * 24 + 4) * 4) and buffer.readu32(cell, 23 * 4) == buffer.readu32(cell, (4 * 24 + 19) * 4))

local function count(world: any, cx: number, sy: number, cz: number): (number, number, number, number)
	local out = Mesher.faces(world, models, cx, sy, cz)
	return #out[1].quads, #out[2].quads, #out[3].quads, #out[4].quads
end
local plain = flat()
local function total(...: number): number return (select(1, ...)) + (select(2, ...)) + (select(3, ...)) + (select(4, ...)) end
check("only the outside of the ground", total(count(plain, 0, 0, 0)) == 512, total(count(plain, 0, 0, 0)))
check("sides where the chunk next door hasn't come are left out", total(count(plain, 1, 0, 1)) == 512)
plain:set(5, 1, 5, 1)
check("a block on top adds four sides", total(count(plain, 0, 0, 0)) == 512 + 4)
plain:set(5, 1, 5, 4)
local _, _, water = count(plain, 0, 0, 0)
check("water is see-through", water >= 1, water)
local paused = 0
Mesher.faces(plain, models, 0, 0, 0, function() paused += 1 end)
check("stops to breathe", paused == 32, paused)

-- Icons
local icon = Icons.draw(models, pixels, "stick", nil) :: buffer
check("a flat item's picture", buffer.readu8(icon, 0) == 255 and buffer.readu8(icon, 3) == 255)
local solid = Icons.draw(models, pixels, "stone", look("stone")) :: buffer
check("a block from its corner", buffer.readu8(solid, 3) == 0 and buffer.readu8(solid, (32 * Icons.SIZE + 32) * 4 + 3) > 0)
check("a parcel for what we don't know", buffer.readu8(Icons.draw(models, pixels, "mystery", nil) :: buffer, (32 * Icons.SIZE + 32) * 4 + 3) == 255)

-- The new inputs
check("hit, eat, drop, swap", Inputs.check({ "hit", 2 ^ 31 - 1 }) and Inputs.check({ "item" }) and Inputs.check({ "drop", 1 }) and Inputs.check({ "swap" }))
check("and not nonsense", not Inputs.check({ "hit", -1 }) and not Inputs.check({ "hit", 1.5 }) and not Inputs.check({ "drop", 2 }) and not Inputs.check({ "swap", 1 }))
check("chests answer a click, stone doesn't", Aim.answers("ender_chest") and Aim.answers("oak_door") and not Aim.answers("iron_door") and not Aim.answers("stone"))

for _, i in { { "fly", 1 }, { "phrase", 15 }, { "pick", 4, 2, 1 }, { "power", 4, 2, 6 }, { "page", 4, 12 }, { "create", 5, 900, 64 }, { "create", 5, 0, 0 }, { "copy", -5, 64, 1000 }, { "name", 4, "Büchse" }, { "name", 4, "" } } :: { { any } } do check(i[1] .. " is an input", Inputs.check(i)) end
for _, i in { { "fly", 2 }, { "phrase", -1 }, { "phrase", 999 }, { "pick", 4, 2, 3 }, { "power", 4, 2, 7 }, { "page", 4, -1 }, { "create", 5, 900, 100 }, { "copy", 0.5, 64, 0 }, { "name", 4, string.rep("a", 51) }, { "name", 4, "two\nlines" }, { "name", 4, "\u{A7}4red" }, { "name", 4, 5 }, { "name", "4", "x" }, { "name", 4, "\255" }, { "command", "op me" } } :: { { any } } do
	check(i[1] .. " with nonsense isn't", not Inputs.check(i), i[2])
end

for _, i in { { "swing" }, { "stab" }, { "item2" }, { "interact2", 7 }, { "use2", 1, 2, 3, 5, 0, 0.5, 1 } } :: { { any } } do check(i[1] .. " is an input", Inputs.check(i)) end
for _, i in { { "swing", 1 }, { "interact2", -1 }, { "use2", 1, 2, 3, 6, 0, 0.5, 1 }, { "use2", 1.5, 2, 3, 5, 0, 0.5, 1 } } :: { { any } } do check(i[1] .. " with nonsense isn't", not Inputs.check(i)) end

do -- When requests go
	local b = Bridge.new(nil :: any, nil :: any, nil :: any)
	local sent, now = 0, 100
	check("goes, then waits its turn", b:due(now, false) and not b:due(now + 0.01, false) and b:due(now + 0.15, false))
	check("a click goes at once", not b:due(now + 0.16, false) and b:due(now + 0.17, true))
	for i = 1, 60 * 60 do if b:due(now + 1 + i / 60, true) then sent += 1 end end
	check("but never too many", sent > 430 and sent < 460, sent)
	sent = 0
	for i = 1, 60 * 60 do if b:due(now + 100 + i / 60, false) then sent += 1 end end
	check("nor when nobody clicks", sent > 370 and sent <= 421, sent)
end

-- Hands
do
	local cold: { [string]: boolean } = {}
	local s: Hands.State = { hungry = false, creative = false, arrows = false, shield = false, cooling = function(n) return cold[n] == true end }
	local bread, apple, bow, axe, hoe, pearl = { "bread", 1, 0, 11 }, { "golden_apple", 1, 0, 3 }, { "bow", 1, 0, 3 }, { "iron_axe", 1, 0, 4 }, { "iron_hoe", 1, 0, 4 }, { "ender_pearl", 1, 0, 2 }
	check("nobody eats when they're full", not Hands.alone(bread, s) and Hands.alone(apple, s))
	check("no arrows, no bow", not Hands.alone(bow, s))
	s.arrows, s.hungry = true, true
	check("but with them", Hands.alone(bow, s) and Hands.alone(bread, s))
	check("a loaded crossbow goes off without", Hands.alone({ "crossbow", 1, 0, 2, { z = 1 } }, { hungry = false, creative = false, arrows = false, cooling = s.cooling }))
	check("a pearl", Hands.alone(pearl, s) and not Hands.on(pearl, "stone", s))
	cold.ender_pearl = true
	check("not another right away", not Hands.alone(pearl, s))
	check("a sword does nothing", not Hands.alone({ "iron_sword", 1, 0, 0 }, s) and not Hands.on({ "iron_sword", 1, 0, 0 }, "stone", s))
	check("an axe strips logs", Hands.on(axe, "oak_log", s) and not Hands.on(axe, "stone", s))
	check("a pickaxe doesn't", not Hands.on({ "iron_pickaxe", 1, 0, 0 }, "oak_log", s))
	s.shield = true
	check("nor an axe next to a shield", not Hands.on(axe, "oak_log", s))
	check("a hoe on dirt", Hands.on(hoe, "dirt", s) and not Hands.on(hoe, "sand", s))
	check("blocks and seeds go on anything", Hands.on({ "stone", 1, 1, 4 }, "sand", s) and Hands.on({ "bone_meal", 1, 0, 4 }, "sand", s))
	check("a lily pad looks for water itself", not Hands.on({ "lily_pad", 1, 9, 6 }, "dirt", s))
	check("villagers want to talk, zombies don't", Hands.meets("villager", nil) and Hands.meets("oak_boat", nil) and not Hands.meets("zombie", bow) and Hands.meets("zombie", { "name_tag", 1, 0, 0 }))
	check("a fist is ready after a quarter second", Hands.charge(0.25, 4) == 1 and near(Hands.charge(0.5, 1), 0.5) and Hands.charge(9, 1) == 1)
	check("a bow after a second", Hands.drawn(bow, 1) == 1 and near(Hands.drawn(bow, 0.5) :: number, 0.5) and Hands.drawn(bread, 1) == nil)
	check("a quick crossbow sooner", Hands.drawn({ "crossbow", 1, 0, 3, { u = 10 } }, 0.5) == 1 and Hands.drawn({ "crossbow", 1, 0, 3, { u = 0 } }, 0) == 1)
	check("spears poke", Hands.pokes({ "iron_spear", 1, 0, 3 }) and not Hands.pokes(nil) and not Hands.pokes(bow))
end

-- The bag: what a click sends, and what it shows until the server answers
local function said(inputs: { { any } }): string
	local out = {}
	for _, i in inputs do table.insert(out, table.concat(i, " ")) end
	return table.concat(out, ", ")
end
local function filled(): any
	local b = Bag.new()
	b:set({ { 9, "dirt", 40, 1, 0 }, { 10, "dirt", 30, 1, 0 }, { 11, "stick", 5, 0, 0 }, { 12, "egg", 16, 0, 0, { m = 16 } }, { 13, "egg", 9, 0, 0, { m = 16 } }, { 14, "dirt", 3, 1, 0, { n = 4 } }, { 100, "oak_button", 1, 0, 0 } }, 0, true)
	return b
end
local bag = filled()
local function has(slot: number): string
	local i = bag:get(slot)
	return if i then `{i[1]} {i[2]}` else "-"
end
check("picks up", said(bag:click(11, {}, 0)) == "" and bag.held.slot == 11)
check("puts down", said(bag:click(20, {}, 0)) == "carry 0 11 20 0" and has(11) == "-" and has(20) == "stick 5" and bag.held == nil)
check("undone if there's no answer", not bag:expire(Bag.PATIENCE) and bag:expire(Bag.PATIENCE + 0.1) and has(11) == "stick 5" and has(20) == "-")
check("fills a stack and leaves the rest", said(bag:carry(9, 10, 0, 0)) == "carry 0 9 10 0" and has(9) == "dirt 6" and has(10) == "dirt 64")
bag = filled()
check("no more than fits", said(bag:carry(13, 12, 0, 0)) ~= "" and has(12) == "egg 16" and has(13) == "egg 9")
bag:carry(9, 14, 0, 0)
check("a name keeps them apart", has(9) == "dirt 3" and has(14) == "dirt 40")
bag = filled()
bag:click(11, { right = true }, 0)
check("half, rounded up", said(bag:click(20, {}, 0)) == "carry 0 11 20 1" and has(20) == "stick 3" and has(11) == "stick 2")
bag:click(11, {}, 0)
check("one at a time, still holding", said(bag:click(20, { right = true }, 0)) == "carry 0 11 20 2" and has(20) == "stick 4" and bag.held ~= nil)
bag:click(20, { right = true }, 0)
check("until there are none", has(20) == "stick 5" and bag.held == nil)
bag = filled()
check("a second tap sends it across", said(bag:click(9, { touch = true }, 0)) == "" and said(bag:click(9, { touch = true }, 0)) == "quick 0 9")
bag:click(10, {}, 0)
check("a second click puts it back", said(bag:click(10, {}, 0)) == "" and bag.held == nil)
check("nothing goes into what's made", said(bag:carry(9, 100, 0, 0)) == "" and said(bag:throw(100, true, 0)) == "")
bag:click(100, {}, 0)
check("it's taken without a guess", said(bag:click(20, {}, 0)) == "carry 0 100 20 0" and has(100) == "oak_button 1" and has(20) == "-")
bag:click(10, {}, 0)
check("thrown one by one, then all", said(bag:outside(true, 0)) == "throw 0 10 0" and has(10) == "dirt 29" and said(bag:outside(false, 0)) == "throw 0 10 1" and has(10) == "-" and bag.held == nil)
check("empty slots do nothing", said(bag:click(25, {}, 0)) == "" and said(bag:quick(25, 0)) == "" and said(bag:throw(25, true, 0)) == "" and said(bag:outside(false, 0)) == "")
bag:click(11, {}, 0)
bag:open({ id = 3, kind = "generic_9x3", size = 27 })
check("a window opens with empty hands", bag.held == nil and has(100) == "-" and has(11) == "stick 5")
bag:set({ { 101, "egg", 2, 0, 0 } }, 2)
check("old news about another window", has(101) == "-")
bag:set({ { 101, "egg", 2, 0, 0 } }, 3)
bag:click(101, {}, 0)
bag:set({ { 101 } }, 3)
check("what's held may go", bag.held == nil and has(101) == "-")
check("a chest isn't counted", bag:stock().egg == 25 and bag:stock().dirt == 73)
check("closes", said(bag:close()) == "close 3" and bag.window.id == 0)
bag:open({ id = 4, kind = "generic_9x1", size = 9, menu = true })
check("a menu's items are buttons, whatever's there", said(bag:click(104, {}, 0)) == "press 4 104 0" and said(bag:click(104, { right = true, quick = true }, 0)) == "press 4 104 1")
for _, i in { { "press", 4, 104, 0 }, { "quick", 0, 9 }, { "carry", 0, 9, 10, 2 }, { "throw", 0, 9, 1 }, { "make", 0, 812, 1 }, { "close", 0 } } :: { { any } } do check(i[1] .. " is an input", Inputs.check(i)) end
for _, i in { { "press", 4, 104, 2 }, { "quick", 0, -1 }, { "quick", 0, 1.5 }, { "quick", 0 }, { "carry", 0, 9, 10, 3 }, { "carry", 0, 9, "10", 0 }, { "throw", 0, 1e9, 1 }, { "make", 0, -1, 0 }, { "close" }, { "close", 0 / 0 } } :: { { any } } do check(i[1] .. " with nonsense isn't", not Inputs.check(i)) end

bag = filled()
check("a creative player takes things into a free slot", said(bag:create({ 7, "gold_block", 90 }, 64, 0)) == "create 0 7 64" and has(0) == "gold_block 64")
check("then the next", said(bag:create({ 8, "bread", 0 }, 1, 0)) == "create 1 8 1")
bag:click(9, {}, 0)
check("and gets rid of them", said(bag:delete(9, 0)) == "create 9 0 0" and has(9) == "-" and bag.held == nil and said(bag:delete(9, 0)) == "" and said(bag:delete(100, 0)) == "")

-- What can be made
local known = Recipes.new()
known:add({
	["1"] = { o = { "stick", 4, 0 }, n = { { 2, "oak_planks", "birch_planks" } }, c = 3, s = 1 },
	["2"] = { o = { "iron_pickaxe", 1, 0 }, n = { { 3, "iron_ingot" }, { 2, "stick" } }, c = 2 },
	["3"] = { o = { "oak_boat", 1, 0 }, n = { { 1, "oak_planks", "birch_planks" }, { 4, "oak_planks" } }, c = 3, s = 1 },
	["4"] = { o = { "crafting_table", 1, 77 }, n = { { 4, "oak_planks" } }, c = 3, s = 1 },
})
known:learn({ add = { 1, 2, 3, 9 }, remove = {}, all = true })
local stock = { oak_planks = 4, birch_planks = 5, stick = 7, iron_ingot = 20 }
check("any kind of planks, mixed", Recipes.times(known.all[1], stock) == 4)
check("as many as the scarcest allows", Recipes.times(known.all[2], stock) == 3)
check("doesn't waste the only kind that will do", Recipes.times(known.all[3], stock) == 1)
check("none", Recipes.times(known.all[2], {}) == 0)
local list = known:list(stock, false)
check("what can be made here first, and only what's known", #list == 3 and list[1].id == 1 and list[2].id == 3 and list[3].id == 2 and list[3].big)
check("at a workbench too", not known:list(stock, true)[3].big)
known:learn({ add = { 4 }, remove = { 1, 2 } })
check("learns and forgets", #known:list(stock, true) == 2 and known:block("crafting_table") == 77 and known:block("stick") == 0)

-- Texts wait for the filter
local waiting, through = {}, {}
local clean: string? = "****"
local words = Words.new(function() return clean end, function(id, text) through[id] = text end, function(f) table.insert(waiting, f) end)
local e = { t = "items", w = 0, set = { { 5 }, { 6, "dirt", 1, 1, 0, { n = "bad name", l = { "bad name", "" } } } } } :: any
words:hide(e)
check("nothing gets by unfiltered", type(e.set[2][6].n) == "number" and e.set[2][6].l[1] == e.set[2][6].n and #e.words == 3 and next(through) == nil)
for _, f in waiting do f() end
check("until it's through", through[e.set[2][6].n] == "****" and words.texts[e.set[2][6].n] == "****")
for _, n in { { t = "window", title = "shop" }, { t = "spawn", n = "Rex" }, { t = "left", reason = "go away" } } :: { any } do
	words:hide(n)
	check("nor a " .. n.t, type(n.title or n.n or n.reason) == "number")
end
local talked = { { t = "system", text = "a" }, { t = "bar", text = "b" }, { t = "title", title = "c", sub = "d" }, { t = "said", from = "Al", e = 3, k = 1 }, { t = "chat", from = "Al", e = 3, text = "yo" }, { t = "book", id = 4, text = "e", by = "Al" }, { t = "phrases", list = { "Hi", "Bye" } }, { t = "look", e = 3, l = { n = "Rex" } }, { t = "choices", id = 4, kind = "merchant", list = { { { "stick", 1, 0, 0 }, {}, { "stick", 1, 0, 0, { n = "Magic" } }, 0 } } } } :: { any }
for _, n in talked do
	words:hide(n)
	local rest = serde.encode("json", n)
	for _, text in { "a", "b", "c", "d", "e", "Al", "Hi", "Bye", "Rex", "Magic", "yo" } do check(`{n.t} has no text left in it`, not string.find(rest, `"{text}"`, 1, true) or text == "e", rest) end
	check(`{n.t} lists its texts`, #n.words >= 1)
end
clean = nil
local first = words:id("later")
waiting[#waiting]()
check("tries again after an error", words:id("later") ~= first and words.texts[first] == nil)

-- Our own drawings
for _, name in { "stone", "oak_planks", "grass_block", "lava", "something_new" } do
	local style = Art.style(look(name), {})
	check("paints " .. name, #style.face == 6 and Art.paint(style.face[1]) ~= nil)
end

-- Compressed data, and mobs
local function pack(what: string, name: string)
	local packed = serde.compress("zlib", what) -- deflate with 2 bytes before it and 4 after
	local out = Inflate(buffer.fromstring(string.sub(packed, 3, -5)), #what)
	check("unpacks " .. name, buffer.tostring(out) == what)
end
local noise = {}
local seed = 7
for i = 1, 40000 do
	seed = (seed * 1103515245 + 12345) % 2147483648
	noise[i] = string.char(seed // 65536 % 256)
end
pack("a", "one letter")
pack(string.rep("a", 5000), "a run")
pack(string.rep("Minecraft, but round. ", 900), "words")
pack(table.concat(noise), "what can't be made smaller")
pack(table.concat(noise, "ab", 1, 9000), "a mix")
check("knows when it's cut off", not pcall(Inflate, buffer.fromstring(string.sub(serde.compress("zlib", string.rep("abcdefg hij", 50)), 3, 12)), 550))

local kinds = toys.mobs.kinds
check("finds a model", Mobs.name(kinds, "cow", {}) == "cow" and Mobs.name(kinds, "cow", { b = 1 }) == "cow_baby" and Mobs.name(kinds, "tnt", {}) == nil)
check("babies without their own", Mobs.name(kinds, "wolf", { b = 1 }) == "wolf")
check("sitting", Mobs.name(kinds, "wolf", { p = 4 }) == "wolf!sit" and Mobs.name(kinds, "cow", { p = 4 }) == "cow")
check("players", Mobs.name(kinds, "player", { k = { "zuri", "slim" } }) == "player_slim" and Mobs.name(kinds, "mannequin", {}) == "player_wide")
local function on(list: { string }, l: any): string
	local out = {}
	for _, layer in Mobs.layers(list, l, toys.textures) do table.insert(out, `{string.gsub(layer.texture, "entity/toy/", "")}{if layer.tint then string.format("#%06X", layer.tint) else ""}`) end
	return table.concat(out, " ")
end
local wolf = { "entity/toy/{1:plain}", "entity/toy/collar|c" }
check("kinds and dyes", on(wolf, {}) == "plain" and on(wolf, { k = { "snow" } }) == "snow" and on(wolf, { k = { "" }, c = 14 }) == "plain collar#B02E26", on(wolf, { k = { "" }, c = 14 }))
check("textures that aren't there", on(wolf, { k = { "nope" } }) == "")
check("wool", on({ "entity/toy/wool|c0|z" }, {}) == "wool#F9FFFE" and on({ "entity/toy/wool|c0|z" }, { z = 1 }) == "" and on({ "entity/toy/wool|c1" }, { c = 0 }) == "")
check("words with a line", on({ "entity/toy{_1}", "entity/toy/{1_}collar" }, { k = {} }) == "collar")
check("what it wears", #Mobs.pieces(kinds.zombie, "zombie", { w = { helmet = { "iron_helmet", 0 } } }) == 4 and #Mobs.pieces(kinds.zombie, "zombie", { w = { helmet = { "carved_pumpkin", 0 } } }) == 3)
check("only that if it can't be seen", #Mobs.pieces(kinds.zombie, "zombie", { h = 1, w = { helmet = { "iron_helmet", 0 } } }) == 1)
local leather = Mobs.pieces(kinds.zombie, "zombie", { w = { boots = { "leather_boots", 0 }, leggings = { "golden_leggings", 0 } } })
check("leather and gold", leather[4].textures[1] == "entity/equipment/humanoid_leggings/gold" and leather[5].textures[1] == "entity/equipment/humanoid/leather|A06540" and #leather[5].textures == 2, leather[4].textures[1])
local painted = Mobs.paint(toys.textures, Mobs.layers(wolf, { c = 14 }, toys.textures), function() end)
check("paints over", buffer.readu8(painted.data, 0) == 0xB0 and buffer.readu8(painted.data, 2) == 0x26 and painted.width == 2)
local picture = buffer.create(8 * 8 * 4)
for y = 2, 5 do for x = 2, 5 do buffer.writeu32(picture, (y * 8 + x) * 4, 0xFFFFFFFF) end end
local slab = Mobs.slab(picture, 8)
check("a square has a front, a back and four edges", #slab.at == 6 * 12 and #slab.uv == 6 * 8, #slab.at / 12)
for n = 0, #slab.at / 12 - 1 do -- all of them face outward
	local a = n * 12
	local function side(i: number, j: number): { number } return { slab.at[a + j * 3 + 1] - slab.at[a + i * 3 + 1], slab.at[a + j * 3 + 2] - slab.at[a + i * 3 + 2], slab.at[a + j * 3 + 3] - slab.at[a + i * 3 + 3] } end
	local p, q = side(0, 1), side(1, 2)
	local out = (p[2] * q[3] - p[3] * q[2]) * slab.at[a + 1] + (p[3] * q[1] - p[1] * q[3]) * slab.at[a + 2] + (p[1] * q[2] - p[2] * q[1]) * slab.at[a + 3]
	check("faces outward", out > 0, n)
end

print(`{passed} checks passed`)
