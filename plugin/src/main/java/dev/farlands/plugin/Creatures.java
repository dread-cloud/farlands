package dev.farlands.plugin;

import org.geysermc.mcprotocollib.protocol.data.game.entity.object.Direction;
import org.geysermc.mcprotocollib.protocol.data.game.level.particle.ColorParticleData;
import org.geysermc.mcprotocollib.protocol.data.game.level.particle.Particle;
import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import dev.farlands.bridge.Host;
import dev.farlands.bridge.RobloxIdentity;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Optional;
import java.util.OptionalInt;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.Consumer;
import net.kyori.adventure.key.Key;
import net.kyori.adventure.text.Component;
import org.cloudburstmc.math.vector.Vector3d;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.Animation;
import org.geysermc.mcprotocollib.network.packet.Packet;
import org.geysermc.mcprotocollib.protocol.data.game.PlayerListEntry;
import org.geysermc.mcprotocollib.protocol.data.game.entity.EntityEvent;
import org.geysermc.mcprotocollib.protocol.data.game.entity.attribute.Attribute;
import org.geysermc.mcprotocollib.protocol.data.game.entity.attribute.AttributeModifier;
import org.geysermc.mcprotocollib.protocol.data.game.entity.attribute.AttributeType;
import org.geysermc.mcprotocollib.protocol.data.game.entity.metadata.EntityMetadata;
import org.geysermc.mcprotocollib.protocol.data.game.entity.metadata.Equipment;
import org.geysermc.mcprotocollib.protocol.data.game.entity.metadata.Pose;
import org.geysermc.mcprotocollib.protocol.data.game.entity.object.FallingBlockData;
import org.geysermc.mcprotocollib.protocol.data.game.item.ItemStack;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.DataComponentTypes;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundPlayerInfoUpdatePacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.entity.*;

/** The players, mobs and things one player can see: where they are and what they look like. Session thread only. */
final class Creatures {
    private static final class Seen {
        final String type;
        volatile Host.Spot at;
        final JsonObject look = new JsonObject();
        final JsonObject wears = new JsonObject();
        double scale = 1;
        boolean baby;
        int size = 1;
        int[] riders = {};
        final Map<String, Object> known = new HashMap<>(); // for Kinds
        final boolean headed;
        double speed, jump, step, fly; // only for what can be steered
        int[] boost; // how often it was spurred on, and for how many ticks the last time
        boolean sits, cold, still;
        String owner = ""; // what scoreboards know it by
        Component called; // the name it was given
        float health;
        double most;
        JsonArray stars; // what a rocket turns into

        Seen(String type, Host.Spot at, boolean headed) {
            this.headed = headed;
            this.type = type;
            this.at = at;
            if (headed) most = ServerBlocks.usual(type, org.bukkit.attribute.Attribute.MAX_HEALTH);
            if (Mount.steering(type) == null || !headed) return;
            speed = ServerBlocks.usual(type, org.bukkit.attribute.Attribute.MOVEMENT_SPEED);
            jump = ServerBlocks.usual(type, org.bukkit.attribute.Attribute.JUMP_STRENGTH);
            step = ServerBlocks.usual(type, org.bukkit.attribute.Attribute.STEP_HEIGHT);
            fly = ServerBlocks.usual(type, org.bukkit.attribute.Attribute.FLYING_SPEED);
        }
    }

    /**
     * What the player themselves sits on.
     *
     * @param by how they steer it, if they do
     * @param needs what they have to hold for that, or null
     * @param tell what the game has to know about it
     */
    record Mount(int entity, Seen on, String by, String needs, JsonObject tell) {
        Host.Spot at() {
            return on.at;
        }

        /** The rules a kind follows when it's steered, or null if it never is. */
        static String steering(String type) {
            if (type.endsWith("_boat") || type.endsWith("_raft")) return "boat";
            return switch (type) {
                case "horse", "donkey", "mule", "skeleton_horse", "zombie_horse" -> "horse";
                case "camel", "camel_husk" -> "camel";
                case "nautilus", "zombie_nautilus" -> "nautilus";
                case "pig", "strider" -> type;
                case "happy_ghast" -> "ghast";
                default -> null;
            };
        }
    }

