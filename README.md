# Farlands

Lets people on Roblox join a Minecraft Java server and play on it with everyone else. It does for Roblox
what Geyser and Floodgate do for Bedrock: Roblox players are real players on the server, with their own
name, inventory and permissions, and Java players see them walk, build and break.

**Status: early.** Roblox players can join, walk, jump, swim, break and place blocks, hit mobs and
players, eat and use items, drop and swap them, take damage and respawn. Not there yet: inventory and
chest screens, crafting, chat, sounds, and proper models for mobs and players (they are plain boxes).
The Roblox side is tested in a pretend Roblox only, not yet on real devices.

| | |
| --- | --- |
| Server | Paper 26.3, Java 25. Works with `online-mode=true` |
| Roblox | One place, up to 50 players per Roblox server |
| Not supported yet | Paper behind Velocity with modern forwarding |

## How it works

```
Roblox players  <->  Roblox server  <-- https, about 7 times a second -->  Farlands plugin  <->  Paper
```

A Roblox server can't open a lasting connection, and may only make 500 web requests a minute. So each
one sends a single request about 7 times a second that carries all of its players both ways. The plugin
joins each of them to Paper from inside the server, as Geyser does. Each player's device runs Minecraft's
movement itself, so walking feels instant; Paper checks it as it checks any player.
More: [docs/spec.md](docs/spec.md) and [docs/protocol.md](docs/protocol.md).

## Try it in Roblox Studio

1. `./gradlew :plugin:jar`, then put `dist/Farlands-*.jar` in the server's `plugins/` and start the server.
   The plugin makes a secret in `plugins/Farlands/config.yml`.
2. Build the place with [Rojo](https://rojo.space): `rojo build -o Farlands.rbxlx`, and open it in Studio
   on the same computer as the server.
3. In Studio, save the place to Roblox once. Then in the game's settings, under Security, turn on HTTP
   requests and add a local secret named `FarlandsSecret` with the plugin's secret as its value.
4. Press Play.

## Controls

Moving and looking around are Roblox's own. The rest is laid out like Minecraft Bedrock.

| | Keyboard and mouse | Gamepad | Touch |
| --- | --- | --- | --- |
| Break, hit | Left click | RT | Hold; tap to hit |
| Place, use, eat | Right click | LT | Tap; hold to eat |
| Jump | Space | A | ▲ |
| Sneak | Shift | B or right stick click (switches) | ▼ (switches) |
| Sprint | Double-tap W, or Ctrl | Left stick click | Push the stick all the way |
| Hotbar | 1 to 9, wheel | LB, RB | Tap a slot |
| Drop | Q (Ctrl+Q: all) | D-pad down | Hold a slot |
| Swap hands | F | | |

## Textures

This repository has none, so blocks are plain colours until you make them from your own copy of the game
or from a resource pack (a folder or zip) you may use:

```
python3 scripts/textures.py <minecraft 26.3 client jar or folder> [resource pack ...]
```

It needs Pillow (`pip install pillow`) and writes to `roblox/assets/`, which git ignores; then build the
place again. **Minecraft's own textures belong to Mojang: use them to test in private, and never publish a
place or commit files with them in it.**

For a published game with textures, turn on **Allow Mesh / Image APIs** in the game's settings, under
Security. Without it the game falls back to plain colours.

## Publish it

- The plugin listens on this computer only (`127.0.0.1:8790`). Put a reverse proxy or a tunnel with an
  `https://` address in front of it; don't open the port itself. The game refuses plain `http://`.
- Set that address in `roblox/src/server/Config.luau`, rebuild and publish.
- Add `FarlandsSecret` in the Creator Dashboard under the experience's Secrets, limited to that address.
- **The secret lets its holder join as any Roblox player**, so treat it like a password: never put it in
  the game's files or in this repository.

## Who's who

Roblox players' names start with `+`. Their UUID is `52424c58-0000-0000-` followed by their Roblox user
ID, so it never changes, even when they rename. Ban and whitelist them by name or UUID as usual. The
server never sees their real IP address (Roblox doesn't share it): each gets a made-up private one of
their own, so an IP ban only ever hits one person.

## Before you open it to people

Minecraft's [usage guidelines](https://www.minecraft.net/en-us/usage-guidelines) say a server may only let
in people "who have a genuine paid-for version of Minecraft". Roblox players usually don't have one, and
this project doesn't check. Use it privately for testing until that's settled.

## Keeping it fast

- Make the land in advance: `chunky` or a similar plugin, or a border around land that's already there.
  Making new land is by far the most work for the server; Roblox players walking through existing land
  cost it about as much as Java players.
- Each player's game lowers its own view distance when it stutters, and raises it again later.

## Tests

```
./gradlew test                                   # the plugin's core
lune run roblox/tests/unit                       # the game's shared code
rojo build -o Farlands.rbxlx && lune run roblox/tests/client Farlands.rbxlx   # the player's side, in a pretend Roblox
lune run roblox/tests/play <url> <secret> <first user id> <players> <seconds>   # against a running server
```

[NOTICE.md](NOTICE.md) lists the open-source work this is built on. Not affiliated with Mojang,
Microsoft or Roblox. Contains no Minecraft textures, sounds or code.
