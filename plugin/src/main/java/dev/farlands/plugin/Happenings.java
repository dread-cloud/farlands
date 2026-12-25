package dev.farlands.plugin;

import com.google.gson.JsonArray;
import com.google.gson.JsonObject;
import dev.farlands.bridge.Host;
import java.util.Locale;
import java.util.function.Supplier;
import org.cloudburstmc.math.vector.Vector3d;
import org.cloudburstmc.math.vector.Vector3i;
import org.geysermc.mcprotocollib.network.packet.Packet;
import org.geysermc.mcprotocollib.protocol.data.game.entity.EntityEvent;
import org.geysermc.mcprotocollib.protocol.data.game.entity.object.Direction;
import org.geysermc.mcprotocollib.protocol.data.game.entity.player.BlockBreakStage;
import org.geysermc.mcprotocollib.protocol.data.game.item.ItemStack;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.DataComponentTypes;
import org.geysermc.mcprotocollib.protocol.data.game.item.component.Fireworks;
import org.geysermc.mcprotocollib.protocol.data.game.level.block.value.ChestValue;
import org.geysermc.mcprotocollib.protocol.data.game.level.block.value.PistonValue;
import org.geysermc.mcprotocollib.protocol.data.game.level.block.value.PistonValueType;
import org.geysermc.mcprotocollib.protocol.data.game.level.event.BreakBlockEventData;
import org.geysermc.mcprotocollib.protocol.data.game.level.event.BreakPotionEventData;
import org.geysermc.mcprotocollib.protocol.data.game.level.event.LevelEventType;
import org.geysermc.mcprotocollib.protocol.data.game.level.event.SmokeEventData;
import org.geysermc.mcprotocollib.protocol.data.game.level.particle.BlockParticleData;
import org.geysermc.mcprotocollib.protocol.data.game.level.particle.ColorParticleData;
import org.geysermc.mcprotocollib.protocol.data.game.level.particle.DustColorTransitionParticleData;
import org.geysermc.mcprotocollib.protocol.data.game.level.particle.DustParticleData;
import org.geysermc.mcprotocollib.protocol.data.game.level.particle.ItemParticleData;
import org.geysermc.mcprotocollib.protocol.data.game.level.particle.Particle;
import org.geysermc.mcprotocollib.protocol.data.game.level.particle.ParticleType;
import org.geysermc.mcprotocollib.protocol.data.game.level.particle.SpellParticleData;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.level.ClientboundBlockDestructionPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.level.ClientboundBlockEventPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.level.ClientboundExplodePacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.level.ClientboundLevelEventPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.level.ClientboundLevelParticlesPacket;

/**
 * What can be seen happening in the world: particles, explosions, blocks that crack, lids and pistons, fireworks. Everyone
 * near it is told by Minecraft; {@link Host#happens} passes it on once. What a puff looks like is up to the game.
 */
final class Happenings {
    private final ServerBlocks blocks;
    private final Host host;
    private final Supplier<Host.Spot> self;
    private String world = "";

    /** @param self where the player is */
    Happenings(ServerBlocks blocks, Host host, Supplier<Host.Spot> self) {
        this.blocks = blocks;
        this.host = host;
        this.self = self;
    }

    void entered(String world) {
        this.world = world;
    }