    private final ServerBlocks blocks;
    private final Host host;
    private final String id;
    private final Map<Integer, Seen> seen = new HashMap<>();
    private final Map<UUID, String> names = new HashMap<>();
    /** Told when what they ride, or something about it, may have changed. */
    private final Runnable riding;
    /** Told when the server puts what they steer somewhere else. */
    private final Consumer<Host.Spot> corrected;
    /** The rockets that pull them along. */
    private final Set<Integer> rockets = ConcurrentHashMap.newKeySet();
    /** What they're on, or null. Read from other threads too. */
    volatile Mount mount;
    private int me;
    private String world = "";

    private static final double FRAME_BACK = 0.5 - 1 / 32.0; // from the middle of its block to the middle of a frame

    private final Screen screen;
    private final Happenings happenings;

    Creatures(ServerBlocks blocks, Host host, String id, Runnable riding, Consumer<Host.Spot> corrected, Screen screen, Happenings happenings) {
        this.happenings = happenings;
        this.screen = screen;
        this.blocks = blocks;
        this.host = host;
        this.id = id;
        this.riding = riding;
        this.corrected = corrected;
    }

    void entered(String world, int me) {
        this.world = world;
        this.me = me;
        seen.clear();
        rockets.clear();
        mount = null;
    }

    private int pushes(String type) {
        if (type.endsWith("_boat") || type.endsWith("_raft")) return 2;
        return blocks.alive(type) && !Set.of("armor_stand", "bat", "parrot", "shulker", "ender_dragon", "mannequin").contains(type) ? 1 : 0;
    }

    /** How many rockets pull them along right now. */
    int rockets() {
        return rockets.size();
    }

    /** Where one of them is, or null. */
    Host.Spot at(int entity) {
        Seen s = seen.get(entity);
        return s == null ? null : s.at;
    }

