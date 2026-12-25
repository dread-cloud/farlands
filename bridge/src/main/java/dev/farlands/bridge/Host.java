package dev.farlands.bridge;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import java.util.Arrays;
import java.util.BitSet;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.Supplier;

/**
 * One running Roblox server and everything it has been told. Chunks and entities are shared: when
 * several of its players see the same one, it is sent once. All state is guarded by this object's lock.
 */
public final class Host {
    public record ChunkKey(String world, int x, int z) {
    }

    /** Where an entity is, in blocks and degrees. */
    public record Spot(double x, double y, double z, float yaw, float pitch) {
    }

    private static final class Chunk {
        final Set<String> viewers = new HashSet<>();
        int minSection;
        int[][] sections = {};
    }

    private static final class Entity {
        final Map<String, Spot> viewers = new LinkedHashMap<>(); // the first viewer's updates are the ones sent
        String look = "";
    }

    private static final class Slot {
        PlayerLink link; // null once ended
        long attempt;
    }

    private static final long SAME_SOUND_NANOS = 150_000_000;
    private static final int MOST_SOUNDS = 40; // in that time

    public final String id;
    private final PlayerLink.BlockCatalog catalog;
    private final Outbox outbox = new Outbox();
    private final Map<ChunkKey, Chunk> chunks = new HashMap<>();
    private final Map<Integer, Entity> entities = new HashMap<>();
    private final Map<String, Slot> slots = new HashMap<>();
    private final BitSet described = new BitSet();
    private final Map<Integer, String> recipes = new HashMap<>();
    private final Set<String> had = new HashSet<>();
    private final Map<String, Long> heard = new LinkedHashMap<>();
    private long lastBatch = -1;
    private long acked;
    volatile long lastSeenNanos = System.nanoTime();

    Host(String id, PlayerLink.BlockCatalog catalog) {
        this.id = id;
        this.catalog = catalog;
    }

    // ---- from Roblox ----

    /** Applies one batch. A batch number seen before (a retry) is confirmed again but not replayed. */
    synchronized void apply(Gateway.Batch batch, PlayerLink.Connector connector, int maxPlayers) {
        lastSeenNanos = System.nanoTime();
        acked = Math.max(acked, batch.ack());
        outbox.ack(batch.ack());
        if (batch.number() <= lastBatch) return;
        lastBatch = batch.number();

        Set<String> present = new HashSet<>();
        for (Gateway.PlayerBatch p : batch.players()) {
            String id = Long.toString(p.who().userId());
            present.add(id);
            Slot slot = slots.get(id);
            if (slot == null || slot.link == null && p.attempt() > slot.attempt) {
                if (slot == null && slots.size() >= maxPlayers) {
                    left(id, "This server is full.");
                    continue;
                }
                slot = new Slot();
                slot.attempt = p.attempt();
                slots.put(id, slot);
                slot.link = connector.connect(this, p.who());
            } else if (slot.link != null && !p.inputs().isEmpty()) {
                slot.link.input(p.inputs());
            }
        }
        for (Iterator<Map.Entry<String, Slot>> it = slots.entrySet().iterator(); it.hasNext(); ) {
            Map.Entry<String, Slot> e = it.next();
            if (present.contains(e.getKey())) continue;
            it.remove();
            forget(e.getKey());
            if (e.getValue().link != null) e.getValue().link.close("Left the game");
        }
    }

    synchronized String respond(int maxChars) {
        StringBuilder out = new StringBuilder("{\"version\":").append(Gateway.VERSION).append(',');
        outbox.write(out, acked, maxChars);
        return out.append('}').toString();
    }

    synchronized void closeAll(String reason) {
        for (Slot s : slots.values()) if (s.link != null) s.link.close(reason);
        slots.clear();
    }

    synchronized int players() {
        return (int) slots.values().stream().filter(s -> s.link != null).count();
    }

    // ---- from Minecraft ----

    /** Something only one player needs. With {@code latest}, it replaces the last unconfirmed one of its kind. */
    public synchronized void tell(String player, String type, JsonObject event, boolean latest) {
        event.addProperty("t", type);
        event.addProperty("p", player);
        outbox.add(latest ? List.of(type, player) : null, event.toString());
    }

