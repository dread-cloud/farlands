package dev.farlands.plugin;

import com.google.gson.JsonArray;
import net.kyori.adventure.text.Component;
import net.kyori.adventure.text.flattener.ComponentFlattener;
import net.kyori.adventure.text.flattener.FlattenerListener;
import net.kyori.adventure.text.format.Style;
import net.kyori.adventure.text.format.TextColor;
import net.kyori.adventure.text.format.TextDecoration;
import org.cloudburstmc.nbt.NbtMap;

import java.util.ArrayDeque;
import java.util.List;
import java.util.Map;

/**
 * Text as Roblox gets it: the letters, which its filter has to see, and apart from those how each stretch of them looks.
 * {@code spans} is a flat list of [how many letters, colour or -1, 1 bold + 2 italic + 4 underlined + 8 struck through],
 * or null if nothing's special.
 */
record Styled(String text, JsonArray spans) {
    static final Styled NONE = new Styled("", null);
    private static final ComponentFlattener FLATTENER = flattener();

    /** Paper's own, because that one knows Minecraft's translations. */
    private static ComponentFlattener flattener() {
        try {
            return (ComponentFlattener) Class.forName("io.papermc.paper.adventure.PaperAdventure").getField("FLATTENER").get(null);
        } catch (ReflectiveOperationException e) {
            return ComponentFlattener.basic();
        }
    }

    private static final String[] DYES = {"white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray", "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black"};
    private static final int[] INKS = {0xFFFFFF, 0xFF681F, 0xFF00FF, 0x9AC0CD, 0xFFFF00, 0xBFFF00, 0xFF69B4, 0x808080, 0xD3D3D3, 0x00FFFF, 0xA020F0, 0x0000FF, 0x8B4513, 0x00FF00, 0xFF0000, 0x000000};

    private static final int[] OLD = {0, 0xAA, 0xAA00, 0xAAAA, 0xAA0000, 0xAA00AA, 0xFFAA00, 0xAAAAAA, 0x555555, 0x5555FF, 0x55FF55, 0x55FFFF, 0xFF5555, 0xFF55FF, 0xFFFF55, 0xFFFFFF};

    static Styled of(Component c, int most) {
        return c == null ? NONE : of(List.of(c), most);
    }

    /** A text with line breaks of its own. */
    static Styled split(Component c, int most, int lines) {
        return of(List.of(c), most, lines - 1);
    }

    /** Several lines as one text, with at most that many letters each. */
    static Styled of(List<Component> lines, int most) {
        return of(lines, most, 0);
    }

