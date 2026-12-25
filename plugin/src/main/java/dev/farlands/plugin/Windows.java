package dev.farlands.plugin;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import dev.farlands.bridge.Host;
import dev.farlands.bridge.Slots;
import it.unimi.dsi.fastutil.ints.IntList;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.OptionalInt;
import java.util.Set;
import java.util.function.Consumer;
import net.kyori.adventure.key.Key;
import net.kyori.adventure.text.Component;
import net.kyori.adventure.text.TranslatableComponent;
import net.kyori.adventure.text.serializer.plain.PlainTextComponentSerializer;
import org.geysermc.mcprotocollib.network.packet.Packet;
import org.geysermc.mcprotocollib.protocol.data.game.entity.Effect;
import org.geysermc.mcprotocollib.protocol.data.game.inventory.ClickItemAction;
import org.geysermc.mcprotocollib.protocol.data.game.inventory.ContainerAction;
import org.geysermc.mcprotocollib.protocol.data.game.inventory.ContainerActionType;
import org.geysermc.mcprotocollib.protocol.data.game.inventory.ContainerType;
import org.geysermc.mcprotocollib.protocol.data.game.inventory.DropItemAction;
import org.geysermc.mcprotocollib.protocol.data.game.inventory.ShiftClickItemAction;
import org.geysermc.mcprotocollib.protocol.data.game.inventory.VillagerTrade;
import org.geysermc.mcprotocollib.protocol.data.game.item.ItemStack;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.DataComponentTypes;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.DataComponents;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.Filterable;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.HolderSet;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.ItemEnchantments;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.WritableBookContent;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.WrittenBookContent;
import org.geysermc.mcprotocollib.protocol.data.game.recipe.display.RecipeDisplayEntry;
import org.geysermc.mcprotocollib.protocol.data.game.recipe.display.ShapedCraftingRecipeDisplay;
import org.geysermc.mcprotocollib.protocol.data.game.recipe.display.ShapelessCraftingRecipeDisplay;
import org.geysermc.mcprotocollib.protocol.data.game.recipe.display.slot.*;
import org.geysermc.mcprotocollib.protocol.packet.common.clientbound.ClientboundUpdateTagsPacket;
import org.geysermc.mcprotocollib.protocol.packet.configuration.clientbound.ClientboundRegistryDataPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundCooldownPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundRecipeBookAddPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundRecipeBookRemovePacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundUpdateRecipesPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.inventory.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.serverbound.inventory.*;

/**
 * What one player carries, the window they have open, and what they know how to make. Roblox asks for whole moves
 * ("half of this to there"); this plays them as the clicks Minecraft expects and passes on whatever the server
 * says came of it. Guarded by itself; never holds that lock while calling {@link Host} from an input.
 */
final class Windows {
    /** Screens where the player picks something from a list, which Roblox is sent as {@code choices}. */
    private static final Set<ContainerType> PICKING = Set.of(ContainerType.ENCHANTMENT, ContainerType.LOOM, ContainerType.MERCHANT, ContainerType.STONECUTTER);
    /** What a beacon can give. Roblox counts them from 1; 0 is nothing. */
    private static final List<Effect> BEACON = List.of(Effect.SPEED, Effect.HASTE, Effect.RESISTANCE, Effect.JUMP_BOOST, Effect.STRENGTH, Effect.REGENERATION);
    private static final long TIDY_NANOS = 500_000_000;
    private static final int RECIPES_AT_ONCE = 150;

    // The same for every player, from the lists the server sends each of them on joining.
    private static volatile Map<Key, int[]> itemTags = Map.of();
    private static volatile List<String> enchantments = List.of();
    private static volatile List<String> patterns = List.of(); // of banners
    private static volatile Map<Key, int[]> patternTags = Map.of();
    private static volatile List<ClientboundUpdateRecipesPacket.SelectableRecipe> cutting = List.of();

    private final ServerBlocks blocks;
    private final Host host;
    private final String id;
    private final Consumer<Packet> send;

    private final ItemStack[] mine = new ItemStack[Slots.MINE];
    private final ItemStack[] own = new ItemStack[Slots.OWN];
    private ItemStack[] theirs; // null when no window is open, or its contents haven't come yet
    private int window; // 0 when none is open
    private ContainerType kind;
    private String title;
    private int before; // the window that was open last, and its size: news about what we carry may still come through it
    private int beforeCount;
    private boolean mount; // what an animal they ride wears and carries
    private boolean menu; // made by a plugin: its items are buttons
    private volatile boolean nextIsMenu;
    private int ownState;
    private int state;
    private ItemStack cursor;
    private long lastClick;

