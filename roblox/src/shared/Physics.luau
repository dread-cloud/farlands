--!strict
--!native
-- Minecraft's walking, jumping, stepping and swimming, one 1/20 s tick at a time, so the server agrees
-- with where Roblox says the player is. Adapted from Mineblox's Prediction.luau (MIT, see NOTICE.md).
-- Plain Luau, no Roblox calls. Yaw is Minecraft's, in degrees: 0 faces +z, 90 faces -x.
local World = require("./World")

export type Vec = { x: number, y: number, z: number }
export type State = { position: Vec, velocity: Vec, onGround: boolean, jumpDelay: number, blocked: boolean, fluid: string? }
export type Input = { forward: number, left: number, yaw: number, jump: boolean, sneak: boolean, sprint: boolean }

local Physics = {}
Physics.WIDTH = 0.6
Physics.HEIGHT = 1.8
Physics.EYE = 1.62
local STEP = 0.6
local HALF = Physics.WIDTH / 2

local function clip(a: { number }, b: { number }, axis: number, d: number): number
	for k = 1, 3 do
		if k ~= axis and (a[k + 3] <= b[k] + 1e-7 or a[k] >= b[k + 3] - 1e-7) then return d end
	end
	if d > 0 and a[axis + 3] <= b[axis] + 1e-7 then return math.min(d, b[axis] - a[axis + 3]) end
	if d < 0 and a[axis] >= b[axis + 3] - 1e-7 then return math.max(d, b[axis + 3] - a[axis]) end
	return d
end

local function slide(p: Vec, dx: number, dy: number, dz: number, boxes: { { number } }): (Vec, { number })
	local body = { p.x - HALF, p.y, p.z - HALF, p.x + HALF, p.y + Physics.HEIGHT, p.z + HALF }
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

function Physics.start(position: Vec): State
	return { position = table.clone(position), velocity = { x = 0, y = 0, z = 0 }, onGround = false, jumpDelay = 0, blocked = false }
end

function Physics.step(state: State, input: Input, world: World.World): State
	local p, v = state.position, table.clone(state.velocity)
	local bx, bz = math.floor(p.x), math.floor(p.z)
	-- Ground that hasn't arrived yet: hold still instead of falling through it.
	if world:get(bx, math.floor(p.y), bz) == nil then return state end

	local ground = state.onGround
	local fluid = world:look(world:get(bx, math.floor(p.y + 0.4), bz) or 0).fluid
	local forward, left = input.forward, input.left
	local length = math.sqrt(forward * forward + left * left)
	if length > 1 then
		forward /= length
		left /= length
	end
	forward *= 0.98
	left *= 0.98
	if input.sneak then
		forward *= 0.3
		left *= 0.3
	end
	local sprint = input.sprint and forward > 0 and not input.sneak

	local below = world:look(world:get(bx, math.floor(p.y - 0.5000001), bz) or 0).name
	local slip = if string.find(below, "ice", 1, true) then 0.98 else 0.6
	local drag = if ground then slip * 0.91 else 0.91
	local push = if fluid then 0.02
		elseif ground then 0.1 * (if sprint then 1.3 else 1) * (0.21600002 / slip ^ 3)
		else (if sprint then 0.025999999 else 0.02)

	for _, axis in { "x", "y", "z" } do
		if math.abs((v :: any)[axis]) < 0.003 then (v :: any)[axis] = 0 end
	end
	local yaw = math.rad(input.yaw)
	local sin, cos = math.sin(yaw), math.cos(yaw)
	local jumpDelay = math.max(0, state.jumpDelay - 1)
	if not input.jump then
		jumpDelay = 0
	elseif fluid then
		v.y += 0.04
	elseif ground and jumpDelay == 0 then
		v.y = 0.42
		jumpDelay = 10
		if sprint then
			v.x -= sin * 0.2
			v.z += cos * 0.2
		end
	end
	v.x += (left * cos - forward * sin) * push
	v.z += (forward * cos + left * sin) * push

	local boxes = world:solids(
		p.x - HALF + math.min(0, v.x) - 0.1, p.y + math.min(0, v.y) - STEP, p.z - HALF + math.min(0, v.z) - 0.1,
		p.x + HALF + math.max(0, v.x) + 0.1, p.y + Physics.HEIGHT + math.max(STEP, v.y), p.z + HALF + math.max(0, v.z) + 0.1)

	-- Sneaking never walks off an edge.
	if input.sneak and ground and v.y <= 0 then
		local function overEdge(dx: number, dz: number): boolean
			local _, m = slide({ x = p.x + dx, y = p.y, z = p.z + dz }, 0, -STEP, 0, boxes)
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

	local at, moved = slide(p, v.x, v.y, v.z, boxes)
	local hitGround = v.y < 0 and moved[2] ~= v.y
	if (ground or hitGround) and (moved[1] ~= v.x or moved[3] ~= v.z) then
		-- Walk up steps and slabs.
		local raised, rise = slide(p, 0, STEP, 0, boxes)
		local over, across = slide(raised, v.x, 0, v.z, boxes)
		local landed, fall = slide(over, 0, -rise[2] + (if ground then 0 else v.y), 0, boxes)
		if across[1] ^ 2 + across[3] ^ 2 > moved[1] ^ 2 + moved[3] ^ 2 then
			at = landed
			moved = { across[1], rise[2] + fall[2], across[3] }
			hitGround = true
		end
	end
	local blocked = moved[1] ~= v.x or moved[3] ~= v.z
	if moved[1] ~= v.x then v.x = 0 end
	if moved[3] ~= v.z then v.z = 0 end
	if moved[2] ~= v.y then v.y = 0 end

	if fluid then
		local slow = if fluid == "water" then 0.8 else 0.5
		v.x *= slow
		v.z *= slow
		v.y = v.y * slow - 0.02
		if blocked and input.jump then v.y = 0.3 end -- climb out onto the bank
	else
		v.x *= drag
		v.z *= drag
		v.y = (v.y - 0.08) * 0.98
	end
	return { position = at, velocity = v, onGround = hitGround, jumpDelay = jumpDelay, blocked = blocked, fluid = fluid }
end

return Physics
