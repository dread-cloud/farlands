import com.mojang.blaze3d.vertex.PoseStack;
import java.io.*;
import java.lang.reflect.*;
import java.nio.file.*;
import java.util.*;
import java.util.function.*;
import net.minecraft.client.model.*;
import net.minecraft.client.model.geom.*;
import net.minecraft.client.renderer.*;
import net.minecraft.client.renderer.entity.*;
import net.minecraft.client.renderer.entity.state.*;
import net.minecraft.client.renderer.rendertype.*;
import net.minecraft.client.renderer.state.level.CameraRenderState;
import net.minecraft.core.registries.BuiltInRegistries;
import net.minecraft.world.entity.*;
import org.joml.*;
import java.lang.Math;

/**
 * Reads the shapes of Minecraft's mobs, and how they move, out of your own copy of the game, by letting its own code
 * draw every one of them and writing down what it draws. Nothing is shown: it only needs the files.
 *
 *   java -cp "26.3.jar:<server folder>/libraries/..." scripts/Mobs.java mobs.json
 *
 * "kinds" are the models, by name; _baby, :which kind, and !sit, !sneak or !mad (attacking) come after it. Of each: r its
 * rig, f 1 if it turns the other way, s its pieces [shape, bone, textures over each other, 1 if see-through], h and o
 * where its hands are [bone, position, turn], w the same as s for what it can wear, e its wings if it can have them
 * [shape around its hinge, 1 left or -1 right, where the hinge is]. A texture is name|dye|z: {1} in its name is the
 * first word of which kind it is (look.k in docs/protocol.md), a dye is a colour, c its own, c0 its own or white, c1 its own
 * unless white, k3 the third word; z is hidden when shorn. "rigs": b the bones [position, how far each turns with the
 * head sideways and up, in 1/100], and i idle, w walking, a hitting: 0 or [how long, how many moments, {bone: position
 * and turn at each}]. "shapes": boxes [corners, sides of 4 times corner, u, v]. Numbers are in 1/1000 of a block,
 * 1/4000 for turns, 1/8192 for textures, and shapes 1, 2, 3 are the first, second, third.
 *
 * What it writes belongs to Mojang, like textures: for private testing, never to publish or commit.
 */
public class Mobs {
    // ---- what the game draws ------------------------------------------------------------------------------------
    static final class Piece { // one part of one model, as drawn at one moment
        Matrix4f at; List<ModelPart.Cube> cubes = List.of(); String texture; int tint; boolean clear; int layer; String name; float w, h;
    }

    static final Field CUBES = field(ModelPart.class, "cubes"), CHILDREN = field(ModelPart.class, "children");
    static final Field STATE = field(RenderType.class, "state"), TEXTURES = field(RenderSetup.class, "textures");

    static Field field(Class<?> c, String name) {
        for (Class<?> k = c; k != null; k = k.getSuperclass()) {
            try { Field f = k.getDeclaredField(name); f.setAccessible(true); return f; } catch (NoSuchFieldException e) { }
        }
        return null;
    }

    static void set(Object o, String name, Object value) {
        Field f = field(o.getClass(), name);
        if (f == null) return;
        try { f.set(o, value); } catch (IllegalAccessException e) { throw new RuntimeException(e); }
    }

    static Object get(Object o, String name) {
        try { return field(o.getClass(), name).get(o); } catch (IllegalAccessException e) { throw new RuntimeException(e); }
    }

    static String texture(Object type) throws Exception {
        if (type == null) return null;
        Object binding = ((Map<?, ?>) TEXTURES.get(STATE.get(type))).get("Sampler0");
        if (binding == null) return null;
        Method m = binding.getClass().getDeclaredMethod("location"); m.setAccessible(true);
        String s = m.invoke(binding).toString();
        return s.replace("minecraft:", "").replaceFirst("^textures/", "").replaceFirst("\\.png$", "");
    }

    @SuppressWarnings("unchecked")
    static void walk(ModelPart part, String path, PoseStack pose, Consumer<Object[]> each) throws Exception {
        if (!part.visible) return;
        pose.pushPose();
        part.translateAndRotate(pose);
        each.accept(new Object[]{path, new Matrix4f(pose.last().pose()), part.skipDraw ? List.of() : CUBES.get(part)});
        for (var e : ((Map<String, ModelPart>) CHILDREN.get(part)).entrySet()) walk(e.getValue(), path + "/" + e.getKey(), pose, each);
        pose.popPose();
    }

    static final Set<String> SKIP = Set.of("entity/creeper/creeper_armor", "entity/wither/wither_armor", "entity/breeze/breeze_wind", "entity/enderdragon/dragon_exploding", "entity/end_crystal/end_crystal_beam", "entity/guardian/guardian_beam", "entity/trident/trident_riptide");
    static final CameraRenderState CAMERA = new CameraRenderState();
    static Matrix4f mainPose; static Model<?> mainModel; // of the last one drawn

    @SuppressWarnings({"unchecked", "rawtypes"})
    static LinkedHashMap<String, Piece> draw(EntityRenderer renderer, EntityRenderState state) {
        var out = new LinkedHashMap<String, Piece>();
        int[] layer = {0};
        mainPose = null;
        var collector = (SubmitNodeCollector) Proxy.newProxyInstance(Mobs.class.getClassLoader(), new Class[]{SubmitNodeCollector.class}, (p, m, x) -> {
            if (m.getName().equals("order")) return p;
            if (m.isDefault()) return InvocationHandler.invokeDefault(p, m, x);
            if (!m.getName().equals("submitModel")) return null;
            String texture = texture(x[3]);
            if (texture == null || SKIP.contains(texture)) return null;
            Model model = (Model) x[0];
            PoseStack pose = (PoseStack) x[2];
            if (mainPose == null) { mainPose = new Matrix4f(pose.last().pose()); mainModel = model; }
            model.setupAnim(x[1]);
            int n = layer[0]++;
            boolean clear = ((RenderType) x[3]).hasBlending();
            int tint = (int) x[6];
            if (tint >>> 24 < 100) return null; // hardly there
            walk(model.root(), "", pose, a -> {
                Piece q = new Piece();
                q.name = (String) a[0]; q.at = (Matrix4f) a[1]; q.cubes = (List<ModelPart.Cube>) a[2];
                q.texture = texture; q.tint = tint & 0xFFFFFF; q.clear = clear; q.layer = n;
                out.put(n + q.name, q);
            });
            return null;
        });
        try {
            renderer.submit(state, new PoseStack(), collector, CAMERA);
        } catch (NullPointerException e) {
            if (out.isEmpty()) throw e; // some need a window for what comes after the model (a boat's water, a fishing line)
        }
        return out;
    }

