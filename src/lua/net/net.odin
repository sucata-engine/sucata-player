package lua_net

import "../../common"
import "../../core"
import "../../network"
import "../lua_common"
import "core:c"
import lua "../../luajit"

NET_NAMESPACE :: lua_common.LuaNamespace {
	name      = "_net",
	functions = []lua_common.LuaFunction {
		{name = "poll", func_ptr = poll},
		{name = "flush", func_ptr = flush},
		{name = "http_request", func_ptr = http_request},
		{name = "http_cancel", func_ptr = http_cancel},
		{name = "connect", func_ptr = connect},
		{name = "listen", func_ptr = listen},
		{name = "send", func_ptr = send},
		{name = "broadcast", func_ptr = broadcast},
		{name = "close", func_ptr = close},
		{name = "stop", func_ptr = stop},
		{name = "state", func_ptr = state},
		{name = "info", func_ptr = info},
		{name = "peers", func_ptr = peers},
		{name = "stats", func_ptr = stats},
	},
}

@(private = "file")
bytes_arg :: proc(L: ^lua.State, index: c.int) -> []u8 {
	if !lua.isstring(L, index) do return nil
	length: c.size_t
	ptr := lua.tolstring(L, index, &length)
	if ptr == nil do return nil
	return (cast([^]u8)ptr)[:length]
}

@(private = "file")
string_arg :: proc(L: ^lua.State, index: c.int) -> string {
	return string(bytes_arg(L, index))
}

@(private = "file")
number_arg :: proc(L: ^lua.State, index: c.int, fallback: f64) -> f64 {
	return lua.isnumber(L, index) ? f64(lua.tonumber(L, index)) : fallback
}

@(private = "file")
handle_arg :: proc(L: ^lua.State, index: c.int) -> network.Handle {
	return network.Handle(number_arg(L, index, 0))
}

@(private = "file")
bool_arg :: proc(L: ^lua.State, index: c.int, fallback: bool) -> bool {
	if lua.isnoneornil(L, index) do return fallback
	return bool(lua.toboolean(L, index))
}

@(private = "file")
push_result :: proc(L: ^lua.State, handle: network.Handle, err: string) -> c.int {
	if handle == 0 {
		lua.pushnil(L)
		lua.pushlstring(L, cstring(raw_data(err)), c.size_t(len(err)))
		delete(err)
		return 2
	}
	lua.pushinteger(L, lua.Integer(handle))
	return 1
}

@(private = "file")
set_string :: proc(L: ^lua.State, key: cstring, value: string) {
	lua.pushlstring(L, cstring(raw_data(value)), c.size_t(len(value)))
	lua.setfield(L, -2, key)
}

@(private = "file")
set_number :: proc(L: ^lua.State, key: cstring, value: f64) {
	lua.pushnumber(L, lua.Number(value))
	lua.setfield(L, -2, key)
}

poll :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	if !network.is_active() do return 0
	if !lua_common.validate_function(L, 1, "_net.poll") do return 0

	network.poll()
	events := network.take_events()
	defer network.destroy_events(&events)

	top := lua.gettop(L)
	for &event in events {
		lua.pushvalue(L, 1)
		push_event(L, &event)
		if lua.pcall(L, 8, 0, 0) != 0 {
			common.print_error("%s", lua.tostring(L, -1))
		}
		lua.settop(L, top)
	}
	return 0
}

flush :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	network.flush()
	return 0
}

@(private = "file")
EVENT_NAMES := [network.Event_Kind]cstring {
	.Response = "response",
	.Open     = "open",
	.Message  = "message",
	.Close    = "close",
}

@(private = "file")
push_event :: proc(L: ^lua.State, event: ^network.Event) {
	lua.pushstring(L, EVENT_NAMES[event.kind])
	lua.pushinteger(L, lua.Integer(event.handle))
	if event.peer != 0 {
		lua.pushinteger(L, lua.Integer(event.peer))
	} else {
		lua.pushnil(L)
	}
	lua.pushinteger(L, lua.Integer(event.status))
	if event.data != nil || event.kind == .Message || event.kind == .Response {
		lua.pushlstring(L, cstring(raw_data(event.data)), c.size_t(len(event.data)))
	} else {
		lua.pushnil(L)
	}
	lua.pushboolean(L, b32(event.text))
	if event.message != "" {
		lua.pushlstring(L, cstring(raw_data(event.message)), c.size_t(len(event.message)))
	} else {
		lua.pushnil(L)
	}
	if event.kind == .Response {
		lua.createtable(L, 0, c.int(len(event.headers)))
		for header in event.headers {
			lua.pushlstring(L, cstring(raw_data(header.name)), c.size_t(len(header.name)))
			lua.pushlstring(L, cstring(raw_data(header.value)), c.size_t(len(header.value)))
			lua.settable(L, -3)
		}
	} else {
		lua.pushnil(L)
	}
}

