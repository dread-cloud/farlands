package dev.farlands.plugin;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import java.lang.reflect.Method;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.geysermc.mcprotocollib.protocol.data.game.entity.metadata.VillagerData;

/**
 * Which kind of cow, cat or villager one is: {@code look.k}, a few words for each sort of mob, by the names Minecraft
 * uses for them. Mobs Minecraft has only one kind of aren't here. The numbers come from the running server.
 */
final class Kinds {
    private static final List<String> SKINS = List.of("alex", "ari", "efe", "kai", "makena", "noor", "steve", "sunny", "zuri");
    private static final String[] HORSES = {"white", "creamy", "chestnut", "brown", "black", "gray", "darkbrown"}, MARKINGS = {"", "white", "whitefield", "whitedots", "blackdots"},
            LLAMAS = {"creamy", "white", "brown", "gray"}, AXOLOTLS = {"lucy", "wild", "gold", "cyan", "blue"}, PARROTS = {"red_blue", "blue", "green", "yellow_blue", "grey"},
            RABBITS = {"brown", "white", "black", "white_splotched", "gold", "salt"}, PANDAS = {"", "lazy", "worried", "playful", "brown", "weak", "aggressive"},
            LEVELS = {"stone", "iron", "gold", "emerald", "diamond"}, SALMON = {"small", "", "large"},
            DYES = {"white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray", "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black"};

    /** For each sort of mob, what the values at these numbers mean. */
    private final Map<String, Map<Integer, String>> fields = new HashMap<>();
    private final Map<String, String[]> names = new HashMap<>();
    private final int mob;

    Kinds() throws ReflectiveOperationException {
        String e = "net.minecraft.world.entity.", a = e + "animal.";
        int tame = ServerBlocks.data(e + "TamableAnimal", "DATA_FLAGS_ID");
        mob = ServerBlocks.data(e + "Mob", "DATA_MOB_FLAGS_ID");
        for (String s : List.of("cow", "pig", "chicken", "frog")) {
            field(s, "kind", a + s + "." + Character.toUpperCase(s.charAt(0)) + s.substring(1), "DATA_VARIANT_ID");
            names.put(s, registry(s.toUpperCase() + "_VARIANT"));
        }
        field("wolf", "kind", a + "wolf.Wolf", "DATA_VARIANT_ID");
        field("wolf", "collar", a + "wolf.Wolf", "DATA_COLLAR_COLOR");
        field("wolf", "anger", a + "wolf.Wolf", "DATA_ANGER_END_TIME");
        names.put("wolf", registry("WOLF_VARIANT"));
        field("cat", "kind", a + "feline.Cat", "DATA_VARIANT_ID");
        field("cat", "collar", a + "feline.Cat", "DATA_COLLAR_COLOR");
        names.put("cat", registry("CAT_VARIANT"));
        for (String s : List.of("wolf", "cat", "parrot")) fields.computeIfAbsent(s, k -> new HashMap<>()).put(tame, "tame");
        field("zombie_nautilus", "kind", a + "nautilus.ZombieNautilus", "DATA_VARIANT_ID");
        names.put("zombie_nautilus", registry("ZOMBIE_NAUTILUS_VARIANT"));
        field("villager", "kind", e + "npc.villager.Villager", "DATA_VILLAGER_DATA");
        field("zombie_villager", "kind", e + "monster.zombie.ZombieVillager", "DATA_VILLAGER_DATA");
        names.put("villager type", registry("VILLAGER_TYPE"));
        names.put("villager profession", registry("VILLAGER_PROFESSION"));
        field("horse", "kind", a + "equine.Horse", "DATA_ID_TYPE_VARIANT");
        for (String s : List.of("llama", "trader_llama")) field(s, "kind", a + "equine.Llama", "DATA_VARIANT_ID");
        field("axolotl", "kind", a + "axolotl.Axolotl", "DATA_VARIANT");
        field("parrot", "kind", a + "parrot.Parrot", "DATA_VARIANT_ID");
        field("rabbit", "kind", a + "rabbit.Rabbit", "DATA_TYPE_ID");
        field("mooshroom", "kind", a + "cow.MushroomCow", "DATA_TYPE");
        field("fox", "kind", a + "fox.Fox", "DATA_TYPE_ID");
        field("fox", "sits", a + "fox.Fox", "DATA_FLAGS_ID");
        field("salmon", "kind", a + "fish.Salmon", "DATA_TYPE");
        field("pufferfish", "kind", a + "fish.Pufferfish", "PUFF_STATE");
        field("tropical_fish", "kind", a + "fish.TropicalFish", "DATA_ID_TYPE_VARIANT");
        field("panda", "kind", a + "panda.Panda", "MAIN_GENE_ID");
        field("panda", "hidden", a + "panda.Panda", "HIDDEN_GENE_ID");
        field("bee", "kind", a + "bee.Bee", "DATA_FLAGS_ID");
        field("bee", "anger", a + "bee.Bee", "DATA_ANGER_END_TIME");
        field("copper_golem", "kind", a + "golem.CopperGolem", "DATA_WEATHER_STATE");
        field("snow_golem", "pumpkin", a + "golem.SnowGolem", "DATA_PUMPKIN_ID");
        field("cushion", "kind", e + "decoration.Cushion", "DATA_COLOR");
        field("shulker", "kind", e + "monster.Shulker", "DATA_COLOR_ID");
        field("strider", "kind", e + "monster.Strider", "DATA_SUFFOCATING");
        field("ghast", "kind", e + "monster.Ghast", "DATA_IS_CHARGING");
        field("vex", "kind", e + "monster.Vex", "DATA_FLAGS_ID");
    }

