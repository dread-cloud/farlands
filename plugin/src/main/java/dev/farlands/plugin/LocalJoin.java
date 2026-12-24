package dev.farlands.plugin;

import dev.farlands.bridge.RobloxIdentity;
import io.netty.bootstrap.ServerBootstrap;
import io.netty.channel.Channel;
import io.netty.channel.ChannelFuture;
import io.netty.channel.ChannelHandler;
import io.netty.channel.ChannelHandlerContext;
import io.netty.channel.ChannelInboundHandlerAdapter;
import io.netty.channel.ChannelInitializer;
import io.netty.channel.EventLoopGroup;
import io.netty.channel.MultiThreadIoEventLoopGroup;
import io.netty.channel.local.LocalAddress;
import io.netty.channel.local.LocalIoHandler;
import io.netty.channel.local.LocalServerChannel;
import io.netty.util.concurrent.DefaultThreadFactory;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.lang.reflect.ParameterizedType;
import java.net.InetSocketAddress;
import java.net.SocketAddress;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;

/**
 * A second way into the server that only this plugin can use: a connection inside the JVM, with no
 * network port. Based on Geyser's GeyserSpigotInjector and Floodgate's SpigotDataHandler (both MIT,
 * see NOTICE.md).
 *
 * <p>Minecraft doesn't ask in-memory connections to prove a Mojang account, so Roblox players can join
 * while Java players still have to. The identity is set here, by us, and never read from the connection.
 */
final class LocalJoin implements AutoCloseable {
    private final List<ChannelFuture> serverChannels;
    private final ChannelFuture channel;
    private final EventLoopGroup group;
    /** Whose connection each one is, by a random address only this class hands out. */
    private final Map<SocketAddress, RobloxIdentity> expected = new ConcurrentHashMap<>();

    LocalJoin() throws ReflectiveOperationException {
        Class<?> serverClass = Class.forName("net.minecraft.server.MinecraftServer");
        Object server = serverClass.getMethod("getServer").invoke(null);
        Object connections = serverClass.getMethod("getConnection").invoke(server);
        serverChannels = channels(connections);
        if (serverChannels.isEmpty()) throw new IllegalStateException("The server isn't listening yet");
        ChannelInitializer<Channel> original = childHandler(serverChannels.getFirst().channel());
        Method initChannel = original.getClass().getDeclaredMethod("initChannel", Channel.class);
        initChannel.setAccessible(true);

        group = new MultiThreadIoEventLoopGroup(new DefaultThreadFactory("Farlands connection", true), LocalIoHandler.newFactory());
        channel = new ServerBootstrap()
                .channel(LocalServerChannel.class)
                .childHandler(new ChannelInitializer<>() {
                    @Override
                    protected void initChannel(Channel ch) throws Exception {
                        initChannel.invoke(original, ch);
                        ch.pipeline().addBefore("packet_handler", "farlands_identity", new Identity());
                    }
                })
                .group(group)
                .localAddress(LocalAddress.ANY)
                .bind().syncUninterruptibly();
        serverChannels.add(channel); // so plugins that watch every connection see these too
    }

    LocalAddress address() {
        return (LocalAddress) channel.channel().localAddress();
    }

    /** An address to connect from, good for one join as this player. */
    LocalAddress ticket(RobloxIdentity who) {
        LocalAddress from = new LocalAddress("farlands-" + UUID.randomUUID());
        expected.put(from, who);
        return from;
    }

    /** Tells the server who a connection is before it reads the first packet. */
    private final class Identity extends ChannelInboundHandlerAdapter {
        private boolean known;

        @Override
        public void channelRead(ChannelHandlerContext ctx, Object packet) throws Exception {
            Object connection = ctx.pipeline().get("packet_handler");
            if (!known) {
                RobloxIdentity who = expected.remove(ctx.channel().remoteAddress());
                if (who == null) {
                    ctx.close();
                    return;
                }
                known = true;
                connection.getClass().getField("address").set(connection, new InetSocketAddress(who.address(), 0));
                connection.getClass().getField("spoofedUUID").set(connection, who.uuid());
            }
            if (packet.getClass().getSimpleName().equals("ServerboundHelloPacket")) {
                Object listener = connection.getClass().getMethod("getPacketListener").invoke(connection);
                // Paper's own switch for this (Floodgate uses it too): our prefix isn't a Mojang name character.
                listener.getClass().getField("iKnowThisMayNotBeTheBestIdeaButPleaseDisableUsernameValidation").setBoolean(listener, true);
                ctx.pipeline().remove(this);
            }
            super.channelRead(ctx, packet);
        }
    }

    @SuppressWarnings("unchecked")
    private static List<ChannelFuture> channels(Object connections) throws ReflectiveOperationException {
        for (Field f : connections.getClass().getDeclaredFields()) {
            if (f.getType() != List.class || !(f.getGenericType() instanceof ParameterizedType p)
                    || p.getActualTypeArguments()[0] != ChannelFuture.class) continue;
            f.setAccessible(true);
            return (List<ChannelFuture>) f.get(connections);
        }
        throw new NoSuchFieldException("the server's channel list");
    }

    @SuppressWarnings("unchecked")
    private static ChannelInitializer<Channel> childHandler(Channel listening) {
        for (String name : listening.pipeline().names()) {
            ChannelHandler handler = listening.pipeline().get(name);
            if (handler == null) continue;
            try {
                Field f = handler.getClass().getDeclaredField("childHandler");
                f.setAccessible(true);
                return (ChannelInitializer<Channel>) f.get(handler);
            } catch (NoSuchFieldException | IllegalAccessException notThisOne) {
                // keep looking
            }
        }
        throw new IllegalStateException("Can't find how the server sets up connections");
    }

    @Override
    public void close() {
        serverChannels.remove(channel);
        channel.channel().close().syncUninterruptibly();
        group.shutdownGracefully();
    }
}
