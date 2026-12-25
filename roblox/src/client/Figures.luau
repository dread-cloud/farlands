--!strict
-- Bodies of mobs and players: meshes and pictures from what shared/Mobs says, and how they move. Every mesh and
-- picture is made once, a little each frame, and shared by all that have it. Only there when the game has shapes for
-- them (private tests); Entities draws boxes otherwise.
local AssetService = game:GetService("AssetService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Icons = require(Shared.Icons)
local Mobs = require(Shared.Mobs)
local Models = require(Shared.Models)
local World = require(Shared.World)
local MeshPainter = require(script.Parent.MeshPainter)

local WORKERS = 3 -- Roblox makes you wait for each mesh, so several are on the way at once
local BUDGET = 0.003 -- seconds of each frame for making them
local MOST = 60 -- pictures kept once nobody needs them

type Track = { time: number, count: number, bones: { [number]: { CFrame } } }
type Rig = { rest: { CFrame }, turns: { { number } }, idle: Track?, walk: Track?, hit: Track?, heads: boolean, hits: number, down: number, inwards: number }
type Skin = { surface: SurfaceAppearance, image: EditableImage, users: number, used: number }
type Thing = { part: BasePart, at: CFrame } -- something held, and where it is from the middle of the hand
export type Body = {
	parts: { BasePart }, bones: { number }, at: { CFrame }, surfaces: { SurfaceAppearance }, skins: { Skin },
	wings: { { part: BasePart, side: number, hinge: CFrame, at: CFrame } }, spread: { number }, -- see Mobs.spread
	rig: Rig, scale: number, backwards: boolean, -- arrows and such turn the other way
	poses: { CFrame },
	arms: { number }, -- the bones with its right and left hand, 0 without
}
-- What it's doing: how long it has been there and walked in Minecraft's units, how fast it walks from 0 to 1, how far
-- its arm swung from 0 to 1 if it did, where its head looks from its body, and which hand uses what (1 right, 2 left)
export type Pose = { age: number, walked: number, speed: number, hit: number?, yaw: number, pitch: number, using: { any }? }

local Figures = {}
Figures.__index = Figures

function Figures.new(painter: MeshPainter.MeshPainter, data: any, studs: number)
	local self = setmetatable({
		painter = painter, mobs = data.mobs, textures = data.textures :: { [string]: any }, studs = studs,
		rigs = {} :: { [number]: Rig }, meshes = {} :: { [string]: any }, skins = {} :: { [string]: any }, things = {} :: { [string]: any },
		queue = {} :: { () -> () }, frame = 0, sliceFrame = -1, sliceStart = 0, kept = 0, warned = false,
	}, Figures)
	for _ = 1, WORKERS do
		task.spawn(function()
			while true do
				local job = table.remove(self.queue, 1)
				if job then job() else task.wait() end
			end
		end)
	end
	return self
end
export type Figures = typeof(Figures.new(nil :: any, nil :: any, 0))

function Figures.name(self: Figures, kind: string, look: any): string?
	return Mobs.name(self.mobs.kinds, kind, look)
end

local function breather(self: Figures): () -> ()
	return function()
		while true do
			local now = os.clock()
			if self.sliceFrame ~= self.frame then
				self.sliceFrame, self.sliceStart = self.frame, now
			end
			if now - self.sliceStart < BUDGET then return end
			task.wait()
		end
	end
end

-- Makes something once. Others who want it meanwhile wait for it; if it can't be made, it isn't tried again for a while.
local function once(all: { [string]: any }, key: string, make: () -> any): any
	local found = all[key]
	while found == "making" do
		task.wait()
		found = all[key]
	end
	if type(found) == "table" and found.failed then
		if os.clock() < found.till then error(found.failed, 0) end
	elseif found then
		return found
	end
	all[key] = "making"
	local ok, made = pcall(make)
	all[key] = if ok then made else { failed = made, till = os.clock() + 10 }
	if not ok then error(made, 0) end
	return made
end

local function mesh(self: Figures, key: string, faces: () -> Mobs.Faces, breathe: () -> ()): { part: MeshPart, middle: Vector3 }
	return once(self.meshes, key, function(): any
		breathe()
		local part, middle = self.painter:solid(faces(), breathe)
		return { part = part, middle = middle }
	end)
end

local function picture(self: Figures, size: Vector2, data: buffer): Skin
	local image = AssetService:CreateEditableImage({ Size = size })
	if not image then error("No memory for another picture", 0) end
	image:WritePixelsBuffer(Vector2.zero, size, data)
	local surface: any = AssetService:CreateSurfaceAppearanceAsync({ ColorMap = Content.fromObject(image) })
	surface.AlphaMode = Enum.AlphaMode.Transparency
	pcall(function() surface.ResampleMode = Enum.ResamplerMode.Pixelated end)
	return { surface = surface, image = image, users = 0, used = os.clock() }
end

local function forget(self: Figures) -- pictures nobody has needed for longest
	local idle, count = {}, 0
	for key, skin in self.skins do
		if type(skin) ~= "table" or skin.failed then continue end
		count += 1
		if skin.users == 0 then table.insert(idle, key) end
	end
	if count <= MOST then return end
	table.sort(idle, function(a, b) return self.skins[a].used < self.skins[b].used end)
	for i = 1, math.min(#idle, count - MOST) do
		local skin = self.skins[idle[i]]
		self.skins[idle[i]] = nil
		skin.surface:Destroy()
		skin.image:Destroy()
	end
end

local function skin(self: Figures, body: Body, key: string, make: () -> (Vector2, buffer)): SurfaceAppearance
	local found: Skin = once(self.skins, key, function(): any return picture(self, make()) end)
	found.users += 1
	found.used = os.clock()
	table.insert(body.skins, found)
	local surface = found.surface:Clone()
	table.insert(body.surfaces, surface)
	return surface
end

local function track(raw: any, studs: number): Track?
	if raw == 0 then return nil end
	local bones: { [number]: { CFrame } } = {}
	for bone, list: { number } in raw[3] do
		local frames: { CFrame } = {}
		for i = 1, #list, 7 do
			local k = studs / 1000
			table.insert(frames, CFrame.new(list[i] * k, list[i + 1] * k, list[i + 2] * k, list[i + 3] / 4000, list[i + 4] / 4000, list[i + 5] / 4000, list[i + 6] / 4000))
		end
		bones[tonumber(bone) :: number] = frames
	end
	return { time = raw[1] / 1000, count = raw[2], bones = bones }
end

local function rigOf(self: Figures, number: number): Rig
	local made = self.rigs[number]
	if made then return made end
	local raw = self.mobs.rigs[number]
	local rest, turns, heads, down, inwards = {}, {}, false, 1, 1
	for i, b in raw.b do
		rest[i] = CFrame.new(b[1] * self.studs / 1000, b[2] * self.studs / 1000, b[3] * self.studs / 1000)
		turns[i] = { b[4] / 100, b[5] / 100 }
		heads = heads or b[4] ~= 0
		if b[5] ~= 0 then down = math.sign(b[5]) end
		if b[4] ~= 0 then inwards = math.sign(b[4]) end
	end
	local hit = track(raw.a, self.studs)
	local new: Rig = { rest = rest, turns = turns, idle = track(raw.i, self.studs), walk = track(raw.w, self.studs), hit = hit, heads = heads, hits = (if hit then hit.time else 6) / 20, down = down, inwards = inwards }
	self.rigs[number] = new
	return new
end

local function add(body: Body, part: BasePart, bone: number, at: CFrame)
	part.Size *= body.scale
	table.insert(body.parts, part)
	table.insert(body.bones, bone)
	table.insert(body.at, CFrame.new(at.Position * body.scale) * at.Rotation)
end

-- A block or an item as parts around their own middle, 1 block big. Nil if there's no picture of it.
local function thing(self: Figures, name: string, look: World.Look?, breathe: () -> ()): (string, { Thing })
	local item = self.painter.models.items[name]
	local block = look ~= nil and not (item and item.l)
	local key = if block and look then `block {look.name} {name}` else name
	local made = once(self.things, key, function(): any
		breathe()
		local all: { Thing } = {}
		if item and item.l then
			local size = Icons.SIZE
			local data = Icons.draw(self.painter.models, self.painter.pixels, name, look)
			if not data then return all end
			breathe()
			local part, middle = self.painter:solid(Mobs.slab(data, size), breathe)
			picture(self, Vector2.one * size, data).surface.Parent = part
			table.insert(all, { part = part, at = CFrame.new(middle) })
		else
			local quads: { Models.Quad } = {}
			if item and item.b then
				self.painter.models:model(quads, item.b, 0, 0, false, if look then Models.tint(look.name, {}) else 0xFFFFFF, look ~= nil and string.find(look.name, "leaves$") ~= nil)
			elseif look then
				quads = Models.pick(self.painter.models:shape(look), 0, 0, 0)
			end
			for _, part in self.painter:thing(quads, breathe) do
				if part:IsA("BasePart") then table.insert(all, { part = part, at = part.CFrame }) end
			end
		end
		return all
	end)
	return key, made
end

local function hold(self: Figures, body: Body, raw: any, name: string, look: World.Look?, left: boolean, breathe: () -> ())
	local item = self.painter.models.items[name]
	local _, things = thing(self, name, look, breathe)
	-- How Minecraft holds things: turns, moves in 1/16 block, size
	local h: { number } = if item and item.h then item.h elseif item and item.l then { 0, 0, 0, 0, 3, 1, 0.55 } else { 75, 45, 0, 0, 2.5, 0, 0.375 }
	local k, bone = self.studs / 1000, raw[1]
	local hand = body.rig.rest[bone]:Inverse() * CFrame.new(raw[2] * k, raw[3] * k, raw[4] * k, raw[5] / 4000, raw[6] / 4000, raw[7] / 4000, raw[8] / 4000)
	local grip = hand * CFrame.new(Vector3.new(if left then -h[4] else h[4], h[5], h[6]) * self.studs / 16) * CFrame.Angles(math.rad(h[1]), math.rad(h[2]), math.rad(h[3]))
	for _, t in things do
		local part = t.part:Clone()
		part.Size *= h[7]
		add(body, part, bone, grip * CFrame.new(t.at.Position * h[7]))
	end
end

local FEET: Rig = { rest = { CFrame.identity }, turns = { { 0, 0 } }, idle = nil, walk = nil, hit = nil, heads = false, hits = 0.3, down = 1, inwards = 1 }

local function blank(rig: Rig, scale: number): Body
	return { parts = {}, bones = {}, at = {}, surfaces = {}, skins = {}, wings = {}, spread = Mobs.spread(false, false, 0), rig = rig, scale = scale, backwards = false, poses = table.create(#rig.rest, CFrame.identity), arms = { 0, 0 } }
end

-- Whatever it takes to make a body, when it's this one's turn. `done` gets nil if it can't be made.
local function order(self: Figures, wanted: () -> boolean, make: (() -> ()) -> Body, done: (Body?) -> ())
	table.insert(self.queue, function()
		if not wanted() then return end
		local ok, body = pcall(make, breather(self))
		if not ok and not self.warned then
			self.warned = true
			warn("Farlands: no body for a mob:", body)
		end
		if ok and not wanted() then
			self:drop(body)
		else
			done(if ok and #body.parts > 0 then body else nil)
		end
	end)
end

-- `name` is from Figures.name, `held` what block an item places
function Figures.dress(self: Figures, name: string, kind: string, look: any, held: { [number]: World.Look }, wanted: () -> boolean, done: (Body?) -> ())
	local model = self.mobs.kinds[name]
	order(self, wanted, function(breathe): Body
		-- Minecraft has real models for babies, so they aren't simply half as big
		local body = blank(rigOf(self, model.r), (look.s or 1) * (if look.b and string.find(name, "_baby") then 2 else 1))
		body.backwards = model.f == 1
		body.arms = { if model.h then model.h[1] else 0, if model.o then model.o[1] else 0 }
		local ok, problem = pcall(function()
			for _, piece in Mobs.pieces(model, kind, look) do
				local layers = Mobs.layers(piece.textures, look, self.textures)
				if #layers == 0 then continue end
				local made = mesh(self, `{piece.shape}`, function() return Mobs.faces(self.mobs.shapes[piece.shape]) end, breathe)
				local names = table.create(#layers)
				for i, l in layers do names[i] = `{l.texture} {l.tint}` end
				local surface = skin(self, body, table.concat(names, "|"), function()
					local image = Mobs.paint(self.textures, layers, breathe)
					return Vector2.new(image.width, image.height), image.data
				end)
				local part = made.part:Clone()
				if piece.clear then part.Transparency = 0.02 end -- how Roblox is asked for real see-through rather than holes
				surface.Parent = part
				local wing = piece.wing
				if wing then
					part.Size *= body.scale
					table.insert(body.wings, { part = part, side = wing[1], hinge = CFrame.new(Vector3.new(wing[2], wing[3], wing[4]) * self.studs * body.scale), at = CFrame.new(made.middle * body.scale) })
				else
					add(body, part, piece.bone, body.rig.rest[piece.bone]:Inverse() * CFrame.new(made.middle))
				end
			end
			local w = look.w or {}
			if model.h and w.main_hand then hold(self, body, model.h, w.main_hand[1], held[w.main_hand[2]], false, breathe) end
			if model.o and w.off_hand then hold(self, body, model.o, w.off_hand[1], held[w.off_hand[2]], true, breathe) end
		end)
		if not ok then
			self:drop(body)
			error(problem, 0)
		end
		return body
	end, done)
end

-- A block that falls, or is about to blow up
function Figures.block(self: Figures, name: string, look: World.Look?, scale: number, wanted: () -> boolean, done: (Body?) -> ())
	order(self, wanted, function(breathe): Body
		local body = blank(FEET, scale)
		local _, things = thing(self, name, look, breathe)
		for _, t in things do
			add(body, t.part:Clone(), 1, CFrame.new(t.at.Position + Vector3.new(0, self.studs / 2, 0)))
		end
		return body
	end, done)
end

function Figures.drop(_: Figures, body: Body)
	for _, s in body.skins do
		s.users -= 1
		s.used = os.clock()
	end
	table.clear(body.skins)
	for _, p in body.parts do p:Destroy() end
	table.clear(body.parts)
	for _, w in body.wings do w.part:Destroy() end
	table.clear(body.wings)
end

local function sample(frames: { CFrame }, at: number): CFrame -- `at` in frames, round and round
	local count = #frames
	local i = at // 1
	return frames[i % count + 1]:Lerp(frames[(i + 1) % count + 1], at - i)
end

-- How far each arm is raised (1 straight ahead) and turned inwards, for the hand that's busy and the other one. Nil: as it was
type Arms = { number }
local ARMS: { [string]: Arms } = { bow = { 1, 0.1, 1, 0.5 }, crossbow = { 0.95, 0.3, 0.95, 0.6 }, shield = { 0.6, 0.5 }, trident = { 1.9, 0 }, spyglass = { 1.2, 0.25 }, goat_horn = { 1, 0.5 } }

-- Where all of its bones are, in studs from its feet
function Figures.pose(_: Figures, body: Body, pose: Pose)
	local rig = body.rig
	local idle, walk, hit = rig.idle, rig.walk, if pose.hit then rig.hit else nil
	local idleAt = if idle then pose.age / idle.time * idle.count else 0
	local walkAt = if walk then pose.walked / walk.time * walk.count else 0
	for bone, rest in rig.rest do
		local cf = rest
		local frames = idle and idle.bones[bone]
		if frames then cf = sample(frames, idleAt) end
		frames = walk and pose.speed > 0.01 and walk.bones[bone]
		if frames then cf = cf:Lerp(sample(frames, walkAt), pose.speed) end
		frames = hit and hit.bones[bone]
		if frames and hit then cf = sample(frames, math.min(pose.hit :: number, 0.999) * hit.count) end
		local busy = pose.using
		local arms = if busy then ARMS[busy[2]] else nil
		local arm = if arms then table.find(body.arms, bone) else nil
		if arms and busy and arm then
			local n = if arm == busy[1] then 1 else 3
			if arms[n] then
				-- An arm hangs down, so what turns the head down turns it back
				cf = CFrame.new(rest.Position) * CFrame.Angles(0, (if arm == 1 then 1 else -1) * arms[n + 1] * rig.inwards, 0) * CFrame.Angles(rig.down * (-arms[n] * math.pi / 2 + (if busy[2] == "shield" then 0 else pose.pitch)), 0, 0) * rest.Rotation
			end
		end
		local turn = rig.turns[bone]
		if turn[1] ~= 0 or turn[2] ~= 0 then cf *= CFrame.Angles(0, turn[1] * pose.yaw, 0) * CFrame.Angles(turn[2] * pose.pitch, 0, 0) end
		body.poses[bone] = if body.scale == 1 then cf else CFrame.new(cf.Position * body.scale) * cf.Rotation
	end
end

-- Adds where each part goes to a list for WorldRoot:BulkMoveTo
function Figures.place(self: Figures, body: Body, root: CFrame, parts: { BasePart }, places: { CFrame })
	local bones, at, poses = body.bones, body.at, body.poses
	for i, part in body.parts do
		table.insert(parts, part)
		table.insert(places, root * poses[bones[i]] * at[i])
	end
	local s = body.spread
	for _, w in body.wings do
		table.insert(parts, w.part)
		table.insert(places, root * w.hinge * CFrame.new(0, -s[4] * self.studs * body.scale, 0) * CFrame.Angles(0, 0, w.side * s[3]) * CFrame.Angles(0, -w.side * s[2], 0) * CFrame.Angles(-s[1], 0, 0) * w.at)
	end
end

function Figures.tint(_: Figures, body: Body, colour: Color3)
	for _, s in body.surfaces do
		pcall(function() (s :: any).Color = colour end)
	end
end

function Figures.step(self: Figures)
	self.frame += 1
	if self.frame % 300 == 0 then forget(self) end
end

return Figures