    // ---- the moments we look at ---------------------------------------------------------------------------------
    record Scene(String key, EntityRenderer<?, ?> renderer, Consumer<EntityRenderState> setup, BiConsumer<EntityRenderState, Float> idle, BiConsumer<EntityRenderState, Float> walk) { }

    static EntityRenderState fresh(Scene s) {
        EntityRenderState state = s.renderer.createRenderState();
        if (state instanceof LivingEntityRenderState l) { l.bodyRot = 180; l.isInWater = true; } else set(state, "yRot", 180f);
        s.setup.accept(state);
        return state;
    }

    static LinkedHashMap<String, Piece> at(Scene s, Consumer<EntityRenderState> change) {
        EntityRenderState state = fresh(s);
        s.idle.accept(state, 0f);
        change.accept(state);
        return draw(s.renderer, state);
    }

    // ---- limbs: parts that always move together -------------------------------------------------------------------
    static final class Bone { List<String> parts = new ArrayList<>(); Vector3f pivot; float yaw, pitch; }

    /** How each part moved since `rest`. */
    static Map<String, Matrix4f> moved(Map<String, Piece> rest, Map<String, Piece> now) {
        var out = new HashMap<String, Matrix4f>();
        for (var e : rest.entrySet()) {
            Piece n = now.get(e.getKey());
            Matrix4f from = e.getValue().at;
            out.put(e.getKey(), n == null || Math.abs(from.determinant()) < 1e-9 ? new Matrix4f() : new Matrix4f(n.at).mul(new Matrix4f(from).invert()));
        }
        return out;
    }

    static float apart(Matrix4f a, Matrix4f b) {
        float[] x = a.get(new float[16]), y = b.get(new float[16]);
        float d = 0;
        for (int i = 0; i < 16; i++) d = Math.max(d, Math.abs(x[i] - y[i]));
        return d;
    }

    static float apart(Map<String, Matrix4f> a, Map<String, Matrix4f> b) {
        float d = 0;
        for (var e : a.entrySet()) d = Math.max(d, apart(e.getValue(), b.get(e.getKey())));
        return d;
    }

    record Track(float period, List<Map<String, Matrix4f>> frames) { }

    /** The shortest stretch of a movement that repeats, in as few pictures as follow it closely. */
    static Track track(Map<String, Piece> rest, Function<Float, Map<String, Piece>> when, float longest) {
        Function<Float, Map<String, Matrix4f>> pose = t -> moved(rest, when.apply(t));
        var first = pose.apply(0f);
        float size = 0;
        for (float t = 0.37f; t < longest; t += 1.3f) size = Math.max(size, apart(first, pose.apply(t)));
        if (size < 0.09f) return null;
        float best = 0, bestOff = Float.MAX_VALUE;
        float[] probes = {0, 3.1f, 7.7f, 13.3f, 19.9f};
        var at = new ArrayList<Map<String, Matrix4f>>();
        for (float p : probes) at.add(pose.apply(p));
        for (float period = 2; period <= longest; period += 0.05f) {
            float off = 0;
            for (int i = 0; i < probes.length && off < bestOff; i++) off = Math.max(off, apart(at.get(i), pose.apply(probes[i] + period)));
            if (off < bestOff - 0.02f * size) { bestOff = off; best = period; }
            if (bestOff < 0.05f * size && period > best + 0.6f) break;
        }
        for (int n : new int[]{6, 8, 12, 16, 24, 32, 48, 64}) {
            var frames = new ArrayList<Map<String, Matrix4f>>();
            for (int i = 0; i < n; i++) frames.add(pose.apply(i * best / n));
            float worst = 0;
            for (int i = 0; i < n; i++) {
                var middle = pose.apply((i + 0.5f) * best / n);
                var a = frames.get(i); var b = frames.get((i + 1) % n);
                for (var e : middle.entrySet()) worst = Math.max(worst, apart(e.getValue(), new Matrix4f(a.get(e.getKey())).lerp(b.get(e.getKey()), 0.5f)));
            }
            if (worst < Math.max(0.03f, 0.05f * size) || n == 64) return new Track(best, frames);
        }
        return null;
    }

    // ---- writing it down ----------------------------------------------------------------------------------------
    static final Map<String, Integer> SHAPES = new LinkedHashMap<>(), RIGS = new LinkedHashMap<>();

    static int number(Map<String, Integer> in, String what) { return in.computeIfAbsent(what, k -> in.size() + 1); }

    static long r(double v, int scale) { return Math.round(v * scale); }

    /** A box: where its 8 corners are (1/1000 block), then for each side the numbers of its 4 corners and the texture around it (1/8192). */
    static String box(ModelPart.Cube cube, Matrix4f at) {
        var corners = new ArrayList<Vector3f>();
        StringBuilder sides = new StringBuilder();
        for (ModelPart.Polygon side : cube.polygons) {
            var v = side.vertices();
            var p = new Vector3f[4];
            for (int i = 0; i < 4; i++) p[i] = at.transformPosition(new Vector3f(v[i].x() / 16, v[i].y() / 16, v[i].z() / 16));
            Vector3f across = new Vector3f(p[2]).sub(p[0]).cross(new Vector3f(p[3]).sub(p[1]));
            if (across.length() < 1e-5) continue; // a flat box has no sides
            Vector3f out = at.transformDirection(new Vector3f(side.normal()));
            // Everything is seen from both sides, so the two sides of something flat stand a hair apart
            if (cube.maxX == cube.minX || cube.maxY == cube.minY || cube.maxZ == cube.minZ) for (Vector3f c : p) c.add(new Vector3f(out).normalize(0.0015f));
            float mu = 0, mv = 0;
            for (var c : v) { mu += c.u() / 4; mv += c.v() / 4; }
            boolean turn = across.dot(out) < 0;
            for (int k = 0; k < 4; k++) {
                int i = turn ? 3 - k : k, n = -1;
                for (int j = 0; j < corners.size(); j++) if (corners.get(j).distance(p[i]) < 1e-4) n = j;
                if (n < 0) { n = corners.size(); corners.add(p[i]); }
                sides.append(',').append(n).append(',').append(inside(v[i].u(), mu)).append(',').append(inside(v[i].v(), mv));
            }
        }
        if (sides.isEmpty()) return null;
        StringBuilder s = new StringBuilder("[[");
        for (int i = 0; i < corners.size(); i++) { var c = corners.get(i); s.append(i > 0 ? "," : "").append(r(c.x, 1000)).append(',').append(r(c.y, 1000)).append(',').append(r(c.z, 1000)); }
        return s.append("],[").append(sides.substring(1)).append("]]").toString();
    }