    void receive(Packet packet) {
        switch (packet) {
            case ClientboundLevelParticlesPacket p -> {
                if (p.getParticle().getType() == ParticleType.BLOCK_MARKER) return; // for builders with a barrier in their hand
                JsonObject e = new JsonObject();
                e.addProperty("n", name(p.getParticle()));
                about(e, p.getParticle());
                boolean one = p.getAmount() == 0; // then the offset says which way it goes
                spread(e, p.getOffsetX(), p.getOffsetY(), p.getOffsetZ());
                double speed = Math.max(p.getXMaxSpeed(), Math.max(p.getYMaxSpeed(), p.getZMaxSpeed()));
                if (speed != 0) e.addProperty("s", round(speed));
                e.addProperty("c", one ? 0 : Math.min(p.getAmount(), 200));
                puff(e, p.getX(), p.getY(), p.getZ());
            }
            case ClientboundExplodePacket p -> {
                Vector3d at = p.getCenter();
                puff(name(p.getExplosionParticle()), at.getX(), at.getY(), at.getZ(), 0, 0, 1);
                if (p.getBlockCount() > 0) puff("poof", at.getX(), at.getY(), at.getZ(), p.getRadius() / 2, 0.1, Math.min(60, 10 + p.getBlockCount() / 2));
            }
            case ClientboundLevelEventPacket p -> event(p);
            case ClientboundBlockDestructionPacket p -> {
                BlockBreakStage stage = p.getStage();
                host.crack(world, p.getBreakerEntityId(), place(p.getPosition()), stage == BlockBreakStage.RESET ? -1 : stage.ordinal());
            }
            case ClientboundBlockEventPacket p -> {
                Vector3i at = p.getPosition();
                JsonObject e = new JsonObject();
                if (p.getValue() instanceof ChestValue lid) {
                    e.addProperty("n", lid.getViewers());
                    host.happens("lid " + lid.getViewers() + at, "lid", world, at.getX(), at.getY(), at.getZ(), e);
                } else if (p.getValue() instanceof PistonValue piston && p.getType() instanceof PistonValueType how) {
                    e.addProperty("d", piston.getDirection().ordinal());
                    if (how == PistonValueType.PUSHING) e.addProperty("out", 1);
                    host.happens("slide " + how + at, "slide", world, at.getX(), at.getY(), at.getZ(), e);
                }
            }
            default -> {
            }
        }
    }

    // ---- puffs ----

    private void puff(JsonObject e, double x, double y, double z) {
        host.happens(e + "@" + round(x) + "," + round(y) + "," + round(z), "puff", world, x, y, z, e);
    }

    private void puff(String name, double x, double y, double z, double spread, double speed, int count) {
        puff(puffed(name, spread, speed, count), x, y, z);
    }

    private static JsonObject puffed(String name, double spread, double speed, int count) {
        JsonObject e = new JsonObject();
        e.addProperty("n", name);
        spread(e, spread, spread, spread);
        if (speed != 0) e.addProperty("s", round(speed));
        e.addProperty("c", count);
        return e;
    }

    private static void spread(JsonObject e, double x, double y, double z) {
        if (x == 0 && y == 0 && z == 0) return;
        JsonArray o = new JsonArray();
        o.add(round(x));
        o.add(round(y));
        o.add(round(z));
        e.add("o", o);
    }

    private static double round(double n) {
        return Math.round(n * 100) / 100.0;
    }

    private static String name(Particle p) {
        return p.getType().name().toLowerCase(Locale.ROOT);
    }

    /** What colour it is, or what it's a piece of. */
    private void about(JsonObject e, Particle p) {
        switch (p.getData()) {
            case BlockParticleData d -> block(e, d.getBlockState());
            case ColorParticleData d -> e.addProperty("d", d.getColor() & 0xFFFFFF);
            case DustColorTransitionParticleData d -> e.addProperty("d", d.getNewColor() & 0xFFFFFF);
            case DustParticleData d -> e.addProperty("d", d.getColor() & 0xFFFFFF);
            case SpellParticleData d -> e.addProperty("d", d.getColor() & 0xFFFFFF);
            case ItemParticleData d -> {
                if (d.getItemStack() != null) e.addProperty("i", blocks.item(d.getItemStack().getId()));
            }
            case null, default -> {
            }
        }
    }

    private void block(JsonObject e, int state) {
        host.describe(state);
        e.addProperty("b", state);
    }

