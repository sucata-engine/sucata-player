package core

import "../common"
import "core:math"
import "core:strings"
import "core:unicode/utf8"
import sapp "shared:sokol/app"
import sg "shared:sokol/gfx"
import sgl "shared:sokol/gl"
import shelpers "shared:sokol/helpers"
import mu "vendor:microui"
import stbt "vendor:stb/truetype"

mu_ctx: mu.Context

mu_root_open: bool
mu_open_container_depth: int

mu_bool_state: map[string]^bool
mu_real_state: map[string]^mu.Real

MU_TEXTBOX_CAPACITY :: 256
Mu_Textbox_State :: struct {
	buf: [MU_TEXTBOX_CAPACITY]u8,
	len: int,
}
mu_text_state: map[string]^Mu_Textbox_State

MU_ATLAS_WIDTH :: mu.DEFAULT_ATLAS_WIDTH
MU_ATLAS_HEIGHT :: mu.DEFAULT_ATLAS_HEIGHT + LATIN1_ATLAS_HEIGHT

mu_atlas_image: sg.Image
mu_atlas_view: sg.View
mu_atlas_sampler: sg.Sampler
mu_pipeline: sgl.Pipeline

init_microui :: proc() {
	mu.init(&mu_ctx)
	mu_ctx.text_width = microui_text_width
	mu_ctx.text_height = microui_text_height

	sgl.setup(
		{
			depth_format = .NONE,
			logger = sgl.Logger(shelpers.logger(&DEFAULT_CONTEXT)),
			allocator = sgl.Allocator(shelpers.allocator(&DEFAULT_CONTEXT)),
		},
	)

	microui_upload_atlas()

	mu_pipeline = sgl.make_pipeline(
		{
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
}

microui_upload_atlas :: proc() {
	pixel_count := MU_ATLAS_WIDTH * MU_ATLAS_HEIGHT
	atlas_rgba := make([]u8, pixel_count * 4)
	defer delete(atlas_rgba)

	default_count := len(mu.default_atlas_alpha)
	for i in 0 ..< pixel_count {
		atlas_rgba[i * 4 + 0] = 255
		atlas_rgba[i * 4 + 1] = 255
		atlas_rgba[i * 4 + 2] = 255
		atlas_rgba[i * 4 + 3] = i < default_count ? mu.default_atlas_alpha[i] : latin1_atlas_alpha[i - default_count]
	}

	mu_atlas_image = sg.make_image(
		{
			width = MU_ATLAS_WIDTH,
			height = MU_ATLAS_HEIGHT,
			pixel_format = .RGBA8,
			data = {ptr = &atlas_rgba[0], size = uint(len(atlas_rgba))},
		},
	)
	mu_atlas_view = sg.make_view({texture = {image = mu_atlas_image}})
	mu_atlas_sampler = sg.make_sampler(
		{
			min_filter = .NEAREST,
			mag_filter = .NEAREST,
			wrap_u = .CLAMP_TO_EDGE,
			wrap_v = .CLAMP_TO_EDGE,
		},
	)
}

shutdown_microui :: proc() {
	for id, ptr in mu_bool_state {
		delete(id)
		free(ptr)
	}
	delete(mu_bool_state)

	for id, ptr in mu_real_state {
		delete(id)
		free(ptr)
	}
	delete(mu_real_state)

	for id, ptr in mu_text_state {
		delete(id)
		free(ptr)
	}
	delete(mu_text_state)

	unload_ui_fonts()
	unload_ui_faces()

	sgl.destroy_pipeline(mu_pipeline)

	sg.destroy_sampler(mu_atlas_sampler)
	sg.destroy_view(mu_atlas_view)
	sg.destroy_image(mu_atlas_image)

	sgl.shutdown()
}

microui_begin_frame :: proc() {
	mu.begin(&mu_ctx)
}

microui_end_frame :: proc() {
	if mu_root_open {
		mu.end_window(&mu_ctx)
		mu_root_open = false
	}
	mu.end(&mu_ctx)
}

microui_guard_draw_step :: proc() -> bool {
	if !is_draw_step {
		common.print_error("sucata.ui: draw_* functions can only be called inside a behaviour's draw(state) function")
		return false
	}
	return true
}

microui_ensure_root :: proc() {
	if mu_open_container_depth > 0 || mu_root_open {
		return
	}
	if microui_root_begin() {
		mu_root_open = true
	}
}

Ui_View :: struct {
	x, y, width, height: i32,
	logical_width:       f32,
	logical_height:      f32,
	scale:               f32,
}

ui_view: Ui_View

get_ui_view :: proc() -> Ui_View {
	screen_width := sapp.width()
	screen_height := sapp.height()

	if windowConfig.keep_aspect > 0 {
		x, y, w, h: i32
		if windowConfig.keep_aspect == 2 {
			x, y, w, h = get_game_screen_crop(screen_width, screen_height)
		} else {
			x, y, w, h = get_game_screen(screen_width, screen_height)
		}
		if w > 0 && h > 0 {
			logical_width := f32(windowConfig.width)
			return {x, y, w, h, logical_width, f32(windowConfig.height), f32(w) / logical_width}
		}
	}

	dpi := sapp.dpi_scale()
	scale := dpi > 0 ? dpi : 1.0
	return {0, 0, screen_width, screen_height, f32(screen_width) / scale, f32(screen_height) / scale, scale}
}

ui_snap :: proc(value: f32) -> f32 {
	return math.round(value * ui_view.scale) / ui_view.scale
}

microui_render :: proc() {
	trim_ui_fonts()
	ui_view = get_ui_view()
	scale := ui_view.scale

	sgl.push_pipeline()
	sgl.load_pipeline(mu_pipeline)

	sgl.viewport(ui_view.x, ui_view.y, ui_view.width, ui_view.height, true)
	sgl.matrix_mode_projection()
	sgl.load_identity()
	sgl.ortho(0, ui_view.logical_width, ui_view.logical_height, 0, -1, 1)
	sgl.matrix_mode_modelview()
	sgl.load_identity()

	sgl.enable_texture()
	sgl.texture(mu_atlas_view, mu_atlas_sampler)
	sgl.scissor_rect(ui_view.x, ui_view.y, ui_view.width, ui_view.height, true)

	cmd: ^mu.Command
	for mu.next_command(&mu_ctx, &cmd) {
		#partial switch v in cmd.variant {
		case ^mu.Command_Rect:
			microui_draw_atlas_rect(v.rect, mu.default_atlas[mu.DEFAULT_ATLAS_WHITE], v.color)

		case ^mu.Command_Text:
			microui_draw_text(v.str, v.pos, v.color, v.font)

		case ^mu.Command_Icon:
			microui_draw_icon(v.id, v.rect, v.color)

		case ^mu.Command_Clip:
			sgl.scissor_rect(
				ui_view.x + i32(math.round(f32(v.rect.x) * scale)),
				ui_view.y + i32(math.round(f32(v.rect.y) * scale)),
				i32(math.ceil(f32(v.rect.w) * scale)),
				i32(math.ceil(f32(v.rect.h) * scale)),
				true,
			)
		}
	}

	sgl.scissor_rect(ui_view.x, ui_view.y, ui_view.width, ui_view.height, true)
	sgl.disable_texture()

	sgl.pop_pipeline()

	sgl.draw()
}

microui_draw_atlas_rect :: proc(dst: mu.Rect, src: mu.Rect, color: mu.Color) {
	x0 := ui_snap(f32(dst.x))
	y0 := ui_snap(f32(dst.y))
	x1 := dst.w > 0 ? max(ui_snap(f32(dst.x + dst.w)), x0 + 1 / ui_view.scale) : x0
	y1 := dst.h > 0 ? max(ui_snap(f32(dst.y + dst.h)), y0 + 1 / ui_view.scale) : y0

	microui_draw_quad(
		{x0, y0, x1, y1},
		{
			f32(src.x) / MU_ATLAS_WIDTH,
			f32(src.y) / MU_ATLAS_HEIGHT,
			f32(src.x + src.w) / MU_ATLAS_WIDTH,
			f32(src.y + src.h) / MU_ATLAS_HEIGHT,
		},
		color,
	)
}

microui_draw_quad :: proc(corners: [4]f32, uv: [4]f32, color: mu.Color) {
	sgl.begin_quads()
	sgl.v2f_t2f_c4b(corners[0], corners[1], uv[0], uv[1], color.r, color.g, color.b, color.a)
	sgl.v2f_t2f_c4b(corners[2], corners[1], uv[2], uv[1], color.r, color.g, color.b, color.a)
	sgl.v2f_t2f_c4b(corners[2], corners[3], uv[2], uv[3], color.r, color.g, color.b, color.a)
	sgl.v2f_t2f_c4b(corners[0], corners[3], uv[0], uv[3], color.r, color.g, color.b, color.a)
	sgl.end()
}

microui_draw_text :: proc(text: string, pos: mu.Vec2, color: mu.Color, mu_font: mu.Font) {
	scale := microui_scale_from_font(mu_font)
	face_id := microui_face_from_font(mu_font)
	if ui_face(face_id) != nil {
		microui_draw_face_text(face_id, text, pos, color, scale * MU_DEFAULT_TEXT_HEIGHT)
		return
	}

	pixel_scale := scale * ui_view.scale
	font: ^Ui_Font
	if abs(pixel_scale - 1) > 0.01 {
		font = ui_font(0, UI_FONT_EM * pixel_scale)
	}
	if font != nil {
		sgl.texture(font.view, mu_atlas_sampler)
		defer sgl.texture(mu_atlas_view, mu_atlas_sampler)
		microui_draw_font_text(font, text, pos, color, scale)
		return
	}

	dst_pos := pos
	for ch in text {
		src := microui_glyph(ch)
		w := i32(f32(src.w) * scale)
		h := i32(f32(src.h) * scale)
		microui_draw_atlas_rect(mu.Rect{dst_pos.x, dst_pos.y, w, h}, src, color)
		dst_pos.x += w
	}
}

microui_draw_face_text :: proc(face_id: int, text: string, pos: mu.Vec2, color: mu.Color, size: f32) {
	face := ui_face(face_id)
	font := ui_font(face_id, size * ui_view.scale)
	if font == nil {
		return
	}
	sgl.texture(font.view, mu_atlas_sampler)
	defer sgl.texture(mu_atlas_view, mu_atlas_sampler)

	pixel := 1 / ui_view.scale
	baseline := ui_snap(f32(pos.y) + face.ascent / face.height * size)
	pen := f32(pos.x)
	for ch in text {
		char, ok := ui_font_char(font, ch)
		if !ok {
			char, _ = ui_font_char(font, '?')
		}
		microui_draw_baked_char(font, char, ui_snap(pen) + char.xoff * pixel, baseline + char.yoff * pixel, color)
		pen += ui_face_advance(face, ch) * size
	}
}

microui_draw_baked_char :: proc(font: ^Ui_Font, char: stbt.bakedchar, x, y: f32, color: mu.Color) {
	pixel := 1 / ui_view.scale
	microui_draw_quad(
		{x, y, x + f32(char.x1 - char.x0) * pixel, y + f32(char.y1 - char.y0) * pixel},
		{
			f32(char.x0) / font.atlas_size,
			f32(char.y0) / font.atlas_size,
			f32(char.x1) / font.atlas_size,
			f32(char.y1) / font.atlas_size,
		},
		color,
	)
}

microui_draw_font_text :: proc(font: ^Ui_Font, text: string, pos: mu.Vec2, color: mu.Color, scale: f32) {
	pixel := 1 / ui_view.scale
	baseline := ui_snap(f32(pos.y) + UI_FONT_BASELINE * scale)
	pen := pos.x
	for ch in text {
		cell := i32(f32(microui_glyph(ch).w) * scale)
		char, ok := ui_font_char(font, ch)
		if !ok {
			char, _ = ui_font_char(font, '?')
		}
		x := ui_snap(f32(pen) + (f32(cell) - char.xadvance * pixel) / 2) + char.xoff * pixel
		microui_draw_baked_char(font, char, x, baseline + char.yoff * pixel, color)
		pen += cell
	}
}

microui_draw_icon :: proc(id: mu.Icon, rect: mu.Rect, color: mu.Color) {
	src := mu.default_atlas[int(id)]
	x := rect.x + (rect.w - src.w) / 2
	y := rect.y + (rect.h - src.h) / 2
	microui_draw_atlas_rect(mu.Rect{x, y, src.w, src.h}, src, color)
}

microui_handle_event :: proc(event: ^sapp.Event) {
	x, y := window_to_game(event.mouse_x, event.mouse_y)

	#partial switch event.type {
	case .MOUSE_MOVE:
		mu.input_mouse_move(&mu_ctx, i32(x), i32(y))

	case .MOUSE_DOWN:
		btn := microui_mouse_button(event.mouse_button)
		if btn, ok := btn.?; ok {
			mu.input_mouse_down(&mu_ctx, i32(x), i32(y), btn)
		}

	case .MOUSE_UP:
		btn := microui_mouse_button(event.mouse_button)
		if btn, ok := btn.?; ok {
			mu.input_mouse_up(&mu_ctx, i32(x), i32(y), btn)
		}

	case .MOUSE_SCROLL:
		mu.input_scroll(&mu_ctx, i32(event.scroll_x), i32(-event.scroll_y))

	case .KEY_DOWN:
		key := microui_key(event.key_code)
		if key, ok := key.?; ok {
			mu.input_key_down(&mu_ctx, key)
		}

	case .KEY_UP:
		key := microui_key(event.key_code)
		if key, ok := key.?; ok {
			mu.input_key_up(&mu_ctx, key)
		}

	case .CHAR:
		buf, n := utf8.encode_rune(rune(event.char_code))
		mu.input_text(&mu_ctx, string(buf[:n]))
	}
}

