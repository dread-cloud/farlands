package dev.farlands.plugin;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import dev.farlands.bridge.Host;
import dev.farlands.bridge.RobloxIdentity;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
import java.util.function.IntConsumer;
import net.kyori.adventure.key.Key;
import net.kyori.adventure.text.Component;
import net.kyori.adventure.text.serializer.plain.PlainTextComponentSerializer;
import org.cloudburstmc.math.vector.Vector3d;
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
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundPlayerInfoUpdatePacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.entity.*;

/** The players, mobs and things one player can see: where they are and what they look like. Session thread only. */
final class Creatures {
    private static final class Seen {
        final String type;
        Host.Spot at;
        final JsonObject look = new JsonObject();
        final JsonObject wears = new JsonObject();
        double scale = 1;
        boolean baby;
        int size = 1;
        int[] riders = {};
        final Map<String, Object> known = new HashMap<>(); // for Kinds
        final boolean headed;

        Seen(String type, Host.Spot at, boolean headed) {
            this.headed = headed;
            this.type = type;
            this.at = at;
        }
    }

    private final ServerBlocks blocks;
    private final Host host;
    private final String id;
    private final Map<Integer, Seen> seen = new HashMap<>();
    private final Map<UUID, String> names = new HashMap<>();
    /** Told when the player themselves gets onto something (its number), or off again (-1). */
    private final IntConsumer riding;
    private int me;
    private String world = "";

    Creatures(ServerBlocks blocks, Host host, String id, IntConsumer riding) {
        this.blocks = blocks;
        this.host = host;
        this.id = id;
        this.riding = riding;
    }

    void entered(String world, int me) {
        this.world = world;
        this.me = me;
        seen.clear();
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
                if (p.getRelatives().isEmpty()) placed(p.getId(), p.getPosition(), p.getYRot(), p.getXRot());
            }
            case ClientboundAddEntityPacket p -> {
                String type = p.getType().name().toLowerCase(Locale.ROOT);
                boolean headed = blocks.alive(type);
                Host.Spot at = new Host.Spot(p.getX(), p.getY(), p.getZ(), headed ? p.getHeadYaw() : p.getYaw(), p.getPitch());
                Seen s = new Seen(type, at, headed);
                seen.put(p.getEntityId(), s);
                float[] size = blocks.size(type);
                UUID uuid = p.getUuid();
                long user = type.equals("player") && uuid != null && RobloxIdentity.isRoblox(uuid) ? uuid.getLeastSignificantBits() : 0;
                host.spawn(id, world, p.getEntityId(), type, names.get(uuid), user, size[0], size[1], at);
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
                    seen.remove(e);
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
                if (s == null) return true;
                for (EntityMetadata<?, ?> m : p.getMetadata()) data(s, m.getId(), m.getValue());
                size(s);
                host.look(id, p.getEntityId(), s.look);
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
            }
            case ClientboundUpdateAttributesPacket p -> {
                Seen s = seen.get(p.getEntityId());
                if (s == null) return false; // their own
                for (Attribute a : p.getAttributes()) if (is(a, AttributeType.Builtin.SCALE)) s.scale = value(a, null);
                size(s);
                host.look(id, p.getEntityId(), s.look);
            }
            case ClientboundSwingAnimationPacket p -> host.act(id, p.getEntityId(), 1);
            case ClientboundHurtAnimationPacket p -> host.act(id, p.getId(), 2);
            case ClientboundDamageEventPacket p -> host.act(id, p.getEntityId(), 2);
            case ClientboundEntityEventPacket p -> {
                if (p.getEvent() == EntityEvent.LIVING_DEATH) host.act(id, p.getEntityId(), 3);
                else if (p.getEvent() == EntityEvent.ATTACK) host.act(id, p.getEntityId(), 1); // golems, ravagers and hoglins
            }
            case ClientboundTakeItemEntityPacket p -> { // Minecraft's own players make this sound themselves
                Host.Spot at = at(p.getCollectedEntityId());
                if (at != null) host.sound("take" + p.getCollectedEntityId(), world, "entity.item.pickup", at.x(), at.y(), at.z(), 0.3f, 1);
            }
            case ClientboundSetPassengersPacket p -> {
                boolean mine = false;
                for (int r : p.getPassengerIds()) mine |= r == me;
                Seen s = seen.get(p.getEntityId());
                if (s != null) {
                    for (int r : s.riders) seat(r, false);
                    for (int r : p.getPassengerIds()) seat(r, true);
                    s.riders = p.getPassengerIds();
                    carry(s);
                }
                if (mine) riding.accept(p.getEntityId());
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

    private void seat(int rider, boolean on) {
        Seen r = seen.get(rider);
        if (r == null) return;
        Kinds.sit(r.look, on);
        host.look(id, rider, r.look);
    }

    private void data(Seen s, int n, Object value) {
        if (blocks.kinds.read(s.type, s.known, n, value, s.look)) return;
        if (n == blocks.flags && value instanceof Byte b) flag(s.look, "h", (b & 0x20) != 0); // can't be seen
        else if (n == blocks.name && value instanceof Optional<?> o) name(s, o.orElse(null));
        else if (n == blocks.name && (value == null || value instanceof Component)) name(s, value);
        else if (n == blocks.nameShown && value instanceof Boolean b) flag(s.look, "v", b);
        else if (n == blocks.pose && value instanceof Pose p) {
            int look = switch (p) {
                case SNEAKING -> 1;
                case SLEEPING -> 2;
                case SWIMMING, FALL_FLYING, SPIN_ATTACK -> 3;
                case SITTING -> 4;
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
        } else if (n == blocks.shownBlock && s.type.equals("block_display") && value instanceof Integer state) block(s, state);
        else if (value instanceof ItemStack i) { // something lying there, thrown, or in a frame
            if (empty(i)) s.look.remove("i");
            else s.look.add("i", item(i));
        }
    }

    private static void flag(JsonObject look, String key, boolean on) {
        if (on) look.addProperty(key, 1);
        else look.remove(key);
    }

    private static void name(Seen s, Object name) {
        String text = name instanceof Component c ? PlainTextComponentSerializer.plainText().serialize(c).strip() : "";
        if (text.isEmpty()) s.look.remove("n");
        else s.look.addProperty("n", text.length() > 200 ? text.substring(0, 200) : text);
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
        return a;
    }

    private static boolean empty(ItemStack i) {
        return i == null || i.getAmount() <= 0 || i.getId() == 0;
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
        if (s.riders.length > 0) carry(s);
    }

    /** Minecraft doesn't say where riders are: they're wherever what they sit on is. */
    private void carry(Seen s) {
        double top = s.at.y() + blocks.size(s.type)[1] * s.scale * 0.75;
        for (int r : s.riders) {
            Seen rider = seen.get(r);
            if (rider != null && rider != s) move(r, rider, new Host.Spot(s.at.x(), top - 0.5, s.at.z(), rider.at.yaw(), rider.at.pitch()));
        }
    }
}
