package graphics

import "../common"
import "../filesystem"
import "core:c"
import "core:fmt"
import "core:hash"
import "core:strings"
import sg "shared:sokol/gfx"

CustomShader :: struct {
	using layout:    Shader_Layout,
	shader:          sg.Shader,
	pipelines:       Blend_Pipelines,
	attributes_size: int,
	uniform_sizes:   Uniform_Sizes,
	uniform_total:   int,
	per_draw_args:   bool,
}

Shader_Layout :: struct {
	attributes: [16]ShaderAttribute,
	views:      [32]ShaderView,
	samplers:   [12]ShaderSampler,
	blocks:     Uniform_Blocks,
}

MVP_UNIFORM :: "mvp"

custom_shaders := map[u32]CustomShader{}

shader_name_to_32 :: #force_inline proc(shader_name: string) -> u32 {
	return hash.fnv32(transmute([]u8)shader_name)
}

get_shader_from_path :: proc(shader_path: string) -> ([]byte, bool, bool) {
	if asset_data, ok := filesystem.get_asset(shader_path); ok && len(asset_data) > 0 {
		return asset_data, true, true
	}

	return {}, false, false
}

get_shader_attributes_to_sokol_format :: proc(
	attributes: [16]ShaderAttribute,
) -> [16]sg.Vertex_Attr_State {
	formats: [16]sg.Vertex_Attr_State
	for attr, i in attributes {
		if attr.size == 0 do break
		formats[i] = sg.Vertex_Attr_State {
			format       = attr.type,
			buffer_index = 0,
			offset       = c.int(attr.offset),
		}
	}
	return formats
}

get_shader_vertex_size :: proc(attributes: [16]ShaderAttribute) -> int {
	size := 0
	for attr in attributes {
		size += attr.size
	}
	return size / 4
}

create_shader_from_schd :: proc(schd_data: []byte) -> (sg.Shader, Shader_Layout, bool) {
	desc, layout, ok := create_shader_desc_from_schd(sg.query_backend(), schd_data)
	if !ok {
		return {}, {}, false
	}
	return sg.make_shader(desc), layout, true
}

custom_pipeline :: proc(shader: ^CustomShader, state: Blend_State) -> sg.Pipeline {
	if shader.pipelines[state].id == 0 {
		shader.pipelines[state] = sg.make_pipeline(
			{
				shader = shader.shader,
				layout = {
					buffers = {0 = {stride = c.int(shader.attributes_size * 4)}},
					attrs = get_shader_attributes_to_sokol_format(shader.attributes),
				},
				index_type = .UINT16,
				colors = {0 = {blend = blend_desc(state)}},
			},
		)
	}
	return shader.pipelines[state]
}

SHADER_BUILD_DIR :: ".sucata/shaders/"

resolve_shader_path :: proc(shader_path: string) -> string {
	if !strings.has_suffix(shader_path, ".glsl") {
		return strings.clone(shader_path)
	}

	relative := strings.trim_prefix(shader_path, "src://")
	relative = strings.trim_suffix(relative, ".glsl")
	return fmt.aprintf("src://%s%s.schd", SHADER_BUILD_DIR, relative)
}

init_shader :: proc(shader_path: string) -> (u32, bool) {
	shader_id := shader_name_to_32(shader_path)

	if _, exists := custom_shaders[shader_id]; exists {
		return shader_id, true
	}

	schd_path := resolve_shader_path(shader_path)
	defer delete(schd_path)

	schd_data, ok, is_asset := get_shader_from_path(schd_path)
	defer {
		if !is_asset {
			delete(schd_data)
		}
	}
	if !ok {
		common.print_warning(
			"Failed to read built shader %s for %s, run the game with sucata run or sucata build so the shader is compiled",
			schd_path,
			shader_path,
		)
		return 0, false
	}

	shader, layout, shader_ok := create_shader_from_schd(schd_data)
	if !shader_ok {
		common.print_warning(
			"Shader %s has no program for the %v backend, build it again with sucata run or sucata build",
			shader_path,
			sg.query_backend(),
		)
		return 0, false
	}

	custom := CustomShader {
		layout          = layout,
		shader          = shader,
		attributes_size = get_shader_vertex_size(layout.attributes),
	}
	for block, slot in layout.blocks {
		custom.uniform_sizes[slot] = block.size
		custom.uniform_total += block.size
		for member in block.members {
			if member.name != MVP_UNIFORM {
				custom.per_draw_args = true
			}
		}
	}
	for view, slot in layout.views {
		if view.used && slot > 0 {
			custom.per_draw_args = true
		}
	}
	custom_shaders[shader_id] = custom

	return shader_id, true
}

destroy_shaders :: proc() {
	for _, shader in custom_shaders {
		destroy_custom_shader(shader)
	}
	clear(&custom_shaders)
	delete(custom_shaders)
}

shader_path_from_build :: proc(schd_path: string) -> (string, bool) {
	prefix := "src://" + SHADER_BUILD_DIR
	if !strings.has_prefix(schd_path, prefix) || !strings.has_suffix(schd_path, ".schd") {
		return "", false
	}
	relative := strings.trim_suffix(strings.trim_prefix(schd_path, prefix), ".schd")
	return fmt.tprintf("src://%s.glsl", relative), true
}

@(private = "file")
destroy_custom_shader :: proc(shader: CustomShader) {
	for attr in shader.attributes {
		if len(attr.name) > 0 {
			delete(attr.name)
		}
	}
	for view in shader.views {
		delete(view.name)
	}
	for sampler in shader.samplers {
		delete(sampler.name)
	}
	for block in shader.blocks {
		for member in block.members {
			delete(member.name)
		}
		delete(block.members)
	}
	shader := shader
	destroy_pipelines(&shader.pipelines)
	sg.destroy_shader(shader.shader)
}

reload_shader :: proc(shader_path: string) -> bool {
	shader_id := shader_name_to_32(shader_path)
	old, existed := custom_shaders[shader_id]
	if !existed {
		return false
	}
	delete_key(&custom_shaders, shader_id)

	if _, ok := init_shader(shader_path); !ok {
		custom_shaders[shader_id] = old
		return false
	}

	destroy_custom_shader(old)
	return true
}
