#!/usr/bin/env python3
"""scripts/textures.py [--mobs mobs.json] <minecraft> [pack ...]: gives the Roblox game textures and block shapes.

<minecraft> is your own copy of the game: the client .jar (.minecraft/versions/26.3/26.3.jar), or a folder
with assets/minecraft in it. Each pack after it (a .zip or folder) replaces what it changes, like in Minecraft.
With --mobs, mobs get their shapes too: scripts/Mobs.java writes that file.
Writes roblox/assets, which git ignores: those files belong to whoever made them, so they're for your own
private testing and must not be published or committed. Without them the game draws plain colours.
Needs Python 3 with Pillow (pip install pillow).
"""
import base64, io, json, os, re, shutil, sys, zipfile, zlib
from PIL import Image

DIRS = ("down", "up", "north", "south", "west", "east")  # numbered as in docs/protocol.md
PART = 180_000  # Studio can't open scripts of 200,000 characters or more


def read(source):
    """Every file under assets/minecraft in a folder, .zip or .jar, by its path from there."""
    wanted = ("blockstates/", "models/", "items/", "textures/block/", "textures/item/", "textures/entity/")
    files = {}
    if os.path.isdir(source):
        root = os.path.join(source, "assets", "minecraft")
        for folder, _, names in os.walk(root):
            for name in names:
                path = os.path.join(folder, name)
                short = os.path.relpath(path, root).replace(os.sep, "/")
                if short.startswith(wanted):
                    with open(path, "rb") as f:
                        files[short] = f.read()
    else:
        with zipfile.ZipFile(source) as z:
            for name in z.namelist():
                if name.startswith("assets/minecraft/") and name[17:].startswith(wanted) and not name.endswith("/"):
                    files[name[17:]] = z.read(name)
    if not files:
        sys.exit(f"{source} has no assets/minecraft in it")
    return files


def short(name):
    return name.removeprefix("minecraft:")


