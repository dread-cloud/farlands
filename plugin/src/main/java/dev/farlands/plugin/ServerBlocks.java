package dev.farlands.plugin;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import dev.farlands.bridge.PlayerLink;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;
import org.bukkit.Material;
import org.bukkit.entity.Ageable;
import org.bukkit.entity.EntityType;
import org.bukkit.entity.Piglin;
import org.bukkit.entity.Zoglin;
import org.bukkit.entity.Zombie;

/**
 * What each block state looks like, read once from the running server, so it matches that exact version.
 * Paper's API has no numeric block state ids, colours by id or outline shapes, hence the reflection
 * (Paper runs with Mojang's own class names). Kept in this one class.
 */
final class ServerBlocks implements PlayerLink.BlockCatalog {
    private static final Set<String> HELD = Set.of("bow", "crossbow", "trident", "shield", "spyglass", "goat_horn", "brush", "potion", "milk_bucket", "ominous_bottle");
    private static final float[] USUAL_SIZE = {0.6f, 1.8f};

    final int stateCount;
    private final String[] described;
    private final String[] items;
    private final int[] itemBlocks;
    private final boolean[] hides;
    private final int[] uses;
    private final int[] lasts;
    private final boolean[] glides;
    private final int[] most;
    private final Map<String, float[]> sizes = new HashMap<>();
    private final Map<String, Integer> babies = new HashMap<>();
    private final Set<String> alive = new java.util.HashSet<>();
    private final Map<String, float[][]> seats = new HashMap<>();
    private final Map<String, float[]> sits = new HashMap<>();
    final Kinds kinds = new Kinds();
    /** The colours of a map, from number 4; before that there's nothing. */
    final com.google.gson.JsonArray paints = new com.google.gson.JsonArray();
    final int flags, name, nameShown, pose, text, cubeSize, wool, shownBlock, pigBoost, striderBoost, striderCold, camelPose, ghastStill, rocketPulls, hands, frameTurn, health, absorption, air, frozen, effects; // see data()
    private static final Pattern NOT_STOCK = Pattern.compile("air|.*command_block.*|structure_(block|void)|jigsaw|barrier|light|debug_stick|test_.*|knowledge_book|spawner|trial_spawner|vault|petrified_oak_slab");

