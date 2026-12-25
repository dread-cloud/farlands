package dev.farlands.plugin;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import dev.farlands.bridge.Host;
import dev.farlands.bridge.PlayerLink;
import dev.farlands.bridge.RobloxIdentity;
import dev.farlands.plugin.net.LocalSession;
import io.netty.buffer.ByteBuf;
import io.netty.buffer.Unpooled;
import java.util.ArrayDeque;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.Executors;
import java.util.logging.Level;
import net.kyori.adventure.text.serializer.plain.PlainTextComponentSerializer;
import org.bukkit.Bukkit;
import org.bukkit.NamespacedKey;
import org.bukkit.World;
import org.cloudburstmc.math.vector.Vector3d;
import org.cloudburstmc.math.vector.Vector3i;
import org.geysermc.mcprotocollib.network.Session;
import org.geysermc.mcprotocollib.network.event.session.DisconnectedEvent;
import org.geysermc.mcprotocollib.network.event.session.SessionAdapter;
import org.geysermc.mcprotocollib.network.packet.Packet;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.level.ClientboundSetTimePacket;
import org.geysermc.mcprotocollib.auth.GameProfile;
import org.geysermc.mcprotocollib.protocol.MinecraftConstants;
import org.geysermc.mcprotocollib.protocol.MinecraftProtocol;
import org.geysermc.mcprotocollib.protocol.codec.MinecraftTypes;
import org.geysermc.mcprotocollib.protocol.data.game.ClientCommand;
import org.geysermc.mcprotocollib.protocol.data.game.PlayerListEntry;
import org.geysermc.mcprotocollib.protocol.data.game.chunk.ChunkSection;
import org.geysermc.mcprotocollib.protocol.data.game.entity.object.Direction;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.Hand;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.HandPreference;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.PlayerAction;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.PlayerSpawnInfo;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.PlayerState;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.PositionElement;
import org.geysermc.mcprotocollib.protocol.data.game.item.ItemStack;
import org.geysermc.mcprotocollib.protocol.data.game.level.block.BlockChangeEntry;
import org.geysermc.mcprotocollib.protocol.data.game.setting.ChatVisibility;
import org.geysermc.mcprotocollib.protocol.data.game.setting.ParticleStatus;
import org.geysermc.mcprotocollib.protocol.data.game.setting.SkinPart;
import org.geysermc.mcprotocollib.protocol.packet.common.serverbound.ServerboundClientInformationPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundLoginPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundPlayerInfoUpdatePacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundRespawnPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.entity.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.entity.player.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.inventory.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.level.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.serverbound.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.serverbound.level.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.serverbound.player.*;

/**
 * One Roblox player, joined to the server as a normal Java client would be. Packets come in on the
 * session's own thread; inputs are played back one server tick at a time by {@link #tick()}.
 */
final class MinecraftSession extends SessionAdapter implements PlayerLink {
    private static final int HOTBAR_START = 36;
    /** More waiting movement than this and we play two per tick to catch up (Paper allows short bursts). */
    private static final int BACKLOG = 6;

    private final FarlandsPlugin plugin;
    private final Host host;
    private final RobloxIdentity who;
    private final String id;
    private final LocalSession session;

    // Session thread only.
    private final Map<Integer, Host.Spot> entities = new HashMap<>();
    private final Map<UUID, String> names = new HashMap<>();
    private int minSection;
    private int sectionCount;
    private int biomeCount;
    private long toldTime;
    private long toldAt;
    private boolean loaded;

    // Guarded by itself.
    private final ItemStack[] hotbar = new ItemStack[9];

