--!strict
--!native
-- Minecraft's walking, jumping, stepping, bouncing, swimming, climbing, flying and gliding, one 1/20 s tick at a time, so the server agrees
-- with where Roblox says the player is. Adapted from Mineblox's Prediction.luau (MIT, see NOTICE.md).
-- Plain Luau, no Roblox calls. Yaw is Minecraft's, in degrees: 0 faces +z, 90 faces -x.
local World = require("./World")

export type Vec = { x: number, y: number, z: number }
export type State = {
	position: Vec, velocity: Vec, onGround: boolean, jumpDelay: number, blocked: boolean,
	fluid: string?, -- what they're in
	pose: string, -- stand, sneak, swim (or crawl), glide or spin
	tall: number,
	sprint: boolean, swimming: boolean,
	wet: boolean, -- their eyes are in water
	gliding: boolean, opened: boolean?, -- with an elytra; and whether they spread its wings this tick
	held: boolean?, -- the jump button was down
	stuck: Vec?, -- how much slower a cobweb or so makes the next tick
	snow: boolean, -- touches powder snow
	fall: number, -- how far they've fallen
	support: { number }?, -- the block they stand on
	spin: number, -- for how many more ticks a trident with Riptide spins them
}
export type Input = {
	forward: number, left: number, yaw: number, pitch: number?, jump: boolean, sneak: boolean, sprint: boolean, flying: boolean?,
}
-- What the server says about this player: how fast they walk and fly, the strength of effects on them, from 1, and Minecraft's
-- attributes where they aren't as usual. glider: wears something to glide with. rockets: how many pull them.
-- boots: they don't sink into powder snow. hot: lava flows fast here
export type Pace = {
	speed: number, fly: number, jump_boost: number?, levitation: number?, slow_falling: number?, dolphins_grace: number?, glider: number?, rockets: number?,
	boots: number?, hot: number?, gravity: number?, jump_strength: number?, step_height: number?, sneaking_speed: number?, movement_efficiency: number?,
	using: number?, -- how much of their speed what they use leaves them
	water_movement_efficiency: number?, friction_modifier: number?, air_drag_modifier: number?, bounciness: number?,
}

local Physics = {}
Physics.WIDTH = 0.6
Physics.HEIGHT = 1.8
Physics.EYE = 1.62
local TALL: { [string]: number } = { stand = 1.8, sneak = 1.5, swim = 0.6, glide = 0.6, spin = 0.6 }
local EYES: { [string]: number } = { stand = 1.62, sneak = 1.27, swim = 0.4, glide = 0.4, spin = 0.4 }
Physics.USUAL = { speed = 0.1, fly = 0.05 } :: Pace
local CLIMB: { [string]: boolean } = { ladder = true, vine = true, scaffolding = true, weeping_vines = true, weeping_vines_plant = true, twisting_vines = true, twisting_vines_plant = true, cave_vines = true, cave_vines_plant = true }
-- What stops someone who glides; they fly right through other things that can be climbed
local STOPS: { [string]: boolean } = { ladder = true, scaffolding = true }
local STUCK: { [string]: Vec } = { cobweb = { x = 0.25, y = 0.05, z = 0.25 }, sweet_berry_bush = { x = 0.8, y = 0.75, z = 0.8 }, powder_snow = { x = 0.9, y = 1.5, z = 0.9 } }
local HALF = Physics.WIDTH / 2

local function clip(a: { number }, b: { number }, axis: number, d: number): number
	for k = 1, 3 do
		if k ~= axis and (a[k + 3] <= b[k] + 1e-7 or a[k] >= b[k + 3] - 1e-7) then return d end
	end
	if d > 0 and a[axis + 3] <= b[axis] + 1e-7 then return math.min(d, b[axis] - a[axis + 3]) end
	if d < 0 and a[axis] >= b[axis + 3] - 1e-7 then return math.max(d, b[axis + 3] - a[axis]) end
	return d
end

