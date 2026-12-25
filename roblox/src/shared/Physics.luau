--!strict
--!native
-- Minecraft's walking, jumping, stepping, swimming, climbing, flying and gliding, one 1/20 s tick at a time, so the server agrees
-- with where Roblox says the player is. Adapted from Mineblox's Prediction.luau (MIT, see NOTICE.md).
-- Plain Luau, no Roblox calls. Yaw is Minecraft's, in degrees: 0 faces +z, 90 faces -x.
local World = require("./World")

export type Vec = { x: number, y: number, z: number }
export type State = {
	position: Vec, velocity: Vec, onGround: boolean, jumpDelay: number, blocked: boolean, fluid: string?,
	tall: number, -- 1.8, 1.5 when sneaking, 0.6 when gliding or crawling
	gliding: boolean, opened: boolean?, -- with an elytra; and whether they spread its wings this tick
	held: boolean?, -- the jump button was down
}
export type Input = { forward: number, left: number, yaw: number, pitch: number?, jump: boolean, sneak: boolean, sprint: boolean, flying: boolean? }
-- What the server says about this player: how fast they walk and fly, and the strength of effects on them, from 1
export type Pace = { speed: number, fly: number, jump_boost: number?, levitation: number?, slow_falling: number?, glider: number?, rockets: number? } -- wears something to glide with; how many rockets pull them

local Physics = {}
Physics.WIDTH = 0.6
Physics.HEIGHT = 1.8
Physics.EYE = 1.62
local LOW, FLAT = 1.5, 0.6 -- sneaking, and gliding or crawling
Physics.USUAL = { speed = 0.1, fly = 0.05 } :: Pace
local STEP = 0.6
local CLIMB: { [string]: boolean } = { ladder = true, vine = true, scaffolding = true, weeping_vines = true, weeping_vines_plant = true, twisting_vines = true, twisting_vines_plant = true, cave_vines = true, cave_vines_plant = true }
-- What stops someone who glides; they fly right through other things that can be climbed
local STOPS: { [string]: boolean } = { ladder = true, scaffolding = true }
local STICKY: { [string]: boolean } = { soul_sand = true, honey_block = true }
Physics.STICKY = STICKY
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
	return {
		position = table.clone(position), velocity = { x = 0, y = 0, z = 0 }, onGround = false, jumpDelay = 0, blocked = false,
		tall = if before then before.tall else Physics.HEIGHT, gliding = before ~= nil and before.gliding, held = before ~= nil and before.held,
	}
end

-- How high their eyes are above their feet
function Physics.eye(state: State): number
	return if state.tall == FLAT then 0.4 elseif state.tall == LOW then 1.27 else Physics.EYE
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

