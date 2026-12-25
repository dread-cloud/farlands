--!strict
-- The Roblox server: gathers every player's inputs, talks to the plugin a few times a second, and
-- hands each player their part of the answer.
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")

local Shared = ReplicatedStorage.Shared
local Bridge = require(Shared.Bridge)
local Inputs = require(Shared.Inputs)
local Replicator = require(Shared.Replicator)
local Words = require(Shared.Words)
local Config = require(script.Parent.Config)
local Talk = require(script.Parent.Talk)

type Member = { player: Player, id: string, attempt: number, inputs: { { any } }, out: { any }, allowance: number, last: number, words: { [number]: boolean }, named: number, chats: boolean, asked: number, hushed: boolean }
local members: { [string]: Member } = {}

local remote = Instance.new("RemoteEvent")
remote.Name = "Farlands"
remote:SetAttribute("Radius", Config.radius)
remote.Parent = ReplicatedStorage

-- https keeps the secret and the players' data private on the way. Plain http is for Studio only.
local loopback = string.match(Config.url, "^http://127%.0%.0%.1[:/]") or string.match(Config.url, "^http://localhost[:/]")
if not (string.match(Config.url, "^https://") or (RunService:IsStudio() and loopback)) then
	error("Config.url must start with https:// (http://127.0.0.1 works in Studio only)")
end
local secret = HttpService:GetSecret(Config.secret):AddPrefix("Bearer ")
local job: string? = game.JobId -- empty in Studio
local serverId = if job and job ~= "" then job else "studio-" .. HttpService:GenerateGUID(false)

local bridge = Bridge.new(function(body: string)
	local ok, r = pcall(function()
		return HttpService:RequestAsync({
			Url = Config.url .. "/v1/sync",
			Method = "POST",
			Headers = { Authorization = secret, ["Content-Type"] = "application/json", ["X-Farlands-Server"] = serverId } :: any,
			Body = body,
		})
	end)
	if not ok then return false, 0, "" end
	return true, r.StatusCode, r.Body or ""
end, function(value)
	return HttpService:JSONEncode(value)
end, function(text)
	return HttpService:JSONDecode(text)
end)

-- Names of items, chests and creatures can be anything a player or a plugin made up, so Roblox checks them first.
local checks, second = 0, 0
local words = Words.new(function(text)
	for _ = 1, 100 do -- not too many at once: a wall of named items can wait a moment
		local now = os.clock() // 1
		if now ~= second then checks, second = 0, now end
		if checks < 40 then break end
		task.wait(0.2)
	end
	checks += 1
	local ok, clean = pcall(function()
		local someone = Players:GetPlayers()[1]
		return TextService:FilterStringAsync(text, someone.UserId):GetNonChatStringForBroadcastAsync()
	end)
	return if ok then clean else nil
end, function(id, text)
	for _, m in members do
		m.words[id] = true
		table.insert(m.out, { "word", { id, text } })
	end
end, function(f) task.spawn(f) end)

local function note(player: Player, text: string)
	local m = members[tostring(player.UserId)]
	if m then table.insert(m.out, { "note", { text = text } }) end
end
local offer = Talk.new(function(player, command)
	local m = members[tostring(player.UserId)]
	if m then table.insert(m.inputs, { "command", command }) end
end, note)

-- The chat bridge: what's typed in the public chat crosses, if the plugin's config.yml says so.
local bridged = false
Talk.listen(function(player, text)
	if not bridged or not members[tostring(player.UserId)] then return end
	local clean = Talk.filter(player, text)
	local m = members[tostring(player.UserId)]
	if not m then return end
	if clean then table.insert(m.inputs, { "chat", clean }) else note(player, "Roblox couldn't check that, so Minecraft didn't get it.") end
end)

-- Whether they may read what people on Minecraft type. Asks Roblox again now and then, without waiting for it.
local function reads(m: Member): boolean
	if os.clock() >= m.asked then
		m.asked = os.clock() + 60
		task.spawn(function() m.chats = Talk.may(m.player) end)
	end
	if not m.chats and not m.hushed then
		m.hushed = true
		note(m.player, "Someone on Minecraft is talking, but Roblox has chat turned off for you.")
	end
	return m.chats
end

-- What to call an item in an anvil, and what they wrote on a sign or in a book. Others get to read it all.
local function writes(m: Member, input: { any })
	local texts = {}
	for i = 2, #input do
		if type(input[i]) == "string" and string.find(input[i], "%S") then table.insert(texts, input[i]) end
	end
	local function answer(ok: boolean, why: string?)
		if why then note(m.player, why) end
		if input[1] ~= "name" then table.insert(m.out, { "wrote", ok }) end -- so that what they typed isn't lost if it isn't
		if ok then table.insert(m.inputs, input) end
	end
	if #texts == 0 then return answer(true) end
	local now = os.clock()
	if now - m.named < Talk.RENAME then return answer(false, `Roblox lets you write something others can read again in {math.ceil(Talk.RENAME - (now - m.named))} seconds.`) end
	local before = m.named
	m.named = now
	if input[1] == "sign" then texts = { table.concat(texts, "\n") } end -- a line at a time would miss what they say together
	for _, text in texts do
		if not Talk.fine(m.player, text) then
			m.named = math.max(before, now - Talk.RENAME + 3) -- they may try again soon
			return answer(false, "Roblox doesn't allow that text.")
		end
	end
	answer(true)
