-- lune run roblox/tests/client <place file> [world file from play.luau, or -] [refuse, toys, or -] [folder for pictures of the screens]
-- Runs the player's side of the built game in a pretend Roblox: real instances with Roblox's own property
-- checks, but no picture, and stand-ins for its services. It catches crashes and wrong logic. It can't tell
-- how the game looks or feels.
-- "toys" adds made-up mobs, as a place without Minecraft's has only boxes.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")
local roblox = require("@lune/roblox") :: any
local serde = require("@lune/serde")
local preview = require("./preview")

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
events("GuiObject", { "InputBegan", "InputEnded", "SelectionGained" })
events("GuiButton", { "Activated" })
events("TextBox", { "FocusLost" })
roblox.implementMethod("TextBox", "CaptureFocus", function() end)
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
local Enum, Vector2, Vector3, CFrame = roblox.Enum, roblox.Vector2, roblox.Vector3, roblox.CFrame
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
if process.args[3] == "toys" then
	new("ModuleScript", storage, { Name = "Assets", Source = "return [==[" .. serde.encode("json", require("./toys")) .. "]==]" })
end
local bodies = storage:FindFirstChild("Assets") ~= nil and process.args[3] ~= "refuse" -- mobs have real shapes
local remote = new("RemoteEvent", storage, { Name = "Farlands" })
remote:SetAttribute("Radius", 4)
local workspace = place:GetService("Workspace")
local camera = new("Camera", workspace)
workspace.CurrentCamera = camera
camera.CFrame = roblox.CFrame.new()
local screenSize = Vector2.new(1280, 720)
camera.ViewportSize = screenSize
local TOP = 58 -- Roblox's own bar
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
local bulk = 0 -- parts moved
roblox.implementMethod("Workspace", "BulkMoveTo", function(_: any, parts: { any }, places: { any })
	assert(#parts == #places, "one place for each part")
	for i, p in parts do
		assert(p.Parent, "moves something that isn't there")
		p.CFrame = places[i]
	end
	bulk += #parts
end)
roblox.implementMethod("GuiService", "GetGuiInset", function() return Vector2.new(0, 58), Vector2.zero end)
roblox.implementMethod("StarterGui", "SetCoreGuiEnabled", function() end)
roblox.implementMethod("StarterGui", "SetCore", function() end)
roblox.implementMethod("ReplicatedFirst", "RemoveDefaultLoadingScreen", function() end)
-- Sounds and the chat
local played: { { any } } = {}
roblox.implementMethod("Sound", "Play", function(self: any) table.insert(played, { self.SoundId, self.PlaybackSpeed, self.Volume, self.Parent }) end)
roblox.implementMethod("Sound", "Stop", function() end)
local sparked = 0
roblox.implementMethod("ParticleEmitter", "Emit", function(_: any, n: number) sparked += n end)
roblox.implementMethod("Debris", "AddItem", function(_: any, thing: any) thing:Destroy() end)
local chats = place:GetService("TextChatService")
local bubbleChat = new("BubbleChatConfiguration", chats, { Name = "BubbleChatConfiguration" })
local typingIn = new("ChatInputBarConfiguration", chats, { Name = "ChatInputBarConfiguration", IsFocused = false })
new("TextChannel", new("Folder", chats, { Name = "TextChannels" }), { Name = "RBXSystem" })
local chatted: { string }, bubbles: { { any } } = {}, {}
roblox.implementMethod("TextChannel", "DisplaySystemMessage", function(_: any, text: string) table.insert(chatted, text) end)
roblox.implementMethod("TextChatService", "DisplayBubble", function(_: any, on: any, text: string) table.insert(bubbles, { on, text }) end)
local friends: { [number]: any } = {}
roblox.implementMethod("Players", "GetPlayerByUserId", function(_: any, id: number) return friends[id] end)
local focused: any = nil
local input = place:GetService("UserInputService")
input.PreferredInput = Enum.PreferredInput.KeyboardAndMouse
input.MouseDeltaSensitivity = 1
local down: { [any]: boolean } = {}
local function isDown(_: any, ...: any): boolean
	for _, code in { ... } do if down[tostring(code)] then return true end end
	return false
end
roblox.implementMethod("UserInputService", "IsKeyDown", isDown)
roblox.implementMethod("UserInputService", "IsGamepadButtonDown", isDown)
roblox.implementMethod("UserInputService", "GetFocusedTextBox", function() return focused end)
roblox.implementMethod("UserInputService", "GetMouseLocation", function() return screenSize / 2 end)
local bound: { { any } } = {}
roblox.implementMethod("ContextActionService", "BindAction", function(_: any, name: string, f: any, _: boolean, ...: any)
	for _, input in { ... } do table.insert(bound, { tostring(input), f, name }) end
end)
roblox.implementMethod("ContextActionService", "BindActionAtPriority", function(_: any, name: string, f: any, _: boolean, _: number, ...: any)
	for _, input in { ... } do table.insert(bound, 1, { tostring(input), f, name }) end
end)
roblox.implementMethod("ContextActionService", "UnbindAction", function(_: any, name: string)
	for i = #bound, 1, -1 do if bound[i][3] == name then table.remove(bound, i) end end
end)
local function press(input: any, on: boolean)
	for _, b in bound do
		if b[1] == tostring(input) then b[2](b[3], if on then Enum.UserInputState.Begin else Enum.UserInputState.End, {}) end
	end
end
local function pad(code: any) -- a gamepad button the open window may take first
	for _, b in bound do
		if b[1] == tostring(code) and b[2](b[3], Enum.UserInputState.Begin, { KeyCode = code }) == Enum.ContextActionResult.Sink then return end
	end
	signalOf(input, "InputBegan"):Fire({ KeyCode = code, UserInputType = Enum.UserInputType.Gamepad1 }, false)
end
local function key(code: any) signalOf(input, "InputBegan"):Fire({ KeyCode = code, UserInputType = Enum.UserInputType.Keyboard }, false) end
-- A point on the screen looks this way
local pointed = Vector3.new(0, -1, 0)
roblox.implementMethod("Camera", "ScreenPointToRay", function() return { Origin = Vector3.zero, Direction = pointed } end)

---------------------------------------------------------------- meshes and pictures, with Roblox's rules
local allowed = true -- "Allow Mesh / Image APIs"
local room = math.huge -- how many editable meshes fit in memory
local editable, meshParts = 0, 0
type Inside = { points: { any }, uvs: { any }, corners: any, normals: { any }, faces: { any } }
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
	if #mesh.uvs > 0 and not mesh.corners then mesh.corners = ids end
end)
local built: { Inside } = {}
local sizes: { { any } } = {}
local pictures: { { any } } = {}
roblox.implementMethod("EditableImage", "WritePixelsBuffer", function(self: any, corner: any, area: any, data: buffer)
	local size
	for _, s in sizes do if s[1] == self then size = s[2] end end
	assert(corner.X >= 0 and corner.Y >= 0 and corner.X + area.X <= size.X and corner.Y + area.Y <= size.Y, "outside the picture")
	assert(buffer.len(data) == area.X * area.Y * 4, "the wrong number of pixels")
	table.insert(pictures, { self, corner, data, area.X })
end)
roblox.implementMethod("EditableImage", "Destroy", function() end)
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
		local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
		for _, p in inside(content.Object).points do low, high = low:Min(p), high:Max(p) end
		local part = new("MeshPart", nil, { Size = high - low })
		if process.args[4] then
			table.insert(built, inside(content.Object))
			part:SetAttribute("Mesh", #built)
		end
		return part
	end,
	CreateSurfaceAppearanceAsync = function(_: any, o: any)
		assert(o.ColorMap.Object, "no picture")
		local surface = roblox.Instance.new("SurfaceAppearance")
		for n, s in sizes do if s[1] == o.ColorMap.Object then surface:SetAttribute("Picture", n) end end
		return surface
	end,
}
for name, f in assets do roblox.implementMethod("AssetService", name, f) end

---------------------------------------------------------------- the scripts
local env: { [string]: any } = {
	game = place, workspace = workspace, task = task, os = { clock = clock },
	TweenInfo = { new = function() return {} end },
	warn = function(...) print("  the game warned:", ...) end,
}
for _, name in { "CFrame", "Content", "Color3", "Enum", "Instance", "UDim", "UDim2", "Vector2", "Vector3", "ColorSequence", "NumberRange", "NumberSequence", "NumberSequenceKeypoint" } do env[name] = roblox[name] end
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
	mine.Instance = { new = function(class: string): any
		local i = roblox.Instance.new(class)
		if class == "ScreenGui" then i.AbsoluteSize, i.AbsolutePosition = screenSize - Vector2.new(0, TOP), Vector2.zero end
		return i
	end }
	if module.Name == "IconSheet" or module.Name == "Maps" then -- Lune forgets the object when it's read back from a label, so number them
		mine.Content = { none = roblox.Content.none, fromObject = function(image: any): any
			for n, s in sizes do if s[1] == image then return roblox.Content.fromUri(`picture {n}`) end end
			error("that isn't a picture")
		end }
	end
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

local shots = process.args[4]
local function shoot(name: string, behind: string?)
	if not shots then return end
	fs.writeFile(`{shots}/{name}.html`, preview(playerGui, screenSize.X, screenSize.Y, TOP, behind or "background:#79a9d8", function(icon: any): (buffer?, number)
		local n = tonumber(string.match(icon.ImageContent.Uri or "", "^picture (%d+)$"))
		if not n then return nil, 0 end
		for _, p in pictures do
			if p[1] == sizes[n][1] and p[2] == icon.ImageRectOffset then return p[3], p[4] end
		end
		return nil, 0
	end))
end
allowed = process.args[3] ~= "refuse"
task.spawn(run, place:GetService("ReplicatedFirst").Farlands.Start)
check("the loading screen comes first", screen("FarlandsLoading").Enabled)
shoot("loading")
task.spawn(run, client.Main)
for _ = 1, 100 do
	frames(1)
	if took("ready") then break end
	check("joins", _ < 100)
end
folder = workspace.Minecraft
frames(30)
local painted = meshParts > 0
check("pictures if it may, else plain colours", painted == allowed, meshParts)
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
tell({ "items", { w = 0, all = true, set = { { 0, "stone", 64, 1, 0 }, { 1, "bread", 3, 0, 1 } } } }, { "teleport", { id = 7, at = { 8.5, 1, 8, 0, 0 } } })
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