microui_mouse_button :: proc(btn: sapp.Mousebutton) -> Maybe(mu.Mouse) {
	#partial switch btn {
	case .LEFT:
		return .LEFT
	case .RIGHT:
		return .RIGHT
	case .MIDDLE:
		return .MIDDLE
	}
	return nil
}

MU_DEFAULT_TEXT_HEIGHT :: 18 
MU_FONT_SCALE_FIXED_POINT :: 1000
MU_FONT_FACE_SHIFT :: 24

Mu_Style :: struct {
	x, y, width, height: Maybe(f32),
	text_size:           Maybe(f32),
	font:                Maybe(string),
	color:               Maybe(mu.Color),
	background_color:    Maybe(mu.Color),
	border_color:        Maybe(mu.Color),
}

microui_font_for_scale :: proc(scale: f32, face: int = -1) -> mu.Font {
	face_bits := uintptr(face + 1) << MU_FONT_FACE_SHIFT
	scale_limit := i32(1) << MU_FONT_FACE_SHIFT - 1
	return mu.Font(face_bits | uintptr(clamp(i32(scale * MU_FONT_SCALE_FIXED_POINT), 1, scale_limit)))
}

microui_face_from_font :: proc(font: mu.Font) -> int {
	face := int(uintptr(font) >> MU_FONT_FACE_SHIFT) - 1
	return face >= 0 ? face : ui_default_face
}

