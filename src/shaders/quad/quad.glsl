@header package shader_quad
@header import sg "shared:sokol/gfx"

/* quad vertex shader */
@vs vs
layout(binding=0) uniform vs_params {
    mat4 mvp;
};

in vec2 position;
in vec4 color;
in vec2 uv;

out vec4 texcolor;
out vec2 texcoord;

void main() {
    gl_Position = mvp * vec4(position, 0.0, 1.0);
    texcolor = color;
    texcoord = uv;
}
@end

/* quad fragment shader */
@fs fs
layout(binding=0) uniform texture2D source_texture;
layout(binding=0) uniform sampler source_sampler;

in vec4 texcolor;
in vec2 texcoord;

out vec4 frag_color;

void main() {
    vec4 tex_color = texture(sampler2D(source_texture,source_sampler), texcoord);
    vec4 final_color = tex_color * texcolor;
    
    frag_color = final_color;
}
@end

/* quad fragment shader with premultiplied output, used by the multiply, screen and replace blend modes */
@fs fs_premultiplied
layout(binding=0) uniform texture2D source_texture;
layout(binding=0) uniform sampler source_sampler;

in vec4 texcolor;
in vec2 texcoord;

out vec4 frag_color;

void main() {
    vec4 final_color = texture(sampler2D(source_texture,source_sampler), texcoord) * texcolor;
    frag_color = vec4(final_color.rgb * final_color.a, final_color.a);
}
@end

/* quad shader programs */
@program quad vs fs
@program quad_premultiplied vs fs_premultiplied