    /** @return whether the packet was for us */
    boolean receive(Packet packet) {
        switch (packet) {
            case ClientboundMoveEntityPosPacket p -> {
                // 26.3 sends several ticks of movement at once as steps, each from the one before (as Geyser reads them).
                if (p.getSteps() == null) moved(p.getEntityId(), p.getMoveX(), p.getMoveY(), p.getMoveZ(), null, null);
                else for (var step : p.getSteps()) moved(p.getEntityId(), step.moveX(), step.moveY(), step.moveZ(), null, null);
            }
            case ClientboundMoveEntityPosRotPacket p -> {
                if (p.getSteps() == null) moved(p.getEntityId(), p.getMoveX(), p.getMoveY(), p.getMoveZ(), p.getYaw(), p.getPitch());
                else for (var step : p.getSteps()) moved(p.getEntityId(), step.moveX(), step.moveY(), step.moveZ(), p.getYaw(), p.getPitch());
            }
            case ClientboundMoveEntityRotPacket p -> moved(p.getEntityId(), 0, 0, 0, p.getYaw(), p.getPitch());
            case ClientboundRotateHeadPacket p -> {
                Seen s = seen.get(p.getEntityId());
                if (s != null) move(p.getEntityId(), s, new Host.Spot(s.at.x(), s.at.y(), s.at.z(), p.getHeadYaw(), s.at.pitch()));
            }
            case ClientboundEntityPositionSyncPacket p -> {
                Vector3d at = p.getEndPosition() != null ? p.getEndPosition()
                        : p.getSteps() != null && !p.getSteps().isEmpty() ? p.getSteps().getLast().position() : null;
                if (at != null) placed(p.getId(), at, p.getYRot(), p.getXRot());
            }
            case ClientboundTeleportEntityPacket p -> {
                if (!p.getRelatives().isEmpty()) return true;
                placed(p.getId(), p.getPosition(), p.getYRot(), p.getXRot());
                if (mounted(p.getId())) corrected.accept(new Host.Spot(p.getPosition().getX(), p.getPosition().getY(), p.getPosition().getZ(), p.getYRot(), p.getXRot()));
            }
            case ClientboundMoveVehiclePacket p -> {
                Vector3d at = p.getPosition();
                if (mount != null) corrected.accept(new Host.Spot(at.getX(), at.getY(), at.getZ(), p.getYRot(), p.getXRot()));
            }
            case ClientboundAddEntityPacket p -> {
                String type = p.getType().name().toLowerCase(Locale.ROOT);
                boolean headed = blocks.alive(type);
                Host.Spot at = new Host.Spot(p.getX(), p.getY(), p.getZ(), headed ? p.getHeadYaw() : p.getYaw(), p.getPitch());
                if (type.endsWith("item_frame") && p.getData() instanceof Direction out) at = hung(at, out);
                Seen s = new Seen(type, at, headed);
                seen.put(p.getEntityId(), s);
                float[] size = blocks.size(type);
                UUID uuid = p.getUuid();
                s.owner = type.equals("player") ? names.getOrDefault(uuid, "") : String.valueOf(uuid);
                name(s);
                long user = type.equals("player") && uuid != null && RobloxIdentity.isRoblox(uuid) ? uuid.getLeastSignificantBits() : 0;
                host.spawn(id, world, p.getEntityId(), type, names.get(uuid), user, pushes(type), size[0], size[1], at);
                if (p.getData() instanceof FallingBlockData falling) {
                    block(s, falling.getId());
                    host.look(id, p.getEntityId(), s.look);
                } else if (type.equals("player") && uuid != null) {
                    s.look.add("k", Kinds.skin(uuid));
                    host.look(id, p.getEntityId(), s.look);
                }
            }
            case ClientboundRemoveEntitiesPacket p -> {
                for (int e : p.getEntityIds()) {
                    if (mounted(e)) {
                        mount = null;
                        riding.run();
                    }
                    seen.remove(e);
                    rockets.remove(e);
                    host.despawn(id, e);
                }
            }
            case ClientboundPlayerInfoUpdatePacket p -> {
                for (PlayerListEntry e : p.getEntries()) {
                    if (e.getProfile() != null && e.getProfile().getName() != null) names.put(e.getProfileId(), e.getProfile().getName());
                }
            }
            case ClientboundSetEntityDataPacket p -> {
                Seen s = seen.get(p.getEntityId());
                if (s == null) return false; // their own
                for (EntityMetadata<?, ?> m : p.getMetadata()) {
                    data(s, m.getId(), m.getValue());
                    if (m.getId() == blocks.rocketPulls && s.type.equals("firework_rocket") && m.getValue() instanceof OptionalInt who) {
                        flag(s.look, "h", who.isPresent()); // then Minecraft doesn't show it
                        if (who.isPresent() && who.getAsInt() == me) rockets.add(p.getEntityId());
                    }
                }
                size(s);
                host.look(id, p.getEntityId(), s.look);
                if (s.riders.length > 0) carry(p.getEntityId(), s);
            }
            case ClientboundSetEquipmentPacket p -> {
                Seen s = seen.get(p.getEntityId());
                if (s == null) return true;
                for (Equipment e : p.getEquipment()) {
                    String slot = e.getSlot().name().toLowerCase(Locale.ROOT);
                    if (empty(e.getItem())) s.wears.remove(slot);
                    else s.wears.add(slot, item(e.getItem()));
                }
                if (s.wears.isEmpty()) s.look.remove("w");
                else s.look.add("w", s.wears);
                host.look(id, p.getEntityId(), s.look);
                if (mounted(p.getEntityId())) carry(p.getEntityId(), s);
            }
            case ClientboundUpdateAttributesPacket p -> {
                Seen s = seen.get(p.getEntityId());
                if (s == null) return false; // their own
                for (Attribute a : p.getAttributes()) {
                    if (is(a, AttributeType.Builtin.SCALE)) s.scale = value(a, null);
                    else if (is(a, AttributeType.Builtin.MAX_HEALTH)) s.most = value(a, null);
                    else if (is(a, AttributeType.Builtin.MOVEMENT_SPEED)) s.speed = value(a, null);
                    else if (is(a, AttributeType.Builtin.JUMP_STRENGTH)) s.jump = value(a, null);
                    else if (is(a, AttributeType.Builtin.STEP_HEIGHT)) s.step = value(a, null);
                    else if (is(a, AttributeType.Builtin.FLYING_SPEED)) s.fly = value(a, null);
                }
                size(s);
                host.look(id, p.getEntityId(), s.look);
                if (s.riders.length > 0) carry(p.getEntityId(), s);
            }
            case ClientboundSwingAnimationPacket p -> host.act(id, p.getEntityId(), 1);
            case ClientboundAnimatePacket p -> {
                if (p.getAnimation() == Animation.CRITICAL_HIT) host.act(id, p.getEntityId(), 4);
                else if (p.getAnimation() == Animation.MAGIC_CRITICAL_HIT) host.act(id, p.getEntityId(), 5);
            }
            case ClientboundHurtAnimationPacket p -> host.act(id, p.getId(), 2);
            case ClientboundDamageEventPacket p -> host.act(id, p.getEntityId(), 2);
            case ClientboundEntityEventPacket p -> {
                Seen s = seen.get(p.getEntityId());
                if (p.getEvent() == EntityEvent.FIREWORK_EXPLODE) {
                    if (s != null && s.stars != null) happenings.burst(p.getEntityId(), s.stars, s.at);
                } else if (s != null || p.getEntityId() == me) happenings.about(p.getEvent(), s == null ? null : s.at);
                if (p.getEvent() == EntityEvent.LIVING_DEATH) host.act(id, p.getEntityId(), 3);
                else if (p.getEvent() == EntityEvent.ATTACK) host.act(id, p.getEntityId(), 1); // golems, ravagers and hoglins
            }
            case ClientboundTakeItemEntityPacket p -> { // Minecraft's own players make this sound themselves
                Host.Spot at = at(p.getCollectedEntityId());
                if (at != null) host.sound("take" + p.getCollectedEntityId(), world, "entity.item.pickup", at.x(), at.y(), at.z(), 0.3f, 1);
            }
            case ClientboundSetPassengersPacket p -> {
                Seen s = seen.get(p.getEntityId());
                if (s == null) return true;
                int[] before = s.riders;
                s.riders = p.getPassengerIds();
                for (int r : before) if (Arrays.stream(s.riders).noneMatch(n -> n == r)) off(p.getEntityId(), r);
                carry(p.getEntityId(), s);
            }
            default -> {
                return false;
            }
        }
        return true;
    }

