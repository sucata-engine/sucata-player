package graphics

import "core:math/linalg"

Camera :: struct {
	position: [2]f32,
	zoom:     f32,
	rotation: f32,
}

DEFAULT_CAMERA :: Camera {
	position = {0, 0},
	zoom     = 1.0,
	rotation = 0.0,
}

camera: Camera = DEFAULT_CAMERA

set_camera_position :: proc(x, y: f32) {
	camera.position = {x, y}
}

set_camera_zoom :: proc(zoom: f32) {
	camera.zoom = zoom
}

set_camera_rotation :: proc(rotation: f32) {
	camera.rotation = rotation
}

mvp_cache_dynamic: matrix[4, 4]f32
mvp_cache_fixed: matrix[4, 4]f32
mvp_cache_dynamic_valid: bool = false
mvp_cache_fixed_valid: bool = false

invalidate_mvp_cache :: proc() {
	mvp_cache_dynamic_valid = false
	mvp_cache_fixed_valid = false
}

camera_matrix :: proc(view_camera: Camera, width, height: f32, flip_y: bool) -> matrix[4, 4]f32 {
	bottom, top := height, f32(0)
	if flip_y {
		bottom, top = top, bottom
	}
	projection := linalg.matrix_ortho3d_f32(0, width, bottom, top, -1, 1)

	view := linalg.matrix4_translate_f32({-view_camera.position.x, -view_camera.position.y, 0})
	view = linalg.matrix_mul(view, linalg.matrix4_scale_f32({view_camera.zoom, view_camera.zoom, 1}))

	if view_camera.rotation != 0 {
		view = linalg.matrix_mul(view, linalg.matrix4_rotate_f32(view_camera.rotation, {0, 0, 1}))
	}

	return linalg.matrix_mul(projection, view)
}

get_mvp :: proc(fixed: bool) -> matrix[4, 4]f32 {
	if target, ok := render_targets[queue_target]; ok {
		return target_mvp(target, fixed)
	}

	if fixed {
		if !mvp_cache_fixed_valid {
			mvp_cache_fixed = get_fixed_mvp()
			mvp_cache_fixed_valid = true
		}
		return mvp_cache_fixed
	}

	if !mvp_cache_dynamic_valid {
		mvp_cache_dynamic = camera_matrix(camera, f32(game_width), f32(game_height), false)
		mvp_cache_dynamic_valid = true
	}
	return mvp_cache_dynamic
}
