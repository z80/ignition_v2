shader_type spatial;

uniform vec3 skin : source_color;
uniform vec3 iris : source_color;
uniform vec3 gaze;
uniform float open_lid;
uniform float closed;
varying vec3 local_direction;

void vertex() {
	// Unit coordinates on the eye before the head moves.
	local_direction = NORMAL;
}

// The same angular radii as the generated mesh, filtered across a screen pixel.
float disc(float alignment, float degrees_from_axis) {
	float edge = cos(radians(degrees_from_axis));
	float aa = max(0.0001, 0.55 * fwidth(alignment));
	return smoothstep(edge - aa, edge + aa, alignment);
}

void fragment() {
	vec3 eye = normalize(local_direction);
	float axis = dot(eye, gaze);
	float glint = dot(eye, normalize(vec3(-0.30, 0.36, 0.88)));
	vec3 colour = mix(vec3(0.93, 0.93, 0.92), iris, disc(axis, 33.0));
	colour = mix(colour, vec3(0.01, 0.01, 0.012), disc(axis, 20.0));
	colour = mix(colour, vec3(1.0), disc(glint, 9.0));

	// The upper lid does most of the work. Both meet along a shallow curve.
	float seam = -0.24 + 0.23 * eye.x * eye.x;
	float top = mix(open_lid, seam, closed);
	float bottom = mix(-1.0, seam, closed);
	float gap = min(top - eye.y, eye.y - bottom);
	float aa = max(0.002, fwidth(eye.y));
	float exposed = smoothstep(-aa, aa, gap) * (1.0 - smoothstep(0.95, 1.0, closed));
	float line = smoothstep(0.0, 0.45, closed) * (1.0 - smoothstep(0.026, 0.061, abs(eye.y - top)));
	vec3 lid = mix(skin * 0.8, vec3(0.025, 0.012, 0.009), line);
	ALBEDO = mix(lid, colour, exposed);
	ROUGHNESS = 0.65;
}