class Builder:
    def __init__(self, files):
        self.files = files
        self.raw = {}  # model name -> (textures, elements, the oldest parent's name)
        self.textures, self.models, self.numbers = {}, [], {}

    def json(self, path):
        return json.loads(self.files[path].decode("utf-8-sig"))

    def model(self, name):
        """A model with everything it takes from its parents."""
        name = short(name)
        if name in self.raw:
            return self.raw[name]
        path = f"models/{name}.json"
        if path not in self.files:
            return {}, None, name  # built into the game, like item/generated
        m = self.json(path)
        textures, elements, root = self.model(m["parent"]) if "parent" in m else ({}, None, name)
        own = {k: v["sprite"] if isinstance(v, dict) else v for k, v in m.get("textures", {}).items()}
        self.raw[name] = ({**textures, **own}, m.get("elements", elements), root)
        return self.raw[name]

    def texture(self, name, textures):
        for _ in range(20):
            if not name or not name.startswith("#"):
                break
            name = textures.get(name[1:])
        if not name:
            return None
        name = short(name)
        if name not in self.textures:
            self.textures[name] = self.pixels(name)
        return name if self.textures[name] else None

    def pixels(self, name):
        """[width, height, kind, colours, base64 of the colours and then a number per pixel, length].
        If there's a length, those bytes are compressed (raw deflate) and that's how many there are.
        Kind: 0 no holes, 1 holes, 2 see-through. Up to 16 colours takes half a byte per pixel."""
        data = self.files.get(f"textures/{name}.png")
        if data is None:
            return None
        image = Image.open(io.BytesIO(data)).convert("RGBA")
        w, h = image.size
        if f"textures/{name}.png.mcmeta" in self.files and h > w:
            image, h = image.crop((0, 0, w, w)), w  # animated: the first picture
        if max(w, h) > 128 and not name.startswith("entity/"):
            image = image.resize((min(w, 128), min(h, 128)), Image.NEAREST)
            w, h = image.size
        def every(i):
            raw = i.tobytes()
            return [(0, 0, 0, 0) if raw[n + 3] < 5 else tuple(raw[n:n + 4]) for n in range(0, len(raw), 4)]
        found = every(image)
        if len(set(found)) > 256:
            found = every(image.quantize(255, Image.Quantize.FASTOCTREE).convert("RGBA"))
        colours = sorted(set(found))
        number = {c: i for i, c in enumerate(colours)}
        alphas = {c[3] for c in colours}
        kind = 2 if any(25 < a < 230 for a in alphas) else 1 if min(alphas) < 230 else 0
        out = bytearray(b for c in colours for b in c)
        if len(colours) <= 16:
            indices = [number[p] for p in found] + [0] * (len(found) % 2)
            out += bytes(a * 16 + b for a, b in zip(indices[::2], indices[1::2]))
        else:
            out += bytes(number[p] for p in found)
        squeeze = zlib.compressobj(9, zlib.DEFLATED, -15)
        small = squeeze.compress(bytes(out)) + squeeze.flush()
        if len(small) < len(out) * 0.8:
            return [w, h, kind, len(colours), base64.b64encode(small).decode(), len(out)]
        return [w, h, kind, len(colours), base64.b64encode(bytes(out)).decode()]

    def mobs(self, path):
        """The shapes from scripts/Mobs.java, and every texture they can have: names there have gaps like {1:red}."""
        with open(path, encoding="utf-8") as f:
            found = json.load(f)
        wanted = {t.split("|")[0] for kind in found["kinds"].values() for part in kind["s"] for t in part[2]}
        wanted |= {"entity/equipment/%s/{1}" % d for d in ("humanoid", "humanoid_baby", "humanoid_leggings", "horse_body", "llama_body", "nautilus_body", "wolf_body")}
        wanted.add("entity/equipment/{1}_saddle/saddle")
        wanted.add("entity/equipment/wings/elytra")
        shapes = [re.compile("textures/(" + "".join(".*" if p.startswith("{") else re.escape(p) for p in re.split(r"(\{[^}]*\})", w)) + r")\.png$") for w in wanted]
        for file in sorted(self.files):
            for s in shapes:
                if m := s.match(file):
                    self.texture(m[1], {})
                    break
        return found

    def shape(self, name):
        """The number of a model in self.models: {p: its particle texture, e: its boxes}. A box is
        [x0,y0,z0,x1,y1,z1, faces, turn?]; a face [direction, texture, u0,v0,u1,v1, turned, hidden by, tint]."""
        name = short(name)
        if name in self.numbers:
            return self.numbers[name]
        textures, elements, _ = self.model(name)
        boxes = []
        for e in elements or []:
            x0, y0, z0 = e["from"]
            x1, y1, z1 = e["to"]
            usual = {  # what Minecraft uses when a face has no uv
                "down": [x0, 16 - z1, x1, 16 - z0], "up": [x0, z0, x1, z1],
                "north": [16 - x1, 16 - y1, 16 - x0, 16 - y0], "south": [x0, 16 - y1, x1, 16 - y0],
                "west": [z0, 16 - y1, z1, 16 - y0], "east": [16 - z1, 16 - y1, 16 - z0, 16 - y0],
            }
            faces = []
            for d, f in e["faces"].items():
                texture = self.texture(f["texture"] if f["texture"].startswith("#") else "#" + f["texture"], textures)
                if texture is None:
                    continue
                hidden = f.get("cullface")
                hidden = {"bottom": "down", "top": "up"}.get(hidden, hidden)
                faces.append([DIRS.index(d), texture, *f.get("uv", usual[d]), f.get("rotation", 0) // 90,
                              DIRS.index(hidden) if hidden else -1, f.get("tintindex", -1)])
            box = [x0, y0, z0, x1, y1, z1, faces]
            r = e.get("rotation")
            if r:
                turns = [[a, r[a]] for a in "xyz" if r.get(a)] if "axis" not in r else [[r["axis"], r["angle"]]]
                box.append({"o": r["origin"], "t": turns, "s": 1 if r.get("rescale") else 0})
            boxes.append(box)
        self.models.append({"p": self.texture("#particle", textures), "e": boxes})
        self.numbers[name] = len(self.models)  # counted from 1, like Luau
        return self.numbers[name]

    def choices(self, raw):
        """[[model, x turn, y turn, keep the texture straight, weight], ...]"""
        return [[self.shape(m["model"]), m.get("x", 0), m.get("y", 0), 1 if m.get("uvlock") else 0, m.get("weight", 1)]
                for m in (raw if isinstance(raw, list) else [raw])]

    def chest(self, name, like):
        """Minecraft draws chests in code. This is their shape, worked out from how their texture is laid out:
        for a box w wide, h tall and d deep at u, v, its ends are at the top and its sides in a row below."""
        texture = self.texture("entity/chest/" + like, {})
        if texture is None:
            return None
        def box(u, v, x0, y0, z0, x1, y1, z1):
            w, h, d = x1 - x0, y1 - y0, z1 - z0
            places = {"down": (u + d, v, w, d), "up": (u + d + w, v, w, d), "west": (u + d + w, v + d, d, h),
                      "north": (u + 2 * d + w, v + d, w, h), "east": (u, v + d, d, h), "south": (u + d, v + d, w, h)}
            faces = []
            for side, (a, b, c, e) in places.items():  # sides are upside down in the file
                uv = [a / 4, b / 4, (a + c) / 4, (b + e) / 4] if side == "down" else [a / 4, (b + e) / 4, (a + c) / 4, b / 4]
                faces.append([DIRS.index(side), texture, *uv, 0, -1, -1])
            return [x0, y0, z0, x1, y1, z1, faces]
        self.models.append({"p": texture, "e": [box(0, 19, 1, 0, 1, 15, 10, 15), box(0, 0, 1, 9, 1, 15, 14, 15), box(0, 0, 7, 7, 15, 9, 11, 16)]})
        turns = {"south": 0, "west": 90, "north": 180, "east": 270}
        self.numbers["item/" + name] = len(self.models)
        return {"v": [[{"facing": f}, [[len(self.models), 0, y, 0, 1]]] for f, y in turns.items()]}

    def block(self, name):
        if name.endswith("chest"):
            kind = name.removeprefix("waxed_").removesuffix("chest").rstrip("_")
            kind = "_".join(reversed(kind.split("_"))) if "copper" in kind and "_" in kind else kind
            for like in (kind or "normal", {"exposed_copper": "copper_exposed", "weathered_copper": "copper_weathered", "oxidized_copper": "copper_oxidized"}.get(kind, "")):
                if like and (made := self.chest(name, like)):
                    return made
        s = self.json(f"blockstates/{name}.json")
        if "variants" in s:
            return {"v": [[dict(p.split("=") for p in when.split(",") if p), self.choices(m)] for when, m in s["variants"].items()]}

        def tests(when):  # -> a list of ways to match, each {property: [values]}
            if when is None:
                return [{}]
            if "OR" in when:
                return [t for w in when["OR"] for t in tests(w)]
            if "AND" in when:
                ways = [{}]
                for w in when["AND"]:
                    ways = [{**a, **b} for a in ways for b in tests(w)]
                return ways
            return [{k: str(v).lower().split("|") for k, v in when.items()}]
        return {"m": [[tests(part.get("when")), self.choices(part["apply"])] for part in s["multipart"]]}

    def grip(self, name):
        """How it's held: [3 turns, 3 moves in 1/16 block, size], left out if it's the usual way."""
        name = short(name)
        while path := self.files.get(f"models/{name}.json"):
            m = json.loads(path.decode("utf-8-sig"))
            if d := m.get("display", {}).get("thirdperson_righthand"):
                made = [*d.get("rotation", [0, 0, 0]), *d.get("translation", [0, 0, 0]), d.get("scale", [1])[0]]
                return None if made == [0, 0, 0, 0, 3, 1, 0.55] else made
            if "parent" not in m:
                break
            name = short(m["parent"])
        return None

    def item(self, name):
        """{l: [textures on top of each other], t: [tints], h: how it's held} for a flat item, {b: model} for a block."""
        def first(m):
            if not isinstance(m, dict):
                return None
            if m.get("type") in ("minecraft:model", "model"):
                return m
            if m.get("type") in ("minecraft:special", "special"):
                return {"model": m["base"], "tints": []}
            for key in ("fallback", "on_false", "models", "cases", "entries"):
                inside = m.get(key)
                for one in inside if isinstance(inside, list) else [inside]:
                    found = first(one.get("model", one) if isinstance(one, dict) and "type" not in one else one)
                    if found:
                        return found
            return None
        m = first(self.json(f"items/{name}.json").get("model"))
        if not m:
            return None
        textures, elements, _ = self.model(m["model"])
        layers = [t for t in (self.texture(f"#layer{i}", textures) for i in range(5)) if t]
        if layers and not elements:
            grip = self.grip(m["model"])
            tints = [t.get("value", t.get("default", -1)) if isinstance(t.get("value", t.get("default", -1)), int) else -1 for t in m.get("tints", [])]
            return {"l": layers, "t": [t & 0xFFFFFF if t != -1 else -1 for t in tints], **({"h": grip} if grip else {})}
        return {"b": self.shape(m["model"])} if elements or short(m["model"]) in self.numbers and self.models[self.numbers[short(m["model"])] - 1]["e"] else None


