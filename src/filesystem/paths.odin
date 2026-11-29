package filesystem

import "core:fmt"
import "core:os"
import "core:strings"

filesystem := FileSystemStruct{}

FileSystemStruct :: struct {
	file:      string,
	src:       string,
	data:      string,
	build:     string,
	name:      string,
	system:    string,
	is_bundle: bool,
}

get_path :: proc(location_path: string) -> string {
	if strings.has_prefix(location_path, "src://") {
		return fmt.tprintf("%s/%s", filesystem.src, strings.trim_prefix(location_path, "src://"))
	}

	if strings.has_prefix(location_path, "data://") {
		return fmt.tprintf("%s/%s", filesystem.data, strings.trim_prefix(location_path, "data://"))
	}

	if strings.has_prefix(location_path, "build://") {
		return fmt.tprintf(
			"%s/%s",
			filesystem.build,
			strings.trim_prefix(location_path, "build://"),
		)
	}

	if strings.has_prefix(location_path, ADDON_SCHEME) {
		rest := location_path[len(ADDON_SCHEME):]
		name, _, file := strings.partition(rest, "/")
		if dir, ok := addon_dirs[name]; ok {
			return fmt.tprintf("%s/%s", dir, file)
		}
	}

	return location_path
}

ADDON_SCHEME :: "addon://"
ADDON_ARCHIVE_PREFIX :: "@addons/"

addon_dirs: map[string]string

load_addon_dirs :: proc() {
	value := os.get_env("SUCATA_ADDONS", context.temp_allocator)
	for line in strings.split_lines_iterator(&value) {
		name, _, dir := strings.partition(line, "=")
		if name != "" && dir != "" {
			addon_dirs[strings.clone(name)] = strings.clone(dir)
		}
	}
}

unload_addon_dirs :: proc() {
	for name, dir in addon_dirs {
		delete(name)
		delete(dir)
	}
	delete(addon_dirs)
	addon_dirs = {}
}

archive_key :: proc(file_path: string) -> string {
	if strings.has_prefix(file_path, ADDON_SCHEME) {
		return strings.concatenate({ADDON_ARCHIVE_PREFIX, file_path[len(ADDON_SCHEME):]}, context.temp_allocator)
	}
	return strings.trim_prefix(file_path, "src://")
}