    static boolean is(Attribute a, AttributeType type) {
        return a.getType().getIdentifier().equals(type.getIdentifier());
    }

    /** What an attribute comes to with everything that changes it, leaving out {@code except}. */
    static double value(Attribute a, Key except) {
        double base = a.getValue(), more = 0, times = 1;
        for (AttributeModifier m : a.getModifiers()) {
            if (m.getId().equals(except)) continue;
            switch (m.getOperation()) {
                case ADD -> base += m.getAmount();
                case ADD_MULTIPLIED_BASE -> more += m.getAmount();
                case ADD_MULTIPLIED_TOTAL -> times *= 1 + m.getAmount();
            }
        }
        return base * (1 + more) * times;
    }

    private boolean mounted(int entity) {
        Mount m = mount;
        return m != null && m.entity == entity;
    }

    private void off(int vehicle, int rider) {
        if (rider == me && mounted(vehicle)) {
            mount = null;
            riding.run();
        }
        Seen r = seen.get(rider);
        if (r == null || !r.look.has("o") || r.look.getAsJsonArray("o").get(0).getAsInt() != vehicle) return; // on something else by now
        r.look.remove("o");
        Kinds.sit(r.look, false);
        host.look(id, rider, r.look);
    }

    private void data(Seen s, int n, Object value) {
        if (value instanceof Integer ticks && (n == blocks.pigBoost && s.type.equals("pig") || n == blocks.striderBoost && s.type.equals("strider"))) {
            s.boost = new int[]{s.boost == null ? 1 : s.boost[0] + 1, ticks};
        } else if (n == blocks.striderCold && s.type.equals("strider") && value instanceof Boolean b) s.cold = b;
        else if (n == blocks.camelPose && s.type.startsWith("camel") && value instanceof Long since) s.sits = since < 0;
        else if (n == blocks.ghastStill && s.type.equals("happy_ghast") && value instanceof Boolean b) s.still = b;
        if (n == blocks.health && s.headed && value instanceof Float f) {
            s.health = f;
            return;
        }
        if (blocks.kinds.read(s.type, s.known, n, value, s.look)) return;
        if (n == blocks.hands && s.headed && value instanceof Byte b) { // which hand is busy: eating, blocking, aiming
            if ((b & 1) == 0) s.look.remove("u");
            else s.look.addProperty("u", (b & 2) == 0 ? 1 : 2);
        }
        if (n == blocks.flags && value instanceof Byte b) {
            flag(s.look, "h", (b & 0x20) != 0); // can't be seen
            flag(s.look, "f", (b & 1) != 0); // burns
            flag(s.look, "g", (b & 0x40) != 0); // glows
        } else if (n == blocks.effects && s.headed && value instanceof List<?> all) effects(s, all);
        else if (n == blocks.name && value instanceof Optional<?> o) name(s, o.orElse(null));
        else if (n == blocks.name && (value == null || value instanceof Component)) name(s, value);
        else if (n == blocks.nameShown && value instanceof Boolean b) flag(s.look, "v", b);
        else if (n == blocks.pose && value instanceof Pose p) {
            int look = switch (p) {
                case SNEAKING -> 1;
                case SLEEPING -> 2;
                case SWIMMING, SPIN_ATTACK -> 3;
                case SITTING -> 4;
                case FALL_FLYING -> 5;
                default -> 0;
            };
            if (look == 0) s.look.remove("p");
            else s.look.addProperty("p", look);
        } else if (n == blocks.baby(s.type) && value instanceof Boolean b) {
            s.baby = b;
            flag(s.look, "b", b);
        } else if (n == blocks.cubeSize && value instanceof Integer size && (s.type.equals("slime") || s.type.equals("magma_cube") || s.type.equals("sulfur_cube"))) s.size = Math.clamp(size, 1, 32);
        else if (n == blocks.wool && s.type.equals("sheep") && value instanceof Byte b) {
            s.look.addProperty("c", b & 15);
            flag(s.look, "z", (b & 16) != 0); // shorn
        } else if (n == blocks.text && s.type.equals("text_display") && value instanceof Component) {
            name(s, value);
            flag(s.look, "v", true);
        } else if (n == blocks.frameTurn && s.type.endsWith("item_frame") && value instanceof Integer turn) {
            if (turn == 0) s.look.remove("r");
            else s.look.addProperty("r", turn);
        } else if (n == blocks.shownBlock && s.type.equals("block_display") && value instanceof Integer state) block(s, state);
        else if (value instanceof ItemStack i) { // something lying there, thrown, or in a frame
            if (s.type.equals("firework_rocket")) s.stars = empty(i) ? null : Happenings.stars(i);
            if (empty(i)) s.look.remove("i");
            else s.look.add("i", item(i));
        }
    }

