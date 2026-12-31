package core

import "../common"
import "../graphics"
import "base:runtime"
import "core:slice"
import "core:strings"
import sapp "shared:sokol/app"
import lua "../luajit"

LUA_GLOBAL_STATE: ^lua.State
DEFAULT_CONTEXT: runtime.Context

LUA_TRACEBACK_REF: i32 = 0

width: i32 = 800
height: i32 = 600

is_build_mode: bool = false
is_game_started: bool = false
is_draw_step: bool = false

current_blend: common.Blend_Mode
current_target: u32

renderQueue: [dynamic]common.GraphicObjectProps = {}

RenderGroupKey :: struct {
	texture: u32,
	z_index: i32,
	shader:  u32,
	fixed:   bool,
	tiled:   bool,
	blend:   common.Blend_Mode,
	target:  u32,
}
render_group_index: map[RenderGroupKey]int = {}

last_group_key: RenderGroupKey
last_group_index := -1

group_quads_pool: [dynamic]^[dynamic]common.QuadProp = {}
group_args_pool: [dynamic]^[dynamic]common.ShaderArgs = {}

acquire_group_quads :: proc() -> ^[dynamic]common.QuadProp {
	if len(group_quads_pool) > 0 {
		return pop(&group_quads_pool)
	}
	return new([dynamic]common.QuadProp)
}

release_group_quads :: proc(quads: ^[dynamic]common.QuadProp) {
	clear(quads)
	append(&group_quads_pool, quads)
}

acquire_group_args :: proc() -> ^[dynamic]common.ShaderArgs {
	if len(group_args_pool) > 0 {
		return pop(&group_args_pool)
	}
	return new([dynamic]common.ShaderArgs)
}

release_group_args :: proc(args: ^[dynamic]common.ShaderArgs) {
	clear(args)
	append(&group_args_pool, args)
}

cleanup_group_quads_pool :: proc() {
	for quads in group_quads_pool {
		delete(quads^)
		free(quads)
	}
	delete(group_quads_pool)
	group_quads_pool = {}
	for args in group_args_pool {
		delete(args^)
		free(args)
	}
	delete(group_args_pool)
	group_args_pool = {}
}

VERSION :: "2.2.3"

init_callback_ref: i32 = 0

set_init_callback :: proc(func_ref: i32) {
	if init_callback_ref > 0 && LUA_GLOBAL_STATE != nil {
		lua.L_unref(LUA_GLOBAL_STATE, lua.REGISTRYINDEX, init_callback_ref)
	}
	init_callback_ref = func_ref
}

main :: proc() {
	if is_headless {
		run_headless()
		return
	}
	init_sokol()
}

run_draw :: proc() {
	graphics.begin_target_frame()
	current_blend = .Alpha
	current_target = 0
	run_phase(.Draw)
	current_blend = .Alpha
	current_target = 0
	graphics.invalidate_mvp_cache()
	order_render_queue()
	draw_render_queue()
	clear_render_queue()
	graphics.destroy_unused_images()
}

cleanup_render_queue :: proc() {
	clear_render_queue()
	delete(renderQueue)
	renderQueue = {}
	delete(render_group_index)
	render_group_index = {}
}

quit :: proc() {
	if is_headless {
		headless_running = false
		return
	}
	sapp.quit()
}

add_to_render_queue :: proc(props: common.GraphicObjectProps) {
	if !is_draw_step {
		common.print_error("Trying to render outside draw() function")
		return
	}
	props := props
	if text, ok := &props.(common.TextObjectProps); ok {
		text.blend = current_blend
		text.target = current_target
	}
	if current_target != 0 {
		graphics.capture_target_camera(current_target)
	}
	append(&renderQueue, props)
}

