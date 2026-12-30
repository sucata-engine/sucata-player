package core

import "../common"
import "../filesystem"
import "../graphics"
import audio "./audio"
import "base:runtime"
import "core:c"
import "core:strings"
import "core:time"
import sapp "shared:sokol/app"
import sg "shared:sokol/gfx"
import sglue "shared:sokol/glue"
import shelpers "shared:sokol/helpers"
import st "shared:sokol/time"
import lua "../luajit"

MINIMIZED_FPS :: 5
MAX_FRAME_DEBT_SECONDS :: 0.002

is_window_focused: bool = true
is_window_minimized: bool = false

delta_time: f64 = 0.016
fps: u64 = 0.0

clear_color := sg.Color {
	r = 0.0,
	g = 0.0,
	b = 0.0,
	a = 1.0,
}
last_frame_time: u64
first_frame: bool = true


calc_time :: proc() {
	current_time := st.now()

	if first_frame {
		last_frame_time = current_time
		first_frame = false
		delta_time = 0.016
		return
	}

	delta_ticks := current_time - last_frame_time
	delta_seconds := st.sec(delta_ticks)

	if delta_seconds < 0.001 {
		delta_time = 0.001
	} else if delta_seconds > 0.1 {
		delta_time = 0.1
	} else {
		delta_time = delta_seconds
	}

	last_frame_time = current_time

	if delta_time > 0.0 {
		fps = u64(1.0 / delta_time)
	}
}

init_sokol :: proc() {
	window_title := strings.clone_to_cstring(windowConfig.title)
	defer delete(window_title)

	icon_desc := load_window_icon(windowConfig.icon)
	defer free_icon_desc(&icon_desc)

	sapp.run(
		{
			width = windowConfig.width,
			height = windowConfig.height,
			window_title = window_title,
			allocator = sapp.Allocator(shelpers.allocator(&DEFAULT_CONTEXT)),
			logger = sapp.Logger(shelpers.logger(&DEFAULT_CONTEXT)),
			swap_interval = max(windowConfig.vsync, 0),
			disable_vsync = windowConfig.vsync <= 0,
			depth_format = .NONE,
			fullscreen = windowConfig.fullscreen,
			high_dpi = windowConfig.high_dpi,
			icon = icon_desc,
			init_cb = init_callback,
			frame_cb = frame_callback,
			cleanup_cb = cleanup_callback,
			event_cb = event_callback,
		},
	)
}

init_callback :: proc "c" () {
	context = DEFAULT_CONTEXT

	st.setup()
	sg.setup(
		{
			environment = sglue.environment(),
			image_pool_size = graphicsConfig.image_pool_size,
			view_pool_size = graphicsConfig.view_pool_size,
			allocator = sg.Allocator(shelpers.allocator(&DEFAULT_CONTEXT)),
			logger = sg.Logger(shelpers.logger(&DEFAULT_CONTEXT)),
		},
	)
	graphics.set_game_dimensions(windowConfig.width, windowConfig.height)
	render_width, render_height := present_render_size()
	graphics.resolve_texture_handle = sprite_image_path
	graphics.init_graphics(render_width, render_height)
	common.print_info("Sokol initialized with %s", sg.query_backend())

	init_microui()

	if audio.init() {
		common.print_info("Audio engine initialized")
	} else {
		common.print_error("Failed to initialize audio engine")
	}

	init_gamepad()

	is_game_started = true
	process_post_commands()

	run_phase(.Init)
}