    ServerBlocks() throws ReflectiveOperationException {
        Class<?> block = Class.forName("net.minecraft.world.level.block.Block");
        Class<?> state = Class.forName("net.minecraft.world.level.block.state.BlockBehaviour$BlockStateBase");
        Class<?> getter = Class.forName("net.minecraft.world.level.BlockGetter");
        Class<?> pos = Class.forName("net.minecraft.core.BlockPos");
        Object nowhere = Class.forName("net.minecraft.world.level.EmptyBlockGetter").getField("INSTANCE").get(null);
        Object origin = pos.getField("ZERO").get(null);
        Object ids = block.getField("BLOCK_STATE_REGISTRY").get(null);
        stateCount = (int) Class.forName("net.minecraft.core.IdMap").getMethod("size").invoke(ids);

        Class<?> registry = Class.forName("net.minecraft.core.Registry");
        Class<?> registries = Class.forName("net.minecraft.core.registries.BuiltInRegistries");
        Method key = registry.getMethod("getKey", Object.class);
        Object blockNames = registries.getField("BLOCK").get(null);

        Method byId = block.getMethod("stateById", int.class);
        Method getBlock = state.getMethod("getBlock");
        Method color = state.getMethod("getMapColor", getter, pos);
        Method collision = state.getMethod("getCollisionShape", getter, pos);
        Method outline = state.getMethod("getShape", getter, pos);
        Method occludes = state.getMethod("canOcclude");
        Method fluid = state.getMethod("getFluidState");
        Method isAir = state.getMethod("isAir");
        Method replaceable = state.getMethod("canBeReplaced");
        Method fluidEmpty = Class.forName("net.minecraft.world.level.material.FluidState").getMethod("isEmpty");
        Method friction = block.getMethod("getFriction"), speedFactor = block.getMethod("getSpeedFactor"), jumpFactor = block.getMethod("getJumpFactor"), bounce = block.getMethod("getBounceRestitution");
        java.lang.reflect.Field rgb = Class.forName("net.minecraft.world.level.material.MapColor").getField("col");

        described = new String[stateCount];
        hides = new boolean[stateCount];
        for (int i = 0; i < stateCount; i++) {
            Object s = byId.invoke(null, i);
            String name = path(key.invoke(blockNames, getBlock.invoke(s)));
            StringBuilder out = new StringBuilder("{\"n\":\"").append(name).append('"');
            String full = s.toString(); // Block{minecraft:oak_log}[axis=y]
            if (full.endsWith("]")) out.append(",\"p\":\"").append(full, full.indexOf('[') + 1, full.length() - 1).append('"');
            if ((boolean) isAir.invoke(s)) {
                described[i] = out.append(",\"air\":1}").toString();
                continue;
            }
            String solid = boxes(collision.invoke(s, nowhere, origin));
            String seen = boxes(outline.invoke(s, nowhere, origin));
            out.append(",\"c\":").append((int) rgb.get(color.invoke(s, nowhere, origin)));
            hides[i] = (boolean) occludes.invoke(s) && seen.equals("1") || name.endsWith("leaves"); // leaves are drawn without holes
            if ((boolean) occludes.invoke(s) && seen.equals("1")) out.append(",\"o\":1"); // hides what's behind it
            if ((boolean) replaceable.invoke(s)) out.append(",\"r\":1");
            if (!(boolean) fluidEmpty.invoke(fluid.invoke(s))) out.append(",\"f\":\"").append(name.contains("lava") ? "lava" : "water").append('"');
            out.append(",\"b\":").append(solid);
            Object b = getBlock.invoke(s);
            special(out, "sl", friction.invoke(b), 0.6); // how it is to walk on
            special(out, "sp", speedFactor.invoke(b), 1);
            special(out, "j", jumpFactor.invoke(b), 1);
            special(out, "bo", bounce.invoke(b), 0);
            if (!seen.equals(solid)) out.append(",\"s\":").append(seen);
            described[i] = out.append('}').toString();
        }

        Object itemNames = registries.getField("ITEM").get(null);
        Method itemById = Class.forName("net.minecraft.core.IdMap").getMethod("byId", int.class);
        items = new String[(int) Class.forName("net.minecraft.core.IdMap").getMethod("size").invoke(itemNames)];
        itemBlocks = new int[items.length];
        uses = new int[items.length];
        Class<?> itemClass = Class.forName("net.minecraft.world.item.Item"), hand = Class.forName("net.minecraft.world.InteractionHand");
        lasts = new int[items.length];
        glides = new boolean[items.length];
        most = new int[items.length];
        Method blockOf = block.getMethod("byItem", Class.forName("net.minecraft.world.item.Item"));
        Method usual = block.getMethod("defaultBlockState");
        Method idOf = block.getMethod("getId", Class.forName("net.minecraft.world.level.block.state.BlockState"));
        for (int i = 0; i < items.length; i++) {
            Object item = itemById.invoke(itemNames, i);
            items[i] = path(key.invoke(itemNames, item));
            itemBlocks[i] = (int) idOf.invoke(null, usual.invoke(blockOf.invoke(null, item)));
            Material material = Material.matchMaterial(items[i]);
            boolean edible = material != null && material.isEdible();
            if (edible || HELD.contains(items[i]) || items[i].endsWith("spear")) uses[i] = HOLD | AIR;
            if (item.getClass().getMethod("use", Class.forName("net.minecraft.world.level.Level"), Class.forName("net.minecraft.world.entity.player.Player"), hand).getDeclaringClass() != itemClass) uses[i] |= AIR;
            if (item.getClass().getMethod("useOn", Class.forName("net.minecraft.world.item.context.UseOnContext")).getDeclaringClass() != itemClass) uses[i] |= BLOCK;
            if (material != null && material.isItem()) {
                var worn = material.getDefaultData(io.papermc.paper.datacomponent.DataComponentTypes.EQUIPPABLE);
                if (worn != null && worn.swappable()) uses[i] |= AIR;
                var food = material.getDefaultData(io.papermc.paper.datacomponent.DataComponentTypes.FOOD);
                if (food != null && !food.canAlwaysEat()) uses[i] |= HUNGRY;
            }
            lasts[i] = material == null ? 0 : material.getMaxDurability();
            glides[i] = material != null && material.isItem() && material.hasDefaultData(io.papermc.paper.datacomponent.DataComponentTypes.GLIDER);
            most[i] = material == null ? 64 : material.getMaxStackSize();
        }

        Class<?> entity = Class.forName("net.minecraft.world.entity.EntityType");
        Method width = entity.getMethod("getWidth");
        Method height = entity.getMethod("getHeight");
        Object entityNames = registries.getField("ENTITY_TYPE").get(null);
        Method dimensions = entity.getMethod("getDimensions");
        Method attachments = Class.forName("net.minecraft.world.entity.EntityDimensions").getMethod("attachments");
        Class<?> attachment = Class.forName("net.minecraft.world.entity.EntityAttachment");
        Method point = Class.forName("net.minecraft.world.entity.EntityAttachments").getMethod("getNullable", attachment, int.class, float.class);
        Object seat = attachment.getField("PASSENGER").get(null), base = attachment.getField("VEHICLE").get(null);
        for (Object type : (Iterable<?>) entityNames) {
            String name = path(key.invoke(entityNames, type));
            sizes.put(name, new float[]{(float) width.invoke(type), (float) height.invoke(type)});
            Object points = attachments.invoke(dimensions.invoke(type));
            List<float[]> all = new ArrayList<>();
            for (Object p; (p = point.invoke(points, seat, all.size(), 0f)) != null; ) all.add(vector(p));
            seats.put(name, all.toArray(float[][]::new));
            Object own = point.invoke(points, base, 0, 0f);
            sits.put(name, own == null ? new float[3] : vector(own));
        }

        String mobs = "net.minecraft.world.entity.";
        flags = data("net.minecraft.world.entity.Entity", "DATA_SHARED_FLAGS_ID");
        health = data(mobs + "LivingEntity", "DATA_HEALTH_ID");
        effects = data(mobs + "LivingEntity", "DATA_EFFECT_PARTICLES");
        absorption = data(mobs + "player.Player", "DATA_PLAYER_ABSORPTION_ID");
        air = data(mobs + "Entity", "DATA_AIR_SUPPLY_ID");
        frozen = data(mobs + "Entity", "DATA_TICKS_FROZEN");
        frameTurn = data(mobs + "decoration.ItemFrame", "DATA_ROTATION");
        Method paint = Class.forName("net.minecraft.world.level.material.MapColor").getMethod("getColorFromPackedId", int.class);
        for (int i = 4; i < 256; i++) paints.add((int) paint.invoke(null, i) & 0xFFFFFF);
        name = data("net.minecraft.world.entity.Entity", "DATA_CUSTOM_NAME");
        nameShown = data("net.minecraft.world.entity.Entity", "DATA_CUSTOM_NAME_VISIBLE");
        pose = data("net.minecraft.world.entity.Entity", "DATA_POSE");
        text = data(mobs + "Display$TextDisplay", "DATA_TEXT_ID");
        cubeSize = data(mobs + "monster.cubemob.AbstractCubeMob", "ID_SIZE");
        wool = data(mobs + "animal.sheep.Sheep", "DATA_WOOL_ID");
        shownBlock = data(mobs + "Display$BlockDisplay", "DATA_BLOCK_STATE_ID");
        pigBoost = data(mobs + "animal.pig.Pig", "DATA_BOOST_TIME");
        striderBoost = data(mobs + "monster.Strider", "DATA_BOOST_TIME");
        striderCold = data(mobs + "monster.Strider", "DATA_SUFFOCATING");
        camelPose = data(mobs + "animal.camel.Camel", "LAST_POSE_CHANGE_TICK");
        ghastStill = data(mobs + "animal.happyghast.HappyGhast", "STAYS_STILL");
        hands = data(mobs + "LivingEntity", "DATA_LIVING_ENTITY_FLAGS");
        rocketPulls = data(mobs + "projectile.FireworkRocketEntity", "DATA_ATTACHED_TO_TARGET");
        int young = data(mobs + "AgeableMob", "DATA_BABY_ID"), zombie = data(mobs + "monster.zombie.Zombie", "DATA_BABY_ID"),
                piglin = data(mobs + "monster.piglin.Piglin", "DATA_BABY_ID"), zoglin = data(mobs + "monster.Zoglin", "DATA_BABY_ID");
        for (EntityType type : EntityType.values()) {
            Class<?> c = type.getEntityClass();
            if (c != null && org.bukkit.entity.LivingEntity.class.isAssignableFrom(c)) alive.add(type.getKey().getKey());
            if (c == null || !Ageable.class.isAssignableFrom(c)) continue;
            babies.put(type.getKey().getKey(), Zombie.class.isAssignableFrom(c) ? zombie : Piglin.class.isAssignableFrom(c) ? piglin : Zoglin.class.isAssignableFrom(c) ? zoglin : young);
        }
    }

