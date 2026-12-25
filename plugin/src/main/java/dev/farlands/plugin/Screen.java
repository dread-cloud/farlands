package dev.farlands.plugin;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import dev.farlands.bridge.Host;
import java.util.ArrayList;
import java.util.Collection;
import java.util.Comparator;
import java.util.EnumMap;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.function.Consumer;
import net.kyori.adventure.text.Component;
import net.kyori.adventure.text.format.NamedTextColor;
import org.bukkit.NamespacedKey;
import org.bukkit.Registry;
import org.bukkit.potion.PotionEffectType;
import org.geysermc.mcprotocollib.network.packet.Packet;
import org.geysermc.mcprotocollib.protocol.data.game.BossBarColor;
import org.geysermc.mcprotocollib.protocol.data.game.BossBarDivision;
import org.geysermc.mcprotocollib.protocol.data.game.PlayerListEntry;
import org.geysermc.mcprotocollib.protocol.data.game.PlayerListEntryAction;
import org.geysermc.mcprotocollib.protocol.data.game.advancement.Advancement;
import org.geysermc.mcprotocollib.protocol.data.game.chat.numbers.BlankFormat;
import org.geysermc.mcprotocollib.protocol.data.game.chat.numbers.FixedFormat;
import org.geysermc.mcprotocollib.protocol.data.game.chat.numbers.NumberFormat;
import org.geysermc.mcprotocollib.protocol.data.game.entity.Effect;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.GameMode;
import org.geysermc.mcprotocollib.protocol.data.game.item.ItemStack;
import org.geysermc.mcprotocollib.protocol.data.game.scoreboard.NameTagVisibility;
import org.geysermc.mcprotocollib.protocol.data.game.scoreboard.ScoreboardPosition;
import org.geysermc.mcprotocollib.protocol.data.game.scoreboard.TeamColor;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.scoreboard.*;

/**
 * What's on one player's screen besides the world: boss bars, the scoreboard at the side, the list of players,
 * how they're doing, effects and advancements. Packets change what's kept here; {@link #flush} sends what's
 * different, not too often, because Roblox has to check every new text.
 */
final class Screen {
    private static final long SECOND = 1_000_000_000L;
    private static final int MOST_LINES = 15, MOST_LISTED = 80, MOST_BARS = 6; // as many as Minecraft shows

    private static final class Bar {
        Component title;
        float part;
        BossBarColor color;
        BossBarDivision division;
        boolean dark, fog;
    }

    private record Objective(Component title, NumberFormat format) {
    }

    private record Score(int value, Component name, NumberFormat format) {
    }

    private record Team(String name, Component prefix, Component suffix, NameTagVisibility tags, TeamColor color) {
    }

    private static final class Person {
        String name = "";
        boolean listed, ghost;
        int ping, order;
        Component shown;
    }

    private record Lasting(int level, long until, boolean ambient, boolean shown) { // until: 0 for as long as it takes
    }

    /** One kind of message: when it was last sent and what it said. */
    private final class Told {
        private final String type;
        private final long pause;
        private String last;
        private long at = System.nanoTime() - 10 * SECOND;

        Told(String type, long pause) {
            this.type = type;
            this.pause = pause;
        }

        boolean soon() {
            return System.nanoTime() - at < pause;
        }

        void tell(JsonObject e) {
            String now = e.toString();
            if (now.equals(last)) return;
            last = now;
            at = System.nanoTime();
            host.tell(id, type, e, true);
        }
    }

    private final ServerBlocks blocks;
    private final Host host;
    private final String id, me;
    /** Told whose names may look different now. */
    private final Consumer<Collection<String>> renamed;

    private final Map<UUID, Bar> bars = new LinkedHashMap<>();
    private final Map<String, Objective> objectives = new HashMap<>();
    private final Map<ScoreboardPosition, String> places = new EnumMap<>(ScoreboardPosition.class);
    private final Map<String, Map<String, Score>> scores = new HashMap<>(); // by objective, then whose
    private final Map<String, Team> teams = new HashMap<>();
    private final Map<String, String> members = new HashMap<>(); // who's in which
    private final Map<UUID, Person> people = new HashMap<>();
    private Component header, footer;
    private final Map<Effect, Lasting> effects = new EnumMap<>(Effect.class);
    private final Map<String, Advancement> advancements = new LinkedHashMap<>();
    private final Map<String, Map<String, Long>> progress = new HashMap<>();
    private final Set<String> done = new HashSet<>();

