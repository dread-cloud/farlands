package dev.farlands.bridge;

import java.io.ByteArrayOutputStream;
import java.util.Base64;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Wire format of a 16x16x16 chunk section: a palette of block state ids, then runs of
 * (length, palette index) as varints in y, z, x order, base64 encoded.
 */
public final class Sections {
    public static final int SIZE = 4096;

    private Sections() {
    }

    public static int index(int x, int y, int z) {
        return (y & 15) << 8 | (z & 15) << 4 | x & 15;
    }

    /** Appends {@code {"y":sectionY,"p":[...],"d":"..."}}. */
    static void append(StringBuilder out, int sectionY, int[] states) {
        Map<Integer, Integer> palette = new LinkedHashMap<>();
        ByteArrayOutputStream runs = new ByteArrayOutputStream(256);
        int i = 0;
        while (i < SIZE) {
            int state = states[i];
            int start = i;
            while (i < SIZE && states[i] == state) i++;
            Integer index = palette.putIfAbsent(state, palette.size());
            varint(runs, i - start);
            varint(runs, index == null ? palette.size() - 1 : index);
        }
        out.append("{\"y\":").append(sectionY).append(",\"p\":").append(palette.keySet())
                .append(",\"d\":\"").append(Base64.getEncoder().encodeToString(runs.toByteArray())).append("\"}");
    }

    private static void varint(ByteArrayOutputStream out, int v) {
        while (v > 127) {
            out.write(v & 127 | 128);
            v >>>= 7;
        }
        out.write(v);
    }
}
