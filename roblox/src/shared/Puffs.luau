--!strict
-- What Minecraft's particles look like here, by Minecraft's names, and which blocks and creatures give some off by
-- themselves. Placeholders: to restyle them, change KINDS. Plain Luau, no Roblox calls. Blocks and seconds.
local World = require("./World")

export type Puff = {
	look: string, -- dot, smoke, fire, spark, ring, or cube: little blocks that fall and lie there
	colour: { number }, -- one of these
	fade: number?, -- turns into this
	size: number, grow: number, -- how big, and how many times that at the end
	life: { number }, -- between
	rise: number, fall: number, -- speed up, and gravity
	drag: number, glow: number, -- 0 lit like the world, 1 shines
	many: number?, wide: number?, -- one of these is really so many, spread so far
	hue: boolean?, -- its colour is in the offset
}
-- One a block or creature gives off: which, where from its corner or feet, how far around that, how often
export type Drift = { kind: string, x: number, y: number, z: number, wide: number, high: number, chance: number, colour: number? }

local Puffs = {}

local function puff(colour: number | { number }, more: { [string]: any }?): Puff
	local p: any = { look = "dot", colour = if type(colour) == "number" then { colour } else colour, size = 0.12, grow = 0.4, life = { 0.4, 0.8 }, rise = 0, fall = 0, drag = 0.6, glow = 0 }
	for k, v in more or {} do p[k] = v end
	return p
end
local function like(p: Puff, more: { [string]: any }): Puff
	local copy: any = table.clone(p)
	for k, v in more do copy[k] = v end
	return copy
end

local smoke = puff({ 0x2A2A2A, 0x3C3C3C }, { look = "smoke", size = 0.3, grow = 1.6, life = { 0.5, 1.2 }, rise = 0.6 })
local cloud = puff({ 0xF2F2F2, 0xD8D8D8 }, { look = "smoke", size = 0.35, grow = 1.6, life = { 0.4, 1 }, drag = 1.5 })
local flame = puff({ 0xFFB03A, 0xFF7A1E }, { size = 0.16, life = { 0.5, 1 }, rise = 0.15, glow = 1 })
local drop = puff(0x3F76E4, { size = 0.1, grow = 1, life = { 0.6, 1.2 }, fall = 14 })
local spark = puff(0xFFFFFF, { look = "spark", size = 0.2, glow = 1 })
local leaf = puff(0xFFFFFF, { size = 0.14, grow = 1, life = { 4, 7 }, fall = 0.4, drag = 2 })
local speck = puff(0xFFFFFF, { size = 0.06, grow = 1, life = { 2, 5 }, drag = 1 })
local magic = puff(0xFFFFFF, { look = "spark", size = 0.18, life = { 0.5, 1.2 }, rise = 0.5, glow = 0.3 })
local cube = puff(0xFFFFFF, { look = "cube", size = 0.1, grow = 1, life = { 0.4, 1.2 }, fall = 16 })
local boom = puff({ 0xF4F4F4, 0xBDBDBD, 0x8C8C8C }, { look = "smoke", size = 1.6, grow = 1.5, life = { 0.3, 0.45 }, glow = 0.3 })