-- Fighting: the charge, a miss, two hands, a bow, waiting
do
	local whole, right, left = screen("FarlandsScreen"), Enum.UserInputType.MouseButton2, Enum.UserInputType.MouseButton1
	local function click(button: any)
		press(button, true)
		frames(2)
		press(button, false)
		frames(4)
	end
	local function drain() for _, n in { "hit", "swing", "stab", "use", "use2", "item", "item2", "release", "dig", "undig", "interact" } do took(n) end end
	local function give(set: { any }) tell({ "items", { w = 0, set = set } }) end
	give({ { 0, "iron_sword", 1, 0, 0 }, { 40, "shield", 1, 0, 3 } })
	tell({ "body", { swift = 1.6 } }, { "spawn", { e = 7, k = "zombie", at = { 24, 1, 22, 0, 0 }, wide = 0.6, tall = 1.95 } })
	key(Enum.KeyCode.One)
	frames(60)
	check("full and in reach: ready", whole.Charge.Visible)
	drain()
	click(left)
	check("a hit", (took("hit") or {})[2] == 7)
	frames(6)
	local part = whole.Charge:FindFirstChildWhichIsA("Frame").Size.X.Scale
	check("charges after it", whole.Charge.Visible and part > 0.05 and part < 0.9, part)
	press(right, true)
	frames(6)
	check("a zombie doesn't stop the shield in the other hand", took("item2") ~= nil and took("item") == nil)
	click(left)
	check("no hitting behind it", took("hit") == nil)
	press(right, false)
	frames(6)
	check("down again", took("release") ~= nil)
	tell({ "despawn", 7 })
	camera.CFrame = roblox.CFrame.Angles(math.rad(60), 0, 0)
	frames(6)
	drain()
	click(left)
	check("swings at the air", took("swing") ~= nil and took("hit") == nil)
	click(left)
	check("and not again at once", took("swing") == nil)
	frames(40)
	give({ { 0, "bow", 1, 0, 3 }, { 9, "arrow", 5, 0, 0 } })
	frames(4)
	drain()
	press(right, true)
	frames(50)
	check("draws the bow, not the shield", took("item") ~= nil and took("item2") == nil)
	check("and sees less around it", camera.FieldOfView < 69, camera.FieldOfView)
	press(right, false)
	frames(60)
	check("shoots", took("release") ~= nil and math.abs(camera.FieldOfView - 70) < 0.01, camera.FieldOfView)
	press(right, true)
	frames(10)
	took("item")
	key(Enum.KeyCode.Three)
	frames(6)
	check("putting it away doesn't shoot", took("release") == nil)
	press(right, false)
	frames(6)
	give({ { 0, "ender_pearl", 5, 0, 2 }, { 40 } })
	key(Enum.KeyCode.One)
	frames(6)
	drain()
	click(right)
	check("throws a pearl", took("item") ~= nil)
	tell({ "cool", { i = "ender_pearl", ticks = 20 } })
	frames(12)
	click(right)
	check("not two in a row", took("item") == nil)
	frames(70)
	click(right)
	check("but later", took("item") ~= nil)
	give({ { 0, "iron_spear", 1, 0, 3 } })
	frames(70)
	drain()
	click(left)
	click(left)
	check("a spear pokes, once it's ready again", took("stab") ~= nil and took("hit") == nil and took("swing") == nil)
	give({ { 0, "stone", 64, 1, 4 } })
	tell({ "body", {} })
	frames(12)
	check("fists and blocks don't show a charge", not whole.Charge.Visible)
	drain()
end

-- Effects
do
	local effects = workspace.Effects
	local function count(class: string, test: ((any) -> boolean)?): number
		local n = 0
		for _, d in effects:GetDescendants() do if d:IsA(class) and (not test or test(d)) then n += 1 end end
		return n
	end
	local function lying(part: any): boolean return part.ClassName == "Part" and part.CFrame.Position.Y < 10000 and part.Size.X < 1 and part.Transparency == 0 end
	sparked = 0
	tell({ "puff", { n = "flame", at = { 8, 3, 8 }, c = 5 } }, { "puff", { n = "note", at = { 8, 3, 8 }, c = 0, o = { 0.5, 0, 0 }, s = 1 } }, { "puff", { n = "cloud", at = { 8, 3, 8 }, c = 0, o = { 0, 1, 0 }, s = 0.2 } })
	frames(2)
	check("flames, notes, and one that goes its own way", sparked == 7, sparked)
	tell({ "puff", { n = "flame", at = { 80, 3, 8 }, c = 5 } })
	frames(2)
	check("not what's far off", sparked == 7, sparked)
	sparked = 0
	for i = 1, 200 do tell({ "puff", { n = "dust", at = { 8, 3, 8 }, c = 1, d = i * 1000 } }) end
	frames(2)
	check("only so many at once", count("ParticleEmitter") <= 48 and sparked <= 48, `{count("ParticleEmitter")} {sparked}`)
	tell({ "puff", { n = "block", at = { 8.5, 2.5, 8.5 }, c = 30, o = { 0.3, 0.3, 0.3 }, b = 1 } })
	frames(2)
	local pieces = count("Part", lying)
	check("a block falls to pieces", pieces >= 25 and pieces <= 40, pieces)
	frames(20)
	local lowest = math.huge
	for _, d in effects:GetDescendants() do if d.ClassName == "Part" and lying(d) then lowest = math.min(lowest, d.CFrame.Position.Y) end end
	check("which stay on the ground", lowest >= 2.9, lowest)
	frames(120)
	check("and go", count("Part", lying) == 0, count("Part", lying))

	-- Cracks, by someone else
	local function cracks(): number return count("BasePart", function(p) return math.abs(p.Size.X - 3) < 0.1 and p.Size.X > 3 and (p.CFrame.Position - Vector3.new(4.5, 1.5, 4.5)).Magnitude < 2 end) end
	tell({ "crack", { e = 55, at = { 1, 0, 1 }, n = 3 } })
	frames(10)
	local one = cracks()
	check("a block cracks", one >= 1, one)
	tell({ "crack", { e = 55, at = { 1, 0, 1 }, n = 6 } })
	frames(10)
	check("more, but in one place", cracks() == one, cracks())
	tell({ "crack", { e = 55, at = { 1, 0, 1 }, n = -1 } })
	frames(3)
	check("until they stop", cracks() == 0, cracks())

	-- A chest, a piston and a beacon
	tell({ "states", { ["200"] = { n = "chest", p = "facing=north,type=single,waterlogged=false", c = 9402184, b = { 1, 0, 1, 15, 14, 15 } }, ["201"] = { n = "sticky_piston", p = "extended=false,facing=east", c = 7368816, o = 1, b = 1 },
		["202"] = { n = "beacon", c = 0xAAFFFF, b = 1 }, ["203"] = { n = "iron_block", c = 0xEEEEEE, o = 1, b = 1 }, ["204"] = { n = "red_stained_glass", c = 0xFF0000, b = 1 } } })
	tell({ "block", { 4, 1, 4, 200 } }, { "block", { 26, 1, 20, 201 } }, { "block", { 27, 1, 20, 1 } })
	frames(40)
	local quiet = count("BasePart", function(p) return p.Transparency < 1 and p.CFrame.Position.Y < 10000 end)
	tell({ "lid", { at = { 4, 1, 4 }, n = 1 } })
	frames(60)
	local function drawn(): number return count("BasePart", function(p) return p.Transparency < 1 and p.CFrame.Position.Y < 10000 end) - quiet end
	check("a chest opens", drawn() >= 2, drawn())
	local high = 0
	for _, d in effects:GetDescendants() do if d:IsA("BasePart") and d.Transparency < 1 and d.CFrame.Position.Y < 100 then high = math.max(high, d.CFrame.Position.Y) end end
	check("upwards", high > 5.6, high)
	tell({ "lid", { at = { 4, 1, 4 }, n = 0 } })
	frames(90)
	check("and closes", drawn() == 0, drawn())
	tell({ "lid", { at = { 4, 1, 4 }, n = 1 } })
	frames(40)
	tell({ "block", { 4, 1, 4, 0 } })
	frames(10)
	check("a broken chest leaves no lid", drawn() == 0, drawn())
	tell({ "slide", { at = { 26, 1, 20 }, d = 5, out = 1 } })
	frames(6)
	check("a piston pushes a block along", drawn() >= 1, drawn())
	tell({ "block", { 27, 1, 20, 0 } }, { "block", { 28, 1, 20, 1 } })
	frames(60)
	check("which is then simply there", drawn() == 0, drawn())

	for x = 1, 3 do for z = 9, 11 do tell({ "block", { x, 1, z, 203 } }) end end
	tell({ "block", { 2, 2, 10, 202 } })
	frames(80)
	local function beams(): number return count("Part", function(p) return p.Size.Y > 100 end) end
	check("a beacon shines", beams() == 2, beams())
	tell({ "block", { 2, 5, 10, 204 } })
	frames(80)
	local red = count("Part", function(p) return p.Size.Y > 100 and p.Color.R > 0.6 and p.Color.B < 0.3 end)
	check("red above red glass", red == 2, red)
	tell({ "block", { 2, 8, 10, 1 } })
	frames(80)
	check("not through stone", beams() == 0, beams())
	for x = 1, 3 do for z = 9, 11 do tell({ "block", { x, 1, z, 0 } }) end end
	tell({ "block", { 2, 2, 10, 0 } }, { "block", { 2, 5, 10, 0 } }, { "block", { 2, 8, 10, 0 } }, { "block", { 26, 1, 20, 0 } }, { "block", { 28, 1, 20, 0 } })

	sparked = 0
	tell({ "burst", { at = { 8, 20, 8 }, l = { { 0, { 0xFF0000 }, {}, 0, 0 }, { 1, { 0x00FF00, 0x0000FF }, { 0xFFFFFF }, 1, 1 }, { 4, { 0xFFFF00 }, {}, 0, 0 } } } })
	frames(3)
	check("fireworks", sparked > 200, sparked)
	tell({ "burst", { at = { 8, 20, 8 }, l = { { 3, { 0x00FF00 }, {}, 0, 0 } } } })
	frames(3)
	check("with a face in them", count("Part", function(p) return p.Material == Enum.Material.Neon and p.CFrame.Position.Y < 10000 end) > 15)
	frames(150)
	tell({ "spawn", { e = 90, k = "lightning_bolt", at = { 12, 1, 12, 0, 0 }, wide = 0, tall = 0 } })
	frames(2)
	local bolts = count("Part", function(p) return p.Size.Z > 10 and p.Material == Enum.Material.Neon end)
	check("lightning strikes", bolts == 14, bolts)
	frames(30)
	check("once", count("Part", function(p) return p.Size.Z > 10 and p.Material == Enum.Material.Neon end) == 0)
	tell({ "despawn", 90 })

	-- What burns and glows
	tell({ "spawn", { e = 91, k = "cow", at = { 12, 1, 12, 0, 0 }, wide = 0.9, tall = 1.4 } }, { "look", { e = 91, l = { f = 1, g = 1, x = { 0xFF00FF } } } })
	frames(10)
	local fires, glows = 0, 0
	for _, d in folder:GetDescendants() do
		if d.Name == "Burns" then fires += 1 elseif d.Name == "Glows" then glows += 1 end
	end
	check("a cow on fire, glowing", fires == 1 and glows == 1, `{fires} {glows}`)
	tell({ "look", { e = 91, l = {} } })
	frames(10)
	for _, d in folder:GetDescendants() do check("not any more", d.Name ~= "Burns" and d.Name ~= "Glows") end
	tell({ "despawn", 91 }, { "body", { fire = 1 } })
	frames(3)
	local burning = 0
	for _, d in screen("FarlandsScreen").Parent:GetDescendants() do if d:IsA("Frame") and d.Visible and math.abs(d.Size.Y.Scale - 0.45) < 0.001 and d.Size.X.Scale == 1 then burning += 1 end end
	check("they burn themselves", burning == 1, burning)
	tell({ "body", {} })
	frames(30)
end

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

-- The bag, with a mouse
input.PreferredInput = Enum.PreferredInput.KeyboardAndMouse
signalOf(input, "changed PreferredInput"):Fire()
local win = loaded["StarterPlayer.StarterPlayerScripts.Farlands.Window"]
local function windowNow(): any return screen("FarlandsWindow") end
local function slotButton(shows: (any) -> boolean, inside: any?): any
	for _, d in (inside or windowNow()):GetDescendants() do
		if d:IsA("TextButton") and shows(d) then return d end
	end
	return nil
