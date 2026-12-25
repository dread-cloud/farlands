--!strict
-- The player's side: runs Minecraft's movement here so it feels instant, shows broken and placed blocks
-- straight away, and lets the Minecraft server correct any of it.
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Loading = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Loading")) :: any
if not game:IsLoaded() then game.Loaded:Wait() end
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Aim = require(Shared.Aim)
local Bag = require(Shared.Bag)
local Hands = require(Shared.Hands)
local Physics = require(Shared.Physics)
local Quality = require(Shared.Quality)
local Recipes = require(Shared.Recipes)
local Ride = require(Shared.Ride)
local World = require(Shared.World)
local Boards = require(script.Parent.Boards)
local Controls = require(script.Parent.Controls)
local Effects = require(script.Parent.Effects)
local Entities = require(script.Parent.Entities)
local Figures = require(script.Parent.Figures)
local Hud = require(script.Parent.Hud)
local IconSheet = require(script.Parent.IconSheet)
local Maps = require(script.Parent.Maps)
local People = require(script.Parent.People)
local Renderer = require(script.Parent.Renderer)
local Signs = require(script.Parent.Signs)
local Sky = require(script.Parent.Sky)
local Sounds = require(script.Parent.Sounds)
local Talk = require(script.Parent.Talk)
local Window = require(script.Parent.Window)
local Writer = require(script.Parent.Writer)

local digs, hits, swift = 4.5, 3, 4 -- how far they reach, and how many full hits a second. The server says so if it's different
local TICK = 1 / 20
local PATIENCE = 20 -- seconds of loading before letting the player in anyway
local player = Players.LocalPlayer :: Player
local remote = ReplicatedStorage:WaitForChild("Farlands") :: RemoteEvent

local world = World.new()
local quality = Quality.new(remote:GetAttribute("Radius") :: number? or 4)
local renderer: Renderer.Renderer
local function reach()
	renderer:setReach(quality.reach)
	Sky.reach(quality.reach)
end
renderer = Renderer.new(world, quality.reach, function() -- the device has no room for this much
	quality:lower()
	reach()
end)

local outgoing: { { any } } = {}
local function send(...: any)
	table.insert(outgoing, { ... })
end
local state: Physics.State? = nil
local before: Physics.Vec = { x = 0, y = 0, z = 0 }
local mount: Ride.Mount? = nil -- what they sit on
local driven: Ride.State? = nil -- and if they steer it, how it moves
local was: Ride.State? = nil -- a tick ago
local shownYaw: number? = nil -- which way it faced in the last picture
local charging = false
-- Which way they look, as Minecraft says it
local function looking(): (number, number)
	local look = (workspace.CurrentCamera :: Camera).CFrame.LookVector
	return math.deg(math.atan2(-look.X, look.Z)), -math.deg(math.asin(math.clamp(look.Y, -1, 1)))
end
local glides, aloft = 0, false -- how often they spread their wings; whether the server says they fly before we know where
local soared = 0 -- for how many ticks
local eyes, eyesWere = Physics.EYE, Physics.EYE -- how high the camera is
local bag = Bag.new()
local recipes = Recipes.new()
local words: { [number]: string } = {} -- names and texts from Minecraft, once Roblox has checked them
local sounds = Sounds.new(renderer)
local maps = Maps.new(words)
local signs = Signs.new(world, renderer, words)
local entities = Entities.new(renderer, words, world.looks, function(at) sounds:play("step", at, 0.6) end, maps)
local effects = Effects.new(world, renderer, entities)
local pace: Physics.Pace = table.clone(Physics.USUAL)
local mayFly, flying = false, false
local walked = 0 -- since the last footstep
local shows: { title: any, line: number? } = { title = nil, line = nil } -- texts waiting to be checked
local slot, health, food, creative = 0, 20, 20, false
local loading: number? = os.clock() -- since when; nil once there's a world to stand in
local gone = false -- not in Minecraft right now
local reason: number? = nil -- why it ended: the number of a text, see Words
type Using = { item: Hands.Item, since: number, told: boolean? } -- told: the server has seen it too
local using: Using? = nil
local nextPlace = 0
local struck, missed = 0, 0 -- when the charge for the next hit started, and until when a miss keeps them from hitting
local inHand: string? = nil
local cooling: { [string]: { number } } = {} -- what can't be used for now: since and until when
local drawing = false -- the bar shows how far
local usual, zoom, sense = 70, 1, 1 -- how wide they see, and how fast they turn
type Dig = { x: number, y: number, z: number, started: number, ticks: number? }
local dig: Dig? = nil
local nextDig = 0

