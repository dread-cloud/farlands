package dev.farlands.plugin;

import com.google.gson.JsonArray;
import net.kyori.adventure.text.Component;
import net.kyori.adventure.text.flattener.ComponentFlattener;
import net.kyori.adventure.text.flattener.FlattenerListener;
import net.kyori.adventure.text.format.NamedTextColor;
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
    private static final String[] DYES = {"white", "orange", "magenta", "light_blue", "yellow", "lime", "pink", "gray", "light_gray", "cyan", "purple", "blue", "brown", "green", "red", "black"};
    private static final int[] INKS = {0xFFFFFF, 0xFF681F, 0xFF00FF, 0x9AC0CD, 0xFFFF00, 0xBFFF00, 0xFF69B4, 0x808080, 0xD3D3D3, 0x00FFFF, 0xA020F0, 0x0000FF, 0x8B4513, 0x00FF00, 0xFF0000, 0x000000};

    static Styled of(Component c, int most) {
        return c == null ? NONE : of(List.of(c), most);
    }

    /** Several lines as one text, with at most that many letters each. */
    static Styled of(List<Component> lines, int most) {
        StringBuilder text = new StringBuilder();
        JsonArray spans = new JsonArray();
        int[] last = {0, -1, 0}; // the stretch being added to
        boolean[] special = {false};
        for (int i = 0; i < lines.size(); i++) {
            if (i > 0) append(text, spans, last, "\n", last[1], last[2]);
            int[] room = {most};
            ArrayDeque<Style> styles = new ArrayDeque<>();
            ComponentFlattener.basic().flatten(lines.get(i), new FlattenerListener() {
                @Override
                public void pushStyle(Style style) {
                    styles.push(styles.isEmpty() ? style : styles.peek().merge(style));
                }

                @Override
                public void component(String s) {
                    s = s.replaceAll("[\\p{Cntrl}\u00a7]", "");
                    int count = Math.min(room[0], s.codePointCount(0, s.length()));
                    if (count == 0) return;
                    room[0] -= count;
                    Style style = styles.isEmpty() ? Style.empty() : styles.peek();
                    TextColor color = style.color();
                    int bits = 0;
                    if (style.hasDecoration(TextDecoration.BOLD)) bits |= 1;
                    if (style.hasDecoration(TextDecoration.ITALIC)) bits |= 2;
                    if (style.hasDecoration(TextDecoration.UNDERLINED)) bits |= 4;
                    if (style.hasDecoration(TextDecoration.STRIKETHROUGH)) bits |= 8;
                    if (color != null && !color.equals(NamedTextColor.WHITE) || bits != 0) special[0] = true;
                    append(text, spans, last, s.substring(0, s.offsetByCodePoints(0, count)), color == null ? -1 : color.value(), bits);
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
