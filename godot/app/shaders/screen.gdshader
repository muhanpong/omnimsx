shader_type canvas_item;
// MSX picture effects: scanlines darken the gap between emulated lines.
uniform float scanline : hint_range(0.0, 1.0) = 0.0;
uniform vec2 src_size = vec2(320.0, 240.0);

void fragment() {
	vec4 c = texture(TEXTURE, UV);
	float y = fract(UV.y * src_size.y);
	float s = mix(1.0, 0.5 + 0.5 * sin(y * 3.14159265), scanline);
	COLOR = vec4(c.rgb * s, c.a);
}
