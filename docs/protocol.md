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

Faces: 0 down, 1 up, 2 north, 3 south, 4 west, 5 east.

## Response

`{"version":1,"seq":341,"more":false,"events":[...]}`. Each event has a type `t`; those with `p` are for that player only.

| Event | |
| --- | --- |
| `states` `s:{id:look}` | What block states look like, once each, before they're first used. `n` name, `c` colour, `o` hides what's behind it, `r` can be built over, `f` fluid, `b` collision, `s` outline if different, `air` |
| `chunk` `w,x,z,s` | World and chunk position; `s` lists the sections that aren't all air |
| `unload` `w,x,z` | |
| `block` `w,b:[x,y,z,state]` | |
| `spawn` `w,e,k,n?,at` | Entity id, kind, name; `at` is x, y, z, yaw, pitch |
| `move` `e,at` and `despawn` `e` | |
| `world` `p,w,e,mode` | Which world the player is in, their own entity id, game mode. Forget everything from before |
| `teleport` `p,id,at` | Put the player here, then confirm |
| `push` `p,v` | New velocity, blocks per 1/20 s |
| `health` `p,health,food` | |
| `hotbar` `p,items` | Nine of `[name,count,block]`, or `[]` for empty; `block` is 0 if it isn't one |
| `dig` `p,ticks` | How long the block takes to break |
| `left` `p,reason` | |

Shapes (`b`, `s`): 1 is a full block, 0 is nothing, otherwise a flat list of boxes, six numbers each, in
sixteenths of a block.

A section is `{"y":4,"p":[1,0],"d":"gAIAgB4B"}`: its height in sections, a palette of block states, and
base64 of pairs of varints: how many blocks, then which palette entry. Blocks go x first, then z, then y.
