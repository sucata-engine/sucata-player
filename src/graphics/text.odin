package graphics

import "../common"
import shader_text "../shaders/text"
import "core:c"
import "core:math"
import "core:unicode/utf8"
import sg "shared:sokol/gfx"

text_ib: sg.Buffer
text_stream: Vertex_Stream
text_shader: sg.Shader
text_buffers_inited: bool
text_pipeline: sg.Pipeline
text_sampler: sg.Sampler

TEXT_STREAM_CAPACITY :: MAX_QUADS * 4

init_text_indices :: proc() {
	if text_buffers_inited {
		return
	}
	text_shader = shader_text.load_text_shader()
	text_pipeline = sg.make_pipeline(
		{
			shader = text_shader,
			layout = {
				buffers = {0 = {stride = c.int(size_of(Vertex_Data))}},
				attrs = {
					shader_text.ATTR_text_position = {
						format = .FLOAT2,
						buffer_index = 0,
						offset = 0,
					},
					shader_text.ATTR_text_color = {format = .FLOAT4, buffer_index = 0, offset = 8},
					shader_text.ATTR_text_uv = {format = .FLOAT2, buffer_index = 0, offset = 24},
				},
			},
			index_type = .UINT16,
			colors = {
				0 = {
					blend = {
						enabled = true,
						src_factor_rgb = .SRC_ALPHA,
						dst_factor_rgb = .ONE_MINUS_SRC_ALPHA,
						src_factor_alpha = .ONE,
						dst_factor_alpha = .ONE_MINUS_SRC_ALPHA,
						op_rgb = .ADD,
						op_alpha = .ADD,
					},
				},
			},
		},
	)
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
		sg.destroy_pipeline(text_pipeline)
		sg.destroy_sampler(text_sampler)
		sg.destroy_shader(text_shader)
		text_buffers_inited = false
	}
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

	mvp := get_mvp(props.fixed)

	custom_shader, has_custom_shader := custom_shaders[props.shader]

	clear(&vertex_scratch)
	get_text_vertex_data(&vertex_scratch, props, props.text, font, has_custom_shader, custom_shader, supersample)

	if len(vertex_scratch) == 0 {
		return
	}

	floats_per_quad := has_custom_shader ? custom_shader.attributes_size * 4 : QUAD_FLOATS
	quad_count := floats_per_quad > 0 ? len(vertex_scratch) / floats_per_quad : 0
	if quad_count == 0 {
		return
	}

	vertex_offset := stream_push(&text_stream, vertex_scratch[:])

	append(
		&draw_commands,
		Draw_Command {
			pipeline = has_custom_shader ? custom_shader.pipeline : text_pipeline,
			mvp = mvp,
			stream = &text_stream,
			vertex_offset = vertex_offset,
			index_buffer = text_ib,
			views = get_views_data(font.image),
			samplers = {0 = text_sampler},
			index_count = min(quad_count, MAX_QUADS) * 6,
		},
	)
}
