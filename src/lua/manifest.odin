package lua

import "../common"
import "../core"
import "../filesystem"
import "../graphics"
import "../network"
import "core:c"
import "core:fmt"
import "core:path/filepath"
import "core:strings"
import lua "../luajit"

MANIFEST_PATH :: "src://manifest.lua"

apply_manifest :: proc(L: ^lua.State) {
	data, found := filesystem.get_asset(MANIFEST_PATH)
	if !found || len(data) == 0 {
		return
	}
	defer filesystem.release_asset(MANIFEST_PATH)

	top := lua.gettop(L)
	defer lua.settop(L, top)

	if lua.L_loadbuffer(L, raw_data(data), c.size_t(len(data)), "@manifest.lua") != .OK {
		report_lua_error(L, "Failed to load manifest.lua")
		return
	}

	lua.newtable(L)
	lua.setfenv(L, -2)

	if lua.pcall(L, 0, 1, 0) != 0 {
		report_lua_error(L, "Failed to run manifest.lua")
		return
	}

	if !lua.istable(L, -1) {
		common.print_warning("manifest.lua must return a table")
		return
	}
	manifest := lua.gettop(L)

	read_native_libs(L, manifest)
	read_graphics(L, manifest)
	read_network(L, manifest)
	read_server(L, manifest)

	if headless, ok := manifest_flag(L, manifest, "headless"); ok && headless != 0 {
		core.is_headless = true
	}

	if icon, ok := manifest_string(L, manifest, "icon"); ok {
		core.windowConfig.icon = icon
	}

	name, has_name := manifest_string(L, manifest, "name")
	defer if has_name do delete(name)

	lua.getfield(L, manifest, "window")
	if !lua.istable(L, -1) {
		if has_name {
			core.set_window_title(name)
		}
		return
	}
	window := lua.gettop(L)

	if title, ok := manifest_string(L, window, "title"); ok {
		core.set_window_title(title)
		delete(title)
	} else if has_name {
		core.set_window_title(name)
	}

	width, has_width := manifest_number(L, window, "width")
	height, has_height := manifest_number(L, window, "height")
	if has_width || has_height {
		core.set_window_size(
			has_width ? i32(width) : core.windowConfig.width,
			has_height ? i32(height) : core.windowConfig.height,
		)
	}

	if vsync, ok := manifest_flag(L, window, "vsync"); ok {
		core.set_window_vsync(vsync)
	}
	if max_fps, ok := manifest_number(L, window, "max_fps"); ok {
		core.set_window_max_fps(i32(max_fps))
	}
	read_background_fps(L, window)
	if keep_aspect, ok := manifest_flag(L, window, "keep_aspect"); ok {
		core.windowConfig.keep_aspect = keep_aspect
	}
	if fullscreen, ok := manifest_flag(L, window, "fullscreen"); ok {
		core.windowConfig.fullscreen = fullscreen != 0
	}
	if high_dpi, ok := manifest_flag(L, window, "high_dpi"); ok {
		core.windowConfig.high_dpi = high_dpi != 0
	}
	if mouse_visible, ok := manifest_flag(L, window, "mouse_visible"); ok {
		core.windowConfig.visible_mouse = mouse_visible != 0
	}
	if mouse_lock, ok := manifest_flag(L, window, "mouse_lock"); ok {
		core.windowConfig.lock_mouse = mouse_lock != 0
	}
	if _, ok := manifest_flag(L, window, "show_debug_info"); ok {
		common.print_warning("manifest.lua: window.show_debug_info was removed, press F1 in sucata run to open the DevTools")
	}
}

@(private = "file")
read_background_fps :: proc(L: ^lua.State, window: c.int) {
	lua.getfield(L, window, "background_fps")
	defer lua.pop(L, 1)
	#partial switch lua.type(L, -1) {
	case .NIL:
	case .BOOLEAN:
		core.windowConfig.background_fps = lua.toboolean(L, -1) ? core.DEFAULT_BACKGROUND_FPS : 0
	case .NUMBER:
		value := lua.tonumber(L, -1)
		if value >= 0 {
			core.windowConfig.background_fps = i32(value)
		} else {
			common.print_warning("manifest.lua: window.background_fps must be 0 or more")
		}
	case:
		common.print_warning("manifest.lua: window.background_fps must be a number or a boolean")
	}
}

@(private = "file")
read_network :: proc(L: ^lua.State, manifest: c.int) {
	lua.getfield(L, manifest, "network")
	defer lua.pop(L, 1)
	if !lua.istable(L, -1) {
		return
	}
	network_table := lua.gettop(L)

	if value, ok := manifest_number(L, network_table, "http_timeout"); ok {
		if value >= 0 {
			network.settings.http_timeout = value
		} else {
			common.print_warning("manifest.lua: network.http_timeout must be 0 or more")
		}
	}
	if value, ok := manifest_number(L, network_table, "max_message_size"); ok {
		if value >= 1 {
			network.settings.max_message_size = int(value)
		} else {
			common.print_warning("manifest.lua: network.max_message_size must be at least 1")
		}
	}
	if value, ok := manifest_number(L, network_table, "max_peers"); ok {
		if value >= 1 {
			network.settings.max_peers = int(value)
		} else {
			common.print_warning("manifest.lua: network.max_peers must be at least 1")
		}
	}
	if value, ok := manifest_string(L, network_table, "user_agent"); ok {
		network.settings.user_agent = value
	}
}

