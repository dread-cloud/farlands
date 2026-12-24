--!strict
-- Draws the world as plain coloured Parts. Roblox shows 3 studs per Minecraft block.
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Mesher = require(ReplicatedStorage:WaitForChild("Shared").Mesher)
local World = require(ReplicatedStorage.Shared.World)

local Renderer = {}
Renderer.__index = Renderer
Renderer.STUDS = 3
local STUDS = Renderer.STUDS

function Renderer.new(world: World.World)
	local folder = Instance.new("Folder")
	folder.Name = "Minecraft"
	folder.Parent = workspace
	return setmetatable({
		world = world, folder = folder,
		originX = 0, originZ = 0, -- the block drawn at Roblox's 0, 0: far-away numbers would make everything shake
		drawn = {} :: { [string]: { Part } },
		dirty = {} :: { [string]: { number } },
		spare = {} :: { Part },
		px = 0, py = 0, pz = 0, -- the section the player is in
	}, Renderer)
end
export type Renderer = typeof(Renderer.new(nil :: any))

function Renderer.at(self: Renderer, x: number, y: number, z: number): Vector3
	return Vector3.new((x - self.originX) * STUDS, y * STUDS, (z - self.originZ) * STUDS)
end

local function recycle(self: Renderer, key: string)
	local parts = self.drawn[key]
	if not parts then return end
	self.drawn[key] = nil
	for _, part in parts do
		if #self.spare < 3000 then
			part.Parent = nil
			table.insert(self.spare, part)
		else
			part:Destroy()
		end
	end
end

function Renderer.clear(self: Renderer)
	for key in table.clone(self.drawn) do
		recycle(self, key)
	end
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
	if chunk and chunk.sections[sy] and Mesher.wanted(self.world, cx, sy, cz, self.px, self.py, self.pz) then self.dirty[cx .. "," .. sy .. "," .. cz] = { cx, sy, cz } end
end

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
	for key in table.clone(self.drawn) do
		local p = string.split(key, ",")
		if tonumber(p[1]) == cx and tonumber(p[3]) == cz then recycle(self, key) end
	end
end

function Renderer.block(self: Renderer, x: number, y: number, z: number)
	for _, d in { { 0, 0, 0 }, { 1, 0, 0 }, { -1, 0, 0 }, { 0, 1, 0 }, { 0, -1, 0 }, { 0, 0, 1 }, { 0, 0, -1 } } do
		mark(self, (x + d[1]) // 16, (y + d[2]) // 16, (z + d[3]) // 16)
	end
end

-- Tell it where the player is, so caves appear and disappear as they go in and out of them.
function Renderer.follow(self: Renderer, x: number, y: number, z: number)
	local px, py, pz = x // 16, y // 16, z // 16
	if px == self.px and py == self.py and pz == self.pz then return end
	self.px, self.py, self.pz = px, py, pz
	for _, chunk in self.world.chunks do
		for sy in chunk.sections do
			local key = chunk.x .. "," .. sy .. "," .. chunk.z
			if not Mesher.wanted(self.world, chunk.x, sy, chunk.z, px, py, pz) then
				recycle(self, key)
				self.dirty[key] = nil
			elseif not self.drawn[key] then
				self.dirty[key] = { chunk.x, sy, chunk.z }
			end
		end
	end
end

-- Redraws changed sections, nearest first, for at most `budget` seconds.
function Renderer.step(self: Renderer, budget: number, x: number, y: number, z: number)
	if next(self.dirty) == nil then return end
	local started = os.clock()
	local jobs: { { key: string, s: { number }, far: number } } = {}
	for key, s in self.dirty do
		table.insert(jobs, { key = key, s = s, far = (s[1] * 16 + 8 - x) ^ 2 + (s[2] * 16 + 8 - y) ^ 2 + (s[3] * 16 + 8 - z) ^ 2 })
	end
	table.sort(jobs, function(a: any, b: any): boolean
		return a.far < b.far
	end)
	for _, job in jobs do
		local s = job.s
		self.dirty[job.key] = nil
		local pieces = Mesher.build(self.world, s[1], s[2], s[3])
		recycle(self, job.key)
		local parts: { Part } = {}
		for i, p in pieces do
			local part = table.remove(self.spare)
			if not part then
				part = Instance.new("Part")
				part.Anchored = true
				part.CanCollide = false
				part.CanQuery = false
				part.CanTouch = false
				part.CastShadow = false
				part.Material = Enum.Material.SmoothPlastic
				part.TopSurface = Enum.SurfaceType.Smooth
				part.BottomSurface = Enum.SurfaceType.Smooth
			end
			local made = part :: Part
			made.Size = Vector3.new(p[4] - p[1], p[5] - p[2], p[6] - p[3]) * STUDS
			made.Position = self:at(s[1] * 16 + (p[1] + p[4]) / 2, s[2] * 16 + (p[2] + p[5]) / 2, s[3] * 16 + (p[3] + p[6]) / 2)
			made.Color = Color3.fromRGB(p[7] // 65536, p[7] // 256 % 256, p[7] % 256)
			made.Transparency = p[8]
			made.Parent = self.folder
			parts[i] = made
		end
		self.drawn[job.key] = parts
		if os.clock() - started > budget then break end
	end
end

return Renderer
