-- lune run roblox/tests/client <place file> [world file from play.luau]
-- Runs the player's side of the built game in a pretend Roblox: real instances with Roblox's own property
-- checks, but no picture, and stand-ins for its services. It catches crashes and wrong logic. It can't tell
-- how the game looks or feels.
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

---------------------------------------------------------------- time and threads
-- 60 frames a second, however long they take to work out; what a frame costs still counts within it.
local base, started = 100, os.clock()
local function clock(): number return base + (os.clock() - started) end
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
		table.insert(waiting, { thread = coroutine.running(), at = base + (t or 0), from = base })
		return coroutine.yield()
	end,
	spawn = function(f: any, ...: any) resume(coroutine.create(f), ...) end,
	defer = function(f: any, ...: any) resume(coroutine.create(f), ...) end,
	delay = function(t: number, f: () -> ()) table.insert(waiting, { thread = coroutine.create(f), at = base + t, from = base }) end,
}
local eachFrame: ((number) -> ())? = nil
local slowest, spent = 0, 0
local function frames(count: number, dt: number?)
	for _ = 1, count do
		base += dt or 1 / 60
		started = os.clock()
		if eachFrame then resume(coroutine.create(eachFrame), dt or 1 / 60) end
		local now = waiting
		waiting = {}
		for _, w in now do
			if w.at <= base then resume(w.thread, base - w.from) else table.insert(waiting, w) end
		end
		local took = os.clock() - started
		slowest = math.max(slowest, took)
		spent += took
	end
	started = os.clock()
end
local function wait(name: string, test: () -> any) -- up to 20 seconds of the game's own time
	for _ = 1, 1200 do
		if test() then break end
		frames(1)
	end
	check(name, test())
end

---------------------------------------------------------------- signals and services
type Signal = { listeners: { (...any) -> () }, Connect: any, Fire: any, Wait: any }
local function signal(): any
	local s = { listeners = {} } :: any
	function s.Connect(_: any, f: any) table.insert(s.listeners, f) return { Disconnect = function() end } end
	function s.Fire(_: any, ...: any) for _, f in s.listeners do resume(coroutine.create(f), ...) end end
	return s
end
local signals: { [any]: { [string]: any } } = {}
local function signalOf(of: any, name: string): any
	for thing, mine in signals do
		if thing == of then
			mine[name] = mine[name] or signal()
			return mine[name]
		end
	end
	signals[of] = { [name] = signal() }
	return signals[of][name]
end
local function events(class: string, names: { string })
	for _, name in names do
		roblox.implementProperty(class, name, function(self: any) return signalOf(self, name) end, function() error("can't set " .. name) end)
	end
end
events("GuiObject", { "InputBegan", "InputEnded" })
events("GuiButton", { "Activated" })
events("RemoteEvent", { "OnClientEvent" })
events("UserInputService", { "InputBegan", "InputEnded", "InputChanged", "TouchStarted", "TouchMoved", "TouchEnded" })
events("DataModel", { "Loaded" })
roblox.implementMethod("Instance", "GetPropertyChangedSignal", function(self: any, name: string) return signalOf(self, "changed " .. name) end)
roblox.implementMethod("Instance", "GetAttributeChangedSignal", function(self: any, name: string) return signalOf(self, "attribute " .. name) end)
roblox.implementMethod("Instance", "WaitForChild", function(self: any, name: string, most: number?)
	local till = base + (most or 5)
	while not self:FindFirstChild(name) do
		if base > till then
			if most then return nil end
			error(`nothing called {name} in {self:GetFullName()}`)
		end
		task.wait()
	end
	return self:FindFirstChild(name)
end)
roblox.implementMethod("DataModel", "IsLoaded", function() return true end)

local place = roblox.deserializePlace(fs.readFile(process.args[1] or "dist/Farlands.rbxlx"))
local Enum, Vector2, Vector3 = roblox.Enum, roblox.Vector2, roblox.Vector3
local function new(class: string, parent: any, props: any?): any
	local i = roblox.Instance.new(class)
	for k, v in props or {} do i[k] = v end
	i.Parent = parent
	return i