    private final Map<Integer, String> told = new HashMap<>();
    private boolean fresh = true;
    private boolean changed;
    private boolean windowChanged;
    private final Map<Integer, Integer> progress = new HashMap<>();
    private boolean progressChanged;
    private final List<RecipeDisplayEntry> learnt = new ArrayList<>();
    private final List<Integer> forgotten = new ArrayList<>();
    private boolean relearn;
    private String note;
    private List<VillagerTrade> trades = List.of();
    private final Set<Integer> soldOut = new HashSet<>();
    private int trade = -1; // the one they chose
    private int dry; // for how many ticks it has been paid for without giving anything
    private String choices = "";
    private ItemStack book; // being read
    private ServerboundEditBookPacket written; // to be sent as soon as Paper takes it: it kicks who writes twice in a second
    private long wroteAt = System.nanoTime() - 2_000_000_000L;
    private int page;
    private boolean bookChanged;
    volatile boolean creative;

    Windows(ServerBlocks blocks, Host host, String id, Consumer<Packet> send) {
        this.blocks = blocks;
        this.host = host;
        this.id = id;
        this.send = send;
    }

    // ---- from Roblox (the input has been checked: right count, sane numbers) ----

    synchronized void play(JsonArray in) {
        int at = in.get(1).getAsInt();
        if (at != window) return; // meant for a window that has closed since
        int count = window == 0 || theirs == null ? -1 : theirs.length;
        switch (in.get(0).getAsString()) {
            case "press" -> click(slot(in, 2, count), in.get(3).getAsInt() == 1);
            case "quick" -> quick(slot(in, 2, count));
            case "throw" -> {
                int from = slot(in, 2, count);
                if (from >= 0) click(from, ContainerActionType.DROP_ITEM, in.get(3).getAsInt() == 1 ? DropItemAction.DROP_SELECTED_STACK : DropItemAction.DROP_FROM_SELECTED);
            }
            case "carry" -> carry(in.get(2).getAsInt(), in.get(3).getAsInt(), in.get(4).getAsInt(), count);
            case "make" -> {
                if (window != 0 && kind != ContainerType.CRAFTING) return;
                send.accept(new ServerboundPlaceRecipePacket(window, in.get(2).getAsInt(), in.get(3).getAsInt() == 1));
                quick(0);
            }
            case "pick" -> pick(in.get(2).getAsInt(), in.get(3).getAsInt());
            case "power" -> {
                if (kind == ContainerType.BEACON) send.accept(new ServerboundSetBeaconPacket(effect(in.get(2).getAsInt()), effect(in.get(3).getAsInt())));
            }
            case "name" -> {
                if (kind == ContainerType.ANVIL) send.accept(new ServerboundRenameItemPacket(in.get(2).getAsString()));
            }
            case "page" -> {
                int to = Math.max(0, in.get(2).getAsInt());
                if (kind == ContainerType.LECTERN) send.accept(new ServerboundContainerButtonClickPacket(window, 100 + to));
                else if (book != null) {
                    page = to;
                    bookChanged = true;
                }
            }
            case "close" -> {
                book = null;
                send.accept(new ServerboundContainerClosePacket(window)); // for 0 too: what's left in the crafting space goes back in the bag
                closed();
            }
            default -> {
            }
        }
    }

    private static OptionalInt effect(int n) {
        return n >= 1 && n <= BEACON.size() ? OptionalInt.of(BEACON.get(n - 1).ordinal()) : OptionalInt.empty();
    }

    /** Chooses from the list; then with {@code how} 1 takes what that makes once, with 2 as often as possible. */
    private void pick(int choice, int how) {
        if (window == 0 || theirs == null) return;
        ItemStack makes = null;
        switch (kind) {
            case MERCHANT -> {
                if (choice >= trades.size()) return;
                makes = trades.get(choice).getResult();
                trade = choice;
                dry = 0;
                send.accept(new ServerboundSelectTradePacket(choice));
            }
            case STONECUTTER -> {
                List<ItemStack> list = cuts();
                if (choice >= list.size()) return;
                makes = list.get(choice);
                send.accept(new ServerboundContainerButtonClickPacket(window, choice));
            }
            case ENCHANTMENT, LOOM -> send.accept(new ServerboundContainerButtonClickPacket(window, choice));
            case LECTERN -> send.accept(new ServerboundContainerButtonClickPacket(window, 3)); // take the book
            default -> {
                return;
            }
        }
        int result = result();
        if (how == 0 || result < 0) return;
        if (how == 2) quick(result);
        else {
            int to = room(makes);
            if (to < 0) return;
            click(result, false);
            click(Slots.toMinecraft(to, theirs.length), false);
        }
    }

    /** A slot in the bag this fits in, or -1. */
    private int room(ItemStack i) {
        int empty = -1;
        for (int n = 0; n < 36; n++) {
            ItemStack there = mine[(n + 9) % 36];
            if (there == null) empty = empty < 0 ? (n + 9) % 36 : empty;
            else if (i != null && same(i, there) && there.getAmount() + i.getAmount() <= most(there)) return (n + 9) % 36;
        }
        return empty;
    }

    private static boolean same(ItemStack a, ItemStack b) {
        return a.getId() == b.getId() && Objects.equals(patch(a), patch(b));
    }