    /** A hair inside its edge, or the next thing in the texture shows along it. */
    static long inside(float v, float middle) { return r(v, 8192) + (long) Math.signum(Math.round((middle - v) * 8192)) * 3; }

    static String turned(Matrix4f m, Vector3f pivot) {
        Vector3f p = m.transformPosition(new Vector3f(pivot));
        Quaternionf q = m.getNormalizedRotation(new Quaternionf()).normalize();
        if (q.w < 0) q.set(-q.x, -q.y, -q.z, -q.w);
        return r(p.x, 1000) + "," + r(p.y, 1000) + "," + r(p.z, 1000) + "," + r(q.x, 4000) + "," + r(q.y, 4000) + "," + r(q.z, 4000) + "," + r(q.w, 4000);
    }

    static String write(Track t, List<Bone> bones, List<Integer> numbers) {
        if (t == null) return "0";
        StringBuilder s = new StringBuilder("[" + r(t.period, 1000) + "," + t.frames.size() + ",{");
        boolean any = false;
        for (int b = 0; b < bones.size(); b++) {
            String part = bones.get(b).parts.getFirst();
            boolean moves = false;
            for (var f : t.frames) moves |= apart(f.get(part), new Matrix4f()) > 0.004f;
            if (!moves) continue;
            s.append(any ? "," : "").append('"').append(numbers.get(b)).append("\":[");
            any = true;
            for (int i = 0; i < t.frames.size(); i++) s.append(i > 0 ? "," : "").append(turned(t.frames.get(i).get(part), bones.get(b).pivot));
            s.append(']');
        }
        return s.append("}]").toString();
    }

    static String q(String s) { return "\"" + s + "\""; }

    static final Map<String, String> OUT = new TreeMap<>();
    static final Set<String> USED = new TreeSet<>();
    static EntityModelSet models;
    static Map<ModelLayerLocation, ?> layers;

