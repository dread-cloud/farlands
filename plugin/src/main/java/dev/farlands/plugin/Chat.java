package dev.farlands.plugin;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import dev.farlands.bridge.Host;
import dev.farlands.bridge.RobloxIdentity;
import io.papermc.paper.event.player.AsyncChatEvent;
import java.util.ArrayList;
import java.util.Collection;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.regex.Pattern;
import java.util.regex.PatternSyntaxException;
import net.kyori.adventure.audience.Audience;
import net.kyori.adventure.text.Component;
import net.kyori.adventure.text.serializer.plain.PlainTextComponentSerializer;
import org.bukkit.Bukkit;
import org.bukkit.command.Command;
import org.bukkit.configuration.file.FileConfiguration;
import org.bukkit.entity.Player;
import org.bukkit.event.EventHandler;
import org.bukkit.event.EventPriority;
import org.bukkit.event.Listener;
import org.bukkit.event.player.PlayerCommandPreprocessEvent;
import org.bukkit.event.player.PlayerQuitEvent;

/**
 * What may be said between Minecraft and Roblox. Roblox wants every conversation its players have to go through its
 * own chat, which checks ages and filters words, and takes games down that carry one around it. So Roblox players
 * talk to each other in Roblox's chat, and with Minecraft's players through a fixed list of phrases. What the
 * server itself says (joins, deaths, announcements) does go to Roblox, but not what other players typed.
 */
final class Chat implements Listener {
    private static final long REMEMBER_NANOS = 10_000_000_000L;

    private final Collection<MinecraftSession> sessions;
    private final List<String> phrases;
    private final List<Pattern> hidden = new ArrayList<>();
    private final Set<String> blocked = new HashSet<>();
    private final boolean explain;
    private final Map<String, Long> typed = new ConcurrentHashMap<>(); // by Minecraft's players, lately
    private final Set<UUID> told = ConcurrentHashMap.newKeySet();

    Chat(FileConfiguration config, Collection<MinecraftSession> sessions, java.util.logging.Logger log) {
        this.sessions = sessions;
        phrases = config.getStringList("phrases").stream().map(String::strip).filter(p -> !p.isEmpty()).limit(24).toList();
        for (String c : config.getStringList("blocked-commands")) blocked.add(c.toLowerCase(Locale.ROOT));
        for (String p : config.getStringList("hidden-messages")) {
            try {
                hidden.add(Pattern.compile(p, Pattern.CASE_INSENSITIVE));
            } catch (PatternSyntaxException e) {
                log.warning("hidden-messages in config.yml has a pattern that doesn't work: " + e.getMessage());
            }
        }
        explain = config.getBoolean("explain-chat", true);
    }

    String phrase(int n) {
        return n >= 0 && n < phrases.size() ? phrases.get(n) : null;
    }

    /** The phrases, once per Roblox server. */
    void introduce(Host host) {
        host.once("phrases", () -> {
            JsonObject e = new JsonObject();
            JsonArray list = new JsonArray();
            phrases.forEach(list::add);
            e.add("list", list);
            return List.of(e);
        });
    }

    /** Whether a command from Roblox would let its player talk around Roblox's chat. */
    boolean talks(String command) {
        String label = command.strip().split("\\s+", 2)[0].toLowerCase(Locale.ROOT);
        label = label.substring(label.indexOf(':') + 1);
        if (blocked.contains(label)) return true;
        Command c = Bukkit.getCommandMap().getCommand(label);
        return c != null && (blocked.contains(c.getName().toLowerCase(Locale.ROOT)) || c.getAliases().stream().anyMatch(a -> blocked.contains(a.toLowerCase(Locale.ROOT))));
    }

    /** Whether something the server says is really a player talking, as chat plugins send it. */
    boolean hides(String message) {
        for (Pattern p : hidden) if (p.matcher(message).find()) return true;
        long now = System.nanoTime();
        typed.values().removeIf(t -> now - t > REMEMBER_NANOS);
        String m = letters(message);
        for (String t : typed.keySet()) if (m.endsWith(t)) return true;
        return false;
    }

    private static String letters(String s) {
        StringBuilder out = new StringBuilder(s.length());
        s.codePoints().filter(Character::isLetterOrDigit).forEach(c -> out.appendCodePoint(Character.toLowerCase(c)));
        return out.isEmpty() ? s.strip() : out.toString();
    }

    private void remember(String text) {
        String t = letters(text);
        if (!t.isEmpty()) typed.put(t, System.nanoTime());
    }

    /** Before any chat plugin gets to change it, or to cancel it and send its own. */
    @EventHandler(priority = EventPriority.LOWEST)
    public void onTyped(AsyncChatEvent event) {
        String text = PlainTextComponentSerializer.plainText().serialize(event.message());
        if (index(text) < 0) remember(text);
    }

    @EventHandler(priority = EventPriority.MONITOR)
    public void onCommand(PlayerCommandPreprocessEvent event) {
        String[] parts = event.getMessage().substring(1).split("\\s+", 3);
        if (parts.length < 2 || !talks(parts[0])) return;
        remember(parts[parts.length - 1]); // /msg name text
        remember(event.getMessage().substring(1 + parts[0].length())); // /r text
    }

    @EventHandler(priority = EventPriority.MONITOR, ignoreCancelled = true)
    public void onChat(AsyncChatEvent event) {
        if (sessions.isEmpty()) return;
        Player from = event.getPlayer();
        int n = index(PlainTextComponentSerializer.plainText().serialize(event.message()));
        if (n >= 0) {
            Set<UUID> audience = new HashSet<>();
            for (Audience a : event.viewers()) if (a instanceof Player p) audience.add(p.getUniqueId());
            for (MinecraftSession s : sessions) if (audience.contains(s.uuid())) s.said(from.getEntityId(), from.getName(), n);
        } else if (explain && !RobloxIdentity.isRoblox(from.getUniqueId()) && told.add(from.getUniqueId())) {
            from.sendMessage(Component.text("Players on Roblox can't read this chat. They do see these: " + String.join("  ", phrases)));
        }
    }

    @EventHandler
    public void onQuit(PlayerQuitEvent event) {
        told.remove(event.getPlayer().getUniqueId());
    }

    private int index(String text) {
        for (int i = 0; i < phrases.size(); i++) if (letters(phrases.get(i)).equals(letters(text))) return i;
        return -1;
    }
}