local controls: Controls.Controls
local hud: Hud.Hud
local icons: IconSheet.IconSheet? = nil
local window: Window.Window
local talk: Talk.Talk
local writer: Writer.Writer
local people: People.People
local boards = Boards.new(words, world.looks)
local function item(): Bag.Item? -- in the hand
	return bag:get(slot)
end
local function release()
	if using then send("release") end
	using = nil
end
local function showQuick()
	hud:quick(function(n) return bag:get(n) end, slot, icons, world.looks, function(i: { any }): string return window:itemName(i) end)
	local held, other = bag:get(slot), bag:get(40)
	local name = if held then `{slot} {held[1]}` else nil
	if name ~= inHand then -- something else in the hand has to charge first
		inHand, struck = name, os.clock()
		if using and using.item == held then using = nil end
	end
	hud:holds(maps, (held and held[5] and held[5].i) or (other and other[5] and other[5].i))
	window.dirty = true
end
local function choose(n: number)
	if n % 9 ~= slot then using = nil end -- puts it down without shooting
	slot = n % 9
	send("slot", slot)
	showQuick()
end

local function playing(): Physics.State?
	return if health > 0 and not loading and not gone then state else nil
end
local function eye(s: Physics.State): { number }
	return { s.position.x, s.position.y + Physics.eye(s), s.position.z }
end
-- Which way: through the finger on the screen, or straight ahead
local function towards(point: Vector2?): { number }
	local camera = workspace.CurrentCamera :: Camera
	local look = if point then camera:ScreenPointToRay(point.X, point.Y).Direction else camera.CFrame.LookVector
	return { look.X, look.Y, look.Z }
end
local function target(s: Physics.State, point: Vector2?): Aim.Hit?
	return Aim.find(world, eye(s), towards(point), digs)
end
-- An entity there, if no block is in front of it
local function someone(s: Physics.State, point: Vector2?, reach: number?): number?
	local who, far = entities:aim(eye(s), towards(point), reach or hits)
	local block = if who then target(s, point) else nil
	return if block and block.distance < far then nil else who
end

local function hands(): Hands.State
	local arrows = false
	for n = 0, 40 do
		local i = bag:get(n)
		if i and (Hands.shot(i[1]) or n == 40 and i[1] == "firework_rocket") then arrows = true end
	end
	local other = bag:get(40)
	return { hungry = food < 20, creative = creative, arrows = arrows, shield = other ~= nil and other[1] == "shield", cooling = function(name)
		local c = cooling[name]
		return c ~= nil and os.clock() < c[2]
	end }
end

local function place(s: Physics.State, hit: Aim.Hit, now: number, second: boolean?)
	nextPlace = now + 0.2
	send(if second then "use2" else "use", hit.x, hit.y, hit.z, hit.face, hit.at[1], hit.at[2], hit.at[3])
	local held = if second then bag:get(40) else item()
	local block = held and held[3]
	if not block or block == 0 or not world.looks[block] then return end
	if Aim.answers(world:look(hit.state).name) and not controls.sneaking then return end
	local x, y, z = hit.x, hit.y, hit.z
	if not world:look(hit.state).replaceable then
		local d = Aim.STEP[hit.face]
		x, y, z = x + d[1], y + d[2], z + d[3]
	end
	local there = world:get(x, y, z)
	if there == nil or not world:look(there).replaceable then return end
	local p, half = s.position, Physics.WIDTH / 2
	if x < p.x + half and x + 1 > p.x - half and z < p.z + half and z + 1 > p.z - half and y < p.y + s.tall and y + 1 > p.y then return end
	sounds:play(`block.{world.looks[block].name}.place`, { x + 0.5, y + 0.5, z + 0.5 })
	world:guess(x, y, z, block, now + 1.5)
	renderer:block(x, y, z)
end

