package lua_common

import "core:c"
import "core:fmt"
import "core:strings"
import lua "../../luajit"

get_table_number :: proc(
	L: ^lua.State,
	table_index: c.int,
	field: cstring,
	default_value: f64,
) -> f64 {
	lua.pushstring(L, field)
	lua.gettable(L, table_index)

	result := default_value
	if lua.isnumber(L, -1) {
		result = f64(lua.tonumber(L, -1))
	}

	lua.pop(L, 1)
	return result
}

get_table_number_nil :: proc(L: ^lua.State, table_index: c.int, field: cstring) -> Maybe(f32) {
	lua.pushstring(L, field)
	lua.gettable(L, table_index)

	if lua.isnumber(L, -1) {
		result := f32(lua.tonumber(L, -1))
		lua.pop(L, 1)
		return result
	}

	lua.pop(L, 1)
	return nil
}

get_table_string :: proc(
	L: ^lua.State,
	table_index: c.int,
	field: cstring,
	default_value: string,
) -> string {
	lua.pushstring(L, field)
	lua.gettable(L, table_index)

	if lua.isstring(L, -1) {
		lua_str := lua.tostring(L, -1)
		lua.pop(L, 1)
		return strings.clone_from_cstring(lua_str)
	} else {
		lua.pop(L, 1)
		return strings.clone(default_value)
	}
}

get_table_boolean :: proc(
	L: ^lua.State,
	table_index: c.int,
	field: cstring,
	default_value: bool,
) -> bool {
	lua.pushstring(L, field)
	lua.gettable(L, table_index)

	result := default_value
	if lua.isboolean(L, -1) {
		result = bool(lua.toboolean(L, -1))
	}

	lua.pop(L, 1)
	return result
}

get_table_ref :: proc(L: ^lua.State, table_index: c.int, field: cstring) -> c.int {
	lua.pushstring(L, field)
	lua.gettable(L, table_index)

	result: c.int = -1
	if lua.isfunction(L, -1) || lua.istable(L, -1) || lua.isuserdata(L, -1) {
		result = c.int(lua.L_ref(L, lua.REGISTRYINDEX))
	} else {
		lua.pop(L, 1)
	}

	return result
}

push_lua_error_msg :: proc(L: ^lua.State, msg: string) {
	msg_cstring := strings.clone_to_cstring(msg)
	defer delete(msg_cstring)
	lua.pushstring(L, msg_cstring)
	lua.error(L)
}

validate_arg_count :: proc(L: ^lua.State, expected: c.int, func_name: cstring) -> bool {
	if c.int(lua.gettop(L)) < expected {
		error_msg := fmt.tprintf("%s expects %d arguments", func_name, expected)
		push_lua_error_msg(L, error_msg)
		return false
	}
	return true
}

validate_number :: proc(L: ^lua.State, index: c.int, func_name: cstring) -> bool {
	if !lua.isnumber(L, index) {
		error_msg := fmt.tprintf("%s expects argument %d to be of type number", func_name, index)
		push_lua_error_msg(L, error_msg)
		return false
	}
	return true
}

validate_string :: proc(L: ^lua.State, index: c.int, func_name: cstring) -> bool {
	if !lua.isstring(L, index) {
		error_msg := fmt.tprintf("%s expects argument %d to be of type string", func_name, index)
		push_lua_error_msg(L, error_msg)
		return false
	}
	return true
}

validate_function :: proc(L: ^lua.State, index: c.int, func_name: cstring) -> bool {
	if !lua.isfunction(L, index) {
		error_msg := fmt.tprintf("%s expects argument %d to be of type function", func_name, index)
		push_lua_error_msg(L, error_msg)
		return false
	}
	return true
}

validate_table :: proc(L: ^lua.State, index: c.int, func_name: cstring) -> bool {
	if !lua.istable(L, index) {
		error_msg := fmt.tprintf("%s expects argument %d to be of type table", func_name, index)
		push_lua_error_msg(L, error_msg)
		return false
	}
	return true
}

validate_table_or_number :: proc(L: ^lua.State, index: c.int, func_name: cstring) -> bool {
	if !lua.istable(L, index) && !lua.isnumber(L, index) {
		error_msg := fmt.tprintf(
			"%s expects argument %d to be of type table or number",
			func_name,
			index,
		)
		push_lua_error_msg(L, error_msg)
		return false
	}
	return true
}

validate_boolean :: proc(L: ^lua.State, index: c.int, func_name: cstring) -> bool {
	if !lua.isboolean(L, index) {
		error_msg := fmt.tprintf("%s expects argument %d to be of type boolean", func_name, index)
		push_lua_error_msg(L, error_msg)
		return false
	}
	return true
}

absindex :: proc(L: ^lua.State, i: c.int) -> c.int {
	return i if (i > 0 || i <= lua.REGISTRYINDEX) else lua.gettop(L) + i + 1
}
