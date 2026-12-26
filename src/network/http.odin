package network

import "core:c"
import "core:fmt"
import "core:os"
import "core:strings"
import curl "vendor:curl"

Http_Request :: struct {
	handle:           Handle,
	easy:             ^curl.CURL,
	header_list:      ^curl.slist,
	url:              cstring,
	method:           cstring,
	body:             []u8,
	response:         [dynamic]u8,
	response_headers: [dynamic]Header,
	download_path:    string,
	connect_only:     bool,
	connection:       Handle,
}

http_requests: map[Handle]^Http_Request
curl_multi: ^curl.CURLM
easy_owner: map[^curl.CURL]Handle

@(private = "file")
write_callback :: proc "c" (buffer: [^]byte, size: c.size_t, nitems: c.size_t, userdata: rawptr) -> c.size_t {
	context = network_context
	request := cast(^Http_Request)userdata
	total := int(size * nitems)
	if len(request.response) + total > max(settings.max_message_size, 64 << 20) && request.download_path == "" {
		return 0
	}
	append(&request.response, ..buffer[:total])
	stats.bytes_in += u64(total)
	return c.size_t(total)
}

@(private = "file")
header_callback :: proc "c" (buffer: [^]byte, size: c.size_t, nitems: c.size_t, userdata: rawptr) -> c.size_t {
	context = network_context
	request := cast(^Http_Request)userdata
	total := int(size * nitems)
	line := strings.trim_space(string(buffer[:total]))
	if strings.has_prefix(line, "HTTP/") {
		clear_headers(&request.response_headers)
		return c.size_t(total)
	}
	colon := strings.index_byte(line, ':')
	if colon > 0 {
		append(
			&request.response_headers,
			Header {
				name = strings.to_lower(strings.trim_space(line[:colon])),
				value = strings.clone(strings.trim_space(line[colon + 1:])),
			},
		)
	}
	return c.size_t(total)
}

@(private = "file")
clear_headers :: proc(headers: ^[dynamic]Header) {
	for header in headers {
		delete(header.name)
		delete(header.value)
	}
	clear(headers)
}

ensure_multi :: proc() -> bool {
	if curl_multi != nil do return true
	if !ensure_curl() do return false
	curl_multi = curl.multi_init()
	return curl_multi != nil
}

http_request :: proc(method: string, url: string, body: []u8, headers: []Header, timeout: f64, download_path: string = "") -> (Handle, string) {
	init()
	if !ensure_multi() {
		return 0, strings.clone("could not initialize libcurl")
	}
	easy := curl.easy_init()
	if easy == nil {
		return 0, strings.clone("could not create HTTP request")
	}

	request := new(Http_Request)
	request.handle = new_handle()
	request.easy = easy
	request.url = strings.clone_to_cstring(url)
	request.method = strings.clone_to_cstring(strings.to_upper(method, context.temp_allocator))
	request.download_path = strings.clone(download_path)
	if len(body) > 0 {
		request.body = make([]u8, len(body))
		copy(request.body, body)
	}

	user_agent := strings.clone_to_cstring(settings.user_agent, context.temp_allocator)
	curl.easy_setopt(easy, .URL, request.url)
	curl.easy_setopt(easy, .USERAGENT, user_agent)
	curl.easy_setopt(easy, .NOSIGNAL, c.long(1))
	curl.easy_setopt(easy, .FOLLOWLOCATION, c.long(1))
	curl.easy_setopt(easy, .MAXREDIRS, c.long(10))
	curl.easy_setopt(easy, .ACCEPT_ENCODING, cstring(""))
	effective_timeout := timeout > 0 ? timeout : settings.http_timeout
	if effective_timeout > 0 {
		curl.easy_setopt(easy, .TIMEOUT_MS, c.long(effective_timeout * 1000))
	}
	curl.easy_setopt(easy, .WRITEFUNCTION, write_callback)
	curl.easy_setopt(easy, .WRITEDATA, rawptr(request))
	curl.easy_setopt(easy, .HEADERFUNCTION, header_callback)
	curl.easy_setopt(easy, .HEADERDATA, rawptr(request))

	switch string(request.method) {
	case "GET":
	case "HEAD":
		curl.easy_setopt(easy, .NOBODY, c.long(1))
	case:
		curl.easy_setopt(easy, .CUSTOMREQUEST, request.method)
	}
	if request.body != nil || string(request.method) == "POST" {
		curl.easy_setopt(easy, .POSTFIELDSIZE_LARGE, curl.off_t(len(request.body)))
		if request.body != nil {
			curl.easy_setopt(easy, .POSTFIELDS, rawptr(raw_data(request.body)))
		} else {
			curl.easy_setopt(easy, .POSTFIELDS, cstring(""))
		}
		if string(request.method) != "POST" {
			curl.easy_setopt(easy, .CUSTOMREQUEST, request.method)
		}
	}
	for header in headers {
		line := strings.clone_to_cstring(fmt.tprintf("%s: %s", header.name, header.value), context.temp_allocator)
		request.header_list = curl.slist_append(request.header_list, line)
	}
	if request.header_list != nil {
		curl.easy_setopt(easy, .HTTPHEADER, request.header_list)
	}

	if curl.multi_add_handle(curl_multi, easy) != .OK {
		destroy_request(request)
		return 0, strings.clone("could not start HTTP request")
	}
	http_requests[request.handle] = request
	easy_owner[easy] = request.handle
	return request.handle, ""
}

