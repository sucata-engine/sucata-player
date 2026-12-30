package core

import common "../common"
import graphics "../graphics"
import "core:strings"
import sapp "shared:sokol/app"

DEFAULT_BACKGROUND_FPS :: 15

windowConfig := common.WindowConfig {
	width           = 800,
	height          = 600,
	vsync           = 1,
	max_fps         = 60,
	background_fps  = DEFAULT_BACKGROUND_FPS,
	fullscreen      = false,
	title           = "Sucata",
	lock_mouse      = false,
	visible_mouse   = true,
	keep_aspect     = 0,
	icon            = "",
	high_dpi        = true,
}

Graphics_Config :: struct {
	image_pool_size: i32,
	view_pool_size:  i32,
}

DEFAULT_IMAGE_POOL_SIZE :: 1024
DEFAULT_VIEW_POOL_SIZE :: 2048

graphicsConfig := Graphics_Config {
	image_pool_size = DEFAULT_IMAGE_POOL_SIZE,
	view_pool_size  = DEFAULT_VIEW_POOL_SIZE,
}

set_mouse_lock :: proc(mouse_lock: b32) {
	windowConfig.lock_mouse = bool(mouse_lock)

	if sapp.isvalid() {
		sapp.lock_mouse(windowConfig.lock_mouse)
	}
}

set_mouse_visible :: proc(mouse_visible: b32) {
	windowConfig.visible_mouse = bool(mouse_visible)

	if sapp.isvalid() {
		sapp.show_mouse(windowConfig.visible_mouse)
	}
}

set_window_title :: proc(title: string) {
	windowConfig.title = strings.clone(title)

	title_cstring := strings.clone_to_cstring(title)
	defer delete(title_cstring)

	if sapp.isvalid() {
		sapp.set_window_title(title_cstring)
	}
}

set_window_vsync :: proc(vsync: i32) {
	windowConfig.vsync = vsync
}

set_window_max_fps :: proc(max_fps: i32) {
	windowConfig.max_fps = max_fps
}

set_window_size :: proc(width: i32, height: i32) {
	windowConfig.width = width
	windowConfig.height = height
	graphics.set_game_dimensions(width, height)
}

set_window_fullscreen :: proc(fullscreen: b32) {
	if windowConfig.fullscreen == bool(fullscreen) {
		return
	}
	windowConfig.fullscreen = bool(fullscreen)

	if sapp.isvalid() {
		sapp.toggle_fullscreen()
	}
}
