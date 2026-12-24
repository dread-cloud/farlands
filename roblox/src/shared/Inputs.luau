--!strict
-- What a player's own device may ask for. Devices can be hacked, so the Roblox server checks every
-- input here before passing it on. The plugin checks again (Gateway.checkInput), and Minecraft decides.
local Inputs = {}
Inputs.MAX = 40 -- in one message

local COUNT: { [string]: number } = { move = 6, use = 7, dig = 4, undig = 0, slot = 1, teleported = 1, respawn = 0 }

local function whole(n: number, low: number, high: number): boolean
	return n % 1 == 0 and n >= low and n <= high
end

-- A clean copy, or nil if anything about it is wrong.
function Inputs.check(input: any): { any }?
	if type(input) ~= "table" or type(input[1]) ~= "string" then return nil end
	local kind = input[1]
	local count = COUNT[kind]
	if not count or #input ~= count + 1 then return nil end
	local copy: { any } = { kind }
	for i = 2, count + 1 do
		local n = input[i]
		if type(n) ~= "number" or n ~= n or math.abs(n) > 3e7 then return nil end
		copy[i] = n
	end
	if kind == "move" and not whole(copy[7], 0, 15) then return nil end
	if (kind == "dig" or kind == "use") then
		if not (whole(copy[2], -3e7, 3e7) and whole(copy[3], -3e7, 3e7) and whole(copy[4], -3e7, 3e7) and whole(copy[5], 0, 5)) then return nil end
	end
	if kind == "slot" and not whole(copy[2], 0, 8) then return nil end
	if kind == "teleported" and not whole(copy[2], 0, 3e7) then return nil end
	return copy
end

-- Takes everything waiting in a queue. If the connection stalled and too much piled up, the oldest
-- steps are left out: arriving late in full would keep the player behind for good.
Inputs.MOST = 60 -- the plugin takes 80 per player in one request
function Inputs.take(queue: { { any } }): { { any } }
	local extra = #queue - Inputs.MOST
	local out = {}
	for _, input in queue do
		if extra > 0 and input[1] == "move" then
			extra -= 1
		elseif #out < Inputs.MOST then
			table.insert(out, input)
		end
	end
	table.clear(queue)
	return out
end

return Inputs
