package dev.farlands.plugin;

import java.net.InetSocketAddress;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;
import org.geysermc.mcprotocollib.network.Session;
import org.geysermc.mcprotocollib.network.event.session.DisconnectedEvent;
import org.geysermc.mcprotocollib.network.event.session.SessionAdapter;
import org.geysermc.mcprotocollib.network.packet.Packet;
import org.geysermc.mcprotocollib.network.session.ClientNetworkSession;
import org.geysermc.mcprotocollib.protocol.MinecraftProtocol;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundDisguisedChatPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundPlayerChatPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundPlayerInfoUpdatePacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.ClientboundSystemChatPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.entity.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.entity.player.ClientboundPlayerPositionPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.clientbound.level.*;
import org.geysermc.mcprotocollib.protocol.packet.ingame.serverbound.ServerboundPlayerLoadedPacket;
import org.geysermc.mcprotocollib.protocol.packet.ingame.serverbound.level.*;

/** Test tool (scripts/e2e.sh): an ordinary Java player on the network port who prints what they see. */
public final class JavaWatcher {
    public static void main(String[] args) throws Exception {
        int port = Integer.parseInt(args[0]);
        ClientNetworkSession session = new ClientNetworkSession(new InetSocketAddress("127.0.0.1", port), new MinecraftProtocol("JavaWatcher"), Runnable::run, null, null);
        Map<UUID, String> names = new HashMap<>();
        Map<Integer, double[]> players = new HashMap<>();
        session.addListener(new SessionAdapter() {
            @Override
            public void packetReceived(Session s, Packet packet) {
                switch (packet) {
                    case ClientboundPlayerPositionPacket p -> {
                        var at = p.getPosition();
                        s.send(new ServerboundAcceptTeleportationPacket(p.getId(), at.getX(), at.getY(), at.getZ(), p.getYRot(), p.getXRot()));
                        s.send(ServerboundPlayerLoadedPacket.INSTANCE);
                        say("joined");
                    }
                    case ClientboundChunkBatchFinishedPacket ignored -> s.send(new ServerboundChunkBatchReceivedPacket(20));
                    case ClientboundPlayerInfoUpdatePacket p -> {
                        for (var e : p.getEntries()) if (e.getProfile() != null) names.put(e.getProfileId(), e.getProfile().getName());
                    }
                    case ClientboundAddEntityPacket p -> {
                        if (!names.containsKey(p.getUuid())) return;
                        players.put(p.getEntityId(), new double[]{p.getX(), p.getY(), p.getZ()});
                        say("sees " + names.get(p.getUuid()));
                    }
                    case ClientboundMoveEntityPosPacket p -> {
                        if (p.getSteps() == null) move(p.getEntityId(), p.getMoveX(), p.getMoveY(), p.getMoveZ());
                        else for (var step : p.getSteps()) move(p.getEntityId(), step.moveX(), step.moveY(), step.moveZ());
                    }
                    case ClientboundMoveEntityPosRotPacket p -> {
                        if (p.getSteps() == null) move(p.getEntityId(), p.getMoveX(), p.getMoveY(), p.getMoveZ());
                        else for (var step : p.getSteps()) move(p.getEntityId(), step.moveX(), step.moveY(), step.moveZ());
                    }
                    case ClientboundEntityPositionSyncPacket p -> {
                        if (players.containsKey(p.getId())) {
                            var end = p.getSteps() == null ? p.getEndPosition() : p.getSteps().getLast().position();
                            players.put(p.getId(), new double[]{end.getX(), end.getY(), end.getZ()});
                            move(p.getId(), 0, 0, 0);
                        }
                    }
                    case ClientboundBlockUpdatePacket p -> say("block " + p.getEntry().getPosition() + " is now " + p.getEntry().getBlock());
                    case ClientboundPlayerChatPacket p -> say("chat " + names.get(p.getSender()) + ": " + p.getContent());
                    case ClientboundDisguisedChatPacket p -> say("chat " + p.getName() + ": " + p.getMessage());
                    case ClientboundSystemChatPacket p -> say("told " + p.getContent());
                    default -> {
                    }
                }
            }

            private void move(int id, double x, double y, double z) {
                double[] at = players.get(id);
                if (at == null) return;
                at[0] += x;
                at[1] += y;
                at[2] += z;
                say(String.format("player at %.2f %.2f %.2f", at[0], at[1], at[2]));
            }

            @Override
            public void disconnected(DisconnectedEvent e) {
                say("disconnected: " + e.getReason());
            }
        });
        session.connect(true);
        Thread.sleep(Long.parseLong(args[1]) * 1000);
        session.disconnect("done");
    }

    private static void say(String what) {
        System.out.println(System.currentTimeMillis() + " " + what);
    }
}