    private static void special(StringBuilder out, String name, Object value, double usual) {
        double v = Math.round(((Number) value).doubleValue() * 1e4) / 1e4;
        if (v != usual) out.append(",\"").append(name).append("\":").append(v);
    }

    /** The number Minecraft sends one of an entity's properties under. */
    static int data(String type, String field) throws ReflectiveOperationException {
        java.lang.reflect.Field f = Class.forName(type).getDeclaredField(field);
        f.setAccessible(true);
        Object accessor = f.get(null);
        return (int) accessor.getClass().getMethod("id").invoke(accessor);
    }

    private static float[] vector(Object v) throws ReflectiveOperationException {
        Class<?> c = v.getClass();
        return new float[]{(float) c.getField("x").getDouble(v), (float) c.getField("y").getDouble(v), (float) c.getField("z").getDouble(v)};
    }

    /** Where riders sit on one of these, first rider first, from its feet and facing +z. */
    float[][] seats(String type) {
        return seats.getOrDefault(type, new float[][]{{0, size(type)[1], 0}});
    }

    /** Which point of one of these ends up on a seat, from its own feet. */
    float[] sits(String type) {
        return sits.getOrDefault(type, new float[3]);
    }

    /** What one of its attributes usually is. */
    static double usual(String type, org.bukkit.attribute.Attribute attribute) {
        EntityType t = org.bukkit.Registry.ENTITY_TYPE.get(org.bukkit.NamespacedKey.minecraft(type));
        var found = t == null || !t.hasDefaultAttributes() ? null : t.getDefaultAttributes().getAttribute(attribute);
        return found == null ? 0 : found.getBaseValue();
    }

