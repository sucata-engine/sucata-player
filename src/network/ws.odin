package network

import "core:crypto"
import "core:crypto/legacy/sha1"
import "core:encoding/base64"
import "core:fmt"
import "core:math/rand"
import "core:net"
import "core:strings"

WS_GUID :: "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
WS_HANDSHAKE_LIMIT :: 8192
WS_HANDSHAKE_TIMEOUT :: 10.0
WS_CLOSE_TIMEOUT :: 2.0
WS_SEND_BUFFER_LIMIT :: 64 << 20
WS_RECV_CHUNK :: 16384

WS_OP_CONTINUATION :: 0x0
WS_OP_TEXT :: 0x1
WS_OP_BINARY :: 0x2
WS_OP_CLOSE :: 0x8
WS_OP_PING :: 0x9
WS_OP_PONG :: 0xA

Ws_Stream :: struct {
	socket:          net.TCP_Socket,
	has_socket:      bool,
	is_client:       bool,
	handshake_done:  bool,
	expected_accept: string,
	request:         string,
	path:            string,
	inbuf:           [dynamic]u8,
	in_pos:          int,
	outbuf:          [dynamic]u8,
	fragments:       [dynamic]u8,
	fragment_opcode: u8,
	close_sent:      bool,
	started:         f64,
}

Ws_Io :: enum u8 {
	Ok,
	Eof,
	Error,
}

ws_accept_key :: proc(key: string, allocator := context.allocator) -> string {
	ctx: sha1.Context
	sha1.init(&ctx)
	sha1.update(&ctx, transmute([]u8)key)
	sha1.update(&ctx, transmute([]u8)string(WS_GUID))
	hash: [sha1.DIGEST_SIZE]u8
	sha1.final(&ctx, hash[:])
	return base64.encode(hash[:], allocator = allocator)
}

ws_new_key :: proc(allocator := context.allocator) -> string {
	nonce: [16]u8
	crypto.rand_bytes(nonce[:])
	return base64.encode(nonce[:], allocator = allocator)
}

ws_destroy :: proc(ws: ^Ws_Stream) {
	if ws.has_socket {
		net.close(ws.socket)
		ws.has_socket = false
	}
	delete(ws.expected_accept)
	delete(ws.request)
	delete(ws.path)
	delete(ws.inbuf)
	delete(ws.outbuf)
	delete(ws.fragments)
	ws^ = {}
}

ws_attach_socket :: proc(ws: ^Ws_Stream, socket: net.TCP_Socket) {
	ws.socket = socket
	ws.has_socket = true
	ws.started = now_seconds()
	net.set_blocking(socket, false)
	net.set_option(socket, .TCP_Nodelay, true)
}

ws_begin_client_handshake :: proc(conn: ^Connection) {
	ws := &conn.ws
	key := ws_new_key()
	defer delete(key)
	ws.expected_accept = ws_accept_key(key)
	host := conn.host_name
	if (conn.port != 80 && conn.kind == .Ws) {
		host = fmt.tprintf("%s:%d", conn.host_name, conn.port)
	}
	request := fmt.tprintf(
		"GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\nUser-Agent: %s\r\n\r\n",
		conn.path,
		host,
		key,
		settings.user_agent,
	)
	append(&ws.outbuf, ..transmute([]u8)request)
}

ws_read :: proc(conn: ^Connection) -> Ws_Io {
	ws := &conn.ws
	if !ws.has_socket do return .Error
	chunk: [WS_RECV_CHUNK]u8
	for {
		n, err := net.recv_tcp(ws.socket, chunk[:])
		if err != nil {
			if err == .Would_Block do return .Ok
			if err == .Interrupted do continue
			return .Error
		}
		if n == 0 do return .Eof
		append(&ws.inbuf, ..chunk[:n])
		conn.bytes_in += u64(n)
		stats.bytes_in += u64(n)
		if n < len(chunk) do return .Ok
	}
}

ws_flush :: proc(conn: ^Connection) -> Ws_Io {
	ws := &conn.ws
	if !ws.has_socket do return .Error
	if len(ws.outbuf) == 0 do return .Ok
	n, err := net.send_tcp(ws.socket, ws.outbuf[:])
	if n > 0 {
		conn.bytes_out += u64(n)
		stats.bytes_out += u64(n)
		remove_range(&ws.outbuf, 0, n)
	}
	if err != nil && err != .Would_Block && err != .Interrupted {
		return .Error
	}
	return .Ok
}