    private void event(ClientboundLevelEventPacket p) {
        if (!(p.getEvent() instanceof LevelEventType type)) return;
        Vector3i at = p.getPosition();
        double x = at.getX() + 0.5, y = at.getY() + 0.5, z = at.getZ() + 0.5;
        switch (type) {
            case PARTICLES_AND_SOUND_DESTROY_BLOCK, PARTICLES_DESTROY_BLOCK, PARTICLES_DESTROY_PROGRESS, PARTICLES_AND_SOUND_DESTROY_PROGRESS -> {
                if (!(p.getData() instanceof BreakBlockEventData broken)) return;
                JsonObject e = puffed("block", 0.3, 0, type == LevelEventType.PARTICLES_AND_SOUND_DESTROY_BLOCK || type == LevelEventType.PARTICLES_DESTROY_BLOCK ? 30 : 8);
                block(e, broken.getBlockState());
                puff(e, x, y, z);
            }
            case PARTICLES_SHOOT_SMOKE, PARTICLES_SHOOT_WHITE_SMOKE -> {
                Direction to = p.getData() instanceof SmokeEventData s ? s.getDirection() : Direction.UP;
                double dx = to == Direction.EAST ? 0.6 : to == Direction.WEST ? -0.6 : 0, dy = to == Direction.UP ? 0.6 : to == Direction.DOWN ? -0.6 : 0, dz = to == Direction.SOUTH ? 0.6 : to == Direction.NORTH ? -0.6 : 0;
                puff(type == LevelEventType.PARTICLES_SHOOT_SMOKE ? "smoke" : "white_smoke", x + dx, y + dy, z + dz, 0.15, 0.03, 10);
            }
            case PARTICLES_SPELL_POTION_SPLASH, PARTICLES_INSTANT_POTION_SPLASH -> {
                JsonObject e = puffed("effect", 0.8, 0.1, 60);
                if (p.getData() instanceof BreakPotionEventData potion) e.addProperty("d", potion.getPotionId() & 0xFFFFFF);
                puff(e, x, y, z);
            }
            case PARTICLES_EYE_OF_ENDER_DEATH, PARTICLES_ENDERMAN_TELEPORT, PARTICLES_SHULKER_TELEPORT, PARTICLES_CONSUME_EFFECT_TELEPORT, PARTICLES_DRAGON_EGG_TELEPORT -> puff("portal", x, y + 0.5, z, 0.5, 0.05, 50);
            case PARTICLES_MOBBLOCK_SPAWN, PARTICLES_TRIAL_SPAWNER_SPAWN, PARTICLES_TRIAL_SPAWNER_SPAWN_MOB_AT -> {
                puff("smoke", x, y, z, 0.6, 0, 20);
                puff("flame", x, y, z, 0.6, 0, 20);
            }
            case PARTICLES_DRAGON_FIREBALL_SPLASH -> puff("dragon_breath", x, y, z, 1.5, 0.05, 60);
            case PARTICLES_DRAGON_BLOCK_BREAK -> puff("explosion", x, y, z, 0, 0, 1);
            case ANIMATION_END_GATEWAY_SPAWN -> puff("explosion_emitter", x, y, z, 0, 0, 1);
            case PARTICLES_WATER_EVAPORATING -> puff("cloud", x, y + 0.7, z, 0.3, 0, 8);
            case LAVA_FIZZ -> puff("large_smoke", x, y + 0.7, z, 0.3, 0, 8);
            case REDSTONE_TORCH_BURNOUT -> puff("smoke", x, y, z, 0.15, 0, 5);
            case END_PORTAL_FRAME_FILL -> puff("smoke", x, y + 0.35, z, 0.2, 0, 16);
            case COMPOSTER_FILL -> puff("composter", x, y + 0.4, z, 0.2, 0, 10);
            case PARTICLES_AND_SOUND_PLANT_GROWTH, PARTICLES_BEE_GROWTH, PARTICLES_TURTLE_EGG_PLACEMENT -> puff("happy_villager", x, y, z, 0.35, 0, 15);
            case PARTICLES_ELECTRIC_SPARK, PARTICLES_WAX_ON, PARTICLES_WAX_OFF, PARTICLES_SCRAPE, PARTICLES_EGG_CRACK -> puff(type.name().substring(10).toLowerCase(Locale.ROOT), x, y, z, 0.5, 0, 24);
            case PARTICLES_SMASH_ATTACK -> puff("poof", x, y + 0.6, z, 0.8, 0.05, 30);
            case PARTICLES_SCULK_SHRIEK -> puff("shriek", x, y, z, 0, 0, 5);
            case PARTICLES_SCULK_CHARGE -> puff("sculk_charge_pop", x, y, z, 0.4, 0, 8);
            case ANIMATION_SPAWN_COBWEB, ANIMATION_TRIAL_SPAWNER_EJECT_ITEM, PARTICLES_TRIAL_SPAWNER_SPAWN_ITEM -> puff("poof", x, y, z, 0.3, 0.02, 10);
            case ANIMATION_VAULT_ACTIVATE, ANIMATION_VAULT_DEACTIVATE, PARTICLES_TRIAL_SPAWNER_DETECT_PLAYER -> puff("small_flame", x, y, z, 0.5, 0.01, 20);
            case PARTICLES_TRIAL_SPAWNER_DETECT_PLAYER_OMINOUS, PARTICLES_TRIAL_SPAWNER_BECOME_OMINOUS -> puff("soul_fire_flame", x, y, z, 0.5, 0.01, 20);
            default -> {
            }
        }
    }