local KINDS: { [string]: Puff } = {
	-- fire and smoke
	smoke = smoke, large_smoke = like(smoke, { size = 0.6, life = { 0.6, 1.6 } }), white_smoke = like(smoke, { colour = { 0xE6E6E6, 0xCFCFCF } }),
	campfire_cosy_smoke = like(smoke, { colour = { 0x9A9A9A, 0x7E7E7E }, size = 0.6, grow = 2, life = { 3, 5 }, rise = 1.3, drag = 0 }),
	campfire_signal_smoke = like(smoke, { colour = { 0x9A9A9A, 0x7E7E7E }, size = 0.6, grow = 2.5, life = { 9, 13 }, rise = 1.6, drag = 0 }),
	flame = flame, small_flame = like(flame, { size = 0.09 }), soul_fire_flame = like(flame, { colour = { 0x5CF0F2, 0x2FB6D6 } }), copper_fire_flame = like(flame, { colour = { 0x7DF08A, 0x3BBE6A } }),
	lava = puff({ 0xFF8A2A, 0xFFB84A }, { size = 0.18, life = { 0.6, 1.4 }, rise = 4, fall = 12, glow = 1 }),
	trial_spawner_detection = flame, trial_spawner_detection_ominous = like(flame, { colour = { 0x5CF0F2 } }),
	-- bangs
	explosion = boom, explosion_emitter = like(boom, { size = 2.6, many = 14, wide = 2.5 }), poof = cloud, cloud = cloud, dust_plume = like(cloud, { colour = { 0xB9B2A4 } }),
	flash = puff(0xFFFFFF, { size = 5, grow = 0.6, life = { 0.12, 0.2 }, glow = 1 }), firework = like(spark, { size = 0.18, life = { 0.6, 1.3 }, fall = 1.5 }),
	gust = puff(0xE4F0F6, { look = "ring", size = 1.6, grow = 1.6, life = { 0.3, 0.5 } }), small_gust = puff(0xE4F0F6, { look = "ring", size = 0.6, grow = 1.6, life = { 0.3, 0.5 } }),
	gust_emitter_large = puff(0xE4F0F6, { look = "ring", size = 1.8, grow = 1.5, life = { 0.3, 0.6 }, many = 8, wide = 1.5 }), gust_emitter_small = puff(0xE4F0F6, { look = "ring", size = 1, grow = 1.5, life = { 0.3, 0.6 }, many = 4, wide = 0.6 }),
	sonic_boom = puff(0x37C6CF, { look = "ring", size = 1.8, grow = 1.2, life = { 0.5, 0.8 }, glow = 0.8 }), sneeze = like(cloud, { colour = { 0x8FC96B }, size = 0.2 }), spit = like(cloud, { size = 0.2 }),
	-- fights
	crit = puff({ 0xE8D9B0, 0xCDB98A }, { look = "spark", size = 0.22, life = { 0.3, 0.7 }, fall = 6 }), enchanted_hit = puff({ 0x74E0E8, 0x4FB4D8 }, { look = "spark", size = 0.22, life = { 0.3, 0.7 }, fall = 6, glow = 0.6 }),
	damage_indicator = puff({ 0x8E1212, 0x5E0A0A }, { size = 0.16, life = { 0.5, 1 }, fall = 4 }), sweep_attack = puff(0xEDEDED, { look = "ring", size = 1.5, grow = 1.2, life = { 0.15, 0.22 } }),
	totem_of_undying = puff({ 0xE8E04A, 0x6FCF3C, 0xB9E04A }, { look = "spark", size = 0.24, life = { 1.5, 3 }, fall = 3, drag = 2, glow = 0.8 }), elder_guardian = puff(0x9DB4A6, { size = 3, grow = 1.3, life = { 1, 1.5 } }),
	-- feelings
	heart = puff({ 0xE8283A }, { look = "dot", size = 0.35, grow = 1, life = { 0.8, 1.1 }, rise = 0.8 }), angry_villager = puff({ 0x7A4A3A, 0xB03A2A }, { look = "smoke", size = 0.4, grow = 1, life = { 0.8, 1.1 }, rise = 0.6 }),
	happy_villager = like(spark, { colour = { 0x4FD25A, 0x86E05A }, glow = 0.4, life = { 0.8, 1.6 } }), note = puff(0xFFFFFF, { look = "spark", size = 0.35, grow = 1, life = { 0.4, 0.6 }, rise = 1.6, hue = true }),
	-- magic
	effect = magic, instant_effect = like(magic, { glow = 0.8 }), entity_effect = magic, witch = like(magic, { colour = { 0x8A3CC8, 0x6A2AA0 } }), infested = like(magic, { colour = { 0x7D8A90 } }),
	raid_omen = like(magic, { colour = { 0xC03030 } }), trial_omen = like(magic, { colour = { 0x3AA6B8 } }), ominous_spawning = like(magic, { colour = { 0x3AA6B8 } }),
	enchant = puff({ 0xC9B8FF, 0x9A86E0 }, { look = "spark", size = 0.12, life = { 1, 1.6 }, rise = -0.8, glow = 0.7 }), nautilus = puff(0x8FD8C8, { look = "spark", size = 0.12, life = { 1, 1.6 }, rise = -0.8 }), vault_connection = puff(0xF0B44A, { size = 0.08, life = { 1, 1.6 }, glow = 0.8 }),
	portal = puff({ 0xA03CE8, 0x7A28C0, 0xC66CF4 }, { size = 0.1, life = { 1.2, 2 }, rise = -0.4, glow = 0.6 }), reverse_portal = puff({ 0xA03CE8, 0x7A28C0 }, { size = 0.1, life = { 1.2, 2 }, rise = 0.4, glow = 0.6 }), dragon_breath = puff({ 0xC63CE0, 0xE08AF0 }, { size = 0.24, life = { 1, 2 }, glow = 0.5 }),
	end_rod = like(spark, { size = 0.12, life = { 2, 3 }, fall = 0.2 }), glow = like(spark, { colour = { 0x5CE8C8, 0x8AF0D8 }, life = { 1, 2 } }), wax_on = like(spark, { colour = { 0xF0A83C } }), wax_off = like(spark, { colour = { 0xF4F0D8 } }), scrape = like(spark, { colour = { 0x5CC8A8 } }),
	electric_spark = like(spark, { colour = { 0xF6F2C0 }, size = 0.14 }), firefly = puff({ 0xE8F06A }, { size = 0.07, grow = 1, life = { 3, 6 }, glow = 1 }), vibration = puff(0x3FC8D8, { size = 0.2, life = { 0.4, 0.8 }, glow = 0.8 }), trail = puff(0xF0F0F0, { size = 0.12, life = { 0.5, 1 }, glow = 0.5 }),
	pause_mob_growth = like(spark, { colour = { 0xD06A6A } }), reset_mob_growth = like(spark, { colour = { 0x6AD07A } }),
	soul = puff({ 0x6CD8D8, 0x9CF0EC }, { look = "smoke", size = 0.4, life = { 1, 1.8 }, rise = 0.8, glow = 0.5 }), sculk_soul = puff({ 0x6CD8D8, 0x9CF0EC }, { look = "smoke", size = 0.35, life = { 1, 1.8 }, rise = 0.8, glow = 0.8 }),
	sculk_charge = puff(0x2FB8C8, { size = 0.2, glow = 1 }), sculk_charge_pop = puff(0x2FB8C8, { size = 0.14, glow = 1 }), shriek = puff(0x37C6CF, { look = "ring", size = 0.8, grow = 2, life = { 1, 1.5 }, rise = 2, glow = 0.6 }),
	-- water and what drips
	bubble = puff(0xBFE0F4, { look = "ring", size = 0.12, grow = 1, life = { 0.4, 1 }, rise = 1.5 }), bubble_pop = puff(0xBFE0F4, { look = "ring", size = 0.16, life = { 0.15, 0.25 } }), bubble_column_up = puff(0xBFE0F4, { look = "ring", size = 0.14, grow = 1, life = { 0.8, 1.6 }, rise = 4 }), current_down = puff(0xBFE0F4, { look = "ring", size = 0.14, grow = 1, life = { 0.8, 1.6 }, rise = -4 }),
	splash = like(drop, { life = { 0.3, 0.6 }, rise = 2.5 }), rain = like(drop, { life = { 0.2, 0.4 }, rise = 1.5 }), fishing = like(drop, { life = { 0.3, 0.6 }, rise = 0.5 }), underwater = like(speck, { colour = { 0x6A8ACF } }), dolphin = like(speck, { colour = { 0x8AB4E8 } }),
	squid_ink = puff({ 0x14141C }, { look = "smoke", size = 0.5, life = { 0.8, 1.6 } }), glow_squid_ink = puff({ 0x2FC8B0 }, { look = "smoke", size = 0.5, life = { 0.8, 1.6 }, glow = 0.8 }),
	dripping_water = drop, falling_water = drop, dripping_dripstone_water = drop, falling_dripstone_water = drop,
	dripping_lava = like(drop, { colour = { 0xFF7A1E }, glow = 1 }), falling_lava = like(drop, { colour = { 0xFF7A1E }, glow = 1 }), landing_lava = puff(0xFF7A1E, { size = 0.14, life = { 0.8, 1.5 }, glow = 1 }), dripping_dripstone_lava = like(drop, { colour = { 0xFF7A1E }, glow = 1 }), falling_dripstone_lava = like(drop, { colour = { 0xFF7A1E }, glow = 1 }),
	dripping_honey = like(drop, { colour = { 0xF0A020 }, fall = 6 }), falling_honey = like(drop, { colour = { 0xF0A020 }, fall = 6 }), landing_honey = puff(0xF0A020, { life = { 1, 2 } }), falling_nectar = like(drop, { colour = { 0xF4D85A }, fall = 4 }),
	dripping_obsidian_tear = like(drop, { colour = { 0x8A2AE8 }, glow = 0.8 }), falling_obsidian_tear = like(drop, { colour = { 0x8A2AE8 }, glow = 0.8 }), landing_obsidian_tear = puff(0x8A2AE8, { life = { 1, 1.6 }, glow = 0.8 }), falling_spore_blossom = like(drop, { colour = { 0x6A9A3C }, fall = 1.5, life = { 2, 4 } }), spore_blossom_air = like(speck, { colour = { 0x7AAE4A } }),
	-- in the air
	cherry_leaves = like(leaf, { colour = { 0xF4B8D4, 0xE89ABE } }), pale_oak_leaves = like(leaf, { colour = { 0xB8BCB0 } }), tinted_leaves = like(leaf, { colour = { 0x77AB2F } }), red_poplar_leaves = like(leaf, { colour = { 0xC8402A } }), orange_poplar_leaves = like(leaf, { colour = { 0xE0862A } }), yellow_poplar_leaves = like(leaf, { colour = { 0xE8C43A } }),
	ash = like(speck, { colour = { 0x5A5456 }, fall = 0.3 }), white_ash = like(speck, { colour = { 0xC8C4C0 }, fall = 0.3 }), crimson_spore = like(speck, { colour = { 0xB03038 } }), warped_spore = like(speck, { colour = { 0x2FA8A0 } }), mycelium = like(speck, { colour = { 0x8A8088 } }), snowflake = like(speck, { colour = { 0xFFFFFF }, size = 0.1, fall = 1 }), egg_crack = like(spark, { colour = { 0xE8E4C0 }, glow = 0 }),
	composter = like(spark, { colour = { 0x5AB848 }, glow = 0.2 }),
	noxious_gas = like(cloud, { colour = { 0xB8C04A } }), noxious_gas_cloud = like(cloud, { colour = { 0xB8C04A }, size = 0.8, life = { 1, 2 } }), sulfur_bubbles = puff(0xD8D85A, { look = "ring", size = 0.14, grow = 1, rise = 1.2 }), sulfur_cube_goo = like(cube, { colour = { 0xD0CC4A } }),
	geyser = like(cloud, { size = 0.5, rise = 8, life = { 0.8, 1.4 } }), geyser_base = like(cloud, { size = 0.5, rise = 2 }), geyser_poof = like(cloud, { size = 0.7 }), geyser_plume = like(cloud, { size = 0.9, rise = 4, life = { 1, 2 } }),
	-- pieces of things
	dust = puff(0xE02020, { size = 0.14, life = { 0.5, 1.2 }, glow = 0.3 }), dust_color_transition = puff(0xE02020, { size = 0.14, life = { 0.5, 1.2 }, glow = 0.3 }), falling_dust = like(cube, { size = 0.06, fall = 2, life = { 0.8, 1.6 } }),
	block = cube, block_crumble = cube, dust_pillar = like(cube, { rise = 5 }), item = like(cube, { size = 0.07 }), item_slime = like(cube, { colour = { 0x78C864 } }), item_cobweb = like(cube, { colour = { 0xE8E8E8 } }), item_snowball = like(cube, { colour = { 0xFFFFFF } }),
}
local OTHER = puff(0xFFFFFF)

