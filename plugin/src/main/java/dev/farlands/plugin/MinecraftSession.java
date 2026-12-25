package dev.farlands.plugin;

import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.farlands.bridge.Host;
import dev.farlands.bridge.PlayerLink;
import dev.farlands.bridge.RobloxIdentity;
import dev.farlands.plugin.net.LocalSession;
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import java.util.ArrayList;
import java.util.ArrayDeque;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executors;
import java.util.logging.Level;
import net.kyori.adventure.key.Key;
import net.kyori.adventure.text.Component;
import net.kyori.adventure.text.serializer.plain.PlainTextComponentSerializer;
import org.bukkit.Bukkit;
import org.bukkit.NamespacedKey;
import org.bukkit.World;
import org.cloudburstmc.math.vector.Vector3d;
import org.cloudburstmc.math.vector.Vector3i;
import org.cloudburstmc.nbt.NbtMap;
import org.geysermc.mcprotocollib.auth.GameProfile;
import org.geysermc.mcprotocollib.network.Session;
import org.geysermc.mcprotocollib.network.event.session.DisconnectedEvent;
import org.geysermc.mcprotocollib.network.event.session.SessionAdapter;
import org.geysermc.mcprotocollib.network.packet.Packet;
import org.geysermc.mcprotocollib.protocol.MinecraftConstants;
import org.geysermc.mcprotocollib.protocol.MinecraftProtocol;
import org.geysermc.mcprotocollib.protocol.codec.MinecraftTypes;
import org.geysermc.mcprotocollib.protocol.data.game.ClientCommand;
import org.geysermc.mcprotocollib.protocol.data.game.chunk.ChunkSection;
import org.geysermc.mcprotocollib.protocol.data.game.entity.Effect;
import org.geysermc.mcprotocollib.protocol.data.game.entity.attribute.Attribute;
import org.geysermc.mcprotocollib.protocol.data.game.entity.attribute.AttributeType;
import org.geysermc.mcprotocollib.protocol.data.game.entity.object.Direction;
import org.geysermc.mcprotocollib.protocol.data.game.entity.metadata.EntityMetadata;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.Hand;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.HandPreference;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.PlayerAction;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.PlayerSpawnInfo;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.PlayerState;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.PositionElement;
import org.geysermc.mcprotocollib.protocol.data.game.level.block.BlockChangeEntry;
import org.geysermc.mcprotocollib.protocol.data.game.level.block.BlockEntityInfo;
import org.geysermc.mcprotocollib.protocol.data.game.level.block.BlockEntityType;
import org.geysermc.mcprotocollib.protocol.data.game.level.event.BreakBlockEventData;
import org.geysermc.mcprotocollib.protocol.data.game.level.map.MapData;
import org.geysermc.mcprotocollib.protocol.data.game.level.map.MapIcon;
import org.geysermc.mcprotocollib.protocol.data.game.level.event.LevelEventType;
import org.geysermc.mcprotocollib.protocol.data.game.setting.ChatVisibility;
import org.geysermc.mcprotocollib.protocol.data.game.setting.ParticleStatus;
import org.geysermc.mcprotocollib.protocol.data.game.setting.SkinPart;
import org.geysermc.mcprotocollib.protocol.packet.common.serverbound.ServerboundClientInformationPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundCommandsPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundLoginPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundDisguisedChatPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundRespawnPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundSoundEntityPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundSystemChatPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.entity.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.entity.player.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.inventory.ClientboundOpenBookPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.level.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.title.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.serverbound.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.serverbound.inventory.ServerboundPickItemFromBlockPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.serverbound.level.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.serverbound.player.*;

/**
 * One Roblox player, joined to the server as a normal Java client would be. Packets come in on the
 * session's own thread; inputs are played back one server tick at a time by {@link #tick()}.
 */
final class MinecraftSession extends SessionAdapter implements PlayerLink {
    /** What changes how they move, and how it usually is. */
    private static final Map<String, Double> USUAL = Map.of("gravity", 0.08, "jump_strength", 0.42, "step_height", 0.6, "sneaking_speed", 0.3, "movement_efficiency", 0d,
            "water_movement_efficiency", 0d, "friction_modifier", 1d, "air_drag_modifier", 1d, "bounciness", 0d);
    /** More waiting movement than this and we play two per tick to catch up (Paper allows short bursts). */
    private static final Set<String> ANNOUNCERS = Set.of("Server", "Rcon", "@");
    private static final int BACKLOG = 6;
    private static final Set<String> HURRIED = Set.of("hit", "stab", "use", "use2", "item", "item2", "interact", "interact2", "dig");
    private static final double USUAL_SPEED = 0.1;
    private static final Key SPRINTING = Key.key("sprinting"); // Roblox adds that itself

    private final FarlandsPlugin plugin;
    private final Host host;
    private final RobloxIdentity who;
    private final String id;
    private final LocalSession session;
    private final Windows windows;
    private final Screen screen;
    private final Happenings happenings;

    // Session thread only.
    private final Creatures creatures;
    private double speed = USUAL_SPEED;
    private final Map<Effect, Integer> effects = new ConcurrentHashMap<>(); // and how strong, from 1
    private volatile boolean paced; // either changed
    private final Map<String, Double> attributes = new ConcurrentHashMap<>(); // the ones that aren't as usual
    private volatile boolean busy; // eating, drawing a bow and so on, which slows them down
    private boolean shod; // walks on powder snow; only used by tick()
    private boolean winged; // wears something to glide with; only used by tick()
    private int pulled; // by how many rockets
    private volatile String bar; // the line above the quick bar, if it's new
    private long barAt;
    private String subtitle = "";
    private int titleTicks = 100;
    private double allowance = 20;
    private long saidAt = System.nanoTime();
    private long spoke = System.nanoTime() - 2_000_000_000L;
    private double lines = 5; // they may type right now
    private long typedAt = System.nanoTime();
    private int minSection;
    private int sectionCount;
    private int biomeCount;
    private long toldTime;
    private long toldAt;
    private boolean loaded;