    private boolean burns;
    private double most = 20, armor, swift = 4, hits = 3, digs = 4.5;
    private float extra;
    private int air = 300, frozen;
    private int watching; // 1: the list of players, 2: advancements

    private final Told bosses = new Told("bosses", SECOND / 4), side = new Told("side", SECOND), list = new Told("list", SECOND), feats = new Told("feats", SECOND),
            body = new Told("body", 0), magic = new Told("effects", 0);
    private long titled; // when a boss bar last got a new title
    private Map<UUID, Component> titles = Map.of();

    Screen(ServerBlocks blocks, Host host, String id, String me, Consumer<Collection<String>> renamed) {
        this.blocks = blocks;
        this.host = host;
        this.id = id;
        this.me = me;
        this.renamed = renamed;
    }

    /** They were put in a world, new or the same. Effects and the like are told again. */
    synchronized void entered() {
        effects.clear();
        extra = 0;
        air = 300;
        frozen = 0;
        body.last = magic.last = null;
    }

    synchronized void watch(int what) {
        watching = what;
        list.last = feats.last = null;
    }

    // ---- from Minecraft ----

    synchronized void receive(Packet packet) {
        switch (packet) {
            case ClientboundBossEventPacket p -> boss(p);
            case ClientboundSetObjectivePacket p -> {
                switch (p.getAction()) {
                    case ADD, UPDATE -> objectives.put(p.getName(), new Objective(p.getDisplayName(), p.getNumberFormat()));
                    case REMOVE -> {
                        objectives.remove(p.getName());
                        scores.remove(p.getName());
                        places.values().removeIf(p.getName()::equals);
                    }
                }
                if (p.getName().equals(places.get(ScoreboardPosition.BELOW_NAME)) || p.getAction() == org.geysermc.mcprotocollib.protocol.data.game.scoreboard.ObjectiveAction.REMOVE) renamed.accept(null);
            }
            case ClientboundSetDisplayObjectivePacket p -> {
                if (p.getName() == null || p.getName().isEmpty()) places.remove(p.getPosition());
                else places.put(p.getPosition(), p.getName());
                if (p.getPosition() == ScoreboardPosition.BELOW_NAME) renamed.accept(null);
            }
            case ClientboundSetScorePacket p -> {
                scores.computeIfAbsent(p.getObjective(), k -> new HashMap<>()).put(p.getOwner(), new Score(p.getValue(), p.getDisplay(), p.getNumberFormat()));
                if (p.getObjective().equals(places.get(ScoreboardPosition.BELOW_NAME))) renamed.accept(List.of(p.getOwner()));
            }
            case ClientboundResetScorePacket p -> {
                if (p.getObjective() == null) scores.values().forEach(s -> s.remove(p.getOwner()));
                else if (scores.get(p.getObjective()) != null) scores.get(p.getObjective()).remove(p.getOwner());
                renamed.accept(List.of(p.getOwner()));
            }
            case ClientboundSetPlayerTeamPacket p -> team(p);
            case ClientboundTabListPacket p -> {
                header = p.getHeader();
                footer = p.getFooter();
            }
            case ClientboundPlayerInfoUpdatePacket p -> {
                for (PlayerListEntry e : p.getEntries()) person(e, p.getActions());
            }
            case ClientboundPlayerInfoRemovePacket p -> p.getProfileIds().forEach(people::remove);
            case ClientboundUpdateAdvancementsPacket p -> advancements(p);
            default -> {
            }
        }
    }