    /** The colours of what's drifting around it, from potions and the like. */
    private static void effects(Seen s, List<?> all) {
        JsonArray colours = new JsonArray();
        for (Object o : all) {
            if (o instanceof Particle p && p.getData() instanceof ColorParticleData c && colours.size() < 4) colours.add(c.getColor() & 0xFFFFFF);
        }
        if (colours.isEmpty()) s.look.remove("x");
        else s.look.add("x", colours);
    }

    private static void flag(JsonObject look, String key, boolean on) {
        if (on) look.addProperty(key, 1);
        else look.remove(key);
    }

    private void name(Seen s, Object name) {
        s.called = name instanceof Component c ? c : null;
        name(s);
    }

    /** What's over its head: its name, as its team makes it look, and for players perhaps a score. */
    private void name(Seen s) {
        boolean player = s.type.equals("player");
        Component name = s.called != null ? s.called : player && !s.owner.isEmpty() ? Component.text(s.owner) : null;
        Styled text = name == null ? null : screen.named(s.owner, name);
        if (text == null && s.called != null) text = Styled.of(name, 200);
        if (text == null || text.text().isBlank()) s.look.remove("n");
        else s.look.addProperty("n", text.text());
        put(s.look, "y", text == null || text.text().isBlank() ? null : text.spans());
        put(s.look, "q", screen.seenBy(s.owner));
        put(s.look, "m", player ? screen.below(s.owner) : null);
    }