    // Guarded by `inputs`.
    private final ArrayDeque<JsonArray> inputs = new ArrayDeque<>();
    private boolean inWorld;
    private int teleport; // counts up; movement is ignored until Roblox confirms the newest
    private boolean waiting = true;
    private double x, y, z;
    private float yaw, pitch;
    private int pressed; // the keys Minecraft thinks are down: 2 sneak, 4 sprint, 8 jump, 16 forward, 32 back, 64 left, 128 right
    private Vector3i digging;
    private Direction digFace;
    private int digTicks = -1; // -1: not known yet
    private int hitAgo = 1000, hitMoves = 1000; // ticks, and steps they made, since they last hit
    private int drawAgo = 1000, drawMoves = 1000; // the same since they began to use something

    private boolean spinning; // with a trident
    private boolean gliding; // as the server last said
    private int glides; // which time it is; the game counts them
    private int asked; // for how many more ticks the server may think about their wish to glide

    private String rides = "{}"; // what the game was last told about it
    private volatile String world = "";
    private volatile int entityId;
    private volatile int held; // the hotbar slot in hand
    private volatile boolean closed;
    private int sequence;

    MinecraftSession(FarlandsPlugin plugin, Host host, RobloxIdentity who, LocalJoin join, int viewDistance) {
        this.plugin = plugin;
        this.host = host;
        this.who = who;
        this.id = Long.toString(who.userId());
        MinecraftProtocol protocol = new MinecraftProtocol(new GameProfile(who.uuid(), who.minecraftName(plugin.prefix())), null);
        session = new LocalSession(join.address(), join.ticket(who), protocol,
                Executors.newSingleThreadExecutor(Thread.ofVirtual().name("farlands-" + id).factory()));
        session.setFlag(MinecraftConstants.CLIENT_HOST, "127.0.0.1"); // what a Java player would have typed in
        session.setFlag(MinecraftConstants.CLIENT_PORT, Bukkit.getPort());
        session.addListener(this);
        windows = new Windows(plugin.blocks(), host, id, this::send);
        screen = new Screen(plugin.blocks(), host, id, who.minecraftName(plugin.prefix()), this::renamed);
        happenings = new Happenings(plugin.blocks(), host, () -> new Host.Spot(x, y, z, 0, 0));
        creatures = new Creatures(plugin.blocks(), host, id, this::riding, this::corrected, screen, happenings);
        this.viewDistance = viewDistance;
    }

    private final int viewDistance;

    void connect() {
        session.connect(false);
    }

    // ---- from Roblox ----

    @Override
    public void input(JsonArray batch) {
        synchronized (inputs) {
            for (var i : batch) inputs.add(i.getAsJsonArray());
            while (inputs.size() > 200) inputs.removeFirst(); // ten seconds behind: the old part is worthless
        }
    }

    @Override
    public void close(String reason) {
        closed = true;
        plugin.gone(this);
        session.disconnect(reason);
    }

    /** Every 50 ms. Plays inputs up to and including the next movement. */
    void tick() {
        synchronized (inputs) {
            if (!inWorld || !loaded || closed) return;
            long moves = inputs.stream().filter(i -> moves(i)).count();
            int steps = Math.max(moves > BACKLOG ? 2 : 1, hurry());
            hitAgo++;
            drawAgo++;
            if (asked > 0 && --asked == 0 && !gliding) glide(false); // it said no, or a plugin did
            for (int i = 0; i < steps; i++) {
                while (!inputs.isEmpty()) {
                    // A bow is drawn for as long as they drew it, also when their steps came in a bunch
                    if (drawAgo < drawMoves && inputs.getFirst().get(0).getAsString().equals("release")) {
                        steps = 0;
                        break;
                    }
                    if (play(inputs.removeFirst())) break;
                }
                if (i == 0 && digging != null && digTicks >= 0 && digTicks-- == 0) {
                    send(new ServerboundPlayerActionPacket(PlayerAction.FINISH_DIGGING, digging, digFace, ++sequence));
                    digging = null;
                }
                // Paper kicks anyone who sends two positions without one of these in between.
                send(ServerboundClientTickEndPacket.INSTANCE);
            }
        }
        if (closed) return;
        riding(); // they may have put the stick away
        windows.flush();
        screen.flush();
        showBar();
        boolean wings = windows.glides(), boots = windows.snowshoes();
        int rockets = creatures.rockets();
        if (!paced && wings == winged && boots == shod && rockets == pulled) return;
        paced = false;
        winged = wings;
        shod = boots;
        pulled = rockets;
        JsonObject e = new JsonObject();
        e.addProperty("speed", Math.round(speed * 1e5) / 1e5);
        for (var effect : List.of(Effect.JUMP_BOOST, Effect.LEVITATION, Effect.SLOW_FALLING, Effect.DOLPHINS_GRACE)) {
            Integer power = effects.get(effect);
            if (power != null) e.addProperty(effect.name().toLowerCase(Locale.ROOT), power);
        }
        attributes.forEach(e::addProperty);
        if (busy) e.addProperty("using", 0.2);
        if (boots) e.addProperty("boots", 1);
        if (world.endsWith("the_nether")) e.addProperty("hot", 1);
        if (wings) e.addProperty("glider", 1);
        if (rockets > 0) e.addProperty("rockets", rockets);
        host.tell(id, "pace", e, true);
    }

