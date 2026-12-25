--!strict
-- Minecraft's time of day, and fog that hides where the drawn world ends.
local Lighting = game:GetService("Lighting")
local STUDS = require(script.Parent.Renderer).STUDS

local Sky = {}
local chunks = 4
local told, toldAt, place = 6000, os.clock(), "minecraft:overworld"

local gloomy = 0

local function mix(a: Color3, b: Color3, part: number): Color3
	return a:Lerp(b, part)
end
local rgb = Color3.fromRGB

-- Ticks since dawn, 24000 to a day
function Sky.time(ticks: number)
	told, toldAt = ticks, os.clock()
	Sky.step()
end

-- A boss can darken the sky (1) and fill the world with fog (2)
function Sky.gloom(how: number)
	if how == gloomy then return end
	gloomy = how
	Sky.reach(chunks)
	Sky.step()
end

function Sky.world(name: string)
	place = name
	Sky.step()
end

function Sky.reach(far: number)
	chunks = far
	Lighting.FogEnd = (if gloomy >= 2 then math.min(chunks * 16, 48) else chunks * 16 + 4) * STUDS
	Lighting.FogStart = Lighting.FogEnd * 0.6
end

function Sky.step()
	if string.find(place, "nether") or string.find(place, "end") then
		local nether = string.find(place, "nether") ~= nil
		Lighting.ClockTime = 0
		Lighting.Brightness = 0.6
		Lighting.Ambient = if nether then rgb(170, 130, 120) else rgb(150, 140, 165)
		Lighting.OutdoorAmbient = Lighting.Ambient
		Lighting.FogColor = if nether then rgb(51, 12, 10) else rgb(22, 18, 30)
		return
	end
	local ticks = (told + (os.clock() - toldAt) * 20) % 24000
	local light = math.clamp(math.cos((ticks / 24000 - 0.25) * 2 * math.pi) * 2 + 0.5, 0, 1) * (if gloomy % 2 == 1 then 0.35 else 1)
	Lighting.ClockTime = (ticks / 1000 + 6) % 24
	Lighting.Brightness = 0.4 + 1.6 * light
	Lighting.Ambient = mix(rgb(62, 66, 92), rgb(140, 140, 150), light)
	Lighting.OutdoorAmbient = mix(rgb(70, 75, 105), rgb(155, 155, 165), light)
	Lighting.FogColor = mix(rgb(12, 14, 28), rgb(165, 200, 250), light)
end

-- Lightning lights everything up for a moment
function Sky.flash()
	Lighting.Brightness = 4
	Lighting.OutdoorAmbient = rgb(200, 205, 225)
	task.delay(0.12, Sky.step)
end

return Sky