@(private = "file")
destroy_request :: proc(request: ^Http_Request) {
	if request.easy != nil {
		delete_key(&easy_owner, request.easy)
		curl.easy_cleanup(request.easy)
	}
	if request.header_list != nil do curl.slist_free_all(request.header_list)
	delete(request.url)
	delete(request.method)
	delete(request.body)
	delete(request.response)
	clear_headers(&request.response_headers)
	delete(request.response_headers)
	delete(request.download_path)
	free(request)
}

http_cancel :: proc(handle: Handle) -> bool {
	request, ok := http_requests[handle]
	if !ok do return false
	curl.multi_remove_handle(curl_multi, request.easy)
	delete_key(&http_requests, handle)
	destroy_request(request)
	return true
}

@(private = "file")
complete_request :: proc(request: ^Http_Request, result: curl.code) {
	status: c.long
	curl.easy_getinfo(request.easy, .RESPONSE_CODE, &status)
	event := Event {
		kind   = .Response,
		handle = request.handle,
		status = i32(status),
	}
	if result != .E_OK {
		event.message = strings.clone_from_cstring(curl.easy_strerror(result))
	} else if request.download_path != "" {
		if status >= 200 && status < 300 {
			if write_err := os.write_entire_file(request.download_path, request.response[:]); write_err != nil {
				event.message = fmt.aprintf("could not write %s (%v)", request.download_path, write_err)
			}
		}
	} else {
		event.data = make([]u8, len(request.response))
		copy(event.data, request.response[:])
	}
	headers := make([]Header, len(request.response_headers))
	copy(headers, request.response_headers[:])
	clear(&request.response_headers)
	event.headers = headers
	push_event(event)
}

poll_http :: proc() {
	if curl_multi == nil do return
	running: c.int
	curl.multi_perform(curl_multi, &running)
	for {
		remaining: c.int
		msg := curl.multi_info_read(curl_multi, &remaining)
		if msg == nil do break
		if msg.msg != .DONE do continue
		easy := msg.easy_handle
		result := msg.data.result
		owner, known := easy_owner[easy]
		if !known do continue
		if request, ok := http_requests[owner]; ok {
			curl.multi_remove_handle(curl_multi, easy)
			delete_key(&http_requests, owner)
			complete_request(request, result)
			destroy_request(request)
		} else if conn, found := connections[owner]; found {
			curl.multi_remove_handle(curl_multi, easy)
			wss_connected(conn, result)
		}
	}
}

shutdown_http :: proc() {
	for _, request in http_requests {
		curl.multi_remove_handle(curl_multi, request.easy)
		destroy_request(request)
	}
	delete(http_requests)
	http_requests = {}
	delete(easy_owner)
	easy_owner = {}
	if curl_multi != nil {
		curl.multi_cleanup(curl_multi)
		curl_multi = nil
	}
}
