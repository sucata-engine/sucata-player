package ui

import core "../../core"
import lua_common "../lua_common"
import "core:c"
import lua "../../luajit"

SET_FONT_FUNCTION :: lua_common.LuaFunction {
	name = "set_font",
	func_ptr = proc "c" (L: ^lua.State) -> c.int {
		context = core.DEFAULT_CONTEXT

		if core.is_headless {
			return 0
		}
		path := ""
		if lua.type(L, 1) == lua.Type.STRING {
			path = string(lua.tostring(L, 1))
		} else if !lua.isnoneornil(L, 1) {
			lua.L_error(L, "set_font: font must be a path or nil")
		}
		core.set_ui_font(path)
		return 0
	},
}
