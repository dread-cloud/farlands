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
- **No Mojang assets.** Colours and shapes come from the running server. Textures, when they come, are our
  own or openly licensed.
- **Identity:** UUID from the Roblox user ID, `+` before the name, a made-up private IPv6 address per player.

## Drawing

Neighbouring blocks that look alike are joined into one Part. Caves are drawn only for players who are
down in them.

## Known limits

- What *others* do arrives a few tenths of a second late. Fine for building and exploring; not for
  fighting other players.
- Vines, ladders, boats, elytra and potion effects don't affect movement on the Roblox side yet, so the
  server will correct the player.
- Plants under water aren't drawn.

## Next

1. Try it on real devices; measure frame rate and memory on a cheap phone.
2. Inventory, chests and crafting. 3. Chat. 4. Our own textures. 5. Mobs and tools with proper models.
6. Fighting: decide once the delay has been felt in practice. 7. Velocity.