    static void record(Scene s, UnaryOperator<String> naming, String armour) {
        var rest = at(s, x -> { });
        if (rest.values().stream().allMatch(p -> p.cubes.isEmpty())) { System.err.println("nothing to see: " + s.key); return; }
        Matrix4f root = new Matrix4f(mainPose); Model<?> model = mainModel;
        var tracks = new ArrayList<Track>();
        tracks.add(track(rest, t -> at(s, x -> s.idle.accept(x, t)), 130));
        tracks.add(track(rest, t -> at(s, x -> s.walk.accept(x, t)), 60));
        var probe = fresh(s);
        boolean arms = field(probe.getClass(), "swingAnimation") != null, countdown = field(probe.getClass(), "attackTicksRemaining") != null || field(probe.getClass(), "attackAnimationRemainingTicks") != null;
        Track swing = null;
        if (arms || countdown) {
            var frames = new ArrayList<Map<String, Matrix4f>>();
            float size = 0;
            for (int i = 0; i < 8; i++) {
                float t = i / 8f;
                frames.add(moved(rest, at(s, x -> {
                    set(x, "swingAnimation", t);
                    set(x, "currentSwing", SWING);
                    if (t > 0) { set(x, "attackTicksRemaining", 10 * (1 - t)); setInt(x, "attackAnimationRemainingTicks", Math.round(10 * (1 - t))); }
                })));
                size = Math.max(size, apart(frames.getFirst(), frames.getLast()));
            }
            if (size > 0.09f) swing = new Track(countdown ? 10 : 6, frames);
        }
        tracks.add(swing);
        Function<float[], Map<String, Matrix4f>> look = a -> moved(rest, at(s, x -> {
            if (x instanceof LivingEntityRenderState l) { l.yRot = a[0]; l.xRot = a[1]; } else set(x, "xRot", a[1]);
        }));
        var left = look.apply(new float[]{30, 0}); var down = look.apply(new float[]{0, 30});
        // Does it turn the way its yaw says? Arrows go the other way.
        var turned = moved(rest, at(s, x -> { if (x instanceof LivingEntityRenderState l) l.bodyRot = 150; else set(x, "yRot", 150f); }));
        Vector3f nose = turned.values().iterator().next().transformDirection(new Vector3f(0, 0, -1));
        int flip = nose.x > 0.1f ? 1 : 0;

        var all = new ArrayList<Map<String, Matrix4f>>(List.of(left, down));
        for (Track t : tracks) if (t != null) all.addAll(t.frames);
        var bones = new ArrayList<Bone>(); var boneOf = new HashMap<String, Integer>();
        for (var e : rest.entrySet()) {
            int found = -1;
            for (int b = 0; b < bones.size() && found < 0; b++) {
                String other = bones.get(b).parts.getFirst();
                boolean same = true;
                for (var f : all) if (apart(f.get(e.getKey()), f.get(other)) > 0.004f) { same = false; break; }
                if (same) found = b;
            }
            if (found < 0) { found = bones.size(); Bone b = new Bone(); b.pivot = e.getValue().at.getTranslation(new Vector3f()); bones.add(b); }
            bones.get(found).parts.add(e.getKey());
            boneOf.put(e.getKey(), found);
        }
        for (Bone b : bones) {
            Matrix4f y = left.get(b.parts.getFirst()), x = down.get(b.parts.getFirst());
            Vector3f f = y.transformDirection(new Vector3f(0, 0, -1)), g = x.transformDirection(new Vector3f(0, 0, -1));
            b.yaw = (float) Math.toDegrees(Math.atan2(-f.x, -f.z)) / 30;
            b.pitch = (float) Math.toDegrees(Math.atan2(g.y, -g.z)) / 30;
            if (Math.abs(b.yaw) < 0.05f) b.yaw = 0;
            if (Math.abs(b.pitch) < 0.05f) b.pitch = 0;
            // What it turns around: the point that stays where it is
            if (b.yaw != 0) { float[] c = still(y.m00(), y.m20(), y.m02(), y.m22(), y.m30(), y.m32()); if (c != null) { b.pivot.x = c[0]; b.pivot.z = c[1]; } }
            if (b.pitch != 0) { float[] c = still(x.m11(), x.m21(), x.m12(), x.m22(), x.m31(), x.m32()); if (c != null) { b.pivot.y = c[0]; if (b.yaw == 0) b.pivot.z = c[1]; } }
        }

        // The same box again with another texture is paint on top of the first; anything else is a shape of its own
        record Slot(int layer, int bone) { }
        var shapes = new LinkedHashMap<Slot, List<String>>(); var paint = new LinkedHashMap<Integer, List<Integer>>(); var sample = new HashMap<Integer, Piece>();
        var boxes = new LinkedHashMap<Integer, Set<String>>();
        for (var e : rest.entrySet()) {
            Piece p = e.getValue();
            sample.putIfAbsent(p.layer, p);
            for (ModelPart.Cube c : p.cubes) {
                String b = box(c, p.at);
                if (b != null) boxes.computeIfAbsent(p.layer, k -> new LinkedHashSet<>()).add(b);
            }
        }
        for (int n : boxes.keySet()) {
            int under = -1;
            for (int m : boxes.keySet()) if (m < n && paint.containsKey(m) && boxes.get(m).containsAll(boxes.get(n))) { under = m; break; }
            if (under >= 0) paint.get(under).add(n); else paint.put(n, new ArrayList<>(List.of(n)));
        }
        var used = new TreeSet<Integer>();
        for (var e : rest.entrySet()) {
            Piece p = e.getValue();
            if (!paint.containsKey(p.layer)) continue;
            for (ModelPart.Cube c : p.cubes) {
                String b = box(c, p.at);
                if (b == null) continue;
                int bone = boneOf.get(e.getKey());
                shapes.computeIfAbsent(new Slot(p.layer, bone), k -> new ArrayList<>()).add(b);
                used.add(bone);
            }
        }
        // Where the hands are, and what's worn
        StringBuilder more = new StringBuilder();
        // Folded arms hold nothing
        if (model instanceof ArmedModel armed && !(probe instanceof IllagerRenderState i && i.armPose.name().equals("CROSSED"))) {
            for (var arm : net.minecraft.world.entity.HumanoidArm.values()) {
                try {
                    PoseStack pose = new PoseStack(); pose.mulPose(root);
                    EntityRenderState state = fresh(s); s.idle.accept(state, 0f);
                    ((Model) model).setupAnim(state);
                    armed.translateToHand(state, arm, pose);
                    boolean right = arm == net.minecraft.world.entity.HumanoidArm.RIGHT, baby = state instanceof LivingEntityRenderState l && l.isBaby;
                    pose.rotateDegrees(com.mojang.math.Axis.XP, -90); pose.rotateDegrees(com.mojang.math.Axis.YP, 180);
                    pose.translate((right ? 1 : -1) * (baby ? 0 : 1f) / 16, (baby ? 1f : 2f) / 16, (baby ? -4.5f : -10f) / 16);
                    int bone = -1;
                    for (var e : rest.entrySet()) if (e.getValue().layer == 0 && e.getKey().endsWith(right ? "/right_arm" : "/left_arm")) bone = boneOf.get(e.getKey());
                    if (bone < 0) for (var e : rest.entrySet()) if (e.getValue().layer == 0 && (e.getKey().endsWith("/body") || e.getKey().endsWith("/arms"))) bone = boneOf.get(e.getKey());
                    if (bone < 0) continue;
                    used.add(bone);
                    more.append(",\"").append(right ? "h" : "o").append("\":[@").append(bone).append("@,").append(turned(pose.last().pose(), new Vector3f())).append("]");
                } catch (RuntimeException e) { System.err.println("no hand on " + s.key + ": " + e); }
            }
        }
        if (armour != null) {
            StringBuilder worn = new StringBuilder();
            for (String piece : new String[]{"helmet", "chestplate", "leggings", "boots", "saddle", "armor", "decor"}) {
                String layer = piece.equals("armor") ? armour.replaceFirst("^(horse|zombie_horse|skeleton_horse|nautilus|zombie_nautilus|wolf)$", "$1_armor") + "#main" : armour + "#" + piece;
                layer = layer.replace("zombie_horse_armor", "undead_horse_armor").replace("skeleton_horse_armor", "undead_horse_armor").replace("zombie_nautilus_armor", "nautilus_armor").replace("zombie_nautilus#saddle", "nautilus#saddle");
                if (piece.equals("armor") && !layer.contains("_armor")) continue;
                ModelPart on = null;
                for (var l : layers.keySet()) if (l.toString().equals("minecraft:" + layer)) on = models.bakeLayer(l);
                if (on == null) continue;
                var parts = new LinkedHashMap<Integer, List<String>>();
                try {
                    walk(on, "", new PoseStack(), a -> {
                        Piece under = rest.get("0" + a[0]);
                        String name = (String) a[0];
                        // a part the mob's own model doesn't have goes along with the one it's on
                        Matrix4f local = new Matrix4f((Matrix4f) a[1]);
                        while (under == null && name.contains("/")) { name = name.substring(0, name.lastIndexOf('/')); under = rest.get("0" + name); }
                        if (under == null) return;
                        Matrix4f at = name.equals(a[0]) ? under.at : new Matrix4f(under.at).mul(partAt(models, name, armour).invert()).mul(local);
                        for (ModelPart.Cube c : (List<ModelPart.Cube>) a[2]) {
                            String b = box(c, at);
                            if (b != null) parts.computeIfAbsent(boneOf.get("0" + (name)), k -> new ArrayList<>()).add(b);
                        }
                    });
                } catch (Exception e) { throw new RuntimeException(e); }
                if (parts.isEmpty()) continue;
                worn.append(worn.isEmpty() ? "" : ",").append(q(piece)).append(":[");
                int i = 0;
                for (var e : parts.entrySet()) { used.add(e.getKey()); worn.append(i++ > 0 ? "," : "").append("[").append(number(SHAPES, "[" + String.join(",", e.getValue()) + "]")).append(",@").append(e.getKey()).append("@]"); }
                worn.append("]");
            }
            if (!worn.isEmpty()) more.append(",\"w\":{").append(worn).append("}");
            if (worn.indexOf("\"chestplate\"") >= 0) { // then they can have wings, which open and close around where they're attached
                StringBuilder wings = new StringBuilder();
                Matrix4f back = new Matrix4f(root).translate(0, 0, 0.125f);
                ModelPart pair = null;
                for (var l : layers.keySet()) if (l.toString().equals("minecraft:elytra" + (s.key.contains("_baby") ? "_baby" : "") + "#main")) pair = models.bakeLayer(l);
                try {
                    walk(pair, "", new PoseStack(), a -> {
                        if (!((String) a[0]).endsWith("_wing")) return;
                        Matrix4f at = new Matrix4f(back).mul((Matrix4f) a[1]), shut = new Matrix4f(back).scale(((Matrix4f) a[1]).getScale(new Vector3f())).setTranslation(0, 0, 0);
                        Vector3f hinge = at.getTranslation(new Vector3f());
                        var sides = new ArrayList<String>();
                        for (ModelPart.Cube c : (List<ModelPart.Cube>) a[2]) { String b = box(c, shut); if (b != null) sides.add(b); }
                        wings.append(wings.isEmpty() ? "" : ",").append("[").append(number(SHAPES, "[" + String.join(",", sides) + "]")).append(",").append(((String) a[0]).endsWith("left_wing") ? 1 : -1)
                                .append(",").append(r(hinge.x, 1000)).append(",").append(r(hinge.y, 1000)).append(",").append(r(hinge.z, 1000)).append("]");
                    });
                } catch (Exception e) { throw new RuntimeException(e); }
                more.append(",\"e\":[").append(wings).append("]");
            }
        }
        var extras = new ArrayList<Object[]>(); // {bone, box, texture}
        for (Object[] d : ON_TOP.getOrDefault(s.key, List.of())) {
            PoseStack pose = new PoseStack(); pose.mulPose(root);
            int bone = -1;
            for (var e : rest.entrySet()) if (e.getValue().layer == 0 && e.getKey().endsWith("/" + d[0])) { bone = boneOf.get(e.getKey()); if (d[0].equals("head")) { pose = new PoseStack(); pose.mulPose(e.getValue().at); } break; }
            ((Consumer<PoseStack>) d[1]).accept(pose);
            used.add(bone);
            for (Object[] face : (List<Object[]>) d[2]) extras.add(new Object[]{bone, plane(pose.last().pose(), (float[]) face[0]), face[1]});
        }
        var kept = new ArrayList<Bone>(); var numbers = new ArrayList<Integer>(); var renumber = new HashMap<Integer, Integer>();
        for (int b : used) { kept.add(bones.get(b)); renumber.put(b, kept.size()); numbers.add(kept.size()); }
        StringBuilder rig = new StringBuilder("{\"b\":[");
        for (int i = 0; i < kept.size(); i++) { Bone b = kept.get(i); rig.append(i > 0 ? "," : "").append("[").append(r(b.pivot.x, 1000)).append(',').append(r(b.pivot.y, 1000)).append(',').append(r(b.pivot.z, 1000)).append(',').append(r(b.yaw, 100)).append(',').append(r(b.pitch, 100)).append("]"); }
        rig.append("],\"i\":").append(write(tracks.get(0), kept, numbers)).append(",\"w\":").append(write(tracks.get(1), kept, numbers)).append(",\"a\":").append(write(tracks.get(2), kept, numbers)).append("}");
        StringBuilder out = new StringBuilder("{\"r\":" + number(RIGS, rig.toString()) + (flip == 1 ? ",\"f\":1" : "") + ",\"s\":[");
        int i = 0;
        for (var e : shapes.entrySet()) {
            out.append(i++ > 0 ? "," : "").append("[").append(number(SHAPES, "[" + String.join(",", e.getValue()) + "]")).append(",").append(renumber.get(e.getKey().bone)).append(",[");
            int k = 0;
            for (int n : paint.get(e.getKey().layer)) {
                Piece p = sample.get(n);
                String name = naming.apply(p.texture + "|" + String.format("%06x", p.tint));
                USED.add(name);
                out.append(k++ > 0 ? "," : "").append(q(name));
            }
            out.append("],").append(sample.get(e.getKey().layer).clear ? 1 : 0).append("]");
        }
        for (Object[] x : extras) {
            out.append(i++ > 0 ? "," : "").append("[").append(number(SHAPES, "[" + x[1] + "]")).append(",").append(renumber.get(x[0])).append(",[").append(q((String) x[2])).append("],0]");
            USED.add((String) x[2]);
        }
        out.append("]");
        String extra = more.toString();
        for (var e : renumber.entrySet()) extra = extra.replace("@" + e.getKey() + "@", "" + e.getValue());
        OUT.put(s.key, out.append(extra).append("}").toString());
    }

