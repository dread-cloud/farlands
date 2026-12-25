--!strict
-- Decides which sections to draw, in what order and when; a painter does the drawing.
-- Roblox shows 3 studs per Minecraft block.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Mesher = require(Shared.Mesher)
local Models = require(Shared.Models)
local World = require(Shared.World)
local MeshPainter = require(script.Parent.MeshPainter)
local PartPainter = require(script.Parent.PartPainter)

local Renderer = {}
Renderer.__index = Renderer
Renderer.STUDS = 3
local STUDS = Renderer.STUDS
local WORKERS = 6 -- Roblox makes you wait for each mesh, so several are on the way at once

type Section = { number } -- chunk x, section y, chunk z
type Drawing = MeshPainter.Drawing

-- `trouble` is called when the device has no room for all this.
function Renderer.new(world: World.World, reach: number, trouble: () -> ())
	local folder = Instance.new("Folder")
	folder.Name = "Minecraft"
	folder.Parent = workspace
	return setmetatable({
		world = world, folder = folder, trouble = trouble,
		painter = nil :: (MeshPainter.MeshPainter | PartPainter.PartPainter)?,
		originX = 0, originZ = 0, -- the block drawn at Roblox's 0, 0: far-away numbers would make everything shake
		drawn = {} :: { [string]: Drawing },
		dirty = {} :: { [string]: Section },
		working = {} :: { [string]: {} }, -- being drawn right now; a new token means the old one is no longer wanted
		px = 0, py = 0, pz = 0, -- the section the player is in
		reach = reach, budget = 0.004, frame = 0, sliceFrame = -1, sliceStart = 0, pausedUntil = 0,
	}, Renderer)
end
export type Renderer = typeof(Renderer.new(nil :: any, 0, nil :: any))

function Renderer.at(self: Renderer, x: number, y: number, z: number): Vector3
	return Vector3.new((x - self.originX) * STUDS, y * STUDS, (z - self.originZ) * STUDS)
end

local function wanted(self: Renderer, cx: number, sy: number, cz: number): boolean
	return math.max(math.abs(cx - self.px), math.abs(cz - self.pz)) <= self.reach and Mesher.wanted(self.world, cx, sy, cz, self.px, self.py, self.pz)
end

local function erase(self: Renderer, key: string)
	self.working[key] = nil
	local drawing = self.drawn[key]
	if drawing and self.painter then
		self.drawn[key] = nil
		(self.painter :: any):erase(drawing)
	end
end

function Renderer.clear(self: Renderer)
	for key in table.clone(self.drawn) do
		erase(self, key)
	end
	table.clear(self.working)
	table.clear(self.dirty)
end

-- Call when the player is put somewhere. Redraws everything if it's far from the current origin.
function Renderer.center(self: Renderer, x: number, z: number)
	if math.max(math.abs(x - self.originX), math.abs(z - self.originZ)) < 2000 then return end
	self.originX, self.originZ = x // 16 * 16, z // 16 * 16
	self:clear()
	for _, chunk in self.world.chunks do
		self:chunk(chunk.x, chunk.z)
	end
end

local function mark(self: Renderer, cx: number, sy: number, cz: number)
	local chunk = self.world.chunks[cx .. "," .. cz]
	if chunk and chunk.sections[sy] and wanted(self, cx, sy, cz) then self.dirty[cx .. "," .. sy .. "," .. cz] = { cx, sy, cz } end
end

-- A chunk (or more of it) arrived. Its neighbours' edges look different now too.
function Renderer.chunk(self: Renderer, cx: number, cz: number)
	for _, side in { { 0, 0 }, { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 } } do
		local chunk = self.world.chunks[(cx + side[1]) .. "," .. (cz + side[2])]
		if chunk then
			for sy in chunk.sections do
				mark(self, cx + side[1], sy, cz + side[2])
			end
		end
	end
end

