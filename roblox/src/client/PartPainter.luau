--!strict
-- Draws sections as plain coloured Parts: for games without textures (see MeshPainter).
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Mesher = require(Shared.Mesher)
local World = require(Shared.World)

local PartPainter = {}
PartPainter.__index = PartPainter
export type Drawing = { Instance | EditableMesh }

function PartPainter.new(studs: number)
	return setmetatable({ studs = studs, spare = {} :: { Part } }, PartPainter)
end
export type PartPainter = typeof(PartPainter.new(0))

function PartPainter.draw(self: PartPainter, world: World.World, cx: number, sy: number, cz: number, corner: Vector3, breathe: () -> ()): Drawing
	local parts: Drawing = {}
	for i, p in Mesher.build(world, cx, sy, cz) do
		if i % 64 == 0 then breathe() end
		local part: Part
		local spare = table.remove(self.spare)
		if spare then
			part = spare
		else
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
		part.Size = Vector3.new(p[4] - p[1], p[5] - p[2], p[6] - p[3]) * self.studs
		part.Position = corner + Vector3.new(p[1] + p[4], p[2] + p[5], p[3] + p[6]) * (self.studs / 2)
		part.Color = Color3.fromRGB(p[7] // 65536, p[7] // 256 % 256, p[7] % 256)
		part.Transparency = p[8]
		table.insert(parts, part)
	end
	return parts
end

function PartPainter.erase(self: PartPainter, parts: Drawing)
	for _, part in parts do
		if part:IsA("Part") and #self.spare < 3000 then
			part.Parent = nil
			table.insert(self.spare, part)
		else
			(part :: any):Destroy()
		end
	end
end

return PartPainter