    private void boss(ClientboundBossEventPacket p) {
        if (p.getAction() == org.geysermc.mcprotocollib.protocol.data.game.BossBarAction.REMOVE) {
            bars.remove(p.getUuid());
            return;
        }
        Bar b = bars.computeIfAbsent(p.getUuid(), k -> new Bar());
        switch (p.getAction()) {
            case ADD -> {
                b.title = p.getTitle();
                b.part = p.getHealth();
                b.color = p.getColor();
                b.division = p.getDivision();
                b.dark = p.isDarkenSky();
                b.fog = p.isShowFog();
            }
            case UPDATE_HEALTH -> b.part = p.getHealth();
            case UPDATE_TITLE -> b.title = p.getTitle();
            case UPDATE_STYLE -> {
                b.color = p.getColor();
                b.division = p.getDivision();
            }
            case UPDATE_FLAGS -> {
                b.dark = p.isDarkenSky();
                b.fog = p.isShowFog();
            }
            default -> {
            }
        }
    }

    private void team(ClientboundSetPlayerTeamPacket p) {
        String name = p.getTeamName();
        List<String> who = p.getPlayers() == null ? List.of() : List.of(p.getPlayers());
        switch (p.getAction()) {
            case CREATE, UPDATE -> {
                teams.put(name, new Team(name, p.getPlayerPrefix(), p.getPlayerSuffix(), p.getNameTagVisibility(), p.getColor()));
                who.forEach(w -> members.put(w, name));
                who = members.entrySet().stream().filter(m -> m.getValue().equals(name)).map(Map.Entry::getKey).toList();
            }
            case REMOVE -> {
                teams.remove(name);
                who = members.entrySet().stream().filter(m -> m.getValue().equals(name)).map(Map.Entry::getKey).toList();
                members.values().removeIf(name::equals);
            }
            case ADD_PLAYER -> who.forEach(w -> members.put(w, name));
            case REMOVE_PLAYER -> who.forEach(w -> members.remove(w, name));
        }
        renamed.accept(who);
    }

    private void person(PlayerListEntry e, Set<PlayerListEntryAction> what) {
        Person p = what.contains(PlayerListEntryAction.ADD_PLAYER) ? new Person() : people.get(e.getProfileId());
        if (p == null) return;
        people.put(e.getProfileId(), p);
        for (PlayerListEntryAction a : what) {
            switch (a) {
                case ADD_PLAYER -> p.name = e.getProfile() == null || e.getProfile().getName() == null ? "" : e.getProfile().getName();
                case UPDATE_LISTED -> p.listed = e.isListed();
                case UPDATE_LATENCY -> p.ping = e.getLatency();
                case UPDATE_GAME_MODE -> p.ghost = e.getGameMode() == GameMode.SPECTATOR;
                case UPDATE_DISPLAY_NAME -> p.shown = e.getDisplayName();
                case UPDATE_LIST_ORDER -> p.order = e.getListOrder();
                default -> {
                }
            }
        }
    }

    // ---- how they're doing ----

    /** Something the server said about the player themselves. */
    synchronized void own(int n, Object value) {
        if (n == blocks.absorption && value instanceof Float f) extra = f;
        else if (n == blocks.flags && value instanceof Byte b) burns = (b & 1) != 0;
        else if (n == blocks.air && value instanceof Integer i) air = i;
        else if (n == blocks.frozen && value instanceof Integer i) frozen = i;
    }

    /** How many ticks after a hit the next is as hard as it gets. */
    synchronized int charge() {
        return (int) Math.min(100, Math.ceil(20 / Math.max(swift, 0.01)));
    }

    synchronized void attribute(String name, double value) {
        if (name.equals("max_health")) most = value;
        else if (name.equals("armor")) armor = value;
        else if (name.equals("attack_speed")) swift = value;
        else if (name.equals("entity_interaction_range")) hits = value;
        else if (name.equals("block_interaction_range")) digs = value;
    }

    synchronized void effect(Given e) {
        effects.put(e.effect, new Lasting(e.level, e.ticks < 0 ? 0 : System.nanoTime() + e.ticks * 50_000_000L, e.ambient, e.shown));
        magic.last = null; // the same again starts over
    }

    record Given(Effect effect, int level, int ticks, boolean ambient, boolean shown) {
    }

    synchronized void ended(Effect effect) {
        effects.remove(effect);
    }

    // ---- names ----

    /** A name as the scoreboard's teams make it look, or null if they have nothing to say about it. */
    synchronized Styled named(String owner, Component name) {
        Team t = teams.get(members.get(owner));
        return t == null ? null : Styled.of(named(t, name), 200);
    }