controls = Controls.new({
	attack = function(point)
		local s = playing()
		if not s then return false end
		if using then return true end -- not while the hands are busy
		local now, held = os.clock(), item()
		if Hands.pokes(held) then
			if point and not someone(s, point, digs) then return false end
			if Hands.charge(now - struck, swift) >= 1 then
				struck = now
				send("stab") -- the server finds out who's in the way
			end
			return true
		end
		if now < missed then return true end
		local who = someone(s, point)
		if who then
			struck = now
			send("hit", who)
			return true
		end
		if point or target(s, nil) then return false end
		struck = now
		if not creative then missed = now + 0.5 end
		send("swing")
		return true
	end,
	use = function(point)
		local s = playing()
		if not s or using then return end
		local now, main, other, state = os.clock(), item(), bag:get(40), hands()
		local function alone(i: Hands.Item?, input: string): boolean
			if not i or not Hands.alone(i, state) then return false end
			send(input)
			nextPlace = now + 0.2
			if Hands.holds(i) then using = { item = i, since = now } end
			return true
		end
		local who = someone(s, point)
		if who then
			send("interact", who)
			if Hands.meets(entities:kind(who), main) then return end
			if not alone(main, "item") then alone(other, "item2") end
			return
		end
		local hit = target(s, point)
		if hit then
			local name = world:look(hit.state).name
			place(s, hit, now)
			if Aim.answers(name) and not (controls.sneaking and (main or other)) then return end
			if main and Hands.on(main, name, state) then
				if Hands.holds(main) then using = { item = main, since = now } end -- a brush
				return
			end
			if alone(main, "item") then return end
			if other and Hands.on(other, name, state) then
				place(s, hit, now, true)
				return
			end
		elseif alone(main, "item") then return end
		alone(other, "item2")
	end,
	released = release,
	slot = choose,
	turn = function(by) choose(slot + by) end,
	drop = function(all)
		if playing() then send("drop", if all then 1 else 0) end
	end,
	swap = function()
		if playing() then send("swap") end
	end,
	bag = function()
		if people.visible then
			people:hide()
			return
		end
		if not playing() or window.visible or writer.visible then return end
		if mount and mount.bag then
			send("inside") -- the server opens it
			return
		end
		talk:hide()
		controls:drop()
		controls.busy = true
		hud.bar.Visible = false
		window:show()
	end,
	people = function(which, down)
		if people.visible and not people.held then return end -- closes itself
		if not down then
			if people.held then people:hide() end
			return
		end
		if window.visible or writer.visible or talk.visible or gone or loading then return end
		local held = which == 1 and controls:device() == "keyboard" -- as long as the key's down
		if not held then
			controls:drop()
			controls.busy = true
		end
		people:show(which, held, controls:device() == "gamepad")
	end,
	talk = function()
		if window.visible or writer.visible or gone then return end
		if talk.visible then
			talk:hide()
			return
		end
		controls:drop()
		controls.busy = true
		talk:show(controls:device() == "gamepad")
		controls.busy = talk.visible
	end,
	copy = function()
		local s = playing()
		local hit = if s then target(s, nil) else nil
		if hit then send("copy", hit.x, hit.y, hit.z) end
	end,
})
talk = Talk.new(words, function(n) send("phrase", n) end, function() controls.busy = window.visible end)
writer = Writer.new(words, { send = send, closed = function() controls.busy = window.visible or talk.visible end })
people = People.new(words, world.looks, { watch = function(what) send("watch", what) end, closed = function() controls.busy = window.visible or talk.visible or writer.visible end })
local function writing() -- they're about to
	talk:hide()
	people:hide()
	window:hide()
	controls:drop()
	controls.busy = true
end
window = Window.new(bag, recipes, world, words, {
	send = send,
	open = function() controls.does.bag() end,
	closed = function()
		controls.busy = talk.visible
		hud.bar.Visible = true
	end,
	device = function() return controls:device() end,
})
hud = Hud.new(controls, function() -- the button on the message screen
	if gone then
		gone = false
		loading = os.clock()
		hud:say(nil)
		Loading.show("Joining the Minecraft server…")
		remote:FireServer("rejoin")
	else
		send("respawn")
	end
end)

local function changes(list: { { number } })
	for _, b in list do
		world:set(b[1], b[2], b[3], b[4])
	end
end
local function getOff()
	mount, driven, was, shownYaw = nil, nil, nil, nil
	hud:rides(nil)
	entities.mount, entities.drive = -1, nil
	controls.sneaking = false
