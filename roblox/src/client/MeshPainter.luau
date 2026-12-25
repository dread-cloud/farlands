--!strict
-- Draws sections as textured meshes: one MeshPart for all the solid blocks of a section, and one each for
-- blocks with holes, see-through ones and plants where there are any. Roblox only allows this in games
-- whose owner turned on "Allow Mesh / Image APIs"; otherwise PartPainter draws plain colours.
local AssetService = game:GetService("AssetService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Mesher = require(Shared.Mesher)
local Mobs = require(Shared.Mobs)
local Models = require(Shared.Models)
local Pixels = require(Shared.Pixels)
local World = require(Shared.World)

-- One image holds every texture in use, so that a whole section can be one mesh. Textures are drawn four
-- times their size with a border around them, or they'd blur and run into each other in the distance.
local SIZE, TILE, GUTTER = 1024, 64, 8
local STRIDE = TILE + GUTTER * 2
local ROW = SIZE // STRIDE
local MOST = 9000 -- faces in one mesh; Roblox's limit is 10,000

type Spot = { page: number, x: number, y: number }
type Ready = { page: number, corners: { Vector3 }, uvs: { Vector2 } } -- a Models.Quad in Roblox's own types
export type Drawing = { Instance | EditableMesh }

local MeshPainter = {}
MeshPainter.__index = MeshPainter

local function build(data: any, studs: number)
	return setmetatable({
		models = Models.new(data), pixels = Pixels.new(data.textures), studs = studs,
		spots = {} :: { [string]: Spot }, used = 0,
		pages = {} :: { EditableImage },
		surfaces = {} :: { [string]: SurfaceAppearance },
		ready = {} :: { [Models.Quad]: Ready },
		copies = false, -- freeze by copying instead: takes more memory, but it's the older way
		kept = {} :: { EditableMesh }, -- what the parts from `solid` need, if anything
		scratch = {} :: { EditableMesh }, -- blank meshes to build in, used again and again
	}, MeshPainter)
end
export type MeshPainter = typeof(build(nil, 0))

local function spot(self: MeshPainter, cell: Models.Cell): Spot
	local found = self.spots[cell.key]
	if found then return found end
	local page, i = self.used // (ROW * ROW) + 1, self.used % (ROW * ROW)
	local image = self.pages[page]
	if not image then
		image = AssetService:CreateEditableImage({ Size = Vector2.new(SIZE, SIZE) })
		if not image then error("No memory for another texture page") end
		self.pages[page] = image
	end
	self.used += 1
	local x, y = i % ROW * STRIDE, i // ROW * STRIDE
	image:WritePixelsBuffer(Vector2.new(x, y), Vector2.new(STRIDE, STRIDE), self.pixels:cell(cell, TILE, GUTTER))
	local made = { page = page, x = (x + GUTTER) / SIZE, y = (y + GUTTER) / SIZE }
	self.spots[cell.key] = made
	return made
end

local function prepare(self: MeshPainter, q: Models.Quad): Ready
	local at = spot(self, q.cell)
	local corners, uvs = {}, {}
	for i = 0, 3 do
		corners[i + 1] = Vector3.new(q.at[i * 3 + 1], q.at[i * 3 + 2], q.at[i * 3 + 3]) * self.studs
		uvs[i + 1] = Vector2.new(at.x + q.uv[i * 2 + 1] * TILE / SIZE, at.y + q.uv[i * 2 + 2] * TILE / SIZE)
	end
	local ready = { page = at.page, corners = corners, uvs = uvs }
	self.ready[q] = ready
	return ready
end

-- 1 solid, 2 has holes, 3 see-through, 4 flat (Models.Quad)
local function surface(self: MeshPainter, layer: number, page: number): SurfaceAppearance
	local key = `{if layer == 1 then "solid" else "holes"}{page}`
	local made: any = self.surfaces[key]
	if not made then
		made = AssetService:CreateSurfaceAppearanceAsync({ ColorMap = Content.fromObject(self.pages[page]) })
		made.AlphaMode = if layer == 1 then Enum.AlphaMode.Overlay else Enum.AlphaMode.Transparency
		pcall(function() made.ResampleMode = Enum.ResamplerMode.Pixelated end)
		self.surfaces[key] = made
	end
	return made:Clone()
end

-- Editable meshes use up a small budget. A frozen copy doesn't, so nothing on screen stays editable.
local function freeze(self: MeshPainter, mesh: EditableMesh): (Content, EditableMesh?)
	if not self.copies then
		local ok, result, content = pcall(function(): (any, any)
			return AssetService:CreateDataModelContentAsync(Content.fromObject(mesh))
		end)
		if ok and result == Enum.CreateContentResult.Success then return content, nil end
	end
	local fixed = AssetService:CreateEditableMeshAsync(Content.fromObject(mesh), { FixedSize = true })
	if not fixed then error("No memory for another mesh") end
	return Content.fromObject(fixed), fixed
end

-- A mesh as something to put in the world. The second is what has to stay alive for it, if anything.
local function solidify(self: MeshPainter, mesh: EditableMesh): (MeshPart, EditableMesh?)
	local content, fixed = freeze(self, mesh)
	local ok, new = pcall(function(): MeshPart
		return AssetService:CreateMeshPartAsync(content, { CollisionFidelity = Enum.CollisionFidelity.Box, RenderFidelity = Enum.RenderFidelity.Precise })
	end)
	if not ok then
		if fixed then fixed:Destroy() end
		error(new, 0)
	end
	new.Anchored = true
	new.CanCollide = false
	new.CanQuery = false
	new.CanTouch = false
	new.CastShadow = false
	new.Material = Enum.Material.SmoothPlastic
	new.Color = Color3.new(1, 1, 1)
	return new, fixed
end

local function blank(self: MeshPainter): EditableMesh
	local mesh = table.remove(self.scratch) or AssetService:CreateEditableMesh()
	if not mesh then error("No memory to build a mesh in") end
	return mesh
end

local function tidy(self: MeshPainter, mesh: EditableMesh)
	if #self.scratch < 6 then
		mesh:Clear()
		table.insert(self.scratch, mesh)
	else
		mesh:Destroy()
	end
end

-- Any shape, with no picture on it yet, and where its middle is. Errors if there's no room.
function MeshPainter.solid(self: MeshPainter, faces: Mobs.Faces, breathe: () -> ()): (MeshPart, Vector3)
	local at, uv = faces.at, faces.uv
	local points, uvs = table.create(#at // 3) :: { Vector3 }, table.create(#uv // 2) :: { Vector2 }
	local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
	for i = 1, #at, 3 do
		local p: Vector3 = Vector3.new(at[i], at[i + 1], at[i + 2]) * self.studs
		low, high = low:Min(p), high:Max(p)
		table.insert(points, p)
	end
	for i = 1, #uv, 2 do table.insert(uvs, Vector2.new(uv[i], uv[i + 1])) end
	local middle: Vector3 = (low + high) / 2
	for i, p in points do points[i] = p - middle end
	breathe()
	local mesh = blank(self)
	local ok, new = pcall(function(): MeshPart
		local pointIds = mesh:BatchAdd(Enum.MeshAttribute.Vertex, points)
		local uvIds = mesh:BatchAdd(Enum.MeshAttribute.UV, uvs)
		local sides, corners = {}, {}
		for i = 1, #points, 4 do
			table.insert(sides, { pointIds[i], pointIds[i + 1], pointIds[i + 2], pointIds[i + 3] })
			table.insert(corners, { uvIds[i], uvIds[i + 1], uvIds[i + 2], uvIds[i + 3] })
		end
		mesh:BatchSetFaceAttributes(mesh:BatchAdd(Enum.MeshAttribute.Face, sides), corners)
		local made, fixed = solidify(self, mesh)
		if fixed then table.insert(self.kept, fixed) end
		made.DoubleSided = true
		return made
	end)
	tidy(self, mesh)
	if not ok then error(new, 0) end
	return new, middle
end

local function part(self: MeshPainter, layer: number, page: number, quads: { Models.Quad }, places: { number }, corner: Vector3, breathe: () -> ()): Drawing
	local points, uvs = table.create(#quads * 4) :: { Vector3 }, {} :: { Vector2 }
	local firstUv: { [Models.Quad]: number } = {} -- the same face of the same kind of block shares its texture corners
	local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
	for n, q in quads do
		if n % 256 == 0 then breathe() end
		local ready, place = self.ready[q], places[n]
		local offset: any = Vector3.new(place % 16, place // 256, place // 16 % 16) * self.studs
		for i = 1, 4 do
			local p: Vector3 = (ready.corners[i] :: any) + offset
			low, high = low:Min(p), high:Max(p)
			table.insert(points, p)
		end
		if not firstUv[q] then
			firstUv[q] = #uvs + 1
			table.move(ready.uvs, 1, 4, #uvs + 1, uvs)
		end
	end
	local middle: Vector3 = (low + high) / 2 -- a mesh has to be built around its own middle
	for i, p in points do
		if i % 2048 == 0 then breathe() end
		points[i] = p - middle
	end
	breathe()

	local mesh = blank(self)
	local made: Drawing = {}
	local ok, problem = pcall(function()
		local pointIds = mesh:BatchAdd(Enum.MeshAttribute.Vertex, points)
		local uvIds = mesh:BatchAdd(Enum.MeshAttribute.UV, uvs)
		local faces, corners, plants = table.create(#quads), table.create(#quads), {}
		for n, q in quads do
			local p, u = n * 4 - 3, firstUv[q]
			faces[n] = { pointIds[p], pointIds[p + 1], pointIds[p + 2], pointIds[p + 3] }
			corners[n] = { uvIds[u], uvIds[u + 1], uvIds[u + 2], uvIds[u + 3] }
			if q.plant then table.insert(plants, n) end
		end
		local faceIds = mesh:BatchAdd(Enum.MeshAttribute.Face, faces)
		mesh:BatchSetFaceAttributes(faceIds, corners)
		if #plants > 0 then
			local up = mesh:BatchAdd(Enum.MeshAttribute.Normal, { Vector3.yAxis })[1]
			local ids, normals = {}, {}
			for i, n in plants do
				ids[i], normals[i] = faceIds[n], { up, up, up, up }
			end
			mesh:BatchSetFaceAttributes(ids, normals)
		end
		local new, fixed = solidify(self, mesh)
		if fixed then table.insert(made, fixed) end
		table.insert(made, new)
		new.DoubleSided = layer > 2
		if layer == 3 then new.Transparency = 0.02 end -- how Roblox is asked for real see-through rather than holes
		new.CFrame = CFrame.new(corner + middle)
		surface(self, layer, page).Parent = new
	end)
	tidy(self, mesh)
	if not ok then
		MeshPainter.erase(self, made)
		error(problem, 0)
	end
	return made
end

-- Splits faces over parts: each has one picture, and only so many faces
local function split(self: MeshPainter, drawing: Drawing, layer: number, all: { Models.Quad }, at: { number }, corner: Vector3, breathe: () -> ())
	local batches: { [number]: { quads: { Models.Quad }, places: { number } } } = {}
	for n, q in all do
		local ready: Ready = self.ready[q]
		if not ready then
			ready = prepare(self, q)
			breathe()
		end
		local batch: any = batches[ready.page]
		if not batch then
			batch = { quads = {}, places = {} }
			batches[ready.page] = batch
		end
		table.insert(batch.quads, q)
		table.insert(batch.places, at[n])
	end
	for page, batch in batches do
		for from = 1, #batch.quads, MOST do
			local to = math.min(from + MOST - 1, #batch.quads)
			local whole = #batch.quads <= MOST
			local quads: { Models.Quad } = if whole then batch.quads else table.move(batch.quads, from, to, 1, {})
			local places: { number } = if whole then batch.places else table.move(batch.places, from, to, 1, {})
			local made = part(self, layer, page, quads, places, corner, breathe)
			table.move(made, 1, #made, #drawing + 1, drawing)
		end
	end
end

-- A single block, around its own middle. Errors if there's no room.
function MeshPainter.thing(self: MeshPainter, quads: { Models.Quad }, breathe: () -> ()): Drawing
	local drawing: Drawing = {}
	local ok, problem = pcall(function()
		for layer = 1, 4 do
			local mine, at = {}, {}
			for _, q in quads do
				if q.layer == layer then
					table.insert(mine, q)
					table.insert(at, 0)
				end
			end
			split(self, drawing, layer, mine, at, Vector3.one * (-self.studs / 2), breathe)
		end
	end)
	if not ok then
		self:erase(drawing)
		error(problem, 0)
	end
	return drawing
end

-- Nothing is on screen until `show`. Errors if the device has no room for more. May wait.
function MeshPainter.draw(self: MeshPainter, world: World.World, cx: number, sy: number, cz: number, corner: Vector3, breathe: () -> ()): Drawing
	local drawing: Drawing = {}
	local ok, problem = pcall(function()
		for number, layer in Mesher.faces(world, self.models, cx, sy, cz, breathe) do
			split(self, drawing, number, layer.quads, layer.at, corner, breathe)
		end
	end)
	if not ok then
		self:erase(drawing)
		error(problem, 0)
	end
	return drawing
end

function MeshPainter.erase(_: MeshPainter, drawing: Drawing)
	for _, thing in drawing do
		(thing :: any):Destroy()
	end
end

-- nil if this game or this device can't. Tries it for real: the calls exist even where they aren't allowed.
function MeshPainter.new(data: any, studs: number): MeshPainter?
	local self = build(data, studs)
	local function try(): (boolean, any)
		return pcall(function()
			local quads: { Models.Quad } = {}
			self.models:boxes(quads, { { 0, 0, 0, 1, 1, 1 } }, nil, 0xFFFFFF)
			local places = {}
			for i, q in quads do
				prepare(self, q)
				places[i] = 0
			end
			self:erase(part(self, 1, 1, quads, places, Vector3.zero, function() end))
		end)
	end
	local ok, problem = try()
	if not ok then
		self.copies = true
		ok, problem = try()
	end
	if ok then return self end
	warn("Farlands: no textures, because Roblox said:", problem)
	return nil
end

return MeshPainter