local function slide(p: Vec, dx: number, dy: number, dz: number, boxes: { { number } }, half: number, tall: number): (Vec, { number })
	local body = { p.x - half, p.y, p.z - half, p.x + half, p.y + tall, p.z + half }
	local want = { dx, dy, dz }
	local moved = { 0, 0, 0 }
	-- Minecraft's order: up/down first, then the longer of the two sideways directions.
	local order = if math.abs(dx) < math.abs(dz) then { 2, 3, 1 } else { 2, 1, 3 }
	for _, axis in order do
		local d = want[axis]
		if d ~= 0 then
			for _, b in boxes do
				d = clip(body, b, axis, d)
			end
			if math.abs(d) < 1e-7 then d = 0 end
			body[axis] += d
			body[axis + 3] += d
			moved[axis] = d
		end
	end
	return { x = p.x + moved[1], y = p.y + moved[2], z = p.z + moved[3] }, moved
end

-- Moves a body of any size as far as it can go, up steps no higher than `step`. Returns where it ends up, how far that
-- is, and whether it came down on something.
function Physics.advance(p: Vec, v: Vec, boxes: { { number } }, half: number, tall: number, step: number, ground: boolean): (Vec, { number }, boolean)
	local at, moved = slide(p, v.x, v.y, v.z, boxes, half, tall)
	local landed = v.y < 0 and moved[2] ~= v.y
	if step > 0 and (ground or landed) and (moved[1] ~= v.x or moved[3] ~= v.z) then
		local raised, rise = slide(p, 0, step, 0, boxes, half, tall)
		local over, across = slide(raised, v.x, 0, v.z, boxes, half, tall)
		local down, fall = slide(over, 0, -rise[2] + (if ground then 0 else v.y), 0, boxes, half, tall)
		if across[1] ^ 2 + across[3] ^ 2 > moved[1] ^ 2 + moved[3] ^ 2 then return down, { across[1], rise[2] + fall[2], across[3] }, true end
	end
	return at, moved, landed
end

-- Standing still somewhere. Being put somewhere else doesn't fold someone's wings: `before` is how they were.
function Physics.start(position: Vec, before: State?): State
	local new: any = if before then table.clone(before) else { jumpDelay = 0, pose = "stand", tall = Physics.HEIGHT, sprint = false, swimming = false, wet = false, gliding = false, spin = 0 }
	new.position, new.velocity = table.clone(position), { x = 0, y = 0, z = 0 }
	new.onGround, new.blocked, new.snow, new.fall, new.opened, new.stuck, new.support = false, false, false, 0, nil, nil, nil
	return new
end

-- How high their eyes are above their feet
function Physics.eye(state: State): number
	return EYES[state.pose]
end

-- A trident with Riptide throws them where they look
function Physics.riptide(state: State, yaw: number, pitch: number, strength: number, world: World.World): State
	local new = table.clone(state)
	local flat, v = math.cos(math.rad(pitch)), state.velocity
	new.velocity = { x = v.x - math.sin(math.rad(yaw)) * flat * strength, y = v.y - math.sin(math.rad(pitch)) * strength, z = v.z + math.cos(math.rad(yaw)) * flat * strength }
	new.spin = 20
	if state.onGround then
		local p = state.position
		new.position = slide(p, 0, 1.2, 0, world:solids(p.x - HALF, p.y, p.z - HALF, p.x + HALF, p.y + state.tall + 1.2, p.z + HALF), HALF, state.tall)
		new.onGround = false
	end
	return new
end