@(private = "file")
read_server :: proc(L: ^lua.State, manifest: c.int) {
	lua.getfield(L, manifest, "server")
	defer lua.pop(L, 1)
	if !lua.istable(L, -1) {
		return
	}
	if value, ok := manifest_number(L, lua.gettop(L), "tick_rate"); ok {
		if value >= 1 && value <= 1000 {
			core.headless_tick_rate = i32(value)
		} else {
			common.print_warning("manifest.lua: server.tick_rate must be between 1 and 1000, using %d", core.DEFAULT_HEADLESS_TICK_RATE)
		}
	}
}

@(private = "file")
read_graphics :: proc(L: ^lua.State, manifest: c.int) {
	lua.getfield(L, manifest, "graphics")
	defer lua.pop(L, 1)
	if !lua.istable(L, -1) {
		return
	}
	graphics_table := lua.gettop(L)

	if value, ok := manifest_number(L, graphics_table, "image_pool_size"); ok {
		if value >= 1 {
			core.graphicsConfig.image_pool_size = i32(value)
		} else {
			common.print_warning("manifest.lua: graphics.image_pool_size must be at least 1, using %d", core.DEFAULT_IMAGE_POOL_SIZE)
		}
	}
	if filter, ok := manifest_string(L, graphics_table, "filter"); ok {
		switch filter {
		case "linear":
			graphics.texture_filter_linear = true
		case "nearest":
			graphics.texture_filter_linear = false
		case:
			common.print_warning("manifest.lua: graphics.filter must be \"linear\" or \"nearest\", got \"%s\"", filter)
		}
		delete(filter)
	}
	if mipmaps, ok := manifest_flag(L, graphics_table, "mipmaps"); ok {
		graphics.texture_mipmaps = mipmaps != 0
	}
	if value, ok := manifest_number(L, graphics_table, "view_pool_size"); ok {
		if value >= 1 {
			core.graphicsConfig.view_pool_size = i32(value)
		} else {
			common.print_warning("manifest.lua: graphics.view_pool_size must be at least 1, using %d", core.DEFAULT_VIEW_POOL_SIZE)
		}
	}
}

when ODIN_OS == .Windows {
	NATIVE_TARGET :: "windows"
} else when ODIN_OS == .Darwin {
	NATIVE_TARGET :: "macos"
} else when ODIN_ARCH == .arm64 {
	NATIVE_TARGET :: "linux_arm64"
} else {
	NATIVE_TARGET :: "linux"
}

native_libs: map[string]string

@(private = "file")
read_native_libs :: proc(L: ^lua.State, manifest: c.int) {
	unload_native_libs()

	lua.getfield(L, manifest, "native")
	defer lua.pop(L, 1)
	if !lua.istable(L, -1) {
		return
	}

	lua.pushnil(L)
	for lua.next(L, -2) != 0 {
		defer lua.pop(L, 1)
		if lua.type(L, -2) != .STRING {
			continue
		}
		name := string(lua.tostring(L, -2))

		#partial switch lua.type(L, -1) {
		case .STRING:
			native_libs[strings.clone(name)] = strings.clone(string(lua.tostring(L, -1)))
		case .TABLE:
			lua.getfield(L, -1, NATIVE_TARGET)
			#partial switch lua.type(L, -1) {
			case .STRING:
				native_libs[strings.clone(name)] = strings.clone(string(lua.tostring(L, -1)))
			case .TABLE:
				lua.rawgeti(L, -1, 1)
				if lua.type(L, -1) == .STRING {
					native_libs[strings.clone(name)] = strings.clone(string(lua.tostring(L, -1)))
				}
				lua.pop(L, 1)
			}
			lua.pop(L, 1)
		}
	}
}

unload_native_libs :: proc() {
	for name, path in native_libs {
		delete(name)
		delete(path)
	}
	clear(&native_libs)
}

native_library_path :: proc(name: string) -> (path: string, ok: bool) {
	source, found := native_libs[name]
	if !found {
		return "", false
	}
	if filesystem.filesystem.is_bundle {
		return fmt.tprintf("%s/%s", filesystem.filesystem.build, filepath.base(source)), true
	}
	return filesystem.get_path(source), true
}

@(private = "file")
manifest_string :: proc(L: ^lua.State, idx: c.int, key: cstring) -> (string, bool) {
	lua.getfield(L, idx, key)
	defer lua.pop(L, 1)
	if lua.type(L, -1) != .STRING {
		return "", false
	}
	return strings.clone(string(lua.tostring(L, -1))), true
}

@(private = "file")
manifest_number :: proc(L: ^lua.State, idx: c.int, key: cstring) -> (f64, bool) {
	lua.getfield(L, idx, key)
	defer lua.pop(L, 1)
	if lua.type(L, -1) != .NUMBER {
		return 0, false
	}
	return f64(lua.tonumber(L, -1)), true
}

@(private = "file")
manifest_flag :: proc(L: ^lua.State, idx: c.int, key: cstring) -> (i32, bool) {
	lua.getfield(L, idx, key)
	defer lua.pop(L, 1)
	#partial switch lua.type(L, -1) {
	case .BOOLEAN:
		return lua.toboolean(L, -1) ? 1 : 0, true
	case .NUMBER:
		return i32(lua.tonumber(L, -1)), true
	}
	return 0, false
}
