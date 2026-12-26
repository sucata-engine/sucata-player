package network

import enet "../enet"
import "core:fmt"
import "core:net"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"

Conn_Kind :: enum u8 {
	Ws,
	Wss,
	Udp,
	Ws_Peer,
	Udp_Peer,
}

Conn_State :: enum u8 {
	Connecting,
	Open,
	Closing,
	Closed,
}

Connect_Job :: struct {
	mutex:     sync.Mutex,
	kind:      Conn_Kind,
	host:      string,
	port:      int,
	done:      bool,
	abandoned: bool,
	socket:    net.TCP_Socket,
	address:   enet.Address,
	error:     string,
}

Connection :: struct {
	handle:        Handle,
	kind:          Conn_Kind,
	state:         Conn_State,
	server:        Handle,
	opened:        bool,
	url:           string,
	host_name:     string,
	port:          int,
	path:          string,
	address:       string,
	forwarded_for: string,
	channels:      int,
	bytes_in:      u64,
	bytes_out:     u64,
	closing_since: f64,
	close_code:    i32,
	close_reason:  string,
	job:           ^Connect_Job,
	ws:            Ws_Stream,
	wss:           Wss_Stream,
	enet_host:     ^enet.Host,
	enet_peer:     ^enet.Peer,
}

connections: map[Handle]^Connection
dead_connections: [dynamic]Handle

DEFAULT_CHANNELS :: 2
MAX_CHANNELS :: 32

Url :: struct {
	scheme: string,
	host:   string,
	port:   int,
	path:   string,
}

parse_url :: proc(url: string) -> (result: Url, ok: bool) {
	sep := strings.index(url, "://")
	if sep <= 0 do return
	result.scheme = strings.to_lower(url[:sep], context.temp_allocator)
	rest := url[sep + 3:]
	path_start := strings.index_byte(rest, '/')
	authority := rest
	result.path = "/"
	if path_start >= 0 {
		authority = rest[:path_start]
		result.path = rest[path_start:]
	}
	switch result.scheme {
	case "ws", "http":
		result.port = 80
	case "wss", "https":
		result.port = 443
	case "udp":
		result.port = 0
	case:
		return
	}
	host := authority
	if strings.has_prefix(authority, "[") {
		close_bracket := strings.index_byte(authority, ']')
		if close_bracket < 0 do return
		host = authority[1:close_bracket]
		after := authority[close_bracket + 1:]
		if strings.has_prefix(after, ":") {
			port, port_ok := strconv.parse_int(after[1:])
			if !port_ok do return
			result.port = port
		}
	} else if colon := strings.last_index_byte(authority, ':'); colon >= 0 {
		host = authority[:colon]
		port, port_ok := strconv.parse_int(authority[colon + 1:])
		if !port_ok do return
		result.port = port
	}
	if host == "" || result.port <= 0 || result.port > 65535 do return
	result.host = host
	ok = true
	return
}

@(private = "file")
connect_worker :: proc(job: ^Connect_Job) {
	socket: net.TCP_Socket
	address: enet.Address
	error: string

	switch job.kind {
	case .Ws:
		target := fmt.tprintf("%s:%d", job.host, job.port)
		sock, err := net.dial_tcp_from_hostname_and_port_string(target)
		if err != nil {
			error = fmt.aprintf("could not connect to %s (%v)", target, err)
		} else {
			socket = sock
		}
	case .Udp:
		host := strings.clone_to_cstring(job.host)
		defer delete(host)
		if enet.address_set_host(&address, host) != 0 {
			error = fmt.aprintf("could not resolve %s", job.host)
		}
		address.port = u16(job.port)
	case .Wss, .Ws_Peer, .Udp_Peer:
	}
	free_all(context.temp_allocator)

	sync.mutex_lock(&job.mutex)
	if job.abandoned {
		sync.mutex_unlock(&job.mutex)
		if error == "" && job.kind == .Ws do net.close(socket)
		delete(error)
		delete(job.host)
		free(job)
		return
	}
	job.socket = socket
	job.address = address
	job.error = error
	job.done = true
	sync.mutex_unlock(&job.mutex)
}

@(private = "file")
start_job :: proc(conn: ^Connection) {
	job := new(Connect_Job)
	job.kind = conn.kind
	job.host = strings.clone(conn.host_name)
	job.port = conn.port
	conn.job = job
	thread.create_and_start_with_poly_data(job, connect_worker, self_cleanup = true)
}

