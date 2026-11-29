package graphic

import core "../../core"
import "../../graphics"
import lua_common "../lua_common"
import "core:c"
import lua "../../luajit"

GET_TEXTURE_UNLOAD_DELAY_FUNCTION :: lua_common.LuaFunction {
	name = "get_texture_unload_delay",
	func_ptr = proc "c" (L: ^lua.State) -> c.int {
		context = core.DEFAULT_CONTEXT

		lua.pushnumber(L, lua.Number(graphics.unused_texture_seconds))

		return 1
	},
}

SET_TEXTURE_UNLOAD_DELAY_FUNCTION :: lua_common.LuaFunction {
	name = "set_texture_unload_delay",
	func_ptr = proc "c" (L: ^lua.State) -> c.int {
		context = core.DEFAULT_CONTEXT

		if !lua_common.validate_arg_count(L, 1, "set_texture_unload_delay") do return 0
		if !lua_common.validate_number(L, 1, "set_texture_unload_delay") do return 0

		graphics.unused_texture_seconds = max(0, f64(lua.tonumber(L, 1)))

		return 0
	},
}
