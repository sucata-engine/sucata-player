package src

import "./build"
import "./common"
import "./core"
import "./filesystem"
import "./lua"
import "core:fmt"
import "core:log"
import "core:os"

main :: proc() {
	context.logger = log.create_console_logger()
	core.DEFAULT_CONTEXT = context
	core.init_temp_arena()

	build_hash, is_build := build.get_build()
	defer delete(build_hash)
	args := without_flags(os.args)
	if !is_build && len(args) < 2 && build.has_assets_next_to_executable() {
		is_build = true
	}
	core.is_build_mode = is_build
	core.is_headless = has_flag(os.args[1:], "--headless")

	if core.is_build_mode {
		build.run(build_hash)
		return
	}

	if len(args) < 2 {
		common.print_error("You need to pass at least one argument to run it.")
		return
	}

	if args[1] == "--version" {
		fmt.printfln(core.VERSION)
		return
	}

	run(args[1:])
}

run :: proc(args: []string) {
	file_path := args[0]

	filesystem.init_run_paths(file_path)
	common.print("Running Sucata project: %s", filesystem.filesystem.file)

	lua.init_lua(filesystem.filesystem.file)
	core.main()
}

has_flag :: proc(args: []string, flag: string) -> bool {
	for arg in args {
		if arg == flag do return true
	}
	return false
}

without_flags :: proc(args: []string) -> []string {
	result := make([dynamic]string, 0, len(args))
	for arg, i in args {
		if i > 0 && arg == "--headless" do continue
		append(&result, arg)
	}
	return result[:]
}
