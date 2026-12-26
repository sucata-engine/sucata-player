package graphic

import core "../../core"
import "../../graphics"
import lua_common "../lua_common"
import "core:c"
import "core:strings"
import lua "../../luajit"

SET_POST_PROCESSING_ARGS_FUNCTION :: lua_common.LuaFunction {
	name = "set_post_processing_args",
	func_ptr = proc "c" (L: ^lua.State) -> c.int {
		context = core.DEFAULT_CONTEXT

		if !lua_common.validate_arg_count(L, 3, "set_post_processing_args") do return 0
		if !lua_common.validate_number(L, 1, "set_post_processing_args") do return 0
		if !lua_common.validate_string(L, 2, "set_post_processing_args") do return 0
		if core.is_headless do return 0

		shader_id := u32(lua.tonumber(L, 1))
		field := strings.clone_from_cstring(lua.tostring(L, 2))
		defer delete(field)

		value, ok := lua_common.parse_shader_value(L, 3)
		if !ok {
			lua.L_error(L, "set_post_processing_args: value must be a number, a boolean, a texture path or a table of numbers")
			return 0
		}

		graphics.set_post_processing_args(shader_id, field, value)

		return 0
	},
}