    // ---- blocks some of them carry: [which part it's on, how it's placed, its sides] ------------------------------
    static final Map<String, List<Object[]>> ON_TOP = new HashMap<>();

    /** One side of a block, both ways round: its corners, from the top left. */
    static String plane(Matrix4f at, float[] c) {
        StringBuilder s = new StringBuilder("[");
        for (int i = 0; i < 4; i++) { Vector3f p = at.transformPosition(new Vector3f(c[i * 3], c[i * 3 + 1], c[i * 3 + 2])); s.append(i > 0 ? "," : "").append(r(p.x, 1000)).append(',').append(r(p.y, 1000)).append(',').append(r(p.z, 1000)); }
        return "[" + s + "],[3,8,8184,2,8184,8184,1,8184,8,0,8,8]]";
    }

    static List<Object[]> cross(String texture) {
        float a = 0.05f, b = 0.95f;
        return List.of(new Object[]{new float[]{a, 1, a, b, 1, b, b, 0, b, a, 0, a}, texture}, new Object[]{new float[]{a, 1, b, b, 1, a, b, 0, a, a, 0, b}, texture});
    }

    static List<Object[]> cube(String front, String side, String top, String bottom) {
        return List.of(new Object[]{new float[]{1, 1, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0}, front}, new Object[]{new float[]{0, 1, 1, 1, 1, 1, 1, 0, 1, 0, 0, 1}, side},
                new Object[]{new float[]{0, 1, 0, 0, 1, 1, 0, 0, 1, 0, 0, 0}, side}, new Object[]{new float[]{1, 1, 1, 1, 1, 0, 1, 0, 0, 1, 0, 1}, side},
                new Object[]{new float[]{0, 1, 0, 1, 1, 0, 1, 1, 1, 0, 1, 1}, top}, new Object[]{new float[]{0, 0, 1, 1, 0, 1, 1, 0, 0, 0, 0, 0}, bottom});
    }

    static void turn(PoseStack p, float degrees) { p.rotateDegrees(com.mojang.math.Axis.YP, degrees); }

    static void blocks() {
        Consumer<PoseStack> end = p -> { p.scale(-1, -1, 1); p.translate(-0.5f, -0.5f, -0.5f); };
        var mushroom = cross("block/{1:red}_mushroom");
        ON_TOP.put("mooshroom", List.of(
                new Object[]{"body", (Consumer<PoseStack>) p -> { p.translate(0.2f, -0.35f, 0.5f); turn(p, -48); end.accept(p); }, mushroom},
                new Object[]{"body", (Consumer<PoseStack>) p -> { p.translate(0.2f, -0.35f, 0.5f); turn(p, 42); p.translate(0.1f, 0, -0.6f); turn(p, -48); end.accept(p); }, mushroom},
                new Object[]{"head", (Consumer<PoseStack>) p -> { p.translate(0, -0.7f, -0.2f); turn(p, -78); end.accept(p); }, mushroom}));
        ON_TOP.put("snow_golem", List.<Object[]>of(new Object[]{"head", (Consumer<PoseStack>) p -> { p.translate(0, -0.34375f, 0); turn(p, 180); p.scale(0.625f, -0.625f, -0.625f); p.translate(-0.5f, -0.5f, -0.5f); },
                cube("block/carved_pumpkin||z", "block/pumpkin_side||z", "block/pumpkin_top||z", "block/pumpkin_top||z")}));
    }

