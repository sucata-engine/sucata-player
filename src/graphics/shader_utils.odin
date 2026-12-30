package graphics

import "../common"
import "core:strings"
import "core:unicode/utf8"
import sg "shared:sokol/gfx"

QUAD_FLOATS :: 4 * (size_of(Vertex_Data) / size_of(f32))

quad_uv :: #force_inline proc(object: common.QuadProp, image: Image, tiled: bool) -> [4][2]f32 {
	if tiled {
		return calculate_atlas_uv_tiled(
			object.atlas,
			f32(image.width),
			f32(image.height),
			object.size,
			object.tile_size,
		)
	}
	if object.atlas.width == 0 || object.atlas.height == 0 {
		return [4][2]f32{{0, 0}, {0, 1}, {1, 1}, {1, 0}}
	}
	return calculate_atlas_uv(object.atlas, f32(image.width), f32(image.height))
}

quad_points :: #force_inline proc(object: common.QuadProp) -> [4][2]f32 {
	if object.shape {
		return {object.position, object.size, object.scale, object.origin}
	}
	return to_world_space_2d(object.position, object.size, object.scale, object.origin, object.rotation)
}

premultiplied :: #force_inline proc(color: [4]f32) -> [4]f32 {
	return {color[0] * color[3], color[1] * color[3], color[2] * color[3], color[3]}
}

write_quad_vertices :: #force_inline proc(dst: []f32, object: common.QuadProp, image: Image, tiled: bool, premultiply: bool) {
	points := quad_points(object)
	uv := quad_uv(object, image, tiled)
	color := premultiply ? premultiplied(object.color) : object.color
	for i in 0 ..< 4 {
		v := dst[i * 8:]
		v[0] = points[i][0]
		v[1] = points[i][1]
		v[2] = color[0]
		v[3] = color[1]
		v[4] = color[2]
		v[5] = color[3]
		v[6] = uv[i][0]
		v[7] = uv[i][1]
	}
}

append_custom_quad_vertices :: proc(
	dst: ^[dynamic]f32,
	object: common.QuadProp,
	shader_args: common.ShaderArgs,
	image: Image,
	tiled: bool,
	custom_shader: ^CustomShader,
	premultiply: bool,
) {
	points := quad_points(object)
	uv_pos := quad_uv(object, image, tiled)
	quad_color := premultiply ? premultiplied(object.color) : object.color
	shader_params := custom_shader.attributes
	for i in 0 ..< 4 {
		for attr in shader_params {
			if attr.size == 0 do break
			switch attr.kind {
			case .Position:
				append(dst, ..points[i][:])
			case .Color:
				append(dst, ..quad_color[:])
			case .UV:
				append(dst, ..uv_pos[i][:])
			case .Custom:
				append_attribute(dst, attr, shader_args)
			}
		}
	}
}

get_text_vertex_data :: proc(
	dst: ^[dynamic]f32,
	props: common.TextObjectProps,
	text: string,
	font: ^Font,
	custom_shader: ^CustomShader,
	supersample: f32 = 1,
) {
	glyph_scale := [2]f32{props.scale[0] / supersample, props.scale[1] / supersample}
	lines := wrap_text(text, font, glyph_scale, props.max_width)
	defer delete(lines)

	line_height := props.size * props.scale[1]
	current_y := props.position[1] + (font.ascent / 2) * glyph_scale[1]

	origin_offset := [2]f32 {
		props.origin[0] * widest_line(lines[:], font, glyph_scale),
		props.origin[1] * f32(len(lines)) * line_height,
	}

	opacity := props.opacity.(f32) or_else props.color[3]
	text_color := Vec4{props.color[0], props.color[1], props.color[2], opacity}

	for line in lines {
		if len(line) == 0 {
			current_y += line_height
			continue
		}

		line_width := calculate_text_width(line, font, glyph_scale)
		alignment_offset := calculate_alignment_offset(line_width, props.max_width, props.align)

		cursor_pos := [2]f32{props.position[0] + alignment_offset, current_y}

		i := 0
		for i < len(line) {
			r, size := utf8.decode_rune(line[i:])
			i += size

			if r < 32 || r > 255 {
				continue
			}

			char_index := int(r) - 32
			if char_index < 0 || char_index >= len(font.char_data) {
				continue
			}

			baked_char := font.char_data[char_index]

			char_width := f32(baked_char.x1 - baked_char.x0)
			char_height := f32(baked_char.y1 - baked_char.y0)
			char_size := [2]f32{char_width, char_height}

			char_pos := [2]f32 {
				cursor_pos[0] + f32(baked_char.xoff) * glyph_scale[0],
				cursor_pos[1] + f32(baked_char.yoff) * glyph_scale[1],
			}

			points := to_world_space_2d(char_pos - origin_offset, char_size, glyph_scale, {0, 0}, 0)
			if props.rotation != 0 {
				for &point in points {
					point = rotate_around(point, props.position, props.rotation)
				}
			}

			half_px_u := 0.5 / f32(font.bitmap_width)
			half_px_v := 0.5 / f32(font.bitmap_height)
			uv_pos := to_uv_space_2d(
				f32(baked_char.x0) + half_px_u,
				f32(baked_char.y0) + half_px_v,
				f32(baked_char.x1) - half_px_u,
				f32(baked_char.y1) - half_px_v,
				f32(font.bitmap_width),
				f32(font.bitmap_height),
			)

			for j in 0 ..< 4 {
				if custom_shader != nil {
					shader_params := custom_shader.attributes
					for attr in shader_params {
						if attr.size == 0 do break
						switch attr.kind {
						case .Position:
							append(dst, ..points[j][:])
						case .Color:
							append(dst, ..text_color[:])
						case .UV:
							append(dst, ..uv_pos[j][:])
						case .Custom:
							append_attribute(dst, attr, props.shader_args)
						}
					}
				} else {
					append(dst, ..points[j][:])
					append(dst, ..text_color[:])
					append(dst, ..uv_pos[j][:])
				}
			}

			cursor_pos[0] += f32(baked_char.xadvance) * glyph_scale[0]
		}
		current_y += line_height
	}
}

post_processing_position := [4][2]f32 {
	[2]f32{-1.0, 1.0},
	[2]f32{1.0, 1.0},
	[2]f32{1.0, -1.0},
	[2]f32{-1.0, -1.0},
}

get_post_processing_vertex_data :: proc(
	custom_shader: ^CustomShader,
	shader_args: common.ShaderArgs,
) -> [dynamic]f32 {
	flip_y := !sg.query_features().origin_top_left
	v_top: f32 = flip_y ? 1.0 : 0.0
	v_bot: f32 = flip_y ? 0.0 : 1.0
	uv := [4][2]f32{{0.0, v_top}, {1.0, v_top}, {1.0, v_bot}, {0.0, v_bot}}

	vertex_data: [dynamic]f32
	for i in 0 ..< 4 {
		for attr in custom_shader.attributes {
			if attr.size == 0 do break
			if strings.equal_fold(attr.name, "position") {
				append(&vertex_data, ..post_processing_position[i][:])
			} else if strings.equal_fold(attr.name, "uv") {
				append(&vertex_data, ..uv[i][:])
			} else {
				append_attribute(&vertex_data, attr, shader_args)
			}
		}
	}
	return vertex_data
}

get_views_data :: proc(image: sg.View) -> [32]sg.View {
	return {0 = image}
}

get_samplers_data :: proc(tiled: bool) -> [12]sg.Sampler {
	if tiled {
		return {0 = quad_sampler_repeat}
	}
	return {0 = quad_sampler}
}
