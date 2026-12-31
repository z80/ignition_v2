shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, skip_vertex_transform, fog_disabled;

// Local 32 m cell in planet axes. Recycling takes place beyond the visible
// sphere, not in front of the camera. Do not use TIME: pausing freezes rain.
uniform vec3 offset_m;
uniform vec3 streak_m;
uniform float daylight;
uniform float strength;
varying float opacity;

vec3 distribution(uint index) {
	uvec3 n = index * uvec3(1597334677u, 3812015801u, 2798796415u) + uvec3(37u, 151u, 223u);
	n ^= n >> 16u;
	n *= 2246822519u;
	n ^= n >> 13u;
	return vec3(n >> 8u) / 16777216.0;
}

void vertex() {
	vec3 seed = distribution(uint(INSTANCE_ID));
	vec3 relative = mod(seed * 32.0 + offset_m, vec3(32.0)) - 16.0;
	mat3 view = mat3(VIEW_MATRIX) * mat3(MODEL_MATRIX);
	vec3 centre = view * relative;
	float distance_m = length(centre);
	vec3 line = view * streak_m * (0.65 + seed.x * 0.7);
	vec3 across = cross(centre, line);
	across /= max(length(across), 0.0001);
	float width = max(0.003, 4.5 * abs(centre.z) / (VIEWPORT_SIZE.y * abs(PROJECTION_MATRIX[1][1])));
	VERTEX = centre + VERTEX.y * line + VERTEX.x * width * across;
	opacity = strength * smoothstep(0.65, 1.7, distance_m) * (1.0 - smoothstep(9.0, 15.0, distance_m));
	opacity *= (0.14 + seed.y * 0.15) * min(1.0, 0.020 / width);
}

void fragment() {
	// MSAA can shade just outside a very narrow quad. Keep the additive
	// contribution nonnegative even when the pixel centre is off the drop.
	vec2 uv = clamp(UV, vec2(0.0), vec2(1.0));
	float taper = 4.0 * uv.y * (1.0 - uv.y);
	ALBEDO = vec3(0.76, 0.87, 1.0) * mix(0.00015, 0.72, daylight);
	ALPHA = opacity * taper * (1.0 - abs(2.0 * uv.x - 1.0));
}
