package dev.farlands.bridge;

import static org.junit.jupiter.api.Assertions.assertEquals;

import org.junit.jupiter.api.Test;

class SlotsTest {
    @Test
    void theSameBothWays() {
        for (int theirs : new int[]{-1, 1, 3, 10, 27, 54}) {
            int all = theirs < 0 ? 46 : theirs + 36;
            for (int i = 0; i < all; i++) assertEquals(i, Slots.toMinecraft(Slots.fromMinecraft(i, theirs), theirs), i + " with " + theirs);
            assertEquals(-1, Slots.fromMinecraft(all, theirs));
        }
    }

    @Test
    void knownPlaces() {
        assertEquals(36, Slots.toMinecraft(0, -1), "first of the quick bar");
        assertEquals(5, Slots.toMinecraft(39, -1), "helmet");
        assertEquals(8, Slots.toMinecraft(36, -1), "boots");
        assertEquals(45, Slots.toMinecraft(40, -1), "other hand");
        assertEquals(54, Slots.toMinecraft(0, 27), "quick bar under a chest");
        assertEquals(27, Slots.toMinecraft(9, 27), "bag under a chest");
        assertEquals(-1, Slots.toMinecraft(39, 27), "no armour under a chest");
        assertEquals(-1, Slots.toMinecraft(Slots.THEIRS + 27, 27));
        assertEquals(-1, Slots.toMinecraft(50, -1));
    }
}