    private static Map<?, ?> patch(ItemStack i) {
        return i.getDataComponentsPatch() == null ? Map.of() : i.getDataComponentsPatch().getDataComponents();
    }

    /** A creative player helps themselves. The server believes them and doesn't mention it again, so neither can we. */
    synchronized void create(int slot, int item, int count) {
        int to = Slots.toMinecraft(slot, -1);
        if (!creative || to < 0 || slot >= Slots.THEIRS || item >= blocks.items()) return;
        ItemStack i = item == 0 || count == 0 ? null : new ItemStack(item, Math.min(count, blocks.most(item)));
        mine[slot] = i;
        changed = true;
        send.accept(new ServerboundSetCreativeModeSlotPacket((short) to, i));
    }

    /** They used the book in their hand. */
    synchronized void read(boolean other, int held) {
        ItemStack i = mine[other ? 40 : held];
        if (window != 0 || pages(i) == null) return;
        book = i;
        page = 0;
        bookChanged = true;
    }

    /** They used the book and quill in their hand: Minecraft leaves opening it to the game. @return whether it was one */
    synchronized boolean draft(int held) {
        if (window != 0 || !writes(held)) return false;
        JsonArray pages = new JsonArray();
        List<String> now = pages(mine[held]);
        if (now != null) now.forEach(pages::add);
        JsonObject e = new JsonObject();
        e.add("pages", pages);
        host.tell(id, "draft", e, true);
        return true;
    }

    private boolean writes(int held) {
        return mine[held] != null && blocks.item(mine[held].getId()).equals("writable_book");
    }

    /** What they wrote in it. The pages they left alone aren't sent back: what they saw of those went through Roblox's filter. */
    synchronized void write(JsonArray in, int held) {
        if (!writes(held)) return;
        List<String> pages = new ArrayList<>(Objects.requireNonNullElse(pages(mine[held]), List.of()));
        int count = in.get(2).getAsInt();
        while (pages.size() < count) pages.add("");
        pages = pages.subList(0, count);
        for (int i = 3; i < in.size(); i += 2) {
            int n = in.get(i).getAsInt();
            if (n >= 0 && n < count) pages.set(n, in.get(i + 1).getAsString());
        }
        String title = in.get(1).getAsJsonPrimitive().isString() ? in.get(1).getAsString().strip() : "";
        written = new ServerboundEditBookPacket(held, pages, title.isEmpty() ? null : title);
    }

    private static int slot(JsonArray in, int i, int count) {
        return Slots.toMinecraft(in.get(i).getAsInt(), count);
    }

    /** How much: 0 everything, 1 half, 2 one. */
    private void carry(int from, int to, int how, int count) {
        int a = Slots.toMinecraft(from, count), b = Slots.toMinecraft(to, count);
        ItemStack moving = item(from), there = item(to);
        if (a < 0 || b < 0 || a == b || moving == null) return;
        if (from >= Slots.THEIRS && from - Slots.THEIRS == result()) { // made once; it can't be put back, so tidy() would see to it
            click(a, false);
            click(b, false);
            return;
        }
        boolean fits = there == null || there.getId() == moving.getId() && Objects.equals(there.getDataComponentsPatch(), moving.getDataComponentsPatch());
        if (!fits) how = 0;
        click(a, how == 1);
        click(b, how == 2);
        // What didn't fit, or was there before, goes back to where this came from; with nothing left that does
        // nothing. Except after taking half: then the other half is still there, and this would pick it up.
        if (how != 1 || there != null && there.getAmount() + (moving.getAmount() + 1) / 2 > most(moving)) click(a, false);
    }

    private int most(ItemStack i) {
        Integer own = i.getDataComponentsPatch() == null ? null : i.getDataComponentsPatch().get(DataComponentTypes.MAX_STACK_SIZE);
        return own != null ? own : blocks.most(i.getId());
    }

    /** The slot of a window that holds what it made, or -1. */
    private int result() {
        if (window == 0 || kind == ContainerType.CRAFTING) return 0;
        return switch (kind) {
            case FURNACE, BLAST_FURNACE, SMOKER, ANVIL, GRINDSTONE, CARTOGRAPHY_TABLE -> 2;
            case SMITHING, LOOM -> 3;
            case MERCHANT -> 2;
            case STONECUTTER -> 1;
            default -> -1;
        };
    }

    private void quick(int slot) {
        click(slot, ContainerActionType.SHIFT_CLICK_ITEM, ShiftClickItemAction.LEFT_CLICK);
    }

    private void click(int slot, boolean right) {
        click(slot, ContainerActionType.CLICK_ITEM, right ? ClickItemAction.RIGHT_CLICK : ClickItemAction.LEFT_CLICK);
    }

    /** Doesn't guess what happens, so the server tells us every change it makes. */
    private void click(int slot, ContainerActionType type, ContainerAction action) {
        if (slot < 0) return;
        lastClick = System.nanoTime();
        send.accept(new ServerboundContainerClickPacket(window, window == 0 ? ownState : state, slot, type, action, null, Map.of()));
    }