end

local replicator = Replicator.new(function(id, kind, payload)
	local m = members[id]
	if not m then return end
	table.insert(m.out, { kind, payload })
	for _, word in type(payload) == "table" and payload.words or {} do -- those that aren't through yet follow later
		if words.texts[word] and not m.words[word] then
			m.words[word] = true
			table.insert(m.out, { "word", { word, words.texts[word] } })
		end
	end
end, Config.radius)

-- An invisible, fixed body: Roblox's own movement and camera controls need a Humanoid to work with.
-- Where the player really is comes from Minecraft.
local function giveBody(player: Player)
	local model = Instance.new("Model")
	model.Name = player.Name
	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = Vector3.new(2, 2, 1)
	local head = Instance.new("Part")
	head.Name = "Head"
	head.Size = Vector3.one
	for _, part in { root, head } do
		part.Transparency = 1
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.Parent = model
	end
	local humanoid = Instance.new("Humanoid")
	humanoid.RequiresNeck = false
	humanoid.EvaluateStateMachine = false
	humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	humanoid.Parent = model
	model.PrimaryPart = root
	model.Parent = workspace
	player.Character = model
end

Players.CharacterAutoLoads = false
Players.PlayerAdded:Connect(giveBody)
for _, player in Players:GetPlayers() do
	giveBody(player)
end

local hurried = false
remote.OnServerEvent:Connect(function(player: Player, message: any)
	local id = tostring(player.UserId)
	local m = members[id]
	if message == "ready" then -- the player's game is listening, so it's safe to join them
		if m then return end
		local new: Member = { player = player, id = id, attempt = 1, inputs = {}, out = {}, allowance = 60, last = os.clock(), words = {}, named = -Talk.RENAME, chats = false, asked = os.clock() + 60, hushed = false }
		members[id] = new
		new.chats = Talk.may(player)
		return
	end
	if not m then return end
	if message == "rejoin" then
		m.attempt += 1
		m.inputs = {}
		return
	end
	if type(message) ~= "table" or #message > Inputs.MAX then return end
	-- 20 steps a second is normal; allow bursts after a hiccup, not a flood.
	local now = os.clock()
	m.allowance = math.min(120, m.allowance + (now - m.last) * 40)
	m.last = now
	for _, raw in message do
		if m.allowance < 1 then break end
		m.allowance -= 1
		local input = Inputs.check(raw)
		if input and (input[1] == "name" or input[1] == "sign" or input[1] == "book") then
			task.spawn(writes, m, input)
		elseif input then
			table.insert(m.inputs, input)
			hurried = hurried or Inputs.HURRIED[input[1]] == true
			if input[1] == "move" or input[1] == "ride" then replicator:moved(id, input[2], input[3], input[4]) end
		end
	end
end)

Players.PlayerRemoving:Connect(function(player: Player)
	local id = tostring(player.UserId)
	members[id] = nil
	replicator:remove(id)
	if player.Character then player.Character:Destroy() end
end)

local function sync()
	local players: { Bridge.Player } = {}
	local ready = bridge:ready()
	for _, m in members do
		table.insert(players, { id = m.id, name = m.player.Name, attempt = m.attempt, inputs = if ready then Inputs.take(m.inputs) else {} })
	end
	for _, event in bridge:sync(players, os.clock()) do
		if event.t == "commands" then
			offer(event.list)
			continue
		elseif event.t == "phrases" then
			if event.typed and not bridged and not RunService:IsStudio() then
				warn("Farlands: the chat bridge is on. That's against Roblox's rules in a public game: keep this one private, or set chat-bridge to false in the plugin's config.yml.")
			end
			bridged = event.typed == true
		elseif event.t == "chat" then
			local m = members[event.p]
			if not m or not reads(m) then continue end
		end
		words:hide(event)
		replicator:event(event)
	end
	for id, m in members do
		replicator:step(id, 4)
		if #m.out > 0 then
			remote:FireClient(m.player, m.out)
			m.out = {}
		end
		if m.player:GetAttribute("Problem") ~= bridge.problem then m.player:SetAttribute("Problem", bridge.problem) end
	end
end

game:BindToClose(function()
	members = {}
	bridge.waitUntil = 0
	sync() -- everyone leaves Minecraft now rather than when the plugin notices
end)

local idle = true
while true do
	if (next(members) or not idle) and bridge:due(os.clock(), hurried) then
		hurried = false
		idle = next(members) == nil
		local ok, problem = pcall(sync)
		if not ok then warn("Farlands:", problem) end
	end
	task.wait()
end
