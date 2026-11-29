package filesystem

import "core:os"
import "core:strings"
import "core:time"

watched: map[string]i64 = {}

@(private = "file")
file_mtime :: proc(file_path: string) -> (i64, bool) {
	mtime, err := os.modification_time_by_path(get_path(file_path))
	if err != nil {
		return 0, false
	}
	return time.time_to_unix_nano(mtime), true
}

watch_file :: proc(file_path: string) {
	if filesystem.is_bundle || file_path in watched {
		return
	}
	if strings.has_prefix(file_path, "data://") || strings.has_prefix(file_path, "build://") {
		return
	}
	mtime, ok := file_mtime(file_path)
	if !ok {
		return
	}
	watched[strings.clone(file_path)] = mtime
}

poll_watched :: proc(changed: ^[dynamic]string) {
	for key, &last in watched {
		mtime, ok := file_mtime(key)
		if !ok || mtime == last {
			continue
		}
		last = mtime
		append(changed, key)
	}
}

forget_asset :: proc(file_path: string) {
	if file_path in file_cache {
		key, _ := delete_key(&file_cache, file_path)
		delete(key)
	}
}

unload_watched :: proc() {
	for key in watched {
		delete(key)
	}
	delete(watched)
	watched = {}
}