    private ItemStack item(int slot) {
        ItemStack[] from = slot < Slots.THEIRS ? mine : window == 0 ? own : theirs;
        int i = slot < Slots.THEIRS ? slot : slot - Slots.THEIRS;
        return from != null && i >= 0 && i < from.length ? from[i] : null;
    }

    /** Dropping from the hand: Minecraft expects its players to take it out themselves, and doesn't mention it. */
    synchronized void dropped(int held, boolean all) {
        ItemStack i = mine[held];
        mine[held] = i == null || all || i.getAmount() <= 1 ? null : new ItemStack(i.getId(), i.getAmount() - 1, i.getDataComponentsPatch());
        changed = true;
    }

    // ---- from Minecraft ----

    /** @return whether the packet was for us */
    /** Nothing can be done with these for a while: an ender pearl just thrown, a shield an axe knocked aside. */
    private void cools(ClientboundCooldownPacket p) {
        JsonObject e = new JsonObject();
        e.addProperty("i", p.getCooldownGroup().value());
        e.addProperty("ticks", p.getCooldownTicks());
        host.tell(id, "cool", e, false);
    }

    synchronized boolean receive(Packet packet) {
        switch (packet) {
            case ClientboundCooldownPacket p -> cools(p);
            case ClientboundContainerSetContentPacket p -> {
                if (p.getContainerId() == 0) ownState = p.getStateId();
                else if (p.getContainerId() == window) {
                    state = p.getStateId();
                    if (theirs == null) theirs = new ItemStack[kind == ContainerType.CRAFTER_3X3 ? 9 : kind == ContainerType.LECTERN ? 1 : Math.max(0, p.getItems().length - 36)]; // a crafter's preview comes after our own
                } else if (p.getContainerId() != before) return true;
                for (int i = 0; i < p.getItems().length; i++) set(p.getContainerId(), i, p.getItems()[i]);
                cursor = some(p.getCarriedItem());
            }
            case ClientboundContainerSetSlotPacket p -> {
                if (p.getContainerId() == 0) ownState = p.getStateId();
                else if (p.getContainerId() == window) state = p.getStateId();
                set(p.getContainerId(), p.getSlot(), p.getItem());
            }
            case ClientboundSetPlayerInventoryPacket p -> {
                if (p.getSlot() >= 0 && p.getSlot() < mine.length) mine[p.getSlot()] = some(p.getContents());
                changed = true;
            }
            case ClientboundSetCursorItemPacket p -> cursor = some(p.getContents());
            case ClientboundContainerSetDataPacket p -> {
                if (p.getContainerId() == window && window != 0) progressChanged |= !Objects.equals(progress.put(p.getRawProperty(), p.getValue()), p.getValue());
            }
            case ClientboundMountScreenOpenPacket p -> {
                closed();
                window = p.getContainerId();
                kind = ContainerType.GENERIC_9X1; // Minecraft has no name for it
                mount = true;
                windowChanged = true;
            }
            case ClientboundOpenScreenPacket p -> {
                closed();
                window = p.getContainerId();
                kind = p.getType();
                title = text(p.getTitle(), 60);
                menu = nextIsMenu;
                windowChanged = true;
            }
            case ClientboundContainerClosePacket ignored -> closed();
            case ClientboundMerchantOffersPacket p -> {
                if (p.getContainerId() == window) {
                    trades = List.copyOf(p.getOffers());
                    soldOut.clear();
                }
                changed = true;
            }
            case ClientboundUpdateRecipesPacket p -> cutting = List.copyOf(p.getStonecutterRecipes());
            case ClientboundRecipeBookAddPacket p -> {
                if (p.isReplace()) {
                    learnt.clear();
                    forgotten.clear();
                    relearn = true;
                }
                for (var e : p.getEntries()) learnt.add(e.contents());
            }
            case ClientboundRecipeBookRemovePacket p -> {
                for (int r : p.getRecipes()) forgotten.add(r);
            }
            case ClientboundUpdateTagsPacket p -> {
                Map<Key, int[]> tags = p.getTags().get(Key.key("item"));
                if (tags != null) itemTags = tags;
                Map<Key, int[]> banners = p.getTags().get(Key.key("banner_pattern"));
                if (banners != null) patternTags = banners;
            }
            case ClientboundRegistryDataPacket p -> {
                if (p.getRegistry().equals(Key.key("enchantment"))) enchantments = p.getEntries().stream().map(e -> plain(e.getId().value())).toList();
                if (p.getRegistry().equals(Key.key("banner_pattern"))) patterns = p.getEntries().stream().map(e -> e.getId().value()).toList();
            }
            default -> {
                return false;
            }
        }
        return true;
    }

    synchronized void say(String note) {
        this.note = note;
    }

    /** Said by the server just before it opens a window for this player. */
    void opening(boolean menu) {
        nextIsMenu = menu;
    }

    /** A new world, or a new life: Minecraft closes everything. */
    synchronized void entered() {
        closed();
        cursor = null;
    }