    static Matrix4f partAt(EntityModelSet set, String path, String mob) {
        for (var l : layers.keySet()) if (l.toString().equals("minecraft:" + mob + "#main")) {
            Matrix4f[] found = {new Matrix4f()};
            try { walk(set.bakeLayer(l), "", new PoseStack(), a -> { if (a[0].equals(path)) found[0] = (Matrix4f) a[1]; }); } catch (Exception e) { throw new RuntimeException(e); }
            return found[0];
        }
        return new Matrix4f();
    }

    static float[] still(float a, float b, float c, float d, float tx, float tz) { // (R - 1) p = -t, in the two directions that turn
        float e = a - 1, f = d - 1, det = e * f - b * c;
        return Math.abs(det) < 1e-3 ? null : new float[]{(-tx * f + tz * b) / det, (-tz * e + tx * c) / det};
    }

    static void setInt(Object o, String name, int v) {
        Field f = field(o.getClass(), name);
        if (f == null) return;
        try { if (f.getType() == int.class) f.setInt(o, v); else f.setFloat(o, v); } catch (IllegalAccessException e) { throw new RuntimeException(e); }
    }

    static Object SWING;
    static final Map<String, EntityRenderer<?, ?>> RENDERERS = new TreeMap<>();

    static Object constant(Class<?> c, String name) {
        for (Object o : c.getEnumConstants()) if (((Enum<?>) o).name().equalsIgnoreCase(name)) return o;
        throw new IllegalArgumentException(c + " " + name);
    }

    static void start(Object state, String animation) { ((AnimationState) get(state, animation)).start(0); }

    /** `kind` as the game calls it, `key` as we do, `baby` whether there's a young one that looks different. */
    static void mob(String kind, String variant, Consumer<EntityRenderState> setup, UnaryOperator<String> naming) {
        EntityRenderer<?, ?> renderer = RENDERERS.get(kind);
        for (boolean baby : new boolean[]{false, true}) {
            if (baby && !YOUNG.contains(kind)) continue;
            String key = kind + (baby ? "_baby" : "") + variant;
            BiConsumer<EntityRenderState, Float> idle = (x, t) -> { x.ageInTicks = t; MOVES.getOrDefault(kind, (y, u) -> { }).accept(x, t); };
            BiConsumer<EntityRenderState, Float> walk = (x, t) -> {
                if (x instanceof LivingEntityRenderState l) { l.walkAnimationPos = t; l.walkAnimationSpeed = 1; }
                if (WALKS.containsKey(kind)) { x.ageInTicks = t; WALKS.get(kind).accept(x, t); }
            };
            Scene s = new Scene(key, renderer, x -> {
                set(x, "entityType", BuiltInRegistries.ENTITY_TYPE.getValue(net.minecraft.resources.Identifier.withDefaultNamespace(kind.replaceFirst("_(wide|slim)$", ""))));
                set(x, "isBaby", baby);
                if (baby) set(x, "ageScale", 0.5f);
                setup.accept(x);
            }, idle, walk);
            try { record(s, naming, WEARS.getOrDefault(kind, kind) + (baby ? "_baby" : "")); }
            catch (Throwable t) { System.err.println("left out " + key + ": " + t); StackTraceElement[] e = t.getStackTrace(); for (int i = 0; i < Math.min(4, e.length); i++) System.err.println("    " + e[i]); }
        }
    }

    static final Set<String> YOUNG = new TreeSet<>();
    static final Map<String, String> WEARS = new HashMap<>(Map.of("player_wide", "player", "player_slim", "player_slim", "trader_llama", "llama", "elder_guardian", "guardian"));
    static final Map<String, BiConsumer<EntityRenderState, Float>> MOVES = new HashMap<>(), WALKS = new HashMap<>();

    static net.minecraft.core.ClientAsset.ResourceTexture asset(String name) { return new net.minecraft.core.ClientAsset.ResourceTexture(net.minecraft.resources.Identifier.withDefaultNamespace(name)); }

    @SuppressWarnings({"unchecked", "rawtypes"})
    static Object variant(Class<?> type, Object model, String texture) throws Exception {
        Object both = new net.minecraft.world.entity.variant.ModelAndTexture(model, asset(texture));
        for (Constructor<?> c : type.getDeclaredConstructors()) {
            c.setAccessible(true);
            Object[] a = new Object[c.getParameterCount()];
            for (int i = 0; i < a.length; i++) {
                Class<?> p = c.getParameterTypes()[i];
                a[i] = p == both.getClass() ? both : p == net.minecraft.core.ClientAsset.ResourceTexture.class ? asset(texture + "_baby") : net.minecraft.world.entity.variant.SpawnPrioritySelectors.EMPTY;
            }
            return c.newInstance(a);
        }
        throw new IllegalStateException();
    }

    public static void main(String[] args) throws Throwable {
        PrintStream err = System.err;
        net.minecraft.SharedConstants.tryDetectVersion();
        net.minecraft.server.Bootstrap.bootStrap();
        System.setErr(err);
        layers = LayerDefinitions.createRoots();
        models = new EntityModelSet((Map) layers);
        var context = new EntityRendererProvider.Context(null, null, null, null, NOTHING, models, new net.minecraft.client.resources.model.EquipmentAssetManager(), null, null, null, null);
        for (var e : ((Map<EntityType<?>, EntityRendererProvider<?>>) field(EntityRenderers.class, "PROVIDERS").get(null)).entrySet()) {
            String kind = BuiltInRegistries.ENTITY_TYPE.getKey(e.getKey()).getPath();
            try { RENDERERS.put(kind, e.getValue().create(context)); } catch (RuntimeException x) { err.println("no " + kind); }
        }
        for (var e : EntityRenderers.createAvatarRenderers(context).entrySet()) RENDERERS.put("player_" + e.getKey().name().toLowerCase(), e.getValue());
        SWING = makeSwing();
        for (var l : layers.keySet()) { String s = l.toString().replace("minecraft:", ""); if (s.endsWith("_baby#main")) YOUNG.add(s.replace("_baby#main", "")); }
        YOUNG.addAll(List.of("skeleton_horse", "zombie_horse", "zombie_villager", "zombified_piglin", "glow_squid"));
        YOUNG.remove("elytra");
        blocks();
        Moves.fill();
        Kinds.all();
        StringBuilder s = new StringBuilder("{\"kinds\":{");
        int i = 0;
        for (var e : OUT.entrySet()) s.append(i++ > 0 ? ",\n" : "\n").append(q(e.getKey())).append(":").append(e.getValue());
        s.append("},\n\"rigs\":[\n").append(String.join(",\n", RIGS.keySet())).append("],\n\"shapes\":[\n").append(String.join(",\n", SHAPES.keySet())).append("]}\n");
        Files.writeString(Path.of(args[0]), s);
        err.println(OUT.size() + " kinds, " + RIGS.size() + " rigs, " + SHAPES.size() + " shapes, " + s.length() / 1024 + " KB");
        Files.writeString(Path.of(args[0] + ".textures"), String.join("\n", USED));
    }