def main():
    sources, mobs = sys.argv[1:], None
    if sources[:1] == ["--mobs"]:
        mobs, sources = sources[1], sources[2:]
    if not sources:
        sys.exit(__doc__)
    files = {}
    for source in sources:
        files.update(read(source))
    b = Builder(files)
    names = lambda folder: sorted(f[len(folder) + 1:-5] for f in files if f.startswith(folder + "/") and f.endswith(".json"))
    blocks = {n: b.block(n) for n in names("blockstates")}
    items = {n: i for n in names("items") if (i := b.item(n))}
    b.texture("block/water_still", {}), b.texture("block/lava_still", {})
    shapes = b.mobs(mobs) if mobs else None
    for i in range(10):
        b.texture(f"block/destroy_stage_{i}", {})  # cracks in what's being broken
    data = json.dumps({**({"mobs": shapes} if shapes else {}), "textures": {k: v for k, v in b.textures.items() if v}, "models": b.models, "blocks": blocks, "items": items}, separators=(",", ":"))
    data = data.replace(".0,", ",").replace(".0]", "]")

    out = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "roblox", "assets")
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(out)
    parts = [data[i:i + PART] for i in range(0, len(data), PART)]
    for i, part in enumerate(parts, 1):
        with open(os.path.join(out, f"Part{i}.luau"), "w", encoding="utf-8", newline="\n") as f:
            f.write(f"return [==[{part}]==]\n")
    with open(os.path.join(out, "init.luau"), "w", encoding="utf-8", newline="\n") as f:
        f.write("-- Made by scripts/textures.py. Not ours: private testing only, never publish or commit it.\n"
                f"local parts = {{}}\nfor i = 1, {len(parts)} do\n\tparts[i] = require(script:WaitForChild(\"Part\" .. i)) :: any\nend\nreturn table.concat(parts)\n")
    print(f"{len(blocks)} blocks, {len(items)} items, {len(b.models)} shapes and {len(b.textures)} textures: {len(data) // 1024} KB in roblox/assets")


main()
