package core

import "../common"
import "../filesystem"
import "core:c/libc"
import "core:sync"
import "core:time"
import st "shared:sokol/time"
import lua "../luajit"

DEFAULT_HEADLESS_TICK_RATE :: 30

is_headless: bool = false
headless_tick_rate: i32 = DEFAULT_HEADLESS_TICK_RATE
headless_running: bool = false
headless_stop_signals: i32 = 0

@(private = "file")
on_stop_signal :: proc "c" (sig: libc.int) {
	if sync.atomic_add(&headless_stop_signals, 1) >= 1 {
		libc._Exit(130)
	}
}

run_headless :: proc() {
	st.setup()
	libc.signal(libc.SIGINT, on_stop_signal)
	libc.signal(libc.SIGTERM, on_stop_signal)

	tick_rate := headless_tick_rate > 0 ? headless_tick_rate : DEFAULT_HEADLESS_TICK_RATE
	common.print_info("Running headless at %d ticks per second (Ctrl+C to stop)", tick_rate)

	is_game_started = true
	headless_running = true
	discard_post_commands()
	run_phase(.Init)

	if init_callback_ref > 0 && LUA_GLOBAL_STATE != nil {
		call_lua_function(LUA_GLOBAL_STATE, init_callback_ref)
		lua.L_unref(LUA_GLOBAL_STATE, lua.REGISTRYINDEX, init_callback_ref)
		init_callback_ref = 0
	}

	tick_seconds := 1.0 / f64(tick_rate)
	for headless_running {
		tick_start := time.tick_now()
		headless_tick()
		if sync.atomic_load(&headless_stop_signals) > 0 {
			common.print_info("Stopping headless server")
			headless_running = false
			break
		}
		elapsed := time.duration_seconds(time.tick_since(tick_start))
		if elapsed < tick_seconds {
			time.sleep(time.Duration((tick_seconds - elapsed) * f64(time.Second)))
		}
	}

	shutdown_headless()
}

@(private = "file")
headless_tick :: proc() {
	context.temp_allocator = temp_allocator
	defer reset_temp_arena()

	frame_start := st.now()
	calc_time()
	sync_ffi_frame()
	poll_hot_reload()

	tick_start := st.now()
	run_phase(.Tick)
	ffi_stats.tick_ms = st.ms(st.since(tick_start))

	late_start := st.now()
	run_phase(.Late)
	ffi_stats.late_ms = st.ms(st.since(late_start))
	ffi_stats.frame_ms = st.ms(st.since(frame_start))
}

@(private = "file")
shutdown_headless :: proc() {
	run_phase(.Free)
	run_shutdown_hooks()
	cleanup_phases()
	cleanup_render_queue()
	cleanup_group_quads_pool()
	cleanup_textures()

	filesystem.unload_assets()
	filesystem.unload_file_cache()
	filesystem.unload_watched()

	if LUA_GLOBAL_STATE != nil {
		lua.close(LUA_GLOBAL_STATE)
		LUA_GLOBAL_STATE = nil
	}
	cleanup_temp_arena()
	filesystem.uninit_paths()
}