    private static Component named(Team t, Component name) {
        if (t == null) return name;
        NamedTextColor color = t.color == null ? null : NamedTextColor.NAMES.value(t.color.name().toLowerCase(Locale.ROOT));
        var out = Component.text().append(t.prefix == null ? Component.empty() : t.prefix).append(name).append(t.suffix == null ? Component.empty() : t.suffix);
        return color == null ? out.build() : out.color(color).build();
    }

    /** Who may see the name above their head: {@code [1 nobody, 2 only their team, 3 only others; which team]}, or null for everyone. */
    synchronized JsonArray seenBy(String owner) {
        Team t = teams.get(members.get(owner));
        if (t == null || t.tags == null || t.tags == NameTagVisibility.ALWAYS) return null;
        JsonArray a = new JsonArray();
        a.add(switch (t.tags) {
            case NEVER -> 1;
            case HIDE_FOR_OTHER_TEAMS -> 2;
            default -> 3;
        });
        a.add(t.name);
        return a;
    }

    /** The score under a name: the number or text, and what it counts; null for none. */
    synchronized JsonArray below(String owner) {
        String name = places.get(ScoreboardPosition.BELOW_NAME);
        Objective o = objectives.get(name);
        if (o == null) return null;
        Score s = scores.getOrDefault(name, Map.of()).get(owner);
        JsonArray a = new JsonArray();
        value(a, s == null ? new Score(0, null, null) : s, o.format);
        a.add(Styled.of(o.title, 60).text());
        return a;
    }

    // ---- to Roblox ----

    synchronized void flush() {
        if (!bosses.soon()) bosses.tell(bosses());
        if (!side.soon()) side.tell(side());
        if (watching == 1 && !list.soon()) list.tell(list());
        if (watching == 2 && !feats.soon()) feats.tell(feats());
        body.tell(body());
        if (magic.last == null || effects.size() != toldEffects) magic.tell(effects());
    }

    private int toldEffects;

    private JsonObject bosses() {
        long now = System.nanoTime();
        Map<UUID, Component> fresh = new HashMap<>();
        bars.forEach((k, b) -> fresh.put(k, b.title == null ? Component.empty() : b.title));
        if (now - titled >= SECOND || !titles.keySet().equals(fresh.keySet())) {
            if (!fresh.equals(titles)) titled = now;
            titles = fresh;
        }
        JsonArray all = new JsonArray();
        int sky = 0;
        for (Map.Entry<UUID, Bar> e : bars.entrySet()) {
            Bar b = e.getValue();
            sky |= (b.dark ? 1 : 0) | (b.fog ? 2 : 0);
            if (all.size() == MOST_BARS) continue;
            JsonArray one = new JsonArray();
            text(one, Styled.of(titles.get(e.getKey()), 120));
            one.add(Math.round(Math.clamp(b.part, 0f, 1f) * 200) / 200.0);
            one.add(b.color == null ? "white" : b.color.name().toLowerCase(Locale.ROOT));
            one.add(b.division == null || b.division == BossBarDivision.NONE ? 0 : Integer.parseInt(b.division.name().substring(8)));
            all.add(one);
        }
        JsonObject o = new JsonObject();
        o.add("l", all);
        if (sky != 0) o.addProperty("sky", sky);
        return o;
    }

    private JsonObject side() {
        JsonObject e = new JsonObject();
        Team mine = teams.get(members.get(me));
        String name = null;
        if (mine != null && mine.color != null) name = places.get(ScoreboardPosition.valueOf("SIDEBAR_TEAM_" + mine.color.name()));
        if (name == null) name = places.get(ScoreboardPosition.SIDEBAR);
        Objective o = objectives.get(name);
        if (o == null) return e;
        Styled title = Styled.of(o.title, 60);
        e.addProperty("title", title.text());
        if (title.spans() != null) e.add("s", title.spans());
        JsonArray rows = new JsonArray();
        scores.getOrDefault(name, Map.of()).entrySet().stream().filter(s -> !s.getKey().startsWith("#"))
                .sorted(Comparator.<Map.Entry<String, Score>>comparingInt(s -> -s.getValue().value).thenComparing(Map.Entry::getKey, String.CASE_INSENSITIVE_ORDER))
                .limit(MOST_LINES).forEach(s -> {
                    JsonArray row = new JsonArray();
                    Score score = s.getValue();
                    text(row, Styled.of(named(teams.get(members.get(s.getKey())), score.name != null ? score.name : Component.text(s.getKey())), 80));
                    value(row, score, o.format);
                    rows.add(row);
                });
        e.add("rows", rows);
        return e;
    }

