package dev.farlands.plugin;

import dev.farlands.bridge.PlayerLink;
import java.lang.reflect.Method;
import java.util.HashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import org.bukkit.Material;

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
    private final boolean[] held;
    private final int[] lasts;
    private final int[] most;
    private final Map<String, float[]> sizes = new HashMap<>();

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
            if (!seen.equals(solid)) out.append(",\"s\":").append(seen);
            described[i] = out.append('}').toString();
        }

        Object itemNames = registries.getField("ITEM").get(null);
        Method itemById = Class.forName("net.minecraft.core.IdMap").getMethod("byId", int.class);
        items = new String[(int) Class.forName("net.minecraft.core.IdMap").getMethod("size").invoke(itemNames)];
        itemBlocks = new int[items.length];
        held = new boolean[items.length];
        lasts = new int[items.length];
        most = new int[items.length];
        Method blockOf = block.getMethod("byItem", Class.forName("net.minecraft.world.item.Item"));
        Method usual = block.getMethod("defaultBlockState");
        Method idOf = block.getMethod("getId", Class.forName("net.minecraft.world.level.block.state.BlockState"));
        for (int i = 0; i < items.length; i++) {
            Object item = itemById.invoke(itemNames, i);
            items[i] = path(key.invoke(itemNames, item));
            itemBlocks[i] = (int) idOf.invoke(null, usual.invoke(blockOf.invoke(null, item)));
            Material material = Material.matchMaterial(items[i]);
            held[i] = material != null && material.isEdible() || HELD.contains(items[i]) || items[i].endsWith("spear");
            lasts[i] = material == null ? 0 : material.getMaxDurability();
            most[i] = material == null ? 64 : material.getMaxStackSize();
        }

        Class<?> entity = Class.forName("net.minecraft.world.entity.EntityType");
        Method width = entity.getMethod("getWidth");
        Method height = entity.getMethod("getHeight");
        Object entityNames = registries.getField("ENTITY_TYPE").get(null);
        for (Object type : (Iterable<?>) entityNames) {
            sizes.put(path(key.invoke(entityNames, type)), new float[]{(float) width.invoke(type), (float) height.invoke(type)});
        }
    }

    @Override
    public String describe(int state) {
        return state >= 0 && state < stateCount ? described[state] : "{\"n\":\"unknown\",\"c\":16711935,\"b\":1,\"o\":1}";
    }

    @Override
    public boolean hides(int state) {
        return state >= 0 && state < stateCount ? hides[state] : true;
    }

    /** Whether the item is used by holding the button down: eating, drawing a bow, blocking. */
    boolean held(int item) {
        return item >= 0 && item < held.length && held[item];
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