    /**
     * Steps come in bunches and are played one each tick, so a click at the end of a bunch would wait for all before
     * it. Plays those at once instead, unless that brings two hits closer together than they were: the time between
     * them decides how hard they are, until it's enough for a full one.
     *
     * @return how many steps to play in this tick
     */
    private int hurry() {
        int before = 0, all = 0, full = screen.charge();
        for (JsonArray i : inputs) {
            String kind = i.get(0).getAsString();
            if (moves(i)) before++;
            else if (HURRIED.contains(kind)) {
                if ((kind.equals("hit") || kind.equals("stab")) && hitAgo < full && hitAgo < hitMoves + before) break;
                all = before + 1;
            }
        }
        return Math.min(all, BACKLOG);
    }

    /** @return whether it was a movement */
    private boolean play(JsonArray in) {
        if (moves(in)) {
            hitMoves++;
            drawMoves++;
        }
        switch (in.get(0).getAsString()) {
            case "watch" -> screen.watch(in.get(1).getAsInt());
            case "move" -> {
                if (waiting) return false;
                x = in.get(1).getAsDouble();
                y = in.get(2).getAsDouble();
                z = in.get(3).getAsDouble();
                yaw = in.get(4).getAsFloat();
                pitch = Math.clamp(in.get(5).getAsFloat(), -90f, 90f);
                int f = in.get(6).getAsInt(); // 1 on ground, 2 sneak, 4 sprint, 8 against a wall
                press(f & 6);
                send(new ServerboundMovePlayerPosRotPacket((f & 1) != 0, (f & 8) != 0, x, y, z, yaw, pitch));
                return true;
            }
            case "ride" -> {
                if (waiting) return false;
                x = in.get(1).getAsDouble();
                y = in.get(2).getAsDouble();
                z = in.get(3).getAsDouble();
                yaw = in.get(5).getAsFloat();
                pitch = Math.clamp(in.get(6).getAsFloat(), -90f, 90f);
                int f = in.get(7).getAsInt(); // 1 it's on the ground, 256 they steer it, and the keys
                press(f & 254);
                send(new ServerboundMovePlayerRotPacket(false, false, yaw, pitch));
                Creatures.Mount on = creatures.mount;
                if (on == null || (f & 256) == 0 || !steers(on)) return true;
                boolean boat = on.by().equals("boat"), ahead = (f & 16) != 0, left = (f & 64) != 0, right = (f & 128) != 0;
                send(new ServerboundMoveVehiclePacket(Vector3d.from(x, y, z), in.get(4).getAsFloat(), boat ? 0 : pitch / 2, (f & 1) != 0));
                if (boat) send(new ServerboundPaddleBoatPacket(right && !left || ahead, left && !right || ahead));
                return true;
            }
            case "leap" -> send(new ServerboundPlayerCommandPacket(entityId, PlayerState.START_HORSE_JUMP, in.get(1).getAsInt()));
            case "inside" -> send(new ServerboundPlayerCommandPacket(entityId, PlayerState.OPEN_VEHICLE_INVENTORY));
            case "teleported" -> {
                if (in.get(1).getAsInt() == teleport) waiting = false;
            }
            case "slot" -> {
                held = in.get(1).getAsInt();
                send(new ServerboundSetCarriedItemPacket(held));
            }
            case "respawn" -> send(new ServerboundClientCommandPacket(ClientCommand.PERFORM_RESPAWN));
            case "undig" -> stopDigging();
            case "dig" -> {
                // On to the next block a moment before we finished this one: their timing wobbles, so call it done.
                // Paper checks the time itself and finishes the block a little later if it really was too soon.
                if (digging != null && digTicks >= 0 && digTicks <= 4) {
                    send(new ServerboundPlayerActionPacket(PlayerAction.FINISH_DIGGING, digging, digFace, ++sequence));
                    digging = null;
                }
                stopDigging();
                digging = block(in);
                digFace = Direction.VALUES[in.get(4).getAsInt()];
                digTicks = -1;
                Vector3i target = digging;
                // The server knows how long this takes with this tool, these effects and this block.
                plugin.breakTicks(who.uuid(), target, ticks -> {
                    synchronized (inputs) {
                        if (!target.equals(digging)) return;
                        send(new ServerboundPlayerActionPacket(PlayerAction.START_DIGGING, target, digFace, ++sequence));
                        send(ServerboundPunchPacket.INSTANCE);
                        if (ticks == 0) digging = null; // broke at once
                        else digTicks = ticks;
                    }
                    JsonObject e = new JsonObject();
                    e.addProperty("ticks", ticks);
                    host.tell(id, "dig", e, true);
                });
            }
            case "use", "use2" -> {
                send(new ServerboundUseItemOnPacket(block(in), Direction.VALUES[in.get(4).getAsInt()], in.get(0).getAsString().equals("use") ? Hand.MAIN_HAND : Hand.OFF_HAND,
                        in.get(5).getAsFloat(), in.get(6).getAsFloat(), in.get(7).getAsFloat(), false, false, ++sequence));
                // No swing: the server does that if it was of any use, and one from us would start the charge for the next hit over
            }
            case "hit" -> { // Minecraft checks the reach and how long since the last one
                send(new ServerboundAttackPacket(in.get(1).getAsInt()));
                send(ServerboundPunchPacket.INSTANCE);
                hitAgo = hitMoves = 0;
            }
            case "swing" -> send(ServerboundPunchPacket.INSTANCE); // at nothing
            case "stab" -> { // with a spear: the server finds out who's in the way
                send(new ServerboundPlayerActionPacket(PlayerAction.STAB, Vector3i.ZERO, Direction.DOWN, 0));
                hitAgo = hitMoves = 0;
            }
            case "interact", "interact2" -> send(new ServerboundInteractPacket(in.get(1).getAsInt(), in.get(0).getAsString().equals("interact") ? Hand.MAIN_HAND : Hand.OFF_HAND, Vector3d.from(0, 0.5, 0), (pressed & 2) != 0));
            case "item" -> {
                drawAgo = drawMoves = 0;
                send(new ServerboundUseItemPacket(Hand.MAIN_HAND, ++sequence, yaw, pitch));
                windows.draft(held);
            }
            case "item2" -> {
                drawAgo = drawMoves = 0;
                send(new ServerboundUseItemPacket(Hand.OFF_HAND, ++sequence, yaw, pitch));
            }
            case "book" -> windows.write(in, held);
            case "sign" -> sign(in);
            case "release" -> send(new ServerboundPlayerActionPacket(PlayerAction.RELEASE_USE_ITEM, Vector3i.ZERO, Direction.DOWN, 0));
            case "drop" -> {
                boolean all = in.get(1).getAsInt() == 1;
                send(new ServerboundPlayerActionPacket(all ? PlayerAction.DROP_ITEM_STACK : PlayerAction.DROP_ITEM, Vector3i.ZERO, Direction.DOWN, 0));
                windows.dropped(held, all);
            }
            case "press", "quick", "carry", "throw", "make", "close", "pick", "power", "name", "page" -> windows.play(in);
            case "create" -> windows.create(in.get(1).getAsInt(), in.get(2).getAsInt(), in.get(3).getAsInt());
            case "copy" -> send(new ServerboundPickItemFromBlockPacket(block(in), false));
            case "glide" -> {
                glides = in.get(1).getAsInt();
                asked = 5;
                send(new ServerboundPlayerCommandPacket(entityId, PlayerState.START_ELYTRA_FLYING));
            }
            case "fly" -> send(new ServerboundPlayerAbilitiesPacket(in.get(1).getAsInt() == 1));
            case "command" -> command(in.get(1).getAsString());
            case "phrase" -> {
                String text = plugin.chat().phrase(in.get(1).getAsInt());
                long now = System.nanoTime();
                if (text == null || now - spoke < 1_000_000_000L) break;
                spoke = now;
                plugin.speak(who.uuid(), text, false);
            }
            case "chat" -> { // typed in Roblox's chat, which has checked and filtered it
                String text = in.get(1).getAsString().strip();
                if (!plugin.chat().bridged() || text.isEmpty() || text.startsWith("/")) break; // that would run a command
                long now = System.nanoTime();
                lines = Math.min(5, lines + (now - typedAt) / 1e9);
                typedAt = now;
                if (lines < 1) break; // Roblox slows down people who type too much well before this
                lines--;
                plugin.speak(who.uuid(), text, true);
            }
            case "swap" -> send(new ServerboundPlayerActionPacket(PlayerAction.SWAP_HANDS, Vector3i.ZERO, Direction.DOWN, 0));
            default -> {
            }
        }
        return false;
    }