end
local on: { [string]: (any) -> () } = {
	ride = function(r)
		if not r.e then
			if state then state = Physics.start(state.position) end
			getOff()
			return
		end
		local old = mount
		if not old or old.e ~= r.e then
			getOff()
			local device = controls:device()
			hud:above((if device == "touch" then "Sneak" elseif device == "gamepad" then "B" else "Shift") .. " to get off")
		end
		mount = r
		hud:rides(r.health, r.most)
		entities.mount = r.e
		if not r.by then driven, was = nil, nil
		elseif driven and old then Ride.update(driven, old, r)
		else
			driven = Ride.start(r)
			was = driven
		end
	end,
	vehicle = function(v) -- the server doesn't agree with where they steered it
		local s = driven
		if s then
			s = table.clone(s)
			s.position, s.velocity, s.yaw = { x = v.at[1], y = v.at[2], z = v.at[3] }, { x = 0, y = 0, z = 0 }, v.at[4]
			driven, was = s, s
		end
		send("teleported", v.id)
	end,
	states = function(s) world:addLooks(s) end,
	chunk = function(c)
		world:addChunk(c.x, c.z, c.s, c.low, c.floor)
		changes(c.changes)
		signs:unload(c.x, c.z)
		for _, s in c.signs or {} do signs:set(s) end
		for _, b in c.beacons or {} do effects:beacon(b[1], b[2], b[3]) end
		renderer:chunk(c.x, c.z)
	end,
	deeper = function(c)
		world:addSections(c.x, c.z, c.s, c.low)
		changes(c.changes)
		renderer:chunk(c.x, c.z)
	end,
	unload = function(c)
		world:removeChunk(c[1], c[2])
		renderer:unload(c[1], c[2])
		signs:unload(c[1], c[2])
	end,
	sign = function(s) signs:set(s.s) end,
	paints = function(p) maps:colours(p) end,
	map = function(m) maps:update(m) end,
	write = function(w) -- the server lets them write on a sign
		local state = world:get(w.at[1], w.at[2], w.at[3])
		writing()
		writer:sign(w.at, w.text, state ~= nil and string.find(world:look(state).name, "hanging_sign$") ~= nil)
	end,
	draft = function(d)
		writing()
		writer:book(d.pages)
	end,
	wrote = function(ok) writer:answer(ok) end,
	block = function(b)
		local shown = world:get(b[1], b[2], b[3])
		world:set(b[1], b[2], b[3], b[4])
		if shown ~= b[4] then renderer:block(b[1], b[2], b[3]) end
		if world:look(b[4]).name == "beacon" then effects:beacon(b[1], b[2], b[3]) end
	end,
	world = function(w)
		table.clear(world.chunks)
		table.clear(world.guesses)
		renderer:clear()
		effects:clear()
		entities:clear()
		signs:clear()
		writer:hide()
		entities.me = w.e
		getOff()
		pace = { speed = pace.speed, fly = pace.fly }
		aloft = false
		talk:hide()
		window.book = nil
		state = nil
		dig = nil
		using = nil
		table.clear(cooling)
		controls:drop()
		bag:open({})
		window:hide()
		Sky.world(w.w)
		loading = os.clock()
		Loading.show("Loading the world…")
	end,
	time = function(t) Sky.time(t.time) end,
	teleport = function(t)
		local at = t.at
		renderer:center(at[1], at[3])
		renderer:follow(at[1], at[2], at[3])
		local new = Physics.start({ x = at[1], y = at[2], z = at[3] }, state)
		if aloft then new.gliding, aloft = true, false end
		state = new
		before = { x = at[1], y = at[2], z = at[3] }
		send("teleported", t.id)
	end,
	glide = function(g) -- the server started it, or doesn't agree that they do. Unless they've started again since
		if g.on then
			if state then state.gliding = not mount else aloft = true end
		elseif g.n == glides then
			aloft = false
			if state then state.gliding = false end
		end
	end,
	push = function(p)
		local v = if state then state.velocity else nil
		if state and v and not mount then state.velocity = if p.more then { x = v.x + p.v[1], y = v.y + p.v[2], z = v.z + p.v[3] } else { x = p.v[1], y = p.v[2], z = p.v[3] } end
	end,
	cool = function(c)
		cooling[c.i] = if c.ticks > 0 then { os.clock(), os.clock() + c.ticks * TICK } else nil
	end,
	pace = function(p)
		-- Eaten, thrown, or knocked aside: holding the button on starts the next one
		if using then
			if p.using then using.told = true elseif using.told then using = nil end
		end
		p.fly = pace.fly
		pace = p
	end,
	spin = function(s) -- a trident with Riptide throws them
		if state and not mount then
			local yaw, pitch = looking()
			state = Physics.riptide(state, yaw, pitch, s.strength, world)
		end
	end,
	able = function(a)
		creative, mayFly, flying = a.creative, a.may, a.flying
		pace.fly = a.speed
		window.creative = creative
		hud:creative(creative)
		window.dirty = true
	end,
	stock = function(s)
		world:addLooks(s.s)
		for _, i in s.i do table.insert(window.stock, i) end
		window.dirty = true
	end,
	xp = function(x)
		window.level = x.level
		window.dirty = true
		hud:experience(x.level, x.part)
	end,
	body = function(b)
		hud:body(b)
		digs, hits, swift = b.digs or 4.5, b.hits or 3, b.swift or 4
		entities:side(b.team)
	end,
	bosses = function(b)
		boards:show("bosses", b)
		Sky.gloom(b.sky or 0)
	end,
	side = function(s) boards:show("side", s) end,
	effects = function(e) boards:magic(e.l) end,
	toast = function(t) boards:toast(t) end,
	list = function(l) people:told("list", l) end,
	feats = function(f) people:told("feats", f) end,
	health = function(h)
		health, food = h.health, h.food
		hud:vitals(health, food)
		if health <= 0 then
			controls:drop()
			writer:hide()
			people:hide()
			window:close()
			hud:say("You died", "Respawn")
			if loading then -- they left without respawning last time: the server shows them no world until they do
				loading = nil
				Loading.hide()
			end
		elseif not gone then
			hud:say(nil)
		end
	end,
	items = function(e)
		bag:set(e.set, e.w, e.all)
		showQuick()
	end,
	window = function(w)
		if not w.kind and bag.window.id == 0 then return end -- closed here already
		bag:open(w)
		window.choices, window.book = {}, nil
		talk:hide()
		if w.kind then
			controls:drop()
			controls.busy = true
			hud.bar.Visible = false -- the window has the same row in it
			window:show()
		else
			window:hide()
		end
	end,
	progress = function(p)
		if p.id == bag.window.id then bag.values = p.values end
		window.dirty = true
	end,
	choices = function(c)
		if c.id ~= bag.window.id then return end
		window.choices = c.list
		if c.kind ~= "merchant" then window.picked = nil end -- there only what's sold out changes
		window.dirty = true
	end,
	book = function(b)
		if b.id ~= bag.window.id then return end
		window.book = b
		if b.id ~= 0 then
			window.dirty = true
			return
		end
		controls:drop()
		controls.busy = true
		hud.bar.Visible = false
		window:show()
	end,
	recipes = function(r) recipes:add(r) end,
	known = function(k)
		recipes:learn(k)
		window.dirty = true
	end,
	word = function(w)
		words[w[1]] = w[2]
		if gone and reason == w[1] then hud:say(w[2], "Join again") end
		entities:word(w[1])
		people:word()
		maps:word(w[1])
		writer:word(w[1], w[2])
		showQuick()
		local t = shows.title
		if t and words[t.title] and words[t.sub] then
			shows.title = nil
			hud:big(words[t.title], words[t.sub], t.ticks / 20)
		end
		if shows.line == w[1] then hud:above(w[2]) end
	end,
	title = function(t)
		if words[t.title] and words[t.sub] then hud:big(words[t.title], words[t.sub], t.ticks / 20) else shows.title = t end
	end,
	bar = function(b)
		shows.line = b.text
		if words[b.text] then hud:above(words[b.text]) end
	end,
	system = function(s) talk:system(s.text) end,
	said = function(s) talk:said(s.from, s.k, entities:part(s.e)) end,
	chat = function(c) talk:chat(c.from, c.text, entities:part(c.e)) end,
	phrases = function(p) talk:offer(p.list, p.typed) end,
	sound = function(s) sounds:play(s[1], s[2], s[3], s[4]) end,
	look = function(l) entities:look(l.e, l.l) end,
	act = function(a) entities:act(a[1], a[2]) end,
	note = function(n) hud:tell(n.text) end,
	held = function(h) -- the slot Minecraft remembers they had
		slot = h.slot
		showQuick()
	end,
	dig = function(d)
		if dig then dig.ticks = d.ticks end
	end,
	left = function(l)
		gone = true
		window:hide()
		writer:hide()
		people:hide()
		state = nil
		controls:drop()
		Loading.hide()
		reason = l.reason
		hud:say(words[reason] or "Disconnected", "Join again")
	end,
	spawn = function(e)
		entities:spawn(e)
		if e.k == "lightning_bolt" then
			effects:bolt(e.at)
			Sky.flash()
		end
	end,
	puff = function(p) effects:told(p) end,
	burst = function(b) effects:burst(b.at, b.l) end,
	lid = function(l) effects:lid(math.floor(l.at[1]), math.floor(l.at[2]), math.floor(l.at[3]), l.n) end,
	slide = function(s) effects:slide(math.floor(s.at[1]), math.floor(s.at[2]), math.floor(s.at[3]), s.d, s.out == 1) end,
	crack = function(c)
		if c.e ~= entities.me then effects:crack(c.e, c.at[1], c.at[2], c.at[3], c.n) end -- their own they see right away
	end,
	move = function(m) entities:move(m[1], m[2]) end,
	despawn = function(id) entities:despawn(id) end,
}

