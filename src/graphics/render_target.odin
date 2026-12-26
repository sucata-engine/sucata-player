package graphics

import "../common"
import "core:fmt"
import "core:strings"
import sg "shared:sokol/gfx"

TARGET_PREFIX :: "@target/"
MAIN_TARGET_ORDER :: max(int)

Render_Target :: struct {
	id:           u32,
	path:         string,
	width:        i32,
	height:       i32,
	clear:        bool,
	clear_color:  sg.Color,
	surface:      Offscreen,
	created:      bool,
	order:        int,
	camera:       Camera,
	camera_ready: bool,
}

render_targets: map[u32]^Render_Target
target_ids: map[string]u32
used_targets: [dynamic]u32
destroyed_targets: [dynamic]u32
queue_target: u32
last_target_id: u32
self_sample_warned: bool

create_render_target :: proc(width, height: i32, clear: bool, clear_color: sg.Color) -> string {
	last_target_id += 1
	target := new(Render_Target)
	target^ = Render_Target {
		id          = last_target_id,
		path        = fmt.aprintf("%s%d", TARGET_PREFIX, last_target_id),
		width       = width,
		height      = height,
		clear       = clear,
		clear_color = clear_color,
		order       = -1,
	}
	render_targets[target.id] = target
	target_ids[target.path] = target.id
	return target.path
}

is_target_path :: #force_inline proc(path: string) -> bool {
	return strings.has_prefix(path, TARGET_PREFIX)
}

find_target :: proc(path: string) -> (u32, bool) {
	id, ok := target_ids[path]
	return id, ok
}

ensure_target :: proc(target: ^Render_Target) {
	if target.created {
		return
	}
	target.surface = create_offscreen(target.width, target.height)
	target.created = true
	images_loaded[strings.clone(target.path)] = Image {
		width     = target.width,
		height    = target.height,
		view      = target.surface.color_tex_view,
		hot       = true,
		gpu_bytes = int(target.width) * int(target.height) * 8,
		target    = target.id,
	}
	begin_surface_pass(&target.surface, true, target.clear_color)
	sg.end_pass()
}

load_target_image :: proc(path: string) -> Image {
	id, ok := find_target(path)
	if !ok {
		return images_loaded[DEFAULT_IMAGE_KEY]
	}
	ensure_target(render_targets[id])
	return images_loaded[path]
}

use_target :: proc(id: u32) {
	target, ok := render_targets[id]
	if !ok || target.order >= 0 {
		return
	}
	ensure_target(target)
	target.order = len(used_targets)
	append(&used_targets, id)
}

capture_target_camera :: #force_inline proc(id: u32) {
	target, ok := render_targets[id]
	if ok && !target.camera_ready {
		target.camera = camera
		target.camera_ready = true
	}
}

target_order :: #force_inline proc(id: u32) -> int {
	if id == 0 {
		return MAIN_TARGET_ORDER
	}
	target, ok := render_targets[id]
	return ok ? target.order : -1
}

destroy_render_target :: proc(id: u32) {
	if id in render_targets {
		append(&destroyed_targets, id)
	}
}

begin_target_frame :: proc() {
	for id in used_targets {
		if target, ok := render_targets[id]; ok {
			target.order = -1
			target.camera_ready = false
		}
	}
	clear(&used_targets)
	queue_target = 0

	for id in destroyed_targets {
		if target, ok := render_targets[id]; ok {
			free_target(target)
			delete_key(&render_targets, id)
		}
	}
	clear(&destroyed_targets)
}

begin_surface_pass :: proc(surface: ^Offscreen, clear: bool, color: sg.Color) {
	action := sg.Pass_Action{}
	action.colors[0] = {
		load_action = clear ? .CLEAR : .LOAD,
		clear_value = color,
	}
	sg.begin_pass(
		{
			action = action,
			attachments = {
				colors = {0 = surface.color_att_view},
				depth_stencil = surface.depth_att_view,
			},
		},
	)
}

target_mvp :: proc(target: ^Render_Target, fixed: bool) -> matrix[4, 4]f32 {
	flip := !sg.query_features().origin_top_left
	view := target.camera_ready ? target.camera : camera
	if fixed {
		view = DEFAULT_CAMERA
	}
	return camera_matrix(view, f32(target.width), f32(target.height), flip)
}

warn_self_sample :: proc() {
	if !self_sample_warned {
		self_sample_warned = true
		common.print_warning("A render target can't be drawn into itself, use a second target")
	}
}

@(private = "file")
free_target :: proc(target: ^Render_Target) {
	if target.created {
		shutdown_offscreen(&target.surface)
		key, _ := delete_key(&images_loaded, target.path)
		delete(key)
	}
	delete_key(&target_ids, target.path)
	delete(target.path)
	free(target)
}

shutdown_targets :: proc() {
	for _, target in render_targets {
		free_target(target)
	}
	delete(render_targets)
	delete(target_ids)
	delete(used_targets)
	delete(destroyed_targets)
	render_targets = {}
	target_ids = {}
	used_targets = {}
	destroyed_targets = {}
}