microui_scale_from_font :: proc(font: mu.Font) -> f32 {
	v := uintptr(font) & (1 << MU_FONT_FACE_SHIFT - 1)
	if v == 0 do return 1.0
	return f32(v) / MU_FONT_SCALE_FIXED_POINT
}

microui_text_width :: proc(font: mu.Font, text: string) -> i32 {
	scale := microui_scale_from_font(font)
	if face := ui_face(microui_face_from_font(font)); face != nil {
		total: f32
		for ch in text {
			total += ui_face_advance(face, ch)
		}
		return i32(math.ceil(total * scale * MU_DEFAULT_TEXT_HEIGHT))
	}
	width: i32
	for ch in text {
		width += i32(f32(microui_glyph(ch).w) * scale)
	}
	return width
}

microui_text_height :: proc(font: mu.Font) -> i32 {
	scale := microui_scale_from_font(font)
	return i32(f32(MU_DEFAULT_TEXT_HEIGHT) * scale)
}

microui_lighten :: proc(c: mu.Color, amount: int) -> mu.Color {
	return mu.Color {
		u8(clamp(int(c.r) + amount, 0, 255)),
		u8(clamp(int(c.g) + amount, 0, 255)),
		u8(clamp(int(c.b) + amount, 0, 255)),
		c.a,
	}
}

