--!strict
-- Decides what fingers on the screen mean, the way Minecraft Bedrock does: a tap uses or places, holding
-- still mines (and keeps mining while that finger moves), and dragging looks around. Fingers on buttons and
-- on the movement stick never get here. Plain Luau, no Roblox calls. Positions are pixels, times seconds.
local Touch = {}
Touch.__index = Touch
Touch.HOLD = 0.3 -- this long without moving is a hold
Touch.MOVE = 14 -- further than this is a drag; thumbs wobble

type Finger = { x: number, y: number, startX: number, startY: number, since: number, kind: string }

function Touch.new()
	return setmetatable({ fingers = {} :: { [any]: Finger }, holding = nil :: any }, Touch)
end
export type Touch = typeof(Touch.new())

function Touch.began(self: Touch, id: any, x: number, y: number, now: number)
	self.fingers[id] = { x = x, y = y, startX = x, startY = y, since = now, kind = "new" }
end

function Touch.moved(self: Touch, id: any, x: number, y: number)
	local f = self.fingers[id]
	if not f then return end
	f.x, f.y = x, y
	if f.kind == "new" and math.max(math.abs(x - f.startX), math.abs(y - f.startY)) > Touch.MOVE then f.kind = "look" end
end

-- Where the tap was, if lifting this finger was one.
function Touch.ended(self: Touch, id: any, now: number): (number?, number?)
	local f = self.fingers[id]
	self.fingers[id] = nil
	if self.holding == id then self.holding = nil end
	if f and f.kind == "new" and now - f.since < Touch.HOLD then return f.x, f.y end
	return nil, nil
end

-- Where a finger is being held down, if one is.
function Touch.held(self: Touch, now: number): (number?, number?)
	if not self.holding then
		for id, f in self.fingers do
			if f.kind == "new" and now - f.since >= Touch.HOLD then
				f.kind = "hold"
				self.holding = id
				break
			end
		end
	end
	local f = self.fingers[self.holding]
	if f then return f.x, f.y end
	return nil, nil
end

function Touch.clear(self: Touch)
	table.clear(self.fingers)
	self.holding = nil
end

return Touch