    private static boolean about(BlockEntityType type) {
        return type == BlockEntityType.SIGN || type == BlockEntityType.HANGING_SIGN;
    }

    private static String says(Host.Place at, NbtMap nbt) {
        JsonArray a = new JsonArray();
        a.add(at.x());
        a.add(at.y());
        a.add(at.z());
        a.add(Styled.side(nbt, "front_text"));
        a.add(Styled.side(nbt, "back_text"));
        return a.get(3).isJsonPrimitive() && a.get(4).isJsonPrimitive() ? null : a.toString();
    }

    /** The server lets them write on a sign. */
    private void write(ClientboundOpenSignEditorPacket p) {
        Host.Place at = new Host.Place(p.getPosition().getX(), p.getPosition().getY(), p.getPosition().getZ());
        JsonObject e = new JsonObject();
        JsonArray where = new JsonArray();
        where.add(at.x());
        where.add(at.y());
        where.add(at.z());
        where.add(p.isFrontText() ? 1 : 0);
        e.add("at", where);
        e.addProperty("text", String.join("\n", lines(at, p.isFrontText())));
        host.tell(id, "write", e, true);
    }

    private String[] lines(Host.Place at, boolean front) {
        String[] lines = {"", "", "", ""};
        String known = host.sign(world, at);
        JsonElement side = known == null ? null : JsonParser.parseString(known).getAsJsonArray().get(front ? 3 : 4);
        if (side == null || !side.isJsonObject()) return lines;
        String[] now = side.getAsJsonObject().get("x").getAsString().split("\n", -1);
        System.arraycopy(now, 0, lines, 0, Math.min(4, now.length));
        return lines;
    }

    private void sign(JsonArray in) {
        Vector3i at = block(in);
        boolean front = in.get(4).getAsInt() == 1;
        String[] lines = lines(new Host.Place(at.getX(), at.getY(), at.getZ()), front);
        for (int i = 0; i < 4; i++) if (in.get(5 + i).getAsJsonPrimitive().isString()) lines[i] = in.get(5 + i).getAsString();
        send(new ServerboundSignUpdatePacket(at, List.of(lines), front));
    }