@(private = "file")
abandon_job :: proc(conn: ^Connection) {
	job := conn.job
	if job == nil do return
	conn.job = nil
	sync.mutex_lock(&job.mutex)
	if !job.done {
		job.abandoned = true
		sync.mutex_unlock(&job.mutex)
		return
	}
	sync.mutex_unlock(&job.mutex)
	if job.error == "" && job.kind == .Ws do net.close(job.socket)
	delete(job.error)
	delete(job.host)
	free(job)
}

@(private = "file")
poll_job :: proc(conn: ^Connection) {
	job := conn.job
	sync.mutex_lock(&job.mutex)
	done := job.done
	sync.mutex_unlock(&job.mutex)
	if !done do return
	conn.job = nil
	defer {
		delete(job.error)
		delete(job.host)
		free(job)
	}
	if job.error != "" {
		finish_connection(conn, 1006, job.error)
		return
	}
	switch conn.kind {
	case .Ws:
		ws_attach_socket(&conn.ws, job.socket)
		conn.ws.is_client = true
		if endpoint, err := net.peer_endpoint(job.socket); err == nil {
			delete(conn.address)
			conn.address = strings.clone(net.address_to_string(endpoint.address))
		}
		ws_begin_client_handshake(conn)
	case .Udp:
		udp_client_start(conn, job.address)
	case .Wss, .Ws_Peer, .Udp_Peer:
	}
}

new_connection :: proc(kind: Conn_Kind) -> ^Connection {
	conn := new(Connection)
	conn.handle = new_handle()
	conn.kind = kind
	conn.state = .Connecting
	conn.channels = DEFAULT_CHANNELS
	connections[conn.handle] = conn
	return conn
}

connect :: proc(url: string, channels: int = DEFAULT_CHANNELS) -> (Handle, string) {
	init()
	parsed, ok := parse_url(url)
	if !ok {
		return 0, fmt.aprintf("invalid url: %s", url)
	}
	kind: Conn_Kind
	switch parsed.scheme {
	case "ws":
		kind = .Ws
	case "wss":
		kind = .Wss
	case "udp":
		kind = .Udp
	case:
		return 0, fmt.aprintf("unsupported scheme \"%s\" (use ws://, wss:// or udp://)", parsed.scheme)
	}
	conn := new_connection(kind)
	conn.url = strings.clone(url)
	conn.host_name = strings.clone(parsed.host)
	conn.port = parsed.port
	conn.path = strings.clone(parsed.path)
	conn.address = strings.clone(parsed.host)
	conn.channels = clamp(channels, 1, MAX_CHANNELS)
	conn.opened = true

	switch kind {
	case .Ws, .Udp:
		start_job(conn)
	case .Wss:
		if err := wss_start(conn); err != "" {
			delete_key(&connections, conn.handle)
			destroy_connection(conn)
			return 0, err
		}
	case .Ws_Peer, .Udp_Peer:
	}
	return conn.handle, ""
}

finish_connection :: proc(conn: ^Connection, code: i32, reason: string) {
	if conn.state == .Closed do return
	conn.state = .Closed
	if conn.opened {
		if conn.server != 0 {
			push_close(conn.server, conn.handle, code, reason)
		} else {
			push_close(conn.handle, 0, code, reason)
		}
	}
	release_connection(conn)
	append(&dead_connections, conn.handle)
}

@(private = "file")
release_connection :: proc(conn: ^Connection) {
	abandon_job(conn)
	ws_destroy(&conn.ws)
	wss_destroy(conn)
	switch conn.kind {
	case .Udp:
		if conn.enet_peer != nil {
			enet.peer_reset(conn.enet_peer)
			conn.enet_peer = nil
		}
		if conn.enet_host != nil {
			enet.host_destroy(conn.enet_host)
			conn.enet_host = nil
		}
	case .Udp_Peer:
		if conn.enet_peer != nil {
			conn.enet_peer.data = nil
			enet.peer_reset(conn.enet_peer)
			conn.enet_peer = nil
		}
	case .Ws, .Wss, .Ws_Peer:
	}
	if conn.server != 0 {
		if server, ok := servers[conn.server]; ok {
			for peer, i in server.peers {
				if peer == conn.handle {
					unordered_remove(&server.peers, i)
					break
				}
			}
		}
	}
}

