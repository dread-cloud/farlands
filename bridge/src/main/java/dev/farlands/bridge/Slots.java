package dev.farlands.bridge;

/**
 * Slot numbers. Roblox always uses the same ones: 0-8 the quick bar, 9-35 the bag, 36-39 boots to helmet, 40 the
 * other hand, and {@link #THEIRS} up for what belongs to the open window (a chest, or the player's own crafting
 * space when nothing is open). Minecraft numbers them differently in every window.
 */
public final class Slots {
    public static final int MINE = 41;
    public static final int THEIRS = 100;
    /** The crafting space that is part of the player: what it makes, then four places. */
    public static final int OWN = 5;

    private Slots() {
    }

    /** @param theirs how many slots the open window has of its own, or -1 when none is open. @return -1 if it can't be reached */
    public static int toMinecraft(int slot, int theirs) {
        if (slot >= THEIRS) {
            int n = slot - THEIRS;
            return n < (theirs < 0 ? OWN : theirs) ? n : -1;
        }
        if (slot < 0 || slot >= MINE) return -1;
        if (theirs < 0) return slot < 9 ? 36 + slot : slot < 36 ? slot : slot < 40 ? 8 - (slot - 36) : 45;
        return slot < 9 ? theirs + 27 + slot : slot < 36 ? theirs + slot - 9 : -1;
    }

    /** The other way round. */
    public static int fromMinecraft(int slot, int theirs) {
        if (slot < 0) return -1;
        if (theirs < 0) {
            if (slot < OWN) return THEIRS + slot;
            if (slot < 9) return 36 + 8 - slot;
            return slot < 36 ? slot : slot < 45 ? slot - 36 : slot == 45 ? 40 : -1;
        }
        if (slot < theirs) return THEIRS + slot;
        int n = slot - theirs;
        return n < 27 ? n + 9 : n < 36 ? n - 27 : -1;
    }
}