add_group_to_render_queue :: proc(
	z_index: i32,
	texture: string,
	shader: u32,
	fixed: bool,
	tiled: bool,
	prop: common.ObjectProp,
) {
	color := prop.color
	if opacity, ok := prop.opacity.?; ok {
		color[3] = opacity
	}
	handle := texture == "" ? 0 : register_texture(texture)
	add_quad_to_render_queue(
		z_index,
		handle,
		shader,
		fixed,
		tiled,
		common.QuadProp {
			position = prop.position,
			size = prop.size,
			scale = prop.scale,
			origin = prop.origin,
			color = color,
			rotation = prop.rotation,
			atlas = prop.atlas,
			tile_size = prop.tile_size,
		},
		prop.shader_args,
	)
}

add_quad_to_render_queue :: proc(
	z_index: i32,
	texture: u32,
	shader: u32,
	fixed: bool,
	tiled: bool,
	quad: common.QuadProp,
	shader_args: common.ShaderArgs = nil,
) {
	if !is_draw_step {
		common.print_error("Trying to render outside draw() function")
		if shader_args != nil {
			common.delete_shader_args(shader_args)
		}
		return
	}

	if current_target != 0 {
		graphics.capture_target_camera(current_target)
	}

	key := RenderGroupKey {
		texture = texture,
		z_index = z_index,
		shader  = shader,
		fixed   = fixed,
		tiled   = tiled,
		blend   = current_blend,
		target  = current_target,
	}

	index := last_group_index
	if index < 0 || last_group_key != key {
		found: bool
		index, found = render_group_index[key]
		if !found {
			append(
				&renderQueue,
				common.GroupObjectProps {
					texture = texture,
					z_index = z_index,
					shader = shader,
					fixed = fixed,
					tiled = tiled,
					blend = current_blend,
					target = current_target,
					quads = acquire_group_quads(),
				},
			)
			index = len(renderQueue) - 1
			render_group_index[key] = index
		}
		last_group_key = key
		last_group_index = index
	}

	group := &renderQueue[index].(common.GroupObjectProps)
	append(group.quads, quad)

	if shader_args != nil {
		if group.args == nil {
			group.args = acquire_group_args()
		}
		resize(group.args, len(group.quads) - 1)
		append(group.args, shader_args)
	}
}

clear_render_queue :: proc() {
	for v in renderQueue {
		switch obj in v {
		case common.GroupObjectProps:
			if obj.args != nil {
				for args in obj.args^ {
					if args != nil {
						common.delete_shader_args(args)
					}
				}
				release_group_args(obj.args)
			}
			if obj.quads != nil {
				release_group_quads(obj.quads)
			}
		case common.TextObjectProps:
			if obj.shader_args != nil {
				common.delete_shader_args(obj.shader_args)
			}
		}
	}
	clear(&renderQueue)
	clear(&render_group_index)
	last_group_index = -1
}

draw_render_queue :: proc() {
	for v in renderQueue {
		switch obj in v {
		case common.TextObjectProps:
			graphics.queue_text(obj)
		case common.GroupObjectProps:
			graphics.queue_quad_group(obj, texture_path(obj.texture))
		}
	}
	graphics.flush_draw_commands(clear_color)
}

render_z_index :: proc(object: common.GraphicObjectProps) -> i32 {
	switch v in object {
	case common.TextObjectProps:
		return v.zIndex
	case common.GroupObjectProps:
		return v.z_index
	}
	return 0
}

render_target_order :: proc(object: common.GraphicObjectProps) -> int {
	switch v in object {
	case common.TextObjectProps:
		return graphics.target_order(v.target)
	case common.GroupObjectProps:
		return graphics.target_order(v.target)
	}
	return 0
}

order_render_queue :: proc() {
	slice.stable_sort_by(renderQueue[:], proc(a, b: common.GraphicObjectProps) -> bool {
		order_a, order_b := render_target_order(a), render_target_order(b)
		if order_a != order_b {
			return order_a < order_b
		}
		return render_z_index(a) < render_z_index(b)
	})
}
