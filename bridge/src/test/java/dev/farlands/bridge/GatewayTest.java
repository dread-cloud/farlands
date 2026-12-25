package dev.farlands.bridge;

import static org.junit.jupiter.api.Assertions.*;

import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonParser;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.util.ArrayList;
import java.util.List;
import java.util.logging.Logger;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

class GatewayTest {
    private static final String SECRET = "a-test-secret-that-is-long-enough-000";
    private final List<String> log = new ArrayList<>();
    private final HttpClient http = HttpClient.newHttpClient();
    private Gateway gateway;
    private Host host;

    @BeforeEach
    void start() throws Exception {
        gateway = new Gateway(new Gateway.Settings("127.0.0.1", 0, SECRET, 2, 2), (h, who) -> {
            host = h;
            log.add("join " + who.username());
            return new PlayerLink() {
                @Override
                public void input(JsonArray inputs) {
                    for (JsonElement i : inputs) log.add(who.username() + i);
                }

                @Override
                public void close(String reason) {
                    log.add("leave " + who.username());
                }
            };
        }, state -> "{\"n\":\"block" + state + "\"}", Logger.getAnonymousLogger());
    }

    @AfterEach
    void stop() {
        gateway.close();
    }

    private HttpResponse<String> post(String secret, String server, String body) throws Exception {
        return http.send(HttpRequest.newBuilder(URI.create("http://127.0.0.1:" + gateway.port() + "/v1/sync"))
                .header("Authorization", "Bearer " + secret).header("X-Farlands-Server", server).header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(body)).build(), HttpResponse.BodyHandlers.ofString());
    }

    private String sync(int batch, long ack, String players) throws Exception {
        HttpResponse<String> r = post(SECRET, "server-one", "{\"version\":3,\"batch\":" + batch + ",\"ack\":" + ack + ",\"players\":" + players + "}");
        assertEquals(200, r.statusCode(), r.body());
        return r.body();
    }

    private static String player(int id, String inputs) {
        return "{\"id\":\"" + id + "\",\"name\":\"P" + id + "\",\"attempt\":1,\"inputs\":" + inputs + "}";
    }

    @Test
    void onlyTheSecretGetsIn() throws Exception {
        String body = "{\"version\":3,\"batch\":1,\"ack\":0,\"players\":[" + player(1, "[]") + "]}";
        assertEquals(401, post("wrong", "server-one", body).statusCode());
        assertEquals(401, post(SECRET + "x", "server-one", body).statusCode());
        assertTrue(log.isEmpty());
        assertThrows(IllegalArgumentException.class, () -> new Gateway.Settings("127.0.0.1", 0, "short", 1, 1));
    }

    @Test
    void playersJoinPlayAndLeave() throws Exception {
        sync(1, 0, "[" + player(1, "[]") + "]");
        sync(2, 0, "[" + player(1, "[[\"slot\",3]]") + "]");
        sync(2, 0, "[" + player(1, "[[\"slot\",3]]") + "]"); // a retry isn't played twice
        sync(3, 0, "{}"); // how some Lua encoders write an empty list
        assertEquals(List.of("join P1", "P1[\"slot\",3]", "leave P1"), log);
    }

    @Test
    void badInputHurtsNobodyElse() throws Exception {
        sync(1, 0, "[" + player(1, "[]") + "," + player(2, "[]") + "]");
        sync(2, 0, "[" + player(1, "[[\"move\",1e99,0,0,0,0,0]]") + "," + player(2, "[[\"slot\",1]]") + "]");
        assertEquals(List.of("join P1", "join P2", "P2[\"slot\",1]"), log);
    }

    @Test
    void actionsAreChecked() throws Exception {
        sync(1, 0, "[" + player(1, "[]") + "," + player(2, "[]") + "]");
        sync(2, 0, "[" + player(1, "[[\"hit\",2147483647],[\"item\"],[\"drop\",1],[\"swap\"],[\"stab\"],[\"interact2\",5],[\"use2\",1,2,3,5,0,0.5,1]]") + ","
                + player(2, "[[\"hit\",2147483648]]") + "]");
        sync(3, 0, "[" + player(1, "[]") + "," + player(2, "[[\"swap\",1]]") + "]");
        assertEquals(List.of("P1[\"hit\",2147483647]", "P1[\"item\"]", "P1[\"drop\",1]", "P1[\"swap\"]", "P1[\"stab\"]", "P1[\"interact2\",5]", "P1[\"use2\",1,2,3,5,0,0.5,1]"), log.subList(2, log.size()));
    }

    @Test
    void textsAreChecked() throws Exception {
        sync(1, 0, "[" + player(1, "[]") + "]");
        sync(2, 0, "[" + player(1, "[[\"command\",\"home base\"],[\"chat\",\"hello there\"],[\"name\",4,\"B\u00fcchse\"],[\"fly\",1],[\"phrase\",3],[\"pick\",4,2,1],[\"power\",4,2,6],[\"create\",5,900,64],[\"page\",4,1],[\"copy\",-5,64,9],[\"ride\",1.5,64,2,90,45,-10,273],[\"leap\",100],[\"inside\"],[\"glide\",3]]") + "]");
        assertEquals(14, log.size() - 1);
        int batch = 3;
        for (String bad : new String[]{"[\"command\",\"a\\nb\"]", "[\"command\",\"\u00a74red\"]", "[\"command\",\"" + "a".repeat(257) + "\"]", "[\"command\",5]", "[\"chat\",5]", "[\"chat\",\"a\\nb\"]", "[\"chat\",\"" + "a".repeat(257) + "\"]", "[\"command\"]", "[\"command\",\"a\",\"b\"]",
                "[\"name\",4,\"" + "a".repeat(51) + "\"]", "[\"name\",\"x\",\"y\"]", "[\"fly\",\"1\"]", "[\"create\",5,900,1e9]", "[\"slot\",\"3\"]", "[\"ride\",1,2,3,4,5,6]", "[\"leap\",101]", "[\"leap\",-1]", "[\"inside\",1]"}) {
            sync(batch++, 0, "[" + player(1, "[" + bad + "]") + "]");
            assertEquals(15, log.size(), bad);
        }
    }

    @Test
    void whatIsSeenAndHeardIsToldOnce() throws Exception {
        sync(1, 0, "[" + player(1, "[]") + "," + player(2, "[]") + "]");
        Host.Spot at = new Host.Spot(1, 2, 3, 0, 0);
        com.google.gson.JsonObject baby = new com.google.gson.JsonObject();
        baby.addProperty("b", 1);
        for (String who : new String[]{"1", "2"}) {
            host.spawn(who, "w", 9, "player", "Al", 77, 1, 0.6f, 1.8f, at);
            host.look(who, 9, baby);
            host.look(who, 9, baby);
            host.act(who, 9, 2);
            host.sound("9 hurt", "w", "entity.cow.hurt", 1, 2, 3, 1, 1);
            host.once("stock", () -> List.of(new com.google.gson.JsonObject()));
        }
        String all = sync(2, 0, "[" + player(1, "[]") + "," + player(2, "[]") + "]");
        for (String type : new String[]{"spawn", "look", "act", "sound", "stock"}) {
            assertEquals(1, all.split("\"t\":\"" + type + "\"", -1).length - 1, type + " in " + all);
        }
        assertTrue(all.contains("\"u\":77"));
        host.despawn("1", 9);
        host.act("2", 9, 1);
        assertTrue(sync(3, 0, "[" + player(1, "[]") + "," + player(2, "[]") + "]").contains("\"a\":1"), "whoever still sees it takes over");
    }

    @Test
    void whatHappensIsToldOnce() throws Exception {
        sync(1, 0, "[" + player(1, "[]") + "," + player(2, "[]") + "]");
        Host.Place at = new Host.Place(1, 2, 3);
        for (int who = 0; who < 2; who++) {
            com.google.gson.JsonObject e = new com.google.gson.JsonObject();
            e.addProperty("n", "flame");
            host.happens("flame here", "puff", "w", 1.23456, 2, 3, e);
            host.crack("w", 5, at, 3);
        }
        String all = sync(2, 0, "[" + player(1, "[]") + "," + player(2, "[]") + "]");
        assertEquals(1, all.split("\"t\":\"puff\"", -1).length - 1, all);
        assertTrue(all.contains("\"at\":[1.23,2.0,3.0]"), all);
        assertEquals(1, all.split("\"t\":\"crack\"", -1).length - 1, all);
        for (int i = 0; i < 500; i++) host.happens("flame " + i, "puff", "w", i, 2, 3, new com.google.gson.JsonObject());
        host.crack("w", 5, at, -1);
        host.crack("w", 5, at, -1);
        host.crack("w", 6, at, -1);
        all = sync(3, 2, "[" + player(1, "[]") + "," + player(2, "[]") + "]");
        assertTrue(all.split("\"t\":\"puff\"", -1).length - 1 <= 60, "only so many at once");
        assertEquals(1, all.split("\"n\":-1", -1).length - 1, "stopped once, and only who had started: " + all);
    }

    @Test
    void recipesAreSentOnce() throws Exception {
        sync(1, 0, "[" + player(1, "[]") + "," + player(2, "[]") + "]");
        host.recipes("1", java.util.Map.of(5, "{\"o\":1}"), List.of(), true);
        host.recipes("2", java.util.Map.of(5, "{\"o\":1}"), List.of(4), false);
        String all = sync(2, 0, "[" + player(1, "[[\"carry\",0,9,3,1],[\"quick\",3,100],[\"make\",0,5,1],[\"close\",0]]") + "," + player(2, "[[\"carry\",0,9,3]]") + "]");
        assertEquals(1, all.split("\"t\":\"recipes\"", -1).length - 1);
        assertEquals(2, all.split("\"t\":\"known\"", -1).length - 1);
        assertTrue(all.contains("\"remove\":[4]"));
        assertEquals(4, log.size() - 2, "four good inputs, and none of the bad one");
    }

    @Test
    void nonsenseIsRefused() throws Exception {
        for (String bad : new String[]{"", "[]", "{}", "nope", "{\"version\":3,\"batch\":1,\"ack\":0,\"players\":5}",
                "{\"version\":3,\"batch\":1,\"ack\":0,\"players\":[{\"id\":{}}]}"}) {
            assertEquals(400, post(SECRET, "server-one", bad).statusCode(), bad);
        }
        assertEquals(426, post(SECRET, "server-one", "{\"version\":9,\"batch\":1,\"ack\":0,\"players\":[]}").statusCode());
        assertEquals(413, post(SECRET, "server-one", " ".repeat(1 << 21)).statusCode());
        assertEquals(400, post(SECRET, "bad name!", "{\"version\":3,\"batch\":1,\"ack\":0,\"players\":[]}").statusCode());
        assertTrue(log.isEmpty());
    }

    @Test
    void chunksAreSentOnceForEveryone() throws Exception {
        sync(1, 0, "[" + player(1, "[]") + "," + player(2, "[]") + "]");
        Host.ChunkKey key = new Host.ChunkKey("w", 0, 0);
        int[][] sections = {null, new int[4096]};
        sections[1][0] = 7;
        assertFalse(host.shares("1", key));
        host.chunk("1", key, 0, sections, java.util.Map.of(), java.util.List.of(new Host.Place(1, 2, 3)));
        assertTrue(host.shares("2", key));
        assertFalse(host.shares("2", key), "sent again to someone who has it: must be read");
        String first = sync(2, 0, "[" + player(1, "[]") + "," + player(2, "[]") + "]");
        assertEquals(1, first.split("\"t\":\"chunk\"", -1).length - 1);
        assertTrue(first.indexOf("block7") > 0 && first.indexOf("block7") < first.indexOf("\"t\":\"chunk\""), "described before it's used");
        assertTrue(first.contains("\"f\":1,"), "the lowest ground open to the sky");
        assertTrue(first.contains("\"l\":[[1,2,3]]"), "where its beacons are");
        long seq = JsonParser.parseString(first).getAsJsonObject().get("seq").getAsLong();
        host.unload("1", key);
        assertFalse(sync(3, seq, "[" + player(1, "[]") + "," + player(2, "[]") + "]").contains("unload"), "someone still sees it");
        host.unload("2", key);
        assertTrue(sync(4, seq, "[" + player(1, "[]") + "," + player(2, "[]") + "]").contains("unload"));
    }
}