local function stopDigging()
	if dig then
		effects:crack(-1, dig.x, dig.y, dig.z, -1)
		dig = nil
		send("undig")
	end
	hud:digging(nil)
end

local function digging(s: Physics.State, now: number)
	local hit = if controls.breaking then target(s, controls.point) else nil
	if dig and (not hit or hit.x ~= dig.x or hit.y ~= dig.y or hit.z ~= dig.z) then stopDigging() end
	if not hit then return end
	if not dig then
		if now < nextDig then return end
		dig = { x = hit.x, y = hit.y, z = hit.z, started = now }
		struck = now
		send("dig", hit.x, hit.y, hit.z, hit.face)
		return
	end
	local ticks = dig.ticks
	if not ticks or ticks < 0 then return end -- not told yet, or it can't be broken
	local part = if ticks == 0 then 1 else (now - dig.started) / (ticks * TICK)
	hud:digging(part, controls.point)
	effects:chip(dig.x, dig.y, dig.z, hit.state, hit.face)
	effects:crack(-1, dig.x, dig.y, dig.z, if part >= 1 then -1 else math.floor(part * 10))
	if part >= 1 then -- show it now; the server's answer follows
		sounds:play(`block.{world:look(hit.state).name}.break`, { dig.x + 0.5, dig.y + 0.5, dig.z + 0.5 })
		effects:smash(dig.x, dig.y, dig.z, hit.state)
		world:guess(dig.x, dig.y, dig.z, 0, now + 2)
		renderer:block(dig.x, dig.y, dig.z)
		dig = nil
		nextDig = now + (if creative then 0.25 else 0.3)
		hud:digging(nil)
	end
