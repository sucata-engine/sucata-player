package graphic

import "../../common"
import core "../../core"
import "../../graphics"
import lua "../../luajit"
import lua_common "../lua_common"
import "core:c"
import sg "shared:sokol/gfx"

MAX_TARGET_SIZE :: 8192

CREATE_TARGET_FUNCTION :: lua_common.LuaFunction {
	name = "create_target",
	func_ptr = proc "c" (L: ^lua.State) -> c.int {
		context = core.DEFAULT_CONTEXT

		if !lua_common.validate_number(L, 1, "create_target") do return 0
		if !lua_common.validate_number(L, 2, "create_target") do return 0

		width, height := lua.tonumber(L, 1), lua.tonumber(L, 2)
		if !(width >= 1 && width <= MAX_TARGET_SIZE && height >= 1 && height <= MAX_TARGET_SIZE) {
			lua.L_error(L, "create_target: width and height must be between 1 and 8192")
			return 0
		}

		clear := true
		clear_color: sg.Color
		#partial switch lua.type(L, 3) {
		case .BOOLEAN:
			clear = bool(lua.toboolean(L, 3))
		case .TABLE:
			color := parse_color_array(L, 3)
			clear_color = {color[0] * color[3], color[1] * color[3], color[2] * color[3], color[3]}
		}

		path := graphics.create_render_target(i32(width), i32(height), clear, clear_color)
		sprite := core.Sprite {
			image = core.register_texture(path),
			color = {1, 1, 1, 1},
		}
		lua.pushinteger(L, lua.Integer(core.register_sprite(sprite)))
		return 1
	},
}

@(private = "file")
target_argument :: proc(L: ^lua.State, function: cstring) -> u32 {
	if lua.type(L, 1) == lua.Type.NUMBER {
		path := core.sprite_image_path(u32(lua.tonumber(L, 1)))
		if id, ok := graphics.find_target(path); ok {
			return id
		}
	}
	lua.L_error(L, "%s: expects a handle from create_target", function)
	return 0
}

SET_TARGET_FUNCTION :: lua_common.LuaFunction {
	name = "set_target",
	func_ptr = proc "c" (L: ^lua.State) -> c.int {
		context = core.DEFAULT_CONTEXT

		if !core.is_draw_step {
			common.print_error("set_target only works inside draw()")
			return 0
		}
		if lua.gettop(L) == 0 || lua.isnil(L, 1) {
			core.current_target = 0
			return 0
		}
		id := target_argument(L, "set_target")
		if id == 0 do return 0

		graphics.use_target(id)
		core.current_target = id
		return 0
	},
}

DESTROY_TARGET_FUNCTION :: lua_common.LuaFunction {
	name = "destroy_target",
	func_ptr = proc "c" (L: ^lua.State) -> c.int {
		context = core.DEFAULT_CONTEXT

		id := target_argument(L, "destroy_target")
		if id == 0 do return 0

		graphics.destroy_render_target(id)
		return 0
	},
}