    private static void put(JsonObject look, String key, JsonArray value) {
        if (value == null) look.remove(key);
        else look.add(key, value);
    }

    /** These may be called something else now; null for anyone. */
    void renamed(java.util.Collection<String> who) {
        seen.forEach((entity, s) -> {
            if (who != null ? !who.contains(s.owner) : !s.type.equals("player")) return;
            name(s);
            host.look(id, entity, s.look);
        });
    }

    private static void size(Seen s) {
        double size = s.scale * s.size * (s.baby ? 0.5 : 1);
        if (size == 1) s.look.remove("s");
        else s.look.addProperty("s", Math.round(size * 1000) / 1000.0);
    }

    private void block(Seen s, int state) {
        host.describe(state);
        JsonArray a = new JsonArray();
        a.add("");
        a.add(state);
        s.look.add("i", a);
    }

    private JsonArray item(ItemStack i) {
        JsonArray a = new JsonArray();
        a.add(blocks.item(i.getId()));
        int block = blocks.blockOf(i.getId());
        if (block != 0) host.describe(block);
        a.add(block);
        Integer map = i.getDataComponentsPatch() == null ? null : i.getDataComponentsPatch().get(DataComponentTypes.MAP_ID);
        if (map != null) a.add(map);
        return a;
    }

    private static boolean empty(ItemStack i) {
        return i == null || i.getAmount() <= 0 || i.getId() == 0;
    }

    /** Where the middle of a frame is: the server only says in which block it hangs, and which way it faces. */
    static Host.Spot hung(Host.Spot block, Direction out) {
        double x = Math.floor(block.x()) + 0.5, y = Math.floor(block.y()) + 0.5, z = Math.floor(block.z()) + 0.5;
        switch (out) {
            case DOWN -> y += FRAME_BACK;
            case UP -> y -= FRAME_BACK;
            case NORTH -> z += FRAME_BACK;
            case SOUTH -> z -= FRAME_BACK;
            case WEST -> x += FRAME_BACK;
            case EAST -> x -= FRAME_BACK;
        }
        return new Host.Spot(x, y, z, block.yaw(), block.pitch());
    }

    private void moved(int entity, double dx, double dy, double dz, Float yaw, Float pitch) {
        Seen s = seen.get(entity);
        if (s == null) return;
        Host.Spot o = s.at;
        move(entity, s, new Host.Spot(o.x() + dx, o.y() + dy, o.z() + dz, yaw == null || s.headed ? o.yaw() : yaw, pitch == null ? o.pitch() : pitch));
    }

    private void placed(int entity, Vector3d at, float yaw, float pitch) {
        Seen s = seen.get(entity);
        if (s != null) move(entity, s, new Host.Spot(at.getX(), at.getY(), at.getZ(), s.headed ? s.at.yaw() : yaw, pitch));
    }

    private void move(int entity, Seen s, Host.Spot to) {
        s.at = to;
        host.move(id, entity, to);
        for (int r : s.riders) { // they're wherever this is, and the game works that out itself
            Seen rider = seen.get(r);
            if (rider != null) rider.at = new Host.Spot(to.x(), to.y(), to.z(), rider.at.yaw(), rider.at.pitch());
        }
    }