end

-- One tick on something else's back
local function rideStep(m: Ride.Mount, moves: Controls.Moves, yaw: number, pitch: number): Physics.State?
	local s, at, facing = driven, nil :: Physics.Vec?, 0
	if s then
		was = s
		local after = Ride.step(s, m, { forward = moves.forward, left = moves.left, yaw = yaw, pitch = pitch, jump = moves.jump, sprint = moves.sprint }, world)
		driven = after
		at, facing = after.position, after.yaw
		if after.leap then send("leap", after.leap) end
	else
		local spot, turned = entities:spot(m.e)
		if not spot then return nil end
		at, facing = { x = spot[1], y = spot[2], z = spot[3] }, turned
	end
	local after = Physics.start(Ride.seat(m, at :: Physics.Vec, facing))
	local p = if driven then driven.position else after.position
	local function key(on: boolean, bit: number): number return if on then bit else 0 end
	local moving = 0.3
	send("ride", p.x, p.y, p.z, facing, yaw, pitch, key(driven ~= nil and driven.ground, 1) + key(moves.sneak, 2) + key(moves.sprint and m.by == "camel", 4) + key(moves.jump, 8)
		+ key(moves.forward > moving, 16) + key(moves.forward < -moving, 32) + key(moves.left > moving, 64) + key(moves.left < -moving, 128) + key(driven ~= nil, 256))
	return after
end

