shader_type spatial;
// Lies over all parts of a vessel. What faces the hot air glows.
render_mode unshaded, blend_add, depth_draw_never, shadows_disabled, fog_disabled;

uniform float heat = 0.0;
uniform vec3 flight = vec3(0.0, 1.0, 0.0); // Direction in the world.

varying vec3 normal;

void vertex() {
	normal = mat3(MODEL_MATRIX) * NORMAL;
}

void fragment() {
	float facing = clamp(dot(normalize(normal), flight), 0.0, 1.0);
	float hot = heat * (pow(facing, 1.4) + 0.03);
	// From dark red over orange to yellow.
	ALBEDO = vec3(1.0, 0.20, 0.035) * smoothstep(0.05, 0.9, hot) * 0.45 + vec3(1.0, 0.62, 0.25) * smoothstep(0.5, 1.5, hot) * 0.75;
}
