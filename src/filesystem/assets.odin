package filesystem

import "../common"
import "core:encoding/endian"
import "core:encoding/json"
import "core:os"
import "core:strings"
import "vendor:compress/lz4"

assets: ^common.Asset_Archive = nil
asset_index: map[string]int = {}

file_cache: map[string][]byte = {}

V2_PREFIX_SIZE :: 4 + 4 + 8

load_assets :: proc(asset_path: string) -> bool {
	handle, open_err := os.open(asset_path)
	if open_err != nil {
		return false
	}
	defer os.close(handle)

	prefix: [V2_PREFIX_SIZE]byte
	read_n, _ := os.read(handle, prefix[:])

	version := 1
	header_offset := 8
	header_size: u64

	if read_n >= V2_PREFIX_SIZE && string(prefix[:4]) == common.ASSETS_MAGIC {
		v, _ := endian.get_u32(prefix[4:8], .Little)
		version = int(v)
		if version != common.ASSETS_VERSION {
			common.print_error(
				"Unsupported assets archive version %d (expected %d)",
				version,
				common.ASSETS_VERSION,
			)
			return false
		}
		header_size, _ = endian.get_u64(prefix[8:16], .Little)
		header_offset = V2_PREFIX_SIZE
	} else if read_n >= 8 {
		header_size = (^u64)(raw_data(prefix[:8]))^
	} else {
		return false
	}

	file_size, size_err := os.file_size(handle)
	if size_err != nil ||
	   header_size == 0 ||
	   i64(header_size) > file_size - i64(header_offset) {
		return false
	}

	json_data := make([]byte, int(header_size))
	defer delete(json_data)
	if n, err := os.read_at(handle, json_data, i64(header_offset)); err != nil || n != len(json_data) {
		return false
	}

	entries: []common.Asset_Entry
	if json.unmarshal(json_data, &entries) != nil {
		return false
	}

	if version == 1 {
		for &entry in entries {
			entry.raw_size = entry.size
		}
	}

	assets = new(common.Asset_Archive)
	assets.entries = entries
	assets.path = strings.clone(asset_path)
	assets.version = version
	assets.payload_offset = header_offset + int(header_size)

	asset_index = make(map[string]int, len(entries))
	for entry, i in assets.entries {
		key := strings.to_lower(entry.path)
		asset_index[key] = i
	}

	return true
}

get_entry :: proc(path: string) -> ^common.Asset_Entry {
	if assets == nil {
		return nil
	}
	lower := strings.to_lower(path)
	defer delete(lower)
	if idx, ok := asset_index[lower]; ok {
		return &assets.entries[idx]
	}
	return nil
}

load_asset :: proc(path: string) -> (data: []byte, ok: bool) {
	if assets == nil {
		return nil, false
	}

	entry := get_entry(path)
	if entry == nil {
		return nil, false
	}

	if entry.cache != nil {
		return entry.cache, true
	}

	entry_data: []byte
	if assets.version >= 2 {
		entry_data, ok = read_entry(entry)
	} else {
		entry_data, ok = read_entry_legacy(entry)
	}
	if !ok {
		return nil, false
	}

	entry.cache = entry_data
	return entry_data, true
}

@(private = "file")
read_entry :: proc(entry: ^common.Asset_Entry) -> (data: []byte, ok: bool) {
	handle, open_err := os.open(assets.path)
	if open_err != nil {
		return nil, false
	}
	defer os.close(handle)

	stored := make([]byte, entry.size)
	n, read_err := os.read_at(handle, stored, i64(assets.payload_offset + entry.offset))
	if read_err != nil || n != entry.size {
		delete(stored)
		return nil, false
	}

	if !entry.compressed {
		return stored, true
	}
	defer delete(stored)

	raw := make([]byte, entry.raw_size)
	decompressed := lz4.decompress_safe(
		raw_data(stored),
		raw_data(raw),
		i32(len(stored)),
		i32(len(raw)),
	)
	if int(decompressed) != entry.raw_size {
		delete(raw)
		common.print_error("Corrupted asset in archive: %s", entry.path)
		return nil, false
	}

	return raw, true
}

@(private = "file")
read_entry_legacy :: proc(entry: ^common.Asset_Entry) -> (data: []byte, ok: bool) {
	file_data, read_err := os.read_entire_file_from_path(assets.path, context.allocator)
	if read_err != nil {
		return nil, false
	}
	defer delete(file_data)

	compressed_data := file_data[assets.payload_offset:]

	total_uncompressed_size := 0
	if len(assets.entries) > 0 {
		last_entry := assets.entries[len(assets.entries) - 1]
		total_uncompressed_size = last_entry.offset + last_entry.size
	}

	decompressed_buffer := make([]byte, total_uncompressed_size)
	defer delete(decompressed_buffer)
	lz4.decompress_safe(
		raw_data(compressed_data),
		raw_data(decompressed_buffer),
		cast(i32)len(compressed_data),
		cast(i32)total_uncompressed_size,
	)

	decompressed_data := decompressed_buffer[entry.offset:entry.offset + entry.size]
	entry_data := make([]byte, len(decompressed_data))
	copy(entry_data, decompressed_data)

	return entry_data, true
}

unload_assets :: proc() {
	for key in asset_index {
		delete(key)
	}
	delete(asset_index)
	asset_index = {}

	if assets != nil {
		for &entry in assets.entries {
			if entry.cache != nil {
				delete(entry.cache)
			}
			delete(entry.path)
		}
		delete(assets.path)
		delete(assets.entries)
		free(assets)
		assets = nil
	}
}

@(private = "file")
is_archive_path :: proc(file_path: string, from_system: bool) -> bool {
	return filesystem.is_bundle && !from_system && (strings.has_prefix(file_path, "src://") || strings.has_prefix(file_path, ADDON_SCHEME))
}

get_asset :: proc(file_path: string, from_system: bool = false) -> (data: []byte, ok: bool) {
	if !is_archive_path(file_path, from_system) {
		if cached, hit := file_cache[file_path]; hit {
			return cached, true
		}

		path := get_path(file_path)
		file_data, read_ok := os.read_entire_file_from_path(path, context.allocator)
		if read_ok != nil {
			return nil, false
		}

		file_cache[strings.clone(file_path)] = file_data
		watch_file(file_path)
		return file_data, true
	}

	if assets == nil {
		return nil, false
	}

	return load_asset(archive_key(file_path))
}

release_asset :: proc(file_path: string, from_system: bool = false) {
	if !is_archive_path(file_path, from_system) {
		if file_path in file_cache {
			key, data := delete_key(&file_cache, file_path)
			delete(data)
			delete(key)
		}
		return
	}

	if entry := get_entry(archive_key(file_path)); entry != nil && entry.cache != nil {
		delete(entry.cache)
		entry.cache = nil
	}
}

get_image_size :: proc(file_path: string) -> (width: i32, height: i32, ok: bool) {
	if !is_archive_path(file_path, false) {
		return 0, 0, false
	}
	entry := get_entry(archive_key(file_path))
	if entry == nil || entry.width <= 0 || entry.height <= 0 {
		return 0, 0, false
	}
	return i32(entry.width), i32(entry.height), true
}

unload_file_cache :: proc() {
	for key, data in file_cache {
		delete(data)
		delete(key)
	}
	delete(file_cache)
	file_cache = {}
}

find_assets_with_prefix :: proc(prefix: string) -> []string {
	if assets == nil {
		return nil
	}

	matching := make([dynamic]string)
	for entry in assets.entries {
		if strings.has_prefix(entry.path, prefix) {
			append(&matching, entry.path)
		}
	}
	return matching[:]
}