    private void map(ClientboundMapItemDataPacket p) {
        MapData d = p.getData();
        JsonArray icons = null;
        if (p.getIcons() != null) {
            icons = new JsonArray();
            for (MapIcon i : p.getIcons()) {
                if (icons.size() == 60) break;
                JsonArray one = new JsonArray();
                one.add(i.getIconType().name().toLowerCase(Locale.ROOT));
                one.add(i.getCenterX());
                one.add(i.getCenterZ());
                one.add(i.getIconRotation());
                String name = text(i.getDisplayName());
                if (!name.isEmpty()) one.add(name);
                icons.add(one);
            }
        }
        host.once("paints", () -> {
            JsonObject e = new JsonObject();
            e.add("c", plugin.blocks().paints);
            return List.of(e);
        });
        host.map(id, p.getMapId(), d == null ? 0 : d.getX(), d == null ? 0 : d.getY(), d == null ? 0 : d.getColumns(), d == null ? null : d.getData(), icons);
    }

    private static boolean moves(JsonArray in) {
        String kind = in.get(0).getAsString();
        return kind.equals("move") || kind.equals("ride");
    }

    private void press(int keys) {
        int changed = keys ^ pressed;
        if (changed == 0) return;
        pressed = keys;
        send(new ServerboundPlayerInputPacket((keys & 16) != 0, (keys & 32) != 0, (keys & 64) != 0, (keys & 128) != 0, (keys & 8) != 0, (keys & 2) != 0, (keys & 4) != 0));
        if ((changed & 4) != 0) send(new ServerboundPlayerCommandPacket(entityId, (keys & 4) != 0 ? PlayerState.START_SPRINTING : PlayerState.STOP_SPRINTING));
    }

    private void stopDigging() {
        if (digging != null && digTicks >= 0) send(new ServerboundPlayerActionPacket(PlayerAction.CANCEL_DIGGING, digging, digFace, ++sequence));
        digging = null;
    }

    private static Vector3i block(JsonArray in) {
        return Vector3i.from((int) Math.floor(in.get(1).getAsDouble()), (int) Math.floor(in.get(2).getAsDouble()), (int) Math.floor(in.get(3).getAsDouble()));
    }

    private void send(Packet p) {
        session.send(p);
    }

    /** The server is about to open a window for them; {@code menu} if a plugin made it. */
    void opening(boolean menu) {
        windows.opening(menu);
    }

    UUID uuid() {
        return who.uuid();
    }

    // ---- from Minecraft ----

    @Override
    public void packetReceived(Session s, Packet packet) {
        try {
            screen.receive(packet);
            if (!windows.receive(packet) && !creatures.receive(packet)) receive(packet);
        } catch (RuntimeException e) {
            plugin.getLogger().log(Level.WARNING, "Couldn't handle " + packet.getClass().getSimpleName() + " for " + who.username(), e);
        }
    }

