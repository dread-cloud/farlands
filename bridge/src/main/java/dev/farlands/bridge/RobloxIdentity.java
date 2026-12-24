package dev.farlands.bridge;

import java.net.InetAddress;
import java.net.UnknownHostException;
import java.util.UUID;

/**
 * Who a Roblox player is on the Minecraft server. Same idea as Floodgate: the UUID comes from the
 * platform's permanent account id, never from the name, and a prefix keeps names apart from Java's.
 */
public record RobloxIdentity(long userId, String username) {

    /** "RBLX". The version digit of the UUID is 0, so it can't be a Mojang (4), offline (3) or Floodgate id. */
    private static final long UUID_HIGH = 0x52424C5800000000L;
    private static final int MAX_NAME = 16;

    public RobloxIdentity {
        if (userId <= 0 || userId > 0xFFFF_FFFF_FFFFL) throw new IllegalArgumentException("Bad Roblox user id");
        if (username == null || !username.matches("[A-Za-z0-9_]{1,32}")) throw new IllegalArgumentException("Bad Roblox username");
    }

    public UUID uuid() {
        return new UUID(UUID_HIGH, userId);
    }

    public static boolean isRoblox(UUID id) {
        return id.getMostSignificantBits() == UUID_HIGH;
    }

    /** At most 16 characters. Names that don't fit are cut and end in part of the user id. */
    public String minecraftName(String prefix) {
        String full = prefix + username;
        if (full.length() <= MAX_NAME) return full;
        String tail = "_" + Long.toString(userId % (36 * 36 * 36 * 36), 36);
        return full.substring(0, MAX_NAME - tail.length()) + tail;
    }

    /**
     * Roblox never tells games a player's IP. Each player gets their own private address (fd52::/16,
     * their id in the network part), so IP bans and shared-IP checks don't treat them all as one person.
     */
    public InetAddress address() {
        byte[] b = new byte[16];
        b[0] = (byte) 0xfd;
        b[1] = 0x52;
        for (int i = 0; i < 6; i++) b[2 + i] = (byte) (userId >>> (40 - 8 * i));
        b[15] = 1;
        try {
            return InetAddress.getByAddress(b);
        } catch (UnknownHostException e) {
            throw new AssertionError(e);
        }
    }
}
