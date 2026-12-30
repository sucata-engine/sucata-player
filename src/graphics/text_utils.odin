package graphics

import "../common"
import "core:strings"
import "core:unicode/utf8"

calculate_text_width :: proc(text: string, font: ^Font, scale: [2]f32) -> f32 {
	width: f32 = 0
	i := 0
	if font == nil {
		return 0
	}

	for i < len(text) {
		r, size := utf8.decode_rune(text[i:])
		i += size

		if r < 32 || r > 255 {
			continue
		}

		char_index := int(r) - 32
		if char_index < 0 || char_index >= len(font.char_data) {
			continue
		}
		baked_char := font.char_data[char_index]
		width += f32(baked_char.xadvance) * scale[0]
	}
	return width
}

widest_line :: proc(lines: []string, font: ^Font, scale: [2]f32) -> f32 {
	widest: f32 = 0
	for line in lines {
		width := calculate_text_width(line, font, scale)
		if abs(width) > abs(widest) {
			widest = width
		}
	}
	return widest
}

calculate_alignment_offset :: proc(
	line_width: f32,
	max_width: f32,
	align: common.TextAlign,
) -> f32 {

	if max_width <= 0 {
		switch align {
		case .Left:
			return 0
		case .Center:
			return -line_width / 2
		case .Right:
			return -line_width
		}
		return 0
	}

	switch align {
	case .Left:
		return 0
	case .Center:
		return (max_width * 0.5) - (line_width * 0.5)
	case .Right:
		return max_width - line_width
	}

	return 0
}

glyph_advance :: #force_inline proc(r: rune, font: ^Font, scale: f32) -> f32 {
	index := int(r) - 32
	if index < 0 || index >= len(font.char_data) {
		return 0
	}
	return font.char_data[index].xadvance * scale
}

wrap_text :: proc(text: string, font: ^Font, scale: [2]f32, max_width: f32) -> [dynamic]string {
	lines := make([dynamic]string)
	rest := text
	for {
		end := strings.index_byte(rest, '\n')
		wrap_paragraph(&lines, end >= 0 ? rest[:end] : rest, font, scale, max_width)
		if end < 0 {
			break
		}
		rest = rest[end + 1:]
	}
	return lines
}

@(private = "file")
wrap_paragraph :: proc(
	lines: ^[dynamic]string,
	text: string,
	font: ^Font,
	scale: [2]f32,
	max_width: f32,
) {
	if max_width <= 0 {
		append(lines, text)
		return
	}

	line_start := 0
	last_space := -1
	width: f32 = 0
	i := 0
	for i < len(text) {
		r, size := utf8.decode_rune(text[i:])
		position := i
		i += size
		advance := glyph_advance(r, font, scale[0])

		if width + advance <= max_width || position == line_start {
			width += advance
			if r == ' ' {
				last_space = position
			}
			continue
		}

		if r == ' ' {
			append(lines, text[line_start:position])
			line_start = i
			width = 0
		} else if last_space > line_start {
			append(lines, text[line_start:last_space])
			line_start = last_space + 1
			width = calculate_text_width(text[line_start:i], font, scale)
		} else {
			append(lines, text[line_start:position])
			line_start = position
			width = advance
		}
		last_space = -1
	}
	append(lines, text[line_start:])
}