    private void closed() {
        if (window == 0) return;
        before = theirs == null ? 0 : window;
        beforeCount = theirs == null ? 0 : theirs.length;
        window = 0;
        kind = null;
        mount = false;
        theirs = null;
        progress.clear();
        trades = List.of();
        soldOut.clear();
        trade = -1;
        choices = "";
        book = null;
        windowChanged = true;
    }

    private void set(int container, int slot, ItemStack item) {
        boolean late = container != 0 && container != window && container == before;
        if (container != 0 && !late && (container != window || theirs == null)) return;
        int n = Slots.fromMinecraft(slot, container == 0 ? -1 : late ? beforeCount : theirs.length);
        if (n < 0 || late && n >= Slots.THEIRS) return;
        ItemStack[] to = n < Slots.THEIRS ? mine : container == 0 ? own : theirs;
        to[n < Slots.THEIRS ? n : n - Slots.THEIRS] = some(item);
        changed = true;
    }

    /** Whether they have one in either hand. */
    synchronized boolean holds(String item, int slot) {
        ItemStack main = mine[slot], other = mine[40];
        return main != null && blocks.item(main.getId()).equals(item) || other != null && blocks.item(other.getId()).equals(item);
    }

    /** Whether something they wear lets them glide, and isn't about to break. */
    synchronized boolean glides() {
        for (int slot = 36; slot < 40; slot++) {
            ItemStack i = mine[slot];
            if (i == null) continue;
            DataComponents own = i.getDataComponentsPatch();
            if (!(own != null && own.contains(DataComponentTypes.GLIDER) ? own.get(DataComponentTypes.GLIDER) != null : blocks.glides(i.getId()))) continue;
            if (own == null || own.get(DataComponentTypes.UNBREAKABLE) != null) return true;
            Integer damage = own.get(DataComponentTypes.DAMAGE), most = own.get(DataComponentTypes.MAX_DAMAGE);
            int lasts = most != null ? most : blocks.lasts(i.getId());
            if (lasts <= 0 || damage == null || damage < lasts - 1) return true;
        }
        return false;
    }

    /** Whether they wear what keeps them on top of powder snow. */
    synchronized boolean snowshoes() {
        return mine[36] != null && blocks.item(mine[36].getId()).equals("leather_boots");
    }

    /** Whether they hold a spear, which doesn't slow them down. */
    synchronized boolean pokes(int held) {
        return mine[held] != null && blocks.item(mine[held].getId()).endsWith("spear");
    }

    /** How strong an enchantment is on what they hold, or 0. */
    synchronized int magic(String name, int held) {
        ItemStack i = mine[held];
        DataComponents own = i == null ? null : i.getDataComponentsPatch();
        return magic(name, own == null ? null : own.get(DataComponentTypes.ENCHANTMENTS));
    }

    private int magic(String name, ItemEnchantments all) {
        if (all == null) return 0;
        for (var e : all.getEnchantments().entrySet()) if (e.getKey() < enchantments.size() && enchantments.get(e.getKey()).equals(name)) return e.getValue();
        return 0;
    }

    private static ItemStack some(ItemStack i) {
        return i == null || i.getAmount() <= 0 || i.getId() == 0 ? null : i;
    }

    // ---- to Roblox, once a tick ----

    synchronized void flush() {
        if (written != null && System.nanoTime() - wroteAt > 1_200_000_000L) {
            send.accept(written);
            written = null;
            wroteAt = System.nanoTime();
        }
        if (cursor != null && System.nanoTime() - lastClick > TIDY_NANOS) tidy();
        if (note != null) {
            JsonObject e = new JsonObject();
            e.addProperty("text", note);
            note = null;
            host.tell(id, "note", e, true);
        }
        if (windowChanged && (window == 0 || theirs != null)) {
            windowChanged = false;
            told.keySet().removeIf(k -> k >= Slots.THEIRS);
            changed = true;
            JsonObject e = new JsonObject();
            e.addProperty("id", window);
            if (window != 0) {
                e.addProperty("kind", mount ? "mount" : kind.name().toLowerCase(Locale.ROOT));
                e.addProperty("size", theirs.length);
                if (title != null) e.addProperty("title", title);
                if (menu) e.addProperty("menu", true);
            }
            host.tell(id, "window", e, false);
        }
        if (kind == ContainerType.MERCHANT && theirs != null && trade >= 0 && trade < trades.size() && watchTrade()) choices();
        if ((changed || progressChanged) && theirs != null) {
            if (PICKING.contains(kind)) choices();
            if (kind == ContainerType.LECTERN) {
                bookChanged = !Objects.equals(book, theirs[0]) || page != progress.getOrDefault(0, 0);
                book = theirs[0];
                page = progress.getOrDefault(0, 0);
            }
        }
        if (changed) {
            changed = false;
            JsonArray set = new JsonArray();
            for (int i = 0; i < mine.length; i++) tell(set, i, mine[i]);
            ItemStack[] rest = window == 0 ? own : theirs;
            for (int i = 0; rest != null && i < rest.length; i++) tell(set, Slots.THEIRS + i, rest[i]);
            if (!set.isEmpty() || fresh) {
                JsonObject e = new JsonObject();
                e.addProperty("w", window);
                e.add("set", set);
                if (fresh) e.addProperty("all", true);
                fresh = false;
                host.tell(id, "items", e, false);
            }
        }
        if (progressChanged && theirs != null) {
            progressChanged = false;
            JsonArray values = new JsonArray();
            for (int i = 0; i < 10; i++) {
                int v = progress.getOrDefault(i, 0);
                values.add(kind == ContainerType.BEACON && i > 0 ? v > 0 && v <= Effect.VALUES.length ? BEACON.indexOf(Effect.VALUES[v - 1]) + 1 : 0 : v);
            }
            JsonObject e = new JsonObject();
            e.addProperty("id", window);
            e.add("values", values);
            host.tell(id, "progress", e, true);
        }
        if (bookChanged) {
            bookChanged = false;
            book();
        }
        if (relearn || !learnt.isEmpty() || !forgotten.isEmpty()) recipes();
    }

