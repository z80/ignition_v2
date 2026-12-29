shader_type spatial;

uniform vec3 skin : source_color;
uniform float open_lid;
uniform float closed;
varying vec2 eye;

void vertex() {
	// Unit coordinates on the eye before the head moves.
	eye = NORMAL.xy;
}

void fragment() {
	// The upper lid does most of the work. Both meet along a shallow curve.
	float seam = -0.24 + 0.23 * eye.x * eye.x;
	float top = mix(open_lid + 0.12, seam, closed);
	float bottom = mix(-1.0, seam, closed);
	if (eye.y < top && eye.y > bottom) {
		discard;
	}
	float line = smoothstep(0.0, 0.45, closed) * (1.0 - smoothstep(0.026, 0.061, abs(eye.y - top)));
	ALBEDO = mix(skin * 0.8, vec3(0.025, 0.012, 0.009), line);
	ROUGHNESS = 0.65;
}