    private void receive(Packet packet) {
        switch (packet) {
            case ClientboundLevelChunkWithLightPacket p -> chunk(p);
            case ClientboundForgetLevelChunkPacket p -> host.unload(id, new Host.ChunkKey(world, p.getX(), p.getZ()));
            case ClientboundBlockUpdatePacket p -> change(p.getEntry());
            case ClientboundSectionBlocksUpdatePacket p -> Arrays.stream(p.getEntries()).forEach(this::change);
            case ClientboundChunkBatchFinishedPacket ignored -> send(new ServerboundChunkBatchReceivedPacket(10));

            case ClientboundPlayerPositionPacket p -> teleported(p);
            case ClientboundSetEntityMotionPacket p -> {
                if (p.getEntityId() == entityId) push(p.getMovement(), false);
            }
            case ClientboundSetHealthPacket p -> {
                JsonObject e = new JsonObject();
                e.addProperty("health", p.getHealth());
                e.addProperty("food", p.getFood());
                host.tell(id, "health", e, true);
            }
            case ClientboundSetHeldSlotPacket p -> { // on joining: whichever they had last
                held = Math.clamp(p.getSlot(), 0, 8);
                JsonObject e = new JsonObject();
                e.addProperty("slot", held);
                host.tell(id, "held", e, true);
            }

            case ClientboundLoginPacket p -> {
                entityId = p.getEntityId();
                send(new ServerboundClientInformationPacket("en_us", viewDistance, ChatVisibility.FULL, true, List.of(SkinPart.VALUES),
                        HandPreference.RIGHT_HAND, false, true, ParticleStatus.ALL));
                enter(p.getCommonPlayerSpawnInfo());
            }
            case ClientboundSetTimePacket ignored -> time(false);
            case ClientboundRespawnPacket p -> {
                if (!p.isKeepAttributeModifiers()) speed = USUAL_SPEED;
                enter(p.getCommonPlayerSpawnInfo());
            }

            case ClientboundPlayerAbilitiesPacket p -> {
                windows.creative = p.isCreative();
                if (p.isCreative()) host.once("stock", plugin.blocks()::stock);
                JsonObject e = new JsonObject();
                e.addProperty("creative", p.isCreative());
                e.addProperty("may", p.isCanFly());
                e.addProperty("flying", p.isFlying());
                e.addProperty("speed", p.getFlySpeed());
                host.tell(id, "able", e, true);
            }
            case ClientboundSetEntityDataPacket p -> {
                if (p.getEntityId() == entityId) own(p);
            }
            case ClientboundUpdateAttributesPacket p -> {
                if (p.getEntityId() != entityId) return;
                for (Attribute a : p.getAttributes()) if (Creatures.is(a, AttributeType.Builtin.MOVEMENT_SPEED)) speed = Creatures.value(a, SPRINTING);
                else {
                    String name = a.getType().getIdentifier().value();
                    screen.attribute(name, Creatures.value(a, null));
                    Double usual = USUAL.get(name);
                    if (usual == null) continue;
                    double v = Math.round(Creatures.value(a, SPRINTING) * 1e5) / 1e5;
                    if (Math.abs(v - usual) < 1e-4) attributes.remove(name);
                    else attributes.put(name, v);
                }
                paced = true;
            }
            case ClientboundUpdateMobEffectPacket p -> {
                if (p.getEntityId() != entityId) return;
                effects.put(p.getEffect(), p.getAmplifier() + 1);
                screen.effect(new Screen.Given(p.getEffect(), p.getAmplifier() + 1, p.getDuration(), p.isAmbient(), p.isShowIcon()));
                paced = true;
            }
            case ClientboundRemoveMobEffectPacket p -> {
                if (p.getEntityId() != entityId) return;
                effects.remove(p.getEffect());
                screen.ended(p.getEffect());
                paced = true;
            }
            case ClientboundSetExperiencePacket p -> {
                JsonObject e = new JsonObject();
                e.addProperty("level", p.getLevel());
                e.addProperty("part", Math.round(p.getExperience() * 100) / 100.0);
                host.tell(id, "xp", e, true);
            }

            case ClientboundBlockEntityDataPacket p -> {
                if (!about(p.getType())) return;
                Host.Place at = new Host.Place(p.getPosition().getX(), p.getPosition().getY(), p.getPosition().getZ());
                host.sign(world, at, says(at, p.getNbt()));
            }
            case ClientboundOpenSignEditorPacket p -> write(p);
            case ClientboundMapItemDataPacket p -> map(p);
            case ClientboundOpenBookPacket p -> windows.read(p.getHand() == Hand.OFF_HAND, held);
            case ClientboundSystemChatPacket p -> {
                if (p.isOverlay()) bar(p.getContent());
                else says(text(p.getContent()));
            }
            case ClientboundDisguisedChatPacket p -> { // someone's words; only pass on /say from the console, Rcon or a command block
                String from = text(p.getName());
                if (from != null && ANNOUNCERS.contains(from)) says("[" + from + "] " + text(p.getMessage()));
            }
            case ClientboundCommandsPacket p -> commands(p);
            case ClientboundSetActionBarTextPacket p -> bar(p.getText());
            case ClientboundSetTitleTextPacket p -> title("title", text(p.getText()));
            case ClientboundSetSubtitleTextPacket p -> subtitle = text(p.getText()); // shown with the next title
            case ClientboundSetTitlesAnimationPacket p -> titleTicks = p.getFadeIn() + p.getStay() + p.getFadeOut();
            case ClientboundClearTitlesPacket ignored -> title("title", "");

            case ClientboundSoundPacket p -> sound(p.getSound().getName(), p.getSeed(), p.getX(), p.getY(), p.getZ(), p.getVolume(), p.getPitch());
            case ClientboundSoundEntityPacket p -> {
                Host.Spot at = p.getEntityId() == entityId ? new Host.Spot(x, y, z, 0, 0) : creatures.at(p.getEntityId());
                if (at != null) sound(p.getSound().getName(), p.getSeed(), at.x(), at.y(), at.z(), p.getVolume(), p.getPitch());
            }
            case ClientboundLevelEventPacket p -> {
                event(p);
                happenings.receive(p);
            }
            case ClientboundLevelParticlesPacket p -> happenings.receive(p);
            case ClientboundBlockDestructionPacket p -> happenings.receive(p);
            case ClientboundBlockEventPacket p -> happenings.receive(p);
            case ClientboundExplodePacket p -> {
                happenings.receive(p);
                Vector3d at = p.getCenter();
                sound("entity.generic.explode", (long) (at.getX() * 100), at.getX(), at.getY(), at.getZ(), 4, 1);
                if (p.getPlayerKnockback() != null) push(p.getPlayerKnockback(), true);
            }
            default -> {
            }
        }
    }

    private void renamed(java.util.Collection<String> who) {
        creatures.renamed(who);
    }

    private boolean steers(Creatures.Mount on) {
        return on.by() != null && (on.needs() == null || windows.holds(on.needs(), held));
    }

    /** Tells the game what they sit on, if that or anything about it changed. */
    private synchronized void riding() {
        Creatures.Mount on = creatures.mount;
        JsonObject e = on == null ? new JsonObject() : on.tell().deepCopy();
        if (on != null && steers(on)) e.addProperty("by", on.by());
        String now = e.toString();
        if (now.equals(rides)) return;
        rides = now;
        if (on != null) e.add("at", at(on.at()));
        host.tell(id, "ride", e, true);
    }

    /** Whether they glide is up to the game, unless the server sees it differently. */
    private void glide(boolean on) {
        JsonObject e = new JsonObject();
        e.addProperty("n", glides);
        if (on) e.addProperty("on", 1);
        host.tell(id, "glide", e, true);
    }

    /** What the server says about the player themselves. */
    private void own(ClientboundSetEntityDataPacket p) {
        for (EntityMetadata<?, ?> m : p.getMetadata()) {
            screen.own(m.getId(), m.getValue());
            if (m.getId() == plugin.blocks().hands && m.getValue() instanceof Byte b) {
                boolean now = (b & 1) != 0 && !windows.pokes(held), spins = (b & 4) != 0;
                if (now != busy) paced = true;
                busy = now;
                if (spins && !spinning) {
                    JsonObject e = new JsonObject();
                    e.addProperty("strength", 0.75 + 0.75 * windows.magic("Riptide", held));
                    host.tell(id, "spin", e, true);
                }
                spinning = spins;
            }
            if (m.getId() != plugin.blocks().flags || !(m.getValue() instanceof Byte b)) continue;
            synchronized (inputs) {
                boolean now = (b & 0x80) != 0;
                if (asked > 0) { // until it has made up its mind, this can be from before
                    if (now) asked = 0;
                } else if (now != gliding) glide(now);
                gliding = now;
            }
        }
    }

