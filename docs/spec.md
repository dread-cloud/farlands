# Spec

**Goal:** a Roblox game that acts as a client for a real Minecraft server, for 30 to 100 Roblox players at
once. Conceptually Geyser + Floodgate, for Roblox.

## Decisions

- **A plugin on the server, not a separate proxy.** Players join over an in-memory connection, as with
  Geyser's Paper version, using Geyser's own protocol library (MCProtocolLib).
- **Minecraft decides everything.** The Roblox side only asks. A hacked Roblox client can do no more than
  a hacked Java client, and other plugins (protection, anti-cheat, logging) apply as usual.
- **One request per Roblox server, not per player.** Roblox allows 500 a minute per server; 420 are used.
- **Shared data is sent once.** Chunks, block changes and entities go to a Roblox server once however many
  of its players see them, and it hands them out.
- **Movement runs on the player's device**, on the same rules and in the same 1/20 s steps as Minecraft.
- **Breaking and placing show at once** and are undone if the server doesn't agree.
- **No Mojang assets in the repository.** Colours and shapes come from the running server. A script makes
  the textures from the user's own copy of the game, for private testing, until we have our own or openly
  licensed ones.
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

Without textures, or where Roblox doesn't allow making meshes, blocks are plain Parts, and neighbours that
look alike are joined into one.

Caves are drawn only for players who are down in them. The view distance goes down by itself when the
frame rate stays under 28 a second for four seconds, or when the device runs out of memory for meshes.

The loading screen stays until everything within two chunks is drawn, 20 seconds at most.

## Known limits

- What *others* do arrives a few tenths of a second late. Fine for building and exploring; not for
  fighting other players.
- Vines, ladders, boats, elytra and potion effects don't affect movement on the Roblox side yet, so the
  server will correct the player.
- Grass, leaves and water have the plains' colours everywhere.
- Shulker boxes, banners and signs are plain boxes, chest lids don't open, and mobs have no models yet.

## Next

1. Try it on real devices; measure frame rate and memory on a cheap phone.
2. Inventory, chests and crafting. 3. Chat. 4. Our own textures. 5. Mobs and tools with proper models.
6. Fighting: see how it feels with the delay. 7. Velocity.