    private void field(String sort, String means, String type, String field) throws ReflectiveOperationException {
        fields.computeIfAbsent(sort, k -> new HashMap<>()).put(ServerBlocks.data(type, field), means);
    }

    /** The names in one of the server's lists, by number. */
    private static String[] registry(String field) throws ReflectiveOperationException {
        Object server = Class.forName("net.minecraft.server.MinecraftServer").getMethod("getServer").invoke(null);
        Object access = Class.forName("net.minecraft.server.MinecraftServer").getMethod("registryAccess").invoke(server);
        Class<?> key = Class.forName("net.minecraft.resources.ResourceKey"), registry = Class.forName("net.minecraft.core.Registry");
        Object all = Class.forName("net.minecraft.core.RegistryAccess").getMethod("lookupOrThrow", key).invoke(access, Class.forName("net.minecraft.core.registries.Registries").getField(field).get(null));
        Class<?> ids = Class.forName("net.minecraft.core.IdMap");
        Method byId = ids.getMethod("byId", int.class), name = registry.getMethod("getKey", Object.class);
        String[] out = new String[(int) ids.getMethod("size").invoke(all)];
        for (int i = 0; i < out.length; i++) out[i] = name.invoke(all, byId.invoke(all, i)).toString().replace("minecraft:", "");
        return out;
    }

    /** What a player's skin is before we know better: Minecraft picks one of its own by their id. */
    static JsonArray skin(UUID id) {
        int n = Math.floorMod(id.hashCode(), SKINS.size() * 2);
        return words(SKINS.get(n % SKINS.size()), n < SKINS.size() ? "slim" : "wide");
    }

