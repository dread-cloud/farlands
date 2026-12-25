--!strict
-- What a player's own device may ask for. Devices can be hacked, so the Roblox server checks every
-- input here before passing it on. The plugin checks again (Gateway.checkInput), and Minecraft decides.
local Inputs = {}
Inputs.MAX = 40 -- in one message

local COUNT: { [string]: number } = { move = 6, ride = 7, leap = 1, inside = 0, glide = 1, watch = 1, use = 7, use2 = 7, dig = 4, undig = 0, slot = 1, teleported = 1, respawn = 0, hit = 1, swing = 0, stab = 0, interact = 1, interact2 = 1, item = 0, item2 = 0, release = 0, drop = 1, swap = 0,
	press = 3, quick = 2, carry = 4, throw = 3, make = 3, close = 1, pick = 3, power = 3, page = 2, create = 3, fly = 1, copy = 3, phrase = 1, name = 2 }
local WINDOWS: { [string]: boolean } = { press = true, quick = true, carry = true, throw = true, make = true, close = true, pick = true, power = true, page = true, create = true, fly = true, phrase = true, watch = true }
local LAST: { [string]: number } = { carry = 2, pick = 2, power = 6, page = 200, create = 99, press = 1, throw = 1, make = 1, fly = 1, phrase = 24, watch = 2 } -- the most its last number can be

-- What they want to see the outcome of right away
Inputs.HURRIED = { hit = true, stab = true, use = true, use2 = true, item = true, item2 = true, interact = true, interact2 = true, dig = true, press = true, quick = true, carry = true, make = true, pick = true } :: { [string]: boolean }

local function whole(n: number, low: number, high: number): boolean
	return n % 1 == 0 and n >= low and n <= high
end

-- Plain text of at most that many letters: no line breaks, and none of Minecraft's colour codes
function Inputs.text(s: any, most: number): boolean
	if type(s) ~= "string" then return false end
	local letters = utf8.len(s)
	return letters ~= nil and letters <= most and #s <= most * 2 and not string.find(s, "%c") and not string.find(s, "\u{A7}", 1, true)
end

-- What they wrote on a sign: where, which side, and its four lines, 0 for those that stay as they were
local function sign(input: any): { any }?
	if #input ~= 9 then return nil end
	for i = 2, 4 do
		if type(input[i]) ~= "number" or not whole(input[i], -3e7, 3e7) then return nil end
	end
	if input[5] ~= 0 and input[5] ~= 1 then return nil end
	for i = 6, 9 do
		if input[i] ~= 0 and not Inputs.text(input[i], Inputs.LINE) then return nil end
	end
	return table.clone(input)
end

-- What they wrote in a book: its title if it's done or 0, how many pages it has, then those they changed: which, text, ...
local function book(input: any): { any }?
	local pages = input[3]
	if #input < 3 or #input % 2 == 0 or type(pages) ~= "number" or not whole(pages, 0, 100) or #input > 3 + pages * 2 then return nil end
	if input[2] ~= 0 and not (Inputs.text(input[2], 32) and string.find(input[2], "%S")) then return nil end
	for i = 4, #input, 2 do
		local page = input[i + 1]
		if type(input[i]) ~= "number" or not whole(input[i], 0, pages - 1) or type(page) ~= "string" then return nil end
		if not Inputs.text((string.gsub(page, "\n", "")), Inputs.PAGE) or #page > Inputs.PAGE * 2 or (utf8.len(page) or math.huge) > Inputs.PAGE then return nil end
	end
	return table.clone(input)
end
Inputs.LINE, Inputs.PAGE = 45, 800 -- letters; Minecraft has room for no more

-- A clean copy, or nil if anything about it is wrong.
function Inputs.check(input: any): { any }?
	if type(input) ~= "table" or type(input[1]) ~= "string" then return nil end
	local kind = input[1]
	if kind == "sign" then return sign(input) elseif kind == "book" then return book(input) end
	local count = COUNT[kind]
	if not count or #input ~= count + 1 then return nil end
	local copy: { any } = { kind }
	if kind == "name" then -- the only text: what to call an item. The server also has Roblox check it
		if type(input[2]) ~= "number" or not whole(input[2], 0, 100000) or not Inputs.text(input[3], 50) then return nil end
		return { kind, input[2], input[3] }
	end
	for i = 2, count + 1 do
		local n = input[i]
		if type(n) ~= "number" or n ~= n or math.abs(n) > (if kind == "hit" or kind == "interact" or kind == "interact2" then 2 ^ 31 else 3e7) then return nil end
		copy[i] = n
	end
	if kind == "move" and not whole(copy[7], 0, 15) then return nil end
	if kind == "ride" and not whole(copy[8], 0, 511) then return nil end
	if kind == "leap" and not whole(copy[2], 0, 100) then return nil end
	if kind == "dig" or kind == "use" or kind == "use2" or kind == "copy" then
		if not (whole(copy[2], -3e7, 3e7) and whole(copy[3], -3e7, 3e7) and whole(copy[4], -3e7, 3e7)) then return nil end
		if kind ~= "copy" and not whole(copy[5], 0, 5) then return nil end
	end
	if kind == "slot" and not whole(copy[2], 0, 8) then return nil end
	if (kind == "hit" or kind == "interact" or kind == "interact2") and not whole(copy[2], 0, 2 ^ 31 - 1) then return nil end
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