    /** A score: a plain number, or the text a plugin wants there instead. */
    private static void value(JsonArray to, Score s, NumberFormat usual) {
        NumberFormat f = s.format != null ? s.format : usual;
        if (f instanceof BlankFormat) to.add("");
        else if (f instanceof FixedFormat fixed) to.add(Styled.of(fixed.getValue(), 40).text());
        else to.add(s.value);
    }

    private static void text(JsonArray to, Styled s) {
        to.add(s.text());
        if (s.spans() == null) to.add(0);
        else to.add(s.spans());
    }

    private JsonObject list() {
        JsonObject e = new JsonObject();
        for (var part : List.of(Map.entry("head", header == null ? Component.empty() : header), Map.entry("foot", footer == null ? Component.empty() : footer))) {
            Styled s = Styled.split(part.getValue(), 120, 12);
            if (s.text().isBlank()) continue;
            e.addProperty(part.getKey(), s.text());
            if (s.spans() != null) e.add(part.getKey().charAt(0) + "s", s.spans());
        }
        String scored = places.get(ScoreboardPosition.PLAYER_LIST);
        Objective o = objectives.get(scored);
        JsonArray rows = new JsonArray();
        List<Person> all = people.values().stream().filter(p -> p.listed).sorted(Comparator.<Person>comparingInt(p -> -p.order).thenComparing(p -> p.ghost)
                .thenComparing(p -> members.getOrDefault(p.name, "")).thenComparing(p -> p.name, String.CASE_INSENSITIVE_ORDER)).toList();
        for (Person p : all) {
            if (rows.size() == MOST_LISTED) break;
            JsonArray row = new JsonArray();
            text(row, Styled.of(p.shown != null ? p.shown : named(teams.get(members.get(p.name)), Component.text(p.name)), 80));
            row.add(p.ping < 0 ? 0 : p.ping < 150 ? 5 : p.ping < 300 ? 4 : p.ping < 600 ? 3 : p.ping < 1000 ? 2 : 1);
            row.add(p.ghost ? 1 : 0);
            if (o != null) value(row, scores.getOrDefault(scored, Map.of()).getOrDefault(p.name, new Score(0, null, null)), o.format);
            rows.add(row);
        }
        e.add("rows", rows);
        e.addProperty("of", all.size());
        return e;
    }

    private JsonObject body() {
        JsonObject e = new JsonObject();
        if (most != 20) e.addProperty("most", Math.round(most * 10) / 10.0);
        if (burns) e.addProperty("fire", 1);
        if (Math.abs(swift - 4) > 1e-6) e.addProperty("swift", Math.round(swift * 1000) / 1000.0);
        if (hits != 3) e.addProperty("hits", Math.round(hits * 100) / 100.0);
        if (digs != 4.5) e.addProperty("digs", Math.round(digs * 100) / 100.0);
        if (extra > 0) e.addProperty("extra", Math.ceil(extra));
        if (armor > 0) e.addProperty("armor", Math.floor(armor));
        if (air < 300) e.addProperty("air", Math.max(0, Math.ceil(air / 30.0)) / 10);
        if (frozen > 0) e.addProperty("cold", Math.min(10, Math.ceil(frozen / 14.0)) / 10);
        String how = effects.containsKey(Effect.POISON) ? "poison" : effects.containsKey(Effect.WITHER) ? "wither" : frozen >= 140 ? "frozen" : null;
        if (how != null) e.addProperty("how", how);
        if (effects.containsKey(Effect.HUNGER)) e.addProperty("sick", 1);
        String team = members.get(me);
        if (team != null) e.addProperty("team", team);
        return e;
    }

