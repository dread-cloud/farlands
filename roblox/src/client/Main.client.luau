--!strict
-- The player's side: reads the controls, runs Minecraft's movement here so it feels instant, shows
-- broken and placed blocks straight away, and lets the Minecraft server correct any of it.
local ContextActionService = game:GetService("ContextActionService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

ReplicatedStorage:WaitForChild("Shared")
local Aim = require(ReplicatedStorage.Shared.Aim)
local Physics = require(ReplicatedStorage.Shared.Physics)
local World = require(ReplicatedStorage.Shared.World)
local Entities = require(script.Parent.Entities)
local Hud = require(script.Parent.Hud)
local Renderer = require(script.Parent.Renderer)

local REACH = 4.5
local TICK = 1 / 20
local player = Players.LocalPlayer :: Player
local remote = ReplicatedStorage:WaitForChild("Farlands") :: RemoteEvent
local controls = (require :: any)(player:WaitForChild("PlayerScripts"):WaitForChild("PlayerModule")):GetControls()

local world = World.new()
local renderer = Renderer.new(world)
local entities = Entities.new(renderer)
local outgoing: { { any } } = {}
local state: Physics.State? = nil
local before: Physics.Vec = { x = 0, y = 0, z = 0 }
local hotbar: { any } = {}
local slot, health, food, creative = 0, 20, 20, false
local gone = false -- not in Minecraft right now
local jumpUntil = 0
local breaking, placing, nextPlace = false, false, 0
type Dig = { x: number, y: number, z: number, started: number, ticks: number? }
local dig: Dig? = nil
local nextDig = 0

local hud: Hud.Hud
local function showHotbar()
	hud:hotbar(hotbar, function(block)
		local look = if block and block ~= 0 then world.looks[block] else nil
		return if look then Color3.fromRGB(look.color // 65536, look.color // 256 % 256, look.color % 256) else nil
	end, slot)
end
local function choose(n: number)
	slot = n % 9
	table.insert(outgoing, { "slot", slot })
	showHotbar()
end
hud = Hud.new(choose, function() -- the button on the message screen
	if gone then
		gone = false
		hud:say("Joining the Minecraft server…")
		remote:FireServer("rejoin")
	else
		table.insert(outgoing, { "respawn" })
	end
end)
hud:say("Joining the Minecraft server…")

local on: { [string]: (any) -> () } = {
	states = function(s) world:addLooks(s) end,
	chunk = function(c)
		world:addChunk(c.x, c.z, c.s)
		for _, b in c.changes do
			world:set(b[1], b[2], b[3], b[4])
		end
		renderer:chunk(c.x, c.z)
	end,
	unload = function(c)
		world:removeChunk(c[1], c[2])
		renderer:unload(c[1], c[2])
	end,
	block = function(b)
		local shown = world:get(b[1], b[2], b[3])
		world:set(b[1], b[2], b[3], b[4])
		if shown ~= b[4] then renderer:block(b[1], b[2], b[3]) end
	end,
	world = function(w)
		table.clear(world.chunks)
		table.clear(world.guesses)
		renderer:clear()
		entities:clear()
		entities.me = w.e
		creative = w.mode == "creative"
		state = nil
		dig = nil
	end,
	teleport = function(t)
		local at = t.at
		renderer:center(at[1], at[3])
		state = Physics.start({ x = at[1], y = at[2], z = at[3] })
		before = { x = at[1], y = at[2], z = at[3] }
		table.insert(outgoing, { "teleported", t.id })
	end,
	push = function(p)
		if state then state.velocity = { x = p.v[1], y = p.v[2], z = p.v[3] } end
	end,
	health = function(h)
		health, food = h.health, h.food
		hud:vitals(health, food)
		if health <= 0 then hud:say("You died", "Respawn") elseif not gone then hud:say(nil) end
	end,
	hotbar = function(h)
		hotbar = h.items
		showHotbar()
	end,
	dig = function(d)
		if dig then dig.ticks = d.ticks end
	end,
	left = function(l)
		gone = true
		state = nil
		hud:say(l.reason, "Join again")
	end,
	spawn = function(e) entities:spawn(e) end,
	move = function(m) entities:move(m[1], m[2]) end,
	despawn = function(id) entities:despawn(id) end,
}
remote.OnClientEvent:Connect(function(messages: { any })
	for _, m in messages do
		local handler = on[m[1]]
		if handler then handler(m[2]) end
	end
end)

-- Controls. Moving and looking are Roblox's own, so they work on every device already.
UserInputService.JumpRequest:Connect(function() -- the jump button on phones
	jumpUntil = os.clock() + 0.15
end)
local function hold(set: (boolean) -> ()): (string, Enum.UserInputState, InputObject) -> Enum.ContextActionResult?
	return function(_, inputState)
		if inputState == Enum.UserInputState.Begin then set(true) elseif inputState ~= Enum.UserInputState.Change then set(false) end
		return Enum.ContextActionResult.Pass
	end
end
ContextActionService:BindAction("Break", hold(function(v) breaking = v end), true, Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR2)
ContextActionService:BindAction("Place", hold(function(v)
	placing = v
	nextPlace = 0
end), true, Enum.UserInputType.MouseButton2, Enum.KeyCode.ButtonL2)
local buttons: { [string]: UDim2 } = { Break = UDim2.new(1, -170, 1, -150), Place = UDim2.new(1, -90, 1, -200) }
for name, position in buttons do
	ContextActionService:SetTitle(name, name)
	ContextActionService:SetPosition(name, position)
end
UserInputService.InputBegan:Connect(function(input, used)
	if used then return end
	local number = input.KeyCode.Value - Enum.KeyCode.One.Value
	if number >= 0 and number <= 8 then choose(number)
	elseif input.KeyCode == Enum.KeyCode.ButtonR1 then choose(slot + 1)
	elseif input.KeyCode == Enum.KeyCode.ButtonL1 then choose(slot - 1) end
end)
UserInputService.InputChanged:Connect(function(input, used)
	if not used and input.UserInputType == Enum.UserInputType.MouseWheel then choose(slot - math.sign(input.Position.Z)) end
end)

local function facing(): (number, number, Vector3)
	local look = (workspace.CurrentCamera :: Camera).CFrame.LookVector
	return math.deg(math.atan2(-look.X, look.Z)), -math.deg(math.asin(math.clamp(look.Y, -1, 1))), look
end

local function target(s: Physics.State, look: Vector3): Aim.Hit?
	local p = s.position
	return Aim.find(world, { p.x, p.y + Physics.EYE, p.z }, { look.X, look.Y, look.Z }, REACH)
end

local function stopDigging()
	if dig then
		dig = nil
		table.insert(outgoing, { "undig" })
	end
	hud:digging(nil)
end

local function dighold(s: Physics.State, look: Vector3, now: number)
	local hit = if breaking then target(s, look) else nil
	if dig and (not hit or hit.x ~= dig.x or hit.y ~= dig.y or hit.z ~= dig.z) then stopDigging() end
	if not hit then return end
	if not dig then
		if now < nextDig then return end
		dig = { x = hit.x, y = hit.y, z = hit.z, started = now }
		table.insert(outgoing, { "dig", hit.x, hit.y, hit.z, hit.face })
		return
	end
	local ticks = dig.ticks
	if not ticks or ticks < 0 then return end -- not told yet, or it can't be broken
	local part = if ticks == 0 then 1 else (now - dig.started) / (ticks * TICK)
	hud:digging(part)
	if part >= 1 then -- show it now; the server's answer follows
		world:guess(dig.x, dig.y, dig.z, 0, now + 2)
		renderer:block(dig.x, dig.y, dig.z)
		dig = nil
		nextDig = now + (if creative then 0.25 else 0.3)
		hud:digging(nil)
	end
end

local function place(s: Physics.State, look: Vector3, now: number)
	if not placing or now < nextPlace then return end
	nextPlace = now + 0.2
	local hit = target(s, look)
	if not hit then return end
	table.insert(outgoing, { "use", hit.x, hit.y, hit.z, hit.face, hit.at[1], hit.at[2], hit.at[3] })
	local item = hotbar[slot + 1]
	local block = item and item[3]
	if not block or block == 0 or not world.looks[block] then return end
	local x, y, z = hit.x, hit.y, hit.z
	if not world:look(hit.state).replaceable then
		local d = Aim.STEP[hit.face]
		x, y, z = x + d[1], y + d[2], z + d[3]
	end
	local there = world:get(x, y, z)
	if there == nil or not world:look(there).replaceable then return end
	local p, half = s.position, Physics.WIDTH / 2
	if x < p.x + half and x + 1 > p.x - half and z < p.z + half and z + 1 > p.z - half and y < p.y + Physics.HEIGHT and y + 1 > p.y then return end
	world:guess(x, y, z, block, now + 1.5)
	renderer:block(x, y, z)
end

local function step(now: number)
	for _, b in world:expire(now) do -- the server never agreed
		renderer:block(b[1], b[2], b[3])
	end
	local s = state
	if s and health > 0 then
		local yaw, pitch, look = facing()
		local move: Vector3 = controls:GetMoveVector()
		local keys = UserInputService
		local sneak = keys:IsKeyDown(Enum.KeyCode.LeftShift) or keys:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonB)
		local stick = UserInputService.PreferredInput ~= Enum.PreferredInput.KeyboardAndMouse
		local sprint = food > 6 and not sneak and -move.Z > 0 and (keys:IsKeyDown(Enum.KeyCode.LeftControl) or (stick and -move.Z > 0.9))
		local jump = keys:IsKeyDown(Enum.KeyCode.Space) or keys:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonA) or now < jumpUntil
		if keys:GetFocusedTextBox() then sneak, sprint, jump = false, false, false end
		before = s.position
		local after = Physics.step(s, { forward = -move.Z, left = -move.X, yaw = yaw, jump = jump, sneak = sneak, sprint = sprint }, world)
		state = after
		local p = after.position
		table.insert(outgoing, { "move", p.x, p.y, p.z, yaw, pitch, (if after.onGround then 1 else 0) + (if sneak then 2 else 0) + (if sprint then 4 else 0) + (if after.blocked then 8 else 0) })
		dighold(after, look, now)
		place(after, look, now)
	end
	if #outgoing > 0 then
		remote:FireServer(outgoing)
		outgoing = {}
	end
