package core

import "../common"
import "../filesystem"
import "core:math"
import "core:strings"
import sg "shared:sokol/gfx"
import stbt "vendor:stb/truetype"

UI_FONT_EM :: 11
UI_FONT_BASELINE :: 13
UI_FONT_FIRST_CHAR :: 32
UI_FONT_CHAR_COUNT :: 224
MAX_UI_FONTS :: 16

UI_FONT_ATLAS_SIZES := [?]i32{256, 512, 1024, 2048, 4096}

ui_font_data := #load("microui_font.ttf")

Ui_Font :: struct {
	image:      sg.Image,
	view:       sg.View,
	atlas_size: f32,
	chars:      [UI_FONT_CHAR_COUNT]stbt.bakedchar,
}

Ui_Face :: struct {
	data:   []byte,
	info:   stbt.fontinfo,
	ascent: f32,
	height: f32,
}

Ui_Font_Key :: struct {
	face: int,
	size: i32,
}

ui_faces: [dynamic]Ui_Face
ui_face_ids: map[string]int
ui_default_face: int
ui_fonts: map[Ui_Font_Key]^Ui_Font

ui_face :: proc(id: int) -> ^Ui_Face {
	return id > 0 && id <= len(ui_faces) ? &ui_faces[id - 1] : nil
}

load_ui_face :: proc(path: string) -> int {
	if path == "" {
		return 0
	}
	if id, ok := ui_face_ids[path]; ok {
		return id
	}

	face: Ui_Face
	id := 0
	if asset, ok := filesystem.get_asset(path); !ok || len(asset) == 0 {
		common.print_error("sucata.ui: font '%s' not found", path)
	} else {
		face.data = make([]byte, len(asset))
		copy(face.data, asset)
		if stbt.InitFont(&face.info, raw_data(face.data), 0) {
			ascent, descent, line_gap: i32
			stbt.GetFontVMetrics(&face.info, &ascent, &descent, &line_gap)
			face.ascent = f32(ascent)
			face.height = f32(ascent - descent)
			append(&ui_faces, face)
			id = len(ui_faces)
		} else {
			delete(face.data)
			common.print_error("sucata.ui: could not read the font '%s'", path)
		}
	}
	ui_face_ids[strings.clone(path)] = id
	return id
}

set_ui_font :: proc(path: string) {
	ui_default_face = load_ui_face(path)
}

ui_face_advance :: proc(face: ^Ui_Face, ch: rune) -> f32 {
	index := ui_char_index(ch) or_else int('?') - UI_FONT_FIRST_CHAR
	advance, bearing: i32
	stbt.GetCodepointHMetrics(&face.info, rune(index + UI_FONT_FIRST_CHAR), &advance, &bearing)
	return f32(advance) / face.height
}

ui_font :: proc(face: int, size: f32) -> ^Ui_Font {
	key := Ui_Font_Key{face, i32(math.round(size * 4))}
	if font, ok := ui_fonts[key]; ok {
		return font
	}
	font := bake_ui_font(face, f32(key.size) / 4)
	ui_fonts[key] = font
	return font
}

@(private = "file")
bake_ui_font :: proc(face_id: int, size: f32) -> ^Ui_Font {
	data := ui_font_data
	pixel_height := size
	if face := ui_face(face_id); face != nil {
		data = face.data
	} else {
		info: stbt.fontinfo
		if !stbt.InitFont(&info, raw_data(ui_font_data), 0) {
			common.print_error("sucata.ui: could not read the built-in font")
			return nil
		}
		pixel_height = stbt.ScaleForMappingEmToPixels(&info, size) / stbt.ScaleForPixelHeight(&info, 1)
	}

	font := new(Ui_Font)
	for size in UI_FONT_ATLAS_SIZES {
		alpha := make([]u8, size * size)
		defer delete(alpha)
		result := stbt.BakeFontBitmap(
			raw_data(data),
			0,
			pixel_height,
			raw_data(alpha),
			size,
			size,
			UI_FONT_FIRST_CHAR,
			UI_FONT_CHAR_COUNT,
			raw_data(font.chars[:]),
		)
		if result <= 0 {
			continue
		}

		rgba := make([]u8, len(alpha) * 4)
		defer delete(rgba)
		for value, i in alpha {
			rgba[i * 4 + 0] = 255
			rgba[i * 4 + 1] = 255
			rgba[i * 4 + 2] = 255
			rgba[i * 4 + 3] = value
		}
		font.image = sg.make_image(
			{
				width = size,
				height = size,
				pixel_format = .RGBA8,
				data = {ptr = raw_data(rgba), size = uint(len(rgba))},
			},
		)
		font.view = sg.make_view({texture = {image = font.image}})
		font.atlas_size = f32(size)
		return font
	}

	free(font)
	return nil
}

trim_ui_fonts :: proc() {
	if len(ui_fonts) > MAX_UI_FONTS {
		unload_ui_fonts()
	}
}

unload_ui_fonts :: proc() {
	for _, font in ui_fonts {
		if font != nil {
			sg.destroy_view(font.view)
			sg.destroy_image(font.image)
			free(font)
		}
	}
	delete(ui_fonts)
	ui_fonts = nil
}

unload_ui_faces :: proc() {
	for face in ui_faces {
		delete(face.data)
	}
	delete(ui_faces)
	ui_faces = nil
	for path in ui_face_ids {
		delete(path)
	}
	delete(ui_face_ids)
	ui_face_ids = nil
	ui_default_face = 0
}

ui_char_index :: proc(ch: rune) -> (int, bool) {
	index := int(ch) - UI_FONT_FIRST_CHAR
	return index, index >= 0 && index < UI_FONT_CHAR_COUNT && (ch < 127 || ch >= LATIN1_FIRST)
}

ui_font_char :: proc(font: ^Ui_Font, ch: rune) -> (stbt.bakedchar, bool) {
	index, ok := ui_char_index(ch)
	return ok ? font.chars[index] : {}, ok
}
