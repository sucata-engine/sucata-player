package graphics

import "../filesystem"
import "core:strings"
import sg "shared:sokol/gfx"
import stbi "vendor:stb/image"

DEFAULT_IMAGE_KEY :: "__default__"

HOT_TEXTURE_USE_THRESHOLD_DEFAULT :: 300
hot_texture_use_threshold: int = HOT_TEXTURE_USE_THRESHOLD_DEFAULT

Image :: struct {
	width:     i32,
	height:    i32,
	view:      sg.View,
	use_count: int,
	hot:       bool,
	gpu_bytes: int,
}

images_loaded: map[string]Image = map[string]Image{}
images_used: map[string]bool = map[string]bool{}

load_default_image :: proc() {
	white_pixel: [4]u8 = {255, 255, 255, 255}
	default_image := sg.make_image(
		{
			width = 1,
			height = 1,
			pixel_format = .RGBA8,
			data = {ptr = &white_pixel[0], size = 4},
		},
	)
	images_loaded[DEFAULT_IMAGE_KEY] = Image {
		width  = 1,
		height = 1,
		view   = sg.make_view({texture = {image = default_image}}),
	}
}

load_image :: proc(_path: string) -> Image {
	if _path == "" {
		return images_loaded[DEFAULT_IMAGE_KEY]
	}

	if value, ok := images_loaded[_path]; ok {
		images_used[_path] = true
		value.use_count += 1
		if hot_texture_use_threshold > 0 && value.use_count >= hot_texture_use_threshold {
			value.hot = true
		}
		images_loaded[_path] = value
		return value
	}

	file_path := strings.clone(_path)
	w, h: i32
	pixels: [^]u8

	if asset_data, ok := filesystem.get_asset(file_path); ok && len(asset_data) > 0 {
		pixels = stbi.load_from_memory(raw_data(asset_data), i32(len(asset_data)), &w, &h, nil, 4)
		filesystem.release_asset(file_path)
	}

	if pixels == nil {
		delete(file_path)
		return images_loaded[DEFAULT_IMAGE_KEY]
	}

	image := sg.make_image(
		{
			width = w,
			height = h,
			pixel_format = .RGBA8,
			data = {ptr = pixels, size = uint(w * h * 4)},
		},
	)

	stbi.image_free(pixels)

	path_cstr := strings.clone_to_cstring(file_path)
	defer delete_cstring(path_cstr)
	view := sg.make_view({texture = {image = image}, label = path_cstr})
	logical_w, logical_h, has_logical := filesystem.get_image_size(file_path)
	if !has_logical {
		logical_w, logical_h = w, h
	}
	images_loaded[file_path] = Image {
		width     = logical_w,
		height    = logical_h,
		view      = view,
		gpu_bytes = int(w) * int(h) * 4,
	}
	images_used[file_path] = true
	return images_loaded[file_path]
}

preload_image :: proc(_path: string) {
	if _path == "" {
		return
	}
	load_image(_path)
	if image, ok := &images_loaded[_path]; ok {
		image.hot = true
	}
}

destroy_images :: proc() {
	for file_path, value in images_loaded {
		sg.destroy_image(sg.query_view_image(value.view))
		sg.destroy_view(value.view)
		if file_path != DEFAULT_IMAGE_KEY {
			delete(file_path)
		}
	}
	delete(images_loaded)
	delete(images_used)
	images_loaded = {}
	images_used = {}
}

destroy_image :: proc(file_path: string) {
	if file_path == DEFAULT_IMAGE_KEY {
		return
	}
	if value, ok := images_loaded[file_path]; ok {
		sg.destroy_image(sg.query_view_image(value.view))
		sg.destroy_view(value.view)
		delete_key(&images_used, file_path)
		owned_key, _ := delete_key(&images_loaded, file_path)
		delete(owned_key)
	}
}

destroy_unused_images :: proc() {
	unused := make([dynamic]string, context.temp_allocator)

	for file_path, &used in images_used {
		if used {
			used = false
			continue
		}
		if file_path == DEFAULT_IMAGE_KEY {
			continue
		}
		if image, ok := images_loaded[file_path]; ok && image.hot {
			continue
		}
		append(&unused, file_path)
	}

	for file_path in unused {
		destroy_image(file_path)
	}
}

reload_image :: proc(file_path: string) {
	image, loaded := images_loaded[file_path]
	destroy_image(file_path)
	filesystem.release_asset(file_path)
	if loaded && image.hot {
		preload_image(file_path)
	}
}

texture_stats :: proc() -> (count: int, bytes: int) {
	for _, image in images_loaded {
		count += 1
		bytes += image.gpu_bytes
	}
	return
}
