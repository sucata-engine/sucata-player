#+build !windows
package network

import "core:c"
import curl "vendor:curl"

when ODIN_OS == .Darwin {
	foreign import libdl "system:System"
	RTLD_DEFAULT :: ~uintptr(1)
} else {
	foreign import libdl "system:dl"
	RTLD_DEFAULT :: uintptr(0)
}

@(default_calling_convention = "c")
foreign libdl {
	dlsym :: proc(handle: uintptr, name: cstring) -> rawptr ---
}

@(private = "file")
ws_recv_symbol: proc "c" (easy: ^curl.CURL, buffer: rawptr, length: c.size_t, received: ^c.size_t, meta: ^^curl.ws_frame) -> curl.code

@(private = "file")
ws_send_symbol: proc "c" (easy: ^curl.CURL, buffer: rawptr, length: c.size_t, sent: ^c.size_t, fragment: curl.off_t, flags: curl.ws_flags) -> curl.code

curl_ws_available :: proc() -> bool {
	if ws_recv_symbol == nil || ws_send_symbol == nil {
		ws_recv_symbol = auto_cast dlsym(RTLD_DEFAULT, "curl_ws_recv")
		ws_send_symbol = auto_cast dlsym(RTLD_DEFAULT, "curl_ws_send")
	}
	return ws_recv_symbol != nil && ws_send_symbol != nil
}

curl_ws_recv :: proc(easy: ^curl.CURL, buffer: rawptr, length: c.size_t, received: ^c.size_t, meta: ^^curl.ws_frame) -> curl.code {
	return ws_recv_symbol(easy, buffer, length, received, meta)
}

curl_ws_send :: proc(easy: ^curl.CURL, buffer: rawptr, length: c.size_t, sent: ^c.size_t, flags: curl.ws_flags) -> curl.code {
	return ws_send_symbol(easy, buffer, length, sent, 0, flags)
}
