package graphics

import "../common"
import shader_text "../shaders/text"
import "core:c"
import "core:math"
import sg "shared:sokol/gfx"

text_ib: sg.Buffer
text_stream: Vertex_Stream
text_shader: sg.Shader
text_premultiplied_shader: sg.Shader
text_buffers_inited: bool
text_pipelines: [2]Blend_Pipelines
text_sampler: sg.Sampler

TEXT_STREAM_CAPACITY :: MAX_QUADS * 4

init_text_indices :: proc() {
	if text_buffers_inited {
		return
	}
	text_shader = shader_text.load_text_shader()
	text_premultiplied_shader = shader_text.load_text_premultiplied_shader()
	text_ib = sg.make_buffer(
		{usage = {index_buffer = true}, data = sg_range(indices)},
	)
	init_vertex_stream(&text_stream, TEXT_STREAM_CAPACITY * size_of(Vertex_Data) * 4)

	text_sampler = sg.make_sampler(
		{
			min_filter = texture_filter(),
			mag_filter = texture_filter(),
			wrap_u = .CLAMP_TO_EDGE,
			wrap_v = .CLAMP_TO_EDGE,
		},
	)

	text_buffers_inited = true
}

shutdown_text_buffers :: proc() {
	if text_buffers_inited {
		sg.destroy_buffer(text_ib)
		destroy_vertex_stream(&text_stream)
		destroy_pipelines(&text_pipelines[0])
		destroy_pipelines(&text_pipelines[1])
		sg.destroy_sampler(text_sampler)
		sg.destroy_shader(text_shader)
		sg.destroy_shader(text_premultiplied_shader)
		text_buffers_inited = false
	}
}

text_pipeline :: proc(blend: Resolved_Blend) -> sg.Pipeline {
	variant := blend.premultiply_shader ? 1 : 0
	pipeline := &text_pipelines[variant][blend.state]
	if pipeline.id == 0 {
		pipeline^ = make_vertex_data_pipeline(
			blend.premultiply_shader ? text_premultiplied_shader : text_shader,
			blend.state,
		)
	}
	return pipeline^
}

text_supersample :: proc() -> f32 {
	if game_height <= 0 || offscreen.height <= 0 {
		return 1
	}
	ratio := f32(offscreen.height) / f32(game_height)
	ratio = clamp(ratio, 1, 4)
	return math.round(ratio * 4) / 4
}

MAX_BAKED_FONT_SIZE :: f32(128)

bake_size_for :: proc(target: f32) -> f32 {
	if target <= 1 {
		return 1
	}
	snapped := math.pow(f32(2), math.round(math.log2(target) * 4) / 4)
	return max(f32(1), math.round(min(snapped, MAX_BAKED_FONT_SIZE)))
}

queue_text :: proc(props: common.TextObjectProps) {
	init_text_indices()
	if props.size <= 0 {
		return
	}
	baked_size := bake_size_for(props.size * text_supersample())
	supersample := baked_size / props.size
	font := load_font(props.font, baked_size)

	if font == nil {
		return
	}

	queue_target = props.target
	mvp := get_mvp(props.fixed)
	mode := props.blend == .Premultiplied ? common.Blend_Mode.Alpha : props.blend
	blend := resolve_blend(mode, false)

	custom_shader, has_custom_shader := &custom_shaders[props.shader]
	if !has_custom_shader {
		custom_shader = nil
	}

	clear(&vertex_scratch)
	get_text_vertex_data(&vertex_scratch, props, props.text, font, custom_shader, supersample)

	if len(vertex_scratch) == 0 {
		return
	}

	floats_per_quad := has_custom_shader ? custom_shader.attributes_size * 4 : QUAD_FLOATS
	quad_count := floats_per_quad > 0 ? len(vertex_scratch) / floats_per_quad : 0
	if quad_count == 0 {
		return
	}

	command := Draw_Command {
		target        = props.target,
		stream        = &text_stream,
		vertex_offset = stream_push(&text_stream, vertex_scratch[:]),
		index_buffer  = text_ib,
		index_count   = min(quad_count, MAX_QUADS) * 6,
	}
	if has_custom_shader {
		command.pipeline = custom_pipeline(custom_shader, blend.state)
		command.views = custom_views(font.image, custom_shader, props.shader_args)
		command.samplers = custom_samplers(custom_shader, text_sampler)
		command.uniform_sizes = custom_shader.uniform_sizes
		command.uniform_offset = push_uniforms(&uniform_data, custom_shader, mvp, props.shader_args)
	} else {
		command.pipeline = text_pipeline(blend)
		command.views = get_views_data(font.image)
		command.samplers = {0 = text_sampler}
		command.uniform_sizes = MVP_UNIFORM_SIZES
		command.uniform_offset = push_mvp(mvp)
	}
	append(&draw_commands, command)
}
