package file_system

import "../../filesystem"
import "core:strings"

import core "../../core"
import lua_common "../lua_common"
import "core:c"
import lua "../../luajit"

READ_FILE_FUNCTION :: lua_common.LuaFunction {
	name = "read_file",
	func_ptr = proc "c" (L: ^lua.State) -> c.int {
		context = core.DEFAULT_CONTEXT

		if !lua_common.validate_arg_count(L, 1, "read_file") do return 0
		if !lua_common.validate_string(L, 1, "read_file") do return 0

		file_path := strings.clone_from_cstring(lua.tostring(L, 1))
		defer delete(file_path)

		data, ok := filesystem.read_file(file_path)
		if ok {
			lua.pushlstring(L, cstring(raw_data(data)), c.size_t(len(data)))
		} else {
			lua.pushnil(L)
		}

		return 1
	},
}
