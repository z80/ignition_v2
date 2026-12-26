shader_type spatial;
// Star, planet or moon on the map. Never gets smaller on the screen than a few pixels.
render_mode unshaded, shadows_disabled, fog_disabled;

uniform vec3 color : source_color = vec3(0.7);
uniform bool shines = false;
uniform vec3 light_position;
uniform float smallest_radius = 3.0; // Pixels.

varying vec3 to_light;
varying vec3 outward;
varying float enlarged; // 1: only a dot, day and night make no sense.

void vertex() {
	float radius = length(MODEL_MATRIX[0].xyz);
	vec3 center = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	// abs: the vertical axis of the projection is flipped with Vulkan.
	float pixels = radius * abs(PROJECTION_MATRIX[1][1]) * 0.5 * VIEWPORT_SIZE.y / max(-center.z, 1e-6);
	VERTEX *= max(1.0, smallest_radius / max(pixels, 1e-6));
	enlarged = smoothstep(0.5, 1.0, smallest_radius / max(pixels, 1e-6));
	outward = normalize(mat3(MODEL_MATRIX) * NORMAL);
	to_light = light_position - MODEL_MATRIX[3].xyz;
}

void fragment() {
	float light = shines ? 1.0 : 0.06 + 0.94 * clamp(dot(normalize(outward), normalize(to_light)), 0.0, 1.0);
	ALBEDO = color * mix(light, 1.0, enlarged);
}