function Puffs.of(name: string): Puff
	return KINDS[name] or OTHER
end
function Puffs.known(name: string): boolean
	return KINDS[name] ~= nil
end

---------------------------------------------------------------- by themselves
local FACING: { [string]: { number } } = { north = { 0, -1 }, south = { 0, 1 }, west = { -1, 0 }, east = { 1, 0 } }

local function drift(kind: string, y: number, wide: number, high: number, chance: number): Drift
	return { kind = kind, x = 0.5, y = y, z = 0.5, wide = wide, high = high, chance = chance }
end

local NOTHING: { Drift } = {}
-- What a block gives off. Chances are for each time it's looked at, a few times a second when they're close.
function Puffs.block(look: World.Look): { Drift }
	local n, p = look.name, look.properties or ""
	local function is(what: string): boolean return string.find(p, what, 1, true) ~= nil end
	if string.find(n, "torch$") then
		if is("lit=false") then return NOTHING end
		local kind = if n == "redstone_torch" or n == "redstone_wall_torch" then "dust" elseif string.find(n, "^soul") then "soul_fire_flame" elseif string.find(n, "^copper") then "copper_fire_flame" else "flame"
		local flames = drift(kind, 0.7, 0, 0, 1)
		local f = FACING[string.match(p, "facing=(%a+)") or ""]
		if f then flames.x, flames.y, flames.z = 0.5 - 0.27 * f[1], 0.92, 0.5 - 0.27 * f[2] end
		if kind == "dust" then return { flames } end
		local over = table.clone(flames)
		over.kind = "smoke"
		return { flames, over }
	elseif string.find(n, "campfire$") then
		if not is("lit=true") then return NOTHING end
		return { drift(if is("signal_fire=true") then "campfire_signal_smoke" else "campfire_cosy_smoke", 0.6, 0.25, 0, 0.6), drift("lava", 0.4, 0.2, 0, 0.08) }
	elseif string.find(n, "candle") then
		return if is("lit=true") then { drift("small_flame", if string.find(n, "cake$") then 1 else 0.5, 0.1, 0, 1) } else NOTHING
	elseif n == "fire" or n == "soul_fire" then return { drift("large_smoke", 0.8, 0.5, 0.3, 0.7) }
	elseif n == "lava" then return { drift("lava", 1, 0.5, 0, 0.02) }
	elseif n == "nether_portal" then return { drift("portal", 0.5, 0.5, 0.5, 1) }
	elseif n == "end_portal" then return { drift("smoke", 0.8, 0.5, 0, 0.6) }
	elseif n == "end_gateway" or n == "ender_chest" then return { drift("portal", 0.5, 0.5, 0.4, 1) }
	elseif n == "end_rod" then return { drift("end_rod", 0.6, 0.15, 0.2, 0.3) }
	elseif n == "enchanting_table" then return { drift("enchant", 1.6, 1.2, 0.5, 1) }
	elseif n == "brewing_stand" then return { drift("smoke", 0.8, 0.15, 0.1, 0.8) }
	elseif n == "furnace" or n == "blast_furnace" or n == "smoker" then
		if not is("lit=true") then return NOTHING end
		local f = FACING[string.match(p, "facing=(%a+)") or "north"] or FACING.north
		local over = drift("smoke", if n == "smoker" then 1.1 else 0.4, 0.15, 0.1, 0.8)
		if n ~= "smoker" then over.x, over.z = 0.5 + 0.55 * f[1], 0.5 + 0.55 * f[2] end
		if n ~= "furnace" then return { over } end
		local flames = table.clone(over)
		flames.kind = "small_flame"
		return { over, flames }
	elseif n == "redstone_wire" then return if is("power=0") then NOTHING else { drift("dust", 0.06, 0.45, 0, 0.3) }
	elseif string.find(n, "redstone_ore$") then return if is("lit=true") then { drift("dust", 0.5, 0.6, 0.6, 1) } else NOTHING
	elseif n == "repeater" or n == "comparator" then return if is("powered=true") then { drift("dust", 0.35, 0.2, 0, 0.4) } else NOTHING
	elseif n == "respawn_anchor" then return if is("charges=0") then NOTHING else { drift("reverse_portal", 1.1, 0.4, 0, 0.5) }
	elseif n == "crying_obsidian" then return { drift("dripping_obsidian_tear", -0.05, 0.45, 0, 0.2) }
	elseif n == "spore_blossom" then return { drift("falling_spore_blossom", 0.2, 0.4, 0, 1), { kind = "spore_blossom_air", x = 0.5, y = -5, z = 0.5, wide = 8, high = 5, chance = 1 } }
	elseif n == "cherry_leaves" or n == "pale_oak_leaves" then return { drift(n, -0.05, 0.5, 0, 0.1) }
	elseif string.find(n, "_poplar_leaves$") then return { drift(string.match(n, "%a+_poplar_leaves") or n, -0.05, 0.5, 0, 0.05) }
	elseif string.find(n, "leaves$") then return { drift("tinted_leaves", -0.05, 0.5, 0, 0.01) }
	elseif n == "mycelium" then return { drift("mycelium", 1.1, 0.5, 0, 0.1) }
	elseif n == "firefly_bush" then return { { kind = "firefly", x = 0.5, y = 1.5, z = 0.5, wide = 3, high = 1.5, chance = 0.7 } }
	elseif n == "bubble_column" then return { drift(if is("drag=true") then "current_down" else "bubble_column_up", 0.5, 0.5, 0.5, 0.7) }
	elseif n == "wither_rose" then return { drift("smoke", 0.5, 0.2, 0.2, 0.3) }
	elseif n == "beehive" or n == "bee_nest" then return if is("honey_level=5") then { drift("dripping_honey", -0.05, 0.45, 0, 0.3) } else NOTHING
	elseif n == "sculk_sensor" or n == "calibrated_sculk_sensor" then return if is("active") and not is("inactive") then { drift("dust", 0.5, 0.3, 0.1, 0.5) } else NOTHING
	elseif n == "lava_cauldron" then return { drift("lava", 0.95, 0.3, 0, 0.02) } end
	return NOTHING
