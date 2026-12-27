package graphics

import "../common"
import shader "../shaders/post_processing"
import "core:c"
import "core:math/linalg"
import "core:strings"
import sg "shared:sokol/gfx"

Postfx_Vertex :: struct {
	position: Vec2,
	uv:       Vec2,
}

Postfx_Effect :: struct {
	id:      u32,
	enabled: bool,
	args:    common.ShaderArgs,
}
effects := [dynamic]Postfx_Effect{}

offscreen: Offscreen

postfx_targets: [2]Offscreen
postfx_vb: sg.Buffer
postfx_ib: sg.Buffer
postfx_inited: bool

POSTFX_EFFECT_STREAM_CAPACITY_BYTES :: 256 * 1024
postfx_effect_stream: Vertex_Stream
postfx_effect_offsets: [dynamic]c.int
postfx_uniforms: [dynamic]u8

postfx_passthrough_pipeline: sg.Pipeline
postfx_passthrough_shader: sg.Shader
postfx_passthrough_inited: bool

postfx_final_src: sg.View

init_passthrough :: proc() {
	postfx_passthrough_shader = shader.load_post_processing_shader()
	postfx_passthrough_pipeline = sg.make_pipeline(
		{
			shader = postfx_passthrough_shader,
			layout = {
				buffers = {0 = {stride = c.int(size_of(Postfx_Vertex))}},
				attrs = {
					shader.ATTR_shader_post_processing_position = {
						format = .FLOAT2,
						buffer_index = 0,
						offset = 0,
					},
					shader.ATTR_shader_post_processing_uv = {
						format = .FLOAT2,
						buffer_index = 0,
						offset = 8,
					},
				},
			},
			index_type = .UINT16,
			color_count = 1,
			label = "postfx-passthrough-pipeline",
		},
	)
	postfx_passthrough_inited = true
}

resize_postfx :: proc(width, height: i32) {
	if !postfx_inited {
		return
	}
	release_postfx_targets()
	shutdown_offscreen(&offscreen)
	offscreen = create_offscreen(width, height)
}

ensure_postfx_target :: proc(index: int, width, height: i32) -> ^Offscreen {
	target := &postfx_targets[index]
	if target.color_img.id == 0 {
		target^ = create_offscreen(width, height)
	}
	return target
}

release_postfx_targets :: proc() {
	for &target in postfx_targets {
		if target.color_img.id != 0 {
			shutdown_offscreen(&target)
			target = {}
		}
	}
}

init_postfx :: proc(width, height: i32) {
	if !postfx_passthrough_inited {
		init_passthrough()
	}
	if postfx_inited {
		return
	}
	offscreen = create_offscreen(width, height)

	flip_y := !sg.query_features().origin_top_left
	v_top: f32 = flip_y ? 1.0 : 0.0
	v_bot: f32 = flip_y ? 0.0 : 1.0
	vertices := [4]Postfx_Vertex {
		{position = {-1.0, 1.0}, uv = {0.0, v_top}},
		{position = {1.0, 1.0}, uv = {1.0, v_top}},
		{position = {1.0, -1.0}, uv = {1.0, v_bot}},
		{position = {-1.0, -1.0}, uv = {0.0, v_bot}},
	}
	postfx_vb = sg.make_buffer(
		{usage = {vertex_buffer = true}, data = sg_range(vertices[:])},
	)

	indices := []u16{0, 1, 2, 0, 2, 3}
	postfx_ib = sg.make_buffer(
		{usage = {index_buffer = true}, data = sg_range(indices)},
	)

	init_vertex_stream(&postfx_effect_stream, POSTFX_EFFECT_STREAM_CAPACITY_BYTES)

	effects = make([dynamic]Postfx_Effect)
	postfx_inited = true
}