microui_apply_style :: proc(style: Mu_Style) -> mu.Style {
	backup := mu_ctx.style^

	x, xok := style.x.?
	y, yok := style.y.?
	w, wok := style.width.?
	h, hok := style.height.?
	if xok && yok && wok && hok {
		mu.layout_set_next(&mu_ctx, mu.Rect{i32(x), i32(y), i32(w), i32(h)}, false)
	}

	text_size, has_size := style.text_size.?
	path, has_font := style.font.?
	if has_size || has_font {
		size := has_size ? text_size : MU_DEFAULT_TEXT_HEIGHT
		mu_ctx.style.font = microui_font_for_scale(size / MU_DEFAULT_TEXT_HEIGHT, has_font ? load_ui_face(path) : -1)
	}

	if c, ok := style.color.?; ok {
		mu_ctx.style.colors[.TEXT] = c
	}

	if bg, ok := style.background_color.?; ok {
		mu_ctx.style.colors[.BUTTON] = bg
		mu_ctx.style.colors[.BUTTON_HOVER] = microui_lighten(bg, 20)
		mu_ctx.style.colors[.BUTTON_FOCUS] = microui_lighten(bg, 40)
		mu_ctx.style.colors[.BASE] = bg
		mu_ctx.style.colors[.BASE_HOVER] = microui_lighten(bg, 5)
		mu_ctx.style.colors[.BASE_FOCUS] = microui_lighten(bg, 10)
	}

	if bc, ok := style.border_color.?; ok {
		mu_ctx.style.colors[.BORDER] = bc
	}

	return backup
}

