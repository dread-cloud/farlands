# Farlands

Lets people on Roblox join a Minecraft Java server and play on it with everyone else. It does for Roblox
what Geyser and Floodgate do for Bedrock: Roblox players are real players on the server, with their own
name, inventory and permissions, and Java players see them walk, build and break.

**Status: early.** Roblox players can join, walk, jump, swim, break and place blocks, hit mobs and players,
eat and use items, carry things around, open chests and furnaces, craft, trade, enchant, use every other
workstation, read and write books and signs, look at maps, wear armour, fight with swords, bows, shields and spears, ride whatever Minecraft lets you ride (boats, horses, camels, minecarts
and more), glide with an elytra and boost it with rockets, press the buttons in plugins' menus, use commands, take damage and respawn. In creative mode they
can fly and have the list of every item. They see
boss bars, scoreboards, who's playing and their advancements, particles, explosions, fireworks and lightning, blocks that crack
as someone breaks them, chests that open and pistons that push. Not there yet: most sounds, many blocks' real shapes and more:
[the whole list](docs/spec.md#missing-for-parity).

**How it looks and sounds is a placeholder.** Mobs and players are plain boxes, whatever they wear, unless
you add shapes for private testing, and the few sounds are the ones that come with Roblox.

The Roblox side is tested in a pretend Roblox and against a real Paper server, not yet on real devices.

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
one sends a single request about 7 times a second (at once when someone clicks) that carries all of its players both ways. The plugin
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
| Shield | Right click | LT | Sneak |
| Jump | Space | A | ▲ |
| Sneak | Shift | B or right stick click (switches) | ▼ (switches) |
| Sprint | Double-tap W, or Ctrl | Left stick click | Push the stick all the way |
| Hotbar | 1 to 9, wheel | LB, RB | Tap a slot |
| Drop | Q (Ctrl+Q: all) | D-pad down | Hold a slot |
| Swap hands | F | | |
| Open or close the bag | E | Y (B closes) | Bag button |
| Say one of the phrases | T | D-pad up | Say button |
| Fly, in creative | Space twice; Space up, Shift down | A twice | ▲ twice |
| Take the same block, in creative | Wheel button | | |

In the bag, a chest or anything else that's open:

| | Keyboard and mouse | Gamepad | Touch |
| --- | --- | --- | --- |
| Pick up, put down | Click, or drag | A | Tap, or drag |
| Half, or one at a time | Right click | X | Hold, or the buttons |
| Send to the other side | Shift-click | Y | Tap twice |
| Throw away | Click or drag outside | | Drag outside, or the button |

**Make** lists what the player knows how to make, with what they have the things for first. One click makes it.

## Chat

`chat-bridge` in the plugin's `config.yml` decides what crosses between Minecraft and Roblox.

| | `true`, for private tests | `false`, for a public game |
| --- | --- | --- |
| What players type in the public chat | Crosses both ways | Stays on its own side |
| The phrases in `config.yml` ("Follow me", "Thanks!") | Cross both ways | Cross both ways |
| Joins, deaths, plugin messages, titles | Shown on Roblox | Shown on Roblox |
| Whispers, team chat and `/msg` | Stay on their own side | Stay on their own side |

**It's on by default for now. Turn it off before opening the game to people.** Roblox requires conversations between
its players to go through its own chat, and may take a game down that carries them another way: see its
[chat guidelines](https://create.roblox.com/docs/en-us/chat/guidelines). It also wants lists of phrases made with its
own Quick Words feature from May 2027.

With the bridge on:

- Roblox players type in Roblox's normal chat. The Roblox server passes on what Roblox let through, filtered.
- What's typed on Minecraft goes through Roblox's filter, and only to players Roblox lets chat.
- If there are several Roblox servers, players on one don't see what those on another type. Minecraft players see all.
- On Minecraft it's normal chat, so mutes and chat plugins work on it.

Commands work in Roblox's chat either way (`/home`), except those that would send someone a message
(`blocked-commands`). If Roblox has its own command of the same name, use `/mc` in front: `/mc help`. If a chat
plugin's messages show up on Roblox when they shouldn't, add them to `hidden-messages`.

## How it looks

The look is the project's own: every block pattern and item picture is drawn by the code when the game
starts, and none of it is copied from Minecraft.

- `roblox/src/first/Theme.luau` has the colours, fonts, corners and sizes of every screen.
- `roblox/src/client/Entities.luau`, `plain`, makes the boxes for mobs and players. `Figures.luau` gives them real,
  moving bodies instead, with what they wear and hold, if the game has shapes for them (see below).
- `roblox/src/client/Sounds.luau` has one table with the sound files and one that says which Minecraft sound uses which.
- `roblox/src/shared/Art.luau` draws the blocks, and `ItemArt.luau` the items. Anything new in Minecraft
  gets a plain pattern, or a little parcel, until it has a drawing.

To see the screens after a change without opening Roblox (it writes a web page for each into `shots/`):

```
mkdir -p shots && rojo build -o Farlands.rbxlx && lune run roblox/tests/client Farlands.rbxlx - - shots
```

For a published game, turn on **Allow Mesh / Image APIs** in the game's settings, under Security. Without it
the game falls back to plain colours, and items have no pictures.

A resource pack can be used instead: `python3 scripts/textures.py <minecraft 26.3 client jar or folder>
[resource pack ...]` (needs Pillow) writes to `roblox/assets/`, which git ignores. **Minecraft's own textures
belong to Mojang, and most packs to their makers: only use that to test in private, and never publish a place
or commit files with them in it.**

Tested with [Faithful 64x](https://faithfulpack.net), which covers every block and item. Its
[license](https://faithfulpack.net/license) is relaxed about private projects. For anything public it asks for credit
and a link, and doesn't allow using it as a substitute where Minecraft's own textures wouldn't be allowed.

Mobs and players can have Minecraft's shapes and movements in private tests too. `scripts/Mobs.java` reads them out of
your own copy of the game, without opening it (the class path is the client jar, `icu4j`, and the `libraries` of a
Paper server; it takes about 15 seconds):

```
java -cp "<class path>" scripts/Mobs.java mobs.json
python3 scripts/textures.py --mobs mobs.json <minecraft 26.3 client jar or folder> [resource pack ...]
```

**`mobs.json` and what's made with it belong to Mojang as well: the same goes for them.**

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
lune run roblox/tests/client Farlands.rbxlx - toys    # the same with made-up mob shapes
lune run roblox/tests/server Farlands.rbxlx      # the Roblox server's side, with a stand-in for the plugin
lune run roblox/tests/play <url> <secret> <first user id> <players> <seconds>   # against a running server
scripts/e2e.sh <folder of a test server>         # the whole game, with a Java player watching
```

[NOTICE.md](NOTICE.md) lists the open-source work this is built on. Not affiliated with Mojang,
Microsoft or Roblox. Contains no Minecraft textures, sounds or code.
