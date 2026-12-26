package network

import enet "../enet"
import curl "vendor:curl"

enet_ready: bool
curl_ready: bool

platform_init :: proc() {
	ignore_broken_pipe()
}

ensure_enet :: proc() -> bool {
	if enet_ready do return true
	if enet.initialize() != 0 do return false
	enet_ready = true
	return true
}

ensure_curl :: proc() -> bool {
	if curl_ready do return true
	if curl.global_init(curl.GLOBAL_DEFAULT) != .E_OK do return false
	curl_ready = true
	return true
}

platform_shutdown :: proc() {
	if enet_ready {
		enet.deinitialize()
		enet_ready = false
	}
	if curl_ready {
		curl.global_cleanup()
		curl_ready = false
	}
}