    // Guarded by `inputs`.
    private final ArrayDeque<JsonArray> inputs = new ArrayDeque<>();
    private boolean inWorld;
    private int teleport; // counts up; movement is ignored until Roblox confirms the newest
    private boolean waiting = true;
    private double x, y, z;
    private float yaw, pitch;
    private int flags;
    private Vector3i digging;
    private Direction digFace;
    private int digTicks = -1; // -1: not known yet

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
        boolean dropped;
        synchronized (inputs) {
            if (!inWorld || !loaded || closed) return;
            long moves = inputs.stream().filter(i -> i.get(0).getAsString().equals("move")).count();
            int steps = moves > BACKLOG ? 2 : 1;
            dropped = inputs.stream().anyMatch(i -> i.get(0).getAsString().equals("drop"));
            for (int i = 0; i < steps; i++) {
                while (!inputs.isEmpty()) {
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
        if (dropped) tellHotbar();
    }

    /** @return whether it was a movement */
    private boolean play(JsonArray in) {
        switch (in.get(0).getAsString()) {
            case "move" -> {
                if (waiting) return false;
                x = in.get(1).getAsDouble();
                y = in.get(2).getAsDouble();
                z = in.get(3).getAsDouble();
                yaw = in.get(4).getAsFloat();
                pitch = Math.clamp(in.get(5).getAsFloat(), -90f, 90f);
                int f = in.get(6).getAsInt(); // 1 on ground, 2 sneak, 4 sprint, 8 against a wall
                if (((f ^ flags) & 2) != 0) send(new ServerboundPlayerInputPacket(false, false, false, false, false, (f & 2) != 0, (f & 4) != 0));
                if (((f ^ flags) & 4) != 0) send(new ServerboundPlayerCommandPacket(entityId, (f & 4) != 0 ? PlayerState.START_SPRINTING : PlayerState.STOP_SPRINTING));
                flags = f;
                send(new ServerboundMovePlayerPosRotPacket((f & 1) != 0, (f & 8) != 0, x, y, z, yaw, pitch));
                return true;
            }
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
            case "use" -> {
                send(new ServerboundUseItemOnPacket(block(in), Direction.VALUES[in.get(4).getAsInt()], Hand.MAIN_HAND,
                        in.get(5).getAsFloat(), in.get(6).getAsFloat(), in.get(7).getAsFloat(), false, false, ++sequence));
                send(ServerboundPunchPacket.INSTANCE);
            }
            case "hit" -> { // Minecraft checks the reach and how long since the last one
                send(new ServerboundAttackPacket(in.get(1).getAsInt()));
                send(ServerboundPunchPacket.INSTANCE);
            }
            case "interact" -> send(new ServerboundInteractPacket(in.get(1).getAsInt(), Hand.MAIN_HAND, Vector3d.from(0, 0.5, 0), (flags & 2) != 0));
            case "item" -> send(new ServerboundUseItemPacket(Hand.MAIN_HAND, ++sequence, yaw, pitch));
            case "release" -> send(new ServerboundPlayerActionPacket(PlayerAction.RELEASE_USE_ITEM, Vector3i.ZERO, Direction.DOWN, 0));
            case "drop" -> {
                boolean all = in.get(1).getAsInt() == 1;
                send(new ServerboundPlayerActionPacket(all ? PlayerAction.DROP_ITEM_STACK : PlayerAction.DROP_ITEM, Vector3i.ZERO, Direction.DOWN, 0));
                synchronized (hotbar) { // Minecraft expects its players to take it out themselves, and doesn't mention it
                    ItemStack i = hotbar[held];
                    hotbar[held] = i == null || all || i.getAmount() <= 1 ? null : new ItemStack(i.getId(), i.getAmount() - 1, i.getDataComponentsPatch());
                }
            }
            case "swap" -> send(new ServerboundPlayerActionPacket(PlayerAction.SWAP_HANDS, Vector3i.ZERO, Direction.DOWN, 0));
            default -> {
            }
        }
        return false;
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

    // ---- from Minecraft ----

    @Override
    public void packetReceived(Session s, Packet packet) {
        try {
            receive(packet);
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
            case ClientboundRotateHeadPacket p -> moved(p.getEntityId(), 0, 0, 0, p.getHeadYaw(), null);
            case ClientboundEntityPositionSyncPacket p -> {
                Vector3d at = p.getEndPosition() != null ? p.getEndPosition()
                        : p.getSteps() != null && !p.getSteps().isEmpty() ? p.getSteps().getLast().position() : null;
                if (at != null) placed(p.getId(), at, p.getYRot(), p.getXRot());
            }
            case ClientboundTeleportEntityPacket p -> {
                if (p.getRelatives().isEmpty()) placed(p.getId(), p.getPosition(), p.getYRot(), p.getXRot());
            }
            case ClientboundAddEntityPacket p -> {
                Host.Spot at = new Host.Spot(p.getX(), p.getY(), p.getZ(), p.getHeadYaw(), p.getPitch());
                entities.put(p.getEntityId(), at);
                String type = p.getType().name().toLowerCase(java.util.Locale.ROOT);
                float[] size = plugin.blocks().size(type);
                host.spawn(id, world, p.getEntityId(), type, names.get(p.getUuid()), size[0], size[1], at);
            }
            case ClientboundRemoveEntitiesPacket p -> {
                for (int e : p.getEntityIds()) {
                    entities.remove(e);
                    host.despawn(id, e);
                }
            }
            case ClientboundPlayerInfoUpdatePacket p -> {
                for (PlayerListEntry e : p.getEntries()) {
                    if (e.getProfile() != null && e.getProfile().getName() != null) names.put(e.getProfileId(), e.getProfile().getName());
                }
            }

            case ClientboundPlayerPositionPacket p -> teleported(p);
            case ClientboundSetEntityMotionPacket p -> {
                if (p.getEntityId() == entityId) push(p.getMovement());
            }
            case ClientboundSetHealthPacket p -> {
                JsonObject e = new JsonObject();
                e.addProperty("health", p.getHealth());
                e.addProperty("food", p.getFood());
                host.tell(id, "health", e, true);
            }
            case ClientboundContainerSetContentPacket p -> {
                if (p.getContainerId() != 0) return;
                synchronized (hotbar) {
                    for (int i = 0; i < 9 && HOTBAR_START + i < p.getItems().length; i++) hotbar[i] = p.getItems()[HOTBAR_START + i];
                }
                tellHotbar();
            }
            case ClientboundContainerSetSlotPacket p -> {
                if (p.getContainerId() == 0 && p.getSlot() >= HOTBAR_START && p.getSlot() < HOTBAR_START + 9) {
                    synchronized (hotbar) {
                        hotbar[p.getSlot() - HOTBAR_START] = p.getItem();
                    }
                    tellHotbar();
                }
            }
            case ClientboundSetPlayerInventoryPacket p -> {
                if (p.getSlot() < 9) {
                    synchronized (hotbar) {
                        hotbar[p.getSlot()] = p.getContents();
                    }
                    tellHotbar();
                }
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
                        HandPreference.RIGHT_HAND, false, true, ParticleStatus.MINIMAL));
                enter(p.getCommonPlayerSpawnInfo());
            }
            case ClientboundSetTimePacket ignored -> time(false);
            case ClientboundRespawnPacket p -> enter(p.getCommonPlayerSpawnInfo());
            default -> {
            }
        }
    }

    private void enter(PlayerSpawnInfo info) {
        host.forget(id);
        entities.clear();
        loaded = false;
        world = info.getWorldName().asString();
        World w = Bukkit.getWorld(NamespacedKey.fromString(world));
        minSection = w.getMinHeight() >> 4;
        sectionCount = (w.getMaxHeight() >> 4) - minSection;
        biomeCount = plugin.biomeCount();
        synchronized (inputs) {
            inputs.clear();
            digging = null;
            waiting = true;
            inWorld = true;
            flags = 0;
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
            inputs.removeIf(i -> i.get(0).getAsString().equals("move")); // they were made before this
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

    private void push(Vector3d v) {
        JsonObject e = new JsonObject();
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
        host.chunk(id, new Host.ChunkKey(world, p.getX(), p.getZ()), minSection, sections);
    }

    private void change(BlockChangeEntry c) {
        host.block(world, c.getPosition().getX(), c.getPosition().getY(), c.getPosition().getZ(), c.getBlock());
    }

    private void moved(int entity, double dx, double dy, double dz, Float yaw, Float pitch) {
        Host.Spot o = entities.get(entity);
        if (o == null) return;
        Host.Spot n = new Host.Spot(o.x() + dx, o.y() + dy, o.z() + dz, yaw == null ? o.yaw() : yaw, pitch == null ? o.pitch() : pitch);
        entities.put(entity, n);
        host.move(id, entity, n);
    }

    private void placed(int entity, Vector3d at, float yaw, float pitch) {
        if (!entities.containsKey(entity)) return;
        Host.Spot n = new Host.Spot(at.getX(), at.getY(), at.getZ(), yaw, pitch);
        entities.put(entity, n);
        host.move(id, entity, n);
    }

    private void tellHotbar() {
        ItemStack[] now;
        synchronized (hotbar) {
            now = hotbar.clone();
        }
        JsonArray items = new JsonArray();
        for (ItemStack i : now) {
            JsonArray one = new JsonArray();
            if (i != null) {
                one.add(plugin.blocks().item(i.getId()));
                one.add(i.getAmount());
                int block = plugin.blocks().blockOf(i.getId());
                if (block != 0) host.describe(block);
                one.add(block);
                one.add(plugin.blocks().held(i.getId()) ? 1 : 0);
            }
            items.add(one);
        }
        JsonObject e = new JsonObject();
        e.add("items", items);
        host.tell(id, "hotbar", e, true);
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
