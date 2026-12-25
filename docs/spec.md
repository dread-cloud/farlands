# Spec

**Goal:** a Roblox game that acts as a client for a real Minecraft server, for 30 to 100 Roblox players at
once. Conceptually Geyser + Floodgate, for Roblox.

## Decisions

- **A plugin on the server, not a separate proxy.** Players join over an in-memory connection, as with
  Geyser's Paper version, using Geyser's own protocol library (MCProtocolLib).
- **Minecraft decides everything.** The Roblox side only asks. A hacked Roblox client can do no more than
  a hacked Java client, and other plugins (protection, anti-cheat, logging) apply as usual.
- **One request per Roblox server, not per player.** Roblox allows 500 a minute per server; 420 are used, or up to 454 when
  people click a lot: a click doesn't wait for the next turn.
- **Shared data is sent once.** Chunks, block changes and entities go to a Roblox server once however many
  of its players see them, and it hands them out.
- **Movement runs on the player's device**, on the same rules and in the same 1/20 s steps as Minecraft.
- **Breaking and placing show at once** and are undone if the server doesn't agree.
- **Our own look.** No Mojang assets, and no copies of them. Blocks and items are drawn by our own code
  (`Art.luau`, `ItemArt.luau`), and the screens are laid out our way: the bag on one side, what's open on the
  other, and a list of what can be made. Colours and fonts are all in `Theme.luau`, apart from how it works.
- **Paper decides what a click does.** The game shows the likely outcome at once and undoes it if the server
  disagrees. The plugin turns each move into the same clicks a Java player would make.
- **Everything players write is filtered** by Roblox before anyone on Roblox sees it.
- **Conversations cross only in private tests.** Roblox's rules want them in Roblox's own chat, so `chat-bridge` is one
  switch in the plugin's config. The Roblox server reads the public channel where Roblox decides who gets a message
  (`ShouldDeliverCallback`), so whispers and teams stay private and devices can't skip Roblox's checks. A fixed list
  of phrases and the server's own messages always cross. `Chat.java` also spots chat plugins that send what players
  typed as a server message, and commands that do.
- **Controls: Roblox's own for moving and looking, Minecraft Bedrock's for everything else.** Players keep
  the stick, camera and sensitivity settings they know from other Roblox games.
- **The surface first.** About 70% of a chunk's data is under the ground, so players only get that when they
  go down there.
- **Identity:** UUID from the Roblox user ID, `+` before the name, a made-up private IPv6 address per player.

## Drawing

Every 16x16x16 section is one mesh, plus one each for blocks with holes, see-through ones and plants, where
it has any. All textures in use share one image, drawn on the device. Each mesh is made in an editable
mesh and then frozen: Roblox allows only a few editable ones at a time. Work is spread over frames: 4 ms
of each while playing, 12 ms behind the loading screen.

Where Roblox doesn't allow making meshes, blocks are plain Parts, and neighbours that look alike are joined
into one.

Caves are drawn only for players who are down in them. The view distance goes down by itself when the
frame rate stays under 28 a second for four seconds, or when the device runs out of memory for meshes.

The loading screen stays until everything within two chunks is drawn, 20 seconds at most.

## Known limits

- What *others* do arrives a few tenths of a second late. Fine for building and exploring; not for
  fighting other players.
- Riding: whoever steers something moves it on their own device, by Minecraft's rules, and the server checks it.
  Bubble columns don't rock boats, an animal's own effects (besides speed) aren't known to the game, and its health isn't
  shown. Oars don't move and horses don't rear.
- Grass, leaves and water have the plains' colours everywhere.
- Words on signs show within 32 blocks, for the 60 nearest signs.
- An item can get a new name, and a sign or book be written, once a minute, because Roblox
  allows players to write to others only that often outside its chat.
- Shulker boxes, banners and signs are plain boxes, chest lids don't open, and mobs and players are boxes too.
- With shapes added for private tests, capes, shields, tridents in a hand, blocks and heads worn on the head, armour
  trims and dyed armour don't show, and all Java players have one of Minecraft's own skins.
- Minecraft doesn't tell players when a trade sells out. It shows as soon as it's paid for and gives nothing.

## Next

1. Try it on real devices; measure frame rate and memory on a cheap phone.
2. Choose how it looks and sounds, then models for mobs, players and tools.
3. What's missing, from the top.

## Missing for parity

Everything a Java player has that a Roblox player doesn't, in the order it's planned. First what gets people
corrected by the server or stuck, then what they'd miss every day, then looks.

1. ~~**Moving.**~~ Done, except players made bigger or smaller by the server.
2. ~~**Words in the world.**~~ Done: signs, writing on them and in books, maps, item frames.
3. ~~**On the screen.**~~ Done: boss bars, scoreboards, teams' names, the player list, advancements, effects, armour,
   air, cold, absorption and the health of what they ride. Texts that change are shown once a second.
4. ~~**Fighting.**~~ Done: the charge after a swing, shields and everything else in the other hand, bows, crossbows,
   tridents and spears, waiting for a pearl, hits where it hurts. From a click to seeing it hurt took 250 ms on the
   same machine, now 25, to which the internet adds its own.
5. ~~**Things that happen.**~~ Done: particles, explosions, fireworks, lightning, blocks that crack and fall to pieces,
   beacon beams, lids, pistons that slide (what's straight ahead; slime takes more along in Minecraft), burning and glowing.
   Particles are placeholders made of what comes with Roblox (`shared/Puffs.luau`). There are at most 48 sorts and 160 loose
   pieces at once. Pushed players and the beams of guardians and end crystals are still to come.
6. **Sounds** for everything, music and jukeboxes. Needs files that may be used.
7. **Blocks that aren't blocks.** Signs, banners, shulker boxes, beds, heads, decorated pots, item frames, paintings,
   displays from plugins, bells, all in their real shape. Biomes' own colours for grass, leaves and water, rain and snow
   where they fall.
8. **What people wear and hold.** Their own skins, capes, armour trims and dyes, shields and tridents in a hand, blocks and
   heads on the head, the glint of enchanted things, their own hand and what's in it.
9. **View and controls.** Third person, hiding the screen, auto-jump, picking a block, sorting and dragging items as in
   Java's windows, the recipe book, custom resource packs of the server.
10. **Animals and vehicles in motion.** Rowing, rearing, leads, beams of guardians and end crystals.
11. **Many servers behind one proxy** (Velocity), and following a transfer.