    /**
     * What a player has learnt to make, and what they no longer can. The recipes themselves are sent once per Roblox
     * server; the player only gets their numbers. With {@code all}, forget what they knew before.
     */
    public synchronized void recipes(String player, Map<Integer, String> learnt, List<Integer> forgotten, boolean all) {
        StringBuilder fresh = null;
        JsonArray add = new JsonArray(), remove = new JsonArray();
        for (Map.Entry<Integer, String> r : learnt.entrySet()) {
            add.add(r.getKey());
            if (r.getValue().equals(recipes.put(r.getKey(), r.getValue()))) continue;
            fresh = fresh == null ? new StringBuilder("{\"t\":\"recipes\",\"r\":{") : fresh.append(',');
            fresh.append('"').append(r.getKey()).append("\":").append(r.getValue());
        }
        if (fresh != null) outbox.add(null, fresh.append("}}").toString());
        forgotten.forEach(remove::add);
        JsonObject e = new JsonObject();
        e.add("add", add);
        e.add("remove", remove);
        if (all) e.addProperty("all", true);
        tell(player, "known", e, false);
    }

    /** The player's Minecraft connection is over. They stay out until Roblox asks again. */
    public synchronized void ended(String player, PlayerLink link, String reason) {
        Slot slot = slots.get(player);
        if (slot == null || slot.link != link) return;
        slot.link = null;
        forget(player);
        left(player, reason);
    }

    private void left(String player, String reason) {
        JsonObject e = new JsonObject();
        e.addProperty("reason", reason);
        tell(player, "left", e, true);
    }

    /**
     * True if this Roblox server already has the chunk through another player, who keeps it up to date. Then this
     * player is added to it and there's no need to unpack their copy: a crowd in one place costs one chunk, not fifty.
     */
    public synchronized boolean shares(String player, ChunkKey key) {
        Chunk c = chunks.get(key);
        return c != null && c.viewers.add(player); // already a viewer: the server is sending it again for a reason
    }

    /** @param sections block states per section from {@code minSection} up; null means all air */
    public synchronized void chunk(String player, ChunkKey key, int minSection, int[][] sections) {
        Chunk c = chunks.computeIfAbsent(key, k -> new Chunk());
        boolean first = c.viewers.isEmpty();
        c.viewers.add(player);
        if (!first && c.minSection == minSection && Arrays.deepEquals(c.sections, sections)) return;
        c.minSection = minSection;
        c.sections = sections;
        StringBuilder out = new StringBuilder("{\"t\":\"chunk\",\"w\":").append(quote(key.world()))
                .append(",\"x\":").append(key.x()).append(",\"z\":").append(key.z())
                .append(",\"f\":").append(minSection + floor(sections)).append(",\"s\":[");
        boolean any = false;
        for (int i = 0; i < sections.length; i++) {
            if (sections[i] == null) continue;
            describe(sections[i]);
            if (any) out.append(',');
            Sections.append(out, minSection + i, sections[i]);
            any = true;
        }
        outbox.add(key, out.append("]}").toString());
    }

    /** The section with the lowest ground open to the sky. Below it is only caves: Roblox sends those to players who go there. */
    private int floor(int[][] sections) {
        boolean[] covered = new boolean[256];
        int left = 256, lowest = 0;
        for (int i = sections.length - 1; i >= 0; i--) {
            if (sections[i] == null) continue;
            lowest = i;
            for (int at = Sections.SIZE - 1; at >= 0; at--) {
                if (covered[at & 255] || !catalog.hides(sections[i][at])) continue;
                covered[at & 255] = true;
                if (--left == 0) return i;
            }
        }
        return lowest;
    }

    public synchronized void unload(String player, ChunkKey key) {
        Chunk c = chunks.get(key);
        if (c == null || !c.viewers.remove(player) || !c.viewers.isEmpty()) return;
        chunks.remove(key);
        outbox.add(key, "{\"t\":\"unload\",\"w\":" + quote(key.world()) + ",\"x\":" + key.x() + ",\"z\":" + key.z() + "}");
    }

    public synchronized void block(String world, int x, int y, int z, int state) {
        Chunk c = chunks.get(new ChunkKey(world, x >> 4, z >> 4));
        if (c == null) return;
        int i = (y >> 4) - c.minSection;
        if (i < 0 || i >= c.sections.length) return;
        if (c.sections[i] == null) c.sections[i] = new int[Sections.SIZE];
        int at = Sections.index(x, y, z);
        if (c.sections[i][at] == state) return; // another player's connection already said so
        c.sections[i][at] = state;
        describe(state);
        outbox.add(null, "{\"t\":\"block\",\"w\":" + quote(world) + ",\"b\":[" + x + "," + y + "," + z + "," + state + "]}");
    }

    /**
     * @param user the Roblox user id, if it's one of ours; otherwise 0
     * @param pushes 1 if it pushes others out of its place, 2 if it only does so from above, otherwise 0
     */
    public synchronized void spawn(String player, String world, int entity, String type, String name, long user, int pushes, float width, float height, Spot at) {
        Entity e = entities.computeIfAbsent(entity, k -> new Entity());
        boolean first = e.viewers.isEmpty();
        e.viewers.put(player, at);
        if (!first) return;
        JsonObject o = spot(at);
        o.addProperty("t", "spawn");
        o.addProperty("w", world);
        o.addProperty("e", entity);
        o.addProperty("k", type);
        if (name != null) o.addProperty("n", name);
        if (user != 0) o.addProperty("u", user);
        if (pushes != 0) o.addProperty("x", pushes);
        o.addProperty("wide", width);
        o.addProperty("tall", height);
        outbox.add(null, o.toString());
    }

