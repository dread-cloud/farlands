--!strict
-- Pictures of items, drawn once each onto shared images, a few every frame so that opening a full chest doesn't stutter.
local AssetService = game:GetService("AssetService")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Shared = ReplicatedStorage:WaitForChild("Shared")
local Icons = require(Shared.Icons)
local Models = require(Shared.Models)
local Pixels = require(Shared.Pixels)
local World = require(Shared.World)
local Theme = require(ReplicatedFirst:WaitForChild("Farlands"):WaitForChild("Theme")) :: any

local ACROSS = 10
local IconSheet = {}
IconSheet.__index = IconSheet
export type Icon = { image: Content, corner: Vector2 }
type Shows = { icon: ImageLabel, wants: string? } -- a SlotView
type Waiting = { name: string, look: World.Look?, views: { Shows } }

function IconSheet.new(models: Models.Models, pixels: Pixels.Pixels)
	return setmetatable({ models = models, pixels = pixels, made = {} :: { [string]: Icon | false }, sheets = {} :: { EditableImage }, used = 0, queue = {} :: { Waiting } }, IconSheet)
end
export type IconSheet = typeof(IconSheet.new(nil :: any, nil :: any))

local function put(view: Shows, icon: Icon)
	view.icon.ImageContent = icon.image
	view.icon.ImageRectOffset = icon.corner
end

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

-- Puts the picture of what the view `wants` in it, now or as soon as it's drawn. False if there can't be one.
function IconSheet.show(self: IconSheet, view: Shows, name: string, look: World.Look?): boolean
	local found = self.made[name]
	if found then
		put(view, found)
		return true
	elseif found == false then
		return false
	end
	view.icon.ImageContent = Content.none
	for _, w in self.queue do
		if w.name == name then
			table.insert(w.views, view)
			return true
		end
	end
	table.insert(self.queue, { name = name, look = look, views = { view } })
	return true
end

-- Every frame. Draws what's waiting, for about `budget` seconds.
function IconSheet.step(self: IconSheet, budget: number)
	local started = os.clock()
	while #self.queue > 0 and os.clock() - started < budget do
		local next = table.remove(self.queue, 1) :: Waiting
		local wanted = false
		for _, view in next.views do
			wanted = wanted or view.wants == next.name
		end
		local icon = if wanted then self:get(next.name, next.look) else nil -- scrolled past already
		for _, view in next.views do
			if view.wants ~= next.name then continue end
			if icon then
				put(view, icon)
			else -- no memory for it: at least show that something's there
				view.icon.BackgroundTransparency = 0
				view.icon.BackgroundColor3 = Theme.quiet
			end
		end
	end
end

return IconSheet
