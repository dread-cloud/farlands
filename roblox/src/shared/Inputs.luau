--!strict
-- What a player's own device may ask for. Devices can be hacked, so the Roblox server checks every
-- input here before passing it on. The plugin checks again (Gateway.checkInput), and Minecraft decides.
local Inputs = {}
Inputs.MAX = 40 -- in one message

local COUNT: { [string]: number } = { move = 6, ride = 7, leap = 1, inside = 0, glide = 1, use = 7, dig = 4, undig = 0, slot = 1, teleported = 1, respawn = 0, hit = 1, interact = 1, item = 0, release = 0, drop = 1, swap = 0,
	press = 3, quick = 2, carry = 4, throw = 3, make = 3, close = 1, pick = 3, power = 3, page = 2, create = 3, fly = 1, copy = 3, phrase = 1, name = 2 }
local WINDOWS: { [string]: boolean } = { press = true, quick = true, carry = true, throw = true, make = true, close = true, pick = true, power = true, page = true, create = true, fly = true, phrase = true }
local LAST: { [string]: number } = { carry = 2, pick = 2, power = 6, page = 200, create = 99, press = 1, throw = 1, make = 1, fly = 1, phrase = 24 } -- the most its last number can be

local function whole(n: number, low: number, high: number): boolean
	return n % 1 == 0 and n >= low and n <= high
end

-- Plain text of at most that many letters: no line breaks, and none of Minecraft's colour codes
function Inputs.text(s: any, most: number): boolean
	if type(s) ~= "string" then return false end
	local letters = utf8.len(s)
	return letters ~= nil and letters <= most and #s <= most * 2 and not string.find(s, "%c") and not string.find(s, "\u{A7}", 1, true)
end

-- A clean copy, or nil if anything about it is wrong.
function Inputs.check(input: any): { any }?
	if type(input) ~= "table" or type(input[1]) ~= "string" then return nil end
	local kind = input[1]
	local count = COUNT[kind]
	if not count or #input ~= count + 1 then return nil end
	local copy: { any } = { kind }
	if kind == "name" then -- the only text: what to call an item. The server also has Roblox check it
		if type(input[2]) ~= "number" or not whole(input[2], 0, 100000) or not Inputs.text(input[3], 50) then return nil end
		return { kind, input[2], input[3] }
	end
	for i = 2, count + 1 do
		local n = input[i]
		if type(n) ~= "number" or n ~= n or math.abs(n) > (if kind == "hit" or kind == "interact" then 2 ^ 31 else 3e7) then return nil end
		copy[i] = n
	end
	if kind == "move" and not whole(copy[7], 0, 15) then return nil end
	if kind == "ride" and not whole(copy[8], 0, 511) then return nil end
	if kind == "leap" and not whole(copy[2], 0, 100) then return nil end
	if kind == "dig" or kind == "use" or kind == "copy" then
		if not (whole(copy[2], -3e7, 3e7) and whole(copy[3], -3e7, 3e7) and whole(copy[4], -3e7, 3e7)) then return nil end
		if kind ~= "copy" and not whole(copy[5], 0, 5) then return nil end
	end
	if kind == "slot" and not whole(copy[2], 0, 8) then return nil end
	if (kind == "hit" or kind == "interact") and not whole(copy[2], 0, 2 ^ 31 - 1) then return nil end
	if kind == "drop" and not whole(copy[2], 0, 1) then return nil end
	if WINDOWS[kind] then -- all whole and small: a window, slots or a recipe, and which or how many
		for i = 2, count + 1 do
			if not whole(copy[i], 0, 100000) then return nil end
		end
		if LAST[kind] and copy[count + 1] > LAST[kind] then return nil end
	end
	if (kind == "teleported" or kind == "glide") and not whole(copy[2], 0, 3e7) then return nil end
	return copy
end

-- Takes everything waiting in a queue. If the connection stalled and too much piled up, the oldest
-- steps are left out: arriving late in full would keep the player behind for good.
Inputs.MOST = 60 -- the plugin takes 80 per player in one request
function Inputs.take(queue: { { any } }): { { any } }
	local extra = #queue - Inputs.MOST
	local out = {}
	for _, input in queue do
		if extra > 0 and (input[1] == "move" or input[1] == "ride") then
			extra -= 1
		elseif #out < Inputs.MOST then
			table.insert(out, input)
		end
	end
	table.clear(queue)
	return out
end

return Inputs