http_request :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	if !lua_common.validate_string(L, 1, "http.request") do return 0
	if !lua_common.validate_string(L, 2, "http.request") do return 0
	method := string_arg(L, 1)
	url := string_arg(L, 2)
	body := bytes_arg(L, 3)

	headers := make([dynamic]network.Header, context.temp_allocator)
	if lua.istable(L, 4) {
		lua.pushnil(L)
		for lua.next(L, 4) != 0 {
			if lua.type(L, -2) == .STRING && lua.isstring(L, -1) {
				append(&headers, network.Header{name = string_arg(L, -2), value = string_arg(L, -1)})
			}
			lua.pop(L, 1)
		}
	}
	timeout := number_arg(L, 5, 0)
	download := string_arg(L, 6)

	core.add_shutdown_hook(network.shutdown)
	handle, err := network.http_request(method, url, body, headers[:], timeout, download)
	return push_result(L, handle, err)
}

http_cancel :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	lua.pushboolean(L, b32(network.http_cancel(handle_arg(L, 1))))
	return 1
}

connect :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	if !lua_common.validate_string(L, 1, "net.connect") do return 0
	core.add_shutdown_hook(network.shutdown)
	handle, err := network.connect(string_arg(L, 1), int(number_arg(L, 2, network.DEFAULT_CHANNELS)))
	return push_result(L, handle, err)
}

listen :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	if !lua_common.validate_string(L, 1, "net.listen") do return 0
	if !lua_common.validate_number(L, 2, "net.listen") do return 0
	core.add_shutdown_hook(network.shutdown)
	handle, err := network.listen(string_arg(L, 1), int(number_arg(L, 2, 0)), int(number_arg(L, 3, network.DEFAULT_CHANNELS)))
	return push_result(L, handle, err)
}

send :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	if !lua.isstring(L, 2) {
		lua.pushboolean(L, false)
		return 1
	}
	ok := network.send(handle_arg(L, 1), bytes_arg(L, 2), bool_arg(L, 3, true), int(number_arg(L, 4, 0)), bool_arg(L, 5, false))
	lua.pushboolean(L, b32(ok))
	return 1
}

broadcast :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	if !lua.isstring(L, 2) {
		lua.pushinteger(L, 0)
		return 1
	}
	count := network.broadcast(handle_arg(L, 1), bytes_arg(L, 2), bool_arg(L, 3, true), int(number_arg(L, 4, 0)), bool_arg(L, 5, false), handle_arg(L, 6))
	lua.pushinteger(L, lua.Integer(count))
	return 1
}

close :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	reason := string_arg(L, 2)
	code := i32(number_arg(L, 3, 1000))
	lua.pushboolean(L, b32(network.close(handle_arg(L, 1), code, reason)))
	return 1
}

stop :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	reason := lua.isstring(L, 2) ? string_arg(L, 2) : "server stopped"
	lua.pushboolean(L, b32(network.stop(handle_arg(L, 1), reason)))
	return 1
}

state :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	name := network.state_name(handle_arg(L, 1))
	lua.pushlstring(L, cstring(raw_data(name)), c.size_t(len(name)))
	return 1
}

info :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	result, ok := network.info(handle_arg(L, 1))
	if !ok {
		lua.pushnil(L)
		return 1
	}
	lua.createtable(L, 0, 10)
	set_string(L, "kind", result.kind)
	set_string(L, "state", result.state)
	set_string(L, "address", result.address)
	if result.forwarded_for != "" do set_string(L, "forwarded_for", result.forwarded_for)
	set_number(L, "port", f64(result.port))
	if result.path != "" do set_string(L, "path", result.path)
	if result.ping >= 0 do set_number(L, "ping", f64(result.ping))
	set_number(L, "bytes_in", f64(result.bytes_in))
	set_number(L, "bytes_out", f64(result.bytes_out))
	if result.server != 0 do set_number(L, "server", f64(result.server))
	return 1
}

peers :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	list := network.peers(handle_arg(L, 1), context.temp_allocator)
	lua.createtable(L, c.int(len(list)), 0)
	for peer, i in list {
		lua.pushinteger(L, lua.Integer(peer))
		lua.rawseti(L, -2, c.int(i + 1))
	}
	return 1
}

stats :: proc "c" (L: ^lua.State) -> c.int {
	context = core.DEFAULT_CONTEXT
	network.update_stats()
	s := network.stats
	lua.createtable(L, 0, 5)
	set_number(L, "bytes_in", f64(s.bytes_in))
	set_number(L, "bytes_out", f64(s.bytes_out))
	set_number(L, "pending_requests", f64(s.pending_requests))
	set_number(L, "connections", f64(s.connections))
	set_number(L, "servers", f64(s.servers))
	return 1
}
