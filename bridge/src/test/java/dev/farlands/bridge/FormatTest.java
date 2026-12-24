package dev.farlands.bridge;

import static org.junit.jupiter.api.Assertions.*;

import com.google.gson.JsonObject;
import com.google.gson.JsonParser;
import java.util.Arrays;
import java.util.UUID;
import org.junit.jupiter.api.Test;

class FormatTest {
    @Test
    void identityIsPermanentAndRecognisable() {
        RobloxIdentity a = new RobloxIdentity(123456789, "BuilderFan_2015");
        assertEquals(UUID.fromString("52424c58-0000-0000-0000-0000075bcd15"), a.uuid());
        assertEquals(a.uuid(), new RobloxIdentity(123456789, "Renamed").uuid());
        assertTrue(RobloxIdentity.isRoblox(a.uuid()));
        assertFalse(RobloxIdentity.isRoblox(UUID.randomUUID()));
        assertNotEquals(a.address(), new RobloxIdentity(123456790, "Other").address());
    }

    @Test
    void longNamesAreCutButStayUnique() {
        String one = new RobloxIdentity(1000001, "abcdefghijklmnopqrst").minecraftName("+");
        String two = new RobloxIdentity(1000002, "abcdefghijklmnopqrsu").minecraftName("+");
        assertEquals("+Short", new RobloxIdentity(5, "Short").minecraftName("+"));
        assertTrue(one.length() <= 16 && two.length() <= 16);
        assertNotEquals(one, two);
    }

    /** The same text is in roblox/tests/unit.luau, so both ends agree on the format. */
    @Test
    void sectionFormatMatchesTheGame() {
        int[] states = new int[4096];
        Arrays.fill(states, 0, 256, 1);
        StringBuilder out = new StringBuilder();
        Sections.append(out, 0, states);
        assertEquals("{\"y\":0,\"p\":[1,0],\"d\":\"gAIAgB4B\"}", out.toString().replace(" ", ""));
        assertEquals(0x321, Sections.index(1, 3, 2));
    }

    @Test
    void outboxKeepsEventsUntilConfirmed() {
        Outbox box = new Outbox();
        box.add(null, "1");
        box.add("where", "2");
        box.add("where", "3");
        assertEquals("[1,3]", events(box, 0));
        assertEquals("[1,3]", events(box, 0)); // the answer got lost: same again
        box.ack(1);
        assertEquals("[3]", events(box, 1));
        box.ack(3);
        assertEquals("[]", events(box, 3));
        assertEquals(0, box.size());
    }

    private static String events(Outbox box, long acked) {
        StringBuilder out = new StringBuilder("{");
        box.write(out, acked, 1000);
        JsonObject o = JsonParser.parseString(out.append('}').toString()).getAsJsonObject();
        return o.get("events").toString();
    }
}
