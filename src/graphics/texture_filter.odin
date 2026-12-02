package graphics

import sg "shared:sokol/gfx"

MAX_MIP_LEVELS :: 16

texture_filter_linear := false
texture_mipmaps := false

texture_filter :: proc() -> sg.Filter {
	if texture_filter_linear {
		return sg.Filter.LINEAR
	}
	return sg.Filter.NEAREST
}

texture_mipmap_filter :: proc() -> sg.Filter {
	if texture_filter_linear && texture_mipmaps {
		return sg.Filter.LINEAR
	}
	return sg.Filter.NEAREST
}

mip_level_count :: proc(w, h: i32) -> i32 {
	levels: i32 = 1
	mw, mh := w, h
	for (mw > 1 || mh > 1) && levels < MAX_MIP_LEVELS {
		mw = max(1, mw / 2)
		mh = max(1, mh / 2)
		levels += 1
	}
	return levels
}

build_mip_chain :: proc(pixels: [^]u8, w, h: i32) -> (data: []u8, levels: i32) {
	levels = mip_level_count(w, h)
	total := 0
	mw, mh := w, h
	for _ in 0 ..< levels {
		total += int(mw) * int(mh) * 4
		mw = max(1, mw / 2)
		mh = max(1, mh / 2)
	}

	data = make([]u8, total)
	copy(data, pixels[:int(w) * int(h) * 4])

	src_offset := 0
	dst_offset := int(w) * int(h) * 4
	sw, sh := w, h
	for _ in 1 ..< levels {
		dw, dh := max(1, sw / 2), max(1, sh / 2)
		src := data[src_offset:]
		dst := data[dst_offset:]
		for y in 0 ..< dh {
			y0 := min(y * 2, sh - 1)
			y1 := min(y * 2 + 1, sh - 1)
			for x in 0 ..< dw {
				x0 := min(x * 2, sw - 1)
				x1 := min(x * 2 + 1, sw - 1)
				taps := [4]int {
					(int(y0) * int(sw) + int(x0)) * 4,
					(int(y0) * int(sw) + int(x1)) * 4,
					(int(y1) * int(sw) + int(x0)) * 4,
					(int(y1) * int(sw) + int(x1)) * 4,
				}
				alpha_sum: u32 = 0
				color_sum: [3]u32
				for tap in taps {
					a := u32(src[tap + 3])
					alpha_sum += a
					color_sum[0] += u32(src[tap + 0]) * a
					color_sum[1] += u32(src[tap + 1]) * a
					color_sum[2] += u32(src[tap + 2]) * a
				}
				out := (int(y) * int(dw) + int(x)) * 4
				if alpha_sum > 0 {
					dst[out + 0] = u8((color_sum[0] + alpha_sum / 2) / alpha_sum)
					dst[out + 1] = u8((color_sum[1] + alpha_sum / 2) / alpha_sum)
					dst[out + 2] = u8((color_sum[2] + alpha_sum / 2) / alpha_sum)
				} else {
					c0, c1, c2: u32
					for tap in taps {
						c0 += u32(src[tap + 0])
						c1 += u32(src[tap + 1])
						c2 += u32(src[tap + 2])
					}
					dst[out + 0] = u8(c0 / 4)
					dst[out + 1] = u8(c1 / 4)
					dst[out + 2] = u8(c2 / 4)
				}
				dst[out + 3] = u8((alpha_sum + 2) / 4)
			}
		}
		src_offset = dst_offset
		dst_offset += int(dw) * int(dh) * 4
		sw, sh = dw, dh
	}
	return
}
