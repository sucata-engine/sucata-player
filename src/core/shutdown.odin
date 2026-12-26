package core

shutdown_hooks: [dynamic]proc()

add_shutdown_hook :: proc(hook: proc()) {
	for existing in shutdown_hooks {
		if existing == hook do return
	}
	append(&shutdown_hooks, hook)
}

run_shutdown_hooks :: proc() {
	for hook in shutdown_hooks {
		hook()
	}
	delete(shutdown_hooks)
	shutdown_hooks = {}
}