ws_write_frame :: proc(conn: ^Connection, opcode: u8, payload: []u8) -> bool {
	ws := &conn.ws
	if len(ws.outbuf) + len(payload) > WS_SEND_BUFFER_LIMIT {
		return false
	}
	append(&ws.outbuf, 0x80 | opcode)
	mask_bit: u8 = ws.is_client ? 0x80 : 0
	length := len(payload)
	switch {
	case length < 126:
		append(&ws.outbuf, mask_bit | u8(length))
	case length <= 0xFFFF:
		append(&ws.outbuf, mask_bit | 126, u8(length >> 8), u8(length))
	case:
		append(&ws.outbuf, mask_bit | 127)
		for i := 7; i >= 0; i -= 1 {
			append(&ws.outbuf, u8(u64(length) >> uint(i * 8)))
		}
	}
	if ws.is_client {
		key := rand.uint32()
		mask := [4]u8{u8(key >> 24), u8(key >> 16), u8(key >> 8), u8(key)}
		append(&ws.outbuf, ..mask[:])
		start := len(ws.outbuf)
		append(&ws.outbuf, ..payload)
		for i in 0 ..< length {
			ws.outbuf[start + i] ~= mask[i & 3]
		}
	} else {
		append(&ws.outbuf, ..payload)
	}
	return true
}

ws_send_close :: proc(conn: ^Connection, code: i32, reason: string) {
	ws := &conn.ws
	if ws.close_sent do return
	ws.close_sent = true
	payload := make([dynamic]u8, 0, 2 + len(reason), context.temp_allocator)
	if code != 1005 && code != 1006 {
		append(&payload, u8(code >> 8), u8(code))
		append(&payload, ..transmute([]u8)reason[:min(len(reason), 123)])
	}
	ws_write_frame(conn, WS_OP_CLOSE, payload[:])
	ws_flush(conn)
}

ws_begin_close :: proc(conn: ^Connection, code: i32, reason: string) {
	if conn.state == .Closing || conn.state == .Closed do return
	if !conn.ws.handshake_done {
		finish_connection(conn, code, reason)
		return
	}
	ws_send_close(conn, code, reason)
	conn.state = .Closing
	conn.closing_since = now_seconds()
	delete(conn.close_reason)
	conn.close_reason = strings.clone(reason)
	conn.close_code = code
}

@(private = "file")
find_header_end :: proc(data: []u8) -> int {
	if len(data) < 4 do return -1
	for i in 0 ..= len(data) - 4 {
		if data[i] == '\r' && data[i + 1] == '\n' && data[i + 2] == '\r' && data[i + 3] == '\n' {
			return i + 4
		}
	}
	return -1
}

@(private = "file")
header_value :: proc(lines: []string, name: string) -> (string, bool) {
	for line in lines[1:] {
		colon := strings.index_byte(line, ':')
		if colon < 0 do continue
		if strings.equal_fold(strings.trim_space(line[:colon]), name) {
			return strings.trim_space(line[colon + 1:]), true
		}
	}
	return "", false
}

@(private = "file")
contains_token :: proc(value, token: string) -> bool {
	lower := strings.to_lower(value, context.temp_allocator)
	return strings.contains(lower, token)
}

ws_process_client_handshake :: proc(conn: ^Connection) -> bool {
	ws := &conn.ws
	end := find_header_end(ws.inbuf[ws.in_pos:])
	if end < 0 {
		if len(ws.inbuf) - ws.in_pos > WS_HANDSHAKE_LIMIT {
			finish_connection(conn, 1002, "handshake response too large")
			return false
		}
		return true
	}
	head := string(ws.inbuf[ws.in_pos:][:end])
	lines := strings.split_lines(head, context.temp_allocator)
	if len(lines) == 0 || !strings.has_prefix(lines[0], "HTTP/1.1 101") {
		status := len(lines) > 0 ? lines[0] : ""
		finish_connection(conn, 1002, fmt.tprintf("handshake failed: %s", status))
		return false
	}
	accept, has_accept := header_value(lines, "Sec-WebSocket-Accept")
	if !has_accept || accept != ws.expected_accept {
		finish_connection(conn, 1002, "handshake failed: invalid Sec-WebSocket-Accept")
		return false
	}
	ws.in_pos += end
	ws.handshake_done = true
	conn.state = .Open
	push_open(conn.handle, 0)
	return true
}

