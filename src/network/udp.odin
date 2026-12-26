package network

import enet "../enet"
import "core:fmt"
import "core:strings"

UDP_CLOSE_TIMEOUT :: 3.0

@(private = "file")
udp_queued: bool

udp_flush :: proc() {
	if !udp_queued do return
	udp_queued = false
	for _, server in servers {
		if server.host != nil do enet.host_flush(server.host)
	}
	for _, conn in connections {
		if conn.enet_host != nil do enet.host_flush(conn.enet_host)
	}
}

@(private = "file")
address_string :: proc(address: enet.Address) -> string {
	buf: [64]u8
	addr := address
	if enet.address_get_host_ip(&addr, raw_data(buf[:]), len(buf)) != 0 {
		return strings.clone("")
	}
	return strings.clone_from_cstring(cstring(raw_data(buf[:])))
}

udp_client_start :: proc(conn: ^Connection, address: enet.Address) {
	if !ensure_enet() {
		finish_connection(conn, 1006, "could not initialize ENet")
		return
	}
	host := enet.host_create(nil, 1, uint(conn.channels), 0, 0)
	if host == nil {
		finish_connection(conn, 1006, "could not create UDP host")
		return
	}
	addr := address
	peer := enet.host_connect(host, &addr, uint(conn.channels), 0)
	if peer == nil {
		enet.host_destroy(host)
		finish_connection(conn, 1006, "could not start UDP connection")
		return
	}
	delete(conn.address)
	conn.address = address_string(address)
	conn.enet_host = host
	conn.enet_peer = peer
}

udp_client_poll :: proc(conn: ^Connection) {
	if conn.enet_host == nil do return
	event: enet.Event
	for conn.state != .Closed && enet.host_service(conn.enet_host, &event, 0) > 0 {
		#partial switch event.type {
		case .CONNECT:
			conn.state = .Open
			push_open(conn.handle, 0)
		case .RECEIVE:
			udp_receive(conn, event.packet)
		case .DISCONNECT:
			conn.enet_peer = nil
			if conn.state == .Connecting {
				finish_connection(conn, 1006, fmt.tprintf("could not connect to %s:%d", conn.host_name, conn.port))
			} else if conn.state == .Closing {
				finish_connection(conn, conn.close_code, conn.close_reason)
			} else {
				finish_connection(conn, 1006, "connection lost")
			}
		}
	}
	if conn.state == .Closing && now_seconds() - conn.closing_since > UDP_CLOSE_TIMEOUT {
		finish_connection(conn, conn.close_code, conn.close_reason)
	}
}

udp_peer_poll :: proc(conn: ^Connection) {
	if conn.state == .Closing && now_seconds() - conn.closing_since > UDP_CLOSE_TIMEOUT {
		finish_connection(conn, conn.close_code, conn.close_reason)
	}
}

udp_receive :: proc(conn: ^Connection, packet: ^enet.Packet) {
	defer enet.packet_destroy(packet)
	size := int(packet.dataLength)
	conn.bytes_in += u64(size)
	stats.bytes_in += u64(size)
	if conn.state != .Open do return
	if size > settings.max_message_size do return
	data := make([]u8, size)
	copy(data, packet.data[:size])
	if conn.server != 0 {
		push_message(conn.server, conn.handle, data, false)
	} else {
		push_message(conn.handle, 0, data, false)
	}
}

udp_send :: proc(conn: ^Connection, data: []u8, reliable: bool, channel: int) -> bool {
	if conn.enet_peer == nil do return false
	if channel < 0 || channel >= conn.channels do return false
	flags: enet.PacketFlags = reliable ? {.RELIABLE} : {}
	packet := enet.packet_create(raw_data(data), uint(len(data)), flags)
	if packet == nil do return false
	if enet.peer_send(conn.enet_peer, u8(channel), packet) != 0 {
		enet.packet_destroy(packet)
		return false
	}
	udp_queued = true
	conn.bytes_out += u64(len(data))
	stats.bytes_out += u64(len(data))
	return true
}

udp_begin_close :: proc(conn: ^Connection, code: i32, reason: string) {
	if conn.state == .Closing || conn.state == .Closed do return
	if conn.enet_peer == nil {
		finish_connection(conn, code, reason)
		return
	}
	enet.peer_disconnect(conn.enet_peer, 0)
	conn.state = .Closing
	conn.closing_since = now_seconds()
	delete(conn.close_reason)
	conn.close_reason = strings.clone(reason)
	conn.close_code = code
}

udp_peer_address :: proc(peer: ^enet.Peer) -> (string, int) {
	return address_string(peer.address), int(peer.address.port)
}
