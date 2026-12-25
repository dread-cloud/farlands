package dev.farlands.plugin;

import dev.farlands.bridge.Gateway;
import dev.farlands.bridge.Host;
import dev.farlands.bridge.PlayerLink;
import dev.farlands.bridge.RobloxIdentity;
import io.papermc.paper.registry.RegistryAccess;
import io.papermc.paper.registry.RegistryKey;
import java.security.SecureRandom;
import java.util.Base64;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import java.util.function.IntConsumer;
import java.util.logging.Level;
import org.bukkit.Bukkit;
import org.bukkit.GameMode;
import org.bukkit.entity.Entity;
import org.bukkit.entity.Player;
import org.bukkit.NamespacedKey;
import org.bukkit.attribute.Attribute;
import org.bukkit.attribute.AttributeInstance;
import org.bukkit.attribute.AttributeModifier;
import org.bukkit.event.EventHandler;
import org.bukkit.event.EventPriority;
import org.bukkit.event.Listener;
import org.bukkit.event.inventory.InventoryOpenEvent;
import org.bukkit.event.inventory.InventoryType;
import org.bukkit.event.player.PlayerJoinEvent;
import org.bukkit.event.server.ServerLoadEvent;
import org.bukkit.inventory.DoubleChestInventory;
import org.bukkit.plugin.java.JavaPlugin;
import org.cloudburstmc.math.vector.Vector3i;
import org.geysermc.mcprotocollib.protocol.codec.MinecraftCodec;

public final class FarlandsPlugin extends JavaPlugin implements Listener {
    private final Set<MinecraftSession> sessions = ConcurrentHashMap.newKeySet();
    private ServerBlocks blocks;
    private Chat chat;
    private LocalJoin join;
    private Gateway gateway;
    private ScheduledExecutorService clock;
    private int biomeCount;

    @Override
    public void onEnable() {
        saveDefaultConfig();
        int ours = MinecraftCodec.CODEC.getProtocolVersion();
        @SuppressWarnings("deprecation") int theirs = Bukkit.getUnsafe().getProtocolVersion();
        if (ours != theirs) {
            getLogger().severe("This version of Farlands is for Minecraft " + MinecraftCodec.CODEC.getMinecraftVersion()
                    + ", but this server runs " + Bukkit.getMinecraftVersion() + ". Farlands is off.");
            getServer().getPluginManager().disablePlugin(this);
            return;
        }
        getServer().getPluginManager().registerEvents(this, this);
    }

    /** Roblox shows no locator bar, and telling everyone where everyone is costs the server a lot in a crowd. */
    @EventHandler
    public void onJoin(PlayerJoinEvent event) {
        if (!RobloxIdentity.isRoblox(event.getPlayer().getUniqueId())) return;
        AttributeInstance range = event.getPlayer().getAttribute(Attribute.WAYPOINT_RECEIVE_RANGE);
        NamespacedKey key = new NamespacedKey(this, "no_locator_bar");
        if (range != null && range.getModifier(key) == null) {
            range.addTransientModifier(new AttributeModifier(key, -1, AttributeModifier.Operation.MULTIPLY_SCALAR_1));
        }
    }

    /** Menus made by plugins aren't anywhere in the world. Taps on those mean "press this", not "give me this". */
    @EventHandler(priority = EventPriority.MONITOR, ignoreCancelled = true)
    public void onOpen(InventoryOpenEvent event) {
        UUID player = event.getPlayer().getUniqueId();
        if (!RobloxIdentity.isRoblox(player)) return;
        InventoryType type = event.getInventory().getType();
        boolean menu = event.getInventory().getLocation() == null
                && (type == InventoryType.CHEST || type == InventoryType.HOPPER || type == InventoryType.DISPENSER || type == InventoryType.DROPPER)
                && !(event.getInventory().getHolder(false) instanceof Entity) && !(event.getInventory() instanceof DoubleChestInventory);
        for (MinecraftSession s : sessions) if (s.uuid().equals(player)) s.opening(menu);
    }

