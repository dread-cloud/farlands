--!strict
-- How everything on the screen looks. To restyle the game, change this file: the screens take every
-- colour, font and size from here. Pictures are drawn in shared/Art.luau (blocks) and shared/ItemArt.luau (items).
local Theme = {}

-- Panels and slots
Theme.dim = Color3.fromRGB(13, 17, 27) -- over the world while something is open
Theme.dimClear = 0.45 -- 0 solid, 1 invisible
Theme.panel = Color3.fromRGB(29, 33, 44)
Theme.panelClear = 0.05
Theme.card = Color3.fromRGB(38, 43, 57)
Theme.slot = Color3.fromRGB(43, 48, 64)
Theme.quick = Color3.fromRGB(54, 61, 80) -- the row that's also on screen while playing
Theme.made = Color3.fromRGB(59, 74, 60) -- where something finished comes out
Theme.button = Color3.fromRGB(62, 68, 86)
Theme.hudClear = 0.25 -- slots, bars and buttons over the world

-- Text and highlights
Theme.text = Color3.fromRGB(244, 241, 234)
Theme.quiet = Color3.fromRGB(190, 186, 176)
Theme.accent = Color3.fromRGB(255, 177, 60)
Theme.onAccent = Color3.fromRGB(42, 28, 5)
Theme.magic = Color3.fromRGB(184, 130, 255)
Theme.good = Color3.fromRGB(126, 208, 105)
Theme.poor = Color3.fromRGB(255, 177, 60)
Theme.bad = Color3.fromRGB(239, 91, 91)
Theme.health = Color3.fromRGB(239, 91, 91)
Theme.food = Color3.fromRGB(234, 176, 74)
Theme.level = Color3.fromRGB(126, 208, 105) -- experience
Theme.extra = Color3.fromRGB(255, 214, 92) -- health on top of the usual
Theme.armor = Color3.fromRGB(176, 190, 214)
Theme.air = Color3.fromRGB(98, 190, 255)
Theme.mount = Color3.fromRGB(226, 122, 78) -- the health of what they ride
Theme.sick = { poison = Color3.fromRGB(148, 170, 56), wither = Color3.fromRGB(78, 70, 82), frozen = Color3.fromRGB(150, 214, 240), hunger = Color3.fromRGB(150, 160, 74) }
Theme.fire = Color3.fromRGB(255, 138, 40) -- over the bottom of the screen while they burn
Theme.boss = {
	pink = Color3.fromRGB(240, 120, 180), cyan = Color3.fromRGB(88, 180, 240), red = Color3.fromRGB(239, 91, 91), lime = Color3.fromRGB(126, 208, 105),
	yellow = Color3.fromRGB(250, 214, 90), purple = Color3.fromRGB(170, 110, 240), white = Color3.fromRGB(240, 240, 240),
}

-- Shapes and lettering
Theme.font = Enum.Font.Nunito
Theme.bold = Enum.Font.FredokaOne
Theme.corner = 0.18 -- of a slot's size
Theme.panelCorner = 18
Theme.gap = 0.09 -- between slots, of a slot's size
Theme.biggest = 56 -- pixels a slot can grow to
Theme.hudSlot = 48

return Theme
