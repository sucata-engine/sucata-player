package network

import enet "../enet"
import "core:fmt"
import "core:net"
import "core:strings"

Server_Kind :: enum u8 {
	Ws,
	Udp,
}

Server :: struct {
	handle:   Handle,
	kind:     Server_Kind,
	port:     int,
	channels: int,
	socket:   net.TCP_Socket,
	host:     ^enet.Host,
	peers:    [dynamic]Handle,
}

servers: map[Handle]^Server

listen :: proc(kind: string, port: int, channels: int = DEFAULT_CHANNELS) -> (Handle, string) {
	init()
	if port <= 0 || port > 65535 {
		return 0, fmt.aprintf("invalid port %d", port)
	}
	server := new(Server)
	server.handle = new_handle()
	server.port = port
	server.channels = clamp(channels, 1, MAX_CHANNELS)

	switch strings.to_lower(kind, context.temp_allocator) {
	case "ws":
		server.kind = .Ws
		socket, err := net.listen_tcp(net.Endpoint{address = net.IP4_Any, port = port})
		if err != nil {
			free(server)
			return 0, fmt.aprintf("could not listen on tcp port %d (%v)", port, err)
		}
		net.set_blocking(socket, false)
		server.socket = socket
	case "udp":
		server.kind = .Udp
		if !ensure_enet() {
			free(server)
			return 0, strings.clone("could not initialize ENet")
		}
		address := enet.Address{host = enet.HOST_ANY, port = u16(port)}
		host := enet.host_create(&address, uint(max(settings.max_peers, 1)), uint(server.channels), 0, 0)
		if host == nil {
			free(server)
			return 0, fmt.aprintf("could not listen on udp port %d", port)
		}
		server.host = host
	case:
		free(server)
		return 0, fmt.aprintf("unsupported server kind \"%s\" (use \"ws\" or \"udp\")", kind)
	}

	servers[server.handle] = server
	return server.handle, ""
}

@(private = "file")
add_peer :: proc(server: ^Server, kind: Conn_Kind) -> ^Connection {
	conn := new_connection(kind)
	conn.server = server.handle
	conn.channels = server.channels
	conn.port = server.port
	append(&server.peers, conn.handle)
	return conn
}

@(private = "file")
poll_ws_server :: proc(server: ^Server) {
	for {
		client, source, err := net.accept_tcp(server.socket)
		if err != nil {
			break
		}
		if len(server.peers) >= settings.max_peers {
			net.close(client)
			continue
		}
		conn := add_peer(server, .Ws_Peer)
		conn.address = strings.clone(net.address_to_string(source.address))
		conn.port = source.port
		ws_attach_socket(&conn.ws, client)
	}
}

@(private = "file")
find_udp_peer :: proc(peer: ^enet.Peer) -> ^Connection {
	if peer == nil || peer.data == nil do return nil
	handle := Handle(uintptr(peer.data))
	conn, ok := connections[handle]
	if !ok do return nil
	return conn
}

@(private = "file")
poll_udp_server :: proc(server: ^Server) {
	event: enet.Event
	for server.host != nil && enet.host_service(server.host, &event, 0) > 0 {
		#partial switch event.type {
		case .CONNECT:
			conn := add_peer(server, .Udp_Peer)
			conn.enet_peer = event.peer
			conn.address, conn.port = udp_peer_address(event.peer)
			event.peer.data = rawptr(uintptr(conn.handle))
			conn.state = .Open
			conn.opened = true
			push_open(server.handle, conn.handle)
		case .RECEIVE:
			conn := find_udp_peer(event.peer)
			if conn == nil {
				enet.packet_destroy(event.packet)
				continue
			}
			udp_receive(conn, event.packet)
		case .DISCONNECT:
			conn := find_udp_peer(event.peer)
			if conn == nil do continue
			event.peer.data = nil
			conn.enet_peer = nil
			if conn.state == .Closing {
				finish_connection(conn, conn.close_code, conn.close_reason)
			} else {
				finish_connection(conn, 1006, "connection lost")
			}
		}
	}
}

poll_servers :: proc() {
	for _, server in servers {
		switch server.kind {
		case .Ws:
			poll_ws_server(server)
		case .Udp:
			poll_udp_server(server)
		}
	}
	flush_dead_connections()
}

broadcast :: proc(handle: Handle, data: []u8, reliable: bool = true, channel: int = 0, text: bool = false, except: Handle = 0) -> int {
	server, ok := servers[handle]
	if !ok do return 0
	count := 0
	peers := make([]Handle, len(server.peers), context.temp_allocator)
	copy(peers, server.peers[:])
	for peer in peers {
		if peer == except do continue
		if send(peer, data, reliable, channel, text) do count += 1
	}
	return count
}

peers :: proc(handle: Handle, allocator := context.allocator) -> []Handle {
	server, ok := servers[handle]
	if !ok do return nil
	result := make([dynamic]Handle, 0, len(server.peers), allocator)
	for peer in server.peers {
		if conn, found := connections[peer]; found && conn.state == .Open {
			append(&result, peer)
		}
	}
	return result[:]
}

is_server :: proc(handle: Handle) -> bool {
	_, ok := servers[handle]
	return ok
}

stop :: proc(handle: Handle, reason: string = "server stopped") -> bool {
	server, ok := servers[handle]
	if !ok do return false
	list := make([]Handle, len(server.peers), context.temp_allocator)
	copy(list, server.peers[:])
	for peer in list {
		conn, found := connections[peer]
		if !found do continue
		switch conn.kind {
		case .Ws_Peer:
			if conn.ws.handshake_done do ws_send_close(conn, 1001, reason)
		case .Udp_Peer:
			if conn.enet_peer != nil {
				enet.peer_disconnect_now(conn.enet_peer, 0)
				conn.enet_peer.data = nil
				conn.enet_peer = nil
			}
		case .Ws, .Wss, .Udp:
		}
		finish_connection(conn, 1001, reason)
	}
	flush_dead_connections()
	destroy_server(server)
	delete_key(&servers, handle)
	return true
}

@(private = "file")
destroy_server :: proc(server: ^Server) {
	switch server.kind {
	case .Ws:
		net.close(server.socket)
	case .Udp:
		if server.host != nil {
			enet.host_flush(server.host)
			enet.host_destroy(server.host)
		}
	}
	delete(server.peers)
	free(server)
}

shutdown_servers :: proc() {
	handles := make([dynamic]Handle, 0, len(servers), context.temp_allocator)
	for handle in servers do append(&handles, handle)
	for handle in handles {
		for peer in servers[handle].peers {
			if conn, ok := connections[peer]; ok do conn.opened = false
		}
		stop(handle, "shutdown")
	}
	delete(servers)
	servers = {}
}