    private static JsonArray at(Host.Spot s) {
        JsonArray a = new JsonArray();
        for (double v : new double[]{s.x(), s.y(), s.z(), s.yaw(), s.pitch()}) a.add(v);
        return a;
    }

    /** The server wants what they steer to be here. As with a teleport, nothing counts until the game knows. */
    private void corrected(Host.Spot to) {
        JsonObject e = new JsonObject();
        synchronized (inputs) {
            waiting = true;
            inputs.removeIf(MinecraftSession::moves);
            e.addProperty("id", ++teleport);
        }
        e.add("at", at(to));
        host.tell(id, "vehicle", e, true);
    }

    // ---- what's said ----

    private static String text(Component c) {
        String s = c == null ? "" : PlainTextComponentSerializer.plainText().serialize(c).replaceAll("\u00a7.", "").strip();
        return s.length() > 400 ? s.substring(0, 400) : s;
    }

    /** False if the chat is being flooded, by a plugin for example. */
    private synchronized boolean room() {
        long now = System.nanoTime();
        allowance = Math.min(20, allowance + (now - saidAt) / 1e9 * 4);
        saidAt = now;
        if (allowance < 1) return false;
        allowance--;
        return true;
    }

    private void says(String text) {
        if (text.isEmpty() || plugin.chat().hides(text) || !room()) return;
        JsonObject e = new JsonObject();
        e.addProperty("text", text);
        host.tell(id, "system", e, false);
    }

    private void bar(Component c) {
        String text = text(c);
        if (!plugin.chat().hides(text)) bar = text;
    }

    /** Some plugins change this line every tick, and Roblox has to check every new text: once a second will do. */
    private void showBar() {
        String text = bar;
        long now = System.nanoTime();
        if (text == null || now - barAt < 1_000_000_000L) return;
        bar = null;
        barAt = now;
        JsonObject e = new JsonObject();
        e.addProperty("text", text);
        host.tell(id, "bar", e, true);
    }

    private void title(String kind, String text) {
        JsonObject e = new JsonObject();
        e.addProperty("title", text);
        e.addProperty("sub", subtitle);
        e.addProperty("ticks", titleTicks);
        subtitle = "";
        host.tell(id, "title", e, true);
    }

    /** Someone used one of the phrases that work on both sides. */
    void said(int entity, String name, int phrase) {
        JsonObject e = new JsonObject();
        e.addProperty("from", name);
        e.addProperty("e", entity);
        e.addProperty("k", phrase + 1);
        host.tell(id, "said", e, false);
    }

    /** Someone on Minecraft typed something. */
    void heard(int entity, String name, String text) {
        if (text.isBlank() || !room()) return;
        JsonObject e = new JsonObject();
        e.addProperty("from", name);
        e.addProperty("e", entity);
        e.addProperty("text", text.length() > 256 ? text.substring(0, 256) : text);
        host.tell(id, "chat", e, false);
    }

    /** The names of the commands this player may use, for Roblox's chat to offer. */
    private void commands(ClientboundCommandsPacket p) {
        JsonArray list = new JsonArray();
        for (int i : p.getNodes()[p.getFirstNodeIndex()].getChildIndices()) {
            String name = p.getNodes()[i].getName();
            if (name != null && name.matches("[A-Za-z0-9_?-]{1,32}") && !plugin.chat().talks(name) && list.size() < 300) list.add(name);
        }
        JsonObject e = new JsonObject();
        e.add("list", list);
        host.tell(id, "commands", e, true);
    }

    private void command(String command) {
        if (command.isBlank()) return;
        if (plugin.chat().talks(command)) windows.say(plugin.chat().bridged() ? "That command doesn't work from Roblox. To talk, just type in the chat." : "Use Roblox's chat to talk, or pick a phrase.");
        else send(new ServerboundChatCommandPacket(command.strip()));
    }

    // ---- what's heard ----

    private void sound(String name, long seed, double x, double y, double z, float volume, float pitch) {
        if (name.startsWith("minecraft:")) name = name.substring(10);
        // Roblox makes the footsteps itself, and has nothing for music and what animals mumble all day.
        if (name.endsWith(".step") || name.contains("ambient") || name.startsWith("music")) return;
        host.sound(name + seed, world, name, x, y, z, volume, pitch);
    }

    private void event(ClientboundLevelEventPacket p) {
        String name = p.getEvent() instanceof LevelEventType t ? t.name() : "";
        float volume = 1;
        if (p.getData() instanceof BreakBlockEventData b) name = "block." + plugin.blocks().name(b.getBlockState()) + ".break";
        else if (name.startsWith("SOUND_")) {
            name = "event." + name.substring(6).toLowerCase(Locale.ROOT);
            volume = 0.6f;
        } else return;
        Vector3i at = p.getPosition();
        sound(name, at.hashCode(), at.getX() + 0.5, at.getY() + 0.5, at.getZ() + 0.5, volume, 1);
    }