    /**
     * Something a creature lets everyone around it know.
     *
     * @param at its feet, or null for the player themselves
     */
    void about(EntityEvent event, Host.Spot at) {
        if (at == null) at = self.get();
        double x = at.x(), y = at.y() + 0.9, z = at.z();
        switch (event) {
            case TAMEABLE_TAMING_SUCCEEDED, OCELOT_TAMING_SUCCEEDED, VILLAGER_MATE, ANIMAL_EMIT_HEARTS -> puff("heart", x, y, z, 0.45, 0, 7);
            case TAMEABLE_TAMING_FAILED, OCELOT_TAMING_FAILED -> puff("smoke", x, y, z, 0.45, 0.02, 7);
            case VILLAGER_ANGRY -> puff("angry_villager", x, y + 0.9, z, 0.4, 0, 5);
            case VILLAGER_HAPPY, DOLPHIN_HAPPY -> puff("happy_villager", x, y + 0.3, z, 0.45, 0, 7);
            case VILLAGER_SWEAT, WOLF_SHAKE_WATER -> puff("splash", x, y, z, 0.4, 0, 12);
            case WITCH_EMIT_PARTICLES -> puff("witch", x, y + 0.9, z, 0.3, 0, 20);
            case MOB_EMIT_SMOKE, MAKE_POOF_PARTICLES -> puff("poof", x, y, z, 0.4, 0.02, 20);
            case RAVAGER_ROARED -> puff("poof", x, y, z, 0.8, 0.2, 40);
            case PLAYER_EMIT_CLOUD -> puff("cloud", x, y, z, 0.3, 0.02, 10);
            case LIVING_TELEPORT -> puff("portal", x, y, z, 0.5, 0.05, 60);
            case LIVING_DROWN, DROWN_PARTICLES -> puff("bubble", x, y, z, 0.3, 0.02, 8);
            case TOTEM_OF_UNDYING_MAKE_SOUND -> puff("totem_of_undying", x, y, z, 0.3, 0.4, 80);
            default -> {
            }
        }
    }

    /** A rocket goes off. */
    void burst(int rocket, JsonArray stars, Host.Spot at) {
        JsonObject e = new JsonObject();
        e.add("l", stars);
        host.happens("burst " + rocket, "burst", world, at.x(), at.y(), at.z(), e);
    }

    /** What a rocket turns into: [[shape, [colours], [colours after], trail, twinkle], ...], or null if it just fizzles out. */
    static JsonArray stars(ItemStack rocket) {
        Fireworks f = rocket.getDataComponentsPatch() == null ? null : rocket.getDataComponentsPatch().get(DataComponentTypes.FIREWORKS);
        if (f == null || f.getExplosions().isEmpty()) return null;
        JsonArray all = new JsonArray();
        for (var s : f.getExplosions()) {
            if (all.size() == 7) break;
            JsonArray one = new JsonArray();
            one.add(s.getShapeId());
            one.add(colours(s.getColors()));
            one.add(colours(s.getFadeColors()));
            one.add(s.isHasTrail() ? 1 : 0);
            one.add(s.isHasTwinkle() ? 1 : 0);
            all.add(one);
        }
        return all;
    }

    private static JsonArray colours(int[] all) {
        JsonArray a = new JsonArray();
        for (int i = 0; i < Math.min(all.length, 8); i++) a.add(all[i] & 0xFFFFFF);
        return a;
    }

    private static Host.Place place(Vector3i v) {
        return new Host.Place(v.getX(), v.getY(), v.getZ());
    }
}