    /**
     * Minecraft's own game counts how often each trade was used; the server never says that one has sold out. We can
     * tell because it's paid for and gives nothing.
     *
     * @return whether that changed
     */
    private boolean watchTrade() {
        VillagerTrade t = trades.get(trade);
        if (theirs[2] != null) {
            dry = 0;
            return soldOut.remove(trade);
        }
        dry = covers(theirs[0], price(t)) && (t.getItemCostB() == null || covers(theirs[1], cost(t.getItemCostB()))) ? dry + 1 : 0;
        return dry >= 3 && soldOut.add(trade);
    }

    private static boolean covers(ItemStack paid, ItemStack price) {
        return paid != null && paid.getId() == price.getId() && paid.getAmount() >= price.getAmount();
    }

    private ItemStack price(VillagerTrade t) {
        ItemStack a = cost(t.getItemCostA());
        int price = a.getAmount() + Math.max(0, (int) Math.floor(a.getAmount() * t.getDemand() * t.getPriceMultiplier())) + t.getSpecialPriceDiff();
        return new ItemStack(a.getId(), Math.clamp(price, 1, blocks.most(a.getId())), a.getDataComponentsPatch());
    }

    /** What there is to pick from right now. */
    private void choices() {
        JsonArray list = new JsonArray();
        switch (kind) {
            case MERCHANT -> {
                for (int i = 0; i < trades.size(); i++) {
                    VillagerTrade t = trades.get(i);
                    JsonArray one = new JsonArray();
                    one.add(item(price(t)));
                    one.add(t.getItemCostB() == null ? new JsonArray() : item(cost(t.getItemCostB())));
                    one.add(item(t.getResult()));
                    one.add(t.isOutOfStock() || t.getUses() >= t.getMaxUses() || soldOut.contains(i) ? 1 : 0);
                    list.add(one);
                }
            }
            case STONECUTTER -> cuts().forEach(i -> list.add(item(i)));
            case LOOM -> {
                if (theirs[0] != null && theirs[1] != null) {
                    String of = theirs[2] == null ? "no_item_required" : "pattern_item/" + blocks.item(theirs[2].getId()).replace("_banner_pattern", "");
                    for (int n : patternTags.getOrDefault(Key.key(of), new int[0])) if (n < patterns.size()) list.add(patterns.get(n));
                }
            }
            case ENCHANTMENT -> { // three offers: the levels it takes, and a hint of what you'd get
                for (int i = 0; i < 3; i++) {
                    int magic = progress.getOrDefault(4 + i, -1);
                    JsonArray one = new JsonArray();
                    one.add(progress.getOrDefault(i, 0));
                    one.add(magic >= 0 && magic < enchantments.size() ? enchantments.get(magic) : "");
                    one.add(progress.getOrDefault(7 + i, 0));
                    list.add(one);
                }
            }
            default -> {
            }
        }
        String json = list.toString();
        if (json.equals(choices)) return;
        choices = json;
        JsonObject e = new JsonObject();
        e.addProperty("id", window);
        e.addProperty("kind", kind.name().toLowerCase(Locale.ROOT));
        e.add("list", list);
        host.tell(id, "choices", e, true);
    }

    private JsonArray item(ItemStack i) {
        JsonArray a = new JsonArray();
        describe(a, i);
        return a;
    }

    private static ItemStack cost(VillagerTrade.ItemCost c) {
        return new ItemStack(c.itemId(), c.count());
    }

    /** What the stone in a stonecutter can become, in the order the server counts them. */
    private List<ItemStack> cuts() {
        if (theirs == null || theirs[0] == null) return List.of();
        List<ItemStack> list = new ArrayList<>();
        for (var r : cutting) {
            if (!options(r.input().getValues()).contains(theirs[0].getId())) continue;
            list.add(switch (r.recipe()) {
                case ItemStackSlotDisplay d -> new ItemStack(d.itemStack().getId(), d.itemStack().getAmount());
                case ItemSlotDisplay d -> new ItemStack(d.item(), 1);
                default -> new ItemStack(theirs[0].getId(), 1);
            });
        }
        return list;
    }

