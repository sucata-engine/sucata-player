package graphic

import "../../common"
import core "../../core"
import lua "../../luajit"
import lua_common "../lua_common"
import "core:c"

@(private = "file")
BLEND_NAMES := [common.Blend_Mode]cstring {
	.Alpha         = "alpha",
	.Add           = "add",
	.Multiply      = "multiply",
	.Screen        = "screen",
	.Replace       = "replace",
	.Premultiplied = "premultiplied",
}

SET_BLEND_MODE_FUNCTION :: lua_common.LuaFunction {
	name = "set_blend_mode",
	func_ptr = proc "c" (L: ^lua.State) -> c.int {
		context = core.DEFAULT_CONTEXT

		if !core.is_draw_step {
			common.print_error("set_blend_mode only works inside draw()")
			return 0
		}
		if lua.gettop(L) == 0 || lua.isnil(L, 1) {
			core.current_blend = .Alpha
			return 0
		}
		if !lua_common.validate_string(L, 1, "set_blend_mode") do return 0

		name := lua.tostring(L, 1)
		for mode_name, mode in BLEND_NAMES {
			if mode_name == name {
				core.current_blend = mode
				return 0
			}
		}
		lua.L_error(
			L,
			"set_blend_mode: unknown mode '%s', use alpha, add, multiply, screen, replace or premultiplied",
			name,
		)
		return 0
	},
}

GET_BLEND_MODE_FUNCTION :: lua_common.LuaFunction {
	name = "get_blend_mode",
	func_ptr = proc "c" (L: ^lua.State) -> c.int {
		context = core.DEFAULT_CONTEXT
		lua.pushstring(L, BLEND_NAMES[core.current_blend])
		return 1
	},
}
