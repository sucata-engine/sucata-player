package network

import "base:runtime"
import "core:strings"
import "core:time"

Handle :: u32

Event_Kind :: enum u8 {
	Response,
	Open,
	Message,
	Close,
}

Header :: struct {
	name:  string,
	value: string,
}

Event :: struct {
	kind:    Event_Kind,
	handle:  Handle,
	peer:    Handle,
	status:  i32,
	data:    []u8,
	text:    bool,
	message: string,
	headers: []Header,
}

Settings :: struct {
	http_timeout:     f64,
	max_message_size: int,
	max_peers:        int,
	user_agent:       string,
}

Stats :: struct {
	bytes_in:         u64,
	bytes_out:        u64,
	pending_requests: int,
	connections:      int,
	servers:          int,
}

DEFAULT_SETTINGS :: Settings {
	http_timeout     = 30,
	max_message_size = 1 << 20,
	max_peers        = 64,
	user_agent       = "Sucata",
}

settings: Settings = DEFAULT_SETTINGS
stats: Stats

network_context: runtime.Context
initialized: bool
next_handle: Handle = 1
events: [dynamic]Event

init :: proc() {
	if initialized do return
	network_context = context
	initialized = true
	platform_init()
}

new_handle :: proc() -> Handle {
	h := next_handle
	next_handle += 1
	if next_handle == 0 do next_handle = 1
	return h
}

now_seconds :: proc() -> f64 {
	return time.duration_seconds(time.tick_diff(start_tick, time.tick_now()))
}

@(private)
start_tick: time.Tick = time.tick_now()

push_event :: proc(event: Event) {
	append(&events, event)
}

push_close :: proc(handle, peer: Handle, code: i32, reason: string) {
	push_event(Event{kind = .Close, handle = handle, peer = peer, status = code, message = strings.clone(reason)})
}

push_message :: proc(handle, peer: Handle, data: []u8, text: bool) {
	push_event(Event{kind = .Message, handle = handle, peer = peer, data = data, text = text})
}

push_open :: proc(handle, peer: Handle) {
	push_event(Event{kind = .Open, handle = handle, peer = peer})
}

take_events :: proc() -> [dynamic]Event {
	out := events
	events = {}
	return out
}

destroy_events :: proc(list: ^[dynamic]Event) {
	for &event in list {
		destroy_event(&event)
	}
	delete(list^)
	list^ = {}
}

destroy_event :: proc(event: ^Event) {
	delete(event.data)
	delete(event.message)
	for header in event.headers {
		delete(header.name)
		delete(header.value)
	}
	delete(event.headers)
	event^ = {}
}

is_active :: proc() -> bool {
	return initialized && (len(events) > 0 || len(http_requests) > 0 || len(connections) > 0 || len(servers) > 0)
}

poll :: proc() {
	if !initialized do return
	poll_http()
	poll_connections()
	poll_servers()
	update_stats()
}

flush :: proc() {
	if !initialized do return
	udp_flush()
}

update_stats :: proc() {
	stats.pending_requests = len(http_requests)
	stats.connections = len(connections)
	stats.servers = len(servers)
}

shutdown :: proc() {
	if !initialized do return
	flush()
	shutdown_servers()
	shutdown_connections()
	shutdown_http()
	destroy_events(&events)
	platform_shutdown()
	initialized = false
}
