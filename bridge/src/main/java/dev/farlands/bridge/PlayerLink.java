package dev.farlands.bridge;

import com.google.gson.JsonArray;

/** One Roblox player's connection to the Minecraft server. */
public interface PlayerLink {
    /** Inputs in the order the player made them (docs/protocol.md). Called with well-formed, bounded input only. */
    void input(JsonArray inputs);

    void close(String reason);

    /** Makes links. Must return quickly; the join itself happens in the background. */
    interface Connector {
        PlayerLink connect(Host host, RobloxIdentity who);
    }

    /** Describes a block state for Roblox: how it looks and what you bump into. */
    interface BlockCatalog {
        String describe(int state);

        /** Whether it fills its block and hides everything behind it. */
        default boolean hides(int state) {
            return state != 0;
        }
    }
}
