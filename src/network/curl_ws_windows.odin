#+build windows
package network

import "core:c"
import curl "vendor:curl"

curl_ws_available :: proc() -> bool {
	return true
}

curl_ws_recv :: proc(easy: ^curl.CURL, buffer: rawptr, length: c.size_t, received: ^c.size_t, meta: ^^curl.ws_frame) -> curl.code {
	return curl.ws_recv(easy, buffer, length, received, meta)
}

curl_ws_send :: proc(easy: ^curl.CURL, buffer: rawptr, length: c.size_t, sent: ^c.size_t, flags: curl.ws_flags) -> curl.code {
	return curl.ws_send(easy, buffer, length, sent, 0, flags)
}