microui_restore_style :: proc(backup: mu.Style) {
	mu_ctx.style^ = backup
}

microui_window_begin :: proc(
	title: string,
	x, y, width, height: f32,
	transparent := false,
	movable := true,
	resizable := true,
	color: Maybe(mu.Color) = nil,
	background_color: Maybe(mu.Color) = nil,
	border_color: Maybe(mu.Color) = nil,
) -> bool {
	if !microui_guard_draw_step() do return false

	opt: mu.Options = {}
	if transparent do opt += {.NO_FRAME}
	if !resizable do opt += {.NO_RESIZE}

	backup := mu_ctx.style^
	if c, ok := color.?; ok {
		mu_ctx.style.colors[.TEXT] = c
		mu_ctx.style.colors[.TITLE_TEXT] = c
	}
	if bg, ok := background_color.?; ok {
		mu_ctx.style.colors[.WINDOW_BG] = bg
	}
	if bc, ok := border_color.?; ok {
		mu_ctx.style.colors[.BORDER] = bc
	}

	open := mu.begin_window(&mu_ctx, title, mu.Rect{i32(x), i32(y), i32(width), i32(height)}, opt)
	mu_ctx.style^ = backup

	if open {
		mu_open_container_depth += 1

		if !movable {
			cnt := mu.get_current_container(&mu_ctx)
			cnt.rect.x = i32(x)
			cnt.rect.y = i32(y)
		}
	}

	return open
}

microui_window_end :: proc() {
	if !microui_guard_draw_step() do return

	mu.end_window(&mu_ctx)
	mu_open_container_depth -= 1
}

MU_ROOT_ID :: "__sucata_ui_root__"

microui_root_begin :: proc() -> bool {
	view := get_ui_view()
	width := view.logical_width
	height := view.logical_height

	open := mu.begin_window(
		&mu_ctx,
		MU_ROOT_ID,
		mu.Rect{0, 0, i32(width), i32(height)},
		{.NO_TITLE, .NO_RESIZE, .NO_SCROLL, .NO_CLOSE, .NO_FRAME},
	)

	if open {
		cnt := mu.get_current_container(&mu_ctx)
		cnt.rect = mu.Rect{0, 0, i32(width), i32(height)}
		cnt.zindex = 0
	}

	return open
}

microui_popup_open :: proc(name: string) {
	if !microui_guard_draw_step() do return
	mu.open_popup(&mu_ctx, name)
}

microui_popup_begin :: proc(name: string) -> bool {
	if !microui_guard_draw_step() do return false

	open := mu.begin_popup(&mu_ctx, name)
	if open {
		mu_open_container_depth += 1
	}
	return open
}

microui_label :: proc(text: string, style: Mu_Style = {}) {
	if !microui_guard_draw_step() do return
	microui_ensure_root()

	backup := microui_apply_style(style)
	defer microui_restore_style(backup)

	mu.layout_row(&mu_ctx, {-1}, mu_ctx.text_height(mu_ctx.style.font))
	mu.label(&mu_ctx, text)
}

microui_text :: proc(text: string, style: Mu_Style = {}) {
	if !microui_guard_draw_step() do return
	microui_ensure_root()

	backup := microui_apply_style(style)
	defer microui_restore_style(backup)

	mu.text(&mu_ctx, text)
}

microui_button :: proc(text: string, style: Mu_Style = {}) -> bool {
	if !microui_guard_draw_step() do return false
	microui_ensure_root()

	backup := microui_apply_style(style)
	defer microui_restore_style(backup)

	return .SUBMIT in mu.button(&mu_ctx, text)
}

microui_checkbox :: proc(id: string, label: string, style: Mu_Style = {}) -> (changed: bool, state: bool) {
	if !microui_guard_draw_step() do return
	microui_ensure_root()

	backup := microui_apply_style(style)
	defer microui_restore_style(backup)

	ptr, ok := mu_bool_state[id]
	if !ok {
		ptr = new(bool)
		mu_bool_state[strings.clone(id)] = ptr
	}

	res := mu.checkbox(&mu_ctx, label, ptr)
	changed = .CHANGE in res
	state = ptr^
	return
}

