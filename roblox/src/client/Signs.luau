--!strict
-- What signs say. The boards themselves are blocks; this hangs the words on those close by.
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Spans = require(Shared.Spans)
local World = require(Shared.World)
local Renderer = require(script.Parent.Renderer)
local SlotView = require(script.Parent.SlotView)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any
local make = SlotView.make

local Signs = {}
Signs.__index = Signs
Signs.FAR = 32 -- blocks
Signs.MOST = 60 -- at once
local STUDS = Renderer.STUDS
local SHARP = 100 -- pixels a stud
local TURN: { [string]: number } = { south = 0, west = 90, north = 180, east = 270 }

type Side = { x: number, c: number, g: number?, s: { number }? }
type Sign = { x: number, y: number, z: number, sides: { any }, parts: { BasePart }?, state: number?, known: boolean }

function Signs.new(world: World.World, renderer: Renderer.Renderer, words: { [number]: string })
	return setmetatable({ world = world, renderer = renderer, words = words, all = {} :: { [string]: Sign }, next = 0, originX = 0, originZ = 0 }, Signs)
end
export type Signs = typeof(Signs.new(nil :: any, nil :: any, nil :: any))

local function wipe(sign: Sign)
	for _, p in sign.parts or {} do p:Destroy() end
	sign.parts = nil
end

function Signs.set(self: Signs, s: { any })
	local key = `{s[1]},{s[2]},{s[3]}`
	local old = self.all[key]
	if old then wipe(old) end
	self.all[key] = if s[4] == 0 and s[5] == 0 then nil else { x = s[1], y = s[2], z = s[3], sides = { s[4], s[5] }, parts = nil, state = nil, known = false }
	self.next = 0
end

function Signs.unload(self: Signs, cx: number, cz: number)
	for key, s in self.all do
		if s.x // 16 == cx and s.z // 16 == cz then
			wipe(s)
			self.all[key] = nil
		end
	end
end

function Signs.clear(self: Signs)
	for _, s in self.all do wipe(s) end
	table.clear(self.all)
end

-- Where the middle of the words is (from the block's corner), which way they face, how big a pixel of theirs is, how
-- many of those a line is wide, and how high. Nil if there's no sign. As Minecraft places them.
function Signs.place(look: World.Look, back: boolean): (CFrame?, number, number, number)
	if not string.find(look.name, "sign$") then return nil, 0, 0, 0 end
	local has = look.properties or ""
	local facing, rotation = string.match(has, "facing=(%a+)"), string.match(has, "rotation=(%d+)")
	local turn = math.rad(if rotation then (tonumber(rotation) or 0) * 22.5 else TURN[facing or "south"] or 0)
	local out = Vector3.new(-math.sin(turn), 0, math.cos(turn))
	local at, off, pixel, wide, high = Vector3.new(0.5, 0.5 + 1 / 3, 0.5), 0.14 / 3, 1 / 96, 90, 10
	if string.find(look.name, "hanging_sign$") then
		at, off, pixel, wide, high = Vector3.new(0.5, 0.9375 - 0.3125 - 0.32, 0.5), 0.073, 0.0140625, 60, 9
	elseif facing then
		at += Vector3.new(0, -0.3125, 0) - out * 0.4375
	end
	if back then out = -out end
	at += out * off
	return CFrame.lookAt(at, at + out), pixel, wide, high
end

local function draw(self: Signs, sign: Sign, look: World.Look)
	sign.parts = {}
	sign.known = true
	for i, side: any in sign.sides do
		local cf, pixel, wide, high = Signs.place(look, i == 2)
		if side == 0 or not cf then continue end
		local text = self.words[side.x]
		if not text then
			sign.known = false -- not checked yet
			continue
		end
		local part = Instance.new("Part")
		part.Size = Vector3.new(wide * pixel, high * 4 * pixel, 0) * STUDS
		part.Transparency = 1
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = false
		part.CFrame = CFrame.new(self.renderer:at(sign.x, sign.y, sign.z)) * CFrame.new(cf.Position * STUDS) * cf.Rotation * CFrame.new(0, 0, part.Size.Z / 2)
		local gui = make("SurfaceGui", part, { Face = Enum.NormalId.Front, SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud, PixelsPerStud = SHARP, LightInfluence = if side.g then 0 else 1, MaxDistance = Signs.FAR * STUDS * 1.5 })
		for n, line in Spans.lines(text, side.s) do
			if n > 4 then break end
			local c = side.c
			local label = make("TextLabel", gui, { Position = UDim2.fromScale(0, (n - 1) / 4), Size = UDim2.fromScale(1, 1 / 4), BackgroundTransparency = 1, Font = Theme.font, RichText = true, TextScaled = true, Text = line, TextColor3 = Color3.fromRGB(c // 65536, c // 256 % 256, c % 256) })
			if side.g then
				local g = side.g
				label.TextStrokeColor3 = Color3.fromRGB(g // 65536, g // 256 % 256, g % 256)
				label.TextStrokeTransparency = 0
			end
		end
		part.Parent = self.renderer.folder
		table.insert(sign.parts :: { BasePart }, part)
	end
end

-- Every frame, with where the player is. Looks around four times a second.
function Signs.step(self: Signs, now: number, x: number, y: number, z: number)
	if now < self.next then return end
	self.next = now + 0.25
	local moved = self.originX ~= self.renderer.originX or self.originZ ~= self.renderer.originZ
	self.originX, self.originZ = self.renderer.originX, self.renderer.originZ
	local near: { { far: number, sign: Sign } } = {}
	for _, s in self.all do
		local far = (s.x + 0.5 - x) ^ 2 + (s.y + 0.5 - y) ^ 2 + (s.z + 0.5 - z) ^ 2
		if far < Signs.FAR ^ 2 and not moved then table.insert(near, { far = far, sign = s }) else wipe(s) end
	end
	table.sort(near, function(a: any, b: any): boolean return a.far < b.far end)
	for i, n in near do
		local s = n.sign
		if i > Signs.MOST then
			wipe(s)
			continue
		end
		local state = self.world:get(s.x, s.y, s.z)
		if s.parts and s.state == state and s.known then continue end
		wipe(s)
		s.state = state
		if state then draw(self, s, self.world:look(state)) end
	end
end

return Signs
