package graphics

import sg "shared:sokol/gfx"

Vec2 :: [2]f32
Vec3 :: [3]f32
Vec4 :: [4]f32

Vertex_Data :: struct {
	position: Vec2,
	col:      Vec4,
	uv:       Vec2,
}

Shader_Attr_Kind :: enum u8 {
	Custom,
	Position,
	Color,
	UV,
}

ShaderAttribute :: struct {
	name:   string,
	kind:   Shader_Attr_Kind,
	type:   sg.Vertex_Format,
	slot:   int,
	offset: int,
	size:   int,
}

vertex_scratch: [dynamic]f32

ShaderView :: struct {
	name: string,
	used: bool,
}

ShaderSampler :: struct {
	name: string,
	used: bool,
}

Uniform_Kind :: enum u8 {
	Float,
	Int,
	Mat4,
}

Uniform_Member :: struct {
	name:       string,
	kind:       Uniform_Kind,
	components: int,
	offset:     int,
}

Uniform_Block :: struct {
	size:    int,
	members: []Uniform_Member,
}

MAX_UNIFORM_BLOCKS :: 8

Uniform_Blocks :: [MAX_UNIFORM_BLOCKS]Uniform_Block

Uniform_Sizes :: [MAX_UNIFORM_BLOCKS]int

get_fixed_mvp :: proc() -> matrix[4, 4]f32 {
	return camera_matrix(DEFAULT_CAMERA, f32(game_width), f32(game_height), false)
}