    private JsonObject effects() {
        toldEffects = effects.size();
        JsonArray all = new JsonArray();
        effects.forEach((effect, l) -> {
            if (!l.shown) return;
            String name = effect.name().toLowerCase(Locale.ROOT);
            JsonArray one = new JsonArray();
            one.add(name);
            one.add(l.level);
            one.add(l.until == 0 ? -1 : Math.max(0, Math.round((l.until - System.nanoTime()) / 1e9)));
            PotionEffectType type = Registry.MOB_EFFECT.get(NamespacedKey.minecraft(name));
            one.add(type != null && type.getEffectCategory() == PotionEffectType.Category.HARMFUL ? 1 : 0);
            all.add(one);
        });
        JsonObject e = new JsonObject();
        e.add("l", all);
        return e;
    }

    // ---- advancements ----

    private void advancements(ClientboundUpdateAdvancementsPacket p) {
        if (p.isReset()) {
            advancements.clear();
            progress.clear();
            done.clear();
        }
        for (String gone : p.getRemovedAdvancements()) {
            advancements.remove(gone);
            progress.remove(gone);
            done.remove(gone);
        }
        for (Advancement a : p.getAdvancements()) advancements.put(a.getId(), a);
        p.getProgress().forEach((id, criteria) -> {
            progress.put(id, criteria);
            Advancement a = advancements.get(id);
            if (a == null || met(a) < a.getRequirements().size()) done.remove(id);
            else if (done.add(id) && !p.isReset() && a.getDisplayData() != null && a.getDisplayData().isShowToast()) toast(a.getDisplayData());
        });
    }

    /** How many of its requirements they've met: each is a list of things of which one is enough. */
    private int met(Advancement a) {
        Map<String, Long> got = progress.getOrDefault(a.getId(), Map.of());
        return (int) a.getRequirements().stream().filter(any -> any.stream().anyMatch(c -> got.get(c) != null && got.get(c) > 0)).count();
    }

    private void toast(Advancement.DisplayData d) {
        JsonObject e = new JsonObject();
        e.addProperty("title", Styled.of(d.getTitle(), 80).text());
        e.addProperty("kind", kind(d));
        e.add("i", icon(d.getIcon()));
        host.tell(id, "toast", e, false);
    }

    private static int kind(Advancement.DisplayData d) {
        return switch (d.getAdvancementType()) {
            case TASK -> 0;
            case GOAL -> 1;
            case CHALLENGE -> 2;
        };
    }

    private JsonArray icon(ItemStack i) {
        JsonArray a = new JsonArray();
        int item = i == null ? 0 : i.getId(), block = blocks.blockOf(item);
        if (block != 0) host.describe(block);
        a.add(blocks.item(item));
        a.add(block);
        return a;
    }

    /** All they can see: {@code [group, title, what to do, icon, kind, how many done, of how many]}. A group is the number of its first one. */
    private JsonObject feats() {
        Map<String, Integer> roots = new HashMap<>();
        JsonArray all = new JsonArray();
        List<Advancement> shown = new ArrayList<>();
        for (Advancement a : advancements.values()) if (a.getDisplayData() != null && (!a.getDisplayData().isHidden() || done.contains(a.getId()))) shown.add(a);
        shown.sort(Comparator.comparingInt(this::depth)); // so that groups come before what's in them
        for (Advancement a : shown) {
            String root = root(a);
            Integer group = roots.computeIfAbsent(root, k -> roots.size() + 1);
            Advancement.DisplayData d = a.getDisplayData();
            JsonArray one = new JsonArray();
            one.add(group);
            one.add(Styled.of(d.getTitle(), 80).text());
            one.add(Styled.of(d.getDescription(), 200).text().replace('\n', ' '));
            one.add(icon(d.getIcon()));
            one.add(kind(d));
            one.add(met(a));
            one.add(a.getRequirements().size());
            all.add(one);
        }
        JsonObject e = new JsonObject();
        e.add("l", all);
        return e;
    }

    private String root(Advancement a) {
        for (int i = 0; i < 100 && a.getParentId() != null && advancements.get(a.getParentId()) != null; i++) a = advancements.get(a.getParentId());
        return a.getId();
    }

    private int depth(Advancement a) {
        int i = 0;
        for (; i < 100 && a.getParentId() != null && advancements.get(a.getParentId()) != null; i++) a = advancements.get(a.getParentId());
        return i;
    }
}