    /** Whether it has a head, which Minecraft turns separately. */
    boolean alive(String type) {
        return alive.contains(type);
    }

    /** Where to find out whether one of these is a baby; -1 if they're always the same size. */
    int baby(String type) {
        return babies.getOrDefault(type, -1);
    }

    /** What a creative player can take: [number, name, block], without the tools for running a server; and those blocks' looks. */
    List<JsonObject> stock() {
        List<JsonObject> parts = new ArrayList<>();
        JsonArray all = new JsonArray();
        JsonObject looks = new JsonObject();
        for (int i = 1; i < items.length; i++) {
            if (NOT_STOCK.matcher(items[i]).matches()) continue;
            JsonArray one = new JsonArray();
            one.add(i);
            one.add(items[i]);
            one.add(itemBlocks[i]);
            all.add(one);
            if (itemBlocks[i] != 0) looks.add(Integer.toString(itemBlocks[i]), JsonParser.parseString(described[itemBlocks[i]]));
            if (all.size() < 250 && i < items.length - 1) continue; // in parts, or it would hold up everyone else's news
            JsonObject part = new JsonObject();
            part.add("i", all);
            part.add("s", looks);
            looks = new JsonObject();
            parts.add(part);
            all = new JsonArray();
        }
        return parts;
    }

    int items() {
        return items.length;
    }

    @Override
    public String describe(int state) {
        return state >= 0 && state < stateCount ? described[state] : "{\"n\":\"unknown\",\"c\":16711935,\"b\":1,\"o\":1}";
    }

    /** The name of the block a state belongs to. */
    String name(int state) {
        String d = describe(state);
        return d.substring(6, d.indexOf('"', 6)); // {"n":"stone",...
    }

    @Override
    public boolean hides(int state) {
        return state >= 0 && state < stateCount ? hides[state] : true;
    }

    static final int HOLD = 1, AIR = 2, BLOCK = 4, HUNGRY = 8;

    /**
     * What the use button does with it: 1 it's held down (eating, drawing a bow, blocking), 2 it does something by
     * itself, 4 it does something to blocks, 8 only for who's hungry. Together, as one number.
     */
    int uses(int item) {
        return item >= 0 && item < uses.length ? uses[item] : 0;
    }

    /** Whether it's for gliding, unless this one was made different. */
    boolean glides(int item) {
        return item >= 0 && item < glides.length && glides[item];
    }

    /** How many uses a new one has, or 0 if it doesn't wear out. */
    int lasts(int item) {
        return item >= 0 && item < lasts.length ? lasts[item] : 0;
    }

    /** How many fit in one slot. */
    int most(int item) {
        return item >= 0 && item < most.length ? most[item] : 64;
    }

    /** How wide and tall an entity usually is, in blocks. */
    float[] size(String type) {
        return sizes.getOrDefault(type, USUAL_SIZE);
    }

    String item(int id) {
        return id >= 0 && id < items.length ? items[id] : "unknown";
    }

    /** The block an item places, as it usually looks; 0 (air) if it doesn't place one. */
    int blockOf(int item) {
        return item >= 0 && item < itemBlocks.length ? itemBlocks[item] : 0;
    }

    /** 1 for a full block, 0 for nothing, otherwise a flat list of boxes in 16ths of a block. */
    private static String boxes(Object shape) throws ReflectiveOperationException {
        List<?> list = (List<?>) shape.getClass().getMethod("toAabbs").invoke(shape);
        if (list.isEmpty()) return "0";
        StringBuilder out = new StringBuilder("[");
        for (Object box : list) {
            for (String field : new String[]{"minX", "minY", "minZ", "maxX", "maxY", "maxZ"}) {
                double v = box.getClass().getField(field).getDouble(box) * 16;
                if (out.length() > 1) out.append(',');
                if (v == Math.rint(v)) out.append((long) v);
                else out.append(String.format(Locale.ROOT, "%.3f", v));
            }
        }
        String s = out.append(']').toString();
        return s.equals("[0,0,0,16,16,16]") ? "1" : s;
    }

    private static String path(Object identifier) {
        String s = identifier.toString();
        return s.startsWith("minecraft:") ? s.substring(10) : s;
    }
}
