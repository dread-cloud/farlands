package dev.farlands.bridge;

import com.google.gson.JsonArray;
import com.google.gson.JsonElement;
import com.google.gson.JsonObject;
import com.google.gson.JsonParseException;
import com.google.gson.JsonParser;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import java.io.IOException;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.logging.Level;
import java.util.logging.Logger;
import java.util.zip.GZIPOutputStream;

/**
 * The web server Roblox servers call. One route does everything: {@code POST /v1/sync} carries what
 * every player on that Roblox server did, and answers with what changed (docs/protocol.md).
 */
public final class Gateway implements AutoCloseable {
    public static final int VERSION = 3;

    public record Settings(String bind, int port, String secret, int maxHosts, int maxPlayersPerHost) {
        public Settings {
            if (secret == null || secret.length() < 32) throw new IllegalArgumentException("The secret must be at least 32 characters");
        }
    }

    record PlayerBatch(RobloxIdentity who, long attempt, JsonArray inputs) {
    }

    record Batch(long number, long ack, List<PlayerBatch> players) {
    }

    private static final class Refused extends Exception {
        final int status;

        Refused(int status, String message) {
            super(message);
            this.status = status;
        }
    }

    private static final int MAX_BODY = 1 << 20;
    private static final int MAX_RESPONSE = 512 * 1024;
    private static final int MAX_INPUTS = 80; // per player per call: two seconds of movement, and then some
    private static final int MAX_COMMAND = 256;
    private static final int MAX_NAME = 50;
    private static final int MAX_LINE = 60; // of a sign
    private static final int MAX_TITLE = 32, MAX_PAGE = 1024, MAX_PAGES = 100; // of a book, by Minecraft's rules
    private static final long LINGER_NANOS = 110_000_000L; // the server needs up to two of its ticks
    private static final long HOST_TIMEOUT_NANOS = 30_000_000_000L;

    private final Settings settings;
    private final byte[] expected;
    private final PlayerLink.Connector connector;
    private final PlayerLink.BlockCatalog catalog;
    private final Logger log;
    private final Map<String, Host> hosts = new ConcurrentHashMap<>();
    private final ExecutorService threads = Executors.newVirtualThreadPerTaskExecutor();
    private final HttpServer server;

    public Gateway(Settings settings, PlayerLink.Connector connector, PlayerLink.BlockCatalog catalog, Logger log) throws IOException {
        this.settings = settings;
        this.expected = ("Bearer " + settings.secret()).getBytes(StandardCharsets.UTF_8);
        this.connector = connector;
        this.catalog = catalog;
        this.log = log;
        server = HttpServer.create(new InetSocketAddress(settings.bind(), settings.port()), 64);
        server.setExecutor(threads);
        server.createContext("/", this::handle);
        server.start();
    }

    public int port() {
        return server.getAddress().getPort();
    }

    public int hosts() {
        return hosts.size();
    }

    public int players() {
        return hosts.values().stream().mapToInt(Host::players).sum();
    }

    /** Call about once a second: a Roblox server that went silent has its players taken off the server. */
    public void expire() {
        long now = System.nanoTime();
        hosts.values().removeIf(h -> {
            if (now - h.lastSeenNanos < HOST_TIMEOUT_NANOS) return false;
            h.closeAll("Lost connection to Roblox");
            return true;
        });
    }

    private void handle(HttpExchange ex) throws IOException {
        try (ex) {
            String body;
            int status = 200;
            try {
                body = answer(ex);
            } catch (Refused e) {
                status = e.status;
                body = error(e.getMessage());
            } catch (JsonParseException | IllegalStateException | IllegalArgumentException | UnsupportedOperationException | ClassCastException | NullPointerException e) {
                status = 400; // gson's complaints about a wrong shape, and our own checks
                body = error("Bad request");
            } catch (RuntimeException e) {
                log.log(Level.SEVERE, "Bridge request failed", e);
                status = 500;
                body = error("Internal error");
            }
            byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
            ex.getResponseHeaders().set("Content-Type", "application/json");
            String accepts = ex.getRequestHeaders().getFirst("Accept-Encoding");
            if (bytes.length > 1024 && accepts != null && accepts.contains("gzip")) {
                ex.getResponseHeaders().set("Content-Encoding", "gzip");
                ex.sendResponseHeaders(status, 0);
                try (GZIPOutputStream out = new GZIPOutputStream(ex.getResponseBody())) {
                    out.write(bytes);
                }
            } else {
                ex.sendResponseHeaders(status, bytes.length);
                ex.getResponseBody().write(bytes);
            }
        }
    }

