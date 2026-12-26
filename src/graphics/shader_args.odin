package graphics

import "../common"
import "core:strings"
import sg "shared:sokol/gfx"

resolve_texture_handle: proc(handle: u32) -> string

value_floats :: proc(value: ^common.ShaderArgumentValue) -> []f32 {
	switch &v in value {
	case f32:
		return (cast([^]f32)&v)[:1]
	case [2]f32:
		return v[:]
	case [3]f32:
		return v[:]
	case [4]f32:
		return v[:]
	case []f32:
		return v
	case string:
		return nil
	}
	return nil
}

append_attribute :: proc(dst: ^[dynamic]f32, attribute: ShaderAttribute, args: common.ShaderArgs) {
	components := attribute.size / size_of(f32)
	value := args[attribute.name]
	floats := value_floats(&value)
	is_int := false
	#partial switch attribute.type {
	case .INT, .INT2, .INT3, .INT4:
		is_int = true
	}
	for i in 0 ..< components {
		component := i < len(floats) ? floats[i] : 0
		append(dst, is_int ? transmute(f32)i32(component) : component)
	}
}

push_uniforms :: proc(
	dst: ^[dynamic]u8,
	shader: ^CustomShader,
	mvp: matrix[4, 4]f32,
	args: common.ShaderArgs,
) -> int {
	start := len(dst)
	resize(dst, start + shader.uniform_total)
	data := dst[start:]
	for &b in data {
		b = 0
	}

	base := 0
	for block in shader.blocks {
		for member in block.members {
			words := cast([^]f32)raw_data(data[base + member.offset:])
			if member.kind == .Mat4 && member.name == MVP_UNIFORM {
				(cast(^matrix[4, 4]f32)words)^ = mvp
				continue
			}
			value, found := args[member.name]
			if !found {
				continue
			}
			floats := value_floats(&value)
			for i in 0 ..< min(len(floats), member.components) {
				if member.kind == .Int {
					words[i] = transmute(f32)i32(floats[i])
				} else {
					words[i] = floats[i]
				}
			}
		}
		base += block.size
	}
	return start
}

is_main_texture_name :: #force_inline proc(name: string) -> bool {
	return strings.equal_fold(name, "source_texture") || strings.equal_fold(name, "screen_texture")
}

argument_image :: proc(args: common.ShaderArgs, name: string) -> (Image, bool) {
	value, found := args[name]
	if !found {
		return {}, false
	}
	image: Image
	#partial switch v in value {
	case string:
		image = load_image(v)
	case f32:
		image = load_image(resolve_texture_handle(u32(v)))
	case:
		return {}, false
	}
	if image.target != 0 && image.target == queue_target {
		warn_self_sample()
		return images_loaded[DEFAULT_IMAGE_KEY], true
	}
	return image, true
}

custom_views :: proc(main: sg.View, shader: ^CustomShader, args: common.ShaderArgs) -> [32]sg.View {
	views := [32]sg.View{}
	for view, slot in shader.views {
		if !view.used {
			continue
		}
		if is_main_texture_name(view.name) {
			views[slot] = main
		} else if image, ok := argument_image(args, view.name); ok {
			views[slot] = image.view
		} else if slot == 0 {
			views[slot] = main
		} else {
			views[slot] = images_loaded[DEFAULT_IMAGE_KEY].view
		}
	}
	return views
}

custom_samplers :: proc(shader: ^CustomShader, sampler: sg.Sampler) -> [12]sg.Sampler {
	samplers := [12]sg.Sampler{}
	for entry, slot in shader.samplers {
		if entry.used {
			samplers[slot] = sampler
		}
	}
	return samplers
}
