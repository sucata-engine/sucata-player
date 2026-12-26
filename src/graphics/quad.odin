package graphics

import "../common"
import shader_quad "../shaders/quad"
import "core:bytes"
import "core:c"
import sg "shared:sokol/gfx"

quad_ib: sg.Buffer
quad_stream: Vertex_Stream
quad_buffers_inited: bool
quad_shader: sg.Shader
quad_premultiplied_shader: sg.Shader
quad_pipelines: [2]Blend_Pipelines
quad_sampler: sg.Sampler
quad_sampler_repeat: sg.Sampler

QUAD_STREAM_CAPACITY :: MAX_QUADS * 4

init_quad_indices :: proc() {
	if quad_buffers_inited {
		return
	}
	reserve(&vertex_scratch, 32 * 4096)
	quad_shader = shader_quad.load_rect_shader()
	quad_premultiplied_shader = shader_quad.load_rect_premultiplied_shader()
	quad_ib = sg.make_buffer(
		{usage = {index_buffer = true}, data = sg_range(indices)},
	)
	init_vertex_stream(&quad_stream, QUAD_STREAM_CAPACITY * size_of(Vertex_Data) * 4)

	quad_sampler = sg.make_sampler(
		{
			min_filter = texture_filter(),
			mag_filter = texture_filter(),
			mipmap_filter = texture_mipmap_filter(),
			wrap_u = .CLAMP_TO_EDGE,
			wrap_v = .CLAMP_TO_EDGE,
		},
	)

	quad_sampler_repeat = sg.make_sampler(
		{
			min_filter = texture_filter(),
			mag_filter = texture_filter(),
			mipmap_filter = texture_mipmap_filter(),
			wrap_u = .REPEAT,
			wrap_v = .REPEAT,
		},
	)

	quad_buffers_inited = true
}

shutdown_quad_buffers :: proc() {
	if quad_buffers_inited {
		sg.destroy_buffer(quad_ib)
		destroy_vertex_stream(&quad_stream)
		shutdown_draw_commands()
		destroy_pipelines(&quad_pipelines[0])
		destroy_pipelines(&quad_pipelines[1])
		sg.destroy_sampler(quad_sampler)
		sg.destroy_sampler(quad_sampler_repeat)
		sg.destroy_shader(quad_shader)
		sg.destroy_shader(quad_premultiplied_shader)
		delete(vertex_scratch)
		vertex_scratch = {}
		quad_buffers_inited = false
	}
}

quad_pipeline :: proc(blend: Resolved_Blend) -> sg.Pipeline {
	variant := blend.premultiply_shader ? 1 : 0
	pipeline := &quad_pipelines[variant][blend.state]
	if pipeline.id == 0 {
		pipeline^ = make_vertex_data_pipeline(
			blend.premultiply_shader ? quad_premultiplied_shader : quad_shader,
			blend.state,
		)
	}
	return pipeline^
}

make_vertex_data_pipeline :: proc(shader: sg.Shader, state: Blend_State) -> sg.Pipeline {
	return sg.make_pipeline(
		{
			shader = shader,
			layout = {
				buffers = {0 = {stride = c.int(size_of(Vertex_Data))}},
				attrs = {
					shader_quad.ATTR_quad_position = {format = .FLOAT2, buffer_index = 0, offset = 0},
					shader_quad.ATTR_quad_color = {format = .FLOAT4, buffer_index = 0, offset = 8},
					shader_quad.ATTR_quad_uv = {format = .FLOAT2, buffer_index = 0, offset = 24},
				},
			},
			index_type = .UINT16,
			colors = {0 = {blend = blend_desc(state)}},
		},
	)
}

queue_quad_group :: proc(props: common.GroupObjectProps, texture: string) {
	init_quad_indices()

	quads := props.quads^
	if len(quads) == 0 {
		return
	}

	queue_target = props.target
	image := load_image(texture)
	if image.target != 0 && image.target == queue_target {
		warn_self_sample()
		return
	}

	blend := resolve_blend(props.blend, image.target != 0)
	mvp := get_mvp(props.fixed)

	custom_shader, has_custom_shader := &custom_shaders[props.shader]
	if has_custom_shader {
		queue_custom_quads(props, image, custom_shader, blend, mvp)
		return
	}

	start := len(quad_stream.data)
	resize(&quad_stream.data, start + len(quads) * QUAD_FLOATS)
	dst := quad_stream.data[start:]
	for quad, i in quads {
		write_quad_vertices(dst[i * QUAD_FLOATS:], quad, image, props.tiled, blend.premultiply_color)
	}

	push_quad_commands(
		Draw_Command {
			pipeline = quad_pipeline(blend),
			target = props.target,
			uniform_offset = push_mvp(mvp),
			uniform_sizes = MVP_UNIFORM_SIZES,
			stream = &quad_stream,
			vertex_offset = c.int(start * size_of(f32)),
			index_buffer = quad_ib,
			views = get_views_data(image.view),
			samplers = get_samplers_data(props.tiled),
		},
		len(quads),
		QUAD_FLOATS,
	)
}

@(private = "file")
queue_custom_quads :: proc(
	props: common.GroupObjectProps,
	image: Image,
	shader: ^CustomShader,
	blend: Resolved_Blend,
	mvp: matrix[4, 4]f32,
) {
	quads := props.quads^
	args := props.args != nil ? props.args^ : nil
	floats_per_quad := shader.attributes_size * 4
	if floats_per_quad == 0 {
		return
	}

	clear(&vertex_scratch)
	for quad, i in quads {
		quad_args := i < len(args) ? args[i] : nil
		append_custom_quad_vertices(
			&vertex_scratch,
			quad,
			quad_args,
			image,
			props.tiled,
			shader,
			blend.premultiply_color,
		)
	}
	vertex_offset := stream_push(&quad_stream, vertex_scratch[:])

	command := Draw_Command {
		pipeline      = custom_pipeline(shader, blend.state),
		target        = props.target,
		uniform_sizes = shader.uniform_sizes,
		stream        = &quad_stream,
		index_buffer  = quad_ib,
		samplers      = custom_samplers(shader, props.tiled ? quad_sampler_repeat : quad_sampler),
	}

	run_start := 0
	for i in 0 ..< len(quads) {
		if i > 0 && !shader.per_draw_args {
			break
		}
		quad_args := i < len(args) ? args[i] : nil
		views := custom_views(image.view, shader, quad_args)
		offset := push_uniforms(&uniform_data, shader, mvp, quad_args)

		if i > 0 {
			previous := uniform_data[command.uniform_offset:][:shader.uniform_total]
			if views == command.views && bytes.equal(previous, uniform_data[offset:]) {
				resize(&uniform_data, offset)
				continue
			}
			command.vertex_offset = vertex_offset + c.int(run_start * floats_per_quad * size_of(f32))
			push_quad_commands(command, i - run_start, floats_per_quad)
			run_start = i
		}
		command.views = views
		command.uniform_offset = offset
	}
	command.vertex_offset = vertex_offset + c.int(run_start * floats_per_quad * size_of(f32))
	push_quad_commands(command, len(quads) - run_start, floats_per_quad)
}

@(private = "file")
push_quad_commands :: proc(base: Draw_Command, quad_count, floats_per_quad: int) {
	for first := 0; first < quad_count; first += MAX_QUADS {
		command := base
		command.vertex_offset += c.int(first * floats_per_quad * size_of(f32))
		command.index_count = min(MAX_QUADS, quad_count - first) * 6
		append(&draw_commands, command)
	}
}
