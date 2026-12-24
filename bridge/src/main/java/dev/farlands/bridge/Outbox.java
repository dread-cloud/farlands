package dev.farlands.bridge;

import java.util.HashMap;
import java.util.Iterator;
import java.util.Map;
import java.util.TreeMap;

/**
 * Events waiting for one Roblox server, kept until it says it has them, so a lost response loses
 * nothing. An event with a key replaces the unconfirmed one before it (only the newest position matters).
 * Not thread-safe: {@link Host} guards it.
 */
final class Outbox {
    private record Event(Object key, String json) {
    }

    private final TreeMap<Long, Event> events = new TreeMap<>();
    private final Map<Object, Long> keyed = new HashMap<>();
    private long seq;

    void add(Object key, String json) {
        long n = ++seq;
        if (key != null) {
            Long old = keyed.put(key, n);
            if (old != null) events.remove(old);
        }
        events.put(n, new Event(key, json));
    }

    void ack(long upTo) {
        Iterator<Map.Entry<Long, Event>> it = events.headMap(upTo, true).entrySet().iterator();
        while (it.hasNext()) {
            Map.Entry<Long, Event> e = it.next();
            if (e.getValue().key() != null) keyed.remove(e.getValue().key(), e.getKey());
            it.remove();
        }
    }

    /** Writes {@code "seq":n,"more":bool,"events":[...]}, oldest first, up to about maxChars. */
    void write(StringBuilder out, long acked, int maxChars) {
        StringBuilder list = new StringBuilder();
        long last = acked;
        boolean more = false;
        for (Map.Entry<Long, Event> e : events.entrySet()) {
            String json = e.getValue().json();
            if (!list.isEmpty() && list.length() + json.length() > maxChars) {
                more = true;
                break;
            }
            if (!list.isEmpty()) list.append(',');
            list.append(json);
            last = e.getKey();
        }
        out.append("\"seq\":").append(last).append(",\"more\":").append(more).append(",\"events\":[").append(list).append(']');
    }

    int size() {
        return events.size();
    }
}
