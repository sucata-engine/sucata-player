package ui

import core "../../core"
import lua_common "../lua_common"
import "core:c"
import "core:strings"
import lua "../../luajit"
import mu "vendor:microui"

get_table_color :: proc(L: ^lua.State, table_index: c.int, field: cstring) -> Maybe(mu.Color) {
	lua.pushstring(L, field)
	lua.gettable(L, table_index)
	defer lua.pop(L, 1)

	if lua.type(L, -1) != lua.Type.TABLE {
		return nil
	}

	rgba := [4]f32{0, 0, 0, 1}
	for i in 1 ..= 4 {
		lua.rawgeti(L, -1, c.int(i))
		if lua.isnumber(L, -1) do rgba[i - 1] = f32(lua.tonumber(L, -1))
		lua.pop(L, 1)
	}

	return mu.Color {
		u8(clamp(rgba[0], 0, 1) * 255),
		u8(clamp(rgba[1], 0, 1) * 255),
		u8(clamp(rgba[2], 0, 1) * 255),
		u8(clamp(rgba[3], 0, 1) * 255),
	}
}

get_table_number_array :: proc(L: ^lua.State, table_index: c.int, field: cstring) -> []i32 {
	lua.pushstring(L, field)
	lua.gettable(L, table_index)
	defer lua.pop(L, 1)

	if lua.type(L, -1) != lua.Type.TABLE {
		return nil
	}

	n := int(lua.L_len(L, -1))
	if n == 0 {
		return nil
	}

	result := make([]i32, n)
	for i in 1 ..= n {
		lua.rawgeti(L, -1, c.int(i))
		if lua.isnumber(L, -1) do result[i - 1] = i32(lua.tonumber(L, -1))
		lua.pop(L, 1)
	}
	return result
}

get_style_from_table :: proc(L: ^lua.State, table_index: c.int) -> core.Mu_Style {
	style: core.Mu_Style
	style.x = lua_common.get_table_number_nil(L, table_index, "x")
	style.y = lua_common.get_table_number_nil(L, table_index, "y")
	style.width = lua_common.get_table_number_nil(L, table_index, "width")
	style.height = lua_common.get_table_number_nil(L, table_index, "height")
	style.text_size = lua_common.get_table_number_nil(L, table_index, "text_size")
	lua.getfield(L, table_index, "font")
	if lua.type(L, -1) == lua.Type.STRING {
		style.font = strings.clone_from_cstring(lua.tostring(L, -1), context.temp_allocator)
	}
	lua.pop(L, 1)
	style.color = get_table_color(L, table_index, "color")
	style.background_color = get_table_color(L, table_index, "background_color")
	style.border_color = get_table_color(L, table_index, "border_color")
	return style
}
