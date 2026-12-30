package common

WindowConfig :: struct {
	width:           i32,
	height:          i32,
	vsync:           i32,
	max_fps:         i32,
	background_fps:  i32,
	title:           string,
	fullscreen:      bool,
	lock_mouse:      bool,
	visible_mouse:   bool,
	keep_aspect:     i32,
	icon:            string,
	high_dpi:        bool,
}