-- Where an elytra takes them next. Looking down trades height for speed, looking up speed for height.
local function glide(v: Vec, yaw: number, pitch: number, gravity: number)
	local lean, flat = math.rad(pitch), math.cos(math.rad(pitch))
	local lift = flat * flat
	local x, z = -math.sin(yaw), math.cos(yaw)
	local speed = math.sqrt(v.x * v.x + v.z * v.z)
	v.y += gravity * (0.75 * lift - 1)
	if flat > 1e-6 then
		if v.y < 0 then
			local gain = v.y * -0.1 * lift
			v.x += x * gain
			v.y += gain
			v.z += z * gain
		end
		if lean < 0 then
			local gain = speed * -math.sin(lean) * 0.04
			v.x -= x * gain
			v.y += gain * 3.2
			v.z -= z * gain
		end
		v.x += (x * speed - v.x) * 0.1
		v.z += (z * speed - v.z) * 0.1
	end
	v.x *= 0.99
	v.y *= 0.98
	v.z *= 0.99
end

-- Which block holds them up: the closest one that touches their feet
local function supports(world: World.World, at: Vec, who: World.Who): { number }?
	local best: { number }?, least = nil, math.huge
	local x0, z0, x1, z1 = at.x - HALF, at.z - HALF, at.x + HALF, at.z + HALF
	for y = math.floor(at.y - 1e-6) - 1, math.floor(at.y - 1e-6) do
		for x = math.floor(x0), math.floor(x1) do
			for z = math.floor(z0), math.floor(z1) do
				for _, b in world:body(x, y, z, who) do
					if x + b[1] < x1 and x + b[4] > x0 and z + b[3] < z1 and z + b[6] > z0 and y + b[2] < at.y and y + b[5] > at.y - 1e-6 then
						local far = (x + 0.5 - at.x) ^ 2 + (y + 0.5 - at.y) ^ 2 + (z + 0.5 - at.z) ^ 2
						if far < least then best, least = { x, y, z }, far end
						break
					end
				end
			end
		end
	end
	return best
end

-- The look of the block that's `deep` under their feet, going by what holds them up
local function under(world: World.World, at: Vec, support: { number }?, deep: number): World.Look
	local x, y, z = math.floor(at.x), math.floor(at.y - deep), math.floor(at.z)
	if support then
		x, z = support[1], support[3]
		local name = world:look(world:get(x, support[2], z) or 0).name
		if string.find(name, "_wall$") or string.find(name, "_fence_gate$") or (deep <= 0.5 and string.find(name, "_fence$")) then y = support[2] end
	end
	return world:look(world:get(x, y, z) or 0)
end

