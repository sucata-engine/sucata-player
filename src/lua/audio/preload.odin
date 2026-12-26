package audio

import audio_engine "../../core/audio"
import core "../../core"
import lua_common "../lua_common"
import "core:c"
import "core:strings"
import lua "../../luajit"

PRELOAD_FUNCTION :: lua_common.LuaFunction {
	name = "preload",
	func_ptr = proc "c" (L: ^lua.State) -> c.int {
		context = core.DEFAULT_CONTEXT

		if !lua_common.validate_arg_count(L, 1, "preload") do return 0
		if !lua_common.validate_string(L, 1, "preload") do return 0

		if core.is_headless {
			lua.pushboolean(L, false)
			return 1
		}

		path := strings.clone_from_cstring(lua.tostring(L, 1), core.temp_allocator)
		clip := audio_engine.get_clip(path)
		lua.pushboolean(L, b32(clip != nil))

		return 1
	},
}
