--!strict
--!native
-- What the player steers, moved the way Minecraft moves it, one 1/20 s tick at a time: boats, horses, camels, pigs,
-- striders, nautiluses and happy ghasts. Whoever steers decides where it goes; the server only checks. Things that
-- drive themselves, like minecarts, just come from the server.
-- Plain Luau, no Roblox calls. Yaw is Minecraft's: 0 faces +z, 90 faces -x.
local Physics = require("./Physics")
local World = require("./World")

type Vec = Physics.Vec
-- See docs/protocol.md, `ride`. `by` is only there while the player steers it.
export type Mount = {
	e: number, k: string, seat: { number }, wide: number, tall: number, at: { number }, by: string?, bag: number?,
	speed: number?, jump: number?, step: number?, sits: number?, cold: number?, boost: { number }?,
}
export type Input = { forward: number, left: number, yaw: number, pitch: number, jump: boolean, sprint: boolean }
export type State = {
	position: Vec, velocity: Vec, yaw: number, ground: boolean,
	place: string?, turning: number, -- boats: what it's in or on, and how fast it turns
	held: boolean, charge: number, power: number, ready: number, rest: number, -- a leap: the button, for how long, how strong (0 to 1), waiting to be made, and how long until the next
	leap: number?, -- let go this tick, this strong (0 to 100)
	sits: boolean, wait: number, -- camels take a while to get up
	boosts: number, boosted: number?, boostFor: number, -- pigs and striders
}

local Ride = {}
local BOAT_GRAVITY = 0.04

function Ride.start(m: Mount): State
	return {
		position = { x = m.at[1], y = m.at[2], z = m.at[3] }, velocity = { x = 0, y = 0, z = 0 }, yaw = m.at[4], ground = false,
		place = nil, turning = 0, held = false, charge = 0, power = 0, ready = 0, rest = 0, leap = nil,
		sits = m.sits == 1, wait = 0, boosts = if m.boost then m.boost[1] else 0, boosted = nil, boostFor = 0,
	}
end

-- The server had something new to say about it
function Ride.update(s: State, before: Mount, m: Mount)
	if m.sits ~= before.sits then
		if m.sits == 1 then
			s.sits, s.wait = true, 40
		elseif s.sits then
			s.sits, s.wait = false, 52
		end
	end
	if m.boost and m.boost[1] ~= s.boosts then
		s.boosts, s.boosted, s.boostFor = m.boost[1], 0, m.boost[2]
	end
end

-- Where the rider's feet are
function Ride.seat(m: Mount, at: Vec, yaw: number): Vec
	local sin, cos = math.sin(math.rad(yaw)), math.cos(math.rad(yaw))
	local x, y, z = m.seat[1], m.seat[2], m.seat[3]
	return { x = at.x + x * cos - z * sin, y = at.y + y, z = at.z + z * cos + x * sin }
end

-- The highest surface of a fluid among the blocks from y0 up to y1 under the body
local function surface(world: World.World, fluid: string, p: Vec, half: number, y0: number, y1: number): number?
	local top: number? = nil
	for y = math.floor(y0), math.ceil(y1) - 1 do
		for z = math.floor(p.z - half), math.ceil(p.z + half) - 1 do
			for x = math.floor(p.x - half), math.ceil(p.x + half) - 1 do
				local kind, high = world:fluid(x, y, z)
				if kind == fluid and (not top or y + high > top) then top = y + high end
			end
		end
	end
	return top
end

local function boxesAround(world: World.World, p: Vec, v: Vec, half: number, tall: number, step: number): { World.Box }
	return world:solids(
		p.x - half + math.min(0, v.x) - 0.1, p.y + math.min(0, v.y) - math.max(step, 0.1), p.z - half + math.min(0, v.z) - 0.1,
		p.x + half + math.max(0, v.x) + 0.1, p.y + tall + math.max(step, v.y), p.z + half + math.max(0, v.z) + 0.1)
end

local function free(boxes: { World.Box }, p: Vec, half: number, tall: number): boolean
	for _, b in boxes do
		if p.x + half > b[1] + 1e-7 and p.x - half < b[4] - 1e-7 and p.y + tall > b[2] + 1e-7 and p.y < b[5] - 1e-7 and p.z + half > b[3] + 1e-7 and p.z - half < b[6] - 1e-7 then return false end
	end
	return true
end

---------------------------------------------------------------- boats