    private String answer(HttpExchange ex) throws IOException, Refused {
        String auth = ex.getRequestHeaders().getFirst("Authorization");
        if (auth == null || !MessageDigest.isEqual(auth.getBytes(StandardCharsets.UTF_8), expected)) throw new Refused(401, "Wrong secret");
        if (!ex.getRequestURI().getPath().equals("/v1/sync")) throw new Refused(404, "Not found");
        if (!ex.getRequestMethod().equals("POST")) throw new Refused(405, "Use POST");
        String id = ex.getRequestHeaders().getFirst("X-Farlands-Server");
        if (id == null || !id.matches("[A-Za-z0-9_-]{8,64}")) throw new Refused(400, "Bad X-Farlands-Server header");

        byte[] raw = ex.getRequestBody().readNBytes(MAX_BODY + 1);
        if (raw.length > MAX_BODY) { // hanging up halfway would lose the answer, and Roblox would send it all again
            for (int i = 0; i < 16 && ex.getRequestBody().readNBytes(MAX_BODY).length > 0; i++) ;
            throw new Refused(413, "Too much data");
        }
        JsonObject json = JsonParser.parseString(new String(raw, StandardCharsets.UTF_8)).getAsJsonObject();
        if (json.get("version").getAsInt() != VERSION) throw new Refused(426, "The Roblox game and the plugin are different versions");
        Batch batch = parse(json);

        Host host;
        synchronized (hosts) {
            host = hosts.get(id);
            if (host == null) {
                if (hosts.size() >= settings.maxHosts()) throw new Refused(503, "Too many Roblox servers");
                hosts.put(id, host = new Host(id, catalog));
            }
        }
        host.apply(batch, connector, settings.maxPlayersPerHost());
        if (batch.players().stream().anyMatch(p -> hurried(p.inputs()))) {
            try {
                host.linger(LINGER_NANOS);
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
        }
        return host.respond(MAX_RESPONSE);
    }

    private static final java.util.Set<String> CLICKS = java.util.Set.of("hit", "stab", "use", "use2", "item", "item2", "interact", "interact2", "dig", "press", "quick", "carry", "make", "pick");

    /** Whether they did something they want to see the outcome of. */
    public static boolean hurried(JsonArray inputs) {
        for (JsonElement i : inputs) if (CLICKS.contains(i.getAsJsonArray().get(0).getAsString())) return true;
        return false;
    }

    static Batch parse(JsonObject json) {
        List<PlayerBatch> players = new ArrayList<>();
        for (JsonElement e : list(json.get("players"))) {
            JsonObject p = e.getAsJsonObject();
            JsonArray inputs = p.has("inputs") ? list(p.get("inputs")) : new JsonArray();
            if (!allGood(inputs)) inputs = new JsonArray(); // this player's own problem, nobody else's
            players.add(new PlayerBatch(new RobloxIdentity(p.get("id").getAsLong(), p.get("name").getAsString()),
                    p.has("attempt") ? p.get("attempt").getAsLong() : 0, inputs));
        }
        return new Batch(json.get("batch").getAsLong(), json.get("ack").getAsLong(), players);
    }

    /** Lua can't tell an empty list from an empty object, so some encoders send {} for []. */
    private static JsonArray list(JsonElement e) {
        return e.isJsonObject() && e.getAsJsonObject().isEmpty() ? new JsonArray() : e.getAsJsonArray();
    }

    private static boolean allGood(JsonArray inputs) {
        if (inputs.size() > MAX_INPUTS) return false;
        try {
            for (JsonElement i : inputs) checkInput(i.getAsJsonArray());
            return true;
        } catch (IllegalStateException | IllegalArgumentException | UnsupportedOperationException | IndexOutOfBoundsException e) {
            return false;
        }
    }

    /** [kind, number, number, ...]: every number finite and in a sane range, the count right for its kind. */
    private static void checkInput(JsonArray in) {
        switch (in.get(0).getAsString()) {
            case "sign" -> { // x, y, z, 1 for the front, and four lines, each a text or 0 if it stays as it is
                if (in.size() != 9) throw new IllegalArgumentException("Wrong input length");
                for (int i = 1; i < 5; i++) number(in, i, 3.0e7);
                for (int i = 5; i < 9; i++) if (in.get(i).getAsJsonPrimitive().isNumber()) number(in, i, 0); else text(in, i, MAX_LINE);
                return;
            }
            case "book" -> { // its title when it's done or 0, how many pages there are, and those that changed: which, text, ...
                if (in.size() < 3 || in.size() > 3 + 2 * MAX_PAGES || in.size() % 2 == 0) throw new IllegalArgumentException("Wrong input length");
                if (in.get(1).getAsJsonPrimitive().isNumber()) number(in, 1, 0); else text(in, 1, MAX_TITLE);
                number(in, 2, MAX_PAGES);
                for (int i = 3; i < in.size(); i += 2) {
                    number(in, i, MAX_PAGES);
                    page(in, i + 1);
                }
                return;
            }
            default -> {
            }
        }
        int numbers = switch (in.get(0).getAsString()) {
            case "move" -> 6; // x, y, z, yaw, pitch, flags
            case "ride" -> 7; // where it is (x, y, z, yaw), where they look (yaw, pitch), flags
            case "use", "use2" -> 7; // the 2: with the other hand. x, y, z, face, and where on the block (0-1 each)
            case "dig" -> 4; // x, y, z, face
            case "slot", "teleported", "drop", "hit", "interact", "interact2" -> 1;
            case "carry" -> 4; // window, from, to, how much
            case "press", "throw", "make" -> 3; // window, slot or recipe, and which button or how many
            case "quick" -> 2; // window, slot
            case "close", "fly", "phrase", "leap", "glide", "watch" -> 1; // window; on or off; which one
            case "pick", "power", "create" -> 3; // window, choice, how; window and two effects; slot, item, count
            case "page" -> 2; // window, which
            case "copy" -> 3; // x, y, z
            case "command", "chat" -> {
                text(in, 1, MAX_COMMAND);
                yield 0;
            }
            case "name" -> { // window, text
                text(in, 2, MAX_NAME);
                yield 1;
            }
            case "undig", "respawn", "item", "item2", "swing", "stab", "release", "swap", "inside" -> 0;
            default -> throw new IllegalArgumentException("Unknown input");
        };
        boolean words = List.of("command", "chat", "name").contains(in.get(0).getAsString());
        if (in.size() != numbers + (words ? 2 : 1)) throw new IllegalArgumentException("Wrong input length");
        for (int i = 1; i <= numbers; i++) {
            if (!in.get(i).getAsJsonPrimitive().isNumber()) throw new IllegalArgumentException("Not a number");
            double v = in.get(i).getAsDouble();
            boolean entity = in.get(0).getAsString().equals("hit") || in.get(0).getAsString().startsWith("interact");
            if (!(Math.abs(v) <= (entity ? Integer.MAX_VALUE : 3.0e7))) throw new IllegalArgumentException("Number out of range");
        }
        if ((in.get(0).getAsString().startsWith("use") || in.get(0).getAsString().equals("dig")) && (in.get(4).getAsInt() < 0 || in.get(4).getAsInt() > 5)) throw new IllegalArgumentException("Bad face");
        if (in.get(0).getAsString().equals("leap") && (in.get(1).getAsInt() < 0 || in.get(1).getAsInt() > 100)) throw new IllegalArgumentException("Bad leap");
        if (in.get(0).getAsString().equals("slot") && (in.get(1).getAsInt() < 0 || in.get(1).getAsInt() > 8)) throw new IllegalArgumentException("Bad slot");
    }

    private static void text(JsonArray in, int i, int most) {
        if (!in.get(i).getAsJsonPrimitive().isString()) throw new IllegalArgumentException("Not a text");
        String s = in.get(i).getAsString();
        if (s.length() > most || s.chars().anyMatch(c -> c < ' ' || c == 127 || c == '\u00a7')) throw new IllegalArgumentException("Bad text");
    }

    private static void number(JsonArray in, int i, double most) {
        if (!in.get(i).getAsJsonPrimitive().isNumber() || !(Math.abs(in.get(i).getAsDouble()) <= most)) throw new IllegalArgumentException("Bad number");
    }

    /** A page of a book: the only text with line breaks. */
    private static void page(JsonArray in, int i) {
        if (!in.get(i).getAsJsonPrimitive().isString()) throw new IllegalArgumentException("Not a text");
        String s = in.get(i).getAsString();
        if (s.length() > MAX_PAGE || s.chars().anyMatch(c -> c < ' ' && c != '\n' || c == 127 || c == '\u00a7')) throw new IllegalArgumentException("Bad text");
    }

    private static String error(String message) {
        JsonObject o = new JsonObject();
        o.addProperty("error", message);
        return o.toString();
    }

    @Override
    public void close() {
        server.stop(0);
        hosts.values().forEach(h -> h.closeAll("Server closed"));
        hosts.clear();
        threads.shutdownNow();
    }
}