end

-- What creatures give off, about 20 chances a second
local AROUND: { [string]: { { any } } } = {
	enderman = { { "portal", 1 } }, endermite = { { "portal", 0.6 } }, shulker_bullet = { { "end_rod", 1 } }, blaze = { { "large_smoke", 0.6 } }, magma_cube = { { "flame", 0.1 } },
	firework_rocket = { { "firework", 1 } }, small_fireball = { { "smoke", 1 }, { "flame", 0.5 } }, fireball = { { "smoke", 1 } }, dragon_fireball = { { "dragon_breath", 1 } }, wither_skull = { { "smoke", 1 } }, wither = { { "smoke", 1 } },
	ender_pearl = { { "portal", 0.5 } }, eye_of_ender = { { "portal", 1 } }, spectral_arrow = { { "instant_effect", 0.6 } }, tnt = { { "smoke", 1 } }, tnt_minecart = {}, furnace_minecart = { { "large_smoke", 0.25 } }, vex = {}, glow_squid = { { "glow", 0.6 } }, ominous_item_spawner = { { "ominous_spawning", 1 } }, wind_charge = {},
}
function Puffs.creature(kind: string): { { any } }?
	return AROUND[kind]
end

---------------------------------------------------------------- fireworks
-- Which way each spark of a shape goes, for those that aren't just round. Flat, facing +z.
local function star(): { { number } }
	local points: { { number } }, all: { { number } } = {}, {}
	for i = 0, 9 do
		local a, r = math.rad(i * 36), if i % 2 == 0 then 1 else 0.45
		table.insert(points, { math.sin(a) * r, math.cos(a) * r, 0 })
	end
	for i, p in points do
		local q = points[i % 10 + 1]
		for step = 0, 4 do table.insert(all, { p[1] + (q[1] - p[1]) * step / 5, p[2] + (q[2] - p[2]) * step / 5, 0 }) end
	end
	return all
end
local function face(): { { number } } -- the one with the long mouth
	local all: { { number } } = {}
	for row, line in { "........", ".##..##.", ".##..##.", "...##...", "..####..", "..####..", "..#..#.." } do
		for column = 1, 8 do
			if string.sub(line, column, column) == "#" then table.insert(all, { (column - 4.5) / 4, (4 - row) / 4, 0 }) end
		end
	end
	return all
end
Puffs.SHAPES = { [2] = star(), [3] = face() } :: { [number]: { { number } } }

return Puffs