-- What the boat is in or on, and the water's height or how slippery the ground is
local function placeOf(world: World.World, p: Vec, half: number, tall: number): (string, number)
	local top = p.y + tall
	local under: string? = nil
	for y = math.floor(top), math.ceil(top + 0.001) - 1 do
		for z = math.floor(p.z - half), math.ceil(p.z + half) - 1 do
			for x = math.floor(p.x - half), math.ceil(p.x + half) - 1 do
				local kind, high, still = world:fluid(x, y, z)
				if kind == "water" and top + 0.001 < y + high then
					if not still then return "flowing", top end
					under = "under"
				end
			end
		end
	end
	if under then return under, top end
	local water = surface(world, "water", p, half, p.y, p.y + 0.001)
	if water and p.y < water then return "water", water end
	local slip, count = 0, 0
	for z = math.floor(p.z - half), math.ceil(p.z + half) - 1 do
		for x = math.floor(p.x - half), math.ceil(p.x + half) - 1 do
			for y = math.floor(p.y - 0.001) - 1, math.floor(p.y) do -- fences reach into the block above them
				local look = world:look(world:get(x, y, z) or 0)
				if look.name == "lily_pad" then continue end
				for _, b in look.solid do
					if p.x + half > x + b[1] and p.x - half < x + b[4] and p.z + half > z + b[3] and p.z - half < z + b[6] and p.y > y + b[2] and p.y - 0.001 < y + b[5] then
						slip += look.slip or 0.6
						count += 1
						break
					end
				end
			end
		end
	end
	if count > 0 then return "land", slip / count end
	return "air", 0
end

local function boat(s: State, m: Mount, i: Input, world: World.World)
	local p, v = s.position, s.velocity
	local half, tall = m.wide / 2, m.tall
	local place, amount = placeOf(world, p, half, tall)
	world:current(v, p.x - half + 0.001, p.y + 0.001, p.z - half + 0.001, p.x + half - 0.001, p.y + tall - 0.001, p.z + half - 0.001, p.y, false, false, false)
	if s.place == "air" and (place == "water" or place == "under" or place == "flowing") then
		-- Splash: from now on it floats
		local top = p.y + tall
		local above = math.ceil(top - v.y) + 1
		for y = math.floor(top), math.ceil(top - v.y) - 1 do
			local high = surface(world, "water", p, half, y, y + 0.5) or y
			if high < y + 1 then
				above = high
				break
			end
		end
		local to = { x = p.x, y = above - tall + 0.101, z = p.z }
		if free(boxesAround(world, to, { x = 0, y = 0, z = 0 }, half, tall, 0), to, half, tall) then
			p = to
			v.y = 0
		end
		place = "water"
	else
		local slow, lift, fall = 0.9, 0, -BOAT_GRAVITY
		if place == "water" then lift = (amount - p.y) / tall
		elseif place == "flowing" then fall = -0.0007
		elseif place == "under" then lift, slow = 0.01, 0.45
		elseif place == "land" then slow = amount end
		v.x *= slow
		v.z *= slow
		v.y += fall
		s.turning *= slow
		if lift > 0 then v.y = (v.y + lift * (BOAT_GRAVITY / 0.65)) * 0.75 end
	end
	s.place = place

	local ahead, back, left, right = i.forward > 0.3, i.forward < -0.3, i.left > 0.3, i.left < -0.3
	local push = 0
	if left then s.turning -= 1 end
	if right then s.turning += 1 end
	if left ~= right and not ahead and not back then push += 0.005 end
	s.yaw += s.turning
	if ahead then push += 0.04 end
	if back then push -= 0.005 end
	local yaw = math.rad(s.yaw)
	v.x -= math.sin(yaw) * push
	v.z += math.cos(yaw) * push

	local boxes = boxesAround(world, p, v, half, tall, 0)
	local at, moved, ground = Physics.advance(p, v, boxes, half, tall, 0, s.ground)
	if moved[1] ~= v.x then v.x = 0 end
	if moved[2] ~= v.y then v.y = 0 end
	if moved[3] ~= v.z then v.z = 0 end
	s.position, s.ground = at, ground
end

---------------------------------------------------------------- animals

local JUMPS: { [string]: boolean } = { horse = true, camel = true, nautilus = true }