shutdown_postfx :: proc() {
	if postfx_passthrough_inited {
		sg.destroy_pipeline(postfx_passthrough_pipeline)
		sg.destroy_shader(postfx_passthrough_shader)
	}
	if postfx_inited {
		delete(effects)
		sg.destroy_buffer(postfx_vb)
		sg.destroy_buffer(postfx_ib)
		destroy_vertex_stream(&postfx_effect_stream)
		delete(postfx_effect_offsets)
		postfx_effect_offsets = {}
		delete(postfx_uniforms)
		postfx_uniforms = {}
		release_postfx_targets()
		postfx_inited = false
	}
}

preprocess_postfx :: proc(src: ^Offscreen) {
	if !postfx_inited || len(effects) == 0 {
		release_postfx_targets()
		postfx_final_src = src.color_tex_view
		return
	}

	enabled_count := 0
	for effect in effects {
		if !effect.enabled do continue
		if _, ok := custom_shaders[effect.id]; ok {
			enabled_count += 1
		}
	}

	if enabled_count == 0 {
		postfx_final_src = src.color_tex_view
		return
	}

	clear(&postfx_effect_offsets)
	for effect in effects {
		if !effect.enabled do continue

		shader, ok := &custom_shaders[effect.id]
		if !ok do continue

		vertex_data := get_post_processing_vertex_data(shader, effect.args)
		append(&postfx_effect_offsets, stream_push(&postfx_effect_stream, vertex_data[:]))
		delete(vertex_data)
	}
	stream_flush(&postfx_effect_stream)

	current_src := src
	ping: int = 0
	pong: int = 1
	effect_index := 0

	for effect in effects {
		if !effect.enabled do continue

		shader, ok := &custom_shaders[effect.id]
		if !ok do continue

		vertex_offset := postfx_effect_offsets[effect_index]
		effect_index += 1

		views := custom_views(current_src.color_tex_view, shader, effect.args)
		clear(&postfx_uniforms)
		push_uniforms(&postfx_uniforms, shader, linalg.MATRIX4F32_IDENTITY, effect.args)

		pass_action := sg.Pass_Action{}
		pass_action.colors[0] = {
			load_action = .DONTCARE,
		}

		target := ensure_postfx_target(pong, src.width, src.height)
		sg.begin_pass(
			{action = pass_action, attachments = {colors = {0 = target.color_att_view}}},
		)
		sg.apply_pipeline(custom_pipeline(shader, .Replace))
		sg.apply_bindings(
			{
				vertex_buffers = {0 = postfx_effect_stream.buffer},
				vertex_buffer_offsets = {0 = vertex_offset},
				index_buffer = postfx_ib,
				views = views,
				samplers = custom_samplers(shader, quad_sampler),
			},
		)
		apply_uniform_blocks(postfx_uniforms[:], shader.uniform_sizes)
		sg.draw(0, 6, 1)
		sg.end_pass()

		current_src = target
		ping, pong = pong, ping
	}

	postfx_final_src = current_src.color_tex_view
}

draw_postfx :: proc() {
	draw_fullscreen_quad(postfx_final_src)
}

draw_fullscreen_quad :: proc(tex_view: sg.View) {
	sg.apply_pipeline(postfx_passthrough_pipeline)
	sg.apply_bindings(
		{
			vertex_buffers = {0 = postfx_vb},
			index_buffer = postfx_ib,
			views = get_views_data(tex_view),
			samplers = get_samplers_data(false),
		},
	)
	sg.draw(0, 6, 1)
}

add_post_processing :: proc(shader_id: u32) {
	append(&effects, Postfx_Effect{enabled = true, id = shader_id})
}

remove_post_processing :: proc(shader_id: u32) {
	for &effect, i in effects {
		if effect.id == shader_id {
			common.delete_shader_args(effect.args)
			ordered_remove(&effects, i)
			break
		}
	}
}

set_post_processing_args :: proc(
	shader_id: u32,
	field: string,
	value: common.ShaderArgumentValue,
) {
	for &effect in effects {
		if effect.id == shader_id {
			if field in effect.args {
				old := effect.args[field]
				common.delete_argument_value(old)
				effect.args[field] = value
			} else {
				effect.args[strings.clone(field)] = value
			}
			return
		}
	}
	common.delete_argument_value(value)
}