    /** One of the things Minecraft says about a mob. Returns whether it was one of ours; then {@code look} is up to date. */
    boolean read(String sort, Map<String, Object> known, int number, Object value, JsonObject look) {
        if (number == mob && value instanceof Byte b && !sort.equals("armor_stand") && !sort.equals("player")) {
            flag(look, "a", (b & 4) != 0); // about to attack
            return true;
        }
        Map<Integer, String> ours = fields.get(sort);
        String means = ours == null ? null : ours.get(number);
        if (means == null) return false;
        known.put(means, value);
        int n = number(known.get("kind"));
        JsonArray words = switch (sort) {
            case "cow", "pig", "chicken", "frog", "cat", "zombie_nautilus" -> known.containsKey("kind") ? words(name(names.get(sort), n)) : null;
            case "wolf" -> {
                String kind = known.containsKey("kind") ? name(names.get(sort), n) : "";
                yield words(kind.equals("pale") ? "" : kind, tame(known) ? "tame" : number(known.get("anger")) > 0 ? "angry" : "");
            }
            case "villager", "zombie_villager" -> known.get("kind") instanceof VillagerData v
                    ? words(name(names.get("villager type"), v.getType()), profession(v), profession(v).isEmpty() || profession(v).equals("nitwit") ? "" : level(v)) : null;
            case "horse" -> words(name(HORSES, n & 255), name(MARKINGS, n >> 8 & 255));
            case "llama", "trader_llama" -> words(name(LLAMAS, n));
            case "axolotl" -> words(name(AXOLOTLS, n));
            case "parrot" -> words(name(PARROTS, n));
            case "rabbit" -> words(n == 99 ? "caerbannog" : name(RABBITS, n));
            case "mooshroom" -> words(n == 1 ? "brown" : "red");
            case "fox" -> words(n == 1 ? "snow" : "");
            case "salmon" -> words(name(SALMON, known.containsKey("kind") ? n : 1));
            case "pufferfish" -> words(Integer.toString(n));
            case "tropical_fish" -> words((n & 255) == 1 ? "b" : "a", Integer.toString((n >> 8 & 255) + 1), Integer.toString(n >> 16 & 15), Integer.toString(n >> 24 & 15));
            case "panda" -> { // two of these only show if both its genes are the same
                int hidden = number(known.get("hidden"));
                yield words((n == 4 || n == 5) && n != hidden ? "" : name(PANDAS, n));
            }
            case "bee" -> words(number(known.get("anger")) > 0 ? "angry" : "", (n & 8) != 0 ? "nectar" : "");
            case "copper_golem" -> words(known.get("kind") instanceof Enum<?> s && !s.name().equals("UNAFFECTED") ? s.name().toLowerCase(java.util.Locale.ROOT) : "");
            case "cushion" -> words(name(DYES, n));
            case "shulker" -> words(known.containsKey("kind") ? name(DYES, n) : "");
            case "strider" -> words(known.get("kind") == Boolean.TRUE ? "cold" : "");
            case "ghast" -> words(known.get("kind") == Boolean.TRUE ? "shooting" : "");
            case "vex" -> words((n & 1) != 0 ? "charging" : "");
            default -> null;
        };
        if (words != null) look.add("k", words);
        switch (sort) {
            case "wolf", "cat" -> {
                if (tame(known)) look.addProperty("c", known.containsKey("collar") ? number(known.get("collar")) : 14); // red, unless it's been dyed
                else look.remove("c");
                sit(look, (number(known.get("tame")) & 1) != 0);
            }
            case "parrot" -> sit(look, (number(known.get("tame")) & 1) != 0);
            case "fox" -> sit(look, (number(known.get("sits")) & 1) != 0);
            case "snow_golem" -> flag(look, "z", (number(value) & 16) == 0);
            default -> { }
        }
        return true;
    }

    static void sit(JsonObject look, boolean sits) {
        if (sits) look.addProperty("p", 4);
        else if (look.has("p") && look.get("p").getAsInt() == 4) look.remove("p");
    }

    private static boolean tame(Map<String, Object> known) {
        return (number(known.get("tame")) & 4) != 0;
    }

    private static String level(VillagerData v) {
        return LEVELS[Math.clamp(v.getLevel(), 1, LEVELS.length) - 1];
    }

    private String profession(VillagerData v) {
        String p = name(names.get("villager profession"), v.getProfession());
        return p.equals("none") ? "" : p;
    }

    static void flag(JsonObject look, String key, boolean on) {
        if (on) look.addProperty(key, 1);
        else look.remove(key);
    }

    private static int number(Object o) {
        return o instanceof Number n ? n instanceof Long l ? Long.signum(l) : n.intValue() : 0;
    }

    private static String name(String[] names, int n) {
        return n >= 0 && n < names.length ? names[n] : "";
    }

    private static JsonArray words(String... words) {
        List<String> all = new ArrayList<>(List.of(words));
        while (all.size() > 1 && all.getLast().isEmpty()) all.removeLast();
        JsonArray a = new JsonArray();
        all.forEach(a::add);
        return a;
    }
}