    private static List<String> pages(ItemStack i) {
        if (i == null || i.getDataComponentsPatch() == null) return null;
        WrittenBookContent done = i.getDataComponentsPatch().get(DataComponentTypes.WRITTEN_BOOK_CONTENT);
        if (done != null) return done.getPages().stream().map(p -> PlainTextComponentSerializer.plainText().serialize(p.getRaw())).toList();
        WritableBookContent draft = i.getDataComponentsPatch().get(DataComponentTypes.WRITABLE_BOOK_CONTENT);
        return draft == null ? null : draft.getPages().stream().map(Filterable::getRaw).toList();
    }

    private void book() {
        List<String> pages = pages(book);
        JsonObject e = new JsonObject();
        e.addProperty("id", window);
        if (pages != null) {
            page = Math.clamp(page, 0, Math.max(0, pages.size() - 1));
            e.addProperty("page", page);
            e.addProperty("of", pages.size());
            String text = pages.isEmpty() ? "" : pages.get(page).strip();
            e.addProperty("text", text.length() > 1000 ? text.substring(0, 1000) : text);
            WrittenBookContent done = book.getDataComponentsPatch().get(DataComponentTypes.WRITTEN_BOOK_CONTENT);
            if (done != null) {
                e.addProperty("title", done.getTitle().getRaw());
                e.addProperty("by", done.getAuthor());
            }
        }
        host.tell(id, "book", e, true);
    }

    /** Something is stuck to the pointer Roblox doesn't have: back in the bag with it, or onto the ground. */
    private void tidy() {
        int count = window == 0 || theirs == null ? -1 : theirs.length;
        for (int n = 0; n < 36; n++) {
            int slot = (n + 9) % 36;
            if (mine[slot] == null) {
                click(Slots.toMinecraft(slot, count), false);
                return;
            }
        }
        lastClick = System.nanoTime();
        send.accept(new ServerboundContainerClickPacket(window, window == 0 ? ownState : state, ServerboundContainerClickPacket.CLICK_OUTSIDE_NOT_HOLDING_SLOT,
                ContainerActionType.CLICK_ITEM, ClickItemAction.LEFT_CLICK, null, Map.of()));
    }

    private void tell(JsonArray set, int slot, ItemStack item) {
        JsonArray one = new JsonArray();
        one.add(slot);
        if (item != null) describe(one, item);
        String json = one.toString();
        String before = told.put(slot, json);
        if (json.equals(before) || before == null && item == null) return;
        set.add(one);
    }

    /** name, count, the block it places or 0, what using it does (see ServerBlocks.uses), and anything special about it */
    private void describe(JsonArray one, ItemStack i) {
        one.add(blocks.item(i.getId()));
        one.add(i.getAmount());
        int block = blocks.blockOf(i.getId());
        if (block != 0) host.describe(block);
        one.add(block);
        DataComponents c = i.getDataComponentsPatch() == null ? new DataComponents(Map.of()) : i.getDataComponentsPatch();
        List<ItemStack> loaded = c.get(DataComponentTypes.CHARGED_PROJECTILES);
        boolean ready = loaded != null && !loaded.isEmpty();
        one.add(ready ? ServerBlocks.AIR : blocks.uses(i.getId())); // a loaded crossbow goes off at once
        JsonObject more = new JsonObject();
        if (ready) more.addProperty("z", 1);
        else if (blocks.item(i.getId()).equals("crossbow")) more.addProperty("u", Math.max(0, 25 - 5 * magic("Quick Charge", c.get(DataComponentTypes.ENCHANTMENTS))));
        Component name = c.get(DataComponentTypes.CUSTOM_NAME);
        String called = text(name != null ? name : c.get(DataComponentTypes.ITEM_NAME), 60);
        if (called != null) more.addProperty("n", called);
        List<Component> lore = c.get(DataComponentTypes.LORE);
        if (lore != null && !lore.isEmpty()) {
            JsonArray lines = new JsonArray();
            for (Component line : lore.subList(0, Math.min(12, lore.size()))) lines.add(Objects.requireNonNullElse(text(line, 90), ""));
            more.add("l", lines);
        }
        JsonArray magic = new JsonArray();
        for (var type : List.of(DataComponentTypes.ENCHANTMENTS, DataComponentTypes.STORED_ENCHANTMENTS)) {
            ItemEnchantments e = c.get(type);
            if (e == null) continue;
            for (var one2 : e.getEnchantments().entrySet()) {
                List<String> names = enchantments;
                if (one2.getKey() < names.size()) magic.add(names.get(one2.getKey()) + (one2.getValue() > 1 ? " " + one2.getValue() : ""));
            }
        }
        if (!magic.isEmpty()) more.add("e", magic);
        Integer damage = c.get(DataComponentTypes.DAMAGE), most = c.get(DataComponentTypes.MAX_DAMAGE);
        int lasts = most != null ? most : blocks.lasts(i.getId());
        if (damage != null && damage > 0 && lasts > 0) more.addProperty("d", Math.round(100f * (lasts - damage) / lasts));
        if (most(i) != 64) more.addProperty("m", most(i));
        Integer map = c.get(DataComponentTypes.MAP_ID);
        if (map != null) more.addProperty("i", map);
        if (!more.isEmpty()) one.add(more);
    }