function Physics.step(state: State, input: Input, world: World.World, given: Pace?): State
	local pace = given or Physics.USUAL
	local flying = input.flying == true
	local p, v = state.position, table.clone(state.velocity)
	local bx, bz = math.floor(p.x), math.floor(p.z)
	-- Ground that hasn't arrived yet: hold still instead of falling through it.
	if world:get(bx, math.floor(p.y), bz) == nil then return state end

	local ground = state.onGround
	local fluid = if flying then nil else world:look(world:get(bx, math.floor(p.y + 0.4), bz) or 0).fluid
	local inside = world:look(world:get(bx, math.floor(p.y), bz) or 0).name
	local yaw = math.rad(input.yaw)
	local pitch = input.pitch or 0

	-- Jumping in the air spreads the wings
	local gliding, opened = state.gliding, false
	local may = pace.glider ~= nil and not flying and not pace.levitation
	if input.jump and not state.held and not gliding and may and not ground and not fluid and not CLIMB[inside] then
		gliding, opened = true, true
	end
	if gliding and STOPS[inside] and not fluid then gliding = false end
	local soaring = gliding and not fluid
	if gliding then
		local x, y, z = -math.sin(yaw) * math.cos(math.rad(pitch)), -math.sin(math.rad(pitch)), math.cos(yaw) * math.cos(math.rad(pitch))
		for _ = 1, pace.rockets or 0 do
			v.x += x * 0.1 + (x * 1.5 - v.x) * 0.5
			v.y += y * 0.1 + (y * 1.5 - v.y) * 0.5
			v.z += z * 0.1 + (z * 1.5 - v.z) * 0.5
		end
	end

	local tall = state.tall
	local climbing = not flying and not fluid and not soaring and CLIMB[inside] == true
	local sneak = input.sneak and not flying and not soaring
	local forward, left = input.forward, input.left
	local length = math.sqrt(forward * forward + left * left)
	if length > 1 then
		forward /= length
		left /= length
	end
	forward *= 0.98
	left *= 0.98
	if sneak or (tall < Physics.HEIGHT and not gliding and not flying and not fluid) then -- or there's no room to stand up
		forward *= 0.3
		left *= 0.3
	end
	local sprint = input.sprint and forward > 0 and not sneak

	local below = world:look(world:get(bx, math.floor(p.y - 0.5000001), bz) or 0).name
	local slip = if string.find(below, "ice", 1, true) then 0.98 else 0.6
	local drag = if ground then slip * 0.91 else 0.91
	local push = if fluid then 0.02
		elseif flying then pace.fly * (if sprint then 2 else 1)
		elseif ground then pace.speed * (if sprint then 1.3 else 1) * (0.21600002 / slip ^ 3)
		else (if sprint then 0.025999999 else 0.02)

	for _, axis in { "x", "y", "z" } do
		if math.abs((v :: any)[axis]) < 0.003 then (v :: any)[axis] = 0 end
	end
	local sin, cos = math.sin(yaw), math.cos(yaw)
	local jumpDelay = math.max(0, state.jumpDelay - 1)
	if flying then
		v.y += ((if input.jump then 1 else 0) - (if input.sneak then 1 else 0)) * pace.fly * 3
	elseif not input.jump then
		jumpDelay = 0
	elseif soaring then
		jumpDelay = 0
	elseif fluid then
		v.y += 0.04
	elseif ground and jumpDelay == 0 then
		v.y = 0.42 + 0.1 * (pace.jump_boost or 0)
		jumpDelay = 10
		if sprint then
			v.x -= sin * 0.2
			v.z += cos * 0.2
		end
	end
	if soaring then
		glide(v, yaw, pitch, if pace.slow_falling and v.y <= 0 then 0.01 else 0.08)
	else
		v.x += (left * cos - forward * sin) * push
		v.z += (forward * cos + left * sin) * push
	end

	if climbing then
		v.x, v.z = math.clamp(v.x, -0.15, 0.15), math.clamp(v.z, -0.15, 0.15)
		v.y = math.max(v.y, if sneak and inside ~= "scaffolding" then 0 else -0.15)
	elseif inside == "cobweb" and not flying then
		v.x, v.y, v.z = v.x * 0.25, v.y * 0.05, v.z * 0.25
	end
	local rising = v.y

	local boxes = world:solids(
		p.x - HALF + math.min(0, v.x) - 0.1, p.y + math.min(0, v.y) - STEP, p.z - HALF + math.min(0, v.z) - 0.1,
		p.x + HALF + math.max(0, v.x) + 0.1, p.y + math.max(tall, Physics.HEIGHT) + math.max(STEP, v.y), p.z + HALF + math.max(0, v.z) + 0.1)

	-- Sneaking never walks off an edge.
	if sneak and ground and v.y <= 0 then
		local function overEdge(dx: number, dz: number): boolean
			local _, m = slide({ x = p.x + dx, y = p.y, z = p.z + dz }, 0, -STEP, 0, boxes, HALF, tall)
			return m[2] == -STEP
		end
		local function shrink(n: number): number
			return if math.abs(n) <= 0.05 then 0 else n - math.sign(n) * 0.05
		end
		while v.x ~= 0 and overEdge(v.x, 0) do v.x = shrink(v.x) end
		while v.z ~= 0 and overEdge(0, v.z) do v.z = shrink(v.z) end
		while v.x ~= 0 and v.z ~= 0 and overEdge(v.x, v.z) do
			v.x = shrink(v.x)
			v.z = shrink(v.z)
		end
	end

	local at, moved, hitGround = Physics.advance(p, v, boxes, HALF, tall, STEP, ground)
	local blocked = moved[1] ~= v.x or moved[3] ~= v.z
	if moved[1] ~= v.x then v.x = 0 end
	if moved[3] ~= v.z then v.z = 0 end
	if moved[2] ~= v.y then v.y = 0 end

	if hitGround and STICKY[below] and not soaring then
		v.x *= 0.4
		v.z *= 0.4
	end
	if climbing and (blocked or input.jump) then v.y = 0.2 end
	if inside == "cobweb" and not flying then v.x, v.y, v.z = 0, 0, 0 end

	if flying then
		v.x *= 0.91
		v.z *= 0.91
		v.y = rising * 0.6
	elseif soaring then
		-- its own drag has been
	elseif fluid then
		local slow = if fluid == "water" then 0.8 else 0.5
		v.x *= slow
		v.z *= slow
		v.y = v.y * slow - 0.02
		if blocked and input.jump then v.y = 0.3 end -- climb out onto the bank
	else
		v.x *= drag
		v.z *= drag
		local lift = pace.levitation
		if lift then
			v.y += (0.05 * lift - v.y) * 0.2
		else
			v.y -= if pace.slow_falling and v.y <= 0 then 0.01 else 0.08
		end
		v.y *= 0.98
	end

	if gliding and (hitGround or not may) then gliding = false end
	-- As tall as they want to be, if there's room
	local want = if gliding then FLAT elseif sneak then LOW else Physics.HEIGHT
	if want ~= tall or want ~= FLAT then
		local function fits(height: number): boolean
			local body = { at.x - HALF, at.y, at.z - HALF, at.x + HALF, at.y + height, at.z + HALF }
			for _, b in world:solids(body[1], body[2], body[3], body[4], body[5], body[6]) do
				if body[1] < b[4] - 1e-7 and body[4] > b[1] + 1e-7 and body[2] < b[5] - 1e-7 and body[5] > b[2] + 1e-7 and body[3] < b[6] - 1e-7 and body[6] > b[3] + 1e-7 then return false end
			end
			return true
		end
		tall = if fits(want) then want elseif want > LOW and fits(LOW) then LOW elseif fits(FLAT) then FLAT else tall
	end
	return { position = at, velocity = v, onGround = hitGround, jumpDelay = jumpDelay, blocked = blocked, fluid = fluid, tall = tall, gliding = gliding, opened = opened or nil, held = input.jump }
end

return Physics
