package network

import "core:c"
import "core:strings"
import curl "vendor:curl"

NO_WEBSOCKET :: "this libcurl has no WebSocket support, version 8.11 or newer is needed for wss://"

Wss_Pending :: struct {
	data:   []u8,
	offset: int,
	flags:  curl.ws_flags,
}

Wss_Stream :: struct {
	easy:      ^curl.CURL,
	url:       cstring,
	message:   [dynamic]u8,
	text:      bool,
	pending:   [dynamic]Wss_Pending,
}

wss_start :: proc(conn: ^Connection) -> string {
	if !ensure_multi() {
		return strings.clone("could not initialize libcurl")
	}
	if !curl_ws_available() {
		return strings.clone(NO_WEBSOCKET)
	}
	easy := curl.easy_init()
	if easy == nil {
		return strings.clone("could not create wss connection")
	}
	conn.wss.easy = easy
	conn.wss.url = strings.clone_to_cstring(conn.url)
	user_agent := strings.clone_to_cstring(settings.user_agent, context.temp_allocator)
	curl.easy_setopt(easy, .URL, conn.wss.url)
	curl.easy_setopt(easy, .USERAGENT, user_agent)
	curl.easy_setopt(easy, .NOSIGNAL, c.long(1))
	curl.easy_setopt(easy, .CONNECT_ONLY, c.long(2))
	curl.easy_setopt(easy, .CONNECTTIMEOUT_MS, c.long(WS_HANDSHAKE_TIMEOUT * 1000))
	if curl.multi_add_handle(curl_multi, easy) != .OK {
		curl.easy_cleanup(easy)
		conn.wss.easy = nil
		return strings.clone("could not start wss connection")
	}
	easy_owner[easy] = conn.handle
	return ""
}

wss_connected :: proc(conn: ^Connection, result: curl.code) {
	if conn.state != .Connecting do return
	if result != .E_OK {
		reason := string(curl.easy_strerror(result))
		if result == .E_UNSUPPORTED_PROTOCOL {
			reason = NO_WEBSOCKET
		}
		finish_connection(conn, 1006, reason)
		return
	}
	conn.state = .Open
	push_open(conn.handle, 0)
}

wss_poll :: proc(conn: ^Connection) {
	ws := &conn.wss
	if ws.easy == nil || conn.state == .Connecting do return
	wss_flush(conn)
	if conn.state == .Closed do return
	buffer: [WS_RECV_CHUNK]u8
	for conn.state != .Closed {
		received: c.size_t
		meta: ^curl.ws_frame
		result := curl_ws_recv(ws.easy, raw_data(buffer[:]), len(buffer), &received, &meta)
		if result == .E_AGAIN do break
		if result != .E_OK {
			finish_connection(conn, conn.state == .Closing ? conn.close_code : 1006, conn.state == .Closing ? conn.close_reason : "connection lost")
			return
		}
		if meta == nil do continue
		conn.bytes_in += u64(received)
		stats.bytes_in += u64(received)
		chunk := buffer[:received]
		if .CLOSE in meta.flags {
			code: i32 = 1005
			reason := ""
			if len(chunk) >= 2 {
				code = i32(chunk[0]) << 8 | i32(chunk[1])
				reason = string(chunk[2:])
			}
			if conn.state == .Closing {
				finish_connection(conn, conn.close_code, conn.close_reason)
			} else {
				finish_connection(conn, code, reason)
			}
			return
		}
		if .PING in meta.flags || .PONG in meta.flags do continue
		if .TEXT in meta.flags || .BINARY in meta.flags {
			if meta.offset == 0 && .CONT not_in meta.flags {
				clear(&ws.message)
				ws.text = .TEXT in meta.flags
			}
		}
		if len(ws.message) + len(chunk) > settings.max_message_size {
			wss_send_close(conn, 1009, "message too big")
			finish_connection(conn, 1009, "message too big")
			return
		}
		append(&ws.message, ..chunk)
		if meta.bytesleft == 0 && .CONT not_in meta.flags {
			if conn.state == .Open {
				data := make([]u8, len(ws.message))
				copy(data, ws.message[:])
				push_message(conn.handle, 0, data, ws.text)
			}
			clear(&ws.message)
		}
	}
	if conn.state == .Closing && now_seconds() - conn.closing_since > WS_CLOSE_TIMEOUT {
		finish_connection(conn, conn.close_code, conn.close_reason)
	}
}

@(private = "file")
wss_flush :: proc(conn: ^Connection) {
	ws := &conn.wss
	for len(ws.pending) > 0 {
		item := &ws.pending[0]
		remaining := item.data[item.offset:]
		sent: c.size_t
		result := curl_ws_send(ws.easy, raw_data(remaining), len(remaining), &sent, item.flags)
		item.offset += int(sent)
		conn.bytes_out += u64(sent)
		stats.bytes_out += u64(sent)
		if result == .E_AGAIN do return
		if result != .E_OK {
			finish_connection(conn, 1006, "connection lost")
			return
		}
		if item.offset < len(item.data) do return
		delete(item.data)
		ordered_remove(&ws.pending, 0)
	}
}

@(private = "file")
wss_queue :: proc(conn: ^Connection, data: []u8, flags: curl.ws_flags) -> bool {
	total := 0
	for item in conn.wss.pending do total += len(item.data) - item.offset
	if total + len(data) > WS_SEND_BUFFER_LIMIT do return false
	copy_data := make([]u8, len(data))
	copy(copy_data, data)
	append(&conn.wss.pending, Wss_Pending{data = copy_data, flags = flags})
	wss_flush(conn)
	return true
}

wss_send :: proc(conn: ^Connection, data: []u8, text: bool) -> bool {
	if conn.state != .Open do return false
	if !wss_queue(conn, data, text ? curl.WS_TEXT : curl.WS_BINARY) {
		wss_send_close(conn, 1008, "send buffer full")
		finish_connection(conn, 1008, "send buffer full")
		return false
	}
	return conn.state == .Open
}

wss_send_close :: proc(conn: ^Connection, code: i32, reason: string) {
	if conn.wss.easy == nil do return
	payload := make([dynamic]u8, 0, 2 + len(reason), context.temp_allocator)
	append(&payload, u8(code >> 8), u8(code))
	append(&payload, ..transmute([]u8)reason[:min(len(reason), 123)])
	sent: c.size_t
	curl_ws_send(conn.wss.easy, raw_data(payload[:]), len(payload), &sent, curl.WS_CLOSE)
}

wss_begin_close :: proc(conn: ^Connection, code: i32, reason: string) {
	if conn.state != .Open {
		finish_connection(conn, code, reason)
		return
	}
	wss_send_close(conn, code, reason)
	conn.state = .Closing
	conn.closing_since = now_seconds()
	delete(conn.close_reason)
	conn.close_reason = strings.clone(reason)
	conn.close_code = code
}

wss_destroy :: proc(conn: ^Connection) {
	ws := &conn.wss
	if ws.easy != nil {
		if curl_multi != nil do curl.multi_remove_handle(curl_multi, ws.easy)
		delete_key(&easy_owner, ws.easy)
		curl.easy_cleanup(ws.easy)
	}
	delete(ws.url)
	delete(ws.message)
	for item in ws.pending do delete(item.data)
	delete(ws.pending)
	ws^ = {}
}
