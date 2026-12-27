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

@fs fs
layout(binding=0) uniform texture2D source_texture;
layout(binding=0) uniform sampler source_sampler;
layout(binding=1) uniform fs_params {
    float time;
    vec4 tints[2];
};

in vec4 texcolor;
in vec2 texcoord;

out vec4 frag_color;

void main() {
    vec2 uv = texcoord + vec2(sin(texcoord.y * 12.0 + time) * 0.03, 0.0);
    vec4 color = texture(sampler2D(source_texture, source_sampler), uv) * texcolor;
    frag_color = color * mix(tints[0], tints[1], texcoord.y);
}
@end

@program quad vs fs
