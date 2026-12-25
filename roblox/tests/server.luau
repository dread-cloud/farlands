-- lune run roblox/tests/server <place file>
-- Runs the built game's server script in a pretend Roblox, with a stand-in for the plugin: who joins and leaves,
-- what is passed on, and that everything players wrote goes through Roblox's filter first.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox") :: any
local serde = require("@lune/serde")

local passed = 0
local function check(name: string, ok: any, detail: any?)
	if not ok then
		print(`FAILED: {name}{if detail ~= nil then ` ({detail})` else ""}`)
		process.exit(1)
	end
	passed += 1
end

local now = 100
local waiting: { { thread: thread, at: number, from: number } } = {}
local function resume(thread: thread, ...: any)
	local ok, problem = coroutine.resume(thread, ...)
	if not ok then
		print(`FAILED: {problem}\n{debug.traceback(thread)}`)
		process.exit(1)
	end
end
local task = {
	wait = function(t: number?): number
		table.insert(waiting, { thread = coroutine.running(), at = now + (t or 0), from = now })
		return coroutine.yield()
	end,
	spawn = function(f: any, ...: any) resume(coroutine.create(f), ...) end,
	delay = function(t: number, f: () -> ()) table.insert(waiting, { thread = coroutine.create(f), at = now + t, from = now }) end,
}
local function pass(seconds: number)
	local till = now + seconds
	while now < till do
		now += 0.05
		local due = waiting
		waiting = {}
		for _, w in due do
			if w.at <= now then resume(w.thread, now - w.from) else table.insert(waiting, w) end
		end
	end
end
local function signal(): any
	local s = { listeners = {} } :: any
	function s.Connect(_: any, f: any) table.insert(s.listeners, f) end
	function s.Fire(_: any, ...: any) for _, f in s.listeners do resume(coroutine.create(f), ...) end end
	return s
end

---------------------------------------------------------------- the services
local place = roblox.deserializePlace(fs.readFile(process.args[1] or "dist/Farlands.rbxlx"))
local commands: { [string]: any } = {}
local fromClient = signal()
roblox.implementProperty("RemoteEvent", "OnServerEvent", function() return fromClient end)
roblox.implementProperty("TextChatCommand", "Triggered", function(self: any)
	commands[self.PrimaryAlias] = commands[self.PrimaryAlias] or signal()
	return commands[self.PrimaryAlias]
end)
local chats = place:GetService("TextChatService")
local channel = roblox.Instance.new("TextChannel")
channel.Name = "RBXGeneral"
local channels = roblox.Instance.new("Folder")
channels.Name = "TextChannels"
channel.Parent, channels.Parent = channels, chats
local passes: any = nil -- what decides who gets a line in Roblox's chat
roblox.implementProperty("TextChannel", "ShouldDeliverCallback", function() return passes end, function(_: any, f: any) passes = f end)
roblox.implementMethod("Instance", "WaitForChild", function(self: any, name: string) return self:FindFirstChild(name) end)
local mayChat: { [number]: boolean } = { [11] = true, [22] = false }
roblox.implementMethod("TextChatService", "CanUserChatAsync", function(_: any, id: number)
	if mayChat[id] == nil then error("not here") end
	return mayChat[id]
end)
local got: { [string]: { { any } } } = {} -- what each player's device was sent
roblox.implementMethod("RemoteEvent", "FireClient", function(_: any, player: any, list: { { any } })
	for _, m in list do table.insert(got[player.Name], m) end
end)

local here: { any } = {}
local players = { PlayerAdded = signal(), PlayerRemoving = signal(), CharacterAutoLoads = true } :: any
function players.GetPlayers() return table.clone(here) end
function players.GetPlayerByUserId(_: any, id: number)
	for _, p in here do if p.UserId == id then return p end end
	return nil
end
local function join(name: string, id: number): any
	local p = { Name = name, UserId = id, attributes = {} } :: any
	function p.GetAttribute(_: any, k: string) return p.attributes[k] end
	function p.SetAttribute(_: any, k: string, v: any) p.attributes[k] = v end
	got[name] = {}
	table.insert(here, p)
	players.PlayerAdded:Fire(p)
	return p
