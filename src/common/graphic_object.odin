package common

TextAlign :: enum {
	Left,
	Center,
	Right,
}

AtlasProps :: struct {
	width:   f32,
	height:  f32,
	spacing: f32,
	margin:  f32,
	x:       f32,
	y:       f32,
	linear:  bool,
}

Blend_Mode :: enum u8 {
	Alpha,
	Add,
	Multiply,
	Screen,
	Replace,
	Premultiplied,
}

ShaderArgumentValue :: union {
	f32,
	[2]f32,
	[3]f32,
	[4]f32,
	[]f32,
	string,
}

ShaderArgs :: map[string]ShaderArgumentValue

ObjectProp :: struct {
	position:    [2]f32,
	size:        [2]f32,
	color:       [4]f32,
	scale:       [2]f32,
	origin:      [2]f32,
	rotation:    f32,
	opacity:     Maybe(f32),
	atlas:       AtlasProps,
	tile_size:   [2]f32,
	shader_args: ShaderArgs,
}

QuadProp :: struct {
	position:  [2]f32,
	size:      [2]f32,
	scale:     [2]f32,
	origin:    [2]f32,
	color:     [4]f32,
	rotation:  f32,
	atlas:     AtlasProps,
	tile_size: [2]f32,
	shape:     bool,
}

GroupObjectProps :: struct {
	z_index: i32,
	texture: u32,
	shader:  u32,
	fixed:   bool,
	tiled:   bool,
	blend:   Blend_Mode,
	target:  u32,
	quads:   ^[dynamic]QuadProp,
	args:    ^[dynamic]ShaderArgs,
}

TextObjectProps :: struct {
	text:        string,
	zIndex:      i32,
	position:    [2]f32,
	font:        string,
	shader:      u32,
	size:        f32,
	color:       [4]f32,
	scale:       [2]f32,
	origin:      [2]f32,
	fixed:       bool,
	rotation:    f32,
	opacity:     Maybe(f32),
	align:       TextAlign,
	max_width:   f32,
	blend:       Blend_Mode,
	target:      u32,
	shader_args: ShaderArgs,
}

GraphicObjectProps :: union {
	TextObjectProps,
	GroupObjectProps,
}

delete_argument_value :: proc(value: ShaderArgumentValue) {
	#partial switch v in value {
	case string:
		delete(v)
	case []f32:
		delete(v)
	}
}

delete_shader_args :: proc(args: ShaderArgs) {
	for key, value in args {
		delete_argument_value(value)
		delete(key)
	}
	delete(args)
}
