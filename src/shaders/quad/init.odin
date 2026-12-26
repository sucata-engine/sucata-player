package shader_quad

import sg "shared:sokol/gfx"

load_rect_shader :: proc() -> sg.Shader {
	return sg.make_shader(quad_shader_desc(sg.query_backend()))
}

load_rect_premultiplied_shader :: proc() -> sg.Shader {
	return sg.make_shader(quad_premultiplied_shader_desc(sg.query_backend()))
}
