shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform float spread = 0.1;
uniform float strength = 1.0;
uniform float thin = 0.0;

varying float along; // 0 at the nozzle, 1 at the end.

void vertex() {
	along = 0.5 - VERTEX.y;
	float wide = 0.82 + spread * along - 0.55 * along * along * (1.0 - thin);
	float shake = 1.0 + 0.03 * sin(TIME * 71.0 + along * 23.0) * along;
	VERTEX.xz *= wide * shake;
}

void fragment() {
	float facing = min(abs(dot(normalize(NORMAL), normalize(VIEW))), 1.0);
	float core_light = pow(facing, 1.6);
	// Shock diamonds in dense air.
	float knots = 0.75 + 0.25 * cos(along * 46.0 - TIME * 9.0) * exp(-along * 4.0) * (1.0 - thin);
	float left = clamp(1.0 - along, 0.0, 1.0); // At the end a little below 0 otherwise, and that makes holes in the picture.
	float fade = pow(left, 1.7) * smoothstep(0.0, 0.015, along);
	vec3 hot = mix(vec3(1.0, 0.78, 0.45), vec3(0.62, 0.74, 1.0), thin);
	vec3 cool = mix(vec3(1.0, 0.33, 0.06), vec3(0.25, 0.35, 0.9), thin);
	vec3 color = mix(cool, hot, core_light * left);
	ALBEDO = color * core_light * fade * knots * strength * mix(9.0, 6.0, thin);
}
