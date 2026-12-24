--!strict
-- Which block the player is looking at, which side, and where on it. Plain Luau, no Roblox calls.
local World = require("./World")

export type Hit = { x: number, y: number, z: number, face: number, at: { number }, distance: number, state: number }

local Aim = {}
-- Minecraft's face numbers: 0 down, 1 up, 2 north (-z), 3 south (+z), 4 west (-x), 5 east (+x)
Aim.STEP = { [0] = { 0, -1, 0 }, { 0, 1, 0 }, { 0, 0, -1 }, { 0, 0, 1 }, { -1, 0, 0 }, { 1, 0, 0 } }
local LOW = { 4, 0, 2 } -- the face hit when moving up x, y, z

local function hitBox(o: { number }, d: { number }, b: { number }, limit: number): (number?, number)
	local near, far, face = 0, limit, -1
	for i = 1, 3 do
		if math.abs(d[i]) < 1e-9 then
			if o[i] < b[i] or o[i] > b[i + 3] then return nil, -1 end
		else
			local t0, t1 = (b[i] - o[i]) / d[i], (b[i + 3] - o[i]) / d[i]
			local side = LOW[i]
			if t0 > t1 then
				t0, t1 = t1, t0
				side += 1
			end
			if t0 > near then near, face = t0, side end
			far = math.min(far, t1)
			if near > far then return nil, -1 end
		end
	end
	return if face < 0 then nil else near, face
end

-- `direction` must have length 1.
function Aim.find(world: World.World, origin: { number }, direction: { number }, reach: number): Hit?
	local cell = { math.floor(origin[1]), math.floor(origin[2]), math.floor(origin[3]) }
	local step, delta, nextT = {}, {}, {}
	for i = 1, 3 do
		local d = direction[i]
		step[i] = if d > 0 then 1 elseif d < 0 then -1 else 0
		delta[i] = if d == 0 then math.huge else math.abs(1 / d)
		nextT[i] = if d == 0 then math.huge else (cell[i] + (if d > 0 then 1 else 0) - origin[i]) / d
	end
	local t = 0
	while t <= reach do
		local state = world:get(cell[1], cell[2], cell[3])
		if state and state ~= 0 then
			local look = world:look(state)
			if not look.fluid or #look.solid > 0 then
				local best: number?, bestFace: number = nil, -1
				for _, b in look.seen do
					local hit, face = hitBox(origin, direction, {
						cell[1] + b[1], cell[2] + b[2], cell[3] + b[3], cell[1] + b[4], cell[2] + b[5], cell[3] + b[6],
					}, reach)
					if hit and (not best or hit < best) then best, bestFace = hit, face end
				end
				if best then
					local at = {}
					for i = 1, 3 do
						at[i] = math.clamp(origin[i] + direction[i] * best - cell[i], 0, 1)
					end
					return { x = cell[1], y = cell[2], z = cell[3], face = bestFace, at = at, distance = best, state = state }
				end
			end
		end
		local axis = if nextT[1] < nextT[2] then (if nextT[1] < nextT[3] then 1 else 3) else (if nextT[2] < nextT[3] then 2 else 3)
		t = nextT[axis]
		cell[axis] += step[axis]
		nextT[axis] += delta[axis]
	end
	return nil
end

return Aim
