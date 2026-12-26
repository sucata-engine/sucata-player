package lua_common

import "../../common"
import "core:c"
import "core:strings"
import lua "../../luajit"

MAX_SHADER_VALUE_FLOATS :: 1024

@(private = "file")
VECTOR_FIELDS := [?][]cstring{{"x", "y", "z", "w"}, {"r", "g", "b", "a"}}

@(private = "file")
append_shader_numbers :: proc(L: ^lua.State, index: c.int, numbers: ^[dynamic]f32) {
	count := c.int(lua.objlen(L, index))
	for i in 1 ..= count {
		lua.rawgeti(L, index, i)
		if len(numbers) < MAX_SHADER_VALUE_FLOATS {
			#partial switch lua.type(L, -1) {
			case .NUMBER:
				append(numbers, f32(lua.tonumber(L, -1)))
			case .TABLE:
				append_shader_numbers(L, lua.gettop(L), numbers)
			}
		}
		lua.pop(L, 1)
	}
	if count > 0 {
		return
	}
	for fields in VECTOR_FIELDS {
		found := false
		for field in fields {
			lua.getfield(L, index, field)
			is_number := lua.type(L, -1) == lua.Type.NUMBER
			if is_number {
				append(numbers, f32(lua.tonumber(L, -1)))
				found = true
			}
			lua.pop(L, 1)
			if !is_number do break
		}
		if found do return
	}
}

parse_shader_value :: proc(L: ^lua.State, value_index: c.int) -> (common.ShaderArgumentValue, bool) {
	index := value_index < 0 ? lua.gettop(L) + value_index + 1 : value_index
	#partial switch lua.type(L, index) {
	case .NUMBER:
		return f32(lua.tonumber(L, index)), true
	case .BOOLEAN:
		return f32(lua.toboolean(L, index) ? 1 : 0), true
	case .STRING:
		return strings.clone_from_cstring(lua.tostring(L, index)), true
	case .TABLE:
		numbers: [dynamic]f32
		append_shader_numbers(L, index, &numbers)
		if len(numbers) > 4 {
			return numbers[:], true
		}
		defer delete(numbers)
		switch len(numbers) {
		case 1:
			return numbers[0], true
		case 2:
			return [2]f32{numbers[0], numbers[1]}, true
		case 3:
			return [3]f32{numbers[0], numbers[1], numbers[2]}, true
		case 4:
			return [4]f32{numbers[0], numbers[1], numbers[2], numbers[3]}, true
		}
	}
	return nil, false
}

parse_shader_args_table :: proc(L: ^lua.State) -> common.ShaderArgs {
	shader_args := common.ShaderArgs{}

	lua.pushnil(L)
	for lua.next(L, -2) != 0 {
		key_type := lua.type(L, -2)
		if key_type != lua.Type.STRING {
			lua.pop(L, 1)
			continue
		}
		if value, ok := parse_shader_value(L, -1); ok {
			shader_args[strings.clone_from_cstring(lua.tostring(L, -2))] = value
		}

		lua.pop(L, 1)
	}

	return shader_args
}

get_shader_args :: proc(L: ^lua.State, table_index: c.int) -> common.ShaderArgs {
	lua.getfield(L, table_index, "shader_args")

	if lua.type(L, -1) != lua.Type.TABLE {
		lua.pop(L, 1)
		return common.ShaderArgs{}
	}

	shader_args := parse_shader_args_table(L)
	lua.pop(L, 1)
	return shader_args
}