function Physics.step(state: State, input: Input, world: World.World, given: Pace?): State
	local pace = given or Physics.USUAL
	local flying = input.flying == true
	local p, v = state.position, table.clone(state.velocity)
	local bx, by, bz = math.floor(p.x), math.floor(p.y), math.floor(p.z)
	-- Ground that hasn't arrived yet: hold still instead of falling through it.
	if world:get(bx, by, bz) == nil then return state end

	local yaw, pitch = math.rad(input.yaw), math.rad(input.pitch or 0)
	local sin, cos = math.sin(yaw), math.cos(yaw)
	local ground, tall = state.onGround, state.tall
	local here = world:look(world:get(bx, by, bz) or 0)
	local inside = here.name
	local who: World.Who = { feet = p.y, sneak = input.sneak, fall = state.fall, boots = pace.boots ~= nil }

	-- What they're in, how deep, and where it carries them
	local water, lava, wet = 0, 0, false
	do
		local x0, y0, z0, x1, y1, z1 = p.x - HALF + 0.001, p.y + 0.001, p.z - HALF + 0.001, p.x + HALF - 0.001, p.y + tall - 0.001, p.z + HALF - 0.001
		local eyes = p.y + EYES[state.pose]
		water, lava = world:current(v, x0, y0, z0, x1, y1, z1, p.y, true, flying, pace.hot ~= nil)
		local fluid, high = world:fluid(bx, math.floor(eyes), bz)
		wet = fluid == "water" and eyes <= math.floor(eyes) + high
	end
	local inWater, inLava = water > 0, lava > 0
	local fluid = if flying then nil elseif inWater then "water" elseif inLava then "lava" else nil
	local swimming = not flying and state.sprint and inWater and (state.swimming or (state.wet and here.fluid == "water"))

	local function fits(at: Vec, height: number): boolean
		local x0, y0, z0, x1, y1, z1 = at.x - HALF + 1e-7, at.y + 1e-7, at.z - HALF + 1e-7, at.x + HALF - 1e-7, at.y + height - 1e-7, at.z + HALF - 1e-7
		for _, b in world:solids(x0, y0, z0, x1, y1, z1, who) do
			if x0 < b[4] and x1 > b[1] and y0 < b[5] and y1 > b[2] and z0 < b[6] and z1 > b[3] then return false end
		end
		return true
	end
	local sneaks = not flying and not swimming and (input.sneak or tall < Physics.HEIGHT) and fits(p, TALL.sneak) and (input.sneak or not fits(p, Physics.HEIGHT))
	local slow = sneaks or (state.pose == "swim" and not inWater) -- or crawls

	-- Out of blocks they got stuck in
	for _, c in { { -0.21, 0.21 }, { -0.21, -0.21 }, { 0.21, -0.21 }, { 0.21, 0.21 } } do
		local x, z = p.x + c[1], p.z + c[2]
		local cx, cz = math.floor(x), math.floor(z)
		local function shut(ax: number, az: number): boolean
			for y = by, math.ceil(p.y + tall - 1e-7) - 1 do
				if world:chokes(ax, y, az) then return true end
			end
			return false
		end
		if shut(cx, cz) then
			local least, way = math.huge, nil
			for _, d in { { -1, 0, x - cx }, { 1, 0, 1 - (x - cx) }, { 0, -1, z - cz }, { 0, 1, 1 - (z - cz) } } do
				if d[3] < least and not shut(cx + d[1], cz + d[2]) then least, way = d[3], d end
			end
			if way then
				if way[1] ~= 0 then v.x = 0.1 * way[1] else v.z = 0.1 * way[2] end
			end
		end
	end

	local forward, left = input.forward, input.left
	-- Running, and the kind of swimming that's like it
	local sprint = input.sprint and not pace.using and (not inWater or wet or state.wet or flying or swimming)
		and (if swimming then forward > 0 or ground or input.sneak else forward > 0 and (not slow or state.wet) and (not state.gliding or state.wet or state.sprint))

	-- Jumping in the air spreads the wings
	local gliding, opened = state.gliding, false
	local may = pace.glider ~= nil and not flying and not pace.levitation
	local function climbable(at: Vec): boolean
		local x, y, z = math.floor(at.x), math.floor(at.y), math.floor(at.z)
		local look = world:look(world:get(x, y, z) or 0)
		if CLIMB[look.name] then return not gliding or STOPS[look.name] == true end
		-- An open trapdoor carries a ladder on
		if not string.find(look.name, "_trapdoor$") or not string.find(look.properties or "", "open=true", 1, true) then return false end
		local below = world:look(world:get(x, y - 1, z) or 0)
		return below.name == "ladder" and string.match(below.properties or "", "facing=(%a+)") == string.match(look.properties or "", "facing=(%a+)")
	end
	if input.jump and not state.held and not gliding and may and not ground and not inWater and not inLava and not climbable(p) then
		gliding, opened = true, true
	end
	if gliding and STOPS[inside] and not fluid then gliding = false end
	local soaring = gliding and not fluid
	if gliding then
		local flat = math.cos(pitch)
		local x, y, z = -sin * flat, -math.sin(pitch), cos * flat
		for _ = 1, pace.rockets or 0 do
			v.x += x * 0.1 + (x * 1.5 - v.x) * 0.5
			v.y += y * 0.1 + (y * 1.5 - v.y) * 0.5
			v.z += z * 0.1 + (z * 1.5 - v.z) * 0.5
		end
	end

	if inWater and input.sneak and not flying then v.y -= 0.04 end
	if flying then v.y += ((if input.jump then 1 else 0) - (if input.sneak then 1 else 0)) * pace.fly * 3 end
	if v.x * v.x + v.z * v.z < 9e-6 then v.x, v.z = 0, 0 end
	if math.abs(v.y) < 0.003 then v.y = 0 end

	local length = math.sqrt(forward * forward + left * left)
	if length > 0 then
		if length > 1 then
			forward /= length
			left /= length
			length = 1
		end
		local most, least = math.max(math.abs(forward), math.abs(left)), math.min(math.abs(forward), math.abs(left))
		local by1 = 0.98 * (pace.using or 1) * (if slow then pace.sneaking_speed or 0.3 else 1)
		by1 = math.min(length * by1 * math.sqrt(1 + (least / most) ^ 2), 1) / length -- diagonally isn't slower
		forward *= by1
		left *= by1
	end

	local usual = pace.gravity or 0.08
	local function gravity(): number
		return if pace.slow_falling and v.y <= 0 then math.min(usual, 0.01) else usual
	end
	local shallow = if EYES[state.pose] < 0.4 then 0 else 0.4
	local jumpDelay = math.max(0, state.jumpDelay - 1)
	if not input.jump or flying then
		jumpDelay = 0
	elseif inWater and not (ground and (if inLava then lava else water) <= shallow) then
		v.y += 0.04
	elseif inLava and not (ground and lava <= shallow) then
		v.y += 0.04
	elseif ground and jumpDelay == 0 then
		local factor = here.jump or under(world, p, state.support, 0.500001).jump or 1
		v.y = math.max(v.y, (pace.jump_strength or 0.42) * factor + 0.1 * (pace.jump_boost or 0))
		jumpDelay = 10
		if sprint then
			v.x -= sin * 0.2
			v.z += cos * 0.2
		end
	end

	if swimming then
		local up = -math.sin(pitch)
		if up <= 0 or input.jump or world:look(world:get(bx, math.floor(p.y + 0.9), bz) or 0).fluid then
			v.y += (up - v.y) * (if up < -0.2 then 0.085 else 0.06)
		end
	end
	local lifted = v.y -- flying keeps it

	-- Where they push
	local speed = pace.speed * (if sprint then 1.3 else 1)
	local function lasting(friction: number, more: number?): number
		return math.clamp(1 - (1 - friction) * (more or 1), 0, 1)
	end
	local slip = if ground then lasting(under(world, p, state.support, 0.500001).slip or 0.6, pace.friction_modifier) else 1
	local push, drag = 0.02, if sprint then 0.9 else 0.8
	if inWater and fluid then
		local walks = (pace.water_movement_efficiency or 0) * (if ground then 1 else 0.5)
		drag += (0.54600006 - drag) * walks
		push += (speed - push) * walks
		if pace.dolphins_grace then drag = 0.96 end
	elseif not fluid then
		push = if flying then pace.fly * (if sprint then 2 else 1)
			elseif ground then (if slip > 0.6 then speed * (0.21600002 / slip ^ 3) else speed)
			else (if sprint then 0.025999999 else 0.02)
	end
	local falling, weight = v.y <= 0, gravity()
	if soaring then
		glide(v, yaw, input.pitch or 0, weight)
	else
		v.x += (left * cos - forward * sin) * push
		v.z += (forward * cos + left * sin) * push
	end
	if not fluid and not soaring and climbable(p) then
		v.x, v.z = math.clamp(v.x, -0.15, 0.15), math.clamp(v.z, -0.15, 0.15)
		v.y = math.max(v.y, if input.sneak and not flying and inside ~= "scaffolding" then 0 else -0.15)
	end

	-- Moving
	local d: Vec = table.clone(v)
	local stuck = state.stuck
	if stuck and not flying then
		d.x, d.y, d.z = d.x * stuck.x, d.y * stuck.y, d.z * stuck.z
		v.x, v.y, v.z = 0, 0, 0
	end
	local high = pace.step_height or 0.6
	local boxes = world:solids(
		p.x - HALF + math.min(0, d.x) - 0.1, p.y + math.min(0, d.y) - high, p.z - HALF + math.min(0, d.z) - 0.1,
		p.x + HALF + math.max(0, d.x) + 0.1, p.y + math.max(tall, Physics.HEIGHT) + math.max(high, d.y), p.z + HALF + math.max(0, d.z) + 0.1, who)
	-- Sneaking never walks off an edge.
	if input.sneak and not flying and ground and d.y <= 0 then
		local function overEdge(dx: number, dz: number): boolean
			local _, m = slide({ x = p.x + dx, y = p.y, z = p.z + dz }, 0, -high, 0, boxes, HALF, tall)
			return m[2] == -high
		end
		local function shrink(n: number): number
			return if math.abs(n) <= 0.05 then 0 else n - math.sign(n) * 0.05
		end
		while d.x ~= 0 and overEdge(d.x, 0) do d.x = shrink(d.x) end
		while d.z ~= 0 and overEdge(0, d.z) do d.z = shrink(d.z) end
		while d.x ~= 0 and d.z ~= 0 and overEdge(d.x, d.z) do
			d.x = shrink(d.x)
			d.z = shrink(d.z)
		end
	end
	local at, moved, landed = Physics.advance(p, d, boxes, HALF, tall, high, ground)
	local blocked = moved[1] ~= d.x or moved[3] ~= d.z
	who.feet = at.y
	local support = if landed then supports(world, at, who) else nil
	local on = under(world, at, support, 0.2)
	local bouncy = if input.sneak then 0 else pace.bounciness or 0
	if moved[1] ~= d.x then v.x *= -bouncy end
	if moved[3] ~= d.z then v.z *= -bouncy end
	if moved[2] ~= d.y then
		local back = bouncy
		if landed then back = if -v.y > gravity() and not input.sneak and on.name ~= "honey_block" then math.max(bouncy, on.bounce or 0) else 0 end
		if back > 0 and v.y ~= 0 then
			local part = moved[2] / v.y
			v.y = (part * gravity() - v.y) * (1 - part * 0.02) * back
		else v.y = 0 end
	end
	local nx, ny, nz = math.floor(at.x), math.floor(at.y), math.floor(at.z)
	local now = world:look(world:get(nx, ny, nz) or 0)
	if not flying and not gliding then
		local factor = now.drag or (if now.name == "water" or now.name == "bubble_column" then nil else under(world, at, support, 0.500001).drag) or 1
		factor += (1 - factor) * (pace.movement_efficiency or 0)
		v.x *= factor
		v.z *= factor
	end

	-- Slowing down, and falling
	if soaring then
		-- its own drag has been
	elseif fluid then
		if inWater then
			if blocked and climbable(at) then v.y = 0.2 end
			v.x *= drag
			v.y *= 0.8
			v.z *= drag
		elseif lava <= shallow then
			v.x *= 0.5
			v.y *= 0.8
			v.z *= 0.5
		else
			v.x *= 0.5
			v.y *= 0.5
			v.z *= 0.5
		end
		if (inWater or lava <= shallow) and weight ~= 0 and not sprint then
			if falling and math.abs(v.y - 0.005) >= 0.003 and math.abs(v.y - weight / 16) < 0.003 then v.y = -0.003 else v.y -= weight / 16 end
		end
		if not inWater then v.y -= weight / 4 end
		if blocked then -- climb out onto the bank
			local over = { x = at.x + v.x, y = p.y + v.y + 0.6, z = at.z + v.z }
			if fits(over, tall) and not world:wet(over.x - HALF, over.y, over.z - HALF, over.x + HALF, over.y + tall, over.z + HALF) then v.y = 0.3 end
		end
	else
		if (blocked or input.jump) and (climbable(at) or (state.snow and pace.boots)) then v.y = 0.2 end
		local air = lasting(0.91, pace.air_drag_modifier)
		v.x *= slip * air
		v.z *= slip * air
		local lift = pace.levitation
		if lift then v.y += (0.05 * lift - v.y) * 0.2 else v.y -= gravity() end
		v.y *= lasting(0.98, pace.air_drag_modifier)
	end
	if flying then v.y = lifted * 0.6 end

	-- What the blocks they touched do to them
	local fall = if landed or fluid or flying or climbable(at) or pace.slow_falling or pace.levitation then 0 else math.max(0, state.fall - moved[2])
	if landed and on.name == "slime_block" and math.abs(v.y) < 0.1 and not input.sneak then
		local by1 = 0.4 + math.abs(v.y) * 0.2
		v.x *= by1
		v.z *= by1
	end
	local slowed: Vec?, snow = nil, false
	do
		local seen: { [string]: boolean } = {}
		local from = { p.x, p.y, p.z }
		for _, axis in if math.abs(d.x) < math.abs(d.z) then { 2, 3, 1 } else { 2, 1, 3 } do
			local to = table.clone(from)
			to[axis] += moved[axis]
			for y = math.floor(math.min(from[2], to[2]) + 1e-5), math.floor(math.max(from[2], to[2]) + tall - 1e-5) do
				for x = math.floor(math.min(from[1], to[1]) - HALF + 1e-5), math.floor(math.max(from[1], to[1]) + HALF - 1e-5) do
					for z = math.floor(math.min(from[3], to[3]) - HALF + 1e-5), math.floor(math.max(from[3], to[3]) + HALF - 1e-5) do
						local block = world:look(world:get(x, y, z) or 0)
						local name = block.name
						if not block.touch or seen[x .. "," .. y .. "," .. z] then continue end
						seen[x .. "," .. y .. "," .. z] = true
						if name == "powder_snow" then
							snow = true
							fall = 0
							if now.name == name then slowed = STUCK[name] end
						elseif STUCK[name] then
							slowed = STUCK[name]
							fall = 0
						elseif name == "bubble_column" and not flying then
							local above = world:look(world:get(x, y + 1, z) or 0)
							local top, down = #above.solid == 0 and not above.fluid, string.find(block.properties or "", "drag=true", 1, true) ~= nil
							v.y = if down then math.max(if top then -0.9 else -0.3, v.y - 0.03) else math.min(if top then 1.8 else 0.7, v.y + (if top then 0.1 else 0.06))
							fall = 0
						elseif name == "honey_block" and not landed and at.y <= y + 0.9375 - 1e-7 then
							local before = v.y / 0.98 + 0.08
							if before < -0.08 and (math.abs(x + 0.5 - at.x) + 1e-7 > 0.4375 + HALF or math.abs(z + 0.5 - at.z) + 1e-7 > 0.4375 + HALF) then
								if before < -0.13 then
									v.x *= -0.05 / before
									v.z *= -0.05 / before
								end
								v.y = (-0.05 - 0.08) * 0.98
								fall = 0
							end
						end
					end
				end
			end
			from = to
		end
	end
	-- Others who stand in the same place push them away
	if not climbable(at) then world:shove(v, at, HALF, tall) end

	local spin = if blocked then 0 else math.max(0, state.spin - 1)
	if gliding and (landed or not may) then gliding = false end
	-- As tall as they want to be, if there's room
	local want = if swimming then "swim" elseif gliding then "glide" elseif spin > 0 then "spin" elseif input.sneak and not flying then "sneak" else "stand"
	local pose = state.pose
	if fits(at, TALL.swim) then
		pose = if TALL[want] == TALL.swim or fits(at, TALL[want]) then want elseif fits(at, TALL.sneak) then "sneak" else "swim"
	end
	return {
		position = at, velocity = v, onGround = landed, jumpDelay = jumpDelay, blocked = blocked, fluid = fluid, pose = pose, tall = TALL[pose], sprint = sprint, swimming = swimming,
		wet = wet, gliding = gliding, opened = opened or nil, held = input.jump, stuck = slowed, snow = snow, fall = fall, support = support, spin = spin,
	}
end

return Physics
