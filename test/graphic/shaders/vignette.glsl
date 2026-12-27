@vs vs
in vec2 position;
in vec2 uv;

out vec2 texcoord;

void main() {
    gl_Position = vec4(position, 0.0, 1.0);
    texcoord    = uv;
}
@end

@fs fs
layout(binding=0) uniform texture2D screen_texture;
layout(binding=0) uniform sampler   screen_sampler;
layout(binding=0) uniform fs_params {
    float strength;
};

in  vec2 texcoord;
out vec4 frag_color;

void main() {
    vec4 color = texture(sampler2D(screen_texture, screen_sampler), texcoord);
    float edge = distance(texcoord, vec2(0.5));
    frag_color = vec4(color.rgb * (1.0 - edge * strength), color.a);
}
@end

@program shader_post_processing vs fs