package graphics

import "core:c"
import sg "shared:sokol/gfx"

Vertex_Stream :: struct {
	buffer:   sg.Buffer,
	capacity: int,
	data:     [dynamic]f32,
}

Draw_Command :: struct {
	pipeline:      sg.Pipeline,
	target:         u32,
	uniform_offset: int,
	uniform_sizes:  Uniform_Sizes,
	stream:        ^Vertex_Stream,
	vertex_offset: c.int,
	index_buffer:  sg.Buffer,
	views:         [32]sg.View,
	samplers:      [12]sg.Sampler,
	index_count:   int,
}

draw_commands: [dynamic]Draw_Command
uniform_data: [dynamic]u8

MVP_UNIFORM_SIZES :: Uniform_Sizes {
	0 = size_of(matrix[4, 4]f32),
}

push_mvp :: proc(mvp: matrix[4, 4]f32) -> int {
	mvp := mvp
	offset := len(uniform_data)
	append(&uniform_data, ..(cast([^]u8)&mvp)[:size_of(mvp)])
	return offset
}

apply_uniform_blocks :: proc(data: []u8, sizes: Uniform_Sizes) {
	offset := 0
	for size, slot in sizes {
		if size == 0 {
			continue
		}
		sg.apply_uniforms(slot, {ptr = raw_data(data[offset:]), size = c.size_t(size)})
		offset += size
	}
}

run_draw_command :: proc(command: Draw_Command) {
	sg.apply_pipeline(command.pipeline)
	sg.apply_bindings(
		{
			vertex_buffers = {0 = command.stream.buffer},
			vertex_buffer_offsets = {0 = command.vertex_offset},
			index_buffer = command.index_buffer,
			views = command.views,
			samplers = command.samplers,
		},
	)
	apply_uniform_blocks(uniform_data[command.uniform_offset:], command.uniform_sizes)
	sg.draw(0, command.index_count, 1)
}

make_transient_vertex_buffer :: proc(size: int) -> sg.Buffer {
	return sg.make_buffer(
		{usage = {vertex_buffer = true, write_transient = true}, size = c.size_t(size)},
	)
}

init_vertex_stream :: proc(stream: ^Vertex_Stream, capacity: int) {
	stream.buffer = make_transient_vertex_buffer(capacity)
	stream.capacity = capacity
	stream.data = {}
}

destroy_vertex_stream :: proc(stream: ^Vertex_Stream) {
	sg.destroy_buffer(stream.buffer)
	delete(stream.data)
	stream^ = {}
}

stream_push :: proc(stream: ^Vertex_Stream, vertices: []f32) -> c.int {
	offset := c.int(len(stream.data) * size_of(f32))
	append(&stream.data, ..vertices)
	return offset
}

stream_flush :: proc(stream: ^Vertex_Stream) {
	size := len(stream.data) * size_of(f32)
	if size == 0 {
		return
	}

	if size > stream.capacity {
		new_capacity := max(size, stream.capacity * 2)
		sg.destroy_buffer(stream.buffer)
		stream.buffer = make_transient_vertex_buffer(new_capacity)
		stream.capacity = new_capacity
	}

	sg.write_buffer_transient(
		{
			src = {data = {ptr = raw_data(stream.data), size = c.size_t(size)}},
			dst = {buffer = stream.buffer},
		},
	)
	clear(&stream.data)
}

flush_draw_commands :: proc(clear_color: sg.Color) {
	stream_flush(&quad_stream)
	stream_flush(&text_stream)

	next := 0
	for id in used_targets {
		target := render_targets[id]
		begin_surface_pass(&target.surface, target.clear, target.clear_color)
		for next < len(draw_commands) && draw_commands[next].target == id {
			run_draw_command(draw_commands[next])
			next += 1
		}
		sg.end_pass()
	}

	begin_surface_pass(&offscreen, true, clear_color)
	for command in draw_commands[next:] {
		run_draw_command(command)
	}
	sg.end_pass()

	clear(&draw_commands)
	clear(&uniform_data)
}

shutdown_draw_commands :: proc() {
	delete(draw_commands)
	draw_commands = {}
	delete(uniform_data)
	uniform_data = {}
}