ws_process_server_handshake :: proc(conn: ^Connection) -> bool {
	ws := &conn.ws
	end := find_header_end(ws.inbuf[ws.in_pos:])
	if end < 0 {
		if len(ws.inbuf) - ws.in_pos > WS_HANDSHAKE_LIMIT {
			ws_reject(conn, "431 Request Header Fields Too Large")
			return false
		}
		return true
	}
	head := string(ws.inbuf[ws.in_pos:][:end])
	lines := strings.split_lines(head, context.temp_allocator)
	if len(lines) == 0 || !strings.has_prefix(lines[0], "GET ") {
		ws_reject(conn, "400 Bad Request")
		return false
	}
	upgrade, _ := header_value(lines, "Upgrade")
	connection, _ := header_value(lines, "Connection")
	key, has_key := header_value(lines, "Sec-WebSocket-Key")
	version, _ := header_value(lines, "Sec-WebSocket-Version")
	if !contains_token(upgrade, "websocket") || !contains_token(connection, "upgrade") || !has_key {
		ws_reject(conn, "400 Bad Request")
		return false
	}
	if version != "13" {
		ws_reject(conn, "426 Upgrade Required\r\nSec-WebSocket-Version: 13")
		return false
	}
	request_parts := strings.fields(lines[0], context.temp_allocator)
	if len(request_parts) >= 2 {
		ws.path = strings.clone(request_parts[1])
	}
	if forwarded, ok := header_value(lines, "X-Forwarded-For"); ok {
		first := forwarded
		if comma := strings.index_byte(forwarded, ','); comma >= 0 do first = forwarded[:comma]
		conn.forwarded_for = strings.clone(strings.trim_space(first))
	}
	accept := ws_accept_key(key, context.temp_allocator)
	response := fmt.tprintf(
		"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: %s\r\n\r\n",
		accept,
	)
	append(&ws.outbuf, ..transmute([]u8)response)
	ws.in_pos += end
	ws.handshake_done = true
	conn.state = .Open
	conn.opened = true
	push_open(conn.server, conn.handle)
	return true
}

ws_reject :: proc(conn: ^Connection, status: string) {
	response := fmt.tprintf("HTTP/1.1 %s\r\nConnection: close\r\nContent-Length: 0\r\n\r\n", status)
	append(&conn.ws.outbuf, ..transmute([]u8)response)
	ws_flush(conn)
	finish_connection(conn, 1002, "handshake rejected")
}

@(private = "file")
deliver :: proc(conn: ^Connection, data: []u8, text: bool) {
	if conn.state != .Open do return
	if conn.server != 0 {
		push_message(conn.server, conn.handle, data, text)
	} else {
		push_message(conn.handle, 0, data, text)
	}
}