end
local function called(name: string): any return slotButton(function(b) return b.Text == name and b.Visible end) end
-- Where a slot is: they're made in order, and the last 36 are the bag and the quick bar
local function slot(n: number): any
	local all = {}
	for _, d in windowNow().Panel:GetChildren() do if d:IsA("TextButton") and d.Text == "" then table.insert(all, d) end end
	return if n >= 100 then all[n - 99] elseif n >= 9 then all[#all - 36 + n - 8] else all[#all - 8 + n]
end
local function middle(b: any): any
	local panel = windowNow().Panel
	local corner = (windowNow().AbsoluteSize - Vector2.new(panel.Size.X.Offset, panel.Size.Y.Offset)) / 2
	return Vector3.new(corner.X + b.Position.X.Offset + b.Size.X.Offset / 2, corner.Y + b.Position.Y.Offset + b.Size.Y.Offset / 2, 0)
end
local function click(from: any, kind: any?, to: any?)
	local on = { UserInputType = kind or Enum.UserInputType.MouseButton1, Position = middle(from), KeyCode = Enum.KeyCode.F15 }
	signalOf(from, "InputBegan"):Fire(on)
	on.Position = if to == nil then on.Position elseif typeof(to) == "Vector3" then to else middle(to)
	signalOf(input, "InputEnded"):Fire(on, false)
end
local function all(kind: string): { { any } }
	local found = {}
	for _, m in sent do if m[1] == kind then table.insert(found, m) end end
	for i = #sent, 1, -1 do if sent[i][1] == kind then table.remove(sent, i) end end
	return found
end
-- Pictures are drawn a few at a time, and end up in the right squares
local function pictured(b: any): boolean return string.find(b.ImageLabel.ImageContent.Uri or "", "^picture") ~= nil end
local function shows(n: number): string -- what a slot looks like it holds
	local b = slot(n)
	return if b.ImageLabel.Visible then b:FindFirstChildOfClass("TextLabel").Text else "empty"
end
tell({ "items", { w = 0, all = true, set = {
	{ 0, "iron_sword", 1, 0, 0, { d = 72, m = 1 } }, { 1, "diamond_pickaxe", 1, 0, 0, { d = 15, m = 1, e = { "Efficiency 4", "Unbreaking 3" } } }, { 2, "stone_axe", 1, 0, 0, { d = 38, m = 1 } }, { 3, "bow", 1, 0, 1, { m = 1 } }, { 4, "bread", 14, 0, 1 }, { 5, "cooked_beef", 9, 0, 1 }, { 6, "stone", 40, 1, 0 }, { 8, "bucket", 1, 0, 0, { m = 16 } },
	{ 9, "stone", 64, 1, 0 }, { 10, "stone", 41, 1, 0 }, { 11, "oak_planks", 52, 0, 0 }, { 12, "stick", 18, 0, 0 }, { 13, "coal", 33, 0, 0 }, { 14, "raw_iron", 12, 0, 0 }, { 15, "iron_ingot", 9, 0, 0 }, { 16, "string", 6, 0, 0 }, { 17, "bone", 4, 0, 0 }, { 19, "glass", 16, 6, 0 }, { 20, "torch", 48, 0, 0 }, { 21, "wheat_seeds", 11, 0, 0 }, { 23, "feather", 7, 0, 0 }, { 24, "water_bucket", 1, 0, 0, { m = 1 } }, { 28, "redstone", 22, 0, 0 }, { 29, "diamond", 3, 0, 0, { n = 1, l = { 2, 3 } } }, { 31, "book", 2, 0, 0 },
	{ 36, "golden_boots", 1, 0, 0, { m = 1 } }, { 38, "iron_chestplate", 1, 0, 0, { d = 90, m = 1 } }, { 39, "iron_helmet", 1, 0, 0, { m = 1 } }, { 40, "shield", 1, 0, 1, { m = 1 } },
} } }, { "word", { 1, "Heart of the mountain" } }, { "word", { 2, "Found under the old mine" } })
tell({ "recipes", {
	["3"] = { o = { "crafting_table", 1, 2 }, n = { { 4, "oak_planks", "birch_planks" } }, c = 3, s = 1 }, ["4"] = { o = { "stick", 4, 0 }, n = { { 2, "oak_planks", "birch_planks" } }, c = 3, s = 1 },
	["5"] = { o = { "chest", 1, 0 }, n = { { 8, "oak_planks", "birch_planks" } }, c = 3 }, ["6"] = { o = { "iron_pickaxe", 1, 0 }, n = { { 3, "iron_ingot" }, { 2, "stick" } }, c = 2 }, ["7"] = { o = { "torch", 4, 0 }, n = { { 1, "coal", "charcoal" }, { 1, "stick" } }, c = 3, s = 1 },
	["8"] = { o = { "tnt", 1, 0 }, n = { { 5, "gunpowder" }, { 4, "sand" } }, c = 1 }, ["9"] = { o = { "shears", 1, 0 }, n = { { 2, "iron_ingot" } }, c = 2, s = 1 }, ["10"] = { o = { "paper", 3, 0 }, n = { { 3, "sugar_cane" } }, c = 3 },
} }, { "known", { add = { 3, 4, 5, 6, 7, 8, 9, 10 }, remove = {}, all = true } })
frames(20)
shoot("playing")
stick = Vector3.new(0, 0, -1)
key(Enum.KeyCode.E)
frames(20)
check("E opens the bag and frees the mouse", windowNow().Enabled and screen("FarlandsBack").Enabled and called("X") ~= nil)
took("move")
frames(6)
move = took("move") or {}
local stood = move[4]
frames(6)
check("and stops walking", (took("move") or {})[4] == stood)
stick = Vector3.zero
if painted then check("with their pictures", pictured(slot(9)) and pictured(slot(0)) and not slot(18).ImageLabel.Visible) end
check("shows what's there", shows(9) == "64" and shows(0) == "" and shows(18) == "empty", shows(9))
click(slot(12))
frames(6)
check("picking up sends nothing yet", #all("carry") == 0 and win ~= nil)
click(slot(18))
frames(6)
local moved = all("carry")
check("putting down moves it", #moved == 1 and table.concat(moved[1], " ") == "carry 0 12 18 0", if moved[1] then table.concat(moved[1], " ") else "")
check("and shows it at once", shows(18) == "18" and shows(12) == "empty")
frames(100)
check("until the server doesn't agree", shows(18) == "empty" and shows(12) == "18")
click(slot(9), Enum.UserInputType.MouseButton2)
click(slot(18))
frames(6)
check("right click takes half", table.concat(all("carry")[1], " ") == "carry 0 9 18 1" and shows(9) == "32" and shows(18) == "32")
tell({ "items", { w = 0, set = { { 9, "stone", 32, 1, 0 }, { 18, "stone", 32, 1, 0 } } } })
click(slot(13), nil, slot(18))
frames(6)
check("dragging swaps", table.concat(all("carry")[1], " ") == "carry 0 13 18 0" and shows(13) == "32" and shows(18) == "33")
frames(100)
down[tostring(Enum.KeyCode.LeftShift)] = true
click(slot(14))
down = {}
check("Shift-click sends across", table.concat((function() frames(6) return all("quick") end)()[1], " ") == "quick 0 14")
click(slot(15), nil, Vector3.new(5, 300, 0))
frames(6)
check("dragging out throws it", table.concat(all("throw")[1], " ") == "throw 0 15 1")
frames(100)
click(slot(11))
frames(6)
shoot("held")
click(slot(11))
frames(6)
check("putting it back does nothing", #all("carry") == 0)
-- Making things
local list = windowNow().Panel.Make
local first = slotButton(function(b) return b.Position.X.Offset < 10 and b.Position.Y.Offset < 10 end, list)
signalOf(first, "Activated"):Fire({ UserInputType = Enum.UserInputType.MouseButton1 })
frames(20)
check("what can be made comes first, with what it takes", text("Shears") or text("Crafting table") or text("Stick"))
shoot("bag")
signalOf(called("Make 1"), "Activated"):Fire({ UserInputType = Enum.UserInputType.MouseButton1 })
signalOf(called("Make 1"), "Activated"):Fire({ UserInputType = Enum.UserInputType.MouseButton1 })
frames(6)
local making = all("make")
check("makes one, and not again within a moment", #making == 1 and making[1][4] == 0)
key(Enum.KeyCode.E)
frames(6)
check("E closes it", not windowNow().Enabled and table.concat(all("close")[1], " ") == "close 0")
key(Enum.KeyCode.Three)
frames(6)
check("and the keys play again", (took("slot") or {})[2] == 2)

-- A chest, a furnace, a workbench and a plugin's menu
tell({ "window", { id = 4, kind = "generic_9x3", size = 27 } }, { "items", { w = 4, set = { { 100, "oak_planks", 64, 0, 0 }, { 103, "gold_ingot", 31, 0, 0 }, { 104, "emerald", 5, 0, 0 }, { 126, "apple", 7, 0, 1 } } } })
frames(20)
check("a chest opens by itself", windowNow().Enabled and text("Storage") and shows(100) == "64" and shows(126) == "7")
shoot("chest")
click(slot(103))
click(slot(30))
frames(6)
check("takes something out", table.concat(all("carry")[1], " ") == "carry 4 103 30 0" and shows(30) == "31")
tell({ "items", { w = 0, set = { { 101, "dirt", 1, 0, 0 } } } })
frames(6)
check("news about another window stays out of this one", shows(101) == "empty")
tell({ "window", { id = 0 } })
frames(6)
check("closes when the server says so", not windowNow().Enabled and #all("close") == 0)
tell({ "window", { id = 5, kind = "furnace", size = 3 } }, { "items", { w = 5, set = { { 100, "raw_iron", 8, 0, 0 }, { 101, "coal", 3, 0, 0 }, { 102, "iron_ingot", 4, 0, 0 } } } }, { "progress", { id = 5, values = { 800, 1600, 120, 200, 0, 0, 0, 0, 0, 0 } } })
frames(20)
local full = false
for _, d in windowNow():GetDescendants() do if d:IsA("Frame") and math.abs(d.Size.X.Scale - 0.6) < 0.01 then full = true end end
check("a furnace shows how far it is", full and shows(102) == "4")
shoot("furnace")
tell({ "window", { id = 6, kind = "crafting", size = 10 } })
frames(20)
check("a workbench has nine places and the list", shows(109) == "empty" and windowNow().Panel:FindFirstChild("Make") ~= nil and text("Workbench"))
shoot("workbench")
tell({ "window", { id = 7, kind = "generic_9x1", size = 9, title = 4, menu = true } }, { "items", { w = 7, set = { { 104, "compass", 1, 0, 0, { n = 5 } } } } }, { "word", { 4, "Where to?" } }, { "word", { 5, "Spawn" } })
frames(20)
check("a plugin's menu has its own title", text("Where to?"))
click(slot(104))
click(slot(104), Enum.UserInputType.MouseButton2)
frames(6)
local pressed = all("press")
check("and its items are buttons", #pressed == 2 and table.concat(pressed[1], " ") == "press 7 104 0" and pressed[2][4] == 1)
shoot("menu")
signalOf(called("X"), "Activated"):Fire({ UserInputType = Enum.UserInputType.MouseButton1 })
frames(6)
check("closes it for the server too", table.concat(all("close")[1], " ") == "close 7")

-- The same with fingers
input.PreferredInput = Enum.PreferredInput.Touch
signalOf(input, "changed PreferredInput"):Fire()
signalOf(hud.Quick.Bag, "Activated"):Fire({ UserInputType = Enum.UserInputType.Touch })
frames(20)
check("the button opens the bag", windowNow().Enabled and hud.Quick.Bag.Visible)
local tap = Enum.UserInputType.Touch
click(slot(12), tap)
frames(6)
check("the card says how until then", not text("Tap an item"))
check("a tap offers what to do", called("Send across") ~= nil and called("Half") ~= nil and called("Drop") ~= nil)
shoot("touch")
signalOf(called("Half"), "Activated"):Fire({ UserInputType = tap })
click(slot(18), tap)
frames(6)
check("half, then where", table.concat(all("carry")[1], " ") == "carry 0 12 18 1")
frames(100)
click(slot(12), tap)
click(slot(12), tap)
frames(6)
check("two taps send it across", table.concat(all("quick")[1], " ") == "quick 0 12")
frames(100)
local finger2 = { UserInputType = tap, Position = middle(slot(9)), KeyCode = Enum.KeyCode.F15 }
signalOf(slot(9), "InputBegan"):Fire(finger2)
frames(40)
signalOf(input, "InputEnded"):Fire(finger2, false)
click(slot(22), tap)
frames(6)
check("holding takes half", table.concat(all("carry")[1], " ") == "carry 0 9 22 1")
took("use")
took("dig")
signalOf(input, "TouchStarted"):Fire(finger, false)
frames(40)
signalOf(input, "TouchEnded"):Fire(finger, false)
frames(6)
check("nothing behind it is touched", took("use") == nil and took("dig") == nil)
signalOf(called("X"), "Activated"):Fire({ UserInputType = tap })
frames(6)

-- And a gamepad
input.PreferredInput = Enum.PreferredInput.Gamepad
signalOf(input, "changed PreferredInput"):Fire()
all("close")
pad(Enum.KeyCode.ButtonY)
frames(20)
check("Y opens the bag", windowNow().Enabled)
signalOf(slot(11), "SelectionGained"):Fire()
signalOf(slot(11), "Activated"):Fire({ UserInputType = Enum.UserInputType.Gamepad1 })
signalOf(slot(22), "SelectionGained"):Fire()
pad(Enum.KeyCode.ButtonX)
frames(6)
check("A picks up, X puts one down", table.concat(all("carry")[1], " ") == "carry 0 11 22 2")
pad(Enum.KeyCode.ButtonY)
frames(6)
check("Y sends it across", #all("quick") == 1)
pad(Enum.KeyCode.ButtonB)
frames(6)
check("B closes, and doesn't sneak", not windowNow().Enabled and #all("close") == 1 and (took("move") or {})[7] // 2 % 2 == 0)

-- On a phone, both ways up
for name, size in { phone = Vector2.new(812, 375), tall = Vector2.new(390, 844) } :: { [string]: any } do
	screenSize = size
	windowNow().AbsoluteSize = size - Vector2.new(0, TOP)
	signalOf(windowNow(), "changed AbsoluteSize"):Fire()
	tell({ "window", { id = 8, kind = "generic_9x6", size = 54 } }, { "items", { w = 8, set = { { 100, "oak_planks", 64, 0, 0 }, { 153, "apple", 7, 0, 1 } } } })
	frames(20)
	local panel = windowNow().Panel
	check("fits a phone, " .. name, panel.Size.X.Offset <= size.X and panel.Size.Y.Offset <= size.Y - TOP and slot(9).Size.X.Offset >= 28, `{panel.Size} {slot(9).Size}`)
	shoot(name)
	tell({ "window", { id = 0 } })
	key(Enum.KeyCode.E)
	frames(20)
	shoot(name .. " bag")
	key(Enum.KeyCode.E)
	frames(6)
end
screenSize = Vector2.new(1280, 720)
windowNow().AbsoluteSize = screenSize - Vector2.new(0, TOP)

---------------------------------------------------------------- chat, creative, the other windows
input.PreferredInput = Enum.PreferredInput.KeyboardAndMouse
signalOf(input, "changed PreferredInput"):Fire()
local function press1(b: any) signalOf(b, "Activated"):Fire({ UserInputType = Enum.UserInputType.MouseButton1 }) end
local function sentNow(kind: string): string -- all inputs of a kind, as text
	frames(6)
	local lines = {}
	for _, m in all(kind) do
		local parts = {}
		for i, p in m do parts[i] = tostring(p) end
		table.insert(lines, table.concat(parts, " "))
	end
	return table.concat(lines, ", ")
end

-- Chat
check("bubbles are on", bubbleChat.Enabled)
tell({ "phrases", { list = { 40, 41 } } }, { "word", { 40, "Hello!" } }, { "word", { 41, "Follow me" } })
frames(3)
check("says who hears what", #chatted == 1 and string.find(chatted[1], "Players on Minecraft", 1, true) ~= nil)
tell({ "system", { text = 42 } }, { "system", { text = 43 } }, { "word", { 43, "second" } })
frames(3)
check("waits for texts to be checked", #chatted == 1)
tell({ "word", { 42, "<b>Bob</b> & Al joined" } })
frames(3)
check("then shows them in order, as plain text", chatted[2] == "&lt;b&gt;Bob&lt;/b&gt; &amp; Al joined" and chatted[3] == "second", chatted[2])
tell({ "system", { text = 44 } }, { "system", { text = 43 } })
frames(60 * 9)
check("one that never comes doesn't hold up the rest", #chatted == 4 and chatted[4] == "second")
tell({ "spawn", { e = 60, k = "player", at = { 24, 1, 20, 0, 0 }, wide = 0.6, tall = 1.8, n = 45, u = 77 } }, { "word", { 45, "Steph" } }, { "said", { from = 45, e = 60, k = 2 } })
frames(3)
check("a phrase shows who said it, over their head", chatted[5] == "<b>Steph</b>: Follow me" and bubbles[1][2] == "Follow me" and bubbles[1][1].Parent.Parent == folder)
tell({ "chat", { from = 45, e = 60, text = 46 } }, { "word", { 46, "anyone for <gold>?" } })
frames(3)
check("so does what someone typed on Minecraft", chatted[6] == "<b>Steph</b>: anyone for &lt;gold&gt;?" and bubbles[2][2] == "anyone for <gold>?", chatted[6])
tell({ "phrases", { list = { 40, 41 }, typed = true } })
frames(3)
check("explains it only once", #chatted == 6)
local body = new("Part", nil)
local figure = new("Model", workspace)
body.Parent = figure
figure.PrimaryPart = body
friends[77] = { Character = figure }
frames(3)
check("and Roblox's own bubbles are over it too", (body.CFrame.Position - bubbles[1][1].CFrame.Position).Magnitude < 8, body.CFrame.Position)
key(Enum.KeyCode.T)
frames(3)
local phraseScreen = screen("FarlandsPhrases")
check("T opens the phrases", phraseScreen.Enabled and text("Say to everyone"))
shoot("phrases")
press1(slotButton(function(b) return b.Text == "Follow me" end, phraseScreen))
check("says the one picked", sentNow("phrase") == "phrase 1" and not phraseScreen.Enabled)
key(Enum.KeyCode.T)
frames(3)
press1(slotButton(function(b) return b.Text == "Hello!" end, phraseScreen))
check("but not twice in a second", sentNow("phrase") == "")
typingIn.IsFocused = true
stick = Vector3.new(0, 0, -1)
frames(40) -- until it has stopped sliding
took("move")
frames(6)
local still = (took("move") or {})[4]
frames(6)
check("stands still while typing in the chat", (took("move") or {})[4] == still)
typingIn.IsFocused = false
stick = Vector3.zero

-- What the server shows: titles, the line above the quick bar, levels
tell({ "title", { title = 46, sub = 47, ticks = 40 } }, { "bar", { text = 48 } }, { "xp", { level = 12, part = 0.5 } }, { "word", { 46, "Welcome" } })
frames(3)
check("a title waits for both texts", not text("Welcome"))
tell({ "word", { 47, "to the mine" } }, { "word", { 48, "Day 3" } })
frames(3)
check("then shows", text("Welcome") and text("to the mine") and text("Day 3") and text("12"))
shoot("title")
frames(60 * 4)
check("and goes away", not text("Welcome") and not text("Day 3"))

-- Entities: plain boxes, but the right size, named, and hidden when they should be
local STUDS = loaded["StarterPlayer.StarterPlayerScripts.Farlands.Renderer"].STUDS
local origin = bubbles[1][1].CFrame.Position -- Steph's feet, at 24, 1, 20
local function thing(x: number, y: number, z: number): any -- the model that stands there
	local want = origin + Vector3.new(x - 24, y - 1, z - 20) * STUDS
	for _, m in folder:GetChildren() do
		if m:IsA("Model") and m.PrimaryPart and (m.PrimaryPart.CFrame.Position - want).Magnitude < 0.05 then return m end
	end
	return nil
end
local function biggest(m: any): any
	local best: any = nil
	for _, p in m:GetChildren() do if p:IsA(if bodies then "MeshPart" else "Part") and p ~= m.PrimaryPart and (not best or p.Size.Y > best.Size.Y) then best = p end end
	return best
end
local function seen(m: any): string
	for _, d in m:GetDescendants() do if d:IsA("TextLabel") then return d.Text end end
	return ""
end
tell({ "spawn", { e = 61, k = "cow", at = { 20, 1, 20, 0, 0 }, wide = 0.9, tall = 1.4 } }, { "spawn", { e = 62, k = "sheep", at = { 18, 1, 20, 0, 0 }, wide = 0.9, tall = 1.3 } }, { "spawn", { e = 63, k = "armor_stand", at = { 16, 1, 20, 0, 0 }, wide = 0.5, tall = 1.975 } },
	{ "spawn", { e = 64, k = "item", at = { 14, 1, 20, 0, 0 }, wide = 0.25, tall = 0.25 } }, { "spawn", { e = 65, k = "zombie", at = { 12, 1, 20, 0, 0 }, wide = 0.6, tall = 1.95 } })
tell({ "look", { e = 61, l = { b = 1, s = 0.5 } } }, { "look", { e = 62, l = { c = 14 } } }, { "look", { e = 63, l = { h = 1, n = 50, v = 1 } } }, { "look", { e = 64, l = { i = { "bread", 0 } } } }, { "look", { e = 65, l = { n = 50 } } }, { "word", { 50, "Shop" } })
frames(if bodies then 240 else 3)
if not bodies then
	check("a calf is half as big", math.abs(biggest(thing(20, 1, 20)).Size.Y - 0.7 * STUDS) < 0.01, biggest(thing(20, 1, 20)).Size.Y)
	local red = biggest(thing(18, 1, 20)).Color
	check("a red sheep is red", red.R > red.B * 2)
end
check("hidden things show only their name", biggest(thing(16, 1, 20)) == nil and seen(thing(16, 1, 20)) == "Shop")
check("names meant for a closer look don't show from afar", seen(thing(12, 1, 20)) == "")
frames(20)
if painted then
	local icon = nil
	for _, d in thing(14, 1, 20):GetDescendants() do if d:IsA("ImageLabel") then icon = d end end
	check("a dropped item shows its picture", icon ~= nil and string.find(icon.ImageContent.Uri or "", "^picture") ~= nil)
end
local zombie = thing(12, 1, 20)
if bodies then
	local function parts(m: any): { any }
		local all = {}
		for _, p in m:GetChildren() do if p:IsA("MeshPart") then table.insert(all, p) end end
		return all
	end
	-- How far its parts are from its feet, all together
	local function shape(m: any): number
		local all = 0
		for _, p in parts(m) do
			local at = m.PrimaryPart.CFrame:Inverse() * p.CFrame
			all += at.Position.Magnitude + math.abs(at.LookVector.Y) * 7 + math.abs(at.LookVector.X) * 3
		end
		return all
	end
	check("mobs have a body of parts", #parts(thing(20, 1, 20)) > 0 and #parts(zombie) > 1, #parts(zombie))
	for _, p in parts(zombie) do check("with a picture on each", p:FindFirstChildWhichIsA("SurfaceAppearance") ~= nil) end
	check("no boxes", #zombie:GetChildren() == #parts(zombie) + 1, #zombie:GetChildren())
	local usual = shape(zombie)
	tell({ "act", { 65, 1 } })
	frames(8)
	tell({ "act", { 65, 4 } })
	frames(1)
	check("sparks when it's hit well", sparked > 0)
	check("swings its arm", math.abs(shape(zombie) - usual) > 0.05, shape(zombie) - usual)
	frames(60)
	usual = shape(zombie)
	tell({ "move", { 65, { 12, 1, 20, 40, 0 } } })
	frames(20)
	check("turns its head", math.abs(shape(zombie) - usual) > 0.02 or zombie.PrimaryPart.CFrame.LookVector.X ~= 0)
	local least, most = math.huge, -math.huge
	for i = 1, 40 do
		tell({ "move", { 65, { 12, 1, 20 + i * 0.15, 0, 0 } } })
		frames(3)
		least, most = math.min(least, shape(zombie)), math.max(most, shape(zombie))
	end
	check("moves its legs when it walks", most - least > 0.3, most - least)
	check("faces where it goes", zombie.PrimaryPart.CFrame.LookVector.Z > 0.9, zombie.PrimaryPart.CFrame.LookVector)
	tell({ "move", { 65, { 12, 1, 20, 0, 0 } } })
	frames(120)
	local bare = #parts(zombie)
	tell({ "look", { e = 65, l = { w = { main_hand = { "iron_sword", 0 }, helmet = { "iron_helmet", 0 } } } } })
	frames(1)
	check("keeps its body while it puts things on", #parts(zombie) == bare)
	frames(60)
	check("holds and wears things", #parts(zombie) > bare + 1, #parts(zombie))
	tell({ "look", { e = 65, l = { h = 1, w = { main_hand = { "iron_sword", 0 } } } } })
	frames(60)
	check("what hidden mobs hold still shows", #parts(zombie) == 1, #parts(zombie))
	tell({ "look", { e = 65, l = {} } })
	frames(60)
	check("and it can be seen again", #parts(zombie) == bare, #parts(zombie))
	local made = meshParts
	tell({ "spawn", { e = 66, k = "zombie", at = { 10, 1, 20, 0, 0 }, wide = 0.6, tall = 1.95 } })
	frames(30)
	check("a second zombie needs nothing new", meshParts == made and #parts(thing(10, 1, 20)) == bare)
	tell({ "despawn", 66 })
	tell({ "spawn", { e = 67, k = "wolf", at = { 10, 1, 20, 0, 0 }, wide = 0.6, tall = 0.85 } }, { "look", { e = 67, l = { p = 4, c = 14 } } })
	tell({ "spawn", { e = 68, k = "falling_block", at = { 8, 1, 20, 0, 0 }, wide = 1, tall = 1 } }, { "look", { e = 68, l = { i = { "", 1 } } } })
	tell({ "spawn", { e = 69, k = "arrow", at = { 6, 1, 20, 90, 30 }, wide = 0.5, tall = 0.5 } })
	tell({ "spawn", { e = 70, k = "player", n = 50, at = { 4, 1, 20, 90, 30 }, wide = 0.6, tall = 1.8 } }, { "look", { e = 70, l = { k = { "steve", "slim" }, p = 1 } } })
	frames(120)
	check("pets sit", #parts(thing(10, 1, 20)) > 0)
	check("falling blocks are blocks", #parts(thing(8, 1, 20)) == 1 and math.abs(parts(thing(8, 1, 20))[1].Size.Y - STUDS) < 0.01)
	check("arrows point the other way", thing(6, 1, 20).PrimaryPart.CFrame.LookVector.X > 0.9, thing(6, 1, 20).PrimaryPart.CFrame.LookVector)
	check("players have a body", #parts(thing(4, 1, 20)) > 1)
	do -- Aiming: straight ahead, not behind them
		local function ahead(): number
			local m, most = thing(4, 1, 20), -math.huge
			for _, p in parts(m) do most = math.max(most, -(m.PrimaryPart.CFrame:Inverse() * p.CFrame).Position.Z) end
			return most
		end
		local bow = { k = { "steve", "slim" }, w = { main_hand = { "bow", 0 } } }
		tell({ "move", { 70, { 4, 1, 20, 90, 0 } } }, { "look", { e = 70, l = bow } })
		frames(60)
		local before = ahead()
		bow = table.clone(bow)
		bow.u = 1
		tell({ "look", { e = 70, l = bow } })
		frames(20)
		check("holds a bow out in front", ahead() > before + 0.4, `{before} {ahead()}`)
	end
	for e = 67, 70 do tell({ "despawn", e }) end
	if shots then -- a line of them, for looking at
		local function wears(m: string): any return { helmet = { m .. "_helmet", 0 }, chestplate = { m .. "_chestplate", 0 }, leggings = { m .. "_leggings", 0 }, boots = { m .. "_boots", 0 } } end
		local function with(w: any, hand: any, other: any?): any
			w.main_hand, w.off_hand = hand, other
			return w
		end
		local line = {
			{ "player", { k = { "steve", "wide" }, w = with(wears("diamond"), { "diamond_sword", 0 }) } }, { "player", { k = { "alex", "slim" }, w = with({}, { "iron_pickaxe", 0 }, { "bread", 0 }) } },
			{ "player", { k = { "zuri", "wide" }, p = 1, w = with(wears("leather"), { "stone", 1 }) } }, { "zombie", { w = with(wears("iron"), { "iron_shovel", 0 }) } }, { "zombie", { b = 1, s = 0.5, w = wears("golden") } },
			{ "skeleton", { a = 1, w = { main_hand = { "bow", 0 } } } }, { "villager", { k = { "desert", "farmer", "gold" } } }, { "pillager", { w = { main_hand = { "crossbow", 0 } } } },
			{ "vindicator", { a = 1, w = { main_hand = { "iron_axe", 0 } } } }, { "sheep", { c = 3 } }, { "sheep", { z = 1 } }, { "cow", { k = { "warm" } } }, { "cow", { b = 1, s = 0.5 } }, { "pig", { w = { saddle = { "saddle", 0 } } } },
			{ "wolf", { c = 11, p = 4 } }, { "cat", { k = { "calico" }, c = 14 } }, { "horse", { k = { "chestnut", "whitedots" }, w = { body = { "diamond_horse_armor", 0 }, saddle = { "saddle", 0 } } } }, { "trader_llama", { k = { "white" } } },
			{ "slime", { s = 4 } }, { "arrow", {} }, { "tnt", {} }, { "creeper", {} }, { "enderman", {} }, { "iron_golem", {} }, { "tropical_fish", { k = { "b", "3", "1", "11" } } }, { "bee", { k = { "angry", "nectar" } } }, { "oak_boat", {} }, { "minecart", {} },
			{ "player", { k = { "steve", "wide" }, w = { chestplate = { "elytra", 0 } } } }, { "player", { k = { "steve", "wide" }, p = 1, w = { chestplate = { "elytra", 0 } } } }, { "player", { k = { "alex", "slim" }, p = 5, w = { chestplate = { "elytra", 0 } } } },
		}
		local where = {}
		for i, l in line do
			local at = { (i - 1) % 7 * 2.6, 1, 60 + (i - 1) // 7 * 6, 180, 0 }
			where[i] = { l[1], at[1], at[3] }
			tell({ "spawn", { e = 2000 + i, k = l[1], at = at, wide = 1, tall = 1 } }, { "look", { e = 2000 + i, l = l[2] } })
		end
		for i, on in { { 14, 0.269 }, { 17, 0.844 }, { 27, -0.4125 }, { 28, -0.4125 } } do -- riders
			tell({ "spawn", { e = 2100 + i, k = "player", at = where[on[1]] and { where[on[1]][2], 1, where[on[1]][3], 180, 0 }, wide = 0.6, tall = 1.8 } },
				{ "look", { e = 2100 + i, l = { k = { "steve", "wide" }, p = 4, o = { 2000 + on[1], 0, on[2], 0 } } } })
		end
		frames(900)
		local out, used = { parts = {}, meshes = {}, pictures = {}, where = where }, {}
		for _, m in folder:GetChildren() do
			if not m:IsA("Model") or m.PrimaryPart.CFrame.Position.Z - origin.Z < 30 * STUDS then continue end
			for _, p in m:GetChildren() do
				local surface = p:FindFirstChildWhichIsA("SurfaceAppearance")
				if not surface then continue end
				local n, t = p:GetAttribute("Mesh"), surface:GetAttribute("Picture")
				local cf = CFrame.new((p.CFrame.Position - origin) / STUDS + Vector3.new(24, 1, 20)) * p.CFrame.Rotation
				table.insert(out.parts, { mesh = n, picture = t, size = { p.Size.X / STUDS, p.Size.Y / STUDS, p.Size.Z / STUDS }, clear = p.Transparency > 0, at = { cf:GetComponents() } })
				used[t] = true
				if not out.meshes[tostring(n)] then
					local mesh, points, uvs = built[n], {}, {}
					for i, f in mesh.faces do
						for c = 1, 4 do
							local v, u = mesh.points[f[c]], mesh.uvs[mesh.corners[i][c]]
							for _, x in { v.X, v.Y, v.Z } do table.insert(points, x) end
							table.insert(uvs, u.X)
							table.insert(uvs, u.Y)
						end
					end
					out.meshes[tostring(n)] = { points = points, uvs = uvs }
				end
			end
		end
		for t in used do
			local size = sizes[t][2]
			local image = buffer.create(size.X * size.Y * 4)
			for _, p in pictures do
				if p[1] ~= sizes[t][1] then continue end
				local wide = p[4]
				for y = 0, buffer.len(p[3]) // 4 // wide - 1 do buffer.copy(image, ((p[2].Y + y) * size.X + p[2].X) * 4, p[3], y * wide * 4, wide * 4) end
			end
			fs.writeFile(`{shots}/picture{t}.bin`, image)
			out.pictures[tostring(t)] = { size.X, size.Y }
		end
		fs.writeFile(shots .. "/mobs.json", serde.encode("json", out))
		for i in line do tell({ "despawn", 2000 + i }) end
	end
	-- A crowd
	local crowd = {}
	for i = 1, 60 do table.insert(crowd, { "spawn", { e = 1000 + i, k = "zombie", at = { 10 + i % 8, 1, 20 + i // 8, 0, 0 }, wide = 0.6, tall = 1.95 } }) end
	tell(table.unpack(crowd))
	frames(60)
	spent, slowest = 0, 0
	for i = 1, 60 do
		for e = 1001, 1060 do tell({ "move", { e, { 10 + e % 8 + i * 0.1, 1, 20 + (e - 1000) // 8, i * 6, 0 } } }) end
		frames(1)
	end
	print(string.format("  60 mobs walking: %.1f ms a frame here", spent / 60 * 1000))
	for i = 1, 60 do tell({ "despawn", 1000 + i }) end
	frames(5)
	zombie = thing(12, 1, 20)
end
local usual = biggest(zombie).Color
tell({ "act", { 65, 2 } })
frames(2)
local function red(m: any): boolean
	if not bodies then return biggest(m).Color ~= usual end
	return biggest(m):FindFirstChildWhichIsA("SurfaceAppearance").Color ~= roblox.Color3.new(1, 1, 1)
end
check("turns red when hurt", red(zombie))
frames(30)
check("for a moment", not red(zombie))
tell({ "act", { 65, 1 } }, { "act", { 65, 3 } })
frames(30)
check("falls over when it dies", math.abs(zombie.PrimaryPart.CFrame.UpVector.Y) < 0.1)

-- Sounds
played = {}
tell({ "sound", { "block.wooden_door.open", { 20, 1, 20 }, 1, 1 } }, { "sound", { "entity.cow.ambient", { 20, 1, 20 }, 1, 1 } })
frames(2)
check("plays what it has a sound for, where it is", #played == 1 and played[1][1] == "rbxasset://sounds/action_get_up.mp3" and played[1][4]:IsA("Part"), #played)
played = {}
for _ = 1, 40 do tell({ "sound", { "entity.generic.explode", { 20, 1, 20 }, 4, 1 } }) end
frames(2)
local soundParts = 0
for _, p in workspace:GetChildren() do if p:IsA("Part") and p:FindFirstChildOfClass("Sound") then soundParts += 1 end end
check("never more than a few at once", #played == 40 and soundParts <= 16, soundParts)

-- Creative: flying, copying, every item
tell({ "able", { creative = true, may = true, flying = false, speed = 0.05 } }, { "stock", { s = { ["90"] = { n = "gold_block", c = 16766720, o = 1, b = 1 } }, i = { { 1, "stone", 1 }, { 2, "gold_block", 90 }, { 3, "golden_apple", 0 } } } }, { "stock", { s = {}, i = { { 4, "bread", 0 } } } }, { "teleport", { id = 20, at = { 24, 1, 24, 0, 0 } } })
frames(20)
check("no hearts to look at", not hud.Quick:FindFirstChild("Level").Visible)
local function jump() down[tostring(Enum.KeyCode.Space)] = true frames(4) down = {} frames(4) end
sent = {}
jump()
jump()
check("Space twice flies", sentNow("fly") == "fly 1")
down[tostring(Enum.KeyCode.Space)] = true
frames(60)
down = {}
frames(30)
took("move")
frames(6)
local high = (took("move") or {})[3]
frames(30)
check("up, and stays there", high > 4 and math.abs((took("move") or {})[3] - high) < 0.05, high)
down[tostring(Enum.KeyCode.LeftShift)] = true
frames(180)
down = {}
check("Shift goes down, and landing stops it", sentNow("fly") == "fly 0" and (took("move") or {})[3] == 1)
camera.CFrame = roblox.CFrame.Angles(math.rad(-45), 0, 0)
frames(3)
signalOf(input, "InputBegan"):Fire({ KeyCode = Enum.KeyCode.F15, UserInputType = Enum.UserInputType.MouseButton3 }, false)
check("the wheel's button takes the same block", string.find(sentNow("copy"), "^copy 2%d 0 2%d$") ~= nil)
key(Enum.KeyCode.E)
frames(20)
local everything = windowNow().Panel.Make
local function inList(): { any }
	local found = {}
	for _, d in everything:GetChildren() do if d:IsA("TextButton") and d.Visible then table.insert(found, d) end end
	return found
end
check("the bag has every item", #inList() == 4, #inList())
shoot("creative")
local search = windowNow().Panel.Search
search.Text = "Gold"
signalOf(search, "changed Text"):Fire()
frames(6)
check("search finds them", #inList() == 2)
focused = search
key(Enum.KeyCode.E)
frames(3)
focused = nil
check("typing an E doesn't close it", windowNow().Enabled)
press1(inList()[1])
frames(6)
check("the card offers it", text("Gold block") and called("Take a stack") ~= nil)
press1(called("Take a stack"))
local create = sentNow("create")
check("takes a stack into a free slot", string.find(create, "^create %d+ 2 64$") ~= nil, create)
click(slot(0))
frames(6)
press1(called("Delete"))
check("and deletes", sentNow("create") == "create 0 0 0" and shows(0) == "empty")
press1(called("Recipes"))
frames(6)
check("or shows what can be made", called("All items") ~= nil and text("Mix by hand"))
press1(called("All items"))
key(Enum.KeyCode.E)
tell({ "able", { creative = false, may = false, flying = false, speed = 0.05 } })
frames(6)
jump()
jump()
check("others don't fly", sentNow("fly") == "")
all("close")

-- Trading
tell({ "window", { id = 10, kind = "merchant", size = 3 } }, { "items", { w = 0, all = true, set = { { 0, "wheat", 25, 0, 0 }, { 9, "emerald", 2, 0, 0 } } } },
	{ "choices", { id = 10, list = { { { "wheat", 20, 0, 0 }, {}, { "emerald", 1, 0, 0 }, 0 }, { { "emerald", 3, 0, 0 }, { "book", 1, 0, 0 }, { "enchanted_book", 1, 0, 0, { e = { "Mending 1" } } }, 0 }, { { "emerald", 1, 0, 0 }, {}, { "bread", 6, 0, 1 }, 1 } } } })
frames(20)
local function row(n: number): any -- in a panel's list
	local found = {}
	for _, name in { "Trades", "Patterns", "Offers" } do
		local list = windowNow().Panel:FindFirstChild(name)
		if list then for _, d in list:GetChildren() do if d:IsA("TextButton") then table.insert(found, d) end end end
	end
	return found[n]
end
check("a villager's trades", text("Trade") and row(3) ~= nil and row(4) == nil and text("Sold out"))
press1(row(1))
frames(6)
check("says what it costs", text("20 Wheat (you have 25)"))
shoot("trade")
press1(called("Trade"))
frames(20)
press1(called("Trade all"))
check("trades one, or all", sentNow("pick") == "pick 10 0 1, pick 10 0 2")
press1(row(2))
frames(20)
press1(called("Trade"))
press1(row(3))
frames(20)
press1(called("Trade"))
check("but not what they can't pay, or what's sold out", sentNow("pick") == "")

-- Cutting stone, banners, enchanting
tell({ "window", { id = 11, kind = "stonecutter", size = 2 } }, { "items", { w = 11, set = { { 100, "stone", 10, 1, 0 } } } }, { "choices", { id = 11, list = { { "stone_slab", 2, 0, 0 }, { "stone_stairs", 1, 0, 0 } } } })
frames(20)
everything = windowNow().Panel.Make
check("what stone can become", #inList() == 2)
press1(inList()[2])
frames(6)
shoot("stonecutter")
press1(called("Make all"))
check("cuts it", sentNow("pick") == "pick 11 1 2" and text("Stone stairs"))
tell({ "window", { id = 12, kind = "loom", size = 4 } }, { "choices", { id = 12, list = { "stripe_top", "cross", "border" } } })
frames(20)
press1(row(2))
frames(6)
shoot("loom")
press1(called("Make 1"))
check("a pattern for a banner", sentNow("pick") == "pick 12 1 1" and text("Stripe top"))
tell({ "xp", { level = 9, part = 0 } }, { "window", { id = 13, kind = "enchantment", size = 2 } }, { "items", { w = 13, set = { { 100, "iron_sword", 1, 0, 0 }, { 101, "lapis_lazuli", 2, 0, 0 } } } }, { "choices", { id = 13, list = { { 3, "Sharpness", 1 }, { 8, "Unbreaking", 2 }, { 15, "Looting", 1 } } } })
frames(20)
check("offers with what they need", text("Sharpness 1") and text("needs level 15") and text("You're at level 9"))
press1(row(2))
frames(6)
shoot("enchant")
press1(called("Enchant"))
frames(20)
press1(row(3))
frames(6)
press1(called("Enchant"))
check("enchants, if they have the levels and the lapis", sentNow("pick") == "pick 13 1 0")

-- A beacon, a book, a name
tell({ "window", { id = 14, kind = "beacon", size = 1 } }, { "progress", { id = 14, values = { 2, 0, 0 } } }, { "items", { w = 14, set = { { 100, "iron_ingot", 1, 0, 0 } } } })
frames(20)
press1(called("Strength"))
press1(called("Haste"))
frames(6)
shoot("beacon")
press1(called("Start"))
check("a beacon does what its size allows", sentNow("power") == "power 14 2 0")
tell({ "window", { id = 15, kind = "lectern", size = 1 } }, { "book", { id = 15, page = 0, of = 3, text = 80, title = 81 } }, { "word", { 80, "Once upon a time" } }, { "word", { 81, "The old mine" } })
frames(20)
check("a book on a lectern", text("Once upon a time") and text("The old mine") and text("1 of 3"))
shoot("lectern")
press1(called("Next"))
press1(called("Back"))
press1(called("Take book"))
check("turns, and can be taken", sentNow("page") == "page 15 1" and sentNow("pick") == "pick 15 0 0")
key(Enum.KeyCode.E)
frames(6)
tell({ "book", { id = 0, page = 0, of = 1, text = 82 } }, { "word", { 82, "Dear diary" } })
frames(20)
check("a book in the hand", windowNow().Enabled and text("Dear diary") and called("Take book") == nil)
key(Enum.KeyCode.E)
frames(6)
key(Enum.KeyCode.E)
frames(20)
check("then the bag is the bag again", text("Mix by hand") and not text("Dear diary"))
key(Enum.KeyCode.E)
all("close")
tell({ "window", { id = 16, kind = "anvil", size = 3 } }, { "items", { w = 16, set = { { 100, "iron_sword", 1, 0, 0 } } } })
frames(20)
windowNow().Panel.Name = "Panel"
local nameBox = nil
for _, d in windowNow().Panel:GetChildren() do if d:IsA("TextBox") then nameBox = d end end
nameBox.Text = "Biter"
press1(called("Name it"))
check("an anvil gives names", sentNow("name") == "name 16 Biter")
shoot("anvil")
tell({ "window", { id = 0 } })
frames(6)

-- Riding
tell({ "able", { creative = false, may = false, flying = false, speed = 0.05 } }, { "teleport", { id = 7, at = { 24, 1, 20, 0, 0 } } })
frames(30)
tell({ "spawn", { e = 80, k = "horse", wide = 1.4, tall = 1.6, at = { 24, 1, 20, 0, 0 } } }, { "spawn", { e = 81, k = "zombie", wide = 0.6, tall = 1.95, at = { 0, 1, 0, 0, 0 } } })
local HORSE: any = { e = 80, k = "horse", by = "horse", seat = { 0, 0.844, 0 }, wide = 1.4, tall = 1.6, speed = 0.225, jump = 0.7, step = 1, bag = 1, at = { 24, 1, 20, 0, 0 } }
camera.CFrame = roblox.CFrame.Angles(0, math.rad(180), 0) -- towards +z
tell({ "ride", HORSE })
frames(6)
took("move")
sent = {}
stick = Vector3.new(0, 0, -1)
frames(60)
check("steers a horse instead of walking", took("move") == nil and (sent[#sent] or {})[1] == "ride")
local rides = took("ride") or {}
check("which runs ahead", rides[4] > 24 and rides[8] == 1 + 16 + 256, `{rides[4]} {rides[8]}`)
check("tells how to get off", text("Shift to get off"))
local horse: any = nil
for _, m in folder:GetChildren() do
	if m:IsA("Model") and m.PrimaryPart and math.abs(m.PrimaryPart.CFrame.Position.Y - thing(0, 1, 0).PrimaryPart.CFrame.Position.Y) < 0.01 then
		local far = (camera.CFrame.Position - m.PrimaryPart.CFrame.Position)
		if math.abs(far.X) < 0.05 and math.abs(far.Z) < 0.05 then
			horse = m
			check("sits on it, exactly", math.abs(far.Y - (0.844 + 1.62) * STUDS) < 0.05, far.Y / STUDS)
		end
	end
end
check("the horse is right under them", horse ~= nil)
if bodies then check("and faces the same way", math.abs(horse.PrimaryPart.CFrame.LookVector:Dot(camera.CFrame.LookVector)) > 0.99) end
stick = Vector3.zero
press(Enum.UserInputType.MouseButton1, true)
frames(6)
press(Enum.UserInputType.MouseButton1, false)
check("doesn't hit its own horse", took("hit") == nil)
frames(20)
down[tostring(Enum.KeyCode.Space)] = true
frames(40)
local bar = false
for _, d in hud:GetDescendants() do if d:IsA("Frame") and d.Visible and d.Size.Y.Scale == 1 and d.Size.X.Scale > 0.7 and d.Size.X.Scale < 1 then bar = true end end
check("holding Space gathers strength", bar and took("leap") == nil)
down = {}
took("ride")
frames(12)
rides = took("leap") or {}
check("letting go leaps", (rides[2] or 0) >= 80, rides[2])
check("up it goes", (took("ride") or {})[3] > 1.5)
frames(80)
sent = {}
key(Enum.KeyCode.E)
frames(6)
check("E looks in its bags", took("inside") ~= nil and not windowNow().Enabled)
tell({ "window", { id = 17, kind = "mount", size = 17 } }, { "items", { w = 17, set = { { 100, "saddle", 1, 0, 0 } } } })
frames(20)
check("with what it wears", text("Saddle") and text("Armour"))
shoot("mount")
tell({ "window", { id = 0 } })
frames(6)
tell({ "vehicle", { id = 8, at = { 24, 1, 20, 0, 0 } } })
frames(6)
rides = took("ride") or {}
check("goes where the server wants it", (took("teleported") or {})[2] == 8 and math.abs(rides[4] - 20) < 0.01, rides[4])
local lead: any = table.clone(HORSE)
lead.by = nil
tell({ "ride", lead }, { "move", { 80, { 24, 1, 26, 0, 0 } } })
frames(90)
rides = took("ride") or {}
check("without a saddle it goes where it wants", math.abs(rides[4] - 26) < 0.05 and rides[8] == 0, `{rides[4]} {rides[8]}`)
-- Someone else on its back
tell({ "look", { e = 81, l = { p = 4, o = { 80, 0, 0.7, -0.5 } } } })
frames(3)
check("others sit on it too", thing(24, 1.7, 25.5) ~= nil)
down[tostring(Enum.KeyCode.LeftShift)] = true
frames(6)
check("Shift asks to get off", (took("ride") or {})[8] == 2)
down = {}
tell({ "ride", {} }, { "teleport", { id = 9, at = { 25, 1, 26, 0, 0 } } }, { "look", { e = 81, l = {} } }, { "move", { 81, { 22, 1, 26, 0, 0 } } })
frames(60)
check("and then they walk again", (took("move") or {})[2] == 25 and took("ride") == nil)
check("the other one too", thing(22, 1, 26) ~= nil)
local BOAT: any = { e = 82, k = "oak_boat", by = "boat", seat = { 0, -0.4125, 0 }, wide = 1.375, tall = 0.5625, at = { 24, 1, 26, 0, 0 } }
tell({ "spawn", { e = 82, k = "oak_boat", wide = 1.375, tall = 0.5625, at = { 24, 1, 26, 0, 0 } } }, { "ride", BOAT })
camera.CFrame = roblox.CFrame.Angles(0, math.rad(180), 0)
stick = Vector3.new(1, 0, 0)
frames(40)
stick = Vector3.zero
frames(240)
rides = took("ride") or {}
check("a boat turns, and their view with it", rides[5] > 5 and math.abs(rides[5] - rides[6]) < 3, `{rides[5]} {rides[6]}`)
camera.CFrame = roblox.CFrame.Angles(0, 0, 0)
frames(6)
rides = took("ride") or {}
check("they can't look straight back in a boat", math.abs(math.abs((rides[6] - rides[5] + 180) % 360 - 180) - 105) < 1, `{rides[5]} {rides[6]}`)
tell({ "ride", {} }, { "despawn", 80 }, { "despawn", 81 }, { "despawn", 82 }, { "teleport", { id = 10, at = { 24, 1, 20, 0, 0 } } })
frames(10)
all("teleported")

-- Signs, writing, maps and frames
local function press2(name: string) -- on the writing screen
	for _, d in screen("FarlandsWriter"):GetDescendants() do
		if d:IsA("TextButton") and d.Text == name then return signalOf(d, "Activated"):Fire() end
	end
	error("no button " .. name)
end
local function lines(): { any }
	local boxes = {}
	for _, d in screen("FarlandsWriter"):GetDescendants() do if d:IsA("TextBox") then table.insert(boxes, d) end end
	table.sort(boxes, function(p, q) return p.Position.Y.Offset < q.Position.Y.Offset end)
	return boxes
end
local function changed(b: any, to: string)
	b.Text = to
	signalOf(b, "changed Text"):Fire()
end
local function boards(): { any }
	local found = {}
	for _, d in folder:GetDescendants() do if d:IsA("SurfaceGui") then table.insert(found, d) end end
	return found
end
tell({ "states", { ["700"] = { n = "oak_sign", p = "rotation=0,waterlogged=false", c = 0x8F7748, b = 0, s = { 4, 0, 4, 12, 16, 12 } } } }, { "block", { 10, 1, 10, 700 } },
	{ "sign", { s = { 10, 1, 10, { x = 90, c = 0x660000, s = { 5, -1, 0, 1, -1, 0, 3, 0xFF0000, 1, 2, -1, 0 } }, 0 } } }, { "sign", { s = { 80, 1, 80, { x = 90, c = 0 }, 0 } } })
frames(20)
check("a sign waits for its words to be checked", #boards() == 0)
tell({ "word", { 90, "Shop <\nred\n\n" } })
frames(20)
local board = boards()[1]
check("then shows them, if it's near", #boards() == 1, #boards())
check("in their colours, on the right lines", board:GetChildren()[1].Text == "Shop &lt;" or board:GetChildren()[1].Text == "Shop &lt;" or string.find(board:GetChildren()[2].Text, "FF0000", 1, true) ~= nil, board:GetChildren()[1].Text .. "|" .. board:GetChildren()[2].Text)
do
	local cf = board.Parent.CFrame
	local at = cf.Position - Vector3.new(10.5, 1, 10.5) * STUDS
	check("on the front of the board", (at - Vector3.new(0, 0.8333, 0.0467) * STUDS).Magnitude < 0.02 and cf.LookVector.Z > 0.99, tostring(at / STUDS))
end
tell({ "block", { 10, 1, 10, 0 } })
frames(20)
check("and goes with it", #boards() == 0)

all("sign")
tell({ "write", { at = { 10, 1, 10, 1 }, text = 91 } }, { "word", { 91, "one\n\n\n" } })
frames(10)
check("a sign to write on", screen("FarlandsWriter").Enabled and #lines() == 4 and lines()[1].Text == "one", #lines())
shoot("sign")
changed(lines()[2], "two")
changed(lines()[3], string.rep("W", 40))
check("no more than fits on it", lines()[3].Text == string.rep("W", 15), lines()[3].Text)
changed(lines()[3], "")
key(Enum.KeyCode.E)
frames(6)
check("nothing else opens then", not windowNow().Enabled)
press2("Done")
frames(6)
check("sends only the lines that changed", sentNow("sign") == "sign 10 1 10 1 0 two 0 0")
tell({ "wrote", false })
frames(6)
check("a no loses nothing", screen("FarlandsWriter").Enabled and lines()[2].Text == "two")
press2("Try again")
frames(6)
tell({ "wrote", true })
frames(6)
check("a yes closes it", not screen("FarlandsWriter").Enabled and sentNow("sign") ~= nil)
tell({ "draft", { pages = { 92 } } }, { "word", { 92, "My first page" } })
frames(10)
check("a book to write in", screen("FarlandsWriter").Enabled and lines()[1].Text == "My first page")
press2("Next")
changed(lines()[1], "And a second")
shoot("write")
press2("Back")
check("each page is kept", lines()[1].Text == "My first page")
press2("Save")
frames(6)
check("saves what's new", sentNow("book") == "book 0 2 1 And a second")
tell({ "wrote", true })
frames(6)
all("book")

local whole = buffer.create(5 + 128 * 128)
buffer.writeu8(whole, 0, 1) -- not compressed: how many, and the same upside down
buffer.writeu16(whole, 1, 16384)
buffer.writeu16(whole, 3, 65535 - 16384)
buffer.fill(whole, 5, 6)
local before = #pictures
tell({ "paints", table.create(252, 0x7FB238) }, { "map", { i = 3, at = { 0, 0, 128, 128 }, d = whole } }, { "map", { i = 3, c = { { "player", 0, 0, 8 }, { "banner_red", 100, -100, 8, 93 } } } }, { "word", { 93, "Home" } },
	{ "spawn", { e = 95, k = "item_frame", at = { 10.5, 2.5, 12.03125, 0, 0 }, wide = 0.5, tall = 0.5 } }, { "look", { e = 95, l = { i = { "filled_map", 0, 3 }, r = 1 } } })
frames(20)
if painted then
	check("a map is drawn", #pictures > before and buffer.readu32(pictures[#pictures][3], 0) == 0xFF38B27F or buffer.readu32(pictures[before + 1][3], 0) == 0xFF38B27F)
end
local wall = boards()[1]
check("and hangs in its frame", wall and wall:FindFirstChild("Map") and wall.Map.Rotation == 90 and (not painted or pictured(wall.Map)))
do
	local here, player = false, false
	for _, d in wall:GetDescendants() do
		if d:IsA("TextLabel") then
			if d.Text == "Home" then here = true elseif d.Text == "▲" then player = true end
		end
	end
	check("with its banners but nobody's arrow", here and not player)
	local cf = wall.Parent.CFrame
	check("flat on the wall", (cf.Position - Vector3.new(10.5, 2.5, 12.03125) * STUDS).Magnitude < 0.01 and cf.LookVector.Z > 0.99, tostring(cf.LookVector))
end
camera.CFrame = roblox.CFrame.lookAt(camera.CFrame.Position, wall.Parent.CFrame.Position)
tell({ "items", { w = 0, set = { { 40, "filled_map", 1, 0, 0, { i = 3 } } } } })
frames(10)
check("in the hand it's on the screen", screen("FarlandsHud").HeldMap.Visible and text("▲"))
shoot("map")
tell({ "items", { w = 0, set = { { 40 } } } }, { "despawn", 95 })
frames(10)
check("and gone with it", not screen("FarlandsHud").HeldMap.Visible and #boards() == 0)

-- Around the edges of the screen
tell({ "bosses", { l = { { 300, { 3, 0xFFAA00, 1, 5, -1, 0 }, 0.4, "purple", 10 }, { 301, 0, 1, "red", 0 } }, words = { 300, 301 } } }, { "word", { 301, "Raid" } })
frames(10)
local bars = screen("FarlandsBoards").Bosses
check("a boss bar waits for its name", #bars:GetChildren() == 0)
tell({ "word", { 300, "The boss" } })
frames(10)
check("then shows it", #bars:GetChildren() == 4 and text('<b><font color="#FFAA00">The</font></b> bos') and text("Raid"))
tell({ "side", { title = 302, rows = { { 303, 0, 12 }, { 304, 0, { 305 } }, { 306, { 5, 0x55FF55, 0 }, 3 } }, words = { 302, 303, 304, 305, 306 } } })
for i, t in { "Farlands", "Kills", "Rank", "Gold", "Alive" } do tell({ "word", { 301 + i, t } }) end
frames(10)
check("a scoreboard", text("Farlands") and text("Kills") and text("12") and text("Gold") and text('<font color="#55FF55">Alive</font>'))
tell({ "effects", { l = { { "speed", 2, 90, 0 }, { "fire_resistance", 1, -1, 0 }, { "poison", 1, 8, 1 } } } })
tell({ "body", { most = 24, extra = 4, armor = 15, air = 0.6, how = "poison", cold = 0.5 } }, { "health", { health = 14, food = 17 } })
frames(10)
check("effects, and for how long", text("Speed II  1:") and text("Fire resistance") and text("Poison  0:0"))
local hudBar = screen("FarlandsHud").Quick
check("health with some on top", text("14 +4"))
tell({ "toast", { title = 307, kind = 2, i = { "diamond_sword", 0 } } }, { "word", { 307, "Monster Hunter" } })
frames(10)
check("a card for something new", text("Challenge done!") and text("Monster Hunter"))
shoot("edges")
tell({ "ride", { e = 95, k = "horse", seat = { 0, 1, 0 }, wide = 1.4, tall = 1.6, health = 12, most = 24 } })
frames(4)
check("what they ride counts, not food", text("12") and not text("17"))
tell({ "ride", {} })
frames(4)
check("until they're off", text("17"))
tell({ "bosses", { l = {} } }, { "side", {} }, { "effects", { l = {} } }, { "body", {} }, { "health", { health = 20, food = 20 } })
frames(10)
check("and all of it goes away", #bars:GetChildren() == 0 and #screen("FarlandsBoards").Side:GetChildren() == 0 and not text("Speed II") and not text("+4"))

-- Who's playing, and what they've done
all("watch")
key(Enum.KeyCode.Tab)
frames(20)
check("Tab asks who's playing", sentNow("watch") == "watch 1" and screen("FarlandsPeople").Enabled and text("One moment"))
local rows = {}
for i = 1, 25 do
	tell({ "word", { 400 + i, "Player" .. i } })
	table.insert(rows, { 400 + i, if i == 2 then { 7, 0xFF5555, 0 } else 0, if i == 3 then 1 else 5, if i == 4 then 1 else 0, if i < 6 then i * 3 else nil })
end
tell({ "word", { 399, "Welcome\nto the server" } }, { "list", { head = 399, rows = rows, of = 25 } })
frames(20)
check("and shows them", text("Player1") and text("Player25") and text("25 online") and text("to the server") and text('<font color="#FF5555">Player2</font>'))
shoot("players")
signalOf(input, "InputEnded"):Fire({ KeyCode = Enum.KeyCode.Tab, UserInputType = Enum.UserInputType.Keyboard }, false)
frames(6)
check("until it's let go", not screen("FarlandsPeople").Enabled and sentNow("watch") == "watch 0")
key(Enum.KeyCode.L)
frames(6)
check("L asks what they've achieved", sentNow("watch") == "watch 2")
local done = { { 1, 431, 432, { "grass_block", 0 }, 0, 1, 1 } }
for i, t in { "Minecraft", "The heart of the game", "Stone Age", "Mine stone with your new pickaxe", "Adventuring Time", "Discover every biome", "Adventure", "Go outside" } do tell({ "word", { 430 + i, t } }) end
table.insert(done, { 1, 433, 434, { "wooden_pickaxe", 0 }, 0, 1, 1 })
table.insert(done, { 1, 435, 436, { "diamond_boots", 0 }, 2, 12, 53 })
table.insert(done, { 2, 437, 438, { "map", 0 }, 0, 0, 1 })
tell({ "feats", { l = done } })
frames(20)
check("by group, with how far they are", text("Stone Age") and text("12/53") and text("2 of 3 done") and text("Adventure") and not text("Go outside"))
shoot("progress")
for _, d in screen("FarlandsPeople").Panel:GetChildren() do if d:IsA("TextButton") and d.Text == "Adventure" then signalOf(d, "Activated"):Fire() break end end
frames(20)
check("the other group", text("Go outside") and not text("Stone Age"))
for _, d in screen("FarlandsPeople").Panel:GetChildren() do if d:IsA("TextButton") and d.Text == "Players" then signalOf(d, "Activated"):Fire() break end end
frames(20)
check("and over to the players", text("Player7") and sentNow("watch") == "watch 1")
key(Enum.KeyCode.E)
frames(6)
check("E closes it, and opens nothing", not screen("FarlandsPeople").Enabled and not windowNow().Enabled and sentNow("watch") == "watch 0")

-- Names as teams make them
tell({ "body", { team = "blue" } }, { "spawn", { e = 97, k = "player", n = 440, at = { 11, 1, 11, 0, 0 }, wide = 0.6, tall = 1.8 } }, { "word", { 440, "Bob" } }, { "word", { 441, "[A] Bob" } }, { "word", { 442, "kills" } })
frames(6)
local function tag(): any
	for _, d in folder:GetDescendants() do if d:IsA("TextLabel") and string.find(d.Text, "Bob", 1, true) then return d end end
	return nil
end
check("a player's name", tag() and tag().Text == "Bob")
tell({ "look", { e = 97, l = { n = 441, y = { 4, 0x5555FF, 0, 3, 0xFF5555, 0 }, m = { 5, 442 }, q = { 2, "red" } } } })
frames(6)
check("in a team's colours, with a score", tag().Text == '<font color="#5555FF">[A] </font><font color="#FF5555">Bob</font>\n5 kills', tag().Text)
check("which the others can't see", not tag().Visible)
tell({ "body", { team = "red" } })
frames(6)
check("but their own team can", tag().Visible)
tell({ "body", {} }, { "despawn", 97 })
frames(6)

-- Gliding
stick = Vector3.zero
camera.CFrame = roblox.CFrame.Angles(0, math.pi, 0) -- where +z is
for x = 0, 2 do for z = 5, 9 do tell(chunk(x, z)) end end -- room to fly
took("move")
frames(30)
local above = camera.CFrame.Position.Y - ((took("move") or {})[3] - 1) * STUDS
tell({ "teleport", { id = 11, at = { 24, 200, 20, 0, 0 } } }, { "pace", { speed = 0.1, glider = 1 } })
frames(30)
took("glide")
played = {}
jump()
check("jumping in the air spreads the wings", (took("glide") or {})[2] == 1)
frames(60)
local flew: any = took("move")
check("the view gets lower", math.abs(above - (camera.CFrame.Position.Y - (flew[3] - 1) * STUDS) - 1.22 * STUDS) < 0.4 * STUDS, above - (camera.CFrame.Position.Y - (flew[3] - 1) * STUDS))
frames(90)
local on: any = took("move")
check("glides", on[4] - flew[4] > 3 and flew[3] - on[3] < on[4] - flew[4], `{flew[3]} {flew[4]} {on[3]} {on[4]}`)
check("the wind can be heard", (played[1] or {})[1] == "rbxasset://sounds/action_falling.mp3")
tell({ "glide", { n = 0 } })
frames(30)
local still: any = took("move")
check("an old no doesn't count", still[4] - on[4] > 1, still[4] - on[4])
tell({ "pace", { speed = 0.1, glider = 1, rockets = 1 } })
frames(30)
local pulled: any = took("move")
check("a rocket makes them faster", pulled[4] - still[4] > 8, pulled[4] - still[4])
tell({ "pace", { speed = 0.1, glider = 1 } }, { "glide", { n = 1 } })
frames(12)
local down1: any = took("move")
frames(60)
local down2: any = took("move")
check("the server can stop it", down1[3] - down2[3] > 5, down1[3] - down2[3])
tell({ "teleport", { id = 12, at = { 24, 200, 20, 0, 0 } } }, { "glide", { n = 1, on = 1 } })
frames(90)
flew = took("move")
check("or start it", flew[3] > 190 and flew[4] > 21 and took("glide") == nil, `{flew[3]} {flew[4]}`)
tell({ "pace", { speed = 0.1 } }, { "teleport", { id = 13, at = { 24, 1, 20, 0, 0 } } }, { "spawn", { e = 90, k = "player", at = { 24, 1, 26, 0, 0 }, wide = 0.6, tall = 1.8 } }, { "look", { e = 90, l = { p = 5, w = { chestplate = { "elytra", 0 } } } } })
frames(if bodies then 240 else 60)
for i = 1, 20 do
	tell({ "move", { 90, { 24, 1, 26 + i * 0.5, 0, 0 } } })
	frames(6)
end
frames(40)
local flier = thing(24, 1, 36)
check("others glide", flier ~= nil)
local most, wide = 0, 0
for _, p in flier:GetChildren() do
	if p:IsA("BasePart") and p ~= flier.PrimaryPart then
		local at = p.CFrame.Position - (origin + Vector3.new(0, 0, 16) * STUDS)
		most, wide = math.max(most, at.Y), math.max(wide, math.abs(at.X))
	end
end
check("lying down", most > 0 and most < 0.7 * STUDS, most / STUDS)
if bodies and painted then check("with open wings", wide > 0.5 * STUDS, wide / STUDS) end
tell({ "despawn", 90 })
frames(10)
for x = 0, 2 do for z = 5, 9 do tell({ "unload", { x, z } }) end end
all("teleported")

-- Bad moments
key(Enum.KeyCode.E)
frames(6)
tell({ "health", { health = 0, food = 20 } })
frames(6)
took("move")
frames(6)
check("dying stops everything", took("move") == nil and text("You died") and not windowNow().Enabled)
local answer
for _, d in playerGui:GetDescendants() do if d:IsA("TextButton") and d.Text == "Respawn" then answer = d end end
signalOf(answer, "Activated"):Fire()
frames(6)
check("respawns", took("respawn") ~= nil)
tell({ "world", { w = "minecraft:overworld", e = 1, mode = "survival" } }, { "health", { health = 0, food = 20 } }, { "teleport", { id = 8, at = { 8, 1, 8, 0, 0 } } }, { "chunk", { x = 0, z = 0, s = {}, changes = {}, low = -4, floor = 0 } })
wait("who left while dead can respawn when they're back", function() return not screen("FarlandsLoading").Enabled and text("You died") end)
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
tell({ "left", { reason = 70 } })
frames(3)
check("says it ended", text("Disconnected"))
tell({ "word", { 70, "Server closed" } })
frames(3)
check("says why it ended", text("Server closed"))
for _, d in playerGui:GetDescendants() do if d:IsA("TextButton") and d.Text == "Join again" then answer = d end end
signalOf(answer, "Activated"):Fire()
frames(3)
check("joins again", took("rejoin") ~= nil and screen("FarlandsLoading").Enabled)
print(`{passed} checks passed`)
process.exit(0)
