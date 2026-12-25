--!strict
-- What the two hands do: which one a click uses, how hard a hit is by now, how far a bow is drawn. Minecraft decides in
-- the end; this is for showing it at once and for not asking for things that do nothing. Plain Luau, no Roblox calls.
local Hands = {}

export type Item = { any } -- as in Bag: name, count, the block it places or 0, what using it does, more
export type State = { hungry: boolean, creative: boolean, arrows: boolean, cooling: (string) -> boolean, shield: boolean? } -- shield: in the other hand
Hands.HOLD, Hands.AIR, Hands.BLOCK, Hands.HUNGRY = 1, 2, 4, 8 -- see `items` in docs/protocol.md

local function bit(item: Item, n: number): boolean return (item[4] or 0) // n % 2 == 1 end

function Hands.shot(name: string): boolean -- something a bow can shoot
	return name == "arrow" or name == "spectral_arrow" or name == "tipped_arrow"
end

-- Whether it does something by itself, whatever they look at
function Hands.alone(item: Item, s: State): boolean
	if not bit(item, Hands.HOLD) and not bit(item, Hands.AIR) or s.cooling(item[1]) then return false end
	if bit(item, Hands.HUNGRY) and not s.hungry and not s.creative then return false end
	local loaded = item[5] and item[5].z
	if (item[1] == "bow" or item[1] == "crossbow") and not loaded and not s.arrows and not s.creative then return false end
	return true
end

function Hands.holds(item: Item): boolean return bit(item, Hands.HOLD) end

local SOIL = { "^dirt$", "^grass_block$", "^dirt_path$", "^coarse_dirt$", "^rooted_dirt$", "^podzol$", "^mycelium$", "campfire$" }
local TOOLS: { [string]: { string } } = {
	_axe = { "_log$", "_wood$", "_stem$", "_hyphae$", "^bamboo_block$", "copper" },
	_hoe = { "^dirt$", "^grass_block$", "^dirt_path$", "^coarse_dirt$", "^rooted_dirt$" },
	_shovel = SOIL,
}

-- Whether it does something to this block, or puts one there
function Hands.on(item: Item, block: string, s: State): boolean
	local name = item[1]
	if s.cooling(name) or name == "lily_pad" or name == "frogspawn" then return false end -- those two look for water themselves
	if item[3] and item[3] ~= 0 then return true end
	if not bit(item, Hands.BLOCK) then return false end
	local kind = string.match(name, "_%l+$")
	local list = kind and TOOLS[kind]
	if not list then return true end
	if kind == "_axe" and s.shield then return false end -- up with the shield instead
	for _, pattern in list do
		if string.find(block, pattern) then return true end
	end
	return false
end

-- Those who do something when clicked. For anyone else the click is for what's in the hand: a shield against a zombie.
local MEETS: { [string]: boolean } = {}
for _, kind in { "villager", "wandering_trader", "zombie_villager", "item_frame", "glow_item_frame", "armor_stand", "leash_knot", "interaction", "horse", "donkey", "mule", "zombie_horse", "skeleton_horse", "llama", "trader_llama", "camel", "camel_husk",
	"pig", "strider", "cow", "mooshroom", "goat", "sheep", "chicken", "rabbit", "wolf", "cat", "ocelot", "parrot", "fox", "panda", "bee", "turtle", "frog", "axolotl", "armadillo", "sniffer", "hoglin", "allay", "dolphin", "tadpole", "cod", "salmon",
	"tropical_fish", "pufferfish", "happy_ghast", "nautilus", "zombie_nautilus", "copper_golem", "snow_golem", "iron_golem", "piglin" } do MEETS[kind] = true end
function Hands.meets(kind: string, item: Item?): boolean
	if MEETS[kind] or string.find(kind, "boat$") or string.find(kind, "raft$") or string.find(kind, "minecart") then return true end
	local name = if item then item[1] else ""
	return name == "name_tag" or name == "lead" or kind == "creeper" and (name == "flint_and_steel" or name == "fire_charge")
end

-- How ready the next hit is, `since` seconds after the last: 1 is as hard as it gets. `swift`: hits a second
function Hands.charge(since: number, swift: number): number
	return math.clamp(since * swift, 0, 1)
end

-- How far it's drawn after so many seconds, or nil if it isn't that kind of thing
local DRAWN: { [string]: number } = { bow = 20, crossbow = 25, trident = 10 }
function Hands.drawn(item: Item, held: number): number?
	local ticks = DRAWN[item[1]]
	if not ticks or item[5] and item[5].z then return nil end
	if item[1] == "crossbow" and item[5] and item[5].u then ticks = item[5].u end
	return if ticks <= 0 then 1 else math.clamp(held * 20 / ticks, 0, 1)
end

function Hands.pokes(item: Item?): boolean return item ~= nil and string.find(item[1], "spear$") ~= nil end

return Hands