    private static Styled of(List<Component> lines, int most, int more) {
        int[] breaks = {more};
        StringBuilder text = new StringBuilder();
        JsonArray spans = new JsonArray();
        int[] last = {0, -1, 0}; // the stretch being added to
        boolean[] special = {false};
        for (int i = 0; i < lines.size(); i++) {
            if (i > 0) append(text, spans, last, "\n", last[1], last[2]);
            int[] room = {most};
            ArrayDeque<Style> styles = new ArrayDeque<>();
            FLATTENER.flatten(lines.get(i), new FlattenerListener() {
                @Override
                public void pushStyle(Style style) {
                    styles.push(styles.isEmpty() ? style : styles.peek().merge(style));
                }

                @Override
                public void component(String s) {
                    Style style = styles.isEmpty() ? Style.empty() : styles.peek();
                    TextColor color = style.color();
                    int bits = 0;
                    if (style.hasDecoration(TextDecoration.BOLD)) bits |= 1;
                    if (style.hasDecoration(TextDecoration.ITALIC)) bits |= 2;
                    if (style.hasDecoration(TextDecoration.UNDERLINED)) bits |= 4;
                    if (style.hasDecoration(TextDecoration.STRIKETHROUGH)) bits |= 8;
                    int usual = color == null ? -1 : color.value(), ink = usual, look = bits;
                    String[] pieces = s.split("\u00a7", -1); // the old way to colour text, which many plugins still use
                    for (int n = 0; n < pieces.length; n++) {
                        String piece = pieces[n];
                        if (n > 0 && !piece.isEmpty()) {
                            int code = "0123456789abcdefklmnor".indexOf(Character.toLowerCase(piece.charAt(0)));
                            piece = piece.substring(1);
                            if (code >= 0 && code < 16) {
                                ink = OLD[code];
                                look = 0;
                            } else if (code == 21) {
                                ink = usual;
                                look = bits;
                            } else if (code > 16) look |= code == 17 ? 1 : code == 18 ? 8 : code == 19 ? 4 : 2;
                        }
                        boolean first = true;
                        for (String line : piece.split("\n", -1)) {
                            if (!first && breaks[0] > 0) {
                                breaks[0]--;
                                room[0] = most;
                                append(text, spans, last, "\n", ink, look);
                            }
                            first = false;
                            line = line.replaceAll("\\p{Cntrl}", "");
                            int count = Math.min(room[0], line.codePointCount(0, line.length()));
                            if (count == 0) continue;
                            room[0] -= count;
                            if (ink != -1 && ink != 0xFFFFFF || look != 0) special[0] = true;
                            append(text, spans, last, line.substring(0, line.offsetByCodePoints(0, count)), ink, look);
                        }
                    }
                }

                @Override
                public void popStyle(Style style) {
                    styles.pop();
                }
            });
        }
        if (last[0] > 0) add(spans, last);
        return new Styled(text.toString(), special[0] ? spans : null);
    }

    private static void append(StringBuilder text, JsonArray spans, int[] last, String s, int color, int bits) {
        if (last[0] > 0 && (last[1] != color || last[2] != bits)) {
            add(spans, last);
            last[0] = 0;
        }
        last[0] += s.codePointCount(0, s.length());
        last[1] = color;
        last[2] = bits;
        text.append(s);
    }

    private static void add(JsonArray spans, int[] last) {
        for (int n : last) spans.add(n);
    }

    /**
     * One side of a sign: {@code x} its four lines, {@code c} the colour, {@code g} the colour around the letters if
     * they glow, {@code s} the spans. 0 if it's empty.
     */
    static com.google.gson.JsonElement side(NbtMap sign, String side) {
        NbtMap nbt = sign == null ? null : sign.getCompound(side, null);
        if (nbt == null || !(nbt.get("messages") instanceof List<?> messages)) return new com.google.gson.JsonPrimitive(0);
        List<Component> lines = messages.stream().limit(4).map(Styled::line).toList();
        Styled all = of(lines, 90);
        if (all.text.isBlank()) return new com.google.gson.JsonPrimitive(0);
        com.google.gson.JsonObject o = new com.google.gson.JsonObject();
        o.addProperty("x", all.text);
        int ink = 0;
        for (int i = 0; i < DYES.length; i++) if (DYES[i].equals(nbt.getString("color", "black"))) ink = INKS[i];
        int dark = (int) ((ink >> 16) * 0.4) << 16 | (int) ((ink >> 8 & 255) * 0.4) << 8 | (int) ((ink & 255) * 0.4);
        boolean glows = nbt.getBoolean("has_glowing_text", false);
        o.addProperty("c", glows ? ink : dark);
        if (glows) o.addProperty("g", ink == 0 ? 0xF0EBCC : dark);
        if (all.spans != null) o.add("s", all.spans);
        return o;
    }

    private static Component line(Object nbt) {
        if (nbt instanceof Map<?, ?> m && m.size() == 1 && m.containsKey("")) nbt = m.get(""); // how a list of different things is kept
        try {
            return org.geysermc.mcprotocollib.protocol.data.DefaultComponentSerializer.nbt().deserialize(nbt);
        } catch (RuntimeException e) {
            return Component.empty();
        }
    }
}