end
local storage = place:GetService("ReplicatedStorage")
local player = new("Player", place:GetService("Players"), { Name = "Tester" })
local playerGui = new("PlayerGui", player)
local playerScripts = new("PlayerScripts", player)
local client = place:GetService("StarterPlayer").StarterPlayerScripts.Farlands
new("ModuleScript", playerScripts, { Name = "PlayerModule" })
local remote = new("RemoteEvent", storage, { Name = "Farlands" })
remote:SetAttribute("Radius", 4)
local workspace = place:GetService("Workspace")
local camera = new("Camera", workspace)
workspace.CurrentCamera = camera
camera.CFrame = roblox.CFrame.new()
place:GetService("Players").LocalPlayer = player

local sent: { { any } } = {}
roblox.implementMethod("RemoteEvent", "FireServer", function(_: any, message: any)
	if type(message) == "table" then
		for _, m in message do table.insert(sent, m) end
	else
		table.insert(sent, { message })
	end
end)
local function took(kind: string): { any }? -- the newest input of a kind; forgets them all
	local found = nil
	for i = #sent, 1, -1 do
		if sent[i][1] == kind then
			found = found or sent[i]
			table.remove(sent, i)
		end
	end
	return found
end
roblox.implementMethod("RunService", "BindToRenderStep", function(_: any, _: string, _: number, f: any) eachFrame = f end)
roblox.implementMethod("HttpService", "JSONDecode", function(_: any, text: string) return serde.decode("json", text) end)
roblox.implementMethod("TweenService", "Create", function(_: any, thing: any, _: any, goal: any)
	return { Play = function() for k, v in goal do thing[k] = v end end }
end)
roblox.implementMethod("Model", "PivotTo", function(self: any, to: any) self.PrimaryPart.CFrame = to end)
roblox.implementMethod("GuiService", "GetGuiInset", function() return Vector2.new(0, 58), Vector2.zero end)
roblox.implementMethod("StarterGui", "SetCoreGuiEnabled", function() end)
roblox.implementMethod("StarterGui", "SetCore", function() end)
roblox.implementMethod("ReplicatedFirst", "RemoveDefaultLoadingScreen", function() end)
local input = place:GetService("UserInputService")
input.PreferredInput = Enum.PreferredInput.KeyboardAndMouse
local down: { [any]: boolean } = {}
local function isDown(_: any, ...: any): boolean
	for _, code in { ... } do if down[tostring(code)] then return true end end
	return false
end
roblox.implementMethod("UserInputService", "IsKeyDown", isDown)
roblox.implementMethod("UserInputService", "IsGamepadButtonDown", isDown)
roblox.implementMethod("UserInputService", "GetFocusedTextBox", function() return nil end)
local bound: { { any } } = {}
roblox.implementMethod("ContextActionService", "BindAction", function(_: any, name: string, f: any, _: boolean, ...: any)
	for _, input in { ... } do table.insert(bound, { tostring(input), f, name }) end
end)
local function press(input: any, on: boolean)
	for _, b in bound do
		if b[1] == tostring(input) then b[2](b[3], if on then Enum.UserInputState.Begin else Enum.UserInputState.End, {}) end
	end
end
local function key(code: any) signalOf(input, "InputBegan"):Fire({ KeyCode = code, UserInputType = Enum.UserInputType.Keyboard }, false) end
-- A point on the screen looks this way
local pointed = Vector3.new(0, -1, 0)
roblox.implementMethod("Camera", "ScreenPointToRay", function() return { Origin = Vector3.zero, Direction = pointed } end)

---------------------------------------------------------------- meshes and pictures, with Roblox's rules
local allowed = true -- "Allow Mesh / Image APIs"
local room = math.huge -- how many editable meshes fit in memory
local editable, meshParts = 0, 0
type Inside = { points: { any }, uvs: { any }, normals: { any }, faces: { any } }
local insides: { { any } } = {}
local function inside(mesh: any): Inside
	for _, i in insides do if i[1] == mesh then return i[2] end end
	error("that mesh is gone")
end
local function blank(): Inside return { points = {}, uvs = {}, normals = {}, faces = {} } end
local function newMesh(): any
	if editable >= room then return nil end
	editable += 1
	local mesh = roblox.Instance.new("EditableMesh")
	table.insert(insides, { mesh, blank() })
	return mesh