    /** Text a plugin or a player wrote, or null for Minecraft's own (we have our own words for those). */
    private static String text(Component c, int most) {
        if (c == null || c instanceof TranslatableComponent t && t.fallback() == null) return null;
        String s = PlainTextComponentSerializer.plainText().serialize(c).strip();
        return s.length() > most ? s.substring(0, most) : s;
    }

    private static String plain(String key) {
        String s = key.replace('_', ' ');
        return s.isEmpty() ? s : Character.toUpperCase(s.charAt(0)) + s.substring(1);
    }

    // ---- what can be made ----

    private void recipes() {
        boolean all = relearn;
        relearn = false;
        Map<Integer, String> found = new LinkedHashMap<>();
        for (RecipeDisplayEntry r : learnt) {
            String d = describe(r);
            if (d != null) found.put(r.id(), d);
        }
        learnt.clear();
        List<Integer> gone = List.copyOf(forgotten);
        forgotten.clear();
        // In parts, or a player who knows everything would hold up everyone else's news.
        List<Map.Entry<Integer, String>> list = List.copyOf(found.entrySet());
        for (int i = 0; i == 0 || i < list.size(); i += RECIPES_AT_ONCE) {
            Map<Integer, String> part = new LinkedHashMap<>();
            for (var e : list.subList(Math.min(i, list.size()), Math.min(i + RECIPES_AT_ONCE, list.size()))) part.put(e.getKey(), e.getValue());
            host.recipes(id, part, i == 0 ? gone : List.of(), all && i == 0);
        }
    }

    /** null for anything that isn't made by hand or at a workbench */
    private String describe(RecipeDisplayEntry r) {
        SlotDisplay result;
        boolean small;
        List<SlotDisplay> shown;
        switch (r.display()) {
            case ShapedCraftingRecipeDisplay d -> {
                result = d.result();
                small = d.width() <= 2 && d.height() <= 2;
                shown = d.ingredients();
            }
            case ShapelessCraftingRecipeDisplay d -> {
                result = d.result();
                small = d.ingredients().size() <= 4;
                shown = d.ingredients();
            }
            default -> {
                return null;
            }
        }
        int item;
        int amount;
        if (result instanceof ItemStackSlotDisplay s) {
            item = s.itemStack().getId();
            amount = s.itemStack().getAmount();
        } else if (result instanceof ItemSlotDisplay s) {
            item = s.item();
            amount = 1;
        } else return null; // dyeing and the like: done by hand

        Map<List<Integer>, Integer> needs = new LinkedHashMap<>();
        if (r.craftingRequirements() != null) {
            for (HolderSet h : r.craftingRequirements()) needs.merge(options(h), 1, Integer::sum);
        } else {
            for (SlotDisplay s : shown) if (!(s instanceof EmptySlotDisplay)) needs.merge(options(s), 1, Integer::sum);
        }
        needs.remove(List.<Integer>of());
        if (needs.isEmpty()) return null;
        JsonArray out = new JsonArray();
        out.add(blocks.item(item));
        out.add(amount);
        int block = blocks.blockOf(item);
        if (block != 0) host.describe(block);
        out.add(block);
        JsonArray list = new JsonArray();
        for (var e : needs.entrySet()) {
            JsonArray one = new JsonArray();
            one.add(e.getValue());
            for (int option : e.getKey()) one.add(blocks.item(option));
            list.add(one);
        }
        JsonObject o = new JsonObject();
        o.add("o", out);
        o.add("n", list);
        o.addProperty("c", r.category());
        if (small) o.addProperty("s", 1);
        return o.toString();
    }

    private static List<Integer> options(HolderSet h) {
        IntList items = h.resolve(tag -> {
            int[] all = itemTags.get(tag);
            return all == null ? IntList.of() : IntList.of(all);
        });
        return items == null ? List.of() : List.copyOf(items);
    }

    private static List<Integer> options(SlotDisplay s) {
        return switch (s) {
            case ItemSlotDisplay d -> List.of(d.item());
            case ItemStackSlotDisplay d -> List.of(d.itemStack().getId());
            case TagSlotDisplay d -> options(d.holderSet());
            case WithRemainderSlotDisplay d -> options(d.input());
            case CompositeSlotDisplay d -> d.contents().stream().flatMap(c -> options(c).stream()).distinct().toList();
            default -> List.of();
        };
    }
}
