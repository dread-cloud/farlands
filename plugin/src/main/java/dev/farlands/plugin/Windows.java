package dev.farlands.plugin;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import dev.farlands.bridge.Host;
import dev.farlands.bridge.Slots;
import it.unimi.dsi.fastutil.ints.IntList;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Objects;
import java.util.Set;
import java.util.function.Consumer;
import net.kyori.adventure.key.Key;
import net.kyori.adventure.text.Component;
import net.kyori.adventure.text.TranslatableComponent;
import net.kyori.adventure.text.serializer.plain.PlainTextComponentSerializer;
import org.geysermc.mcprotocollib.network.packet.Packet;
import org.geysermc.mcprotocollib.protocol.data.game.inventory.ClickItemAction;
import org.geysermc.mcprotocollib.protocol.data.game.inventory.ContainerAction;
import org.geysermc.mcprotocollib.protocol.data.game.inventory.ContainerActionType;
import org.geysermc.mcprotocollib.protocol.data.game.inventory.ContainerType;
import org.geysermc.mcprotocollib.protocol.data.game.inventory.DropItemAction;
import org.geysermc.mcprotocollib.protocol.data.game.inventory.ShiftClickItemAction;
import org.geysermc.mcprotocollib.protocol.data.game.item.ItemStack;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.DataComponentTypes;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.DataComponents;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.HolderSet;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.ItemEnchantments;
import org.geysermc.mcprotocollib.protocol.data.game.recipe.display.RecipeDisplayEntry;
import org.geysermc.mcprotocollib.protocol.data.game.recipe.display.ShapedCraftingRecipeDisplay;
import org.geysermc.mcprotocollib.protocol.data.game.recipe.display.ShapelessCraftingRecipeDisplay;
import org.geysermc.mcprotocollib.protocol.data.game.recipe.display.slot.*;
import org.geysermc.mcprotocollib.protocol.packet.common.clientbound.ClientboundUpdateTagsPacket;
import org.geysermc.mcprotocollib.protocol.packet.configuration.clientbound.ClientboundRegistryDataPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundRecipeBookAddPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundRecipeBookRemovePacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.inventory.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.serverbound.inventory.*;

/**
 * What one player carries, the window they have open, and what they know how to make. Roblox asks for whole moves
 * ("half of this to there"); this plays them as the clicks Minecraft expects and passes on whatever the server
 * says came of it. Guarded by itself; never holds that lock while calling {@link Host} from an input.
 */
final class Windows {
    /** Screens that are more than slots. Until Roblox can show them they're closed again, with a note. */
    private static final Set<ContainerType> NOT_YET = Set.of(ContainerType.BEACON, ContainerType.ENCHANTMENT, ContainerType.LECTERN,
            ContainerType.LOOM, ContainerType.MERCHANT, ContainerType.STONECUTTER);
    private static final long TIDY_NANOS = 500_000_000;
    private static final int RECIPES_AT_ONCE = 150;

    // The same for every player, from the lists the server sends each of them on joining.
    private static volatile Map<Key, int[]> itemTags = Map.of();
    private static volatile List<String> enchantments = List.of();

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
            case "close" -> {
                send.accept(new ServerboundContainerClosePacket(window)); // for 0 too: what's left in the crafting space goes back in the bag
                closed();
            }
            default -> {
            }
        }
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
            case SMITHING -> 3;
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
    synchronized boolean receive(Packet packet) {
        switch (packet) {
            case ClientboundContainerSetContentPacket p -> {
                if (p.getContainerId() == 0) ownState = p.getStateId();
                else if (p.getContainerId() == window) {
                    state = p.getStateId();
                    if (theirs == null) theirs = new ItemStack[kind == ContainerType.CRAFTER_3X3 ? 9 : Math.max(0, p.getItems().length - 36)]; // a crafter's preview comes after our own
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
            case ClientboundOpenScreenPacket p -> {
                closed();
                if (NOT_YET.contains(p.getType())) {
                    send.accept(new ServerboundContainerClosePacket(p.getContainerId()));
                    note = "That doesn't work from Roblox yet.";
                    return true;
                }
                window = p.getContainerId();
                kind = p.getType();
                title = text(p.getTitle(), 60);
                menu = nextIsMenu;
                windowChanged = true;
            }
            case ClientboundContainerClosePacket ignored -> closed();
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
            }
            case ClientboundRegistryDataPacket p -> {
                if (p.getRegistry().equals(Key.key("enchantment"))) enchantments = p.getEntries().stream().map(e -> plain(e.getId().value())).toList();
            }
            default -> {
                return false;
            }
        }
        return true;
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
        theirs = null;
        progress.clear();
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

    private static ItemStack some(ItemStack i) {
        return i == null || i.getAmount() <= 0 || i.getId() == 0 ? null : i;
    }

    // ---- to Roblox, once a tick ----

    synchronized void flush() {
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
                e.addProperty("kind", kind.name().toLowerCase(Locale.ROOT));
                e.addProperty("size", theirs.length);
                if (title != null) e.addProperty("title", title);
                if (menu) e.addProperty("menu", true);
            }
            host.tell(id, "window", e, false);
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
            for (int i = 0; i < 10; i++) values.add(progress.getOrDefault(i, 0));
            JsonObject e = new JsonObject();
            e.addProperty("id", window);
            e.add("values", values);
            host.tell(id, "progress", e, true);
        }
        if (relearn || !learnt.isEmpty() || !forgotten.isEmpty()) recipes();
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

    /** name, count, the block it places or 0, 1 if it's used by holding the button, and anything special about it */
    private void describe(JsonArray one, ItemStack i) {
        one.add(blocks.item(i.getId()));
        one.add(i.getAmount());
        int block = blocks.blockOf(i.getId());
        if (block != 0) host.describe(block);
        one.add(block);
        one.add(blocks.held(i.getId()) ? 1 : 0);
        DataComponents c = i.getDataComponentsPatch() == null ? new DataComponents(Map.of()) : i.getDataComponentsPatch();
        JsonObject more = new JsonObject();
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
