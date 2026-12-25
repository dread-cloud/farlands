--!strict
-- Talks to the Farlands plugin: one request carries every player on this Roblox server, both ways.
-- `post` and the JSON functions are passed in, so this runs outside Roblox too.
export type Player = { id: string, name: string, attempt: number, inputs: { any } }
type Post = (body: string) -> (boolean, number, string)

local Bridge = {}
Bridge.__index = Bridge
Bridge.VERSION = 3
Bridge.PER_SECOND = 7 -- Roblox allows 500 requests a minute; this is 420
Bridge.MOST_PER_SECOND, Bridge.SPARE = 7.5, 4 -- with those that go early because someone clicked: at most 454 in a minute

function Bridge.new(post: Post, encode: (any) -> string, decode: (string) -> any)
	return setmetatable({
		post = post, encode = encode, decode = decode,
		batch = 0, ack = 0, retry = nil :: string?, failures = 0, waitUntil = 0, problem = nil :: string?,
		spare = Bridge.SPARE, looked = 0, nextAt = 0, -- see due
	}, Bridge)
end
export type Bridge = typeof(Bridge.new(nil :: any, nil :: any, nil :: any))

-- Whether it's time for a request. `hurried`: someone did something they want to see the outcome of, so it goes at once
-- instead of waiting for its turn, as long as there are requests to spare.
function Bridge.due(self: Bridge, now: number, hurried: boolean): boolean
	self.spare = math.min(Bridge.SPARE, self.spare + math.max(0, now - self.looked) * Bridge.MOST_PER_SECOND)
	self.looked = now
	if self.spare < 1 or not hurried and now < self.nextAt then return false end
	self.spare -= 1
	self.nextAt = now + 1 / Bridge.PER_SECOND
	return true
end

-- True when the last request got through, so new inputs can go in the next one.
function Bridge.ready(self: Bridge): boolean
	return self.retry == nil
end

-- Sends the players' inputs and returns what changed. After a failure it sends the same batch again
-- (the plugin won't replay it), waiting longer each time.
function Bridge.sync(self: Bridge, players: { Player }, now: number): { any }
	if now < self.waitUntil then return {} end
	local body = self.retry
	if not body then
		self.batch += 1
		body = self.encode({ version = Bridge.VERSION, batch = self.batch, ack = self.ack, players = players })
	end
	local reached, status, answer = self.post(body :: string)
	if not reached or status ~= 200 then
		-- Bad requests would fail for ever; drop those. Anything else is worth another try.
		self.retry = if reached and (status == 400 or status == 413) then nil else body
		self.failures = math.min(self.failures + 1, 5)
		self.waitUntil = now + math.min(10, 0.5 * 2 ^ (self.failures - 1))
		self.problem = if not reached then "Can't reach the Minecraft server"
			elseif status == 401 then "The bridge secret is wrong"
			elseif status == 426 then "The game and the plugin are different versions"
			else `The Minecraft server answered with an error ({status})`
		return {}
	end
	self.retry, self.failures, self.problem = nil, 0, nil
	local data = self.decode(answer)
	self.ack = data.seq
	return data.events
end

return Bridge