-- Holding the button gathers strength; letting go leaps
local function gather(s: State, by: string, i: Input)
	s.leap = nil
	if not JUMPS[by] or s.sits or s.wait > 0 or s.rest > 0 then
		s.power = 0
	else
		if s.charge < 0 then
			s.charge += 1
			if s.charge == 0 then s.power = 0 end
		end
		if s.held and not i.jump then
			s.charge = -10
			local power = math.floor(s.power * 100)
			s.leap = power
			if by ~= "camel" or s.ground then s.ready = if power >= 90 then 1 else 0.4 + 0.4 * power / 90 end
		elseif i.jump and not s.held then
			s.charge, s.power = 0, 0
		elseif s.held then
			s.charge += 1
			s.power = if s.charge < 10 then s.charge * 0.1 else 0.8 + 2 / (s.charge - 9) * 0.1
		end
	end
	s.held = i.jump
end

local function animal(s: State, m: Mount, i: Input, world: World.World)
	local by = m.by :: string
	local p, v = s.position, s.velocity
	local half, tall = m.wide / 2, m.tall
	local step = math.max(1, m.step or 0)
	local speed = m.speed or 0
	s.rest = math.max(0, s.rest - 1)
	s.wait = math.max(0, s.wait - 1)
	if by == "horse" or by == "camel" or by == "pig" then
		world:current(v, p.x - half + 0.001, p.y + 0.001, p.z - half + 0.001, p.x + half - 0.001, p.y + tall - 0.001, p.z + half - 0.001, p.y, false, false, false)
	end
	for _, axis in { "x", "y", "z" } do
		if math.abs((v :: any)[axis]) < 0.003 then (v :: any)[axis] = 0 end
	end
	gather(s, by, i)

	-- What the rider wants
	local forward, side, up = i.forward * 0.98, i.left * 0.98, 0
	local pitch, turn = math.rad(i.pitch), (i.yaw - s.yaw + 180) % 360 - 180
	if by == "pig" or by == "strider" then
		forward, side = 1, 0
		s.yaw = i.yaw
	elseif by == "horse" or by == "camel" then
		side *= 0.5
		if by == "camel" then
			if forward > 0 and s.sits and s.wait == 0 then s.sits, s.wait = false, 52 end
			if s.sits or s.wait > 0 then
				forward, side, turn = 0, 0, 0
				if s.ground then v.x, v.z = 0, 0 end
			end
		end
		if forward <= 0 then forward *= 0.25 end
		s.yaw += turn
	else
		if forward ~= 0 then
			local back = if forward < 0 then -0.5 else 1
			forward, up = math.cos(pitch) * back, -math.sin(pitch) * back
		end
		if by == "ghast" then
			if i.jump then up += 0.5 end
			local scale = 3.9 * speed
			forward, side, up = forward * scale, side * scale, up * scale
			s.yaw += turn * 0.08
		else
			s.yaw += turn * 0.5
		end
	end
	local yaw = math.rad(s.yaw)
	local sin, cos = math.sin(yaw), math.cos(yaw)

	local lava = surface(world, "lava", p, half, p.y, p.y + tall)
	local water = surface(world, "water", p, half, p.y, p.y + tall)
	local deep = if water then water - p.y else 0
	local onLava = by == "strider" and lava ~= nil and lava > p.y
	local swims = deep > 0

	-- A leap that was waiting for the ground
	if s.ready > 0 and (s.ground or by == "nautilus") then
		if by == "horse" then
			v.y = (m.jump or 0) * s.ready
			if forward > 0 then
				v.x -= 0.4 * sin * s.ready
				v.z += 0.4 * cos * s.ready
			end
		elseif by == "camel" then
			v.x -= sin * 22.2222 * s.ready * speed
			v.z += cos * 22.2222 * s.ready * speed
			v.y += 1.4285 * s.ready * (m.jump or 0)
			s.rest = 55
		else
			local far = (if swims then 1.2 else 0.5) * s.ready * speed
			local look = math.rad(i.yaw)
			v.x -= math.sin(look) * math.cos(pitch) * far
			v.y -= math.sin(pitch) * far
			v.z += math.cos(look) * math.cos(pitch) * far
			s.rest = 40
		end
		s.ready = 0
	end

	if by == "camel" and i.sprint and s.rest == 0 then speed += 0.1 end
	local boosted = s.boosted
	if boosted then
		boosted += 1
		s.boosted = if boosted > s.boostFor then nil else boosted
	end
	local extra = if s.boosted then 1 + 1.15 * math.sin(s.boosted / s.boostFor * math.pi) else 1
	if by == "pig" then speed *= 0.225 * extra
	elseif by == "strider" then speed *= (if m.cold then 0.35 else 0.55) * extra
	elseif by == "nautilus" then speed *= if swims then 0.0325 else 0.02
	elseif by == "ghast" then speed *= 5 / 3 end

	local below = world:look(world:get(math.floor(p.x), math.floor(p.y - 0.5000001), math.floor(p.z)) or 0)
	local slip = if s.ground then below.slip or 0.6 else 1
	local flies = by == "ghast" or (by == "nautilus" and swims)
	local wades = not flies and (swims or (lava ~= nil and lava > p.y and not onLava))
	local push = if flies then speed
		elseif wades then 0.02
		elseif not s.ground then speed * 0.1
		elseif slip > 0.6 then speed * (0.21600002 / slip ^ 3)
		else speed
	local length = math.sqrt(forward * forward + side * side + up * up)
	if length > 1 then push /= length end
	v.x += (side * cos - forward * sin) * push
	v.y += up * push
	v.z += (forward * cos + side * sin) * push

	local boxes = boxesAround(world, p, v, half, tall, step)
	if by == "strider" then -- it walks on lava
		for y = math.floor(p.y + math.min(0, v.y)) - 1, math.floor(p.y) do
			if p.y < y + 0.5 - 1e-5 then continue end
			for z = math.floor(p.z - half + math.min(0, v.z)), math.floor(p.z + half + math.max(0, v.z)) do
				for x = math.floor(p.x - half + math.min(0, v.x)), math.floor(p.x + half + math.max(0, v.x)) do
					local kind, _, still = world:fluid(x, y, z)
					if kind == "lava" and still and world:fluid(x, y + 1, z) ~= "lava" then table.insert(boxes, { x, y, z, x + 1, y + 0.5, z + 1 }) end
				end
			end
		end
	end
	local at, moved, ground = Physics.advance(p, v, boxes, half, tall, step, s.ground)
	local blocked = moved[1] ~= v.x or moved[3] ~= v.z
	if moved[1] ~= v.x then v.x = 0 end
	if moved[3] ~= v.z then v.z = 0 end
	if moved[2] ~= v.y then v.y = 0 end
	if ground and below.drag then
		v.x *= below.drag
		v.z *= below.drag
	end

	if flies then
		local slow = if by == "ghast" then (if swims then 0.8 elseif lava and lava > p.y then 0.5 else 0.91) else 0.9
		v.x, v.y, v.z = v.x * slow, v.y * slow, v.z * slow
	elseif wades then
		local slow = if not swims then 0.5 elseif m.k == "skeleton_horse" then 0.96 else 0.8
		v.x *= slow
		v.z *= slow
		v.y = if swims then v.y * 0.8 - 0.005 else v.y * 0.5 - 0.02
		if blocked then -- onto the bank
			local over = { x = at.x + v.x, y = p.y + v.y + 0.6, z = at.z + v.z }
			local wet = surface(world, "water", over, half, over.y, over.y + tall)
			if not (wet and wet > over.y) and free(boxesAround(world, over, { x = 0, y = 0, z = 0 }, half, tall, 0), over, half, tall) then v.y = 0.3 end
		end
		if swims and deep > 0.4 and (by == "horse" or by == "camel") then v.y += 0.04 end
	else
		v.x *= slip * 0.91
		v.z *= slip * 0.91
		v.y = (v.y - 0.08) * 0.98
	end
	if onLava and lava then
		local x, y, z = math.floor(at.x), math.floor(at.y), math.floor(at.z)
		if at.y >= y + 0.5 - 1e-5 and world:fluid(x, y + 1, z) ~= "lava" then ground = true
		else v.x, v.y, v.z = v.x * 0.5, v.y * 0.5 + 0.05, v.z * 0.5 end
	end
	s.position, s.ground = at, ground
end

function Ride.step(before: State, m: Mount, input: Input, world: World.World): State
	local p = before.position
	-- Ground that hasn't arrived yet: hold still
	if not m.by or world:get(math.floor(p.x), math.floor(p.y), math.floor(p.z)) == nil then return before end
	local s = table.clone(before)
	s.velocity = table.clone(before.velocity)
	if m.by == "boat" then boat(s, m, input, world) else animal(s, m, input, world) end
	return s
end

return Ride
