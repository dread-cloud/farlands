--!strict
-- How far to draw, by how well the device keeps up: closer when it stutters, further again when there's
-- room to spare. Plain Luau, no Roblox calls.
local Quality = {}
Quality.__index = Quality
Quality.LEAST = 2 -- chunks
Quality.SLOW, Quality.SMOOTH = 28, 50 -- frames a second

function Quality.new(most: number)
	return setmetatable({ most = most, reach = most, ceiling = most, time = 0, frames = 0, bad = 0, good = 0, since = 0 }, Quality)
end
export type Quality = typeof(Quality.new(0))

function Quality.lower(self: Quality)
	self.reach = math.max(Quality.LEAST, self.reach - 1)
	self.ceiling = self.reach -- this much was too much, so don't bounce back to it straight away
	self.bad, self.good, self.since = 0, 0, 0
end

-- Call every frame. Returns whether the reach changed.
function Quality.frame(self: Quality, dt: number): boolean
	if dt > 1 then return false end -- the window was in the background
	self.time += dt
	self.frames += 1
	self.since += dt
	if self.time < 2 then return false end
	local fps = self.frames / self.time
	self.time, self.frames = 0, 0
	self.bad = if fps < Quality.SLOW then self.bad + 1 else 0
	self.good = if fps > Quality.SMOOTH then self.good + 1 else 0
	if self.since > 120 then self.ceiling = self.most end
	if self.bad >= 2 and self.reach > Quality.LEAST then
		self:lower()
		return true
	elseif self.good >= 5 and self.reach < self.ceiling then
		self.reach += 1
		self.good = 0
		return true
	end
	return false
end

return Quality
