package graphics

import sg "shared:sokol/gfx"

Offscreen :: struct {
	color_img:      sg.Image,
	color_att_view: sg.View,
	color_tex_view: sg.View,
	width:          i32,
	height:         i32,
}

create_offscreen :: proc(width, height: i32) -> Offscreen {
	color_img := sg.make_image(
		{usage = {color_attachment = true}, width = width, height = height, sample_count = 1},
	)

	color_att_view := sg.make_view({color_attachment = {image = color_img}})

	color_tex_view := sg.make_view({texture = {image = color_img}})

	return Offscreen {
		color_img = color_img,
		color_att_view = color_att_view,
		color_tex_view = color_tex_view,
		width = width,
		height = height,
	}
}

shutdown_offscreen :: proc(offscreen: ^Offscreen) {
	sg.destroy_view(offscreen.color_att_view)
	sg.destroy_view(offscreen.color_tex_view)
	sg.destroy_image(offscreen.color_img)
}