function Renderer.unload(self: Renderer, cx: number, cz: number)
	local start, finish = cx .. ",", "," .. cz
	for _, list in { self.drawn, self.working, self.dirty } :: { any } do
		for key in table.clone(list) do
			if string.sub(key, 1, #start) == start and string.sub(key, -#finish) == finish then
				erase(self, key)
				self.dirty[key] = nil
			end
		end
	end
end

function Renderer.block(self: Renderer, x: number, y: number, z: number)
	for _, d in { { 0, 0, 0 }, { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } } do
		mark(self, (x + d[1]) // 16, (y + d[2]) // 16, (z + d[3]) // 16)
	end
end

local function review(self: Renderer)
	for _, chunk in self.world.chunks do
		for sy in chunk.sections do
			local key = chunk.x .. "," .. sy .. "," .. chunk.z
			if not wanted(self, chunk.x, sy, chunk.z) then
				erase(self, key)
				self.dirty[key] = nil
			elseif not self.drawn[key] and not self.working[key] then
				self.dirty[key] = { chunk.x, sy, chunk.z }
			end
		end
	end
end

-- Tell it where the player is, so what's far away goes, and caves come and go with the player.
function Renderer.follow(self: Renderer, x: number, y: number, z: number)
	local px, py, pz = x // 16, y // 16, z // 16
	if px == self.px and py == self.py and pz == self.pz then return end
	self.px, self.py, self.pz = px, py, pz
	review(self)
end

function Renderer.setReach(self: Renderer, reach: number)
	if reach == self.reach then return end
	self.reach = reach
	review(self)
end

-- How much of what's within `near` chunks of the player is drawn, 0 to 1.
function Renderer.progress(self: Renderer, near: number): number
	local done, all = 0, 0
	for cx = self.px - near, self.px + near do
		for cz = self.pz - near, self.pz + near do
			local chunk = self.world.chunks[cx .. "," .. cz]
			if not chunk then
				all += 3 -- about what a chunk has to draw
				continue
			end
			for sy in chunk.sections do
				if wanted(self, cx, sy, cz) then
					all += 1
					if self.drawn[cx .. "," .. sy .. "," .. cz] then done += 1 end
				end
			end
		end
	end
	return if all == 0 then 0 else done / all
end

-- The nearest section that needs drawing
local function take(self: Renderer): (string?, Section)
	local best: string?, nearest = nil, math.huge
	for key, s in self.dirty do
		if self.working[key] then continue end
		local far = (s[1] - self.px) ^ 2 + (s[2] - self.py) ^ 2 + (s[3] - self.pz) ^ 2
		if far < nearest then best, nearest = key, far end
	end
	local section = if best then self.dirty[best] else {}
	if best then self.dirty[best] = nil end
	return best, section
end

local function work(self: Renderer, painter: any)
	-- Called all through the drawing: once this frame's time is used up, the rest waits for the next.
	local function breathe()
		while true do
			local now = os.clock()
			if self.sliceFrame ~= self.frame then
				self.sliceFrame, self.sliceStart = self.frame, now
			end
			if now - self.sliceStart < self.budget then return end
			task.wait()
		end
	end
	while true do
		local key, s = nil :: string?, nil :: any
		if os.clock() >= self.pausedUntil then key, s = take(self) end
		if not key then
			task.wait()
			continue
		end
		breathe()
		local token = {}
		self.working[key] = token
		local originX, originZ = self.originX, self.originZ
		local ok, result = pcall(function(): Drawing
			return painter:draw(self.world, s[1], s[2], s[3], self:at(s[1] * 16, s[2] * 16, s[3] * 16), breathe)
		end)
		if self.working[key] ~= token or originX ~= self.originX or originZ ~= self.originZ then -- no longer wanted
			if ok then painter:erase(result) end
			continue
		end
		self.working[key] = nil
		if ok then -- the old one stays until the new one is there, so nothing flickers
			local old = self.drawn[key]
			for _, thing in result do
				if thing:IsA("BasePart") then thing.Parent = self.folder end
			end
			self.drawn[key] = result
			if old then painter:erase(old) end
		else
			if os.clock() >= self.pausedUntil then
				self.pausedUntil = os.clock() + 1
				warn("Farlands: couldn't draw a section:", result)
				self.trouble()
			end
			if wanted(self, s[1], s[2], s[3]) then self.dirty[key] = s end
		end
	end
end

-- `textures` is what scripts/textures.py made, or nil for our own look (shared/Art). May wait a moment.
function Renderer.start(self: Renderer, textures: any?): MeshPainter.MeshPainter?
	local meshes = MeshPainter.new(textures or Models.EMPTY, STUDS)
	self.painter = meshes or PartPainter.new(STUDS)
	for _ = 1, WORKERS do
		task.spawn(work, self, self.painter)
	end
	return meshes
end

-- Call every frame, with how many seconds of it drawing may take.
function Renderer.step(self: Renderer, budget: number)
	self.frame += 1
	self.budget = budget
end

return Renderer
