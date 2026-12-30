package core

import "../common"
import "core:math"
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

ui_fonts: map[i32]^Ui_Font

ui_font :: proc(em_pixels: f32) -> ^Ui_Font {
	key := i32(math.round(em_pixels * 4))
	if font, ok := ui_fonts[key]; ok {
		return font
	}
	font := bake_ui_font(f32(key) / 4)
	ui_fonts[key] = font
	return font
}

@(private = "file")
bake_ui_font :: proc(em_pixels: f32) -> ^Ui_Font {
	info: stbt.fontinfo
	if !stbt.InitFont(&info, raw_data(ui_font_data), 0) {
		common.print_error("sucata.ui: could not read the built-in font")
		return nil
	}
	pixel_height := stbt.ScaleForMappingEmToPixels(&info, em_pixels) / stbt.ScaleForPixelHeight(&info, 1)

	font := new(Ui_Font)
	for size in UI_FONT_ATLAS_SIZES {
		alpha := make([]u8, size * size)
		defer delete(alpha)
		result := stbt.BakeFontBitmap(
			raw_data(ui_font_data),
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

ui_font_char :: proc(font: ^Ui_Font, ch: rune) -> (stbt.bakedchar, bool) {
	index := int(ch) - UI_FONT_FIRST_CHAR
	if index < 0 || index >= UI_FONT_CHAR_COUNT || (ch >= 127 && ch < LATIN1_FIRST) {
		return {}, false
	}
	return font.chars[index], true
}