destroy_connection :: proc(conn: ^Connection) {
	delete(conn.url)
	delete(conn.host_name)
	delete(conn.path)
	delete(conn.address)
	delete(conn.forwarded_for)
	delete(conn.close_reason)
	free(conn)
}

flush_dead_connections :: proc() {
	for handle in dead_connections {
		if conn, ok := connections[handle]; ok {
			delete_key(&connections, handle)
			destroy_connection(conn)
		}
	}
	clear(&dead_connections)
}

poll_connections :: proc() {
	for _, conn in connections {
		if conn.state == .Closed do continue
		if conn.job != nil {
			poll_job(conn)
			if conn.state == .Closed || conn.job != nil do continue
		}
		switch conn.kind {
		case .Ws, .Ws_Peer:
			if conn.ws.has_socket do ws_poll(conn)
		case .Wss:
			wss_poll(conn)
		case .Udp:
			udp_client_poll(conn)
		case .Udp_Peer:
			udp_peer_poll(conn)
		}
	}
	flush_dead_connections()
}

send :: proc(handle: Handle, data: []u8, reliable: bool = true, channel: int = 0, text: bool = false) -> bool {
	conn, ok := connections[handle]
	if !ok || conn.state != .Open do return false
	switch conn.kind {
	case .Ws, .Ws_Peer:
		return ws_send(conn, data, text)
	case .Wss:
		return wss_send(conn, data, text)
	case .Udp, .Udp_Peer:
		return udp_send(conn, data, reliable, channel)
	}
	return false
}

close :: proc(handle: Handle, code: i32 = 1000, reason: string = "") -> bool {
	conn, ok := connections[handle]
	if !ok || conn.state == .Closed do return false
	if conn.state == .Connecting && conn.server == 0 {
		finish_connection(conn, code, reason)
		return true
	}
	switch conn.kind {
	case .Ws, .Ws_Peer:
		ws_begin_close(conn, code, reason)
	case .Wss:
		wss_begin_close(conn, code, reason)
	case .Udp, .Udp_Peer:
		udp_begin_close(conn, code, reason)
	}
	return true
}

state_name :: proc(handle: Handle) -> string {
	if conn, ok := connections[handle]; ok {
		switch conn.state {
		case .Connecting:
			return "connecting"
		case .Open:
			return "open"
		case .Closing:
			return "closing"
		case .Closed:
			return "closed"
		}
	}
	if _, ok := servers[handle]; ok do return "listening"
	return "closed"
}

kind_name :: proc(kind: Conn_Kind) -> string {
	switch kind {
	case .Ws, .Ws_Peer:
		return "ws"
	case .Wss:
		return "wss"
	case .Udp, .Udp_Peer:
		return "udp"
	}
	return ""
}

Connection_Info :: struct {
	kind:          string,
	state:         string,
	address:       string,
	forwarded_for: string,
	port:          int,
	path:          string,
	ping:          i32,
	bytes_in:      u64,
	bytes_out:     u64,
	server:        Handle,
}

info :: proc(handle: Handle) -> (result: Connection_Info, ok: bool) {
	conn := connections[handle] or_return
	result = Connection_Info {
		kind          = kind_name(conn.kind),
		state         = state_name(handle),
		address       = conn.address,
		forwarded_for = conn.forwarded_for,
		port          = conn.port,
		path          = conn.kind == .Ws_Peer ? conn.ws.path : conn.path,
		ping          = -1,
		bytes_in      = conn.bytes_in,
		bytes_out     = conn.bytes_out,
		server        = conn.server,
	}
	if conn.enet_peer != nil {
		result.ping = i32(conn.enet_peer.roundTripTime)
	}
	ok = true
	return
}

shutdown_connections :: proc() {
	for _, conn in connections {
		if conn.state == .Open {
			switch conn.kind {
			case .Ws, .Ws_Peer:
				ws_send_close(conn, 1001, "going away")
			case .Wss:
				wss_send_close(conn, 1001, "going away")
			case .Udp, .Udp_Peer:
				if conn.enet_peer != nil {
					enet.peer_disconnect_now(conn.enet_peer, 0)
					conn.enet_peer = nil
				}
			}
		}
		conn.opened = false
		finish_connection(conn, 1001, "shutdown")
	}
	flush_dead_connections()
	delete(connections)
	connections = {}
	delete(dead_connections)
	dead_connections = {}
}