end
roblox.implementMethod("EditableMesh", "Clear", function(self: any)
	for _, i in insides do if i[1] == self then i[2] = blank() end end
end)
roblox.implementMethod("EditableMesh", "Destroy", function(self: any)
	inside(self)
	for n, i in insides do if i[1] == self then table.remove(insides, n) break end end
	editable -= 1
end)
roblox.implementMethod("EditableMesh", "BatchAdd", function(self: any, what: any, values: { any }): { number }
	local mesh = inside(self)
	assert(#values > 0, "nothing to add")
	local list = if what == Enum.MeshAttribute.Vertex then mesh.points elseif what == Enum.MeshAttribute.UV then mesh.uvs
		elseif what == Enum.MeshAttribute.Normal then mesh.normals elseif what == Enum.MeshAttribute.Face then mesh.faces else error("what's that?")
	local ids = table.create(#values)
	for i, v in values do
		if list == mesh.faces then for _, id in v do assert(mesh.points[id], "a face without its corner") end end
		table.insert(list, v)
		ids[i] = #list
	end
	assert(#mesh.points <= 60000 and #mesh.faces * 2 <= 20000, "too big a mesh")
	return ids
end)
roblox.implementMethod("EditableMesh", "BatchSetFaceAttributes", function(self: any, faces: { number }, ids: { { number } })
	local mesh = inside(self)
	assert(#faces == #ids, "one list for each face")
	for i, f in faces do assert(mesh.faces[f] and #ids[i] == 4, "corners") end
end)
local sizes: { { any } } = {}
roblox.implementMethod("EditableImage", "WritePixelsBuffer", function(self: any, corner: any, area: any, data: buffer)
	local size
	for _, s in sizes do if s[1] == self then size = s[2] end end
	assert(corner.X >= 0 and corner.Y >= 0 and corner.X + area.X <= size.X and corner.Y + area.Y <= size.Y, "outside the picture")
	assert(buffer.len(data) == area.X * area.Y * 4, "the wrong number of pixels")
end)
local assets: { [string]: any } = {
	CreateEditableMesh = newMesh,
	CreateEditableImage = function(_: any, o: any)
		assert(o.Size.X <= 1024 and o.Size.Y <= 1024, "too big a picture")
		local image = roblox.Instance.new("EditableImage")
		table.insert(sizes, { image, o.Size })
		return image
	end,
	CreateDataModelContentAsync = function(_: any, content: any)
		task.wait()
		if not allowed then error("Mesh / Image APIs aren't enabled") end
		local mesh = inside(content.Object)
		local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
		for _, p in mesh.points do low, high = low:Min(p), high:Max(p) end
		assert(((low + high) / 2).Magnitude < 0.01, "a mesh that isn't around its own middle")
		return Enum.CreateContentResult.Success, content
	end,
	CreateEditableMeshAsync = function()
		task.wait()
		if not allowed then error("Mesh / Image APIs aren't enabled") end
		return newMesh()
	end,
	CreateMeshPartAsync = function(_: any, content: any)
		task.wait()
		assert(content.Object, "no mesh")
		meshParts += 1
		return roblox.Instance.new("MeshPart")
	end,
	CreateSurfaceAppearanceAsync = function(_: any, o: any)
		assert(o.ColorMap.Object, "no picture")
		return roblox.Instance.new("SurfaceAppearance")
	end,
}
for name, f in assets do roblox.implementMethod("AssetService", name, f) end

---------------------------------------------------------------- the scripts
local env: { [string]: any } = {
	game = place, workspace = workspace, task = task, os = { clock = clock },
	TweenInfo = { new = function() return {} end },
	warn = function(...) print("  the game warned:", ...) end,
}
for _, name in { "CFrame", "Content", "Color3", "Enum", "Instance", "UDim", "UDim2", "Vector2", "Vector3" } do env[name] = roblox[name] end
local loaded: { [string]: any } = {}
local stick = Vector3.zero
local function run(module: any): any
	local name = module:GetFullName()
	if module.Name == "PlayerModule" then
		return { GetControls = function() return { GetMoveVector = function() return stick end } end }
	end
	if loaded[name] ~= nil then return loaded[name] end
	local mine = table.clone(env)
	mine.script = module
	mine.require = function(what: any): any
		if type(what) == "string" then what = module.Parent:FindFirstChild((string.gsub(what, "^%./", ""))) end
		return run(what)
	end
	local result = luau.load(module.Source, { debugName = name, environment = mine, codegenEnabled = true })()
	loaded[name] = if result == nil then true else result
	return loaded[name]
end

---------------------------------------------------------------- playing
local LOOKS = {
	["0"] = { n = "air", air = 1 },
	["1"] = { n = "stone", c = 7368816, o = 1, b = 1 },
	["2"] = { n = "crafting_table", c = 9402184, o = 1, b = 1 },
	["4"] = { n = "water", c = 4210943, f = "water", r = 1, b = 0 },
	["5"] = { n = "poppy", c = 31744, b = 0, s = { 5, 0, 5, 11, 10, 11 } },
	["6"] = { n = "glass", c = 0, b = 1 },
}
local function floor(): any -- one layer of stone, then air, as the Roblox server passes it on
	return { y = 0, p = { 1, 0 }, d = buffer.fromstring("\128\2\0\128\30\1") }
end
local function tell(...: { any }) signalOf(remote, "OnClientEvent"):Fire({ ... }) end
local folder: any
local function shown(): number return #folder:GetChildren() end
local function screen(name: string): any return playerGui:FindFirstChild(name) end
local function text(find: string): boolean
	for _, d in playerGui:GetDescendants() do
		if (d:IsA("TextLabel") or d:IsA("TextButton")) and string.find(d.Text, find, 1, true) then return true end
	end
	return false
end

local withTextures = storage:FindFirstChild("Assets") ~= nil
allowed = process.args[3] ~= "refuse"
task.spawn(run, place:GetService("ReplicatedFirst").Farlands.Start)
check("the loading screen comes first", screen("FarlandsLoading").Enabled)
task.spawn(run, client.Main)
for _ = 1, 100 do
	frames(1)
	if took("ready") then break end
	check("joins", _ < 100)
end
folder = workspace.Minecraft
frames(30)
local painted = meshParts > 0
check("textures when there are any and it may, else plain colours", painted == (withTextures and allowed), meshParts)
check("nothing is left over from trying", shown() == 0)

local file = process.args[2]
if file and file ~= "-" then
	local data = serde.decode("json", fs.readFile(file))
	data.at = { data.at.x, data.at.y, data.at.z, 0, 0 }
	tell({ "states", data.states }, { "world", { w = "minecraft:overworld", e = 1, mode = "survival" } }, { "teleport", { id = 1, at = data.at } })
	local chunks = data.chunks
	table.sort(chunks, function(a: any, b: any): boolean
		local function far(c: any): number return (c.x - data.at[1] // 16) ^ 2 + (c.z - data.at[3] // 16) ^ 2 end
		return far(a) < far(b)
	end)
	slowest, spent = 0, 0
	local at, began, ready = 0, base, nil :: number?
	for i = 1, 60 * 40 do
		if i % 9 == 0 then -- as many as the server sends
			for _ = 1, 4 do
				at += 1
				local c = chunks[at]
				if c then tell({ "chunk", { x = c.x, z = c.z, s = c.s, changes = c.changes, low = (c.f or -4) - 1, floor = c.f } }) end
			end
		end
		frames(1)
		if not ready and not loaded["ReplicatedFirst.Farlands.Loading"].visible then
			ready = base - began
			print(string.format("playing after %.1f s; the slowest frame took %.1f ms", ready, slowest * 1000))
			slowest = 0
		end
	end
	check("gets in", ready ~= nil)
	print(string.format("%d chunks, %d things on screen, %d meshes made, %d still editable, %.0f ms of work in all, slowest frame while playing %.1f ms", at, shown(), meshParts, editable, spent * 1000, slowest * 1000))
	print(`{passed} checks passed`)
	process.exit(0)
end

local function chunk(x: number, z: number): { any } return { "chunk", { x = x, z = z, s = { floor() }, changes = {}, low = -1, floor = 0 } } end
tell({ "states", LOOKS }, { "world", { w = "minecraft:overworld", e = 1, mode = "survival" } }, { "time", { time = 6000 } }, { "health", { health = 20, food = 20 } })
tell({ "hotbar", { items = { { "stone", 64, 1, 0 }, { "bread", 3, 0, 1 }, {}, {}, {}, {}, {}, {}, {} } } }, { "teleport", { id = 7, at = { 8.5, 1, 8, 0, 0 } } })
frames(30)
check("confirms where it was put", (took("teleported") or {})[2] == 7)
check("doesn't fall while the world loads", took("move") == nil and screen("FarlandsLoading").Enabled)
for x = -4, 4 do for z = -4, 4 do tell(chunk(x, z)) end end
wait("in once there's something to see", function() return not screen("FarlandsLoading").Enabled end)
wait("draws what's near", function() return shown() >= 81 end)
frames(6)
local move = took("move") or {}
check("stands on the ground", move[3] == 1 and move[7] % 2 == 1, move[3])
if painted then check("keeps no editable meshes", editable <= 6, editable) end

-- Keyboard and mouse. The camera looks along -z, so that's yaw 180.
stick = Vector3.new(0, 0, -1)
frames(60)
move = took("move") or {}
check("walks where it looks", move[4] < 5 and math.abs(math.abs(move[5]) - 180) < 0.1, `{move[4]} {move[5]}`)
check("walking isn't sprinting", move[7] // 4 % 2 == 0)
key(Enum.KeyCode.W)
frames(5)
key(Enum.KeyCode.W)
frames(6)
check("double W sprints", (took("move") or {})[7] // 4 % 2 == 1)
stick = Vector3.zero
frames(6)
check("until it stops", (took("move") or {})[7] // 4 % 2 == 0)
down[tostring(Enum.KeyCode.LeftShift)] = true
frames(6)
check("shift sneaks", (took("move") or {})[7] // 2 % 2 == 1)
down = {}
key(Enum.KeyCode.Two)
check("number keys choose", (function() frames(6) return took("slot") end)()[2] == 1)
press(Enum.UserInputType.MouseButton2, true)
frames(6)
check("right click eats", took("item") ~= nil and took("use") == nil)
press(Enum.UserInputType.MouseButton2, false)
frames(6)
check("and stops when let go", took("release") ~= nil)
key(Enum.KeyCode.Q)
key(Enum.KeyCode.F)
frames(6)
check("drops and swaps", (took("drop") or {})[2] == 0 and took("swap") ~= nil)

-- Looking straight down, in the middle of a block
tell({ "teleport", { id = 7, at = { 8.5, 1, 8.5, 0, 0 } } })
camera.CFrame = roblox.CFrame.Angles(math.rad(-89.9), 0, 0)
frames(6)
press(Enum.UserInputType.MouseButton1, true)
frames(6)
local dig = took("dig") or {}
check("breaks what's under the crosshair", dig[3] == 0 and dig[5] == 1)
tell({ "dig", { ticks = 10 } })
frames(12)
local hud = screen("FarlandsHud")
check("the crosshair is where the camera points", screen("FarlandsScreen").ScreenInsets == Enum.ScreenInsets.None)
frames(30)
press(Enum.UserInputType.MouseButton1, false)
frames(20)
check("falls into the hole", (took("move") or {})[3] < 1)
tell({ "block", { dig[2], 0, dig[4], 0 } }, { "teleport", { id = 8, at = { 24, 1, 24, 0, 0 } } })
took("dig")
took("undig")
frames(10)

-- An entity straight below is hit instead
tell({ "spawn", { e = 5, k = "cow", at = { 24, 1, 22, 0, 0 }, wide = 0.9, tall = 1.4 } }, { "spawn", { e = 6, k = "item", at = { 24, 1, 23, 0, 0 }, wide = 0.25, tall = 0.25 } })
camera.CFrame = roblox.CFrame.Angles(math.rad(-20), 0, 0)
frames(2)
press(Enum.UserInputType.MouseButton1, true)
frames(6)
check("hits the cow, not the ground", (took("hit") or {})[2] == 5 and took("dig") == nil)
press(Enum.UserInputType.MouseButton1, false)
tell({ "move", { 5, { 30, 1, 30, 90, 0 } } }, { "despawn", 6 })
frames(30)

-- Placing
key(Enum.KeyCode.One)
camera.CFrame = roblox.CFrame.Angles(math.rad(-45), 0, 0)
frames(6)
local before = meshParts
press(Enum.UserInputType.MouseButton2, true)
frames(6)
press(Enum.UserInputType.MouseButton2, false)
check("places", (took("use") or {})[5] == 1)
if painted then wait("and draws it", function() return meshParts > before end) end
before = meshParts
if painted then wait("takes it back if the server never agrees", function() return meshParts > before end) end

-- Touch
input.PreferredInput = Enum.PreferredInput.Touch
signalOf(input, "changed PreferredInput"):Fire()
local finger = { Position = Vector3.new(500, 300, 0) }
signalOf(input, "TouchStarted"):Fire(finger, false)
frames(6)
signalOf(input, "TouchEnded"):Fire(finger, false)
frames(6)
check("a tap places", took("use") ~= nil and took("dig") == nil)
signalOf(input, "TouchStarted"):Fire(finger, false)
frames(30)
check("holding breaks", took("dig") ~= nil and took("use") == nil)
signalOf(input, "TouchEnded"):Fire(finger, false)
frames(6)
check("until the finger lifts", took("undig") ~= nil)
local buttons: { [string]: any } = {}
for _, d in hud:GetDescendants() do
	if d:IsA("TextButton") and d.Text ~= "" then buttons[d.Text] = d end
end
check("the jump and sneak buttons show", buttons["▲"].Parent.Visible)
took("move")
signalOf(buttons["▲"], "InputBegan"):Fire({ UserInputType = Enum.UserInputType.Touch })
frames(12)
check("the button jumps", (took("move") or {})[3] > 1.2)
signalOf(buttons["▲"], "InputEnded"):Fire({ UserInputType = Enum.UserInputType.Touch })
signalOf(buttons["▼"], "Activated"):Fire()
frames(40)
check("the button sneaks", (took("move") or {})[7] // 2 % 2 == 1)
signalOf(buttons["▼"], "Activated"):Fire()
stick = Vector3.new(0, 0, -1)
frames(6)
check("pushing the stick all the way sprints", (took("move") or {})[7] // 4 % 2 == 1)
stick = Vector3.new(0, 0, -0.6)
frames(6)
stick = Vector3.zero

-- Gamepad
input.PreferredInput = Enum.PreferredInput.Gamepad
signalOf(input, "changed PreferredInput"):Fire()
key(Enum.KeyCode.ButtonL1)
frames(6)
check("bumpers go round the hotbar", (took("slot") or {})[2] == 8)
took("dig")
press(Enum.KeyCode.ButtonR2, true)
frames(6)
press(Enum.KeyCode.ButtonR2, false)
frames(6)
check("the right trigger breaks", took("dig") ~= nil)

tell({ "held", { slot = 3 } })
key(Enum.KeyCode.ButtonR1)
frames(6)
check("starts from the slot Minecraft remembers", (took("slot") or {})[2] == 4)

-- Bad moments
tell({ "health", { health = 0, food = 20 } })
frames(6)
took("move")
frames(6)
check("dying stops everything", took("move") == nil and text("You died"))
local answer
for _, d in playerGui:GetDescendants() do if d:IsA("TextButton") and d.Text == "Respawn" then answer = d end end
signalOf(answer, "Activated"):Fire()
frames(6)
check("respawns", took("respawn") ~= nil)
tell({ "world", { w = "minecraft:the_nether", e = 1, mode = "survival" } }, { "health", { health = 20, food = 20 } }, { "teleport", { id = 9, at = { 8, 1, 8, 0, 0 } } })
frames(3)
check("a new world loads again", screen("FarlandsLoading").Enabled and shown() == 0, shown())
player:SetAttribute("Problem", "Can't reach the Minecraft server")
frames(3)
check("says what's wrong", text("Can't reach"))
player:SetAttribute("Problem", nil)
for x = -4, 4 do for z = -4, 4 do tell(chunk(x, z)) end end
wait("and lets you in", function() return not screen("FarlandsLoading").Enabled end)
wait("all of it", function() return shown() >= 81 end)
tell({ "chunk", { x = 0, z = 0, s = {}, changes = {}, low = 0, floor = 0 } })
tell({ "deeper", { x = 0, z = 0, s = { floor() }, changes = { { 1, 0, 1, 0 } }, low = -4 } }, { "unload", { 4, 4 } })
frames(30)
local many = shown()
frames(60 * 12, 1 / 15)
check("draws less when it can't keep up", shown() < many, `{many} then {shown()}`)
if painted then
	room = editable
	tell({ "world", { w = "minecraft:overworld", e = 1, mode = "survival" } }, { "teleport", { id = 10, at = { 8, 1, 8, 0, 0 } } })
	for x = -4, 4 do for z = -4, 4 do tell(chunk(x, z)) end end
	wait("still works with no room for more", function() return shown() > 0 end)
	room = math.huge
end
tell({ "left", { reason = "Server closed" } })
frames(3)
check("says why it ended", text("Server closed"))
for _, d in playerGui:GetDescendants() do if d:IsA("TextButton") and d.Text == "Join again" then answer = d end end
signalOf(answer, "Activated"):Fire()
frames(3)
check("joins again", took("rejoin") ~= nil and screen("FarlandsLoading").Enabled)
print(`{passed} checks passed`)
process.exit(0)