microui_slider :: proc(
	id: string,
	initial, low, high, step: f32,
	style: Mu_Style = {},
) -> (
	changed: bool,
	value: f32,
) {
	if !microui_guard_draw_step() do return
	microui_ensure_root()

	backup := microui_apply_style(style)
	defer microui_restore_style(backup)

	ptr, ok := mu_real_state[id]
	if !ok {
		ptr = new(mu.Real)
		ptr^ = initial
		mu_real_state[strings.clone(id)] = ptr
	}

	res := mu.slider(&mu_ctx, ptr, low, high, step)
	changed = .CHANGE in res
	value = ptr^
	return
}

microui_textbox :: proc(
	id: string,
	initial: string,
	style: Mu_Style = {},
	focused: Maybe(bool) = nil,
) -> (
	changed: bool,
	submitted: bool,
	text: string,
	is_focused: bool,
) {
	if !microui_guard_draw_step() do return
	microui_ensure_root()

	backup := microui_apply_style(style)
	defer microui_restore_style(backup)

	st, ok := mu_text_state[id]
	if !ok {
		st = new(Mu_Textbox_State)
		st.len = copy(st.buf[:], initial)
		mu_text_state[strings.clone(id)] = st
	}

	control := mu.get_id(&mu_ctx, uintptr(&st.buf[0]))
	if wants_focus, ok := focused.?; ok do microui_set_textbox_focus(control, st.len, wants_focus)

	res := mu.textbox(&mu_ctx, st.buf[:], &st.len)
	is_focused = mu_ctx.focus_id == control
	changed = .CHANGE in res
	submitted = .SUBMIT in res
	text = string(st.buf[:st.len])
	return
}

@(private = "file")
microui_set_textbox_focus :: proc(control: mu.Id, length: int, wants_focus: bool) {
	has_focus := mu_ctx.focus_id == control
	if has_focus == wants_focus do return
	if !wants_focus {
		mu.set_focus(&mu_ctx, 0)
		return
	}
	mu.set_focus(&mu_ctx, control)
	mu_ctx.textbox_state.id = u64(control)
	mu_ctx.textbox_state.selection = {length, length}
}

microui_header :: proc(text: string, expanded: bool = false, style: Mu_Style = {}) -> bool {
	if !microui_guard_draw_step() do return false
	microui_ensure_root()

	backup := microui_apply_style(style)
	defer microui_restore_style(backup)

	opt: mu.Options = {}
	if expanded do opt += {.EXPANDED}

	return .ACTIVE in mu.header(&mu_ctx, text, opt)
}

microui_treenode_begin :: proc(text: string, expanded: bool = false, style: Mu_Style = {}) -> bool {
	if !microui_guard_draw_step() do return false
	microui_ensure_root()

	backup := microui_apply_style(style)
	defer microui_restore_style(backup)

	opt: mu.Options = {}
	if expanded do opt += {.EXPANDED}

	return .ACTIVE in mu.begin_treenode(&mu_ctx, text, opt)
}

microui_treenode_end :: proc() {
	if !microui_guard_draw_step() do return
	mu.end_treenode(&mu_ctx)
}

microui_layout_row :: proc(widths: []i32, height: i32 = 0) {
	if !microui_guard_draw_step() do return
	microui_ensure_root()

	mu.layout_row(&mu_ctx, widths, height)
}

microui_layout_begin_column :: proc() {
	if !microui_guard_draw_step() do return
	microui_ensure_root()

	mu.layout_begin_column(&mu_ctx)
}

microui_layout_end_column :: proc() {
	if !microui_guard_draw_step() do return
	mu.layout_end_column(&mu_ctx)
}

microui_key :: proc(key: sapp.Keycode) -> Maybe(mu.Key) {
	#partial switch key {
	case .LEFT_SHIFT, .RIGHT_SHIFT:
		return .SHIFT
	case .LEFT_CONTROL, .RIGHT_CONTROL:
		return .CTRL
	case .LEFT_ALT, .RIGHT_ALT:
		return .ALT
	case .BACKSPACE:
		return .BACKSPACE
	case .DELETE:
		return .DELETE
	case .ENTER:
		return .RETURN
	case .LEFT:
		return .LEFT
	case .RIGHT:
		return .RIGHT
	case .HOME:
		return .HOME
	case .END:
		return .END
	case .A:
		return .A
	case .X:
		return .X
	case .C:
		return .C
	case .V:
		return .V
	}
	return nil
}