cleanup_callback :: proc "c" () {
	context = DEFAULT_CONTEXT

	shutdown_microui()

	run_phase(.Free)
	run_shutdown_hooks()
	cleanup_phases()
	cleanup_render_queue()
	cleanup_group_quads_pool()
	cleanup_textures()
	shutdown_gamepad()
	audio.shutdown()
	graphics.shutdown_graphics()

	sg.shutdown()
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

get_target_fps :: proc() -> i32 {
	max_fps := windowConfig.max_fps
	background_fps := windowConfig.background_fps
	if background_fps <= 0 || (is_window_focused && !is_window_minimized) {
		return max_fps
	}
	if is_window_minimized {
		background_fps = min(background_fps, MINIMIZED_FPS)
	}
	return max_fps > 0 ? min(background_fps, max_fps) : background_fps
}

frame_deadline: f64

limit_frame_rate :: proc() {
	target_fps := get_target_fps()
	if target_fps <= 0 {
		frame_deadline = 0
		return
	}

	target_frame_seconds := 1.0 / f64(target_fps)
	now := st.sec(st.now())
	if frame_deadline == 0 {
		frame_deadline = now
	}

	frame_deadline = min(frame_deadline + target_frame_seconds, now + target_frame_seconds)
	remaining := frame_deadline - now
	if remaining > 0 {
		time.sleep(time.Duration(remaining * f64(time.Second)))
	} else if remaining < -MAX_FRAME_DEBT_SECONDS {
		frame_deadline = now
	}
}

elapsed_time := 0.0
frame_callback :: proc "c" () {
	context = DEFAULT_CONTEXT
	context.temp_allocator = temp_allocator
	defer reset_temp_arena()

	frame_start_time := st.now()

	if init_callback_ref > 0 && LUA_GLOBAL_STATE != nil {
		call_lua_function(LUA_GLOBAL_STATE, init_callback_ref)
		lua.L_unref(LUA_GLOBAL_STATE, lua.REGISTRYINDEX, init_callback_ref)
		init_callback_ref = 0
	}

	sapp.show_mouse(windowConfig.visible_mouse)
	sapp.lock_mouse(windowConfig.lock_mouse)

	calc_time()
	sync_ffi_frame()
	audio_start := st.now()
	audio.update()
	ffi_stats.audio_ms = st.ms(st.since(audio_start))
	poll_hot_reload()

	poll_gamepad_events()
	sync_ffi_input()

	tick_start := st.now()
	run_phase(.Tick)
	ffi_stats.tick_ms = st.ms(st.since(tick_start))
	process_hoverables()

	elapsed_time += delta_time

	is_draw_step = true
	draw_start := st.now()
	microui_begin_frame()
	run_draw()
	microui_end_frame()
	ffi_stats.draw_ms = st.ms(st.since(draw_start))
	is_draw_step = false

	present_start := st.now()
	graphics.preprocess_postfx(&graphics.offscreen)

	swapchain_action := sg.Pass_Action{}
	swapchain_action.colors[0] = {
		load_action = .CLEAR,
		clear_value = clear_color,
	}
	sg.begin_pass({swapchain = sglue.swapchain(), action = swapchain_action})

	if windowConfig.keep_aspect > 0 {
		screen_width := sapp.width()
		screen_height := sapp.height()
		x, y, w, h: i32

		if windowConfig.keep_aspect == 2 {
			x, y, w, h = get_game_screen_crop(screen_width, screen_height)
		} else {
			x, y, w, h = get_game_screen(screen_width, screen_height)
		}

		sg.apply_viewport(x, y, w, h, true)
		sg.apply_scissor_rect(x, y, w, h, true)
	}
	graphics.draw_postfx()
	microui_render()
	sg.end_pass()

	sg.commit()
	ffi_stats.present_ms = st.ms(st.since(present_start))
	elapsed_time = 0.0

	clear_input()
	clear_gamepad_states()
	late_start := st.now()
	run_phase(.Late)
	ffi_stats.late_ms = st.ms(st.since(late_start))

	update_ffi_stats(frame_start_time)

	limit_frame_rate()
}

event_callback :: proc "c" (event: ^sapp.Event) {
	context = DEFAULT_CONTEXT

	if event.type == .RESIZED {
		handle_window_resize(event.window_width, event.window_height)
	}

	#partial switch event.type {
	case .FOCUSED:
		is_window_focused = true
	case .UNFOCUSED:
		is_window_focused = false
	case .ICONIFIED:
		is_window_minimized = true
	case .RESTORED:
		is_window_minimized = false
	}

	handle_input_event(event)
	microui_handle_event(event)
}

handle_window_resize :: proc(width, height: i32) {
	if windowConfig.keep_aspect > 0 {
		graphics.set_game_dimensions(windowConfig.width, windowConfig.height)
		render_width, render_height := present_render_size()
		graphics.resize_postfx(render_width, render_height)
	} else {
		graphics.set_game_dimensions(width, height)
		render_width, render_height := scaled_render_size(width, height)
		graphics.resize_postfx(render_width, render_height)
	}
}

present_render_size :: proc() -> (i32, i32) {
	if windowConfig.keep_aspect > 0 && sapp.isvalid() {
		screen_width := sapp.width()
		screen_height := sapp.height()
		if screen_width > 0 && screen_height > 0 {
			w, h: i32
			if windowConfig.keep_aspect == 2 {
				_, _, w, h = get_game_screen_crop(screen_width, screen_height)
			} else {
				_, _, w, h = get_game_screen(screen_width, screen_height)
			}
			if w > 0 && h > 0 {
				return w, h
			}
		}
	}
	return scaled_render_size(windowConfig.width, windowConfig.height)
}

scaled_render_size :: proc(width, height: i32) -> (i32, i32) {
	scale := sapp.dpi_scale()
	return i32(f32(width) * scale), i32(f32(height) * scale)
}