    static final net.minecraft.server.packs.resources.ResourceManager NOTHING = (net.minecraft.server.packs.resources.ResourceManager) Proxy.newProxyInstance(Mobs.class.getClassLoader(),
            new Class[]{net.minecraft.server.packs.resources.ResourceManager.class}, (p, m, x) -> m.isDefault() ? InvocationHandler.invokeDefault(p, m, x) : m.getReturnType() == Optional.class ? Optional.empty() : null);

    /** What the game works out as it goes along rather than from the time or the steps taken. */
    static final class Moves {
        static void fill() {
            MOVES.put("bat", (x, t) -> start(x, "flyAnimationState"));
            MOVES.put("breeze", (x, t) -> start(x, "idle"));
            for (String k : List.of("squid", "glow_squid")) MOVES.put(k, (x, t) -> {
                float f = t / 40 % 1 * 2;
                set(x, "tentacleAngle", f < 1 ? (float) (Math.sin(f * f * Math.PI) * Math.PI * 0.25) : 0f);
            });
            for (String k : List.of("guardian", "elder_guardian")) MOVES.put(k, (x, t) -> { set(x, "tailAnimation", t * 0.25f); set(x, "spikesAnimation", 1f); });
            MOVES.put("phantom", (x, t) -> set(x, "flapTime", t));
            MOVES.put("ender_dragon", (x, t) -> set(x, "flapTime", t * 0.05f));
            MOVES.put("axolotl", (x, t) -> start(x, "idleUnderWaterAnimationState"));
            WALKS.put("axolotl", (x, t) -> { ((AnimationState) get(x, "idleUnderWaterAnimationState")).stop(); start(x, "swimAnimation"); set(x, "movingFactor", 1f); });
            WALKS.put("rabbit", (x, t) -> start(x, "hopAnimationState"));
            WALKS.put("dolphin", (x, t) -> set(x, "isMoving", true));
            for (String k : RENDERERS.keySet()) if (k.endsWith("boat") || k.endsWith("raft")) WALKS.put(k, (x, t) -> { set(x, "rowingTimeLeft", t * 0.3927f); set(x, "rowingTimeRight", t * 0.3927f); });
        }
    }

    /**
     * Every kind of every mob. Names of textures get {1} where the game would use the first word of what kind it is
     * (docs/protocol.md, `look.k`), {_1} for that with a _ in front if there is one, {1:x} for x if we don't know.
     * After a | is what to dye it with: a colour, c its own dye, c0 the same but white if there's none, c1 not if it's white,
     * k3 the dye in its third word. After another | is what hides it: z shorn.
     */
    static final class Kinds {
        static final Set<String> DONE = new HashSet<>();

        static UnaryOperator<String> names(String... swaps) {
            return s -> {
                for (int i = 0; i < swaps.length; i += 2) if (s.contains(swaps[i])) { s = s.replace(swaps[i], swaps[i + 1]); }
                return s.replace("|ffffff", "");
            };
        }

        static void one(String kind, String variant, Consumer<EntityRenderState> setup, String... swaps) {
            DONE.add(kind);
            if (!RENDERERS.containsKey(kind)) { System.err.println("no " + kind); return; }
            mob(kind, variant, setup, names(swaps));
            if (!variant.isEmpty()) return;
            EntityRenderState like = RENDERERS.get(kind).createRenderState();
            for (String sits : List.of("isSitting", "isPassenger", "isRiding")) if (field(like.getClass(), sits) != null) {
                mob(kind, "!sit", setup.andThen(s -> { set(s, sits, true); if (kind.equals("wolf")) set(s, "tailAngle", 0.6f); }), names(swaps));
                break;
            }
            if (kind.startsWith("player_")) mob(kind, "!sneak", setup.andThen(s -> set(s, "isCrouching", true)), names(swaps));
            if (kind.equals("parrot")) mob(kind, "!sit", setup.andThen(s -> choose(s, "pose", "SITTING")), names(swaps));
            if (kind.equals("vindicator")) mob(kind, "!mad", setup.andThen(s -> choose(s, "armPose", "ATTACKING")), names(swaps));
            else if (kind.equals("illusioner")) mob(kind, "!mad", setup.andThen(s -> choose(s, "armPose", "BOW_AND_ARROW")), names(swaps));
            else if (field(like.getClass(), "isAggressive") != null && !kind.equals("evoker") && !kind.equals("pillager")) mob(kind, "!mad", setup.andThen(s -> {
                set(s, "isAggressive", true); set(s, "isHoldingBow", true);
                if (s instanceof SkeletonRenderState) choose(s, "rightArmPose", "BOW_AND_ARROW");
            }), names(swaps));
        }

        static net.minecraft.resources.Identifier file(String s) { return net.minecraft.resources.Identifier.withDefaultNamespace("textures/entity/" + s + ".png"); }

        static boolean baby(EntityRenderState s) { return s instanceof LivingEntityRenderState l && l.isBaby; }

        static void choose(EntityRenderState s, String field, String value) { set(s, field, constant(field(s.getClass(), field).getType(), value)); }

