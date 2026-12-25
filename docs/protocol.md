# Protocol, version 1

`POST /v1/sync` with headers `Authorization: Bearer <secret>`, `Content-Type: application/json` and
`X-Farlands-Server: <8-64 letters, digits, _ or ->` (new for every Roblox server). One request at a time.

| Answer | Meaning |
| --- | --- |
| 200 | Fine |
| 400, 413 | Malformed or over 1 MiB. Don't resend it |
| 401 | Wrong secret |
| 426 | The game and the plugin speak different versions |
| 5xx, or none | Send the same request again |

## Request

```json
{"version":1,"batch":12,"ack":340,"players":[{"id":"261","name":"Someone","attempt":1,"inputs":[["slot",2]]}]}
```

- `batch` goes up by one per new request. A resend keeps its number, and its inputs aren't played twice.
- `ack` is the last `seq` received; events up to it are forgotten.
- `players` is everyone who should be in Minecraft. A new id joins, a missing one leaves. Someone who was
  kicked stays out until `attempt` goes up.
- A Roblox server that says nothing for 30 seconds is gone, and its players leave.
- At most 80 inputs per player per request. One bad input drops that player's inputs, nobody else's.

| Input | |
| --- | --- |
| `["move",x,y,z,yaw,pitch,flags]` | One per 1/20 s. Minecraft degrees. Flags: 1 on ground, 2 sneak, 4 sprint, 8 against a wall |
| `["use",x,y,z,face,cx,cy,cz]` | Right-click a block; `cx,cy,cz` (0 to 1) is where on it |
| `["dig",x,y,z,face]`, `["undig"]` | Start and stop breaking. The plugin finishes it when the time is up |
| `["slot",n]` | Hotbar slot, 0 to 8 |
| `["teleported",id]` | Confirms a `teleport`. Moves before it are ignored |
| `["respawn"]` | |
| `["hit",entity]`, `["interact",entity]` | Left- and right-click an entity |
| `["item"]`, `["release"]` | Use what's in hand (eat, draw a bow), and let go |
| `["drop",all]`, `["swap"]` | Drop one (0) or the whole stack (1); swap hands |
| `["carry",window,from,to,how]` | Move everything (0), half (1) or one (2) from one slot to another. Swaps if they don't stack |
| `["quick",window,slot]` | Send it to the other side (Shift-click) |
| `["throw",window,slot,all]` | One (0) or all of it (1), onto the ground |
| `["press",window,slot,button]` | A plain left (0) or right (1) click, for menus made by plugins |
| `["make",window,recipe,many]` | Make it once (0) or as often as possible (1), and take it. The game sends at most four a second: Paper ignores more than five |
| `["close",window]` | Also for the player's own bag, 0 |

Inputs for a window that isn't open any more are ignored.

Slots: 0 to 8 are the hotbar, 9 to 35 the bag, 36 to 39 boots, leggings, chestplate and helmet, 40 the other
hand. 100 and up are those of the open window, as Minecraft numbers them. With none open, 100 is what the
small crafting space makes and 101 to 104 are its places.

Faces: 0 down, 1 up, 2 north, 3 south, 4 west, 5 east.

## Response

`{"version":1,"seq":341,"more":false,"events":[...]}`. Each event has a type `t`; those with `p` are for that player only.

| Event | |
| --- | --- |
| `states` `s:{id:look}` | What block states look like, once each, before they're first used. `n` name, `c` colour, `o` hides what's behind it, `r` can be built over, `f` fluid, `b` collision, `s` outline if different, `p` properties (`axis=y,...`), `air` |
| `chunk` `w,x,z,f,s` | World and chunk position; `s` lists the sections that aren't all air. `f` is the section with the lowest ground open to the sky; below it is only caves |
| `unload` `w,x,z` | |
| `block` `w,b:[x,y,z,state]` | |
| `spawn` `w,e,k,n?,wide,tall,at` | Entity id, kind, name, size in blocks; `at` is x, y, z, yaw, pitch |
| `move` `e,at` and `despawn` `e` | |
| `world` `p,w,e,mode` | Which world the player is in, their own entity id, game mode. Forget everything from before |
| `teleport` `p,id,at` | Put the player here, then confirm |
| `time` `p,time` | Time of day, 0 to 23999. Keep your own clock going from there |
| `push` `p,v` | New velocity, blocks per 1/20 s |
| `health` `p,health,food` | |
| `items` `p,w,set,all?` | What's in the slots that changed: `[slot,name,count,block,held,more?]`, or `[slot]` for empty. `w` is the window that was open. `block` is 0 if it isn't one, `held` is 1 if it's used by holding the button. `more`: `n` own name, `l` lines under it, `e` enchantments, `d` % it has left, `m` how many stack if not 64. `all`: forget everything from before |
| `window` `p,id,kind,size,title?,menu?` | Opens; only `id` 0 means it closed. `title` is only sent if it isn't Minecraft's own. `menu`: made by a plugin, so its items are buttons |
| `progress` `p,id,values` | Ten numbers of the open window, such as a furnace's fire and cooking time |
| `recipes` `r:{id:recipe}` | Once each, before they're first used. `o` what it makes: `[name,count,block]`. `n` what it takes: `[how many,name,or name,...]`. `c` kind, `s` 1 if it fits without a workbench |
| `known` `p,add,remove,all?` | Recipes the player has learnt and forgotten, by id |
| `note` `p,text` | Something to tell the player |
| `held` `p,slot` | The hotbar slot in hand, from last time |
| `dig` `p,ticks` | How long the block takes to break |
| `left` `p,reason` | |

Shapes (`b`, `s`): 1 is a full block, 0 is nothing, otherwise a flat list of boxes, six numbers each, in
sixteenths of a block.

A section is `{"y":4,"p":[1,0],"d":"gAIAgB4B"}`: its height in sections, a palette of block states, and
base64 of pairs of varints: how many blocks, then which palette entry. Blocks go x first, then z, then y.

## From the Roblox server to its players

The same events, without `t`, `w` and `p`, with these differences. Sections are `buffer`s, not base64:
Roblox compresses them itself.

| Message | |
| --- | --- |
| `chunk` `x,z,s,changes,low,floor` | From the surface up: section `low` and higher. `changes` happened since |
| `deeper` `x,z,s,changes,low` | More of a chunk they have, now down to `low`, because they went down |
| `word` `[number,text]` | A text that has passed Roblox's text filter |

Names, titles, lines under an item and kick messages can be written by players, so Roblox's rules say they
must be filtered first. In those places the events carry a number, and the `word` for it follows.