    public synchronized void move(String player, int entity, Spot at) {
        Entity e = entities.get(entity);
        if (e == null || e.viewers.replace(player, at) == null) return;
        if (!e.viewers.keySet().iterator().next().equals(player)) return;
        JsonObject o = spot(at);
        o.addProperty("t", "move");
        o.addProperty("e", entity);
        outbox.add("move" + entity, o.toString());
    }

    /** Everything about how an entity looks, besides what kind it is: its size, colour, name, what it holds and wears. */
    public synchronized void look(String player, int entity, JsonObject look) {
        Entity e = entities.get(entity);
        if (e == null || !player.equals(e.viewers.isEmpty() ? null : e.viewers.keySet().iterator().next())) return;
        String json = look.toString();
        if (json.equals(e.look)) return;
        e.look = json;
        outbox.add("look" + entity, "{\"t\":\"look\",\"e\":" + entity + ",\"l\":" + json + "}");
    }

    /** An entity did something to be seen: 1 swung its arm, 2 got hurt, 3 died. */
    public synchronized void act(String player, int entity, int what) {
        Entity e = entities.get(entity);
        if (e == null || !player.equals(e.viewers.isEmpty() ? null : e.viewers.keySet().iterator().next())) return;
        outbox.add("act" + what + "," + entity, "{\"t\":\"act\",\"e\":" + entity + ",\"a\":" + what + "}");
    }

    /**
     * A sound somewhere. Every player near it is told by Minecraft; {@code key} is the same for all of them, so
     * the Roblox server is told once.
     */
    public synchronized void sound(String key, String world, String name, double x, double y, double z, float volume, float pitch) {
        long now = System.nanoTime();
        heard.values().removeIf(t -> now - t > SAME_SOUND_NANOS);
        if (heard.putIfAbsent(key, now) != null || heard.size() > MOST_SOUNDS) return;
        outbox.add(null, "{\"t\":\"sound\",\"w\":" + quote(world) + ",\"n\":" + quote(name) + ",\"at\":[" + Math.round(x * 10) / 10.0 + "," + Math.round(y * 10) / 10.0 + "," + Math.round(z * 10) / 10.0
                + "],\"v\":" + Math.round(volume * 100) / 100.0 + ",\"r\":" + Math.round(pitch * 100) / 100.0 + "}");
    }

    /** Things every Roblox server needs one time, such as the list of all items. */
    public synchronized void once(String what, Supplier<List<JsonObject>> events) {
        if (!had.add(what)) return;
        for (JsonObject e : events.get()) {
            e.addProperty("t", what);
            outbox.add(null, e.toString());
        }
    }

    public synchronized void despawn(String player, int entity) {
        Entity e = entities.get(entity);
        if (e == null || e.viewers.remove(player) == null || !e.viewers.isEmpty()) return;
        entities.remove(entity);
        outbox.add(null, "{\"t\":\"despawn\",\"e\":" + entity + "}");
    }

    /** Drops everything only this player could see (they left, or changed world). */
    public synchronized void forget(String player) {
        for (ChunkKey key : List.copyOf(chunks.keySet())) unload(player, key);
        for (Integer entity : List.copyOf(entities.keySet())) despawn(player, entity);
    }

    /** Makes sure Roblox knows what a block looks like before it is mentioned in another event. */
    public synchronized void describe(int state) {
        describe(new int[]{state});
    }

    /** Each block state is described once per Roblox server, before the first event that uses it. */
    private void describe(int[] states) {
        StringBuilder out = null;
        int last = -1;
        for (int s : states) {
            if (s == last || described.get(s)) continue;
            last = s;
            described.set(s);
            out = out == null ? new StringBuilder("{\"t\":\"states\",\"s\":{") : out.append(',');
            out.append('"').append(s).append("\":").append(catalog.describe(s));
        }
        if (out != null) outbox.add(null, out.append("}}").toString());
    }

    private static JsonObject spot(Spot s) {
        JsonObject o = new JsonObject();
        JsonArray a = new JsonArray();
        for (double v : new double[]{s.x(), s.y(), s.z(), s.yaw(), s.pitch()}) a.add(Math.round(v * 1000) / 1000.0);
        o.add("at", a);
        return o;
    }

    private static String quote(String s) {
        return new com.google.gson.JsonPrimitive(s).toString();
    }
}