end

local filtered: { string } = {}
local filterWorks = true
local text = {
	FilterStringAsync = function(_: any, s: string, by: number)
		assert(type(by) == "number", "filtered for nobody")
		table.insert(filtered, s)
		if not filterWorks then error("Roblox's filter is down") end
		return { GetNonChatStringForBroadcastAsync = function() return (string.gsub(s, "badword", "#######")) end }
	end,
}

-- The plugin's side
local requests: { any } = {}
local answers: { any } = {} -- events to send next
local seq, status = 0, 200
local http = {
	GetSecret = function(_: any, name: string)
		check("asks for the right secret", name == "FarlandsSecret")
		return { AddPrefix = function(_: any, prefix: string) return prefix .. "(secret)" end }
	end,
	GenerateGUID = function() return "0000-1111" end,
	JSONEncode = function(_: any, v: any) return serde.encode("json", v) end,
	JSONDecode = function(_: any, s: string) return serde.decode("json", s) end,
	RequestAsync = function(_: any, r: any)
		check("asks properly", r.Method == "POST" and string.sub(r.Url, -8) == "/v1/sync" and r.Headers.Authorization == "Bearer (secret)")
		table.insert(requests, serde.decode("json", r.Body))
		if status ~= 200 then return { StatusCode = status, Body = "" } end
		seq += 1
		local events = answers
		answers = {}
		return { StatusCode = 200, Body = serde.encode("json", { version = requests[#requests].version, seq = seq, more = false, events = events }) }
	end,
}
local function sent(id: number, kind: string): { { any } } -- what the plugin was told by a player; forgets it all
	local out = {}
	for _, r in requests do
		for _, p in r.players do
			if p.id ~= tostring(id) then continue end
			for i = #p.inputs, 1, -1 do
				if p.inputs[i][1] == kind then table.insert(out, table.remove(p.inputs, i)) end
			end
		end
	end
	return out
end
local function told(name: string, kind: string): any -- the newest message of a kind to a device
	for i = #got[name], 1, -1 do if got[name][i][1] == kind then return got[name][i][2] end end
	return nil
end

local closing: any = nil
local services: { [string]: any } = { HttpService = http, Players = players, TextService = text, RunService = { IsStudio = function() return true end } }
local game = {
	JobId = "",
	GetService = function(_: any, name: string) return services[name] or place:GetService(name) end,
	BindToClose = function(_: any, f: any) closing = f end,
}

---------------------------------------------------------------- the scripts
local env: { [string]: any } = { game = game, workspace = place:GetService("Workspace"), task = task, os = { clock = function() return now end }, warn = function(...) print("FAILED: a warning:", ...) process.exit(1) end }
for _, name in { "CFrame", "Color3", "Enum", "Instance", "Vector2", "Vector3" } do env[name] = roblox[name] end
local loaded: { [string]: any } = {}
local function run(module: any): any
	local name = module:GetFullName()
	if loaded[name] == nil then
		local mine = table.clone(env)
		mine.script = module
		mine.require = function(what: any): any
			return run(if type(what) == "string" then module.Parent[string.match(what, "[^/]+$")] else what)
		end
		loaded[name] = luau.load(module.Source, { debugName = name, environment = mine, injectGlobals = true })() or true
	end
	return loaded[name]
end
local main = place:GetService("ServerScriptService").Farlands:FindFirstChildOfClass("Script")
task.spawn(function() run(main) end)
local remote = place:GetService("ReplicatedStorage"):FindFirstChild("Farlands")
check("there's a way in", remote and remote.ClassName == "RemoteEvent" and remote:GetAttribute("Radius") == 4)

---------------------------------------------------------------- joining
pass(1)
check("quiet with nobody here", #requests == 0, #requests)
local a, b = join("Ann", 11), join("Bob", 22)
check("everyone gets a body for the camera", a.Character.PrimaryPart.Anchored and a.Character.PrimaryPart.Transparency == 1 and not players.CharacterAutoLoads)
pass(0.5)
check("nobody joins before their game listens", #requests == 0)
fromClient:Fire(a, "ready")
fromClient:Fire(b, "ready")
pass(1)
local last = requests[#requests]
check("both join", #last.players == 2 and last.version == 3 and last.players[1].attempt == 1)
check("about seven requests a second", #requests >= 6 and #requests <= 8, #requests)

---------------------------------------------------------------- what devices send
fromClient:Fire(a, { { "slot", 3 }, { "slot", 99 }, { "command", "op Ann" }, { "phrase", 2 }, "nonsense", { "say", "hi" } })
fromClient:Fire(a, "op")
fromClient:Fire(a, 5)
pass(0.5)
check("a good input is passed on once", #sent(11, "slot") == 1)
check("a phrase too", #sent(11, "phrase") == 1)
check("a device can't send commands itself", #sent(11, "command") == 0 and #sent(11, "say") == 0)
local flood = {}
for i = 1, 40 do flood[i] = { "slot", i % 9 } end
for _ = 1, 20 do fromClient:Fire(b, flood) end
pass(1)
local many = #sent(22, "slot")
check("a flood is cut off", many <= 130, many)
pass(3)

---------------------------------------------------------------- names for items
fromClient:Fire(a, { { "name", 4, "Old badword" } })
pass(0.5)
check("a bad name isn't sent", #sent(11, "name") == 0 and filtered[#filtered] == "Old badword")
check("and they hear why", string.find(told("Ann", "note").text, "allow", 1, true))
pass(61)
fromClient:Fire(a, { { "name", 4, "Old Faithful" } })
fromClient:Fire(a, { { "name", 4, "Again" } })
pass(0.5)
local names = sent(11, "name")
check("a good one is, once a minute", #names == 1 and names[1][3] == "Old Faithful", #names)
check("and they hear when they can again", string.find(told("Ann", "note").text, "seconds", 1, true))

---------------------------------------------------------------- commands in Roblox's chat
answers = { { t = "commands", p = "11", list = { "home", "help", "Spawn" } } }
pass(0.5)
check("offers what the server has", commands["/home"] and commands["/Spawn"] and commands["/mc"])
check("but not over Roblox's own", commands["/help"] == nil)
local chat = place:GetService("TextChatService")
check("as Roblox's own chat commands", chat:FindFirstChild("Minecraft_home").ClassName == "TextChatCommand")
local function typed(alias: string, who: any, line: string): any
	commands[alias]:Fire({ UserId = who.UserId }, line)
	pass(1.2)
	return sent(who.UserId, "command")
end
local c = typed("/home", a, "/home my base")
check("a command goes through", #c == 1 and c[1][2] == "home my base")
c = typed("/mc", b, "/mc help 2")
check("and with /mc in front", #c == 1 and c[1][2] == "help 2")
check("not with bad words", #typed("/home", a, "/home badword") == 0)
check("or nothing at all", #typed("/mc", a, "/mc") == 0)
check("or colour codes", #typed("/mc", a, "/mc me \u{A7}cred") == 0)
filterWorks = false
check("nor when the filter is down", #typed("/home", a, "/home my base") == 0)
filterWorks = true
commands["/home"]:Fire({ UserId = 11 }, "/home")
commands["/home"]:Fire({ UserId = 11 }, "/home")
pass(1.2)
check("one a second", #sent(11, "command") == 1)
commands["/home"]:Fire({ UserId = 999 }, "/home") -- someone who has just left

---------------------------------------------------------------- the chat bridge
local message = 0
local function types(who: any, line: string)
	message += 1
	local m = { TextSource = { UserId = who.UserId }, MessageId = tostring(message), Text = line }
	for _, p in here do check("never keeps a line from anyone", passes(m, { UserId = p.UserId }) == true) end -- asked for each
	pass(0.5)
end
types(a, "hello there")
check("nothing crosses unless the plugin says so", #sent(11, "chat") == 0)
answers = { { t = "phrases", list = { "Hi!" }, typed = true } }
pass(0.5)
types(a, "hello &lt;you&gt; &amp; you")
c = sent(11, "chat")
check("what's typed crosses, once", #c == 1 and c[1][2] == "hello <you> & you", c[1] and c[1][2])
types(a, "a badword here")
c = sent(11, "chat")
check("as Roblox's filter leaves it", #c == 1 and c[1][2] == "a ####### here", c[1] and c[1][2])
types(a, "/home sweet home")
types(a, "&#32; \n ")
check("never as a command", #sent(11, "command") == 0)
sent(11, "chat")
filterWorks = false
types(a, "hello again")
filterWorks = true
check("not at all when the filter is down", #sent(11, "chat") == 0 and string.find(told("Ann", "note").text, "check", 1, true))
fromClient:Fire(a, { { "chat", "straight from a hacked device" } })
pass(0.5)
check("a device can't skip Roblox's chat", #sent(11, "chat") == 0)
answers = { { t = "chat", p = "11", from = "Steve", e = 5, text = "badword to you" }, { t = "chat", p = "22", from = "Steve", e = 5, text = "badword to you" } }
pass(1)
check("what's typed on Minecraft arrives", told("Ann", "chat") and told("Ann", "chat").e == 5 and type(told("Ann", "chat").text) == "number")
check("filtered", told("Ann", "word")[2] == "####### to you" or told("Ann", "word")[2] == "Steve", told("Ann", "word")[2])
check("but not for someone Roblox lets nobody talk to", told("Bob", "chat") == nil and string.find(told("Bob", "note").text, "chat turned off", 1, true))
mayChat[22] = true
pass(61)
answers = { { t = "chat", p = "22", from = "Steve", e = 5, text = "one" } }
pass(0.5)
answers = { { t = "chat", p = "22", from = "Steve", e = 5, text = "two" } }
pass(0.5)
check("until Roblox does", told("Bob", "chat") ~= nil)
answers = { { t = "phrases", list = { "Hi!" }, typed = false } }
pass(0.5)
types(a, "hello there")
check("and it can be turned off", #sent(11, "chat") == 0)

---------------------------------------------------------------- texts from Minecraft
answers = { { t = "system", p = "11", text = "Steve badword joined" }, { t = "health", p = "22", health = 12, food = 20 } }
pass(1)
local line, word = told("Ann", "system"), told("Ann", "word")
check("a line from the server arrives", line ~= nil)
check("with its text filtered", word and word[2] == "Steve ####### joined", word and word[2])
check("never as it was", not string.find(serde.encode("json", got), "badword", 1, true))
check("only for whom it's meant", told("Bob", "system") == nil and told("Bob", "health").health == 12 and told("Ann", "health") == nil)

answers = { { t = "world", p = "11", w = "w", e = 1, mode = "survival" }, { t = "chunk", w = "w", x = 0, z = 0, f = 0, s = {}, n = { { 1, 2, 3, { x = "a badword\nsign", c = 0 }, 0 } } } }
pass(1)
do
	local c = told("Ann", "chunk")
	local id = c and c.signs[1] and c.signs[1][4].x
	local said = nil
	for _, m in got.Ann do if m[1] == "word" and m[2][1] == id then said = m[2][2] end end
	check("signs are filtered too", said == "a #######\nsign", said)
end
answers = { { t = "sign", w = "w", s = { 1, 2, 3, 0, { x = "back", c = 0 } } } }
pass(1)
check("and change", told("Ann", "sign") and type(told("Ann", "sign").s[5].x) == "number" and told("Bob", "sign") == nil)
pass(60)
sent(11, "sign")
fromClient:Fire(a, { { "sign", 1, 2, 3, 1, "bad", 0, 0, "word" } })
fromClient:Fire(a, { { "sign", 1, 2, 3, 1, "one", "two", "three", "four", "five" } })
fromClient:Fire(a, { { "sign", 1, 2, 3, 1, "one\nline", 0, 0, 0 } })
pass(0.5)
check("what they write on a sign is sent", told("Ann", "wrote") == true and #sent(11, "sign") == 1 and filtered[#filtered] == "bad\nword")
fromClient:Fire(a, { { "sign", 1, 2, 3, 1, "again", 0, 0, 0 } })
pass(0.5)
check("but not all the time", told("Ann", "wrote") == false and #sent(11, "sign") == 0)
fromClient:Fire(a, { { "sign", 1, 2, 3, 1, 0, 0, 0, 0 } })
pass(0.5)
check("leaving it be is always fine", told("Ann", "wrote") == true and #sent(11, "sign") == 1)
pass(60)
fromClient:Fire(a, { { "book", 0, 2, 0, "fine", 1, "a badword\nhere" } })
pass(0.5)
check("nor what Roblox doesn't allow", told("Ann", "wrote") == false and #sent(11, "book") == 0)
pass(4)
fromClient:Fire(a, { { "book", "Title", 1, 0, "fine" } })
pass(0.5)
check("a book goes through", told("Ann", "wrote") == true and #sent(11, "book") == 1)
answers = { { t = "paints", c = { 1 } }, { t = "map", i = 4, at = { 0, 0, 128, 128 }, d = "AAAA" }, { t = "map", i = 4, at = { 1, 1, 1, 1 }, d = "AAAA" }, { t = "map", i = 4, at = { 0, 0, 128, 128 }, d = "AQAA" } }
pass(0.5)
check("maps are only for who has seen them", told("Ann", "map") == nil and told("Bob", "map") == nil)
answers = { { t = "chart", p = "22", i = 4 } }
pass(0.5)
do
	local count = 0
	for _, m in got.Bob do if m[1] == "map" then count += 1 end end
	check("then all of it, but nothing twice", count == 1 and told("Bob", "paints")[1] == 1 and told("Ann", "map") == nil, count)
end

answers = { { t = "side", p = "11", title = "badword", rows = { { "x badword", 0, 5 }, { "y", 0, "badword" } } }, { t = "bosses", p = "11", l = { { "badword", 0, 1, "red", 0 } } },
	{ t = "list", p = "11", head = "badword", rows = { { "badword", 0, 5, 0, 7 }, { "z", 0, 5, 0 } }, of = 2 }, { t = "feats", p = "11", l = { { 1, "badword", "badword", { "stone", 1 }, 0, 0, 1 } } },
	{ t = "toast", p = "11", title = "badword", kind = 0, i = { "stone", 1 } } }
pass(1)
do
	local s, b, l, f = told("Ann", "side"), told("Ann", "bosses"), told("Ann", "list"), told("Ann", "feats")
	check("what's around the edges is filtered", type(s.title) == "number" and type(s.rows[1][1]) == "number" and s.rows[1][3] == 5 and type(s.rows[2][3][1]) == "number" and type(b.l[1][1]) == "number")
	check("the lists as well", type(l.head) == "number" and type(l.rows[1][1]) == "number" and l.rows[1][5] == 7 and l.rows[2][5] == nil and type(f.l[1][2]) == "number" and type(f.l[1][3]) == "number" and type(told("Ann", "toast").title) == "number")
	for _, m in got.Ann do assert(m[1] ~= "word" or not string.find(m[2][2], "badword", 1, true), "unfiltered") end
end

---------------------------------------------------------------- trouble, and leaving
status = 500
pass(3)
check("they see that Minecraft is away", a.attributes.Problem ~= nil)
status = 200
pass(20)
check("and that it's back", a.attributes.Problem == nil, a.attributes.Problem)
fromClient:Fire(a, "rejoin")
pass(0.5)
last = requests[#requests]
check("can join again", (last.players[1].id == "11" and last.players[1] or last.players[2]).attempt == 2)
table.remove(here, 2)
players.PlayerRemoving:Fire(b)
pass(0.5)
check("who leaves is gone", #requests[#requests].players == 1)
local count = #requests
resume(coroutine.create(closing))
check("closing takes everyone out", #requests == count + 1 and #requests[#requests].players == 0)
print(`{passed} checks passed`)
process.exit(0)