        static void all() throws Exception {
            for (String[] v : new String[][]{{"", "NORMAL", "temperate"}, {":cold", "COLD", "cold"}, {":warm", "WARM", "warm"}}) {
                for (String kind : new String[]{"cow", "pig", "chicken"}) {
                    Class<?> type = Class.forName("net.minecraft.world.entity.animal." + kind + "." + Character.toUpperCase(kind.charAt(0)) + kind.substring(1) + "Variant"), shape = Class.forName(type.getName() + "$ModelType");
                    Object model;
                    try { model = constant(shape, v[1]); } catch (IllegalArgumentException e) { model = constant(shape, "NORMAL"); }
                    Object made = variant(type, model, "entity/" + kind + "/" + kind + "_" + v[2]);
                    one(kind, v[0], s -> set(s, "variant", made));
                }
            }
            for (String v : new String[]{"NORMAL", "WARM"}) {
                Class<?> type = net.minecraft.world.entity.animal.nautilus.ZombieNautilusVariant.class;
                Object made = variant(type, constant(Class.forName(type.getName() + "$ModelType"), v), v.equals("WARM") ? "entity/nautilus/zombie_nautilus_coral" : "entity/nautilus/zombie_nautilus");
                one("zombie_nautilus", v.equals("WARM") ? ":warm" : "", s -> set(s, "variant", made));
            }
            one("wolf", "", s -> { set(s, "texture", file(baby(s) ? "wolf/wolf_baby" : "wolf/wolf")); set(s, "collarColor", net.minecraft.world.item.DyeColor.RED); },
                    "wolf/wolf_collar|b02e26", "wolf/wolf_collar|c", "wolf/wolf_collar_baby|b02e26", "wolf/wolf_collar_baby|c", "wolf/wolf_baby", "wolf/wolf{_1}{_2}_baby", "wolf/wolf|", "wolf/wolf{_1}{_2}|");
            one("cat", "", s -> { set(s, "texture", file(baby(s) ? "cat/cat_tabby_baby" : "cat/cat_tabby")); set(s, "collarColor", net.minecraft.world.item.DyeColor.RED); },
                    "cat_collar|b02e26", "cat_collar|c", "cat_collar_baby|b02e26", "cat_collar_baby|c", "cat_tabby", "cat_{1:black}");
            one("sheep", "", s -> choose(s, "woolColor", "RED"), "undercoat|84221c", "undercoat|c1", "|84221c", "|c0|z");
            one("horse", "", s -> { choose(s, "variant", "WHITE"); choose(s, "markings", "WHITE_DOTS"); }, "horse/horse_white", "horse/horse_{1:white}", "markings_whitedots", "markings_{2}");
            var data = new net.minecraft.world.entity.npc.villager.VillagerData(BuiltInRegistries.VILLAGER_TYPE.getOrThrow(net.minecraft.world.entity.npc.villager.VillagerType.PLAINS), BuiltInRegistries.VILLAGER_PROFESSION.getOrThrow(net.minecraft.world.entity.npc.villager.VillagerProfession.FARMER), 1);
            for (String k : List.of("villager", "zombie_villager")) one(k, "", s -> set(s, "villagerData", data), "/plains", "/{1:plains}", "profession/farmer", "profession/{2}", "profession_level/stone", "profession_level/{3}");
            one("fox", "", s -> { }, "fox/fox", "fox/fox{_1}");
            one("axolotl", "", s -> { }, "axolotl_lucy", "axolotl_{1:lucy}");
            one("frog", "", s -> { }, "frog_temperate", "frog_{1:temperate}");
            one("parrot", "", s -> choose(s, "pose", "STANDING"), "parrot_red_blue", "parrot_{1:red_blue}");
            one("rabbit", "", s -> { }, "rabbit_brown", "rabbit_{1:brown}");
            one("panda", "", s -> { }, "panda/panda_baby", "panda/{1_}panda_baby", "panda/panda|", "panda/panda{_1}|");
            one("mooshroom", "", s -> { }, "mooshroom_red", "mooshroom_{1:red}");
            for (String k : List.of("llama", "trader_llama")) one(k, "", s -> { }, "llama_creamy", "llama_{1:creamy}");
            one("shulker", "", s -> { }, "shulker/shulker", "shulker/shulker{_1}");
            one("bee", "", s -> { }, "bee/bee", "bee/bee{_1}{_2}");
            one("strider", "", s -> { }, "strider/strider", "strider/strider{_1}");
            one("ghast", "", s -> { }, "ghast/ghast", "ghast/ghast{_1}");
            one("vex", "", s -> { }, "illager/vex", "illager/vex{_1}");
            one("copper_golem", "", s -> { }, "golem_eyes", "golem_eyes{_1}", "copper_golem/copper_golem|", "copper_golem/copper_golem{_1}|");
            one("cushion", "", s -> { }, "cushion/white", "cushion/{1:white}");
            for (String[] v : new String[][]{{"", "KOB", "a"}, {":b", "FLOPPER", "b"}}) one("tropical_fish", v[0], s -> { choose(s, "pattern", v[1]); set(s, "baseColor", 0xFF112233); set(s, "patternColor", 0xFF445566); },
                    "|112233", "|k3", "|445566", "|k4", "pattern_1", "pattern_{2:1}");
            for (String[] v : new String[][]{{"", "MEDIUM"}, {":small", "SMALL"}, {":large", "LARGE"}}) one("salmon", v[0], s -> choose(s, "variant", v[1]));
            for (int i = 0; i < 3; i++) { int n = i; one("pufferfish", n == 0 ? "" : ":" + n, s -> set(s, "puffState", n)); }
            for (String k : List.of("player_wide", "player_slim")) one(k, "", s -> { }, "player/slim/steve", "player/slim/{1:steve}", "player/wide/steve", "player/slim/{1:steve}".replace("slim", k.substring(7)));
            one("evoker_fangs", "", s -> set(s, "biteProgress", 0.3f));
            one("end_crystal", "", s -> set(s, "showsBottom", false));
            one("turtle", "", s -> set(s, "isOnLand", true));
            one("creaking", "", s -> set(s, "canMove", true));
            for (String k : List.of("evoker", "illusioner", "vindicator")) one(k, "", s -> choose(s, "armPose", "CROSSED"));
            one("pillager", "", s -> choose(s, "armPose", "CROSSBOW_HOLD"));
            for (String k : RENDERERS.keySet()) if (!DONE.contains(k)) one(k, "", s -> { });
        }
    }

    static Object makeSwing() throws Exception {
        Class<?> c = field(ArmedEntityRenderState.class, "currentSwing").getType();
        for (Constructor<?> k : c.getDeclaredConstructors()) {
            k.setAccessible(true);
            Object[] a = new Object[k.getParameterCount()];
            for (int i = 0; i < a.length; i++) {
                Class<?> p = k.getParameterTypes()[i];
                a[i] = p == net.minecraft.world.InteractionHand.class ? net.minecraft.world.InteractionHand.MAIN_HAND : p.getSimpleName().equals("SwingAnimation") ? p.getField("DEFAULT").get(null) : p == int.class ? 0 : null;
            }
            return k.newInstance(a);
        }
        throw new IllegalStateException();
    }
}
