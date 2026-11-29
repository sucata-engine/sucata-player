package core

import "../common"
import "../filesystem"
import "../graphics"
import audio "./audio"
import "core:path/filepath"
import "core:strings"
import lua "../luajit"

HOT_RELOAD_INTERVAL :: 0.25

hot_reload_elapsed: f64 = 0

poll_hot_reload :: proc() {
	if filesystem.filesystem.is_bundle || LUA_GLOBAL_STATE == nil {
		return
	}

	hot_reload_elapsed += delta_time
	if hot_reload_elapsed < HOT_RELOAD_INTERVAL {
		return
	}
	hot_reload_elapsed = 0

	changed := make([dynamic]string, context.temp_allocator)
	filesystem.poll_watched(&changed)

	for path in changed {
		reload_file(path)
	}
}

@(private = "file")
reload_file :: proc(path: string) {
	ext := strings.to_lower(filepath.ext(path), context.temp_allocator)

	switch ext {
	case ".png", ".jpg", ".jpeg", ".bmp", ".tga":
		graphics.reload_image(path)
	case ".wav", ".mp3", ".ogg", ".flac":
		audio.forget_clip(path)
		filesystem.forget_asset(path)
	case ".schd":
		filesystem.release_asset(path)
		if shader_path, ok := graphics.shader_path_from_build(path); ok {
			if !graphics.reload_shader(shader_path) {
				common.print_warning("[hot reload] failed to reload shader %s, keeping the old one", shader_path)
			}
		}
	case:
		filesystem.release_asset(path)
	}

	common.print_info("[hot reload] %s", path)
	notify_lua_reload(path)
}

@(private = "file")
notify_lua_reload :: proc(path: string) {
	L := LUA_GLOBAL_STATE
	top := lua.gettop(L)
	defer lua.settop(L, top)

	msgh := push_error_handler(L)

	lua.getglobal(L, "sucata")
	lua.getfield(L, -1, "_reload")
	if !lua.isfunction(L, -1) {
		return
	}

	path_cstr := strings.clone_to_cstring(path, context.temp_allocator)
	lua.pushstring(L, path_cstr)

	if lua.pcall(L, 1, 0, msgh) != 0 {
		common.print_error("[hot reload] %s", lua.tostring(L, -1))
	}
}

