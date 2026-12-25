--!strict
-- Sounds. For now only the few that come with every copy of Roblox, sped up or slowed down: Minecraft's own aren't
-- ours to use. To change them, change FILES and RULES below: any sound id you may use can go there.
local SoundService = game:GetService("SoundService")
local Workspace = game:GetService("Workspace")
local Renderer = require(script.Parent.Renderer)

local FILES: { [string]: string } = {
	step = "rbxasset://sounds/action_footsteps_plastic.mp3", thud = "rbxasset://sounds/action_jump_land.mp3", jump = "rbxasset://sounds/action_jump.mp3",
	creak = "rbxasset://sounds/action_get_up.mp3", swim = "rbxasset://sounds/action_swim.mp3", splash = "rbxasset://sounds/impact_water.mp3",
	wind = "rbxasset://sounds/action_falling.mp3",
	boom = "rbxasset://sounds/impact_explosion_03.mp3", hurt = "rbxasset://sounds/ouch.ogg", blip = "rbxasset://sounds/volume_slider.ogg",
}
-- The first pattern found in Minecraft's name for a sound decides: which file, how fast, how loud, and when to cut it off
type Rule = { find: string, file: string?, speed: number?, volume: number?, cut: number? }
local RULES: { Rule } = {
	{ find = "explode", file = "boom" }, { find = "thunder", file = "boom", speed = 0.6 }, { find = "firework", file = "boom", speed = 1.8, volume = 0.4 },
	{ find = "splash", file = "splash" }, { find = "swim", file = "swim", cut = 0.6 }, { find = "bucket", file = "splash", speed = 1.4 },
	{ find = "%.hurt", file = "hurt", volume = 0.5 }, { find = "%.death", file = "hurt", speed = 0.7, volume = 0.5 }, { find = "attack", file = "jump", speed = 1.5, volume = 0.4 },
	{ find = "pickup", file = "blip", speed = 1.6 }, { find = "experience_orb", file = "blip", speed = 2 }, { find = "levelup", file = "blip", speed = 0.8 }, { find = "note_block", file = "blip" }, { find = "click", file = "blip", speed = 1.2 }, { find = "bell", file = "blip", speed = 0.6 },
	{ find = "open", file = "creak", speed = 1.2 }, { find = "close", file = "creak", speed = 0.9 }, { find = "door", file = "creak" }, { find = "anvil", file = "thud", speed = 0.6 },
	{ find = "arrow", file = "jump", speed = 1.8, volume = 0.5 }, { find = "shoot", file = "jump", speed = 1.6, volume = 0.5 }, { find = "throw", file = "jump", speed = 1.6, volume = 0.5 },
	{ find = "eat", file = "step", speed = 1.6, cut = 0.2 }, { find = "drink", file = "swim", speed = 1.6, cut = 0.3 }, { find = "%.fall", file = "thud", volume = 0.6 },
	{ find = "step", file = "step", volume = 0.25, cut = 0.22 }, { find = "%.hit", file = "thud", speed = 1.8, volume = 0.3, cut = 0.2 },
	{ find = "%.break", file = "thud", speed = 1.2 }, { find = "%.place", file = "thud", speed = 1.5, volume = 0.7 }, { find = "^block", file = "thud", speed = 1.4, volume = 0.4 }, { find = "^item", file = "thud", speed = 1.8, volume = 0.3 },
}
-- How fast to play it for blocks of this kind, on top of that
local KIND: { { any } } = { { "glass", 2 }, { "wool", 0.7 }, { "grass", 0.85 }, { "gravel", 0.9 }, { "sand", 0.8 }, { "wood", 0.95 }, { "metal", 1.5 }, { "stone", 1.1 }, { "snow", 0.75 } }

local Sounds = {}
Sounds.__index = Sounds
Sounds.MOST = 16 -- at once

function Sounds.new(renderer: Renderer.Renderer)
	return setmetatable({ renderer = renderer, places = {} :: { { part: Part, sound: Sound } }, next = 0, wind = nil :: Sound?, blows = false, stopAt = {} :: { [Sound]: number } }, Sounds)
end
export type Sounds = typeof(Sounds.new(nil :: any))

function Sounds.rule(name: string): (Rule?, number)
	for _, rule in RULES do
		if string.find(name, rule.find) then
			for _, kind in KIND do
				if string.find(name, kind[1], 1, true) then return rule, kind[2] end
			end
			return rule, 1
		end
	end
	return nil, 1
end

-- `at` in blocks, or nil for the player themselves
function Sounds.play(self: Sounds, name: string, at: { number }?, volume: number?, pitch: number?)
	local rule, kind = Sounds.rule(name)
	if not rule or not rule.file then return end
	self.next = self.next % Sounds.MOST + 1
	local place = self.places[self.next]
	if not place then
		local part = Instance.new("Part")
		part.Size, part.Transparency, part.Anchored = Vector3.one * 0.1, 1, true
		part.CanCollide, part.CanQuery, part.CanTouch = false, false, false
		local sound = Instance.new("Sound")
		sound.RollOffMode = Enum.RollOffMode.InverseTapered
		sound.RollOffMinDistance, sound.RollOffMaxDistance = 6 * Renderer.STUDS, 48 * Renderer.STUDS
		sound.Parent = part
		place = { part = part, sound = sound }
		self.places[self.next] = place
	end
	local sound = place.sound
	sound:Stop()
	sound.SoundId = FILES[rule.file]
	sound.PlaybackSpeed = math.clamp((rule.speed or 1) * kind * (pitch or 1), 0.2, 4)
	sound.Volume = math.clamp((rule.volume or 1) * (volume or 1), 0, 1)
	if at then
		place.part.CFrame = CFrame.new(self.renderer:at(at[1], at[2], at[3]))
		place.part.Parent = Workspace
		sound.Parent = place.part
	else
		sound.Parent = SoundService
	end
	sound:Play()
	self.stopAt[sound] = if rule.cut then os.clock() + rule.cut else nil :: any
end

-- The air around someone who glides. 0 is silence.
function Sounds.gust(self: Sounds, volume: number)
	local sound = self.wind
	if volume <= 0 then
		if self.blows then (sound :: Sound):Stop() end
		self.blows = false
		return
	end
	if not sound then
		sound = Instance.new("Sound")
		local new = sound :: Sound
		new.SoundId, new.Looped, new.Parent = FILES.wind, true, SoundService
		self.wind = new
	end
	local s = sound :: Sound
	s.Volume = math.min(volume, 1)
	s.PlaybackSpeed = 1 + math.max(0, volume - 0.8)
	if not self.blows then s:Play() end
	self.blows = true
end

function Sounds.step(self: Sounds)
	local now = os.clock()
	for sound, at in self.stopAt do
		if now > at then
			self.stopAt[sound] = nil
			sound:Stop()
		end
	end
end

return Sounds