    /** The server only starts listening, and other plugins only finish loading, just before this. */
    @EventHandler
    public void onLoad(ServerLoadEvent event) {
        if (gateway != null) return;
        String secret = getConfig().getString("secret", "");
        if (secret.isBlank()) {
            byte[] random = new byte[32];
            new SecureRandom().nextBytes(random);
            secret = Base64.getUrlEncoder().withoutPadding().encodeToString(random);
            getConfig().set("secret", secret);
            saveConfig();
            getLogger().info("Made a new secret in plugins/Farlands/config.yml. The Roblox game needs it.");
        }
        try {
            long t0 = System.nanoTime();
            blocks = new ServerBlocks();
            biomeCount = (int) RegistryAccess.registryAccess().getRegistry(RegistryKey.BIOME).stream().count();
            join = new LocalJoin();
            chat = new Chat(getConfig(), sessions, getLogger());
            getServer().getPluginManager().registerEvents(chat, this);
            gateway = new Gateway(new Gateway.Settings(getConfig().getString("bind", "127.0.0.1"), getConfig().getInt("port", 8790), secret,
                    getConfig().getInt("max-roblox-servers", 10), getConfig().getInt("max-players-per-roblox-server", 50)),
                    this::connect, blocks, getLogger());
            clock = Executors.newSingleThreadScheduledExecutor(Thread.ofPlatform().name("farlands-tick").daemon(true).factory());
            clock.scheduleAtFixedRate(this::tick, 50, 50, TimeUnit.MILLISECONDS);
            clock.scheduleAtFixedRate(() -> gateway.expire(), 1, 1, TimeUnit.SECONDS);
            getLogger().info("Ready for Roblox servers on port " + gateway.port() + " (" + blocks.stateCount + " block states read in "
                    + (System.nanoTime() - t0) / 1_000_000 + " ms).");
        } catch (Exception e) {
            getLogger().log(Level.SEVERE, "Farlands couldn't start and is off. Is this Paper " + MinecraftCodec.CODEC.getMinecraftVersion() + "?", e);
            getServer().getPluginManager().disablePlugin(this);
        }
    }

    private PlayerLink connect(Host host, RobloxIdentity who) {
        MinecraftSession s = new MinecraftSession(this, host, who, join, getConfig().getInt("view-distance", 4));
        sessions.add(s);
        Thread.startVirtualThread(s::connect);
        return s;
    }

    private void tick() {
        for (MinecraftSession s : sessions) {
            try {
                s.tick();
            } catch (RuntimeException e) {
                getLogger().log(Level.WARNING, "A Roblox player's tick failed", e);
            }
        }
    }

    void gone(MinecraftSession s) {
        sessions.remove(s);
    }

    ServerBlocks blocks() {
        return blocks;
    }

    Chat chat() {
        return chat;
    }

    /** Says it as if they'd typed it here, so chat plugins treat it like anyone else's. {@code typed}: not a phrase. */
    void speak(UUID who, String text, boolean typed) {
        Player p = Bukkit.getPlayer(who);
        if (p == null || text.startsWith("/")) return; // Bukkit would run that as a command
        p.getScheduler().run(this, task -> {
            chat.saying(who, typed ? text : null);
            p.chat(text);
        }, null);
    }

    int biomeCount() {
        return biomeCount;
    }

    String prefix() {
        return getConfig().getString("username-prefix", "+");
    }

    /** Asks the server, on its own thread, how many ticks this player needs to break this block. */
    void breakTicks(UUID who, Vector3i at, IntConsumer then) {
        Player p = Bukkit.getPlayer(who);
        if (p == null) return;
        p.getScheduler().run(this, task -> {
            if (p.getGameMode() == GameMode.CREATIVE) {
                then.accept(0);
                return;
            }
            float perTick = p.getWorld().getBlockAt(at.getX(), at.getY(), at.getZ()).getBreakSpeed(p);
            if (perTick > 0) then.accept(perTick >= 1 ? 0 : (int) Math.ceil(1 / perTick)); // 0 or less: can't be broken
        }, null);
    }

    @Override
    public void onDisable() {
        if (clock != null) clock.shutdownNow();
        if (gateway != null) gateway.close();
        if (join != null) join.close();
    }
}
