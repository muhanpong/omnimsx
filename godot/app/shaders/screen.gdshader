shader_type canvas_item;
// The part of the MSX picture that is shown (picture.gd), and its effects:
// scanlines darken the gap between the MSX's 240 lines; sharp keeps dots
// hard-edged. Where a dot is not a whole number of pixels, sharp blends only
// the one pixel its edge falls into, so all dots look equally wide.
// The texture filter is linear in every mode.
uniform float scanline : hint_range(0.0, 1.0) = 0.0;
uniform bool sharp = true;
uniform vec2 src_size = vec2(640.0, 480.0);
uniform vec2 part_at = vec2(0.0);
uniform vec2 part_size = vec2(1.0);

void fragment() {
	vec2 at = part_at + UV * part_size;
	vec2 p = at * src_size;
	if (sharp) {
		vec2 seam = floor(p + 0.5);
		p = seam + clamp((p - seam) / fwidth(p), -0.5, 0.5);
	}
	// nothing of what was cut off at the edges
	p = clamp(p, part_at * src_size + 0.5, (part_at + part_size) * src_size - 0.5);
	vec4 c = texture(TEXTURE, p / src_size);
	float s = mix(1.0, 0.5 + 0.5 * sin(fract(at.y * 240.0) * 3.14159265), scanline);
	COLOR = vec4(c.rgb * s, c.a);
}
