--!strict
-- Pictures of items for the hotbar, drawn once each onto shared images.
local AssetService = game:GetService("AssetService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Icons = require(Shared.Icons)
local Models = require(Shared.Models)
local Pixels = require(Shared.Pixels)
local World = require(Shared.World)

local ACROSS = 10
local IconSheet = {}
IconSheet.__index = IconSheet
export type Icon = { image: Content, corner: Vector2 }

function IconSheet.new(models: Models.Models, pixels: Pixels.Pixels)
	return setmetatable({ models = models, pixels = pixels, made = {} :: { [string]: Icon | false }, sheets = {} :: { EditableImage }, used = 0 }, IconSheet)
end
export type IconSheet = typeof(IconSheet.new(nil :: any, nil :: any))

-- nil if there's no picture of it. `look` is the block it places, if it's one.
function IconSheet.get(self: IconSheet, name: string, look: World.Look?): Icon?
	local found = self.made[name]
	if found ~= nil then return found or nil end
	self.made[name] = false
	local ok, problem = pcall(function()
		local drawing = Icons.draw(self.models, self.pixels, name, look)
		if not drawing then return end
		local page, i = self.used // (ACROSS * ACROSS) + 1, self.used % (ACROSS * ACROSS)
		local size = Icons.SIZE
		local sheet = self.sheets[page] or AssetService:CreateEditableImage({ Size = Vector2.one * (ACROSS * size) })
		if not sheet then return end
		self.sheets[page] = sheet
		self.used += 1
		local corner = Vector2.new(i % ACROSS, i // ACROSS) * size
		sheet:WritePixelsBuffer(corner, Vector2.one * size, drawing)
		self.made[name] = { image = Content.fromObject(sheet), corner = corner }
	end)
	if not ok then warn("Farlands: no picture of", name, problem) end
	return self.made[name] or nil
end

return IconSheet