end

local waiting = 0
RunService:BindToRenderStep("Farlands", Enum.RenderPriority.Camera.Value + 1, function(dt: number)
	waiting = math.min(waiting + dt, 0.25)
	while waiting >= TICK do
		waiting -= TICK
		step(os.clock())
	end
	local s = state
	if s then
		local a, b, part = before, s.position, waiting / TICK
		local x, y, z = a.x + (b.x - a.x) * part, a.y + (b.y - a.y) * part, a.z + (b.z - a.z) * part
		local eye = renderer:at(x, y + Physics.EYE, z)
		local camera = workspace.CurrentCamera :: Camera
		camera.CFrame = CFrame.new(eye) * camera.CFrame.Rotation -- Roblox turned it, we place it
		camera.Focus = CFrame.new(eye)
		local body = player.Character and player.Character.PrimaryPart
		if body then body.CFrame = CFrame.new(eye) end
		renderer:follow(x, y, z)
		renderer:step(0.004, x, y, z)
	end
	entities:step(dt)
end)

player:GetAttributeChangedSignal("Problem"):Connect(function()
	local problem = player:GetAttribute("Problem")
	if gone then return end
	if problem then hud:say(tostring(problem) .. ". Trying again…") elseif health > 0 then hud:say(nil) end
end)

player.DevEnableMouseLock = false
Lighting.FogColor = Color3.fromRGB(150, 195, 240)
Lighting.FogStart = 40 * Renderer.STUDS
Lighting.FogEnd = 72 * Renderer.STUDS
remote:FireServer("ready")
