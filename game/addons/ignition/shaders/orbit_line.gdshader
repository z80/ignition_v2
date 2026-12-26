shader_type spatial;
// Orbit line: a ribbon with constant width on the screen, bright ahead of the body, faint behind.
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled;

uniform float width = 2.0; // Pixels.
uniform float faintest : hint_range(0.0, 1.0) = 0.12;

varying float half_width;

void vertex() {
	vec4 here = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(VERTEX, 1.0));
	vec4 along = PROJECTION_MATRIX * (MODELVIEW_MATRIX * vec4(CUSTOM0.xyz, 0.0));
	// Direction of the line on the screen. This form also works behind the camera.
	vec2 direction = (along.xy * here.w - here.xy * along.w) * VIEWPORT_SIZE;
	float size = length(direction);
	direction = size > 0.0 ? direction / size : vec2(1.0, 0.0);
	half_width = 0.5 * width + 1.0; // One more pixel for the soft edge.
	here.xy += vec2(-direction.y, direction.x) * UV.x * half_width * 2.0 / VIEWPORT_SIZE * here.w;
	POSITION = here;
}

void fragment() {
	float edge = clamp(0.5 * width + 0.5 - abs(UV.x) * half_width, 0.0, 1.0);
	ALBEDO = COLOR.rgb;
	ALPHA = edge * mix(1.0, faintest, smoothstep(0.0, 1.0, UV.y));
}