    private void enter(PlayerSpawnInfo info) {
        host.forget(id);
        effects.clear();
        screen.entered();
        attributes.clear();
        paced = true;
        plugin.chat().introduce(host);
        windows.entered();
        loaded = false;
        world = info.getWorldName().asString();
        creatures.entered(world, entityId);
        happenings.entered(world);
        synchronized (this) {
            rides = "{}"; // the game forgets it too
        }
        World w = Bukkit.getWorld(NamespacedKey.fromString(world));
        minSection = w.getMinHeight() >> 4;
        sectionCount = (w.getMaxHeight() >> 4) - minSection;
        biomeCount = plugin.biomeCount();
        synchronized (inputs) {
            inputs.clear();
            digging = null;
            waiting = true;
            inWorld = true;
            pressed = 0;
            gliding = false;
            asked = 0;
        }
        JsonObject e = new JsonObject();
        e.addProperty("w", world);
        e.addProperty("e", entityId);
        e.addProperty("mode", info.getGameMode().name().toLowerCase(java.util.Locale.ROOT));
        host.tell(id, "world", e, false);
        time(true);
    }

    /** The time of day. Roblox keeps its own clock going, so it only needs this when that would be wrong. */
    private void time(boolean always) {
        World w = Bukkit.getWorld(NamespacedKey.fromString(world));
        if (w == null) return;
        long now = System.nanoTime(), time = w.getTime();
        double off = Math.abs(time - (toldTime + (now - toldAt) / 5e7) % 24000);
        if (!always && Math.min(off, 24000 - off) < 100) return;
        toldTime = time;
        toldAt = now;
        JsonObject e = new JsonObject();
        e.addProperty("time", time);
        host.tell(id, "time", e, true);
    }

    private void teleported(ClientboundPlayerPositionPacket p) {
        List<PositionElement> rel = p.getRelatives();
        JsonObject e = new JsonObject();
        synchronized (inputs) {
            x = p.getPosition().getX() + (rel.contains(PositionElement.X) ? x : 0);
            y = p.getPosition().getY() + (rel.contains(PositionElement.Y) ? y : 0);
            z = p.getPosition().getZ() + (rel.contains(PositionElement.Z) ? z : 0);
            yaw = p.getYRot() + (rel.contains(PositionElement.Y_ROT) ? yaw : 0);
            pitch = p.getXRot() + (rel.contains(PositionElement.X_ROT) ? pitch : 0);
            waiting = true;
            teleport++;
            inputs.removeIf(MinecraftSession::moves); // they were made before this
            // The answer carries the position, so no move goes with it. It also has to wait for a server tick:
            // Paper compares it with where the player was when the tick began, and an instant answer looks like
            // a jump, which teleports them again, and so on (Geyser waits for the same reason).
            Runnable accept = accept(p.getId(), x, y, z, yaw, pitch);
            if (plugin.isEnabled()) Bukkit.getGlobalRegionScheduler().runDelayed(plugin, t -> accept.run(), 2);
            e.addProperty("id", teleport);
            JsonArray at = new JsonArray();
            for (double v : new double[]{x, y, z, yaw, pitch}) at.add(v);
            e.add("at", at);
        }
        host.tell(id, "teleport", e, true);
    }

    private Runnable accept(int teleportId, double x, double y, double z, float yaw, float pitch) {
        return () -> {
            synchronized (inputs) {
                send(new ServerboundAcceptTeleportationPacket(teleportId, x, y, z, yaw, pitch));
                if (loaded) return;
                loaded = true;
                send(ServerboundPlayerLoadedPacket.INSTANCE);
            }
        };
    }

    private void push(Vector3d v, boolean more) {
        JsonObject e = new JsonObject();
        if (more) e.addProperty("more", 1); // on top of how they were moving
        JsonArray a = new JsonArray();
        a.add(v.getX());
        a.add(v.getY());
        a.add(v.getZ());
        e.add("v", a);
        host.tell(id, "push", e, true);
    }

    private void chunk(ClientboundLevelChunkWithLightPacket p) {
        if (host.shares(id, new Host.ChunkKey(world, p.getX(), p.getZ()))) return;
        int[][] sections = new int[sectionCount][];
        ByteBuf buf = Unpooled.wrappedBuffer(p.getChunkData());
        for (int i = 0; i < sectionCount; i++) {
            ChunkSection section = MinecraftTypes.readChunkSection(buf, plugin.blocks().stateCount, biomeCount);
            if (section.isBlockCountEmpty()) continue;
            int[] states = new int[4096];
            int at = 0;
            for (int sy = 0; sy < 16; sy++) for (int sz = 0; sz < 16; sz++) for (int sx = 0; sx < 16; sx++) states[at++] = section.getBlock(sx, sy, sz);
            sections[i] = states;
        }
        Map<Host.Place, String> signs = new HashMap<>();
        List<Host.Place> beacons = new ArrayList<>();
        for (BlockEntityInfo b : p.getBlockEntities()) {
            Host.Place at = new Host.Place((p.getX() << 4) + (b.getX() & 15), b.getY(), (p.getZ() << 4) + (b.getZ() & 15));
            if (b.getType() == BlockEntityType.BEACON) beacons.add(at);
            if (!about(b.getType())) continue;
            String says = says(at, b.getNbt());
            if (says != null) signs.put(at, says);
        }
        host.chunk(id, new Host.ChunkKey(world, p.getX(), p.getZ()), minSection, sections, signs, beacons);
    }

    private void change(BlockChangeEntry c) {
        host.block(world, c.getPosition().getX(), c.getPosition().getY(), c.getPosition().getZ(), c.getBlock());
    }

    @Override
    public void disconnected(DisconnectedEvent event) {
        String reason = PlainTextComponentSerializer.plainText().serialize(event.getReason());
        if (!closed) plugin.getLogger().log(Level.INFO, who.username() + " (Roblox) left: " + reason, event.getCause());
        closed = true;
        plugin.gone(this);
        host.ended(id, this, reason);
    }
}