ws_process_frames :: proc(conn: ^Connection) -> bool {
	ws := &conn.ws
	for conn.state != .Closed {
		buf := ws.inbuf[ws.in_pos:]
		if len(buf) < 2 do break
		b0, b1 := buf[0], buf[1]
		if b0 & 0x70 != 0 {
			ws_fail(conn, 1002, "reserved bits set")
			return false
		}
		fin := b0 & 0x80 != 0
		opcode := b0 & 0x0F
		masked := b1 & 0x80 != 0
		length := u64(b1 & 0x7F)
		offset := 2
		if length == 126 {
			if len(buf) < 4 do break
			length = u64(buf[2]) << 8 | u64(buf[3])
			offset = 4
		} else if length == 127 {
			if len(buf) < 10 do break
			length = 0
			for i in 0 ..< 8 {
				length = length << 8 | u64(buf[2 + i])
			}
			offset = 10
		}
		if ws.is_client == masked {
			ws_fail(conn, 1002, ws.is_client ? "server frames must not be masked" : "client frames must be masked")
			return false
		}
		if opcode >= 0x8 && (length > 125 || !fin) {
			ws_fail(conn, 1002, "invalid control frame")
			return false
		}
		if length > u64(settings.max_message_size) {
			ws_fail(conn, 1009, "message too big")
			return false
		}
		mask: [4]u8
		if masked {
			if len(buf) < offset + 4 do break
			copy(mask[:], buf[offset:offset + 4])
			offset += 4
		}
		if u64(len(buf) - offset) < length do break
		payload := buf[offset:][:int(length)]
		if masked {
			for i in 0 ..< len(payload) {
				payload[i] ~= mask[i & 3]
			}
		}
		ws.in_pos += offset + int(length)

		switch opcode {
		case WS_OP_CONTINUATION:
			if ws.fragment_opcode == 0 {
				ws_fail(conn, 1002, "unexpected continuation frame")
				return false
			}
			if len(ws.fragments) + len(payload) > settings.max_message_size {
				ws_fail(conn, 1009, "message too big")
				return false
			}
			append(&ws.fragments, ..payload)
			if fin {
				data := make([]u8, len(ws.fragments))
				copy(data, ws.fragments[:])
				deliver_or_free(conn, data, ws.fragment_opcode == WS_OP_TEXT)
				clear(&ws.fragments)
				ws.fragment_opcode = 0
			}
		case WS_OP_TEXT, WS_OP_BINARY:
			if ws.fragment_opcode != 0 {
				ws_fail(conn, 1002, "expected continuation frame")
				return false
			}
			if fin {
				data := make([]u8, len(payload))
				copy(data, payload)
				deliver_or_free(conn, data, opcode == WS_OP_TEXT)
			} else {
				ws.fragment_opcode = opcode
				append(&ws.fragments, ..payload)
			}
		case WS_OP_CLOSE:
			code: i32 = 1005
			reason := ""
			if len(payload) >= 2 {
				code = i32(payload[0]) << 8 | i32(payload[1])
				reason = string(payload[2:])
			}
			if conn.state == .Closing {
				finish_connection(conn, conn.close_code, conn.close_reason)
			} else {
				ws_send_close(conn, code == 1005 ? 1000 : code, "")
				finish_connection(conn, code, reason)
			}
			return false
		case WS_OP_PING:
			ws_write_frame(conn, WS_OP_PONG, payload)
		case WS_OP_PONG:
		case:
			ws_fail(conn, 1002, "unknown opcode")
			return false
		}
	}
	return true
}

@(private = "file")
deliver_or_free :: proc(conn: ^Connection, data: []u8, text: bool) {
	if conn.state != .Open {
		delete(data)
		return
	}
	deliver(conn, data, text)
}

ws_fail :: proc(conn: ^Connection, code: i32, reason: string) {
	if conn.ws.handshake_done do ws_send_close(conn, code, reason)
	finish_connection(conn, code, reason)
}

ws_compact :: proc(ws: ^Ws_Stream) {
	if ws.in_pos == 0 do return
	if ws.in_pos >= len(ws.inbuf) {
		clear(&ws.inbuf)
	} else {
		remove_range(&ws.inbuf, 0, ws.in_pos)
	}
	ws.in_pos = 0
}

ws_poll :: proc(conn: ^Connection) {
	io := ws_read(conn)
	if !conn.ws.handshake_done {
		ok := conn.ws.is_client ? ws_process_client_handshake(conn) : ws_process_server_handshake(conn)
		if !ok || conn.state == .Closed do return
	}
	if conn.ws.handshake_done {
		if !ws_process_frames(conn) || conn.state == .Closed do return
	}
	ws_compact(&conn.ws)
	if ws_flush(conn) == .Error {
		finish_connection(conn, 1006, "connection lost")
		return
	}
	switch io {
	case .Eof:
		finish_connection(conn, conn.state == .Closing ? conn.close_code : 1006, conn.state == .Closing ? conn.close_reason : "connection closed")
		return
	case .Error:
		finish_connection(conn, 1006, "connection lost")
		return
	case .Ok:
	}
	now := now_seconds()
	if !conn.ws.handshake_done && now - conn.ws.started > WS_HANDSHAKE_TIMEOUT {
		finish_connection(conn, 1006, "handshake timeout")
	} else if conn.state == .Closing && now - conn.closing_since > WS_CLOSE_TIMEOUT {
		finish_connection(conn, conn.close_code, conn.close_reason)
	}
}

ws_send :: proc(conn: ^Connection, data: []u8, text: bool) -> bool {
	if conn.state != .Open || !conn.ws.handshake_done do return false
	if !ws_write_frame(conn, text ? WS_OP_TEXT : WS_OP_BINARY, data) {
		ws_fail(conn, 1008, "send buffer full")
		return false
	}
	if ws_flush(conn) == .Error {
		finish_connection(conn, 1006, "connection lost")
		return false
	}
	return true
}