local function step(now: number)
	for _, b in world:expire(now) do -- the server never agreed
		renderer:block(b[1], b[2], b[3])
	end
	local s = playing()
	if s then
		local held = item()
		local moves = controls:moves(held ~= nil and Hands.holds(held) or using ~= nil)
		if controls:device() == "touch" then -- no second button there: sneaking puts the shield up
			local up = using ~= nil and using.item[1] == "shield"
			local other = bag:get(40)
			local shield = if held and held[1] == "shield" then held elseif other and other[1] == "shield" then other else nil
			if moves.sneak and shield and not using and Hands.alone(shield, hands()) then
				using = { item = shield, since = now }
				send(if shield == held then "item" else "item2")
			elseif up and not moves.sneak then release() end
		end
		local yaw, pitch = looking()
		local sprint = moves.sprint and (food > 6 or creative)
		before = s.position
		if moves.twice and mayFly and not mount then
			flying = not flying
			s = table.clone(s)
			s.held = true -- that jump was for this, not for spreading wings
			send("fly", if flying then 1 else 0)
		end
		local riding = mount
		world.bumps, world.crowd = entities:bumps(s.position.y), entities:crowd(s.position)
		local after = if riding then rideStep(riding, moves, yaw, pitch) or s else Physics.step(s, { forward = moves.forward, left = moves.left, yaw = yaw, pitch = pitch, jump = moves.jump, sneak = moves.sneak, sprint = sprint, flying = flying }, world, pace)
		state = after
		if after.opened then
			glides += 1
			send("glide", glides)
		end
		if after.gliding then
			soared += 1
			local v = after.velocity
			sounds:gust(math.min((v.x * v.x + v.y * v.y + v.z * v.z) / 4, 1) * math.clamp((soared - 20) / 20, 0, 1))
		elseif soared > 0 then
			soared = 0
			sounds:gust(0)
		end
		eyesWere = eyes
		eyes += (Physics.eye(after) - eyes) / 2
		if flying and after.onGround and not riding then
			flying = false
			send("fly", 0)
		end
		if after.onGround and not moves.sneak then
			walked += math.sqrt((after.position.x - before.x) ^ 2 + (after.position.z - before.z) ^ 2)
			if walked > 1.8 then
				walked = 0
				sounds:play("step", nil, 0.7)
			end
		end
		local p = after.position
		if after.sprint and after.onGround and not moves.sneak and not riding then effects:run(p.x, p.y, p.z) end
		effects:tick(p.x, p.y, p.z)
		if not riding then send("move", p.x, p.y, p.z, yaw, pitch, (if after.onGround then 1 else 0) + (if moves.sneak then 2 else 0) + (if after.sprint then 4 else 0) + (if after.blocked then 8 else 0)) end
		digging(after, now)
		local power = if driven and driven.held then driven.power else 0
		if power > 0 then hud:digging(power) elseif charging then hud:digging(nil) end
		local drawn = if using then Hands.drawn(using.item, now - using.since) else nil
		if drawn then hud:digging(drawn, controls.point) elseif drawing then hud:digging(nil) end
		drawing = drawn ~= nil
		local charge = Hands.charge(now - struck, swift)
		local ready = charge >= 1 and swift < 4 and someone(after, nil) ~= nil
		hud:charges(if held and (charge < 1 and swift < 4 or ready) then charge else nil, ready)
		hud:waits(cooling, now)
		charging = power > 0
		if controls.using and not using and now >= nextPlace then -- holding it down builds on, eats on, throws on
			local hit = target(after, controls.point)
			if held and held[3] and held[3] ~= 0 then
				if hit then place(after, hit, now) end
			elseif not (hit and Aim.answers(world:look(hit.state).name)) and not someone(after, controls.point) then
				local other = bag:get(40)
				if held and Hands.alone(held, hands()) or other and Hands.alone(other, hands()) then controls.does.use(controls.point) end
			end
		end
	end
	if not s and soared > 0 then
		soared = 0
		sounds:gust(0)
	end
	hud:step()
	if #outgoing > 0 then
		remote:FireServer(outgoing)
		outgoing = {}
	end
end

-- Lets the player in once what's around them is there to see
local function load(started: number, now: number)
	if gone then return end
	local problem = player:GetAttribute("Problem")
	if problem then
		Loading.show(tostring(problem) .. ". Trying again…")
	elseif state then
		local part = renderer:progress(math.min(2, quality.reach))
		Loading.show("Loading the world…", part)
		if part >= 1 or (now - started > PATIENCE and part > 0) then
			loading = nil
			Loading.hide()
		end
	end
end

