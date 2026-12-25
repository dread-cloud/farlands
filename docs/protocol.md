# Protocol, version 3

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
{"version":3,"batch":12,"ack":340,"players":[{"id":"261","name":"Someone","attempt":1,"inputs":[["slot",2]]}]}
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
| `["ride",x,y,z,facing,yaw,pitch,flags]` | Instead of `move` while on something. Where it is and faces, and where the player looks. Flags: 1 it's on the ground, 256 the player steers it, and what they press: 2 sneak (gets off), 4 sprint, 8 jump, 16 forward, 32 back, 64 left, 128 right. If they don't steer, x, y, z are the player's own |
| `["leap",power]` | Let go of the jump button on a horse, camel or nautilus, 0 to 100 |
| `["inside"]` | Open the bags of what they ride |
| `["watch",what]` | Has the list of players (1) or advancements (2) open, or neither (0). They're only sent while they are |
| `["glide",n]` | Spread an elytra. `n` counts how often they did |
| `["use",x,y,z,face,cx,cy,cz]` | Right-click a block; `cx,cy,cz` (0 to 1) is where on it |
| `["dig",x,y,z,face]`, `["undig"]` | Start and stop breaking. The plugin finishes it when the time is up |
| `["slot",n]` | Hotbar slot, 0 to 8 |
| `["teleported",id]` | Confirms a `teleport` or `vehicle`. Moves before it are ignored |
| `["respawn"]` | |
| `["hit",entity]`, `["interact",entity]` | Left- and right-click an entity |
| `["swing"]`, `["stab"]` | Hit at nothing, which starts the charge for the next hit over; poke with a spear (the server finds out who's in the way) |
| `["use2",...]`, `["item2"]`, `["interact2",entity]` | The same as `use`, `item` and `interact`, with the other hand. The game decides which hand a click is for (shared/Hands.luau) |
| `["item"]`, `["release"]` | Use what's in hand (eat, draw a bow), and let go |
| `["drop",all]`, `["swap"]` | Drop one (0) or the whole stack (1); swap hands |
| `["carry",window,from,to,how]` | Move everything (0), half (1) or one (2) from one slot to another. Swaps if they don't stack |
| `["quick",window,slot]` | Send it to the other side (Shift-click) |
| `["throw",window,slot,all]` | One (0) or all of it (1), onto the ground |
| `["press",window,slot,button]` | A plain left (0) or right (1) click, for menus made by plugins |
| `["make",window,recipe,many]` | Make it once (0) or as often as possible (1), and take it. The game sends at most four a second: Paper ignores more than five |
| `["close",window]` | Also for the player's own bag, 0 |
| `["pick",window,choice,how]` | One of the open window's `choices`, from 0. How: 0 only choose, 1 take what it makes once, 2 as often as possible. On a lectern: take the book |
| `["power",window,first,second]` | Start a beacon. 1 speed, 2 haste, 3 resistance, 4 jump boost, 5 strength, 6 regeneration, 0 none |
| `["name",window,text]` | What the item on the anvil is to be called, 50 letters at most |
| `["sign",x,y,z,front,l1,l2,l3,l4]` | What they wrote on a sign after `write`: its front (1) or back (0), and four lines, each a text or 0 if it stays as it was |
| `["book",title,pages,n,text,...]` | What they wrote in the book in hand after `draft`. Its title if it's finished, or 0; how many pages it has; then those that changed, from 0. Only these have line breaks |
| `["page",window,n]` | Turn to a page of a `book`, from 0 |
| `["create",slot,item,count]` | Creative only: put this in a slot. The item is a number from `stock`, 0 for nothing |
| `["copy",x,y,z]` | Creative only: take the block there in hand |
| `["fly",on]` | Start (1) or stop (0) flying |
| `["phrase",n]` | Say one of the `phrases`, from 0. At most one a second |
| `["chat",text]` | Typed in Roblox's public chat, 256 letters at most. Only the Roblox server sends these, filtered. Ignored if the chat bridge is off |
| `["command",text]` | Without the `/`, 256 letters at most. Only the Roblox server sends these, from Roblox's own chat commands |

Texts can't have line breaks or `§`.

Inputs for a window that isn't open any more are ignored.

Slots: 0 to 8 are the hotbar, 9 to 35 the bag, 36 to 39 boots, leggings, chestplate and helmet, 40 the other
hand. 100 and up are those of the open window, as Minecraft numbers them. With none open, 100 is what the
small crafting space makes and 101 to 104 are its places.

Faces: 0 down, 1 up, 2 north, 3 south, 4 west, 5 east.

## Response

`{"version":3,"seq":341,"more":false,"events":[...]}`. Each event has a type `t`; those with `p` are for that player only.

| Event | |
| --- | --- |
| `states` `s:{id:look}` | What block states look like, once each, before they're first used. `n` name, `c` colour, `o` hides what's behind it, `r` can be built over, `f` fluid, `b` collision, `sl`, `sp`, `j`, `bo` how slippery, slowing, low-jumping and bouncy it is, if it's special, `s` outline if different, `p` properties (`axis=y,...`), `air` |
| `chunk` `w,x,z,f,s,n?,l?` | World and chunk position; `s` lists the sections that aren't all air. `f` is the section with the lowest ground open to the sky; below it is only caves. `n`: its signs, as in `sign`. `l`: where its beacons are |
| `sign` `w,s:[x,y,z,front,back]` | What a sign says now. Each side is 0 if it's empty, or `x` its four lines, `c` the colour, `g` the colour around letters that glow, `s` colours within the text (below) |
| `paints` `c` | The colours of maps, once, for numbers 4 and up |
| `map` `i,at,d` or `i,c` | Part of map `i` changed: `at` is x, y, width, height, `d` a byte for each point, compressed (raw deflate, base64). Or its markers `c`: `[kind,x,z,turned,name?]` |
| `chart` `p,i` | This player has been shown map `i` |
| `unload` `w,x,z` | |
| `block` `w,b:[x,y,z,state]` | |
| `spawn` `w,e,k,n?,u?,x?,wide,tall,at` | `x`: it pushes others away, 2 only from above. Entity id, kind, name, size in blocks; `at` is x, y, z, yaw, pitch; the yaw is its head's, if it has one. `u`: the Roblox user, if it's one |
| `look` `e,l` | What's special about how it looks now; anything not named is as usual. `h` can't be seen, `n` own name, or how its team writes it, `y` the colours in that, `m` what's under it: `[score,what it counts]`, `q` who sees it: `[1 nobody 2 only the team 3 only others,team]`, `v` shown from afar, `p` 1 sneaks 2 sleeps 3 swims 4 sits 5 glides, `b` baby, `s` how many times its usual size, `c` wool or collar colour, `z` shorn (a snow golem: without its pumpkin), `a` about to attack, `k` which kind of its sort: words like Minecraft's own names, `["warm"]` for a cow, `["desert","farmer","gold"]` for a villager, `["steve","wide"]` for a player, `o` what it rides and where on it: `[entity,x,y,z]`, its feet from the other's when that faces +z; riders get no `move` of their own while that goes, `f` burns, `g` glows, `x` colours of what drifts around it, `u` which hand is busy, with a bow, a shield or food: 1 right 2 left, `r` how far what's in a frame is turned, 0 to 7, `i` the item it is: `[name,block,map?]`, `w` what it holds and wears: `{main_hand,off_hand,helmet,...}`, each `[name,block]` |
| `act` `e,a` | It swung its arm (1), got hurt (2), died (3), was hit where it hurts (4) or by something enchanted (5) |
| `sound` `w,n,at,v,r` | Minecraft's name for a sound, where, how loud, how high |
| `puff` `w,at,n,c,o?,s?,d?,b?,i?` | Particles, by Minecraft's name `n`: `c` of them, up to `o` (x, y, z) away from there, flying apart at up to `s` blocks per 1/20 s. If `c` is 0 it's one, and `o` is which way it goes. `d` colour, `b` the block or `i` the item it's a piece of |
| `burst` `w,at,l` | A firework goes off: `[shape 0-4,[colours],[colours they fade to],trail,twinkle]` each |
| `lid` `w,at,n` | So many people are looking into the chest or shulker box there; 0 closes it |
| `slide` `w,at,d,out?` | The piston there pushes (`out`) or pulls towards direction `d` (0 down, 1 up, 2 north, 3 south, 4 west, 5 east). The blocks themselves follow as `block` |
| `crack` `w,e,at,n` | Entity `e` is breaking that block: 0 to 9, or -1 for not any more |
| `move` `e,at` and `despawn` `e` | |
| `world` `p,w,e,mode` | Which world the player is in, their own entity id, game mode. Forget everything from before |
| `teleport` `p,id,at` | Put the player here, then confirm |
| `ride` `p,e,k,seat,wide,tall,at,by?,...` | The player sits on entity `e`, or without `e` on nothing any more. `seat`: their feet from its, when it faces +z. `by`: how they steer it (`boat`, `horse`, `camel`, `pig`, `strider`, `nautilus`, `ghast`); without it, it goes by itself. For animals also `speed`, `jump` and `step`, `boost` `[how often spurred on,ticks]`, `sits` (a camel lying down), `cold` (a strider out of lava), `health` and the `most` it can have. `bag`: it has a window of its own. `at` counts when they start steering |
| `vehicle` `p,id,at` | The server put what they steer here. Confirm it like a `teleport` |
| `time` `p,time` | Time of day, 0 to 23999. Keep your own clock going from there |
| `push` `p,v,more?` | New velocity, blocks per 1/20 s. `more`: on top of what they have |
| `health` `p,health,food` | |
| `body` `p,...` | How they're doing, leaving out what's as usual: `most` health they can have (20), `extra` on top of it, `armor`, `air` left and how `cold` they are (0 to 1), `how` they suffer (`poison`, `wither`, `frozen`), `sick` with hunger, which `team` they're in, `swift` how many full hits a second (4), how far they reach: `hits` for entities (3), `digs` for blocks (4.5), `fire` 1 while they burn |
| `cool` `p,i,ticks` | Items called `i` can't be used for so long |
| `effects` `p,l` | What they're under, each `[name,level,seconds or -1,1 if it's bad]` |
| `bosses` `p,l,sky?` | Boss bars, each `[text,colours or 0,how full,colour,notches]`. `sky`: 1 darkens it, 2 brings fog |
| `side` `p,title?,s,rows` | The scoreboard at the side; nothing in it if there's none. Rows are `[text,colours or 0,score]`, a score is a number or a text |
| `list` `p,head,hs,foot,fs,rows,of` | Who's playing: `[name,colours or 0,connection 0-5,1 if a spectator,score?]`, the text above and below, and how many there are |
| `feats` `p,l` | Advancements: `[group,title,what to do,[item,block],0 task 1 goal 2 challenge,how many done,of how many]` |
| `toast` `p,title,kind,i` | They've just done one |
| `items` `p,w,set,all?` | What's in the slots that changed: `[slot,name,count,block,uses,more?]`, or `[slot]` for empty. `w` is the window that was open. `block` is 0 if it isn't one, `uses` is what the use button does with it, added up: 1 it's held down, 2 it does something by itself, 4 it does something to blocks, 8 only for who's hungry. `more`: `n` own name, `l` lines under it, `e` enchantments, `d` % it has left, `m` how many stack if not 64, `u` how many ticks a crossbow takes to load, `z` 1 if it is loaded. `all`: forget everything from before |
| `window` `p,id,kind,size,title?,menu?` | Opens; only `id` 0 means it closed. `title` is only sent if it isn't Minecraft's own. `mount`: what an animal wears (saddle, armour), then its bags. `menu`: made by a plugin, so its items are buttons |
| `progress` `p,id,values` | Ten numbers of the open window, such as a furnace's fire and cooking time. A beacon's: its levels, then the two powers as in the input |
| `choices` `p,id,kind,list` | What to pick from. `merchant`: `[[price],[second price] or [],[result],sold out]`. `stonecutter`: items. `loom`: names of patterns. `enchantment`: `[level it needs,one it will be,how strong]` three times |
| `book` `p,id,page,of,text,title?,by?` | A page to read, on a lectern or (`id` 0) in the hand. Without `of` there's nothing in it |
| `write` `p,at:[x,y,z,front],text` | They may write on that sign. `text`: its four lines now |
| `draft` `p,pages` | They opened a book to write in |
| `recipes` `r:{id:recipe}` | Once each, before they're first used. `o` what it makes: `[name,count,block]`. `n` what it takes: `[how many,name,or name,...]`. `c` kind, `s` 1 if it fits without a workbench |
| `known` `p,add,remove,all?` | Recipes the player has learnt and forgotten, by id |
| `note` `p,text` | Something to tell the player |
| `able` `p,creative,may,flying,speed` | Whether they're in creative mode, may fly, are flying, and how fast |
| `pace` `p,speed,jump_boost?,levitation?,slow_falling?,glider?,rockets?` | How fast they walk (0.1 is usual), effects that change how they move, from 1, whether they wear something to glide with, and how many rockets pull them. Also `dolphins_grace`, `boots` (powder snow holds them), `hot` (lava flows fast), `using` (how fast what they use lets them walk) and any of Minecraft's attributes for moving that isn't as usual, by its name |
| `spin` `p,strength` | A trident with Riptide throws them where they look |
| `glide` `p,n,on?` | Whether they glide, when the server sees it differently. Without `on` they don't, unless they've spread their wings again since time `n` |
| `xp` `p,level,part` | |
| `stock` `i,s` | Every item for creative players, in parts: `[number,name,block]`, and `states` that weren't sent before |
| `phrases` `list,typed` | `typed`: whether the chat bridge is on |
| `chat` `p,from,e,text` | Someone (entity `e`) on Minecraft typed this |
| `said` `p,from,e,k` | Someone (entity `e`) said phrase `k`, from 1 |
| `system` `p,text` | A line from the server for the chat |
| `bar` `p,text`, `title` `p,title,sub,ticks` | The line above the hotbar, and big text for a while |
| `commands` `p,list` | The commands they may use, without those that talk to others |
| `held` `p,slot` | The hotbar slot in hand, from last time |
| `dig` `p,ticks` | How long the block takes to break |
| `left` `p,reason` | |

Colours within a text come next to it, because Roblox's filter has to see the letters by themselves: a flat list of
how many letters, their colour or -1, and 1 bold + 2 italic + 4 underlined + 8 struck through.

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
| `wrote` `ok` | Whether what they wrote on a sign or in a book passed Roblox's filter |
| `word` `[number,text]` | A text that has passed Roblox's text filter |

`stock` only goes to creative players. `puff`, `lid`, `slide`, `burst` and `crack` go to those near enough to see them. `sound` goes to those near enough to hear it, as `[name,at,v,r]`, and `act`
is `[e,a]`.

Names, titles, books, lines under an item, server messages and kick messages can be written by players, so Roblox's rules say they
must be filtered first. In those places the events carry a number, and the `word` for it follows.