    /** Gives everyone on it their seat. Minecraft doesn't say where riders are: that follows from what they sit on. */
    private void carry(int vehicle, Seen s) {
        for (int i = 0; i < s.riders.length; i++) {
            if (s.riders[i] == me) {
                mount(vehicle, s, i);
                continue;
            }
            Seen r = seen.get(s.riders[i]);
            if (r == null || r == s) continue;
            JsonArray on = new JsonArray();
            on.add(vehicle);
            on.addAll(seat(s, i, r.type, (float) r.scale * (r.baby ? 0.5f : 1)));
            r.look.add("o", on);
            Kinds.sit(r.look, true);
            host.look(id, s.riders[i], r.look);
        }
    }

    private void mount(int vehicle, Seen s, int place) {
        JsonObject e = new JsonObject();
        double size = s.scale * (s.baby ? 0.5 : 1);
        float[] usual = blocks.size(s.type);
        e.addProperty("e", vehicle);
        e.addProperty("k", s.type);
        e.add("seat", seat(s, place, "player", 1));
        e.addProperty("wide", round(usual[0] * size));
        e.addProperty("tall", round((usual[1] - (s.sits ? 1.43 : 0)) * size));
        if (s.headed && s.most > 0) {
            e.addProperty("health", Math.ceil(s.health));
            e.addProperty("most", Math.ceil(s.most));
        }
        String by = place > 0 || s.look.has("o") ? null : Mount.steering(s.type);
        if (by != null && s.headed && !s.wears.has(by.equals("ghast") ? "body" : "saddle") || s.still) by = null;
        if (by != null && s.headed) {
            e.addProperty("speed", round(by.equals("ghast") ? s.fly : s.speed));
            e.addProperty("jump", round(s.jump));
            e.addProperty("step", round(s.step));
            if (s.boost != null) {
                JsonArray boost = new JsonArray();
                for (int n : s.boost) boost.add(n);
                e.add("boost", boost);
            }
            flag(e, "sits", s.sits);
            flag(e, "cold", s.cold);
        }
        // Things with room of their own: their window opens instead of the bag
        flag(e, "bag", s.type.contains("chest_") && !s.headed || by != null && List.of("horse", "camel", "nautilus").contains(by));
        mount = new Mount(vehicle, s, by, "pig".equals(by) ? "carrot_on_a_stick" : "strider".equals(by) ? "warped_fungus_on_a_stick" : null, e);
        riding.run();
    }

    private static double round(double v) {
        return Math.round(v * 1e5) / 1e5;
    }

    /** Where the rider's feet are, from the vehicle's, if that faces +z. */
    private JsonArray seat(Seen s, int place, String rider, float size) {
        double scale = s.scale * (s.baby ? 0.5 : 1), tall = blocks.size(s.type)[1];
        boolean animal = blocks.alive(rider) && !rider.equals("player");
        double x = 0, y, z;
        if ("boat".equals(Mount.steering(s.type))) {
            y = s.type.endsWith("_raft") ? tall * 8 / 9 : tall / 3;
            z = s.riders.length < 2 ? s.type.contains("chest_") ? 0.15 : 0 : (place == 0 ? 0.2 : -0.6) + (animal ? 0.2 : 0);
        } else if (s.type.startsWith("camel")) {
            y = tall - (s.baby ? 0.09375 : 0.375) - (s.sits ? 1.23 : 0);
            z = s.riders.length < 2 || place == 0 ? 0.5 : -0.7;
            if (s.riders.length > 1 && animal) z += 0.2;
        } else {
            float[][] seats = blocks.seats(s.type);
            float[] at = seats[Math.min(place, seats.length - 1)];
            x = at[0];
            y = at[1];
            z = at[2];
        }
        float[] own = blocks.sits(rider);
        JsonArray a = new JsonArray();
        a.add(Math.round((x * scale - own[0] * size) * 1000) / 1000.0);
        a.add(Math.round((y * scale - own[1] * size) * 1000) / 1000.0);
        a.add(Math.round((z * scale - own[2] * size) * 1000) / 1000.0);
        return a;
    }
}