local waiting = 0
RunService:BindToRenderStep("Farlands", Enum.RenderPriority.Camera.Value + 1, function(dt: number)
	local now = os.clock()
	if loading then load(loading, now) elseif quality:frame(dt) then reach() end
	waiting = math.min(waiting + dt, 0.25)
	while waiting >= TICK do
		waiting -= TICK
		step(now)
	end
	local s, m = state, mount
	local a, part = was, waiting / TICK
	if m and driven and a then
		local p, q = a.position, driven.position
		entities.drive = { p.x + (q.x - p.x) * part, p.y + (q.y - p.y) * part, p.z + (q.z - p.z) * part, a.yaw + (driven.yaw - a.yaw) * part, 0 }
	else
		entities.drive = nil
	end
	entities:step(dt)
	effects:step(dt)
	if s then
		local b = s.position
		local x, y, z = before.x + (b.x - before.x) * part, before.y + (b.y - before.y) * part, before.z + (b.z - before.z) * part
		local camera = workspace.CurrentCamera :: Camera
		local spot, facing = nil :: { number }?, 0
		if m then spot, facing = entities:spot(m.e) end
		if m and entities.drive then facing = entities.drive[4] end
		if m and (spot or entities.drive) then
			local on = entities.drive or spot :: { number }
			local feet = Ride.seat(m, { x = on[1], y = on[2], z = on[3] }, facing)
			x, y, z = feet.x, feet.y, feet.z
			if string.find(m.k, "boat$") or string.find(m.k, "raft$") then
				-- They turn along with it, and can't look all the way behind them
				local look = camera.CFrame.LookVector
				local turned = if driven then facing - (shownYaw or facing) else 0
				local off = (math.deg(math.atan2(-look.X, look.Z)) + turned - facing + 180) % 360 - 180
				turned += math.clamp(off, -105, 105) - off
				if turned ~= 0 then camera.CFrame = CFrame.Angles(0, -math.rad(turned), 0) * camera.CFrame.Rotation end
			end
			shownYaw = facing
		end
		-- Drawing a bow narrows what they see, a spyglass much more
		local drawn = if using and using.item[1] == "bow" then Hands.drawn(using.item, now - using.since) or 0 else 0
		local spying = using ~= nil and using.item[1] == "spyglass"
		local want = if spying then 0.1 else 1 - drawn * drawn * 0.15
		if want ~= zoom or math.abs(camera.FieldOfView - usual * want) > 0.01 and want ~= 1 then
			if zoom == 1 then usual, sense = camera.FieldOfView, UserInputService.MouseDeltaSensitivity end
			zoom += (want - zoom) * math.min(1, dt * 15)
			if math.abs(want - zoom) < 0.002 then zoom = want end
			camera.FieldOfView = usual * zoom
			UserInputService.MouseDeltaSensitivity = sense * (if spying then 0.15 else 1)
		end
		local at = renderer:at(x, y + eyesWere + (eyes - eyesWere) * part, z)
		camera.CFrame = CFrame.new(at) * camera.CFrame.Rotation -- Roblox turned it, we place it
		camera.Focus = CFrame.new(at)
		local body = player.Character and player.Character.PrimaryPart
		if body then body.CFrame = CFrame.new(at) end
		renderer:follow(x, y, z)
		signs:step(now, x, y, z)
	end
	writer:step(now)
	boards:step(now)
	people:step(now)
	hud.note.Position = UDim2.new(0.5, 0, 0, 12 + boards.high)
	renderer:step(if loading then 0.012 else 0.004)
	talk:step()
	sounds:step()
	if icons then icons:step(if loading then 0.01 else 0.003) end
	window:step()
end)

player:GetAttributeChangedSignal("Problem"):Connect(function()
	local problem = player:GetAttribute("Problem")
	if gone or loading then return end
	if problem then hud:say(tostring(problem) .. ". Trying again…") elseif health > 0 then hud:say(nil) end
end)

remote.OnClientEvent:Connect(function(messages: { any })
	for _, m in messages do
		local handler = on[m[1]]
		if handler then handler(m[2]) end
	end
end)

player.DevEnableMouseLock = false
Sky.reach(quality.reach)
task.spawn(function()
	while task.wait(1) do
		Sky.step()
		if loading then Loading.tip(Controls.help()) end
	end
end)
Loading.tip(Controls.help())
Loading.show("Getting things ready…", 0.2)
task.wait()
local assets = ReplicatedStorage:FindFirstChild("Assets") -- made by scripts/textures.py, for private tests; normally there are none and we draw our own
local data = if assets then HttpService:JSONDecode((require :: any)(assets)) else nil
local painter = renderer:start(data)
if painter then
	icons = IconSheet.new(painter.models, painter.pixels)
	window.icons = icons
	effects.painter = painter
	boards.icons, people.icons = icons, icons
	entities.icons = icons
	if data and data.mobs then entities.bodies = Figures.new(painter, data, Renderer.STUDS) end
end
Loading.show("Joining the Minecraft server…")
remote:FireServer("ready")
