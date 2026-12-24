/*
 * Copyright (c) 2019-2026 GeyserMC. http://geysermc.org
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to deal
 * in the Software without restriction, including without limitation the rights
 * to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
 * copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
 * OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
 * THE SOFTWARE.
 *
 * @author GeyserMC
 * @link https://github.com/GeyserMC/Geyser
 */

package dev.farlands.plugin.net;

import io.netty.bootstrap.Bootstrap;
import io.netty.channel.Channel;
import io.netty.channel.ChannelFactory;
import io.netty.channel.EventLoopGroup;
import io.netty.channel.MultiThreadIoEventLoopGroup;
import io.netty.channel.local.LocalAddress;
import io.netty.channel.local.LocalChannel;
import io.netty.channel.local.LocalIoHandler;
import io.netty.util.concurrent.DefaultThreadFactory;
import java.util.concurrent.Executor;
import org.geysermc.mcprotocollib.network.session.ClientNetworkSession;
import org.geysermc.mcprotocollib.protocol.MinecraftProtocol;

/** A Minecraft Java session over an in-memory connection. Shortened from Geyser's class of the same name. */
public final class LocalSession extends ClientNetworkSession {
    private static final EventLoopGroup THREADS =
            new MultiThreadIoEventLoopGroup(new DefaultThreadFactory("Farlands session", true), LocalIoHandler.newFactory());

    /** @param from this session's own address, which is how {@code LocalJoin} knows whose it is */
    public LocalSession(LocalAddress server, LocalAddress from, MinecraftProtocol protocol, Executor packetHandlerExecutor) {
        super(server, protocol, packetHandlerExecutor, from, null);
    }

    @Override
    protected ChannelFactory<? extends Channel> getChannelFactory() {
        return LocalChannel::new;
    }

    @Override
    protected void setOptions(Bootstrap bootstrap) {
        // The usual ones are for real network connections.
    }

    @Override
    protected EventLoopGroup getEventLoopGroup() {
        return THREADS;
    }
}
